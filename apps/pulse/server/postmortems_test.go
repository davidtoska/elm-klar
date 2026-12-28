package main

import (
	"fmt"
	"strings"
	"testing"
)

// resolvedIncident declares an incident as Aisha and resolves it.
func (x *testServer) resolvedIncident() string {
	n := fmt.Sprint(x.declare("engineer", "payments", "sev2"))
	expect(x.t, x.send("engineer", "POST", "/api/incidents/"+n+"/resolve", map[string]any{}), 200)
	return n
}

func (x *testServer) idOf(name string) int64 {
	return x.scalar(`SELECT id FROM users WHERE name='` + name + `'`)
}

// startPostmortem starts one as Aisha and returns its address and body.
func (x *testServer) startPostmortem() (string, map[string]any) {
	w := x.send("engineer", "POST", "/api/incidents/"+x.resolvedIncident()+"/postmortem", map[string]any{})
	expect(x.t, w, 201)
	m := asMap(x.t, w)
	return fmt.Sprintf("/api/postmortems/%.0f", m["id"]), m
}

func problemOf(t *testing.T, m map[string]any, code string) {
	t.Helper()
	if m["code"] != code {
		t.Errorf("code %v, not %s", m["code"], code)
	}
}

func TestPostmortemFlow(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	open := fmt.Sprint(x.declare("engineer", "payments", "sev2"))
	w := x.send("engineer", "POST", "/api/incidents/"+open+"/postmortem", map[string]any{})
	expect(t, w, 409)
	problemOf(t, asMap(t, w), "notResolved")
	for _, role := range []string{"comms", "viewer"} {
		expect(t, x.send(role, "POST", "/api/incidents/"+open+"/postmortem", map[string]any{}), 403)
	}

	at, d := x.startPostmortem()
	body := d["body"].(string)
	for _, want := range []string{"## Summary", "## Impact", "## Timeline", "Duration", "Resolved", "## Root cause", "## What went badly"} {
		if !strings.Contains(body, want) {
			t.Errorf("the draft lacks %q:\n%s", want, body)
		}
	}
	inc := fmt.Sprintf("/api/incidents/%.0f", d["number"])
	if got := asMap(t, x.get("viewer", inc)); got["postmortemId"] != d["id"] {
		t.Errorf("incident names postmortem %v", got["postmortemId"])
	}
	w = x.send("engineer", "POST", inc+"/postmortem", map[string]any{})
	expect(t, w, 409)
	problemOf(t, asMap(t, w), "alreadyExists")

	aisha, marcus := x.idOf("Aisha Rahman"), x.idOf("Marcus Lindqvist")
	edit := map[string]any{"body": body + "\nMore.", "rootCause": "config", "version": 1, "actionItems": []any{map[string]any{"title": "", "ownerId": aisha, "due": "2026-12-20", "priority": "high"}}}
	w = x.send("engineer", "PUT", at, edit)
	expect(t, w, 422)
	if f := asMap(t, w)["fields"].(map[string]any); f["actionItems.0.title"] == nil || len(f) != 1 {
		t.Errorf("fields %v", f)
	}
	edit["actionItems"] = []any{map[string]any{"title": "Alert on the queue", "ownerId": aisha, "due": "2026-12-20", "priority": "high"}, map[string]any{"title": "Second", "ownerId": marcus, "due": "2026-12-21", "priority": "low"}}
	w = x.send("engineer", "PUT", at, edit)
	expect(t, w, 200)
	saved := asMap(t, w)
	items := saved["actionItems"].([]any)
	if len(items) != 2 || saved["rootCause"] != "config" || saved["openItems"] != 2.0 {
		t.Fatalf("saved %v", saved)
	}
	w = x.send("engineer", "PUT", at, edit)
	expect(t, w, 409)
	problemOf(t, asMap(t, w), "conflict")
	// A row with its id changes the item; a row left out removes it.
	edit["version"] = 2
	edit["actionItems"] = []any{map[string]any{"id": items[0].(map[string]any)["id"], "title": "Alert on the age", "ownerId": aisha, "due": "2026-12-20", "priority": "high", "status": "open"}}
	w = x.send("engineer", "PUT", at, edit)
	expect(t, w, 200)
	if got := asMap(t, w)["actionItems"].([]any); len(got) != 1 || got[0].(map[string]any)["id"] != items[0].(map[string]any)["id"] || got[0].(map[string]any)["title"] != "Alert on the age" {
		t.Errorf("items %v", got)
	}

	expect(t, x.send("engineer", "POST", at+"/request-review", map[string]any{"reviewerIds": []int64{}}), 422)
	expect(t, x.send("engineer", "POST", at+"/request-review", map[string]any{"reviewerIds": []int64{aisha}}), 422)
	expect(t, x.send("engineer", "POST", at+"/request-review", map[string]any{"reviewerIds": []int64{x.idOf("Thomas Berg")}}), 422)
	expect(t, x.send("engineer", "POST", at+"/request-review", map[string]any{"reviewerIds": []int64{marcus}}), 200)
	if x.scalar(fmt.Sprintf(`SELECT COUNT(*) FROM klar_notifications WHERE user_id=%d AND kind='postmortem.review' AND entity_id=%v AND params->>'incident' LIKE 'INC-%%' AND params->>'postmortem'<>''`, marcus, d["id"])) != 1 {
		t.Error("the reviewer got no notification")
	}
	me := asMap(t, x.get("lead", "/api/overview/me"))
	if n := len(me["reviews"].([]any)); n != 2 { // the seeded one and this one
		t.Errorf("%d reviews for Marcus", n)
	}
	expect(t, x.send("engineer", "PUT", at, edit), 409)
	w = x.send("engineer", "POST", at+"/review", map[string]any{"decision": "approve"})
	expect(t, w, 403) // the author, and an engineer has no postmortem.review
	expect(t, x.send("viewer", "POST", at+"/review", map[string]any{"decision": "approve"}), 403)
	expect(t, x.send("lead", "POST", at+"/review", map[string]any{"decision": "maybe"}), 422)
	if got := asMap(t, x.get("lead", at)); got["canReview"] != true {
		t.Error("Marcus cannot review")
	}
	expect(t, x.send("lead", "POST", at+"/review", map[string]any{"decision": "approve"}), 200)
	expect(t, x.send("engineer", "POST", at+"/publish", map[string]any{}), 403)
	w = x.send("lead", "POST", at+"/publish", map[string]any{})
	expect(t, w, 200)
	if got := asMap(t, w); got["status"] != "published" || got["publishedAt"] != float64(testNow.UnixMilli()) {
		t.Errorf("published %v %v", got["status"], got["publishedAt"])
	}
	edit["version"] = 5
	w = x.send("engineer", "PUT", at, edit)
	expect(t, w, 409)
	problemOf(t, asMap(t, w), "notDraft")
	expect(t, x.send("lead", "POST", at+"/comments", map[string]any{"body": "Late"}), 409)
	// Its action items stay editable.
	expect(t, x.send("engineer", "PATCH", fmt.Sprintf("/api/action-items/%v", items[0].(map[string]any)["id"]), map[string]any{"status": "done", "version": 2}), 200)
}

