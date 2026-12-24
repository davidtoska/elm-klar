package main

import (
	"encoding/json"
	"testing"
	"time"
)

// ---- helpers ----

func (x *testServer) inbox(role string) []inboxRow {
	x.t.Helper()
	w := x.get(role, "/api/alerts/inbox")
	expect(x.t, w, 200)
	var rows []inboxRow
	if err := json.Unmarshal(w.Body.Bytes(), &rows); err != nil {
		x.t.Fatal(err)
	}
	return rows
}

func (x *testServer) inboxOf(role, service string) (alerts, incidents []inboxRow) {
	x.t.Helper()
	for _, r := range x.inbox(role) {
		if r.ServiceKey != service {
			continue
		}
		if r.Kind == "alert" {
			alerts = append(alerts, r)
		} else {
			incidents = append(incidents, r)
		}
	}
	return
}

// noisyPayments has three rules on payments that notify and one that pages, all firing.
func noisyPayments(t *testing.T) (*testServer, *simClock) {
	x, clk := newClockServer(t, "frozen")
	x.mustExec(`DELETE FROM alert_states`)
	x.mustExec(`UPDATE alert_rules SET enabled=0`)
	x.mustExec(`UPDATE incidents SET status='resolved',resolved_at=opened_at WHERE status<>'resolved'`)
	for _, name := range []string{"Inbox one", "Inbox two", "Inbox three"} {
		x.createRule("lead", ruleBody(name, scopeOn("payments"), errorRateAbove("1"), nil))
	}
	x.createRule("lead", ruleBody("Inbox page", scopeOn("payments"), errorRateAbove("1"), map[string]any{"action": "page", "incidentSeverity": "sev2", "level": "critical"}))
	x.createRule("lead", ruleBody("Inbox search", scopeOn("search"), ruleJSON("all", condJSON("requests", "gt", "0")), map[string]any{"level": "info"}))
	x.burst("payments")
	x.step(true, 1, 60)
	x.step(true, 1, 60)
	return x, clk
}

func TestInboxGroupsByIncident(t *testing.T) {
	x, _ := noisyPayments(t)
	alerts, incidents := x.inboxOf("engineer", "payments")
	if len(alerts) != 3 || len(incidents) != 1 {
		t.Fatalf("payments has %d alert rows and %d incident rows, want 3 and 1", len(alerts), len(incidents))
	}
	in := incidents[0]
	if in.Incident == nil || in.Level != "critical" || !in.NeedsAck || len(in.Alerts) != 1 || in.Alerts[0].RuleName != "Inbox page" {
		t.Fatalf("the incident row: %+v", in)
	}
	for _, a := range alerts {
		if a.RuleName() == "Inbox page" || a.SameService != 3 || a.EventID == nil {
			t.Fatalf("an alert row: %+v", a)
		}
	}
	// Critical first; info last.
	all := x.inbox("engineer")
	if all[0].Key != in.Key || all[len(all)-1].ServiceKey != "search" {
		t.Fatalf("order: %s ... %s", all[0].Key, all[len(all)-1].Key)
	}
	// Acknowledging the incident keeps the row, behind what still needs a person.
	if code := x.act("engineer", in.Incident.Number, "ack", map[string]any{}); code != 200 {
		t.Fatalf("ack: %d", code)
	}
	all = x.inbox("engineer")
	if last := all[len(all)-1]; last.Key != in.Key || last.NeedsAck {
		t.Fatalf("an acknowledged incident is last: %+v", last)
	}
	// Resolved by force while its alert still fires: the alert is nobody's, so it stands alone.
	if code := x.act("engineer", in.Incident.Number, "resolve", map[string]any{"force": true}); code != 200 {
		t.Fatalf("resolve: %d", code)
	}
	alerts, incidents = x.inboxOf("engineer", "payments")
	if len(alerts) != 4 || len(incidents) != 0 {
		t.Fatalf("after the resolve %d alerts and %d incidents, want 4 and 0", len(alerts), len(incidents))
	}
}

func (r inboxRow) RuleName() string { return r.Title }

func TestInboxLeavesOutSilenced(t *testing.T) {
	x, clk := noisyPayments(t)
	now := clk.now().UnixMilli()
	alerts, _ := x.inboxOf("engineer", "payments")
	body := map[string]any{"name": "One hour", "scope": json.RawMessage(scopeOn("payments")), "ruleId": *alerts[0].RuleID, "reason": "", "startsAt": now, "endsAt": now + 3600000, "onStatusPage": false}
	expect(t, x.send("viewer", "POST", "/api/silences", body), 403)
	expect(t, x.send("engineer", "POST", "/api/silences", body), 201)
	after, _ := x.inboxOf("engineer", "payments")
	if len(after) != 2 {
		t.Fatalf("%d payments alerts after silencing one rule, want 2 at once", len(after))
	}
}

func TestAckAllForService(t *testing.T) {
	// Who may read alerts reads the inbox; the viewer may not.
	x, clk := noisyPayments(t)
	expect(t, x.get("viewer", "/api/alerts/inbox"), 403)
	expect(t, x.get("comms", "/api/alerts/inbox"), 200)
	all := map[string]any{"serviceKey": "payments"}
	for _, role := range []string{"comms", "viewer"} {
		expect(t, x.send(role, "POST", "/api/alerts/ack", all), 403)
	}
	expect(t, x.send("engineer", "POST", "/api/alerts/ack", map[string]any{}), 422)
	expect(t, x.send("engineer", "POST", "/api/alerts/ack", map[string]any{"serviceKey": "payments", "ruleId": 1}), 422)
	expect(t, x.send("engineer", "POST", "/api/alerts/ack", map[string]any{"serviceKey": "nowhere"}), 404)
	w := x.send("engineer", "POST", "/api/alerts/ack", all)
	expect(t, w, 200)
	m := asMap(t, w)
	if m["done"].(float64) != 3 {
		t.Fatalf("acknowledged %v, want the 3 that notify", m["done"])
	}
	alerts, incidents := x.inboxOf("engineer", "payments")
	if len(alerts) != 0 || len(incidents) != 1 || !incidents[0].NeedsAck {
		t.Fatalf("left: %d alerts, %d incidents; the one that pages stays unacknowledged", len(alerts), len(incidents))
	}
	if other, _ := x.inboxOf("engineer", "search"); len(other) != 1 {
		t.Fatal("another service's alert was touched")
	}
	expect(t, x.send("lead", "POST", "/api/alerts/ack", all), 409) // nothing left
	// Undo takes all of them back, and only the person who acknowledged can.
	undo := map[string]any{"eventIds": m["eventIds"]}
	expect(t, x.send("lead", "POST", "/api/alerts/unack", undo), 403)
	expect(t, x.send("engineer", "POST", "/api/alerts/unack", undo), 200)
	if alerts, _ = x.inboxOf("engineer", "payments"); len(alerts) != 3 {
		t.Fatalf("%d alerts after undo, want 3", len(alerts))
	}
	// By rule: one alert; too late to undo after 10 seconds.
	w = x.send("engineer", "POST", "/api/alerts/ack", map[string]any{"ruleId": *alerts[0].RuleID})
	expect(t, w, 200)
	if asMap(t, w)["done"].(float64) != 1 {
		t.Fatalf("by rule: %s", w.Body.String())
	}
	clk.advance(11 * time.Second)
	expect(t, x.send("engineer", "POST", "/api/alerts/unack", map[string]any{"eventIds": asMap(t, w)["eventIds"]}), 409)
}
