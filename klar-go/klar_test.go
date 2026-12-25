package klar

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"testing/fstest"
	"time"
)

// The test application: users with a role, and orders.

type user struct {
	ID   int64
	Name string
	Role string
}

func (u *user) Can(permission string) bool {
	return u.Role == "admin" || (u.Role == "clerk" && permission != "order.delete")
}
func (u *user) AuditName() string { return u.Name }

var testMigrations = []Migration{
	{Version: 1, Name: "users", SQL: `CREATE TABLE users(id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, name TEXT NOT NULL, role TEXT NOT NULL, password_hash TEXT NOT NULL, active INTEGER NOT NULL DEFAULT 1);`},
	{Version: 2, Name: "orders", SQL: `CREATE TABLE orders(id INTEGER PRIMARY KEY, number TEXT NOT NULL, customer TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'open');`},
}

type order struct {
	ID       int64  `json:"id"`
	Number   string `json:"number"`
	Customer string `json:"customer"`
	Status   string `json:"status"`
}

func scanOrder(rows *sql.Rows) (any, error) {
	var o order
	err := rows.Scan(&o.ID, &o.Number, &o.Customer, &o.Status)
	return o, err
}

type harness struct {
	t      *testing.T
	app    *App[*user]
	now    time.Time
	cookie *http.Cookie
	addr   string // the RemoteAddr of each request; "" is httptest's 192.0.2.1:1234
	// other is an application with another user type (the tenant tests); nil means app.
	other interface {
		http.Handler
		DB() *sql.DB
	}
}

