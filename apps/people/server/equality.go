package main

import (
	"bytes"
	"encoding/csv"
	"fmt"
	"slices"
	"strconv"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The equality statement (plan screen 29, S21b): what an employer in Norway publishes about
// pay and conditions by gender. It covers the people employed in Norway on the last day of
// the year (today for the current year; contractors are not employees), by level group, with the pay, share and level they
// had on that day.
//
// It never shows one person's pay. A group with fewer than equalityMinimum women or men is
// withheld: the answer has no figure of it, only that it is withheld. When the
// withheld groups together have fewer than equalityMinimum women or men, "all levels" is
// withheld too, because the difference would give them away.
// Parental leave is withheld for a gender where fewer than equalityMinimum took any.

const (
	equalityMinimum = 5
	equalityYears   = 5
)

var equalityGroups = []struct {
	key      string
	from, to int
}{{"1-2", 1, 2}, {"3-4", 3, 4}, {"5-7", 5, 7}}

type equalityPerson struct {
	gender    string
	level     int
	fte       int
	temporary bool
	salary    int64 // in øre, for a full position
	leaveC    int   // parental leave in centidays in the year
}

// equalitySide is the figures of one gender in a group.
type equalitySide struct {
	Count         int      `json:"count"`
	AverageMinor  int64    `json:"averageMinor"`
	MedianMinor   int64    `json:"medianMinor"`
	PartTime      float64  `json:"partTime"`      // percent
	Temporary     float64  `json:"temporary"`     // percent
	ParentalWeeks *float64 `json:"parentalWeeks"` // per person who took leave; null: withheld
}

type equalityRow struct {
	Group         string        `json:"group"`
	Withheld      bool          `json:"withheld"`
	Women         *equalitySide `json:"women"`
	Men           *equalitySide `json:"men"`
	AverageOfMen  *float64      `json:"averagePercent"` // women's average pay in percent of men's
	MedianPercent *float64      `json:"medianPercent"`
}

type equalityReport struct {
	Year    int           `json:"year"`
	Years   []int         `json:"years"`
	AsOf    string        `json:"asOf"`
	Company string        `json:"company"`
	Minimum int           `json:"minimum"`
	Groups  []equalityRow `json:"groups"`
}

func (s *Server) equalityYear(q *req) (int, []int, error) {
	now, _ := time.Parse("2006-01-02", s.today())
	years := []int{}
	for i := 0; i < equalityYears; i++ {
		years = append(years, now.Year()-i)
	}
	text := q.r.URL.Query().Get("year")
	if text == "" {
		return now.Year(), years, nil
	}
	year, err := strconv.Atoi(text)
	if err != nil || !slices.Contains(years, year) {
		return 0, nil, fieldErrors(map[string]string{"year": q.say("Choose one of the last five years.", "Velg et av de fem siste årene.")})
	}
	return year, years, nil
}

func (s *Server) equality(q *req, db DB) (equalityReport, error) {
	year, years, err := s.equalityYear(q)
	if err != nil {
		return equalityReport{}, err
	}
	first, asOf := fmt.Sprintf("%d-01-01", year), min(fmt.Sprintf("%d-12-31", year), s.today())
	rows, err := db.Query(`SELECT e.gender,j.level,j.fte_percent,j.employment_type,c.salary_minor*COALESCE(f.nok_numerator,1)/COALESCE(f.nok_denominator,1),
			COALESCE((SELECT SUM(d.part_c) FROM leave_days d WHERE d.employee_id=e.id AND d.type_code='parental' AND d.day>=? AND d.day<=?),0)
		FROM employees e
		JOIN employment_records j ON j.id=(SELECT r.id FROM employment_records r WHERE r.employee_id=e.id AND r.cancelled_at IS NULL AND r.effective_from<=? ORDER BY r.effective_from DESC,r.id DESC LIMIT 1)
		JOIN compensation_records c ON c.id=(SELECT r.id FROM compensation_records r WHERE r.employee_id=e.id AND r.cancelled_at IS NULL AND r.effective_from<=? ORDER BY r.effective_from DESC,r.id DESC LIMIT 1)
		LEFT JOIN fx_rates f ON f.currency=c.currency
		WHERE e.country='NO' AND j.employment_type<>'contractor' AND e.gender IN ('f','m') AND e.hire_date<=? AND (e.termination_date='' OR e.termination_date>=?)`,
		first, asOf, asOf, asOf, asOf, asOf)
	if err != nil {
		return equalityReport{}, err
	}
	defer rows.Close()
	people := []equalityPerson{}
	for rows.Next() {
		var p equalityPerson
		var kind string
		if err := rows.Scan(&p.gender, &p.level, &p.fte, &kind, &p.salary, &p.leaveC); err != nil {
			return equalityReport{}, err
		}
		p.temporary = kind == "fixed_term" || kind == "intern"
		people = append(people, p)
	}
	if err := rows.Err(); err != nil {
		return equalityReport{}, err
	}
	return equalityReport{Year: year, Years: years, AsOf: asOf, Company: "Nordvik Group AS", Minimum: equalityMinimum, Groups: equalityFigures(people)}, nil
}

// equalityFigures is the statement as a function of the people: level groups, then "all".
func equalityFigures(people []equalityPerson) []equalityRow {
	out, women, men := []equalityRow{}, 0, 0 // the people of the withheld groups
	for _, g := range equalityGroups {
		row := equalityOf(g.key, people, g.from, g.to)
		if row.Withheld {
			women += equalitySideOf(people, "f", g.from, g.to).Count
			men += equalitySideOf(people, "m", g.from, g.to).Count
		}
		out = append(out, row)
	}
	all := equalityOf("all", people, 1, 7)
	if few := func(n int) bool { return n > 0 && n < equalityMinimum }; few(women) || few(men) {
		all = equalityRow{Group: "all", Withheld: true}
	}
	return append(out, all)
}

func equalityOf(key string, people []equalityPerson, from, to int) equalityRow {
	women, men := equalitySideOf(people, "f", from, to), equalitySideOf(people, "m", from, to)
	if women.Count < equalityMinimum || men.Count < equalityMinimum {
		return equalityRow{Group: key, Withheld: true}
	}
	percent := func(w, m int64) *float64 {
		if m == 0 {
			return nil
		}
		v := round1(float64(w) / float64(m) * 100)
		return &v
	}
	return equalityRow{Group: key, Women: &women, Men: &men, AverageOfMen: percent(women.AverageMinor, men.AverageMinor), MedianPercent: percent(women.MedianMinor, men.MedianMinor)}
}

func equalitySideOf(people []equalityPerson, gender string, from, to int) equalitySide {
	pay, sum := []int64{}, int64(0)
	part, temporary, takers, leaveC := 0, 0, 0, 0
	for _, p := range people {
		if p.gender != gender || p.level < from || p.level > to {
			continue
		}
		pay = append(pay, p.salary)
		sum += p.salary
		if p.fte < 100 {
			part++
		}
		if p.temporary {
			temporary++
		}
		if p.leaveC > 0 {
			takers++
			leaveC += p.leaveC
		}
	}
	n := len(pay)
	if n == 0 {
		return equalitySide{}
	}
	slices.Sort(pay)
	side := equalitySide{Count: n, AverageMinor: sum / int64(n), MedianMinor: (pay[(n-1)/2] + pay[n/2]) / 2,
		PartTime: round1(float64(part) / float64(n) * 100), Temporary: round1(float64(temporary) / float64(n) * 100)}
	if takers >= equalityMinimum {
		weeks := round1(float64(leaveC) / 100 / 5 / float64(takers))
		side.ParentalWeeks = &weeks
	}
	return side
}

func (s *Server) equalityReport(q *req, db DB) (any, error) {
	r, err := s.equality(q, db)
	if err != nil {
		return nil, err
	}
	return r, s.auditReportView(q, db, "equality")
}

func (s *Server) exportEquality(q *req, db DB) (any, error) {
	r, err := s.equality(q, db)
	if err != nil {
		return nil, err
	}
	if err := q.audit(db, "export.csv", "report", 0, fmt.Sprintf("Exported the equality statement for %d as CSV", r.Year)); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	w := csv.NewWriter(&buf)
	women, men := q.say("women", "kvinner"), q.say("men", "menn")
	both := func(en, nb string) []string {
		return []string{q.say(en, nb) + ", " + women, q.say(en, nb) + ", " + men}
	}
	head := []string{q.say("Level", "Nivå")}
	for _, h := range [][]string{both("People", "Personer"), both("Average pay NOK", "Gjennomsnittslønn NOK"), {q.say("Women's average pay in % of men's", "Kvinners gjennomsnittslønn i % av menns")},
		both("Median pay NOK", "Medianlønn NOK"), {q.say("Women's median pay in % of men's", "Kvinners medianlønn i % av menns")}, both("Part-time %", "Deltid %"),
		both("Temporary %", "Midlertidig %"), both("Weeks of parental leave", "Uker foreldrepermisjon")} {
		head = append(head, h...)
	}
	_ = w.Write(head)
	few := q.say("Fewer than 5", "Færre enn 5")
	number := func(v *float64) string {
		if v == nil {
			return few
		}
		return strconv.FormatFloat(*v, 'f', 1, 64)
	}
	for _, g := range r.Groups {
		// "Level 1-2", not "1-2": a spreadsheet reads the bare text as a date
		line := []string{q.say("Level ", "Nivå ") + g.Group}
		if g.Group == "all" {
			line[0] = q.say("All levels", "Alle nivåer")
		}
		if g.Withheld {
			for len(line) < len(head) {
				if g.Group == "all" {
					line = append(line, q.say("Withheld", "Holdt tilbake"))
				} else {
					line = append(line, few)
				}
			}
		} else {
			for _, side := range []*equalitySide{g.Women, g.Men} {
				line = append(line, fmt.Sprint(side.Count))
			}
			line = append(line, fmt.Sprint(g.Women.AverageMinor/100), fmt.Sprint(g.Men.AverageMinor/100), number(g.AverageOfMen),
				fmt.Sprint(g.Women.MedianMinor/100), fmt.Sprint(g.Men.MedianMinor/100), number(g.MedianPercent),
				number(&g.Women.PartTime), number(&g.Men.PartTime), number(&g.Women.Temporary), number(&g.Men.Temporary),
				number(g.Women.ParentalWeeks), number(g.Men.ParentalWeeks))
		}
		_ = w.Write(line)
	}
	w.Flush()
	return klar.File{Name: fmt.Sprintf("equality-%d.csv", r.Year), Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, nil
}
