package main

import (
	"testing"
	"time"
)

func (x *testServer) sync(at time.Time) {
	x.t.Helper()
	if err := syncErrors(x.store.db, at); err != nil {
		x.t.Fatal(err)
	}
}

// errorLine writes one more line of a group's kind at a moment.
func (x *testServer) errorLine(finger int64, at time.Time) {
	x.t.Helper()
	x.mustExec(`INSERT INTO logs(ts,service_id,host_id,level,template_id,message,fingerprint) SELECT ?,?,(SELECT id FROM hosts WHERE service_id=? LIMIT 1),4,?,'connection refused by upstream',?`,
		at.UnixMilli(), finger/100, finger/100, finger%100-1, finger)
}

func (x *testServer) errorGroup(id int64) map[string]any {
	x.t.Helper()
	w := x.get("engineer", "/api/errors/"+fmtID(id))
	expect(x.t, w, 200)
	return asMap(x.t, w)
}

// paymentsGroup is the group of refused connections in payments, made when the seed has none.
func (x *testServer) paymentsGroup() (id, finger int64) {
	service := x.scalar(`SELECT id FROM services WHERE key='payments'`)
	finger = service*100 + 12
	x.errorLine(finger, testNow.Add(-30*time.Minute))
	x.sync(testNow)
	return x.scalar(`SELECT id FROM error_groups WHERE fingerprint=?`, finger), finger
}

// The events of every group are the lines with its fingerprint, after the seed, after a step and after old lines leave.
func TestErrorCounts(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	check := func(when string) {
		t.Helper()
		if n := x.scalar(`SELECT COUNT(*) FROM error_groups g JOIN error_group_counters k ON k.group_id=g.id WHERE k.events<>(SELECT COUNT(*) FROM logs WHERE fingerprint=g.fingerprint)`); n != 0 {
			t.Fatalf("%s: %d groups with a wrong count", when, n)
		}
		if n := x.scalar(`SELECT COUNT(DISTINCT fingerprint) FROM logs WHERE fingerprint NOT IN(SELECT fingerprint FROM error_groups)`); n != 0 {
			t.Fatalf("%s: %d fingerprints without a group", when, n)
		}
	}
	if x.count("error_groups") < 8 || x.count("error_templates") != 25 {
		t.Fatalf("%d groups, %d templates", x.count("error_groups"), x.count("error_templates"))
	}
	check("seed")
	id, _ := x.paymentsGroup()
	check("a line more")
	x.mustExec(`DELETE FROM logs WHERE ts<?`, testNow.Add(-20*time.Minute).UnixMilli())
	x.sync(testNow)
	check("lines gone")
	d := x.errorGroup(id)
	events := asMap(t, x.get("engineer", "/api/errors/"+fmtID(id)+"/events"))
	if len(events["items"].([]any)) != int(d["events"].(float64)) {
		t.Fatalf("%v events, %d listed", d["events"], len(events["items"].([]any)))
	}
	own := 0
	for _, f := range d["frames"].([]any) {
		if f.(map[string]any)["inApp"] == true {
			own++
		}
	}
	if n := len(d["frames"].([]any)); own != 1 || n < 6 || n > 12 {
		t.Fatalf("%d frames, %d of the service's own", n, own)
	}
}

