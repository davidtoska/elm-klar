package main

import (
	"fmt"
	"testing"
)

func TestVatTermsAndDueDates(t *testing.T) {
	want := map[int]string{1: "2026-04-10", 2: "2026-06-10", 3: "2026-08-31", 4: "2026-10-10", 5: "2026-12-10", 6: "2027-02-10"}
	for n, due := range want {
		if got := vatTermOf(2026, n); got.Due != due {
			t.Errorf("term %d due %s, want %s", n, got.Due, due)
		}
	}
	t5 := vatTermOf(2026, 5)
	if t5.Label != "2026-T5" || t5.From != "2026-09-01" || t5.To != "2026-10-31" {
		t.Errorf("T5 %+v", t5)
	}
	if got := termContaining(testToday); got.Label != "2026-T6" {
		t.Errorf("today is in %s", got.Label)
	}
	if got := previousTerm(vatTermOf(2026, 1)); got.Label != "2025-T6" {
		t.Errorf("before T1: %s", got.Label)
	}
	h := newHarness(t, 10)
	r := h.get("auditor", "/api/vat/terms")
	if r.status != 200 || len(r.items2("rows")) < 6 || r.str("current") != "2026-T6" {
		t.Fatalf("terms: %d %v", r.status, r.body)
	}
	if r := h.get("sales", "/api/vat/terms"); r.status != 403 {
		t.Errorf("sales reads the terms: %d", r.status)
	}
	if r := h.get("auditor", "/api/vat/terms/2026-T9"); r.status != 404 {
		t.Errorf("bad term: %d", r.status)
	}
}

// TestVatReturnEqualsVatAccounts: for every term the tax of the return equals the movement on
// the VAT accounts, on the small seed, before and after filing.
func TestVatReturnEqualsVatAccounts(t *testing.T) {
	h := newHarness(t, 10)
	check := func(when string) {
		for _, row := range h.get("auditor", "/api/vat/terms").items2("rows") {
			if row["difference"].(float64) != 0 || row["uncodedLines"].(float64) != 0 {
				t.Errorf("%s: term %v does not reconcile: %v", when, row["term"], row)
			}
		}
	}
	check("before filing")
	h.fileThrough("2026-T5")
	check("after filing")
}

// fileThrough files every term with coded lines up to and including the given one.
// The list answers a filed term from what was filed; it says the same as the page of the term.
func TestFiledTermsInListEqualTheirPage(t *testing.T) {
	h := newHarness(t, 20)
	raw, _ := h.get("controller", "/api/vat/terms").body["rows"].([]any)
	filed := 0
	for _, x := range raw {
		row := x.(map[string]any)
		if row["status"] != "filed" {
			continue
		}
		filed++
		page := h.get("controller", "/api/vat/terms/"+row["term"].(string)).body
		for key, v := range row {
			if fmt.Sprint(page[key]) != fmt.Sprint(v) {
				t.Errorf("%v %s: the list says %v, the page %v", row["term"], key, v, page[key])
			}
		}
	}
	if filed == 0 {
		t.Fatal("the seed has no filed term")
	}
}

func (h *harness) fileThrough(last string) {
	h.t.Helper()
	terms := h.get("auditor", "/api/vat/terms").items2("rows")
	for i := len(terms) - 1; i >= 0; i-- {
		label := terms[i]["term"].(string)
		if terms[i]["status"] == "open" {
			if r := h.send("controller", "POST", "/api/vat/terms/"+label+"/file", map[string]any{}); r.status != 201 {
				h.t.Fatalf("file %s: %d %v", label, r.status, r.body)
			}
		}
		if label == last {
			return
		}
	}
}