func TestPublishNeedsApprovals(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	at, _ := x.startPostmortem()
	w := x.send("lead", "POST", at+"/publish", map[string]any{})
	expect(t, w, 409)
	problemOf(t, asMap(t, w), "notInReview")
	expect(t, x.send("engineer", "POST", at+"/request-review", map[string]any{"reviewerIds": []int64{x.idOf("Marcus Lindqvist"), x.idOf("Emma Nygård")}}), 200)
	expect(t, x.send("lead", "POST", at+"/review", map[string]any{"decision": "approve"}), 200)
	w = x.send("lead", "POST", at+"/publish", map[string]any{})
	expect(t, w, 409)
	problemOf(t, asMap(t, w), "needsApproval")
	// Emma has no postmortem.review, but she is named.
	expect(t, x.send("comms", "POST", at+"/review", map[string]any{"decision": "approve"}), 200)
	expect(t, x.send("lead", "POST", at+"/publish", map[string]any{}), 200)
}

func TestPublishBlockedByOpenComment(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	at, _ := x.startPostmortem()
	expect(t, x.send("engineer", "POST", at+"/request-review", map[string]any{"reviewerIds": []int64{x.idOf("Marcus Lindqvist")}}), 200)
	expect(t, x.send("viewer", "POST", at+"/comments", map[string]any{"body": "Hi"}), 403)
	expect(t, x.send("comms", "POST", at+"/comments", map[string]any{"body": " "}), 422)
	w := x.send("comms", "POST", at+"/comments", map[string]any{"body": "How many customers?"})
	expect(t, w, 201)
	thread := asMap(t, w)["comments"].([]any)[0].(map[string]any)["id"]
	expect(t, x.send("engineer", "POST", at+"/comments", map[string]any{"body": "About 40.", "parentId": thread}), 201)
	expect(t, x.send("engineer", "POST", at+"/comments", map[string]any{"body": "x", "parentId": 99999}), 422)
	expect(t, x.send("lead", "POST", at+"/review", map[string]any{"decision": "approve"}), 200)
	w = x.send("lead", "POST", at+"/publish", map[string]any{})
	expect(t, w, 409)
	problemOf(t, asMap(t, w), "openComments")
	resolve := fmt.Sprintf("/api/postmortem-comments/%v/resolve", thread)
	expect(t, x.send("viewer", "POST", resolve, map[string]any{}), 403)
	expect(t, x.send("comms", "POST", resolve, map[string]any{}), 200)
	expect(t, x.send("lead", "POST", at+"/publish", map[string]any{}), 200)
}

