package main

import (
	"database/sql"
	"fmt"
	"time"
)

// lessonRow is one dated lesson as the timetable draws it. The client turns date and
// minutes into school time (src/Timetable.elm).
type lessonRow struct {
	ID                            int64  `json:"id"`
	MeetingID                     *int64 `json:"meetingId"`
	SectionID                     int64  `json:"sectionId"`
	Section                       string `json:"section"`
	CourseCode                    string `json:"courseCode"`
	CourseTitle                   string `json:"courseTitle"`
	Date                          string `json:"date"`
	PeriodID                      int64  `json:"periodId"`
	Period                        int    `json:"period"`
	Length                        int    `json:"length"`
	StartsMin                     int    `json:"startsMin"`
	EndsMin                       int    `json:"endsMin"`
	RoomID                        *int64 `json:"roomId"`
	Room                          string `json:"room"`
	Building                      string `json:"building"`
	TeacherID                     *int64 `json:"teacherId"`
	Teacher                       string `json:"teacher"`
	SubstituteID                  *int64 `json:"substituteId"`
	Substitute                    string `json:"substitute"`
	Status                        string `json:"status"`
	CancelReason                  string `json:"cancelReason"`
	Note                          string `json:"note"`
	RegisterStatus                string `json:"registerStatus"`
	Enrolled                      int    `json:"enrolled"`
	Version                       int64  `json:"version"`
	MeetingVersion                int64  `json:"meetingVersion"`
	nullRoom, nullT, nullS, nullM sql.NullInt64
}

const (
	maxTimetableDays = 31
	maxCalendarDays  = 130 // the term calendar shows three months and the weeks around them
)

func parseRange(c *Ctx, maxDays int) (from, to string, err error) {
	if from, err = c.Date("from"); err != nil {
		return
	}
	if to, err = c.Date("to"); err != nil {
		return
	}
	f := c.Fields()
	if from == "" {
		f.Add("from", "Give the first day.", "Oppgi første dag.")
	}
	if to == "" {
		f.Add("to", "Give the last day.", "Oppgi siste dag.")
	}
	if err = f.Err(); err != nil {
		return
	}
	a, _ := time.Parse("2006-01-02", from)
	b, _ := time.Parse("2006-01-02", to)
	if b.Before(a) {
		return "", "", c.Invalid("to", "The last day is before the first.", "Siste dag er før første.")
	}
	if b.Sub(a) > time.Duration(maxDays)*24*time.Hour {
		return "", "", c.Invalid("to", fmt.Sprintf("At most %d days at a time.", maxDays), fmt.Sprintf("Høyst %d dager om gangen.", maxDays))
	}
	return from, to, nil
}

// timetableList answers the lessons of a range, for one room, one teacher (own or covered)
// or one building.
func (s *Server) timetableList(c *Ctx) (any, error) {
	from, to, err := parseRange(c, maxTimetableDays)
	if err != nil {
		return nil, err
	}
	where := ` WHERE l.date BETWEEN ? AND ?`
	args := []any{from, to}
	rooms, err := c.Ints("room")
	if err != nil {
		return nil, err
	}
	if len(rooms) > 0 {
		where += ` AND l.room_id IN (` + placeholders(len(rooms)) + `)`
		for _, r := range rooms {
			args = append(args, r)
		}
	}
	teachers, err := c.Ints("teacher")
	if err != nil {
		return nil, err
	}
	if len(teachers) > 0 {
		where += ` AND (COALESCE(l.substitute_id,l.teacher_id) IN (` + placeholders(len(teachers)) + `))`
		for _, t := range teachers {
			args = append(args, t)
		}
	}
	groups, err := c.Ints("group")
	if err != nil {
		return nil, err
	}
	if len(groups) > 0 {
		// the sections of a homeroom group (core sections carry the group), not its electives
		where += ` AND s.group_id IN (` + placeholders(len(groups)) + `)`
		for _, g := range groups {
			args = append(args, g)
		}
	}
	students, err := c.Ints("student")
	if err != nil {
		return nil, err
	}
	if len(students) > 0 {
		where += ` AND EXISTS (SELECT 1 FROM enrollments en WHERE en.section_id=l.section_id AND en.status IN ('enrolled','completed') AND en.student_id IN (` + placeholders(len(students)) + `))`
		for _, st := range students {
			args = append(args, st)
		}
	}
	if b := c.Param("building"); b != "" {
		where += ` AND r.building=?`
		args = append(args, b)
	}
	rows, err := c.DB.Query(lessonSelect+where+` ORDER BY l.date,p.number,r.code,l.id`, args...)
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
		out = append(out, l)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	return map[string]any{"from": from, "to": to, "lessons": out}, nil
}

