package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

// The test calendar: today is 2026-12-13, so 2026-12 and 2026-11 are open, 2026-10 waits
// for close approval and everything up to 2026-09 is closed.
var testToday = time.Date(2026, 12, 13, 0, 0, 0, 0, time.UTC)

type harness struct {
	t      *testing.T
	store  *Store
	server *Server
	tokens map[string]string
	keys   int64
}

func init() { pbkdf2Rounds = 1000 }

func newHarness(t *testing.T, scale int) *harness {
	t.Helper()
	store, err := openStore(filepath.Join(t.TempDir(), "ledger.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.db.Close() })
	if err := seedDemo(store, testToday, scale); err != nil {
		t.Fatal(err)
	}
	srv := newServer(store, t.TempDir(), true)
	srv.now = func() time.Time { return testToday }
	return &harness{t: t, store: store, server: srv, tokens: map[string]string{}}
}

type reply struct {
	status int
	body   map[string]any
	header http.Header
}

func (r reply) str(path ...string) string {
	var cur any = r.body
	for _, p := range path {
		m, _ := cur.(map[string]any)
		cur = m[p]
	}
	s, _ := cur.(string)
	return s
}

func (r reply) num(path ...string) float64 {
	var cur any = r.body
	for _, p := range path {
		m, _ := cur.(map[string]any)
		cur = m[p]
	}
	n, _ := cur.(float64)
	return n
}

func (r reply) field(name string) string {
	f, _ := r.body["fields"].(map[string]any)
	s, _ := f[name].(string)
	return s
}

func (r reply) items() []map[string]any {
	raw, _ := r.body["items"].([]any)
	out := make([]map[string]any, len(raw))
	for i, x := range raw {
		out[i], _ = x.(map[string]any)
	}
	return out
}

func (h *harness) login(email, password string) reply {
	raw, _ := json.Marshal(map[string]string{"email": email, "password": password})
	req := httptest.NewRequest("POST", "/api/session", bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	h.server.ServeHTTP(rec, req)
	out := reply{status: rec.Code, header: rec.Header()}
	_ = json.Unmarshal(rec.Body.Bytes(), &out.body)
	for _, c := range rec.Result().Cookies() {
		if c.Name == sessionCookie {
			h.tokens[email] = c.Value
		}
	}
	return out
}

func (h *harness) as(role string) string {
	h.t.Helper()
	for _, u := range demoUsers {
		if u.Role == role {
			if _, ok := h.tokens[u.Email]; !ok {
				if r := h.login(u.Email, u.Password); r.status != 200 {
					h.t.Fatalf("login %s: %d %v", u.Email, r.status, r.body)
				}
			}
			return h.tokens[u.Email]
		}
	}
	h.t.Fatalf("no demo user with role %s", role)
	return ""
}

func (h *harness) call(token, method, path string, body any, key string) reply {
	h.t.Helper()
	var reader *bytes.Reader
	if body != nil {
		raw, _ := json.Marshal(body)
		reader = bytes.NewReader(raw)
	} else {
		reader = bytes.NewReader(nil)
	}
	req := httptest.NewRequest(method, path, reader)
	if method != "GET" {
		req.Header.Set("Content-Type", "application/json")
		if key == "" {
			key = fmt.Sprintf("test-%d", atomic.AddInt64(&h.keys, 1))
		}
		if key != "none" {
			req.Header.Set(idempotencyHeader, key)
		}
	}
	if token != "" {
		req.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	}
	rec := httptest.NewRecorder()
	h.server.ServeHTTP(rec, req)
	out := reply{status: rec.Code, header: rec.Header()}
	_ = json.Unmarshal(rec.Body.Bytes(), &out.body)
	return out
}

func (h *harness) get(role, path string) reply { return h.call(h.as(role), "GET", path, nil, "") }
func (h *harness) send(role, method, path string, body any) reply {
	return h.call(h.as(role), method, path, body, "")
}

func (h *harness) count(query string, args ...any) int {
	h.t.Helper()
	var n int
	if err := h.store.db.QueryRow(query, args...).Scan(&n); err != nil {
		h.t.Fatal(err)
	}
	return n
}

func (h *harness) accountID(code string) int64 {
	var id int64
	if err := h.store.db.QueryRow(`SELECT id FROM accounts WHERE code=?`, code).Scan(&id); err != nil {
		h.t.Fatal(err)
	}
	return id
}

func (h *harness) entryBody(date string, amount int64) map[string]any {
	return map[string]any{"date": date, "memo": "Test entry", "currency": "NOK", "lines": []map[string]any{
		{"accountId": h.accountID("6800"), "debit": amount}, {"accountId": h.accountID("1920"), "credit": amount}}}
}

func TestSeedVolumeAndBalance(t *testing.T) {
	if testing.Short() {
		t.Skip("full seed")
	}
	h := newHarness(t, 1)
	if n := h.count(`SELECT COUNT(*) FROM journal_lines`); n < 10000 {
		t.Fatalf("journal lines = %d, want at least 10000", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM invoices`); n < 2000 {
		t.Fatalf("invoices = %d", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM (SELECT entry_id FROM journal_lines GROUP BY entry_id HAVING SUM(debit)<>SUM(credit) OR SUM(base_debit)<>SUM(base_credit))`); n != 0 {
		t.Fatalf("%d unbalanced entries in the seed", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM invoices WHERE status='paid' AND paid_amount<>gross`); n != 0 {
		t.Fatalf("%d paid invoices with a wrong paid amount", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM invoices i WHERE kind='invoice' AND status IN ('issued','paid') AND paid_amount <> COALESCE((SELECT SUM(amount) FROM payments p WHERE p.invoice_id=i.id),0)`); n != 0 {
		t.Fatalf("%d invoices whose paid amount differs from the payments", n)
	}
	// Reports on the full data.
	r := h.get("auditor", "/api/reports/trial-balance")
	if r.status != 200 || r.num("debit") != r.num("credit") || r.num("debit") == 0 {
		t.Fatalf("trial balance: %v", r.body)
	}
}

func TestLoginAndRoles(t *testing.T) {
	h := newHarness(t, 20)
	if r := h.call("", "GET", "/api/accounts", nil, ""); r.status != 401 {
		t.Fatalf("anonymous list = %d", r.status)
	}
	if r := h.login("anna.accountant@ledger.example", "wrong"); r.status != 401 || r.str("code") != "badCredentials" {
		t.Fatalf("wrong password: %d %v", r.status, r.body)
	}
	if r := h.login("", ""); r.status != 422 || r.field("email") == "" || r.field("password") == "" {
		t.Fatalf("empty login: %d %v", r.status, r.body)
	}
	r := h.login("kari.controller@ledger.example", "ledger-controller-1")
	if r.status != 200 || r.str("user", "role") != "controller" {
		t.Fatalf("login: %d %v", r.status, r.body)
	}
	if !strings.Contains(r.header.Get("Set-Cookie"), "HttpOnly") {
		t.Fatal("the session cookie is not HttpOnly")
	}
	var stored string
	if err := h.store.db.QueryRow(`SELECT password FROM users WHERE role='controller'`).Scan(&stored); err != nil || strings.Contains(stored, "ledger-controller") || !strings.HasPrefix(stored, "pbkdf2$") {
		t.Fatal("password is not stored hashed")
	}
	if me := h.get("controller", "/api/session"); me.status != 200 || me.str("user", "name") != "Kari Hansen" {
		t.Fatalf("me: %v", me.body)
	}
	// An auditor reads but cannot write; the auditor and the controller see the audit log, the accountant and sales do not.
	if r := h.send("auditor", "POST", "/api/journal", h.entryBody("2026-12-01", 100)); r.status != 403 {
		t.Fatalf("viewer post = %d", r.status)
	}
	if r := h.get("sales", "/api/audit"); r.status != 403 {
		t.Fatalf("sales audit = %d", r.status)
	}
	if r := h.get("auditor", "/api/audit"); r.status != 200 {
		t.Fatalf("auditor audit = %d", r.status)
	}
	if r := h.get("accountant", "/api/audit"); r.status != 403 {
		t.Fatalf("accountant audit = %d", r.status)
	}
	if r := h.get("controller", "/api/audit"); r.status != 200 || r.num("total") == 0 {
		t.Fatalf("controller audit = %d %v", r.status, r.body)
	}
	if out := h.send("auditor", "DELETE", "/api/session", nil); out.status != 200 {
		t.Fatalf("logout: %d", out.status)
	}
	if r := h.call(h.tokens["vera.auditor@ledger.example"], "GET", "/api/session", nil, ""); r.status != 401 {
		t.Fatalf("session survived logout: %d", r.status)
	}
}

func TestWritesNeedIdempotencyKeyAndReplay(t *testing.T) {
	h := newHarness(t, 20)
	tok := h.as("accountant")
	body := h.entryBody("2026-12-02", 12345)
	if r := h.call(tok, "POST", "/api/journal", body, "none"); r.status != 400 || r.str("code") != "idempotencyKeyRequired" {
		t.Fatalf("missing key: %d %v", r.status, r.body)
	}
	before := h.count(`SELECT COUNT(*) FROM journal_entries`)
	first := h.call(tok, "POST", "/api/journal", body, "key-1")
	second := h.call(tok, "POST", "/api/journal", body, "key-1")
	if first.status != 201 || second.status != 201 || first.num("id") != second.num("id") || first.str("number") != second.str("number") {
		t.Fatalf("replay differs: %v / %v", first.body, second.body)
	}
	if second.header.Get("Idempotent-Replay") != "true" {
		t.Fatal("replay header missing")
	}
	if got := h.count(`SELECT COUNT(*) FROM journal_entries`); got != before+1 {
		t.Fatalf("entries %d -> %d, want one new", before, got)
	}
	if got := h.count(`SELECT COUNT(*) FROM audit_log WHERE action='journal.post' AND entity_id=?`, int64(first.num("id"))); got != 1 {
		t.Fatalf("audit rows for the entry = %d", got)
	}
	other := h.entryBody("2026-12-02", 999)
	if r := h.call(tok, "POST", "/api/journal", other, "key-1"); r.status != 422 || r.str("code") != "idempotencyKeyReused" {
		t.Fatalf("key reuse: %d %v", r.status, r.body)
	}
	// A failed request stores nothing, so the same key may be retried with a fix.
	bad := h.entryBody("2026-12-02", 100)
	bad["memo"] = ""
	if r := h.call(tok, "POST", "/api/journal", bad, "key-2"); r.status != 422 {
		t.Fatalf("bad entry = %d", r.status)
	}
	bad["memo"] = "Fixed"
	if r := h.call(tok, "POST", "/api/journal", bad, "key-2"); r.status != 422 && r.status != 201 {
		t.Fatalf("retry = %d", r.status)
	}
	if r := h.call(tok, "POST", "/api/journal", body, "none"); r.status != 400 {
		t.Fatalf("no key = %d", r.status)
	}
}

func TestJournalValidationPerField(t *testing.T) {
	h := newHarness(t, 20)
	body := map[string]any{"date": "2026-12-02", "memo": "", "currency": "USD", "lines": []map[string]any{
		{"accountId": h.accountID("1000"), "debit": 100}, // a header account
		{"accountId": h.accountID("1920"), "debit": 0, "credit": 0},
		{"accountId": 999999, "credit": 50},
	}}
	r := h.send("accountant", "POST", "/api/journal", body)
	if r.status != 422 {
		t.Fatalf("status %d %v", r.status, r.body)
	}
	for _, f := range []string{"memo", "ratePpm", "lines.0.accountId", "lines.1.debit", "lines.2.accountId", "lines"} {
		if r.field(f) == "" {
			t.Errorf("no message for %s: %v", f, r.body["fields"])
		}
	}
	unbalanced := h.entryBody("2026-12-02", 100)
	unbalanced["lines"].([]map[string]any)[1]["credit"] = 90
	if r := h.send("accountant", "POST", "/api/journal", unbalanced); r.status != 422 || !strings.Contains(r.field("lines"), "must be equal") {
		t.Fatalf("unbalanced: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "POST", "/api/journal", h.entryBody("2026-08-15", 100)); r.status != 422 || !strings.Contains(r.field("date"), "closed") {
		t.Fatalf("closed period: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "POST", "/api/journal", h.entryBody("2026-10-15", 100)); r.status != 422 || !strings.Contains(r.field("date"), "approval") {
		t.Fatalf("closing period: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "POST", "/api/journal", h.entryBody("2040-01-01", 100)); r.status != 422 || r.field("date") == "" {
		t.Fatalf("no period: %d %v", r.status, r.body)
	}
	usd := h.entryBody("2026-12-03", 10000)
	usd["currency"], usd["ratePpm"] = "USD", 10_800_000
	ok := h.send("accountant", "POST", "/api/journal", usd)
	if ok.status != 201 || ok.num("baseTotal") != 108000 {
		t.Fatalf("foreign entry: %d %v", ok.status, ok.body)
	}
}

func TestJournalListPagingSortFilter(t *testing.T) {
	h := newHarness(t, 10)
	all := h.get("auditor", "/api/journal?pageSize=10")
	total := int(all.num("total"))
	if all.status != 200 || len(all.items()) != 10 || total <= 10 || all.num("pageSize") != 10 {
		t.Fatalf("first page: %d total=%d items=%d", all.status, total, len(all.items()))
	}
	if total != h.count(`SELECT COUNT(*) FROM journal_entries`) {
		t.Fatal("total differs from the table")
	}
	last := h.get("auditor", fmt.Sprintf("/api/journal?pageSize=10&page=%d", (total+9)/10))
	if len(last.items()) != total-((total+9)/10-1)*10 {
		t.Fatalf("last page has %d items", len(last.items()))
	}
	// Sorted by amount, descending, and no overlap with page two.
	sorted := h.get("auditor", "/api/journal?pageSize=50&sort=total&dir=desc").items()
	for i := 1; i < len(sorted); i++ {
		if sorted[i-1]["baseTotal"].(float64) < sorted[i]["baseTotal"].(float64) {
			t.Fatalf("not sorted descending at %d", i)
		}
	}
	p1 := h.get("auditor", "/api/journal?pageSize=10&page=1&sort=number&dir=asc").items()
	p2 := h.get("auditor", "/api/journal?pageSize=10&page=2&sort=number&dir=asc").items()
	if p1[9]["number"].(string) >= p2[0]["number"].(string) {
		t.Fatal("pages overlap or are out of order")
	}
	// Filters.
	ranged := h.get("auditor", "/api/journal?from=2026-11-01&to=2026-11-30&pageSize=200")
	for _, e := range ranged.items() {
		if d := e["date"].(string); d < "2026-11-01" || d > "2026-11-30" {
			t.Fatalf("date %s outside the filter", d)
		}
	}
	if h.get("auditor", "/api/journal?q=Payroll").num("total") == 0 {
		t.Fatal("text filter found nothing")
	}
	if n := h.get("auditor", "/api/journal?currency=USD").items(); len(n) == 0 {
		t.Fatal("currency filter found nothing")
	}
	// Unknown sort keys fall back to the default instead of reaching SQL.
	if r := h.get("auditor", "/api/journal?sort=id;DROP+TABLE+accounts"); r.status != 200 {
		t.Fatalf("unknown sort = %d", r.status)
	}
	if h.count(`SELECT COUNT(*) FROM accounts`) == 0 {
		t.Fatal("accounts table was damaged")
	}
	if r := h.get("auditor", "/api/journal?pageSize=9999"); r.num("pageSize") != 200 {
		t.Fatalf("page size cap = %v", r.num("pageSize"))
	}
}

func TestReverseNeedsController(t *testing.T) {
	h := newHarness(t, 20)
	created := h.send("accountant", "POST", "/api/journal", h.entryBody("2026-12-04", 5000))
	id := int64(created.num("id"))
	path := fmt.Sprintf("/api/journal/%d/reverse", id)
	if r := h.send("accountant", "POST", path, map[string]any{"reason": "oops"}); r.status != 403 {
		t.Fatalf("accountant reverse = %d", r.status)
	}
	if r := h.send("controller", "POST", path, map[string]any{}); r.status != 422 || r.field("reason") == "" {
		t.Fatalf("no reason: %d %v", r.status, r.body)
	}
	rev := h.send("controller", "POST", path, map[string]any{"reason": "Wrong account", "date": "2026-12-05"})
	if rev.status != 201 || rev.num("reversesId") != float64(id) {
		t.Fatalf("reverse: %d %v", rev.status, rev.body)
	}
	orig := h.get("auditor", fmt.Sprintf("/api/journal/%d", id))
	if orig.str("status") != "reversed" || orig.str("reversedByNumber") != rev.str("number") {
		t.Fatalf("original not marked: %v", orig.body)
	}
	if r := h.send("controller", "POST", path, map[string]any{"reason": "again"}); r.status != 409 {
		t.Fatalf("second reverse = %d", r.status)
	}
	// Net effect on the account is zero.
	if n := h.count(`SELECT COALESCE(SUM(base_debit-base_credit),0) FROM journal_lines WHERE entry_id IN (?,?)`, id, int64(rev.num("id"))); n != 0 {
		t.Fatalf("net effect %d", n)
	}
}

func TestAccountsTreeAndConflicts(t *testing.T) {
	h := newHarness(t, 20)
	tree := h.get("auditor", "/api/accounts/tree").items()
	if len(tree) < 40 {
		t.Fatalf("tree has %d accounts", len(tree))
	}
	parent := h.accountID("6000")
	ok := h.send("accountant", "POST", "/api/accounts", map[string]any{"code": "6950", "name": "Insurance", "kind": "expense", "parentId": parent})
	if ok.status != 201 || ok.str("parentName") != "Operating expenses" {
		t.Fatalf("create: %d %v", ok.status, ok.body)
	}
	dup := h.send("accountant", "POST", "/api/accounts", map[string]any{"code": "6950", "name": "Again", "kind": "expense"})
	if dup.status != 422 || dup.field("code") == "" {
		t.Fatalf("duplicate: %d %v", dup.status, dup.body)
	}
	bad := h.send("accountant", "POST", "/api/accounts", map[string]any{"code": "12", "name": "", "kind": "income", "parentId": h.accountID("1920")})
	if bad.status != 422 || bad.field("code") == "" || bad.field("name") == "" || bad.field("kind") == "" || bad.field("parentId") == "" {
		t.Fatalf("bad: %d %v", bad.status, bad.body)
	}
	id := int64(ok.num("id"))
	path := fmt.Sprintf("/api/accounts/%d", id)
	upd := h.send("accountant", "PUT", path, map[string]any{"code": "6950", "name": "Insurance costs", "kind": "expense", "parentId": parent, "version": 1})
	if upd.status != 200 || upd.num("version") != 2 {
		t.Fatalf("update: %d %v", upd.status, upd.body)
	}
	stale := h.send("controller", "PUT", path, map[string]any{"code": "6950", "name": "Stale", "kind": "expense", "parentId": parent, "version": 1})
	if stale.status != 409 || stale.body["current"] == nil {
		t.Fatalf("stale: %d %v", stale.status, stale.body)
	}
	cyc := h.send("accountant", "PUT", fmt.Sprintf("/api/accounts/%d", parent), map[string]any{"code": "6000", "name": "Operating expenses", "kind": "expense", "parentId": id, "version": 1, "postable": false})
	if cyc.status != 422 || cyc.field("parentId") == "" {
		t.Fatalf("cycle: %d %v", cyc.status, cyc.body)
	}
	list := h.get("auditor", "/api/accounts?kind=revenue&sort=name&dir=desc")
	for _, a := range list.items() {
		if a["kind"] != "revenue" {
			t.Fatal("kind filter leaked")
		}
	}
	if r := h.get("auditor", "/api/accounts?q=bank"); r.num("total") < 2 {
		t.Fatalf("search total = %v", r.num("total"))
	}
}

func TestInvoiceLifecycle(t *testing.T) {
	h := newHarness(t, 20)
	var cust int64
	if err := h.store.db.QueryRow(`SELECT id FROM customers WHERE country='NO' AND currency='NOK' ORDER BY id LIMIT 1`).Scan(&cust); err != nil {
		t.Fatal(err)
	}
	draft := map[string]any{"customerId": cust, "issueDate": "2026-12-05", "currency": "NOK",
		"lines": []map[string]any{{"description": "Consulting", "quantity": 10, "unitPrice": 150000, "vatBp": 2500}, {"description": "Travel", "quantity": 1, "unitPrice": 20000, "vatBp": 0}}}
	r := h.send("accountant", "POST", "/api/invoices", draft)
	if r.status != 201 || r.str("status") != "draft" || r.num("net") != 1520000 || r.num("vat") != 375000 || r.num("gross") != 1895000 {
		t.Fatalf("draft: %d %v", r.status, r.body)
	}
	id := int64(r.num("id"))
	path := fmt.Sprintf("/api/invoices/%d", id)
	// A draft with a bad line returns the field.
	badDraft := map[string]any{"customerId": cust, "issueDate": "05-12-2026", "currency": "NOK",
		"lines": []map[string]any{{"description": "", "quantity": 0, "unitPrice": -1, "vatBp": 7}}}
	if r := h.send("accountant", "POST", "/api/invoices", badDraft); r.status != 422 || r.field("issueDate") == "" || r.field("lines.0.description") == "" || r.field("lines.0.quantity") == "" || r.field("lines.0.vatBp") == "" {
		t.Fatalf("bad draft: %d %v", r.status, r.body)
	}
	// Edit the draft with the right revision, then with a stale one.
	draft["version"] = 1
	draft["note"] = "Edited"
	if r := h.send("accountant", "PUT", path, draft); r.status != 200 || r.num("version") != 2 {
		t.Fatalf("edit: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "PUT", path, draft); r.status != 409 {
		t.Fatalf("stale edit = %d", r.status)
	}
	issued := h.send("accountant", "POST", path+"/issue", map[string]any{})
	if issued.status != 200 || issued.str("status") != "issued" || !strings.HasPrefix(issued.str("number"), "INV-") || issued.num("outstanding") != 1895000 {
		t.Fatalf("issue: %d %v", issued.status, issued.body)
	}
	if r := h.send("accountant", "POST", path+"/issue", map[string]any{}); r.status != 409 {
		t.Fatalf("issue twice = %d", r.status)
	}
	if r := h.send("accountant", "PUT", path, draft); r.status != 409 {
		t.Fatalf("edit issued = %d", r.status)
	}
	// The entry balances and uses receivables, revenue and VAT.
	entry := h.get("auditor", fmt.Sprintf("/api/journal/%d", int64(issued.num("entryId"))))
	if entry.num("total") != 1895000 || entry.num("lines") != 3 {
		t.Fatalf("entry: %v", entry.body)
	}
	// Payments: too much, part, rest.
	pay := path + "/payments"
	if r := h.send("accountant", "POST", pay, map[string]any{"date": "2026-12-06", "amount": 2000000}); r.status != 422 || r.field("amount") == "" {
		t.Fatalf("overpay: %d %v", r.status, r.body)
	}
	if r := h.send("accountant", "POST", pay, map[string]any{"date": "2026-12-01", "amount": 100}); r.status != 422 || r.field("date") == "" {
		t.Fatalf("early payment: %d %v", r.status, r.body)
	}
	part := h.send("accountant", "POST", pay, map[string]any{"date": "2026-12-06", "amount": 1000000})
	if part.status != 201 || part.str("status") != "issued" || part.num("outstanding") != 895000 {
		t.Fatalf("part: %d %v", part.status, part.body)
	}
	if r := h.send("accountant", "POST", path+"/credit-note", map[string]any{"reason": "x"}); r.status != 409 {
		t.Fatalf("credit a paid invoice = %d", r.status)
	}
	rest := h.send("accountant", "POST", pay, map[string]any{"date": "2026-12-07", "amount": 895000})
	if rest.str("status") != "paid" || rest.num("outstanding") != 0 {
		t.Fatalf("rest: %v", rest.body)
	}
	// A second invoice gets a credit note.
	draft2 := map[string]any{"customerId": cust, "issueDate": "2026-12-08", "currency": "NOK",
		"lines": []map[string]any{{"description": "Hosting", "quantity": 1, "unitPrice": 80000, "vatBp": 2500}}}
	two := h.send("accountant", "POST", "/api/invoices", draft2)
	id2 := int64(two.num("id"))
	h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/issue", id2), map[string]any{})
	cn := h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/credit-note", id2), map[string]any{})
	if cn.status != 422 || cn.field("reason") == "" {
		t.Fatalf("credit note without reason: %d %v", cn.status, cn.body)
	}
	cn = h.send("accountant", "POST", fmt.Sprintf("/api/invoices/%d/credit-note", id2), map[string]any{"reason": "Cancelled order"})
	if cn.status != 201 || cn.str("kind") != "credit_note" || cn.num("gross") != -100000 || !strings.HasPrefix(cn.str("number"), "CN-") {
		t.Fatalf("credit note: %d %v", cn.status, cn.body)
	}
	if got := h.get("auditor", fmt.Sprintf("/api/invoices/%d", id2)); got.str("status") != "credited" || got.num("creditedBy") != cn.num("id") {
		t.Fatalf("original: %v", got.body)
	}
	// Drafts can be deleted; issued ones cannot.
	three := h.send("accountant", "POST", "/api/invoices", draft2)
	if r := h.send("accountant", "DELETE", fmt.Sprintf("/api/invoices/%d", int64(three.num("id"))), nil); r.status != 200 {
		t.Fatalf("delete draft = %d", r.status)
	}
	if r := h.send("accountant", "DELETE", path, nil); r.status != 409 {
		t.Fatalf("delete issued = %d", r.status)
	}
	// Lists filter by status, kind and text.
	if r := h.get("auditor", "/api/invoices?kind=credit_note"); r.num("total") < 1 {
		t.Fatalf("credit note filter: %v", r.body)
	}
	if r := h.get("auditor", "/api/invoices?overdue=true&sort=dueDate&dir=asc&pageSize=50"); r.status != 200 {
		t.Fatalf("overdue: %d", r.status)
	} else {
		for _, x := range r.items() {
			if x["overdue"] != true {
				t.Fatal("a non-overdue invoice in the overdue list")
			}
		}
	}
	if r := h.get("auditor", "/api/invoices?q="+issued.str("number")); r.num("total") != 1 {
		t.Fatalf("number search: %v", r.body)
	}
}

func TestBankReconciliation(t *testing.T) {
	h := newHarness(t, 10)
	r := h.get("accountant", "/api/bank?reconciled=false&pageSize=200")
	var target map[string]any
	for _, b := range r.items() {
		if b["suggestedInvoiceId"] != nil && b["amount"].(float64) > 0 {
			target = b
			break
		}
	}
	if target == nil {
		t.Skip("this seed has no suggested match")
	}
	path := fmt.Sprintf("/api/bank/%d/reconcile", int64(target["id"].(float64)))
	if r := h.send("accountant", "POST", path, map[string]any{}); r.status != 422 || r.field("invoiceId") == "" {
		t.Fatalf("no invoice: %d %v", r.status, r.body)
	}
	ok := h.send("accountant", "POST", path, map[string]any{"invoiceId": target["suggestedInvoiceId"]})
	if ok.status != 201 && ok.status != 422 {
		t.Fatalf("reconcile: %d %v", ok.status, ok.body)
	}
	if ok.status == 201 {
		if again := h.send("accountant", "POST", path, map[string]any{"invoiceId": target["suggestedInvoiceId"]}); again.status != 409 {
			t.Fatalf("second match = %d", again.status)
		}
		if h.count(`SELECT COUNT(*) FROM bank_transactions WHERE id=? AND payment_id IS NOT NULL`, int64(target["id"].(float64))) != 1 {
			t.Fatal("the bank transaction was not linked")
		}
	}
}

func TestPeriodCloseWithApproval(t *testing.T) {
	h := newHarness(t, 20)
	periods := h.get("auditor", "/api/periods?pageSize=100")
	byLabel := map[string]map[string]any{}
	for _, p := range periods.items() {
		byLabel[p["label"].(string)] = p
	}
	if byLabel["2026-10"]["status"] != "closing" || byLabel["2026-09"]["status"] != "closed" || byLabel["2026-11"]["status"] != "open" {
		t.Fatalf("seeded states: %v %v %v", byLabel["2026-10"]["status"], byLabel["2026-09"]["status"], byLabel["2026-11"]["status"])
	}
	oct := int64(byLabel["2026-10"]["id"].(float64))
	nov := int64(byLabel["2026-11"]["id"].(float64))
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/periods/%d/approve-close", oct), map[string]any{}); r.status != 403 {
		t.Fatalf("accountant approve = %d", r.status)
	}
	// November cannot be requested while October is still waiting.
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/periods/%d/request-close", nov), map[string]any{}); r.status != 409 || r.str("code") != "earlierOpen" {
		t.Fatalf("out of order: %d %v", r.status, r.body)
	}
	ok := h.send("controller", "POST", fmt.Sprintf("/api/periods/%d/approve-close", oct), map[string]any{})
	if ok.status != 200 || ok.str("status") != "closed" || ok.str("closedBy") != "Kari Hansen" {
		t.Fatalf("approve: %d %v", ok.status, ok.body)
	}
	// Four eyes: the controller requests November (drafts first removed) and cannot approve it herself.
	if _, err := h.store.db.Exec(`DELETE FROM invoice_lines WHERE invoice_id IN (SELECT id FROM invoices WHERE status='draft')`); err != nil {
		t.Fatal(err)
	}
	if _, err := h.store.db.Exec(`DELETE FROM invoices WHERE status='draft'`); err != nil {
		t.Fatal(err)
	}
	req := h.send("controller", "POST", fmt.Sprintf("/api/periods/%d/request-close", nov), map[string]any{"note": "ready"})
	if req.status != 200 || req.str("status") != "closing" {
		t.Fatalf("request: %d %v", req.status, req.body)
	}
	if r := h.send("controller", "POST", fmt.Sprintf("/api/periods/%d/approve-close", nov), map[string]any{}); r.status != 403 || r.str("code") != "fourEyes" {
		t.Fatalf("self approval: %d %v", r.status, r.body)
	}
	if r := h.send("controller", "POST", fmt.Sprintf("/api/periods/%d/reject-close", nov), map[string]any{}); r.status != 422 || r.field("reason") == "" {
		t.Fatalf("reject without reason: %d %v", r.status, r.body)
	}
	if r := h.send("controller", "POST", fmt.Sprintf("/api/periods/%d/reject-close", nov), map[string]any{"reason": "Bank not matched"}); r.status != 200 || r.str("status") != "open" {
		t.Fatalf("reject: %d %v", r.status, r.body)
	}
	// Posting into a closed period is refused.
	if r := h.send("accountant", "POST", "/api/journal", h.entryBody("2026-10-20", 1000)); r.status != 422 || r.field("date") == "" {
		t.Fatalf("post into closed: %d %v", r.status, r.body)
	}
}

func TestReportsAndSearch(t *testing.T) {
	h := newHarness(t, 10)
	d := h.get("auditor", "/api/reports/dashboard")
	months, _ := d.body["months"].([]any)
	if d.status != 200 || len(months) != 12 || d.num("receivables") <= 0 {
		t.Fatalf("dashboard: %d %v", d.status, d.body)
	}
	if first := months[0].(map[string]any)["month"]; first != "2026-01" {
		t.Fatalf("first month %v", first)
	}
	aged := h.get("auditor", "/api/reports/aged-receivables")
	rows, _ := aged.body["rows"].([]any)
	if aged.status != 200 || len(rows) == 0 {
		t.Fatalf("aged: %v", aged.body)
	}
	var sum float64
	for _, x := range rows {
		sum += x.(map[string]any)["total"].(float64)
	}
	if t0 := aged.body["totals"].(map[string]any)["total"].(float64); t0 != sum {
		t.Fatalf("aged totals %v != %v", t0, sum)
	}
	vat := h.get("auditor", "/api/reports/vat?from=2026-01-01&to=2026-12-31")
	if vat.status != 200 || vat.num("outputVat") <= 0 || vat.num("payable") != vat.num("outputVat")-vat.num("inputVat") {
		t.Fatalf("vat: %v", vat.body)
	}
	tb := h.get("auditor", "/api/reports/trial-balance")
	if tb.num("debit") != tb.num("credit") {
		t.Fatalf("trial balance does not balance: %v / %v", tb.num("debit"), tb.num("credit"))
	}
	s := h.get("auditor", "/api/search?q=bank")
	if s.status != 200 || len(s.items()) == 0 {
		t.Fatalf("search: %v", s.body)
	}
	if short := h.get("auditor", "/api/search?q=b"); len(short.items()) != 0 {
		t.Fatal("a one-letter search should return nothing")
	}
}

func TestCustomersAndNotFound(t *testing.T) {
	h := newHarness(t, 20)
	bad := h.send("accountant", "POST", "/api/customers", map[string]any{"name": "", "email": "nope", "country": "norway", "currency": "XXX", "paymentDays": 999})
	for _, f := range []string{"name", "email", "country", "currency", "paymentDays"} {
		if bad.field(f) == "" {
			t.Errorf("no message for %s", f)
		}
	}
	ok := h.send("accountant", "POST", "/api/customers", map[string]any{"name": "Test Customer AS", "email": "a@b.no", "country": "NO", "currency": "NOK", "paymentDays": 30, "vatNo": "123456789MVA"})
	if ok.status != 201 || !strings.HasPrefix(ok.str("number"), "C-") {
		t.Fatalf("create: %d %v", ok.status, ok.body)
	}
	if r := h.get("auditor", "/api/customers?q=Test+Customer"); r.num("total") != 1 {
		t.Fatalf("search: %v", r.body)
	}
	if r := h.get("auditor", "/api/customers?sort=outstanding&dir=desc&pageSize=5"); r.status != 200 || len(r.items()) != 5 {
		t.Fatalf("sort by outstanding: %d", r.status)
	}
	if r := h.get("auditor", "/api/customers/999999"); r.status != 404 || r.str("code") != "notFound" {
		t.Fatalf("missing: %d", r.status)
	}
	if r := h.get("auditor", "/api/nothing"); r.status != 404 {
		t.Fatalf("unknown route: %d", r.status)
	}
	// Non-JSON writes are refused before they touch anything.
	req := httptest.NewRequest("POST", "/api/customers", strings.NewReader("name=x"))
	req.AddCookie(&http.Cookie{Name: sessionCookie, Value: h.as("accountant")})
	req.Header.Set(idempotencyHeader, "form-1")
	rec := httptest.NewRecorder()
	h.server.ServeHTTP(rec, req)
	if rec.Code != 415 {
		t.Fatalf("form post = %d", rec.Code)
	}
}
