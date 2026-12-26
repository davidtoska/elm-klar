package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Cover planning (S27, 5.2). staff_absences says who is away; the lessons of an absent teacher on a
// date are the lessons to cover; the ranked free teachers come from the same query as the
// free-teachers route. Assigning is the lesson PATCH with substituteId.

const maxAbsenceDays = 120

var absenceReasons = []string{"illness", "course", "leave", "other"}

// freeTeacherRows lists the teachers with no lesson in the periods and not away that date: the
// department of the lesson first, then the lowest weekly load. A teacher whose week would pass the maximum
// comes last and is marked `full`, since assigning them is refused.
func freeTeacherRows(db DB, date string, period, length int, self, dept int64) ([]map[string]any, error) {
	from, to := weekOf(date)
	free, err := rowsToList(db, `SELECT st.id,st.first_name||' '||st.last_name,COALESCE(st.department_id,0)=? AS same,
		(SELECT COALESCE(SUM(l.length),0) FROM lessons l WHERE COALESCE(l.substitute_id,l.teacher_id)=st.id AND l.date BETWEEN ? AND ? AND l.status<>'cancelled') AS load,st.max_weekly_lessons
		FROM staff st WHERE st.kind='teacher' AND st.active=1
		AND NOT EXISTS (SELECT 1 FROM staff_absences a WHERE a.staff_id=st.id AND ? BETWEEN a.from_date AND a.to_date)
		AND NOT EXISTS (
		  SELECT 1 FROM lessons l JOIN periods p ON p.id=l.period_id WHERE l.date=? AND l.id<>? AND l.status<>'cancelled' AND COALESCE(l.substitute_id,l.teacher_id)=st.id
		  AND p.number<?+? AND ?<p.number+l.length)
		ORDER BY load+?>st.max_weekly_lessons,same DESC,load,st.last_name,st.id`,
		[]string{"id", "name", "sameDepartment", "load", "max"}, dept, from, to, date, date, self, period, length, period, length)
	for _, t := range free {
		load, _ := t["load"].(int64)
		most, _ := t["max"].(int64)
		t["full"] = load+int64(length) > most
	}
	return free, err
}

type absenceRow struct {
	ID      int64  `json:"id"`
	Version int64  `json:"version"`
	StaffID int64  `json:"staffId"`
	Name    string `json:"name"`
	From    string `json:"from"`
	To      string `json:"to"`
	Reason  string `json:"reason"`
	Note    string `json:"note"`
	Lessons int    `json:"lessons,omitempty"`
}

const absenceSelect = `SELECT a.id,a.version,a.staff_id,st.first_name||' '||st.last_name,a.from_date,a.to_date,a.reason,a.note
	FROM staff_absences a JOIN staff st ON st.id=a.staff_id`

func scanAbsence(row interface{ Scan(...any) error }) (absenceRow, error) {
	var a absenceRow
	err := row.Scan(&a.ID, &a.Version, &a.StaffID, &a.Name, &a.From, &a.To, &a.Reason, &a.Note)
	return a, err
}

