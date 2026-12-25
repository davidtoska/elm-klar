package main

import (
	stdcsv "encoding/csv"
	"fmt"
	"strings"
	"testing"
)

// ---- S13: the ticket list's filters, export, bulk and views ----

func TestTicketListContract(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	var all Page[Ticket]
	visible := count(t, e, `SELECT COUNT(*) FROM tickets WHERE queue_id NOT IN (SELECT id FROM queues WHERE restricted=1)`)
	if c.get("/api/tickets?pageSize=200", &all) != 200 || all.Total != visible {
		t.Fatalf("all tickets: %d of %d", all.Total, visible)
	}
	// Every filter answers a total that equals the rows the database holds for it.
	for _, f := range []struct{ query, sql string }{
		{"status=open,pending", `status IN ('open','pending')`},
		{"priority=urgent,high", `priority IN ('urgent','high')`},
		{"type=incident", `type='incident'`},
		{"channel=chat,phone", `channel IN ('chat','phone')`},
		{"assignee=none", `assignee_id IS NULL`},
		{"awaiting=agent", `(status='new' OR last_customer_message_at>last_agent_message_at)`},
		{"plan=enterprise", `org_id IN (SELECT id FROM organisations WHERE plan='enterprise')`},
		{"queue=1,2", `queue_id IN (1,2)`},
		{"rating=bad", `csat IS NOT NULL AND csat<=2`},
	} {
		var page Page[Ticket]
		if status := c.get("/api/tickets?pageSize=1&"+f.query, &page); status != 200 {
			t.Fatalf("%s: %d", f.query, status)
		}
		if want := count(t, e, `SELECT COUNT(*) FROM tickets t WHERE `+f.sql+` AND queue_id NOT IN (SELECT id FROM queues WHERE restricted=1)`); page.Total != want {
			t.Fatalf("%s: total %d, database %d", f.query, page.Total, want)
		}
	}
	for _, bad := range []string{"type=nope", "channel=fax", "plan=free", "awaiting=both", "rating=good", "when=never", "assignee=x", "sort=nope"} {
		if status, _ := c.do("GET", "/api/tickets?"+bad, nil, ""); status != 422 {
			t.Fatalf("%s: %d, want 422", bad, status)
		}
	}
	var org Page[Ticket]
	c.get("/api/tickets?pageSize=1&organisation=1", &org)
	if org.Total != count(t, e, `SELECT COUNT(*) FROM tickets WHERE org_id=1 AND queue_id NOT IN (SELECT id FROM queues WHERE restricted=1)`) {
		t.Fatalf("organisation filter: %d", org.Total)
	}
	// Combined filters and the sort stay stable across pages.
	var one, two Page[Ticket]
	c.get("/api/tickets?pageSize=10&page=1&sort=priority&dir=desc&status=open,new", &one)
	c.get("/api/tickets?pageSize=10&page=2&sort=priority&dir=desc&status=open,new", &two)
	if len(one.Items) != 10 || len(two.Items) == 0 || one.Items[9].ID == two.Items[0].ID {
		t.Fatalf("paging: %d %d", len(one.Items), len(two.Items))
	}
}

func TestTicketExportCsv(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	if _, err := e.store.db.Exec(`UPDATE tickets SET subject='=HYPERLINK("x")' WHERE id=3`); err != nil {
		t.Fatal(err)
	}
	status, body := lead.do("GET", "/api/tickets/export.csv?status=open&sort=id&dir=asc", nil, "")
	if status != 200 {
		t.Fatalf("export: %d %s", status, body)
	}
	rows, err := stdcsv.NewReader(strings.NewReader(string(body))).ReadAll()
	if err != nil {
		t.Fatal(err)
	}
	var open Page[Ticket]
	lead.get("/api/tickets?status=open&pageSize=1", &open)
	if len(rows)-1 != open.Total || rows[0][0] != "id" {
		t.Fatalf("csv rows %d, list total %d", len(rows)-1, open.Total)
	}
	if _, body = lead.do("GET", "/api/tickets/export.csv?ids=3", nil, ""); !strings.Contains(string(body), `'=HYPERLINK`) {
		t.Fatalf("a formula cell is not guarded: %s", body)
	}
	if status, _ := e.observer().do("GET", "/api/tickets/export.csv", nil, ""); status != 403 {
		t.Fatalf("observer export: %d", status)
	}
	res, _ := lead.raw("GET", "/api/tickets/export.csv", nil, nil)
	if ct := res.Header.Get("Content-Type"); !strings.HasPrefix(ct, "text/csv") || !strings.Contains(res.Header.Get("Content-Disposition"), "tickets.csv") {
		t.Fatalf("headers %q %q", ct, res.Header.Get("Content-Disposition"))
	}
}

