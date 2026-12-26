package main

import (
	"database/sql"
	"fmt"
	"strings"
	"time"
)

// Registers (S12, 5.1): the day's lessons with their state, the register of one lesson, and
// the start page of a teacher. Counters on lessons and student_days are rewritten in the same
// transaction as the marks.

const maxMissingDays = 92

var markStatuses = []string{"present", "absent", "late", "excused", "activity"}

// visibleLessons narrows a lessons query ("l" is the alias) to what the user may see: the office
// sees all; a teacher the lessons of sections they teach, own lessons and the ones they cover.
func (c *Ctx) visibleLessons() (string, []any) {
	if c.User.Role == roleTeacher {
		return ` AND (l.teacher_id=? OR l.substitute_id=? OR l.section_id IN (SELECT section_id FROM section_teachers WHERE staff_id=?))`,
			[]any{c.User.StaffID, c.User.StaffID, c.User.StaffID}
	}
	return "", nil
}

// coversLesson: lessons.substitute_id is the user's staff id.
func (c *Ctx) coversLesson(l lessonRow) bool {
	return c.User.StaffID != 0 && l.SubstituteID != nil && *l.SubstituteID == c.User.StaffID
}

// ownsLesson is the per-record rule of attendance.read and attendance.take for a teacher.
func (c *Ctx) ownsLesson(l lessonRow) bool {
	if c.User.Can("attendance.amend") {
		return true
	}
	if c.User.StaffID == 0 {
		return false
	}
	return c.coversLesson(l) || (l.TeacherID != nil && *l.TeacherID == c.User.StaffID) || c.teachesSection(l.SectionID)
}

// notYourLesson refuses the register of a lesson that ownsLesson does not give: the role is right, the lesson is not.
func (c *Ctx) notYourLesson() error {
	return c.Fail(403, "forbidden", "This lesson is not yours. Its register is for the teachers of the section, the substitute and the office.",
		"Denne timen er ikke din. Fraværslisten er for lærerne i gruppen, vikaren og kontoret.")
}

// dayLesson is a lesson of the day with its register state and counters.
type dayLesson struct {
	lessonRow
	State   string `json:"state"` // taken, missing, later, cancelled
	Present int    `json:"present"`
	Absent  int    `json:"absent"`
	Late    int    `json:"late"`
	Excused int    `json:"excused"`
}

func nowMinutes(t time.Time) int {
	l := t.In(schoolZone)
	return l.Hour()*60 + l.Minute()
}

func stateOf(l lessonRow, today string, nowMin int) string {
	switch {
	case l.Status == "cancelled":
		return "cancelled"
	case l.RegisterStatus == "taken":
		return "taken"
	case l.Date < today || (l.Date == today && l.StartsMin <= nowMin):
		return "missing"
	}
	return "later"
}

// lessonsOn lists the visible lessons of one date with state and counters.
func (c *Ctx) lessonsOn(date string) ([]dayLesson, error) {
	cond, args := c.visibleLessons()
	rows, err := c.DB.Query(lessonSelect+` WHERE l.date=?`+cond+` ORDER BY p.number,r.code,l.id`, append([]any{date}, args...)...)
	if err != nil {
		return nil, err
	}
	var lessons []lessonRow
	for rows.Next() {
		l, err := scanLesson(rows)
		if err != nil {
			rows.Close()
			return nil, err
		}
		lessons = append(lessons, l)
	}
	if err = rows.Close(); err != nil {
		return nil, err
	}
	type counts struct{ p, a, l, e int }
	byID := map[int64]counts{}
	cr, err := c.DB.Query(`SELECT id,present_count,absent_count,late_count,excused_count FROM lessons WHERE date=?`, date)
	if err != nil {
		return nil, err
	}
	for cr.Next() {
		var id int64
		var k counts
		if err = cr.Scan(&id, &k.p, &k.a, &k.l, &k.e); err != nil {
			cr.Close()
			return nil, err
		}
		byID[id] = k
	}
	if err = cr.Close(); err != nil {
		return nil, err
	}
	today, nowMin := schoolDate(c.Now()), nowMinutes(c.Now())
	out := make([]dayLesson, 0, len(lessons))
	for _, l := range lessons {
		k := byID[l.ID]
		out = append(out, dayLesson{lessonRow: l, State: stateOf(l, today, nowMin), Present: k.p, Absent: k.a, Late: k.l, Excused: k.e})
	}
	return out, nil
}

