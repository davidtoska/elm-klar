package main

import (
	stdcsv "encoding/csv"
	"strings"
	"testing"
)

func TestAuditFilters(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	lead.write("POST", "/api/tags", map[string]any{"name": "auditfilter", "color": "info"})
	var all, byAction, byUser, byEntity, none, byQuery Page[AuditEntry]
	lead.get("/api/audit?pageSize=100", &all)
	lead.get("/api/audit?action=tag.create&pageSize=100", &byAction)
	lead.get("/api/audit?entity=tag&pageSize=100", &byEntity)
	lead.get("/api/audit?q=auditfilter&pageSize=100", &byQuery)
	lead.get("/api/audit?action=nothing.here", &none)
	if all.Total == 0 || byAction.Total == 0 || byEntity.Total == 0 || byQuery.Total != 1 || none.Total != 0 || byAction.Total > all.Total {
		t.Fatalf("totals: all %d action %d entity %d q %d none %d", all.Total, byAction.Total, byEntity.Total, byQuery.Total, none.Total)
	}
	lead.get("/api/audit?user=2&pageSize=100", &byUser)
	for _, row := range byUser.Items {
		if row.UserID == nil || *row.UserID != 2 {
			t.Fatalf("user filter let %+v through", row)
		}
	}
	if lead.get("/api/audit?user=x", nil) != 422 || lead.get("/api/audit?from=2026-02-31", nil) != 422 {
		t.Fatal("bad filters are 422")
	}
	if e.agent().get("/api/audit", nil) != 403 {
		t.Fatal("an agent may not read the audit log")
	}
}

func TestAuditExportCsv(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	lead.write("POST", "/api/tags", map[string]any{"name": "=cmd", "color": "info"})
	status, body := lead.do("GET", "/api/audit/export.csv?entity=tag", nil, "")
	if status != 200 {
		t.Fatalf("export: %d %s", status, body)
	}
	rows, err := stdcsv.NewReader(strings.NewReader(string(body))).ReadAll()
	if err != nil {
		t.Fatal(err)
	}
	var list Page[AuditEntry]
	lead.get("/api/audit?entity=tag&pageSize=100", &list)
	if len(rows)-1 != list.Total || rows[0][0] != "id" || list.Total == 0 {
		t.Fatalf("csv rows %d, list total %d", len(rows)-1, list.Total)
	}
	for _, r := range rows[1:] {
		if strings.HasPrefix(r[6], "=") {
			t.Fatalf("a formula cell is not guarded: %v", r)
		}
	}
	if status, _ := e.agent().do("GET", "/api/audit/export.csv", nil, ""); status != 403 {
		t.Fatalf("agent export: %d", status)
	}
	res, _ := lead.raw("GET", "/api/audit/export.csv", nil, nil)
	if ct := res.Header.Get("Content-Type"); !strings.HasPrefix(ct, "text/csv") || !strings.Contains(res.Header.Get("Content-Disposition"), "audit.csv") {
		t.Fatalf("headers %q %q", ct, res.Header.Get("Content-Disposition"))
	}
}

func TestPrintHidesNotes(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	var id int64
	if err := e.store.db.QueryRow(`SELECT ticket_id FROM messages WHERE internal=1 LIMIT 1`).Scan(&id); err != nil {
		t.Fatal(err)
	}
	var note string
	if err := e.store.db.QueryRow(`SELECT body FROM messages WHERE ticket_id=? AND internal=1 LIMIT 1`, id).Scan(&note); err != nil {
		t.Fatal(err)
	}
	var doc PrintTicket
	if e.agent().get("/api/print/ticket/"+itoa(id), &doc) != 200 || doc.ID != id || len(doc.Messages) == 0 {
		t.Fatalf("print: %+v", doc)
	}
	for _, m := range doc.Messages {
		if m.Body == note {
			t.Fatal("an internal note is in the print")
		}
	}
	want := count(t, e, `SELECT COUNT(*) FROM messages WHERE ticket_id=? AND internal=0`, id)
	if len(doc.Messages) != want {
		t.Fatalf("%d messages printed, %d public", len(doc.Messages), want)
	}
	if e.agent().get("/api/print/ticket/999999", nil) != 404 {
		t.Fatal("a missing ticket is 404")
	}
}
