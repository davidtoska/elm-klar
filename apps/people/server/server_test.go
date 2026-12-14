package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

// The tests run against a real server, a real SQLite file and the real seed.
var testClock = time.Date(2026, 12, 1, 10, 0, 0, 0, time.UTC)

type client struct {
	t     *testing.T
	base  string
	token string
}

var keyCounter atomic.Int64

func newTestServer(t *testing.T, n int) (*Server, *httptest.Server) {
	t.Helper()
	db, err := openDB(filepath.Join(t.TempDir(), "people.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	if err := seedCompany(db, n); err != nil {
		t.Fatal(err)
	}
	s := newServer(db, t.TempDir(), func() time.Time { return testClock })
	ts := httptest.NewServer(s)
	t.Cleanup(ts.Close)
	return s, ts
}

type reply struct {
	status int
	body   map[string]any
	header http.Header
}

func (c *client) send(method, path string, body any, key string) reply {
	c.t.Helper()
	var reader io.Reader
	if body != nil {
		raw, _ := json.Marshal(body)
		reader = bytes.NewReader(raw)
	}
	r, _ := http.NewRequest(method, c.base+path, reader)
	if body != nil {
		r.Header.Set("Content-Type", "application/json")
	}
	if c.token != "" {
		r.Header.Set("Authorization", "Bearer "+c.token)
	}
	if key != "" {
		r.Header.Set(idempotencyHeader, key)
	}
	resp, err := http.DefaultClient.Do(r)
	if err != nil {
		c.t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	out := reply{status: resp.StatusCode, header: resp.Header}
	if len(bytes.TrimSpace(raw)) > 0 {
		if err := json.Unmarshal(raw, &out.body); err != nil {
			c.t.Fatalf("%s %s: not JSON: %s", method, path, raw)
		}
	}
	return out
}

func (c *client) get(path string) reply { return c.send("GET", path, nil, "") }
func (c *client) write(method, path string, body any) reply {
	return c.send(method, path, body, fmt.Sprintf("k-%d", keyCounter.Add(1)))
}

func signIn(t *testing.T, base, email, password string) *client {
	t.Helper()
	c := &client{t: t, base: base}
	r := c.send("POST", "/api/session", map[string]string{"email": email, "password": password}, "")
	if r.status != 201 {
		t.Fatalf("sign in %s: %d %v", email, r.status, r.body)
	}
	c.token = r.body["token"].(string)
	return c
}

type roles struct{ employee, manager, hr *client }

func TestMain(m *testing.M) {
	pbkdf2Iterations = 1000 // fast tests; production uses 120000
	os.Exit(m.Run())
}

func setup(t *testing.T) (*Server, roles) {
	s, ts := newTestServer(t, 150)
	return s, roles{
		signIn(t, ts.URL, "employee@people.example", "employee-demo-2026"),
		signIn(t, ts.URL, "manager@people.example", "manager-demo-2026"),
		signIn(t, ts.URL, "hr@people.example", "hr-demo-2026"),
	}
}

func items(r reply) []map[string]any {
	out := []map[string]any{}
	for _, x := range r.body["items"].([]any) {
		out = append(out, x.(map[string]any))
	}
	return out
}

func fieldOf(r reply, name string) string {
	f, _ := r.body["fields"].(map[string]any)
	s, _ := f[name].(string)
	return s
}

func myEmployeeID(t *testing.T, c *client) int64 {
	r := c.get("/api/me")
	return int64(r.body["user"].(map[string]any)["employeeId"].(float64))
}

func validEmployee(email string) map[string]any {
	return map[string]any{
		"firstName": "Test", "lastName": "Person", "email": email, "phone": "+47 400 00 000", "title": "Engineer", "departmentId": 5,
		"managerId": 0, "status": "active", "location": "Oslo", "employmentType": "permanent", "hireDate": "2026-12-01", "birthDate": "1990-05-04",
		"address": "Storgata 1", "salary": 700000, "currency": "NOK", "bonusPercent": 5, "emergencyName": "Kari Person", "emergencyPhone": "+47 900 00 000",
		"emergencyRelation": "Spouse", "version": 0,
	}
}

func TestFullSeedSizeAndDeterminism(t *testing.T) {
	counts := func() [4]int {
		db, err := openDB(filepath.Join(t.TempDir(), "p.sqlite"))
		if err != nil {
			t.Fatal(err)
		}
		defer db.Close()
		if err := seedCompany(db, 3000); err != nil {
			t.Fatal(err)
		}
		if err := seedCompany(db, 3000); err != nil { // a second seed changes nothing
			t.Fatal(err)
		}
		return [4]int{count(db, `SELECT COUNT(*) FROM employees`), count(db, `SELECT COUNT(*) FROM history`), count(db, `SELECT COUNT(*) FROM leave_days`), count(db, `SELECT COUNT(*) FROM leave_requests`)}
	}
	a, b := counts(), counts()
	if a != b {
		t.Fatalf("the seed is not deterministic: %v and %v", a, b)
	}
	if a[0] != 3000 || a[1] < 10000 || a[2] < 10000 || a[3] < 3000 {
		t.Fatalf("unexpected sizes employees=%d history=%d leave_days=%d requests=%d", a[0], a[1], a[2], a[3])
	}
	t.Logf("employees=%d history=%d leave_days=%d leave_requests=%d", a[0], a[1], a[2], a[3])
}

func TestSignInAndSession(t *testing.T) {
	_, ts := newTestServer(t, 100)
	anon := &client{t: t, base: ts.URL}
	if r := anon.get("/api/me"); r.status != 401 {
		t.Fatalf("anonymous /api/me: %d", r.status)
	}
	if r := anon.send("POST", "/api/session", map[string]string{"email": "hr@people.example", "password": "wrong"}, ""); r.status != 401 || r.body["code"] != "badCredentials" {
		t.Fatalf("wrong password: %d %v", r.status, r.body)
	}
	if r := anon.send("POST", "/api/session", map[string]string{"email": "nobody@people.example", "password": "x"}, ""); r.status != 401 {
		t.Fatalf("unknown user: %d", r.status)
	}
	if r := anon.send("POST", "/api/session", map[string]string{"email": "", "password": ""}, ""); r.status != 422 || fieldOf(r, "email") == "" || fieldOf(r, "password") == "" {
		t.Fatalf("empty sign in: %d %v", r.status, r.body)
	}
	hr := signIn(t, ts.URL, "hr@people.example", "hr-demo-2026")
	me := hr.get("/api/me")
	if me.status != 200 || me.body["user"].(map[string]any)["role"] != "hr" {
		t.Fatalf("me: %v", me.body)
	}
	if r := hr.write("DELETE", "/api/session", nil); r.status != 204 {
		t.Fatalf("sign out: %d", r.status)
	}
	if r := hr.get("/api/me"); r.status != 401 {
		t.Fatalf("the session survived sign out: %d", r.status)
	}
}

func TestSessionCookie(t *testing.T) {
	_, ts := newTestServer(t, 100)
	body := strings.NewReader(`{"email":"hr@people.example","password":"hr-demo-2026"}`)
	resp, err := http.Post(ts.URL+"/api/session", "application/json", body)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	var cookie *http.Cookie
	for _, c := range resp.Cookies() {
		if c.Name == sessionCookie {
			cookie = c
		}
	}
	if cookie == nil || !cookie.HttpOnly {
		t.Fatal("no HttpOnly session cookie")
	}
	r, _ := http.NewRequest("GET", ts.URL+"/api/me", nil)
	r.AddCookie(cookie)
	got, _ := http.DefaultClient.Do(r)
	got.Body.Close()
	if got.StatusCode != 200 {
		t.Fatalf("cookie sign-in: %d", got.StatusCode)
	}
}

func TestPasswordHashing(t *testing.T) {
	h := hashPassword("secret-1")
	if strings.Contains(h, "secret-1") || !verifyPassword("secret-1", h) || verifyPassword("secret-2", h) || verifyPassword("x", "garbage") {
		t.Fatal("password hashing is wrong")
	}
	if hashPassword("secret-1") == h {
		t.Fatal("hashes must be salted")
	}
}

func TestWritesNeedIdempotencyKey(t *testing.T) {
	_, r := setup(t)
	if got := r.hr.send("POST", "/api/employees", validEmployee("a@b.example"), ""); got.status != 400 || got.body["code"] != "idempotencyKeyRequired" {
		t.Fatalf("POST without key: %d %v", got.status, got.body)
	}
	if got := r.hr.send("PUT", "/api/me/preferences", preferences{"en", "dark", "compact"}, ""); got.status != 400 {
		t.Fatalf("PUT without key: %d", got.status)
	}
	if got := r.hr.send("DELETE", "/api/departments/1", nil, ""); got.status != 400 {
		t.Fatalf("DELETE without key: %d", got.status)
	}
}

func TestIdempotentReplay(t *testing.T) {
	s, r := setup(t)
	before := count(s.db, `SELECT COUNT(*) FROM employees`)
	body := validEmployee("replay@northwind.example")
	first := r.hr.send("POST", "/api/employees", body, "same-key")
	second := r.hr.send("POST", "/api/employees", body, "same-key")
	if first.status != 201 || second.status != 201 {
		t.Fatalf("statuses %d %d %v", first.status, second.status, second.body)
	}
	if first.body["id"] != second.body["id"] || second.header.Get("Idempotent-Replay") != "true" || first.header.Get("Idempotent-Replay") != "" {
		t.Fatalf("replay did not return the first answer: %v %v", first.body["id"], second.body["id"])
	}
	if got := count(s.db, `SELECT COUNT(*) FROM employees`); got != before+1 {
		t.Fatalf("employees %d, want %d", got, before+1)
	}
	if got := count(s.db, `SELECT COUNT(*) FROM audit WHERE action='create' AND entity='employee'`); got != 1 {
		t.Fatalf("audit rows for the replayed create: %d", got)
	}
	other := validEmployee("other@northwind.example")
	if got := r.hr.send("POST", "/api/employees", other, "same-key"); got.status != 422 || got.body["code"] != "idempotencyKeyReused" {
		t.Fatalf("same key, other body: %d %v", got.status, got.body)
	}
	if got := r.manager.send("POST", "/api/leave-requests", map[string]any{}, "same-key"); got.status != 403 && got.status != 422 {
		t.Fatalf("same key, other user: %d", got.status)
	}
	// A failed request stores nothing: the key can be used again for a corrected request.
	bad := validEmployee("not an email")
	if got := r.hr.send("POST", "/api/employees", bad, "retry-key"); got.status != 422 {
		t.Fatalf("invalid create: %d", got.status)
	}
	if got := r.hr.send("POST", "/api/employees", validEmployee("fixed@northwind.example"), "retry-key"); got.status != 201 {
		t.Fatalf("corrected create: %d %v", got.status, got.body)
	}
}

func TestEmployeeListPagingSortingFiltering(t *testing.T) {
	_, r := setup(t)
	all := r.employee.get("/api/employees?pageSize=200&sort=name")
	if all.status != 200 || int(all.body["total"].(float64)) != 150 || int(all.body["page"].(float64)) != 1 {
		t.Fatalf("list: %d %v", all.status, all.body["total"])
	}
	names := []string{}
	for _, e := range items(all) {
		names = append(names, strings.ToLower(e["lastName"].(string)+" "+e["firstName"].(string)))
	}
	if !sort.StringsAreSorted(names) {
		t.Fatal("sort=name is not ordered by last name, first name")
	}
	desc := r.employee.get("/api/employees?pageSize=5&sort=name&dir=desc")
	if items(desc)[0]["lastName"] == items(all)[0]["lastName"] && len(items(desc)) != 5 {
		t.Fatal("descending page is wrong")
	}
	// Pages do not overlap and cover everything.
	seen := map[float64]bool{}
	for p := 1; p <= 6; p++ {
		page := r.employee.get(fmt.Sprintf("/api/employees?pageSize=30&page=%d&sort=hireDate", p))
		for _, e := range items(page) {
			if seen[e["id"].(float64)] {
				t.Fatalf("employee %v appears on two pages", e["id"])
			}
			seen[e["id"].(float64)] = true
		}
	}
	if len(seen) != 150 {
		t.Fatalf("pages cover %d employees", len(seen))
	}
	active := r.employee.get("/api/employees?status=active&pageSize=200")
	for _, e := range items(active) {
		if e["status"] != "active" {
			t.Fatal("status filter leaked")
		}
	}
	someone := items(all)[10]
	found := r.employee.get("/api/employees?q=" + strings.ToLower(someone["lastName"].(string)))
	if int(found.body["total"].(float64)) < 1 {
		t.Fatal("search did not find an existing last name")
	}
	platform := r.employee.get("/api/employees?department=2&pageSize=200") // Engineering includes its sub-departments
	if int(platform.body["total"].(float64)) < 10 {
		t.Fatalf("department filter with sub-departments: %v", platform.body["total"])
	}
	for _, bad := range []string{"sort=salary", "dir=sideways", "pageSize=1000", "page=0", "status=gone", "department=x"} {
		if got := r.employee.get("/api/employees?" + bad); got.status != 422 {
			t.Fatalf("%s: %d, want 422", bad, got.status)
		}
	}
	if got := r.employee.get("/api/employees?q=%25"); got.status != 200 || int(got.body["total"].(float64)) != 0 {
		t.Fatalf("a percent sign must be literal: %v", got.body["total"])
	}
}

func TestEmployeeCreateValidationAndEffects(t *testing.T) {
	s, r := setup(t)
	if got := r.employee.write("POST", "/api/employees", validEmployee("x@y.example")); got.status != 403 {
		t.Fatalf("employee created an employee: %d", got.status)
	}
	empty := r.hr.write("POST", "/api/employees", map[string]any{})
	if empty.status != 422 {
		t.Fatalf("empty create: %d", empty.status)
	}
	for _, f := range []string{"firstName", "lastName", "email", "title", "departmentId", "status", "location", "employmentType", "hireDate", "currency"} {
		if fieldOf(empty, f) == "" {
			t.Errorf("no field error for %s", f)
		}
	}
	dup := validEmployee("hr@northwind.example")
	existing := items(r.hr.get("/api/employees?pageSize=1"))[0]["email"].(string)
	dup["email"] = strings.ToUpper(existing)
	if got := r.hr.write("POST", "/api/employees", dup); got.status != 422 || fieldOf(got, "email") == "" {
		t.Fatalf("duplicate email: %d %v", got.status, got.body)
	}
	loop := validEmployee("loop@northwind.example")
	loop["emergencyPhone"] = ""
	if got := r.hr.write("POST", "/api/employees", loop); got.status != 422 || fieldOf(got, "emergencyPhone") == "" {
		t.Fatalf("emergency contact needs a phone: %v", got.body)
	}
	good := r.hr.write("POST", "/api/employees", validEmployee("new.hire@northwind.example"))
	if good.status != 201 {
		t.Fatalf("create: %d %v", good.status, good.body)
	}
	id := int64(good.body["id"].(float64))
	if count(s.db, `SELECT COUNT(*) FROM onboarding_tasks WHERE employee_id=?`, id) != len(defaultOnboarding) {
		t.Fatal("no onboarding checklist for the new employee")
	}
	if count(s.db, `SELECT COUNT(*) FROM history WHERE employee_id=?`, id) != 1 {
		t.Fatal("no history entry for the new employee")
	}
	if count(s.db, `SELECT COUNT(*) FROM audit WHERE entity='employee' AND entity_id=? AND action='create'`, id) != 1 {
		t.Fatal("no audit row for the new employee")
	}
}

func TestEmployeeVisibilityAndSelfService(t *testing.T) {
	_, r := setup(t)
	selfID, managerID := myEmployeeID(t, r.employee), myEmployeeID(t, r.manager)
	own := r.employee.get(fmt.Sprintf("/api/employees/%d", selfID))
	if own.status != 200 || own.body["salary"] == nil || own.body["emergencyName"] == nil {
		t.Fatalf("own record misses sections: %v", own.body)
	}
	boss := r.employee.get(fmt.Sprintf("/api/employees/%d", managerID))
	if boss.status != 200 || boss.body["salary"] != nil || boss.body["address"] != nil || boss.body["birthDate"] != nil {
		t.Fatalf("a colleague's private sections leaked: %v", boss.body)
	}
	if h := r.employee.get(fmt.Sprintf("/api/employees/%d/history", managerID)); h.status != 403 {
		t.Fatalf("history of another: %d", h.status)
	}
	team := r.manager.get(fmt.Sprintf("/api/employees/%d", selfID))
	if team.body["address"] == nil || team.body["salary"] != nil {
		t.Fatalf("a manager sees personal details but not compensation: %v", team.body)
	}
	if got := r.hr.get(fmt.Sprintf("/api/employees/%d", selfID)); got.body["salary"] == nil {
		t.Fatal("HR must see compensation")
	}
	if got := r.hr.get("/api/employees/999999"); got.status != 404 {
		t.Fatalf("missing employee: %d", got.status)
	}

	// Self-service: phone and emergency contact only.
	edit := map[string]any{}
	for k, v := range validEmployee("") {
		edit[k] = v
	}
	copyFrom := func(src reply) map[string]any {
		in := validEmployee("")
		for _, k := range []string{"firstName", "lastName", "email", "phone", "title", "status", "location", "employmentType", "hireDate", "birthDate", "address", "currency", "emergencyName", "emergencyPhone", "emergencyRelation"} {
			if v, ok := src.body[k]; ok {
				in[k] = v
			}
		}
		for _, k := range []string{"departmentId", "managerId", "salary", "bonusPercent", "version"} {
			if v, ok := src.body[k]; ok {
				in[k] = v
			}
		}
		return in
	}
	in := copyFrom(own)
	in["phone"] = "+47 999 99 999"
	in["emergencyName"] = "Ola Nordmann"
	in["emergencyPhone"] = "+47 888 88 888"
	saved := r.employee.write("PUT", fmt.Sprintf("/api/employees/%d", selfID), in)
	if saved.status != 200 || saved.body["phone"] != "+47 999 99 999" || int(saved.body["version"].(float64)) != int(own.body["version"].(float64))+1 {
		t.Fatalf("self edit: %d %v", saved.status, saved.body)
	}
	hist := r.hr.get(fmt.Sprintf("/api/employees/%d/history?pageSize=3", selfID))
	if first := items(hist)[0]; first["actor"] == "" || first["new"] == "" {
		t.Fatalf("history missing the change: %v", hist.body)
	}
	// A stale version is a conflict that carries the current record.
	stale := r.employee.write("PUT", fmt.Sprintf("/api/employees/%d", selfID), in)
	if stale.status != 409 || stale.body["current"] == nil {
		t.Fatalf("stale save: %d %v", stale.status, stale.body)
	}
	// Restricted fields are refused per field.
	fresh := copyFrom(r.employee.get(fmt.Sprintf("/api/employees/%d", selfID)))
	fresh["title"] = "Chief Everything"
	fresh["salary"] = 9000000
	denied := r.employee.write("PUT", fmt.Sprintf("/api/employees/%d", selfID), fresh)
	if denied.status != 422 || fieldOf(denied, "title") == "" || fieldOf(denied, "salary") == "" {
		t.Fatalf("restricted fields: %d %v", denied.status, denied.body)
	}
	if other := r.employee.write("PUT", fmt.Sprintf("/api/employees/%d", managerID), in); other.status != 403 {
		t.Fatalf("editing another employee: %d", other.status)
	}
	// HR changes everything.
	hrIn := copyFrom(r.hr.get(fmt.Sprintf("/api/employees/%d", selfID)))
	hrIn["title"] = "Principal Engineer"
	hrIn["salary"] = 910000
	if got := r.hr.write("PUT", fmt.Sprintf("/api/employees/%d", selfID), hrIn); got.status != 200 || got.body["title"] != "Principal Engineer" {
		t.Fatalf("HR edit: %d %v", got.status, got.body)
	}
	// A manager loop is rejected.
	loop := copyFrom(r.hr.get(fmt.Sprintf("/api/employees/%d", managerID)))
	loop["managerId"] = selfID
	if got := r.hr.write("PUT", fmt.Sprintf("/api/employees/%d", managerID), loop); got.status != 422 || fieldOf(got, "managerId") == "" {
		t.Fatalf("reporting loop: %d %v", got.status, got.body)
	}
}

func TestLeaveApprovalFlow(t *testing.T) {
	s, r := setup(t)
	request := map[string]any{"kind": "annual", "startDate": "2027-03-01", "endDate": "2027-03-05", "reason": "Skiing"}
	made := r.employee.write("POST", "/api/leave-requests", request)
	if made.status != 201 || made.body["status"] != "pending" || int(made.body["days"].(float64)) != 5 {
		t.Fatalf("create leave: %d %v", made.status, made.body)
	}
	id := int64(made.body["id"].(float64))
	if overlap := r.employee.write("POST", "/api/leave-requests", map[string]any{"kind": "sick", "startDate": "2027-03-03", "endDate": "2027-03-03"}); overlap.status != 422 || fieldOf(overlap, "startDate") == "" {
		t.Fatalf("overlap: %d %v", overlap.status, overlap.body)
	}
	if bad := r.employee.write("POST", "/api/leave-requests", map[string]any{"kind": "annual", "startDate": "2027-05-05", "endDate": "2027-05-01"}); bad.status != 422 || fieldOf(bad, "endDate") == "" {
		t.Fatalf("end before start: %d", bad.status)
	}
	if weekend := r.employee.write("POST", "/api/leave-requests", map[string]any{"kind": "annual", "startDate": "2027-05-01", "endDate": "2027-05-02"}); weekend.status != 422 {
		t.Fatalf("weekend only: %d", weekend.status)
	}
	if long := r.employee.write("POST", "/api/leave-requests", map[string]any{"kind": "annual", "startDate": "2027-06-01", "endDate": "2027-08-31"}); long.status != 422 {
		t.Fatalf("more than the balance: %d %v", long.status, long.body)
	}
	if unpaid := r.employee.write("POST", "/api/leave-requests", map[string]any{"kind": "unpaid", "startDate": "2027-09-01", "endDate": "2027-09-02"}); fieldOf(unpaid, "reason") == "" {
		t.Fatal("unpaid leave needs a reason")
	}
	path := fmt.Sprintf("/api/leave-requests/%d/decision", id)
	if got := r.employee.write("POST", path, map[string]string{"decision": "approve"}); got.status != 403 {
		t.Fatalf("employee approved: %d", got.status)
	}
	if got := r.manager.write("POST", path, map[string]string{"decision": "reject"}); got.status != 422 || fieldOf(got, "comment") == "" {
		t.Fatalf("reject without a comment: %d %v", got.status, got.body)
	}
	approved := r.manager.write("POST", path, map[string]string{"decision": "approve", "comment": "Enjoy"})
	if approved.status != 200 || approved.body["status"] != "approved" || approved.body["decidedByName"] == "" {
		t.Fatalf("approve: %d %v", approved.status, approved.body)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_days WHERE request_id=?`, id); n != 5 {
		t.Fatalf("leave days written: %d", n)
	}
	if again := r.manager.write("POST", path, map[string]string{"decision": "approve"}); again.status != 409 {
		t.Fatalf("second decision: %d", again.status)
	}
	bal := r.employee.get("/api/leave-balance?year=2027")
	if int(bal.body["used"].(float64)) != 5 || int(bal.body["remaining"].(float64)) != 20 {
		t.Fatalf("balance: %v", bal.body)
	}
	cal := r.manager.get("/api/leave-calendar?month=2027-03")
	if len(items(cal)) < 1 {
		t.Fatalf("team calendar misses the approved leave: %v", cal.body)
	}
	if got := r.employee.get("/api/leave-calendar?month=2027-03"); got.status != 403 {
		t.Fatalf("employee saw the team calendar: %d", got.status)
	}
	// Cancel releases the days.
	if got := r.employee.write("DELETE", fmt.Sprintf("/api/leave-requests/%d", id), nil); got.status != 204 {
		t.Fatalf("cancel: %d %v", got.status, got.body)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM leave_days WHERE request_id=?`, id); n != 0 {
		t.Fatalf("days left after cancel: %d", n)
	}
	if got := r.employee.write("DELETE", fmt.Sprintf("/api/leave-requests/%d", id), nil); got.status != 409 {
		t.Fatalf("second cancel: %d", got.status)
	}
	// Scopes.
	mine := r.employee.get("/api/leave-requests?status=cancelled")
	if len(items(mine)) < 1 {
		t.Fatal("own list misses the cancelled request")
	}
	if got := r.employee.get("/api/leave-requests?scope=all"); got.status != 403 {
		t.Fatalf("employee scope all: %d", got.status)
	}
	if got := r.hr.get("/api/leave-requests?scope=all&pageSize=10&sort=days&dir=desc"); got.status != 200 || len(items(got)) != 10 {
		t.Fatalf("hr list: %d", got.status)
	}
	team := r.manager.get("/api/leave-requests?scope=team&pageSize=100")
	for _, l := range items(team) {
		if l["employeeId"].(float64) == float64(myEmployeeID(t, r.manager)) {
			t.Fatal("team scope includes the manager's own leave")
		}
	}
}

func TestReviewsFlow(t *testing.T) {
	s, r := setup(t)
	selfID := myEmployeeID(t, r.employee)
	if got := r.employee.write("POST", "/api/reviews", map[string]any{"employeeId": selfID, "period": "2027-H1"}); got.status != 403 {
		t.Fatalf("employee wrote a review: %d", got.status)
	}
	if got := r.manager.write("POST", "/api/reviews", map[string]any{"employeeId": 1, "period": "2027-H1"}); got.status != 422 || fieldOf(got, "employeeId") == "" {
		t.Fatalf("review of a non-report: %d %v", got.status, got.body)
	}
	made := r.manager.write("POST", "/api/reviews", map[string]any{"employeeId": selfID, "period": "2027-H1", "rating": 0, "summary": ""})
	if made.status != 201 {
		t.Fatalf("create review: %d %v", made.status, made.body)
	}
	id := int64(made.body["id"].(float64))
	if dup := r.manager.write("POST", "/api/reviews", map[string]any{"employeeId": selfID, "period": "2027-H1"}); dup.status != 422 || fieldOf(dup, "period") == "" {
		t.Fatalf("duplicate period: %d", dup.status)
	}
	submitPath := fmt.Sprintf("/api/reviews/%d/submit", id)
	if early := r.manager.write("POST", submitPath, nil); early.status != 422 || fieldOf(early, "rating") == "" || fieldOf(early, "summary") == "" {
		t.Fatalf("early submit: %d %v", early.status, early.body)
	}
	// The subject cannot see a draft.
	for _, l := range items(r.employee.get("/api/reviews?pageSize=200")) {
		if l["id"].(float64) == float64(id) {
			t.Fatal("a draft review is visible to its subject")
		}
	}
	edited := r.manager.write("PUT", fmt.Sprintf("/api/reviews/%d", id), map[string]any{"rating": 4, "summary": "Consistent and careful work throughout the half year."})
	if edited.status != 200 || int(edited.body["rating"].(float64)) != 4 {
		t.Fatalf("edit draft: %d %v", edited.status, edited.body)
	}
	if got := r.manager.write("POST", submitPath, nil); got.status != 200 || got.body["status"] != "submitted" {
		t.Fatalf("submit: %d %v", got.status, got.body)
	}
	if got := r.manager.write("PUT", fmt.Sprintf("/api/reviews/%d", id), map[string]any{"rating": 1, "summary": "x"}); got.status != 409 {
		t.Fatalf("editing a submitted review: %d", got.status)
	}
	seen := false
	for _, l := range items(r.employee.get("/api/reviews?pageSize=200")) {
		seen = seen || l["id"].(float64) == float64(id)
	}
	if !seen {
		t.Fatal("the subject cannot see the submitted review")
	}
	if n := count(s.db, `SELECT COUNT(*) FROM audit WHERE entity='review' AND entity_id=?`, id); n != 3 {
		t.Fatalf("review audit rows: %d", n)
	}
}

func TestDepartmentsOnboardingAndPermissions(t *testing.T) {
	_, r := setup(t)
	deps := r.employee.get("/api/departments")
	if deps.status != 200 || len(items(deps)) != len(deptDefs) {
		t.Fatalf("departments: %d", len(items(deps)))
	}
	if first := items(deps)[0]; first["depth"].(float64) != 0 {
		t.Fatalf("the tree must start with a root: %v", first)
	}
	if got := r.employee.write("POST", "/api/departments", map[string]any{"name": "Skunkworks"}); got.status != 403 {
		t.Fatalf("employee created a department: %d", got.status)
	}
	if got := r.hr.write("POST", "/api/departments", map[string]any{"name": "platform"}); got.status != 422 || fieldOf(got, "name") == "" {
		t.Fatalf("duplicate department name: %d %v", got.status, got.body)
	}
	made := r.hr.write("POST", "/api/departments", map[string]any{"name": "Skunkworks", "parentId": 2, "costCenter": "CC999"})
	if made.status != 201 {
		t.Fatalf("create department: %d %v", made.status, made.body)
	}
	id := int64(made.body["id"].(float64))
	if got := r.hr.write("PUT", "/api/departments/2", map[string]any{"name": "Engineering", "parentId": id}); got.status != 422 || fieldOf(got, "parentId") == "" {
		t.Fatalf("department cycle: %d %v", got.status, got.body)
	}
	if got := r.hr.write("DELETE", "/api/departments/2", nil); got.status != 409 {
		t.Fatalf("deleting a department with people: %d", got.status)
	}
	if got := r.hr.write("DELETE", fmt.Sprintf("/api/departments/%d", id), nil); got.status != 204 {
		t.Fatalf("delete empty department: %d", got.status)
	}
	// Onboarding.
	selfID := myEmployeeID(t, r.employee)
	list := r.hr.get("/api/onboarding?pageSize=5")
	if list.status != 200 || int(list.body["total"].(float64)) < 1 {
		t.Fatalf("onboarding summary: %v", list.body)
	}
	first := items(list)[0]
	tasks := r.hr.get(fmt.Sprintf("/api/employees/%d/onboarding", int64(first["employeeId"].(float64))))
	taskID := int64(items(tasks)[0]["id"].(float64))
	if got := r.employee.write("PUT", fmt.Sprintf("/api/onboarding-tasks/%d", taskID), map[string]bool{"done": true}); got.status != 403 && int64(first["employeeId"].(float64)) != selfID {
		t.Fatalf("an unrelated employee ticked a task: %d", got.status)
	}
	if got := r.hr.write("PUT", fmt.Sprintf("/api/onboarding-tasks/%d", taskID), map[string]bool{"done": true}); got.status != 200 || got.body["done"] != true {
		t.Fatalf("tick task: %d %v", got.status, got.body)
	}
	// Permissions.
	perms := r.employee.get("/api/permissions")
	if perms.status != 200 || len(perms.body["permissions"].([]any)) != len(permissionTable) {
		t.Fatal("permissions endpoint")
	}
	me := r.manager.get("/api/me")
	if len(me.body["permissions"].([]any)) <= len(permissionsOf(roleEmployee)) {
		t.Fatal("a manager must have more permissions than an employee")
	}
}

func TestAuditDashboardSearchPreferences(t *testing.T) {
	s, r := setup(t)
	if got := r.employee.get("/api/audit"); got.status != 403 {
		t.Fatalf("employee read the audit log: %d", got.status)
	}
	if got := r.employee.get("/api/dashboard"); got.status != 403 {
		t.Fatalf("employee read the dashboard: %d", got.status)
	}
	prefs := r.employee.write("PUT", "/api/me/preferences", preferences{"nb", "dark", "compact"})
	if prefs.status != 200 {
		t.Fatalf("preferences: %d %v", prefs.status, prefs.body)
	}
	if got := r.employee.write("PUT", "/api/me/preferences", preferences{"nb", "dark", "normal"}); got.status != 200 {
		t.Fatalf("density normal: %d %v", got.status, got.body)
	}
	if got := r.employee.get("/api/me"); got.body["preferences"].(map[string]any)["locale"] != "nb" {
		t.Fatalf("preferences were not stored: %v", got.body)
	}
	if got := r.employee.write("PUT", "/api/me/preferences", preferences{"xx", "neon", "huge"}); got.status != 422 || fieldOf(got, "locale") == "" || fieldOf(got, "mode") == "" || fieldOf(got, "density") == "" {
		t.Fatalf("invalid preferences: %d %v", got.status, got.body)
	}
	log := r.hr.get("/api/audit?entity=preferences")
	if log.status != 200 || len(items(log)) != 2 || items(log)[0]["actor"] == "" {
		t.Fatalf("audit log: %v", log.body)
	}
	// Failed writes leave no audit row.
	before := count(s.db, `SELECT COUNT(*) FROM audit`)
	r.hr.write("POST", "/api/employees", map[string]any{})
	if count(s.db, `SELECT COUNT(*) FROM audit`) != before {
		t.Fatal("a rejected write left an audit row")
	}
	sorted := r.hr.get("/api/audit?sort=at&dir=asc&pageSize=3")
	if sorted.status != 200 || len(items(sorted)) != 3 {
		t.Fatalf("audit sort: %d", sorted.status)
	}
	if got := r.hr.get("/api/audit?q=signed+in"); int(got.body["total"].(float64)) < 3 {
		t.Fatalf("audit text filter: %v", got.body["total"])
	}
	dash := r.manager.get("/api/dashboard")
	if dash.status != 200 || dash.body["scope"] != "team" || len(dash.body["hiresPerMonth"].([]any)) != 12 {
		t.Fatalf("manager dashboard: %v", dash.body)
	}
	company := r.hr.get("/api/dashboard")
	if company.body["scope"] != "company" || int(company.body["headcount"].(float64)) < 100 {
		t.Fatalf("company dashboard: %v", company.body)
	}
	name := items(r.hr.get("/api/employees?pageSize=1"))[0]["lastName"].(string)
	found := r.employee.get("/api/search?q=" + name)
	if found.status != 200 || len(found.body["employees"].([]any)) < 1 {
		t.Fatalf("search: %v", found.body)
	}
}

func TestUnknownRoutesAndMethods(t *testing.T) {
	_, r := setup(t)
	if got := r.hr.get("/api/nothing"); got.status != 404 || got.body["code"] != "notFound" {
		t.Fatalf("unknown endpoint: %d %v", got.status, got.body)
	}
	if got := (&client{t: t, base: r.hr.base}).get("/api/employees"); got.status != 401 {
		t.Fatalf("anonymous list: %d", got.status)
	}
	if got := r.hr.send("POST", "/api/employees", nil, "k-nil-body"); got.status != 400 {
		t.Fatalf("empty body: %d", got.status)
	}
	raw, _ := http.NewRequest("POST", r.hr.base+"/api/employees", strings.NewReader(`{"firstName":"A","nope":1}`))
	raw.Header.Set("Authorization", "Bearer "+r.hr.token)
	raw.Header.Set(idempotencyHeader, "k-unknown-field")
	resp, _ := http.DefaultClient.Do(raw)
	resp.Body.Close()
	if resp.StatusCode != 400 {
		t.Fatalf("unknown field: %d", resp.StatusCode)
	}
}

func TestFormSupportEndpoints(t *testing.T) {
	_, r := setup(t)
	opts := r.manager.get("/api/employee-options?reports=1")
	if opts.status != 200 || len(items(opts)) == 0 {
		t.Fatalf("report options: %d %v", opts.status, opts.body)
	}
	mine := myEmployeeID(t, r.manager)
	for _, o := range items(opts) {
		e := r.manager.get(fmt.Sprintf("/api/employees/%v", o["id"]))
		if int64(e.body["managerId"].(float64)) != mine {
			t.Fatalf("option %v does not report to the manager", o)
		}
	}
	first := items(r.hr.get("/api/employee-options?q=a"))
	if len(first) == 0 || len(first) > 20 {
		t.Fatalf("search options: %d", len(first))
	}
	// Members of a department: direct only, or with the sub-departments.
	deps := items(r.hr.get("/api/departments"))
	var parent float64
	for _, d := range deps {
		if d["parentId"].(float64) == 0 {
			parent = d["id"].(float64)
			break
		}
	}
	all := r.hr.get(fmt.Sprintf("/api/employees?department=%v&pageSize=1", parent))
	direct := r.hr.get(fmt.Sprintf("/api/employees?department=%v&direct=1&pageSize=1", parent))
	if all.status != 200 || direct.status != 200 || direct.body["total"].(float64) > all.body["total"].(float64) {
		t.Fatalf("members: %v %v", all.body["total"], direct.body["total"])
	}
	// Version conflict on edit answers 409 with the current record.
	e := r.hr.get("/api/employees/5")
	body := map[string]any{}
	for _, k := range []string{"firstName", "lastName", "email", "phone", "title", "departmentId", "managerId", "status", "location", "employmentType", "hireDate"} {
		body[k] = e.body[k]
	}
	body["birthDate"], body["address"] = e.body["birthDate"], e.body["address"]
	body["salary"], body["currency"], body["bonusPercent"] = e.body["salary"], e.body["currency"], e.body["bonusPercent"]
	body["version"] = 99
	if got := r.hr.write("PUT", "/api/employees/5", body); got.status != 409 || got.body["current"] == nil {
		t.Fatalf("stale version: %d %v", got.status, got.body)
	}
	if got := r.employee.get("/api/employee-options"); got.status != 200 {
		t.Fatalf("employee options: %d", got.status)
	}
}

// The approvals screen reads the pending queue of the team (manager) or everyone (HR),
// filtered by status and kind, and decides one request; the decision is in the audit log.
func TestApprovalQueueAndAuditOfDecision(t *testing.T) {
	_, r := setup(t)
	made := r.employee.write("POST", "/api/leave-requests", map[string]any{"kind": "study", "startDate": "2027-04-12", "endDate": "2027-04-13", "reason": "Course"})
	if made.status != 201 {
		t.Fatalf("create leave: %d %v", made.status, made.body)
	}
	id := made.body["id"].(float64)
	queue := r.manager.get("/api/leave-requests?scope=team&status=pending&kind=study&sort=startDate&dir=asc&pageSize=50")
	if queue.status != 200 {
		t.Fatalf("manager queue: %d %v", queue.status, queue.body)
	}
	found := false
	for _, l := range items(queue) {
		if l["status"] != "pending" || l["kind"] != "study" {
			t.Fatalf("queue filters ignored: %v", l)
		}
		if l["id"].(float64) == id {
			found = true
			if l["canDecide"] != true || l["employeeName"] == "" || l["departmentName"] == "" {
				t.Fatalf("queue row: %v", l)
			}
		}
	}
	if !found {
		t.Fatal("the new request is not in the manager's queue")
	}
	if got := r.employee.get("/api/leave-requests?scope=team&status=pending"); got.status != 403 {
		t.Fatalf("employee read the team queue: %d", got.status)
	}
	if got := r.manager.get("/api/leave-requests?scope=all&status=pending"); got.status != 403 {
		t.Fatalf("manager read the company queue: %d", got.status)
	}
	if got := r.hr.get("/api/leave-requests?scope=all&status=pending&pageSize=5"); got.status != 200 || len(items(got)) != 5 {
		t.Fatalf("hr queue: %d", got.status)
	}
	path := fmt.Sprintf("/api/leave-requests/%d/decision", int64(id))
	if got := r.manager.write("POST", path, map[string]string{"decision": "reject", "comment": "Not now"}); got.status != 200 || got.body["status"] != "rejected" {
		t.Fatalf("reject: %d %v", got.status, got.body)
	}
	log := r.hr.get("/api/audit?entity=leave&action=reject&sort=id&dir=desc")
	if log.status != 200 || len(items(log)) < 1 || items(log)[0]["entityId"].(float64) != id {
		t.Fatalf("audit of the rejection: %v", log.body)
	}
	gone := r.manager.get("/api/leave-requests?scope=team&status=pending&kind=study&pageSize=50")
	for _, l := range items(gone) {
		if l["id"].(float64) == id {
			t.Fatal("a decided request is still in the queue")
		}
	}
}
