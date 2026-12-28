package main

import (
	"encoding/csv"
	"fmt"
	"strings"
	"testing"
)

func csvRows(t *testing.T, r reply) [][]string {
	t.Helper()
	body := strings.TrimPrefix(string(r.body), "\xEF\xBB\xBF")
	rows, err := csv.NewReader(strings.NewReader(body)).ReadAll()
	if err != nil {
		t.Fatalf("csv: %v\n%s", err, body)
	}
	return rows
}

func TestExportRowsEqualTotal(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	for _, q := range []string{"", "?yearLevel=10", "?status=leave", "?q=farah&sort=number&dir=desc"} {
		list := a.get("/api/students"+q, c)
		r := a.get("/api/students/export.csv"+q, c)
		if r.status != 200 || !strings.HasPrefix(r.header.Get("Content-Type"), "text/csv") || !strings.HasPrefix(string(r.body), "\xEF\xBB\xBF") {
			t.Fatalf("%q: %d %v", q, r.status, r.header)
		}
		if !strings.Contains(r.header.Get("Content-Disposition"), "campus-students-2026-12-14.csv") {
			t.Errorf("disposition %q", r.header.Get("Content-Disposition"))
		}
		if got, want := len(csvRows(t, r)), int(list.json()["total"].(float64))+1; got != want {
			t.Errorf("%q: %d lines, want %d", q, got, want)
		}
	}
	if a.one(`SELECT count(*) FROM klar_audit WHERE action='export.csv'`) != 4 {
		t.Error("export is not audited")
	}
	if r := a.get("/api/students/export.csv?sort=nonsense", c); r.status != 422 {
		t.Errorf("unknown sort: %d", r.status)
	}
	if r := a.get("/api/students/export.csv", a.kari()); r.status != 403 {
		t.Errorf("guardian: %d", r.status)
	}
}

func TestStudentsExportGuardsFormulas(t *testing.T) {
	a := newApp(t, true)
	rows := csvRows(t, a.get("/api/students/export.csv?q=S-20005", a.registrar()))
	if len(rows) != 2 {
		t.Fatalf("%v", rows)
	}
	notes := rows[1][9]
	if !strings.HasPrefix(notes, "'=SUM(") {
		t.Errorf("notes cell not guarded: %q", notes)
	}
	if formulaGuard("+47 55 00") != "'+47 55 00" || formulaGuard("Anna") != "Anna" || formulaGuard("") != "" {
		t.Error("formulaGuard")
	}
}

func TestTeacherExportHasNoContactData(t *testing.T) {
	a := newApp(t, true)
	rows := csvRows(t, a.get("/api/students/export.csv", a.ingrid()))
	limited := 0
	for _, r := range rows[1:] {
		if r[6] == "" && r[7] == "" && r[8] == "" && r[9] == "" {
			limited++
		}
	}
	list := a.get("/api/students", a.ingrid()).items()
	wantLimited := 0
	for _, it := range list {
		if it.(map[string]any)["view"] == "limited" {
			wantLimited++
		}
	}
	if wantLimited == 0 || limited < wantLimited {
		t.Fatalf("limited rows in list %d, rows without contact data in the export %d", wantLimited, limited)
	}
	if len(list) > 0 {
		if p := list[0].(map[string]any); p["view"] == "limited" && p["primaryGuardian"] != nil {
			t.Error("limited list row has a primary guardian")
		}
	}
}

func TestPrimaryGuardianInList(t *testing.T) {
	a := newApp(t, true)
	r := a.get("/api/students?q=Haugen", a.registrar())
	found := false
	for _, it := range r.items() {
		m := it.(map[string]any)
		if g, ok := m["primaryGuardian"].(string); ok && g == "Kari Haugen" {
			found = true
		}
	}
	if !found {
		t.Fatalf("no primary guardian Kari Haugen: %s", r.body)
	}
}

func bulkBody(action string, extra map[string]any) map[string]any {
	m := map[string]any{"action": action}
	for k, v := range extra {
		m[k] = v
	}
	return m
}

