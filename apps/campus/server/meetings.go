package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Series changes and added lessons (S11, 5.2): a weekly meeting is changed from a date, a new
// weekly meeting is added from a date, one extra lesson is added, a meeting is ended from a date.
// The clash rules are the ones of the single lesson: findClashes, for every date a change makes.

// meetingIn is the body of PATCH and POST /api/meetings.
type meetingIn struct {
	Version       int64  `json:"version"`
	SectionID     int64  `json:"sectionId"` // POST only
	EffectiveFrom string `json:"effectiveFrom"`
	Weekday       *int   `json:"weekday"` // 1 Monday to 5 Friday; a new meeting takes the weekday of its first date
	Period        *int   `json:"period"`
	StartsMin     *int   `json:"startsMin"`
	Length        *int   `json:"length"`
	RoomID        *int64 `json:"roomId"`
	Reason        string `json:"reason"`
}

// lessonAddIn is the body of POST /api/lessons: one extra lesson of a section.
type lessonAddIn struct {
	SectionID int64  `json:"sectionId"`
	Date      string `json:"date"`
	Period    *int   `json:"period"`
	StartsMin *int   `json:"startsMin"`
	Length    *int   `json:"length"`
	RoomID    *int64 `json:"roomId"`
	Reason    string `json:"reason"`
}

type meetingRow struct {
	id, version, section int64
	weekday, period      int
	length               int
	room                 int64
	from, to             string
}

// allowedPeriod says whether a lesson of this length may start in this period: a double lesson
// is only P1+P2, P3+P4 or P5+P6.
func allowedPeriod(period, length int) bool {
	return length == 1 || (length == 2 && period%2 == 1 && period <= 5)
}

func (c *Ctx) loadMeeting(id int64) (meetingRow, error) {
	var m meetingRow
	var to sql.NullString
	var room sql.NullInt64
	err := c.DB.QueryRow(`SELECT m.id,m.version,m.section_id,m.weekday,p.number,m.length,m.room_id,m.effective_from,m.effective_to
		FROM meetings m JOIN periods p ON p.id=m.period_id WHERE m.id=?`, id).Scan(&m.id, &m.version, &m.section, &m.weekday, &m.period, &m.length, &room, &m.from, &to)
	if errors.Is(err, sql.ErrNoRows) {
		return m, c.NotFound()
	}
	m.room, m.to = room.Int64, to.String
	return m, err
}

func (c *Ctx) meetingJSON(id int64) (map[string]any, error) {
	rows, err := rowsToList(c.DB, `SELECT m.id,m.section_id,m.weekday,p.number,m.length,p.starts_min,pe.ends_min,COALESCE(m.room_id,0),COALESCE(r.code,''),m.effective_from,COALESCE(m.effective_to,''),m.version
		FROM meetings m JOIN periods p ON p.id=m.period_id JOIN periods pe ON pe.number=p.number+m.length-1 LEFT JOIN rooms r ON r.id=m.room_id WHERE m.id=?`,
		[]string{"id", "sectionId", "weekday", "period", "length", "startsMin", "endsMin", "roomId", "room", "effectiveFrom", "effectiveTo", "version"}, id)
	if err != nil || len(rows) == 0 {
		return nil, err
	}
	return rows[0], nil
}

// seriesPlan is a weekly meeting as it will be, from a date.
type seriesPlan struct {
	section        int64
	weekday        int
	period, length int
	room           int64
	from, termEnd  string
	old            *meetingRow
	fromDate       time.Time
	teacher        int64
	reason         string
}

