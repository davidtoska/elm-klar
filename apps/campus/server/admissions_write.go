package main

import (
	"fmt"
	"net/mail"
	"strings"
	"time"
)

// applicationIn is the body of POST and PUT /api/applications.
type applicationIn struct {
	Version       int64   `json:"version"`
	IntakeYearID  int64   `json:"intakeYearId"`
	YearLevel     int     `json:"yearLevel"`
	FirstName     string  `json:"firstName"`
	LastName      string  `json:"lastName"`
	DateOfBirth   *string `json:"dateOfBirth"`
	CurrentSchool string  `json:"currentSchool"`
	GuardianName  string  `json:"guardianName"`
	GuardianEmail string  `json:"guardianEmail"`
	GuardianPhone string  `json:"guardianPhone"`
	Source        string  `json:"source"`
	SiblingOf     *int64  `json:"siblingOf"`
}

// admissionFields collects the problems of an application's own fields. needsContact is true from the
// stage Applied on: a date of birth and a way to reach a guardian.
func (c *Ctx) admissionFields(in *applicationIn, needsContact bool) error {
	v := c.Fields()
	for _, f := range []*string{&in.FirstName, &in.LastName, &in.CurrentSchool, &in.GuardianName, &in.GuardianEmail, &in.GuardianPhone} {
		*f = strings.TrimSpace(*f)
	}
	for field, val := range map[string]string{"firstName": in.FirstName, "lastName": in.LastName} {
		if val == "" {
			v.Add(field, "Required.", "Må fylles ut.")
		}
	}
	for field, val := range map[string]string{"firstName": in.FirstName, "lastName": in.LastName, "currentSchool": in.CurrentSchool, "guardianName": in.GuardianName} {
		if len([]rune(val)) > 120 {
			v.Add(field, "At most 120 characters.", "Høyst 120 tegn.")
		}
	}
	var starts string
	if err := c.DB.QueryRow(`SELECT y.starts_on FROM intakes i JOIN academic_years y ON y.id=i.academic_year_id WHERE i.academic_year_id=? AND i.year_level=?`, in.IntakeYearID, in.YearLevel).Scan(&starts); err != nil {
		v.Add("yearLevel", "This intake takes no applications for that year level.", "Dette opptaket tar ikke imot søknader til trinnet.")
	}
	if in.DateOfBirth != nil && strings.TrimSpace(*in.DateOfBirth) == "" {
		in.DateOfBirth = nil
	}
	if in.DateOfBirth == nil {
		if needsContact {
			v.Add("dateOfBirth", "Give the date of birth.", "Oppgi fødselsdatoen.")
		}
	} else if birth, err := time.Parse("2006-01-02", *in.DateOfBirth); err != nil {
		v.Add("dateOfBirth", "Use the form YYYY-MM-DD.", "Bruk formen ÅÅÅÅ-MM-DD.")
	} else if day1, err := time.Parse("2006-01-02", starts); err == nil {
		if age := ageOn(birth, day1); age < 11 || age > 21 {
			v.Add("dateOfBirth", "The student must be 11 to 21 years old when the year starts.", "Eleven må være 11 til 21 år når skoleåret starter.")
		}
	}
	if in.GuardianEmail != "" {
		if _, err := mail.ParseAddress(in.GuardianEmail); err != nil {
			v.Add("guardianEmail", "Not an email address.", "Ikke en e-postadresse.")
		}
	}
	if len([]rune(in.GuardianPhone)) > 40 {
		v.Add("guardianPhone", "At most 40 characters.", "Høyst 40 tegn.")
	}
	if needsContact {
		if in.GuardianName == "" {
			v.Add("guardianName", "Give the guardian's name.", "Oppgi navnet på den foresatte.")
		}
		if in.GuardianEmail == "" && in.GuardianPhone == "" {
			v.Add("guardianEmail", "Give an email address or a phone number.", "Oppgi en e-postadresse eller et telefonnummer.")
		}
	}
	if !contains(applicationSources, in.Source) {
		v.Add("source", "Choose where the application came from.", "Velg hvor søknaden kom fra.")
	}
	if in.SiblingOf != nil {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM students WHERE id=?`, *in.SiblingOf).Scan(&n)
		if n == 0 {
			v.Add("siblingOf", "Unknown student.", "Ukjent elev.")
		}
	} else if in.Source == "sibling" {
		v.Add("siblingOf", "Choose the sibling who goes here.", "Velg søskenet som går her.")
	}
	return v.Err()
}

func (c *Ctx) applicationEvent(id int64, from, to, note string) error {
	_, err := c.DB.Exec(`INSERT INTO application_events(application_id,at,actor_id,from_stage,to_stage,note) VALUES(?,?,?,?,?,?)`, id, formatMoment(c.Now()), c.User.ID, from, to, note)
	return err
}

func (s *Server) applicationCreate(c *Ctx) (any, error) {
	var in applicationIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.admissionFields(&in, false); err != nil {
		return nil, err
	}
	var starts string
	if err := c.DB.QueryRow(`SELECT starts_on FROM academic_years WHERE id=?`, in.IntakeYearID).Scan(&starts); err != nil {
		return nil, err
	}
	n, err := nextNumber(c.DB, "application-"+starts[:4], 1)
	if err != nil {
		return nil, err
	}
	number := fmt.Sprintf("A-%s-%04d", starts[:4], n)
	res, err := c.DB.Exec(`INSERT INTO applications(number,intake_year_id,year_level,first_name,last_name,date_of_birth,current_school,stage,position,stage_since,guardian_name,guardian_email,guardian_phone,source,sibling_of)
		VALUES(?,?,?,?,?,?,?,'inquiry',(SELECT count(*) FROM applications WHERE intake_year_id=? AND year_level=? AND stage='inquiry'),?,?,?,?,?,?)`,
		number, in.IntakeYearID, in.YearLevel, in.FirstName, in.LastName, in.DateOfBirth, in.CurrentSchool, in.IntakeYearID, in.YearLevel, schoolDate(c.Now()),
		in.GuardianName, in.GuardianEmail, in.GuardianPhone, in.Source, in.SiblingOf)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.applicationEvent(id, "", "inquiry", ""); err != nil {
		return nil, err
	}
	if err = c.Audit("application.create", "application", id, fmt.Sprintf("Application %s added: %s %s", number, in.FirstName, in.LastName), nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.applicationView(id)
}

// editable loads the application a change is about and refuses an old version and one that is enrolled.
func (c *Ctx) editable(id, version int64) (application, error) {
	p, err := c.loadApplication(id)
	if err != nil {
		return p, err
	}
	if version < 1 {
		return p, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if version != p.Version {
		return p, conflictOf(c, "application", p)
	}
	if p.Stage == stageEnrolled {
		return p, c.Fail(409, "invalidTransition", "The applicant is enrolled. Change the student instead.", "Søkeren er tatt opp. Endre eleven i stedet.")
	}
	return p, nil
}

func (s *Server) applicationUpdate(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in applicationIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	before, err := c.editable(id, in.Version)
	if err != nil {
		return nil, err
	}
	if err = c.admissionFields(&in, before.Stage != "inquiry" && before.Stage != "declined" && before.Stage != "withdrawn"); err != nil {
		return nil, err
	}
	if moved := in.IntakeYearID != before.IntakeYearID || in.YearLevel != before.YearLevel; moved && contains([]string{"offered", "accepted"}, before.Stage) {
		return nil, c.Invalid("yearLevel", "The place is offered for this year level. Withdraw the offer first.", "Plassen er tilbudt på dette trinnet. Trekk tilbudet først.")
	} else if moved && before.Stage == stageInterview {
		if err = c.roomForInterview(in.IntakeYearID, in.YearLevel); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`UPDATE applications SET intake_year_id=?,year_level=?,first_name=?,last_name=?,date_of_birth=?,current_school=?,guardian_name=?,guardian_email=?,guardian_phone=?,source=?,sibling_of=?,version=version+1 WHERE id=?`,
		in.IntakeYearID, in.YearLevel, in.FirstName, in.LastName, in.DateOfBirth, in.CurrentSchool, in.GuardianName, in.GuardianEmail, in.GuardianPhone, in.Source, in.SiblingOf, id); err != nil {
		return nil, err
	}
	if err = c.Audit("application.update", "application", id, fmt.Sprintf("Application %s changed: %s %s", before.Number, in.FirstName, in.LastName), nil); err != nil {
		return nil, err
	}
	return c.applicationView(id)
}

func (c *Ctx) roomForInterview(year int64, level int) error {
	var n int
	if err := c.DB.QueryRow(`SELECT count(*) FROM applications WHERE intake_year_id=? AND year_level=? AND stage='interview'`, year, level).Scan(&n); err != nil {
		return err
	}
	if n >= maxInterviews {
		return c.Fail(409, "columnFull", fmt.Sprintf("Interview is full: at most %d applicants per year level.", maxInterviews), fmt.Sprintf("Intervju er fullt: høyst %d søkere per trinn.", maxInterviews))
	}
	return nil
}

// roomForOffers refuses `more` offers when the intake has fewer places left (409 noPlaces).
func (c *Ctx) roomForOffers(year int64, level, more int) error {
	places, _, err := intakePlaces(c.DB, year, level)
	if err != nil {
		return err
	}
	taken, err := placesTaken(c.DB, year, level)
	if err != nil {
		return err
	}
	if left := max(0, places-taken); more > left {
		return c.Fail(409, "noPlaces", fmt.Sprintf("Year %d has %d of %d places left; %d asked for.", level, left, places, more),
			fmt.Sprintf("%d. trinn har %d av %d plasser igjen; %d trengs.", level, left, places, more))
	}
	return nil
}

// stageIn is the body of POST /api/applications/{id}/move: the stage, the place in it, and the fields
// the stage needs. A field that is not sent keeps its value.
type stageIn struct {
	Version       int64   `json:"version"`
	Stage         string  `json:"stage"`
	Position      int     `json:"position"`
	Note          string  `json:"note"`
	DateOfBirth   *string `json:"dateOfBirth"`
	GuardianName  *string `json:"guardianName"`
	GuardianEmail *string `json:"guardianEmail"`
	GuardianPhone *string `json:"guardianPhone"`
	InterviewAt   *string `json:"interviewAt"`
	Score         *int    `json:"score"`
	DecisionNote  *string `json:"decisionNote"`
	OfferExpires  *string `json:"offerExpiresOn"`
}

func (s *Server) applicationMove(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in stageIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if !contains(stages, in.Stage) {
		return nil, c.Invalid("stage", "Choose a stage.", "Velg et steg.")
	}
	p, err := c.editable(id, in.Version)
	if err != nil {
		return nil, err
	}
	if in.Stage == p.Stage { // a new place in the same stage
		if err = c.placeAt(p, in.Stage, in.Position); err != nil {
			return nil, err
		}
		if err = c.Audit("application.reorder", "application", id, fmt.Sprintf("Application %s moved within its stage", p.Number), nil); err != nil {
			return nil, err
		}
		return c.applicationView(id)
	}
	from, to := stageName(p.Stage), stageName(in.Stage)
	if !stageAllowed(p.Stage, in.Stage) {
		return nil, c.Fail(409, "invalidTransition", fmt.Sprintf("An application cannot go from %s to %s.", from[0], to[0]), fmt.Sprintf("En søknad kan ikke gå fra %s til %s.", from[1], to[1]))
	}
	if (in.Stage == stageOffered || in.Stage == "declined" || p.Stage == "declined") && !c.User.Can("admissions.decide") {
		return nil, forbidden(c, "admissions.decide")
	}
	if err = c.stageNeeds(&p, &in); err != nil {
		return nil, err
	}
	switch in.Stage {
	case stageInterview:
		err = c.roomForInterview(p.IntakeYearID, p.YearLevel)
	case stageOffered:
		err = c.roomForOffers(p.IntakeYearID, p.YearLevel, 1)
	}
	if err != nil {
		return nil, err
	}
	if err = c.setStage(p, in.Stage, in.Position, strings.TrimSpace(in.Note)); err != nil {
		return nil, err
	}
	return c.applicationView(id)
}

// stageNeeds merges the sent fields into the application and checks what the target stage needs (422 on
// the field that misses).
func (c *Ctx) stageNeeds(p *application, in *stageIn) error {
	v := c.Fields()
	set := func(to *string, from *string) {
		if from != nil {
			*to = strings.TrimSpace(*from)
		}
	}
	set(&p.GuardianName, in.GuardianName)
	set(&p.GuardianEmail, in.GuardianEmail)
	set(&p.GuardianPhone, in.GuardianPhone)
	set(&p.DecisionNote, in.DecisionNote)
	if in.DateOfBirth != nil {
		p.DateOfBirth = in.DateOfBirth
	}
	if in.Score != nil {
		p.Score = in.Score
	}
	if in.InterviewAt != nil {
		p.InterviewAt = in.InterviewAt
	}
	if p.Score != nil && (*p.Score < 0 || *p.Score > 100) {
		return c.Invalid("score", "A score from 0 to 100.", "En poengsum fra 0 til 100.")
	}
	if len([]rune(p.DecisionNote)) > 1000 || len([]rune(in.Note)) > 1000 {
		return c.Invalid("decisionNote", "At most 1 000 characters.", "Høyst 1 000 tegn.")
	}
	switch in.Stage {
	case "declined", "withdrawn":
		return nil
	case "reviewing":
		missing := []string{}
		rows, err := c.DB.Query(`SELECT kind FROM application_documents WHERE application_id=? AND received_on IS NOT NULL`, p.ID)
		if err != nil {
			return err
		}
		have := map[string]bool{}
		for rows.Next() {
			var kind string
			if err = rows.Scan(&kind); err != nil {
				rows.Close()
				return err
			}
			have[kind] = true
		}
		rows.Close()
		names := map[string][2]string{"form": {"application form", "søknadsskjema"}, "birthCertificate": {"birth certificate", "fødselsattest"},
			"schoolReport": {"school report", "karakterutskrift"}, "reference": {"reference", "referanse"}, "photo": {"photo", "bilde"}}
		for _, kind := range documentKinds {
			if !have[kind] {
				missing = append(missing, c.Say(names[kind][0], names[kind][1]))
			}
		}
		if len(missing) > 0 {
			list := strings.Join(missing, ", ")
			v.Add("documents", "Missing: "+list+".", "Mangler: "+list+".")
		}
	case stageInterview:
		if p.InterviewAt == nil || *p.InterviewAt == "" {
			v.Add("interviewAt", "Give the time of the interview.", "Oppgi tidspunktet for intervjuet.")
		} else if at, err := time.Parse("2006-01-02T15:04", *p.InterviewAt); err != nil {
			v.Add("interviewAt", "Give a date and a time.", "Oppgi dato og klokkeslett.")
		} else if in.InterviewAt != nil && at.Format("2006-01-02") < schoolDate(c.Now()) {
			v.Add("interviewAt", "The interview cannot be in the past.", "Intervjuet kan ikke være i fortiden.")
		}
	case stageOffered:
		if p.Score == nil {
			v.Add("score", "Give a score from 0 to 100.", "Oppgi en poengsum fra 0 til 100.")
		}
		if p.DecisionNote == "" {
			v.Add("decisionNote", "Say why the place is offered.", "Skriv hvorfor plassen tilbys.")
		}
		today := schoolDate(c.Now())
		t, _ := time.Parse("2006-01-02", today)
		expires := t.AddDate(0, 0, offerDays).Format("2006-01-02")
		if in.OfferExpires != nil && *in.OfferExpires != "" {
			if _, err := time.Parse("2006-01-02", *in.OfferExpires); err != nil || *in.OfferExpires < today {
				v.Add("offerExpiresOn", "Give a day from today on.", "Oppgi en dag fra og med i dag.")
			}
			expires = *in.OfferExpires
		}
		p.OfferExpires = &expires
	}
	if err := v.Err(); err != nil {
		return err
	}
	check := applicationIn{IntakeYearID: p.IntakeYearID, YearLevel: p.YearLevel, FirstName: p.FirstName, LastName: p.LastName, DateOfBirth: p.DateOfBirth,
		CurrentSchool: p.CurrentSchool, GuardianName: p.GuardianName, GuardianEmail: p.GuardianEmail, GuardianPhone: p.GuardianPhone, Source: p.Source, SiblingOf: p.SiblingOf}
	return c.admissionFields(&check, true)
}

// placeAt puts the application at a place of a stage and numbers the stage again from 0.
func (c *Ctx) placeAt(p application, stage string, position int) error {
	rows, err := c.DB.Query(`SELECT id FROM applications WHERE intake_year_id=? AND year_level=? AND stage=? AND id<>? ORDER BY position,id`, p.IntakeYearID, p.YearLevel, stage, p.ID)
	if err != nil {
		return err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	rows.Close()
	at := min(max(0, position), len(ids))
	ids = append(ids[:at], append([]int64{p.ID}, ids[at:]...)...)
	for i, id := range ids {
		if _, err = c.DB.Exec(`UPDATE applications SET position=? WHERE id=? AND position<>?`, i, id, i); err != nil {
			return err
		}
	}
	return nil
}

// setStage writes the stage with the merged fields, its event and its audit row; Enrolled also makes the
// student. The rules are checked before.
func (c *Ctx) setStage(p application, to string, position int, note string) error {
	if to == stageEnrolled {
		student, err := c.admitStudent(p)
		if err != nil {
			return err
		}
		p.StudentID = &student
	}
	if to != stageOffered && to != "accepted" && to != stageEnrolled {
		p.OfferExpires = nil
	}
	if _, err := c.DB.Exec(`UPDATE applications SET stage=?,stage_since=?,date_of_birth=?,guardian_name=?,guardian_email=?,guardian_phone=?,interview_at=?,score=?,decision_note=?,offer_expires_on=?,student_id=?,version=version+1 WHERE id=?`,
		to, schoolDate(c.Now()), p.DateOfBirth, p.GuardianName, p.GuardianEmail, p.GuardianPhone, p.InterviewAt, p.Score, p.DecisionNote, p.OfferExpires, p.StudentID, p.ID); err != nil {
		return err
	}
	if err := c.placeAt(p, to, position); err != nil {
		return err
	}
	if err := c.applicationEvent(p.ID, p.Stage, to, note); err != nil {
		return err
	}
	return c.Audit("application.move", "application", p.ID, fmt.Sprintf("Application %s (%s): %s to %s", p.Number, p.name(), stageName(p.Stage)[0], stageName(to)[0]),
		[]change{{Field: "stage", From: p.Stage, To: to}})
}

// admitStudent makes the student of an enrolled application: status admitted from the first day of the
// intake year, no group, linked to the guardian with that email address or to a new one.
func (c *Ctx) admitStudent(p application) (int64, error) {
	var starts string
	if err := c.DB.QueryRow(`SELECT starts_on FROM academic_years WHERE id=?`, p.IntakeYearID).Scan(&starts); err != nil {
		return 0, err
	}
	number, err := freeStudentNumber(c.DB)
	if err != nil {
		return 0, err
	}
	res, err := c.DB.Exec(`INSERT INTO students(number,first_name,last_name,sort_name,date_of_birth,year_level,status,enrolled_on) VALUES(?,?,?,?,?,?,'admitted',?)`,
		number, p.FirstName, p.LastName, strings.ToLower(p.LastName+" "+p.FirstName), p.DateOfBirth, p.YearLevel, starts)
	if err != nil {
		return 0, err
	}
	student, _ := res.LastInsertId()
	link := studentGuardian{Relation: "guardian", IsPrimary: true, IsBilling: true, ReceivesMessages: true}
	var guardian int64
	if p.GuardianEmail != "" {
		_ = c.DB.QueryRow(`SELECT id FROM guardians WHERE lower(email)=lower(?) ORDER BY id LIMIT 1`, p.GuardianEmail).Scan(&guardian)
	}
	if guardian != 0 {
		link.GuardianID = &guardian
	} else {
		first, last := splitName(p.GuardianName)
		link.FirstName, link.LastName, link.Email, link.Phone = first, last, p.GuardianEmail, p.GuardianPhone
	}
	if err = c.saveGuardianRows(student, []studentGuardian{link}); err != nil {
		return 0, err
	}
	return student, c.Audit("student.create", "student", student, fmt.Sprintf("Student admitted from application %s: %s (%s)", p.Number, p.name(), number), nil)
}

// splitName takes the last word as the family name; a single word is used for both.
func splitName(full string) (first, last string) {
	words := strings.Fields(full)
	if len(words) < 2 {
		return full, full
	}
	return strings.Join(words[:len(words)-1], " "), words[len(words)-1]
}

func freeStudentNumber(db DB) (string, error) {
	var top int64
	err := db.QueryRow(`SELECT COALESCE(MAX(CAST(substr(number,3) AS INTEGER)),20000) FROM students WHERE number LIKE 'S-%'`).Scan(&top)
	return fmt.Sprintf("S-%d", top+1), err
}

// documentsPut is PUT /api/applications/{id}/documents: the day each document came, null for not received.
func (s *Server) documentsPut(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version   int64 `json:"version"`
		Documents []struct {
			Kind       string  `json:"kind"`
			ReceivedOn *string `json:"receivedOn"`
		} `json:"documents"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	p, err := c.editable(id, in.Version)
	if err != nil {
		return nil, err
	}
	v := c.Fields()
	today := schoolDate(c.Now())
	for i, d := range in.Documents {
		at := fmt.Sprintf("documents.%d", i)
		if !contains(documentKinds, d.Kind) {
			v.Add(at, "Unknown document.", "Ukjent dokument.")
		} else if d.ReceivedOn != nil {
			if _, err := time.Parse("2006-01-02", *d.ReceivedOn); err != nil {
				v.Add(at, "Use the form YYYY-MM-DD.", "Bruk formen ÅÅÅÅ-MM-DD.")
			} else if *d.ReceivedOn > today {
				v.Add(at, "The day has not come yet.", "Dagen har ikke kommet ennå.")
			}
		} else if contains([]string{"reviewing", "interview", "waitlisted", "offered", "accepted"}, p.Stage) {
			v.Add(at, "A document cannot be taken back once the application is reviewed.", "Et dokument kan ikke fjernes når søknaden er til vurdering.")
		}
	}
	if err = v.Err(); err != nil {
		return nil, err
	}
	for _, d := range in.Documents {
		if _, err = c.DB.Exec(`INSERT INTO application_documents(application_id,kind,received_on) VALUES(?,?,?) ON CONFLICT(application_id,kind) DO UPDATE SET received_on=excluded.received_on`, id, d.Kind, d.ReceivedOn); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`UPDATE applications SET version=version+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.Audit("application.documents", "application", id, fmt.Sprintf("Documents of application %s updated", p.Number), in.Documents); err != nil {
		return nil, err
	}
	return c.applicationView(id)
}

// bulkOffer is POST /api/applications/offer: all or nothing. Every applicant must stand in Interview or
// Waitlisted with a score, in one intake and level, and there must be a place for each.
func (s *Server) bulkOffer(c *Ctx) (any, error) {
	var in struct {
		IDs  []int64 `json:"ids"`
		Note string  `json:"decisionNote"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	in.Note = strings.TrimSpace(in.Note)
	v := c.Fields()
	if len(in.IDs) == 0 || len(in.IDs) > maxBoardCards {
		v.Add("ids", "Choose 1 to 200 applicants.", "Velg 1 til 200 søkere.")
	}
	if in.Note == "" {
		v.Add("decisionNote", "Say why the places are offered.", "Skriv hvorfor plassene tilbys.")
	} else if len([]rune(in.Note)) > 1000 {
		v.Add("decisionNote", "At most 1 000 characters.", "Høyst 1 000 tegn.")
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	var list []application
	seen := map[int64]bool{}
	for _, id := range in.IDs {
		if seen[id] {
			continue
		}
		seen[id] = true
		p, err := c.loadApplication(id)
		if err != nil {
			return nil, err
		}
		if !stageAllowed(p.Stage, stageOffered) {
			from := stageName(p.Stage)
			return nil, c.Fail(409, "invalidTransition", fmt.Sprintf("%s is in %s; only Interview and Waitlisted can be offered a place.", p.name(), from[0]),
				fmt.Sprintf("%s står i %s; bare Intervju og Venteliste kan få tilbud.", p.name(), from[1]))
		}
		if p.Score == nil {
			return nil, c.Invalid("ids", p.name()+" has no score yet.", p.name()+" har ingen poengsum ennå.")
		}
		if len(list) > 0 && (p.IntakeYearID != list[0].IntakeYearID || p.YearLevel != list[0].YearLevel) {
			return nil, c.Invalid("ids", "Choose applicants of one year level.", "Velg søkere til ett trinn.")
		}
		list = append(list, p)
	}
	if err := c.roomForOffers(list[0].IntakeYearID, list[0].YearLevel, len(list)); err != nil {
		return nil, err
	}
	for _, p := range list {
		if err := c.stageNeeds(&p, &stageIn{Stage: stageOffered, DecisionNote: &in.Note}); err != nil {
			return nil, err
		}
		if err := c.setStage(p, stageOffered, maxBoardCards, ""); err != nil {
			return nil, err
		}
	}
	return map[string]any{"offered": len(list)}, nil
}

// applicationLapse withdraws an offer nobody answered in time; the place is free again.
func (s *Server) applicationLapse(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int64 `json:"version"`
	}
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	p, err := c.editable(id, in.Version)
	if err != nil {
		return nil, err
	}
	if !p.Lapsed {
		return nil, c.Fail(409, "offerNotLapsed", "The offer has not run out.", "Tilbudet er ikke utløpt.")
	}
	if err = c.setStage(p, "withdrawn", maxBoardCards, c.Say("The offer ran out on ", "Tilbudet gikk ut ")+*p.OfferExpires); err != nil {
		return nil, err
	}
	return c.applicationView(id)
}

// intakePut changes the places of one level; never below the places already promised.
func (s *Server) intakePut(c *Ctx) (any, error) {
	var in struct {
		Version   int64 `json:"version"`
		YearID    int64 `json:"yearId"`
		YearLevel int   `json:"yearLevel"`
		Places    int   `json:"places"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	places, version, err := intakePlaces(c.DB, in.YearID, in.YearLevel)
	if err != nil {
		return nil, err
	}
	if version == 0 {
		return nil, c.Invalid("yearLevel", "Unknown intake.", "Ukjent opptak.")
	}
	taken, err := placesTaken(c.DB, in.YearID, in.YearLevel)
	if err != nil {
		return nil, err
	}
	if in.Places < taken || in.Places > 400 {
		return nil, c.Invalid("places", fmt.Sprintf("From %d (already promised) to 400.", taken), fmt.Sprintf("Fra %d (allerede lovet bort) til 400.", taken))
	}
	if in.Version != version {
		return nil, conflictOf(c, "intake", map[string]any{"places": places, "version": version})
	}
	if _, err = c.DB.Exec(`UPDATE intakes SET places=?,version=version+1 WHERE academic_year_id=? AND year_level=?`, in.Places, in.YearID, in.YearLevel); err != nil {
		return nil, err
	}
	if err = c.Audit("intake.update", "intake", in.YearID, fmt.Sprintf("Year %d: %d places, was %d", in.YearLevel, in.Places, places), nil); err != nil {
		return nil, err
	}
	return map[string]any{"places": in.Places, "version": version + 1}, nil
}
