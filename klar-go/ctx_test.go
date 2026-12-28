package klar

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"path/filepath"
	"strings"
	"testing"
)

// reopen makes another App on the harness's database with a changed Config.
func (h *harness) reopen(change func(*Config[*user])) {
	h.t.Helper()
	cfg := h.app.cfg
	change(&cfg)
	app, err := Open(cfg)
	if err != nil {
		h.t.Fatal(err)
	}
	h.t.Cleanup(func() { app.Close() })
	h.app = app
}

func TestWrap(t *testing.T) {
	h := newHarness(t)
	calls := 0
	var app *App[*user] // as the comment on Config.Wrap shows: set by the time a request comes
	h.reopen(func(cfg *Config[*user]) {
		cfg.Wrap = func(next http.Handler) http.Handler {
			calls++
			mux := http.NewServeMux()
			mux.HandleFunc("/v1/ping", func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, "pong") })
			mux.HandleFunc("/v1/orders", func(w http.ResponseWriter, r *http.Request) {
				var n int
				err := app.DB().QueryRowContext(r.Context(), "SELECT count(*) FROM orders").Scan(&n)
				fmt.Fprint(w, n >= 0, err)
			})
			mux.Handle("/", next)
			return mux
		}
	})
	app = h.app
	if a := h.call("GET", "/v1/orders", ""); a.body != "true <nil>" {
		t.Fatalf("the database in the wrapper: %d %s", a.status, a.body)
	}
	if a := h.call("GET", "/v1/ping", ""); a.body != "pong" || a.header.Get("X-Frame-Options") != "" {
		t.Fatalf("ServeHTTP: %d %s", a.status, a.body)
	}
	if a := h.call("GET", "/api/health", ""); a.json["app"] != "orders" {
		t.Fatalf("the App behind it: %s", a.body)
	}
	// Serve runs the same handler.
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() { done <- h.app.Serve(l) }()
	res, err := http.Get("http://" + l.Addr().String() + "/v1/ping")
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	l.Close()
	<-done
	if res.StatusCode != 200 || calls != 1 {
		t.Fatalf("Serve: %d, Wrap called %d times", res.StatusCode, calls)
	}
	cfg := h.app.cfg
	cfg.Wrap = func(http.Handler) http.Handler { return nil }
	if _, err = Open(cfg); err == nil || !strings.Contains(err.Error(), "Config.Wrap") {
		t.Fatalf("a nil handler: %v", err)
	}
}

