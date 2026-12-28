package main

import (
	"database/sql"
	"fmt"
	"path/filepath"
	"strings"
	"testing"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

var demoPasswords = map[string][2]string{
	roleGuest:  {"gus@fjordbank.test", "tracker-guest-1"},
	roleViewer: {"vera@northwind.test", "tracker-viewer-1"},
	roleMember: {"mia@northwind.test", "tracker-member-1"},
	roleLead:   {"ivar@northwind.test", "tracker-lead-1"},
	roleAdmin:  {"ada@northwind.test", "tracker-admin-1"},
}

func (a *app) as(role string) string {
	a.t.Helper()
	p := demoPasswords[role]
	return a.login(p[0], p[1])
}

func (a *app) lead() string { return a.as(roleLead) }
func (a *app) tora() string { return a.login("tora@northwind.test", "tracker-lead-2") }

func (a *app) server() *Server { return a.h.(*Server) }

func fillPath(pattern string) string {
	return strings.NewReplacer("{id}", "1", "{key}", "WEB-1", "{link}", "1").Replace(pattern)
}

// tables whose row counts a refused request must leave alone.
var watched = []string{"klar_audit", "issues", "comments", "sprints", "projects", "labels", "saved_views", "klar_idempotency", "project_members", "workflow_statuses", "activity"}

func (a *app) snapshot() map[string]int {
	out := map[string]int{}
	for _, table := range watched {
		out[table] = a.count(`SELECT count(*) FROM ` + table)
	}
	return out
}

func TestEveryWriteNeedsItsPermission(t *testing.T) {
	a := newApp(t, 100)
	checked := 0
	for _, rt := range a.server().app.Routes() {
		if rt.Permission == klar.Public || rt.Permission == klar.SignedIn {
			continue // sign-in, sign-out, health, demo users and the session routes do their own checks
		}
		if _, known := permissions[rt.Permission]; !known {
			t.Fatalf("%s %s names the unknown permission %s", rt.Method, rt.Pattern, rt.Permission)
		}
		denied := ""
		for _, role := range roles {
			if !roleHolds(role, rt.Permission) {
				denied = role
				break
			}
		}
		if denied == "" {
			continue // every role holds it
		}
		token := a.as(denied)
		before := a.snapshot()
		var r reply
		if rt.Kind == "read" {
			r = a.get(token, fillPath(rt.Pattern))
		} else {
			r = a.send(token, rt.Method, fillPath(rt.Pattern), map[string]any{})
		}
		if r.Status != 403 {
			t.Errorf("%s %s as %s: status %d, want 403", rt.Method, rt.Pattern, denied, r.Status)
		}
		if r.Status == 403 && r.obj(t)["code"] != "forbidden" {
			t.Errorf("%s %s: code %v", rt.Method, rt.Pattern, r.obj(t)["code"])
		}
		after := a.snapshot()
		for table, n := range before {
			if after[table] != n {
				t.Errorf("%s %s as %s changed %s: %d to %d", rt.Method, rt.Pattern, denied, table, n, after[table])
			}
		}
		checked++
	}
	// PUT and PATCH of an issue take issue.edit or issue.editOwn: the route lets any signed-in
	// person in and the handler asks (requireAny), so a viewer is refused there.
	for _, method := range []string{"PUT", "PATCH"} {
		token := a.as(roleViewer)
		before := a.snapshot()
		r := a.send(token, method, "/api/issues/1", map[string]any{})
		if r.Status != 403 || r.obj(t)["code"] != "forbidden" {
			t.Errorf("%s /api/issues/1 as viewer: status %d, want 403 forbidden", method, r.Status)
		}
		for table, n := range before {
			if got := a.count(`SELECT count(*) FROM ` + table); got != n {
				t.Errorf("%s /api/issues/1 as viewer changed %s", method, table)
			}
		}
		checked++
	}
	// Routes every role holds (reads of issues, projects, sprints) cannot be refused, so
	// they are not counted; 22 routes name a permission some role lacks.
	if checked < 20 {
		t.Fatalf("only %d routes were checked", checked)
	}
}

func TestPermissionTable(t *testing.T) {
	if len(permissions) != 24 {
		t.Fatalf("%d permissions, want 24", len(permissions))
	}
	for p, holders := range permissions {
		for _, role := range holders {
			found := false
			for _, r := range roles {
				found = found || r == role
			}
			if !found {
				t.Fatalf("%s names the unknown role %s", p, role)
			}
		}
	}
	a := newApp(t, 50)
	s := a.get(a.as(roleGuest), "/api/session").obj(t)
	got := map[string]bool{}
	for _, p := range s["permissions"].([]any) {
		got[p.(string)] = true
	}
	if !got["issue.editOwn"] || got["issue.edit"] || !got["issue.create"] || got["report.read"] {
		t.Fatalf("guest permissions: %v", s["permissions"])
	}
	lead := a.get(a.lead(), "/api/session").obj(t)
	if ids := lead["leadOf"].([]any); len(ids) < 2 {
		t.Fatalf("Ivar leads WEB and API, leadOf is %v", ids)
	}
}

func TestEditOwnIsLimitedToTheReportersText(t *testing.T) {
	a := newApp(t, 50)
	guest := a.as(roleGuest)
	made := a.send(guest, "POST", "/api/issues", map[string]any{"projectId": a.projectID("SUP"), "title": "From a guest"}) // a guest writes only where they are a member
	expect(t, made, 201)
	m := made.obj(t)
	path := fmt.Sprintf("/api/issues/%d", int64(m["id"].(float64)))
	version := m["version"]
	expect(t, a.send(guest, "PUT", path, map[string]any{"version": version, "priority": "urgent"}), 403)
	expect(t, a.send(guest, "PUT", path, map[string]any{"version": version, "title": "Edited by the reporter"}), 200)
	// An issue someone else reported is not the guest's to edit.
	expect(t, a.send(guest, "PUT", "/api/issues/1", map[string]any{"version": 1, "title": "Not mine"}), 403)
}

func TestLeadManagesOnlyOwnProjects(t *testing.T) {
	a := newApp(t, 50)
	ivar, tora, admin := a.lead(), a.tora(), a.admin()
	sprint := func(project int) map[string]any {
		return map[string]any{"projectId": project, "name": "Lead sprint", "startDate": "2027-03-01", "endDate": "2027-03-14"}
	}
	// WEB (1) and API (2) are Ivar's, LAB (4) is Tora's.
	expect(t, a.send(ivar, "POST", "/api/sprints", sprint(1)), 201)
	expect(t, a.send(ivar, "POST", "/api/sprints", sprint(4)), 403)
	expect(t, a.send(tora, "POST", "/api/sprints", sprint(4)), 201)
	expect(t, a.send(tora, "POST", "/api/sprints", sprint(1)), 403)
	expect(t, a.send(ivar, "PUT", "/api/projects/1", map[string]any{"description": "Led by Ivar"}), 200)
	expect(t, a.send(ivar, "PUT", "/api/projects/4", map[string]any{"description": "Not Ivar's"}), 403)
	expect(t, a.send(ivar, "PUT", "/api/projects/4/workflow", map[string]any{"statuses": []any{}}), 403)
	expect(t, a.send(ivar, "PUT", "/api/projects/4/members", map[string]any{"userIds": []int64{1}}), 403)
	expect(t, a.send(ivar, "POST", "/api/projects/4/labels", map[string]any{"name": "x", "color": "#112233"}), 403)
	expect(t, a.send(admin, "PUT", "/api/projects/4", map[string]any{"description": "Admin may"}), 200)
	// Only an admin creates projects; a lead shares views and deletes issues.
	expect(t, a.send(ivar, "POST", "/api/projects", map[string]any{}), 403)
	expect(t, a.send(ivar, "DELETE", "/api/issues/1", nil), 204)
	if a.count(`SELECT count(*) FROM klar_audit WHERE user_name='Ivar Berg'`) == 0 {
		t.Fatal("the audit row carries the name of the actor")
	}
}

func TestHealth(t *testing.T) {
	a := newApp(t, 20)
	r := a.get("", "/api/health")
	expect(t, r, 200)
	body := r.obj(t)
	if body["status"] != "ok" || body["app"] != "tracker" || body["schema"] != float64(len(migrations)) {
		t.Fatalf("health: %s", r.Raw)
	}
}

func TestUnknownApiPathIsJson404(t *testing.T) {
	a := newApp(t, 20)
	for _, path := range []string{"/api/nope", "/api/issues/1/nothing", "/api/"} {
		r := a.get(a.admin(), path)
		expect(t, r, 404)
		if !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json") || r.obj(t)["code"] != "notFound" {
			t.Fatalf("%s: %s", path, r.Raw)
		}
	}
	expect(t, a.send(a.admin(), "POST", "/api/nope", map[string]any{}), 404)
}

