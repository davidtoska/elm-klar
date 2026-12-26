package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Absence notices (S13, 5.1). A notice documents a student's absence for a date range. Recording,
// changing or deleting one rewrites the student's marks in the same transaction: an undocumented
// `absent` mark inside a notice becomes `excused` (and remembers the notice); a mark that a notice
// no longer covers goes back to `absent`. Counters on lessons and student_days follow.

const maxNoticeDays = 30

var noticeReasons = []string{"illness", "appointment", "family", "other"}

type noticeRow struct {
	ID         int64  `json:"id"`
	Version    int64  `json:"version"`
	StudentID  int64  `json:"studentId"`
	Student    string `json:"student"`
	Number     string `json:"number"`
	Group      string `json:"group"`
	From       string `json:"from"`
	To         string `json:"to"`
	Reason     string `json:"reason"`
	Text       string `json:"text"`
	Source     string `json:"source"`
	ReportedBy string `json:"reportedBy"`
	RecordedBy string `json:"recordedBy"`
	RecordedAt int64  `json:"recordedAt"`
}

const noticeColumns = `n.id,n.version,n.student_id,s.first_name||' '||s.last_name,s.number,COALESCE(g.name,''),n.from_date,n.to_date,
	n.reason,n.text,n.source,n.reported_by,COALESCE(u.name,''),n.recorded_at`

const noticeFrom = `absence_notices n JOIN students s ON s.id=n.student_id LEFT JOIN groups g ON g.id=s.group_id LEFT JOIN users u ON u.id=n.recorded_by`

func scanNotice(row interface{ Scan(...any) error }) (noticeRow, error) {
	var n noticeRow
	var at string
	err := row.Scan(&n.ID, &n.Version, &n.StudentID, &n.Student, &n.Number, &n.Group, &n.From, &n.To, &n.Reason, &n.Text, &n.Source, &n.ReportedBy, &n.RecordedBy, &at)
	n.RecordedAt = millis(at)
	return n, err
}