func TestLanguage(t *testing.T) {
	h := newHarness(t)
	h.reopen(func(*Config[*user]) {}) // without the routes of the harness
	h.app.ServePreferences(nil)
	h.exec(`INSERT INTO klar_preferences(user_id,json) VALUES(2,'{"locale":"nb"}'),(3,'{"locale":"de"}')`)
	h.app.Route("GET /api/hello", SignedIn, func(c *Ctx[*user]) (any, error) { return c.Say("Hello", "Hei"), nil })
	h.app.Route("GET /api/open", Anyone, func(c *Ctx[*user]) (any, error) { return c.Say("Hello", "Hei"), nil })
	h.app.Route("GET /api/admin", "order.delete", func(c *Ctx[*user]) (any, error) { return nil, nil })
	h.app.Route("GET /api/broken", SignedIn, func(c *Ctx[*user]) (any, error) { return nil, errors.New("x") })
	h.app.Query("POST /api/switch", SignedIn, func(c *Ctx[*user]) (any, error) {
		err := c.SignIn(1)
		return c.Say("Hello", "Hei"), err
	})
	check := func(a answer, status int, lang, text string) {
		t.Helper()
		if a.status != status || a.header.Get("Content-Language") != lang || !strings.Contains(a.body, text) {
			t.Fatalf("got %d %q %s, want %d %q %s", a.status, a.header.Get("Content-Language"), a.body, status, lang, text)
		}
	}
	// Before the user is known the header decides.
	check(h.call("GET", "/api/hello", "", "Accept-Language", "en"), 401, "en", "Sign in to continue")
	check(h.call("GET", "/api/hello", "", "Accept-Language", "nb-NO,en"), 401, "nb", "Logg inn")
	check(h.call("GET", "/api/nothing", "", "Accept-Language", "nb"), 404, "nb", "Ruten finnes ikke")
	// The sign-in answers in the new user's language.
	check(h.call("POST", "/api/session", `{"email":"carl@example.com","password":"secret"}`, "Accept-Language", "en"), 200, "nb", "Carl")
	check(h.call("GET", "/api/hello", "", "Accept-Language", "en-GB"), 200, "nb", "Hei")
	check(h.call("GET", "/api/open", "", "Accept-Language", "en-GB"), 200, "nb", "Hei")
	check(h.call("GET", "/api/admin", "", "Accept-Language", "en"), 403, "nb", "Rollen din")
	check(h.call("GET", "/api/broken", "", "Accept-Language", "en"), 500, "nb", "Tjeneren")
	check(h.call("GET", "/api/health", "", "Accept-Language", "en"), 200, "en", "orders") // Public reads no session
	// No choice and an unknown language leave it to the header.
	check(h.call("POST", "/api/switch", `{}`, "Accept-Language", "en"), 200, "en", "Hello")
	h.cookie = nil
	h.signIn("vera@example.com")
	check(h.call("GET", "/api/hello", "", "Accept-Language", "nb"), 200, "nb", "Hei")
	h.cookie.Value = "wrong"
	check(h.call("GET", "/api/open", "", "Accept-Language", "en"), 200, "en", "Hello")
}

func TestProblemExtra(t *testing.T) {
	h := newHarness(t)
	h.app.Route("GET /api/clash", Public, func(c *Ctx[*user]) (any, error) {
		p := c.Fail(409, "roomBusy", "Taken.", "Opptatt.")
		p.Current = map[string]int{"revision": 4}
		p.Extra = map[string]any{"alternatives": []string{"B2", "C3"}, "changedFields": []string{"room"}}
		if name := c.Param("name"); name != "" {
			p.Extra[name] = 1
		}
		return nil, p
	})
	a := h.call("GET", "/api/clash", "")
	want := `{"code":"roomBusy","message":"Taken.","fields":{},"current":{"revision":4},"alternatives":["B2","C3"],"changedFields":["room"]}`
	if a.status != 409 || strings.TrimSpace(a.body) != want {
		t.Fatalf("%d %s", a.status, a.body)
	}
	for _, name := range []string{"code", "message", "fields", "current"} {
		h.call("GET", "/api/clash?name="+name, "").expect(t, 500, "internal")
	}
	// Without Extra the body is what it was, and a value marshals as a pointer does.
	b, err := json.Marshal(Problem{Status: 409, Code: "a", Message: "b"})
	if err != nil || string(b) != `{"code":"a","message":"b","fields":null}` {
		t.Fatalf("%s %v", b, err)
	}
	h.reopen(func(cfg *Config[*user]) {
		cfg.ErrorBody = func(_ *http.Request, p *Problem) any { return map[string]any{"error": p.Code, "more": p.Extra["n"]} }
	})
	h.app.Route("GET /api/clash", Public, func(c *Ctx[*user]) (any, error) {
		return nil, &Problem{Status: 409, Code: "x", Extra: map[string]any{"n": 7}}
	})
	if a = h.call("GET", "/api/clash", ""); a.status != 409 || strings.TrimSpace(a.body) != `{"error":"x","more":7}` {
		t.Fatalf("ErrorBody: %d %s", a.status, a.body)
	}
}

func panicOf(f func()) (text string) {
	defer func() {
		if p := recover(); p != nil {
			text = fmt.Sprint(p)
		}
	}()
	f()
	return ""
}

