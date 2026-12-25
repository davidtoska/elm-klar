package main

import (
	"fmt"
	"sort"
	"strings"
	"testing"
)

func (a *testApp) createUser(admin, email, role, password string) reply {
	return a.do("POST", "/api/users", map[string]any{"name": "Test " + role, "email": email, "role": role, "password": password}, opts{cookie: admin})
}

func TestDeactivatedUserSessionStops(t *testing.T) {
	a := newApp(t, true)
	admin := a.admin()
	r := a.createUser(admin, "sessions@campus.test", roleRegistrar, "a-long-password-1")
	if r.status != 200 {
		t.Fatalf("create: %d %s", r.status, r.body)
	}
	id := int64(r.json()["id"].(float64))
	s := a.do("POST", "/api/session", map[string]string{"email": "sessions@campus.test", "password": "a-long-password-1"}, opts{})
	if s.status != 200 || len(s.cookies) == 0 {
		t.Fatalf("sign-in: %d %s", s.status, s.body)
	}
	cookie := s.cookies[0].Value
	if got := a.get("/api/dashboard/students", cookie).status; got != 200 {
		t.Fatalf("before: %d", got)
	}
	u := r.json()
	off := a.do("PUT", fmt.Sprintf("/api/users/%d", id), map[string]any{"version": u["version"], "name": u["name"], "email": u["email"], "role": u["role"], "active": false}, opts{cookie: admin})
	if off.status != 200 {
		t.Fatalf("deactivate: %d %s", off.status, off.body)
	}
	if got := a.get("/api/dashboard/students", cookie).status; got != 401 {
		t.Errorf("the session of a deactivated user answers %d, want 401", got)
	}
	if n := a.do("POST", "/api/session", map[string]string{"email": "sessions@campus.test", "password": "a-long-password-1"}, opts{}).status; n == 200 {
		t.Error("a deactivated user signed in")
	}
}

func TestLastAdministratorStays(t *testing.T) {
	a := newApp(t, true)
	admin := a.admin()
	id := a.one(`SELECT id FROM users WHERE role='administrator' AND active=1 AND name<>'System'`)
	v := a.one(`SELECT version FROM users WHERE id=?`, id)
	body := func(role string, active bool) map[string]any {
		return map[string]any{"version": v, "name": "Astrid Lund", "email": demoEmail("Astrid Lund"), "role": role, "active": active}
	}
	if r := a.do("PUT", fmt.Sprintf("/api/users/%d", id), body(roleTeacher, true), opts{cookie: admin}); r.status != 409 {
		t.Errorf("demoting the only administrator: %d %s", r.status, r.body)
	}
	if r := a.do("PUT", fmt.Sprintf("/api/users/%d", id), body(roleAdministrator, false), opts{cookie: admin}); r.status != 409 {
		t.Errorf("deactivating oneself: %d %s", r.status, r.body)
	}
	// with a second administrator the first may be demoted by the second
	second := a.createUser(admin, "second@campus.test", roleAdministrator, "another-long-pass-2")
	if second.status != 200 {
		t.Fatalf("second administrator: %d %s", second.status, second.body)
	}
	cookie := a.do("POST", "/api/session", map[string]string{"email": "second@campus.test", "password": "another-long-pass-2"}, opts{}).cookies[0].Value
	if r := a.do("PUT", fmt.Sprintf("/api/users/%d", id), body(roleRegistrar, true), opts{cookie: cookie}); r.status != 200 {
		t.Errorf("demoting with another administrator present: %d %s", r.status, r.body)
	}
}

func TestNewUserNeedsLongPassword(t *testing.T) {
	a := newApp(t, true)
	admin := a.admin()
	if r := a.createUser(admin, "short@campus.test", roleTeacher, "short-pass"); r.status != 422 {
		t.Errorf("an 11-character password: %d %s", r.status, r.body)
	}
	if r := a.createUser(admin, demoEmail("Marte Nygård"), roleTeacher, "a-long-password-1"); r.status != 422 {
		t.Errorf("a taken email: %d %s", r.status, r.body)
	}
	if r := a.createUser(admin, "ok@campus.test", roleTeacher, "exactly12chr"); r.status != 200 {
		t.Errorf("a 12-character password: %d %s", r.status, r.body)
	}
	if r := a.createUser(a.ingrid(), "teacher@campus.test", roleTeacher, "a-long-password-1"); r.status != 403 {
		t.Errorf("a teacher creating a user: %d", r.status)
	}
}

func TestAuditListFilters(t *testing.T) {
	a := newApp(t, true)
	admin := a.admin()
	a.createUser(admin, "audit@campus.test", roleTeacher, "a-long-password-1")
	all := a.get("/api/audit", admin)
	if all.status != 200 || len(all.items()) == 0 {
		t.Fatalf("audit list: %d %s", all.status, all.body)
	}
	by := a.get("/api/audit?entity=user&action=user.create", admin)
	items := by.items()
	if len(items) != 1 || items[0].(map[string]any)["summary"] == "" {
		t.Errorf("entity+action filter: %s", by.body)
	}
	if n := len(a.get("/api/audit?action=nothing.here", admin).items()); n != 0 {
		t.Errorf("unknown action found %d rows", n)
	}
	if r := a.get("/api/audit", a.ingrid()); r.status != 403 {
		t.Errorf("a teacher reads the audit: %d", r.status)
	}
}

