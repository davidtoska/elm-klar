package main

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"fmt"
	"net/url"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The absence log (S14, 6.2): the list over attendance marks. It is the one list that needs a
// range: `from` and `to` are required and at most maxLogDays apart, and the only sort is the date,
// newest first, which the (date, id) index serves. The default rule (no status filter) is "not
// present", which the partial index serves. Bulk excuse changes absent and late marks to excused.

const (
	maxLogDays    = 92
	maxExcuseRows = 5000
)

var logStatuses = []string{"absent", "late", "excused", "activity", "present"}

type logRow struct {
	ID        int64  `json:"id"`
	Date      string `json:"date"`
	Period    int    `json:"period"`
	StudentID int64  `json:"studentId"`
	Student   string `json:"student"`
	Group     string `json:"group"`
	Section   string `json:"section"`
	Status    string `json:"status"`
	Minutes   *int   `json:"minutes"`
	Note      string `json:"note"`
	TakenBy   string `json:"takenBy"`
	NoticeID  *int64 `json:"noticeId"`
}

const logColumns = `m.id,m.date,p.number,s.id,s.last_name||', '||s.first_name,COALESCE(g.name,''),sec.name,m.status,m.minutes_late,m.note,COALESCE(u.name,''),m.excused_by_notice_id`

const logFrom = `attendance_marks m JOIN lessons l ON l.id=m.lesson_id JOIN periods p ON p.id=l.period_id JOIN students s ON s.id=m.student_id
	LEFT JOIN groups g ON g.id=s.group_id JOIN sections sec ON sec.id=l.section_id LEFT JOIN users u ON u.id=l.taken_by`

func scanLog(rows *sql.Rows) (logRow, error) {
	var r logRow
	var minutes, notice sql.NullInt64
	if err := rows.Scan(&r.ID, &r.Date, &r.Period, &r.StudentID, &r.Student, &r.Group, &r.Section, &r.Status, &minutes, &r.Note, &r.TakenBy, &notice); err != nil {
		return r, err
	}
	if minutes.Valid {
		v := int(minutes.Int64)
		r.Minutes = &v
	}
	if notice.Valid {
		r.NoticeID = &notice.Int64
	}
	return r, nil
}

// requiredRange reads from and to, both required, at most maxLogDays apart.
func (c *Ctx) requiredRange() (string, string, error) {
	from, err := c.Date("from")
	if err != nil {
		return "", "", err
	}
	to, err := c.Date("to")
	if err != nil {
		return "", "", err
	}
	f := c.Fields()
	if from == "" {
		f.Add("from", "Give the first day.", "Oppgi første dag.")
	}
	if to == "" {
		f.Add("to", "Give the last day.", "Oppgi siste dag.")
	}
	if err = f.Err(); err != nil {
		return "", "", err
	}
	a, _ := time.Parse("2006-01-02", from)
	b, _ := time.Parse("2006-01-02", to)
	if b.Before(a) {
		return "", "", c.Invalid("to", "The last day is before the first.", "Siste dag er før første.")
	}
	if int(b.Sub(a).Hours()/24) > maxLogDays {
		return "", "", c.Invalid("to", fmt.Sprintf("At most %d days at a time.", maxLogDays), fmt.Sprintf("Høyst %d dager om gangen.", maxLogDays))
	}
	return from, to, nil
}

