package main

import (
	"database/sql"
	"fmt"
	"strings"
	"time"
	"unicode/utf8"
)

// Terms (5.5): the status steps by hand, the close status and the close itself. Closing completes the
// enrolments, keeps the final marks and writes a draft report card per student (or a published one).

type termRow struct {
	id, version      int64
	name, status     string
	startsOn, endsOn string
}

func loadTerm(db DB, id int64) (termRow, error) {
	t := termRow{id: id}
	err := db.QueryRow(`SELECT name,status,version,starts_on,ends_on FROM terms WHERE id=?`, id).Scan(&t.name, &t.status, &t.version, &t.startsOn, &t.endsOn)
	return t, err
}

type termStatusIn struct {
	Status  string `json:"status"`
	Version int64  `json:"version"`
}

var nextTermStatus = map[string]string{"planned": "open", "open": "grading"}

// termStatus is POST /api/terms/{id}/status: planned -> open -> grading, one step at a time.
func (s *Server) termStatus(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	t, err := loadTerm(c.DB, id)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	var in termStatusIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if in.Version != t.version {
		return nil, conflictOf(c, "term", map[string]any{"id": t.id, "status": t.status, "version": t.version})
	}
	if t.status == "closed" {
		return nil, c.Fail(409, "termClosed", "A closed term never changes.", "Et avsluttet termin endres aldri.")
	}
	if nextTermStatus[t.status] != in.Status {
		return nil, c.Fail(409, "invalidTransition", fmt.Sprintf("A term goes from %s to %s only.", t.status, nextTermStatus[t.status]),
			fmt.Sprintf("En termin går bare fra %s til %s.", t.status, nextTermStatus[t.status]))
	}
	if _, err = c.DB.Exec(`UPDATE terms SET status=?,version=version+1 WHERE id=?`, in.Status, id); err != nil {
		return nil, err
	}
	if err = c.Audit("term.status", "term", id, fmt.Sprintf("%s: %s to %s", t.name, t.status, in.Status), map[string]any{"from": t.status, "to": in.Status}); err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "name": t.name, "status": in.Status, "version": t.version + 1}, nil
}

type blocker struct {
	ID          int64  `json:"sectionId"`
	Name        string `json:"name"`
	GradeStatus string `json:"gradeStatus"`
	YearLevel   int    `json:"yearLevel"`
}

// closeBlockers lists the sections of the term that are not approved yet (cancelled ones do not count).
func closeBlockers(db DB, term int64) ([]blocker, error) {
	rows, err := db.Query(`SELECT s.id,s.name,s.grade_status,c.year_level FROM sections s
		JOIN courses c ON c.id=s.course_id
		WHERE s.term_id=? AND s.status<>'cancelled' AND s.grade_status<>'approved' ORDER BY s.name,s.id`, term)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []blocker{}
	for rows.Next() {
		var b blocker
		if err = rows.Scan(&b.ID, &b.Name, &b.GradeStatus, &b.YearLevel); err != nil {
			return nil, err
		}
		out = append(out, b)
	}
	return out, rows.Err()
}