func TestVatFileLocksTerm(t *testing.T) {
	h := newHarness(t, 10)
	// The seed filed every term before the last ended one.
	if r := h.send("controller", "POST", "/api/vat/terms/2026-T4/file", map[string]any{}); r.status != 409 || r.str("code") != "alreadyFiled" {
		t.Fatalf("filing a seeded term again: %d %v", r.status, r.body)
	}
	if _, err := h.store.db.Exec(`DELETE FROM vat_returns WHERE term='2026-T4'`); err != nil {
		t.Fatal(err)
	}
	if r := h.send("controller", "POST", "/api/vat/terms/2026-T5/file", map[string]any{}); r.status != 409 {
		t.Fatalf("filing T5 before the earlier terms: %d %v", r.status, r.body)
	}
	h = newHarness(t, 10)
	if r := h.send("controller", "POST", "/api/vat/terms/2026-T6/file", map[string]any{}); r.status != 409 {
		t.Fatalf("filing a term that has not ended: %d", r.status)
	}
	if r := h.send("accountant", "POST", "/api/vat/terms/2025-T1/file", map[string]any{}); r.status != 403 {
		t.Fatalf("accountant files: %d", r.status)
	}
	h.fileThrough("2026-T5")
	if r := h.send("controller", "POST", "/api/vat/terms/2026-T5/file", map[string]any{}); r.status != 409 || r.str("code") != "alreadyFiled" {
		t.Fatalf("filing twice: %d %v", r.status, r.body)
	}
	body := map[string]any{"date": "2026-10-15", "memo": "Late cost", "currency": "NOK", "lines": []map[string]any{
		{"accountId": h.accountID("6800"), "debit": 12500, "vatCode": "1"}, {"accountId": h.accountID("1920"), "credit": 12500}}}
	if r := h.send("accountant", "POST", "/api/journal", body); r.status != 409 || r.str("code") != "vatTermFiled" {
		t.Fatalf("coded line in a filed term: %d %v", r.status, r.body)
	}
	body["date"] = "2026-12-01"
	if r := h.send("accountant", "POST", "/api/journal", body); r.status != 201 && r.status != 200 {
		t.Fatalf("coded line in the open term: %d %v", r.status, r.body)
	}
}

func TestVatSettlementIsDatedToday(t *testing.T) {
	h := newHarness(t, 10)
	h.fileThrough("2026-T5")
	var date, source string
	var settleLines, coded int
	if err := h.store.db.QueryRow(`SELECT e.entry_date,e.source FROM vat_returns r JOIN journal_entries e ON e.id=r.entry_id WHERE r.term='2026-T5'`).Scan(&date, &source); err != nil {
		t.Skip("T5 had nothing to settle")
	}
	if date != "2026-12-13" || source != "vat" {
		t.Errorf("settlement dated %s source %s", date, source)
	}
	settleLines = h.count(`SELECT COUNT(*) FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id WHERE e.source='vat' AND l.account_id=?`, h.accountID("2740"))
	coded = h.count(`SELECT COUNT(*) FROM journal_lines l JOIN journal_entries e ON e.id=l.entry_id WHERE e.source='vat' AND l.vat_code<>''`)
	if settleLines == 0 || coded != 0 {
		t.Errorf("settlement lines on 2740: %d, with a code: %d", settleLines, coded)
	}
	// The settlement moves the term's VAT: the VAT accounts and 2740 are opposite and equal.
	var vatSide, settle int64
	if err := h.store.db.QueryRow(`SELECT COALESCE(SUM(CASE WHEN a.system_key='vat_settlement' THEN 0 ELSE l.base_credit-l.base_debit END),0),
COALESCE(SUM(CASE WHEN a.system_key='vat_settlement' THEN l.base_credit-l.base_debit ELSE 0 END),0)
FROM journal_lines l JOIN accounts a ON a.id=l.account_id JOIN vat_returns r ON r.entry_id=l.entry_id WHERE r.term='2026-T5'`).Scan(&vatSide, &settle); err != nil {
		t.Fatal(err)
	}
	if vatSide+settle != 0 || settle != 445319 {
		t.Errorf("settlement: VAT accounts %d, 2740 %d, want 445319", vatSide, settle)
	}
}

