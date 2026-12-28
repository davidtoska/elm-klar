package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
)

// Review forms (plan 3.2): one self form and one manager form per person and cycle.

type competencyRow struct {
	Competency string `json:"competency"`
	Rating     int    `json:"rating"`
	Comment    string `json:"comment"`
}

type reviewForm struct {
	ID             int64           `json:"id"`
	CycleID        int64           `json:"cycleId"`
	CycleName      string          `json:"cycleName"`
	CycleStatus    string          `json:"cycleStatus"`
	Kind           string          `json:"kind"`
	EmployeeID     int64           `json:"employeeId"`
	EmployeeName   string          `json:"employeeName"`
	AuthorID       int64           `json:"authorId"`
	AuthorName     string          `json:"authorName"`
	Status         string          `json:"status"`
	Overall        int             `json:"overall"`
	Summary        string          `json:"summary"`
	Strengths      string          `json:"strengths"`
	Growth         string          `json:"growth"`
	SubmittedAt    Moment          `json:"submittedAt"`
	Version        int             `json:"version"`
	Competencies   []competencyRow `json:"competencies"`
	CanEdit        bool            `json:"canEdit"`
	Due            string          `json:"due"`
	Counterpart    *reviewForm     `json:"counterpart"`
	Final          int             `json:"final"`
	Shared         bool            `json:"shared"`
	AcknowledgeAt  Moment          `json:"acknowledgedAt"`
	CanAcknowledge bool            `json:"canAcknowledge"`
}

const formSelect = `SELECT f.id,f.cycle_id,c.name,c.status,f.kind,f.employee_id,e.first_name||' '||e.last_name,f.author_id,a.first_name||' '||a.last_name,
	f.status,f.overall,f.summary,f.strengths,f.growth,f.submitted_at,f.version,CASE f.kind WHEN 'self' THEN c.self_due ELSE c.manager_due END
	FROM review_forms f JOIN review_cycles c ON c.id=f.cycle_id JOIN employees e ON e.id=f.employee_id JOIN employees a ON a.id=f.author_id`

func scanForm(row interface{ Scan(...any) error }) (*reviewForm, error) {
	var f reviewForm
	err := row.Scan(&f.ID, &f.CycleID, &f.CycleName, &f.CycleStatus, &f.Kind, &f.EmployeeID, &f.EmployeeName, &f.AuthorID, &f.AuthorName,
		&f.Status, &f.Overall, &f.Summary, &f.Strengths, &f.Growth, &f.SubmittedAt, &f.Version, &f.Due)
	return &f, err
}

