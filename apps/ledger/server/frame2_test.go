package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"
)

// Frame II (S5): idempotency, lists, unknown fields, messages, seed sizes, the clock.

// sendLang is send with an Accept-Language header.
func (h *harness) sendLang(role, lang, method, path string, body any) reply {
	h.t.Helper()
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest(method, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set(idempotencyHeader, "lang-"+path+"-"+lang)
	req.Header.Set("Accept-Language", lang)
	req.AddCookie(&http.Cookie{Name: sessionCookie, Value: h.as(role)})
	rec := httptest.NewRecorder()
	h.server.ServeHTTP(rec, req)
	recordRoute(req)
	out := reply{status: rec.Code, header: rec.Header()}
	_ = json.Unmarshal(rec.Body.Bytes(), &out.body)
	return out
}

func TestIdempotencyReplay(t *testing.T) {
	h := newHarness(t, 25)
	tok := h.as("accountant")
	body := h.entryBody("2026-12-01", 500)
	before := h.count(`SELECT COUNT(*) FROM journal_entries`)
	first := h.call(tok, "POST", "/api/journal", body, "replay-1")
	second := h.call(tok, "POST", "/api/journal", body, "replay-1")
	if first.status != 201 || second.status != 201 || second.header.Get("Idempotent-Replay") != "true" {
		t.Fatalf("first %d, second %d, header %q", first.status, second.status, second.header.Get("Idempotent-Replay"))
	}
	if first.str("number") != second.str("number") {
		t.Fatalf("replay answered another entry: %v / %v", first.body, second.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM journal_entries`); n != before+1 {
		t.Fatalf("entries %d -> %d, want one more", before, n)
	}
	var key, method string
	if err := h.store.db.QueryRow(`SELECT key,method FROM klar_idempotency WHERE user_id IS NOT NULL AND key='replay-1'`).Scan(&key, &method); err != nil || method != "POST" {
		t.Fatalf("stored row: %v %q", err, method)
	}
	var auditKey string
	if err := h.store.db.QueryRow(`SELECT COALESCE(idempotency_key,'') FROM klar_audit ORDER BY id DESC LIMIT 1`).Scan(&auditKey); err != nil || auditKey != "replay-1" {
		t.Fatalf("audit row key %q (%v)", auditKey, err)
	}
}

func TestIdempotencyReuseIs422(t *testing.T) {
	h := newHarness(t, 25)
	tok := h.as("accountant")
	if r := h.call(tok, "POST", "/api/journal", h.entryBody("2026-12-01", 500), "reuse-1"); r.status != 201 {
		t.Fatalf("first: %d %v", r.status, r.body)
	}
	if r := h.call(tok, "POST", "/api/journal", h.entryBody("2026-12-01", 600), "reuse-1"); r.status != 422 || r.str("code") != "idempotencyKeyReused" {
		t.Fatalf("other body: %d %v", r.status, r.body)
	}
	// The key belongs to the user: another user may use the same text.
	if r := h.call(h.as("controller"), "POST", "/api/journal", h.entryBody("2026-12-01", 600), "reuse-1"); r.status != 201 {
		t.Fatalf("another user's key: %d %v", r.status, r.body)
	}
}

func TestIdempotencyMissingKeyIs400(t *testing.T) {
	h := newHarness(t, 25)
	r := h.call(h.as("accountant"), "POST", "/api/journal", h.entryBody("2026-12-01", 500), "none")
	if r.status != 400 || r.str("code") != "idempotencyKeyRequired" {
		t.Fatalf("%d %v", r.status, r.body)
	}
}

func TestFailedWriteStoresNothing(t *testing.T) {
	h := newHarness(t, 25)
	tok := h.as("accountant")
	rows := h.count(`SELECT COUNT(*) FROM klar_idempotency`)
	entries := h.count(`SELECT COUNT(*) FROM journal_entries`)
	bad := h.entryBody("2026-12-01", 500)
	bad["memo"] = ""
	if r := h.call(tok, "POST", "/api/journal", bad, "fail-1"); r.status != 422 {
		t.Fatalf("invalid entry: %d %v", r.status, r.body)
	}
	if h.count(`SELECT COUNT(*) FROM klar_idempotency`) != rows || h.count(`SELECT COUNT(*) FROM journal_entries`) != entries {
		t.Fatal("a failed request stored something")
	}
	if r := h.call(tok, "POST", "/api/journal", h.entryBody("2026-12-01", 500), "fail-1"); r.status != 201 {
		t.Fatalf("corrected request with the same key: %d %v", r.status, r.body)
	}
}

func TestListInjectionAttempts(t *testing.T) {
	h := newHarness(t, 25)
	for _, path := range []string{
		"/api/journal?sort=id;DROP%20TABLE%20users",
		"/api/invoices?sort=number%20DESC;DROP%20TABLE%20users",
		"/api/customers?dir=asc;DROP%20TABLE%20users",
	} {
		if r := h.get("auditor", path); r.status != 422 {
			t.Fatalf("%s: %d %v", path, r.status, r.body)
		}
	}
	for _, path := range []string{
		"/api/journal?q=%25'%20OR%201%3D1%20--",
		"/api/customers?q=%25'%20OR%201%3D1%20--",
		"/api/invoices?status=a'%20OR%20'1'%3D'1",
	} {
		r := h.get("auditor", path)
		if r.status == 200 && len(r.items()) != 0 {
			t.Fatalf("%s matched %d rows", path, len(r.items()))
		}
		if r.status != 200 && r.status != 422 {
			t.Fatalf("%s: %d", path, r.status)
		}
	}
	if h.count(`SELECT COUNT(*) FROM users`) == 0 {
		t.Fatal("users table is empty or gone")
	}
}

func TestUnknownSortIs422(t *testing.T) {
	h := newHarness(t, 25)
	for _, path := range []string{"/api/journal?sort=nope", "/api/accounts?sort=nope", "/api/journal?from=2026-13-45", "/api/journal?to=yesterday", "/api/journal?page=x"} {
		r := h.get("auditor", path)
		if r.status != 422 || r.str("code") != "validation" {
			t.Fatalf("%s: %d %v", path, r.status, r.body)
		}
	}
	if r := h.get("auditor", "/api/journal?sort=nope"); r.field("sort") == "" {
		t.Fatalf("no field named sort: %v", r.body)
	}
	if r := h.get("auditor", "/api/journal?sort=date&dir=desc"); r.status != 200 {
		t.Fatalf("a known sort: %d %v", r.status, r.body)
	}
}

// An enum filter takes only its known values (COMMON 1.12): anything else is a 422 that
// names the parameter, not an empty list.
func TestUnknownFilterValueIs422(t *testing.T) {
	h := newHarness(t, 25)
	for path, field := range map[string]string{
		"/api/journal?status=lost": "status", "/api/journal?source=magic": "source", "/api/journal?currency=XXX": "currency",
		"/api/invoices?status=void": "status", "/api/invoices?kind=quote": "kind", "/api/invoices?overdue=maybe": "overdue",
		"/api/accounts?kind=cash": "kind", "/api/accounts?active=yes": "active", "/api/accounts?postable=1": "postable",
		"/api/customers?currency=nok": "currency", "/api/customers?active=no": "active",
		"/api/periods?status=locked": "status", "/api/audit?entity=bank": "entity",
	} {
		r := h.get("controller", path)
		if r.status != 422 || r.str("code") != "validation" || r.field(field) == "" {
			t.Fatalf("%s: %d %v", path, r.status, r.body)
		}
	}
	for _, path := range []string{"/api/journal?status=posted&source=manual&currency=NOK", "/api/invoices?status=issued&kind=invoice&overdue=true",
		"/api/accounts?kind=asset&active=true&postable=false", "/api/customers?currency=EUR&active=true", "/api/periods?status=open", "/api/audit?entity=journal"} {
		if r := h.get("controller", path); r.status != 200 {
			t.Fatalf("a known value %s: %d %v", path, r.status, r.body)
		}
	}
}

// stmtTx prepares a statement text once, answers like the transaction, and its writes
// commit with it.
func TestStmtTxReusesStatements(t *testing.T) {
	h := newHarness(t, 25)
	tx, err := h.store.db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	s := newStmtTx(tx)
	for i := 0; i < 3; i++ {
		if _, err := s.Exec(`INSERT INTO counters(name,value) VALUES(?,?)`, fmt.Sprintf("stmt-test-%d", i), i); err != nil {
			_ = tx.Rollback()
			t.Fatal(err)
		}
	}
	var n int
	if err := s.QueryRow(`SELECT COUNT(*) FROM counters WHERE name LIKE ?`, "stmt-test-%").Scan(&n); err != nil || n != 3 {
		t.Fatalf("count %d %v", n, err)
	}
	if len(s.cache) != 2 {
		t.Fatalf("%d statements prepared, want 2", len(s.cache))
	}
	if err := s.QueryRow(`SELECT nope FROM nowhere`).Scan(&n); err == nil {
		t.Fatal("a bad statement gave no error")
	}
	if err := tx.Commit(); err != nil {
		t.Fatal(err)
	}
	if got := h.count(`SELECT COUNT(*) FROM counters WHERE name LIKE 'stmt-test-%'`); got != 3 {
		t.Fatalf("after commit %d", got)
	}
}

func TestUnknownFieldIs400(t *testing.T) {
	h := newHarness(t, 25)
	body := h.entryBody("2026-12-01", 500)
	body["surprise"] = true
	if r := h.send("accountant", "POST", "/api/journal", body); r.status != 400 {
		t.Fatalf("%d %v", r.status, r.body)
	}
}

func TestNorwegianMessages(t *testing.T) {
	h := newHarness(t, 25)
	// Journal: an entry without a memo.
	bad := h.entryBody("2026-12-01", 500)
	bad["memo"] = ""
	en := h.sendLang("accountant", "en", "POST", "/api/journal", bad)
	nb := h.sendLang("accountant", "nb", "POST", "/api/journal", bad)
	if en.field("memo") == "" || nb.field("memo") == "" || en.field("memo") == nb.field("memo") {
		t.Fatalf("journal: en %q, nb %q", en.field("memo"), nb.field("memo"))
	}
	// Accounts and customers: an empty name.
	for _, path := range []string{"/api/accounts", "/api/customers"} {
		en := h.sendLang("accountant", "en", "POST", path, map[string]any{"name": ""})
		nb := h.sendLang("accountant", "nb-NO,nb;q=0.9", "POST", path, map[string]any{"name": ""})
		if en.field("name") == "" || nb.field("name") == "" || en.field("name") == nb.field("name") {
			t.Fatalf("%s: en %q, nb %q", path, en.field("name"), nb.field("name"))
		}
	}
	// The other areas: one refused request each, in both languages.
	late := h.issued(h.firstCustomer(), 1)
	bill := h.count(`SELECT id FROM bills ORDER BY id LIMIT 1`)
	for _, x := range []struct{ role, method, path, field string }{
		{"accountant", "POST", fmt.Sprintf("/api/invoices/%d/payments", late.id), "amount"},
		{"accountant", "POST", fmt.Sprintf("/api/invoices/%d/credit-note", late.id), "reason"},
		{"accountant", "POST", fmt.Sprintf("/api/invoices/%d/write-off", late.id), "reason"},
		{"accountant", "POST", fmt.Sprintf("/api/invoices/%d/hold", late.id), "until"},
		{"accountant", "POST", fmt.Sprintf("/api/bills/%d/approve", bill), ""},
		{"accountant", "POST", "/api/suppliers", "name"},
		{"accountant", "POST", "/api/products", "name"},
		{"accountant", "POST", "/api/bank/rules", "name"},
		{"admin", "PUT", "/api/company", ""},
		{"admin", "POST", "/api/users", "name"},
		{"accountant", "POST", "/api/periods/1/reopen", ""},
		{"sales", "GET", "/api/reports/trial-balance", ""},
	} {
		text := func(lang string) string {
			r := h.sendLang(x.role, lang, x.method, x.path, map[string]any{})
			if r.status < 400 || r.status >= 500 {
				t.Errorf("%s: %d %v", x.path, r.status, r.body)
			}
			if x.field != "" {
				return r.field(x.field)
			}
			return r.str("message")
		}
		if en, nb := text("en"), text("nb"); en == "" || nb == "" || en == nb {
			t.Errorf("%s: en %q, nb %q", x.path, en, nb)
		}
	}
	// Before the handler: no session.
	req := httptest.NewRequest("GET", "/api/journal", nil)
	req.Header.Set("Accept-Language", "nb")
	rec := httptest.NewRecorder()
	h.server.ServeHTTP(rec, req)
	recordRoute(req)
	if rec.Code != 401 || bytes.Contains(rec.Body.Bytes(), []byte("Sign in to continue")) {
		t.Fatalf("401 text: %d %s", rec.Code, rec.Body.String())
	}
}

func TestSeedEmptyHasNoDocuments(t *testing.T) {
	h := newHarnessSized(t, emptySeed)
	if h.count(`SELECT COUNT(*) FROM users`) == 0 || h.count(`SELECT COUNT(*) FROM accounts`) == 0 {
		t.Fatal("the empty seed has no users or no accounts")
	}
	for _, table := range []string{"invoices", "journal_entries", "journal_lines", "payments", "bank_transactions", "customers"} {
		if n := h.count(`SELECT COUNT(*) FROM ` + table); n != 0 {
			t.Fatalf("%s has %d rows in the empty seed", table, n)
		}
	}
	if _, err := parseSeedSize("huge"); err == nil {
		t.Fatal("an unknown seed size is accepted")
	}
}

func TestClockFixesToday(t *testing.T) {
	start, err := parseClock("2026-12-13T09:00:00+01:00", true)
	if err != nil {
		t.Fatal(err)
	}
	now := clockFrom(start)()
	if d := now.Sub(start); d < 0 || d > time.Minute {
		t.Fatalf("clock is %v from the start", d)
	}
	if day := osloDay(start); day.Format("2006-01-02") != "2026-12-13" {
		t.Fatalf("today is %s", day.Format("2006-01-02"))
	}
	srv, err := newServer(filepath.Join(t.TempDir(), "c.sqlite"), t.TempDir(), true)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.app.Close()
	srv.now = clockFrom(start)
	if srv.localDay() != "2026-12-13" {
		t.Fatalf("server day %s", srv.localDay())
	}
}

func TestClockNeedsDemo(t *testing.T) {
	if _, err := parseClock("2026-12-13T09:00:00+01:00", false); err == nil {
		t.Fatal("--clock without --demo is accepted")
	}
	if _, err := parseClock("not a time", true); err == nil {
		t.Fatal("a bad --clock is accepted")
	}
	if got, err := parseClock("", false); err != nil || !got.IsZero() {
		t.Fatalf("no flag: %v %v", got, err)
	}
	if _, err := parseClock("2026-12-13", true); err != nil {
		t.Fatalf("a plain date: %v", err)
	}
}
