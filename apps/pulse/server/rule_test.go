package main

import (
	"encoding/json"
	"net/url"
	"strings"
	"testing"
)

// ruleJSON builds the JSON that Klar.Rule.encode writes: one group of conditions.
func ruleJSON(combinator string, children ...any) string {
	b, _ := json.Marshal(map[string]any{"type": "group", "combinator": combinator, "not": false, "children": children})
	return string(b)
}

func condJSON(field, op string, values ...string) map[string]any {
	return condNode(field, op, values...)
}

// listPath is a services URL with the rule in it.
func listPath(rule string, extra ...string) string {
	q := "rule=" + url.QueryEscape(rule)
	for _, e := range extra {
		q += "&" + e
	}
	return "/api/services?pageSize=200&" + q
}

type servicePage struct {
	Items []struct {
		Key  string   `json:"key"`
		Tier int      `json:"tier"`
		Tags []string `json:"tags"`
		Team struct {
			Key string `json:"key"`
		} `json:"team"`
	} `json:"items"`
	Total int `json:"total"`
}

func (x *testServer) services(path string) servicePage {
	x.t.Helper()
	w := x.get("viewer", path)
	expect(x.t, w, 200)
	var p servicePage
	decodeBody(x.t, w, &p)
	return p
}

func TestRuleDecode(t *testing.T) {
	n, err := parseRule(ruleJSON("any", condJSON("team", "is", "payments"), map[string]any{"type": "group", "combinator": "all", "children": []any{}}))
	if err != nil || n.Combinator != "any" || len(n.Children) != 2 || n.Children[0].Field != "team" || n.Children[0].Values[0] != "payments" {
		t.Fatalf("decoded %+v, %v", n, err)
	}
	for _, bad := range []string{`not json`, `{"type":"condition","field":"team"}`, `[]`} {
		if _, err = parseRule(bad); err == nil {
			t.Errorf("%q was accepted", bad)
		}
	}
	if p := n.validate(serviceFields, false); p != nil {
		t.Fatalf("valid rule refused: %v", p)
	}
	// An empty condition is a draft: allowed for a list, refused for a saved rule.
	draft, _ := parseRule(ruleJSON("all", condJSON("team", "is")))
	if draft.validate(serviceFields, true) != nil || draft.validate(serviceFields, false) == nil {
		t.Fatal("drafts are allowed only with allowIncomplete")
	}
}

func TestRuleToSQLWhitelist(t *testing.T) {
	n, _ := parseRule(ruleJSON("all", condJSON("team", "is", "payments"), condJSON("tier", "anyOf", "1", "2"), condJSON("service", "contains", "pay%")))
	sqlText, args := n.toSQL(serviceFields, testNow)
	if strings.Contains(sqlText, "payments") || strings.Contains(sqlText, "pay") {
		t.Fatalf("a value reached the SQL text: %s", sqlText)
	}
	if got := strings.Count(sqlText, "?"); got != len(args) || len(args) != 4 {
		t.Fatalf("%d placeholders for %d args: %s", got, len(args), sqlText)
	}
	if args[3] != `%pay\%%` {
		t.Fatalf("LIKE value not escaped: %v", args[3])
	}
	hostile, _ := parseRule(ruleJSON("all", condJSON("team", "is", "x' OR '1'='1")))
	if p := hostile.validate(serviceFields, true); p != nil {
		t.Fatalf("a text value is only a value: %v", p)
	}
	unknown, _ := parseRule(ruleJSON("all", condJSON("password_hash", "is", "x")))
	if p := unknown.validate(serviceFields, true); p == nil || !strings.Contains(p.en, "password_hash") {
		t.Fatalf("unknown field: %v", p)
	}
	if s, _ := unknown.toSQL(serviceFields, testNow); s != "1" {
		t.Fatalf("an unknown field must compile to nothing, got %s", s)
	}
}