func TestRejectionBecomesComment(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	at, _ := x.startPostmortem()
	expect(t, x.send("engineer", "POST", at+"/request-review", map[string]any{"reviewerIds": []int64{x.idOf("Marcus Lindqvist")}}), 200)
	expect(t, x.send("lead", "POST", at+"/review", map[string]any{"decision": "reject"}), 422)
	w := x.send("lead", "POST", at+"/review", map[string]any{"decision": "reject", "comment": "Name the trigger."})
	expect(t, w, 200)
	d := asMap(t, w)
	c := d["comments"].([]any)
	if d["status"] != "draft" || len(c) != 1 || c[0].(map[string]any)["body"] != "Name the trigger." || d["unresolvedThreads"] != 1.0 {
		t.Errorf("after the rejection %v %v", d["status"], c)
	}
	// Asking again starts the review afresh.
	w = x.send("engineer", "POST", at+"/request-review", map[string]any{"reviewerIds": []int64{x.idOf("Marcus Lindqvist")}})
	expect(t, w, 200)
	if r := asMap(t, w)["reviews"].([]any)[0].(map[string]any); r["decision"] != "pending" {
		t.Errorf("review %v", r)
	}
}

func TestActionItemOverdue(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	rows := asMap(t, x.get("viewer", "/api/action-items?rule="+urlEscape(`{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"status","operator":"is","values":["open"]}]}`)))["items"].([]any)
	if len(rows) == 0 {
		t.Fatal("no open items")
	}
	overdue := 0
	for _, r := range rows {
		m := r.(map[string]any)
		if (m["due"].(string) < "2026-12-13") != (m["overdue"] == true) {
			t.Errorf("due %v overdue %v", m["due"], m["overdue"])
		}
		if m["overdue"] == true {
			overdue++
		}
	}
	sum := asMap(t, x.get("viewer", "/api/action-items/summary"))
	if sum["overdue"] == 0.0 || overdue == 0 {
		t.Errorf("summary %v, %d overdue on the first page", sum, overdue)
	}
	if x.scalar(`SELECT COUNT(*) FROM action_items WHERE due='2026-12-12' AND status='open'`) < 1 {
		t.Error("no item was due yesterday")
	}
	for _, role := range []string{"comms", "viewer"} {
		expect(t, x.get(role, "/api/action-items/export.csv"), 403)
	}
	w := x.get("engineer", "/api/action-items/export.csv")
	expect(t, w, 200)
	if n := strings.Count(strings.TrimSpace(w.Body.String()), "\n"); n != x.count("action_items") {
		t.Errorf("%d lines", n)
	}
}

func TestWontfixNeedsReason(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	id := x.scalar(`SELECT id FROM action_items WHERE status='open' ORDER BY due LIMIT 1`)
	at := fmt.Sprintf("/api/action-items/%d", id)
	w := x.send("engineer", "PATCH", at, map[string]any{"status": "wontfix", "version": 1})
	expect(t, w, 422)
	if asMap(t, w)["fields"].(map[string]any)["reason"] == nil {
		t.Error("no message on reason")
	}
	expect(t, x.send("engineer", "PATCH", at, map[string]any{"due": "soon", "ownerId": 1, "version": 1}), 422)
	expect(t, x.send("comms", "PATCH", at, map[string]any{"status": "done", "version": 1}), 403)
	w = x.send("engineer", "PATCH", at, map[string]any{"status": "wontfix", "reason": "Replaced soon", "version": 1})
	expect(t, w, 200)
	if m := asMap(t, w); m["doneAt"] != float64(testNow.UnixMilli()) || m["overdue"] != false {
		t.Errorf("closed %v", m)
	}
	expect(t, x.send("engineer", "PATCH", at, map[string]any{"status": "open", "version": 1}), 409)

	bulk := map[string]any{"action": "open", "ids": []int64{id}}
	expect(t, x.send("viewer", "POST", "/api/action-items/bulk", bulk), 403)
	expect(t, x.send("engineer", "POST", "/api/action-items/bulk", bulk), 200)
	if x.scalar(fmt.Sprintf(`SELECT COUNT(*) FROM action_items WHERE id=%d AND status='open' AND reason IS NULL AND done_at IS NULL`, id)) != 1 {
		t.Error("not reopened cleanly")
	}
	w = x.send("engineer", "POST", "/api/action-items/bulk", bulk)
	expect(t, w, 200)
	if m := asMap(t, w); m["unchanged"] != 1.0 {
		t.Errorf("again %v", m)
	}
	w = x.send("engineer", "POST", "/api/action-items/bulk", map[string]any{"action": "assign", "matching": true, "q": "", "ownerId": x.idOf("Aisha Rahman"), "except": []int64{id}})
	expect(t, w, 200)
	expect(t, x.send("engineer", "POST", "/api/action-items/bulk", map[string]any{"action": "done"}), 422)
}

