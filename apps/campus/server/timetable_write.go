package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

// The form path of timetable changes (S10, 5.2): one lesson, one call, refused with reasons.

// lessonIn is the body of PATCH /api/lessons/{id} and of POST /api/timetable/check.
type lessonIn struct {
	LessonID     int64   `json:"lessonId"`
	Version      int64   `json:"version"`
	Date         *string `json:"date"`
	Period       *int    `json:"period"`
	StartsMin    *int    `json:"startsMin"`
	Length       *int    `json:"length"`
	RoomID       *int64  `json:"roomId"`
	SubstituteID *int64  `json:"substituteId"` // 0 takes the substitute away
	Status       *string `json:"status"`       // cancelled, or scheduled to restore
	CancelReason *string `json:"cancelReason"`
	Note         *string `json:"note"`
	Reason       string  `json:"reason"` // why a soft clash is accepted
}

// change plan: the lesson as it will be.
type lessonPlan struct {
	cur                         lessonRow
	date                        string
	period, length              int
	room, sub                   int64
	status, cancelReason, note  string
	slotChanged, roomChanged    bool
	subChanged, cancels, checks bool
}

func (p *lessonPlan) teacher() int64 {
	if p.sub != 0 {
		return p.sub
	}
	if p.cur.TeacherID != nil {
		return *p.cur.TeacherID
	}
	return 0
}

func (p *lessonPlan) move() slotMove {
	of, _ := weekOf(p.cur.Date)
	nf, _ := weekOf(p.date)
	return slotMove{lessonID: p.cur.ID, sectionID: p.cur.SectionID, date: p.date, period: p.period, length: p.length,
		roomID: p.room, teacherID: p.teacher(), roomFit: p.roomChanged,
		loadFit: p.subChanged || of != nf, moves: p.slotChanged || p.cancels,
		origDate: p.cur.Date, origPeriod: p.cur.Period, origRoom: idOf(p.cur.RoomID)}
}

func idOf(v *int64) int64 {
	if v == nil {
		return 0
	}
	return *v
}

// periodAt maps a start time to a period: the one that contains it, or the next one when it
// is at most 15 minutes ahead; any other time is not a period.
func (c *Ctx) periodAt(min int) (int, error) {
	rows, err := c.DB.Query(`SELECT number,starts_min,ends_min FROM periods ORDER BY number`)
	if err != nil {
		return 0, err
	}
	defer rows.Close()
	for rows.Next() {
		var n, a, b int
		if err = rows.Scan(&n, &a, &b); err != nil {
			return 0, err
		}
		if (min >= a && min < b) || (min < a && a-min <= 15 && min >= a-15) {
			return n, nil
		}
	}
	return 0, c.Fail(422, "notAPeriod", "That time is not a lesson period.", "Det klokkeslettet er ikke en time.")
}

