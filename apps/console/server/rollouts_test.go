package main

import (
	"fmt"
	"testing"
	"time"
)

func rolloutBody(flag, env string) map[string]any {
	return map[string]any{"flagKey": flag, "env": env, "variation": "on"}
}

func rolloutPath(id int64, rest string) string { return fmt.Sprintf("/api/rollouts/%d%s", id, rest) }

// rolloutOfResult reads the card out of an answer.
func rolloutOfResult(t *testing.T, r *result) (int64, map[string]any) {
	t.Helper()
	m := r.obj(t)["rollout"].(map[string]any)
	return int64(m["id"].(float64)), m
}

// soaked moves the start of the stage of a rollout back, so that the soak time has passed.
func (ts *testServer) soaked(id int64) {
	ts.t.Helper()
	if _, err := ts.store.db.Exec(`UPDATE rollouts SET stage_started_at=? WHERE id=?`, stamp(testNow.Add(-72*time.Hour)), id); err != nil {
		ts.t.Fatal(err)
	}
}

func TestRolloutAdvanceRules(t *testing.T) {
	ts := newTestServer(t)
	if _, err := ts.store.db.Exec(`DELETE FROM rollouts`); err != nil {
		t.Fatal(err)
	}
	marte := ts.as("marte@fjordbase.example")
	sindre := ts.as("sindre@fjordbase.example")
	if r := sindre.send("POST", "/api/rollouts", rolloutBody("new-export-pipeline", "staging")); r.code != 403 {
		t.Fatalf("a viewer creates: %d", r.code)
	}
	if r := marte.send("POST", "/api/rollouts", map[string]any{"flagKey": "new-export-pipeline", "env": "staging", "variation": "off"}); r.code != 422 {
		t.Errorf("the off variation: %d %s", r.code, r.body)
	}
	if r := marte.send("POST", "/api/rollouts", map[string]any{"flagKey": "new-export-pipeline", "env": "staging", "variation": "on", "stages": []int{10, 5, 100}}); r.code != 422 {
		t.Errorf("stages falling: %d %s", r.code, r.body)
	}
	r := marte.send("POST", "/api/rollouts", rolloutBody("new-export-pipeline", "staging"))
	if r.code != 201 {
		t.Fatalf("create: %d %s", r.code, r.body)
	}
	id, card := rolloutOfResult(t, r)
	if card["status"] != "draft" || card["stage"].(float64) != -1 || card["percent"].(float64) != 0 {
		t.Errorf("a draft: %v", card)
	}
	if r := marte.send("POST", "/api/rollouts", rolloutBody("new-export-pipeline", "staging")); r.code != 409 || r.problem(t).Code != "rolloutExists" {
		t.Errorf("a second rollout: %d %s", r.code, r.body)
	}
	if r := marte.send("POST", rolloutPath(id, "/pause"), map[string]any{}); r.code != 409 || r.problem(t).Code != "notRunning" {
		t.Errorf("pause a draft: %d %s", r.code, r.body)
	}
	versions := ts.count("flag_versions")
	// the draft starts at 1 %, and the step is a flag version
	r = marte.send("POST", rolloutPath(id, "/advance"), map[string]any{})
	if r.code != 200 {
		t.Fatalf("start: %d %s", r.code, r.body)
	}
	if _, card = rolloutOfResult(t, r); card["status"] != "running" || card["percent"].(float64) != 1 || ts.count("flag_versions") != versions+1 {
		t.Errorf("started: %v, versions %d -> %d", card, versions, ts.count("flag_versions"))
	}
	env, _ := envOf(t, marte, "new-export-pipeline", "staging")
	if env["rollout"] == nil || env["percent"].(float64) != 1 {
		t.Errorf("the environment: rollout %v, percent %v", env["rollout"], env["percent"])
	}
	// the soak time has not passed: 409 with the time it can move on
	r = marte.send("POST", rolloutPath(id, "/advance"), map[string]any{})
	if r.code != 409 || r.problem(t).Code != "soakNotElapsed" {
		t.Fatalf("early advance: %d %s", r.code, r.body)
	}
	if cur, ok := r.problem(t).Current.(map[string]any); !ok || cur["availableAt"] == nil {
		t.Errorf("no availableAt: %s", r.body)
	}
	if r := marte.send("POST", rolloutPath(id, "/advance"), map[string]any{"force": true, "comment": "no"}); r.code != 422 {
		t.Errorf("force without a comment: %d %s", r.code, r.body)
	}
	r = marte.send("POST", rolloutPath(id, "/advance"), map[string]any{"force": true, "comment": "Checked the dashboards, moving early"})
	if r.code != 200 {
		t.Fatalf("force: %d %s", r.code, r.body)
	}
	if _, card = rolloutOfResult(t, r); card["percent"].(float64) != 10 {
		t.Errorf("forced: %v", card)
	}
	// a stale version is the conflict
	ts.soaked(id)
	if r := marte.send("POST", rolloutPath(id, "/advance"), map[string]any{"version": 1}); r.code != 409 || r.problem(t).Code != "conflict" {
		t.Errorf("stale: %d %s", r.code, r.body)
	}
	for _, want := range []float64{25, 50, 100} {
		r = marte.send("POST", rolloutPath(id, "/advance"), map[string]any{})
		if r.code != 200 {
			t.Fatalf("advance to %v: %d %s", want, r.code, r.body)
		}
		if _, card = rolloutOfResult(t, r); card["percent"].(float64) != want {
			t.Errorf("stage: %v", card)
		}
		ts.soaked(id)
	}
	if r := marte.send("POST", rolloutPath(id, "/advance"), map[string]any{}); r.code != 409 || r.problem(t).Code != "lastStage" {
		t.Errorf("past the last stage: %d %s", r.code, r.body)
	}
	if r := marte.send("POST", rolloutPath(id, "/complete"), map[string]any{}); r.code != 200 {
		t.Fatalf("complete: %d %s", r.code, r.body)
	}
	env, _ = envOf(t, marte, "new-export-pipeline", "staging")
	if env["rollout"] != nil || env["percent"].(float64) != 100 {
		t.Errorf("after completing: rollout %v percent %v", env["rollout"], env["percent"])
	}
	if r := marte.send("POST", rolloutPath(id, "/rollback"), map[string]any{}); r.code != 409 || r.problem(t).Code != "rolloutEnded" {
		t.Errorf("roll back an ended rollout: %d %s", r.code, r.body)
	}
	// pause, resume, roll back; the list and the card
	r = marte.send("POST", "/api/rollouts", rolloutBody("new-export-pipeline", "production"))
	if r.code != 201 {
		t.Fatalf("create production: %d %s", r.code, r.body)
	}
	pid, _ := rolloutOfResult(t, r)
	if r := marte.send("POST", rolloutPath(pid, "/advance"), map[string]any{}); r.code != 200 {
		t.Fatalf("start production: %d %s", r.code, r.body)
	}
	if r := marte.send("POST", rolloutPath(pid, "/pause"), map[string]any{}); r.code != 200 {
		t.Fatalf("pause: %d %s", r.code, r.body)
	}
	if r := marte.send("POST", rolloutPath(pid, "/advance"), map[string]any{}); r.code != 409 || r.problem(t).Code != "rolloutPaused" {
		t.Errorf("advance a paused rollout: %d %s", r.code, r.body)
	}
	if r := marte.send("POST", rolloutPath(pid, "/resume"), map[string]any{}); r.code != 200 {
		t.Fatalf("resume: %d %s", r.code, r.body)
	}
	g := marte.get(rolloutPath(pid, ""))
	if g.code != 200 || g.obj(t)["exposed"] == nil || g.obj(t)["unexposed"] == nil {
		t.Errorf("the card: %d %s", g.code, g.body)
	}
	if r := marte.send("POST", rolloutPath(pid, "/rollback"), map[string]any{}); r.code != 200 {
		t.Fatalf("rollback: %d %s", r.code, r.body)
	}
	if env, _ = envOf(t, marte, "new-export-pipeline", "production"); env["percent"].(float64) != 0 {
		t.Errorf("rolled back: %v", env["percent"])
	}
	l := marte.get("/api/rollouts")
	if l.code != 200 || len(l.items(t)) != 2 {
		t.Errorf("the list: %d %s", l.code, l.body)
	}
	if r := sindre.get("/api/rollouts"); r.code != 200 {
		t.Errorf("a viewer reads: %d", r.code)
	}
	if r := sindre.send("POST", rolloutPath(pid, "/pause"), map[string]any{}); r.code != 403 {
		t.Errorf("a viewer pauses: %d", r.code)
	}
	if r := marte.get(rolloutPath(99999, "")); r.code != 404 {
		t.Errorf("unknown: %d", r.code)
	}
}