// logSpec is the filter set of the log; the list, the export and the bulk excuse all read their
// rows through it.
func (c *Ctx) logSpec() (*klar.List, error) {
	from, to, err := c.requiredRange()
	if err != nil {
		return nil, err
	}
	l := &klar.List{
		Columns: logColumns, From: logFrom,
		Sorts: map[string]string{"date": "m.date"},
		Sort:  "date", Desc: true, Key: "m.id",
	}
	l.Where("m.date BETWEEN ? AND ?", from, to)
	statuses, err := c.Values("status", logStatuses...)
	if err != nil {
		return nil, err
	}
	if len(statuses) > 0 {
		klar.In(l, "m.status", statuses)
	} else {
		l.Where("m.status <> 'present' AND m.status <> 'activity'")
	}
	years, err := c.Ints("yearLevel")
	if err != nil {
		return nil, err
	}
	if len(years) > 0 {
		l.Where("m.student_id IN (SELECT id FROM students WHERE year_level IN ("+placeholders(len(years))+"))", int64s(years)...)
	}
	groups, err := c.Ints("group")
	if err != nil {
		return nil, err
	}
	if len(groups) > 0 {
		l.Where("m.student_id IN (SELECT id FROM students WHERE group_id IN ("+placeholders(len(groups))+"))", int64s(groups)...)
	}
	sections, err := c.Ints("section")
	if err != nil {
		return nil, err
	}
	if len(sections) > 0 {
		l.Where("m.lesson_id IN (SELECT id FROM lessons WHERE section_id IN ("+placeholders(len(sections))+") AND date BETWEEN ? AND ?)",
			append(int64s(sections), from, to)...)
	}
	no, err := c.Bool("noNotice")
	if err != nil {
		return nil, err
	}
	if no != nil && *no {
		l.Where("m.excused_by_notice_id IS NULL AND m.status IN ('absent','late')")
	}
	if q := c.Param("q"); q != "" {
		p := likePattern(q)
		l.Where(`m.student_id IN (SELECT id FROM students WHERE sort_name LIKE ? ESCAPE '\' OR lower(first_name||' '||last_name) LIKE ? ESCAPE '\' OR lower(number) LIKE ? ESCAPE '\' LIMIT 200)`, p, p, p)
	}
	if c.User.Role == roleTeacher {
		cond, args := c.visibleLessons()
		l.Where("1=1"+cond, args...)
	}
	return l, nil
}

func int64s(v []int64) []any {
	out := make([]any, len(v))
	for i, x := range v {
		out[i] = x
	}
	return out
}

func (s *Server) logList(c *Ctx) (any, error) {
	l, err := c.logSpec()
	if err != nil {
		return nil, err
	}
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanLog(rows) })
}

func (s *Server) logExport(c *Ctx) (any, error) {
	l, err := c.logSpec()
	if err != nil {
		return nil, err
	}
	out := []logRow{}
	total, err := c.All(l, maxExportRows, func(rows *sql.Rows) error {
		r, err := scanLog(rows)
		out = append(out, r)
		return err
	})
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "attendance", 0, fmt.Sprintf("Exported %d absence log rows as CSV", len(out)), nil); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(&buf)
	_ = w.Write([]string{c.Say("Date", "Dato"), c.Say("Period", "Time"), c.Say("Student", "Elev"), c.Say("Group", "Klasse"), c.Say("Section", "Undervisningsgruppe"),
		c.Say("Status", "Status"), c.Say("Minutes late", "Minutter forsent"), c.Say("Note", "Merknad"), c.Say("Taken by", "Tatt av")})
	for _, r := range out {
		minutes := ""
		if r.Minutes != nil {
			minutes = fmt.Sprint(*r.Minutes)
		}
		cells := []string{r.Date, fmt.Sprint(r.Period), r.Student, r.Group, r.Section, r.Status, minutes, r.Note, r.TakenBy}
		for i := range cells {
			cells[i] = formulaGuard(cells[i])
		}
		_ = w.Write(cells)
	}
	if total > maxExportRows {
		_ = w.Write([]string{c.Say("The export stops at 100 000 rows.", "Eksporten stopper ved 100 000 rader.")})
	}
	w.Flush()
	return klar.File{Name: "campus-absence-log-" + schoolDate(c.Now()) + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}

// excuseIn selects marks by ids or by the log's own filters ("all matching").
type excuseIn struct {
	Reason string            `json:"reason"`
	IDs    []int64           `json:"ids"`
	Except []int64           `json:"except"`
	Query  map[string]string `json:"query"`
}

func (c *Ctx) tooManyMarks(n int) error {
	return c.Invalid("query", fmt.Sprintf("%d rows match; narrow the filter to at most %d.", n, maxExcuseRows),
		fmt.Sprintf("%d rader treffer; snevre inn filteret til høyst %d.", n, maxExcuseRows))
}