func newHarness(t *testing.T) *harness {
	t.Helper()
	PasswordRounds = 10
	h := &harness{t: t, now: time.Date(2026, 12, 15, 9, 0, 0, 0, time.UTC)}
	app, err := Open(Config[*user]{
		Name:       "orders",
		Database:   filepath.Join(t.TempDir(), "orders.sqlite"),
		Migrations: testMigrations,
		Files: fstest.MapFS{
			"index.html": {Data: []byte("<!doctype html>client")},
			"app.js":     {Data: []byte("console.log(1)")},
		},
		Now: func() time.Time { return h.now },
		LoadUser: func(db DB, id int64) (*user, error) {
			u := &user{}
			return u, db.QueryRow(`SELECT id,name,role FROM users WHERE id=? AND active=1`, id).Scan(&u.ID, &u.Name, &u.Role)
		},
		Credentials: func(db DB, email string) (int64, string, error) {
			var id int64
			var hash string
			return id, hash, db.QueryRow(`SELECT id,password_hash FROM users WHERE email=? AND active=1`, email).Scan(&id, &hash)
		},
		Session: func(c *Ctx[*user]) (any, error) {
			return map[string]any{"name": c.User.Name, "role": c.User.Role}, nil
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { app.Close() })
	h.app = app
	for _, u := range [][]string{{"ada@example.com", "Ada", "admin"}, {"carl@example.com", "Carl", "clerk"}, {"vera@example.com", "Vera", "viewer"}} {
		if _, err = app.DB().Exec(`INSERT INTO users(email,name,role,password_hash) VALUES(?,?,?,?)`, u[0], u[1], u[2], HashPassword("secret")); err != nil {
			t.Fatal(err)
		}
	}
	for i, c := range []string{"Nordlys AS", "Fjord & Co", "100%_Frukt", "Berg Bygg", "Alfa Omega"} {
		if _, err = app.DB().Exec(`INSERT INTO orders(number,customer) VALUES(?,?)`, "O-"+string(rune('1'+i)), c); err != nil {
			t.Fatal(err)
		}
	}
	app.Route("GET /api/orders", "order.read", func(c *Ctx[*user]) (any, error) {
		l := List{Columns: "id,number,customer,status", From: "orders", Sorts: map[string]string{"number": "number", "customer": "customer"}, Sort: "number", Key: "id"}
		l.Search(c.Param("q"), "number", "customer")
		status, err := c.Values("status", "open", "closed")
		if err != nil {
			return nil, err
		}
		In(&l, "status", status)
		return c.Page(&l, scanOrder)
	})
	app.Route("POST /api/orders", "order.write", func(c *Ctx[*user]) (any, error) {
		var in struct {
			Number   string `json:"number"`
			Customer string `json:"customer"`
			Audit    bool   `json:"audit"`
			Crash    bool   `json:"crash"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		f := c.Fields()
		if in.Number == "" {
			f.Add("number", "Enter a number.", "Skriv inn et nummer.")
		}
		if in.Customer == "" {
			f.Add("customer", "Enter a customer.", "Skriv inn en kunde.")
		}
		if err := f.Err(); err != nil {
			return nil, err
		}
		res, err := c.DB.Exec(`INSERT INTO orders(number,customer) VALUES(?,?)`, in.Number, in.Customer)
		if err != nil {
			return nil, err
		}
		id, _ := res.LastInsertId()
		if in.Crash {
			return nil, errors.New("disk on fire")
		}
		if in.Audit {
			if err = c.Audit("order.create", "order", id, "Order "+in.Number+" created", []Change{{Field: "number", From: nil, To: in.Number}}); err != nil {
				return nil, err
			}
		}
		c.Status = http.StatusCreated
		return order{ID: id, Number: in.Number, Customer: in.Customer, Status: "open"}, nil
	})
	app.Route("DELETE /api/orders/{id}", "order.delete", func(c *Ctx[*user]) (any, error) {
		id, err := c.PathID("id")
		if err != nil {
			return nil, err
		}
		if _, err = c.DB.Exec(`DELETE FROM orders WHERE id=?`, id); err != nil {
			return nil, err
		}
		c.Status = http.StatusNoContent
		return nil, nil
	})
	app.Query("POST /api/orders/search", Public, func(c *Ctx[*user]) (any, error) {
		var in struct {
			Customer string `json:"customer"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		var n int
		err := c.DB.QueryRow(`SELECT count(*) FROM orders WHERE customer=?`, in.Customer).Scan(&n)
		return map[string]int{"count": n}, err
	})
	app.Route("GET /api/orders.csv", "order.read", func(c *Ctx[*user]) (any, error) {
		return File{Name: "orders.csv", Type: "text/csv; charset=utf-8", Body: []byte("number\nO-1\n")}, nil
	})
	app.Query("POST /api/switch", SignedIn, func(c *Ctx[*user]) (any, error) {
		var in struct {
			ID int64 `json:"id"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		if err := c.SignIn(in.ID); err != nil {
			return nil, err
		}
		return map[string]string{"name": c.User.Name}, nil
	})
	return h
}

type answer struct {
	status int
	header http.Header
	body   string
	json   map[string]any
}

// call sends one request with the session cookie the harness holds. headers are pairs.
func (h *harness) call(method, path, body string, headers ...string) answer {
	h.t.Helper()
	r := httptest.NewRequest(method, path, strings.NewReader(body))
	r.Host = "orders.test"
	if h.addr != "" {
		r.RemoteAddr = h.addr
	}
	if body != "" {
		r.Header.Set("Content-Type", "application/json")
	}
	if h.cookie != nil {
		r.AddCookie(h.cookie)
	}
	for i := 0; i+1 < len(headers); i += 2 {
		r.Header.Set(headers[i], headers[i+1])
	}
	w := httptest.NewRecorder()
	if h.other != nil {
		h.other.ServeHTTP(w, r)
	} else {
		h.app.ServeHTTP(w, r)
	}
	a := answer{status: w.Code, header: w.Header(), body: w.Body.String()}
	_ = json.Unmarshal(w.Body.Bytes(), &a.json)
	for _, c := range w.Result().Cookies() {
		if c.Name == "orders_session" {
			h.cookie = c
			if c.MaxAge < 0 {
				h.cookie = nil
			}
		}
	}
	return a
}

func (h *harness) signIn(email string) {
	h.t.Helper()
	if a := h.call("POST", "/api/session", `{"email":"`+email+`","password":"secret"}`); a.status != 200 {
		h.t.Fatalf("sign in %s: %d %s", email, a.status, a.body)
	}
}

func (h *harness) count(query string, args ...any) int {
	h.t.Helper()
	var n int
	db := h.app.DB
	if h.other != nil {
		db = h.other.DB
	}
	if err := db().QueryRow(query, args...).Scan(&n); err != nil {
		h.t.Fatal(err)
	}
	return n
}

func (a answer) expect(t *testing.T, status int, code string) {
	t.Helper()
	if a.status != status || (code != "" && a.json["code"] != code) {
		t.Fatalf("got %d %s, want %d %s", a.status, a.body, status, code)
	}
}

func TestPasswords(t *testing.T) {
	PasswordRounds = 10
	a, b := HashPassword("secret"), HashPassword("secret")
	if a == b {
		t.Fatal("two hashes of one password are equal: no salt")
	}
	if !CheckPassword("secret", a) || CheckPassword("Secret", a) || CheckPassword("secret", "") || CheckPassword("", "pbkdf2$x$y$z") {
		t.Fatal("CheckPassword is wrong")
	}
}

func TestMigrations(t *testing.T) {
	path := filepath.Join(t.TempDir(), "m.sqlite")
	cfg := Config[*user]{
		Name: "m", Database: path, Migrations: testMigrations,
		LoadUser:    func(DB, int64) (*user, error) { return nil, sql.ErrNoRows },
		Credentials: func(DB, string) (int64, string, error) { return 0, "", sql.ErrNoRows },
		Session:     func(*Ctx[*user]) (any, error) { return nil, nil },
	}
	app, err := Open(cfg)
	if err != nil {
		t.Fatal(err)
	}
	app.DB().Exec(`INSERT INTO orders(number,customer) VALUES('O-1','x')`)
	app.Close()

	// Opening again runs nothing twice and keeps the data.
	cfg.Migrations = append(append([]Migration{}, testMigrations...), Migration{Version: 3, Name: "note", SQL: `ALTER TABLE orders ADD COLUMN note TEXT NOT NULL DEFAULT ''`})
	app, err = Open(cfg)
	if err != nil {
		t.Fatal(err)
	}
	var n, version int
	app.DB().QueryRow(`SELECT count(*) FROM orders WHERE note=''`).Scan(&n)
	app.DB().QueryRow(`SELECT max(version) FROM schema_migrations`).Scan(&version)
	app.Close()
	if n != 1 || version != 3 {
		t.Fatalf("rows %d, version %d", n, version)
	}

	// An older build must not run on a newer database.
	cfg.Migrations = testMigrations
	if _, err = Open(cfg); err == nil || !strings.Contains(err.Error(), "newer build") {
		t.Fatalf("older build opened a newer database: %v", err)
	}
	// A failing migration leaves nothing behind.
	cfg.Migrations = append(append([]Migration{}, testMigrations...), Migration{Version: 3, Name: "note", SQL: ``}, Migration{Version: 4, Name: "bad", SQL: `CREATE TABLE half(id INTEGER); CREATE TABLE half(id INTEGER);`})
	if _, err = Open(cfg); err == nil {
		t.Fatal("a failing migration opened")
	}
	cfg.Migrations = cfg.Migrations[:3]
	if app, err = Open(cfg); err != nil {
		t.Fatal(err)
	}
	defer app.Close()
	if err = app.DB().QueryRow(`SELECT count(*) FROM sqlite_master WHERE name='half'`).Scan(&n); err != nil || n != 0 {
		t.Fatalf("half a migration stayed: %d %v", n, err)
	}
	// Versions with a gap are a programming error.
	cfg.Database = filepath.Join(t.TempDir(), "gap.sqlite")
	cfg.Migrations = []Migration{{Version: 1, Name: "a", SQL: ``}, {Version: 3, Name: "c", SQL: ``}}
	if _, err = Open(cfg); err == nil {
		t.Fatal("a gap in the versions opened")
	}
}

func TestAdoptMigrationsTable(t *testing.T) {
	open := func(old string, migrations []Migration) (*App[*user], string, error) {
		path := filepath.Join(t.TempDir(), "old.sqlite")
		db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(path))
		if err != nil {
			t.Fatal(err)
		}
		if _, err = db.Exec(old); err != nil {
			t.Fatal(err)
		}
		db.Close()
		app, err := Open(Config[*user]{
			Name: "m", Database: path, Migrations: migrations,
			Now:         func() time.Time { return time.Date(2026, 12, 15, 9, 0, 0, 0, time.UTC) },
			LoadUser:    func(DB, int64) (*user, error) { return nil, sql.ErrNoRows },
			Credentials: func(DB, string) (int64, string, error) { return 0, "", sql.ErrNoRows },
			Session:     func(*Ctx[*user]) (any, error) { return nil, nil },
		})
		return app, path, err
	}
	one := func(db *sql.DB, query string) string {
		var v any
		if err := db.QueryRow(query).Scan(&v); err != nil {
			return err.Error()
		}
		return fmt.Sprint(v)
	}
	// The application's own runner made the users table as its version 1.
	users := testMigrations[0].SQL + `INSERT INTO users(email,name,role,password_hash) VALUES('a@x','A','admin','');`
	for _, c := range []struct{ old, at string }{
		{`CREATE TABLE migrations(version INTEGER PRIMARY KEY, at TEXT NOT NULL); INSERT INTO migrations VALUES(1,'2026-01-01T00:00:00Z');`, "2026-01-01T00:00:00Z"},
		{`CREATE TABLE migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL); INSERT INTO migrations VALUES(1,'old name','2026-01-01 10:00:00');`, "2026-01-01T10:00:00Z"},
		{`CREATE TABLE migrations(version INTEGER PRIMARY KEY, applied_at INTEGER); INSERT INTO migrations VALUES(1,1767225600);`, "2026-01-01T00:00:00Z"},
		{`CREATE TABLE migrations(version INTEGER PRIMARY KEY, at TEXT); INSERT INTO migrations VALUES(1,'then');`, "2026-12-15T09:00:00Z"},
		{`CREATE TABLE migrations(version INTEGER PRIMARY KEY); INSERT INTO migrations VALUES(1);`, "2026-12-15T09:00:00Z"},
	} {
		app, _, err := open(c.old+users, testMigrations)
		if err != nil {
			t.Fatalf("%s: %v", c.old, err)
		}
		db := app.DB()
		got := one(db, `SELECT group_concat(version||' '||name||' '||applied_at, '; ') FROM schema_migrations`) + " | " +
			one(db, `SELECT count(*) FROM users`) + " " + one(db, `SELECT count(*) FROM sqlite_master WHERE name='orders'`) + " " +
			one(db, `SELECT count(*) FROM sqlite_master WHERE name='migrations'`) + " " + one(db, `SELECT count(*) FROM migrations_before_klar`)
		app.Close()
		if want := "1 users " + c.at + "; 2 orders 2026-12-15T09:00:00Z | 1 1 0 1"; got != want {
			t.Fatalf("%s:\n got %s\nwant %s", c.old, got, want)
		}
	}
	// A table migrations that is not a list 1 to n of this application's versions is its
	// own: it stays as it is, and Open runs the migrations as on any database.
	foreign := `CREATE TABLE migrations(version INTEGER, note TEXT); INSERT INTO migrations VALUES(20240101,'x');`
	app, _, err := open(foreign, testMigrations)
	if err != nil {
		t.Fatal(err)
	}
	if got := one(app.DB(), `SELECT count(*) FROM migrations WHERE version=20240101`) + one(app.DB(), `SELECT max(version) FROM schema_migrations`); got != "12" {
		t.Fatalf("a foreign table: %s", got)
	}
	app.Close()
	for _, old := range []string{
		`CREATE TABLE migrations(version INTEGER PRIMARY KEY); INSERT INTO migrations VALUES(1),(3);` + users,
		`CREATE TABLE migrations(version INTEGER PRIMARY KEY); INSERT INTO migrations VALUES(1),(2),(3);` + users,
		`CREATE TABLE migrations(version TEXT); INSERT INTO migrations VALUES('1');` + users,
	} {
		_, path, err := open(old, testMigrations)
		if err == nil {
			t.Fatalf("%s: opened a database it could not adopt", old)
		}
		db, _ := sql.Open("sqlite", "file:"+filepath.ToSlash(path))
		if got := one(db, `SELECT count(*) FROM migrations`) + one(db, `SELECT count(*) FROM schema_migrations`); got != one(db, `SELECT count(*) FROM migrations`)+"0" {
			t.Fatalf("%s: changed: %s", old, got)
		}
		db.Close()
	}
	// An application with no migrations adopts nothing.
	app, _, err = open(`CREATE TABLE migrations(version INTEGER PRIMARY KEY); INSERT INTO migrations VALUES(1);`, nil)
	if err != nil {
		t.Fatal(err)
	}
	if got := one(app.DB(), `SELECT count(*) FROM migrations`) + one(app.DB(), `SELECT count(*) FROM schema_migrations`); got != "10" {
		t.Fatalf("no migrations: %s", got)
	}
	app.Close()
}

func TestAuditRowOutsideARequest(t *testing.T) {
	h := newHarness(t)
	// The row doc.go gives for a seed or a job.
	if _, err := h.app.DB().Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary)
	VALUES('2026-12-15T09:00:00Z', NULL, 'system', 'order.import', 'order', 42, 'Order imported')`); err != nil {
		t.Fatal(err)
	}
	if h.count(`SELECT count(*) FROM klar_audit WHERE entity_id=42 AND detail='{}' AND idempotency_key=''`) != 1 {
		t.Fatal("the documented row did not get its defaults")
	}
}

func TestSignInAndOut(t *testing.T) {
	h := newHarness(t)
	h.call("GET", "/api/session", "").expect(t, 401, "unauthenticated")
	h.call("POST", "/api/session", `{"email":"","password":""}`).expect(t, 422, "validation")
	h.call("POST", "/api/session", `{"email":"ada@example.com","password":"wrong"}`).expect(t, 401, "badCredentials")
	h.call("POST", "/api/session", `{"email":"nobody@example.com","password":"secret"}`).expect(t, 401, "badCredentials")
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='auth.failed'`); n != 2 {
		t.Fatalf("%d failed sign-ins recorded", n)
	}

	a := h.call("POST", "/api/session", `{"email":" Ada@Example.com ","password":"secret"}`)
	a.expect(t, 200, "")
	if a.json["name"] != "Ada" || h.cookie == nil || !h.cookie.HttpOnly || h.cookie.SameSite != http.SameSiteStrictMode {
		t.Fatalf("sign-in answer %s, cookie %+v", a.body, h.cookie)
	}
	if n := h.count(`SELECT count(*) FROM klar_sessions WHERE token_hash=?`, h.cookie.Value); n != 0 {
		t.Fatal("the token itself is stored, not its hash")
	}
	h.call("GET", "/api/session", "").expect(t, 200, "")

	// A session ends after twelve hours.
	h.now = h.now.Add(13 * time.Hour)
	h.call("GET", "/api/session", "").expect(t, 401, "unauthenticated")
	h.now = h.now.Add(-13 * time.Hour)

	// An account that is closed is signed out at its next request.
	h.app.DB().Exec(`UPDATE users SET active=0 WHERE name='Ada'`)
	h.call("GET", "/api/session", "").expect(t, 401, "unauthenticated")
	h.app.DB().Exec(`UPDATE users SET active=1 WHERE name='Ada'`)

	h.call("DELETE", "/api/session", "").expect(t, 400, "idempotencyKeyRequired")
	old := h.cookie
	if a = h.call("DELETE", "/api/session", "", "Idempotency-Key", "out-1"); a.status != 204 || h.cookie != nil {
		t.Fatalf("sign out: %d %s", a.status, a.body)
	}
	h.cookie = old
	h.call("GET", "/api/session", "").expect(t, 401, "unauthenticated")
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action IN ('auth.login','auth.logout') AND user_name='Ada'`); n != 2 {
		t.Fatalf("%d sign-in and sign-out rows", n)
	}
}

func TestSignInThrottle(t *testing.T) {
	h := newHarness(t)
	for i := 0; i < 5; i++ {
		h.call("POST", "/api/session", `{"email":"carl@example.com","password":"wrong"}`).expect(t, 401, "badCredentials")
	}
	h.call("POST", "/api/session", `{"email":"carl@example.com","password":"secret"}`).expect(t, 429, "tooManyAttempts")
	// Another address is not held back.
	h.call("POST", "/api/session", `{"email":"ada@example.com","password":"secret"}`).expect(t, 200, "")
}

func TestPermissions(t *testing.T) {
	h := newHarness(t)
	h.call("GET", "/api/orders", "").expect(t, 401, "unauthenticated")
	h.call("GET", "/api/health", "").expect(t, 200, "")
	h.call("POST", "/api/orders/search", `{"customer":"Berg Bygg"}`).expect(t, 200, "")
	h.call("GET", "/api/nothing", "").expect(t, 404, "notFound")
	h.call("PATCH", "/api/orders", `{}`).expect(t, 404, "notFound")

	h.signIn("vera@example.com")
	a := h.call("GET", "/api/orders", "", "Accept-Language", "nb-NO")
	a.expect(t, 403, "forbidden")
	var refusal struct{ Message, Permission string }
	if err := json.Unmarshal([]byte(a.body), &refusal); err != nil {
		t.Fatal(err)
	}
	// People read the message: the permission's code is a member of its own.
	if refusal.Message != "Rollen din har ikke lov til dette." || refusal.Permission != "order.read" {
		t.Fatalf("the 403 of a permission without a name: %s", a.body)
	}
	h.app.cfg.PermissionName = func(code string) (en, nb string) {
		return map[string]string{"order.read": "Read orders"}[code], map[string]string{"order.read": "Lese ordrer"}[code]
	}
	for lang, want := range map[string]string{
		"nb": "Rollen din har ikke lov til dette. Det krever tillatelsen «Lese ordrer».",
		"en": "Your role may not do this. It needs the permission \"Read orders\".",
	} {
		a = h.call("GET", "/api/orders", "", "Accept-Language", lang)
		if err := json.Unmarshal([]byte(a.body), &refusal); err != nil || refusal.Message != want || refusal.Permission != "order.read" {
			t.Fatalf("the 403 of a named permission in %s: %s", lang, a.body)
		}
	}
	h.signIn("carl@example.com")
	h.call("GET", "/api/orders", "").expect(t, 200, "")
	h.call("DELETE", "/api/orders/1", "", "Idempotency-Key", "d1").expect(t, 403, "forbidden")
	h.signIn("ada@example.com")
	h.call("DELETE", "/api/orders/x", "", "Idempotency-Key", "d2").expect(t, 404, "notFound")
	if a = h.call("DELETE", "/api/orders/1", "", "Idempotency-Key", "d3"); a.status != 204 || a.body != "" {
		t.Fatalf("delete: %d %q", a.status, a.body)
	}

	// The switch replaces the session: the old cookie no longer works.
	old := h.cookie
	if a = h.call("POST", "/api/switch", `{"id":2}`); a.json["name"] != "Carl" || h.cookie.Value == old.Value {
		t.Fatalf("switch: %s", a.body)
	}
	if a = h.call("GET", "/api/session", ""); a.json["name"] != "Carl" {
		t.Fatalf("after the switch: %s", a.body)
	}
	h.cookie = old
	h.call("GET", "/api/session", "").expect(t, 401, "unauthenticated")
}

func TestChange(t *testing.T) {
	h := newHarness(t)
	h.signIn("carl@example.com")
	body := `{"number":"O-9","customer":"Nordlys AS","audit":true}`

	h.call("POST", "/api/orders", body).expect(t, 400, "idempotencyKeyRequired")
	h.call("POST", "/api/orders", body, "Idempotency-Key", "k", "Origin", "https://evil.test").expect(t, 403, "forbidden")
	// The port counts: a proxy that sends the Host without it (nginx's $host) gets every change refused.
	h.call("POST", "/api/orders", body, "Idempotency-Key", "k", "Origin", "https://orders.test:8443").expect(t, 403, "forbidden")
	h.call("POST", "/api/orders", body, "Idempotency-Key", "k", "Content-Type", "text/plain").expect(t, 415, "unsupportedMedia")
	h.call("POST", "/api/orders", `{"number":"`+strings.Repeat("9", maxBody)+`"}`, "Idempotency-Key", "k").expect(t, 413, "payloadTooLarge")
	h.call("POST", "/api/orders", `{"number":"O-9","colour":"red"}`, "Idempotency-Key", "k").expect(t, 400, "badRequest")
	a := h.call("POST", "/api/orders", `{}`, "Idempotency-Key", "k")
	a.expect(t, 422, "validation")
	if fields := a.json["fields"].(map[string]any); len(fields) != 2 {
		t.Fatalf("fields: %s", a.body)
	}
	if n := h.count(`SELECT count(*) FROM orders`); n != 5 {
		t.Fatalf("a refused request changed the table: %d orders", n)
	}

	first := h.call("POST", "/api/orders", body, "Idempotency-Key", "k", "Origin", "http://orders.test")
	first.expect(t, 201, "")
	again := h.call("POST", "/api/orders", body, "Idempotency-Key", "k")
	if again.status != 201 || again.body != first.body || again.header.Get("Idempotent-Replay") != "true" {
		t.Fatalf("replay: %d %s (first %s)", again.status, again.body, first.body)
	}
	if n := h.count(`SELECT count(*) FROM orders`); n != 6 {
		t.Fatalf("a repeated request ran twice: %d orders", n)
	}
	h.call("POST", "/api/orders", `{"number":"O-10","customer":"x"}`, "Idempotency-Key", "k").expect(t, 422, "idempotencyKeyReused")

	var detail, key, name string
	if err := h.app.DB().QueryRow(`SELECT detail,idempotency_key,user_name FROM klar_audit WHERE action='order.create'`).Scan(&detail, &key, &name); err != nil {
		t.Fatal(err)
	}
	if detail != `{"changes":[{"field":"number","from":null,"to":"O-9"}]}` || key != "k" || name != "Carl" {
		t.Fatalf("audit row: %s %s %s", detail, key, name)
	}

	// A handler that writes no audit row still leaves one.
	h.call("POST", "/api/orders", `{"number":"O-11","customer":"x"}`, "Idempotency-Key", "k2").expect(t, 201, "")
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='request.write' AND summary='POST /api/orders'`); n != 1 {
		t.Fatalf("%d fallback audit rows", n)
	}

	// A failure rolls everything back, says nothing of its cause, and the key stays free.
	a = h.call("POST", "/api/orders", `{"number":"O-12","customer":"x","crash":true}`, "Idempotency-Key", "k3")
	a.expect(t, 500, "internal")
	if strings.Contains(a.body, "fire") || h.count(`SELECT count(*) FROM orders WHERE number='O-12'`) != 0 {
		t.Fatalf("failure leaked or stayed: %s", a.body)
	}
	h.call("POST", "/api/orders", `{"number":"O-12","customer":"x"}`, "Idempotency-Key", "k3").expect(t, 201, "")

	// Another user may use the same key.
	h.signIn("ada@example.com")
	h.call("POST", "/api/orders", `{"number":"O-13","customer":"x"}`, "Idempotency-Key", "k").expect(t, 201, "")

	// Keys are forgotten after a day.
	h.now = h.now.Add(25 * time.Hour)
	h.signIn("ada@example.com")
	h.call("POST", "/api/orders", `{"number":"O-14","customer":"x"}`, "Idempotency-Key", "k9").expect(t, 201, "")
	if n := h.count(`SELECT count(*) FROM klar_idempotency`); n != 1 {
		t.Fatalf("%d keys kept after a day", n)
	}
}

func TestList(t *testing.T) {
	h := newHarness(t)
	h.signIn("carl@example.com")
	numbers := func(a answer) string {
		var out []string
		for _, item := range a.json["items"].([]any) {
			out = append(out, item.(map[string]any)["number"].(string))
		}
		return strings.Join(out, " ")
	}
	a := h.call("GET", "/api/orders?pageSize=2&page=2", "")
	if numbers(a) != "O-3 O-4" || a.json["total"] != 5.0 || a.json["page"] != 2.0 || a.json["pageSize"] != 2.0 {
		t.Fatalf("page 2: %s", a.body)
	}
	if a = h.call("GET", "/api/orders?sort=customer&dir=desc&pageSize=2", ""); numbers(a) != "O-1 O-2" {
		t.Fatalf("sorted by customer, descending: %s", a.body)
	}
	// % and _ in a search are text, not wildcards.
	if a = h.call("GET", "/api/orders?q=100%25_", ""); numbers(a) != "O-3" {
		t.Fatalf("search: %s", a.body)
	}
	if a = h.call("GET", "/api/orders?q=%25", ""); numbers(a) != "O-3" {
		t.Fatalf("search for a percent sign: %s", a.body)
	}
	if a = h.call("GET", "/api/orders?status=closed", ""); a.json["total"] != 0.0 || a.body[:11] != `{"items":[]` {
		t.Fatalf("an empty page: %s", a.body)
	}
	for _, q := range []string{"sort=id", "sort=number%3Bdrop", "dir=up", "page=0", "pageSize=201", "pageSize=x", "status=open,lost"} {
		h.call("GET", "/api/orders?"+q, "").expect(t, 422, "validation")
	}
}

// A LIKE of the application's own reads the text as Search does.
func TestLikePattern(t *testing.T) {
	h := newHarness(t)
	for text, want := range map[string]int{"100%_": 1, "%": 1, "_": 1, `\`: 0, "": 5} {
		var n int
		if err := h.app.DB().QueryRow(`SELECT count(*) FROM orders WHERE number LIKE ? ESCAPE '\' OR customer LIKE ? ESCAPE '\'`, LikePattern(text), LikePattern(text)).Scan(&n); err != nil || n != want {
			t.Errorf("%q finds %d rows, want %d (%v)", text, n, want, err)
		}
	}
}

func TestAll(t *testing.T) {
	h := newHarness(t)
	list := func(c *Ctx[*user]) List {
		l := List{Columns: "number", From: "orders", Sorts: map[string]string{"customer": "customer"}, Sort: "customer", Key: "id"}
		status, _ := c.Values("status")
		In(&l, "status", status)
		return l
	}
	h.app.Route("GET /api/orders/all", "order.read", func(c *Ctx[*user]) (any, error) {
		limit, _ := strconv.Atoi(c.Param("limit"))
		l := list(c)
		numbers := []string{}
		total, err := c.All(&l, limit, func(rows *sql.Rows) error {
			var n string
			err := rows.Scan(&n)
			numbers = append(numbers, n)
			return err
		})
		return map[string]any{"total": total, "numbers": strings.Join(numbers, " ")}, err
	})
	h.app.Route("GET /api/orders/refuse", "order.read", func(c *Ctx[*user]) (any, error) {
		l := list(c)
		_, err := c.All(&l, 10, func(rows *sql.Rows) error {
			return c.Invalid("number", "Refused.", "Avvist.")
		})
		return nil, err
	})
	h.app.Route("GET /api/orders/nil", "order.read", func(c *Ctx[*user]) (any, error) {
		l := list(c)
		_, err := c.All(&l, 1, nil)
		return nil, err
	})
	// In a change the list reads the change's own transaction.
	h.app.Route("POST /api/orders/count", "order.write", func(c *Ctx[*user]) (any, error) {
		if _, err := c.DB.Exec(`INSERT INTO orders(number,customer) VALUES('O-6','Zulu')`); err != nil {
			return nil, err
		}
		l := list(c)
		total, err := c.All(&l, 0, nil)
		return map[string]any{"total": total}, err
	})
	h.signIn("carl@example.com")
	all := func(q string) answer { return h.call("GET", "/api/orders/all?"+q, "") }
	// page and pageSize are not read; the sort is the request's.
	if a := all("limit=3&sort=customer&dir=desc&page=9&pageSize=1"); a.json["numbers"] != "O-1 O-2 O-4" || a.json["total"] != 5.0 {
		t.Fatalf("all, cut at 3: %s", a.body)
	}
	if a := all("limit=100000"); a.json["numbers"] != "O-3 O-5 O-4 O-2 O-1" || a.json["total"] != 5.0 {
		t.Fatalf("all: %s", a.body)
	}
	if a := all("limit=0"); a.json["numbers"] != "" || a.json["total"] != 5.0 {
		t.Fatalf("count only: %s", a.body)
	}
	if a := all("limit=10&status=closed"); a.json["numbers"] != "" || a.json["total"] != 0.0 {
		t.Fatalf("a filter that keeps nothing: %s", a.body)
	}
	for _, q := range []string{"sort=number", "sort=customer%3Bdrop", "dir=up"} {
		all("limit=10&"+q).expect(t, 422, "validation")
	}
	all("limit=100001").expect(t, 500, "internal")
	all("limit=-1").expect(t, 500, "internal")
	h.call("GET", "/api/orders/nil", "").expect(t, 500, "internal")
	// An error from each is All's error, and a Problem reaches the client as it is.
	if a := h.call("GET", "/api/orders/refuse", ""); a.status != 422 || a.json["fields"].(map[string]any)["number"] != "Refused." {
		t.Fatalf("each refused: %d %s", a.status, a.body)
	}
	// No read transaction is left open: a leak would hold one of the four connections each
	// time, and the fifth round would wait for ever.
	for i := 0; i < 5; i++ {
		all("limit=10")
		if a := h.call("POST", "/api/orders", `{"number":"N-`+strconv.Itoa(i)+`","customer":"X"}`, "Idempotency-Key", "after-all-"+strconv.Itoa(i)); a.status != 201 {
			t.Fatalf("a change after All: %d %s", a.status, a.body)
		}
	}
	if n := h.count(`SELECT count(*) FROM orders`); n != 10 {
		t.Fatalf("%d orders after the changes", n)
	}
	if a := h.call("POST", "/api/orders/count", `{}`, "Idempotency-Key", "count-1"); a.status != 200 || a.json["total"] != 11.0 {
		t.Fatalf("in a change: %d %s", a.status, a.body)
	}
}

func TestClientAndHeaders(t *testing.T) {
	h := newHarness(t)
	a := h.call("GET", "/", "")
	if a.status != 200 || !strings.Contains(a.body, "client") || !strings.HasPrefix(a.header.Get("Content-Type"), "text/html") {
		t.Fatalf("index: %d %s", a.status, a.body)
	}
	// The page is never kept by a cache (Back after sign-out); the other files are
	// checked again before use.
	for _, p := range []string{"/", "/index.html", "/orders/12"} {
		if a = h.call("GET", p, ""); !strings.Contains(a.body, "client") || a.header.Get("Cache-Control") != "no-store" {
			t.Fatalf("%s did not get index.html with no-store: %s %v", p, a.body, a.header)
		}
	}
	if a = h.call("GET", "/app.js", ""); a.body != "console.log(1)" || a.header.Get("Cache-Control") != "no-cache" {
		t.Fatalf("app.js: %s %v", a.body, a.header)
	}
	if a = h.call("GET", "/missing.js", ""); a.status != 404 {
		t.Fatalf("a missing script got %d", a.status)
	}
	if a = h.call("GET", "/../store.go", ""); strings.Contains(a.body, "package") {
		t.Fatal("a path left the client directory")
	}
	a = h.call("GET", "/api/health", "")
	if a.json["app"] != "orders" || a.json["schema"] != 2.0 || a.header.Get("Cache-Control") != "no-store" ||
		a.header.Get("X-Frame-Options") != "DENY" || !strings.Contains(a.header.Get("Content-Security-Policy"), "default-src 'self'") {
		t.Fatalf("health: %s %v", a.body, a.header)
	}
	h.signIn("carl@example.com")
	a = h.call("GET", "/api/orders.csv", "")
	if a.body != "number\nO-1\n" || a.header.Get("Content-Disposition") != "attachment; filename=orders.csv" {
		t.Fatalf("file: %q %v", a.body, a.header)
	}
	if len(h.app.Routes()) != 10 {
		t.Fatalf("%d routes", len(h.app.Routes()))
	}
}

func TestOnRefusal(t *testing.T) {
	h := newHarness(t)
	if _, err := h.app.DB().Exec(`CREATE TABLE events(order_id INTEGER, kind TEXT)`); err != nil {
		t.Fatal(err)
	}
	// The order closes only with the right code; a wrong one is kept as an event although
	// the change rolls back.
	nested := ""
	h.app.Route("POST /api/orders/{id}/close", "order.write", func(c *Ctx[*user]) (any, error) {
		id, err := c.PathID("id")
		if err != nil {
			return nil, err
		}
		var in struct {
			Code  string `json:"code"`
			Crash bool   `json:"crash"`
		}
		if err = c.Decode(&in); err != nil {
			return nil, err
		}
		if _, err = c.DB.Exec(`UPDATE orders SET status='closed' WHERE id=?`, id); err != nil {
			return nil, err
		}
		if in.Crash {
			c.OnRefusal(func() error {
				_, err := c.DB.Exec(`INSERT INTO events(order_id,kind) VALUES(?,'lost')`, id)
				return err
			})
			c.OnRefusal(func() error { panic("no room") })
			return nil, errors.New("disk on fire")
		}
		if in.Code != "1234" {
			c.OnRefusal(func() error {
				_, err := c.DB.Exec(`INSERT INTO events(order_id,kind) VALUES(?,'codeRefused')`, id)
				return err
			})
			c.OnRefusal(func() error {
				return c.Audit("order.codeRefused", "order", id, "A wrong code was entered", nil)
			})
			if in.Code == "nest" {
				c.OnRefusal(func() error {
					defer func() { nested = fmt.Sprint(recover()) }()
					c.OnRefusal(func() error { return nil })
					return nil
				})
			}
			return nil, c.Invalid("code", "The code does not match.", "Koden stemmer ikke.")
		}
		return map[string]string{"status": "closed"}, nil
	})
	h.signIn("carl@example.com")
	h.call("POST", "/api/orders/1/close", `{"code":"0000"}`, "Idempotency-Key", "c1").expect(t, 422, "validation")
	if n := h.count(`SELECT count(*) FROM orders WHERE status='closed'`); n != 0 {
		t.Fatalf("the refused change stayed: %d closed", n)
	}
	if h.count(`SELECT count(*) FROM events WHERE order_id=1 AND kind='codeRefused'`) != 1 ||
		h.count(`SELECT count(*) FROM klar_audit WHERE action='order.codeRefused' AND entity_id=1 AND user_name='Carl' AND idempotency_key='c1'`) != 1 {
		t.Fatal("the refusal was not kept")
	}
	// The key stays free: the refusal is not a stored answer.
	h.call("POST", "/api/orders/1/close", `{"code":"1234"}`, "Idempotency-Key", "c1").expect(t, 200, "")
	if h.count(`SELECT count(*) FROM events`) != 1 || h.count(`SELECT count(*) FROM klar_idempotency WHERE key='c1'`) != 1 {
		t.Fatal("a request that succeeded ran its refusal")
	}
	// A refusal function that panics is logged and undoes the others; the client gets the
	// request's own answer.
	h.call("POST", "/api/orders/2/close", `{"crash":true}`, "Idempotency-Key", "c2").expect(t, 500, "internal")
	if h.count(`SELECT count(*) FROM orders WHERE id=2 AND status='closed'`) != 0 || h.count(`SELECT count(*) FROM events WHERE kind='lost'`) != 0 {
		t.Fatal("a crashed change or its broken refusal stayed")
	}
	// Each attempt is recorded: the same key refused twice leaves two events.
	h.call("POST", "/api/orders/3/close", `{"code":"0"}`, "Idempotency-Key", "c3").expect(t, 422, "validation")
	h.call("POST", "/api/orders/3/close", `{"code":"0"}`, "Idempotency-Key", "c3").expect(t, 422, "validation")
	if h.count(`SELECT count(*) FROM events WHERE order_id=3`) != 2 {
		t.Fatal("a refusal per attempt")
	}
	// OnRefusal inside a refusal function panics.
	h.call("POST", "/api/orders/4/close", `{"code":"nest"}`, "Idempotency-Key", "c4").expect(t, 422, "validation")
	if !strings.Contains(nested, "inside an OnRefusal function") {
		t.Fatalf("nested OnRefusal: %q", nested)
	}
	// Outside a change it is a mistake of the program, and a GET runs no refusal.
	h.app.Route("GET /api/refuse", "order.read", func(c *Ctx[*user]) (any, error) {
		c.OnRefusal(func() error { return nil })
		return nil, c.NotFound()
	})
	func() {
		defer func() {
			if p := fmt.Sprint(recover()); !strings.Contains(p, "only for a change") {
				t.Fatalf("OnRefusal on a GET: %s", p)
			}
		}()
		h.call("GET", "/api/refuse", "")
	}()
}

func TestAuditTextID(t *testing.T) {
	h := newHarness(t)
	h.app.Route("POST /api/notes", "order.write", func(c *Ctx[*user]) (any, error) {
		var in struct {
			ID any `json:"id"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		if f, ok := in.ID.(float64); ok {
			in.ID = int(f)
		}
		return nil, c.Audit("note.create", "note", in.ID, "Note made", nil)
	})
	h.signIn("carl@example.com")
	h.call("POST", "/api/notes", `{"id":"n-7f3a"}`, "Idempotency-Key", "n1").expect(t, 200, "")
	h.call("POST", "/api/notes", `{"id":12}`, "Idempotency-Key", "n2").expect(t, 200, "")
	h.call("POST", "/api/notes", `{"id":true}`, "Idempotency-Key", "n3").expect(t, 500, "internal")
	// Text and number ids live in the same column; read as text, both read back.
	rows, err := h.app.DB().Query(`SELECT entity_id FROM klar_audit WHERE entity='note' ORDER BY id`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var ids []string
	for rows.Next() {
		var id string
		if err = rows.Scan(&id); err != nil {
			t.Fatal(err)
		}
		ids = append(ids, id)
	}
	if strings.Join(ids, " ") != "n-7f3a 12" {
		t.Fatalf("ids: %v", ids)
	}
	if h.count(`SELECT count(*) FROM klar_audit WHERE entity='note' AND entity_id=?`, "n-7f3a") != 1 ||
		h.count(`SELECT count(*) FROM klar_audit WHERE entity='note' AND entity_id=?`, int64(12)) != 1 {
		t.Fatal("the ids do not match as arguments")
	}
}

type noteID string
type rowID uint16

func TestAuditIDRule(t *testing.T) {
	h := newHarness(t)
	for _, c := range []struct {
		in   any
		want any // nil: refused
	}{
		{int8(-3), int64(-3)}, {uint64(7), int64(7)}, {rowID(9), int64(9)}, {int64(math.MaxInt64), int64(math.MaxInt64)},
		{uint64(math.MaxInt64) + 1, nil}, {1.5, nil}, {true, nil}, {nil, nil},
		{"", int64(0)}, {"12", int64(12)}, {"-3", int64(-3)}, {"9223372036854775807", int64(math.MaxInt64)},
		{noteID("n-1"), "n-1"}, {"abc", "abc"}, {"12abc", "12abc"}, {"0x1F", "0x1F"}, {"-", "-"}, {" ", " "}, {"Inf", "Inf"},
		{"007", nil}, {"+5", nil}, {" 12 ", nil}, {"12 ", nil}, {"1e3", nil}, {"1.5", nil}, {".5", nil}, {"5.", nil}, {"-0", nil},
		{"9223372036854775808", nil}, {"99999999999999999999", nil},
	} {
		got, err := auditID(c.in)
		if (c.want == nil) != (err != nil) || (err == nil && got != c.want) {
			t.Errorf("auditID(%#v) = %#v, %v; want %#v", c.in, got, err, c.want)
		}
		if err != nil {
			continue
		}
		// What is accepted is stored as it was given.
		if _, err = h.app.DB().Exec(`DELETE FROM klar_audit`); err != nil {
			t.Fatal(err)
		}
		if err = writeAudit(h.app.DB(), h.now, nil, "", nil, "x", "x", c.in, "", nil, ""); err != nil {
			t.Fatal(err)
		}
		var stored any
		if err = h.app.DB().QueryRow(`SELECT entity_id FROM klar_audit`).Scan(&stored); err != nil {
			t.Fatal(err)
		}
		if stored != c.want {
			t.Errorf("%#v was stored as %#v", c.in, stored)
		}
	}
}

func TestListFromArgsAndManyColumnSort(t *testing.T) {
	h := newHarness(t)
	for _, c := range []string{"Alfa Omega", "Alfa Omega"} {
		if _, err := h.app.DB().Exec(`INSERT INTO orders(number,customer,status) VALUES('O-0',?,'closed')`, c); err != nil {
			t.Fatal(err)
		}
	}
	h.app.Route("GET /api/customers/{name}/orders", "order.read", func(c *Ctx[*user]) (any, error) {
		l := List{
			Columns:  "id,number,customer,status",
			From:     "(SELECT * FROM orders WHERE customer=? AND id>?) o",
			FromArgs: []any{c.R.PathValue("name"), 0},
			Sorts: map[string]string{
				"status": "status, coalesce(number, 'x,y')",
				"number": "number",
			},
			Sort: "status", Key: "id",
		}
		In(&l, "status", []string{"open", "closed"})
		return c.Page(&l, scanOrder)
	})
	h.signIn("carl@example.com")
	got := func(q string) string {
		a := h.call("GET", "/api/customers/Alfa%20Omega/orders"+q, "")
		if a.status != 200 {
			t.Fatalf("%s: %d %s", q, a.status, a.body)
		}
		var out []string
		for _, item := range a.json["items"].([]any) {
			o := item.(map[string]any)
			out = append(out, o["status"].(string)[:1]+o["number"].(string))
		}
		return strings.Join(out, " ") + " total " + strconv.Itoa(int(a.json["total"].(float64)))
	}
	if s := got(""); s != "cO-0 cO-0 oO-5 total 3" {
		t.Fatalf("ascending: %s", s)
	}
	if s := got("?dir=desc&pageSize=2"); s != "oO-5 cO-0 total 3" {
		t.Fatalf("descending, the direction on each column: %s", s)
	}
	for expr, want := range map[string]string{
		"a":                          "a",
		"a, b":                       "a|b",
		"coalesce(a, b), c":          "coalesce(a, b)|c",
		"x COLLATE NOCASE, 'p,q'||y": "x COLLATE NOCASE|'p,q'||y",
		"[a,b], \"c,d\" ,":           "[a,b]|\"c,d\"",
		"":                           "",
	} {
		if got := strings.Join(splitTop(expr), "|"); got != want {
			t.Errorf("splitTop(%q) = %q, want %q", expr, got, want)
		}
	}
	for expr, bad := range map[string]bool{
		"a": false, "a COLLATE NOCASE, b": false, "descr, ascii(x)": false, "'a--b'": true,
		"a DESC": true, "a, b asc": true, "a NULLS LAST": true, "a nulls first, b": true, "a -- x": true, "a /* x */": true, "a = ?": true,
	} {
		if got := badSort(expr) != ""; got != bad {
			t.Errorf("badSort(%q): %v, want %v", expr, got, bad)
		}
	}
	// A list with such a key fails as a mistake of the program, whatever the request asks.
	h.app.Route("GET /api/badsort", "order.read", func(c *Ctx[*user]) (any, error) {
		l := List{Columns: "id,number,customer,status", From: "orders", Sorts: map[string]string{"number": "number", "customer": "customer DESC"}, Sort: "number", Key: "id"}
		return c.Page(&l, scanOrder)
	})
	h.call("GET", "/api/badsort", "").expect(t, 500, "internal")
}

func TestSignInThrottleUsesTheClock(t *testing.T) {
	h := newHarness(t)
	for i := 0; i < 5; i++ {
		h.call("POST", "/api/session", `{"email":"carl@example.com","password":"wrong"}`).expect(t, 401, "badCredentials")
	}
	h.now = h.now.Add(59 * time.Second)
	h.call("POST", "/api/session", `{"email":"carl@example.com","password":"secret"}`).expect(t, 429, "tooManyAttempts")
	h.now = h.now.Add(2 * time.Second)
	h.call("POST", "/api/session", `{"email":"carl@example.com","password":"secret"}`).expect(t, 200, "")
}