func TestBulkCountMatchesBulk(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	q := map[string]any{"query": map[string]any{"yearLevel": "10", "status": "active"}}
	cnt := a.do("POST", "/api/students/bulk/count", q, opts{cookie: c})
	n := int(cnt.json()["count"].(float64))
	want := int(a.get("/api/students?yearLevel=10&status=active", c).json()["total"].(float64))
	if cnt.status != 200 || n != want || n == 0 {
		t.Fatalf("count %d (%s), list says %d", n, cnt.body, want)
	}
	if r := a.do("POST", "/api/students/bulk/count", map[string]any{"ids": []int64{a.studentID("S-20001"), 999999}}, opts{cookie: c}); r.json()["count"].(float64) != 1 {
		t.Errorf("ids count: %s", r.body)
	}
	r := a.do("POST", "/api/students/bulk", bulkBody("setStatus", map[string]any{"status": "leave", "query": q["query"]}), opts{cookie: c})
	if r.status != 200 || int(r.json()["count"].(float64)) != n {
		t.Fatalf("bulk: %d %s", r.status, r.body)
	}
	if got := int(a.get("/api/students?yearLevel=10&status=leave", c).json()["total"].(float64)); got != n {
		t.Errorf("after the action %d are on leave, want %d", got, n)
	}
	if a.one(`SELECT count(*) FROM klar_audit WHERE action='student.bulk'`) != int64(n) {
		t.Error("bulk is not audited per student")
	}
	// back to active, by ids
	ids := []int64{}
	for _, it := range a.get("/api/students?yearLevel=10&status=leave&pageSize=200", c).items() {
		ids = append(ids, int64(it.(map[string]any)["id"].(float64)))
	}
	if r = a.do("POST", "/api/students/bulk", bulkBody("setStatus", map[string]any{"status": "active", "ids": ids}), opts{cookie: c}); r.status != 200 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if got := int(a.get("/api/students?yearLevel=10&status=active", c).json()["total"].(float64)); got != n {
		t.Errorf("back to active: %d", got)
	}
}

func TestBulkSetGroupAndRefusals(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	g10b := a.one(`SELECT id FROM groups WHERE name='10B'`)
	g10a := a.one(`SELECT id FROM groups WHERE name='10A'`)
	ids := []int64{}
	for _, it := range a.get("/api/students?group="+fmt.Sprint(g10a)+"&pageSize=3", c).items() {
		ids = append(ids, int64(it.(map[string]any)["id"].(float64)))
	}
	r := a.do("POST", "/api/students/bulk", bulkBody("setGroup", map[string]any{"groupId": g10b, "ids": ids}), opts{cookie: c})
	if r.status != 200 || len(ids) != 3 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM students WHERE group_id=? AND id IN (?,?,?)`, g10b, ids[0], ids[1], ids[2]) != 3 {
		t.Error("group not changed")
	}
	g11 := a.one(`SELECT id FROM groups WHERE year_level=11 LIMIT 1`)
	before := a.one(`SELECT count(*) FROM klar_audit`)
	if r = a.do("POST", "/api/students/bulk", bulkBody("setGroup", map[string]any{"groupId": g11, "ids": ids}), opts{cookie: c}); r.status != 422 {
		t.Errorf("other year: %d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM klar_audit`) != before {
		t.Error("a refused bulk changed something")
	}
	for _, body := range []map[string]any{
		bulkBody("nonsense", map[string]any{"ids": ids}),
		bulkBody("setStatus", map[string]any{"status": "withdrawn", "ids": ids}),
		bulkBody("setStatus", map[string]any{"status": "leave"}),
		bulkBody("setStatus", map[string]any{"status": "leave", "query": map[string]any{"colour": "red"}}),
	} {
		if r = a.do("POST", "/api/students/bulk", body, opts{cookie: c}); r.status != 422 {
			t.Errorf("%v: %d", body, r.status)
		}
	}
	if r = a.do("POST", "/api/students/bulk", bulkBody("setStatus", map[string]any{"status": "leave", "ids": ids}), opts{cookie: a.ingrid()}); r.status != 403 {
		t.Errorf("teacher: %d", r.status)
	}
}

