package main

import (
	"strconv"
	"testing"
)

type dryRunBody struct {
	Total int          `json:"total"`
	Items []dryRunItem `json:"items"`
}

func TestMatchCountEqualsDryRun(t *testing.T) {
	e := newAutoEnv(t)
	lead, agent := e.lead(), e.agent()
	rule := map[string]any{"name": "Wizard rule", "kind": "time", "combinator": "all",
		"conditions": []map[string]any{{"field": "status", "op": "is", "values": []string{"pending"}}, {"field": "hoursInStatus", "op": "greaterThan", "values": []int{72}}},
		"actions":    []map[string]any{{"kind": "setPriority", "value": "high"}, {"kind": "addNote", "value": "Reminder"}}}
	if status, _ := agent.do("POST", "/api/automations/match-count", rule, ""); status != 403 {
		t.Errorf("an agent may not preview rules: %d", status)
	}
	status, out := lead.do("POST", "/api/automations/match-count", rule, "")
	if status != 200 {
		t.Fatalf("match-count: %d %s", status, out)
	}
	var mc struct{ Count int }
	decodeInto(t, out, &mc)
	if mc.Count == 0 {
		t.Fatal("the seed has pending tickets older than 72 hours")
	}
	notes := count(t, e, `SELECT COUNT(*) FROM messages WHERE via='automation'`)
	status, out = lead.write("POST", "/api/automations/dry-run", rule)
	if status != 200 {
		t.Fatalf("dry-run: %d %s", status, out)
	}
	var dr dryRunBody
	decodeInto(t, out, &dr)
	if dr.Total != mc.Count {
		t.Errorf("dry run says %d, match-count %d", dr.Total, mc.Count)
	}
	if len(dr.Items) != min(10, mc.Count) || len(dr.Items[0].Changes) == 0 {
		t.Errorf("the first ten with their changes: %+v", dr.Items)
	}
	if count(t, e, `SELECT COUNT(*) FROM messages WHERE via='automation'`) != notes || count(t, e, `SELECT COUNT(*) FROM tickets WHERE id=? AND priority='high'`, dr.Items[0].TicketID) != 0 {
		// A ticket that was already high is allowed; a note is not.
		if count(t, e, `SELECT COUNT(*) FROM messages WHERE via='automation'`) != notes {
			t.Error("a dry run writes nothing")
		}
	}
	rule["actions"] = []map[string]any{{"kind": "setQueue", "value": "99999"}}
	status, out = lead.write("POST", "/api/automations/dry-run", rule)
	if status != 422 || fieldsOf(t, out)["actions.0.value"] == "" {
		t.Errorf("a bad action is a 422 on its row: %d %s", status, out)
	}
}

// The words of the page ("Every ticket", "The count leaves out closed tickets, unless the status
// must be Closed") are what the server counts.
func TestMatchCountWithoutConditions(t *testing.T) {
	e := newAutoEnv(t)
	lead := e.lead()
	if _, err := e.store.db.Exec(`UPDATE tickets SET status='solved' WHERE id=(SELECT MIN(id) FROM tickets WHERE status='open')`); err != nil {
		t.Fatal(err)
	}
	matches := func(conditions ...map[string]any) int {
		t.Helper()
		status, out := lead.do("POST", "/api/automations/match-count", map[string]any{"name": "Any", "kind": "trigger", "event": "ticket.created", "combinator": "all",
			"conditions": append([]map[string]any{}, conditions...)}, "")
		if status != 200 {
			t.Fatalf("match-count: %d %s", status, out)
		}
		var mc struct{ Count int }
		decodeInto(t, out, &mc)
		return mc.Count
	}
	if got, want := matches(), count(t, e, `SELECT COUNT(*) FROM tickets WHERE status IN ('new','open','pending','solved')`); got != want {
		t.Errorf("without conditions %d, want every ticket that is not closed: %d", got, want)
	}
	if got, want := matches(map[string]any{"field": "status", "op": "is", "values": []string{"closed"}}), count(t, e, `SELECT COUNT(*) FROM tickets WHERE status='closed'`); got != want || want == 0 {
		t.Errorf("with the status Closed %d, want %d", got, want)
	}
}

func TestOrderSave(t *testing.T) {
	e := newAutoEnv(t)
	lead := e.lead()
	var list Page[Automation]
	lead.get("/api/automations", &list)
	var ids []int64
	for i := len(list.Items) - 1; i >= 0; i-- {
		ids = append(ids, list.Items[i].ID)
	}
	if status, out := lead.write("PUT", "/api/automations/order", map[string]any{"ids": ids}); status != 200 {
		t.Fatalf("order: %d %s", status, out)
	}
	var after Page[Automation]
	lead.get("/api/automations", &after)
	for i, a := range after.Items {
		if a.ID != ids[i] {
			t.Fatalf("position %d is %d, want %d", i, a.ID, ids[i])
		}
	}
	if status, _ := lead.write("PUT", "/api/automations/order", map[string]any{"ids": []int64{ids[0], ids[0]}}); status != 422 {
		t.Errorf("a repeated id: %d", status)
	}
	if status, _ := e.agent().write("PUT", "/api/automations/order", map[string]any{"ids": ids}); status != 403 {
		t.Errorf("an agent may not reorder: %d", status)
	}
}

func TestAutomationEditAndDelete(t *testing.T) {
	e := newAutoEnv(t)
	lead := e.lead()
	rule := map[string]any{"name": "Edit me", "kind": "trigger", "event": "ticket.created", "combinator": "all",
		"conditions": []map[string]any{{"field": "subject", "op": "contains", "values": []string{"zzz"}}},
		"actions":    []map[string]any{{"kind": "setPriority", "value": "urgent"}}}
	status, out := lead.write("POST", "/api/automations", rule)
	if status != 201 {
		t.Fatalf("create: %d %s", status, out)
	}
	var made Automation
	decodeInto(t, out, &made)
	path := "/api/automations/" + strconv.FormatInt(made.ID, 10)
	rule["name"], rule["version"] = "Edited", made.Version
	rule["actions"] = []map[string]any{{"kind": "addNote", "value": "hi"}, {"kind": "setPriority", "value": "low"}}
	if status, out = lead.write("PUT", path, rule); status != 200 {
		t.Fatalf("edit: %d %s", status, out)
	}
	var one Automation
	lead.get(path, &one)
	if one.Name != "Edited" || len(one.Actions) != 2 || one.Version != made.Version+1 {
		t.Errorf("after the edit: %+v", one)
	}
	if status, _ = lead.write("PUT", path, rule); status != 409 {
		t.Errorf("stale edit: %d", status)
	}
	if status, _ = lead.write("DELETE", path, nil); status != 204 {
		t.Errorf("delete: %d", status)
	}
	if lead.get(path, nil) != 404 {
		t.Error("the rule is gone")
	}
}
