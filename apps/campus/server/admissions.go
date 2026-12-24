package main

import (
	"database/sql"
	"errors"
	"time"
)

// Admissions (S28, S29; plan 5.6). An application walks through stages; the board shows one intake
// year and one year level. The rules are here and in admissions_write.go: which stage follows which,
// what a stage needs, twelve interviews at most, and never more offers than places.

const (
	maxInterviews  = 12
	maxBoardCards  = 200
	offerDays      = 14
	stageEnrolled  = "enrolled"
	stageOffered   = "offered"
	stageInterview = "interview"
)

var stages = []string{"inquiry", "applied", "reviewing", "interview", "waitlisted", "offered", "accepted", "enrolled", "declined", "withdrawn"}
var documentKinds = []string{"form", "birthCertificate", "schoolReport", "reference", "photo"}
var applicationSources = []string{"web", "referral", "fair", "sibling"}

// nextStages is the state machine of 3.2; declined and withdrawn are open from every stage before
// enrolled (stageAllowed).
var nextStages = map[string][]string{
	"inquiry":    {"applied"},
	"applied":    {"reviewing"},
	"reviewing":  {"interview", "waitlisted"},
	"interview":  {"offered", "waitlisted"},
	"waitlisted": {"offered"},
	"offered":    {"accepted"},
	"accepted":   {"enrolled"},
	"declined":   {"reviewing"},
}

func stageAllowed(from, to string) bool {
	if contains(nextStages[from], to) {
		return true
	}
	return (to == "declined" || to == "withdrawn") && from != stageEnrolled && from != "declined" && from != "withdrawn"
}

func stageName(stage string) [2]string {
	return map[string][2]string{
		"inquiry": {"Inquiry", "Forespørsel"}, "applied": {"Applied", "Søkt"}, "reviewing": {"Reviewing", "Vurderes"},
		"interview": {"Interview", "Intervju"}, "waitlisted": {"Waitlisted", "Venteliste"}, "offered": {"Offered", "Tilbud"},
		"accepted": {"Accepted", "Takket ja"}, "enrolled": {"Enrolled", "Tatt opp"}, "declined": {"Declined", "Avslag"},
		"withdrawn": {"Withdrawn", "Trukket"},
	}[stage]
}

type application struct {
	ID            int64   `json:"id"`
	Version       int64   `json:"version"`
	Number        string  `json:"number"`
	IntakeYearID  int64   `json:"intakeYearId"`
	YearLevel     int     `json:"yearLevel"`
	FirstName     string  `json:"firstName"`
	LastName      string  `json:"lastName"`
	DateOfBirth   *string `json:"dateOfBirth"`
	CurrentSchool string  `json:"currentSchool"`
	Stage         string  `json:"stage"`
	Position      int     `json:"position"`
	StageSince    string  `json:"stageSince"`
	DaysInStage   int     `json:"daysInStage"`
	GuardianName  string  `json:"guardianName"`
	GuardianEmail string  `json:"guardianEmail"`
	GuardianPhone string  `json:"guardianPhone"`
	InterviewAt   *string `json:"interviewAt"`
	Score         *int    `json:"score"`
	OfferExpires  *string `json:"offerExpiresOn"`
	Lapsed        bool    `json:"lapsed"`
	DecisionNote  string  `json:"decisionNote"`
	Source        string  `json:"source"`
	SiblingOf     *int64  `json:"siblingOf"`
	Sibling       string  `json:"sibling"`
	StudentID     *int64  `json:"studentId"`
	Documents     int     `json:"documents"`
}

func (p application) name() string { return p.FirstName + " " + p.LastName }

const applicationSelect = `SELECT ap.id,ap.version,ap.number,ap.intake_year_id,ap.year_level,ap.first_name,ap.last_name,ap.date_of_birth,ap.current_school,
	ap.stage,ap.position,ap.stage_since,ap.guardian_name,ap.guardian_email,ap.guardian_phone,ap.interview_at,ap.score,ap.offer_expires_on,ap.decision_note,
	ap.source,ap.sibling_of,COALESCE(sb.first_name||' '||sb.last_name,''),ap.student_id,
	(SELECT count(*) FROM application_documents d WHERE d.application_id=ap.id AND d.received_on IS NOT NULL)
	FROM applications ap LEFT JOIN students sb ON sb.id=ap.sibling_of`

