package klar

import (
	"database/sql"
	"database/sql/driver"
	"errors"
	"net/http"
	"path/filepath"
	"strings"
	"testing"

	"modernc.org/sqlite"
)

func init() {
	sqlite.MustRegisterDeterministicScalarFunction("klar_test_fold", 1, func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
		if text, ok := args[0].(string); ok {
			return strings.ToLower(text), nil
		}
		return args[0], nil
	})
}

func mailConfig(path string, migrations []Migration) Config[*user] {
	return Config[*user]{
		Name: "orders", Database: path, Migrations: migrations,
		LoadUser: func(db DB, id int64) (*user, error) {
			u := &user{ID: id, Role: "admin"}
			return u, db.QueryRow(`SELECT u.email FROM accounts a JOIN users u ON u.email=a.email WHERE a.id=?`, id).Scan(&u.Name)
		},
		Credentials: func(db DB, email string) (id int64, hash string, err error) {
			return id, hash, db.QueryRow(`SELECT a.id,u.hash FROM accounts a JOIN users u ON u.email=a.email WHERE a.email=?`, email).Scan(&id, &hash)
		},
		Session: func(c *Ctx[*user]) (any, error) { return map[string]any{"name": c.User.Name}, nil },
	}
}

// An application that keys people by address gets the package's int64 ids from one table of its
// own, fills a column with Go in the migration, and uses a function of its own in an index.
func TestMigrationAfter(t *testing.T) {
	PasswordRounds = 10
	hash := HashPassword("secret")
	path := filepath.Join(t.TempDir(), "mail.sqlite")
	old := []Migration{{Version: 1, Name: "people", SQL: `CREATE TABLE users(email TEXT PRIMARY KEY, hash TEXT NOT NULL);
		INSERT INTO users VALUES('øst@example.com','` + hash + `'),('ada@example.com','` + hash + `')`}}
	app, err := Open(mailConfig(path, old))
	if err != nil {
		t.Fatal(err)
	}
	app.Close()

	fill := func(fails bool) func(DB) error {
		return func(db DB) error {
			for _, e := range []string{"ada@example.com", "øst@example.com"} {
				if _, err := db.Exec(`UPDATE users SET search=? WHERE email=?`, strings.ToUpper(e), e); err != nil {
					return err
				}
			}
			if fails {
				return errors.New("stopped half way")
			}
			return nil
		}
	}
	next := func(fails bool) []Migration {
		return append(old[:1:1],
			Migration{Version: 2, Name: "accounts", SQL: `CREATE TABLE accounts(id INTEGER PRIMARY KEY AUTOINCREMENT, email TEXT NOT NULL UNIQUE);
				INSERT INTO accounts(email) SELECT email FROM users ORDER BY email`},
			Migration{Version: 3, Name: "search", SQL: `ALTER TABLE users ADD COLUMN search TEXT NOT NULL DEFAULT ''`, After: fill(fails)},
			Migration{Version: 4, Name: "only go", After: func(db DB) error {
				_, err := db.Exec(`CREATE INDEX users_fold ON users(klar_test_fold(search))`)
				return err
			}})
	}
	if _, err = Open(mailConfig(path, next(true))); err == nil || !strings.Contains(err.Error(), "migration 3 search: After: stopped half way") {
		t.Fatalf("a failing After: %v", err)
	}
	raw, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	var version, columns int
	if err = raw.QueryRow(`SELECT (SELECT max(version) FROM schema_migrations),(SELECT count(*) FROM pragma_table_info('users') WHERE name='search')`).Scan(&version, &columns); err != nil || version != 2 || columns != 0 {
		t.Fatalf("a failing After left version %d and %d columns: %v", version, columns, err)
	}
	raw.Close()

	if app, err = Open(mailConfig(path, next(false))); err != nil {
		t.Fatal(err)
	}
	defer app.Close()
	var email, plan string
	var a, b, c int
	if err = app.DB().QueryRow(`SELECT email FROM users WHERE klar_test_fold(search)='øst@example.com'`).Scan(&email); err != nil || email != "øst@example.com" {
		t.Fatalf("the function: %q %v", email, err)
	}
	if err = app.DB().QueryRow(`EXPLAIN QUERY PLAN SELECT email FROM users WHERE klar_test_fold(search)='x'`).Scan(&a, &b, &c, &plan); err != nil || !strings.Contains(plan, "users_fold") {
		t.Fatalf("plan %q %v", plan, err)
	}
	h := &harness{t: t, app: app}
	h.signIn("øst@example.com")
	if x := h.call("GET", "/api/session", ""); x.json["name"] != "øst@example.com" {
		t.Fatalf("session: %s", x.body)
	}
}

// The wrappers of "A proxy, a prefix, another path" in doc.go.
func TestMountedApplication(t *testing.T) {
	h := newHarness(t)
	h.app.Route("GET /api/calendar/v3/lists/{id}", "order.read", func(c *Ctx[*user]) (any, error) {
		return map[string]string{"id": c.R.PathValue("id")}, nil
	})
	h.app.cfg.ErrorBody = func(r *http.Request, p *Problem) any {
		if strings.HasPrefix(r.URL.Path, "/api/calendar/v3/") {
			return map[string]any{"error": map[string]any{"code": p.Status, "message": p.Message}}
		}
		return p
	}
	serve := h.app.handler
	mux := http.NewServeMux()
	mux.Handle("/orders-app/", http.StripPrefix("/orders-app", serve))
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Origin") == "https://orders.example.com" {
			r.Header.Del("Origin")
		}
		if strings.HasPrefix(r.URL.Path, "/calendar/v3/") {
			r = r.Clone(r.Context())
			r.URL.Path = "/api" + r.URL.Path
			if r.URL.RawPath != "" {
				r.URL.RawPath = "/api" + r.URL.RawPath
			}
		}
		serve.ServeHTTP(w, r)
	})
	h.app.handler = mux

	google := func(a answer, status int) {
		t.Helper()
		e, _ := a.json["error"].(map[string]any)
		if a.status != status || e == nil || e["code"] != float64(status) {
			t.Fatalf("got %d %s", a.status, a.body)
		}
	}
	google(h.call("GET", "/calendar/v3/lists/a", ""), 401)
	h.call("GET", "/api/orders", "").expect(t, 401, "unauthenticated")
	h.signIn("ada@example.com")
	if a := h.call("GET", "/calendar/v3/lists/a%2Fb@example.com", ""); a.json["id"] != "a/b@example.com" {
		t.Fatalf("%d %s", a.status, a.body)
	}
	google(h.call("GET", "/calendar/v3/nothing", ""), 404)
	if a := h.call("GET", "/orders-app/api/session", ""); a.json["name"] != "Ada" {
		t.Fatalf("%d %s", a.status, a.body)
	}
	if a := h.call("GET", "/orders-app/app.js", ""); a.body != "console.log(1)" {
		t.Fatalf("%d %s", a.status, a.body)
	}
	body := `{"number":"O-9","customer":"x"}`
	h.call("POST", "/api/orders", body, "Idempotency-Key", "m1", "Origin", "https://evil.example.com").expect(t, 403, "forbidden")
	h.call("POST", "/api/orders", body, "Idempotency-Key", "m1", "Origin", "https://orders.example.com").expect(t, 201, "")
}