func TestSavedViewsPerUser(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	if r := a.get("/api/saved-views/students", c); r.status != 200 || r.json()["views"] != nil {
		t.Fatalf("first read: %s", r.body)
	}
	body := map[string]any{"views": []any{map[string]any{"v": 1, "name": "Mine"}}}
	if r := a.do("PUT", "/api/saved-views/students", body, opts{cookie: c}); r.status != 200 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if r := a.get("/api/saved-views/students", c); len(r.json()["views"].([]any)) != 1 {
		t.Errorf("not kept: %s", r.body)
	}
	if r := a.get("/api/saved-views/students", a.ingrid()); r.json()["views"] != nil {
		t.Errorf("another user sees them: %s", r.body)
	}
	if r := a.get("/api/saved-views/students", c); r.status != 200 {
		t.Error("again")
	}
	if r := a.do("PUT", "/api/saved-views/Bad_List", body, opts{cookie: c}); r.status != 404 {
		t.Errorf("bad list: %d", r.status)
	}
	if r := a.do("PUT", "/api/saved-views/students", map[string]any{"views": "x"}, opts{cookie: c}); r.status != 422 || r.json()["fields"].(map[string]any)["views"] == nil {
		t.Errorf("bad body: %d %s", r.status, r.body)
	}
	if r := a.get("/api/saved-views/sections", c); r.status != 404 {
		t.Errorf("a list the server does not keep: %d", r.status)
	}
	if r := a.do("PUT", "/api/saved-views/absence-log", map[string]any{"views": []any{}, "default": nil}, opts{cookie: c}); r.status != 200 {
		t.Errorf("the absence log: %d %s", r.status, r.body)
	}
	if r := a.do("GET", "/api/audit?action=savedViews.update", nil, opts{cookie: a.admin(), lang: "nb"}); len(r.items()) != 2 || r.items()[0].(map[string]any)["summary"] != "Lagrede visninger endret: fraværsloggen" || r.items()[1].(map[string]any)["summary"] != "Lagrede visninger endret: elever" {
		t.Errorf("the audit log: %s", r.body)
	}
	if r := a.get("/api/saved-views/students", ""); r.status != 401 {
		t.Errorf("signed out: %d", r.status)
	}
}

func TestGuardianWrites(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	r := a.do("POST", "/api/guardians", map[string]any{"firstName": "Nora", "lastName": "Test", "email": "nora.test@example.org", "language": "nb"}, opts{cookie: c})
	if r.status != 201 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	id := int64(r.json()["id"].(float64))
	dup := a.do("POST", "/api/guardians", map[string]any{"firstName": "Nora", "lastName": "Two", "email": "NORA.test@example.org"}, opts{cookie: c})
	if dup.status != 422 || dup.json()["fields"].(map[string]any)["email"] == nil {
		t.Fatalf("duplicate email: %d %s", dup.status, dup.body)
	}
	put := func(version int, phone string) reply {
		return a.do("PUT", fmt.Sprintf("/api/guardians/%d", id), map[string]any{"version": version, "firstName": "Nora", "lastName": "Test",
			"email": "nora.test@example.org", "phone": phone, "language": "nb"}, opts{cookie: c})
	}
	if r = put(1, "55 55 55 55"); r.status != 200 || r.json()["version"].(float64) != 2 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if r = put(1, "99 99 99 99"); r.status != 409 || r.json()["current"] == nil {
		t.Fatalf("stale: %d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM klar_audit WHERE entity='guardian' AND entity_id=? AND action='guardian.update'`, id) != 1 {
		t.Error("update not audited")
	}
	if r = a.do("POST", "/api/guardians", map[string]any{"firstName": "X", "lastName": "Y"}, opts{cookie: a.ingrid()}); r.status != 403 {
		t.Errorf("teacher: %d", r.status)
	}
	if r = a.do("POST", "/api/guardians", map[string]any{"firstName": "", "lastName": ""}, opts{cookie: c}); r.status != 422 {
		t.Errorf("empty: %d", r.status)
	}
}
