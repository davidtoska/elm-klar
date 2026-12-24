package main

import (
	"fmt"
	"strings"
	"testing"
)

func newStudentBody(a *testApp) map[string]any {
	return map[string]any{
		"firstName": "Test", "lastName": "Synthetic", "dateOfBirth": "2011-03-04", "yearLevel": 10,
		"groupId": a.one(`SELECT id FROM groups WHERE name='10A'`), "status": "active", "enrolledOn": "2026-08-18",
		"email": "", "phone": "", "address": "", "postalCode": "5003", "city": "Bergen", "notes": "", "medicalNote": "",
		"billingCurrency": "NOK",
		"guardians": []map[string]any{
			{"firstName": "Gro", "lastName": "Synthetic", "email": "gro.synthetic@example.test", "relation": "mother",
				"isPrimary": true, "isBilling": true, "receivesMessages": true, "portalAccess": false},
			{"guardianId": a.one(`SELECT id FROM guardians ORDER BY id LIMIT 1`), "relation": "father",
				"isPrimary": false, "isBilling": false, "receivesMessages": true, "portalAccess": false},
		},
	}
}

func TestStudentCreate(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	students, guardians := a.count("students"), a.count("guardians")
	r := a.do("POST", "/api/students", newStudentBody(a), opts{cookie: c, key: "create-1"})
	if r.status != 201 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	m := r.json()
	if !strings.HasPrefix(m["number"].(string), "S-") || m["version"].(float64) != 1 || len(m["guardians"].([]any)) != 2 {
		t.Fatalf("%s", r.body)
	}
	if a.count("students") != students+1 || a.count("guardians") != guardians+1 {
		t.Fatal("rows")
	}
	if a.one(`SELECT count(*) FROM klar_audit WHERE action='student.create' AND entity_id=?`, int64(m["id"].(float64))) != 1 {
		t.Fatal("audit")
	}
	again := a.do("POST", "/api/students", newStudentBody(a), opts{cookie: c, key: "create-1"})
	if again.status != 201 || again.header.Get("Idempotent-Replay") != "true" || a.count("students") != students+1 {
		t.Fatalf("replay: %d %s", again.status, again.header)
	}
}

func TestStudentValidation(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	before := a.count("students")
	b := newStudentBody(a)
	b["dateOfBirth"] = "2020-01-01"
	b["number"] = "S-20001"
	b["groupId"] = a.one(`SELECT id FROM groups WHERE name='11A'`)
	b["firstName"] = " "
	g := b["guardians"].([]map[string]any)
	g[1]["isPrimary"] = true
	r := a.do("POST", "/api/students", b, opts{cookie: c})
	f, _ := r.json()["fields"].(map[string]any)
	for _, k := range []string{"dateOfBirth", "number", "groupId", "firstName", "guardians"} {
		if f[k] == nil {
			t.Errorf("no message for %s: %s", k, r.body)
		}
	}
	if r.status != 422 || a.count("students") != before {
		t.Fatalf("%d", r.status)
	}
	b = newStudentBody(a)
	g = b["guardians"].([]map[string]any)
	taken := ""
	a.store.db.QueryRow(`SELECT email FROM guardians WHERE email<>'' LIMIT 1`).Scan(&taken)
	g[0]["email"] = taken
	b["guardians"] = []map[string]any{g[1], g[0]}
	g[1]["isPrimary"], g[1]["isBilling"] = true, true
	g[0]["isPrimary"], g[0]["isBilling"] = false, false
	r = a.do("POST", "/api/students", b, opts{cookie: c, lang: "nb"})
	if r.status != 422 || r.json()["fields"].(map[string]any)["guardians.1.email"] == nil {
		t.Fatalf("guardian email: %d %s", r.status, r.body)
	}
}