func TestNoAudit(t *testing.T) {
	h := newHarness(t)
	draft := func(c *Ctx[*user]) (any, error) {
		c.NoAudit()
		if c.R.Header.Get("X-Audit") != "" {
			if err := c.Audit("order.draft", "order", 1, "Draft", nil); err != nil {
				return nil, err
			}
		}
		_, err := c.DB.Exec(`UPDATE orders SET customer=customer||'!' WHERE id=1`)
		return nil, err
	}
	h.app.Route("PUT /api/draft", SignedIn, draft)
	h.app.Route("GET /api/draft", SignedIn, draft)
	h.signIn("carl@example.com")
	rows := h.count(`SELECT count(*) FROM klar_audit`)
	h.call("PUT", "/api/draft", `{}`, "Idempotency-Key", "d1").expect(t, 200, "")
	if n := h.count(`SELECT count(*) FROM klar_audit`); n != rows || h.count(`SELECT count(*) FROM orders WHERE customer LIKE '%!'`) != 1 {
		t.Fatalf("%d audit rows for a draft", n-rows)
	}
	h.call("PUT", "/api/draft", `{}`, "Idempotency-Key", "d2", "X-Audit", "1").expect(t, 200, "")
	if h.count(`SELECT count(*) FROM klar_audit WHERE action='order.draft'`) != 1 {
		t.Fatal("NoAudit held back the handler's own row")
	}
	if p := panicOf(func() { h.call("GET", "/api/draft", "") }); !strings.Contains(p, "NoAudit is only for a change") {
		t.Fatalf("on a GET: %q", p)
	}
	rows = h.count(`SELECT count(*) FROM klar_audit`)
	if err := h.app.Run(Job{}, func(c *Ctx[*user]) (any, error) {
		c.NoAudit()
		_, err := c.DB.Exec(`UPDATE orders SET customer='x' WHERE id=2`)
		return nil, err
	}); err != nil || h.count(`SELECT count(*) FROM klar_audit`) != rows {
		t.Fatalf("a Run: %v", err)
	}
}

func TestNoReplay(t *testing.T) {
	h := newHarness(t)
	made := 0
	create := func(c *Ctx[*user]) (any, error) {
		c.NoReplay()
		made++
		return map[string]string{"secret": "s3cr3t-value"}, nil
	}
	h.app.Route("POST /api/keys", SignedIn, create)
	h.app.Route("GET /api/keys", SignedIn, create)
	h.signIn("carl@example.com")
	a := h.call("POST", "/api/keys", `{"name":"ci"}`, "Idempotency-Key", "k1")
	if a.status != 200 || a.json["secret"] != "s3cr3t-value" {
		t.Fatalf("the first answer: %d %s", a.status, a.body)
	}
	if h.count(`SELECT count(*) FROM klar_idempotency WHERE body LIKE '%s3cr3t%'`) != 0 || h.count(`SELECT count(*) FROM klar_audit WHERE detail||summary LIKE '%s3cr3t%'`) != 0 ||
		h.count(`SELECT count(*) FROM klar_idempotency WHERE key='k1'`) != 1 {
		t.Fatal("the secret is in the database, or the key is not")
	}
	a = h.call("POST", "/api/keys", `{"name":"ci"}`, "Idempotency-Key", "k1", "Accept-Language", "nb")
	a.expect(t, 409, "alreadyDone")
	if made != 1 || !strings.Contains(a.body, "allerede") {
		t.Fatalf("made %d times: %s", made, a.body)
	}
	h.call("POST", "/api/keys", `{"name":"other"}`, "Idempotency-Key", "k1").expect(t, 422, "idempotencyKeyReused")
	if p := panicOf(func() { h.call("GET", "/api/keys", "") }); !strings.Contains(p, "NoReplay is only for a change") {
		t.Fatalf("on a GET: %q", p)
	}
	// A job that already ran is still nil.
	for i := 0; i < 2; i++ {
		if err := h.app.Run(Job{Key: "j"}, create); err != nil {
			t.Fatalf("run %d: %v", i, err)
		}
	}
	if made != 2 {
		t.Fatalf("the job ran %d times", made-1)
	}
}

