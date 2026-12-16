package main

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
)

func oneCond(field, op string, values ...string) json.RawMessage {
	return ruleJSON("all", cond(field, op, values...))
}

// TestRuleToSQLEveryOperator is the operator table of section 5 F1: one row per field and operator,
// each compared with the count of a SQL query written by hand.
func TestRuleToSQLEveryOperator(t *testing.T) {
	ts := newTestServer(t)
	rows := []struct {
		field, op string
		values    []string
		direct    string
	}{
		{"plan", "is", []string{"growth"}, `plan_key='growth'`},
		{"plan", "isNot", []string{"growth"}, `plan_key<>'growth'`},
		{"plan", "anyOf", []string{"scale", "enterprise"}, `plan_key IN ('scale','enterprise')`},
		{"plan", "noneOf", []string{"scale", "enterprise"}, `plan_key NOT IN ('scale','enterprise')`},
		{"country", "is", []string{"NO"}, `country='NO'`},
		{"country", "isNot", []string{"NO"}, `country<>'NO'`},
		{"country", "anyOf", []string{"SE", "DK"}, `country IN ('SE','DK')`},
		{"country", "noneOf", []string{"SE", "DK"}, `country NOT IN ('SE','DK')`},
		{"region", "is", []string{"eu"}, `region='eu'`},
		{"region", "isNot", []string{"eu"}, `region<>'eu'`},
		{"region", "anyOf", []string{"eu", "us"}, `region IN ('eu','us')`},
		{"region", "noneOf", []string{"us"}, `region NOT IN ('us')`},
		{"status", "is", []string{"active"}, `status='active'`},
		{"status", "isNot", []string{"active"}, `status<>'active'`},
		{"status", "anyOf", []string{"trial", "suspended"}, `status IN ('trial','suspended')`},
		{"status", "noneOf", []string{"trial", "suspended"}, `status NOT IN ('trial','suspended')`},
		{"industry", "is", []string{"Software"}, `industry='Software'`},
		{"industry", "isNot", []string{"Software"}, `industry<>'Software'`},
		{"industry", "anyOf", []string{"Software", "Energy"}, `industry IN ('Software','Energy')`},
		{"industry", "noneOf", []string{"Software", "Energy"}, `industry NOT IN ('Software','Energy')`},
		{"tag", "is", []string{"beta"}, `tags LIKE '%,beta,%'`},
		{"tag", "isNot", []string{"beta"}, `NOT tags LIKE '%,beta,%'`},
		{"tag", "anyOf", []string{"beta", "partner"}, `(tags LIKE '%,beta,%' OR tags LIKE '%,partner,%')`},
		{"tag", "noneOf", []string{"beta", "partner"}, `NOT (tags LIKE '%,beta,%' OR tags LIKE '%,partner,%')`},
		{"seats", "is", []string{"10"}, `seats=10`},
		{"seats", "isNot", []string{"10"}, `seats<>10`},
		{"seats", "lt", []string{"10"}, `seats<10`},
		{"seats", "lte", []string{"10"}, `seats<=10`},
		{"seats", "gt", []string{"10"}, `seats>10`},
		{"seats", "gte", []string{"10"}, `seats>=10`},
		{"seats", "between", []string{"5", "20"}, `seats BETWEEN 5 AND 20`},
		{"mrrNok", "is", []string{"499"}, `mrr_nok_minor=49900`},
		{"mrrNok", "isNot", []string{"499"}, `mrr_nok_minor<>49900`},
		{"mrrNok", "lt", []string{"1 000"}, `mrr_nok_minor<100000`},
		{"mrrNok", "lte", []string{"1,000.00"}, `mrr_nok_minor<=100000`},
		{"mrrNok", "gt", []string{"1000.5"}, `mrr_nok_minor>100050`},
		{"mrrNok", "gte", []string{"1000"}, `mrr_nok_minor>=100000`},
		{"mrrNok", "between", []string{"100", "5000"}, `mrr_nok_minor BETWEEN 10000 AND 500000`},
		{"createdOn", "before", []string{"2026-01-01"}, `substr(created_at,1,10)<'2026-01-01'`},
		{"createdOn", "after", []string{"2026-01-01"}, `substr(created_at,1,10)>'2026-01-01'`},
		{"createdOn", "onOrBefore", []string{"2026-01-01"}, `substr(created_at,1,10)<='2026-01-01'`},
		{"createdOn", "onOrAfter", []string{"2026-01-01"}, `substr(created_at,1,10)>='2026-01-01'`},
		{"createdOn", "inLastDays", []string{"90"}, `substr(created_at,1,10)>='2026-09-14' AND substr(created_at,1,10)<='2026-12-13'`},
		{"createdOn", "moreThanDaysAgo", []string{"90"}, `substr(created_at,1,10)<'2026-09-14'`},
		{"slug", "is", []string{" Nordlys "}, `slug='nordlys'`},
		{"slug", "startsWith", []string{"nord"}, `slug LIKE 'nord%'`},
		{"slug", "contains", []string{"ord"}, `slug LIKE '%ord%'`},
	}
	covered := map[string]bool{}
	for _, r := range rows {
		covered[r.field+"/"+r.op] = true
		sqlText, args, err := translateRule(oneCond(r.field, r.op, r.values...), testNow)
		if err != nil {
			t.Errorf("%s %s: %v", r.field, r.op, err)
			continue
		}
		var got, want int
		if err := ts.store.db.QueryRow(`SELECT COUNT(*) FROM tenants WHERE `+sqlText, args...).Scan(&got); err != nil {
			t.Errorf("%s %s: %v", r.field, r.op, err)
			continue
		}
		if err := ts.store.db.QueryRow(`SELECT COUNT(*) FROM tenants WHERE ` + r.direct).Scan(&want); err != nil {
			t.Fatalf("%s: %v", r.direct, err)
		}
		if got != want {
			t.Errorf("%s %s %v: %d tenants, direct SQL says %d", r.field, r.op, r.values, got, want)
		}
	}
	for name, f := range ruleFields {
		for _, op := range f.ops {
			if !covered[name+"/"+op] {
				t.Errorf("no row for %s %s", name, op)
			}
		}
	}
	// groups: any, not, nesting, and an empty rule matches every tenant
	all := ts.count("tenants")
	for _, c := range []struct {
		rule json.RawMessage
		want string
	}{
		{json.RawMessage(`{"type":"group","combinator":"all","not":false,"children":[]}`), `1=1`},
		{ruleJSON("any", cond("plan", "is", "scale"), cond("country", "is", "SE")), `plan_key='scale' OR country='SE'`},
		{json.RawMessage(`{"type":"group","combinator":"all","not":true,"children":[{"type":"condition","field":"plan","operator":"is","values":["scale"]}]}`), `plan_key<>'scale'`},
	} {
		sqlText, args, err := translateRule(c.rule, testNow)
		if err != nil {
			t.Fatal(err)
		}
		var got, want int
		_ = ts.store.db.QueryRow(`SELECT COUNT(*) FROM tenants WHERE `+sqlText, args...).Scan(&got)
		_ = ts.store.db.QueryRow(`SELECT COUNT(*) FROM tenants WHERE ` + c.want).Scan(&want)
		if got != want {
			t.Errorf("%s: %d, want %d", c.rule, got, want)
		}
	}
	if sqlText, _, _ := translateRule(json.RawMessage(`{"type":"group","combinator":"all","children":[]}`), testNow); sqlText != "1=1" || all == 0 {
		t.Error("an empty rule is not 1=1")
	}
}

