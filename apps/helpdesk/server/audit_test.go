package main

import (
	"fmt"
	"strings"
	"testing"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

func TestEveryWriteIsAudited(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent, lead := e.agent(), e.lead()
	steps := []struct {
		c      *client
		method string
		path   string
		body   any
		action string
	}{
		{agent, "POST", "/api/tickets", map[string]any{"subject": "Audit me", "body": "x", "priority": "low", "channel": "chat", "customerId": 2, "queueId": 3}, "ticket.create"},
		{agent, "PUT", "/api/preferences", map[string]any{"locale": "nb", "mode": "dark", "density": "compact"}, "preferences.update"},
		{agent, "POST", "/api/views", map[string]any{"name": "Mine", "params": "status=open"}, "view.create"},
		{lead, "POST", "/api/tags", map[string]any{"name": "newtag", "color": "info"}, "tag.create"},
		{lead, "POST", "/api/topics", map[string]any{"parentId": 1, "name": "Audited", "nameNb": "Revidert"}, "topic.create"},
		{lead, "POST", "/api/macros", map[string]any{"name": "Audit macro", "body": "x"}, "macro.create"},
		{lead, "PUT", "/api/sla/plans/3", slaPlansOf(t, lead)[2].input(), "sla.plan"},
		{lead, "PUT", "/api/sla/plans/order", map[string]any{"ids": []int{2, 1, 3}}, "sla.order"},
		{lead, "PUT", "/api/calendars/1", map[string]any{"version": 1, "hours": []hoursJSON{{1, 0, 1440}}, "holidays": []Holiday{}}, "sla.calendar"},
		{lead, "POST", "/api/sla/recalculate", map[string]any{}, "sla.recalculate"},
	}
	for _, s := range steps {
		before := count(t, e, `SELECT COUNT(*) FROM klar_audit`)
		if status, body := s.c.write(s.method, s.path, s.body); status >= 300 {
			t.Fatalf("%s %s: %d %s", s.method, s.path, status, body)
		}
		if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action=?`, s.action) == 0 || count(t, e, `SELECT COUNT(*) FROM klar_audit`) != before+1 {
			t.Fatalf("%s %s wrote no single audit row %s", s.method, s.path, s.action)
		}
	}
	var log Page[AuditEntry]
	lead.get("/api/audit?action=macro.create", &log)
	if log.Total != 1 || log.Items[0].User != "Leon Berg" {
		t.Fatalf("audit list: %+v", log)
	}
}

// newest is the newest audit row, with its changes as "field: from -> to".
func newest(t *testing.T, c *client) (AuditEntry, string) {
	t.Helper()
	var log Page[AuditEntry]
	if status := c.get("/api/audit?pageSize=1", &log); status != 200 || len(log.Items) != 1 {
		t.Fatalf("the audit log: %d %+v", status, log)
	}
	var d struct{ Changes []klar.Change }
	decodeInto(t, []byte(log.Items[0].Detail), &d)
	parts := []string{}
	for _, ch := range d.Changes {
		parts = append(parts, fmt.Sprintf("%s: %v -> %v", ch.Field, ch.From, ch.To))
	}
	return log.Items[0], strings.Join(parts, "; ")
}

// The row of a changed person, queue, tag, reason, macro or view says what was changed, and
// from what (helpdesk-g1-2).
func TestAuditSaysWhatChanged(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin, lead := e.admin(), e.lead()
	expect := func(what string, status int, body []byte, action, changes string) {
		t.Helper()
		if status >= 300 {
			t.Fatalf("%s: %d %s", what, status, body)
		}
		if row, got := newest(t, admin); row.Action != action || got != changes {
			t.Errorf("%s: %s with %q, want %s with %q", what, row.Action, got, action, changes)
		}
	}
	id := e.userID("agent@helpdesk.test")
	user := func(change map[string]any) (int, []byte) {
		t.Helper()
		var u UserRow
		admin.get(fmt.Sprintf("/api/users/%d", id), &u)
		in := map[string]any{"name": u.Name, "role": u.Role, "active": u.Active, "version": u.Version}
		for k, v := range change {
			in[k] = v
		}
		return admin.write("PUT", fmt.Sprintf("/api/users/%d", id), in)
	}
	status, body := user(map[string]any{"active": false})
	expect("deactivate", status, body, "user.deactivate", "active: yes -> no")
	status, body = user(map[string]any{"active": true})
	expect("reactivate", status, body, "user.reactivate", "active: no -> yes")
	status, body = user(map[string]any{"role": "editor"})
	expect("a new role", status, body, "user.update", "role: agent -> editor")
	status, body = user(map[string]any{"queues": []int{1}})
	if status >= 300 {
		t.Fatalf("queues: %d %s", status, body)
	}
	status, body = user(map[string]any{"queues": []int{6, 1}, "capacity": 7})
	if row, got := newest(t, admin); status != 200 || row.Summary != "Ada Lindqvist" || !strings.Contains(got, "queues: Billing -> Billing, Security and privacy") || !strings.Contains(got, "capacity: ") {
		t.Errorf("queues and capacity: %d %+v %q", status, row, got)
	}
	// Nobody outside the restricted queue learns its name from the log or the file.
	if _, got := newest(t, lead); !strings.Contains(got, "queues: Billing -> Billing, a restricted queue") {
		t.Errorf("the lead reads %q", got)
	}
	_, file := admin.do("GET", "/api/audit/export.csv?entity=user", nil, "")
	if !strings.Contains(string(file), "role: agent -> editor") || !strings.Contains(string(file), "user.deactivate") {
		t.Errorf("the file does not say what changed: %.400s", file)
	}

	var queues struct{ Items []QueueInfo }
	admin.get("/api/queues", &queues)
	secret := queues.Items[5]
	status, body = admin.write("PUT", "/api/queues/6/members", map[string]any{"userIds": []int64{id}, "version": secret.Version})
	expect("take members out", status, body, "queue.members", "membersRemoved: Alma Strand, Jonas Moen, Kari Wold -> ")
	status, body = admin.write("PUT", "/api/queues/6/members", map[string]any{"userIds": []int64{id, e.userID("agent2@helpdesk.test")}, "version": secret.Version + 1})
	expect("add a member", status, body, "queue.members", "membersAdded:  -> Jonas Moen")
	billing := queues.Items[0]
	status, body = admin.write("PUT", "/api/queues/1", map[string]any{"name": billing.Name, "description": billing.Description, "restricted": true, "version": billing.Version})
	expect("restrict a queue", status, body, "queue.update", "restricted: no -> yes")
	if _, raw := lead.do("GET", "/api/audit?entity=queue", nil, ""); strings.Contains(string(raw), "Security and privacy") {
		t.Errorf("the lead reads the name of a queue he may not know of: %s", raw)
	}

	var tags struct{ Items []TagInfo }
	admin.get("/api/tags", &tags)
	tag := tags.Items[0]
	status, body = admin.write("PUT", fmt.Sprintf("/api/tags/%d", tag.ID), map[string]any{"name": "renamed", "color": tag.Color, "version": tag.Version})
	expect("rename a tag", status, body, "tag.update", "name: "+tag.Name+" -> renamed")
	var macros struct{ Items []Macro }
	admin.get("/api/macros", &macros)
	macro := macros.Items[0]
	status, body = admin.write("PUT", fmt.Sprintf("/api/macros/%d", macro.ID), map[string]any{"name": macro.Name, "bodies": macro.Bodies, "actions": macro.Actions, "queueId": macro.QueueID, "internal": macro.Internal, "active": false, "version": macro.Version})
	expect("switch a macro off", status, body, "macro.update", "active: yes -> no")
}

// A bulk change is one row about many tickets, and the log has it.
func TestAuditHasBulkChanges(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	id := e.openTicketIn(1)
	if status, body := lead.write("POST", "/api/tickets/bulk", map[string]any{"ids": []int64{id}, "action": "priority", "priority": "urgent"}); status != 200 {
		t.Fatalf("bulk: %d %s", status, body)
	}
	var log Page[AuditEntry]
	lead.get("/api/audit?action=ticket.bulk", &log)
	if log.Total != 1 || log.Items[0].Summary != "Bulk priority: 1 tickets" {
		t.Fatalf("the log of bulk changes: %+v", log)
	}
}
