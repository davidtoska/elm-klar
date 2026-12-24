package main

import "testing"

// S19 carry-overs: the linked alert's state now, bulk assign commander, the next shift in "For you".

func TestLinkedAlertShowsCurrentState(t *testing.T) {
	x, n, _ := badDeploy(t)
	alerts := x.incident(n)["alerts"].([]any)
	if len(alerts) < 1 {
		t.Fatal("no linked alert")
	}
	first := alerts[0].(map[string]any)
	if first["to"] != "firing" || first["state"] != "firing" {
		t.Fatalf("while firing: %v", first)
	}
	if _, err := x.store.db.Exec(`UPDATE alert_states SET state='ok'`); err != nil {
		t.Fatal(err)
	}
	for _, a := range x.incident(n)["alerts"].([]any) {
		m := a.(map[string]any)
		if m["to"] != "firing" || m["state"] != "ok" {
			t.Fatalf("after recovery the event stays firing and the state is ok: %v", m)
		}
	}
}

func TestBulkAssignCommander(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	a, b := x.declare("engineer", "search", "sev3"), x.declare("engineer", "payments", "sev3")
	who := x.scalar(`SELECT id FROM users WHERE name='Aisha Rahman'`)
	body := map[string]any{"action": "assign", "numbers": []int64{a, b, 1000}, "commanderId": who}
	expect(t, x.send("engineer", "POST", "/api/incidents/bulk", body), 403) // incident.manage only
	expect(t, x.send("admin", "POST", "/api/incidents/bulk", map[string]any{"action": "assign", "numbers": []int64{a}}), 422)
	w := x.send("admin", "POST", "/api/incidents/bulk", body)
	expect(t, w, 200)
	m := asMap(t, w)
	if len(m["done"].([]any)) < 2 {
		t.Fatalf("done: %v", m)
	}
	if got := x.scalar(`SELECT COUNT(*) FROM incidents WHERE number IN (?,?) AND commander_id=?`, a, b, who); got != 2 {
		t.Fatalf("commanders %d", got)
	}
	again := asMap(t, x.send("admin", "POST", "/api/incidents/bulk", map[string]any{"action": "assign", "numbers": []int64{a}, "commanderId": who}))
	skipped := again["skipped"].([]any)
	if len(skipped) != 1 || skipped[0].(map[string]any)["code"] != "alreadyCommander" {
		t.Fatalf("second assign: %v", again)
	}
	if k := x.scalar(`SELECT COUNT(*) FROM incident_events e JOIN incidents i ON i.id=e.incident_id WHERE i.number=? AND e.kind='assign'`, b); k != 1 {
		t.Fatalf("assign events %d", k)
	}
}

func TestOverviewMeNextShift(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	for _, role := range []string{"engineer", "lead", "viewer"} {
		m := asMap(t, x.get(role, "/api/overview/me"))
		v, present := m["nextShift"]
		if !present {
			t.Fatalf("%s: no nextShift key: %v", role, m)
		}
		if s, ok := v.(map[string]any); ok && s["startsAt"].(float64) <= float64(testNow.UnixMilli()) {
			t.Fatalf("%s: next shift starts in the past: %v", role, s)
		}
	}
}
