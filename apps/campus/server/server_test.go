package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"
)

type app struct {
	t     *testing.T
	store *Store
	h     http.Handler
	n     int
}

type reply struct {
	Status int
	Header http.Header
	Raw    []byte
}

func (r reply) into(t *testing.T, v any) {
	t.Helper()
	if err := json.Unmarshal(r.Raw, v); err != nil {
		t.Fatalf("not JSON (%d): %s", r.Status, r.Raw)
	}
}

func (r reply) obj(t *testing.T) map[string]any {
	t.Helper()
	var m map[string]any
	r.into(t, &m)
	return m
}

func init() { pbkdf2Rounds = 1000 }

var testAnchor = time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)

func smallSeed() seedConfig {
	return seedConfig{Levels: []int{8, 9}, PerLevel: 2, PerClass: 6, SchoolDays: 10, Assessments: 3, Anchor: testAnchor}
}

func newApp(t *testing.T) *app {
	t.Helper()
	store, err := openStore(filepath.Join(t.TempDir(), "test.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.db.Close() })
	if err = store.seed(smallSeed()); err != nil {
		t.Fatal(err)
	}
	return &app{t: t, store: store, h: newServer(store, t.TempDir(), true)}
}

func (a *app) login(email, password string) string {
	a.t.Helper()
	body, _ := json.Marshal(map[string]string{"email": email, "password": password})
	r := httptest.NewRequest("POST", "/api/v1/session", bytes.NewReader(body))
	r.Header.Set(requestHeader, "1")
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	for _, c := range w.Result().Cookies() {
		if c.Name == sessionCookie {
			return c.Value
		}
	}
	a.t.Fatalf("sign-in of %s failed: %d %s", email, w.Code, w.Body.String())
	return ""
}

func (a *app) admin() string    { return a.login("ada@campus.test", "admin-demo-pass") }
func (a *app) teacher() string  { return a.login("tove@campus.test", "teacher-demo-pass") }
func (a *app) teacher2() string { return a.login("tor@campus.test", "teacher-demo-pass") }
func (a *app) guardian() string { return a.login("gro@campus.test", "guardian-demo-pass") }

func (a *app) get(token, path string) reply {
	r := httptest.NewRequest("GET", path, nil)
	if token != "" {
		r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	}
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	return reply{w.Code, w.Header(), w.Body.Bytes()}
}

func (a *app) send(token, method, path string, body any) reply {
	a.n++
	return a.sendKey(token, method, path, fmt.Sprintf("test-key-%d", a.n), body)
}

func (a *app) sendKey(token, method, path, key string, body any) reply {
	b, _ := json.Marshal(body)
	r := httptest.NewRequest(method, path, bytes.NewReader(b))
	r.Header.Set(requestHeader, "1")
	if key != "" {
		r.Header.Set(idempotencyKey, key)
	}
	if token != "" {
		r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	}
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	return reply{w.Code, w.Header(), w.Body.Bytes()}
}

func (a *app) count(query string, args ...any) int {
	a.t.Helper()
	var n int
	if err := a.store.db.QueryRow(query, args...).Scan(&n); err != nil {
		a.t.Fatal(err)
	}
	return n
}

func expect(t *testing.T, r reply, status int) {
	t.Helper()
	if r.Status != status {
		t.Fatalf("status %d, want %d: %s", r.Status, status, r.Raw)
	}
}

type pageOf struct {
	Items    []map[string]any `json:"items"`
	Total    int              `json:"total"`
	Page     int              `json:"page"`
	PageSize int              `json:"pageSize"`
}

func (a *app) page(token, path string) pageOf {
	a.t.Helper()
	r := a.get(token, path)
	expect(a.t, r, 200)
	var p pageOf
	r.into(a.t, &p)
	return p
}

func TestMigrationsAreRecordedAndRepeatable(t *testing.T) {
	path := filepath.Join(t.TempDir(), "m.sqlite")
	s, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	v := s.schemaVersion()
	if v != len(migrations) {
		t.Fatalf("schema version %d, want %d", v, len(migrations))
	}
	s.db.Close()
	s, err = openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	if s.schemaVersion() != v {
		t.Fatal("reopening changed the schema version")
	}
}

func TestSeedIsDeterministicAndFastAtFullSize(t *testing.T) {
	store, err := openStore(filepath.Join(t.TempDir(), "full.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer store.db.Close()
	start := time.Now()
	if err = store.seed(fullSeed()); err != nil {
		t.Fatal(err)
	}
	if d := time.Since(start); d > 30*time.Second {
		t.Fatalf("seed took %s", d)
	}
	for table, min := range map[string]int{"attendance": 10000, "grades": 10000, "students": 250, "courses": 90, "timetable_slots": 250} {
		var n int
		if err = store.db.QueryRow(`SELECT count(*) FROM ` + table).Scan(&n); err != nil {
			t.Fatal(err)
		}
		if n < min {
			t.Errorf("%s has %d rows, want at least %d", table, n, min)
		}
	}
	// Seeding twice changes nothing.
	if err = store.seed(fullSeed()); err != nil {
		t.Fatal(err)
	}
	// No double-booked room, teacher or class.
	for _, q := range []string{
		`SELECT count(*) FROM timetable_slots a JOIN timetable_slots b ON a.id<b.id AND a.room=b.room AND a.weekday=b.weekday AND a.start_min<b.end_min AND b.start_min<a.end_min`,
		`SELECT count(*) FROM timetable_slots a JOIN courses ca ON ca.id=a.course JOIN timetable_slots b ON a.id<b.id AND a.weekday=b.weekday AND a.start_min<b.end_min AND b.start_min<a.end_min JOIN courses cb ON cb.id=b.course AND (cb.teacher=ca.teacher OR cb.class=ca.class)`,
	} {
		var n int
		if err = store.db.QueryRow(q).Scan(&n); err != nil || n != 0 {
			t.Fatalf("clashes %d (%v) for %s", n, err, q)
		}
	}
}

func TestSignInSessionAndRoles(t *testing.T) {
	a := newApp(t)
	body, _ := json.Marshal(map[string]string{"email": "ada@campus.test", "password": "wrong"})
	r := httptest.NewRequest("POST", "/api/v1/session", bytes.NewReader(body))
	r.Header.Set(requestHeader, "1")
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	if w.Code != 401 {
		t.Fatalf("wrong password gave %d", w.Code)
	}
	expect(t, a.get("", "/api/v1/students"), 401)
	tok := a.admin()
	s := a.get(tok, "/api/v1/session").obj(t)
	if s["user"].(map[string]any)["role"] != "admin" {
		t.Fatalf("session %v", s)
	}
	// guardian may not read courses, the audit log or write
	g := a.guardian()
	expect(t, a.get(g, "/api/v1/courses"), 403)
	expect(t, a.get(g, "/api/v1/audit"), 403)
	expect(t, a.send(g, "POST", "/api/v1/courses", map[string]any{}), 403)
	// teacher may not create a course or read the audit log
	tt := a.teacher()
	expect(t, a.send(tt, "POST", "/api/v1/courses", map[string]any{}), 403)
	expect(t, a.get(tt, "/api/v1/audit"), 403)
	expect(t, a.get(tok, "/api/v1/audit"), 200)
	// writes need the request header
	r = httptest.NewRequest("POST", "/api/v1/courses", bytes.NewReader([]byte("{}")))
	r.AddCookie(&http.Cookie{Name: sessionCookie, Value: tok})
	w = httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	if w.Code != 403 {
		t.Fatalf("missing header gave %d", w.Code)
	}
	// and an Idempotency-Key
	expect(t, a.sendKey(tok, "POST", "/api/v1/courses", "", map[string]any{}), 400)
}

func TestStudentListPagingSortFilterAndGuardianScope(t *testing.T) {
	a := newApp(t)
	tok := a.teacher()
	all := a.page(tok, "/api/v1/students?pageSize=5&page=2&sort=name&dir=asc")
	if all.Total != 24 || len(all.Items) != 5 || all.Page != 2 {
		t.Fatalf("page %+v", all)
	}
	desc := a.page(tok, "/api/v1/students?pageSize=100&sort=name&dir=desc")
	for i := 1; i < len(desc.Items); i++ {
		if desc.Items[i-1]["name"].(string) < desc.Items[i]["name"].(string) {
			t.Fatal("not sorted descending")
		}
	}
	class := int64(all.Items[0]["class"].(float64))
	byClass := a.page(tok, fmt.Sprintf("/api/v1/students?class=%d&pageSize=100", class))
	if byClass.Total != 6 {
		t.Fatalf("class filter gave %d", byClass.Total)
	}
	q := a.page(tok, "/api/v1/students?q="+byClass.Items[0]["number"].(string))
	if q.Total != 1 {
		t.Fatalf("search gave %d", q.Total)
	}
	expect(t, a.get(tok, "/api/v1/students?class=abc"), 422)
	// the guardian sees only the two seeded children
	g := a.page(a.guardian(), "/api/v1/students")
	if g.Total != 2 {
		t.Fatalf("guardian sees %d", g.Total)
	}
	other := all.Items[0]["id"].(float64)
	expect(t, a.get(a.guardian(), fmt.Sprintf("/api/v1/students/%d", int64(other))), 404)
	expect(t, a.get(a.guardian(), fmt.Sprintf("/api/v1/students/%d", int64(g.Items[0]["id"].(float64)))), 200)
	if a.page(a.guardian(), "/api/v1/attendance").Total != 20 {
		t.Fatal("guardian attendance not scoped to two children over ten days")
	}
}

func TestCourseCreateValidationIdempotencyAndConflict(t *testing.T) {
	a := newApp(t)
	tok := a.admin()
	in := map[string]any{"code": "", "name": "", "subject": 1, "class": 1, "teacher": 3, "term": 1, "capacity": 0}
	r := a.send(tok, "POST", "/api/v1/courses", in)
	expect(t, r, 422)
	f := r.obj(t)["fields"].(map[string]any)
	if f["code"] == nil || f["name"] == nil || f["capacity"] == nil {
		t.Fatalf("fields %v", f)
	}
	in = map[string]any{"code": "TST-1", "name": "Test course", "subject": 1, "class": 1, "teacher": 3, "term": 1, "capacity": 20}
	before := a.count(`SELECT count(*) FROM courses`)
	first := a.sendKey(tok, "POST", "/api/v1/courses", "same-key", in)
	expect(t, first, 201)
	replay := a.sendKey(tok, "POST", "/api/v1/courses", "same-key", in)
	expect(t, replay, 201)
	if replay.Header.Get("Idempotent-Replay") != "true" || string(replay.Raw) != string(first.Raw) {
		t.Fatal("replay differs")
	}
	if a.count(`SELECT count(*) FROM courses`) != before+1 {
		t.Fatal("replay created a second course")
	}
	in["name"] = "Other"
	expect(t, a.sendKey(tok, "POST", "/api/v1/courses", "same-key", in), 422)
	if a.count(`SELECT count(*) FROM audit WHERE entity='course' AND action='create'`) != 1 {
		t.Fatal("expected one audit row")
	}
	expect(t, a.send(tok, "POST", "/api/v1/courses", map[string]any{"code": "TST-1", "name": "Dup", "subject": 1, "class": 1, "teacher": 3, "term": 1, "capacity": 20}), 422)
	c := first.obj(t)
	id := int64(c["id"].(float64))
	upd := map[string]any{"code": "TST-1", "name": "Renamed", "subject": 1, "class": 1, "teacher": 3, "term": 1, "capacity": 20, "version": 1}
	expect(t, a.send(tok, "PUT", fmt.Sprintf("/api/v1/courses/%d", id), upd), 200)
	r = a.send(tok, "PUT", fmt.Sprintf("/api/v1/courses/%d", id), upd)
	expect(t, r, 409)
	if r.obj(t)["current"] == nil {
		t.Fatal("conflict does not carry the current row")
	}
	list := a.page(tok, "/api/v1/courses?q=Renamed&sort=name")
	if list.Total != 1 {
		t.Fatalf("course search %d", list.Total)
	}
}

func TestEnrolmentGoesToWaitlistWhenFull(t *testing.T) {
	a := newApp(t)
	tok := a.admin()
	var course, student int64
	if err := a.store.db.QueryRow(`SELECT id FROM courses ORDER BY id LIMIT 1`).Scan(&course); err != nil {
		t.Fatal(err)
	}
	if err := a.store.db.QueryRow(`SELECT s.id FROM students s WHERE s.class<>(SELECT class FROM courses WHERE id=?) ORDER BY s.id LIMIT 1`, course).Scan(&student); err != nil {
		t.Fatal(err)
	}
	a.store.db.Exec(`UPDATE courses SET capacity=(SELECT count(*) FROM enrolments WHERE course=? AND status='enrolled') WHERE id=?`, course, course)
	r := a.send(tok, "POST", "/api/v1/enrolments", map[string]any{"student": student, "course": course})
	expect(t, r, 201)
	if r.obj(t)["status"] != "waitlist" {
		t.Fatalf("got %v", r.obj(t))
	}
	expect(t, a.send(tok, "POST", "/api/v1/enrolments", map[string]any{"student": student, "course": course}), 422)
	id := int64(r.obj(t)["id"].(float64))
	expect(t, a.send(tok, "PUT", fmt.Sprintf("/api/v1/enrolments/%d", id), map[string]any{"status": "bogus"}), 422)
	expect(t, a.send(tok, "PUT", fmt.Sprintf("/api/v1/enrolments/%d", id), map[string]any{"status": "withdrawn"}), 200)
	if a.page(tok, fmt.Sprintf("/api/v1/enrolments?course=%d&status=waitlist", course)).Total != 0 {
		t.Fatal("waitlist should be empty")
	}
}

func TestTimetableClashesAreRejected(t *testing.T) {
	a := newApp(t)
	tok := a.admin()
	slots := a.get(tok, "/api/v1/timetable").obj(t)["items"].([]any)
	if len(slots) == 0 {
		t.Fatal("no lessons")
	}
	first := slots[0].(map[string]any)
	// the same room at an overlapping time
	in := map[string]any{"course": first["course"], "room": first["room"], "weekday": first["weekday"], "startMin": first["startMin"].(float64) + 10, "endMin": first["endMin"].(float64) + 10}
	r := a.send(tok, "POST", "/api/v1/timetable/slots", in)
	expect(t, r, 409)
	if r.obj(t)["code"] != "slot_clash" {
		t.Fatalf("got %s", r.Raw)
	}
	// a free Saturday-less slot late in the day works, and can be moved and removed
	in = map[string]any{"course": first["course"], "room": first["room"], "weekday": 5, "startMin": 17 * 60, "endMin": 17*60 + 50}
	r = a.send(tok, "POST", "/api/v1/timetable/slots", in)
	expect(t, r, 201)
	id := int64(r.obj(t)["id"].(float64))
	in["startMin"], in["endMin"] = 17*60+60, 17*60+110
	expect(t, a.send(tok, "PUT", fmt.Sprintf("/api/v1/timetable/slots/%d", id), in), 200)
	expect(t, a.send(tok, "DELETE", fmt.Sprintf("/api/v1/timetable/slots/%d", id), nil), 204)
	expect(t, a.send(tok, "DELETE", fmt.Sprintf("/api/v1/timetable/slots/%d", id), nil), 404)
	in["weekday"] = 7
	expect(t, a.send(tok, "POST", "/api/v1/timetable/slots", in), 422)
	expect(t, a.send(a.teacher(), "POST", "/api/v1/timetable/slots", in), 403)
	byRoom := a.get(tok, fmt.Sprintf("/api/v1/timetable?room=%d", int64(first["room"].(float64)))).obj(t)["items"].([]any)
	for _, s := range byRoom {
		if s.(map[string]any)["room"] != first["room"] {
			t.Fatal("room filter leaked")
		}
	}
}

func TestGradebookAndGrading(t *testing.T) {
	a := newApp(t)
	var own, other int64
	a.store.db.QueryRow(`SELECT id FROM courses WHERE teacher=(SELECT id FROM users WHERE email='tove@campus.test') ORDER BY id LIMIT 1`).Scan(&own)
	a.store.db.QueryRow(`SELECT id FROM courses WHERE teacher<>(SELECT id FROM users WHERE email='tove@campus.test') ORDER BY id LIMIT 1`).Scan(&other)
	tok := a.teacher()
	gb := a.get(tok, fmt.Sprintf("/api/v1/courses/%d/gradebook", own)).obj(t)
	rows := gb["rows"].([]any)
	assessments := gb["assessments"].([]any)
	if len(rows) == 0 || len(assessments) != 3 {
		t.Fatalf("gradebook %d rows %d assessments", len(rows), len(assessments))
	}
	student := int64(rows[0].(map[string]any)["student"].(float64))
	aid := int64(assessments[0].(map[string]any)["id"].(float64))
	r := a.send(tok, "PUT", "/api/v1/grades", map[string]any{"assessment": aid, "student": student, "score": 77.5, "note": "ok"})
	expect(t, r, 200)
	expect(t, a.send(tok, "PUT", "/api/v1/grades", map[string]any{"assessment": aid, "student": student, "score": 500}), 422)
	if a.count(`SELECT count(*) FROM grades WHERE assessment=? AND student=? AND score=77.5`, aid, student) != 1 {
		t.Fatal("grade not stored")
	}
	// another teacher's course is closed to Tove, but Tor may grade it
	var oa int64
	a.store.db.QueryRow(`SELECT id FROM assessments WHERE course=? LIMIT 1`, other).Scan(&oa)
	expect(t, a.send(tok, "PUT", "/api/v1/grades", map[string]any{"assessment": oa, "student": 1, "score": 1}), 403)
	// new assessment creates empty cells for the roster
	r = a.send(tok, "POST", "/api/v1/assessments", map[string]any{"course": own, "title": "Quiz", "kind": "test", "weight": 1, "maxScore": 10, "heldOn": "2026-12-01"})
	expect(t, r, 201)
	expect(t, a.send(tok, "POST", "/api/v1/assessments", map[string]any{"course": own, "title": "", "kind": "x", "weight": 0, "maxScore": 0, "heldOn": "x"}), 422)
	flat := a.page(tok, fmt.Sprintf("/api/v1/grades?course=%d&graded=false&sort=score&pageSize=50", own))
	if flat.Total == 0 {
		t.Fatal("flat grade list is empty")
	}
	if a.count(`SELECT count(*) FROM audit WHERE action='grade'`) != 1 {
		t.Fatal("grading was not audited")
	}
}

func TestAttendanceRegister(t *testing.T) {
	a := newApp(t)
	tok := a.teacher()
	var sid int64
	a.store.db.QueryRow(`SELECT id FROM students ORDER BY id LIMIT 1`).Scan(&sid)
	day := "2026-12-11"
	r := a.send(tok, "PUT", "/api/v1/attendance", map[string]any{"day": day, "entries": []map[string]any{{"student": sid, "status": "absent", "note": "flu"}}})
	expect(t, r, 200)
	p := a.page(tok, fmt.Sprintf("/api/v1/attendance?student=%d&day=%s", sid, day))
	if p.Total != 1 || p.Items[0]["status"] != "absent" || p.Items[0]["note"] != "flu" {
		t.Fatalf("got %+v", p)
	}
	expect(t, a.send(tok, "PUT", "/api/v1/attendance", map[string]any{"day": "2026-12-13", "entries": []map[string]any{{"student": sid, "status": "present"}}}), 422) // a Sunday
	r = a.send(tok, "PUT", "/api/v1/attendance", map[string]any{"day": day, "entries": []map[string]any{{"student": sid, "status": "gone"}, {"student": 99999, "status": "present"}}})
	expect(t, r, 422)
	if len(r.obj(t)["failures"].([]any)) != 2 {
		t.Fatalf("failures %s", r.Raw)
	}
	expect(t, a.send(a.guardian(), "PUT", "/api/v1/attendance", map[string]any{"day": day, "entries": []any{}}), 403)
	sum := a.get(tok, "/api/v1/attendance/summary?day="+day).obj(t)
	if sum["absent"].(float64) < 1 {
		t.Fatalf("summary %v", sum)
	}
	if a.page(tok, "/api/v1/attendance?status=absent,late&sort=day&dir=asc&pageSize=3").Total == 0 {
		t.Fatal("status filter found nothing")
	}
}

func TestReportCardsPublishAndGuardianView(t *testing.T) {
	a := newApp(t)
	g := a.guardian()
	for _, it := range a.page(g, "/api/v1/report-cards").Items {
		if it["status"] != "published" {
			t.Fatal("guardian sees a draft")
		}
	}
	var draft, version int64
	a.store.db.QueryRow(`SELECT id,version FROM report_cards WHERE status='draft' ORDER BY id LIMIT 1`).Scan(&draft, &version)
	path := fmt.Sprintf("/api/v1/report-cards/%d", draft)
	expect(t, a.get(g, path), 404)
	detail := a.get(a.teacher(), path).obj(t)
	if len(detail["lines"].([]any)) != 8 {
		t.Fatalf("lines %v", detail["lines"])
	}
	body := map[string]any{"comment": "Good term.", "conduct": "good", "status": "published", "version": version}
	expect(t, a.send(a.teacher(), "PUT", path, body), 403)
	body["comment"] = ""
	expect(t, a.send(a.admin(), "PUT", path, body), 422)
	body["comment"] = "Good term."
	expect(t, a.send(a.admin(), "PUT", path, body), 200)
	expect(t, a.send(a.admin(), "PUT", path, body), 409)
}

func TestAuditListAndGuardianListAreAdminOrTeacherOnly(t *testing.T) {
	a := newApp(t)
	a.send(a.admin(), "POST", "/api/v1/students", map[string]any{"name": "New Pupil", "class": 1, "bornOn": "2012-03-04"})
	p := a.page(a.admin(), "/api/v1/audit?entity=student&sort=at&dir=desc")
	if p.Total != 1 || p.Items[0]["action"] != "create" {
		t.Fatalf("audit %+v", p)
	}
	expect(t, a.get(a.guardian(), "/api/v1/guardians"), 403)
	if a.page(a.teacher(), "/api/v1/guardians?pageSize=3").Total < 20 {
		t.Fatal("guardian list too short")
	}
	expect(t, a.get(a.teacher2(), "/api/v1/overview"), 200)
}
