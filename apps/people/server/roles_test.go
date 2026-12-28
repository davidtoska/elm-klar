package main

import (
	"database/sql"
	"path/filepath"
	"reflect"
	"sort"
	"testing"
	"time"
)

// b1Migrations are the three committed migrations, as the owner's database has them.
func b1Database(t *testing.T) *sql.DB {
	t.Helper()
	db, err := sql.Open("sqlite", filepath.Join(t.TempDir(), "b1.sqlite")+"?_pragma=foreign_keys(1)")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	db.SetMaxOpenConns(1)
	if _, err := db.Exec(`CREATE TABLE migrations(version INTEGER PRIMARY KEY, at TEXT NOT NULL)`); err != nil {
		t.Fatal(err)
	}
	for i, m := range migrations[:3] {
		if _, err := db.Exec(m.SQL); err != nil {
			t.Fatalf("migration %d: %v", i+1, err)
		}
		db.Exec(`INSERT INTO migrations(version, at) VALUES(?, 'then')`, i+1)
	}
	return db
}

func TestMigrateFromB1Database(t *testing.T) {
	db := b1Database(t)
	mustExec := func(q string, args ...any) {
		if _, err := db.Exec(q, args...); err != nil {
			t.Fatal(err)
		}
	}
	mustExec(`INSERT INTO departments(id,name) VALUES(1,'D')`)
	mustExec(`INSERT INTO employees(id,number,first_name,last_name,email,title,department_id,status,location,employment_type,hire_date,updated_at) VALUES(1,'E1','A','B','a@b.example','T',1,'active','Oslo','permanent','2020-01-01','x')`)
	mustExec(`INSERT INTO users(employee_id,email,role,password_hash) VALUES(1,'a@b.example','hr','pbkdf2$1$00$00')`)
	mustExec(`INSERT INTO sessions(token_hash,user_id,expires) VALUES('h',1,'2030-01-01T00:00:00Z')`)
	mustExec(`INSERT INTO preferences(user_id,locale,theme,density) VALUES(1,'nb','dark','compact')`)
	mustExec(`INSERT INTO audit(at,actor_id,actor_name,action,entity,entity_id,summary) VALUES('x',1,'A B','a','e',1,'s')`)
	if err := migrate(db); err != nil {
		t.Fatal(err)
	}
	var role string
	var active int
	if err := db.QueryRow(`SELECT role,active FROM users WHERE email='a@b.example'`).Scan(&role, &active); err != nil || role != "hr" || active != 1 {
		t.Fatalf("the user did not survive: %v %s %d", err, role, active)
	}
	if count(db, `SELECT COUNT(*) FROM klar_sessions WHERE token_hash='h' AND user_id=1`) != 1 {
		t.Fatal("the session did not survive")
	}
	var prefs string
	db.QueryRow(`SELECT json FROM klar_preferences WHERE user_id=1`).Scan(&prefs)
	if prefs != `{"locale":"nb","mode":"dark","density":"compact"}` {
		t.Fatalf("preferences: %s", prefs)
	}
	if count(db, `SELECT COUNT(*) FROM klar_audit WHERE user_name='A B'`) != 1 {
		t.Fatal("the audit row did not survive the rename")
	}
	if count(db, `SELECT MAX(version) FROM schema_migrations`) != len(migrations) {
		t.Fatal("migration 4 was not recorded")
	}
	// A role outside the old CHECK now fits.
	mustExec(`UPDATE users SET role='payroll'`)
}

func TestMigrateFreshAndAgain(t *testing.T) {
	path := filepath.Join(t.TempDir(), "p.sqlite")
	db, err := openDB(path)
	if err != nil {
		t.Fatal(err)
	}
	db.Close()
	db, err = openDB(path)
	if err != nil {
		t.Fatalf("a second open: %v", err)
	}
	defer db.Close()
	if n := count(db, `SELECT COUNT(*) FROM schema_migrations`); n != len(migrations) || len(migrations) != 19 {
		t.Fatalf("%d migrations recorded, %d known", n, len(migrations))
	}
}

