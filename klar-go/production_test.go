package klar

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"testing/fstest"
	"time"
)

func TestSQLiteURIWithSpecialCharsPreservesPragmas(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "app#2?v=1%test")
	dbPath := filepath.Join(dir, "klar.sqlite")
	db, err := openDB(dbPath)
	if err != nil {
		t.Fatalf("openDB(%q): %v", dbPath, err)
	}
	defer db.Close()

	var fk int
	if err := db.QueryRow(`PRAGMA foreign_keys`).Scan(&fk); err != nil || fk != 1 {
		t.Fatalf("expected foreign_keys=1, got %d err=%v", fk, err)
	}
	var mode string
	if err := db.QueryRow(`PRAGMA journal_mode`).Scan(&mode); err != nil || strings.ToLower(mode) != "wal" {
		t.Fatalf("expected journal_mode=wal, got %q err=%v", mode, err)
	}
}

func TestCookieSecureHSTSHealthzAndStatic405(t *testing.T) {
	PasswordRounds = 10
	clk := NewClock(time.Date(2026, 12, 18, 10, 0, 0, 0, time.UTC))
	dbPath := filepath.Join(t.TempDir(), "app.sqlite")
	app, err := Open(Config[*user]{
		Name:         "prodtest",
		Database:     dbPath,
		CookieSecure: true,
		Files: fstest.MapFS{
			"index.html": {Data: []byte("<html><body>ok</body></html>")},
		},
		Migrations: testMigrations,
		Now:        clk.Now,
		LoadUser: func(db DB, id int64) (*user, error) {
			var u user
			err := db.QueryRow(`SELECT id, name, role FROM users WHERE id=?`, id).Scan(&u.ID, &u.Name, &u.Role)
			return &u, err
		},
		Credentials: func(db DB, email string) (int64, string, error) {
			var id int64
			var hash string
			err := db.QueryRow(`SELECT id, password_hash FROM users WHERE email=?`, email).Scan(&id, &hash)
			return id, hash, err
		},
		Session: func(c *Ctx[*user]) (any, error) { return c.User, nil },
	})
	if err != nil {
		t.Fatal(err)
	}
	defer app.Close()
	if _, err := app.db.Exec(`INSERT INTO users(id,email,name,role,password_hash) VALUES(1,'a@b.no','Alice','admin',?)`, HashPassword("secret")); err != nil {
		t.Fatal(err)
	}

	// Sign in over plain HTTP (proxy terminated TLS) -> Cookie must have Secure=true and HSTS header set.
	req := httptest.NewRequest(http.MethodPost, "/api/session", strings.NewReader(`{"email":"a@b.no","password":"secret"}`))
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	app.ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Fatalf("signIn status=%d body=%s", rec.Code, rec.Body.String())
	}
	if hsts := rec.Header().Get("Strict-Transport-Security"); !strings.Contains(hsts, "max-age=") {
		t.Fatalf("expected HSTS header, got %q", hsts)
	}
	var gotSecure bool
	for _, c := range rec.Result().Cookies() {
		if c.Name == "prodtest_session" && c.Secure {
			gotSecure = true
		}
	}
	if !gotSecure {
		t.Fatal("expected session cookie Secure=true when Config.CookieSecure is enabled")
	}

	// /healthz and /readyz answer JSON directly (not SPA HTML).
	for _, path := range []string{"/healthz", "/readyz"} {
		hr := httptest.NewRecorder()
		app.ServeHTTP(hr, httptest.NewRequest(http.MethodGet, path, nil))
		if hr.Code != 200 || !strings.Contains(hr.Header().Get("Content-Type"), "application/json") {
			t.Fatalf("%s: expected 200 JSON, got %d %q %s", path, hr.Code, hr.Header().Get("Content-Type"), hr.Body.String())
		}
	}

	// POST to static file returns 405 Method Not Allowed.
	pr := httptest.NewRecorder()
	app.ServeHTTP(pr, httptest.NewRequest(http.MethodPost, "/index.html", nil))
	if pr.Code != http.StatusMethodNotAllowed {
		t.Fatalf("expected 405 on POST /index.html, got %d", pr.Code)
	}
}

