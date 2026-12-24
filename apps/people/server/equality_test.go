package main

import (
	"encoding/csv"
	"strings"
	"testing"
)

func equalityPeople(gender string, level int, pay ...int64) []equalityPerson {
	out := []equalityPerson{}
	for _, p := range pay {
		out = append(out, equalityPerson{gender: gender, level: level, fte: 100, salary: p * 100})
	}
	return out
}

func TestEqualityFigures(t *testing.T) {
	people := append(equalityPeople("f", 3, 500, 600, 700, 800, 900), equalityPeople("m", 4, 600, 700, 800, 1000, 1000, 1900)...)
	people[0].fte, people[1].temporary = 60, true
	for i := 0; i < 5; i++ {
		people[i].leaveC = 5000 // ten weeks each
	}
	people[5].leaveC = 5000 // one man: withheld
	rows := equalityFigures(people)
	g := rows[1]
	if g.Group != "3-4" || g.Withheld || g.Women.Count != 5 || g.Men.Count != 6 {
		t.Fatalf("group: %+v", g)
	}
	if g.Women.AverageMinor != 70000 || g.Men.AverageMinor != 100000 || *g.AverageOfMen != 70 {
		t.Fatalf("averages: %d, %d, %v", g.Women.AverageMinor, g.Men.AverageMinor, *g.AverageOfMen)
	}
	if g.Women.MedianMinor != 70000 || g.Men.MedianMinor != 90000 || *g.MedianPercent != 77.8 {
		t.Fatalf("medians: %d, %d, %v", g.Women.MedianMinor, g.Men.MedianMinor, *g.MedianPercent)
	}
	if g.Women.PartTime != 20 || g.Women.Temporary != 20 || g.Men.PartTime != 0 {
		t.Fatalf("shares: %+v", g.Women)
	}
	if g.Women.ParentalWeeks == nil || *g.Women.ParentalWeeks != 10 || g.Men.ParentalWeeks != nil {
		t.Fatalf("parental leave: %v, %v", g.Women.ParentalWeeks, g.Men.ParentalWeeks)
	}
}

func TestEqualitySuppressesSmallGroups(t *testing.T) {
	// four women in 5-7: the group has no figures, and neither has the total that would give them away
	people := append(equalityPeople("f", 1, 1, 2, 3, 4, 5), equalityPeople("m", 1, 1, 2, 3, 4, 5)...)
	people = append(people, append(equalityPeople("f", 3, 1, 2, 3, 4, 5), equalityPeople("m", 3, 1, 2, 3, 4, 5)...)...)
	people = append(people, append(equalityPeople("f", 6, 1, 2, 3, 4), equalityPeople("m", 6, 1, 2, 3, 4, 5, 6)...)...)
	rows := equalityFigures(people)
	for i, want := range []bool{false, false, true, true} {
		if rows[i].Withheld != want {
			t.Fatalf("%s withheld: %v, want %v", rows[i].Group, rows[i].Withheld, want)
		}
		if want && (rows[i].Women != nil || rows[i].Men != nil || rows[i].AverageOfMen != nil || rows[i].MedianPercent != nil) {
			t.Fatalf("%s carries figures: %+v", rows[i].Group, rows[i])
		}
	}

	// two withheld groups with six women and six men together say nothing about fewer than five
	pair := append(append(equalityPeople("f", 1, 1, 2, 3), equalityPeople("m", 1, 1, 2, 3)...), append(equalityPeople("f", 3, 1, 2, 3), equalityPeople("m", 3, 1, 2, 3)...)...)
	pair = append(pair, append(equalityPeople("f", 6, 1, 2, 3, 4, 5), equalityPeople("m", 6, 1, 2, 3, 4, 5)...)...)
	if rows := equalityFigures(pair); !rows[0].Withheld || !rows[1].Withheld || rows[3].Withheld {
		t.Fatalf("two small groups: %+v", rows)
	}

	// the same in the answer and the CSV of the server
	s, ts := newTestServer(t, smallSeed.employees)
	mustExec := func(sql string, args ...any) {
		if _, err := s.db.Exec(sql, args...); err != nil {
			t.Fatal(err)
		}
	}
	mustExec(`UPDATE employees SET country='NO', gender=CASE WHEN id%2=0 THEN 'f' ELSE 'm' END`)
	mustExec(`UPDATE employment_records SET level=CASE WHEN employee_id%3=0 THEN 2 ELSE 4 END`)
	mustExec(`UPDATE employment_records SET level=6 WHERE employee_id IN (20,21,22)`)
	payroll := signIn(t, ts.URL, "payroll@people.example", "people-payroll-1")
	hr := signIn(t, ts.URL, "hr@people.example", "people-hr-1")
	got := payroll.get("/api/reports/equality")
	if got.status != 200 || hr.get("/api/reports/equality?year=2025").status != 200 {
		t.Fatalf("equality: %d %s", got.status, got.raw)
	}
	groups := got.body["groups"].([]any)
	top, all := groups[2].(map[string]any), groups[3].(map[string]any)
	if top["withheld"] != true || top["women"] != nil || top["averagePercent"] != nil || all["withheld"] != true || groups[1].(map[string]any)["withheld"] != false {
		t.Fatalf("groups: %s", got.raw)
	}
	file := payroll.get("/api/reports/equality/export.csv?year=2026")
	lines, err := csv.NewReader(strings.NewReader(strings.TrimPrefix(string(file.raw), "\xEF\xBB\xBF"))).ReadAll()
	if err != nil || len(lines) != 5 {
		t.Fatalf("csv: %v, %s", err, file.raw)
	}
	if lines[3][0] != "Level 5-7" || lines[3][1] != "Fewer than 5" || lines[4][3] != "Withheld" || lines[2][1] == "Fewer than 5" {
		t.Fatalf("csv rows: %v", lines)
	}
	if bad := payroll.get("/api/reports/equality?year=1990"); bad.status != 422 {
		t.Fatalf("an unknown year: %d", bad.status)
	}
	for _, who := range []string{"auditor", "manager", "employee"} {
		c := signIn(t, ts.URL, who+"@people.example", "people-"+who+"-1")
		if a, b := c.get("/api/reports/equality").status, c.get("/api/reports/equality/export.csv").status; a != 403 || b != 403 {
			t.Fatalf("%s: %d, %d", who, a, b)
		}
	}
	if n := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action IN ('report.view','export.csv') AND summary LIKE '%equality%'`); n != 3 {
		t.Fatalf("audit rows: %d, want one view for each of two people and one export", n)
	}
}
