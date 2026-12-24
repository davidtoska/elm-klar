package main

import (
	"fmt"
	"strings"
	"testing"
)

func TestAuditListFiltersAndIndex(t *testing.T) {
	ts := newTestServer(t)
	in := ts.as(ingrid)
	total := ts.count("klar_audit")
	r := in.get("/api/audit?pageSize=200")
	if r.code != 200 || int(r.obj(t)["total"].(float64)) != total {
		t.Fatalf("list: %d total %v, rows %d", r.code, r.obj(t)["total"], total)
	}
	items := r.items(t)
	if len(items) == 0 || items[0]["at"] == nil {
		t.Fatalf("no rows or no time: %s", r.body)
	}
	for i := 1; i < len(items); i++ {
		if items[i]["at"].(float64) > items[i-1]["at"].(float64) {
			t.Fatalf("not newest first at %d", i)
		}
	}
	// Each filter narrows to rows that all match it.
	check := func(query string, ok func(map[string]any) bool) int {
		t.Helper()
		r := in.get("/api/audit?pageSize=200&" + query)
		if r.code != 200 {
			t.Fatalf("%s: %d %s", query, r.code, r.body)
		}
		for _, it := range r.items(t) {
			if !ok(it) {
				t.Errorf("%s: row %v does not match", query, it)
				break
			}
		}
		return int(r.obj(t)["total"].(float64))
	}
	if n := check("entity=invitation", func(it map[string]any) bool { return it["entity"] == "invitation" }); n == 0 || n >= total {
		t.Errorf("entity filter gave %d of %d", n, total)
	}
	check("actorKind=system", func(it map[string]any) bool { return it["actorKind"] == "system" })
	check("action=tenant.create,invitation.create", func(it map[string]any) bool {
		return it["action"] == "tenant.create" || it["action"] == "invitation.create"
	})
	nordlys := ts.tenantID("nordlys")
	check(fmt.Sprintf("tenant=%d", nordlys), func(it map[string]any) bool { return int64(it["tenantId"].(float64)) == nordlys })
	check("q=invitation", func(it map[string]any) bool {
		return strings.Contains(strings.ToLower(fmt.Sprint(it["summary"], it["userName"], it["action"])), "invitation")
	})
	// "%" is a character, not a wildcard.
	if n := check("q=%25", func(it map[string]any) bool {
		return strings.Contains(fmt.Sprint(it["summary"], it["userName"], it["action"]), "%")
	}); n >= total {
		t.Errorf("q=%% matched everything")
	}
	// The search and the filters on the facts beside the row find what the view audit_full holds.
	for query, where := range map[string]string{
		"q=Ola+Hansen":      `instr(lower(summary||'|'||user_name||'|'||on_behalf_of_name),'ola hansen')>0`,
		"q=84.202":          `instr(summary,'84.202')>0 OR instr(ip,'84.202')>0`,
		"actorKind=staff":   `actor_kind='staff'`,
		"actorKind=user":    `actor_kind='user'`,
		"actorKind=system":  `actor_kind='system'`,
		"impersonated=true": `on_behalf_of_id IS NOT NULL`,
		"sort=user&dir=asc": `1=1`,
	} {
		if got, want := check(query, func(map[string]any) bool { return true }), ts.one(`SELECT COUNT(*) FROM audit_full WHERE `+where); got != int(want) {
			t.Errorf("%s: %d rows, the view has %d", query, got, want)
		}
	}
	if r := in.get("/api/audit?actorKind=robot"); r.code != 422 {
		t.Errorf("unknown actor kind: %d", r.code)
	}
	if r := in.get("/api/audit?sort=nope"); r.code != 422 {
		t.Errorf("unknown sort: %d", r.code)
	}
	if r := in.get("/api/audit?from=yesterday"); r.code != 422 {
		t.Errorf("bad date: %d", r.code)
	}
	// "On behalf of": the rows of a support session.
	ad := ts.as(astrid)
	if r := ts.startAs(ad, kari, map[string]any{"mode": "write", "reason": "ticket 4790: invite the new colleague"}); r.code != 201 {
		t.Fatalf("start: %d %s", r.code, r.body)
	}
	if r := ad.send("POST", fmt.Sprintf("/api/tenants/%d/invitations", nordlys), map[string]any{"invitations": []any{map[string]any{"email": "audit.test@nordlys.example", "roleId": 5}}}); r.code != 201 && r.code != 200 {
		t.Fatalf("invite as Kari: %d %s", r.code, r.body)
	}
	kariID := ts.userID(kari)
	n := check("impersonated=true", func(it map[string]any) bool { return it["onBehalfOfName"] != "" && it["onBehalfOfId"].(float64) > 0 })
	if n < 2 {
		t.Errorf("only %d rows on behalf of someone", n)
	}
	var found bool
	for _, it := range in.get("/api/audit?impersonated=true&pageSize=200").items(t) {
		if it["action"] == "invitation.create" && int64(it["onBehalfOfId"].(float64)) == kariID && it["userName"] == "Astrid Lund" {
			found = true
			id := int64(it["id"].(float64))
			d := in.get(fmt.Sprintf("/api/audit/%d", id))
			if d.code != 200 || d.obj(t)["ip"] == nil || d.obj(t)["userAgent"] == nil {
				t.Errorf("detail: %d %s", d.code, d.body)
			}
		}
	}
	if !found {
		t.Errorf("the session's invitation row is not in the impersonated list")
	}
	if r := in.get("/api/audit/999999999"); r.code != 404 {
		t.Errorf("unknown id: %d", r.code)
	}
	// A member and a role without audit.read are refused.
	if r := ts.as(kari).get("/api/audit"); r.code != 403 {
		t.Errorf("member read the platform log: %d", r.code)
	}
	if r := ts.as("jonas@fjordbase.example").get("/api/audit/export.csv"); r.code != 403 {
		t.Errorf("export without audit.export: %d", r.code)
	}
	// The default query reads an index, never the whole table.
	rows, err := ts.store.db.Query(`EXPLAIN QUERY PLAN SELECT ` + auditColumns + ` FROM ` + auditFrom + ` ORDER BY a.at DESC, a.id DESC LIMIT 25 OFFSET 0`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	for rows.Next() {
		var id, parent, unused int
		var detail string
		if err := rows.Scan(&id, &parent, &unused, &detail); err != nil {
			t.Fatal(err)
		}
		if strings.Contains(detail, "SCAN") && !strings.Contains(detail, "USING INDEX") && !strings.Contains(detail, "USING COVERING INDEX") {
			t.Errorf("table scan in the default plan: %s", detail)
		}
	}
}

func TestTenantAuditExportScoped(t *testing.T) {
	ts := newTestServer(t)
	nordlys := ts.tenantID("nordlys")
	other := ts.one(`SELECT id FROM tenants WHERE slug<>'nordlys' ORDER BY id LIMIT 1`)
	k := ts.as(kari)
	path := fmt.Sprintf("/api/tenants/%d/audit", nordlys)
	r := k.get(path + "?pageSize=200")
	if r.code != 200 {
		t.Fatalf("tenant audit: %d %s", r.code, r.body)
	}
	for _, it := range r.items(t) {
		if int64(it["tenantId"].(float64)) != nordlys {
			t.Fatalf("a row of another organisation: %v", it)
		}
	}
	// A member of another organisation sees nothing here; a member without org.audit is refused.
	if r := k.get(fmt.Sprintf("/api/tenants/%d/audit", other)); r.code != 404 {
		t.Errorf("other organisation: %d", r.code)
	}
	if r := ts.as(ola).get(path); r.code != 403 {
		t.Errorf("a member without org.audit: %d", r.code)
	}
	before := ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='export.csv'`)
	e := k.get(path + "/export.csv")
	if e.code != 200 || !strings.HasPrefix(e.hdr.Get("Content-Type"), "text/csv") || !strings.Contains(e.hdr.Get("Content-Disposition"), "attachment") {
		t.Fatalf("export: %d %v", e.code, e.hdr)
	}
	body := string(e.body)
	if !strings.HasPrefix(body, "\xEF\xBB\xBF") {
		t.Errorf("no byte order mark")
	}
	lines := strings.Split(strings.TrimSpace(body), "\n")
	if len(lines) < 2 {
		t.Fatalf("export has %d lines", len(lines))
	}
	// Every data row belongs to Nordlys: the organisation column is the fifth to last... find it by header.
	head := strings.Split(strings.TrimPrefix(lines[0], "\xEF\xBB\xBF"), ",")
	col := -1
	for i, h := range head {
		if h == "organisation" {
			col = i
		}
	}
	if col < 0 {
		t.Fatalf("no organisation column in %q", lines[0])
	}
	var tenantName string
	if err := ts.store.db.QueryRow(`SELECT name FROM tenants WHERE id=?`, nordlys).Scan(&tenantName); err != nil {
		t.Fatal(err)
	}
	for _, l := range lines[1:] {
		if !strings.Contains(l, tenantName) {
			t.Fatalf("a row of another organisation: %s", l)
		}
	}
	if got := ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='export.csv'`); got != before+1 {
		t.Errorf("export wrote %d audit rows", got-before)
	}
	if n := ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='export.csv' AND tenant_id=? AND entity='tenant'`, nordlys); n != 1 {
		t.Errorf("the export row is not the organisation's own: %d", n)
	}
	// Platform export needs audit.export (admin has it) and writes a row too.
	if r := ts.as(astrid).get("/api/audit/export.csv?actorKind=system"); r.code != 200 || len(r.body) < 10 {
		t.Errorf("platform export: %d", r.code)
	}
}

func TestChangesSince(t *testing.T) {
	ts := newTestServer(t)
	in := ts.as(ingrid)
	r := in.get("/api/changes")
	if r.code != 200 {
		t.Fatalf("changes: %d %s", r.code, r.body)
	}
	latest := int64(r.obj(t)["latest"].(float64))
	if latest != ts.one(`SELECT MAX(id) FROM klar_audit`) {
		t.Errorf("latest %d", latest)
	}
	if e := r.obj(t)["entities"].([]any); len(e) != 0 {
		t.Errorf("entities without since: %v", e)
	}
	nordlys := ts.tenantID("nordlys")
	k := ts.as(kari)
	if r := k.send("POST", fmt.Sprintf("/api/tenants/%d/invitations", nordlys), map[string]any{"invitations": []any{map[string]any{"email": "changes.test@nordlys.example", "roleId": 5}}}); r.code != 201 && r.code != 200 {
		t.Fatalf("invite: %d %s", r.code, r.body)
	}
	// Another organisation's change.
	if r := ts.as("jonas@fjordbase.example").get("/api/changes"); r.code != 200 {
		t.Fatal("jonas")
	}
	other := ts.one(`SELECT id FROM tenants WHERE slug<>'nordlys' ORDER BY id LIMIT 1`)
	_, err := ts.store.db.Exec(`INSERT INTO klar_audit(at,user_name,action,entity,summary,detail,tenant_id) VALUES('2026-12-13T11:00:00Z','X','flag.update','flag','x','{}',?)`, other)
	if err != nil {
		t.Fatal(err)
	}
	got := func(c *client) []any {
		r := c.get(fmt.Sprintf("/api/changes?since=%d", latest))
		if r.code != 200 {
			t.Fatalf("changes: %d %s", r.code, r.body)
		}
		return r.obj(t)["entities"].([]any)
	}
	staff := fmt.Sprint(got(in))
	if !strings.Contains(staff, "invitation") || !strings.Contains(staff, "flag") {
		t.Errorf("staff sees %s", staff)
	}
	member := fmt.Sprint(got(k))
	if !strings.Contains(member, "invitation") || strings.Contains(member, "flag") {
		t.Errorf("member sees %s", member)
	}
	if r := in.get("/api/changes?since=abc"); r.code != 422 {
		t.Errorf("bad since: %d", r.code)
	}
	if r := ts.anon().get("/api/changes"); r.code != 401 {
		t.Errorf("signed out: %d", r.code)
	}
}
