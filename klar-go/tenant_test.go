package klar

import (
	"database/sql"
	"net/http"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

// The tenant application: staff see every tenant (and act in the one they picked when the
// route names none); a member sees only their own, with the permissions of their role.

type person struct {
	ID       int64
	Name     string
	Kind     string // staff or member
	TenantID int64  // a member's tenant; the tenant a staff user picked, 0 for none
	Role     string
	perms    map[string]bool
}

func (p *person) Can(permission string) bool { return p.perms[permission] }
func (p *person) AuditName() string          { return p.Name }

var tenantMigrations = []Migration{
	{Version: 1, Name: "people", SQL: `CREATE TABLE people(id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, name TEXT NOT NULL, kind TEXT NOT NULL, tenant_id INTEGER NOT NULL DEFAULT 0, role TEXT NOT NULL, password_hash TEXT NOT NULL);
CREATE TABLE tenants(id INTEGER PRIMARY KEY, name TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'active');
CREATE TABLE things(id INTEGER PRIMARY KEY, tenant_id INTEGER NOT NULL, name TEXT NOT NULL);`},
}

var rolePerms = map[string][]string{
	"staff":  {"tenant.list", "thing.read", "thing.write"},
	"owner":  {"thing.read", "thing.write"},
	"reader": {"thing.read"},
}

func newTenantHarness(t *testing.T) *harness {
	t.Helper()
	PasswordRounds = 10
	h := &harness{t: t, now: time.Date(2026, 12, 15, 9, 0, 0, 0, time.UTC)}
	app, err := Open(Config[*person]{
		Name:       "orders",
		Database:   filepath.Join(t.TempDir(), "t.sqlite"),
		Migrations: tenantMigrations,
		Now:        func() time.Time { return h.now },
		LoadUser: func(db DB, id int64) (*person, error) {
			p := &person{}
			err := db.QueryRow(`SELECT id,name,kind,tenant_id,role FROM people WHERE id=?`, id).Scan(&p.ID, &p.Name, &p.Kind, &p.TenantID, &p.Role)
			if err == nil && p.Kind == "staff" {
				p.perms = map[string]bool{"tenant.list": true} // platform permissions only
			}
			return p, err
		},
		Credentials: func(db DB, email string) (int64, string, error) {
			var id int64
			var hash string
			return id, hash, db.QueryRow(`SELECT id,password_hash FROM people WHERE email=?`, email).Scan(&id, &hash)
		},
		Session: func(c *Ctx[*person]) (any, error) {
			return map[string]any{"name": c.User.Name, "tenant": c.Tenant()}, nil
		},
		Tenant: func(c *Ctx[*person], tenant int64) (int64, *person, error) {
			u := c.User
			if tenant == 0 {
				tenant = u.TenantID // the session's tenant: a member's own, the one staff picked
				if tenant == 0 {
					return 0, u, nil
				}
			} else if u.Kind == "member" && u.TenantID != tenant {
				return 0, nil, sql.ErrNoRows
			}
			var status string
			if err := c.DB.QueryRow(`SELECT status FROM tenants WHERE id=?`, tenant).Scan(&status); err != nil {
				return 0, nil, err
			}
			if status == "closed" {
				return 0, nil, c.Fail(409, "tenantClosed", "This organisation is closed.", "Organisasjonen er stengt.")
			}
			if c.R.URL.Query().Get("wrong") != "" {
				return tenant + 1, u, nil
			}
			in := *u
			in.perms = map[string]bool{}
			for _, p := range rolePerms[u.Role] {
				in.perms[p] = true
			}
			return tenant, &in, nil
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { app.Close() })
	h.other = app
	db := app.DB()
	must := func(_ sql.Result, err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	must(db.Exec(`INSERT INTO tenants(id,name,status) VALUES(1,'Nordlys','active'),(2,'Vestkyst','active'),(3,'Gone','closed')`))
	for _, p := range [][]any{
		{"ingrid@example.com", "Ingrid", "staff", 0, "staff"},
		{"kari@example.com", "Kari", "member", 1, "owner"},
		{"emma@example.com", "Emma", "member", 1, "reader"},
		{"vera@example.com", "Vera", "member", 2, "owner"},
	} {
		must(db.Exec(`INSERT INTO people(email,name,kind,tenant_id,role,password_hash) VALUES(?,?,?,?,?,?)`, p[0], p[1], p[2], p[3], p[4], HashPassword("secret")))
	}
	must(db.Exec(`INSERT INTO things(tenant_id,name) VALUES(1,'a'),(1,'b'),(2,'c'),(3,'d')`))

	list := func(c *Ctx[*person]) (any, error) {
		l := List{Columns: "id,name", From: "things t", Tenant: "t.tenant_id", Sorts: map[string]string{"name": "t.name"}, Sort: "name", Key: "t.id"}
		return c.Page(&l, func(rows *sql.Rows) (any, error) {
			var id int64
			var name string
			err := rows.Scan(&id, &name)
			return name, err
		})
	}
	create := func(c *Ctx[*person]) (any, error) {
		var in struct {
			Name string `json:"name"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		res, err := c.DB.Exec(`INSERT INTO things(tenant_id,name) VALUES(?,?)`, c.Tenant(), in.Name)
		if err != nil {
			return nil, err
		}
		id, _ := res.LastInsertId()
		c.Status = http.StatusCreated
		return map[string]int64{"id": id, "tenant": c.Tenant()}, c.Audit("thing.create", "thing", id, "Thing created", nil)
	}
	app.Route("GET /api/things", "thing.read", list)
	app.Route("GET /api/all-things", "tenant.list", list) // the platform route of the same handler
	app.Route("GET /api/tenants/{tenant}/things", "thing.read", list)
	app.Route("POST /api/things", "thing.write", create)
	app.Route("POST /api/tenants/{tenant}/things", "thing.write", create)
	app.Route("GET /api/tenants/{tenant}/or-things", "thing.read", func(c *Ctx[*person]) (any, error) {
		l := List{Columns: "id,name", From: "things t", Tenant: "t.tenant_id", Key: "t.id"}
		l.Where("t.name = 'c' OR t.name = 'a'")
		return c.Page(&l, func(rows *sql.Rows) (any, error) {
			var id int64
			var name string
			err := rows.Scan(&id, &name)
			return name, err
		})
	})
	app.Query("POST /api/public-things", Public, list)
	app.Route("GET /api/tenants", "tenant.list", func(c *Ctx[*person]) (any, error) { return c.Tenant(), nil })
	app.Route("GET /api/tenants/{tenant}/check", SignedIn, func(c *Ctx[*person]) (any, error) {
		return map[string]bool{"write": c.Require("thing.write") == nil}, nil
	})
	return h
}

func items(t *testing.T, a answer) []any {
	t.Helper()
	if a.status != 200 {
		t.Fatalf("got %d %s", a.status, a.body)
	}
	return a.json["items"].([]any)
}

func TestTenantScope(t *testing.T) {
	h := newTenantHarness(t)

	h.signIn("kari@example.com")
	if got := items(t, h.call("GET", "/api/tenants/1/things", "")); len(got) != 2 {
		t.Fatalf("Kari's tenant: %v", got)
	}
	// The session's tenant, for a route that names none.
	if got := items(t, h.call("GET", "/api/things", "")); len(got) != 2 {
		t.Fatalf("Kari without {tenant}: %v", got)
	}
	if a := h.call("GET", "/api/session", ""); a.json["tenant"] != float64(1) {
		t.Fatalf("session tenant: %s", a.body)
	}
	// Another tenant, one that does not exist and one that is no id are all 404.
	for _, path := range []string{"/api/tenants/2/things", "/api/tenants/99/things", "/api/tenants/x/things", "/api/tenants/0/things"} {
		h.call("GET", path, "").expect(t, 404, "notFound")
	}
	// A platform permission is not the member's.
	h.call("GET", "/api/tenants", "").expect(t, 403, "forbidden")
	// The Problem of Config.Tenant is answered as it is; a tenant id it changes is a 500.
	h.call("GET", "/api/tenants/1/things?wrong=1", "").expect(t, 500, "internal")

	h.signIn("emma@example.com")
	h.call("GET", "/api/tenants/1/things", "").expect(t, 200, "")
	h.call("POST", "/api/tenants/1/things", `{"name":"x"}`, "Idempotency-Key", "e1").expect(t, 403, "forbidden")
	if a := h.call("GET", "/api/tenants/1/check", ""); a.json["write"] != false {
		t.Fatalf("Require in the tenant: %s", a.body)
	}

	// Staff: every tenant outside one, the tenant's rows inside one, the tenant's
	// permissions there and the platform's outside.
	h.signIn("ingrid@example.com")
	if got := items(t, h.call("GET", "/api/all-things", "")); len(got) != 4 {
		t.Fatalf("staff over all tenants: %v", got)
	}
	if got := items(t, h.call("GET", "/api/tenants/2/things", "")); len(got) != 1 || got[0] != "c" {
		t.Fatalf("staff in tenant 2: %v", got)
	}
	h.call("GET", "/api/tenants", "").expect(t, 200, "")
	if a := h.call("GET", "/api/tenants/2/check", ""); a.json["write"] != true {
		t.Fatalf("staff Require in a tenant: %s", a.body)
	}
	h.call("GET", "/api/tenants/3/things", "").expect(t, 409, "tenantClosed")
}

func TestTenantAuditAndIdempotency(t *testing.T) {
	h := newTenantHarness(t)
	h.signIn("kari@example.com")
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='auth.login' AND tenant_id=1`); n != 1 {
		t.Fatalf("sign-in row with the member's tenant: %d", n)
	}
	h.call("POST", "/api/tenants/1/things", `{"name":"x"}`, "Idempotency-Key", "k1").expect(t, 201, "")
	h.call("POST", "/api/things", `{"name":"y"}`, "Idempotency-Key", "k2").expect(t, 201, "")
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='thing.create' AND tenant_id=1`); n != 2 {
		t.Fatalf("audit rows with the tenant: %d", n)
	}
	// A refused tenant makes no change, no row.
	h.call("POST", "/api/tenants/2/things", `{"name":"z"}`, "Idempotency-Key", "k3").expect(t, 404, "notFound")
	if n := h.count(`SELECT count(*) FROM things WHERE name='z'`); n != 0 {
		t.Fatal("a change in another tenant was made")
	}

	h.signIn("ingrid@example.com")
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='auth.login' AND user_id=1 AND tenant_id IS NULL`); n != 1 {
		t.Fatalf("staff sign-in row outside a tenant: %d", n)
	}
	// Keys are the user's own: Kari's k1 is new for Ingrid.
	h.call("POST", "/api/tenants/2/things", `{"name":"x"}`, "Idempotency-Key", "k1").expect(t, 201, "")
	// A tenant picked in the session: the same key, path and body in another tenant is a
	// different request, refused rather than replayed.
	h.other.DB().Exec(`UPDATE people SET tenant_id=1 WHERE id=1`)
	first := h.call("POST", "/api/things", `{"name":"s"}`, "Idempotency-Key", "s1")
	first.expect(t, 201, "")
	h.call("POST", "/api/things", `{"name":"s"}`, "Idempotency-Key", "s1").expect(t, 201, "") // replay
	h.other.DB().Exec(`UPDATE people SET tenant_id=2 WHERE id=1`)
	h.call("POST", "/api/things", `{"name":"s"}`, "Idempotency-Key", "s1").expect(t, 422, "idempotencyKeyReused")
	if n := h.count(`SELECT count(*) FROM things WHERE name='s'`); n != 1 {
		t.Fatalf("things named s: %d", n)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='thing.create' AND tenant_id=2 AND user_id=1`); n != 1 {
		t.Fatalf("staff audit rows in tenant 2: %d", n)
	}
}

func TestTenantColumnAddedToAnOldDatabase(t *testing.T) {
	path := filepath.Join(t.TempDir(), "old.sqlite")
	db, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = db.Exec(`CREATE TABLE klar_audit(
  id INTEGER PRIMARY KEY, at TEXT NOT NULL, user_id INTEGER, user_name TEXT NOT NULL DEFAULT '',
  action TEXT NOT NULL, entity TEXT NOT NULL DEFAULT '', entity_id INTEGER NOT NULL DEFAULT 0,
  summary TEXT NOT NULL DEFAULT '', detail TEXT NOT NULL DEFAULT '{}', idempotency_key TEXT NOT NULL DEFAULT '');
INSERT INTO klar_audit(at,action) VALUES('2026-01-01T00:00:00Z','old.row');`); err != nil {
		t.Fatal(err)
	}
	db.Close()
	for i := 0; i < 2; i++ { // the second Open finds the column and leaves it
		app, err := Open(Config[*user]{
			Name: "m", Database: path,
			LoadUser:    func(DB, int64) (*user, error) { return nil, sql.ErrNoRows },
			Credentials: func(DB, string) (int64, string, error) { return 0, "", sql.ErrNoRows },
			Session:     func(*Ctx[*user]) (any, error) { return nil, nil },
		})
		if err != nil {
			t.Fatal("open " + strconv.Itoa(i) + ": " + err.Error())
		}
		var n int
		if err = app.DB().QueryRow(`SELECT count(*) FROM klar_audit WHERE tenant_id IS NULL AND action='old.row'`).Scan(&n); err != nil || n != 1 {
			t.Fatal(n, err)
		}
		app.Close()
	}
}

func TestTenantListIsClosed(t *testing.T) {
	h := newTenantHarness(t)
	h.signIn("kari@example.com")
	// An OR in a condition stays inside its parentheses: tenant 2's c does not leak.
	if got := items(t, h.call("GET", "/api/tenants/1/or-things", "")); len(got) != 1 || got[0] != "a" {
		t.Fatalf("OR condition: %v", got)
	}
	// Only the plain decimal form names a tenant.
	for _, path := range []string{"/api/tenants/01/things", "/api/tenants/+1/things"} {
		h.call("GET", path, "").expect(t, 404, "notFound")
	}
	// A request Config.Tenant did not answer (a Public route) never lists every tenant.
	h.cookie = nil
	h.call("POST", "/api/public-things", "{}").expect(t, 500, "internal")
	func() {
		defer func() {
			if recover() == nil {
				t.Fatal("a Public route with {tenant} was added")
			}
		}()
		h.other.(*App[*person]).Route("GET /api/tenants/{tenant}/open", Public, func(*Ctx[*person]) (any, error) { return nil, nil })
	}()
	// An application without Config.Tenant cannot use List.Tenant.
	plain := newHarness(t)
	plain.app.Route("GET /api/scoped", "order.read", func(c *Ctx[*user]) (any, error) {
		return c.Page(&List{Columns: "id,number,customer,status", From: "orders", Tenant: "tenant_id"}, scanOrder)
	})
	plain.signIn("ada@example.com")
	plain.call("GET", "/api/scoped", "").expect(t, 500, "internal")
}

func TestTenantGoneSessionAndSignIn(t *testing.T) {
	h := newTenantHarness(t)
	h.signIn("kari@example.com")
	// Her tenant closes: tenant routes are refused, the session routes go on in no tenant.
	h.other.DB().Exec(`UPDATE tenants SET status='closed' WHERE id=1`)
	h.call("GET", "/api/things", "").expect(t, 409, "tenantClosed")
	if a := h.call("GET", "/api/session", ""); a.status != 200 || a.json["tenant"] != float64(0) {
		t.Fatalf("session of a closed tenant: %d %s", a.status, a.body)
	}
	// Her tenant is deleted: she can still sign out.
	h.other.DB().Exec(`UPDATE people SET tenant_id=99 WHERE name='Kari'`)
	h.call("GET", "/api/session", "").expect(t, 200, "")
	h.call("DELETE", "/api/session", "", "Idempotency-Key", "out").expect(t, 204, "")
	if h.cookie != nil {
		t.Fatal("still signed in")
	}
	// With the right password but a tenant Config.Tenant refuses, the sign-in is refused
	// like a wrong password, and leaves no session.
	before := h.count(`SELECT count(*) FROM klar_audit WHERE action='auth.failed'`)
	h.call("POST", "/api/session", `{"email":"kari@example.com","password":"secret"}`).expect(t, 401, "badCredentials")
	if h.count(`SELECT count(*) FROM klar_audit WHERE action='auth.failed'`) != before+1 {
		t.Fatal("no auth.failed row")
	}
	if n := h.count(`SELECT count(*) FROM klar_sessions WHERE user_id=2`); n != 0 || h.cookie != nil {
		t.Fatalf("sessions left: %d", n)
	}
}

func TestTenantIndexIsNotPartial(t *testing.T) {
	path := filepath.Join(t.TempDir(), "partial.sqlite")
	db, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = db.Exec(ownTables + `
CREATE INDEX klar_audit_tenant ON klar_audit(tenant_id, at, id) WHERE tenant_id IS NOT NULL;`); err != nil {
		t.Fatal(err)
	}
	db.Close()
	app, err := Open(Config[*user]{
		Name: "m", Database: path,
		LoadUser:    func(DB, int64) (*user, error) { return nil, sql.ErrNoRows },
		Credentials: func(DB, string) (int64, string, error) { return 0, "", sql.ErrNoRows },
		Session:     func(*Ctx[*user]) (any, error) { return nil, nil },
	})
	if err != nil {
		t.Fatal(err)
	}
	defer app.Close()
	var old int
	if err = app.DB().QueryRow(`SELECT count(*) FROM sqlite_master WHERE name='klar_audit_tenant'`).Scan(&old); err != nil || old != 0 {
		t.Fatal("the partial index is still there", old, err)
	}
	var ddl string
	if err = app.DB().QueryRow(`SELECT sql FROM sqlite_master WHERE name='klar_audit_tenant_at'`).Scan(&ddl); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(strings.ToUpper(ddl), "WHERE") {
		t.Fatal("the tenant index is partial: " + ddl)
	}
}
