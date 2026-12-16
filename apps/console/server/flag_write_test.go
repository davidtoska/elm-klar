package main

import (
	"encoding/json"
	"testing"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// problem reads an error body.
func (r *result) problem(t testing.TB) Problem {
	t.Helper()
	var p Problem
	_ = json.Unmarshal(r.body, &p)
	return p
}

// envOf reads one environment and the version to send with a change.
func envOf(t *testing.T, c *client, key, env string) (map[string]any, int64) {
	t.Helper()
	r := c.get(flagPath(key, "/environments/"+env))
	if r.code != 200 {
		t.Fatalf("env %s %s: %d %s", key, env, r.code, r.body)
	}
	o := r.obj(t)
	return o, int64(o["version"].(float64))
}

func split(on int) map[string]any {
	return map[string]any{"rollout": []map[string]any{{"variation": "on", "weight": on}, {"variation": "off", "weight": 100 - on}}}
}

var scaleRule = json.RawMessage(`{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"plan","operator":"is","values":["scale"]}]}`)

func draftBody(version int64, fall map[string]any, rules []map[string]any, comment string) map[string]any {
	if rules == nil {
		rules = []map[string]any{}
	}
	return map[string]any{"version": version, "enabled": true, "offVariation": "off", "fallthrough": fall, "rules": rules, "comment": comment}
}

// TestFlagSaveNeedsCommentInProduction: production needs a comment and flag.publish; staging takes
// flag.write alone; a save writes a version row, moves the version and the snapshot hash.
func TestFlagSaveNeedsCommentInProduction(t *testing.T) {
	ts := newTestServer(t)
	marte := ts.as("marte@fjordbase.example")
	path := flagPath("new-export-pipeline", "/environments/production")
	_, version := envOf(t, marte, "new-export-pipeline", "production")
	rules := []map[string]any{{"id": 0, "name": "Scale", "rule": scaleRule, "serve": map[string]any{"variation": "on"}}}
	r := marte.send("PUT", path, draftBody(version, split(10), rules, "  "))
	if r.code != 422 || r.problem(t).Fields["comment"] == "" {
		t.Fatalf("no comment in production: %d %s", r.code, r.body)
	}
	hash := func() string {
		var h string
		_ = ts.store.db.QueryRow(`SELECT snapshot_hash FROM flag_envs WHERE env='production' AND flag_id=(SELECT id FROM flags WHERE key='new-export-pipeline')`).Scan(&h)
		return h
	}
	before := hash()
	versions := ts.count("flag_versions")
	r = marte.send("PUT", path, draftBody(version, split(10), rules, "Scale customers first"))
	if r.code != 200 {
		t.Fatalf("save with a comment: %d %s", r.code, r.body)
	}
	o := r.obj(t)
	if int64(o["version"].(float64)) != version+1 || ts.count("flag_versions") != versions+1 || hash() == before {
		t.Errorf("version %v (was %d), versions %d (was %d)", o["version"], version, ts.count("flag_versions"), versions)
	}
	saved := o["rules"].([]any)[0].(map[string]any)
	direct := int(ts.one(`SELECT COUNT(*) FROM tenants WHERE plan_key='scale'`))
	if saved["id"].(float64) < 1 || int(saved["matchCount"].(float64)) != direct || o["last"].(map[string]any)["comment"] != "Scale customers first" {
		t.Errorf("the saved rule: %v, last %v (want %d matches)", saved, o["last"], direct)
	}
	// the switch takes the same rules: a comment in production, none needed in staging
	if r := marte.send("POST", path+"/toggle", map[string]any{"version": version + 1, "enabled": false, "comment": ""}); r.code != 422 {
		t.Errorf("toggle without a comment: %d", r.code)
	}
	_, sv := envOf(t, marte, "new-export-pipeline", "staging")
	if r := marte.send("POST", flagPath("new-export-pipeline", "/environments/staging/toggle"), map[string]any{"version": sv, "enabled": false, "comment": ""}); r.code != 200 || r.obj(t)["enabled"] != false {
		t.Errorf("toggle staging: %d %s", r.code, r.body)
	}
	// a user with flag.write alone may change staging and gets 403 on production
	staffPlatform["flagwriter"] = []string{"flag.read", "flag.write"}
	t.Cleanup(func() { delete(staffPlatform, "flagwriter") })
	if _, err := ts.store.db.Exec(`INSERT INTO users(kind,staff_role,email,name,password_hash,created_at) VALUES('staff','flagwriter','writer@fjordbase.example','Test Writer',?,'2026-12-01T00:00:00Z')`, klar.HashPassword("writer-pass-1")); err != nil {
		t.Fatal(err)
	}
	writer := ts.anon()
	if r := writer.send("POST", "/api/session", map[string]any{"email": "writer@fjordbase.example", "password": "writer-pass-1"}); r.code != 200 {
		t.Fatalf("sign in the writer: %d %s", r.code, r.body)
	}
	_, version = envOf(t, writer, "new-export-pipeline", "production")
	if r := writer.send("PUT", path, draftBody(version, split(20), nil, "Twenty percent now")); r.code != 403 {
		t.Errorf("flag.write on production: %d %s", r.code, r.body)
	}
	_, sv = envOf(t, writer, "new-export-pipeline", "staging")
	if r := writer.send("PUT", flagPath("new-export-pipeline", "/environments/staging"), draftBody(sv, split(30), nil, "")); r.code != 200 {
		t.Errorf("flag.write on staging: %d %s", r.code, r.body)
	}
	// Sindre reads only
	sindre := ts.as("sindre@fjordbase.example")
	if r := sindre.send("PUT", flagPath("new-export-pipeline", "/environments/staging"), draftBody(sv+1, split(30), nil, "")); r.code != 403 {
		t.Errorf("Sindre: %d", r.code)
	}
}

// TestFlagEnvConflict: a save with a version that moved is 409 with the environment as it is now,
// including who saved it and their comment; nothing is written.
func TestFlagEnvConflict(t *testing.T) {
	ts := newTestServer(t)
	marte := ts.as("marte@fjordbase.example")
	astrid := ts.as("astrid@fjordbase.example")
	path := flagPath("new-export-pipeline", "/environments/production")
	_, version := envOf(t, marte, "new-export-pipeline", "production")
	if r := astrid.send("PUT", path, draftBody(version, split(15), nil, "Astrid raised it to 15")); r.code != 200 {
		t.Fatalf("Astrid's save: %d %s", r.code, r.body)
	}
	versions := ts.count("flag_versions")
	r := marte.send("PUT", path, draftBody(version, split(25), nil, "Marte raises it to 25"))
	if r.code != 409 || r.problem(t).Code != "conflict" {
		t.Fatalf("stale save: %d %s", r.code, r.body)
	}
	var body struct {
		Current struct {
			Version int64 `json:"version"`
			Last    struct {
				By      string `json:"by"`
				Comment string `json:"comment"`
			} `json:"last"`
		} `json:"current"`
	}
	if err := json.Unmarshal(r.body, &body); err != nil || body.Current.Version != version+1 || body.Current.Last.By != "Astrid Lund" || body.Current.Last.Comment != "Astrid raised it to 15" {
		t.Errorf("the conflict body: %s", r.body)
	}
	if ts.count("flag_versions") != versions {
		t.Errorf("a refused save wrote a version")
	}
	if r := marte.send("POST", path+"/toggle", map[string]any{"version": version, "enabled": false, "comment": "Switching off"}); r.code != 409 {
		t.Errorf("stale toggle: %d", r.code)
	}
}

// TestExposureDiff: raising a split only adds tenants, lowering only removes; the numbers agree
// with the exposure after the save; a draft that does not hold is 422 on its field.
func TestExposureDiff(t *testing.T) {
	ts := newTestServer(t)
	marte := ts.as("marte@fjordbase.example")
	path := flagPath("new-export-pipeline", "/environments/production")
	_, version := envOf(t, marte, "new-export-pipeline", "production")
	diff := func(body map[string]any) map[string]any {
		t.Helper()
		r := marte.send("POST", path+"/exposure-diff", body)
		if r.code != 200 {
			t.Fatalf("diff: %d %s", r.code, r.body)
		}
		return r.obj(t)
	}
	n := func(o map[string]any, k string) int { return int(o[k].(float64)) }
	up := diff(draftBody(0, split(25), nil, ""))
	if n(up, "removed") != 0 || n(up, "added") != n(up, "after")-n(up, "before") || n(up, "after") <= n(up, "before") || n(up, "total") != ts.count("tenants") {
		t.Errorf("10 to 25: %v", up)
	}
	down := diff(draftBody(0, split(5), nil, ""))
	if n(down, "added") != 0 || n(down, "removed") == 0 {
		t.Errorf("10 to 5: %v", down)
	}
	if r := marte.send("PUT", path, draftBody(version, split(25), nil, "Raise to 25 %")); r.code != 200 {
		t.Fatalf("save: %d %s", r.code, r.body)
	}
	e := marte.get(path + "/exposure").obj(t)
	on := int(e["variations"].([]any)[0].(map[string]any)["count"].(float64))
	if on != n(up, "after") {
		t.Errorf("exposure after the save %d, the diff said %d", on, n(up, "after"))
	}
	same := diff(draftBody(0, split(25), nil, ""))
	if n(same, "added") != 0 || n(same, "removed") != 0 || n(same, "changed") != 0 {
		t.Errorf("the stored draft changes nothing: %v", same)
	}
	bad := []map[string]any{{"id": 0, "name": "x", "rule": json.RawMessage(`{"type":"group","combinator":"all","children":[{"type":"condition","field":"secret","operator":"is","values":["a"]}]}`), "serve": map[string]any{"variation": "on"}}}
	r := marte.send("POST", path+"/exposure-diff", draftBody(0, split(25), bad, ""))
	if r.code != 422 || r.problem(t).Fields["rules.0.rule"] == "" {
		t.Errorf("an unknown field: %d %s", r.code, r.body)
	}
}

// TestSplitWeights: weights are whole numbers from 0 to 100 that sum to 100, on known variations,
// each once; a serve is one variation or a split; at most 20 rules.
func TestSplitWeights(t *testing.T) {
	ts := newTestServer(t)
	marte := ts.as("marte@fjordbase.example")
	path := flagPath("new-export-pipeline", "/environments/staging")
	_, version := envOf(t, marte, "new-export-pipeline", "staging")
	w := func(pairs ...any) map[string]any {
		var out []map[string]any
		for i := 0; i+1 < len(pairs); i += 2 {
			out = append(out, map[string]any{"variation": pairs[i], "weight": pairs[i+1]})
		}
		return map[string]any{"rollout": out}
	}
	for name, fall := range map[string]map[string]any{
		"sum 90":        w("on", 40, "off", 50),
		"fraction":      w("on", 12.5, "off", 87.5),
		"negative":      w("on", -10, "off", 110),
		"unknown":       w("on", 50, "maybe", 50),
		"twice":         w("on", 50, "on", 50),
		"nothing":       {},
		"both":          {"variation": "on", "rollout": []map[string]any{{"variation": "on", "weight": 100}}},
		"unknown fixed": {"variation": "maybe"},
	} {
		r := marte.send("PUT", path, draftBody(version, fall, nil, ""))
		p := r.problem(t)
		if r.code != 422 || p.Fields["fallthrough"] == "" && p.Fields["fallthrough.rollout"] == "" {
			t.Errorf("%s: %d %s", name, r.code, r.body)
		}
	}
	many := []map[string]any{}
	for i := 0; i < 21; i++ {
		many = append(many, map[string]any{"id": 0, "name": "", "rule": scaleRule, "serve": map[string]any{"variation": "on"}})
	}
	if r := marte.send("PUT", path, draftBody(version, split(50), many, "")); r.code != 422 || r.problem(t).Fields["rules"] == "" {
		t.Errorf("21 rules: %d", r.code)
	}
	body := draftBody(version, split(50), []map[string]any{{"id": 0, "name": "Half of Scale", "rule": scaleRule, "serve": split(50)}}, "")
	body["offVariation"] = "maybe"
	if r := marte.send("PUT", path, body); r.code != 422 || r.problem(t).Fields["offVariation"] == "" {
		t.Errorf("unknown off variation: %d", r.code)
	}
	body["offVariation"] = "off"
	if r := marte.send("PUT", path, body); r.code != 200 {
		t.Errorf("a split on a rule: %d %s", r.code, r.body)
	}
	if r := marte.send("PUT", path, body); r.code != 409 {
		t.Errorf("the same version twice: %d", r.code)
	}
}
