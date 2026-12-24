package klartest

import (
	"database/sql"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type user struct{}

func (*user) Can(string) bool   { return true }
func (*user) AuditName() string { return "Ada" }

func open(t *testing.T) *klar.App[*user] {
	app, err := klar.Open(klar.Config[*user]{
		Name: "orders", Database: filepath.Join(t.TempDir(), "o.sqlite"),
		Migrations: []klar.Migration{{Version: 1, Name: "orders", SQL: `
CREATE TABLE customers(id INTEGER PRIMARY KEY, name TEXT);
CREATE TABLE codes(code TEXT, label TEXT);
CREATE TABLE orders(id INTEGER PRIMARY KEY, number TEXT, customer INTEGER, note TEXT, code TEXT);
CREATE INDEX orders_number ON orders(number);`}},
		LoadUser:    func(klar.DB, int64) (*user, error) { return &user{}, nil },
		Credentials: func(klar.DB, string) (int64, string, error) { return 0, "", sql.ErrNoRows },
		Session:     func(*klar.Ctx[*user]) (any, error) { return nil, nil },
		// A wrapper that passes on a copy of the request must not hide the route.
		Wrap: func(app http.Handler) http.Handler {
			return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { app.ServeHTTP(w, r.WithContext(r.Context())) })
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { app.Close() })
	app.Route("GET /api/orders", klar.Public, func(c *klar.Ctx[*user]) (any, error) {
		l := klar.List{Columns: "o.id, c.name", From: "orders o", Joins: "LEFT JOIN customers AS c ON c.id=o.customer",
			Sorts: map[string]string{"number": "o.number", "note": "o.note"}, Sort: "number", Key: "o.id"}
		if c.Param("code") != "" {
			l.From += " JOIN codes k ON k.code=o.code"
		}
		if c.Param("sub") != "" {
			l.From = "(SELECT * FROM orders WHERE note<>'') o"
		}
		if q := c.Param("note"); q != "" {
			l.Where("o.note = ?", q)
		}
		return c.Page(&l, func(rows *sql.Rows) (any, error) { return nil, nil })
	})
	app.Route("GET /api/orders/{id}", klar.Public, func(c *klar.Ctx[*user]) (any, error) { return nil, c.NotFound() })
	app.Route("GET /api/secret", klar.SignedIn, func(c *klar.Ctx[*user]) (any, error) { return nil, nil })
	for i := 0; i < 3; i++ {
		if _, err := app.DB().Exec(`INSERT INTO orders(number,customer,note) VALUES('a',1,'x')`); err != nil {
			t.Fatal(err)
		}
	}
	return app
}

func TestHits(t *testing.T) {
	app := open(t)
	var hits Hits
	s := hits.Wrap(app)
	for _, path := range []string{"/api/orders?pageSize=1", "/api/orders/7", "/api/secret", "/api/lost", "/"} {
		s.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest("GET", path, nil))
	}
	// The record and the secret were refused, so nothing has shown that they work.
	want := "GET /api/health,POST /api/session,GET /api/session,DELETE /api/session,GET /api/orders/{id},GET /api/secret"
	if got := strings.Join(hits.Missed(app.Routes()), ","); got != want {
		t.Fatalf("missed %s", got)
	}
}

func TestScans(t *testing.T) {
	app := open(t)
	var hits Hits
	for path, want := range map[string]string{
		"/api/orders":           "",       // the count and the page follow an index
		"/api/orders?sort=note": "orders", // no index on note: the whole table, then a sort
		"/api/orders?note=x":    "orders",
		"/api/orders?code=1":    "codes,orders", // an index made for one query reads its table whole
		"/api/orders?sub=1":     "orders",
	} {
		got, err := Scans(hits.Wrap(app), httptest.NewRequest("GET", path, nil))
		if err != nil || strings.Join(got, ",") != want {
			t.Errorf("%s: %v %v, want %q", path, got, err, want)
		}
	}
	if len(hits.Missed(app.Routes())) != 6 {
		t.Error("Scans through Hits.Wrap did not count")
	}
	for path, want := range map[string]string{"/api/orders/7": "answered 404", "/api/health": "ran no klar.List", "/api/orders?sort=x": "answered 422"} {
		if _, err := Scans(app, httptest.NewRequest("GET", path, nil)); err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("%s: %v", path, err)
		}
	}
}
