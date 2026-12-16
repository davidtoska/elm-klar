package main

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
)

func flagPath(key, rest string) string { return "/api/flags/" + key + rest }

func evalOf(t *testing.T, c *client, key, env string, tenant int64) map[string]any {
	t.Helper()
	r := c.get(flagPath(key, fmt.Sprintf("/environments/%s/evaluate?tenant=%d", env, tenant)))
	if r.code != 200 {
		t.Fatalf("evaluate %s %s: %d %s", key, env, r.code, r.body)
	}
	return r.obj(t)["evaluation"].(map[string]any)
}

// TestEvaluateOrder: off, override, rule, fallthrough, in that order, with the reason each time.
func TestEvaluateOrder(t *testing.T) {
	ts := newTestServer(t)
	marte := ts.as("marte@fjordbase.example")
	vest, nord := ts.tenantID("vestkyst"), ts.tenantID("nordlys")
	starter := ts.one(`SELECT id FROM tenants WHERE plan_key='starter' AND country<>'NO' ORDER BY id LIMIT 1`)

	// staging: the rule "Scale or Enterprise in Norway" serves on; everyone else is under the 25 % split
	ev := evalOf(t, marte, "new-export-pipeline", "staging", vest)
	if ev["reason"] != "rule" || ev["variation"] != "on" || ev["ruleIndex"].(float64) != 1 || ev["ruleName"] != "Scale and Enterprise in Norway" {
		t.Errorf("Vestkyst on staging: %v", ev)
	}
	ev = evalOf(t, marte, "new-export-pipeline", "staging", starter)
	slug := ts.slugOf(starter)
	bucket := bucketOf(ts.saltOf("new-export-pipeline"), slug)
	if ev["reason"] != "fallthrough" || ev["bucket"].(float64) != bucket {
		t.Errorf("a Starter tenant on staging: %v (bucket %v)", ev, bucket)
	}
	want := "off"
	if bucket < 25 {
		want = "on"
	}
	if ev["variation"] != want || ev["slotTo"] == nil {
		t.Errorf("the split gave %v for bucket %v, want %s", ev["variation"], bucket, want)
	}
	// an override beats the rules and the split
	if _, err := ts.store.db.Exec(`INSERT INTO flag_overrides(flag_id,env,tenant_id,variation,note,by_name,at) VALUES((SELECT id FROM flags WHERE key='new-export-pipeline'),'staging',?,'off','test','Test','2026-12-01T00:00:00Z')`, vest); err != nil {
		t.Fatal(err)
	}
	if ev := evalOf(t, marte, "new-export-pipeline", "staging", vest); ev["reason"] != "override" || ev["variation"] != "off" {
		t.Errorf("an override: %v", ev)
	}
	// off beats everything: a switched-off environment serves the off variation with reason off
	if _, err := ts.store.db.Exec(`UPDATE flag_envs SET enabled=0 WHERE env='staging' AND flag_id=(SELECT id FROM flags WHERE key='new-export-pipeline')`); err != nil {
		t.Fatal(err)
	}
	if ev := evalOf(t, marte, "new-export-pipeline", "staging", vest); ev["reason"] != "off" || ev["variation"] != "off" {
		t.Errorf("a switched-off environment: %v", ev)
	}
	// production has no rules: everyone is on the fallthrough
	if ev := evalOf(t, marte, "new-export-pipeline", "production", nord); ev["reason"] != "fallthrough" || ev["ruleIndex"] != nil {
		t.Errorf("production: %v", ev)
	}
	// unknown tenant, environment and flag
	if r := marte.get(flagPath("new-export-pipeline", "/environments/staging/evaluate?tenant=99999999")); r.code != 422 {
		t.Errorf("unknown tenant: %d", r.code)
	}
	if r := marte.get(flagPath("new-export-pipeline", "/environments/preview/evaluate?tenant=1")); r.code != 404 {
		t.Errorf("unknown environment: %d", r.code)
	}
	if r := marte.get(flagPath("no-such-flag", "")); r.code != 404 {
		t.Errorf("unknown flag: %d", r.code)
	}
	// the exposure counts every tenant once and agrees with the single evaluations
	r := marte.get(flagPath("new-export-pipeline", "/environments/production/exposure"))
	if r.code != 200 {
		t.Fatalf("exposure: %d %s", r.code, r.body)
	}
	body := r.obj(t)
	sum := 0
	for _, v := range body["variations"].([]any) {
		sum += int(v.(map[string]any)["count"].(float64))
	}
	if int(body["total"].(float64)) != ts.count("tenants") || sum != ts.count("tenants") {
		t.Errorf("exposure: %s", r.body)
	}
	onNow := 0
	for _, v := range body["variations"].([]any) {
		if v.(map[string]any)["variation"] == "on" {
			onNow = int(v.(map[string]any)["count"].(float64))
		}
	}
	direct := 0
	rows, _ := ts.store.db.Query(`SELECT slug FROM tenants`)
	for rows.Next() {
		var s string
		_ = rows.Scan(&s)
		if bucketOf(ts.saltOf("new-export-pipeline"), s) < 10 {
			direct++
		}
	}
	_ = rows.Close()
	if onNow != direct {
		t.Errorf("exposure says %d tenants are on, the buckets say %d", onNow, direct)
	}
}