func TestRuleTagExists(t *testing.T) {
	t.Parallel()
	n, _ := parseRule(ruleJSON("all", condJSON("tag", "is", "pci")))
	sqlText, _ := n.toSQL(serviceFields, testNow)
	if !strings.Contains(sqlText, "EXISTS (SELECT 1 FROM service_tags") {
		t.Fatalf("tag is not an EXISTS: %s", sqlText)
	}
	x := newTestServer(t)
	var pci int
	_ = x.store.db.QueryRow(`SELECT COUNT(DISTINCT service_id) FROM service_tags WHERE tag='pci'`).Scan(&pci)
	p := x.services(listPath(ruleJSON("all", condJSON("tag", "is", "pci"))))
	if pci < 2 || p.Total != pci {
		t.Fatalf("pci services %d, list says %d", pci, p.Total)
	}
	for _, it := range p.Items {
		found := false
		for _, tag := range it.Tags {
			found = found || tag == "pci"
		}
		if !found {
			t.Errorf("%s has no pci tag: %v", it.Key, it.Tags)
		}
	}
	none := x.services(listPath(ruleJSON("all", condJSON("tag", "isNot", "pci"))))
	if none.Total != x.count("services")-pci {
		t.Fatalf("tag is not pci: %d", none.Total)
	}
	for _, it := range none.Items {
		for _, tag := range it.Tags {
			if tag == "pci" {
				t.Errorf("%s still has pci", it.Key)
			}
		}
	}
	// "tag is any of pci, security" matches a service once even if it has both.
	both := x.services(listPath(ruleJSON("all", condJSON("tag", "anyOf", "pci", "pii"))))
	seen := map[string]bool{}
	for _, it := range both.Items {
		if seen[it.Key] {
			t.Errorf("%s listed twice", it.Key)
		}
		seen[it.Key] = true
	}
	if both.Total != len(both.Items) {
		t.Fatalf("total %d, items %d", both.Total, len(both.Items))
	}
}

func TestRuleRejectsUnknownOperator(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	for name, rule := range map[string]string{
		"operator": ruleJSON("all", condJSON("team", "regex", "pay.*")),
		"field":    ruleJSON("all", condJSON("password_hash", "is", "x")),
		"kind":     ruleJSON("all", condJSON("tier", "contains", "1")),
		"value":    ruleJSON("all", condJSON("tier", "is", "9")),
		"json":     `{"type":`,
		"combiner": ruleJSON("sometimes", condJSON("team", "is", "payments")),
	} {
		w := x.get("viewer", listPath(rule))
		if w.Code != 422 {
			t.Errorf("%s: %d %s", name, w.Code, w.Body.String())
			continue
		}
		if f := asMap(t, w)["fields"].(map[string]any); f["rule"] == nil {
			t.Errorf("%s: no problem on rule: %s", name, w.Body.String())
		}
	}
	// A hostile value is only a value.
	p := x.services(listPath(ruleJSON("all", condJSON("service", "is", "a' OR '1'='1"))))
	if p.Total != 0 {
		t.Fatalf("injection matched %d rows", p.Total)
	}
	// Norwegian message.
	w := x.do(req{as: "viewer", method: "GET", path: listPath(ruleJSON("all", condJSON("nope", "is", "x"))), lang: "nb"})
	if m := asMap(t, w)["fields"].(map[string]any)["rule"].(string); !strings.Contains(m, "Ukjent felt") {
		t.Fatalf("message %q", m)
	}
}

func TestRuleDepthLimit(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	nest := func(levels int) string {
		inner := ruleJSON("all", condJSON("team", "is", "payments"))
		for i := 1; i < levels; i++ {
			var m map[string]any
			_ = json.Unmarshal([]byte(inner), &m)
			inner = ruleJSON("all", m)
		}
		return inner
	}
	expect(t, x.get("viewer", listPath(nest(3))), 200)
	expect(t, x.get("viewer", listPath(nest(4))), 422)
	kids := make([]any, 0, 70)
	for i := 0; i < 70; i++ {
		kids = append(kids, condJSON("team", "is", "payments"))
	}
	expect(t, x.get("viewer", listPath(ruleJSON("any", kids...))), 422)
}

func urlEscape(s string) string { return url.QueryEscape(s) }