func (c *Ctx) loadLesson(id int64) (lessonRow, error) {
	l, err := scanLesson(c.DB.QueryRow(lessonSelect+` WHERE l.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return l, c.NotFound()
	}
	return l, err
}

func (c *Ctx) planLesson(cur lessonRow, in *lessonIn) (*lessonPlan, error) {
	p := &lessonPlan{cur: cur, date: cur.Date, period: cur.Period, length: cur.Length, room: idOf(cur.RoomID), sub: idOf(cur.SubstituteID),
		status: cur.Status, cancelReason: cur.CancelReason, note: cur.Note}
	f := c.Fields()
	if in.Date != nil {
		if _, err := time.Parse("2006-01-02", *in.Date); err != nil {
			f.Add("date", "Give a date as year-month-day.", "Oppgi en dato som år-måned-dag.")
		} else {
			p.date = *in.Date
		}
	}
	if in.StartsMin != nil {
		n, err := c.periodAt(*in.StartsMin)
		if err != nil {
			return nil, err
		}
		p.period = n
	}
	if in.Period != nil {
		if *in.Period < 1 || *in.Period > lastPeriod {
			f.Add("period", "Period 1 to 7.", "Time 1 til 7.")
		} else {
			p.period = *in.Period
		}
	}
	if in.Length != nil {
		if *in.Length != 1 && *in.Length != 2 {
			f.Add("length", "One or two periods.", "En eller to timer.")
		} else {
			p.length = *in.Length
		}
	}
	if !allowedPeriod(p.period, p.length) {
		f.Add("length", "A double lesson is periods 1+2, 3+4 or 5+6.", "En dobbelttime er time 1+2, 3+4 eller 5+6.")
	}
	if p.period+p.length-1 > lastPeriod {
		f.Add("length", "The lesson would pass the last period.", "Timen ville gå forbi siste time.")
	}
	if in.RoomID != nil {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM rooms WHERE id=? AND active=1`, *in.RoomID).Scan(&n)
		if n == 0 {
			f.Add("roomId", "Choose a room.", "Velg et rom.")
		}
		p.room = *in.RoomID
	}
	if in.SubstituteID != nil {
		if *in.SubstituteID != 0 {
			var n int
			_ = c.DB.QueryRow(`SELECT count(*) FROM staff WHERE id=? AND active=1 AND kind='teacher'`, *in.SubstituteID).Scan(&n)
			if n == 0 {
				f.Add("substituteId", "Choose a teacher.", "Velg en lærer.")
			}
		}
		p.sub = *in.SubstituteID
	}
	if in.Note != nil {
		if len([]rune(*in.Note)) > 500 {
			f.Add("note", "At most 500 characters.", "Høyst 500 tegn.")
		}
		p.note = strings.TrimSpace(*in.Note)
	}
	if in.Status != nil {
		switch *in.Status {
		case "cancelled":
			p.cancels = true
			p.cancelReason = ""
			if in.CancelReason != nil {
				p.cancelReason = strings.TrimSpace(*in.CancelReason)
			}
			if p.cancelReason == "" {
				f.Add("cancelReason", "Say why the lesson is cancelled.", "Oppgi hvorfor timen avlyses.")
			}
			p.status = "cancelled"
		case "scheduled":
			p.cancelReason = ""
			p.status = "scheduled"
		default:
			f.Add("status", "Cancelled or scheduled.", "Avlyst eller planlagt.")
		}
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	p.slotChanged = p.date != cur.Date || p.period != cur.Period || p.length != cur.Length
	p.roomChanged = p.room != idOf(cur.RoomID)
	p.subChanged = p.sub != idOf(cur.SubstituteID)
	restore := cur.Status == "cancelled" && p.status != "cancelled"
	p.checks = (p.slotChanged || p.roomChanged || p.subChanged || restore) && p.status != "cancelled"
	if p.cancels && cur.RegisterStatus == "taken" {
		p.checks = true
	}
	if p.status != "cancelled" {
		switch {
		case p.slotChanged || p.roomChanged:
			p.status = "moved"
		case p.sub != 0:
			p.status = "substituted"
		case in.Status != nil || in.SubstituteID != nil:
			p.status = "scheduled"
		}
	}
	return p, nil
}

// refuse answers 409 clash with the clashes and the suggestions that would work.
func (c *Ctx) clashProblem(p *lessonPlan, list []clash, withSuggestions bool) error {
	hard := hardOf(list)
	soft := len(hard) == 0
	body := map[string]any{"clashes": list, "suggestions": []suggestion{}, "overridable": soft && c.User.Can("timetable.override")}
	if withSuggestions {
		onlyRoom := len(hard) == 1 && hard[0].Kind == "room"
		sug, err := c.suggest(p.move(), true, onlyRoom)
		if err != nil {
			return err
		}
		if sug != nil {
			body["suggestions"] = sug
		}
	}
	pr := c.Fail(409, "clash", "This change clashes with the timetable.", "Denne endringen kolliderer med timeplanen.")
	pr.Current = body
	return pr
}

// decide runs findClashes for a plan and says what to do: nil to go on.
func (c *Ctx) decide(p *lessonPlan, reason string) error {
	if !p.checks {
		return nil
	}
	list, err := c.findClashes(p.move())
	if err != nil {
		return err
	}
	if len(list) == 0 {
		return nil
	}
	if len(hardOf(list)) > 0 || !c.User.Can("timetable.override") {
		return c.clashProblem(p, list, p.status != "cancelled")
	}
	if strings.TrimSpace(reason) == "" {
		return c.clashProblem(p, list, false)
	}
	return nil
}

func (s *Server) lessonPatch(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in lessonIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.loadLesson(id)
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	p, err := c.planLesson(cur, &in)
	if err != nil {
		return nil, err
	}
	if err = c.decide(p, in.Reason); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE lessons SET date=?,period_id=(SELECT id FROM periods WHERE number=?),length=?,room_id=?,substitute_id=?,status=?,cancel_reason=?,note=?,version=version+1 WHERE id=? AND version=?`,
		p.date, p.period, p.length, nullID(p.room), nullID(p.sub), p.status, p.cancelReason, p.note, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		now, err := c.loadLesson(id)
		if err != nil {
			return nil, err
		}
		return nil, conflictOf(c, "lesson", now)
	}
	after, err := c.loadLesson(id)
	if err != nil {
		return nil, err
	}
	var changes []change
	add := func(field string, from, to any) {
		if from != to {
			changes = append(changes, change{Field: field, From: from, To: to})
		}
	}
	add("date", cur.Date, after.Date)
	add("period", cur.Period, after.Period)
	add("length", cur.Length, after.Length)
	add("room", cur.Room, after.Room)
	add("substitute", cur.Substitute, after.Substitute)
	add("status", cur.Status, after.Status)
	add("note", cur.Note, after.Note)
	summary := fmt.Sprintf("Lesson %s %s changed", cur.Section, cur.Date)
	if r := strings.TrimSpace(in.Reason); r != "" {
		summary += ": " + r
	}
	if err = c.Audit("lesson.update", "lesson", id, summary, changes); err != nil {
		return nil, err
	}
	if p.subChanged && p.sub != 0 && after.Status != "cancelled" {
		var user int64
		if c.DB.QueryRow(`SELECT id FROM users WHERE staff_id=? AND active=1`, p.sub).Scan(&user) == nil && user != c.User.ID {
			if err = notify(c.DB, c.Now(), user, "coverAssigned", "Cover: "+cur.Section,
				fmt.Sprintf("You cover %s on %s.", cur.Section, after.Date), fmt.Sprintf("/attendance/lessons/%d", id)); err != nil {
				return nil, err
			}
		}
	}
	return after, nil
}

func nullID(v int64) any {
	if v == 0 {
		return nil
	}
	return v
}

// timetableCheck is the query POST behind the Move form: the clashes and suggestions of a
// change that has not been made.
func (s *Server) timetableCheck(c *Ctx) (any, error) {
	var in lessonIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.loadLesson(in.LessonID)
	if err != nil {
		return nil, err
	}
	p, err := c.planLesson(cur, &in)
	if err != nil {
		return nil, err
	}
	list := []clash{}
	if p.checks {
		if list, err = c.findClashes(p.move()); err != nil {
			return nil, err
		}
	}
	sug := []suggestion{}
	if len(list) > 0 && p.status != "cancelled" {
		hard := hardOf(list)
		if sug, err = c.suggest(p.move(), true, len(hard) == 1 && hard[0].Kind == "room"); err != nil {
			return nil, err
		}
		if sug == nil {
			sug = []suggestion{}
		}
	}
	return map[string]any{"clashes": list, "suggestions": sug, "overridable": c.User.Can("timetable.override")}, nil
}

// timetableSuggest answers the slots a lesson could move to, in its day or its week.
func (s *Server) timetableSuggest(c *Ctx) (any, error) {
	ids, err := c.Ints("lesson")
	if err != nil {
		return nil, err
	}
	if len(ids) != 1 {
		return nil, c.Invalid("lesson", "Give one lesson.", "Oppgi én time.")
	}
	scope, err := c.Values("scope", "day", "week")
	if err != nil {
		return nil, err
	}
	cur, err := c.loadLesson(ids[0])
	if err != nil {
		return nil, err
	}
	p, err := c.planLesson(cur, &lessonIn{})
	if err != nil {
		return nil, err
	}
	sug, err := c.suggest(p.move(), len(scope) == 0 || scope[0] == "week", false)
	if err != nil {
		return nil, err
	}
	if sug == nil {
		sug = []suggestion{}
	}
	return map[string]any{"suggestions": sug}, nil
}

// freeTeachers lists the teachers with no lesson in the period or periods, the lesson's own
// department first, then the lowest weekly load: the order cover uses.
func (s *Server) freeTeachers(c *Ctx) (any, error) {
	date, err := c.Date("date")
	if err != nil {
		return nil, err
	}
	periods, err := c.Ints("period")
	if err != nil {
		return nil, err
	}
	lengths, err := c.Ints("length")
	if err != nil {
		return nil, err
	}
	lessons, err := c.Ints("lesson")
	if err != nil {
		return nil, err
	}
	if date == "" || len(periods) != 1 {
		return nil, c.Invalid("date", "Give a date and a period.", "Oppgi dato og time.")
	}
	length := int64(1)
	if len(lengths) == 1 {
		length = lengths[0]
	}
	var self, dept int64
	if len(lessons) == 1 {
		_ = c.DB.QueryRow(`SELECT l.id,COALESCE(co.department_id,0) FROM lessons l JOIN sections s ON s.id=l.section_id JOIN courses co ON co.id=s.course_id WHERE l.id=?`, lessons[0]).Scan(&self, &dept)
	}
	from, to := weekOf(date)
	return rowsToList(c.DB, `SELECT st.id,st.first_name||' '||st.last_name,COALESCE(st.department_id,0)=? AS same,
		(SELECT COALESCE(SUM(l.length),0) FROM lessons l WHERE COALESCE(l.substitute_id,l.teacher_id)=st.id AND l.date BETWEEN ? AND ? AND l.status<>'cancelled') AS load,st.max_weekly_lessons
		FROM staff st WHERE st.kind='teacher' AND st.active=1 AND NOT EXISTS (
		  SELECT 1 FROM lessons l JOIN periods p ON p.id=l.period_id WHERE l.date=? AND l.id<>? AND l.status<>'cancelled' AND COALESCE(l.substitute_id,l.teacher_id)=st.id
		  AND p.number<?+? AND ?<p.number+l.length)
		ORDER BY same DESC,load,st.last_name,st.id`,
		[]string{"id", "name", "sameDepartment", "load", "max"}, dept, from, to, date, self, periods[0], length, periods[0])
}