func TestExportRespectsQueues(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	e.restrictedTicket()
	for who, c := range map[string]*client{"agent": e.agent(), "editor": e.editor()} {
		_, body := c.do("GET", "/api/tickets/export.csv?q=ZZ-RESTRICTED&ids=7731", nil, "")
		if strings.Contains(string(body), "7731") || strings.Contains(string(body), "RESTRICTED") {
			t.Fatalf("%s exported the restricted ticket: %.200s", who, body)
		}
		_, all := c.do("GET", "/api/tickets/export.csv", nil, "")
		if strings.Contains(string(all), "ZZ-RESTRICTED") {
			t.Fatalf("%s exported the restricted ticket in the full file", who)
		}
	}
	_, body := e.admin().do("GET", "/api/tickets/export.csv?ids=7731", nil, "")
	if !strings.Contains(string(body), "ZZ-RESTRICTED-7731") {
		t.Fatalf("the admin cannot export it: %.200s", body)
	}
}

type bulkAnswer struct {
	WouldChange      int        `json:"wouldChange"`
	WouldSendReplies int        `json:"wouldSendReplies"`
	Changed          []int64    `json:"changed"`
	Skipped          []bulkSkip `json:"skipped"`
}

func bulk(t *testing.T, c *client, body map[string]any) (int, bulkAnswer, []byte) {
	t.Helper()
	status, raw := c.write("POST", "/api/tickets/bulk", body)
	var a bulkAnswer
	if status == 200 {
		decodeInto(t, raw, &a)
	}
	return status, a, raw
}

func TestBulkByFilter(t *testing.T) {
	t.Parallel()
	e := midEnv(t)
	lead := e.lead()
	var tag struct{ ID int64 }
	status, raw := lead.write("POST", "/api/tags", map[string]any{"name": "bulk-tag", "color": "info"})
	if status != 201 {
		t.Fatalf("tag: %d %s", status, raw)
	}
	decodeInto(t, raw, &tag)
	filter := "status=open&priority=normal"
	var list Page[Ticket]
	lead.get("/api/tickets?pageSize=1&"+filter, &list)
	if list.Total < 3 {
		t.Fatalf("only %d tickets match", list.Total)
	}
	st, a, raw := bulk(t, lead, map[string]any{"filter": filter, "except": []int64{}, "action": "addTag", "tagId": tag.ID})
	if st != 200 || len(a.Changed) != list.Total || len(a.Skipped) != 0 {
		t.Fatalf("bulk by filter: %d %s (list total %d)", st, raw, list.Total)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM ticket_tags WHERE tag_id=?`, tag.ID); n != list.Total {
		t.Fatalf("%d tickets carry the tag, want %d", n, list.Total)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM ticket_events WHERE kind='tag.add' AND cause='bulk'`); n != list.Total {
		t.Fatalf("%d events, want %d", n, list.Total)
	}
	// By ids, with an exception; a second run skips what already has the tag.
	st, a, raw = bulk(t, lead, map[string]any{"filter": filter, "except": []int64{a.Changed[0]}, "action": "addTag", "tagId": tag.ID})
	if st != 200 || len(a.Changed) != 0 || len(a.Skipped) != list.Total-1 {
		t.Fatalf("second run: %d %s", st, raw)
	}
	st, a, _ = bulk(t, lead, map[string]any{"ids": []int64{a.Skipped[0].ID}, "action": "priority", "priority": "high"})
	if st != 200 || len(a.Changed) != 1 {
		t.Fatalf("bulk by ids: %d %+v", st, a)
	}
	if st, _, _ = bulk(t, lead, map[string]any{"ids": []int64{1}, "action": "nope"}); st != 422 {
		t.Fatalf("unknown action: %d", st)
	}
	if st, _, _ = bulk(t, lead, map[string]any{"action": "priority", "priority": "high"}); st != 422 {
		t.Fatalf("no target: %d", st)
	}
	if st, _, _ = bulk(t, lead, map[string]any{"filter": "status=%zz", "action": "priority", "priority": "high"}); st != 422 {
		t.Fatalf("a filter that cannot be read: %d", st)
	}
	if st, _, _ = bulk(t, e.agent(), map[string]any{"ids": []int64{1}, "action": "priority", "priority": "high"}); st != 403 {
		t.Fatalf("agent bulk: %d", st)
	}
}

