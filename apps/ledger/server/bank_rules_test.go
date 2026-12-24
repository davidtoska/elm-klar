package main

import (
	"fmt"
	"strings"
	"testing"
)

func cond(field, operator string, values ...string) map[string]any {
	return map[string]any{"type": "condition", "field": field, "operator": operator, "values": values}
}

func group(combinator string, children ...any) map[string]any {
	if children == nil {
		children = []any{}
	}
	return map[string]any{"type": "group", "combinator": combinator, "not": false, "children": children}
}

func (h *harness) ruleBody(name, direction, code, vat string, rule map[string]any) map[string]any {
	return map[string]any{"name": name, "active": true, "direction": direction, "rule": rule, "accountId": h.accountID(code),
		"vatCode": vat, "memo": "{counterparty}: {text}", "autoApply": false, "version": 0}
}

func (h *harness) noRules() {
	h.t.Helper()
	if _, err := h.store.db.Exec(`DELETE FROM bank_rules`); err != nil {
		h.t.Fatal(err)
	}
}

func TestRuleShapeWhitelist(t *testing.T) {
	h := newHarness(t, 10)
	good := []map[string]any{
		group("all", cond("text", "contains", "rent")),
		group("any", cond("counterparty", "is", "Telenor"), group("all", cond("amount", "between", "100", "200.50"), cond("account", "anyOf", "1", "2"))),
	}
	for i, rule := range good {
		if r := h.send("accountant", "POST", "/api/bank/rules/test", map[string]any{"direction": "any", "rule": rule}); r.status != 200 {
			t.Fatalf("good rule %d: %d %v", i, r.status, r.body)
		}
	}
	negated := group("all", cond("text", "contains", "x"))
	negated["not"] = true
	for field, rule := range map[string]map[string]any{
		"rule":                       group("all"),
		"rule.not":                   negated,
		"rule.combinator":            group("none", cond("text", "contains", "x")),
		"rule.children.0.field":      group("all", cond("status", "is", "open")),
		"rule.children.0.operator":   group("all", cond("text", "endsWith", "x")),
		"rule.children.0.values":     group("all", cond("text", "contains", " ")),
		"rule.children.1.values":     group("all", cond("text", "contains", "x"), cond("amount", "gt", "-4")),
		"rule.children.0.children.0": group("all", group("all", group("all", cond("text", "contains", "x")))),
	} {
		for _, path := range []string{"/api/bank/rules/test", "/api/bank/rules"} {
			body := h.ruleBody("Bad", "any", "6900", "", rule)
			if strings.HasSuffix(path, "test") {
				body = map[string]any{"direction": "any", "rule": rule}
			}
			r := h.send("accountant", "POST", path, body)
			if fields, _ := r.body["fields"].(map[string]any); r.status != 422 || fields[field] == nil {
				t.Errorf("%s at %s: %d %v", field, path, r.status, r.body)
			}
		}
	}
	for field, change := range map[string]any{"name": "", "direction": "up", "accountId": h.accountID("1500"), "vatCode": "3", "memo": strings.Repeat("x", 201)} {
		body := h.ruleBody("Bad", "any", "6900", "1", good[0])
		body[field] = change
		r := h.send("accountant", "POST", "/api/bank/rules", body)
		if fields, _ := r.body["fields"].(map[string]any); r.status != 422 || fields[field] == nil {
			t.Errorf("%s: %d %v", field, r.status, r.body)
		}
	}
}