func TestStudentConflictReturnsCurrent(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	id := a.studentID("S-20001")
	path := fmt.Sprintf("/api/students/%d", id)
	rec := a.get(path, c).json()
	body := map[string]any{"version": rec["version"]}
	for _, k := range []string{"number", "firstName", "lastName", "dateOfBirth", "yearLevel", "groupId", "status", "enrolledOn", "leftOn",
		"email", "phone", "address", "postalCode", "city", "notes", "medicalNote", "billingCurrency"} {
		body[k] = rec[k]
	}
	guardians := []map[string]any{}
	for _, g := range rec["guardians"].([]any) {
		gm := g.(map[string]any)
		guardians = append(guardians, map[string]any{"guardianId": gm["id"], "relation": gm["relation"], "isPrimary": gm["isPrimary"],
			"isBilling": gm["isBilling"], "receivesMessages": gm["receivesMessages"], "portalAccess": gm["portalAccess"]})
	}
	body["guardians"] = guardians
	body["city"] = "Voss"
	first := a.do("PUT", path, body, opts{cookie: c})
	if first.status != 200 || first.json()["version"].(float64) != rec["version"].(float64)+1 || first.json()["city"] != "Voss" {
		t.Fatalf("%d %s", first.status, first.body)
	}
	if a.one(`SELECT count(*) FROM klar_audit WHERE action='student.update' AND entity_id=? AND detail LIKE '%Voss%'`, id) != 1 {
		t.Fatal("audit diff")
	}
	body["city"] = "Odda"
	second := a.do("PUT", path, body, opts{cookie: c})
	cur, _ := second.json()["current"].(map[string]any)
	if second.status != 409 || second.json()["code"] != "conflict" || cur["city"] != "Voss" {
		t.Fatalf("%d %s", second.status, second.body)
	}
	if r := a.do("PUT", "/api/students/999999", body, opts{cookie: c}); r.status != 404 {
		t.Fatalf("missing: %d", r.status)
	}
	if r := a.do("PUT", path, body, opts{cookie: a.ingrid()}); r.status != 403 {
		t.Fatalf("teacher: %d", r.status)
	}
}

func TestGuardiansListAndRecord(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	all := a.get("/api/guardians?sort=children&dir=desc", c)
	if all.status != 200 || int(all.json()["total"].(float64)) != a.count("guardians") || all.items()[0].(map[string]any)["children"].(float64) < 2 {
		t.Fatalf("%d %s", all.status, all.body)
	}
	kari := a.one(`SELECT guardian_id FROM users WHERE name='Kari Haugen'`)
	r := a.get(fmt.Sprintf("/api/guardians/%d", kari), c)
	if r.status != 200 || len(r.json()["children"].([]any)) != 2 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	mine := a.get("/api/guardians?pageSize=200", a.ingrid())
	if mine.status != 200 || mine.json()["total"].(float64) == 0 || mine.json()["total"].(float64) >= all.json()["total"].(float64) {
		t.Fatalf("teacher sees only guardians of full-view students: %s", mine.body)
	}
	other := a.one(`SELECT g.id FROM guardians g WHERE NOT EXISTS (SELECT 1 FROM student_guardians sg JOIN students s ON s.id=sg.student_id
		WHERE sg.guardian_id=g.id AND s.group_id IN (SELECT s2.group_id FROM sections s2 JOIN section_teachers t ON t.section_id=s2.id
		WHERE t.staff_id=(SELECT staff_id FROM users WHERE name='Ingrid Solberg') AND s2.group_id IS NOT NULL
		UNION SELECT id FROM groups WHERE homeroom_teacher_id=(SELECT staff_id FROM users WHERE name='Ingrid Solberg'))) LIMIT 1`)
	if r := a.get(fmt.Sprintf("/api/guardians/%d", other), a.ingrid()); r.status != 403 {
		t.Fatalf("other guardian for a teacher: %d", r.status)
	}
	if r := a.get("/api/guardians/999999", c); r.status != 404 {
		t.Fatalf("%d", r.status)
	}
}