func TestBulkPreviewWritesNothingAndEqualsResult(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	macro := count(t, e, `SELECT id FROM macros WHERE internal=0 ORDER BY id LIMIT 1`)
	filter := "status=open"
	snapshot := func() string {
		return fmt.Sprint(count(t, e, `SELECT COUNT(*) FROM messages`), count(t, e, `SELECT COUNT(*) FROM ticket_events`), count(t, e, `SELECT COUNT(*) FROM klar_audit`), count(t, e, `SELECT COALESCE(SUM(version),0) FROM tickets`))
	}
	for _, body := range []map[string]any{
		{"filter": filter, "action": "macro", "macroId": macro},
		{"filter": filter, "action": "assign", "assigneeId": 1},
		{"filter": filter, "action": "status", "status": "solved"},
	} {
		before := snapshot()
		body["preview"] = true
		st, preview, raw := bulk(t, lead, body)
		if st != 200 || snapshot() != before {
			t.Fatalf("preview %v: %d %s; state moved %s -> %s", body["action"], st, raw, before, snapshot())
		}
		body["preview"] = false
		st, result, raw := bulk(t, lead, body)
		if st != 200 || len(result.Changed) != preview.WouldChange || len(result.Skipped) != len(preview.Skipped) {
			t.Fatalf("%v: preview %+v, result %s", body["action"], preview, raw)
		}
		if body["action"] == "macro" {
			if preview.WouldSendReplies != preview.WouldChange || preview.WouldChange == 0 {
				t.Fatalf("a public macro sends one reply per ticket: %+v", preview)
			}
		}
	}
}