func TestRolloutOwnsFallthrough(t *testing.T) {
	ts := newTestServer(t)
	if _, err := ts.store.db.Exec(`DELETE FROM rollouts`); err != nil {
		t.Fatal(err)
	}
	marte := ts.as("marte@fjordbase.example")
	path := flagPath("new-export-pipeline", "/environments/production")
	r := marte.send("POST", "/api/rollouts", rolloutBody("new-export-pipeline", "production"))
	id, _ := rolloutOfResult(t, r)
	if r := marte.send("POST", rolloutPath(id, "/advance"), map[string]any{}); r.code != 200 {
		t.Fatalf("start: %d %s", r.code, r.body)
	}
	_, version := envOf(t, marte, "new-export-pipeline", "production")
	if r := marte.send("PUT", path, draftBody(version, split(40), nil, "Trying to change the split")); r.code != 409 || r.problem(t).Code != "rolloutOwnsFallthrough" {
		t.Fatalf("a change to the fallthrough: %d %s", r.code, r.body)
	}
	// the same fallthrough, another off variation switch or rule list, is not the rollout's business
	if r := marte.send("POST", path+"/toggle", map[string]any{"version": version, "enabled": true, "comment": "Still on"}); r.code != 200 {
		t.Errorf("toggle: %d %s", r.code, r.body)
	}
	if r := marte.send("POST", rolloutPath(id, "/pause"), map[string]any{}); r.code != 200 {
		t.Fatalf("pause: %d %s", r.code, r.body)
	}
	_, version = envOf(t, marte, "new-export-pipeline", "production")
	if r := marte.send("PUT", path, draftBody(version, split(40), nil, "Paused still owns it")); r.code != 409 {
		t.Errorf("a paused rollout owns it too: %d %s", r.code, r.body)
	}
	if r := marte.send("POST", rolloutPath(id, "/rollback"), map[string]any{}); r.code != 200 {
		t.Fatalf("rollback: %d %s", r.code, r.body)
	}
	_, version = envOf(t, marte, "new-export-pipeline", "production")
	if r := marte.send("PUT", path, draftBody(version, split(40), nil, "Free again after the rollback")); r.code != 200 {
		t.Errorf("after the rollout: %d %s", r.code, r.body)
	}
}

