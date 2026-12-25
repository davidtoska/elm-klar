package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strconv"
)

// The enrolment rules of plan 5.4. One function decides; the handlers in roster.go apply.

// Reasons a verdict can carry. level and prerequisite can be overridden; the others cannot.
const (
	reasonLevel        = "level"
	reasonPrerequisite = "prerequisite"
	reasonClash        = "clash"
	reasonDuplicate    = "duplicate"
	reasonClosed       = "closed"
	reasonInactive     = "inactive"
)

// verdict is the answer for one student and one section: enrol, wait (at position) or blocked.
type verdict struct {
	StudentID   int64    `json:"studentId"`
	Name        string   `json:"name"`
	Outcome     string   `json:"outcome"`
	Position    int64    `json:"position,omitempty"`
	Reasons     []string `json:"reasons"`
	Messages    []string `json:"messages"`
	Overridable bool     `json:"overridable"`
	// The roster editor's extra columns, filled by GET .../eligible only.
	Number  string `json:"number,omitempty"`
	GroupID int64  `json:"groupId,omitempty"`
	Group   string `json:"group,omitempty"`
	Load    int64  `json:"load"`
}

// sectionFacts is what the rules need to know about a section.
type sectionFacts struct {
	id, courseID, termID, capacity, enrolled, waiting, version int64
	year                                                       int64
	block, status, termStatus, name                            string
}

func loadSection(db DB, id int64) (sectionFacts, error) {
	f := sectionFacts{id: id}
	err := db.QueryRow(`SELECT s.course_id,s.term_id,s.capacity,s.enrolled_count,s.waitlist_count,s.version,c.year_level,s.block,s.status,t.status,s.name
		FROM sections s JOIN courses c ON c.id=s.course_id JOIN terms t ON t.id=s.term_id WHERE s.id=?`, id).
		Scan(&f.courseID, &f.termID, &f.capacity, &f.enrolled, &f.waiting, &f.version, &f.year, &f.block, &f.status, &f.termStatus, &f.name)
	return f, err
}

// acceptsChanges: adds, moves and waiting-list changes only in a planned or open term (3.2).
func (f sectionFacts) acceptsChanges() bool {
	return (f.termStatus == "planned" || f.termStatus == "open") && (f.status == "planned" || f.status == "open")
}

// clashWith names the student's enrolled section of the term that meets when this one does,
// or "" when there is none. Until the meetings of S8 exist, two sections meet at the same time
// exactly when they share a block (the block grid of 3.4 is the same in every term).
func clashWith(db DB, student int64, f sectionFacts, except ...int64) string {
	var name string
	var skip int64 // a section that does not count: the one a move leaves
	if len(except) > 0 {
		skip = except[0]
	}
	err := db.QueryRow(`SELECT s.name FROM enrollments e JOIN sections s ON s.id=e.section_id
		WHERE e.student_id=? AND e.status='enrolled' AND s.term_id=? AND s.block=? AND s.id<>? AND s.id<>? ORDER BY s.name LIMIT 1`,
		student, f.termID, f.block, f.id, skip).Scan(&name)
	if err != nil {
		return ""
	}
	return name
}

// checkEnrolment is the one rule function of 5.4.
func checkEnrolment(c *Ctx, student int64, f sectionFacts) (verdict, error) {
	v := verdict{StudentID: student, Reasons: []string{}, Messages: []string{}}
	var first, last, status string
	var year int64
	err := c.DB.QueryRow(`SELECT first_name,last_name,status,year_level FROM students WHERE id=?`, student).Scan(&first, &last, &status, &year)
	if errors.Is(err, sql.ErrNoRows) {
		return v, c.NotFound()
	}
	if err != nil {
		return v, err
	}
	v.Name = first + " " + last
	add := func(reason, en, nb string) {
		v.Reasons = append(v.Reasons, reason)
		v.Messages = append(v.Messages, c.Say(en, nb))
	}
	if status != "active" {
		add(reasonInactive, "The student is not active.", "Eleven er ikke aktiv.")
	}
	if !f.acceptsChanges() {
		add(reasonClosed, "The term or the section does not take enrolments.", "Terminen eller gruppen tar ikke imot påmeldinger.")
	}
	if year != f.year {
		add(reasonLevel, fmt.Sprintf("The student is in Year %d; the course is for Year %d.", year, f.year),
			fmt.Sprintf("Eleven går i %d. trinn; faget er for %d. trinn.", year, f.year))
	}
	var dup string
	if c.DB.QueryRow(`SELECT s.name FROM enrollments e JOIN sections s ON s.id=e.section_id
		WHERE e.student_id=? AND s.course_id=? AND s.term_id=? AND e.status IN ('enrolled','waitlisted') LIMIT 1`,
		student, f.courseID, f.termID).Scan(&dup) == nil {
		add(reasonDuplicate, "Already in "+dup+".", "Allerede i "+dup+".")
	}
	if other := clashWith(c.DB, student, f); other != "" {
		add(reasonClash, "Clashes with "+other+".", "Kolliderer med "+other+".")
	}
	missing, err := missingPrerequisites(c.DB, student, f)
	if err != nil {
		return v, err
	}
	for _, m := range missing {
		add(reasonPrerequisite, "Needs "+m+".", "Krever "+m+".")
	}
	v.Overridable = len(v.Reasons) > 0
	for _, r := range v.Reasons {
		if r != reasonLevel && r != reasonPrerequisite {
			v.Overridable = false
		}
	}
	switch {
	case len(v.Reasons) > 0:
		v.Outcome = "blocked"
	case f.enrolled >= f.capacity:
		v.Outcome = "wait"
		v.Position = f.waiting + 1
	default:
		v.Outcome = "enrol"
	}
	return v, nil
}

