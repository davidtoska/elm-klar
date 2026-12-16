package main

import (
	"bytes"
	"encoding/csv"
	"fmt"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The attendance report (S14, 5, 6.1): the rate by week, by year level and as a heat map of
// weekday by period, from one answer. It reads student_days and the counters of lessons, never
// attendance_marks. The rate is (marks - absent - excused) / marks in basis points: late counts
// as present, as everywhere else.

type reportFigures struct {
	Marks   int `json:"marks"`
	Absent  int `json:"absent"`
	Late    int `json:"late"`
	Excused int `json:"excused"`
	RateBp  int `json:"rateBp"`
}

func (f *reportFigures) finish() {
	f.RateBp = 0
	if f.Marks > 0 {
		f.RateBp = (f.Marks - f.Absent - f.Excused) * 10000 / f.Marks
	}
}

type reportWeek struct {
	Week string `json:"week"` // the Monday of the week
	reportFigures
}

type reportYear struct {
	YearLevel int `json:"yearLevel"`
	reportFigures
}

type reportCell struct {
	Weekday int `json:"weekday"` // 1 Monday to 5 Friday
	Period  int `json:"period"`
	reportFigures
}

type attendanceReport struct {
	From   string        `json:"from"`
	To     string        `json:"to"`
	Total  reportFigures `json:"total"`
	Weeks  []reportWeek  `json:"weeks"`
	Years  []reportYear  `json:"years"`
	Heat   []reportCell  `json:"heat"`
	Period []int         `json:"periods"`
}

func mondayOf(date string) string {
	t, err := time.Parse("2006-01-02", date)
	if err != nil {
		return date
	}
	back := (int(t.Weekday()) + 6) % 7
	return t.AddDate(0, 0, -back).Format("2006-01-02")
}

func (c *Ctx) buildAttendanceReport() (*attendanceReport, error) {
	from, err := c.Date("from")
	if err != nil {
		return nil, err
	}
	to, err := c.Date("to")
	if err != nil {
		return nil, err
	}
	f := c.Fields()
	if from == "" {
		f.Add("from", "Give the first day.", "Oppgi første dag.")
	}
	if to == "" {
		f.Add("to", "Give the last day.", "Oppgi siste dag.")
	}
	if err = f.Err(); err != nil {
		return nil, err
	}
	a, _ := time.Parse("2006-01-02", from)
	b, _ := time.Parse("2006-01-02", to)
	if b.Before(a) {
		return nil, c.Invalid("to", "The last day is before the first.", "Siste dag er før første.")
	}
	if int(b.Sub(a).Hours()/24) > 366 {
		return nil, c.Invalid("to", "At most one year at a time.", "Høyst ett år om gangen.")
	}
	r := &attendanceReport{From: from, To: to, Weeks: []reportWeek{}, Years: []reportYear{}, Heat: []reportCell{}, Period: []int{}}
	rows, err := c.DB.Query(`SELECT date,sum(marks),sum(absent),sum(late),sum(excused) FROM student_days WHERE date BETWEEN ? AND ? GROUP BY date ORDER BY date`, from, to)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var d string
		var g reportFigures
		if err = rows.Scan(&d, &g.Marks, &g.Absent, &g.Late, &g.Excused); err != nil {
			rows.Close()
			return nil, err
		}
		w := mondayOf(d)
		if len(r.Weeks) == 0 || r.Weeks[len(r.Weeks)-1].Week != w { // dates arrive in order
			r.Weeks = append(r.Weeks, reportWeek{Week: w})
		}
		cur := &r.Weeks[len(r.Weeks)-1]
		cur.Marks += g.Marks
		cur.Absent += g.Absent
		cur.Late += g.Late
		cur.Excused += g.Excused
		r.Total.Marks += g.Marks
		r.Total.Absent += g.Absent
		r.Total.Late += g.Late
		r.Total.Excused += g.Excused
	}
	if err = rows.Close(); err != nil {
		return nil, err
	}
	for i := range r.Weeks {
		r.Weeks[i].finish()
	}
	r.Total.finish()
	rows, err = c.DB.Query(`SELECT s.year_level,sum(d.marks),sum(d.absent),sum(d.late),sum(d.excused) FROM student_days d JOIN students s ON s.id=d.student_id
		WHERE d.date BETWEEN ? AND ? GROUP BY s.year_level ORDER BY s.year_level`, from, to)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var y reportYear
		if err = rows.Scan(&y.YearLevel, &y.Marks, &y.Absent, &y.Late, &y.Excused); err != nil {
			rows.Close()
			return nil, err
		}
		y.finish()
		r.Years = append(r.Years, y)
	}
	if err = rows.Close(); err != nil {
		return nil, err
	}
	rows, err = c.DB.Query(`SELECT CAST(strftime('%w',l.date) AS INTEGER),p.number,sum(l.present_count+l.absent_count+l.late_count+l.excused_count),sum(l.absent_count),sum(l.late_count),sum(l.excused_count)
		FROM lessons l JOIN periods p ON p.id=l.period_id
		WHERE l.date BETWEEN ? AND ? AND l.register_status='taken' AND l.status<>'cancelled' GROUP BY 1,2 ORDER BY 1,2`, from, to)
	if err != nil {
		return nil, err
	}
	seen := map[int]bool{}
	for rows.Next() {
		var h reportCell
		if err = rows.Scan(&h.Weekday, &h.Period, &h.Marks, &h.Absent, &h.Late, &h.Excused); err != nil {
			rows.Close()
			return nil, err
		}
		if h.Weekday < 1 || h.Weekday > 5 {
			continue
		}
		h.finish()
		r.Heat = append(r.Heat, h)
		if !seen[h.Period] {
			seen[h.Period] = true
			r.Period = append(r.Period, h.Period)
		}
	}
	if err = rows.Close(); err != nil {
		return nil, err
	}
	sortInts(r.Period)
	return r, nil
}

func sortInts(v []int) {
	for i := 1; i < len(v); i++ {
		for j := i; j > 0 && v[j] < v[j-1]; j-- {
			v[j], v[j-1] = v[j-1], v[j]
		}
	}
}

func (s *Server) attendanceReport(c *Ctx) (any, error) { return c.buildAttendanceReport() }

func (s *Server) attendanceReportCSV(c *Ctx) (any, error) {
	r, err := c.buildAttendanceReport()
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "report", 0, "Exported the attendance report as CSV", nil); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(&buf)
	_ = w.Write([]string{c.Say("Kind", "Type"), c.Say("Period", "Periode"), c.Say("Marks", "Registreringer"), c.Say("Absent", "Fravær"), c.Say("Late", "Forsent"),
		c.Say("Excused", "Gyldig fravær"), c.Say("Attendance %", "Oppmøte %")})
	pct := func(f reportFigures) string { return fmt.Sprintf("%d.%02d", f.RateBp/100, f.RateBp%100) }
	row := func(kind, label string, f reportFigures) {
		_ = w.Write([]string{kind, label, fmt.Sprint(f.Marks), fmt.Sprint(f.Absent), fmt.Sprint(f.Late), fmt.Sprint(f.Excused), pct(f)})
	}
	for _, x := range r.Weeks {
		row(c.Say("Week", "Uke"), x.Week, x.reportFigures)
	}
	for _, y := range r.Years {
		row(c.Say("Year level", "Trinn"), fmt.Sprint(y.YearLevel), y.reportFigures)
	}
	w.Flush()
	return klar.File{Name: "campus-attendance-report-" + schoolDate(c.Now()) + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}
