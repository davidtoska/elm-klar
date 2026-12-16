package main

import (
	"fmt"
	"strings"
	"testing"
)

const logRange = "from=2026-12-01&to=2026-12-14"

func TestLogNeedsARange(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	for _, q := range []string{"", "?from=2026-12-01", "?to=2026-12-14", "?from=2026-01-01&to=2026-12-14", "?from=2026-12-14&to=2026-12-01"} {
		if r := a.get("/api/attendance/log"+q, c); r.status != 422 {
			t.Errorf("log%s: %d, want 422", q, r.status)
		}
	}
	r := a.get("/api/attendance/log?"+logRange, c)
	if r.status != 200 || len(r.items()) == 0 {
		t.Fatalf("log: %d %s", r.status, r.body)
	}
	for _, it := range r.items() {
		if st := it.(map[string]any)["status"]; st == "present" || st == "activity" {
			t.Errorf("the default rule shows a %v row", st)
		}
	}
	if r = a.get("/api/attendance/log?"+logRange+"&sort=student", c); r.status != 422 {
		t.Errorf("an unknown sort: %d", r.status)
	}
	if r = a.get("/api/attendance/log?"+logRange, a.kari()); r.status != 403 {
		t.Errorf("a guardian: %d", r.status)
	}
	if r = a.get("/api/attendance/log/export.csv?"+logRange, c); r.status != 200 || !strings.Contains(string(r.body), "Haugen") {
		t.Errorf("export: %d", r.status)
	}
	if r = a.get("/api/students?q=Emma+Haugen", c); len(r.items()) != 1 {
		t.Errorf("a student found by first and last name: %d", len(r.items()))
	}
}

func (a *testApp) absentInLog() int64 {
	return a.one(`SELECT count(*) FROM attendance_marks WHERE status IN ('absent','late') AND date BETWEEN '2026-12-01' AND '2026-12-14'`)
}

func TestBulkExcuseAllMatching(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	want := a.absentInLog()
	if want == 0 {
		t.Fatal("the seed has no absence in the range")
	}
	body := map[string]any{"query": map[string]string{"from": "2026-12-01", "to": "2026-12-14"}}
	r := a.do("POST", "/api/attendance/log/excuse/count", body, opts{cookie: c})
	if r.status != 200 || int64(r.json()["count"].(float64)) != want {
		t.Fatalf("count: %d %s, want %d", r.status, r.body, want)
	}
	if r = a.do("POST", "/api/attendance/log/excuse", map[string]any{"query": body["query"]}, opts{cookie: c}); r.status != 422 {
		t.Errorf("no reason: %d", r.status)
	}
	if r = a.do("POST", "/api/attendance/log/excuse", map[string]any{"query": body["query"], "reason": "Office decision"}, opts{cookie: a.ingrid()}); r.status != 403 {
		t.Errorf("a teacher: %d", r.status)
	}
	r = a.do("POST", "/api/attendance/log/excuse", map[string]any{"query": body["query"], "reason": "Office decision"}, opts{cookie: c})
	if r.status != 200 || int64(r.json()["count"].(float64)) != want {
		t.Fatalf("excuse: %d %s", r.status, r.body)
	}
	if n := a.absentInLog(); n != 0 {
		t.Errorf("%d absent or late rows remain", n)
	}
	a.checkCounters("after a bulk excuse")
	if a.one(`SELECT count(*) FROM klar_audit WHERE action='attendance.excuse'`) != 1 {
		t.Error("one audit row")
	}
	// ids: a second excuse changes nothing and says so
	if r = a.do("POST", "/api/attendance/log/excuse", map[string]any{"ids": []int64{1}, "reason": "x"}, opts{cookie: c}); r.status != 422 {
		t.Errorf("nothing left to excuse: %d", r.status)
	}
}

func TestBulkExcuseByIds(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	id := a.one(`SELECT id FROM attendance_marks WHERE status='absent' ORDER BY id LIMIT 1`)
	r := a.do("POST", "/api/attendance/log/excuse", map[string]any{"ids": []int64{id}, "reason": "Dentist"}, opts{cookie: c})
	if r.status != 200 || r.json()["count"] != 1.0 {
		t.Fatalf("excuse one: %d %s", r.status, r.body)
	}
	if st := a.one(fmt.Sprintf(`SELECT status='excused' FROM attendance_marks WHERE id=%d`, id)); st != 1 {
		t.Error("the mark is excused")
	}
	a.checkCounters("after one excuse")
}

