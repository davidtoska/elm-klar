package klar

import (
	"database/sql"
	"encoding/json"
	"errors"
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
	{1, "users", `CREATE TABLE users(id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, name TEXT NOT NULL, role TEXT NOT NULL, password_hash TEXT NOT NULL, active INTEGER NOT NULL DEFAULT 1);`},
	{2, "orders", `CREATE TABLE orders(id INTEGER PRIMARY KEY, number TEXT NOT NULL, customer TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'open');`},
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
	h.app.ServeHTTP(w, r)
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
	if err := h.app.DB().QueryRow(query, args...).Scan(&n); err != nil {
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
	cfg.Migrations = append(append([]Migration{}, testMigrations...), Migration{3, "note", `ALTER TABLE orders ADD COLUMN note TEXT NOT NULL DEFAULT ''`})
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
	cfg.Migrations = append(append([]Migration{}, testMigrations...), Migration{3, "note", ``}, Migration{4, "bad", `CREATE TABLE half(id INTEGER); CREATE TABLE half(id INTEGER);`})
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
	cfg.Migrations = []Migration{{1, "a", ``}, {3, "c", ``}}
	if _, err = Open(cfg); err == nil {
		t.Fatal("a gap in the versions opened")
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
	if !strings.Contains(a.body, "order.read") || !strings.Contains(a.body, "Rollen") {
		t.Fatalf("the 403 does not name the permission in Norwegian: %s", a.body)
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
