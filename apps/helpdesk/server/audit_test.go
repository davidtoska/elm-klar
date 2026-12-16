package main

import (
	"testing"
)

func TestEveryWriteIsAudited(t *testing.T) {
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
		{lead, "POST", "/api/macros", map[string]any{"name": "Audit macro", "body": "x"}, "macro.create"},
		{lead, "PUT", "/api/sla", map[string]any{"items": []Policy{{"low", 60, 600}, {"normal", 30, 300}, {"high", 20, 200}, {"urgent", 10, 100}}}, "sla.update"},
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
	if status, body := lead.write("PUT", "/api/sla", map[string]any{"items": []Policy{{"low", 600, 60}, {"normal", 30, 300}, {"high", 20, 200}, {"urgent", 10, 100}}}); status != 422 || fieldsOf(t, body)["low.resolutionMinutes"] == "" {
		t.Fatalf("sla validation: %d %s", status, body)
	}
}
