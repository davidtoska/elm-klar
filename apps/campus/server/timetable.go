package main

import (
	"database/sql"
	"errors"
	"fmt"
)

type Slot struct {
	ID        int64  `json:"id"`
	Course    int64  `json:"course"`
	CourseTag string `json:"courseCode"`
	Title     string `json:"courseName"`
	Class     string `json:"className"`
	Teacher   string `json:"teacherName"`
	Room      int64  `json:"room"`
	RoomName  string `json:"roomName"`
	Weekday   int    `json:"weekday"`
	StartMin  int    `json:"startMin"`
	EndMin    int    `json:"endMin"`
}

const slotSelect = `SELECT ts.id,ts.course,co.code,co.name,cl.name,u.name,ts.room,r.name,ts.weekday,ts.start_min,ts.end_min FROM timetable_slots ts JOIN courses co ON co.id=ts.course JOIN classes cl ON cl.id=co.class JOIN users u ON u.id=co.teacher JOIN rooms r ON r.id=ts.room `

func (c *Ctx) slots(cond string, args ...any) ([]Slot, error) {
	rows, err := c.db.Query(slotSelect+cond+` ORDER BY ts.weekday,ts.start_min,r.name`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Slot{}
	for rows.Next() {
		var s Slot
		if err = rows.Scan(&s.ID, &s.Course, &s.CourseTag, &s.Title, &s.Class, &s.Teacher, &s.Room, &s.RoomName, &s.Weekday, &s.StartMin, &s.EndMin); err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	return out, rows.Err()
}

// timetable lists lessons for the TimeGrid: filter by room, teacher or class.
func (s *Server) timetable(c *Ctx) (any, error) {
	w := &where{}
	for _, f := range [][2]string{{"room", "ts.room"}, {"teacher", "co.teacher"}, {"class", "co.class"}, {"course", "ts.course"}} {
		if err := c.intFilter(w, f[0], f[1]); err != nil {
			return nil, err
		}
	}
	items, err := c.slots(w.sql(), w.args...)
	return map[string]any{"items": items}, err
}

type slotInput struct {
	Course   int64 `json:"course"`
	Room     int64 `json:"room"`
	Weekday  int   `json:"weekday"`
	StartMin int   `json:"startMin"`
	EndMin   int   `json:"endMin"`
}

func hhmm(m int) string { return fmt.Sprintf("%02d:%02d", m/60, m%60) }

// checkSlot validates a lesson and rejects overlaps for the room, the teacher and the class.
func (c *Ctx) checkSlot(in slotInput, selfID int64) error {
	f := map[string]string{}
	if in.Weekday < 1 || in.Weekday > 5 {
		f["weekday"] = "Weekday must be 1 (Monday) to 5 (Friday)."
	}
	if in.StartMin < 7*60 || in.EndMin > 19*60 || in.StartMin >= in.EndMin {
		f["startMin"] = "Lessons run between 07:00 and 19:00 and must end after they start."
	}
	var teacher, class int64
	if err := c.db.QueryRow(`SELECT teacher,class FROM courses WHERE id=?`, in.Course).Scan(&teacher, &class); errors.Is(err, sql.ErrNoRows) {
		f["course"] = "Choose a course."
	} else if err != nil {
		return err
	}
	var n int
	if err := c.db.QueryRow(`SELECT count(*) FROM rooms WHERE id=?`, in.Room).Scan(&n); err != nil {
		return err
	}
	if n == 0 {
		f["room"] = "Choose a room."
	}
	if len(f) > 0 {
		return invalid(f)
	}
	overlap := `ts.weekday=? AND ts.start_min<? AND ts.end_min>? AND ts.id<>?`
	for _, chk := range []struct{ field, join, what string }{
		{"room", `ts.room=?`, "The room is already booked"},
		{"course", `co.teacher=?`, "The teacher already teaches"},
		{"class", `co.class=?`, "The class already has a lesson"},
	} {
		arg := any(in.Room)
		if chk.field == "course" {
			arg = teacher
		} else if chk.field == "class" {
			arg = class
		}
		var code string
		var start, end int
		err := c.db.QueryRow(`SELECT co.code,ts.start_min,ts.end_min FROM timetable_slots ts JOIN courses co ON co.id=ts.course WHERE `+chk.join+` AND `+overlap+` LIMIT 1`, arg, in.Weekday, in.EndMin, in.StartMin, selfID).Scan(&code, &start, &end)
		if err == nil {
			field := "room"
			if chk.field == "course" {
				field = "course"
			} else if chk.field == "class" {
				field = "course"
			}
			return &Problem{Status: 409, Code: "slot_clash", Message: fmt.Sprintf("%s at that time (%s %s-%s).", chk.what, code, hhmm(start), hhmm(end)), Fields: map[string]string{field: fmt.Sprintf("%s at that time (%s %s-%s).", chk.what, code, hhmm(start), hhmm(end))}}
		}
		if !errors.Is(err, sql.ErrNoRows) {
			return err
		}
	}
	return nil
}

func (s *Server) createSlot(c *Ctx) (int, any, error) {
	var in slotInput
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	if err := c.checkSlot(in, 0); err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`INSERT INTO timetable_slots(course,room,weekday,start_min,end_min) VALUES(?,?,?,?,?)`, in.Course, in.Room, in.Weekday, in.StartMin, in.EndMin)
	if err != nil {
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	c.note("create", "timetable_slot", id, fmt.Sprintf("Scheduled course %d on day %d at %s", in.Course, in.Weekday, hhmm(in.StartMin)))
	items, err := c.slots(`WHERE ts.id=?`, id)
	if err != nil || len(items) == 0 {
		return 0, nil, err
	}
	return 201, items[0], nil
}

func (s *Server) updateSlot(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in slotInput
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	if err = c.checkSlot(in, id); err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`UPDATE timetable_slots SET course=?,room=?,weekday=?,start_min=?,end_min=? WHERE id=?`, in.Course, in.Room, in.Weekday, in.StartMin, in.EndMin, id)
	if err != nil {
		return 0, nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return 0, nil, errNotFound
	}
	c.note("update", "timetable_slot", id, fmt.Sprintf("Moved lesson to day %d at %s", in.Weekday, hhmm(in.StartMin)))
	items, err := c.slots(`WHERE ts.id=?`, id)
	if err != nil || len(items) == 0 {
		return 0, nil, err
	}
	return 200, items[0], nil
}

func (s *Server) deleteSlot(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`DELETE FROM timetable_slots WHERE id=?`, id)
	if err != nil {
		return 0, nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return 0, nil, errNotFound
	}
	c.note("delete", "timetable_slot", id, "Removed lesson")
	return 204, nil, nil
}