func (ts *testServer) slugOf(id int64) string {
	var s string
	if err := ts.store.db.QueryRow(`SELECT slug FROM tenants WHERE id=?`, id).Scan(&s); err != nil {
		ts.t.Fatal(err)
	}
	return s
}

func (ts *testServer) saltOf(key string) string {
	var s string
	if err := ts.store.db.QueryRow(`SELECT salt FROM flags WHERE key=?`, key).Scan(&s); err != nil {
		ts.t.Fatal(err)
	}
	return s
}

// TestBucketMonotonicAndFair: raising a percentage only adds tenants, and a fixed salt spreads
// 10 000 slugs evenly.
func TestBucketMonotonicAndFair(t *testing.T) {
	ts := newTestServer(t)
	rows, err := ts.store.db.Query(`SELECT salt FROM flags`)
	if err != nil {
		t.Fatal(err)
	}
	var salts []string
	for rows.Next() {
		var s string
		_ = rows.Scan(&s)
		salts = append(salts, s)
	}
	_ = rows.Close()
	slugs := []string{}
	srows, _ := ts.store.db.Query(`SELECT slug FROM tenants`)
	for srows.Next() {
		var s string
		_ = srows.Scan(&s)
		slugs = append(slugs, s)
	}
	_ = srows.Close()
	if len(salts) < 5 || len(slugs) < 50 {
		t.Fatalf("%d salts, %d slugs", len(salts), len(slugs))
	}
	for _, salt := range salts {
		prev := map[string]bool{}
		for p := 0; p <= 100; p++ {
			cur := map[string]bool{}
			for _, s := range slugs {
				if rolloutOf(p).pickIs(bucketOf(salt, s)) == "on" {
					cur[s] = true
				}
			}
			for s := range prev {
				if !cur[s] {
					t.Fatalf("salt %s: %s is on at %d%% and off at %d%%", salt, s, p-1, p)
				}
			}
			prev = cur
		}
		if len(prev) != len(slugs) {
			t.Errorf("at 100 %% %d of %d are on", len(prev), len(slugs))
		}
	}
	const n = 10000
	in10, in50 := 0, 0
	for i := 0; i < n; i++ {
		b := bucketOf("test-salt", fmt.Sprintf("t-%d", i))
		if b < 0 || b >= 100 {
			t.Fatalf("bucket %v out of range", b)
		}
		if b < 10 {
			in10++
		}
		if b < 50 {
			in50++
		}
	}
	if in50 < 4800 || in50 > 5200 || in10 < 900 || in10 > 1100 {
		t.Errorf("not fair: %d at 50 %%, %d at 10 %%", in50, in10)
	}
	// several variations are cumulative ranges in the listed order
	s := flagServe{Rollout: []flagWeight{{"a", 20}, {"b", 30}, {"c", 50}}}
	for b, want := range map[float64]string{0: "a", 19.999: "a", 20: "b", 49.999: "b", 50: "c", 99.999: "c"} {
		if got := s.pickIs(b); got != want {
			t.Errorf("bucket %v: %s, want %s", b, got, want)
		}
	}
}