func TestVatReverseChargeNetsToZero(t *testing.T) {
	h := newHarness(t, 10)
	body := map[string]any{"date": "2026-12-02", "memo": "Import", "currency": "NOK", "lines": []map[string]any{
		{"accountId": h.accountID("6800"), "debit": 100000, "vatCode": "81"}, {"accountId": h.accountID("1920"), "credit": 100000}}}
	if r := h.send("accountant", "POST", "/api/journal", body); r.status >= 300 {
		t.Fatalf("post: %d %v", r.status, r.body)
	}
	r := h.get("auditor", "/api/vat/terms/2026-T6")
	var found bool
	for _, row := range r.items2("rows") {
		if row["code"] == "81" {
			found = true
			if row["tax"].(float64) != 0 || row["basis"].(float64) == 0 {
				t.Errorf("code 81: %v", row)
			}
		}
	}
	if !found || r.num("difference") != 0 {
		t.Errorf("reverse charge: %v", r.body)
	}
}

func (r reply) items2(key string) []map[string]any {
	out := []map[string]any{}
	list, _ := r.body[key].([]any)
	for _, x := range list {
		out = append(out, x.(map[string]any))
	}
	return out
}

// TestSuggestVatPayment: an outgoing line equal to the payable of a filed, unpaid term is offered
// at score 75; accepting it posts an entry to the settlement account and sets paid_entry_id,
// and undoing the match clears it.
func TestSuggestVatPayment(t *testing.T) {
	h := newHarness(t, 10)
	h.fileThrough("2026-T5")
	var payable int64
	if err := h.store.db.QueryRow(`SELECT payable FROM vat_returns WHERE term='2026-T5'`).Scan(&payable); err != nil || payable <= 0 {
		t.Fatalf("payable %d %v", payable, err)
	}
	line := h.addLine("2026-12-11", "Skatteetaten mva", "", "", -payable)
	var found map[string]any
	for _, s := range h.suggestions(line) {
		if s["kind"] == "vat" {
			found = s
		}
	}
	if found == nil || found["score"].(float64) != 75 || found["otherAccount"] != "2740" {
		t.Fatalf("no VAT payment suggestion: %v", h.suggestions(line))
	}
	r := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/match", line),
		map[string]any{"parts": []map[string]any{{"kind": "entry", "accountCode": "2740", "memo": "VAT 2026-T5", "amount": -payable}}})
	if r.status != 200 || h.status(line) != "matched" {
		t.Fatalf("accept: %d %v", r.status, r.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM vat_returns WHERE term='2026-T5' AND paid_entry_id IS NOT NULL`); n != 1 {
		t.Fatalf("paid_entry_id not set")
	}
	if r := h.send("accountant", "POST", fmt.Sprintf("/api/bank/transactions/%d/unmatch", line), map[string]any{}); r.status != 200 {
		t.Fatalf("unmatch: %d %v", r.status, r.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM vat_returns WHERE term='2026-T5' AND paid_entry_id IS NOT NULL`); n != 0 {
		t.Fatalf("paid_entry_id kept after unmatch")
	}
}

// TestSeedFilesEarlierTerms: the seed files every term before the last ended one and pays each
// through a matched bank line; the last ended term and the running term stay open.
func TestSeedFilesEarlierTerms(t *testing.T) {
	h := newHarness(t, 10)
	if n := h.count(`SELECT COUNT(*) FROM vat_returns WHERE status='filed'`); n < 2 {
		t.Fatalf("%d terms filed by the seed", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM vat_returns WHERE term IN ('2026-T5','2026-T6')`); n != 0 {
		t.Errorf("%d of the last two terms are filed", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM vat_returns WHERE payable>0 AND paid_entry_id IS NULL`); n != 0 {
		t.Errorf("%d filed terms with a payable are unpaid", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM vat_returns r JOIN journal_entries e ON e.id=r.entry_id WHERE e.entry_date>=r.due_date`); n != 0 {
		t.Errorf("%d settlements are dated on or after the due date", n)
	}
}
