package main

import (
	"testing"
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
		{agent, "PUT", "/api/preferences", map[string]any{"locale": "nb", "mode": "dark", "density": "compact"}, "user.preferences"},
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
