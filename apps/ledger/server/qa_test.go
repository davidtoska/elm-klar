package main

import (
	"fmt"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// What two testers found by using the application with every role (findings ledger-1-*, ledger-2-*).

// The demo's open bank lines must be payable on any day of a month, not only around the 13th:
// a line is never older than the invoices it pays (ledger-1-9).
func TestSeededLinesWorkOnAnyDayOfTheMonth(t *testing.T) {
	for _, day := range []string{"2026-12-01", "2026-12-05", "2026-12-13", "2026-12-25", "2026-12-31", "2027-02-28"} {
		t.Run(day, func(t *testing.T) {
			store, err := openStore(filepath.Join(t.TempDir(), "demo.sqlite"))
			if err != nil {
				t.Fatal(err)
			}
			defer store.db.Close()
			today, _ := time.Parse(dayFormat, day)
			if err := seedDemo(store, today, smallSeed); err != nil {
				t.Fatal(err)
			}
			n := func(query string, args ...any) (count int) {
				t.Helper()
				if err := store.db.QueryRow(query, args...).Scan(&count); err != nil {
					t.Fatal(err)
				}
				return count
			}
			if late := n(`SELECT COUNT(*) FROM bank_transactions b JOIN invoices i ON (b.kid<>'' AND i.kid=b.kid) OR (i.number IS NOT NULL AND instr(b.reference,i.number)>0) WHERE b.status='open' AND b.txn_date<i.issue_date`); late != 0 {
				t.Errorf("%d open lines are dated before an invoice they pay", late)
			}
			if two := n(`SELECT COUNT(*) FROM bank_transactions b WHERE b.status='open' AND (SELECT COUNT(*) FROM invoices i WHERE i.number IS NOT NULL AND instr(b.reference,i.number)>0)=2`); two != 1 {
				t.Errorf("%d open lines pay two invoices", two)
			}
			if future := n(`SELECT COUNT(*) FROM bank_transactions WHERE txn_date>?`, day); future != 0 {
				t.Errorf("%d lines are in the future", future)
			}
			// The payment registered by hand is found for the line of the same amount: within five days.
			if hand := n(`SELECT COUNT(*) FROM bank_transactions b JOIN payments p ON p.amount=b.amount JOIN invoices i ON i.id=p.invoice_id JOIN customers c ON c.id=i.customer_id AND c.name=b.counterparty
 WHERE b.status='open' AND b.kid='' AND NOT EXISTS (SELECT 1 FROM bank_matches m WHERE m.payment_id=p.id) AND abs(julianday(b.txn_date)-julianday(p.pay_date))<=5`); hand != 1 {
				t.Errorf("%d lines have a payment registered by hand near them", hand)
			}
			// ledger-2-23: a month was closed shortly after it ended, by the clock of the demo.
			if odd := n(`SELECT COUNT(*) FROM periods WHERE status='closed' AND (substr(closed_at,1,10)<=end_date OR julianday(substr(closed_at,1,10))-julianday(end_date)>6)`); odd != 0 {
				t.Errorf("%d periods were closed far from their end", odd)
			}
		})
	}
}

// itemsOf is the records of a paged list.
func itemsOf(r reply) []map[string]any {
	raw, _ := r.body["items"].([]any)
	out := make([]map[string]any, len(raw))
	for i, x := range raw {
		out[i], _ = x.(map[string]any)
	}
	return out
}

func TestSignInIsRemembered(t *testing.T) { // ledger-2-3
	h := newHarness(t, 10)
	last := func(email string) string {
		for _, row := range itemsOf(h.get("admin", "/api/users")) {
			if row["email"] == email {
				return row["lastLoginAt"].(string)
			}
		}
		t.Fatalf("no user %s", email)
		return ""
	}
	if got := last("vera.auditor@ledger.example"); got != "" {
		t.Fatalf("Vera has not signed in, but the list says %q", got)
	}
	h.as("auditor")
	if got := last("vera.auditor@ledger.example"); !strings.HasPrefix(got, "20") {
		t.Fatalf("after the sign-in the list says %q", got)
	}
}

func TestRejectedBillTellsWhoAndWhy(t *testing.T) { // ledger-2-1
	h := newHarness(t, 10)
	id, _ := h.newBill("accountant", "QA-1", 1_000_00)
	if r := h.send("controller", "POST", fmt.Sprintf("/api/bills/%d/reject", id), map[string]any{"comment": "Wrong supplier"}); r.status != 200 {
		t.Fatalf("reject: %d %v", r.status, r.body)
	}
	for _, note := range itemsOf(h.get("accountant", "/api/notifications")) {
		if note["kind"] == "bill.rejected" {
			params, _ := note["params"].(map[string]any)
			if params["number"] == "" || params["by"] == nil || params["by"] == "" || params["reason"] != "Wrong supplier" {
				t.Fatalf("the notification carries %v", params)
			}
			return
		}
	}
	t.Fatal("no notification")
}

func TestSalesIssuesOnlyTheOwnDrafts(t *testing.T) { // ledger-1-6
	h := newHarness(t, 10)
	id := h.draft()
	path := fmt.Sprintf("/api/invoices/%d", id)
	if r := h.get("sales", path); r.status != 200 || r.num("createdById") == 0 {
		t.Fatalf("the draft does not say whose it is: %d %v", r.status, r.body)
	}
	if r := h.send("sales", "POST", path+"/issue", map[string]any{}); r.status != 403 || r.str("code") != "notYours" {
		t.Fatalf("issue: %d %v", r.status, r.body)
	}
}

func TestMoneyInMessages(t *testing.T) { // ledger-1-17, ledger-2-14
	for _, c := range []struct {
		minor    int64
		en, nb   string
		currency string
	}{
		{16_312_50, "NOK 16,312.50", "16 312,50 NOK", "NOK"},
		{1_234_567_05, "EUR 1,234,567.05", "1 234 567,05 EUR", "EUR"},
		{5, "NOK 0.05", "0,05 NOK", "NOK"},
		{-2_350_00, "\u2212NOK 2,350.00", "\u22122 350,00 NOK", "NOK"},
	} {
		en := moneyText(c.minor, c.currency)
		if got := strings.ReplaceAll(en, nbsp, " "); got != c.en {
			t.Errorf("%d: %q", c.minor, got)
		}
		if got := strings.ReplaceAll(norwegian("The payment exceeds the outstanding "+en+"."), nbsp, " "); got != "Innbetalingen er større enn utestående "+c.nb+"." {
			t.Errorf("%d in Norwegian: %q", c.minor, got)
		}
	}
}

func TestBankFiguresReachTheStatement(t *testing.T) { // ledger-2-17
	h := newHarness(t, 10)
	accounts := itemsOf(h.get("accountant", "/api/bank/accounts"))
	if len(accounts) == 0 || accounts[0]["ignoredCount"].(float64) == 0 {
		t.Fatalf("the demo has an ignored line on the first account: %v", accounts)
	}
	for _, a := range accounts {
		f := func(key string) float64 { return a[key].(float64) }
		if f("ledgerBalance")+f("openSum")+f("ignoredSum")-f("inLedgerNotOnStatement") != f("statementBalance") {
			t.Errorf("the figures do not add up: %v", a)
		}
	}
}

func TestOnlyTheNextPeriodIsOfferedForClosing(t *testing.T) { // ledger-1-14
	h := newHarness(t, 10)
	next := ""
	for _, p := range itemsOf(h.get("accountant", "/api/periods?pageSize=200")) {
		if p["next"] == true {
			next += p["label"].(string) + " "
		}
	}
	if next != "2026-11 " {
		t.Fatalf("offered: %q", next)
	}
}

func TestPostingWithoutOwnTextShowsTheEntrys(t *testing.T) { // ledger-2-24
	h := newHarness(t, 10)
	rows := itemsOf(h.get("accountant", fmt.Sprintf("/api/accounts/%d/lines?pageSize=200", h.accountID("3100"))))
	if len(rows) == 0 {
		t.Fatal("no postings on 3100")
	}
	for _, row := range rows {
		if row["memo"] == "" {
			t.Fatalf("a posting without a text: %v", row)
		}
	}
}