func (c *Ctx) loadAbsence(id int64) (absenceRow, error) {
	a, err := scanAbsence(c.DB.QueryRow(absenceSelect+` WHERE a.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return a, c.NotFound()
	}
	return a, err
}

func (c *Ctx) absencesOn(date string) ([]absenceRow, error) {
	rows, err := c.DB.Query(absenceSelect+` WHERE ? BETWEEN a.from_date AND a.to_date ORDER BY st.last_name,st.first_name,a.id`, date)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []absenceRow{}
	for rows.Next() {
		a, err := scanAbsence(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return out, rows.Err()
}

// coverGet answers one date: the absent teachers and the lessons that were or are theirs, each with
// the ranked free teachers while it has no cover.
func (s *Server) coverGet(c *Ctx) (any, error) {
	date, err := c.Date("date")
	if err != nil {
		return nil, err
	}
	if date == "" {
		date = schoolDate(c.Now())
	}
	absent, err := c.absencesOn(date)
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT l.id,l.version,s.name,p.number,l.length,p.starts_min,p.ends_min,COALESCE(r.code,''),
		l.teacher_id,COALESCE(t.first_name||' '||t.last_name,''),l.substitute_id,COALESCE(sb.first_name||' '||sb.last_name,''),
		COALESCE(co.department_id,0),
		EXISTS (SELECT 1 FROM staff_absences a WHERE a.staff_id=COALESCE(l.substitute_id,l.teacher_id) AND ? BETWEEN a.from_date AND a.to_date)
		FROM lessons l JOIN sections s ON s.id=l.section_id JOIN courses co ON co.id=s.course_id JOIN periods p ON p.id=l.period_id
		LEFT JOIN rooms r ON r.id=l.room_id LEFT JOIN staff t ON t.id=l.teacher_id LEFT JOIN staff sb ON sb.id=l.substitute_id
		WHERE l.date=? AND l.status<>'cancelled' AND (
		  EXISTS (SELECT 1 FROM staff_absences a WHERE a.staff_id=l.teacher_id AND ? BETWEEN a.from_date AND a.to_date)
		  OR EXISTS (SELECT 1 FROM staff_absences a WHERE a.staff_id=l.substitute_id AND ? BETWEEN a.from_date AND a.to_date))
		ORDER BY p.number,s.name,l.id`, date, date, date, date)
	if err != nil {
		return nil, err
	}
	type lesson struct {
		m             map[string]any
		period, len   int
		id, dept      int64
		needsCoverNow bool
	}
	var list []lesson
	for rows.Next() {
		var id, version, dept int64
		var section, room, teacher, substitute string
		var period, length, starts, ends int
		var teacherID, substituteID sql.NullInt64
		var uncovered bool
		if err = rows.Scan(&id, &version, &section, &period, &length, &starts, &ends, &room, &teacherID, &teacher, &substituteID, &substitute, &dept, &uncovered); err != nil {
			rows.Close()
			return nil, err
		}
		m := map[string]any{"lessonId": id, "version": version, "section": section, "period": period, "length": length,
			"startsMin": starts, "endsMin": ends, "room": room, "teacherId": teacherID.Int64, "teacher": teacher,
			"substituteId": substituteID.Int64, "substitute": substitute, "covered": substituteID.Valid && !uncovered}
		list = append(list, lesson{m: m, period: period, len: length, id: id, dept: dept, needsCoverNow: uncovered})
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return nil, err
	}
	out := make([]map[string]any, 0, len(list))
	counts := map[int64]int{}
	for _, l := range list {
		if tid, _ := l.m["teacherId"].(int64); tid != 0 {
			counts[tid]++
		}
		l.m["free"] = []map[string]any{}
		if l.needsCoverNow {
			free, err := freeTeacherRows(c.DB, date, l.period, l.len, l.id, l.dept)
			if err != nil {
				return nil, err
			}
			l.m["free"] = free
		}
		out = append(out, l.m)
	}
	for i := range absent {
		absent[i].Lessons = counts[absent[i].StaffID]
	}
	uncovered := 0
	for _, l := range out {
		if l["covered"] == false {
			uncovered++
		}
	}
	return map[string]any{"date": date, "absent": absent, "lessons": out, "uncovered": uncovered}, nil
}

// uncoveredLessons counts the lessons of a date whose teacher is away and that have no cover (the tile).
func uncoveredLessons(db DB, date string) (int, error) {
	var n int
	err := db.QueryRow(`SELECT count(*) FROM lessons l WHERE l.date=? AND l.status<>'cancelled' AND EXISTS (
		SELECT 1 FROM staff_absences a WHERE a.staff_id=COALESCE(l.substitute_id,l.teacher_id) AND ? BETWEEN a.from_date AND a.to_date)`, date, date).Scan(&n)
	return n, err
}

func (s *Server) absencesList(c *Ctx) (any, error) {
	from, err := c.Date("from")
	if err != nil {
		return nil, err
	}
	to, err := c.Date("to")
	if err != nil {
		return nil, err
	}
	if from == "" {
		from = schoolDate(c.Now())
	}
	if to == "" {
		to = "9999-12-31"
	}
	rows, err := c.DB.Query(absenceSelect+` WHERE a.to_date>=? AND a.from_date<=? ORDER BY a.from_date,st.last_name,a.id LIMIT 200`, from, to)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []absenceRow{}
	for rows.Next() {
		a, err := scanAbsence(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, a)
	}
	return map[string]any{"items": items}, rows.Err()
}

type staffAbsenceIn struct {
	Version int64  `json:"version"`
	StaffID int64  `json:"staffId"`
	From    string `json:"from"`
	To      string `json:"to"`
	Reason  string `json:"reason"`
	Note    string `json:"note"`
}

func (c *Ctx) validateAbsence(in *staffAbsenceIn, id int64) error {
	v := c.Fields()
	in.Note = strings.TrimSpace(in.Note)
	var n int
	if in.StaffID != 0 {
		_ = c.DB.QueryRow(`SELECT count(*) FROM staff WHERE id=? AND kind='teacher' AND active=1`, in.StaffID).Scan(&n)
	}
	if n == 0 {
		v.Add("staffId", "Choose a teacher.", "Velg en lærer.")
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
		case int(b.Sub(a).Hours()/24)+1 > maxAbsenceDays:
			v.Add("to", fmt.Sprintf("At most %d days in one absence.", maxAbsenceDays), fmt.Sprintf("Høyst %d dager i ett fravær.", maxAbsenceDays))
		default:
			var clash int
			_ = c.DB.QueryRow(`SELECT count(*) FROM staff_absences WHERE staff_id=? AND id<>? AND from_date<=? AND to_date>=?`, in.StaffID, id, in.To, in.From).Scan(&clash)
			if clash > 0 && n > 0 {
				v.Add("from", "This teacher is already away on some of these days.", "Læreren er allerede borte noen av disse dagene.")
			}
		}
	}
	known := false
	for _, r := range absenceReasons {
		known = known || r == in.Reason
	}
	if !known {
		v.Add("reason", "Choose a reason.", "Velg en grunn.")
	}
	if len([]rune(in.Note)) > 300 {
		v.Add("note", "At most 300 characters.", "Høyst 300 tegn.")
	}
	return v.Err()
}

