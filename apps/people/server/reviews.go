package main

import (
	"database/sql"
	"errors"
	"fmt"
	"net/url"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Review cycles (plan 3.2): draft -> self -> manager -> calibration -> shared -> closed,
// forward only. A cycle has an audience (the query of an employee list), and launch gives
// every active person in it a self form and, with a manager, a manager form.

var cyclePhases = []string{"draft", "self", "manager", "calibration", "shared", "closed"}

type cycle struct {
	ID             int64  `json:"id"`
	Name           string `json:"name"`
	PeriodFrom     string `json:"periodFrom"`
	PeriodTo       string `json:"periodTo"`
	SelfDue        string `json:"selfDue"`
	ManagerDue     string `json:"managerDue"`
	CalibrationDue string `json:"calibrationDue"`
	Audience       string `json:"audience"`
	Status         string `json:"status"`
	Version        int    `json:"version"`
	// AudienceCount is how many people of the audience get forms (activeAudience).
	AudienceCount  int `json:"audienceCount"`
	FormsTotal     int `json:"formsTotal"`
	FormsSubmitted int `json:"formsSubmitted"`
	Unfinished     int `json:"unfinished"`
}

const cycleColumns = `id,name,period_from,period_to,self_due,manager_due,calibration_due,audience,status,version`

func loadCycle(db DB, id int64) (*cycle, error) {
	var c cycle
	err := db.QueryRow(`SELECT `+cycleColumns+` FROM review_cycles WHERE id=?`, id).Scan(
		&c.ID, &c.Name, &c.PeriodFrom, &c.PeriodTo, &c.SelfDue, &c.ManagerDue, &c.CalibrationDue, &c.Audience, &c.Status, &c.Version)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, notFound("The review cycle")
	}
	if err != nil {
		return nil, err
	}
	_ = db.QueryRow(`SELECT COUNT(*),COALESCE(SUM(status='submitted'),0) FROM review_forms WHERE cycle_id=?`, id).Scan(&c.FormsTotal, &c.FormsSubmitted)
	c.Unfinished = c.FormsTotal - c.FormsSubmitted
	return &c, nil
}

// audienceList is the employee list an audience stands for.
func audienceList(q *req, audience string) (klar.List, error) {
	vals, err := url.ParseQuery(audience)
	if err != nil {
		return klar.List{}, fieldErrors(map[string]string{"audience": q.say("The audience is not a query", "Målgruppen er ikke en spørring")})
	}
	for name := range vals {
		switch name {
		case "department", "subtree", "direct", "state", "location", "employmentType", "level", "from", "to":
		default:
			return klar.List{}, fieldErrors(map[string]string{"audience": q.say("The audience cannot filter by "+name, "Målgruppen kan ikke filtrere på "+name)})
		}
	}
	return employeeFilterOf(filterSource{
		param: func(n string) string { return strings.TrimSpace(vals.Get(n)) },
		say:   q.say,
		date: func(n string) (string, error) {
			v := strings.TrimSpace(vals.Get(n))
			if _, ok := parseDate(v); v != "" && !ok {
				return "", fieldErrors(map[string]string{"audience": q.say(n+" must be a date", n+" må være en dato")})
			}
			return v, nil
		},
		today: q.today(),
		me:    q.user.EmployeeID,
	})
}

// activeAudience is the people of an audience who get forms at launch: those who are employed
// today. Somebody who has left or has not started yet is in the list, not in the cycle.
func activeAudience(q *req, audience string) (klar.List, error) {
	l, err := audienceList(q, audience)
	if err != nil {
		return l, err
	}
	l.Where(`e.status<>'terminated' AND e.hire_date<=?`, q.today())
	return l, nil
}

func (q *req) audienceCount(audience string) (int, error) {
	l, err := activeAudience(q, audience)
	if err != nil {
		return 0, err
	}
	return q.All(&l, 0, nil)
}

// audienceSize says how many people a filter would give forms, before the cycle is saved.
func (s *Server) audienceSize(q *req, db DB) (any, error) {
	n, err := q.audienceCount(q.param("audience"))
	return map[string]int{"total": n}, err
}

