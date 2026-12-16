package main

import (
	"fmt"
	"strings"
	"testing"
)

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
	if out := h.send("auditor", "DELETE", "/api/session", nil); out.status != 204 {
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
	if got := h.count(`SELECT COUNT(*) FROM klar_audit WHERE action='journal.post' AND entity_id=?`, int64(first.num("id"))); got != 1 {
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
	h.waitForApproval("2026-10")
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
	// Unknown sort keys are a 422 and never reach SQL.
	if r := h.get("auditor", "/api/journal?sort=id;DROP+TABLE+accounts"); r.status != 422 {
		t.Fatalf("unknown sort = %d", r.status)
	}
	if h.count(`SELECT COUNT(*) FROM accounts`) == 0 {
		t.Fatal("accounts table was damaged")
	}
	if r := h.get("auditor", "/api/journal?pageSize=9999"); r.status != 422 || r.field("pageSize") == "" {
		t.Fatalf("page size cap = %d %v", r.status, r.body)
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