// lessonSelect is the one query of a dated lesson as the timetable draws it; a WHERE follows.
const lessonSelect = `SELECT l.id,l.meeting_id,l.section_id,s.name,co.code,co.title,l.date,l.period_id,p.number,l.length,p.starts_min,pe.ends_min,
		l.room_id,COALESCE(r.code,''),COALESCE(r.building,''),l.teacher_id,COALESCE(t.first_name||' '||t.last_name,''),
		l.substitute_id,COALESCE(sb.first_name||' '||sb.last_name,''),l.status,l.cancel_reason,l.note,l.register_status,s.enrolled_count,l.version,COALESCE(mt.version,0)
		FROM lessons l JOIN sections s ON s.id=l.section_id JOIN courses co ON co.id=s.course_id
		JOIN periods p ON p.id=l.period_id JOIN periods pe ON pe.number=p.number+l.length-1
		LEFT JOIN meetings mt ON mt.id=l.meeting_id LEFT JOIN rooms r ON r.id=l.room_id LEFT JOIN staff t ON t.id=l.teacher_id LEFT JOIN staff sb ON sb.id=l.substitute_id`

func scanLesson(row interface{ Scan(...any) error }) (lessonRow, error) {
	var l lessonRow
	err := row.Scan(&l.ID, &l.nullM, &l.SectionID, &l.Section, &l.CourseCode, &l.CourseTitle, &l.Date, &l.PeriodID, &l.Period, &l.Length,
		&l.StartsMin, &l.EndsMin, &l.nullRoom, &l.Room, &l.Building, &l.nullT, &l.Teacher, &l.nullS, &l.Substitute,
		&l.Status, &l.CancelReason, &l.Note, &l.RegisterStatus, &l.Enrolled, &l.Version, &l.MeetingVersion)
	l.MeetingID, l.RoomID, l.TeacherID, l.SubstituteID = ptr(l.nullM), ptr(l.nullRoom), ptr(l.nullT), ptr(l.nullS)
	return l, err
}

func ptr(v sql.NullInt64) *int64 {
	if v.Valid {
		return &v.Int64
	}
	return nil
}

// calendarList answers the events that touch a range and the dates of it without school.
func (s *Server) calendarList(c *Ctx) (any, error) {
	from, to, err := parseRange(c, maxCalendarDays)
	if err != nil {
		return nil, err
	}
	events, err := rowsToList(c.DB, `SELECT id,title,kind,from_date,to_date,starts_min,ends_min,no_school,audience,description,version
		FROM calendar_events WHERE from_date<=? AND to_date>=? ORDER BY from_date,id`,
		[]string{"id", "title", "kind", "fromDate", "toDate", "startsMin", "endsMin", "noSchool", "audience", "description", "version"}, to, from)
	if err != nil {
		return nil, err
	}
	noSchool := []string{}
	for _, e := range events {
		if n, _ := e["noSchool"].(int64); n != 1 {
			continue
		}
		a, _ := time.Parse("2006-01-02", e["fromDate"].(string))
		b, _ := time.Parse("2006-01-02", e["toDate"].(string))
		for d := a; !d.After(b); d = d.AddDate(0, 0, 1) {
			if k := d.Format("2006-01-02"); k >= from && k <= to && isWeekday(d) {
				noSchool = append(noSchool, k)
			}
		}
	}
	return map[string]any{"from": from, "to": to, "events": events, "noSchool": noSchool}, nil
}

// sectionMeetings lists a section's weekly meetings for the Meetings tab.
func sectionMeetings(db DB, id int64) ([]map[string]any, error) {
	return rowsToList(db, `SELECT m.id,m.weekday,p.number,m.length,pe.ends_min,p.starts_min,COALESCE(m.room_id,0),COALESCE(r.code,''),m.effective_from,COALESCE(m.effective_to,''),m.version
		FROM meetings m JOIN periods p ON p.id=m.period_id JOIN periods pe ON pe.number=p.number+m.length-1
		LEFT JOIN rooms r ON r.id=m.room_id WHERE m.section_id=? ORDER BY m.weekday,p.number`,
		[]string{"id", "weekday", "period", "length", "endsMin", "startsMin", "roomId", "room", "effectiveFrom", "effectiveTo", "version"}, id)
}

// timetableTeachers lists the active teachers for the week view's person picker.
func (s *Server) timetableTeachers(c *Ctx) (any, error) {
	return rowsToList(c.DB, `SELECT id,first_name||' '||last_name FROM staff WHERE kind='teacher' AND active=1 ORDER BY last_name,first_name,id`,
		[]string{"id", "name"})
}