// closeStatus is GET /api/terms/{id}/close-status: sections per year level and status, the blockers, and
// the numbers the close would produce.
func (s *Server) closeStatus(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	t, err := loadTerm(c.DB, id)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT c.year_level,s.grade_status,count(*) FROM sections s
		JOIN courses c ON c.id=s.course_id
		WHERE s.term_id=? AND s.status<>'cancelled' GROUP BY 1,2 ORDER BY 1`, id)
	if err != nil {
		return nil, err
	}
	byYear := map[int]map[string]any{}
	years := []map[string]any{}
	total := 0
	for rows.Next() {
		var y, n int
		var st string
		if err = rows.Scan(&y, &st, &n); err != nil {
			rows.Close()
			return nil, err
		}
		if byYear[y] == nil {
			byYear[y] = map[string]any{"yearLevel": y, "open": 0, "submitted": 0, "returned": 0, "approved": 0}
			years = append(years, byYear[y])
		}
		byYear[y][st] = n
		total += n
	}
	rows.Close()
	blockers, err := closeBlockers(c.DB, id)
	if err != nil {
		return nil, err
	}
	var enrolments, students int
	_ = c.DB.QueryRow(`SELECT count(*),count(DISTINCT e.student_id) FROM enrollments e JOIN sections s ON s.id=e.section_id
		WHERE s.term_id=? AND s.status<>'cancelled' AND e.status IN ('enrolled','completed')`, id).Scan(&enrolments, &students)
	var cards int
	_ = c.DB.QueryRow(`SELECT count(*) FROM report_cards WHERE term_id=?`, id).Scan(&cards)
	return map[string]any{"termId": id, "name": t.name, "status": t.status, "version": t.version, "sections": total,
		"years": years, "blockers": blockers, "ready": t.status == "grading" && len(blockers) == 0,
		"enrolments": enrolments, "students": students, "cards": cards}, nil
}

type closeIn struct {
	IssuedOn  string `json:"issuedOn"`
	Signatory string `json:"signatory"`
	Publish   bool   `json:"publish"`
	Version   int64  `json:"version"`
}

// termClose is POST /api/terms/{id}/close.
func (s *Server) termClose(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	t, err := loadTerm(c.DB, id)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	var in closeIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	f := c.Fields()
	if _, perr := time.Parse("2006-01-02", in.IssuedOn); perr != nil {
		f.Add("issuedOn", "Enter the issue date.", "Skriv inn utstedelsesdato.")
	}
	in.Signatory = strings.TrimSpace(in.Signatory)
	if in.Signatory == "" || utf8.RuneCountInString(in.Signatory) > 120 {
		f.Add("signatory", "Enter who signs the report cards (up to 120 characters).", "Skriv inn hvem som signerer vitnemålene (opptil 120 tegn).")
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	if t.status == "closed" {
		return nil, c.Fail(409, "termClosed", "This term is already closed.", "Terminen er allerede avsluttet.")
	}
	if t.status != "grading" {
		return nil, c.Fail(409, "termNotGrading", "Only a term in grading can be closed.", "Bare en termin i karaktersetting kan avsluttes.")
	}
	blockers, err := closeBlockers(c.DB, id)
	if err != nil {
		return nil, err
	}
	if len(blockers) > 0 {
		p := c.Fail(409, "sectionsNotApproved", fmt.Sprintf("%d sections are not approved yet.", len(blockers)), fmt.Sprintf("%d seksjoner er ikke godkjent ennå.", len(blockers)))
		p.Current = map[string]any{"sections": blockers}
		return nil, p
	}
	res, err := c.DB.Exec(`UPDATE enrollments SET status='completed',version=version+1 WHERE status='enrolled'
		AND section_id IN (SELECT id FROM sections WHERE term_id=? AND status<>'cancelled')`, id)
	if err != nil {
		return nil, err
	}
	completed, _ := res.RowsAffected()
	status, published := "draft", any(nil)
	if in.Publish {
		status, published = "published", c.Now().UTC().Format(time.RFC3339)
	}
	res, err = c.DB.Exec(`INSERT INTO report_cards(student_id,term_id,status,issued_on,signatory,published_at,lessons_total,absent_days,absent_lessons,excused_lessons,late_lessons)
		SELECT st.id,?,?,?,?,?,
		 (SELECT count(*) FROM attendance_marks m WHERE m.student_id=st.id AND m.date BETWEEN ? AND ?),
		 (SELECT count(*) FROM student_days d WHERE d.student_id=st.id AND d.date BETWEEN ? AND ? AND d.marks>0 AND d.absent+d.excused=d.marks),
		 (SELECT count(*) FROM attendance_marks m WHERE m.student_id=st.id AND m.date BETWEEN ? AND ? AND m.status='absent'),
		 (SELECT count(*) FROM attendance_marks m WHERE m.student_id=st.id AND m.date BETWEEN ? AND ? AND m.status='excused'),
		 (SELECT count(*) FROM attendance_marks m WHERE m.student_id=st.id AND m.date BETWEEN ? AND ? AND m.status='late')
		FROM students st WHERE st.id IN (SELECT e.student_id FROM enrollments e JOIN sections s ON s.id=e.section_id
		 WHERE s.term_id=? AND s.status<>'cancelled' AND e.status='completed') ORDER BY st.id`,
		id, status, in.IssuedOn, in.Signatory, published, t.startsOn, t.endsOn, t.startsOn, t.endsOn, t.startsOn, t.endsOn,
		t.startsOn, t.endsOn, t.startsOn, t.endsOn, id)
	if err != nil {
		return nil, err
	}
	cards, _ := res.RowsAffected()
	if _, err = c.DB.Exec(`INSERT INTO report_card_lines(report_card_id,course_code,course_title,teacher_name,percent_bp,mark,credits,comment,position)
		SELECT rc.id,c.code,c.title,
		 COALESCE((SELECT st.first_name||' '||st.last_name FROM section_teachers x JOIN staff st ON st.id=x.staff_id WHERE x.section_id=s.id ORDER BY x.role,st.id LIMIT 1),''),
		 e.final_percent_bp,COALESCE(e.final_mark,''),c.credits,e.final_comment,
		 ROW_NUMBER() OVER (PARTITION BY rc.id ORDER BY c.title,s.id)-1
		FROM report_cards rc JOIN enrollments e ON e.student_id=rc.student_id JOIN sections s ON s.id=e.section_id AND s.term_id=rc.term_id
		JOIN courses c ON c.id=s.course_id
		WHERE rc.term_id=? AND e.status='completed' AND s.status<>'cancelled'`, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE sections SET status='closed',version=version+1 WHERE term_id=? AND status NOT IN ('cancelled','closed')`, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE terms SET status='closed',version=version+1 WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.Audit("term.close", "term", id, fmt.Sprintf("%s closed: %d enrolments completed, %d report cards", t.name, completed, cards),
		map[string]any{"enrolments": completed, "cards": cards, "published": in.Publish}); err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "name": t.name, "status": "closed", "version": t.version + 1, "enrolmentsCompleted": completed,
		"cards": cards, "published": in.Publish}, nil
}