func (c *Ctx) planSeries(in *meetingIn, old *meetingRow) (*seriesPlan, error) {
	f := c.Fields()
	p := &seriesPlan{section: in.SectionID, length: 1, reason: strings.TrimSpace(in.Reason)}
	if old != nil {
		p.section, p.weekday, p.period, p.length, p.room, p.old = old.section, old.weekday, old.period, old.length, old.room, old
	}
	d, err := time.Parse("2006-01-02", in.EffectiveFrom)
	if err != nil {
		f.Add("effectiveFrom", "Give a date as year-month-day.", "Oppgi en dato som år-måned-dag.")
	} else {
		p.from, p.fromDate = in.EffectiveFrom, d
		if old == nil {
			p.weekday = int(d.Weekday())
		}
	}
	var starts string
	if err = c.DB.QueryRow(`SELECT t.starts_on||' '||t.ends_on FROM sections s JOIN terms t ON t.id=s.term_id WHERE s.id=?`, p.section).Scan(&starts); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			f.Add("sectionId", "Choose a section.", "Velg en gruppe.")
			return nil, f.Err()
		}
		return nil, err
	}
	parts := strings.Split(starts, " ")
	p.termEnd = parts[1]
	if p.from != "" {
		switch {
		case p.from > p.termEnd:
			f.Add("effectiveFrom", "That is after the end of the term.", "Det er etter slutten av terminen.")
		case old == nil && p.from < parts[0]:
			f.Add("effectiveFrom", "That is before the term starts.", "Det er før terminen starter.")
		case old != nil && p.from <= old.from:
			f.Add("effectiveFrom", "Choose a date after the meeting starts.", "Velg en dato etter at møtet starter.")
		case old != nil && old.to != "" && p.from > old.to:
			f.Add("effectiveFrom", "This meeting has already ended.", "Dette møtet er allerede avsluttet.")
		}
	}
	if in.Weekday != nil {
		p.weekday = *in.Weekday
	}
	if p.weekday < 1 || p.weekday > 5 {
		f.Add("weekday", "Monday to Friday.", "Mandag til fredag.")
	}
	if in.StartsMin != nil {
		n, err := c.periodAt(*in.StartsMin)
		if err != nil {
			return nil, err
		}
		p.period = n
	}
	if in.Period != nil {
		p.period = *in.Period
	}
	if p.period < 1 || p.period > lastPeriod {
		f.Add("period", "Period 1 to 7.", "Time 1 til 7.")
	}
	if in.Length != nil {
		p.length = *in.Length
	}
	if p.length != 1 && p.length != 2 {
		f.Add("length", "One or two periods.", "En eller to timer.")
	} else if p.period >= 1 && p.period <= lastPeriod && !allowedPeriod(p.period, p.length) {
		f.Add("length", "A double lesson is periods 1+2, 3+4 or 5+6.", "En dobbelttime er time 1+2, 3+4 eller 5+6.")
	}
	if in.RoomID != nil {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM rooms WHERE id=? AND active=1`, *in.RoomID).Scan(&n)
		if n == 0 {
			f.Add("roomId", "Choose a room.", "Velg et rom.")
		}
		p.room = *in.RoomID
	}
	if p.room == 0 {
		_ = c.DB.QueryRow(`SELECT COALESCE(room_id,0) FROM sections WHERE id=?`, p.section).Scan(&p.room)
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	if err = c.refuseCancelledSection(p.section); err != nil {
		return nil, err
	}
	_ = c.DB.QueryRow(`SELECT staff_id FROM section_teachers WHERE section_id=? ORDER BY role='primary' DESC,staff_id LIMIT 1`, p.section).Scan(&p.teacher)
	return p, nil
}

type keptLesson struct {
	LessonID int64  `json:"lessonId"`
	Date     string `json:"date"`
	Reason   string `json:"reason"`
}

// runSeries ends the old meeting the day before the date (when there is one), removes its
// lessons from the date that nothing has touched, keeps the others and says so, adds the new
// meeting and generates its lessons to the end of the term. Any hard clash refuses everything.
func (c *Ctx) runSeries(p *seriesPlan, newMeeting bool) (map[string]any, error) {
	kept := []keptLesson{}
	removed := 0
	keptOn := map[string]bool{}
	if p.old != nil {
		rows, err := c.DB.Query(`SELECT id,date,status,register_status FROM lessons WHERE meeting_id=? AND date>=? ORDER BY date`, p.old.id, p.from)
		if err != nil {
			return nil, err
		}
		var drop []int64
		for rows.Next() {
			var id int64
			var date, status, reg string
			if err = rows.Scan(&id, &date, &status, &reg); err != nil {
				rows.Close()
				return nil, err
			}
			switch {
			case reg == "taken":
				kept = append(kept, keptLesson{id, date, "register taken"})
			case status != "scheduled":
				kept = append(kept, keptLesson{id, date, status})
			default:
				drop = append(drop, id)
			}
		}
		rows.Close()
		for _, k := range kept {
			keptOn[k.Date] = true
		}
		for _, id := range drop {
			if _, err = c.DB.Exec(`DELETE FROM lessons WHERE id=?`, id); err != nil {
				return nil, err
			}
		}
		removed = len(drop)
	}
	// the dates of the new meeting
	noSchool, err := c.noSchoolDates(p.from, p.termEnd)
	if err != nil {
		return nil, err
	}
	var dates []string
	for d := p.fromDate; d.Format("2006-01-02") <= p.termEnd; d = d.AddDate(0, 0, 1) {
		day := d.Format("2006-01-02")
		if int(d.Weekday()) != p.weekday || noSchool[day] || keptOn[day] {
			continue
		}
		dates = append(dates, day)
	}
	roomChanged := p.old == nil || p.room != p.old.room
	var found []clash
	seen := map[string]bool{}
	hard := false
	for _, day := range dates {
		list, err := c.findClashes(slotMove{sectionID: p.section, date: day, period: p.period, length: p.length, roomID: p.room, teacherID: p.teacher,
			roomFit: roomChanged, loadFit: true, moves: false})
		if err != nil {
			return nil, err
		}
		for _, x := range list {
			if !x.Soft {
				hard = true
			}
			if seen[x.Kind+x.Message] || len(found) >= 5 {
				continue
			}
			seen[x.Kind+x.Message] = true
			x.Date, x.Period = day, p.period
			x.Message = c.day(day) + ": " + x.Message
			found = append(found, x)
		}
	}
	if len(found) > 0 && (hard || !c.User.Can("timetable.override") || p.reason == "") {
		pr := c.Fail(409, "clash", "This change clashes with the timetable.", "Denne endringen kolliderer med timeplanen.")
		pr.Current = map[string]any{"clashes": found, "suggestions": []suggestion{}, "overridable": !hard && c.User.Can("timetable.override")}
		return nil, pr
	}
	if p.old != nil {
		if _, err = c.DB.Exec(`UPDATE meetings SET effective_to=?,version=version+1 WHERE id=?`,
			p.fromDate.AddDate(0, 0, -1).Format("2006-01-02"), p.old.id); err != nil {
			return nil, err
		}
	}
	res, err := c.DB.Exec(`INSERT INTO meetings(section_id,weekday,period_id,length,room_id,effective_from) VALUES(?,?,(SELECT id FROM periods WHERE number=?),?,?,?)`,
		p.section, p.weekday, p.period, p.length, nullID(p.room), p.from)
	if err != nil {
		return nil, err
	}
	meeting, _ := res.LastInsertId()
	for _, day := range dates {
		if _, err = c.DB.Exec(`INSERT INTO lessons(meeting_id,section_id,date,period_id,length,room_id,teacher_id,status) VALUES(?,?,?,(SELECT id FROM periods WHERE number=?),?,?,?,'scheduled')`,
			meeting, p.section, day, p.period, p.length, nullID(p.room), nullID(p.teacher)); err != nil {
			return nil, err
		}
	}
	name := ""
	_ = c.DB.QueryRow(`SELECT name FROM sections WHERE id=?`, p.section).Scan(&name)
	action, summary := "meeting.create", fmt.Sprintf("Weekly meeting of %s added from %s: %d lessons", name, p.from, len(dates))
	if p.old != nil {
		action, summary = "meeting.update", fmt.Sprintf("Weekly meeting of %s changed from %s: %d lessons made, %d removed, %d kept", name, p.from, len(dates), removed, len(kept))
	}
	if p.reason != "" {
		summary += ": " + p.reason
	}
	if err = c.Audit(action, "meeting", meeting, summary, nil); err != nil {
		return nil, err
	}
	view, err := c.meetingJSON(meeting)
	if err != nil {
		return nil, err
	}
	out := map[string]any{"meeting": view, "kept": kept, "generated": len(dates), "removed": removed}
	if p.old != nil {
		if out["ended"], err = c.meetingJSON(p.old.id); err != nil {
			return nil, err
		}
	}
	return out, nil
}

// noSchoolDates are the days between two dates with no school (a holiday or a closed day).
func (c *Ctx) noSchoolDates(from, to string) (map[string]bool, error) {
	rows, err := c.DB.Query(`SELECT from_date,to_date FROM calendar_events WHERE no_school=1 AND to_date>=? AND from_date<=?`, from, to)
	if err != nil {
		return nil, err
	}
	var spans [][2]string
	for rows.Next() {
		var a, b string
		if err = rows.Scan(&a, &b); err != nil {
			rows.Close()
			return nil, err
		}
		spans = append(spans, [2]string{a, b})
	}
	rows.Close()
	out := map[string]bool{}
	for _, s := range spans {
		a, _ := time.Parse("2006-01-02", s[0])
		b, _ := time.Parse("2006-01-02", s[1])
		for d := a; !d.After(b); d = d.AddDate(0, 0, 1) {
			out[d.Format("2006-01-02")] = true
		}
	}
	return out, nil
}

func (s *Server) meetingPatch(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in meetingIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	old, err := c.loadMeeting(id)
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if in.Version != old.version {
		now, err := c.meetingJSON(id)
		if err != nil {
			return nil, err
		}
		return nil, changedFirst(c, "meeting", now)
	}
	p, err := c.planSeries(&in, &old)
	if err != nil {
		return nil, err
	}
	return c.runSeries(p, false)
}

func (s *Server) meetingCreate(c *Ctx) (any, error) {
	var in meetingIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	p, err := c.planSeries(&in, nil)
	if err != nil {
		return nil, err
	}
	out, err := c.runSeries(p, true)
	if err != nil {
		return nil, err
	}
	c.Status = 201
	return out, nil
}

// meetingEnd ends a meeting from a date: its untouched lessons from then on go, the others stay.
func (s *Server) meetingEnd(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	from, err := c.Date("from")
	if err != nil {
		return nil, err
	}
	versions, err := c.Ints("version")
	if err != nil {
		return nil, err
	}
	if from == "" {
		return nil, c.Invalid("from", "Give the first day without this meeting.", "Oppgi første dag uten dette møtet.")
	}
	old, err := c.loadMeeting(id)
	if err != nil {
		return nil, err
	}
	if len(versions) != 1 || versions[0] < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if versions[0] != old.version {
		now, err := c.meetingJSON(id)
		if err != nil {
			return nil, err
		}
		return nil, changedFirst(c, "meeting", now)
	}
	if from < old.from {
		return nil, c.Invalid("from", "That is before the meeting starts.", "Det er før møtet starter.")
	}
	rows, err := c.DB.Query(`SELECT id,date,status,register_status FROM lessons WHERE meeting_id=? AND date>=? ORDER BY date`, id, from)
	if err != nil {
		return nil, err
	}
	kept, drop := []keptLesson{}, []int64{}
	for rows.Next() {
		var lid int64
		var date, status, reg string
		if err = rows.Scan(&lid, &date, &status, &reg); err != nil {
			rows.Close()
			return nil, err
		}
		switch {
		case reg == "taken":
			kept = append(kept, keptLesson{lid, date, "register taken"})
		case status != "scheduled":
			kept = append(kept, keptLesson{lid, date, status})
		default:
			drop = append(drop, lid)
		}
	}
	rows.Close()
	for _, lid := range drop {
		if _, err = c.DB.Exec(`DELETE FROM lessons WHERE id=?`, lid); err != nil {
			return nil, err
		}
	}
	end, _ := time.Parse("2006-01-02", from)
	if _, err = c.DB.Exec(`UPDATE meetings SET effective_to=?,version=version+1 WHERE id=?`, end.AddDate(0, 0, -1).Format("2006-01-02"), id); err != nil {
		return nil, err
	}
	if err = c.Audit("meeting.end", "meeting", id, fmt.Sprintf("Weekly meeting ended from %s: %d lessons removed, %d kept", from, len(drop), len(kept)), nil); err != nil {
		return nil, err
	}
	view, err := c.meetingJSON(id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"meeting": view, "kept": kept, "removed": len(drop)}, nil
}

// lessonAdd adds one extra lesson to a section: no meeting, the same clash rules as a move.
func (s *Server) lessonAdd(c *Ctx) (any, error) {
	var in lessonAddIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	f := c.Fields()
	var term, room, teacher int64
	err := c.DB.QueryRow(`SELECT s.term_id,COALESCE(s.room_id,0) FROM sections s WHERE s.id=?`, in.SectionID).Scan(&term, &room)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.Invalid("sectionId", "Choose a section.", "Velg en gruppe.")
	}
	if err != nil {
		return nil, err
	}
	if _, err := time.Parse("2006-01-02", in.Date); err != nil {
		f.Add("date", "Give a date as year-month-day.", "Oppgi en dato som år-måned-dag.")
	}
	period, length := 0, 1
	if in.StartsMin != nil {
		if period, err = c.periodAt(*in.StartsMin); err != nil {
			return nil, err
		}
	}
	if in.Period != nil {
		period = *in.Period
	}
	if period < 1 || period > lastPeriod {
		f.Add("period", "Period 1 to 7.", "Time 1 til 7.")
	}
	if in.Length != nil {
		length = *in.Length
	}
	if length != 1 && length != 2 {
		f.Add("length", "One or two periods.", "En eller to timer.")
	} else if period >= 1 && period <= lastPeriod && !allowedPeriod(period, length) {
		f.Add("length", "A double lesson is periods 1+2, 3+4 or 5+6.", "En dobbelttime er time 1+2, 3+4 eller 5+6.")
	}
	if in.RoomID != nil {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM rooms WHERE id=? AND active=1`, *in.RoomID).Scan(&n)
		if n == 0 {
			f.Add("roomId", "Choose a room.", "Velg et rom.")
		}
		room = *in.RoomID
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	_ = c.DB.QueryRow(`SELECT staff_id FROM section_teachers WHERE section_id=? ORDER BY role='primary' DESC,staff_id LIMIT 1`, in.SectionID).Scan(&teacher)
	plan := &lessonPlan{cur: lessonRow{SectionID: in.SectionID, Date: in.Date, Period: 0, Length: length}, date: in.Date, period: period, length: length,
		room: room, status: "scheduled", slotChanged: true, roomChanged: true, subChanged: true, checks: true}
	if teacher != 0 {
		plan.cur.TeacherID = &teacher
	}
	if err = c.decide(plan, in.Reason); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO lessons(section_id,date,period_id,length,room_id,teacher_id,status) VALUES(?,?,(SELECT id FROM periods WHERE number=?),?,?,?,'scheduled')`,
		in.SectionID, in.Date, period, length, nullID(room), nullID(teacher))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	var name string
	_ = c.DB.QueryRow(`SELECT name FROM sections WHERE id=?`, in.SectionID).Scan(&name)
	summary := fmt.Sprintf("Lesson %s %s added", name, in.Date)
	if r := strings.TrimSpace(in.Reason); r != "" {
		summary += ": " + r
	}
	if err = c.Audit("lesson.create", "lesson", id, summary, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.loadLesson(id)
}