func TestWithQuery(t *testing.T) {
	h := newHarness(t)
	list := func(c *Ctx[*user]) (List, error) {
		l := List{Columns: "id,number,customer,status", From: "orders", Sorts: map[string]string{"number": "number"}, Sort: "number", Key: "id"}
		l.Search(c.Param("q"), "customer")
		status, err := c.Values("status", "open", "closed")
		In(&l, "status", status)
		return l, err
	}
	h.app.Route("GET /api/views/{view}", SignedIn, func(c *Ctx[*user]) (any, error) {
		q, _ := url.ParseQuery(c.R.Header.Get("X-Stored"))
		stored := c.WithQuery(q)
		if stored.R.PathValue("view") != "mine" || stored.R.Pattern != c.R.Pattern || stored.User != c.User || stored.lang != c.lang {
			return nil, errors.New("the copy lost something of the request")
		}
		l, err := list(stored)
		if err != nil && c.Param("skip") == "" {
			return nil, err
		}
		if err != nil { // the bad stored view does not stop the request's own reading
			l, err = list(c)
			if err != nil {
				return nil, err
			}
			return c.Page(&l, scanOrder)
		}
		var numbers []string
		total, err := stored.All(&l, 10, func(rows *sql.Rows) error {
			o, err := scanOrder(rows)
			numbers = append(numbers, o.(order).Number)
			return err
		})
		return map[string]any{"total": total, "numbers": strings.Join(numbers, " "), "own": c.Param("q")}, err
	})
	h.signIn("carl@example.com")
	a := h.call("GET", "/api/views/mine?q=Nordlys&dir=asc", "", "X-Stored", "q=r&dir=desc")
	if a.json["numbers"] != "O-4 O-3 O-2 O-1" || a.json["total"] != 4.0 || a.json["own"] != "Nordlys" {
		t.Fatalf("%d %s", a.status, a.body)
	}
	h.call("GET", "/api/views/mine", "", "X-Stored", "status=lost").expect(t, 422, "validation")
	if a = h.call("GET", "/api/views/mine?skip=1&q=Nordlys", "", "X-Stored", "status=lost"); a.status != 200 || a.json["total"] != 1.0 {
		t.Fatalf("its errors are its own: %d %s", a.status, a.body)
	}
}

func TestInlineFile(t *testing.T) {
	h := newHarness(t)
	h.app.Route("GET /api/file", Public, func(c *Ctx[*user]) (any, error) {
		return File{Name: "a.bin", Type: c.R.Header.Get("X-Type"), Body: []byte("x"), Inline: c.Param("inline") != ""}, nil
	})
	for kind, how := range map[string]string{
		"image/png": "inline", "application/pdf": "inline", "text/plain; charset=utf-8": "inline", "IMAGE/JPEG": "inline",
		"text/html": "attachment", "image/svg+xml": "attachment", "application/xhtml+xml": "attachment", "text/xml": "attachment", "": "attachment", "text/plain, text/html": "attachment",
	} {
		if a := h.call("GET", "/api/file?inline=1", "", "X-Type", kind); a.header.Get("Content-Disposition") != how+"; filename=a.bin" || a.header.Get("X-Content-Type-Options") != "nosniff" {
			t.Errorf("%q: %v", kind, a.header)
		}
		if a := h.call("GET", "/api/file", "", "X-Type", kind); !strings.HasPrefix(a.header.Get("Content-Disposition"), "attachment") {
			t.Errorf("%q without Inline: %v", kind, a.header)
		}
	}
}