func TestBulkSkipsAndReports(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	e.restrictedTicket()
	lead := e.lead()
	if _, err := e.store.db.Exec(`UPDATE tickets SET status='closed' WHERE id=2`); err != nil {
		t.Fatal(err)
	}
	// A closed ticket, one that does not exist and one in a queue the lead cannot read.
	st, a, raw := bulk(t, lead, map[string]any{"ids": []int64{2, 999999}, "action": "priority", "priority": "urgent"})
	if st != 200 || len(a.Changed) != 0 {
		t.Fatalf("closed: %d %s", st, raw)
	}
	if len(a.Skipped) != 1 || a.Skipped[0].ID != 2 || a.Skipped[0].Reason == "" {
		t.Fatalf("skipped %+v", a.Skipped)
	}
	// Solving needs an assignee and a contact reason: those are skipped with the reason.
	if _, err := e.store.db.Exec(`UPDATE tickets SET status='open', assignee_id=NULL WHERE id IN (3,4)`); err != nil {
		t.Fatal(err)
	}
	st, a, raw = bulk(t, lead, map[string]any{"ids": []int64{3, 4}, "action": "status", "status": "solved"})
	if st != 200 || len(a.Skipped) != 2 || len(a.Changed) != 0 {
		t.Fatalf("solve: %d %s", st, raw)
	}
	for _, s := range a.Skipped {
		if s.Reason == "" {
			t.Fatalf("a skip with no reason: %+v", s)
		}
	}
	// A skip leaves the ticket as it was.
	if n := count(t, e, `SELECT COUNT(*) FROM tickets WHERE id IN (3,4) AND status='open'`); n != 2 {
		t.Fatalf("a skipped ticket changed: %d", n)
	}
	// A ticket in a restricted queue does not exist for a lead who is no member of it: it
	// is not in the target at all. The admin sees and changes it.
	st, a, raw = bulk(t, lead, map[string]any{"ids": []int64{7731}, "action": "priority", "priority": "high"})
	if st != 200 || len(a.Changed) != 0 || len(a.Skipped) != 0 {
		t.Fatalf("lead on the restricted ticket: %d %s", st, raw)
	}
	st, a, _ = bulk(t, e.admin(), map[string]any{"ids": []int64{7731}, "action": "priority", "priority": "high"})
	if st != 200 || len(a.Changed) != 1 {
		t.Fatalf("admin on the restricted queue: %d %+v", st, a)
	}
}

func TestViewsPerViewWrites(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent, lead := e.agent(), e.lead()
	var views struct{ Items []View }
	agent.get("/api/views", &views)
	system := 0
	for _, v := range views.Items {
		if v.System {
			system++
			if v.OwnerID != nil || v.Mine || v.Params == "" {
				t.Fatalf("system view %+v", v)
			}
		}
	}
	if system != 5 {
		t.Fatalf("%d system views, want 5", system)
	}
	status, raw := agent.write("POST", "/api/views", map[string]any{"name": "My open", "json": `{"v":1}`, "params": "status=open", "pinned": true})
	var mine View
	decodeInto(t, raw, &mine)
	if status != 201 || mine.Key == "" || !mine.Mine || !mine.Pinned || mine.Version != 1 {
		t.Fatalf("create: %d %s", status, raw)
	}
	if status, raw = agent.write("POST", "/api/views", map[string]any{"name": "my OPEN", "json": "", "params": ""}); status != 422 || fieldsOf(t, raw)["name"] == "" {
		t.Fatalf("duplicate name: %d %s", status, raw)
	}
	status, raw = agent.write("PUT", "/api/views/"+mine.Key, map[string]any{"name": "Renamed", "json": `{"v":1}`, "params": "status=open", "version": mine.Version})
	var renamed View
	decodeInto(t, raw, &renamed)
	if status != 200 || renamed.Name != "Renamed" || renamed.Version != 2 || renamed.Pinned {
		t.Fatalf("update: %d %s", status, raw)
	}
	if status, _ = agent.write("PUT", "/api/views/"+mine.Key, map[string]any{"name": "Stale", "json": "", "params": "", "version": 1}); status != 409 {
		t.Fatalf("stale version: %d", status)
	}
	// At most five pinned.
	for i := 0; i < 5; i++ {
		if status, raw = agent.write("POST", "/api/views", map[string]any{"name": fmt.Sprintf("Pin %d", i), "json": "", "params": "", "pinned": true}); status != 201 {
			t.Fatalf("pin %d: %d %s", i, status, raw)
		}
	}
	if status, raw = agent.write("POST", "/api/views", map[string]any{"name": "Pin extra", "json": "", "params": "", "pinned": true}); status != 422 || fieldsOf(t, raw)["pinned"] == "" {
		t.Fatalf("sixth pin: %d %s", status, raw)
	}
	// A lead shares a view; the agent sees it locked, and the delete is the owner's.
	status, raw = lead.write("POST", "/api/views", map[string]any{"name": "Team view", "json": "", "params": "assignee=none", "shared": true})
	var shared View
	decodeInto(t, raw, &shared)
	if status != 201 || !shared.Shared {
		t.Fatalf("shared: %d %s", status, raw)
	}
	var seen struct{ Items []View }
	agent.get("/api/views", &seen)
	found := false
	for _, v := range seen.Items {
		if v.Key == shared.Key {
			found = !v.Mine && v.Shared
		}
	}
	if !found {
		t.Fatal("the agent does not see the shared view as someone else's")
	}
	if status, _ = agent.write("DELETE", "/api/views/"+mine.Key, nil); status != 204 {
		t.Fatalf("delete own: %d", status)
	}
	if count(t, e, `SELECT COUNT(*) FROM saved_views WHERE key=?`, mine.Key) != 0 {
		t.Fatal("not deleted")
	}
}