func TestSeedPostmortems(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	if x.count("postmortems") < 6 {
		t.Errorf("%d postmortems", x.count("postmortems"))
	}
	if x.scalar(`SELECT COUNT(*) FROM incidents WHERE severity IN('sev1','sev2') AND status='resolved' AND merged_into_id IS NULL AND id NOT IN(SELECT incident_id FROM postmortems)`) != 1 {
		t.Error("exactly one resolved SEV1-2 incident should wait for its postmortem")
	}
	page := asMap(t, x.get("viewer", "/api/postmortems?sort=published&desc=1"))
	if page["total"] != float64(x.count("postmortems")) {
		t.Errorf("total %v", page["total"])
	}
	found := asMap(t, x.get("viewer", "/api/search?q=BankID"))
	if len(found["postmortems"].([]any)) == 0 {
		t.Error("search finds no postmortem")
	}
	if x.scalar(`SELECT COUNT(*) FROM postmortems WHERE body_md LIKE '%!(%'`) != 0 {
		t.Error("a document has a formatting slip")
	}
}

// The editor sends rows without a status, the bulk action leaves what will not be done alone, and the tiles
// count what their filters list.
func TestActionItemEditorAndTiles(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	pm := x.scalar(`SELECT p.id FROM postmortems p JOIN action_items a ON a.postmortem_id=p.id WHERE p.status='draft' LIMIT 1`)
	if pm == 0 {
		pm = x.scalar(`SELECT postmortem_id FROM action_items LIMIT 1`)
		x.mustExec(`UPDATE postmortems SET status='draft' WHERE id=?`, pm)
	}
	id := x.scalar(fmt.Sprintf(`SELECT id FROM action_items WHERE postmortem_id=%d LIMIT 1`, pm))
	x.mustExec(`UPDATE action_items SET status='wontfix',reason='Replaced',done_at='2026-12-01T00:00:00Z' WHERE id=?`, id)
	at := fmt.Sprintf("/api/postmortems/%d", pm)
	version := asMap(t, x.get("engineer", at))["version"]
	body := map[string]any{"body": "Text", "rootCause": "config", "version": version, "actionItems": []any{
		map[string]any{"id": id, "title": "Kept title", "ownerId": x.idOf("Aisha Rahman"), "due": "2026-12-20", "priority": "high"},
		map[string]any{"id": 0, "title": "A new one", "ownerId": x.idOf("Aisha Rahman"), "due": "2026-12-20", "priority": "low"},
	}}
	expect(t, x.send("viewer", "PUT", at, body), 403)
	expect(t, x.send("comms", "PUT", at, body), 403)
	expect(t, x.send("engineer", "PUT", at, body), 200)
	if x.scalar(fmt.Sprintf(`SELECT COUNT(*) FROM action_items WHERE id=%d AND status='wontfix' AND reason='Replaced' AND done_at IS NOT NULL`, id)) != 1 {
		t.Error("the editor lost the state of an item")
	}
	if x.scalar(`SELECT COUNT(*) FROM action_items WHERE title='A new one' AND status='open'`) != 1 {
		t.Error("the new item is not open")
	}
	w := x.send("engineer", "POST", "/api/action-items/bulk", map[string]any{"action": "done", "ids": []int64{id}})
	expect(t, w, 200)
	if m := asMap(t, w); m["unchanged"] != 1.0 {
		t.Errorf("an item that will not be done was marked done: %v", m)
	}

	sum := asMap(t, x.get("viewer", "/api/action-items/summary"))
	cond := func(field, op, value string) string {
		return `{"type":"condition","field":"` + field + `","operator":"` + op + `","values":["` + value + `"]}`
	}
	for tile, conds := range map[string]string{
		"open":         cond("status", "is", "open"),
		"overdue":      cond("status", "is", "open") + "," + cond("due", "before", "2026-12-13"),
		"closedLast30": cond("closed", "inLastDays", "30"),
	} {
		rule := `{"type":"group","combinator":"all","not":false,"children":[` + conds + `]}`
		page := asMap(t, x.get("viewer", "/api/action-items?rule="+urlEscape(rule)))
		if page["total"] != sum[tile] || sum[tile] == 0.0 {
			t.Errorf("%s: tile %v, list %v", tile, sum[tile], page["total"])
		}
	}
}
