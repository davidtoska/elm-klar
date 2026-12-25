package main

import (
	"fmt"
	"strings"
	"time"
)

// The guardian portal (S20, screen 27). Every route reads one of the guardian's own children
// (a student_guardians row with portal access); another child is 404 notFound, not 403. Only
// published data leaves: published assessments, published report cards.

const (
	portalAheadDays = 5 // an absence may start at most this many days from today
	portalMaxDays   = 5 // and last at most this many days
)

// portalChild is the child of the path, or 404 when the guardian is not one of its guardians.
func (c *Ctx) portalChild() (int64, error) {
	id, err := c.PathID("id")
	if err != nil {
		return 0, err
	}
	if !c.guardianOf(id) {
		return 0, c.NotFound()
	}
	return id, nil
}

// portalChildren is the guardian's home: their own children with today's lessons, the absence
// counts of the term and what is new.
func (s *Server) portalChildren(c *Ctx) (any, error) {
	rows, err := rowsToList(c.DB, `SELECT s.id,s.number,s.first_name,s.last_name,s.year_level,COALESCE(g.name,''),s.status
		FROM student_guardians sg JOIN students s ON s.id=sg.student_id LEFT JOIN groups g ON g.id=s.group_id
		WHERE sg.guardian_id=? AND sg.portal_access=1 ORDER BY s.date_of_birth, s.id`,
		[]string{"id", "number", "firstName", "lastName", "yearLevel", "group", "status"}, c.User.GuardianID)
	if err != nil {
		return nil, err
	}
	today := schoolDate(c.Now())
	term := currentTermID(c.DB, today)
	since := c.Now().AddDate(0, 0, -30).UTC().Format(time.RFC3339)
	for _, r := range rows {
		id := r["id"].(int64)
		lessons, err := rowsToList(c.DB, `SELECT p.number,p.starts_min,pe.ends_min,co.title,COALESCE(rm.code,''),l.status
			FROM lessons l JOIN sections s ON s.id=l.section_id JOIN courses co ON co.id=s.course_id
			JOIN periods p ON p.id=l.period_id JOIN periods pe ON pe.number=p.number+l.length-1 LEFT JOIN rooms rm ON rm.id=l.room_id
			WHERE l.date=? AND EXISTS (SELECT 1 FROM enrollments en WHERE en.section_id=l.section_id AND en.status IN ('enrolled','completed') AND en.student_id=?)
			ORDER BY p.number`, []string{"period", "startsMin", "endsMin", "course", "room", "status"}, today, id)
		if err != nil {
			return nil, err
		}
		var total, absent, excused, late, fresh int
		if err = c.DB.QueryRow(`SELECT count(*),COALESCE(sum(m.status='absent'),0),COALESCE(sum(m.status='excused'),0),COALESCE(sum(m.status='late'),0)
			FROM attendance_marks m JOIN lessons l ON l.id=m.lesson_id JOIN sections s ON s.id=l.section_id
			WHERE m.student_id=? AND s.term_id=?`, id, term).Scan(&total, &absent, &excused, &late); err != nil {
			return nil, err
		}
		if err = c.DB.QueryRow(`SELECT count(*) FROM report_cards WHERE student_id=? AND superseded_by IS NULL AND status='published' AND published_at>=?`, id, since).Scan(&fresh); err != nil {
			return nil, err
		}
		r["today"] = lessons
		r["attendance"] = map[string]any{"lessons": total, "absent": absent, "excused": excused, "late": late}
		r["newCards"] = fresh
	}
	var unread int
	if err = c.DB.QueryRow(`SELECT count(*) FROM message_recipients r JOIN messages m ON m.id=r.message_id
		WHERE r.guardian_id=? AND m.status='sent' AND r.read_at IS NULL`, c.User.GuardianID).Scan(&unread); err != nil {
		return nil, err
	}
	return map[string]any{"items": rows, "total": len(rows), "today": today, "unreadMessages": unread}, nil
}

// portalTimetable is one school week of the child, in the shape of GET /api/timetable.
func (s *Server) portalTimetable(c *Ctx) (any, error) {
	id, err := c.portalChild()
	if err != nil {
		return nil, err
	}
	week, err := c.Date("week")
	if err != nil {
		return nil, err
	}
	day := schoolDate(c.Now())
	if week != "" {
		day = week
	}
	t, _ := time.Parse("2006-01-02", day)
	from := monday(t)
	f, to := from.Format("2006-01-02"), from.AddDate(0, 0, 6).Format("2006-01-02")
	rows, err := c.DB.Query(lessonSelect+` WHERE l.date BETWEEN ? AND ? AND EXISTS (SELECT 1 FROM enrollments en
		WHERE en.section_id=l.section_id AND en.status IN ('enrolled','completed') AND en.student_id=?) ORDER BY l.date,p.number,l.id`, f, to, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []lessonRow{}
	for rows.Next() {
		l, err := scanLesson(rows)
		if err != nil {
			return nil, err
		}
		l.Note, l.RegisterStatus, l.Enrolled = "", "", 0 // staff matters
		out = append(out, l)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	return map[string]any{"from": f, "to": to, "lessons": out}, nil
}

type absenceIn struct {
	From   string `json:"from"`
	To     string `json:"to"`
	Reason string `json:"reason"`
	Text   string `json:"text"`
}

// portalAbsence is the guardian's own absence report: from today, starting at most 5 days ahead, at
// most 5 days long. It becomes a notice with source `guardian` and reaches registers already taken.
func (s *Server) portalAbsence(c *Ctx) (any, error) {
	id, err := c.portalChild()
	if err != nil {
		return nil, err
	}
	var in absenceIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	in.Text = strings.TrimSpace(in.Text)
	v := c.Fields()
	today := schoolDate(c.Now())
	todayT, _ := time.Parse("2006-01-02", today)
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
		case a.Before(todayT):
			v.Add("from", "The first day cannot be before today.", "Første dag kan ikke være før i dag.")
		case a.After(todayT.AddDate(0, 0, portalAheadDays)):
			v.Add("from", fmt.Sprintf("The first day is at most %d days ahead.", portalAheadDays), fmt.Sprintf("Første dag er høyst %d dager frem i tid.", portalAheadDays))
		case b.Before(a):
			v.Add("to", "The last day is before the first.", "Siste dag er før første.")
		case int(b.Sub(a).Hours()/24)+1 > portalMaxDays:
			v.Add("to", fmt.Sprintf("At most %d days in one report.", portalMaxDays), fmt.Sprintf("Høyst %d dager i én melding.", portalMaxDays))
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
	if err = v.Err(); err != nil {
		return nil, err
	}
	if known, err := c.alreadyNoticed(id, in.From, in.To); err != nil {
		return nil, err
	} else if known {
		return nil, c.noticedField()
	}
	res, err := c.DB.Exec(`INSERT INTO absence_notices(student_id,from_date,to_date,reason,text,source,reported_by,guardian_id,recorded_by,recorded_at) VALUES(?,?,?,?,?,'guardian',?,?,?,?)`,
		id, in.From, in.To, in.Reason, in.Text, c.User.Name, c.User.GuardianID, c.User.ID, formatMoment(c.Now()))
	if err != nil {
		return nil, err
	}
	nid, _ := res.LastInsertId()
	changed, err := c.reconcileNotices(id)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("notice.create", "absence_notice", nid, fmt.Sprintf("Guardian reported absence %s to %s: %s changed", in.From, in.To, plural(changed, "mark", "marks")), map[string]int{"marksChanged": changed}); err != nil {
		return nil, err
	}
	c.Status = 201
	return s.noticeAnswer(c, nid, changed)
}
