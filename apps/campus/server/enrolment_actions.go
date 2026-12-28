package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

// The S7 routes of 6.1 and the rules of 5.4: change section, and withdraw a student with the
// consequences shown first.

type moveIn struct {
	Version   int64 `json:"version"`
	SectionID int64 `json:"sectionId"`
}

// enrolmentMove is POST /api/enrolments/{id}/move: one transaction, clash- and capacity-checked.
// The old row stays as history (dropped, event moved); the new row keeps the enrolment date and the
// override reason. Scores follow with S15 (there are none to copy yet).
func (s *Server) enrolmentMove(c *Ctx) (any, error) {
	eid, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in moveIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	var student, section, version int64
	var status, enrolledAt string
	var override sql.NullString
	err = c.DB.QueryRow(`SELECT student_id,section_id,version,status,enrolled_at,override_reason FROM enrollments WHERE id=?`, eid).
		Scan(&student, &section, &version, &status, &enrolledAt, &override)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	from, err := loadSection(c.DB, section)
	if err != nil {
		return nil, err
	}
	if from.termStatus == "closed" {
		return nil, termClosed(c)
	}
	if in.Version != version {
		return nil, changedFirst(c, "enrolment", map[string]any{"id": eid, "version": version, "status": status})
	}
	if status != "enrolled" && status != "waitlisted" {
		return nil, c.Fail(409, "invalidTransition", "Only an enrolled or waiting student can change section.", "Bare en påmeldt eller ventende elev kan bytte gruppe.")
	}
	to, err := loadSection(c.DB, in.SectionID)
	v := c.Fields()
	switch {
	case errors.Is(err, sql.ErrNoRows):
		v.Add("sectionId", "Choose a section.", "Velg en gruppe.")
	case err != nil:
		return nil, err
	case to.id == from.id || to.courseID != from.courseID || to.termID != from.termID:
		v.Add("sectionId", "Choose another section of the same course and term.", "Velg en annen gruppe i samme fag og termin.")
	case !to.acceptsChanges():
		v.Add("sectionId", to.name+" does not take students now.", to.name+" tar ikke imot elever nå.")
	default:
		if other := clashWith(c.DB, student, to, from.id); other != "" {
			v.Add("sectionId", "Clashes with "+other+".", "Kolliderer med "+other+".")
		} else if status == "enrolled" && to.enrolled >= to.capacity {
			v.Add("sectionId", to.name+" is full.", to.name+" er full.")
		}
	}
	if err = v.Err(); err != nil {
		return nil, err
	}
	now := formatMoment(c.Now())
	if _, err = c.DB.Exec(`UPDATE enrollments SET status='dropped',waitlist_position=NULL,dropped_at=?,version=version+1 WHERE id=?`, now, eid); err != nil {
		return nil, err
	}
	if err = c.event(eid, "moved", c.Say("Moved to "+to.name+".", "Flyttet til "+to.name+".")); err != nil {
		return nil, err
	}
	if err = recount(c.DB, from.id); err != nil {
		return nil, err
	}
	outcome := "enrol"
	if status == "waitlisted" {
		outcome = "wait"
	}
	to, _ = loadSection(c.DB, in.SectionID)
	newID, err := c.enrol(student, to, outcome, override.String)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE enrollments SET enrolled_at=? WHERE id=?`, enrolledAt, newID); err != nil {
		return nil, err
	}
	if err = c.event(newID, "moved", c.Say("Moved from "+from.name+".", "Flyttet fra "+from.name+".")); err != nil {
		return nil, err
	}
	// scores follow the student to the assessments of the target that have the same title; the rest
	// stay on the old row as history (5.4)
	if _, err = c.DB.Exec(`INSERT INTO scores(assessment_id,student_id,points_x10,flag,comment)
		SELECT t.id,sc.student_id,sc.points_x10,sc.flag,sc.comment FROM scores sc JOIN assessments o ON o.id=sc.assessment_id
		JOIN assessments t ON t.section_id=? AND t.title=o.title
		WHERE o.section_id=? AND sc.student_id=? AND (sc.points_x10 IS NOT NULL OR sc.flag<>'none')
		ON CONFLICT(assessment_id,student_id) DO NOTHING`, to.id, from.id, student); err != nil {
		return nil, err
	}
	promotions := []promoted{}
	if status == "enrolled" {
		if promotions, err = c.promote(from.id); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("enrolment.move", "section", to.id, "Moved from "+from.name+" to "+to.name, nil); err != nil {
		return nil, err
	}
	return map[string]any{"id": newID, "sectionId": to.id, "status": map[bool]string{true: "enrolled", false: "waitlisted"}[status == "enrolled"], "promoted": promotions}, nil
}

// withdrawal is what withdrawing a student does, worked out without writing anything.
type withdrawal struct {
	rows       []withdrawRow
	promotions []promoted
	guardians  int64
	student    string
}

type withdrawRow struct {
	id, section int64
	name, state string
}

func (c *Ctx) planWithdrawal(id int64) (withdrawal, error) {
	w := withdrawal{promotions: []promoted{}}
	var first, last, status string
	err := c.DB.QueryRow(`SELECT first_name,last_name,status FROM students WHERE id=?`, id).Scan(&first, &last, &status)
	if errors.Is(err, sql.ErrNoRows) {
		return w, c.NotFound()
	}
	if err != nil {
		return w, err
	}
	if status != "active" && status != "leave" {
		return w, c.Fail(409, "invalidTransition", "Only an active student or one on leave can be withdrawn.", "Bare en aktiv elev eller en elev i permisjon kan meldes ut.")
	}
	w.student = first + " " + last
	rows, err := c.DB.Query(`SELECT e.id,e.section_id,s.name,e.status FROM enrollments e JOIN sections s ON s.id=e.section_id JOIN terms t ON t.id=s.term_id
		WHERE e.student_id=? AND e.status IN ('enrolled','waitlisted') AND t.status<>'closed' ORDER BY t.starts_on, s.name`, id)
	if err != nil {
		return w, err
	}
	for rows.Next() {
		var r withdrawRow
		if err = rows.Scan(&r.id, &r.section, &r.name, &r.state); err != nil {
			rows.Close()
			return w, err
		}
		w.rows = append(w.rows, r)
	}
	rows.Close()
	for _, r := range w.rows {
		if r.state != "enrolled" {
			continue
		}
		f, err := loadSection(c.DB, r.section)
		if err != nil {
			return w, err
		}
		free := f.capacity - f.enrolled + 1
		next, err := c.DB.Query(`SELECT e.id,e.student_id,st.first_name||' '||st.last_name FROM enrollments e JOIN students st ON st.id=e.student_id
			WHERE e.section_id=? AND e.status='waitlisted' AND e.student_id<>? ORDER BY e.waitlist_position,e.id`, r.section, id)
		if err != nil {
			return w, err
		}
		var waiting []promoted
		for next.Next() {
			var p promoted
			if err = next.Scan(&p.EnrolmentID, &p.StudentID, &p.Name); err != nil {
				next.Close()
				return w, err
			}
			p.Note = r.name
			waiting = append(waiting, p)
		}
		next.Close()
		for _, p := range waiting {
			if free <= 0 {
				break
			}
			if clashWith(c.DB, p.StudentID, f, r.section) == "" && clashWith(c.DB, p.StudentID, f) == "" {
				w.promotions = append(w.promotions, p)
				free--
			}
		}
	}
	err = c.DB.QueryRow(`SELECT count(*) FROM student_guardians WHERE student_id=? AND portal_access=1`, id).Scan(&w.guardians)
	return w, err
}

type withdrawIn struct {
	Date    string `json:"date"`
	Reason  string `json:"reason"`
	Version int64  `json:"version"` // of the student the person looked at; left out, nothing is compared
}

func (c *Ctx) withdrawInput(id int64) (withdrawIn, error) {
	var in withdrawIn
	if err := c.Decode(&in); err != nil {
		return in, err
	}
	in.Reason = strings.TrimSpace(in.Reason)
	return in, nil
}

// withdrawPreview is POST /api/students/{id}/withdraw/preview: the consequences, in the language of the request.
func (s *Server) withdrawPreview(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	w, err := c.planWithdrawal(id)
	if err != nil {
		return nil, err
	}
	enrolled, waiting := 0, 0
	for _, r := range w.rows {
		if r.state == "enrolled" {
			enrolled++
		} else {
			waiting++
		}
	}
	list := []string{
		c.Say(plural(enrolled, "enrolment is", "enrolments are")+" dropped.", plural(enrolled, "påmelding", "påmeldinger")+" meldes av."),
		c.Say(plural(waiting, "waiting-list place is", "waiting-list places are")+" removed.", plural(waiting, "ventelisteplass", "ventelisteplasser")+" fjernes."),
	}
	for _, p := range w.promotions {
		list = append(list, c.Say(fmt.Sprintf("%s moves up from the waiting list in %s.", p.Name, p.Note), fmt.Sprintf("%s flyttes opp fra ventelisten i %s.", p.Name, p.Note)))
	}
	list = append(list, c.Say("Portal access ends for "+plural(int(w.guardians), "guardian", "guardians")+".", fmt.Sprintf("Portaltilgangen opphører for %d foresatte.", w.guardians)))
	return map[string]any{"student": w.student, "enrolments": enrolled, "waiting": waiting, "guardians": w.guardians,
		"promotions": w.promotions, "consequences": list}, nil
}

// withdraw is POST /api/students/{id}/withdraw: status withdrawn with left_on, enrolments of terms that are
// not closed dropped, waiting rows removed, the freed places promoted, portal access ended.
func (s *Server) withdraw(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	in, err := c.withdrawInput(id)
	if err != nil {
		return nil, err
	}
	before, err := studentState(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	v := c.Fields()
	if _, perr := time.Parse("2006-01-02", in.Date); perr != nil {
		v.Add("date", "Give a date.", "Oppgi en dato.")
	} else if in.Date < fmt.Sprint(before["enrolledOn"]) {
		v.Add("date", "The date is before the student started.", "Datoen er før eleven begynte.")
	}
	if in.Reason == "" {
		v.Add("reason", "Give a reason.", "Oppgi en grunn.")
	} else if len(in.Reason) > 500 {
		v.Add("reason", "At most 500 characters.", "Høyst 500 tegn.")
	}
	if err = v.Err(); err != nil {
		return nil, err
	}
	w, err := c.planWithdrawal(id)
	if err != nil {
		return nil, err
	}
	var version int64
	if err = c.DB.QueryRow(`SELECT version FROM students WHERE id=?`, id).Scan(&version); err != nil {
		return nil, err
	}
	if in.Version != 0 && in.Version != version {
		return nil, changedFirst(c, "student", nil)
	}
	now := formatMoment(c.Now())
	sections := map[int64]bool{}
	for _, r := range w.rows {
		if _, err = c.DB.Exec(`UPDATE enrollments SET status='dropped',waitlist_position=NULL,dropped_at=?,version=version+1 WHERE id=?`, now, r.id); err != nil {
			return nil, err
		}
		if err = c.event(r.id, "withdrawn", in.Reason); err != nil {
			return nil, err
		}
		if err = recount(c.DB, r.section); err != nil {
			return nil, err
		}
		if r.state == "enrolled" {
			sections[r.section] = true
		}
	}
	promotions := []promoted{}
	for _, r := range w.rows {
		if !sections[r.section] {
			continue
		}
		delete(sections, r.section)
		p, err := c.promote(r.section)
		if err != nil {
			return nil, err
		}
		promotions = append(promotions, p...)
	}
	if _, err = c.DB.Exec(`UPDATE students SET status='withdrawn',left_on=?,version=version+1 WHERE id=?`, in.Date, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE student_guardians SET portal_access=0 WHERE student_id=?`, id); err != nil {
		return nil, err
	}
	after, err := studentState(c.DB, id)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("student.withdraw", "student", id, "Withdrawn: "+w.student+" ("+in.Reason+")", diff(before, after)); err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "status": "withdrawn", "promoted": promotions}, nil
}