func TestUnknownSortIs422(t *testing.T) {
	a := newApp(t, 100)
	token := a.member()
	for query, field := range map[string]string{
		"sort=nope":          "sort",
		"dir=sideways":       "dir",
		"bogus=1":            "bogus",
		"type=story,nope":    "type",
		"priority=critical":  "priority",
		"page=0":             "page",
		"pageSize=201":       "pageSize",
		"pageSize=abc":       "pageSize",
		"from=yesterday":     "from",
		"offset=10&limit=5":  "offset",
		"category=maybe":     "category",
		"open=1":             "open",
		"status=todo":        "status",
		"assignee=zed":       "assignee",
		"sprintNot=soon":     "sprintNot",
		"dueFrom=tomorrow":   "dueFrom",
		"blocked=maybe":      "blocked",
		"sort=key&dir=asc&x": "x",
	} {
		r := a.get(token, "/api/issues?"+query)
		expect(t, r, 422)
		fields, _ := r.obj(t)["fields"].(map[string]any)
		if _, ok := fields[field]; !ok {
			t.Errorf("%s: fields %v lack %s", query, fields, field)
		}
	}
	expect(t, a.get(token, "/api/sprints?state=weird"), 422)
	expect(t, a.get(a.admin(), "/api/audit?sort=nope"), 422)
	// What the committed client sends keeps working.
	expect(t, a.get(token, "/api/issues?sort=updated&dir=desc&page=1&pageSize=50&category=open&q=fix"), 200)
	expect(t, a.get(token, "/api/sprints?state=planned,active&pageSize=100&project=1"), 200)
	expect(t, a.get(a.admin(), "/api/audit?sort=at&dir=desc&entity=issue&page=1&pageSize=25"), 200)
}

