package main

import (
	"fmt"
	"strings"
	"testing"
)

func (a *testApp) oneString(query string, args ...any) string {
	var s string
	if err := a.store.db.QueryRow(query, args...).Scan(&s); err != nil {
		a.t.Fatalf("%s: %v", query, err)
	}
	return s
}

func courseBody(a *testApp, code string, requires ...int64) map[string]any {
	rows := []map[string]any{}
	for _, id := range requires {
		rows = append(rows, map[string]any{"courseId": id, "minMark": 2, "allowConcurrent": false})
	}
	return map[string]any{"code": code, "title": "Test course " + code, "departmentId": a.one(`SELECT id FROM departments ORDER BY id LIMIT 1`),
		"yearLevel": 10, "kind": "elective", "credits": 1, "weeklyLessons": 3, "prerequisites": rows}
}

func TestCourseCreateAndDuplicateCode(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	r := a.do("POST", "/api/courses", courseBody(a, "tst1"), opts{cookie: c})
	if r.status != 201 || r.json()["code"] != "TST1" {
		t.Fatalf("%d %s", r.status, r.body)
	}
	dup := a.do("POST", "/api/courses", courseBody(a, "TST1"), opts{cookie: c})
	if dup.status != 422 || dup.json()["fields"].(map[string]any)["code"] == nil {
		t.Fatalf("duplicate code: %d %s", dup.status, dup.body)
	}
	if r = a.do("POST", "/api/courses", courseBody(a, "TST2"), opts{cookie: a.ingrid()}); r.status != 403 {
		t.Fatalf("a teacher writes a course: %d", r.status)
	}
	bad := courseBody(a, "TST3")
	bad["yearLevel"], bad["weeklyLessons"] = 3, 0
	r = a.do("POST", "/api/courses", bad, opts{cookie: c})
	f := r.json()["fields"].(map[string]any)
	if r.status != 422 || f["yearLevel"] == nil || f["weeklyLessons"] == nil {
		t.Fatalf("%d %s", r.status, r.body)
	}
}

