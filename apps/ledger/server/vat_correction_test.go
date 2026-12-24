package main

import "testing"

func TestVatCorrectedReturnPostsDifference(t *testing.T) {
	h := newHarness(t, 25)
	h.fileThrough("2026-T5")
	path := "/api/vat/terms/2026-T5"
	first := h.get("controller", path)
	payable := int64(first.num("payable"))
	if first.num("revision") != 1 || len(first.body["versions"].([]any)) != 1 {
		t.Fatalf("the first filing: %v", first.body)
	}
	if r := h.send("accountant", "POST", path+"/reopen", map[string]any{"reason": "x"}); r.status != 403 {
		t.Errorf("an accountant reopens: %d", r.status)
	}
	if r := h.send("controller", "POST", path+"/reopen", map[string]any{"reason": " "}); r.status != 422 || r.field("reason") == "" {
		t.Errorf("no reason: %d %v", r.status, r.body)
	}
	if r := h.send("controller", "POST", "/api/vat/terms/2026-T6/reopen", map[string]any{"reason": "x"}); r.status != 409 {
		t.Errorf("a term that is not filed: %d", r.status)
	}
	re := h.send("controller", "POST", path+"/reopen", map[string]any{"reason": "A cost was missing"})
	if re.status != 200 || re.str("status") != "open" || re.str("reason") != "A cost was missing" || re.body["canFile"] != true {
		t.Fatalf("reopen: %d %v", re.status, re.body)
	}
	late := map[string]any{"date": "2026-10-15", "memo": "Late cost", "currency": "NOK", "lines": []map[string]any{
		{"accountId": h.accountID("6800"), "debit": 12500, "vatCode": "1"}, {"accountId": h.accountID("1920"), "credit": 12500}}}
	if _, err := h.store.db.Exec(`UPDATE periods SET status='open' WHERE label='2026-10'`); err != nil {
		t.Fatal(err)
	}
	if r := h.send("accountant", "POST", "/api/journal", late); r.status != 201 {
		t.Fatalf("a coded line in the reopened term: %d %v", r.status, r.body)
	}
	entries := h.count(`SELECT COUNT(*) FROM journal_entries WHERE source='vat'`)
	again := h.send("controller", "POST", path+"/file", nil)
	if again.status != 201 || again.num("revision") != 2 || int64(again.num("payable")) != payable-2500 {
		t.Fatalf("file again: %d %v", again.status, again.body)
	}
	versions := again.body["versions"].([]any)
	second := versions[1].(map[string]any)
	if len(versions) != 2 || second["amount"] != -2500.0 || second["reason"] != "A cost was missing" || len(versions[0].(map[string]any)["rows"].([]any)) == 0 {
		t.Errorf("versions: %v", versions)
	}
	if n := h.count(`SELECT COUNT(*) FROM journal_entries WHERE source='vat'`); n != entries+1 {
		t.Errorf("%d settlement entries posted, want 1", n-entries)
	}
	if got := h.count(`SELECT COALESCE(SUM(base_debit-base_credit),0) FROM journal_lines WHERE entry_id=? AND account_id=?`, int64(second["entryId"].(float64)), h.accountID("2740")); got != 2500 {
		t.Errorf("the second settlement takes %d off 2740, want 2500", got)
	}
	// The VAT accounts are empty for the term, and the term is locked again.
	if r := h.send("accountant", "POST", "/api/journal", late); r.status != 409 || r.str("code") != "vatTermFiled" {
		t.Errorf("locked again: %d %v", r.status, r.body)
	}
	if d := h.get("controller", path); d.num("difference") != 0 {
		t.Errorf("the return does not tie out after the correction: %v", d.num("difference"))
	}
	// Filing again without a change posts nothing.
	h.send("controller", "POST", path+"/reopen", map[string]any{"reason": "Nothing after all"})
	if r := h.send("controller", "POST", path+"/file", nil); r.num("revision") != 3 || h.count(`SELECT COUNT(*) FROM journal_entries WHERE source='vat'`) != entries+1 {
		t.Errorf("an unchanged revision: %v", r.body)
	}
	h.checkInvariants()
}

// A term that was paid before the correction owes only the difference.
func TestVatCorrectionAfterPayment(t *testing.T) {
	h := newHarness(t, 25)
	h.fileThrough("2026-T5")
	id := h.count(`SELECT id FROM vat_returns WHERE term='2026-T5'`)
	payable := int64(h.count(`SELECT payable FROM vat_returns WHERE id=?`, id))
	some := int64(h.count(`SELECT MIN(id) FROM journal_entries`))
	settle := h.accountID("2740")
	if err := markVatPaid(h.store.db, settle, -payable, some); err != nil {
		t.Fatal(err)
	}
	if n := h.count(`SELECT COUNT(*) FROM vat_return_versions WHERE return_id=? AND paid_entry_id=?`, id, some); n != 1 {
		t.Fatalf("the first version is not paid")
	}
	path := "/api/vat/terms/2026-T5"
	h.send("controller", "POST", path+"/reopen", map[string]any{"reason": "A sale was missing"})
	if _, err := h.store.db.Exec(`UPDATE periods SET status='open' WHERE label='2026-10'`); err != nil {
		t.Fatal(err)
	}
	sale := map[string]any{"date": "2026-10-15", "memo": "Late sale", "currency": "NOK", "lines": []map[string]any{
		{"accountId": h.accountID("1920"), "debit": 12500}, {"accountId": h.accountID("3100"), "credit": 12500, "vatCode": "3"}}}
	if r := h.send("accountant", "POST", "/api/journal", sale); r.status != 201 {
		t.Fatalf("late sale: %d %v", r.status, r.body)
	}
	h.send("controller", "POST", path+"/file", nil)
	if n := h.count(`SELECT COUNT(*) FROM vat_returns WHERE id=? AND paid_entry_id IS NULL`, id); n != 1 {
		t.Errorf("a corrected term with more to pay counts as paid")
	}
	if err := markVatPaid(h.store.db, settle, -2500, some+1); err != nil {
		t.Fatal(err)
	}
	if n := h.count(`SELECT COUNT(*) FROM vat_return_versions WHERE return_id=? AND paid_entry_id IS NULL`, id); n != 0 {
		t.Errorf("the difference did not pay the second version")
	}
}