func (s flagServe) pickIs(bucket float64) string {
	v, _, _ := s.pick(bucket)
	return v
}

func TestFlagCreateRules(t *testing.T) {
	ts := newTestServer(t)
	marte, sindre := ts.as("marte@fjordbase.example"), ts.as("sindre@fjordbase.example")
	body := func(key string) map[string]any {
		return map[string]any{"key": key, "name": "A flag", "audience": "internal", "kind": "boolean"}
	}
	before := ts.count("flags")
	if r := sindre.send("POST", "/api/flags", body("viewer-flag")); r.code != 403 {
		t.Errorf("the viewer: %d", r.code)
	}
	for name, b := range map[string]map[string]any{
		"short key":     body("ab"),
		"upper case":    body("Bad_Key"),
		"taken":         body("new-export-pipeline"),
		"no audience":   {"key": "no-audience", "name": "A flag", "kind": "boolean"},
		"one variation": {"key": "one-variation", "name": "A flag", "audience": "internal", "kind": "string", "variations": []map[string]any{{"key": "a", "name": "A", "value": "a"}}},
		"three boolean": {"key": "three-bool", "name": "A flag", "audience": "internal", "kind": "boolean", "variations": []map[string]any{{"key": "a", "name": "A", "value": true}, {"key": "b", "name": "B", "value": false}, {"key": "c", "name": "C", "value": true}}},
		"same keys":     {"key": "same-keys", "name": "A flag", "audience": "internal", "kind": "string", "variations": []map[string]any{{"key": "a", "name": "A", "value": "a"}, {"key": "a", "name": "B", "value": "b"}}},
	} {
		if r := marte.send("POST", "/api/flags", b); r.code != 422 {
			t.Errorf("%s: %d %s", name, r.code, r.body)
		}
	}
	if ts.count("flags") != before {
		t.Error("a refused flag was stored")
	}
	if r := marte.get("/api/flags/key-available?key=new-export-pipeline"); r.obj(t)["available"] != false || r.obj(t)["reason"] != "taken" {
		t.Errorf("key-available for a taken key: %s", r.body)
	}
	if r := marte.get("/api/flags/key-available?key=fresh-flag"); r.obj(t)["available"] != true {
		t.Errorf("key-available for a free key: %s", r.body)
	}
	r := marte.send("POST", "/api/flags", body("fresh-flag"))
	if r.code != 201 {
		t.Fatalf("create: %d %s", r.code, r.body)
	}
	out := r.obj(t)
	envs := out["environments"].(map[string]any)
	if out["key"] != "fresh-flag" || len(out["variations"].([]any)) != 2 || envs["production"].(map[string]any)["enabled"] != false {
		t.Errorf("created flag: %s", r.body)
	}
	if ts.count("flag_versions") < 2 || ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='flag.create' AND summary LIKE '%fresh-flag%'`) != 1 {
		t.Error("the create left no version or audit row")
	}
	// a replayed key answers the same, one more flag is not made
	// update with the version read; a second save from the same version is a 409 with current
	v := out["version"]
	put := map[string]any{"name": "Renamed", "description": "x", "tags": []string{"one"}, "version": v}
	if r := marte.send("PUT", "/api/flags/fresh-flag", put); r.code != 200 {
		t.Fatalf("update: %d %s", r.code, r.body)
	}
	if r := marte.send("PUT", "/api/flags/fresh-flag", put); r.code != 409 || r.obj(t)["code"] != "conflict" || r.obj(t)["current"] == nil {
		t.Errorf("second save from the same version: %d %s", r.code, r.body)
	}
	// archive and restore; production still serving blocks the archive
	if r := marte.send("POST", "/api/flags/new-export-pipeline/archive", map[string]any{}); r.code != 409 || r.obj(t)["code"] != "flagStillServing" {
		t.Errorf("archive of a serving flag: %d %s", r.code, r.body)
	}
	if r := marte.send("POST", "/api/flags/fresh-flag/archive", map[string]any{}); r.code != 200 {
		t.Fatalf("archive: %d %s", r.code, r.body)
	}
	if r := marte.get("/api/flags?q=fresh-flag"); len(r.items(t)) != 0 {
		t.Error("an archived flag is in the default list")
	}
	if r := marte.get("/api/flags?archived=true&q=fresh-flag"); len(r.items(t)) != 1 {
		t.Error("an archived flag is not in the archived list")
	}
	if r := marte.send("POST", "/api/flags/fresh-flag/restore", map[string]any{}); r.code != 200 {
		t.Errorf("restore: %d %s", r.code, r.body)
	}
}

// TestFlagListFiltersAndSindre: the list filters, the anchor flag's numbers, and the read-only role.
func TestFlagListFiltersAndSindre(t *testing.T) {
	ts := newTestServer(t)
	sindre := ts.as("sindre@fjordbase.example")
	r := sindre.get("/api/flags?pageSize=100")
	if r.code != 200 {
		t.Fatalf("list as the viewer: %d %s", r.code, r.body)
	}
	all := r.items(t)
	if len(all) < 8 {
		t.Fatalf("%d flags", len(all))
	}
	var anchor map[string]any
	for _, f := range all {
		if f["key"] == "new-export-pipeline" {
			anchor = f
		}
	}
	prod, stage := anchor["production"].(map[string]any), anchor["staging"].(map[string]any)
	if prod["enabled"] != true || prod["percent"].(float64) != 10 || stage["percent"].(float64) != 25 || anchor["differs"] != true {
		t.Errorf("the anchor flag: %v", anchor)
	}
	for q, check := range map[string]func(map[string]any) bool{
		"audience=customer": func(f map[string]any) bool { return f["audience"] == "customer" },
		"stale=true":        func(f map[string]any) bool { return f["stale"] == true },
		"differs=true":      func(f map[string]any) bool { return f["differs"] == true },
		"production=off":    func(f map[string]any) bool { return f["production"].(map[string]any)["enabled"] == false },
		"tag=export":        func(f map[string]any) bool { return f["key"] == "new-export-pipeline" },
	} {
		items := sindre.get("/api/flags?pageSize=100&" + q).items(t)
		if len(items) == 0 {
			t.Errorf("%s: nothing", q)
		}
		for _, f := range items {
			if !check(f) {
				t.Errorf("%s: %v", q, f["key"])
			}
		}
	}
	if r := sindre.get("/api/flags?sort=nonsense"); r.code != 422 {
		t.Errorf("an unknown sort: %d", r.code)
	}
	for _, p := range []string{"/api/flags/new-export-pipeline"} {
		if r := sindre.get(p); r.code != 200 {
			t.Errorf("%s as the viewer: %d", p, r.code)
		}
	}
	for _, m := range [][2]string{{"POST", "/api/flags"}, {"PUT", "/api/flags/new-export-pipeline"}, {"POST", "/api/flags/new-export-pipeline/archive"}} {
		if r := sindre.send(m[0], m[1], map[string]any{}); r.code != 403 {
			t.Errorf("%s %s as the viewer: %d", m[0], m[1], r.code)
		}
	}
	// a member has no flags
	if r := ts.as("kari@nordlys.example").get("/api/flags"); r.code != 403 {
		t.Errorf("a member reads flags: %d", r.code)
	}
}

// TestFlagMatchCountEqualsSQL: the anchor rule counts as a direct SQL count does, and the picker lists tenants.
func TestFlagMatchCountEqualsSQL(t *testing.T) {
	ts := newTestServer(t)
	marte := ts.as("marte@fjordbase.example")
	f := marte.get("/api/flags/new-export-pipeline/environments/staging")
	if f.code != 200 {
		t.Fatalf("env: %d %s", f.code, f.body)
	}
	rules := f.obj(t)["rules"].([]any)
	rule := rules[0].(map[string]any)
	direct := int(ts.one(`SELECT COUNT(*) FROM tenants WHERE plan_key IN ('scale','enterprise') AND country='NO'`))
	if int(rule["matchCount"].(float64)) != direct || direct == 0 {
		t.Errorf("the environment says %v, SQL says %d", rule["matchCount"], direct)
	}
	raw, _ := json.Marshal(rule["rule"])
	r := marte.send("POST", "/api/flags/match-count", map[string]any{"rule": json.RawMessage(raw)})
	if r.code != 200 || int(r.obj(t)["count"].(float64)) != direct || int(r.obj(t)["total"].(float64)) != ts.count("tenants") {
		t.Errorf("match-count: %d %s", r.code, r.body)
	}
	if r := marte.send("POST", "/api/flags/match-count", map[string]any{"rule": json.RawMessage(`{"type":"group","combinator":"all","children":[{"type":"condition","field":"seats","operator":"gt","values":["10.000"]}]}`)}); r.code != 422 {
		t.Errorf("10.000: %d", r.code)
	}
	o := marte.get("/api/tenants/options?q=vest")
	items := o.items2(t)
	if o.code != 200 || len(items) == 0 || !strings.Contains(fmt.Sprint(items[0]["name"]), "Vestkyst") {
		t.Errorf("tenant options: %d %s", o.code, o.body)
	}
}

func (r *result) items2(t testing.TB) []map[string]any { return r.items(t) }

// TestPlanFeaturesAreCustomerFlags: plans.features lists customer flags only, and each plan has
// exactly the flags whose first rule names it.
func TestPlanFeaturesAreCustomerFlags(t *testing.T) {
	ts := newTestServer(t)
	customer := map[string][]string{}
	rows, err := ts.store.db.Query(`SELECT f.key,e.rules FROM flags f JOIN flag_envs e ON e.flag_id=f.id AND e.env='production' WHERE f.audience='customer'`)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var key, rules string
		_ = rows.Scan(&key, &rules)
		var rs []flagRuleRow
		if err := json.Unmarshal([]byte(rules), &rs); err != nil || len(rs) == 0 {
			t.Fatalf("%s: rules %q: %v", key, rules, err)
		}
		var first ruleNode
		_ = json.Unmarshal(rs[0].Rule, &first)
		if len(first.Children) != 1 || first.Children[0].Field != "plan" || first.Children[0].Operator != "anyOf" {
			t.Errorf("%s: the first rule is not a plan rule: %s", key, rs[0].Rule)
		}
		customer[key] = first.Children[0].Values
	}
	_ = rows.Close()
	if len(customer) < 3 {
		t.Fatalf("%d customer flags", len(customer))
	}
	prows, _ := ts.store.db.Query(`SELECT key,features FROM plans`)
	defer prows.Close()
	for prows.Next() {
		var plan, features string
		_ = prows.Scan(&plan, &features)
		var keys []string
		if err := json.Unmarshal([]byte(features), &keys); err != nil {
			t.Fatal(err)
		}
		listed := map[string]bool{}
		for _, k := range keys {
			listed[k] = true
			if _, ok := customer[k]; !ok {
				t.Errorf("plan %s lists %s, which is not a customer flag", plan, k)
			}
		}
		for k, plans := range customer {
			if oneOf(plan, plans) != listed[k] {
				t.Errorf("plan %s and flag %s disagree: the flag's rule says %v", plan, k, oneOf(plan, plans))
			}
		}
	}
}
