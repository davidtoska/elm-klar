package main

import (
	"encoding/json"
	"fmt"
	"reflect"
	"strings"
	"testing"
)

func overridePath(key, env string, tenant int64) string {
	return flagPath(key, fmt.Sprintf("/environments/%s/overrides/%d", env, tenant))
}

// TestFlagOverrides: put, list, delete; an override changes the evaluation (reason override); the
// note is at most 200 characters; production needs flag.publish and a comment in bulk; Sindre reads.
func TestFlagOverrides(t *testing.T) {
	ts := newTestServer(t)
	marte := ts.as("marte@fjordbase.example")
	tid := ts.tenantID("nordlys")
	key := "new-export-pipeline"
	base := flagPath(key, "/environments/production/overrides")
	if r := marte.send("PUT", overridePath(key, "production", tid), map[string]any{"variation": "maybe", "note": ""}); r.code != 422 || r.problem(t).Fields["variation"] == "" {
		t.Errorf("unknown variation: %d %s", r.code, r.body)
	}
	if r := marte.send("PUT", overridePath(key, "production", tid), map[string]any{"variation": "on", "note": strings.Repeat("x", 201)}); r.code != 422 || r.problem(t).Fields["note"] == "" {
		t.Errorf("long note: %d %s", r.code, r.body)
	}
	if r := marte.send("PUT", overridePath(key, "production", 99999999), map[string]any{"variation": "on"}); r.code != 422 {
		t.Errorf("unknown tenant: %d", r.code)
	}
	before := ts.count("flag_overrides")
	if r := marte.send("PUT", overridePath(key, "production", tid), map[string]any{"variation": "off", "note": "Keeps hitting a bug"}); r.code != 200 {
		t.Fatalf("put: %d %s", r.code, r.body)
	}
	if ts.count("flag_overrides") != before+1 {
		t.Errorf("rows %d, was %d", ts.count("flag_overrides"), before)
	}
	if ev := evalOf(t, marte, key, "production", tid); ev["reason"] != "override" || ev["variation"] != "off" {
		t.Errorf("evaluation: %v", ev)
	}
	list := marte.get(base).items(t)
	found := false
	for _, it := range list {
		found = found || it["tenantId"].(float64) == float64(tid) && it["note"] == "Keeps hitting a bug"
	}
	if !found {
		t.Errorf("the list lacks the override: %v", list)
	}
	if got := marte.get(flagPath(key, "/environments/production")).obj(t)["overrides"].(float64); int(got) != 1 {
		t.Errorf("env overrides count %v", got)
	}
	// replacing is the same route
	if r := marte.send("PUT", overridePath(key, "production", tid), map[string]any{"variation": "on"}); r.code != 200 || ts.count("flag_overrides") != before+1 {
		t.Errorf("replace: %d", r.code)
	}
	if r := marte.send("DELETE", overridePath(key, "production", tid), nil); r.code != 200 || ts.count("flag_overrides") != before {
		t.Errorf("delete: %d %s", r.code, r.body)
	}
	logged := ts.count("klar_audit")
	if r := marte.send("DELETE", overridePath(key, "production", tid), nil); r.code != 200 || ts.count("klar_audit") != logged {
		t.Errorf("delete twice: %d %s", r.code, r.body)
	}
	if ev := evalOf(t, marte, key, "production", tid); ev["reason"] == "override" {
		t.Errorf("still overridden: %v", ev)
	}
	// bulk: production needs a comment, then every target gets the override
	ids := []int64{tid, ts.tenantID("vestkyst")}
	body := map[string]any{"ids": ids, "variation": "on", "note": "Pilot", "comment": ""}
	if r := marte.send("POST", base+"/bulk", body); r.code != 422 || r.problem(t).Fields["comment"] == "" {
		t.Errorf("bulk without a comment: %d %s", r.code, r.body)
	}
	body["comment"] = "Pilot customers for the export"
	r := marte.send("POST", base+"/bulk", body)
	if r.code != 200 || len(r.obj(t)["results"].([]any)) != 2 || ts.count("flag_overrides") != before+2 {
		t.Fatalf("bulk: %d %s", r.code, r.body)
	}
	// staging needs no comment
	if r := marte.send("POST", flagPath(key, "/environments/staging/overrides/bulk"), map[string]any{"ids": ids, "variation": "on"}); r.code != 200 {
		t.Errorf("bulk staging: %d %s", r.code, r.body)
	}
	if r := marte.send("POST", base+"/bulk", map[string]any{"variation": "on", "comment": "Nothing chosen"}); r.code != 422 {
		t.Errorf("bulk with no target: %d", r.code)
	}
	if ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action LIKE 'flag.override%'`) < 4 {
		t.Errorf("overrides are audited")
	}
	sindre := ts.as("sindre@fjordbase.example")
	if r := sindre.get(base); r.code != 200 {
		t.Errorf("Sindre reads: %d", r.code)
	}
	if r := sindre.send("PUT", overridePath(key, "staging", tid), map[string]any{"variation": "on"}); r.code != 403 {
		t.Errorf("Sindre writes: %d", r.code)
	}
}

// TestFlagVersionsAndRevert: the history lists every save with its snapshot; reverting to n makes a
// new version whose snapshot equals n's; a stale version is 409.
func TestFlagVersionsAndRevert(t *testing.T) {
	ts := newTestServer(t)
	marte := ts.as("marte@fjordbase.example")
	key := "new-export-pipeline"
	path := flagPath(key, "/environments/production")
	_, version := envOf(t, marte, key, "production")
	if r := marte.send("PUT", path, draftBody(version, split(40), nil, "Forty percent")); r.code != 200 {
		t.Fatalf("save: %d %s", r.code, r.body)
	}
	r := marte.get(path + "/versions")
	items := r.items(t)
	if len(items) < 2 || int64(items[0]["n"].(float64)) != version+1 || items[0]["current"] != true || items[1]["current"] == true {
		t.Fatalf("versions: %s", r.body)
	}
	target := items[1]
	n := int64(target["n"].(float64))
	revert := path + fmt.Sprintf("/versions/%d/revert", n)
	if r := marte.send("POST", revert, map[string]any{"version": version, "comment": "Back again"}); r.code != 409 {
		t.Errorf("stale revert: %d", r.code)
	}
	if r := marte.send("POST", revert, map[string]any{"version": version + 1, "comment": ""}); r.code != 422 {
		t.Errorf("production revert without a comment: %d", r.code)
	}
	r = marte.send("POST", revert, map[string]any{"version": version + 1, "comment": "Back to the ten percent"})
	if r.code != 200 || int64(r.obj(t)["version"].(float64)) != version+2 {
		t.Fatalf("revert: %d %s", r.code, r.body)
	}
	now := marte.get(path + "/versions").items(t)
	var a, b any
	_ = json.Unmarshal([]byte(mustJSON(now[0]["snapshot"])), &a)
	_ = json.Unmarshal([]byte(mustJSON(target["snapshot"])), &b)
	if int64(now[0]["n"].(float64)) != version+2 || !reflect.DeepEqual(a, b) {
		t.Errorf("snapshot of the new version %v, of version %d %v", a, n, b)
	}
	if got := ts.one(`SELECT version FROM flag_envs WHERE env='production' AND flag_id=(SELECT id FROM flags WHERE key=?)`, key); got != version+2 {
		t.Errorf("env version %d", got)
	}
	if r := marte.send("POST", path+"/versions/9999/revert", map[string]any{"version": version + 2, "comment": "Nothing there"}); r.code != 404 {
		t.Errorf("unknown version: %d", r.code)
	}
	if ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='flag.revert'`) != 1 {
		t.Errorf("the revert is audited")
	}
}

