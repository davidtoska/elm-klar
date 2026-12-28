package main

import (
	"fmt"
	"net/http"
	"testing"
)

// The answers of the routes that the other tests only see refused.

func TestAdminEditsActivatesAndSetsPassword(t *testing.T) {
	h := newHarness(t, 10)
	const email = "tone.former@ledger.example" // deactivated in the seed
	path := fmt.Sprintf("/api/users/%d", h.count(`SELECT id FROM users WHERE email=?`, email))
	var version any
	for _, row := range itemsOf(h.get("admin", "/api/users")) {
		if row["email"] == email {
			version = row["version"]
		}
	}
	if r := h.send("admin", "PUT", path, map[string]any{"name": "Tone Ny", "email": email, "role": "accountant", "version": version}); r.status != 200 || r.str("name") != "Tone Ny" || r.str("role") != "accountant" {
		t.Fatalf("edit: %d %v", r.status, r.body)
	}
	if r := h.send("admin", "POST", path+"/password", map[string]any{"password": "short"}); r.status != 422 || r.field("password") == "" {
		t.Fatalf("short password: %d %v", r.status, r.body)
	}
	if r := h.send("admin", "POST", path+"/password", map[string]any{"password": "a-new-password-2"}); r.status != 200 {
		t.Fatalf("password: %d %v", r.status, r.body)
	}
	if r := h.login(email, "a-new-password-2"); r.status != 401 {
		t.Fatalf("a deactivated user signs in: %d", r.status)
	}
	if r := h.send("admin", "POST", path+"/activate", nil); r.status != 200 || r.body["active"] != true {
		t.Fatalf("activate: %d %v", r.status, r.body)
	}
	if r := h.login(email, "a-new-password-2"); r.status != 200 {
		t.Fatalf("sign in after activate: %d", r.status)
	}
	// A new password, or a deactivation, ends the sessions the user had.
	session := func() int { return h.call(h.tokens[email], "GET", "/api/session", nil, "").status }
	if session() != 200 {
		t.Fatal("the new session does not work")
	}
	if r := h.send("admin", "POST", path+"/password", map[string]any{"password": "a-new-password-3"}); r.status != 200 || session() != 401 {
		t.Fatalf("the old session lives on after a new password: %d, session %d", r.status, session())
	}
	h.login(email, "a-new-password-3")
	h.send("admin", "POST", path+"/deactivate", nil)
	h.send("admin", "POST", path+"/activate", nil)
	if session() != 401 {
		t.Fatal("the old session comes back when the user is activated again")
	}
}

func TestOwnPasswordEndsTheOtherSessions(t *testing.T) {
	h := newHarness(t, 10)
	const email = "sara.sales@ledger.example"
	h.login(email, "ledger-sales-1")
	other := h.tokens[email]
	h.login(email, "ledger-sales-1")
	r := h.send("sales", "POST", "/api/session/password", map[string]any{"current": "ledger-sales-1", "new": "a-new-password-1"})
	cookies := (&http.Response{Header: r.header}).Cookies()
	if r.status != 200 || len(cookies) != 1 {
		t.Fatalf("change: %d %v, %d cookies", r.status, r.body, len(cookies))
	}
	if s := h.call(other, "GET", "/api/session", nil, "").status; s != 401 {
		t.Errorf("another browser stays signed in: %d", s)
	}
	if s := h.call(cookies[0].Value, "GET", "/api/session", nil, "").status; s != 200 {
		t.Errorf("this browser is signed out: %d", s)
	}
}

func TestBankLineExactAndImportAnswer(t *testing.T) {
	h := newHarness(t, 10)
	before := h.get("accountant", "/api/bank/exact?account=1")
	if before.status != 200 {
		t.Fatalf("exact: %d %v", before.status, before.body)
	}
	inv := h.issued(1, 2)
	line := h.addLine("2026-12-12", "KID payment", inv.kid, "Payer AS", inv.gross)
	after := h.get("accountant", "/api/bank/exact?account=1")
	if after.num("count") != before.num("count")+1 || after.num("sum") != before.num("sum")+float64(inv.gross) {
		t.Errorf("one more exact match: %v, then %v", before.body, after.body)
	}
	if r := h.get("accountant", fmt.Sprintf("/api/bank/transactions/%d", line)); r.status != 200 || r.raw == "" {
		t.Errorf("the line: %d %v", r.status, r.body)
	}
	staged := h.stage(h.sample("utf8"), "bank.csv")
	read := h.get("accountant", fmt.Sprintf("/api/bank/imports/%d", int64(staged.num("id"))))
	if read.status != 200 || read.num("id") != staged.num("id") || len(rowsOf(read)) != len(rowsOf(staged)) {
		t.Errorf("the staged import: %d %v", read.status, read.body)
	}
}

func TestVatTermLinesAddUpToTheReturn(t *testing.T) {
	h := newHarness(t, 10)
	r := h.get("controller", "/api/vat/terms/2026-T5/lines?code=3")
	rows := rowsOf(r)
	if r.status != 200 || len(rows) == 0 || len(rows) >= 200 {
		t.Fatalf("lines of code 3: %d, %d rows", r.status, len(rows))
	}
	for _, row := range rowsOf(h.get("controller", "/api/vat/terms/2026-T5")) {
		var tax, basis float64
		for _, line := range rowsOf(h.get("controller", fmt.Sprintf("/api/vat/terms/2026-T5/lines?code=%v", row["code"]))) {
			tax += line["tax"].(float64)
			// Null on a line the return takes no basis from, such as the revenue line.
			if line["basis"] != nil {
				basis += line["basis"].(float64)
			}
		}
		if row["tax"] != tax || row["basis"] != basis {
			t.Errorf("code %v: the lines add up to basis %v and tax %v, the return says %v and %v", row["code"], basis, tax, row["basis"], row["tax"])
		}
	}
}

func TestReadOneNotification(t *testing.T) {
	h := newHarness(t, 10)
	anna := int64(h.count(`SELECT id FROM users WHERE email='anna.accountant@ledger.example'`))
	for n := 1; n <= 2; n++ {
		if err := notifyUsers(h.store.db, "2026-12-13T08:00:00Z", []int64{anna}, "invoice.paid", map[string]any{"number": "INV-1"}, "invoice", int64(n)); err != nil {
			t.Fatal(err)
		}
	}
	first := h.count(`SELECT MIN(id) FROM klar_notifications WHERE user_id=? AND read_at IS NULL`, anna)
	unread := h.get("accountant", "/api/notifications").num("unread")
	if r := h.send("accountant", "POST", "/api/notifications/read", map[string]any{"ids": []int{first}}); r.status != 200 || r.num("unread") != unread-1 {
		t.Fatalf("read: %d %v, %v were unread", r.status, r.body, unread)
	}
}