func loadForm(db DB, id int64) (*reviewForm, error) {
	f, err := scanForm(db.QueryRow(formSelect+` WHERE f.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, notFound("The review form")
	}
	if err != nil {
		return nil, err
	}
	f.Competencies = []competencyRow{}
	have := map[string]competencyRow{}
	rows, err := db.Query(`SELECT competency,rating,comment FROM review_ratings WHERE form_id=?`, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var r competencyRow
		if err := rows.Scan(&r.Competency, &r.Rating, &r.Comment); err != nil {
			rows.Close()
			return nil, err
		}
		have[r.Competency] = r
	}
	rows.Close()
	for _, name := range competencies {
		r, ok := have[name]
		if !ok {
			r = competencyRow{Competency: name}
		}
		f.Competencies = append(f.Competencies, r)
	}
	return f, nil
}

func cycleShared(status string) bool { return status == "shared" || status == "closed" }

// formVisible: one's own self form always; the manager's form and the final rating only
// from `shared`; a manager sees a report's self form once it is submitted.
func formVisible(db DB, u *User, f *reviewForm) bool {
	switch {
	case u.can("reviews.manage"), f.AuthorID == u.EmployeeID:
		return true
	case f.EmployeeID == u.EmployeeID:
		return f.Kind == "self" || cycleShared(f.CycleStatus)
	case f.Kind == "self" && f.Status == "submitted":
		return count(db, `SELECT COUNT(*) FROM employees WHERE id=? AND manager_id=?`, f.EmployeeID, u.EmployeeID) > 0
	}
	return false
}

// canWrite: the author, while the form is open and the cycle is in a phase that takes it.
func canWrite(u *User, f *reviewForm) bool {
	if f.AuthorID != u.EmployeeID || f.Status == "submitted" {
		return false
	}
	return f.CycleStatus == "manager" || (f.Kind == "self" && f.CycleStatus == "self")
}

func (s *Server) getForm(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	f, err := loadForm(db, id)
	if err != nil {
		return nil, err
	}
	if !formVisible(db, q.user, f) {
		return nil, notFound("The review form")
	}
	return showForm(q, db, f), nil
}

// showForm adds what the reader may do and the other form of the pair: GET, and the current form a
// 409 answers with.
func showForm(q *req, db DB, f *reviewForm) *reviewForm {
	f.CanEdit = canWrite(q.user, f)
	other := "manager"
	if f.Kind == "manager" {
		other = "self"
	}
	var otherID int64
	_ = db.QueryRow(`SELECT id FROM review_forms WHERE cycle_id=? AND employee_id=? AND kind=?`, f.CycleID, f.EmployeeID, other).Scan(&otherID)
	if otherID != 0 {
		if o, err := loadForm(db, otherID); err == nil && formVisible(db, q.user, o) && (o.Status == "submitted" || o.AuthorID == q.user.EmployeeID) {
			f.Counterpart = o
		}
	}
	var final int
	var sharedAt, acked string
	_ = db.QueryRow(`SELECT final,shared_at,acknowledged_at FROM review_results WHERE cycle_id=? AND employee_id=?`, f.CycleID, f.EmployeeID).Scan(&final, &sharedAt, &acked)
	f.Shared = sharedAt != ""
	if f.Shared && (f.EmployeeID == q.user.EmployeeID || q.user.can("reviews.manage")) {
		f.Final = final
	}
	f.AcknowledgeAt = Moment(acked)
	f.CanAcknowledge = f.Shared && f.EmployeeID == q.user.EmployeeID && acked == ""
	return f
}

type formInput struct {
	Overall      int             `json:"overall"`
	Summary      string          `json:"summary"`
	Strengths    string          `json:"strengths"`
	Growth       string          `json:"growth"`
	Competencies []competencyRow `json:"competencies"`
	Version      int             `json:"version"`
}

// checkFormWrite loads the form for a write by its author and refuses what cannot be written.
func (s *Server) checkFormWrite(q *req, db DB, id int64, in *formInput) (*reviewForm, error) {
	f, err := loadForm(db, id)
	if err != nil {
		return nil, err
	}
	if !formVisible(db, q.user, f) {
		return nil, notFound("The review form")
	}
	if f.AuthorID != q.user.EmployeeID {
		return nil, forbidden()
	}
	if f.Status == "submitted" {
		return nil, httpErr(409, "alreadySubmitted", q.say("This form is submitted and cannot be changed.", "Skjemaet er levert og kan ikke endres."))
	}
	if !canWrite(q.user, f) {
		return nil, httpErr(409, "wrongPhase", q.say("This form is not open for writing in the cycle's phase.", "Skjemaet er ikke åpent i syklusens fase."))
	}
	if in.Version != 0 && in.Version != f.Version {
		e := httpErr(409, "conflict", q.say("The form was changed elsewhere.", "Skjemaet er endret et annet sted."))
		e.Current = showForm(q, db, f)
		return nil, e
	}
	in.Summary, in.Strengths, in.Growth = strings.TrimSpace(in.Summary), strings.TrimSpace(in.Strengths), strings.TrimSpace(in.Growth)
	fe := map[string]string{}
	if in.Overall < 0 || in.Overall > 5 {
		fe["overall"] = q.say("The overall rating is 1 to 5.", "Totalvurderingen er 1 til 5.")
	}
	if len([]rune(in.Summary)) > 4000 {
		fe["summary"] = q.say("At most 4000 characters.", "Høyst 4000 tegn.")
	}
	for _, name := range []struct{ key, v string }{{"strengths", in.Strengths}, {"growth", in.Growth}} {
		if len([]rune(name.v)) > 1000 {
			fe[name.key] = q.say("At most 1000 characters.", "Høyst 1000 tegn.")
		}
	}
	for i, r := range in.Competencies {
		key := fmt.Sprintf("competencies.%d.", i)
		if !oneOf(r.Competency, competencies) {
			fe[key+"competency"] = q.say("Unknown competency.", "Ukjent kompetanse.")
		}
		if r.Rating < 0 || r.Rating > 5 {
			fe[key+"rating"] = q.say("The rating is 1 to 5.", "Vurderingen er 1 til 5.")
		}
		if len([]rune(r.Comment)) > 1000 {
			fe[key+"comment"] = q.say("At most 1000 characters.", "Høyst 1000 tegn.")
		}
	}
	if len(fe) > 0 {
		return nil, fieldErrors(fe)
	}
	return f, nil
}

// saveForm writes the form's content; the status is draft once anything is saved.
func (s *Server) saveForm(db DB, f *reviewForm, in *formInput, status string) error {
	at := ""
	if status == "submitted" {
		at = s.stamp()
	}
	if _, err := db.Exec(`UPDATE review_forms SET overall=?,summary=?,strengths=?,growth=?,status=?,submitted_at=?,version=version+1 WHERE id=?`,
		in.Overall, in.Summary, in.Strengths, in.Growth, status, at, f.ID); err != nil {
		return err
	}
	for _, r := range in.Competencies {
		if r.Rating == 0 {
			if _, err := db.Exec(`DELETE FROM review_ratings WHERE form_id=? AND competency=?`, f.ID, r.Competency); err != nil {
				return err
			}
			continue
		}
		if _, err := db.Exec(`INSERT INTO review_ratings(form_id,competency,rating,comment) VALUES(?,?,?,?)
			ON CONFLICT(form_id,competency) DO UPDATE SET rating=excluded.rating,comment=excluded.comment`, f.ID, r.Competency, r.Rating, strings.TrimSpace(r.Comment)); err != nil {
			return err
		}
	}
	return nil
}

func (s *Server) updateForm(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in formInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	f, err := s.checkFormWrite(q, db, id, &in)
	if err != nil {
		return nil, err
	}
	if err := s.saveForm(db, f, &in, "draft"); err != nil {
		return nil, err
	}
	if err := q.audit(db, "update", "review", id, "Saved the draft "+f.Kind+" review of "+f.EmployeeName); err != nil {
		return nil, err
	}
	return loadForm(db, id)
}

func (s *Server) submitForm(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in formInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	f, err := s.checkFormWrite(q, db, id, &in)
	if err != nil {
		return nil, err
	}
	fe := map[string]string{}
	if in.Overall < 1 {
		fe["overall"] = q.say("Give an overall rating before submitting.", "Gi en totalvurdering før du leverer.")
	}
	rated := map[string]bool{}
	for _, r := range in.Competencies {
		if r.Rating > 0 {
			rated[r.Competency] = true
		}
	}
	for i, name := range competencies {
		if !rated[name] {
			fe[fmt.Sprintf("competencies.%d.rating", i)] = q.say("Rate "+competencyNames[i][0]+" before submitting.", "Vurder "+competencyNames[i][1]+" før du leverer.")
		}
	}
	if len(fe) > 0 {
		return nil, fieldErrors(fe)
	}
	if err := s.saveForm(db, f, &in, "submitted"); err != nil {
		return nil, err
	}
	if err := q.audit(db, "submit", "review", id, "Submitted the "+f.Kind+" review of "+f.EmployeeName); err != nil {
		return nil, err
	}
	return loadForm(db, id)
}

func (s *Server) acknowledgeResult(q *req, db DB) (any, error) {
	cycleID, err := q.pathID("cycle")
	if err != nil {
		return nil, err
	}
	employeeID, err := q.pathID("employee")
	if err != nil {
		return nil, err
	}
	if employeeID != q.user.EmployeeID {
		return nil, forbidden()
	}
	var shared, acked string
	if err := db.QueryRow(`SELECT shared_at,acknowledged_at FROM review_results WHERE cycle_id=? AND employee_id=?`, cycleID, employeeID).Scan(&shared, &acked); err != nil {
		return nil, notFound("The review result")
	}
	if shared == "" {
		return nil, httpErr(409, "notShared", q.say("The result is not shared yet.", "Resultatet er ikke delt ennå."))
	}
	if acked != "" {
		return q.asItIs(map[string]any{"acknowledgedAt": Moment(acked)}, nil)
	}
	acked = s.stamp()
	if _, err := db.Exec(`UPDATE review_results SET acknowledged_at=?,version=version+1 WHERE cycle_id=? AND employee_id=?`, acked, cycleID, employeeID); err != nil {
		return nil, err
	}
	if err := q.audit(db, "acknowledge", "review", cycleID, "Acknowledged the review result"); err != nil {
		return nil, err
	}
	return map[string]any{"acknowledgedAt": Moment(acked)}, nil
}

type myForm struct {
	ID           int64  `json:"id"`
	CycleID      int64  `json:"cycleId"`
	CycleName    string `json:"cycleName"`
	CycleStatus  string `json:"cycleStatus"`
	Kind         string `json:"kind"`
	EmployeeID   int64  `json:"employeeId"`
	EmployeeName string `json:"employeeName"`
	Status       string `json:"status"`
	Due          string `json:"due"`
}

type myResult struct {
	CycleID      int64  `json:"cycleId"`
	CycleName    string `json:"cycleName"`
	Final        int    `json:"final"`
	Acknowledged Moment `json:"acknowledgedAt"`
}

func (s *Server) myReviews(q *req, db DB) (any, error) {
	read := func(where string, args ...any) ([]myForm, error) {
		rows, err := db.Query(`SELECT f.id,f.cycle_id,c.name,c.status,f.kind,f.employee_id,e.first_name||' '||e.last_name,f.status,
			CASE f.kind WHEN 'self' THEN c.self_due ELSE c.manager_due END
			FROM review_forms f JOIN review_cycles c ON c.id=f.cycle_id JOIN employees e ON e.id=f.employee_id WHERE `+where+` ORDER BY f.cycle_id DESC,e.last_name,e.first_name LIMIT 300`, args...)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		out := []myForm{}
		for rows.Next() {
			var m myForm
			if err := rows.Scan(&m.ID, &m.CycleID, &m.CycleName, &m.CycleStatus, &m.Kind, &m.EmployeeID, &m.EmployeeName, &m.Status, &m.Due); err != nil {
				return nil, err
			}
			out = append(out, m)
		}
		return out, rows.Err()
	}
	mine, err := read(`f.employee_id=? AND f.kind='self'`, q.user.EmployeeID)
	if err != nil {
		return nil, err
	}
	toWrite, err := read(`f.author_id=? AND f.kind='manager' AND f.employee_id<>? AND c.status IN ('self','manager')`, q.user.EmployeeID, q.user.EmployeeID)
	if err != nil {
		return nil, err
	}
	results := []myResult{}
	rows, err := db.Query(`SELECT r.cycle_id,c.name,r.final,r.acknowledged_at FROM review_results r JOIN review_cycles c ON c.id=r.cycle_id
		WHERE r.employee_id=? AND r.shared_at<>'' ORDER BY r.cycle_id DESC`, q.user.EmployeeID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var r myResult
		if err := rows.Scan(&r.CycleID, &r.CycleName, &r.Final, &r.Acknowledged); err != nil {
			return nil, err
		}
		results = append(results, r)
	}
	return map[string]any{"mine": mine, "toWrite": toWrite, "results": results}, rows.Err()
}

type employeeReview struct {
	CycleID       int64  `json:"cycleId"`
	CycleName     string `json:"cycleName"`
	CycleStatus   string `json:"cycleStatus"`
	SelfFormID    int64  `json:"selfFormId"`
	SelfStatus    string `json:"selfStatus"`
	ManagerFormID int64  `json:"managerFormId"`
	Manager       string `json:"managerStatus"`
	Final         int    `json:"final"`
	Acknowledged  Moment `json:"acknowledgedAt"`
}

// employeeReviews lists the cycles of one person with the forms the viewer may open: the
// person, their manager and reviews.manage.
func (s *Server) employeeReviews(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	if id != q.user.EmployeeID && !q.user.can("reviews.manage") && count(db, `SELECT COUNT(*) FROM employees WHERE id=? AND manager_id=?`, id, q.user.EmployeeID) == 0 {
		return nil, forbidden()
	}
	rows, err := db.Query(`SELECT c.id,c.name,c.status,COALESCE(r.final,0),COALESCE(r.shared_at,''),COALESCE(r.acknowledged_at,'')
		FROM review_cycles c LEFT JOIN review_results r ON r.cycle_id=c.id AND r.employee_id=?
		WHERE c.status<>'draft' AND EXISTS (SELECT 1 FROM review_forms f WHERE f.cycle_id=c.id AND f.employee_id=?) ORDER BY c.id DESC`, id, id)
	if err != nil {
		return nil, err
	}
	type cycleRow struct {
		e      employeeReview
		shared string
	}
	var list []cycleRow
	for rows.Next() {
		var c cycleRow
		if err := rows.Scan(&c.e.CycleID, &c.e.CycleName, &c.e.CycleStatus, &c.e.Final, &c.shared, &c.e.Acknowledged); err != nil {
			rows.Close()
			return nil, err
		}
		list = append(list, c)
	}
	rows.Close()
	out := []employeeReview{}
	for _, c := range list {
		e := c.e
		if c.shared == "" || (id != q.user.EmployeeID && !q.user.can("reviews.manage")) {
			e.Final = 0
		}
		for _, kind := range []string{"self", "manager"} {
			var formID int64
			if err := db.QueryRow(`SELECT id FROM review_forms WHERE cycle_id=? AND employee_id=? AND kind=?`, e.CycleID, id, kind).Scan(&formID); err != nil {
				continue
			}
			f, err := loadForm(db, formID)
			if err != nil || !formVisible(db, q.user, f) {
				continue
			}
			if kind == "self" {
				e.SelfFormID, e.SelfStatus = f.ID, f.Status
			} else {
				e.ManagerFormID, e.Manager = f.ID, f.Status
			}
		}
		out = append(out, e)
	}
	return map[string]any{"items": out, "total": len(out)}, nil
}