// TestFeaturesHideInternalFlags: a member sees customer flags only, from the production evaluation,
// with no reason and no bucket; staff see every flag with the reason; an override moves a row.
func TestFeaturesHideInternalFlags(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	tid := ts.tenantID("nordlys")
	ts.exec(`DELETE FROM sso_connections WHERE tenant_id=?`, tid) // a connection would make single sign-on count as included
	path := fmt.Sprintf("/api/tenants/%d/features", tid)
	r := kari.get(path)
	if r.code != 200 {
		t.Fatalf("features: %d %s", r.code, r.body)
	}
	text := string(r.body)
	for _, bad := range []string{"new-export-pipeline", "reason", "bucket", "ruleIndex", "fallthrough"} {
		if strings.Contains(text, bad) {
			t.Errorf("the member's answer holds %q: %s", bad, text)
		}
	}
	internal := ts.one(`SELECT COUNT(*) FROM flags WHERE audience='internal'`)
	items := r.items(t)
	if int64(len(items)) != ts.one(`SELECT COUNT(*) FROM flags WHERE audience='customer'`) || internal == 0 {
		t.Fatalf("items %d: %s", len(items), text)
	}
	locked := ""
	for _, it := range items {
		if it["included"] == false {
			locked = it["key"].(string)
			if it["availableOn"] == "" || it["availableOn"] == nil {
				t.Errorf("a locked feature names its plan: %v", it)
			}
		}
	}
	if locked == "" {
		t.Fatalf("a Growth tenant lacks one feature: %s", text)
	}
	// staff: every flag with a reason; an override on the locked feature flips the row
	marte := ts.as("marte@fjordbase.example")
	ev := marte.get(fmt.Sprintf("/api/flags/evaluate-all?tenant=%d&env=production", tid))
	if ev.code != 200 || !strings.Contains(string(ev.body), "new-export-pipeline") || !strings.Contains(string(ev.body), "reason") {
		t.Fatalf("evaluate-all: %d %s", ev.code, ev.body)
	}
	if r := marte.send("PUT", overridePath(locked, "production", tid), map[string]any{"variation": "on", "note": "Pilot"}); r.code != 200 {
		t.Fatalf("override: %d %s", r.code, r.body)
	}
	row := func(c *client) map[string]any {
		for _, it := range c.get(fmt.Sprintf("/api/flags/evaluate-all?tenant=%d&env=production", tid)).items(t) {
			if it["key"] == locked {
				return it
			}
		}
		return nil
	}
	if got := row(marte); got == nil || got["evaluation"].(map[string]any)["reason"] != "override" {
		t.Errorf("staff row: %v", got)
	}
	for _, it := range kari.get(path).items(t) {
		if it["key"] == locked && it["included"] != true {
			t.Errorf("the member still lacks %s: %v", locked, it)
		}
	}
	// Kari cannot read the staff view
	if r := kari.get(fmt.Sprintf("/api/flags/evaluate-all?tenant=%d", tid)); r.code == 200 {
		t.Errorf("a member read evaluate-all")
	}
}