func (s *Server) absenceCreate(c *Ctx) (any, error) {
	var in staffAbsenceIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateAbsence(&in, 0); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO staff_absences(staff_id,from_date,to_date,reason,note,recorded_by,recorded_at) VALUES(?,?,?,?,?,?,?)`,
		in.StaffID, in.From, in.To, in.Reason, in.Note, c.User.ID, formatMoment(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	a, err := c.loadAbsence(id)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("absence.create", "staff_absence", id, fmt.Sprintf("%s away %s to %s", a.Name, a.From, a.To), a); err != nil {
		return nil, err
	}
	c.Status = 201
	return a, nil
}

func (s *Server) absenceUpdate(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in staffAbsenceIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	before, err := c.loadAbsence(id)
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	in.StaffID = before.StaffID
	if err = c.validateAbsence(&in, id); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE staff_absences SET from_date=?,to_date=?,reason=?,note=?,version=version+1 WHERE id=? AND version=?`,
		in.From, in.To, in.Reason, in.Note, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, changedFirst(c, "absence", before)
	}
	a, err := c.loadAbsence(id)
	if err != nil {
		return nil, err
	}
	if err = c.Audit("absence.update", "staff_absence", id, fmt.Sprintf("%s away %s to %s changed", a.Name, a.From, a.To), a); err != nil {
		return nil, err
	}
	return a, nil
}

func (s *Server) absenceDelete(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	a, err := c.loadAbsence(id)
	if err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM staff_absences WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err = c.Audit("absence.delete", "staff_absence", id, fmt.Sprintf("%s's absence %s to %s deleted", a.Name, a.From, a.To), a); err != nil {
		return nil, err
	}
	return map[string]any{"deleted": id}, nil
}