func TestBandChangeMovesBoundaryMark(t *testing.T) {
	a := newApp(t, true)
	admin := a.admin()
	id := a.sectionByName("Mathematics 10-2")
	marks := func() map[string]string {
		out := map[string]string{}
		for _, s := range a.get(fmt.Sprintf("/api/sections/%d/gradebook", id), a.ingrid()).json()["students"].([]any) {
			m := s.(map[string]any)
			out[fmt.Sprint(m["studentId"])] = fmt.Sprint(m["mark"])
		}
		return out
	}
	before := marks()
	school := a.get("/api/school", admin).json()
	bands := school["bands"].([]any)
	var send []map[string]any
	top := ""
	for _, b := range bands {
		m := b.(map[string]any)
		send = append(send, map[string]any{"mark": m["mark"], "minBp": m["minBp"]})
	}
	for _, mark := range before {
		for i, b := range send {
			if b["mark"] == mark && b["minBp"].(float64) > 0 {
				send[i]["minBp"] = 10000 // next to nobody reaches it any more; the bands come highest first
				if i > 0 {
					send[i]["minBp"] = send[i-1]["minBp"].(float64) - 1
				}
				top = mark
			}
		}
		if top != "" {
			break
		}
	}
	if top == "" {
		t.Fatal("no student has a mark above the lowest band")
	}
	r := a.do("PUT", "/api/school", map[string]any{"version": school["version"], "registerLockDays": school["registerLockDays"], "absenceLimitBp": school["absenceLimitBp"],
		"absenceWarnBp": school["absenceWarnBp"], "absenceLimitFromYear": school["absenceLimitFromYear"], "portalShowsRunningAverage": school["portalShowsRunningAverage"], "bands": send}, opts{cookie: admin})
	if r.status != 200 {
		t.Fatalf("put school: %d %s", r.status, r.body)
	}
	after := marks()
	moved := 0
	for k, m := range before {
		if m == top && after[k] != top {
			moved++
		}
	}
	if moved == 0 {
		t.Errorf("no student left mark %s after its band moved up", top)
	}
	if r := a.do("PUT", "/api/school", map[string]any{"version": school["version"], "registerLockDays": 7, "absenceLimitBp": 1000, "absenceWarnBp": 700, "absenceLimitFromYear": 11}, opts{cookie: admin}); r.status != 409 {
		t.Errorf("a stale version: %d", r.status)
	}
}

func TestTermDatesOnlyWhilePlanned(t *testing.T) {
	a := newApp(t, true)
	admin := a.admin()
	planned := a.one(`SELECT id FROM terms ORDER BY starts_on DESC LIMIT 1`)
	open := a.one(`SELECT id FROM terms WHERE status IN ('open','grading') ORDER BY starts_on LIMIT 1`)
	a.store.db.Exec(`UPDATE terms SET status='planned' WHERE id=?`, planned)
	if planned == open {
		t.Fatal("the seed has one term only")
	}
	row := func(id int64) (string, string, int64) {
		t.Helper()
		var s, e string
		var v int64
		if err := a.store.db.QueryRow(`SELECT starts_on,ends_on,version FROM terms WHERE id=?`, id).Scan(&s, &e, &v); err != nil {
			t.Fatal(err)
		}
		return s, e, v
	}
	s, e, v := row(open)
	if r := a.do("PUT", fmt.Sprintf("/api/terms/%d/dates", open), map[string]any{"version": v, "startsOn": s, "endsOn": e}, opts{cookie: admin}); r.status != 409 {
		t.Errorf("dates of an open term: %d %s", r.status, r.body)
	}
	s, e, v = row(planned)
	if r := a.do("PUT", fmt.Sprintf("/api/terms/%d/dates", planned), map[string]any{"version": v, "startsOn": e, "endsOn": s}, opts{cookie: admin}); r.status != 422 {
		t.Errorf("an end before the start: %d %s", r.status, r.body)
	}
	if r := a.do("PUT", fmt.Sprintf("/api/terms/%d/dates", planned), map[string]any{"version": v, "startsOn": s, "endsOn": e}, opts{cookie: admin}); r.status != 200 {
		t.Errorf("the same dates of a planned term: %d %s", r.status, r.body)
	}
}

// The matrix shows every permission of the map, and every permission a route names is in the map.
func TestRolesMapMatchesRouteTable(t *testing.T) {
	a := newApp(t, true)
	got := map[string]bool{}
	for _, p := range a.get("/api/roles", a.admin()).json()["permissions"].([]any) {
		got[p.(map[string]any)["name"].(string)] = true
	}
	if len(got) != len(permissions) {
		t.Errorf("the matrix has %d permissions, the map %d", len(got), len(permissions))
	}
	var missing []string
	for _, r := range a.routes() {
		if r.permission == "" || strings.Contains(r.permission, "signed") || r.permission == "public" || r.permission == "session" {
			continue
		}
		if _, ok := permissions[r.permission]; !ok && !got[r.permission] {
			missing = append(missing, r.method+" "+r.pattern+" "+r.permission)
		}
	}
	sort.Strings(missing)
	if len(missing) > 0 {
		t.Errorf("routes with a permission that is not in the map: %v", missing)
	}
}

// The page says "newest first": the last thing done is on top, whatever order the rows were written in.
func TestAuditIsNewestFirst(t *testing.T) {
	a := newApp(t, true)
	c := a.admin()
	last := ""
	for i, it := range a.get("/api/audit?pageSize=100", c).items() {
		row := it.(map[string]any)
		at := row["at"].(string)
		if i > 0 && at > last {
			t.Fatalf("row %d is newer than the one above it", i)
		}
		last = at
	}
	if last == "" {
		t.Fatal("no rows")
	}
}