func scanApplication(row interface{ Scan(...any) error }, today string) (application, error) {
	var p application
	err := row.Scan(&p.ID, &p.Version, &p.Number, &p.IntakeYearID, &p.YearLevel, &p.FirstName, &p.LastName, &p.DateOfBirth, &p.CurrentSchool,
		&p.Stage, &p.Position, &p.StageSince, &p.GuardianName, &p.GuardianEmail, &p.GuardianPhone, &p.InterviewAt, &p.Score, &p.OfferExpires, &p.DecisionNote,
		&p.Source, &p.SiblingOf, &p.Sibling, &p.StudentID, &p.Documents)
	if since, e := time.Parse("2006-01-02", p.StageSince); e == nil {
		now, _ := time.Parse("2006-01-02", today)
		p.DaysInStage = max(0, int(now.Sub(since).Hours()/24))
	}
	p.Lapsed = p.Stage == stageOffered && p.OfferExpires != nil && *p.OfferExpires < today
	return p, err
}

func (c *Ctx) loadApplication(id int64) (application, error) {
	p, err := scanApplication(c.DB.QueryRow(applicationSelect+` WHERE ap.id=?`, id), schoolDate(c.Now()))
	if errors.Is(err, sql.ErrNoRows) {
		return p, c.NotFound()
	}
	return p, err
}

// placesTaken counts the places of an intake that are promised: offered, accepted and enrolled.
func placesTaken(db DB, year int64, level int) (int, error) {
	var n int
	err := db.QueryRow(`SELECT count(*) FROM applications WHERE intake_year_id=? AND year_level=? AND stage IN ('offered','accepted','enrolled')`, year, level).Scan(&n)
	return n, err
}

func intakePlaces(db DB, year int64, level int) (places int, version int64, err error) {
	err = db.QueryRow(`SELECT places,version FROM intakes WHERE academic_year_id=? AND year_level=?`, year, level).Scan(&places, &version)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, 0, nil
	}
	return places, version, err
}

// intakesGet answers the years that take applications and, for each level, places and how many are taken.
func (s *Server) intakesGet(c *Ctx) (any, error) {
	years, err := rowsToList(c.DB, `SELECT y.id,y.name,y.starts_on FROM academic_years y WHERE EXISTS (SELECT 1 FROM intakes i WHERE i.academic_year_id=y.id) ORDER BY y.starts_on DESC`,
		[]string{"id", "name", "startsOn"})
	if err != nil {
		return nil, err
	}
	items, err := rowsToList(c.DB, `SELECT i.academic_year_id,i.year_level,i.places,i.version,
		(SELECT count(*) FROM applications a WHERE a.intake_year_id=i.academic_year_id AND a.year_level=i.year_level AND a.stage IN ('offered','accepted','enrolled')),
		(SELECT count(*) FROM applications a WHERE a.intake_year_id=i.academic_year_id AND a.year_level=i.year_level)
		FROM intakes i ORDER BY i.academic_year_id DESC,i.year_level`, []string{"yearId", "yearLevel", "places", "version", "taken", "applications"})
	if err != nil {
		return nil, err
	}
	return map[string]any{"years": years, "items": items}, nil
}

// boardOf reads the query of the board: the intake year (default the latest) and the level (default its first).
func (c *Ctx) boardOf() (year int64, level int, err error) {
	years, err := c.Ints("intake")
	if err != nil {
		return 0, 0, err
	}
	levels, err := c.Ints("yearLevel")
	if err != nil {
		return 0, 0, err
	}
	if len(years) > 0 {
		year = int64(years[0])
	} else {
		_ = c.DB.QueryRow(`SELECT i.academic_year_id FROM intakes i JOIN academic_years y ON y.id=i.academic_year_id ORDER BY y.starts_on DESC LIMIT 1`).Scan(&year)
	}
	if len(levels) > 0 {
		level = int(levels[0])
	} else {
		_ = c.DB.QueryRow(`SELECT year_level FROM intakes WHERE academic_year_id=? ORDER BY year_level LIMIT 1`, year).Scan(&level)
	}
	return year, level, nil
}