func TestStaffListAndRecord(t *testing.T) {
	a := newApp(t, true)
	c := a.registrar()
	r := a.get("/api/staff?kind=teacher&active=true&sort=name", c)
	if r.status != 200 || r.json()["total"].(float64) < 5 {
		t.Fatalf("%d %s", r.status, r.body)
	}
	for _, it := range r.items() {
		if it.(map[string]any)["kind"] != "teacher" {
			t.Fatal("kind filter")
		}
	}
	for _, bad := range []string{"kind=boss", "active=maybe", "department=x", "sort=salary"} {
		if r := a.get("/api/staff?"+bad, c); r.status != 422 {
			t.Errorf("%s: %d", bad, r.status)
		}
	}
	ingrid := a.one(`SELECT staff_id FROM users WHERE name='Ingrid Solberg'`)
	rec := a.get(fmt.Sprintf("/api/staff/%d", ingrid), c).json()
	if len(rec["sections"].([]any)) < 4 || len(rec["homeroomGroups"].([]any)) != 1 {
		t.Fatalf("%v", rec)
	}
	if r := a.get("/api/staff/999999", c); r.status != 404 {
		t.Fatalf("%d", r.status)
	}
}

func TestCoursesAndSections(t *testing.T) {
	a := newApp(t, true)
	c := a.ingrid()
	course := a.one(`SELECT id FROM courses ORDER BY id LIMIT 1`)
	r := a.get(fmt.Sprintf("/api/courses/%d", course), c)
	if r.status != 200 || r.json()["code"] == nil || r.json()["sections"] == nil {
		t.Fatalf("%d %s", r.status, r.body)
	}
	if r := a.get("/api/courses?active=true&sort=title", c); r.status != 200 || r.json()["total"].(float64) == 0 {
		t.Fatalf("%s", r.body)
	}
	term := a.one(`SELECT id FROM terms WHERE starts_on<=? AND ends_on>=?`, schoolDate(testNow), schoolDate(testNow))
	list := a.get("/api/sections?pageSize=200&sort=fill&dir=desc", c)
	if list.status != 200 || int64(list.json()["total"].(float64)) != a.one(`SELECT count(*) FROM sections WHERE term_id=?`, term) {
		t.Fatalf("default term: %s", list.body)
	}
	me := a.one(`SELECT staff_id FROM users WHERE name='Ingrid Solberg'`)
	mine := a.get(fmt.Sprintf("/api/sections?teacher=%d&yearLevel=10", me), c)
	if mine.status != 200 || mine.json()["total"].(float64) == 0 {
		t.Fatalf("%s", mine.body)
	}
	for _, it := range mine.items() {
		if !strings.Contains(it.(map[string]any)["teachers"].(string), "Ingrid Solberg") {
			t.Fatal("teacher filter")
		}
	}
	for _, bad := range []string{"gradeStatus=lost", "full=perhaps", "term=x", "sort=colour"} {
		if r := a.get("/api/sections?"+bad, c); r.status != 422 {
			t.Errorf("%s: %d", bad, r.status)
		}
	}
	id := a.one(`SELECT id FROM sections WHERE name='Mathematics 10-2' LIMIT 1`)
	rec := a.get(fmt.Sprintf("/api/sections/%d", id), c).json()
	if rec["teaches"] != true || len(rec["teachers"].([]any)) == 0 {
		t.Fatalf("%v", rec)
	}
	if r := a.get("/api/sections/999999", c); r.status != 404 {
		t.Fatalf("%d", r.status)
	}
}

func TestEveryReadRouteAnswers(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	for _, r := range a.routes() {
		if r.method != "GET" {
			continue
		}
		path := strings.NewReplacer("{id}", "1", "{tile}", "students", "{list}", "students").Replace(r.pattern)
		if path == "/api/timetable" || path == "/api/calendar" || path == "/api/attendance/missing-days" ||
			strings.HasPrefix(path, "/api/attendance/log") || strings.HasPrefix(path, "/api/reports/attendance") {
			path += "?from=2026-12-14&to=2026-12-18"
		}
		switch path { // routes that need their own parameters
		case "/api/timetable/suggest":
			path += "?lesson=1&scope=week"
		case "/api/report-cards/print":
			path += "?group=1"
		case "/api/timetable/free-teachers":
			path += "?date=2026-12-16&period=3"
		}
		if strings.HasPrefix(r.permission, "portal.") {
			continue // a guardian's route: TestPortalChildren walks it
		}
		if got := a.get(path, c); got.status != 200 {
			t.Errorf("%s: %d %s", path, got.status, got.body)
		}
	}
}