// missingPrerequisites lists "COURSE with mark n" for each rule the student does not meet: a
// completed enrolment with a mark at or above the minimum (IV never counts), or, when the rule
// allows it, a current enrolment in the same term.
func missingPrerequisites(db DB, student int64, f sectionFacts) ([]string, error) {
	rows, err := db.Query(`SELECT p.requires_course_id,p.min_mark,p.allow_concurrent,c.code FROM course_prerequisites p
		JOIN courses c ON c.id=p.requires_course_id WHERE p.course_id=? ORDER BY c.code`, f.courseID)
	if err != nil {
		return nil, err
	}
	type rule struct {
		course, min int64
		concurrent  bool
		code        string
	}
	var rules []rule
	for rows.Next() {
		var r rule
		if err := rows.Scan(&r.course, &r.min, &r.concurrent, &r.code); err != nil {
			rows.Close()
			return nil, err
		}
		rules = append(rules, r)
	}
	rows.Close()
	var out []string
	for _, r := range rules {
		var n int
		_ = db.QueryRow(`SELECT count(*) FROM enrollments e JOIN sections s ON s.id=e.section_id
			WHERE e.student_id=? AND s.course_id=? AND e.status='completed' AND e.final_mark<>'IV' AND CAST(e.final_mark AS INTEGER)>=?`,
			student, r.course, r.min).Scan(&n)
		if n == 0 && r.concurrent {
			_ = db.QueryRow(`SELECT count(*) FROM enrollments e JOIN sections s ON s.id=e.section_id
				WHERE e.student_id=? AND s.course_id=? AND s.term_id=? AND e.status='enrolled'`, student, r.course, f.termID).Scan(&n)
		}
		if n == 0 {
			out = append(out, r.code+" ("+strconv.FormatInt(r.min, 10)+")")
		}
	}
	return out, nil
}

// event writes one enrolment event.
func (c *Ctx) event(enrolment int64, kind, note string) error {
	var actor any
	if c.User != nil {
		actor = c.User.ID
	}
	_, err := c.DB.Exec(`INSERT INTO enrollment_events(enrollment_id,at,kind,actor_id,note) VALUES(?,?,?,?,?)`,
		enrolment, formatMoment(c.Now()), kind, actor, note)
	return err
}