func TestThrottleBoundedAndIPRateLimit(t *testing.T) {
	h := newHarness(t)
	now := h.now

	// Flood distinct emails beyond maxThrottleEntries -> map size stays capped.
	for i := 0; i < maxThrottleEntries+100; i++ {
		h.app.recordFailure(fmt.Sprintf("spray%d@example.com", i), "", now)
	}
	h.app.mu.Lock()
	count := len(h.app.failures)
	h.app.mu.Unlock()
	if count > maxThrottleEntries {
		t.Fatalf("expected failure map capped at %d, got %d", maxThrottleEntries, count)
	}

	// IP rate limit trips even across distinct victim emails.
	for i := 0; i < ipFailuresAllowed; i++ {
		res := h.call("POST", "/api/session", fmt.Sprintf(`{"email":"u%d@example.com","password":"wrong"}`, i))
		res.expect(t, 401, "badCredentials")
	}
	res := h.call("POST", "/api/session", `{"email":"fresh@example.com","password":"wrong"}`)
	res.expect(t, 429, "tooManyAttempts")
}

func TestIdempotencyIncludesQueryStrictJSONOverflowAndDisposition(t *testing.T) {
	h := newHarness(t)
	h.app.Route("POST /api/mode", SignedIn, func(c *Ctx[*user]) (any, error) {
		return map[string]string{"mode": c.Param("mode")}, nil
	})
	h.app.Route("GET /api/xssfile", Public, func(c *Ctx[*user]) (any, error) {
		return File{Name: "../../bad\r\nname.txt", Type: "text/plain", Body: []byte("ok")}, nil
	})
	h.app.Route("GET /api/items", Public, func(c *Ctx[*user]) (any, error) {
		l := List{Columns: "id, number, customer, status", From: "orders", Sorts: map[string]string{"id": "id"}, Sort: "id", Key: "id"}
		return c.Page(&l, scanOrder)
	})
	h.signIn("ada@example.com")

	// Trailing JSON brace rejected as 400.
	bad := h.call("POST", "/api/orders", `{"number":"1","customer":"A"}}`, "Idempotency-Key", "k-brace")
	bad.expect(t, 400, "badRequest")

	// Idempotency key reused with different RawQuery rejected as 422.
	ok := h.call("POST", "/api/mode?mode=dry", `{}`, "Idempotency-Key", "k-query")
	ok.expect(t, 200, "")
	diff := h.call("POST", "/api/mode?mode=commit", `{}`, "Idempotency-Key", "k-query")
	diff.expect(t, 422, "idempotencyKeyReused")

	// Sanitized Content-Disposition still retains attachment.
	rec := httptest.NewRecorder()
	h.app.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/xssfile", nil))
	cd := rec.Header().Get("Content-Disposition")
	if !strings.HasPrefix(cd, "attachment;") || strings.ContainsAny(cd, "\r\n") {
		t.Fatalf("unsafe Content-Disposition: %q", cd)
	}

	// Huge page query overflows safely -> 422, not page 1.
	over := h.call("GET", "/api/items?page=999999999999999999&pageSize=25", "")
	over.expect(t, 422, "validation")
}