func TestRuleRejectsUnknownField(t *testing.T) {
	deep := `{"type":"condition","field":"plan","operator":"is","values":["free"]}`
	for i := 0; i < 4; i++ {
		deep = `{"type":"group","combinator":"all","not":false,"children":[` + deep + `]}`
	}
	many := make([]string, 21)
	for i := range many {
		many[i] = `{"type":"condition","field":"plan","operator":"is","values":["free"]}`
	}
	for name, raw := range map[string]string{
		"unknown field":      `{"type":"group","combinator":"all","children":[{"type":"condition","field":"password","operator":"is","values":["x"]}]}`,
		"operator off table": `{"type":"group","combinator":"all","children":[{"type":"condition","field":"plan","operator":"contains","values":["x"]}]}`,
		"number on a choice": `{"type":"group","combinator":"all","children":[{"type":"condition","field":"plan","operator":"gt","values":["1"]}]}`,
		"depth four":         deep,
		"21 conditions":      `{"type":"group","combinator":"all","children":[` + strings.Join(many, ",") + `]}`,
		"extra key":          `{"type":"group","combinator":"all","children":[],"sql":"1=1"}`,
		"not a group":        `{"type":"condition","field":"plan","operator":"is","values":["x"]}`,
		"no values":          `{"type":"group","combinator":"all","children":[{"type":"condition","field":"plan","operator":"is","values":[]}]}`,
		"bad date":           `{"type":"group","combinator":"all","children":[{"type":"condition","field":"createdOn","operator":"before","values":["yesterday"]}]}`,
		"negative days":      `{"type":"group","combinator":"all","children":[{"type":"condition","field":"createdOn","operator":"inLastDays","values":["-3"]}]}`,
		"junk":               `[1,2]`,
	} {
		if _, _, err := translateRule(json.RawMessage(raw), testNow); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
	// the API answers 422 on the rule, in the request's language
	ts := newTestServer(t)
	marte := ts.as("marte@fjordbase.example")
	marte.lang = "nb"
	r := marte.send("POST", "/api/flags/match-count", map[string]any{"rule": json.RawMessage(`{"type":"group","combinator":"all","children":[{"type":"condition","field":"password","operator":"is","values":["x"]}]}`)})
	if r.code != 422 || r.obj(t)["fields"].(map[string]any)["rule"] == nil || !strings.Contains(r.obj(t)["fields"].(map[string]any)["rule"].(string), "Ukjent felt") {
		t.Errorf("unknown field: %d %s", r.code, r.body)
	}
}

func TestRuleNumberAndTextNormalised(t *testing.T) {
	for in, want := range map[string]float64{"12.5": 12.5, "12,5": 12.5, "1 000": 1000, "1,234.5": 1234.5, "1.234,5": 1234.5, "-3": -3, "1234.5": 1234.5, "0,125": 0.125, "1.234.567": 1234567, "1 000": 1000} {
		if got, ok := parseRuleNumber(in); !ok || got != want {
			t.Errorf("%q: %v %v, want %v", in, got, ok, want)
		}
	}
	for _, in := range []string{"10.000", "1,234", "ten", "", "1..2", "1.2.3,4", ",5", "5,", "12.34.5"} {
		if got, ok := parseRuleNumber(in); ok {
			t.Errorf("%q read as %v", in, got)
		}
	}
	// a number like 10.000 on a rule is refused with the rest of the rule untouched
	if _, _, err := translateRule(oneCond("seats", "gt", "10.000"), testNow); err == nil {
		t.Error("seats > 10.000 accepted")
	}
	// text: the slug is lower-cased and trimmed, and % and _ are literal
	sqlText, args, err := translateRule(oneCond("slug", "contains", " 50%_Off "), testNow)
	if err != nil || fmt.Sprint(args) != `[%50\%\_off%]` || !strings.Contains(sqlText, `ESCAPE`) {
		t.Errorf("slug contains: %q %v %v", sqlText, args, err)
	}
}