// recount keeps sections.enrolled_count and waitlist_count equal to the rows (3.2), and
// renumbers the waiting list 1..n in its order.
func recount(db DB, section int64) error {
	rows, err := db.Query(`SELECT id FROM enrollments WHERE section_id=? AND status='waitlisted' ORDER BY waitlist_position, id`, section)
	if err != nil {
		return err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	rows.Close()
	for i, id := range ids {
		if _, err := db.Exec(`UPDATE enrollments SET waitlist_position=? WHERE id=? AND waitlist_position IS NOT ?`, i+1, id, i+1); err != nil {
			return err
		}
	}
	_, err = db.Exec(`UPDATE sections SET
		enrolled_count=(SELECT count(*) FROM enrollments WHERE section_id=sections.id AND status IN ('enrolled','completed')),
		waitlist_count=(SELECT count(*) FROM enrollments WHERE section_id=sections.id AND status='waitlisted') WHERE id=?`, section)
	return err
}

// enrol puts the student in the section, or on its waiting list when it is full. A dropped row
// of the same pair is used again (3.2). override is the reason given for a level or prerequisite
// rule; empty when none was needed.
func (c *Ctx) enrol(student int64, f sectionFacts, outcome, override string) (int64, error) {
	status, kind := "enrolled", "enrolled"
	var position any
	if outcome == "wait" {
		status, kind = "waitlisted", "waitlisted"
		position = f.waiting + 1
	}
	var reason any
	if override != "" {
		reason = override
	}
	now := formatMoment(c.Now())
	var id int64
	err := c.DB.QueryRow(`SELECT id FROM enrollments WHERE section_id=? AND student_id=?`, f.id, student).Scan(&id)
	switch {
	case errors.Is(err, sql.ErrNoRows):
		res, err := c.DB.Exec(`INSERT INTO enrollments(section_id,student_id,status,waitlist_position,enrolled_at,override_reason) VALUES(?,?,?,?,?,?)`,
			f.id, student, status, position, now, reason)
		if err != nil {
			return 0, err
		}
		id, _ = res.LastInsertId()
	case err != nil:
		return 0, err
	default:
		if _, err := c.DB.Exec(`UPDATE enrollments SET status=?,waitlist_position=?,enrolled_at=?,dropped_at=NULL,override_reason=?,version=version+1 WHERE id=?`,
			status, position, now, reason, id); err != nil {
			return 0, err
		}
	}
	if err := c.event(id, kind, ""); err != nil {
		return 0, err
	}
	if override != "" {
		if err := c.event(id, "override", override); err != nil {
			return 0, err
		}
	}
	return id, recount(c.DB, f.id)
}

// promoted is one row of what a promotion did, for the answer and the confirm text.
type promoted struct {
	EnrolmentID int64  `json:"enrolmentId"`
	StudentID   int64  `json:"studentId"`
	Name        string `json:"name"`
	Skipped     bool   `json:"skipped"`
	Note        string `json:"note"`
}

// promote fills free places from the waiting list in position order. A student who now clashes
// is skipped with an event and keeps the position (5.4). The list is never nil: it goes into the answer.
func (c *Ctx) promote(section int64) ([]promoted, error) {
	f, err := loadSection(c.DB, section)
	if err != nil {
		return nil, err
	}
	free := f.capacity - f.enrolled
	if free <= 0 {
		return []promoted{}, nil
	}
	rows, err := c.DB.Query(`SELECT e.id,e.student_id,st.first_name||' '||st.last_name FROM enrollments e JOIN students st ON st.id=e.student_id
		WHERE e.section_id=? AND e.status='waitlisted' ORDER BY e.waitlist_position, e.id`, section)
	if err != nil {
		return nil, err
	}
	var waiting []promoted
	for rows.Next() {
		var p promoted
		if err := rows.Scan(&p.EnrolmentID, &p.StudentID, &p.Name); err != nil {
			rows.Close()
			return nil, err
		}
		waiting = append(waiting, p)
	}
	rows.Close()
	out := []promoted{}
	for _, p := range waiting {
		if free == 0 {
			break
		}
		if other := clashWith(c.DB, p.StudentID, f); other != "" {
			p.Skipped, p.Note = true, c.Say("Skipped: clashes with "+other+".", "Hoppet over: kolliderer med "+other+".")
			if err := c.event(p.EnrolmentID, "skipped", p.Note); err != nil {
				return nil, err
			}
			out = append(out, p)
			continue
		}
		if _, err := c.DB.Exec(`UPDATE enrollments SET status='enrolled',waitlist_position=NULL,enrolled_at=?,version=version+1 WHERE id=?`,
			formatMoment(c.Now()), p.EnrolmentID); err != nil {
			return nil, err
		}
		p.Note = c.Say("Promoted from the waiting list.", "Flyttet opp fra ventelisten.")
		if err := c.event(p.EnrolmentID, "promoted", p.Note); err != nil {
			return nil, err
		}
		out = append(out, p)
		free--
		if err := notifyRole(c.DB, c.Now(), roleRegistrar, "waitingListPromotion", "Promoted: "+p.Name,
			p.Name+" moved from the waiting list of "+f.name+".", fmt.Sprintf("/sections/%d", section)); err != nil {
			return nil, err
		}
	}
	return out, recount(c.DB, section)
}

// termClosed is the 409 of 3.2 for a change in a closed term.
func termClosed(c *Ctx) error {
	return c.Fail(409, "termClosed", "The term is closed. Nothing can change in it.", "Terminen er avsluttet. Ingenting kan endres i den.")
}