func TestListInjection(t *testing.T) {
	a := newApp(t, 100)
	token := a.member()
	users := a.count(`SELECT count(*) FROM users`)
	expect(t, a.get(token, "/api/issues?sort=id;DROP%20TABLE%20users"), 422)
	expect(t, a.get(token, "/api/issues?type=a'%20OR%20'1'='1"), 422)
	expect(t, a.get(token, "/api/issues?assignee=1%20OR%201=1"), 422)
	for _, query := range []string{"q=%25'%20OR%201=1%20--", "project=WEB&status=a'%20OR%20'1'='1", "label=x'%20OR%20'1'='1"} {
		r := a.get(token, "/api/issues?"+query)
		expect(t, r, 200)
		if total := r.obj(t)["total"]; total != float64(0) {
			t.Errorf("%s matched %v rows", query, total)
		}
	}
	// A bare % in a search is a character, not a wildcard.
	r := a.get(token, "/api/issues?q=%25")
	expect(t, r, 200)
	if total := r.obj(t)["total"]; total != float64(0) {
		t.Errorf("q=%% matched %v rows", total)
	}
	if a.count(`SELECT count(*) FROM users`) != users {
		t.Fatal("the users table changed")
	}
}

func TestMigration5KeepsOldUsers(t *testing.T) {
	path := filepath.Join(t.TempDir(), "old.sqlite")
	db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(path)+"?_pragma=foreign_keys(1)")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = db.Exec(`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)`); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 4; i++ {
		if _, err = db.Exec(migrations[i].SQL); err != nil {
			t.Fatalf("migration %d: %v", i+1, err)
		}
		if _, err = db.Exec(`INSERT INTO schema_migrations VALUES(?,?)`, i+1, stamp(realNow())); err != nil {
			t.Fatal(err)
		}
	}
	for _, q := range []string{
		`INSERT INTO workspaces VALUES(1,'Old Co')`,
		`INSERT INTO users(workspace,email,name,role,salt,password_hash) VALUES(1,'a@x.test','Alma','admin','s','1000$aa')`,
		`INSERT INTO users(workspace,email,name,role) VALUES(1,'b@x.test','Bror','member')`,
		`INSERT INTO users(workspace,email,name,role,active) VALUES(1,'c@x.test','Cato','viewer',0)`,
		`INSERT INTO preferences(user,locale,theme,density) VALUES(1,'nb','dark','compact')`,
		`INSERT INTO sessions VALUES('h',1,'2026-01-01T00:00:00Z','2099-01-01T00:00:00Z')`,
		`INSERT INTO audit(at,user,method,path,action,entity,summary) VALUES('2026-01-01T00:00:00Z',1,'POST','/x','create','issue','Old row')`,
	} {
		if _, err = db.Exec(q); err != nil {
			t.Fatalf("%s: %v", q, err)
		}
	}
	db.Close()

	srv, err := newServer(path, "", false)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.app.Close()
	store := srv.store
	if store.schemaVersion() != len(migrations) {
		t.Fatalf("schema %d", store.schemaVersion())
	}
	roleOf := map[string]string{}
	rows, err := store.db.Query(`SELECT name,role,active,version,title,color FROM users`)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var name, role, title, color string
		var active, version int
		if err = rows.Scan(&name, &role, &active, &version, &title, &color); err != nil {
			t.Fatal(err)
		}
		roleOf[name] = role
		if version != 1 {
			t.Errorf("%s has version %d", name, version)
		}
	}
	rows.Close()
	if roleOf["Alma"] != "admin" || roleOf["Bror"] != "member" || roleOf["Cato"] != "viewer" {
		t.Fatalf("roles after migration: %v", roleOf)
	}
	var stored, userName string
	if err = store.db.QueryRow(`SELECT json FROM klar_preferences WHERE user_id=1`).Scan(&stored); err != nil || !strings.Contains(stored, `"mode":"dark"`) || !strings.Contains(stored, `"locale":"nb"`) {
		t.Fatalf("preferences json %q (%v)", stored, err)
	}
	if err = store.db.QueryRow(`SELECT user_name FROM klar_audit WHERE summary='Old row'`).Scan(&userName); err != nil || userName != "Alma" {
		t.Fatalf("audit_log user_name %q (%v)", userName, err)
	}
	var sessions int
	_ = store.db.QueryRow(`SELECT count(*) FROM klar_sessions`).Scan(&sessions)
	if sessions != 1 {
		t.Fatal("the session was lost")
	}
	// The check on the new column holds: the five roles, nothing else.
	if _, err = store.db.Exec(`UPDATE users SET role='boss' WHERE id=1`); err == nil {
		t.Fatal("an unknown role was accepted")
	}
	if _, err = store.db.Exec(`UPDATE users SET role='lead' WHERE id=2`); err != nil {
		t.Fatal(err)
	}
	srv.app.Close()
	again, err := newServer(path, "", false) // opening it again changes nothing
	if err != nil {
		t.Fatal(err)
	}
	defer again.app.Close()
	if again.store.schemaVersion() != len(migrations) {
		t.Fatal("second open changed the schema")
	}
}
