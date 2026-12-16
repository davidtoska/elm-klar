package main

import (
	"bytes"
	"encoding/csv"
	"fmt"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The grades report (S19, 5.5): final marks of a term per course and per section, from the
// enrolments. Pass is 2 to 6; 1 and IV are not passes. Sections without a mark do not count.

type gradeFigures struct {
	Marks        int              `json:"marks"`
	Distribution []map[string]any `json:"distribution"`
	PassRateBp   int              `json:"passRateBp"`
	IVShareBp    int              `json:"ivShareBp"`
	counts       map[string]int
}

func newFigures() *gradeFigures { return &gradeFigures{counts: map[string]int{}} }

func (g *gradeFigures) add(mark string, n int) {
	g.counts[mark] += n
	g.Marks += n
}

func (g *gradeFigures) finish() {
	g.Distribution = distributionOf(g.counts)
	pass := 0
	for _, m := range []string{"2", "3", "4", "5", "6"} {
		pass += g.counts[m]
	}
	g.PassRateBp, g.IVShareBp = 0, 0
	if g.Marks > 0 {
		g.PassRateBp = pass * 10000 / g.Marks
		g.IVShareBp = g.counts["IV"] * 10000 / g.Marks
	}
}

type gradeSection struct {
	ID         int64  `json:"sectionId"`
	Name       string `json:"name"`
	Course     string `json:"course"`
	Department string `json:"department"`
	AvgBp      *int   `json:"averageBp"`
	*gradeFigures
}

type gradeCourse struct {
	Code  string `json:"code"`
	Title string `json:"title"`
	*gradeFigures
}

func (c *Ctx) buildGradesReport() (map[string]any, error) {
	term, err := c.cardTerm()
	if err != nil {
		return nil, err
	}
	if term == 0 {
		term = gradingTermID(c.DB)
	}
	dept := c.Param("department")
	where, args := ` WHERE s.term_id=? AND s.status<>'cancelled' AND e.status IN ('enrolled','completed') AND e.final_mark IS NOT NULL`, []any{term}
	if dept != "" {
		var d int64
		if _, err = fmt.Sscan(dept, &d); err != nil {
			return nil, c.Invalid("department", "The department is a number.", "Avdelingen er et tall.")
		}
		where += ` AND c.department_id=?`
		args = append(args, d)
	}
	rows, err := c.DB.Query(`SELECT s.id,s.name,c.code,c.title,d.name,e.final_mark,count(*),COALESCE(sum(e.final_percent_bp),0),count(e.final_percent_bp)
		FROM enrollments e JOIN sections s ON s.id=e.section_id JOIN courses c ON c.id=s.course_id JOIN departments d ON d.id=c.department_id`+where+`
		GROUP BY s.id,e.final_mark ORDER BY c.title,s.name,s.id`, args...)
	if err != nil {
		return nil, err
	}
	total := newFigures()
	var sections []*gradeSection
	bySection := map[int64]*gradeSection{}
	sums := map[int64][2]int{}
	courses := []*gradeCourse{}
	byCourse := map[string]*gradeCourse{}
	for rows.Next() {
		var id int64
		var name, code, title, dep, mark string
		var n, sum, withPct int
		if err = rows.Scan(&id, &name, &code, &title, &dep, &mark, &n, &sum, &withPct); err != nil {
			rows.Close()
			return nil, err
		}
		sec := bySection[id]
		if sec == nil {
			sec = &gradeSection{ID: id, Name: name, Course: title, Department: dep, gradeFigures: newFigures()}
			bySection[id] = sec
			sections = append(sections, sec)
		}
		cr := byCourse[code]
		if cr == nil {
			cr = &gradeCourse{Code: code, Title: title, gradeFigures: newFigures()}
			byCourse[code] = cr
			courses = append(courses, cr)
		}
		sec.add(mark, n)
		cr.add(mark, n)
		total.add(mark, n)
		x := sums[id]
		sums[id] = [2]int{x[0] + sum, x[1] + withPct}
	}
	if err = rows.Close(); err != nil {
		return nil, err
	}
	for _, sec := range sections {
		sec.finish()
		if x := sums[sec.ID]; x[1] > 0 {
			avg := x[0] / x[1]
			sec.AvgBp = &avg
		}
	}
	for _, cr := range courses {
		cr.finish()
	}
	total.finish()
	if sections == nil {
		sections = []*gradeSection{}
	}
	return map[string]any{"termId": term, "total": total, "courses": courses, "sections": sections}, nil
}

func (s *Server) gradesReport(c *Ctx) (any, error) { return c.buildGradesReport() }

func (s *Server) gradesReportCSV(c *Ctx) (any, error) {
	r, err := c.buildGradesReport()
	if err != nil {
		return nil, err
	}
	if err = c.Audit("export.csv", "report", 0, "Exported the grades report as CSV", nil); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(&buf)
	head := []string{c.Say("Section", "Seksjon"), c.Say("Course", "Fag"), c.Say("Marks", "Karakterer")}
	head = append(head, markOrder...)
	head = append(head, c.Say("Pass %", "Bestått %"), c.Say("IV %", "IV %"))
	_ = w.Write(head)
	pct := func(bp int) string { return fmt.Sprintf("%d.%02d", bp/100, bp%100) }
	for _, sec := range r["sections"].([]*gradeSection) {
		row := []string{sec.Name, sec.Course, fmt.Sprint(sec.Marks)}
		for _, m := range markOrder {
			row = append(row, fmt.Sprint(sec.counts[m]))
		}
		row = append(row, pct(sec.PassRateBp), pct(sec.IVShareBp))
		_ = w.Write(row)
	}
	w.Flush()
	return klar.File{Name: "campus-grades-report-" + schoolDate(c.Now()) + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}