// attendanceDay answers the day's lessons and the three tiles.
func (s *Server) attendanceDay(c *Ctx) (any, error) {
	date, err := c.Date("date")
	if err != nil {
		return nil, err
	}
	if date == "" {
		date = schoolDate(c.Now())
	}
	items, err := c.lessonsOn(date)
	if err != nil {
		return nil, err
	}
	taken, missing, present, all := 0, 0, 0, 0
	for _, l := range items {
		switch l.State {
		case "taken":
			taken++
			present += l.Present + l.Late
			all += l.Present + l.Late + l.Absent + l.Excused
		case "missing":
			missing++
		}
	}
	return map[string]any{"date": date, "items": items,
		"tiles": map[string]any{"taken": taken, "missing": missing, "rateBp": rateBp(present, all), "marks": all}}, nil
}

// missingDays lists the dates in a range with at least one register missing.
func (s *Server) missingDays(c *Ctx) (any, error) {
	from, to, err := parseRange(c, maxMissingDays)
	if err != nil {
		return nil, err
	}
	cond, args := c.visibleLessons()
	today, nowMin := schoolDate(c.Now()), nowMinutes(c.Now())
	q := `SELECT DISTINCT l.date FROM lessons l JOIN periods p ON p.id=l.period_id
		WHERE l.date BETWEEN ? AND ? AND l.register_status='none' AND l.status<>'cancelled'
		AND (l.date<? OR (l.date=? AND p.starts_min<=?))` + cond + ` ORDER BY l.date`
	rows, err := c.DB.Query(q, append([]any{from, to, today, today, nowMin}, args...)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	days := []string{}
	for rows.Next() {
		var d string
		if err = rows.Scan(&d); err != nil {
			return nil, err
		}
		days = append(days, d)
	}
	return map[string]any{"from": from, "to": to, "days": days}, rows.Err()
}

// myDay is the start page of a teacher: today's lessons, or the latest school day's when
// today has none (a weekend or a holiday).
func (s *Server) myDay(c *Ctx) (any, error) {
	if err := c.Require("attendance.read"); err != nil {
		return nil, err
	}
	today := schoolDate(c.Now())
	mine := ` AND (l.teacher_id=? OR l.substitute_id=? OR l.section_id IN (SELECT section_id FROM section_teachers WHERE staff_id=?))`
	args := []any{c.User.StaffID, c.User.StaffID, c.User.StaffID}
	date := today
	var n int
	if err := c.DB.QueryRow(`SELECT count(*) FROM lessons l WHERE l.date=? AND l.status<>'cancelled'`+mine, append([]any{today}, args...)...).Scan(&n); err != nil {
		return nil, err
	}
	if n == 0 {
		var d sql.NullString
		if err := c.DB.QueryRow(`SELECT MAX(l.date) FROM lessons l WHERE l.date<? AND l.status<>'cancelled'`+mine, append([]any{today}, args...)...).Scan(&d); err != nil {
			return nil, err
		}
		if d.Valid {
			date = d.String
		}
	}
	all, err := c.lessonsOn(date)
	if err != nil {
		return nil, err
	}
	items := []dayLesson{}
	for _, l := range all {
		if l.State != "cancelled" && (c.User.Role == roleTeacher || c.ownsLesson(l.lessonRow)) {
			items = append(items, l)
		}
	}
	returned := []map[string]any{}
	if c.User.Role == roleTeacher {
		rows, err := c.DB.Query(`SELECT s.id,s.name,s.grade_note FROM sections s JOIN terms t ON t.id=s.term_id
			WHERE t.status='grading' AND s.status<>'cancelled' AND s.grade_status='returned' AND s.id IN (SELECT section_id FROM section_teachers WHERE staff_id=?) ORDER BY s.name`, c.User.StaffID)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var id int64
			var name, note string
			if err = rows.Scan(&id, &name, &note); err == nil {
				returned = append(returned, map[string]any{"sectionId": id, "name": name, "note": note})
			}
		}
		rows.Close()
	}
	toGrade, homeroom := []map[string]any{}, []map[string]any{}
	if c.User.Role == roleTeacher {
		term := currentTermID(c.DB, today)
		var err error
		if toGrade, err = c.toGrade(today, term); err != nil {
			return nil, err
		}
		if homeroom, err = c.homeroomCard(today, term); err != nil {
			return nil, err
		}
	}
	return map[string]any{"date": date, "today": date == today, "items": items, "returned": returned, "toGrade": toGrade, "homeroom": homeroom}, nil
}