// A line after the group was resolved reopens it, names the deploy in force and tells the assignee; a line from before
// does not. The version is a person's alone.
func TestErrorRegression(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	id, finger := x.paymentsGroup()
	path := "/api/errors/" + fmtID(id)
	who := x.userID("Aisha")
	version := x.errorGroup(id)["version"]
	w := x.send("lead", "PATCH", path, map[string]any{"status": "resolved", "assigneeId": who, "version": version})
	expect(t, w, 200)
	version = asMap(t, w)["version"]
	x.errorLine(finger, testNow.Add(-time.Minute))
	x.sync(testNow)
	if d := x.errorGroup(id); d["status"] != "resolved" {
		t.Fatalf("a line from before reopened it: %v", d["status"])
	}
	x.mustExec(`INSERT INTO deploys(service_id,version_tag,commit_sha,author_id,at,status) VALUES(?,'v9.9.9','abc1234',?,?,'succeeded')`, finger/100, who, stamp(testNow.Add(time.Minute)))
	x.errorLine(finger, testNow.Add(2*time.Minute))
	x.sync(testNow.Add(3 * time.Minute))
	d := x.errorGroup(id)
	if d["status"] != "unresolved" || d["regressed"] != true || d["version"] != version {
		t.Fatalf("status %v, regressed %v, version %v (was %v)", d["status"], d["regressed"], d["version"], version)
	}
	if by, ok := d["regressedBy"].(map[string]any); !ok || by["versionTag"] != "v9.9.9" {
		t.Fatalf("regressedBy %v", d["regressedBy"])
	}
	if n := x.scalar(`SELECT COUNT(*) FROM klar_notifications WHERE user_id=? AND kind='error.regressed' AND entity='error' AND entity_id=? AND params->>'version'='v9.9.9' AND params->>'service'<>'' AND params->>'error'<>''`, who, id); n != 1 {
		t.Fatalf("%d notifications", n)
	}
	// Resolved in the next deploy: lines of the version that runs now are expected, those after the deploy are not.
	expect(t, x.send("lead", "PATCH", path, map[string]any{"status": "resolved", "inNextDeploy": true, "version": version}), 200)
	x.errorLine(finger, testNow.Add(30*time.Second))
	x.mustExec(`DELETE FROM deploys WHERE version_tag='v9.9.9'`)
	x.sync(testNow.Add(4 * time.Minute))
	if d = x.errorGroup(id); d["status"] != "resolved" {
		t.Fatalf("reopened before the deploy: %v", d["status"])
	}
	x.mustExec(`INSERT INTO deploys(service_id,version_tag,commit_sha,author_id,at,status) VALUES(?,'v10.0.0','abc1235',?,?,'succeeded')`, finger/100, who, stamp(testNow.Add(5*time.Minute)))
	x.errorLine(finger, testNow.Add(6*time.Minute))
	x.sync(testNow.Add(7 * time.Minute))
	if d = x.errorGroup(id); d["status"] != "unresolved" || d["regressedBy"].(map[string]any)["versionTag"] != "v10.0.0" {
		t.Fatalf("after the deploy: %v, %v", d["status"], d["regressedBy"])
	}
}

// A new fingerprint names the deploy that was in force at its first line.
func TestErrorIntroducedIn(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	service := x.scalar(`SELECT id FROM services WHERE key='payments'`)
	who := x.userID("Aisha")
	finger := service*100 + 12
	x.mustExec(`DELETE FROM error_groups WHERE fingerprint=?`, finger)
	x.mustExec(`DELETE FROM logs WHERE fingerprint=?`, finger)
	for i, tag := range []string{"v8.0.0", "v8.1.0"} {
		x.mustExec(`INSERT INTO deploys(service_id,version_tag,commit_sha,author_id,at,status) VALUES(?,?,'abc1234',?,?,'succeeded')`, service, tag, who, stamp(testNow.Add(time.Duration(10*i+1)*time.Minute)))
	}
	x.errorLine(finger, testNow.Add(5*time.Minute))
	x.errorLine(finger, testNow.Add(15*time.Minute))
	x.sync(testNow.Add(20 * time.Minute))
	d := x.errorGroup(x.scalar(`SELECT id FROM error_groups WHERE fingerprint=?`, finger))
	if in := d["introduced"].(map[string]any); in["versionTag"] != "v8.0.0" || in["authorName"] != "Aisha Rahman" {
		t.Fatalf("introduced %v", in)
	}
	if v := d["byVersion"].([]any); len(v) != 2 {
		t.Fatalf("byVersion %v", v)
	}
	if d["firstSeen"].(float64) != float64(testNow.Add(5*time.Minute).UnixMilli()) || d["events"].(float64) != 2 {
		t.Fatalf("firstSeen %v, events %v", d["firstSeen"], d["events"])
	}
}