func TestEmptyBody(t *testing.T) {
	h := newHarness(t)
	h.app.Route("POST /api/orders/{id}/close", "order.write", func(c *Ctx[*user]) (any, error) {
		_, err := c.DB.Exec(`UPDATE orders SET status='closed' WHERE id=?`, c.R.PathValue("id"))
		return map[string]bool{"closed": true}, err
	})
	h.signIn("carl@example.com")
	h.call("POST", "/api/orders/1/close", "", "Origin", "https://evil.test", "Idempotency-Key", "e1").expect(t, 403, "forbidden")
	h.call("POST", "/api/orders/1/close", "", "Origin", "null", "Idempotency-Key", "e1").expect(t, 403, "forbidden")
	h.call("POST", "/api/orders/1/close", "").expect(t, 400, "idempotencyKeyRequired")
	if h.count(`SELECT count(*) FROM orders WHERE status='closed'`) != 0 {
		t.Fatal("a refused request changed the order")
	}
	h.call("POST", "/api/orders/1/close", "", "Idempotency-Key", "e1").expect(t, 200, "")
	h.call("POST", "/api/orders/1/close", "x", "Content-Type", "text/plain", "Idempotency-Key", "e2").expect(t, 415, "unsupportedMedia")
	h.call("POST", "/api/orders", "", "Idempotency-Key", "e3").expect(t, 400, "badRequest") // it needs input
}

// An application's own sign-in gets the row of the package's, once.
func TestSignInAudit(t *testing.T) {
	h := newHarness(t)
	row := func(c *Ctx[*user]) error { return c.Audit("auth.login", "user", 2, "Carl came in", nil) }
	h.app.Route("POST /api/login/{how}", Anyone, func(c *Ctx[*user]) (any, error) {
		how := c.R.PathValue("how")
		if how == "before" {
			if err := row(c); err != nil {
				return nil, err
			}
		}
		if err := c.SignIn(2); err != nil {
			return nil, err
		}
		switch how {
		case "after":
			return nil, row(c)
		case "switch":
			return nil, c.Audit("auth.switch", "user", "2", "Ada switched to Carl", nil)
		case "about":
			return nil, c.Audit("auth.unlock", "user", 3, "Vera unlocked", nil)
		case "other":
			return nil, c.Audit("user.invite", "user", 2, "Invitation taken", nil)
		}
		return nil, nil
	})
	h.app.Query("POST /api/quick", Public, func(c *Ctx[*user]) (any, error) { return nil, c.SignIn(2) })
	rows := func() string {
		t.Helper()
		var s sql.NullString
		if err := h.app.DB().QueryRow(`SELECT group_concat(action||':'||COALESCE(user_id,0)||':'||summary, '; ') FROM (SELECT * FROM klar_audit ORDER BY id)`).Scan(&s); err != nil {
			t.Fatal(err)
		}
		h.app.DB().Exec(`DELETE FROM klar_audit`)
		h.cookie = nil
		return s.String
	}
	for _, c := range [][2]string{
		{"/api/login/plain", "auth.login:2:Carl signed in; request.write:2:POST /api/login/plain"},
		{"/api/login/other", "auth.login:2:Carl signed in; user.invite:2:Invitation taken"},
		{"/api/login/after", "auth.login:2:Carl came in"},
		{"/api/login/switch", "auth.switch:2:Ada switched to Carl"},
		{"/api/login/about", "auth.login:2:Carl signed in; auth.unlock:2:Vera unlocked"},
		{"/api/login/before", "auth.login:0:Carl came in"},
		{"/api/quick", "auth.login:2:Carl signed in"},
	} {
		h.call("POST", c[0], "").expect(t, 200, "")
		if got := rows(); got != c[1] {
			t.Errorf("%s: %s, want %s", c[0], got, c[1])
		}
	}
	h.signIn("carl@example.com")
	if got := rows(); got != "auth.login:2:Carl signed in" {
		t.Errorf("POST /api/session: %s", got)
	}
}