func TestViewNotMine403(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent, lead := e.agent(), e.lead()
	_, raw := lead.write("POST", "/api/views", map[string]any{"name": "Leon only", "json": "", "params": ""})
	var v View
	decodeInto(t, raw, &v)
	body := map[string]any{"name": "Taken", "json": "", "params": "", "version": 1}
	if status, _ := agent.write("PUT", "/api/views/"+v.Key, body); status != 403 {
		t.Fatalf("update another's view: %d", status)
	}
	if status, _ := agent.write("DELETE", "/api/views/"+v.Key, nil); status != 403 {
		t.Fatalf("delete another's view: %d", status)
	}
	// Not even a lead may change a system view.
	for _, method := range []string{"PUT", "DELETE"} {
		if status, _ := lead.write(method, "/api/views/system-breached", body); status != 403 {
			t.Fatalf("%s a system view: %d", method, status)
		}
	}
	if status, _ := lead.write("DELETE", "/api/views/nothing-here", nil); status != 404 {
		t.Fatalf("unknown key: %d", status)
	}
}

// A bulk answer carries what each changed ticket had before, and removeTag takes a tag
// back: the client's Undo is built from these two.
func TestBulkUndoPreviousAndRemoveTag(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	var list Page[Ticket]
	lead.get("/api/tickets?pageSize=5&status=open", &list)
	if len(list.Items) < 2 {
		t.Skip("too few tickets in the small seed")
	}
	ids := []int64{list.Items[0].ID, list.Items[1].ID}
	st, a, raw := bulk(t, lead, map[string]any{"ids": ids, "action": "priority", "priority": "urgent"})
	var answer struct {
		Previous []struct {
			ID       int64  `json:"id"`
			Priority string `json:"priority"`
			Status   string `json:"status"`
		} `json:"previous"`
	}
	decodeInto(t, raw, &answer)
	if st != 200 || len(a.Changed) != 2 || len(answer.Previous) != 2 || answer.Previous[0].Priority == "" || answer.Previous[0].Status != "open" {
		t.Fatalf("previous: %d %s", st, raw)
	}
	if st, a, raw = bulk(t, lead, map[string]any{"ids": ids, "action": "priority", "priority": "low"}); st != 200 || len(a.Changed) != 2 {
		t.Fatalf("priority again: %d %s", st, raw)
	}
	var tag struct{ ID int64 }
	_, raw = lead.write("POST", "/api/tags", map[string]any{"name": "undo-tag", "color": "info"})
	decodeInto(t, raw, &tag)
	bulk(t, lead, map[string]any{"ids": ids, "action": "addTag", "tagId": tag.ID})
	st, a, raw = bulk(t, lead, map[string]any{"ids": ids, "action": "removeTag", "tagId": tag.ID})
	if st != 200 || len(a.Changed) != 2 || count(t, e, `SELECT COUNT(*) FROM ticket_tags WHERE tag_id=?`, tag.ID) != 0 {
		t.Fatalf("removeTag: %d %s", st, raw)
	}
	if st, a, _ = bulk(t, lead, map[string]any{"ids": ids, "action": "removeTag", "tagId": tag.ID}); st != 200 || len(a.Changed) != 0 || len(a.Skipped) != 2 {
		t.Fatalf("removing twice skips: %d %+v", st, a)
	}
}