// excuseSelection answers the ids of the absent and late marks the request names, and how many.
// With limit false it only counts (and never refuses for size).
func (c *Ctx) excuseSelection(in *excuseIn, limit bool) ([]int64, int, error) {
	if len(in.IDs) > 0 {
		if len(in.IDs) > maxExcuseRows {
			return nil, len(in.IDs), c.tooManyMarks(len(in.IDs))
		}
		ids := []int64{}
		rows, err := c.DB.Query(`SELECT id FROM attendance_marks WHERE id IN (`+placeholders(len(in.IDs))+`) AND status IN ('absent','late') ORDER BY id`, int64s(in.IDs)...)
		if err != nil {
			return nil, 0, err
		}
		defer rows.Close()
		for rows.Next() {
			var id int64
			if err = rows.Scan(&id); err != nil {
				return nil, 0, err
			}
			ids = append(ids, id)
		}
		return ids, len(ids), rows.Err()
	}
	if in.Query == nil {
		return nil, 0, c.Invalid("query", "Choose rows or give a filter.", "Velg rader eller oppgi et filter.")
	}
	vals := url.Values{}
	for k, v := range in.Query {
		switch k {
		case "from", "to", "status", "yearLevel", "group", "section", "noNotice", "q":
			vals.Set(k, v)
		default:
			return nil, 0, c.Invalid("query", "Unknown filter "+k+".", "Ukjent filter "+k+".")
		}
	}
	c.R.URL.RawQuery = vals.Encode()
	l, err := c.logSpec()
	if err != nil {
		return nil, 0, err
	}
	l.Where("m.status IN ('absent','late')")
	if len(in.Except) > 0 {
		l.Where("m.id NOT IN ("+placeholders(len(in.Except))+")", int64s(in.Except)...)
	}
	l.Columns = "m.id"
	if !limit {
		total, err := c.All(l, 0, nil)
		return nil, total, err
	}
	ids := []int64{}
	total, err := c.All(l, maxExcuseRows, func(rows *sql.Rows) error {
		var id int64
		err := rows.Scan(&id)
		ids = append(ids, id)
		return err
	})
	if err != nil {
		return nil, 0, err
	}
	if total > maxExcuseRows {
		return nil, total, c.tooManyMarks(total)
	}
	return ids, total, nil
}

// excuseCount is the count the client shows before the excuse runs: marks that would change.
func (s *Server) excuseCount(c *Ctx) (any, error) {
	var in excuseIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if len(in.IDs) > 0 {
		_, n, err := c.excuseSelection(&in, true)
		if err != nil && n == 0 {
			return nil, err
		}
		return map[string]any{"count": n, "limit": maxExcuseRows}, nil
	}
	_, n, err := c.excuseSelection(&in, false)
	if err != nil {
		return nil, err
	}
	return map[string]any{"count": n, "limit": maxExcuseRows}, nil
}

// excuse marks the selected absent and late rows excused (an office decision, no notice), writes
// the reason as the note where there is none, and recounts lessons and student_days.
func (s *Server) excuse(c *Ctx) (any, error) {
	var in excuseIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Reason == "" {
		return nil, c.Invalid("reason", "Give a reason.", "Oppgi en grunn.")
	}
	if len([]rune(in.Reason)) > 200 {
		return nil, c.Invalid("reason", "At most 200 characters.", "Høyst 200 tegn.")
	}
	ids, _, err := c.excuseSelection(&in, true)
	if err != nil {
		return nil, err
	}
	if len(ids) == 0 {
		return nil, c.Invalid("query", "No absent or late marks match.", "Ingen fravær eller forsentkomming treffer.")
	}
	lessons, days := map[int64]bool{}, map[string]map[int64]bool{}
	for start := 0; start < len(ids); start += 500 {
		end := min(start+500, len(ids))
		chunk := int64s(ids[start:end])
		rows, err := c.DB.Query(`SELECT lesson_id,date,student_id FROM attendance_marks WHERE id IN (`+placeholders(len(chunk))+`)`, chunk...)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var lesson, student int64
			var date string
			if err = rows.Scan(&lesson, &date, &student); err != nil {
				rows.Close()
				return nil, err
			}
			lessons[lesson] = true
			if days[date] == nil {
				days[date] = map[int64]bool{}
			}
			days[date][student] = true
		}
		if err = rows.Close(); err != nil {
			return nil, err
		}
		if _, err = c.DB.Exec(`UPDATE attendance_marks SET status='excused',minutes_late=NULL,note=CASE WHEN note='' THEN ? ELSE note END,version=version+1
			WHERE id IN (`+placeholders(len(chunk))+`) AND status IN ('absent','late')`, append([]any{in.Reason}, chunk...)...); err != nil {
			return nil, err
		}
	}
	for id := range lessons {
		if err = c.recountLesson(id); err != nil {
			return nil, err
		}
	}
	for date, set := range days {
		students := make([]any, 0, len(set))
		for id := range set {
			students = append(students, id)
		}
		if err = c.recountDays(date, students); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("attendance.excuse", "attendance", 0, fmt.Sprintf("%d absence marks excused in bulk: %s", len(ids), in.Reason), map[string]any{"count": len(ids), "reason": in.Reason}); err != nil {
		return nil, err
	}
	return map[string]any{"count": len(ids)}, nil
}