func grantsInDB(t *testing.T, db *sql.DB) map[string][]string {
	t.Helper()
	rows, err := db.Query(`SELECT role, permission FROM role_permissions`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	out := map[string][]string{}
	for rows.Next() {
		var r, p string
		rows.Scan(&r, &p)
		out[r] = append(out[r], p)
	}
	for _, v := range out {
		sort.Strings(v)
	}
	return out
}

func TestDefaultGrantsMatchMigration(t *testing.T) {
	db, err := openDB(filepath.Join(t.TempDir(), "p.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	got := grantsInDB(t, db)
	if len(permissionTable) != 32 {
		t.Fatalf("%d permissions, want 32", len(permissionTable))
	}
	for role, perms := range defaultGrants {
		want := append([]string{}, perms...)
		sort.Strings(want)
		if !reflect.DeepEqual(got[role], want) {
			t.Fatalf("%s: migration has %v, Go has %v", role, got[role], want)
		}
	}
	if len(got) != len(defaultGrants) || len(got[roleAdmin]) != 32 {
		t.Fatalf("roles in the table: %d", len(got))
	}
	for _, perms := range defaultGrants {
		for _, p := range perms {
			if !knownPermission(p) {
				t.Fatalf("default grant of an unknown permission %s", p)
			}
		}
	}
}

func TestAdminRoleIsLocked(t *testing.T) {
	_, ts := newTestServer(t, 60)
	admin := signIn(t, ts.URL, "admin@people.example", "people-admin-1")
	got := admin.write("PUT", "/api/roles/grants", map[string]any{"changes": []map[string]any{{"role": "admin", "permission": "audit.view", "granted": false}}})
	if got.status != 422 || got.body["code"] != "roleLocked" {
		t.Fatalf("admin grants: %d %v", got.status, got.body)
	}
	got = admin.write("PUT", "/api/roles/grants", map[string]any{"changes": []map[string]any{{"role": "manager", "permission": "nope.nope", "granted": true}}})
	if got.status != 422 || fieldOf(got, "changes.0.permission") == "" {
		t.Fatalf("unknown permission: %d %v", got.status, got.body)
	}
	hr := signIn(t, ts.URL, "hr@people.example", "people-hr-1")
	if got := hr.write("PUT", "/api/roles/grants", map[string]any{"changes": []any{}}); got.status != 403 {
		t.Fatalf("hr changes grants: %d", got.status)
	}
}

func TestGrantChangeTakesEffect(t *testing.T) {
	s, ts := newTestServer(t, 60)
	admin := signIn(t, ts.URL, "admin@people.example", "people-admin-1")
	manager := signIn(t, ts.URL, "manager@people.example", "people-manager-1")
	if s.can("manager", "audit.view") || manager.get("/api/audit").status != 403 {
		t.Fatal("the manager sees the audit log by default")
	}
	change := map[string]any{"changes": []map[string]any{{"role": "manager", "permission": "audit.view", "granted": true}}}
	if got := admin.write("PUT", "/api/roles/grants", change); got.status != 200 {
		t.Fatalf("grant: %d %v", got.status, got.body)
	}
	if manager.get("/api/audit").status != 200 {
		t.Fatal("the grant did not reach the signed-in manager")
	}
	found := false
	for _, p := range manager.get("/api/session").body["permissions"].([]any) {
		found = found || p == "audit.view"
	}
	if !found {
		t.Fatal("the session does not list the new permission")
	}
	if got := admin.get("/api/roles"); got.status != 200 || got.body["grants"] == nil {
		t.Fatalf("roles: %d", got.status)
	}
	change["changes"].([]map[string]any)[0]["granted"] = false
	admin.write("PUT", "/api/roles/grants", change)
	if manager.get("/api/audit").status != 403 {
		t.Fatal("the revoke did not take effect")
	}
	back := map[string]any{"changes": []map[string]any{{"role": "manager", "permission": "directory.view", "granted": false}}}
	if got := admin.write("PUT", "/api/roles/grants", back); got.status != 422 {
		t.Fatalf("revoking directory.view: %d", got.status)
	}
}

func TestStartWithoutDemoHasGrants(t *testing.T) {
	s, err := newServer(filepath.Join(t.TempDir(), "p.sqlite"), t.TempDir(), func() time.Time { return testClock }, false, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer s.app.Close()
	if !s.can("hr", "audit.view") || !s.can("admin", "roles.manage") || s.can("employee", "audit.view") {
		t.Fatal("a database started without --demo has no working grants")
	}
	if got := len(s.permissionsOf("auditor")); got != len(defaultGrants["auditor"]) {
		t.Fatalf("auditor has %d permissions", got)
	}
}