func TestRolloutGuardPauses(t *testing.T) {
	ts := newTestServer(t)
	db := ts.store.db
	for _, q := range []string{`DELETE FROM rollouts`, `DELETE FROM api_requests`, `DELETE FROM delivery_attempts`, `DELETE FROM deliveries`} {
		if _, err := db.Exec(q); err != nil {
			t.Fatal(err)
		}
	}
	marte := ts.as("marte@fjordbase.example")
	var flagID int64
	var owner int64
	salt := ts.saltOf("new-export-pipeline")
	if err := db.QueryRow(`SELECT id,COALESCE(owner_id,0) FROM flags WHERE key='new-export-pipeline'`).Scan(&flagID, &owner); err != nil {
		t.Fatal(err)
	}
	var key int64
	if err := db.QueryRow(`SELECT id FROM api_keys ORDER BY id LIMIT 1`).Scan(&key); err != nil {
		t.Fatal(err)
	}
	r := marte.send("POST", "/api/rollouts", rolloutBody("new-export-pipeline", "production"))
	id, _ := rolloutOfResult(t, r)
	if r := marte.send("POST", rolloutPath(id, "/advance"), map[string]any{}); r.code != 200 {
		t.Fatalf("start: %d %s", r.code, r.body)
	}
	ts.soaked(id)
	if r := marte.send("POST", rolloutPath(id, "/advance"), map[string]any{}); r.code != 200 {
		t.Fatalf("to 10 %%: %d %s", r.code, r.body)
	}
	// every tenant under 10 % is exposed: give each of them failing requests, the others good ones
	rows, err := db.Query(`SELECT id,slug FROM tenants`)
	if err != nil {
		t.Fatal(err)
	}
	var in, out []int64
	for rows.Next() {
		var tid int64
		var slug string
		if err := rows.Scan(&tid, &slug); err != nil {
			t.Fatal(err)
		}
		if bucketOf(salt, slug) < 10 {
			in = append(in, tid)
		} else {
			out = append(out, tid)
		}
	}
	_ = rows.Close()
	if len(in) == 0 || len(out) == 0 {
		t.Skipf("the small seed has no tenant on each side: %d exposed, %d not", len(in), len(out))
	}
	n := 0
	add := func(tenant int64, status int) {
		n++
		if _, err := db.Exec(`INSERT INTO api_requests(public_id,tenant_id,key_id,at,method,path,status) VALUES(?,?,?,?,'GET','/v1/x',?)`,
			fmt.Sprintf("req-guard-%d", n), tenant, key, stamp(testNow.Add(-time.Hour)), status); err != nil {
			t.Fatal(err)
		}
	}
	for i := 0; i < 40; i++ {
		add(in[i%len(in)], 200)
		add(out[i%len(out)], 200)
	}
	if err := stepRolloutGuard(db, testNow, nil); err != nil {
		t.Fatal(err)
	}
	if st := ts.one(`SELECT paused_by_guard FROM rollouts WHERE id=?`, id); st != 0 {
		t.Fatalf("a healthy rollout was paused")
	}
	for i := 0; i < 20; i++ {
		add(in[i%len(in)], 500)
	}
	// the guard looks at a rollout every ten minutes: not again at once
	if err := stepRolloutGuard(db, testNow.Add(time.Minute), nil); err != nil {
		t.Fatal(err)
	}
	if st := ts.one(`SELECT paused_by_guard FROM rollouts WHERE id=?`, id); st != 0 {
		t.Fatalf("the guard looked again within ten minutes")
	}
	notes := ts.count("klar_notifications")
	if err := stepRolloutGuard(db, testNow.Add(20*time.Minute), nil); err != nil {
		t.Fatal(err)
	}
	var status string
	var guard int
	if err := db.QueryRow(`SELECT status,paused_by_guard FROM rollouts WHERE id=?`, id).Scan(&status, &guard); err != nil || status != "paused" || guard != 1 {
		t.Fatalf("after the sweep: %s %d %v", status, guard, err)
	}
	if owner != 0 && ts.count("klar_notifications") != notes+1 {
		t.Errorf("no notification to the owner")
	}
	if ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='rollout.guardPause'`) != 1 {
		t.Errorf("no audit row of the guard")
	}
	card := marte.get(rolloutPath(id, "")).obj(t)
	if card["guardWouldPause"] != "api" || card["rollout"].(map[string]any)["pausedByGuard"] != true {
		t.Errorf("the card: %v", card)
	}
	// a person resumes it
	if r := marte.send("POST", rolloutPath(id, "/resume"), map[string]any{}); r.code != 200 {
		t.Fatalf("resume: %d %s", r.code, r.body)
	}
	if ts.one(`SELECT paused_by_guard FROM rollouts WHERE id=?`, id) != 0 {
		t.Errorf("a resumed rollout is still marked as paused by the guard")
	}
}

func TestRolloutsSeeded(t *testing.T) {
	ts := newTestServer(t)
	for _, status := range []string{"running", "paused", "completed", "rolledBack"} {
		if ts.one(`SELECT COUNT(*) FROM rollouts WHERE status=?`, status) == 0 {
			t.Errorf("no %s rollout in the seed", status)
		}
	}
	if ts.one(`SELECT COUNT(*) FROM rollouts WHERE paused_by_guard=1`) != 1 {
		t.Errorf("one rollout is paused by the guard")
	}
	if ts.one(`SELECT COUNT(*) FROM (SELECT flag_id,env FROM rollouts WHERE status IN ('draft','running','paused') GROUP BY flag_id,env HAVING COUNT(*)>1)`) != 0 {
		t.Errorf("two open rollouts on one flag and environment")
	}
}