func TestResourcePointerIDAndToDetailDTO(t *testing.T) {
	h := newHarness(t)
	if _, err := h.app.DB().Exec(`CREATE TABLE notes(id INTEGER PRIMARY KEY, version INTEGER NOT NULL DEFAULT 1, ref_id INTEGER, title TEXT NOT NULL, secret TEXT NOT NULL DEFAULT 'shh')`); err != nil {
		t.Fatal(err)
	}
	type refTag struct{}
	type note struct {
		RefID  *ID[refTag] `klar:"refId" json:"refId"`
		Title  string      `klar:"title,required" json:"title"`
		Secret string      `klar:"secret,hidden" json:"-"`
	}
	spec, err := NewResource[note]("notes", "/api/notes", TraitVersioned)
	if err != nil {
		t.Fatal(err)
	}
	if err := MountResource(h.app, spec, ResourceOptions[*user, note]{ReadPermission: Public, WritePermission: Anyone}); err != nil {
		t.Fatal(err)
	}
	c := spec.Contract()
	if len(c.Fields) != 2 || c.Fields[0].Type != "id" {
		t.Fatalf("expected pointer klar.ID contract type=id without hidden field, got %+v", c.Fields)
	}
	if _, err := h.app.DB().Exec(`INSERT INTO notes(id, ref_id, title, secret) VALUES(1, 42, 'Hello', 'topsecret')`); err != nil {
		t.Fatal(err)
	}
	h.call("GET", "/api/notes/1", "").expect(t, 200, "")

	meta, val, err := spec.loadByID(h.app.DB(), 1, 0, false)
	if err != nil {
		t.Fatal(err)
	}
	dto := spec.ToDetailDTO(meta, val)
	raw, _ := json.Marshal(dto)
	if strings.Contains(string(raw), "topsecret") || !strings.Contains(string(raw), `"refId":42`) {
		t.Fatalf("unexpected ToDetailDTO output: %s", raw)
	}
}

func TestSearchNFDCSVProblemWebhookSSRFAndOutboxBackoff(t *testing.T) {
	if got := SanitizeFTSQuery("ba\u030at"); got != "\"ba\u030at\"*" {
		t.Fatalf("expected decomposed NFD token kept whole, got %q", got)
	}
	if _, err := ParseCSVImport(strings.NewReader(""), 10, nil); err == nil {
		t.Fatal("expected error")
	} else {
		var p *Problem
		if !errors.As(err, &p) || p.Status != 422 {
			t.Fatalf("expected 422 *Problem on empty CSV, got %T %v", err, err)
		}
	}

	h := newHarness(t)
	app := h.app
	clk := NewClock(time.Date(2026, 12, 18, 12, 0, 0, 0, time.UTC))
	app.cfg.Now = clk.Now

	outbox, err := app.EnableOutbox("order.write")
	if err != nil {
		t.Fatal(err)
	}
	for _, badURL := range []string{
		"http://127.0.0.1:8080/hook",
		"http://localhost/hook",
		"http://169.254.169.254/latest/meta-data/",
		"http://10.0.0.1/hook",
		"https://user:pass@example.com/hook",
	} {
		if _, err := outbox.QueueWebhook(app.DB(), 0, badURL, "evt", nil); err == nil {
			t.Fatalf("expected SSRF rejection for %q", badURL)
		}
	}

	outbox.MaxAttempts = 3
	outbox.SetSenderContext(func(ctx context.Context, item OutboxItem) error {
		return errors.New("boom")
	})
	id, err := outbox.QueueEmail(app.DB(), 0, "user@example.com", "Hi", "Body")
	if err != nil {
		t.Fatal(err)
	}

	// Attempt 1 fails -> scheduled for backoff retry (stays pending with locked_until).
	sent, failed, err := outbox.DeliverPending(context.Background(), 10)
	if err != nil || sent != 0 || failed != 0 {
		t.Fatalf("attempt 1: sent=%d failed=%d err=%v", sent, failed, err)
	}
	// Too early before backoff expires -> 0 picked up.
	sent, failed, err = outbox.DeliverPending(context.Background(), 10)
	if err != nil || sent != 0 || failed != 0 {
		t.Fatalf("before backoff: sent=%d failed=%d err=%v", sent, failed, err)
	}
	clk.Advance(time.Minute)
	_, failed, err = outbox.DeliverPending(context.Background(), 10)
	if err != nil || failed != 0 {
		t.Fatalf("attempt 2: failed=%d err=%v", failed, err)
	}
	clk.Advance(5 * time.Minute)
	_, failed, err = outbox.DeliverPending(context.Background(), 10)
	if err != nil || failed != 1 {
		t.Fatalf("attempt 3 expected permanent failed=1, got %d err=%v", failed, err)
	}
	var status string
	if err := app.DB().QueryRow(`SELECT status FROM klar_outbox WHERE id=?`, id).Scan(&status); err != nil || status != "failed" {
		t.Fatalf("expected status=failed, got %q err=%v", status, err)
	}
}