func TestErrorsByRole(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	id, _ := x.paymentsGroup()
	path := "/api/errors/" + fmtID(id)
	for _, p := range []string{"/api/errors", path, path + "/events"} {
		for _, role := range []string{"admin", "lead", "engineer", "comms"} {
			expect(t, x.get(role, p), 200)
		}
		expect(t, x.get("viewer", p), 403)
	}
	for _, role := range []string{"admin", "lead", "engineer"} {
		expect(t, x.send(role, "PATCH", path, map[string]any{"status": "ignored", "version": x.errorGroup(id)["version"]}), 200)
		expect(t, x.send(role, "POST", "/api/errors/bulk", map[string]any{"ids": []int64{id}, "status": "unresolved"}), 200)
	}
	for _, role := range []string{"comms", "viewer"} {
		expect(t, x.send(role, "PATCH", path, map[string]any{"status": "ignored", "version": 1}), 403)
		expect(t, x.send(role, "POST", "/api/errors/bulk", map[string]any{"ids": []int64{id}, "status": "ignored"}), 403)
	}
}

func TestErrorWrites(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	id, _ := x.paymentsGroup()
	path := "/api/errors/" + fmtID(id)
	d := x.errorGroup(id)
	w := x.send("lead", "PATCH", path, map[string]any{"status": "ignored", "version": 99})
	expect(t, w, 409)
	if asMap(t, w)["current"].(map[string]any)["version"] != d["version"] {
		t.Fatalf("conflict %s", w.Body.String())
	}
	for _, bad := range []map[string]any{{"status": "gone"}, {}, {"status": "ignored", "inNextDeploy": true}, {"assigneeId": 9999}} {
		bad["version"] = d["version"]
		expect(t, x.send("lead", "PATCH", path, bad), 422)
	}
	expect(t, x.send("lead", "PATCH", "/api/errors/99999", map[string]any{"status": "ignored", "version": 1}), 404)
	ids := []int64{id, x.scalar(`SELECT id FROM error_groups WHERE status='ignored' AND id<>?`, id)}
	expect(t, x.send("lead", "POST", "/api/errors/bulk", map[string]any{"ids": []int64{}, "status": "ignored"}), 422)
	x.mustExec(`UPDATE error_groups SET status='unresolved' WHERE id=?`, id)
	w = x.send("lead", "POST", "/api/errors/bulk", map[string]any{"ids": ids, "status": "ignored"})
	expect(t, w, 200)
	if done := asMap(t, w)["done"].([]any); len(done) != 1 || int64(done[0].(float64)) != id || asMap(t, w)["before"] != "unresolved" {
		t.Fatalf("done %v", done)
	}
	// Every match of a filter but one.
	left := x.scalar(`SELECT COUNT(*) FROM error_groups WHERE status='ignored'`)
	rule := `{"type":"group","combinator":"all","children":[{"type":"condition","field":"status","operator":"is","values":["ignored"]}]}`
	w = x.send("lead", "POST", "/api/errors/bulk", map[string]any{"matching": true, "rule": rule, "except": []int64{id}, "status": "resolved"})
	expect(t, w, 200)
	if done := asMap(t, w)["done"].([]any); int64(len(done)) != left-1 || x.errorGroup(id)["status"] != "ignored" {
		t.Fatalf("matching: %v of %d", done, left)
	}
	// The list: filters, the default order and the sparkline that adds up to the events.
	page := asMap(t, x.get("lead", "/api/errors?pageSize=100&sort=events&dir=desc"))
	last := 1e9
	for _, it := range page["items"].([]any) {
		r := it.(map[string]any)
		sum := 0.0
		for _, n := range r["days"].([]any) {
			sum += n.(float64)
		}
		if r["events"].(float64) > last || sum != r["events"].(float64) {
			t.Fatalf("%v: %v events, days add up to %v", r["title"], r["events"], sum)
		}
		last = r["events"].(float64)
	}
}
