package main

import (
	"fmt"
	"strings"
	"testing"
)

// Incident tests (plan section 9, S16). Small seed, clock Sunday 13 December 2026 12:00 UTC: INC-1000
// has 240 events, INC-1010 is mitigated, INC-1011 (shipping) is acknowledged and its deploy is 37
// minutes old.

func (x *testServer) declare(role, service, severity string) int64 {
	x.t.Helper()
	w := x.send(role, "POST", "/api/incidents", map[string]any{"title": "Test incident on " + service, "severity": severity, "serviceKey": service})
	expect(x.t, w, 201)
	return int64(asMap(x.t, w)["number"].(float64))
}

func (x *testServer) incident(number int64) map[string]any {
	x.t.Helper()
	w := x.get("viewer", fmt.Sprintf("/api/incidents/%d", number))
	expect(x.t, w, 200)
	return asMap(x.t, w)
}

func (x *testServer) act(role string, number int64, verb string, body any) int {
	x.t.Helper()
	if body == nil {
		body = map[string]any{}
	}
	return x.send(role, "POST", fmt.Sprintf("/api/incidents/%d/%s", number, verb), body).Code
}

func TestSeedIncidents(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	if n := x.scalar(`SELECT COUNT(*) FROM incidents WHERE number>=1000`); n != 12 {
		t.Fatalf("incidents %d, want 12", n)
	}
	for _, sev := range incidentSeverities {
		if n := x.scalar(`SELECT COUNT(*) FROM incidents WHERE severity=?`, sev); n < 2 {
			t.Errorf("%s: %d incidents", sev, n)
		}
	}
	if n := x.scalar(`SELECT COUNT(DISTINCT title) FROM incidents WHERE number>=1000`); n != 12 {
		t.Errorf("distinct titles %d", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM incident_events WHERE incident_id=(SELECT id FROM incidents WHERE number=1000)`); n != 240 {
		t.Errorf("INC-1000 events %d, want 240", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM incidents WHERE status<>'resolved'`); n != 2 {
		t.Errorf("open incidents %d, want 2", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM incidents WHERE resolved_at IS NOT NULL AND (acked_at>resolved_at OR opened_at>acked_at OR (mitigated_at IS NOT NULL AND (mitigated_at<acked_at OR mitigated_at>resolved_at)))`); n != 0 {
		t.Errorf("%d incidents with timestamps out of order", n)
	}
	if len(notesOf("hypothesis"))+len(notesOf("action"))+len(notesOf("verification")) != 60 || len(incidentTitlePatterns) != 40 {
		t.Errorf("text pools: %d notes, %d titles", len(incidentNotePool), len(incidentTitlePatterns))
	}
}

func TestDeclarePagesLevelOne(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	n := x.declare("engineer", "payments", "sev2")
	d := x.incident(n)
	if n != 1012 || d["status"] != "triggered" || d["escalationLevel"].(float64) != 1 || d["nextEscalationAt"] == nil {
		t.Fatalf("declared: %v", d)
	}
	pages := d["pages"].([]any)
	if len(pages) != 1 || pages[0].(map[string]any)["level"].(float64) != 1 {
		t.Fatalf("pages: %v", pages)
	}
	// The person paged is the one the policy names at level 1 now.
	w := x.get("viewer", "/api/policies/1/now")
	expect(t, w, 200)
	want := asMap(t, w)["levels"].([]any)[0].(map[string]any)["user"].(map[string]any)["name"]
	if got := pages[0].(map[string]any)["user"].(map[string]any)["name"]; got != want {
		t.Errorf("paged %v, policy says %v", got, want)
	}
	if c := x.scalar(`SELECT COUNT(*) FROM notifications WHERE kind='page' AND entity_id='1012'`); c != 1 {
		t.Errorf("notifications %d", c)
	}
	if c := x.scalar(`SELECT COUNT(*) FROM klar_audit WHERE action='incident.declare' AND entity_id=1012`); c != 1 {
		t.Errorf("audit rows %d", c)
	}
	// Validation and roles.
	w = x.send("engineer", "POST", "/api/incidents", map[string]any{"title": "no", "severity": "sev9", "serviceKey": "nope"})
	expect(t, w, 422)
	if f := asMap(t, w)["fields"].(map[string]any); f["title"] == nil || f["severity"] == nil || f["serviceKey"] == nil {
		t.Errorf("fields %v", f)
	}
	x.declare("comms", "search", "sev3")
	expect(t, x.send("viewer", "POST", "/api/incidents", map[string]any{"title": "Viewer cannot", "severity": "sev3", "serviceKey": "search"}), 403)
}

func TestBadTransition(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	n := x.declare("engineer", "search", "sev3")
	w := x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/mitigate", n), map[string]any{})
	expect(t, w, 409)
	if asMap(t, w)["code"] != "badTransition" {
		t.Errorf("code %v", asMap(t, w)["code"])
	}
	if c := x.act("engineer", n, "resolve", nil); c != 200 {
		t.Fatalf("resolve %d", c)
	}
	for _, verb := range []string{"ack", "mitigate", "resolve", "escalate"} {
		if c := x.act("engineer", n, verb, nil); c != 409 {
			t.Errorf("%s on resolved: %d", verb, c)
		}
	}
	expect(t, x.send("lead", "POST", "/api/incidents/1010/reopen", map[string]any{}), 409) // mitigated is not resolved
}

func TestAckTwice409(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	n := x.declare("engineer", "search", "sev3")
	expect(t, x.send("comms", "POST", fmt.Sprintf("/api/incidents/%d/ack", n), map[string]any{}), 403)
	expect(t, x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/ack", n), map[string]any{}), 200)
	w := x.send("lead", "POST", fmt.Sprintf("/api/incidents/%d/ack", n), map[string]any{})
	expect(t, w, 409)
	m := asMap(t, w)
	if m["code"] != "alreadyAcknowledged" || !strings.Contains(m["message"].(string), "Aisha Rahman") {
		t.Errorf("answer %v", m)
	}
	if x.scalar(`SELECT COUNT(*) FROM incidents WHERE number=? AND next_escalation_at IS NULL AND status='acknowledged'`, n) != 1 {
		t.Error("ack must stop escalation")
	}
}

func TestNoteNeedsNoVersion(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	n := x.declare("engineer", "search", "sev3")
	expect(t, x.send("comms", "POST", fmt.Sprintf("/api/incidents/%d/notes", n), map[string]any{"body": "Customers report errors."}), 201)
	d := x.incident(n)
	v := d["version"].(float64)
	expect(t, x.send("lead", "PATCH", fmt.Sprintf("/api/incidents/%d", n), map[string]any{"severity": "sev2", "version": v}), 200)
	expect(t, x.send("comms", "POST", fmt.Sprintf("/api/incidents/%d/notes", n), map[string]any{"body": "Still failing."}), 201)
	// A stale version conflicts; a note after resolve is fine; an empty note is 422.
	w := x.send("lead", "PATCH", fmt.Sprintf("/api/incidents/%d", n), map[string]any{"severity": "sev1", "version": v})
	expect(t, w, 409)
	if asMap(t, w)["current"] == nil {
		t.Error("conflict has no current")
	}
	expect(t, x.send("engineer", "PATCH", fmt.Sprintf("/api/incidents/%d", n), map[string]any{"severity": "sev1", "version": v + 1}), 403)
	expect(t, x.send("engineer", "PATCH", fmt.Sprintf("/api/incidents/%d", n), map[string]any{"title": "A better title", "version": v + 1}), 200)
	x.act("engineer", n, "resolve", nil)
	expect(t, x.send("comms", "POST", fmt.Sprintf("/api/incidents/%d/notes", n), map[string]any{"body": "Postmortem pending."}), 201)
	expect(t, x.send("comms", "POST", fmt.Sprintf("/api/incidents/%d/notes", n), map[string]any{"body": "  "}), 422)
}

func TestResolveWhileFiring(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	n := x.declare("engineer", "search", "sev2")
	x.mustExec(`INSERT OR REPLACE INTO alert_states(rule_id,service_id,state,since) SELECT r.id,s.id,'firing','2026-12-13T11:00:00Z' FROM alert_rules r, services s WHERE r.id=(SELECT MIN(id) FROM alert_rules) AND s.key='search'`)
	x.mustExec(`INSERT INTO alert_events(rule_id,service_id,from_state,to_state,at) SELECT r.id,s.id,'ok','firing','2026-12-13T11:00:00Z' FROM alert_rules r, services s WHERE r.id=(SELECT MIN(id) FROM alert_rules) AND s.key='search'`)
	x.mustExec(`INSERT INTO incident_alerts(incident_id,alert_event_id) SELECT i.id,(SELECT MAX(id) FROM alert_events) FROM incidents i WHERE i.number=?`, n)
	w := x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/resolve", n), map[string]any{})
	expect(t, w, 409)
	if asMap(t, w)["code"] != "alertStillFiring" {
		t.Errorf("code %v", asMap(t, w)["code"])
	}
	w = x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/resolve", n), map[string]any{"force": true})
	expect(t, w, 200)
	if asMap(t, w)["status"] != "resolved" {
		t.Error("not resolved")
	}
}

func TestManualEscalate(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	n := x.declare("engineer", "payments", "sev2")
	expect(t, x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/escalate", n), map[string]any{}), 200)
	d := x.incident(n)
	if d["escalationLevel"].(float64) != 2 || len(d["pages"].([]any)) != 2 {
		t.Fatalf("after escalate: %v", d["pages"])
	}
	if x.scalar(`SELECT COUNT(*) FROM incident_events e JOIN incidents i ON i.id=e.incident_id WHERE i.number=? AND e.kind='escalate' AND e.actor_id IS NOT NULL`, n) != 1 {
		t.Error("the escalate event must name the person")
	}
	max := int(d["policy"].(map[string]any)["maxStep"].(float64))
	for i := 2; i < max; i++ {
		expect(t, x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/escalate", n), map[string]any{}), 200)
	}
	w := x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/escalate", n), map[string]any{})
	expect(t, w, 409)
	if asMap(t, w)["code"] != "noMoreLevels" {
		t.Errorf("code %v", asMap(t, w)["code"])
	}
}

func TestAddResponderPages(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	n := x.declare("engineer", "search", "sev3")
	jonas := x.scalar(`SELECT id FROM users WHERE name='Jonas Økland'`)
	w := x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/responders", n), map[string]any{"userId": jonas, "message": "Please look at the index."})
	expect(t, w, 200)
	if got := len(asMap(t, w)["pages"].([]any)); got != 2 {
		t.Errorf("pages %d", got)
	}
	sched := x.scalar(`SELECT id FROM schedules WHERE name='Platform primary'`)
	expect(t, x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/responders", n), map[string]any{"scheduleId": sched}), 200)
	expect(t, x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/responders", n), map[string]any{"scheduleId": sched, "userId": jonas}), 422)
	expect(t, x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/responders", n), map[string]any{"userId": 9999}), 422)
	if x.scalar(`SELECT COUNT(*) FROM notifications WHERE kind='page' AND entity_id=?`, fmt.Sprint(n)) != 3 {
		t.Error("each paged person gets a notification")
	}
}

func TestSuspectDeploy(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	d := x.incident(1011)
	s, _ := d["suspectDeploy"].(map[string]any)
	if s == nil || s["serviceKey"] != "shipping" || s["versionTag"] == "" || s["rolledBack"] != false {
		t.Fatalf("suspect deploy: %v", d["suspectDeploy"])
	}
	if m := s["minutesBefore"].(float64); m < 5 || m > 40 {
		t.Errorf("minutes before %v", m)
	}
	if len(d["similar"].([]any)) > 5 || d["postmortemId"] != nil {
		t.Errorf("detail %v", d["similar"])
	}
	if len(d["runbooks"].([]any)) == 0 {
		t.Error("no runbooks")
	}
	// An incident on a service with no deploy near it has no suspect.
	if x.incident(1004)["suspectDeploy"] != nil && x.scalar(`SELECT COUNT(*) FROM deploys d JOIN services s ON s.id=d.service_id WHERE s.key='event-bus' AND d.at>='2026-12-03' AND d.at<='2026-12-04'`) == 0 {
		t.Error("suspect without a deploy")
	}
}

func TestRollbackEndsEpisode(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	deploy := x.scalar(`SELECT d.id FROM deploys d JOIN services s ON s.id=d.service_id WHERE s.key='shipping' ORDER BY d.at DESC LIMIT 1`)
	path := fmt.Sprintf("/api/deploys/%d/rollback", deploy)
	w := x.send("engineer", "POST", path, map[string]any{})
	expect(t, w, 403)
	if asMap(t, w)["code"] != "notYourTeam" {
		t.Errorf("code %v", asMap(t, w)["code"])
	}
	expect(t, x.send("comms", "POST", path, map[string]any{}), 403)
	w = x.send("admin", "POST", path, map[string]any{})
	expect(t, w, 200)
	if asMap(t, w)["status"] != "rolled_back" {
		t.Errorf("deploy %v", asMap(t, w))
	}
	if x.scalar(`SELECT COUNT(*) FROM fault_episodes WHERE deploy_id=? AND ended_at IS NOT NULL`, deploy) < 1 {
		t.Error("the episode did not end")
	}
	if x.scalar(`SELECT COUNT(*) FROM incident_events e JOIN incidents i ON i.id=e.incident_id WHERE i.number=1011 AND e.kind='rollback'`) != 1 {
		t.Error("no rollback event on INC-1011")
	}
	w = x.send("admin", "POST", path, map[string]any{})
	expect(t, w, 409)
	if asMap(t, w)["code"] != "alreadyRolledBack" {
		t.Errorf("code %v", asMap(t, w)["code"])
	}
	if s := x.incident(1011)["suspectDeploy"].(map[string]any); s["rolledBack"] != true {
		t.Error("suspect deploy not marked rolled back")
	}
}

func TestReopenWindow(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	expect(t, x.send("engineer", "POST", "/api/incidents/1009/reopen", map[string]any{}), 403)
	w := x.send("lead", "POST", "/api/incidents/1009/reopen", map[string]any{})
	expect(t, w, 200)
	if asMap(t, w)["status"] != "acknowledged" || asMap(t, w)["resolvedAt"] != nil {
		t.Errorf("reopened: %v", asMap(t, w)["status"])
	}
	expect(t, x.send("lead", "POST", "/api/incidents/1009/reopen", map[string]any{}), 409) // no longer resolved
	x.mustExec(`UPDATE incidents SET resolved_at='2026-12-04T11:00:00Z' WHERE number=1008`)
	w = x.send("lead", "POST", "/api/incidents/1008/reopen", map[string]any{})
	expect(t, w, 409)
	if asMap(t, w)["code"] != "reopenWindow" {
		t.Errorf("code %v", asMap(t, w)["code"])
	}
}

func TestMerge(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	a, b := x.declare("engineer", "search", "sev3"), x.declare("engineer", "payments", "sev2")
	path := fmt.Sprintf("/api/incidents/%d/merge", a)
	expect(t, x.send("engineer", "POST", path, map[string]any{"intoNumber": b}), 403)
	expect(t, x.send("lead", "POST", path, map[string]any{"intoNumber": a}), 422)
	expect(t, x.send("lead", "POST", path, map[string]any{"intoNumber": 5555}), 422)
	expect(t, x.send("lead", "POST", path, map[string]any{"intoNumber": 1000}), 409) // resolved target
	w := x.send("lead", "POST", path, map[string]any{"intoNumber": b})
	expect(t, w, 200)
	if got := len(asMap(t, w)["services"].([]any)); got != 2 {
		t.Errorf("target services %d", got)
	}
	d := x.incident(a)
	if d["status"] != "resolved" || d["mergedInto"].(float64) != float64(b) {
		t.Errorf("source: %v %v", d["status"], d["mergedInto"])
	}
	expect(t, x.send("lead", "POST", fmt.Sprintf("/api/incidents/%d/reopen", a), map[string]any{}), 409)
	expect(t, x.send("lead", "POST", path, map[string]any{"intoNumber": b}), 409) // source resolved now
}

func TestBulkAckSkips(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	a, b := x.declare("engineer", "search", "sev3"), x.declare("engineer", "payments", "sev3")
	expect(t, x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/ack", a), map[string]any{}), 200)
	w := x.send("engineer", "POST", "/api/incidents/bulk", map[string]any{"action": "ack", "numbers": []int64{a, b, 1000, 1011}})
	expect(t, w, 200)
	m := asMap(t, w)
	done, skipped := m["done"].([]any), m["skipped"].([]any)
	if len(done) != 1 || int64(done[0].(float64)) != b || len(skipped) != 3 {
		t.Fatalf("bulk: %v", m)
	}
	codes := ""
	for _, sk := range skipped {
		codes += sk.(map[string]any)["code"].(string) + " "
	}
	if !strings.Contains(codes, "alreadyAcknowledged") || !strings.Contains(codes, "badTransition") {
		t.Errorf("skips %v", codes)
	}
	expect(t, x.send("comms", "POST", "/api/incidents/bulk", map[string]any{"action": "ack", "numbers": []int64{a}}), 403)
	expect(t, x.send("engineer", "POST", "/api/incidents/bulk", map[string]any{"action": "ack"}), 422)
	// Everything matching a rule, minus an exception.
	rule := `{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"status","operator":"is","values":["acknowledged"]}]}`
	w = x.send("engineer", "POST", "/api/incidents/bulk", map[string]any{"action": "mitigate", "matching": true, "rule": rule, "except": []int64{a}})
	expect(t, w, 200)
	if got := len(asMap(t, w)["done"].([]any)); got != 2 { // b and INC-1011 (acknowledged in the seed)
		t.Errorf("matching done %d: %v", got, asMap(t, w))
	}
}

func TestIncidentEventsPaging(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	seen, before := 0, ""
	for page := 0; page < 5; page++ {
		w := x.get("viewer", "/api/incidents/1000/events?limit=100"+before)
		expect(t, w, 200)
		m := asMap(t, w)
		seen += len(m["items"].([]any))
		if m["total"].(float64) != 240 {
			t.Fatalf("total %v", m["total"])
		}
		if m["hasMore"] != true {
			break
		}
		before = fmt.Sprintf("&before=%d", int64(m["nextBefore"].(float64)))
	}
	if seen != 240 {
		t.Errorf("paged %d events, want 240", seen)
	}
	expect(t, x.get("viewer", "/api/incidents/1000/events?before=abc"), 422)
	expect(t, x.get("viewer", "/api/incidents/9999/events"), 404)
}

func TestIncidentListAndCSV(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	w := x.get("viewer", "/api/incidents?pageSize=50")
	expect(t, w, 200)
	if asMap(t, w)["total"].(float64) != float64(12+smallSeed.pastFaults) {
		t.Errorf("total %v", asMap(t, w)["total"])
	}
	rule := `{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"status","operator":"anyOf","values":["acknowledged","mitigated"]}]}`
	w = x.get("viewer", "/api/incidents?rule="+urlEscape(rule))
	expect(t, w, 200)
	if asMap(t, w)["total"].(float64) != 2 {
		t.Errorf("open total %v", asMap(t, w)["total"])
	}
	expect(t, x.get("viewer", "/api/incidents?sort=nonsense"), 422)
	expect(t, x.get("viewer", "/api/incidents?rule="+urlEscape(`{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"title","operator":"gt","values":["a"]}]}`)), 422)
	expect(t, x.get("viewer", "/api/incidents?q="+urlEscape("a' OR '1'='1")), 200)
	w = x.get("viewer", "/api/incidents/export.csv")
	expect(t, w, 200)
	body := w.Body.String()
	if !strings.Contains(body, "'=SUM(A1:A9) shown in exported invoice cells") || strings.Contains(body, ",=SUM(") {
		t.Errorf("CSV does not guard the formula title:\n%s", body)
	}
	if !strings.Contains(body, "INC-1000") {
		t.Error("no INC-1000 row")
	}
}

func (x *testServer) mustExec(query string, args ...any) {
	x.t.Helper()
	if _, err := x.store.db.Exec(query, args...); err != nil {
		x.t.Fatal(err)
	}
}