// TestFlagsDifferFilter: copying staging's targeting into production and saving makes the two
// environments equal, so the flag leaves the differs filter.
func TestFlagsDifferFilter(t *testing.T) {
	ts := newTestServer(t)
	marte := ts.as("marte@fjordbase.example")
	key := "new-export-pipeline"
	differs := func() bool {
		for _, f := range marte.get("/api/flags?differs=true&pageSize=100").items(t) {
			if f["key"] == key {
				return true
			}
		}
		return false
	}
	if !differs() {
		t.Fatalf("the anchor starts out different")
	}
	stage, _ := envOf(t, marte, key, "staging")
	_, version := envOf(t, marte, key, "production")
	body := map[string]any{"version": version, "enabled": stage["enabled"], "offVariation": stage["offVariation"], "fallthrough": stage["fallthrough"], "rules": plain(stage["rules"]), "comment": "Copied from staging"}
	if r := marte.send("PUT", flagPath(key, "/environments/production"), body); r.code != 200 {
		t.Fatalf("save: %d %s", r.code, r.body)
	}
	if differs() {
		t.Errorf("still differs after the copy")
	}
}

// plain drops the fields an answer adds to a rule (matchCount) so it can be sent back as a draft.
func plain(v any) []map[string]any {
	out := []map[string]any{}
	for _, r := range v.([]any) {
		m := r.(map[string]any)
		out = append(out, map[string]any{"id": m["id"], "name": m["name"], "rule": m["rule"], "serve": m["serve"]})
	}
	return out
}