func TestRuleCrudOrderAndRoles(t *testing.T) {
	h := newHarness(t, 10)
	seeded := h.get("auditor", "/api/bank/rules")
	if seeded.status != 200 || len(seeded.items()) != 12 {
		t.Fatalf("seeded rules: %d %v", seeded.status, len(seeded.items()))
	}
	rule := h.ruleBody("Water", "out", "6340", "1", group("all", cond("counterparty", "contains", "Vannverket")))
	paths := []struct{ method, path string }{{"POST", "/api/bank/rules"}, {"POST", "/api/bank/rules/test"}, {"POST", "/api/bank/rules/apply"},
		{"PUT", "/api/bank/rules/order"}, {"PUT", "/api/bank/rules/1"}, {"DELETE", "/api/bank/rules/1"}}
	for _, role := range []string{"auditor", "sales"} {
		for _, p := range paths {
			if r := h.send(role, p.method, p.path, rule); r.status != 403 {
				t.Errorf("%s %s %s: %d", role, p.method, p.path, r.status)
			}
		}
	}
	if r := h.get("sales", "/api/bank/rules"); r.status != 403 {
		t.Errorf("sales reads the rules: %d", r.status)
	}
	for _, role := range []string{"admin", "controller", "accountant"} {
		made := h.send(role, "POST", "/api/bank/rules", rule)
		if made.status != 201 || made.num("version") != 1 {
			t.Fatalf("%s creates: %d %v", role, made.status, made.body)
		}
		path := fmt.Sprintf("/api/bank/rules/%d", int64(made.num("id")))
		changed := h.ruleBody("Water and waste", "out", "6340", "1", group("all", cond("counterparty", "contains", "Vannverket")))
		changed["version"] = 1
		if r := h.send(role, "PUT", path, changed); r.status != 200 || r.str("name") != "Water and waste" || r.num("version") != 2 {
			t.Fatalf("%s updates: %d %v", role, r.status, r.body)
		}
		if r := h.send(role, "PUT", path, changed); r.status != 409 || r.body["current"] == nil {
			t.Fatalf("a stale save: %d %v", r.status, r.body)
		}
		if r := h.send(role, "DELETE", path, nil); r.status != 200 {
			t.Fatalf("%s deletes: %d %v", role, r.status, r.body)
		}
	}
	var ids []int64
	for _, item := range seeded.items() {
		ids = append([]int64{int64(item["id"].(float64))}, ids...)
	}
	if r := h.send("accountant", "PUT", "/api/bank/rules/order", map[string]any{"ids": ids[1:]}); r.status != 409 {
		t.Fatalf("an order that lacks a rule: %d", r.status)
	}
	if first := h.get("accountant", "/api/bank/rules").items()[0]; int64(first["id"].(float64)) != ids[len(ids)-1] {
		t.Fatal("a refused order changed the rules")
	}
	r := h.send("accountant", "PUT", "/api/bank/rules/order", map[string]any{"ids": ids})
	if r.status != 200 || int64(r.items()[0]["id"].(float64)) != ids[0] {
		t.Fatalf("reversed: %d %v", r.status, r.items()[0])
	}
}

func TestRuleSuggestsAndCounts(t *testing.T) {
	h := newHarness(t, 10)
	h.noRules()
	h.send("accountant", "POST", "/api/bank/rules", h.ruleBody("Large", "out", "6300", "", group("all", cond("counterparty", "contains", "havnebua"), cond("amount", "gt", "5000"))))
	h.send("accountant", "POST", "/api/bank/rules", h.ruleBody("Any", "out", "6900", "1", group("all", cond("counterparty", "contains", "havnebua"))))
	line := h.addLine("2026-12-10", "Coffee", "", "Havnebua AS", -12500)
	s := h.suggestions(line)
	if len(s) != 1 || s[0]["kind"] != "rule" || s[0]["score"].(float64) != 50 || s[0]["ruleName"] != "Any" || s[0]["entryMemo"] != "Havnebua AS: Coffee" {
		t.Fatalf("suggestions: %v", s)
	}
	if in := h.suggestions(h.addLine("2026-12-10", "Refund", "", "Havnebua AS", 12500)); len(in) != 0 {
		t.Fatalf("a rule for money out matched money in: %v", in)
	}
	r := h.matchParts(line, map[string]any{"kind": "entry", "accountCode": "6900", "vatCode": "1", "memo": s[0]["entryMemo"], "amount": -12500, "ruleId": s[0]["ruleId"]})
	if r.status != 200 {
		t.Fatalf("accept: %d %v", r.status, r.body)
	}
	if n := h.count(`SELECT hit_count FROM bank_rules WHERE name='Any' AND last_hit_at<>''`); n != 1 {
		t.Fatalf("hits: %d", n)
	}
	draft := h.get("accountant", fmt.Sprintf("/api/bank/rules/draft?line=%d", line))
	if draft.status != 200 || draft.str("accountCode") != "6900" || draft.str("vatCode") != "1" || draft.str("direction") != "out" || draft.str("name") != "Havnebua AS" {
		t.Fatalf("draft: %d %v", draft.status, draft.body)
	}
	if r := h.get("auditor", fmt.Sprintf("/api/bank/rules/draft?line=%d", line)); r.status != 403 {
		t.Fatalf("the auditor's draft: %d", r.status)
	}
	h.checkInvariants()
}