func TestBulkExcuseRefusesOver5000(t *testing.T) {
	a := newApp(t, true)
	ids := make([]int64, maxExcuseRows+1)
	for i := range ids {
		ids[i] = int64(i + 1)
	}
	r := a.do("POST", "/api/attendance/log/excuse", map[string]any{"ids": ids, "reason": "x"}, opts{cookie: a.registrar()})
	if r.status != 422 || !strings.Contains(string(r.body), "narrow") {
		t.Errorf("over 5000: %d %s", r.status, r.body)
	}
}

func TestAttendanceReportMatchesMarks(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	if r := a.get("/api/reports/attendance", c); r.status != 422 {
		t.Errorf("no range: %d", r.status)
	}
	if r := a.get("/api/reports/attendance?from=2026-10-19&to=2026-12-14", a.ingrid()); r.status != 403 {
		t.Errorf("a teacher: %d", r.status)
	}
	r := a.get("/api/reports/attendance?from=2026-10-19&to=2026-12-14", c)
	if r.status != 200 {
		t.Fatalf("report: %d %s", r.status, r.body)
	}
	j := r.json()
	total := j["total"].(map[string]any)
	if got, want := int64(total["marks"].(float64)), a.one(`SELECT count(*) FROM attendance_marks WHERE date BETWEEN '2026-10-19' AND '2026-12-14'`); got != want {
		t.Errorf("marks %d, want %d", got, want)
	}
	if got, want := int64(total["absent"].(float64)), a.one(`SELECT count(*) FROM attendance_marks WHERE status='absent' AND date BETWEEN '2026-10-19' AND '2026-12-14'`); got != want {
		t.Errorf("absent %d, want %d", got, want)
	}
	sum := func(key string) (n int) {
		for _, w := range j["weeks"].([]any) {
			n += int(w.(map[string]any)[key].(float64))
		}
		return
	}
	if sum("marks") != int(total["marks"].(float64)) || sum("excused") != int(total["excused"].(float64)) {
		t.Error("the weeks do not add up to the total")
	}
	years := 0
	for _, y := range j["years"].([]any) {
		years += int(y.(map[string]any)["marks"].(float64))
	}
	if years != int(total["marks"].(float64)) {
		t.Errorf("the year levels add up to %d", years)
	}
	if len(j["heat"].([]any)) == 0 {
		t.Error("no heat map cells")
	}
	if r = a.get("/api/reports/attendance.csv?from=2026-10-19&to=2026-12-14", c); r.status != 200 || !strings.Contains(string(r.body), "Week") {
		t.Errorf("csv: %d", r.status)
	}
	for _, tile := range []string{"attendanceRate", "unexplainedToday"} {
		if r = a.get("/api/dashboard/"+tile, c); r.status != 200 {
			t.Errorf("tile %s: %d", tile, r.status)
		}
	}
}

// TestDefaultListsUseIndexes: the absence log's default query must be served by an index of
// attendance_marks, never a scan of the table. The orchestrator runs it at the full seed too.
func TestDefaultListsUseIndexes(t *testing.T) {
	a := newApp(t, true)
	rows, err := a.store.db.Query(`EXPLAIN QUERY PLAN SELECT ` + logColumns + ` FROM ` + logFrom +
		` WHERE m.date BETWEEN '2026-12-01' AND '2026-12-14' AND m.status <> 'present' AND m.status <> 'activity' ORDER BY m.date DESC, m.id DESC LIMIT 25`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	for rows.Next() {
		var id, parent, unused int
		var detail string
		if err = rows.Scan(&id, &parent, &unused, &detail); err != nil {
			t.Fatal(err)
		}
		if strings.HasPrefix(detail, "SCAN m") || strings.HasPrefix(detail, "SCAN attendance_marks") {
			t.Errorf("a scan of attendance_marks: %s", detail)
		}
	}
}