func (s *Server) listCycles(q *req, db DB) (any, error) {
	rows, err := db.Query(`SELECT id FROM review_cycles ORDER BY id DESC`)
	if err != nil {
		return nil, err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, id)
	}
	rows.Close()
	out := []*cycle{}
	for _, id := range ids {
		c, err := loadCycle(db, id)
		if err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return map[string]any{"items": out, "total": len(out)}, nil
}

type departmentProgress struct {
	Department string `json:"department"`
	Total      int    `json:"total"`
	Submitted  int    `json:"submitted"`
}

func (s *Server) getCycle(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	c, err := loadCycle(db, id)
	if err != nil {
		return nil, err
	}
	if c.AudienceCount, err = q.audienceCount(c.Audience); err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT d.name,COUNT(*),SUM(f.status='submitted') FROM review_forms f
		JOIN employees e ON e.id=f.employee_id JOIN departments d ON d.id=e.department_id
		WHERE f.cycle_id=? GROUP BY d.id ORDER BY d.name COLLATE NOCASE`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	progress := []departmentProgress{}
	for rows.Next() {
		var p departmentProgress
		if err := rows.Scan(&p.Department, &p.Total, &p.Submitted); err != nil {
			return nil, err
		}
		progress = append(progress, p)
	}
	return map[string]any{"cycle": c, "byDepartment": progress}, rows.Err()
}

type participant struct {
	ID            int64  `json:"id"`
	Name          string `json:"name"`
	Department    string `json:"department"`
	SelfStatus    string `json:"selfStatus"`
	ManagerStatus string `json:"managerStatus"`
	SelfID        int64  `json:"selfFormId"`
	ManagerID     int64  `json:"managerFormId"`
}

func (s *Server) cycleParticipants(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	if _, err := loadCycle(db, id); err != nil {
		return nil, err
	}
	l := klar.List{
		Columns: `p.id,p.name,p.dept,p.selfStatus,p.managerStatus,p.selfId,p.managerId`,
		From: `(SELECT e.id id,e.first_name||' '||e.last_name name,d.name dept,COALESCE(s.status,'') selfStatus,COALESCE(m.status,'') managerStatus,COALESCE(s.id,0) selfId,COALESCE(m.id,0) managerId
			FROM employees e JOIN departments d ON d.id=e.department_id
			LEFT JOIN review_forms s ON s.employee_id=e.id AND s.kind='self' AND s.cycle_id=?
			LEFT JOIN review_forms m ON m.employee_id=e.id AND m.kind='manager' AND m.cycle_id=?
			WHERE s.id IS NOT NULL OR m.id IS NOT NULL) p`,
		FromArgs: []any{id, id},
		Sorts: map[string]string{"name": "p.name COLLATE NOCASE", "department": "p.dept COLLATE NOCASE",
			"selfStatus": "p.selfStatus", "managerStatus": "p.managerStatus"},
		Sort: "name", Key: "p.id",
	}
	l.Search(q.param("q"), "p.name")
	if v := q.param("state"); v == "unfinished" {
		l.Where(`(p.selfStatus NOT IN ('','submitted') OR p.managerStatus NOT IN ('','submitted'))`)
	}
	return q.Page(&l, func(rows *sql.Rows) (any, error) {
		var p participant
		err := rows.Scan(&p.ID, &p.Name, &p.Department, &p.SelfStatus, &p.ManagerStatus, &p.SelfID, &p.ManagerID)
		return p, err
	})
}

type cycleInput struct {
	Name           string `json:"name"`
	PeriodFrom     string `json:"periodFrom"`
	PeriodTo       string `json:"periodTo"`
	SelfDue        string `json:"selfDue"`
	ManagerDue     string `json:"managerDue"`
	CalibrationDue string `json:"calibrationDue"`
	Audience       string `json:"audience"`
	Version        int    `json:"version"`
}

func (s *Server) validateCycle(q *req, in *cycleInput) error {
	in.Name, in.Audience = strings.TrimSpace(in.Name), strings.TrimSpace(in.Audience)
	f := map[string]string{}
	if in.Name == "" || len([]rune(in.Name)) > 80 {
		f["name"] = q.say("Give the cycle a name of at most 80 characters.", "Gi syklusen et navn på høyst 80 tegn.")
	}
	for _, d := range []struct{ key, v string }{{"periodFrom", in.PeriodFrom}, {"periodTo", in.PeriodTo}, {"selfDue", in.SelfDue}, {"managerDue", in.ManagerDue}, {"calibrationDue", in.CalibrationDue}} {
		if _, ok := parseDate(d.v); !ok {
			f[d.key] = q.say("Use a date like 2027-01-31.", "Bruk en dato som 2027-01-31.")
		}
	}
	order := func(a, b, key string) {
		if f[key] == "" && b < a {
			f[key] = q.say("This date cannot be before the one above it.", "Datoen kan ikke være før datoen over.")
		}
	}
	if f["periodFrom"] == "" && f["periodTo"] == "" && in.PeriodTo < in.PeriodFrom {
		f["periodTo"] = q.say("The period ends before it starts.", "Perioden slutter før den begynner.")
	}
	if f["selfDue"] == "" && f["managerDue"] == "" && in.ManagerDue < in.SelfDue {
		f["managerDue"] = q.say("The manager forms are due before the self forms.", "Lederskjemaene forfaller før egenvurderingene.")
	}
	order(in.ManagerDue, in.CalibrationDue, "calibrationDue")
	if _, err := audienceList(q, in.Audience); err != nil {
		var p *apiErr
		if errors.As(err, &p) && p.Fields["audience"] != "" {
			f["audience"] = p.Fields["audience"]
		} else {
			return err
		}
	}
	if len(f) > 0 {
		return fieldErrors(f)
	}
	return nil
}

func (s *Server) createCycle(q *req, db DB) (any, error) {
	var in cycleInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if err := s.validateCycle(q, &in); err != nil {
		return nil, err
	}
	res, err := db.Exec(`INSERT INTO review_cycles(name,period_from,period_to,self_due,manager_due,calibration_due,audience,status) VALUES(?,?,?,?,?,?,?,'draft')`,
		in.Name, in.PeriodFrom, in.PeriodTo, in.SelfDue, in.ManagerDue, in.CalibrationDue, in.Audience)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := q.audit(db, "create", "review", id, "Created the review cycle "+in.Name); err != nil {
		return nil, err
	}
	c, err := loadCycle(db, id)
	if err != nil {
		return nil, err
	}
	c.AudienceCount, _ = q.audienceCount(c.Audience)
	return created{c}, nil
}

func (s *Server) updateCycle(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in cycleInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	c, err := loadCycle(db, id)
	if err != nil {
		return nil, err
	}
	if c.Status != "draft" {
		return nil, httpErr(409, "wrongPhase", q.say("A cycle can be edited only before it starts.", "En syklus kan bare endres før den starter."))
	}
	if in.Version != 0 && in.Version != c.Version {
		e := httpErr(409, "conflict", q.say("The cycle was changed by someone else.", "Syklusen er endret av en annen."))
		e.Current = c
		return nil, e
	}
	if err := s.validateCycle(q, &in); err != nil {
		return nil, err
	}
	if _, err := db.Exec(`UPDATE review_cycles SET name=?,period_from=?,period_to=?,self_due=?,manager_due=?,calibration_due=?,audience=?,version=version+1 WHERE id=?`,
		in.Name, in.PeriodFrom, in.PeriodTo, in.SelfDue, in.ManagerDue, in.CalibrationDue, in.Audience, id); err != nil {
		return nil, err
	}
	if err := q.audit(db, "update", "review", id, "Edited the review cycle "+in.Name); err != nil {
		return nil, err
	}
	c, err = loadCycle(db, id)
	if err != nil {
		return nil, err
	}
	c.AudienceCount, _ = q.audienceCount(c.Audience)
	return c, nil
}

// From is the phase the person saw: a page that is behind does not move the cycle past a phase it never
// showed. Without it the cycle moves on from where it is.
type advanceInput struct {
	Force bool   `json:"force"`
	From  string `json:"from"`
}

func (s *Server) advanceCycle(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in advanceInput
	_ = q.decode(&in)
	c, err := loadCycle(db, id)
	if err != nil {
		return nil, err
	}
	if in.From != "" && in.From != c.Status {
		return nil, httpErr(409, "wrongPhase", q.say("The cycle has already moved on. Look at it again first.", "Syklusen har alt gått videre. Se på den på nytt først."))
	}
	next := ""
	for i, p := range cyclePhases {
		if p == c.Status && i+1 < len(cyclePhases) {
			next = cyclePhases[i+1]
		}
	}
	if next == "" {
		return nil, httpErr(409, "wrongPhase", q.say("The cycle is closed.", "Syklusen er lukket."))
	}
	now := s.stamp()
	switch c.Status {
	case "draft":
		made, err := s.launchCycle(q, db, c)
		if err != nil {
			return nil, err
		}
		if made == 0 {
			return nil, httpErr(409, "emptyAudience", q.say("No active person matches the audience.", "Ingen aktive personer passer til målgruppen."))
		}
	case "manager":
		if c.Unfinished > 0 && !in.Force {
			e := httpErr(409, "unfinishedForms", fmt.Sprintf(q.say("%d forms are not submitted. Send force to move on anyway.", "%d skjemaer er ikke levert. Send force for å gå videre likevel."), c.Unfinished))
			e.Fields = map[string]string{"unfinished": fmt.Sprint(c.Unfinished)}
			return nil, e
		}
		if _, err := db.Exec(`INSERT OR IGNORE INTO review_results(cycle_id,employee_id,department_id,manager_id,proposed)
			SELECT ?,e.id,e.department_id,COALESCE(e.manager_id,0),COALESCE((SELECT m.overall FROM review_forms m WHERE m.cycle_id=? AND m.employee_id=e.id AND m.kind='manager' AND m.status='submitted'),0)
			FROM employees e WHERE e.id IN (SELECT employee_id FROM review_forms WHERE cycle_id=?)`, id, id, id); err != nil {
			return nil, err
		}
	case "calibration":
		if _, err := db.Exec(`UPDATE review_results SET final=CASE WHEN final=0 THEN proposed ELSE final END,shared_at=?,version=version+1 WHERE cycle_id=?`, now, id); err != nil {
			return nil, err
		}
	}
	if _, err := db.Exec(`UPDATE review_cycles SET status=?,version=version+1 WHERE id=?`, next, id); err != nil {
		return nil, err
	}
	if err := q.audit(db, "advance", "review", id, fmt.Sprintf("Moved the review cycle %s to %s", c.Name, next)); err != nil {
		return nil, err
	}
	out, err := loadCycle(db, id)
	if err != nil {
		return nil, err
	}
	out.AudienceCount, _ = q.audienceCount(out.Audience)
	return out, nil
}

// launchCycle creates the forms of a cycle: a self form for every active person of the
// audience and a manager form for each who has a manager.
func (s *Server) launchCycle(q *req, db DB, c *cycle) (int, error) {
	l, err := activeAudience(q, c.Audience)
	if err != nil {
		return 0, err
	}
	l.Columns = `e.id,COALESCE(e.manager_id,0)`
	type person struct{ id, manager int64 }
	var people []person
	if _, err := q.All(&l, 100000, func(rows *sql.Rows) error {
		var p person
		if err := rows.Scan(&p.id, &p.manager); err != nil {
			return err
		}
		people = append(people, p)
		return nil
	}); err != nil {
		return 0, err
	}
	made := 0
	for _, p := range people {
		if _, err := db.Exec(`INSERT OR IGNORE INTO review_forms(cycle_id,employee_id,kind,author_id,status) VALUES(?,?,'self',?,'not_started')`, c.ID, p.id, p.id); err != nil {
			return 0, err
		}
		made++
		if p.manager != 0 {
			if _, err := db.Exec(`INSERT OR IGNORE INTO review_forms(cycle_id,employee_id,kind,author_id,status) VALUES(?,?,'manager',?,'not_started')`, c.ID, p.id, p.manager); err != nil {
				return 0, err
			}
		}
	}
	return made, nil
}