func (c *Ctx) loadNotice(id int64) (noticeRow, error) {
	n, err := scanNotice(c.DB.QueryRow(`SELECT `+noticeColumns+` FROM `+noticeFrom+` WHERE n.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return n, c.NotFound()
	}
	return n, err
}

func (s *Server) noticesList(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: noticeColumns, From: noticeFrom,
		Sorts: map[string]string{"from": "n.from_date", "student": "s.sort_name", "recorded": "n.recorded_at"},
		Sort:  "from", Desc: true, Key: "n.id",
	}
	sources, err := c.Values("source", "office", "guardian")
	if err != nil {
		return nil, err
	}
	klar.In(l, "n.source", sources)
	reasons, err := c.Values("reason", noticeReasons...)
	if err != nil {
		return nil, err
	}
	klar.In(l, "n.reason", reasons)
	students, err := c.Ints("studentId")
	if err != nil {
		return nil, err
	}
	if len(students) > 0 {
		klar.In(l, "n.student_id", students)
	}
	from, err := c.Date("from")
	if err != nil {
		return nil, err
	}
	to, err := c.Date("to")
	if err != nil {
		return nil, err
	}
	if from != "" {
		l.Where("n.to_date >= ?", from)
	}
	if to != "" {
		l.Where("n.from_date <= ?", to)
	}
	c.searchPeople(l, "s.first_name", "s.last_name", "s.number")
	if c.User.Role == roleTeacher {
		groups := c.fullGroups()
		ids := make([]int64, 0, len(groups))
		for g := range groups {
			ids = append(ids, g)
		}
		if len(ids) == 0 {
			l.Where("1=0")
		} else {
			klar.In(l, "s.group_id", ids)
		}
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanNotice(rows) })
}

// noticeReasonName is the reason as a person reads it: it becomes the note of the mark it excuses.
func (c *Ctx) noticeReasonName(reason string) string {
	switch reason {
	case "illness":
		return c.Say("Illness", "Sykdom")
	case "appointment":
		return c.Say("Appointment", "Avtale")
	case "family":
		return c.Say("Family", "Familie")
	default:
		return c.Say("Other", "Annet")
	}
}

// alreadyNoticed says that a notice of the student holds every day of the range already. Reporting the
// same days again would only add a second, identical notice.
func (c *Ctx) alreadyNoticed(student int64, from, to string) (bool, error) {
	var n int
	err := c.DB.QueryRow(`SELECT count(*) FROM absence_notices WHERE student_id=? AND from_date<=? AND to_date>=?`, student, from, to).Scan(&n)
	return n > 0, err
}

func (c *Ctx) noticedField() error {
	return c.Invalid("from", "An absence is already reported for these days.", "Det er allerede meldt fravær for disse dagene.")
}

type noticeIn struct {
	Version    int64  `json:"version"`
	StudentID  int64  `json:"studentId"`
	From       string `json:"from"`
	To         string `json:"to"`
	Reason     string `json:"reason"`
	Text       string `json:"text"`
	ReportedBy string `json:"reportedBy"`
}

func (c *Ctx) validateNotice(in *noticeIn) error {
	v := c.Fields()
	in.Text, in.ReportedBy = strings.TrimSpace(in.Text), strings.TrimSpace(in.ReportedBy)
	var n int
	if in.StudentID != 0 {
		_ = c.DB.QueryRow(`SELECT count(*) FROM students WHERE id=?`, in.StudentID).Scan(&n)
	}
	if n == 0 {
		v.Add("studentId", "Choose a student.", "Velg en elev.")
	}
	a, errA := time.Parse("2006-01-02", in.From)
	b, errB := time.Parse("2006-01-02", in.To)
	if errA != nil {
		v.Add("from", "Give the first day.", "Oppgi første dag.")
	}
	if errB != nil {
		v.Add("to", "Give the last day.", "Oppgi siste dag.")
	}
	if errA == nil && errB == nil {
		switch {
		case b.Before(a):
			v.Add("to", "The last day is before the first.", "Siste dag er før første.")
		case int(b.Sub(a).Hours()/24)+1 > maxNoticeDays:
			v.Add("to", fmt.Sprintf("At most %d days in one notice.", maxNoticeDays), fmt.Sprintf("Høyst %d dager i én melding.", maxNoticeDays))
		}
	}
	known := false
	for _, r := range noticeReasons {
		known = known || r == in.Reason
	}
	if !known {
		v.Add("reason", "Choose a reason.", "Velg en grunn.")
	}
	if len([]rune(in.Text)) > 500 {
		v.Add("text", "At most 500 characters.", "Høyst 500 tegn.")
	}
	if len([]rune(in.ReportedBy)) > 120 {
		v.Add("reportedBy", "At most 120 characters.", "Høyst 120 tegn.")
	}
	return v.Err()
}

// noticeEffect counts what a notice would change: absent marks in its range that become excused,
// and, for a notice that exists, marks it excuses outside the new range that go back to absent.
func (c *Ctx) noticeEffect(id int64, in noticeIn) (excuse, restore int, err error) {
	err = c.DB.QueryRow(`SELECT count(*) FROM attendance_marks WHERE student_id=? AND status='absent' AND date BETWEEN ? AND ?`,
		in.StudentID, in.From, in.To).Scan(&excuse)
	if err != nil || id == 0 {
		return
	}
	err = c.DB.QueryRow(`SELECT count(*) FROM attendance_marks WHERE excused_by_notice_id=? AND (date<? OR date>?)`, id, in.From, in.To).Scan(&restore)
	return
}

// noticePreview is the sentence before saving: how many registers already taken will change.
func (s *Server) noticePreview(c *Ctx) (any, error) {
	var in struct {
		noticeIn
		ID int64 `json:"id"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateNotice(&in.noticeIn); err != nil {
		return nil, err
	}
	excuse, restore, err := c.noticeEffect(in.ID, in.noticeIn)
	if err != nil {
		return nil, err
	}
	return map[string]any{"excuse": excuse, "restore": restore, "marksChanged": excuse + restore}, nil
}

// reconcileNotices makes one student's marks agree with their notices and returns how many marks
// changed status. Lesson counters and student_days of what changed are rewritten.
func (c *Ctx) reconcileNotices(studentID int64) (int, error) {
	type cand struct {
		id, lesson int64
		date       string
		status     string
		link       sql.NullInt64
		cover      sql.NullInt64
		reason     sql.NullString
	}
	rows, err := c.DB.Query(`SELECT m.id,m.lesson_id,m.date,m.status,m.excused_by_notice_id,
		(SELECT n.id FROM absence_notices n WHERE n.student_id=m.student_id AND n.from_date<=m.date AND n.to_date>=m.date ORDER BY n.id LIMIT 1),
		(SELECT n.reason FROM absence_notices n WHERE n.student_id=m.student_id AND n.from_date<=m.date AND n.to_date>=m.date ORDER BY n.id LIMIT 1)
		FROM attendance_marks m WHERE m.student_id=? AND (m.status='absent' OR m.excused_by_notice_id IS NOT NULL)`, studentID)
	if err != nil {
		return 0, err
	}
	var all []cand
	for rows.Next() {
		var k cand
		if err = rows.Scan(&k.id, &k.lesson, &k.date, &k.status, &k.link, &k.cover, &k.reason); err != nil {
			rows.Close()
			return 0, err
		}
		all = append(all, k)
	}
	if err = rows.Close(); err != nil {
		return 0, err
	}
	changed := 0
	lessons, dates := map[int64]bool{}, map[string]bool{}
	for _, k := range all {
		switch {
		case k.cover.Valid && k.status == "absent":
			_, err = c.DB.Exec(`UPDATE attendance_marks SET status='excused',excused_by_notice_id=?,note=CASE WHEN note='' THEN ? ELSE note END,version=version+1 WHERE id=?`,
				k.cover.Int64, c.noticeReasonName(k.reason.String), k.id)
			changed++
		case k.cover.Valid && k.link.Valid && k.link.Int64 != k.cover.Int64:
			_, err = c.DB.Exec(`UPDATE attendance_marks SET excused_by_notice_id=? WHERE id=?`, k.cover.Int64, k.id)
			continue
		case !k.cover.Valid && k.link.Valid && k.status == "excused":
			_, err = c.DB.Exec(`UPDATE attendance_marks SET status='absent',excused_by_notice_id=NULL,note='',version=version+1 WHERE id=?`, k.id)
			changed++
		case !k.cover.Valid && k.link.Valid:
			_, err = c.DB.Exec(`UPDATE attendance_marks SET excused_by_notice_id=NULL WHERE id=?`, k.id)
			continue
		default:
			continue
		}
		if err != nil {
			return 0, err
		}
		lessons[k.lesson], dates[k.date] = true, true
	}
	for id := range lessons {
		if err = c.recountLesson(id); err != nil {
			return 0, err
		}
	}
	for d := range dates {
		if err = c.recountDays(d, []any{studentID}); err != nil {
			return 0, err
		}
	}
	if err = afterMarksChanged(c.DB, c.Now(), []int64{studentID}); err != nil {
		return 0, err
	}
	return changed, nil
}

func (s *Server) noticeAnswer(c *Ctx, id int64, changed int) (any, error) {
	n, err := c.loadNotice(id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"notice": n, "marksChanged": changed}, nil
}

func (s *Server) noticeCreate(c *Ctx) (any, error) {
	var in noticeIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateNotice(&in); err != nil {
		return nil, err
	}
	if known, err := c.alreadyNoticed(in.StudentID, in.From, in.To); err != nil {
		return nil, err
	} else if known {
		return nil, c.noticedField()
	}
	res, err := c.DB.Exec(`INSERT INTO absence_notices(student_id,from_date,to_date,reason,text,source,reported_by,recorded_by,recorded_at) VALUES(?,?,?,?,?,'office',?,?,?)`,
		in.StudentID, in.From, in.To, in.Reason, in.Text, in.ReportedBy, c.User.ID, formatMoment(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	changed, err := c.reconcileNotices(in.StudentID)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("notice.create", "absence_notice", id, fmt.Sprintf("Absence notice %s to %s recorded: %s changed", in.From, in.To, plural(changed, "mark", "marks")), map[string]int{"marksChanged": changed}); err != nil {
		return nil, err
	}
	c.Status = 201
	return s.noticeAnswer(c, id, changed)
}

func (s *Server) noticeUpdate(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in noticeIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	before, err := c.loadNotice(id)
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	in.StudentID = before.StudentID // the student of a notice never changes
	if err = c.validateNotice(&in); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE absence_notices SET from_date=?,to_date=?,reason=?,text=?,reported_by=?,version=version+1 WHERE id=? AND version=?`,
		in.From, in.To, in.Reason, in.Text, in.ReportedBy, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, changedFirst(c, "notice", before)
	}
	changed, err := c.reconcileNotices(in.StudentID)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("notice.update", "absence_notice", id, "Absence notice changed: "+plural(changed, "mark", "marks")+" changed", map[string]int{"marksChanged": changed}); err != nil {
		return nil, err
	}
	return s.noticeAnswer(c, id, changed)
}

func (s *Server) noticeDelete(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	n, err := c.loadNotice(id)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM absence_notices WHERE id=?`, id); err != nil {
		return nil, err
	}
	changed, err := c.reconcileNotices(n.StudentID)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("notice.delete", "absence_notice", id, "Absence notice deleted: "+plural(changed, "mark", "marks")+" changed", map[string]int{"marksChanged": changed}); err != nil {
		return nil, err
	}
	return map[string]any{"marksChanged": changed}, nil
}