func TestRuleAutoApply(t *testing.T) {
	h := newHarness(t, 10)
	h.noRules()
	auto := h.ruleBody("Interest", "in", "8050", "", group("all", cond("text", "contains", "rentekredit")))
	auto["autoApply"] = true
	h.send("accountant", "POST", "/api/bank/rules", auto)
	h.send("accountant", "POST", "/api/bank/rules", h.ruleBody("Hand", "out", "6900", "1", group("all", cond("text", "contains", "kontorkaffe"))))
	stage := func(text string) reply {
		csv := "Date;Description;Reference;KID;Counterparty;Amount\r\n2026-12-11;Rentekredit " + text + ";R1;;Banken;120,00\r\n2026-12-11;Kontorkaffe " + text + ";R2;;Kaffe AS;-250,00\r\n"
		return h.stage([]byte(csv), "rules-"+text+".csv")
	}
	r := stage("a")
	if r.status != 201 && r.status != 200 {
		t.Fatalf("stage: %d %v", r.status, r.body)
	}
	c := h.commit(r.num("id"))
	rules, _ := c.body["rules"].(map[string]any)
	if c.status != 200 || rules["count"].(float64) != 1 || rules["sum"].(float64) != 12000 {
		t.Fatalf("commit: %d %v", c.status, c.body)
	}
	if n := h.count(`SELECT COUNT(*) FROM bank_transactions WHERE description LIKE 'Kontorkaffe%' AND status='open'`); n != 1 {
		t.Fatal("a rule without the mark posted by itself")
	}
	applied := h.send("accountant", "POST", "/api/bank/rules/apply", map[string]any{})
	if applied.status != 201 || applied.num("count") != 1 || applied.num("sum") != -25000 {
		t.Fatalf("apply: %d %v", applied.status, applied.body)
	}
	undo := h.send("accountant", "POST", fmt.Sprintf("/api/bank/batches/%d/undo", int64(applied.num("batchId"))), map[string]any{})
	if undo.status != 200 || h.count(`SELECT COUNT(*) FROM bank_transactions WHERE description LIKE 'Kontorkaffe%' AND status='open'`) != 1 {
		t.Fatalf("undo: %d %v", undo.status, undo.body)
	}
	h.checkInvariants()
}

func TestRuleRefusedPostingLeavesLineOpen(t *testing.T) {
	h := newHarness(t, 10)
	h.noRules()
	h.send("accountant", "POST", "/api/bank/rules", h.ruleBody("Kaffe", "out", "6900", "1", group("all", cond("text", "contains", "kontorkaffe"))))
	closed := h.addLine("2026-09-10", "Kontorkaffe", "", "Kaffe AS", -10000)
	open := h.addLine("2026-12-10", "Kontorkaffe", "", "Kaffe AS", -20000)
	entries := h.count(`SELECT COUNT(*) FROM journal_entries`)
	r := h.send("accountant", "POST", "/api/bank/rules/apply", map[string]any{})
	if r.status != 201 || r.num("count") != 1 || r.num("refused") != 1 {
		t.Fatalf("apply: %d %v", r.status, r.body)
	}
	if h.status(closed) != "open" || h.status(open) != "matched" {
		t.Fatalf("closed %s, open %s", h.status(closed), h.status(open))
	}
	if n := h.count(`SELECT COUNT(*) FROM journal_entries`); n != entries+1 {
		t.Fatalf("%d new entries", n-entries)
	}
	h.checkInvariants()
}

// An invoice's KID beats a rule: the line is left for the payment.
func TestRuleYieldsToAPayment(t *testing.T) {
	h := newHarness(t, 10)
	h.noRules()
	h.send("accountant", "POST", "/api/bank/rules", h.ruleBody("All in", "in", "8050", "", group("all", cond("text", "contains", "betaling"))))
	inv := h.issued(h.firstCustomer(), 3)
	line := h.addLine("2026-12-10", "Betaling", inv.kid, "", inv.gross)
	h.send("accountant", "POST", "/api/bank/rules/apply", map[string]any{})
	if h.status(line) != "open" {
		t.Fatal("a rule took a payment")
	}
}