// applicationsBoard is GET /api/applications?intake&yearLevel: every stage with its cards in order. At
// most 200 cards go out, the live stages first; `total` is the whole stage.
func (s *Server) applicationsBoard(c *Ctx) (any, error) {
	year, level, err := c.boardOf()
	if err != nil {
		return nil, err
	}
	today := schoolDate(c.Now())
	places, version, err := intakePlaces(c.DB, year, level)
	if err != nil {
		return nil, err
	}
	taken, err := placesTaken(c.DB, year, level)
	if err != nil {
		return nil, err
	}
	totals := map[string]int{}
	rows, err := c.DB.Query(`SELECT stage,count(*) FROM applications WHERE intake_year_id=? AND year_level=? GROUP BY stage`, year, level)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var stage string
		var n int
		if err = rows.Scan(&stage, &n); err != nil {
			rows.Close()
			return nil, err
		}
		totals[stage] = n
	}
	rows.Close()
	rows, err = c.DB.Query(applicationSelect+` WHERE ap.intake_year_id=? AND ap.year_level=? ORDER BY ap.stage IN ('declined','withdrawn'),ap.stage,ap.position,ap.id LIMIT ?`, year, level, maxBoardCards)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	cards := map[string][]application{}
	for rows.Next() {
		p, err := scanApplication(rows, today)
		if err != nil {
			return nil, err
		}
		cards[p.Stage] = append(cards[p.Stage], p)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	out := make([]map[string]any, 0, len(stages))
	for _, stage := range stages {
		list := cards[stage]
		if list == nil {
			list = []application{}
		}
		out = append(out, map[string]any{"stage": stage, "total": totals[stage], "cards": list})
	}
	return map[string]any{"intakeYearId": year, "yearLevel": level, "places": places, "intakeVersion": version, "taken": taken,
		"interviewLimit": maxInterviews, "stages": out}, nil
}

// applicationView is one application with its documents and its history, newest first.
func (c *Ctx) applicationView(id int64) (any, error) {
	p, err := c.loadApplication(id)
	if err != nil {
		return nil, err
	}
	received := map[string]string{}
	rows, err := c.DB.Query(`SELECT kind,COALESCE(received_on,'') FROM application_documents WHERE application_id=?`, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var kind, on string
		if err = rows.Scan(&kind, &on); err != nil {
			rows.Close()
			return nil, err
		}
		received[kind] = on
	}
	rows.Close()
	docs := make([]map[string]any, 0, len(documentKinds))
	for _, kind := range documentKinds {
		var on any
		if received[kind] != "" {
			on = received[kind]
		}
		docs = append(docs, map[string]any{"kind": kind, "receivedOn": on})
	}
	events := []map[string]any{}
	rows, err = c.DB.Query(`SELECT e.id,e.at,COALESCE(u.name,'System'),e.from_stage,e.to_stage,e.note FROM application_events e LEFT JOIN users u ON u.id=e.actor_id WHERE e.application_id=? ORDER BY e.at DESC,e.id DESC`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var eid int64
		var at, actor, from, to, note string
		if err = rows.Scan(&eid, &at, &actor, &from, &to, &note); err != nil {
			return nil, err
		}
		events = append(events, map[string]any{"id": eid, "at": millis(at), "actor": actor, "from": from, "to": to, "note": note})
	}
	return map[string]any{"application": p, "documents": docs, "events": events}, rows.Err()
}

func (s *Server) applicationGet(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	return c.applicationView(id)
}

// admissionTiles are the two numbers of the start page: applications to work on, and offers past their date.
func admissionTiles(db DB, tile, today string) (n int, err error) {
	if tile == "offersLapsed" {
		err = db.QueryRow(`SELECT count(*) FROM applications WHERE stage='offered' AND offer_expires_on<?`, today).Scan(&n)
		return n, err
	}
	err = db.QueryRow(`SELECT count(*) FROM applications WHERE stage IN ('applied','reviewing')`).Scan(&n)
	return n, err
}
