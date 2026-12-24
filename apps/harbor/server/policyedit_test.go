package main

import (
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

func newPolicy(s *Store, who string, f map[string]string) (Record, error) {
	out, e := s.execute(actor(who), "policies", "", Command{ID: newID("test"), Action: "create", Fields: f})
	if e != nil {
		return Record{}, e
	}
	return getRecord(s.db, "harbor", out.Record)
}

func policyForm(title, target, role string, rule Object) map[string]string {
	return fields("title", title, "target", target, "role", role, "quorum", "any", "rule", encoded(rule))
}

func TestUnknownOperatorRefusedOnSave(t *testing.T) {
	s, _ := testStore(t)
	for name, rule := range map[string]Object{
		"an operator the server does not know": cond("discount", "startsWith", "2"),
		"a fact of another target":             cond("supplier", "is", "harbor-supplier-north"),
		"an operand that is no number":         cond("discount", "gt", "much"),
		"a missing operand":                    cond("total", "between", "1"),
		"a yes/no operator on a number":        cond("total", "true"),
	} {
		_, e := newPolicy(s, "drew", policyForm("Test", "quotation", "manager", group("any", false, rule)))
		mustError(t, e, "validation")
		if e.(*Problem).Fields["rule"] == "" {
			t.Fatalf("%s: %v", name, e.(*Problem).Fields)
		}
	}
	// Every problem at once, and a role that could never decide is refused.
	_, e := newPolicy(s, "drew", fields("title", " x ", "target", "quotation", "role", "warehouse", "quorum", "some", "rule", "no"))
	mustError(t, e, "validation")
	if p := e.(*Problem); p.Fields["role"] == "" || p.Fields["quorum"] == "" || p.Fields["rule"] == "" {
		t.Fatalf("problems: %v", p.Fields)
	}
	for _, who := range []string{"taylor", "ellis", "noor"} {
		_, e := newPolicy(s, who, policyForm("Test", "quotation", "manager", group("all", false)))
		mustError(t, e, "forbidden")
	}
}

func TestPolicyChangesTheSteps(t *testing.T) {
	s, _ := testStore(t)
	request := record(t, s, "harbor-request-beacon")
	command(t, s, "morgan", record(t, s, "harbor-customer-beacon"), "edit-site", fields("site", "site-12", "contact", "Ada, facilities", "access", "Weekdays 09:00-16:00"))
	quote := command(t, s, "morgan", request, "quote", fields("discount", "500"))
	steps := func() []string {
		all, e := approvalSteps(s.db, quote, clock())
		if e != nil {
			t.Fatal(e)
		}
		out := []string{}
		for _, x := range all {
			out = append(out, str(x, "title"))
		}
		return out
	}
	if got := steps(); len(got) != 1 {
		t.Fatalf("before: %v", got)
	}
	policy, e := newPolicy(s, "drew", policyForm("Discount from 4 %", "quotation", "manager", group("any", false, cond("discount", "gte", "4"))))
	if e != nil || num(policy.Data, "position") != 3 {
		t.Fatalf("the new policy: %v %v", policy.Data, e)
	}
	if got := steps(); len(got) != 2 || got[1] != "Discount from 4 %" {
		t.Fatalf("with the policy: %v", got)
	}
	// Moved to the front it is the first step; the others follow in their order.
	policy = command(t, s, "drew", policy, "reorder", fields("position", "1"))
	if got := steps(); got[0] != "Discount from 4 %" {
		t.Fatalf("after the move: %v", got)
	}
	mustError(t, tryCommand(s, "drew", policy, "reorder", fields("position", "9")), "validation")
	policy = command(t, s, "drew", policy, "disable", nil)
	if got := steps(); len(got) != 1 || policy.Status != "disabled" {
		t.Fatalf("turned off: %v %s", got, policy.Status)
	}
	policy = command(t, s, "drew", policy, "enable", nil)
	command(t, s, "drew", policy, "edit", policyForm("Discount from 6 %", "", "manager", group("any", false, cond("discount", "gte", "6"))))
	if got := steps(); len(got) != 1 {
		t.Fatalf("after the edit: %v", got)
	}
	// The policy without conditions is what gives every quotation a step.
	base := record(t, s, "harbor-policy-quotation-commercial")
	mustError(t, tryCommand(s, "drew", base, "disable", nil), "validation")
	mustError(t, tryCommand(s, "drew", base, "edit", policyForm("Some", "", "commercial", group("any", false, cond("discount", "gte", "6")))), "validation")
	if record(t, s, base.ID).Revision != base.Revision {
		t.Fatal("a refused change was kept")
	}
	mustError(t, tryCommand(s, "taylor", base, "edit", policyForm("Mine", "", "commercial", group("all", false))), "forbidden")
}

func TestPolicyCountEndpoint(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	client := clientFor(t, server.URL, "drew", "harbor")
	base := server.URL + "/api/v1/scope/harbor/drew/policies/"
	count := func(target string, rule Object) (matched, total int) {
		var answer struct{ Matched, Total int }
		if code := getJSON(t, client, base+"count?target="+url.QueryEscape(target)+"&rule="+url.QueryEscape(encoded(rule)), &answer); code != 200 {
			t.Fatalf("%s: %d", target, code)
		}
		return answer.Matched, answer.Total
	}
	for _, target := range []string{"quotation", "purchase", "credit"} {
		if matched, total := count(target, group("all", false)); total == 0 || matched != total {
			t.Fatalf("%s: %d of %d match the empty rule", target, matched, total)
		}
	}
	over, total := count("quotation", group("any", false, cond("total", "gt", "100000")))
	under, _ := count("quotation", group("any", false, cond("total", "lte", "100000")))
	if over == 0 || under == 0 || over+under != total {
		t.Fatalf("%d over and %d under of %d", over, under, total)
	}
	if matched, total := count("price change", group("all", false)); matched != 0 || total != 0 {
		t.Fatal("there are no price changes yet")
	}
	for _, query := range []string{"count?target=order&rule={}", "count?target=quotation&rule=x", "count?target=quotation&rule=" + url.QueryEscape(encoded(cond("margin", "contains", "1")))} {
		if code := getJSON(t, client, base+query, nil); code != 422 {
			t.Fatalf("%s: %d", query, code)
		}
	}
	for who, want := range map[string][2]int{"drew": {200, 200}, "taylor": {200, 403}, "ellis": {200, 403}, "morgan": {403, 403}, "riley": {403, 403}} {
		person := clientFor(t, server.URL, who, "harbor")
		own := server.URL + "/api/v1/scope/harbor/" + who + "/policies/"
		var rules struct{ Items []Object }
		if code := getJSON(t, person, own+"rules", &rules); code != want[0] || (code == 200 && (len(rules.Items) != 6 || str(rules.Items[0], "target") != "quotation")) {
			t.Fatalf("%s reads the policies: %d, %d", who, code, len(rules.Items))
		}
		if code := getJSON(t, person, own+"count?target=credit&rule={}", nil); code != want[1] {
			t.Fatalf("%s counts: %d", who, code)
		}
	}
}

func TestMatchingSettingsBounds(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	put := func(who string, body Object) (int, string) {
		response := httpCall(t, clientFor(t, server.URL, who, "harbor"), "PUT", server.URL+"/api/v1/scope/harbor/"+who+"/settings/matching", body)
		return response.StatusCode, bodyText(t, response)
	}
	form := func(percent, amount, freight int64, revision int) Object {
		return Object{"pricePercentBp": percent, "amountMinor": amount, "freightMinor": freight, "revision": revision}
	}
	if code, text := put("drew", form(1001, -1, 5_000_001, 0)); code != 422 || strings.Count(text, "Choose from 0") != 3 {
		t.Fatalf("outside every limit: %d %s", code, text)
	}
	if tolerances(s.db, "harbor") != defaultTolerances {
		t.Fatal("a refused change was kept")
	}
	if code, text := put("drew", form(1000, 1_000_000, 0, 0)); code != 200 || !strings.Contains(text, `"revision":1`) {
		t.Fatalf("at the limits: %d %s", code, text)
	}
	if got := tolerances(s.db, "harbor"); got != (matchTolerances{1000, 1_000_000, 0}) {
		t.Fatalf("stored: %+v", got)
	}
	if code, _ := put("drew", form(300, 0, 0, 0)); code != 409 {
		t.Fatalf("an old revision: %d", code)
	}
	if code, _ := put("drew", form(300, 0, 0, 1)); code != 200 || tolerances(s.db, "harbor").PricePercentBp != 300 {
		t.Fatalf("the next change: %d", code)
	}
	var audited int
	if s.db.QueryRow(`SELECT count(*) FROM klar_audit WHERE action='matching-settings'`).Scan(&audited); audited != 2 {
		t.Fatalf("%d audit entries", audited)
	}
	for _, who := range []string{"taylor", "priya", "ellis"} {
		if code, _ := put(who, form(200, 0, 0, 2)); code != 403 {
			t.Fatalf("%s changes the limits: %d", who, code)
		}
	}
	for who, want := range map[string]int{"drew": 200, "priya": 200, "taylor": 200, "ellis": 200, "sam": 403, "riley": 403} {
		if code := getJSON(t, clientFor(t, server.URL, who, "harbor"), server.URL+"/api/v1/scope/harbor/"+who+"/settings/matching", nil); code != want {
			t.Fatalf("%s reads the limits: %d", who, code)
		}
	}
}