// registersMissing counts the lessons of the day whose period has started and that have no register.
func (c *Ctx) registersMissing() (int, error) {
	cond, args := c.visibleLessons()
	today := schoolDate(c.Now())
	var n int
	err := c.DB.QueryRow(`SELECT count(*) FROM lessons l JOIN periods p ON p.id=l.period_id
		WHERE l.date=? AND l.register_status='none' AND l.status<>'cancelled' AND p.starts_min<=?`+cond,
		append([]any{today, nowMinutes(c.Now())}, args...)...).Scan(&n)
	return n, err
}

// ---- the register ----

type registerRow struct {
	StudentID   int64  `json:"studentId"`
	Name        string `json:"name"`
	Number      string `json:"number"`
	Medical     bool   `json:"medical"`
	Status      string `json:"status"`
	MinutesLate *int   `json:"minutesLate"`
	Note        string `json:"note"`
	NoticeID    *int64 `json:"noticeId"`
	Stored      bool   `json:"stored"`
}

// registerRows are the enrolled students in name order with their marks, or the defaults of a
// register not taken: present, except where a notice covers the date (excused, with the reason). Closing the
// term completes the enrolments; the lessons that are left still have their students.
func (c *Ctx) registerRows(l lessonRow) ([]registerRow, error) {
	rows, err := c.DB.Query(`SELECT st.id,st.first_name||' '||st.last_name,st.number,st.medical_note<>'',
		COALESCE(m.status,''),m.minutes_late,COALESCE(m.note,''),m.excused_by_notice_id,
		(SELECT n.id FROM absence_notices n WHERE n.student_id=st.id AND n.from_date<=? AND n.to_date>=? ORDER BY n.id LIMIT 1),
		(SELECT n.reason FROM absence_notices n WHERE n.student_id=st.id AND n.from_date<=? AND n.to_date>=? ORDER BY n.id LIMIT 1)
		FROM enrollments e JOIN students st ON st.id=e.student_id
		LEFT JOIN attendance_marks m ON m.lesson_id=? AND m.student_id=st.id
		WHERE e.section_id=? AND e.status IN ('enrolled','completed') ORDER BY st.last_name,st.first_name,st.id`,
		l.Date, l.Date, l.Date, l.Date, l.ID, l.SectionID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []registerRow{}
	for rows.Next() {
		var r registerRow
		var minutes, byNotice, notice sql.NullInt64
		var reason sql.NullString
		if err = rows.Scan(&r.StudentID, &r.Name, &r.Number, &r.Medical, &r.Status, &minutes, &r.Note, &byNotice, &notice, &reason); err != nil {
			return nil, err
		}
		r.Stored = r.Status != ""
		if minutes.Valid {
			v := int(minutes.Int64)
			r.MinutesLate = &v
		}
		// The notice that covers the date goes with a stored row too, so "All present" leaves it alone.
		r.NoticeID = ptr(notice)
		if byNotice.Valid {
			r.NoticeID = ptr(byNotice)
		}
		if !r.Stored {
			r.Status = "present"
			if notice.Valid {
				r.Status, r.Note = "excused", c.noticeReasonName(reason.String)
			}
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

// registerRules says whether the user may change this register now, and why not.
func (c *Ctx) registerRules(l lessonRow) (ok bool, code, reason string) {
	today := schoolDate(c.Now())
	switch {
	case l.Status == "cancelled":
		return false, "lessonCancelled", c.Say("The lesson is cancelled.", "Timen er avlyst.")
	case l.Date > today:
		return false, "lessonNotStarted", c.Say("The lesson has not started.", "Timen har ikke begynt.")
	}
	a, _ := time.Parse("2006-01-02", l.Date)
	b, _ := time.Parse("2006-01-02", today)
	var lock int
	_ = c.DB.QueryRow(`SELECT register_lock_days FROM school_settings WHERE id=1`).Scan(&lock)
	if int(b.Sub(a).Hours()/24) > lock && !c.User.Can("attendance.amend") {
		return false, "registerLocked", c.Say(fmt.Sprintf("The register is locked after %d days. The office can change it.", lock),
			fmt.Sprintf("Fraværslisten er låst etter %d dager. Kontoret kan endre den.", lock))
	}
	return true, "", ""
}

func (s *Server) registerGet(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	l, err := c.loadLesson(id)
	if err != nil {
		return nil, err
	}
	if !c.ownsLesson(l) {
		return nil, c.notYourLesson()
	}
	rows, err := c.registerRows(l)
	if err != nil {
		return nil, err
	}
	can := c.User.Can("attendance.take") && c.ownsLesson(l)
	ok, code, reason := c.registerRules(l)
	var takenBy, takenAt sql.NullString
	_ = c.DB.QueryRow(`SELECT COALESCE((SELECT name FROM users WHERE id=taken_by),''),COALESCE(taken_at,'') FROM lessons WHERE id=?`, id).Scan(&takenBy, &takenAt)
	return map[string]any{"lesson": l, "rows": rows, "canTake": can && ok, "lockCode": code, "lockReason": reason,
		"takenBy": takenBy.String, "takenAt": takenAt.String}, nil
}

type markIn struct {
	StudentID   int64  `json:"studentId"`
	Status      string `json:"status"`
	MinutesLate *int   `json:"minutesLate"`
	Note        string `json:"note"`
}

type registerIn struct {
	Version int64    `json:"version"`
	Marks   []markIn `json:"marks"`
}

func (s *Server) registerPut(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in registerIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	l, err := c.loadLesson(id)
	if err != nil {
		return nil, err
	}
	if !c.ownsLesson(l) {
		return nil, c.notYourLesson()
	}
	if ok, code, reason := c.registerRules(l); !ok {
		status := 409
		if code == "lessonCancelled" {
			status = 422
		}
		return nil, c.Fail(status, code, reason, reason)
	}
	if in.Version < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	enrolled, err := c.registerRows(l)
	if err != nil {
		return nil, err
	}
	f := c.Fields()
	known := map[int64]string{}
	for _, r := range enrolled {
		known[r.StudentID] = r.Name
	}
	seen := map[int64]bool{}
	for i, m := range in.Marks {
		key := fmt.Sprintf("marks.%d", i)
		if _, ok := known[m.StudentID]; !ok {
			f.Add(key+".studentId", fmt.Sprintf("Student %d is not enrolled in this section.", m.StudentID), fmt.Sprintf("Elev %d er ikke i dette kurset.", m.StudentID))
			continue
		}
		seen[m.StudentID] = true
		valid := false
		for _, st := range markStatuses {
			valid = valid || st == m.Status
		}
		if !valid {
			f.Add(key+".status", "Unknown status.", "Ukjent status.")
		}
		if m.MinutesLate != nil && (m.Status != "late" || *m.MinutesLate < 0 || *m.MinutesLate > 45) {
			f.Add(key+".minutesLate", "Minutes are for a late student only, 0 to 45.", "Minutter gjelder bare for sen elev, 0 til 45.")
		}
		if len(m.Note) > 200 {
			f.Add(key+".note", "At most 200 characters.", "Høyst 200 tegn.")
		}
	}
	for sid, name := range known {
		if !seen[sid] {
			f.Add("marks", name+" is missing from the register.", name+" mangler i fraværslisten.")
		}
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE lessons SET version=version+1 WHERE id=? AND version=?`, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		now, err := c.loadLesson(id)
		if err != nil {
			return nil, err
		}
		return nil, conflictOf(c, "register", now)
	}
	students := make([]any, 0, len(in.Marks))
	for _, m := range in.Marks {
		var minutes any
		if m.MinutesLate != nil {
			minutes = *m.MinutesLate
		}
		note := strings.TrimSpace(m.Note)
		// A mark kept as excused by a notice keeps the link; any other change drops it.
		if _, err = c.DB.Exec(`INSERT INTO attendance_marks(lesson_id,student_id,date,status,minutes_late,note) VALUES(?,?,?,?,?,?)
			ON CONFLICT(lesson_id,student_id) DO UPDATE SET status=excluded.status,minutes_late=excluded.minutes_late,note=excluded.note,
			excused_by_notice_id=CASE WHEN excluded.status='excused' THEN excused_by_notice_id ELSE NULL END,
			batch_id=CASE WHEN excluded.status='excused' THEN batch_id ELSE NULL END,version=version+1`,
			id, m.StudentID, l.Date, m.Status, minutes, note); err != nil {
			return nil, err
		}
		students = append(students, m.StudentID)
	}
	if err = c.recountLesson(id); err != nil {
		return nil, err
	}
	if err = c.recountDays(l.Date, students); err != nil {
		return nil, err
	}
	ids := make([]int64, 0, len(in.Marks))
	for _, m := range in.Marks {
		ids = append(ids, m.StudentID)
	}
	if err = afterMarksChanged(c.DB, c.Now(), ids); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE lessons SET register_status='taken',taken_by=?,taken_at=? WHERE id=?`, c.User.ID, formatMoment(c.Now()), id); err != nil {
		return nil, err
	}
	after, err := c.loadLesson(id)
	if err != nil {
		return nil, err
	}
	var p, a, lt, e int
	_ = c.DB.QueryRow(`SELECT present_count,absent_count,late_count,excused_count FROM lessons WHERE id=?`, id).Scan(&p, &a, &lt, &e)
	summary := fmt.Sprintf("Register of %s %s saved: %d present, %d absent, %d late, %d excused", l.Section, l.Date, p, a, lt, e)
	if err = c.Audit("register.save", "lesson", id, summary, map[string]int{"present": p, "absent": a, "late": lt, "excused": e}); err != nil {
		return nil, err
	}
	return map[string]any{"lesson": after, "present": p, "absent": a, "late": lt, "excused": e}, nil
}

// recountLesson sets the four counters of a lesson from its marks (activity counts as present).
func (c *Ctx) recountLesson(id int64) error {
	_, err := c.DB.Exec(`UPDATE lessons SET
		present_count=(SELECT count(*) FROM attendance_marks WHERE lesson_id=? AND status IN ('present','activity')),
		absent_count=(SELECT count(*) FROM attendance_marks WHERE lesson_id=? AND status='absent'),
		late_count=(SELECT count(*) FROM attendance_marks WHERE lesson_id=? AND status='late'),
		excused_count=(SELECT count(*) FROM attendance_marks WHERE lesson_id=? AND status='excused') WHERE id=?`, id, id, id, id, id)
	return err
}

// recountDays rewrites student_days of the given students on one date from their marks.
func (c *Ctx) recountDays(date string, students []any) error {
	if len(students) == 0 {
		return nil
	}
	in := placeholders(len(students))
	args := append([]any{date}, students...)
	if _, err := c.DB.Exec(`DELETE FROM student_days WHERE date=? AND student_id IN (`+in+`)`, args...); err != nil {
		return err
	}
	_, err := c.DB.Exec(`INSERT INTO student_days(student_id,date,marks,absent,late,excused)
		SELECT student_id,date,count(*),sum(status='absent'),sum(status='late'),sum(status='excused') FROM attendance_marks
		WHERE date=? AND student_id IN (`+in+`) GROUP BY student_id,date`, args...)
	return err
}