func TestCourseCycleRefused(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	mk := func(code string, requires ...int64) int64 {
		r := a.do("POST", "/api/courses", courseBody(a, code, requires...), opts{cookie: c})
		if r.status != 201 {
			t.Fatalf("%s: %d %s", code, r.status, r.body)
		}
		return int64(r.json()["id"].(float64))
	}
	x := mk("CYA")
	y := mk("CYB", x)
	z := mk("CYC", y)
	// X requires Z closes the loop X -> Z -> Y -> X: refused on the row that does it
	cur := a.do("GET", fmt.Sprintf("/api/courses/%d", x), nil, opts{cookie: c}).json()
	body := courseBody(a, "CYA", z)
	body["version"] = cur["version"]
	r := a.do("PUT", fmt.Sprintf("/api/courses/%d", x), body, opts{cookie: c})
	fields, _ := r.json()["fields"].(map[string]any)
	if r.status != 422 || fields["prerequisites.0.courseId"] == nil {
		t.Fatalf("cycle: %d %s", r.status, r.body)
	}
	if n := a.one(`SELECT count(*) FROM course_prerequisites WHERE course_id=?`, x); n != 0 {
		t.Fatalf("the refused write left %d rows", n)
	}
	// a course cannot require itself
	body["prerequisites"] = []map[string]any{{"courseId": x, "minMark": 2}}
	if r = a.do("PUT", fmt.Sprintf("/api/courses/%d", x), body, opts{cookie: c}); r.status != 422 {
		t.Fatalf("self: %d %s", r.status, r.body)
	}
	// a harmless change replaces the rows and bumps the version; a stale version is a 409
	body["prerequisites"] = []map[string]any{}
	body["title"] = "Renamed"
	if r = a.do("PUT", fmt.Sprintf("/api/courses/%d", x), body, opts{cookie: c}); r.status != 200 || r.json()["title"] != "Renamed" {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if r = a.do("PUT", fmt.Sprintf("/api/courses/%d", x), body, opts{cookie: c}); r.status != 409 || r.json()["current"] == nil {
		t.Fatalf("stale: %d %s", r.status, r.body)
	}
	if n := a.one(`SELECT count(*) FROM klar_audit WHERE action='course.update'`); n != 1 {
		t.Fatalf("audit rows: %d", n)
	}
}

func TestStaffAndRoomWrites(t *testing.T) {
	a := newApp(t, true)
	admin, reg := a.admin(), a.registrar()
	body := map[string]any{"number": "T-9001", "firstName": "Nils", "lastName": "Testmann", "kind": "teacher", "maxWeeklyLessons": 22}
	r := a.do("POST", "/api/staff", body, opts{cookie: admin})
	if r.status != 201 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if r = a.do("POST", "/api/staff", body, opts{cookie: admin}); r.status != 422 || r.json()["fields"].(map[string]any)["number"] == nil {
		t.Fatalf("duplicate number: %d %s", r.status, r.body)
	}
	if r = a.do("POST", "/api/staff", body, opts{cookie: reg}); r.status != 403 {
		t.Fatalf("a registrar writes staff: %d", r.status)
	}
	body["number"], body["maxWeeklyLessons"] = "T-9002", 40
	if r = a.do("POST", "/api/staff", body, opts{cookie: admin}); r.status != 422 || r.json()["fields"].(map[string]any)["maxWeeklyLessons"] == nil {
		t.Fatalf("max lessons: %d %s", r.status, r.body)
	}

	room := map[string]any{"code": "x101", "building": "X", "floor": 1, "capacity": 20, "type": "lab"}
	r = a.do("POST", "/api/rooms", room, opts{cookie: reg})
	if r.status != 201 || r.json()["code"] != "X101" {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if r = a.do("POST", "/api/rooms", room, opts{cookie: reg}); r.status != 422 {
		t.Fatalf("duplicate room: %d", r.status)
	}
	room["capacity"] = 0
	if r = a.do("POST", "/api/rooms", map[string]any{"code": "X102", "building": "X", "floor": 1, "capacity": 0, "type": "lab"}, opts{cookie: reg}); r.status != 422 || r.json()["fields"].(map[string]any)["capacity"] == nil {
		t.Fatalf("capacity: %d %s", r.status, r.body)
	}
}

// A second writer holding the old version gets a 409 with the current record, for staff and rooms.
func TestStaffAndRoomStaleVersion(t *testing.T) {
	a := newApp(t, true)
	admin := a.admin()
	staff := map[string]any{"number": "T-9101", "firstName": "Eva", "lastName": "Versjon", "kind": "teacher", "maxWeeklyLessons": 20}
	r := a.do("POST", "/api/staff", staff, opts{cookie: admin})
	if r.status != 201 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	path := fmt.Sprintf("/api/staff/%d", int(r.json()["id"].(float64)))
	staff["version"] = r.json()["version"]
	staff["phone"] = "11111111"
	if r = a.do("PUT", path, staff, opts{cookie: admin}); r.status != 200 {
		t.Fatalf("first writer: %d %s", r.status, r.body)
	}
	staff["phone"] = "22222222"
	if r = a.do("PUT", path, staff, opts{cookie: admin}); r.status != 409 || r.json()["current"].(map[string]any)["phone"] != "11111111" {
		t.Fatalf("stale staff: %d %s", r.status, r.body)
	}

	room := map[string]any{"code": "v101", "building": "V", "floor": 1, "capacity": 20, "type": "lab"}
	r = a.do("POST", "/api/rooms", room, opts{cookie: a.registrar()})
	if r.status != 201 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	path = fmt.Sprintf("/api/rooms/%d", int(r.json()["id"].(float64)))
	room["version"] = r.json()["version"]
	room["capacity"] = 25
	if r = a.do("PUT", path, room, opts{cookie: a.registrar()}); r.status != 200 {
		t.Fatalf("first writer: %d %s", r.status, r.body)
	}
	room["capacity"] = 30
	if r = a.do("PUT", path, room, opts{cookie: a.registrar()}); r.status != 409 || r.json()["current"].(map[string]any)["capacity"] != float64(25) {
		t.Fatalf("stale room: %d %s", r.status, r.body)
	}
}

func TestSearchRespectsPermissions(t *testing.T) {
	a := newApp(t, true)
	kinds := func(cookie, q string) map[string]int {
		r := a.get("/api/search?q="+q, cookie)
		if r.status != 200 {
			t.Fatalf("%s: %d %s", q, r.status, r.body)
		}
		out := map[string]int{}
		for _, g := range r.json()["groups"].([]any) {
			m := g.(map[string]any)
			items := m["items"].([]any)
			if len(items) > searchLimit {
				t.Fatalf("%s has %d items", m["kind"], len(items))
			}
			out[m["kind"].(string)] = len(items)
		}
		return out
	}
	name := strings.ToLower(a.oneString(`SELECT last_name FROM guardians WHERE length(last_name) BETWEEN 4 AND 20 ORDER BY id LIMIT 1`))
	admin := kinds(a.admin(), name)
	if admin["guardians"] == 0 {
		t.Fatalf("an administrator finds the guardian %q: %v", name, admin)
	}
	if teacher := kinds(a.ingrid(), name); teacher["guardians"] != 0 {
		t.Fatalf("a teacher gets guardians: %v", teacher)
	}
	if r := a.get("/api/search?q="+name, a.kari()); r.status != 403 {
		t.Fatalf("a guardian searches: %d", r.status)
	}
	if r := a.get("/api/search?q="+name, ""); r.status != 401 {
		t.Fatalf("signed out: %d", r.status)
	}
	if g := kinds(a.admin(), "x"); len(g) != 0 {
		t.Fatalf("one letter: %v", g)
	}
	// a student hit carries no contact data
	r := a.get("/api/search?q=S-", a.ingrid())
	if strings.Contains(string(r.body), "@") {
		t.Fatalf("an email in a teacher's search: %s", r.body)
	}
	if r = a.get("/api/search?q=%25", a.admin()); len(r.json()["groups"].([]any)) != 0 {
		t.Fatalf("a percent sign matches everything: %s", r.body)
	}
}
