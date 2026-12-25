package main

import (
	"fmt"
	"testing"
)

type queueAnswer struct {
	Items []QueueInfo `json:"items"`
}

func queueOf(t *testing.T, c *client, id int64) QueueInfo {
	t.Helper()
	var all queueAnswer
	if status := c.get("/api/queues", &all); status != 200 {
		t.Fatalf("queues: %d", status)
	}
	for _, q := range all.Items {
		if q.ID == id {
			return q
		}
	}
	t.Fatalf("queue %d not listed", id)
	return QueueInfo{}
}

func TestQueueMembers(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin, agent, lead := e.admin(), e.agent(), e.lead()
	ada := e.userID("agent@helpdesk.test")
	billing := queueOf(t, admin, 1)
	found := false
	for _, m := range billing.Members {
		found = found || m == ada
	}
	if !found {
		t.Fatalf("Ada should start in Billing: %v", billing.Members)
	}
	// Only the administrator manages queues; others do not see member lists.
	if status, _ := lead.write("PUT", "/api/queues/1/members", map[string]any{"userIds": []int64{ada}, "version": billing.Version}); status != 403 {
		t.Fatalf("lead sets members: %d", status)
	}
	if got := queueOf(t, lead, 1).Members; len(got) != 0 {
		t.Fatalf("a lead sees members: %v", got)
	}
	ticket := e.openTicketIn(1)
	if status, body := putTicket(t, agent, ticket, map[string]any{"priority": "high"}); status != 200 {
		t.Fatalf("Ada edits as a member: %d %s", status, body)
	}
	var rest []int64
	for _, m := range billing.Members {
		if m != ada {
			rest = append(rest, m)
		}
	}
	status, body := admin.write("PUT", "/api/queues/1/members", map[string]any{"userIds": rest, "version": billing.Version})
	if status != 200 {
		t.Fatalf("remove Ada: %d %s", status, body)
	}
	if status, body = putTicket(t, agent, ticket, map[string]any{"priority": "urgent"}); status != 403 {
		t.Fatalf("Ada edits after removal: %d %s", status, body)
	}
	if status, _ = agent.write("POST", fmt.Sprintf("/api/tickets/%d/messages", ticket), map[string]any{"body": "x"}); status != 403 {
		t.Fatalf("Ada replies after removal: %d", status)
	}
	// A stale version is a conflict, an unknown person a field problem.
	if status, _ = admin.write("PUT", "/api/queues/1/members", map[string]any{"userIds": rest, "version": billing.Version}); status != 409 {
		t.Fatalf("stale version: %d", status)
	}
	fresh := queueOf(t, admin, 1)
	if status, body = admin.write("PUT", "/api/queues/1/members", map[string]any{"userIds": []int64{99999}, "version": fresh.Version}); status != 422 || fieldsOf(t, body)["userIds"] == "" {
		t.Fatalf("unknown user: %d %s", status, body)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='queue.members'`) != 1 {
		t.Fatal("the member change was not audited once")
	}
}

// A deactivated member does not stop the queue from being saved; one who is not a member still
// cannot be put in.
func TestQueueKeepsADeactivatedMember(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin, ada := e.admin(), e.userID("agent@helpdesk.test")
	if _, err := e.store.db.Exec(`UPDATE users SET active=0 WHERE id=?`, ada); err != nil {
		t.Fatal(err)
	}
	q := queueOf(t, admin, 1)
	if status, body := admin.write("PUT", "/api/queues/1/members", map[string]any{"userIds": q.Members, "version": q.Version}); status != 200 {
		t.Fatalf("save the members as they are: %d %s", status, body)
	}
	q = queueOf(t, admin, 1)
	var rest []int64
	for _, m := range q.Members {
		if m != ada {
			rest = append(rest, m)
		}
	}
	if len(rest) != len(q.Members)-1 {
		t.Fatalf("Ada is no member any more: %v", q.Members)
	}
	if status, body := admin.write("PUT", "/api/queues/1/members", map[string]any{"userIds": rest, "version": q.Version}); status != 200 {
		t.Fatalf("take her out: %d %s", status, body)
	}
	q = queueOf(t, admin, 1)
	if status, body := admin.write("PUT", "/api/queues/1/members", map[string]any{"userIds": append(rest, ada), "version": q.Version}); status != 422 {
		t.Fatalf("put her in again: %d %s", status, body)
	}
}

func TestQueueRestrictedSwitch(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin, agent := e.admin(), e.agent()
	ada := e.userID("agent@helpdesk.test")
	q := queueOf(t, admin, 1)
	status, body := admin.write("PUT", "/api/queues/1", map[string]any{"name": "Billing", "description": q.Description, "restricted": true, "version": q.Version})
	if status != 200 {
		t.Fatalf("restrict: %d %s", status, body)
	}
	// Ada is a member, so she still sees it; take her out and it disappears for her.
	if status = agent.get("/api/queues", nil); status != 200 || !queueSeen(t, agent, 1) {
		t.Fatal("a member lost sight of a restricted queue")
	}
	q = queueOf(t, admin, 1)
	var rest []int64
	for _, m := range q.Members {
		if m != ada {
			rest = append(rest, m)
		}
	}
	if status, body = admin.write("PUT", "/api/queues/1/members", map[string]any{"userIds": rest, "version": q.Version}); status != 200 {
		t.Fatalf("remove Ada: %d %s", status, body)
	}
	if queueSeen(t, agent, 1) {
		t.Fatal("a non-member sees the restricted queue")
	}
	ticket := e.openTicketIn(1)
	if status = agent.get(fmt.Sprintf("/api/tickets/%d", ticket), nil); status != 404 {
		t.Fatalf("restricted ticket for a non-member: %d", status)
	}
	// Switch it off again and she reads it (but still may not change it).
	q = queueOf(t, admin, 1)
	if status, body = admin.write("PUT", "/api/queues/1", map[string]any{"name": "Billing", "description": "", "restricted": false, "version": q.Version}); status != 200 {
		t.Fatalf("unrestrict: %d %s", status, body)
	}
	if status = agent.get(fmt.Sprintf("/api/tickets/%d", ticket), nil); status != 200 {
		t.Fatalf("ticket after unrestricting: %d", status)
	}
	// Validation: name taken, stale version, only the administrator.
	q = queueOf(t, admin, 1)
	if status, body = admin.write("PUT", "/api/queues/1", map[string]any{"name": "Technical", "restricted": false, "version": q.Version}); status != 422 || fieldsOf(t, body)["name"] == "" {
		t.Fatalf("duplicate name: %d %s", status, body)
	}
	if status, _ = admin.write("PUT", "/api/queues/1", map[string]any{"name": "Billing", "version": q.Version - 1}); status != 409 {
		t.Fatalf("stale: %d", status)
	}
	if status, _ = e.lead().write("PUT", "/api/queues/1", map[string]any{"name": "Billing", "version": q.Version}); status != 403 {
		t.Fatalf("lead: %d", status)
	}
}

func queueSeen(t *testing.T, c *client, id int64) bool {
	t.Helper()
	var all queueAnswer
	c.get("/api/queues", &all)
	for _, q := range all.Items {
		if q.ID == id {
			return true
		}
	}
	return false
}

type tagAnswer struct {
	Items []TagInfo `json:"items"`
}

func TestTagRenameAndArchive(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	editor, agent := e.editor(), e.agent()
	status, body := editor.write("POST", "/api/tags", map[string]any{"name": "rename-me", "color": "info"})
	if status != 201 {
		t.Fatalf("create: %d %s", status, body)
	}
	var tag TagInfo
	decodeInto(t, body, &tag)
	// Rename and recolour.
	status, body = editor.write("PUT", fmt.Sprintf("/api/tags/%d", tag.ID), map[string]any{"name": "renamed", "color": "warning", "version": tag.Version})
	if status != 200 {
		t.Fatalf("rename: %d %s", status, body)
	}
	decodeInto(t, body, &tag)
	if tag.Name != "renamed" || tag.Color != "warning" || tag.Version != 2 {
		t.Fatalf("renamed: %+v", tag)
	}
	if status, body = editor.write("PUT", fmt.Sprintf("/api/tags/%d", tag.ID), map[string]any{"name": "vip", "color": "info", "version": tag.Version}); status != 422 || fieldsOf(t, body)["name"] == "" {
		t.Fatalf("duplicate: %d %s", status, body)
	}
	if status, _ = editor.write("PUT", fmt.Sprintf("/api/tags/%d", tag.ID), map[string]any{"name": "renamed", "color": "info", "version": 1}); status != 409 {
		t.Fatalf("stale: %d", status)
	}
	if status, _ = agent.write("PUT", fmt.Sprintf("/api/tags/%d", tag.ID), map[string]any{"name": "renamed", "color": "info", "version": tag.Version}); status != 403 {
		t.Fatalf("agent: %d", status)
	}
	// Put it on a ticket, so the usage count is 1, then archive it.
	ticket := e.openTicketIn(3)
	if _, err := e.store.db.Exec(`INSERT INTO ticket_tags(ticket_id,tag_id) VALUES(?,?)`, ticket, tag.ID); err != nil {
		t.Fatal(err)
	}
	status, body = editor.write("PUT", fmt.Sprintf("/api/tags/%d", tag.ID), map[string]any{"name": "renamed", "color": "warning", "archived": true, "version": tag.Version})
	if status != 200 {
		t.Fatalf("archive: %d %s", status, body)
	}
	decodeInto(t, body, &tag)
	if !tag.Archived || tag.Uses != 1 {
		t.Fatalf("archived: %+v", tag)
	}
	// Not offered any more, except to the screen that asks for all of them.
	var offered, all tagAnswer
	agent.get("/api/tags", &offered)
	for _, g := range offered.Items {
		if g.ID == tag.ID {
			t.Fatal("an archived tag is offered")
		}
	}
	editor.get("/api/tags?all=1", &all)
	seen := false
	for _, g := range all.Items {
		seen = seen || (g.ID == tag.ID && g.Archived)
	}
	if !seen {
		t.Fatal("all=1 does not list the archived tag")
	}
	agent.get("/api/tags?all=1", &all)
	for _, g := range all.Items {
		if g.Archived {
			t.Fatal("an agent reads archived tags")
		}
	}
	// A new ticket refuses it; the ticket that has it keeps it on edit; others cannot add it.
	status, body = e.lead().write("POST", "/api/tickets", map[string]any{"subject": "Archived tag", "body": "x", "priority": "low", "channel": "chat", "customerId": 2, "queueId": 3, "tags": []int64{tag.ID}})
	if status != 422 || fieldsOf(t, body)["tags"] == "" {
		t.Fatalf("new ticket with archived tag: %d %s", status, body)
	}
	if status, body = putTicket(t, e.lead(), ticket, map[string]any{"priority": "high", "assigneeId": nil}); status != 200 {
		t.Fatalf("edit keeping the archived tag: %d %s", status, body)
	}
	if count(t, e, `SELECT COUNT(*) FROM ticket_tags WHERE tag_id=?`, tag.ID) != 1 {
		t.Fatal("the archived tag left its ticket")
	}
	other := e.openTicketIn(4)
	if status, body = putTicket(t, e.lead(), other, map[string]any{"tags": []int64{tag.ID}, "assigneeId": nil}); status != 422 {
		t.Fatalf("adding an archived tag: %d %s", status, body)
	}
	// Restoring offers it again.
	status, body = editor.write("PUT", fmt.Sprintf("/api/tags/%d", tag.ID), map[string]any{"name": "renamed", "color": "warning", "archived": false, "version": tag.Version})
	if status != 200 {
		t.Fatalf("restore: %d %s", status, body)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action IN ('tag.update','tag.archive','tag.restore')`) != 3 {
		t.Fatal("expected a rename, an archive and a restore in the audit log")
	}
}