// The statement a change keeps for an Exec behaves as a new one each time.
func TestExecIsPreparedOnce(t *testing.T) {
	h := newHarness(t)
	err := h.app.Run(Job{}, func(c *Ctx[*user]) (any, error) {
		for i := 0; i < 200; i++ {
			if _, err := c.DB.Exec(`INSERT INTO orders(number,customer) VALUES(?,?)`, fmt.Sprint("N-", i), "Bulk"); err != nil {
				return nil, err
			}
			// More texts than are kept.
			if _, err := c.DB.Exec(fmt.Sprintf(`UPDATE orders SET status='s%d' WHERE number=?`, i), fmt.Sprint("N-", i)); err != nil {
				return nil, err
			}
		}
		if n := len(c.DB.(*changeTx).stmts); n != maxStmts {
			return nil, fmt.Errorf("%d statements kept", n)
		}
		if _, err := c.DB.Exec(`INSERT INTO nothing VALUES(1)`); err == nil || !strings.Contains(err.Error(), "nothing") {
			return nil, fmt.Errorf("a wrong text: %v", err)
		}
		// A failed Exec leaves its statement fit for use; a changed table is seen.
		for _, id := range []any{1, 9001} {
			_, err := c.DB.Exec(`INSERT INTO orders(id,number,customer) VALUES(?,'D','D')`, id)
			if (err != nil) != (id == 1) {
				return nil, fmt.Errorf("id %v: %v", id, err)
			}
		}
		if _, err := c.DB.Exec(`ALTER TABLE orders ADD COLUMN note TEXT DEFAULT 'n'; CREATE TABLE two(a)`); err != nil {
			return nil, err
		}
		_, err := c.DB.Exec(`INSERT INTO orders(number,customer) VALUES(?,?)`, "last", "Bulk")
		return nil, err
	})
	if err != nil {
		t.Fatal(err)
	}
	if n := h.count(`SELECT count(*) FROM orders WHERE customer='Bulk' AND note='n' AND (number='last' OR status='s'||substr(number,3))`); n != 201 {
		t.Fatalf("%d rows", n)
	}
	h.count(`SELECT count(*) FROM two`)
}

func TestPoolSettings(t *testing.T) {
	h := newHarness(t)
	if n := h.count(`PRAGMA cache_size`); n != -32768 {
		t.Fatalf("cache_size %d", n)
	}
	var open []*sql.Tx
	for i := 0; i < 4; i++ {
		tx, err := h.app.DB().BeginTx(t.Context(), &sql.TxOptions{ReadOnly: true})
		if err != nil {
			t.Fatal(err)
		}
		open = append(open, tx)
	}
	for _, tx := range open {
		tx.Rollback()
	}
	if s := h.app.DB().Stats(); s.Idle != 4 || s.MaxIdleClosed != 0 {
		t.Fatalf("%+v", s)
	}
}

// BenchmarkBulkChange is 5 000 equal Execs in one Run.
func BenchmarkBulkChange(b *testing.B) {
	app, err := Open(Config[*user]{
		Name: "b", Database: filepath.Join(b.TempDir(), "b.sqlite"), Migrations: testMigrations,
		LoadUser:    func(DB, int64) (*user, error) { return nil, sql.ErrNoRows },
		Credentials: func(DB, string) (int64, string, error) { return 0, "", sql.ErrNoRows },
		Session:     func(*Ctx[*user]) (any, error) { return nil, nil },
	})
	if err != nil {
		b.Fatal(err)
	}
	defer app.Close()
	for _, way := range []string{"plain", "kept"} {
		b.Run(way, func(b *testing.B) {
			for b.Loop() {
				if err := app.Run(Job{}, func(c *Ctx[*user]) (any, error) {
					db := c.DB
					if way == "plain" {
						db = c.DB.(*changeTx).Tx
					}
					for i := 0; i < 5000; i++ {
						if _, err := db.Exec(`INSERT INTO orders(number,customer) VALUES(?,?)`, "N", "Bulk"); err != nil {
							return nil, err
						}
					}
					return nil, nil
				}); err != nil {
					b.Fatal(err)
				}
			}
		})
	}
}
