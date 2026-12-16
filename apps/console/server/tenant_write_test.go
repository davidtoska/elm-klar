package main

import (
	"bytes"
	"encoding/csv"
	"fmt"
	"strings"
	"testing"
)

// editBody is the tenant as GET answers it, turned into a PUT body.
func editBody(t *testing.T, got map[string]any) map[string]any {
	t.Helper()
	tags := []string{}
	for _, x := range got["tags"].([]any) {
		tags = append(tags, x.(string))
	}
	return map[string]any{"version": got["version"], "name": got["name"], "billingEmail": got["billingEmail"],
		"country": got["country"], "orgNumber": got["orgNumber"], "vatId": got["vatId"], "addressLine": got["addressLine"],
		"postalCode": got["postalCode"], "city": got["city"], "timezone": got["timezone"], "tags": tags, "theme": got["theme"]}
}

func TestTenantConflictReturnsCurrent(t *testing.T) {
	ts := newTestServer(t)
	id := ts.tenantID("nordlys")
	path := fmt.Sprintf("/api/tenants/%d", id)
	astrid, kari := ts.as("astrid@fjordbase.example"), ts.as("kari@nordlys.example")
	base := astrid.get(path).obj(t)
	audits := ts.one(`SELECT COUNT(*) FROM audit_log WHERE action='tenant.update' AND entity_id=?`, id)
	first := editBody(t, base)
	first["billingEmail"] = "billing@nordlys.example"
	if r := kari.send("PUT", path, first); r.code != 200 {
		t.Fatalf("first save: %d %s", r.code, r.body)
	}
	second := editBody(t, base)
	second["name"] = "Nordlys Renamed AS"
	r := astrid.send("PUT", path, second)
	if r.code != 409 {
		t.Fatalf("second save from the same version: %d %s", r.code, r.body)
	}
	p := r.obj(t)
	cur, _ := p["current"].(map[string]any)
	if p["code"] != "conflict" || cur == nil || cur["billingEmail"] != "billing@nordlys.example" || cur["version"].(float64) != base["version"].(float64)+1 {
		t.Fatalf("409 without the current record: %s", r.body)
	}
	second["version"] = cur["version"]
	if r := astrid.send("PUT", path, second); r.code != 200 || r.obj(t)["name"] != "Nordlys Renamed AS" {
		t.Fatalf("save on the current version: %d %s", r.code, r.body)
	}
	if n := ts.one(`SELECT COUNT(*) FROM audit_log WHERE action='tenant.update' AND entity_id=?`, id); n != audits+2 {
		t.Errorf("audit rows %d, want 2", n)
	}
	trail := astrid.get(path).obj(t)["trail"].([]any)
	if len(trail) < 2 || trail[0].(map[string]any)["action"] != "tenant.update" {
		t.Errorf("trail: %v", trail)
	}
	bad := editBody(t, cur)
	bad["version"] = cur["version"].(float64) + 1
	bad["tags"] = []string{"Has Space"}
	bad["billingEmail"] = "nope"
	bad["orgNumber"] = "123456789"
	r = astrid.send("PUT", path, bad)
	f := r.obj(t)["fields"].(map[string]any)
	if r.code != 422 || f["tags"] == nil || f["billingEmail"] == nil || f["orgNumber"] == nil {
		t.Errorf("validation: %d %s", r.code, r.body)
	}
	// Sindre (viewer) may not edit.
	if r := ts.as("sindre@fjordbase.example").send("PUT", path, second); r.code != 403 {
		t.Errorf("viewer edit: %d", r.code)
	}
}

func TestTenantTransitions(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	reason := "Repeated abuse of the API"
	for _, from := range tenantStatuses {
		for event, step := range transitions {
			var id int64
			var slug string
			if err := ts.store.db.QueryRow(`SELECT id,slug FROM tenants WHERE status=? ORDER BY id LIMIT 1`, from).Scan(&id, &slug); err != nil {
				t.Fatalf("no %s tenant: %v", from, err)
			}
			body := map[string]any{"event": event, "reason": reason, "confirm": slug}
			r := astrid.send("POST", fmt.Sprintf("/api/tenants/%d/transition", id), body)
			if !oneOf(from, step.from) {
				if r.code != 409 || r.obj(t)["code"] != "invalidTransition" {
					t.Errorf("%s from %s: %d %s, want 409", event, from, r.code, r.body)
				}
				continue
			}
			if r.code != 200 {
				t.Errorf("%s from %s: %d %s", event, from, r.code, r.body)
				continue
			}
			var now string
			_ = ts.store.db.QueryRow(`SELECT status FROM tenants WHERE id=?`, id).Scan(&now)
			if now != step.to {
				t.Errorf("%s from %s gave %s", event, from, now)
			}
			// put it back so the next pair finds a tenant in `from`
			if _, err := ts.store.db.Exec(`UPDATE tenants SET status=? WHERE id=?`, from, id); err != nil {
				t.Fatal(err)
			}
		}
	}
	id := ts.tenantID("nordlys")
	var slug string
	_ = ts.store.db.QueryRow(`SELECT slug FROM tenants WHERE id=?`, id).Scan(&slug)
	path := fmt.Sprintf("/api/tenants/%d/transition", id)
	r := astrid.send("POST", path, map[string]any{"event": "suspend", "reason": "short"})
	if r.code != 422 || r.obj(t)["fields"].(map[string]any)["reason"] == nil {
		t.Errorf("short reason: %d %s", r.code, r.body)
	}
	r = astrid.send("POST", path, map[string]any{"event": "cancel", "reason": reason, "confirm": "wrong"})
	if r.code != 422 || r.obj(t)["fields"].(map[string]any)["confirm"] == nil {
		t.Errorf("wrong confirm: %d %s", r.code, r.body)
	}
	if r := ts.as("sindre@fjordbase.example").send("POST", path, map[string]any{"event": "suspend", "reason": reason}); r.code != 403 {
		t.Errorf("viewer transition: %d", r.code)
	}
	if r := astrid.send("POST", path, map[string]any{"event": "suspend", "reason": reason}); r.code != 200 {
		t.Fatalf("suspend: %d %s", r.code, r.body)
	}
	got := astrid.get(fmt.Sprintf("/api/tenants/%d", id)).obj(t)
	if got["status"] != "suspended" || got["suspendedReason"] != reason || got["suspendedByName"] != "Astrid Lund" || got["suspendedCause"] != "manual" {
		t.Errorf("suspended facts: %v", got)
	}
	// a suspended tenant refuses the owner's edit
	if r := ts.as("kari@nordlys.example").send("PUT", fmt.Sprintf("/api/tenants/%d", id), editBody(t, got)); r.code != 409 || r.obj(t)["code"] != "tenantSuspended" {
		t.Errorf("edit while suspended: %d %s", r.code, r.body)
	}
}

func TestBulkMatchingWithExcept(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	list := astrid.get("/api/tenants?status=trial&pageSize=200").obj(t)
	total := int(list["total"].(float64))
	if total < 2 {
		t.Fatalf("need two trials, have %d", total)
	}
	except := int64(list["items"].([]any)[0].(map[string]any)["id"].(float64))
	body := map[string]any{"action": "addTag", "tag": "bulk-test", "matching": map[string]string{"status": "trial", "page": "3"}, "except": []int64{except}}
	r := astrid.send("POST", "/api/tenants/bulk", body)
	if r.code != 200 || int(r.obj(t)["changed"].(float64)) != total-1 {
		t.Fatalf("bulk: %d %s (total %d)", r.code, r.body, total)
	}
	tagged := astrid.get("/api/tenants?tag=bulk-test").obj(t)
	if int(tagged["total"].(float64)) != total-1 {
		t.Errorf("tagged %v, want %d", tagged["total"], total-1)
	}
	if n := ts.one(`SELECT COUNT(*) FROM tenants WHERE id=? AND tags LIKE '%,bulk-test,%'`, except); n != 0 {
		t.Error("the excepted row got the tag")
	}
	r = astrid.send("POST", "/api/tenants/bulk", map[string]any{"action": "removeTag", "tag": "bulk-test", "ids": []int64{except + 0}})
	if r.code != 200 {
		t.Errorf("remove by ids: %d %s", r.code, r.body)
	}
	many := make([]int64, 501)
	if r := astrid.send("POST", "/api/tenants/bulk", map[string]any{"action": "addTag", "tag": "x", "matching": map[string]string{}, "except": many}); r.code != 422 {
		t.Errorf("501 exceptions: %d", r.code)
	}
	if r := astrid.send("POST", "/api/tenants/bulk", map[string]any{"action": "addTag", "tag": "x", "matching": map[string]string{"status": "nope"}}); r.code != 422 {
		t.Errorf("bad filter: %d", r.code)
	}
	if r := ts.as("sindre@fjordbase.example").send("POST", "/api/tenants/bulk", body); r.code != 403 {
		t.Errorf("viewer bulk: %d", r.code)
	}
	tags := astrid.get("/api/tenants/tags").obj(t)["items"].([]any)
	if len(tags) == 0 {
		t.Error("no tags")
	}
}

func TestCsvExportGuardAndCount(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	total := int(astrid.get("/api/tenants?country=NO&status=active").obj(t)["total"].(float64))
	r := astrid.get("/api/tenants/export.csv?country=NO&status=active&sort=mrr&dir=desc")
	if r.code != 200 || !strings.HasPrefix(r.hdr.Get("Content-Type"), "text/csv") || !strings.Contains(r.hdr.Get("Content-Disposition"), "console-tenants-") {
		t.Fatalf("export: %d %v", r.code, r.hdr)
	}
	if !bytes.HasPrefix(r.body, []byte{0xEF, 0xBB, 0xBF}) {
		t.Error("no byte order mark")
	}
	rows, err := csv.NewReader(bytes.NewReader(r.body[3:])).ReadAll()
	if err != nil {
		t.Fatal(err)
	}
	if len(rows)-1 != total {
		t.Errorf("csv rows %d, list total %d", len(rows)-1, total)
	}
	all := string(astrid.get("/api/tenants/export.csv?q=SUM").body)
	if !strings.Contains(all, "'=SUM Consulting") {
		t.Errorf("formula not guarded: %s", all)
	}
	if r := astrid.get("/api/tenants/export.csv?sort=nope"); r.code != 422 {
		t.Errorf("bad sort: %d", r.code)
	}
	if n := ts.one(`SELECT COUNT(*) FROM audit_log WHERE action='export.csv'`); n != 2 {
		t.Errorf("export audit rows %d", n)
	}
	if r := ts.as("kari@nordlys.example").get("/api/tenants/export.csv"); r.code != 403 {
		t.Errorf("member export: %d", r.code)
	}
}

func TestSavedViewsSharedAndOwn(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	got := astrid.get("/api/saved-views/tenants").obj(t)
	if len(got["own"].([]any)) != 0 || len(got["shared"].([]any)) != 3 {
		t.Fatalf("first answer: %v", got)
	}
	own := []any{map[string]any{"name": "Mine", "rule": map[string]any{}}}
	if r := astrid.send("PUT", "/api/saved-views/tenants", map[string]any{"own": own}); r.code != 200 {
		t.Fatalf("put: %d %s", r.code, r.body)
	}
	again := ts.as("astrid@fjordbase.example").get("/api/saved-views/tenants").obj(t)
	if len(again["own"].([]any)) != 1 || len(again["shared"].([]any)) != 3 {
		t.Errorf("after a new sign-in: %v", again)
	}
	if other := ts.as("ingrid@fjordbase.example").get("/api/saved-views/tenants").obj(t); len(other["own"].([]any)) != 0 {
		t.Error("another person sees Astrid's views")
	}
	if r := astrid.get("/api/saved-views/nope"); r.code != 404 {
		t.Errorf("unknown list: %d", r.code)
	}
	big := []any{strings.Repeat("x", 70<<10)}
	if r := astrid.send("PUT", "/api/saved-views/tenants", map[string]any{"own": big}); r.code != 422 {
		t.Errorf("too big: %d", r.code)
	}
}

// TestServerMessagesNorwegian: one failing request per area file answers in Norwegian.
func TestServerMessagesNorwegian(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	astrid.lang = "nb"
	id := ts.tenantID("nordlys")
	cases := []struct {
		name, method, path string
		body               any
		want               string
	}{
		{"tenant edit", "PUT", fmt.Sprintf("/api/tenants/%d", id), map[string]any{"version": 1, "name": "x"}, "Skriv inn et navn"},
		{"transition", "POST", fmt.Sprintf("/api/tenants/%d/transition", id), map[string]any{"event": "restore"}, "Organisasjonen kan ikke"},
		{"bulk", "POST", "/api/tenants/bulk", map[string]any{"action": "addTag", "tag": "ok"}, "Velg minst én rad"},
		{"export", "GET", "/api/tenants/export.csv?sort=nope", nil, "Ukjent sorteringsnøkkel"},
		{"invitations", "POST", fmt.Sprintf("/api/tenants/%d/invitations", id), map[string]any{"invitations": []any{}}, "Inviter 1 til 50"},
		{"impersonation", "POST", "/api/impersonations", map[string]any{"reason": "x"}, "Oppgi en grunn på minst 10 tegn"},
		{"saved views", "PUT", "/api/saved-views/tenants", map[string]any{"own": []any{strings.Repeat("x", 70<<10)}}, "For mange lagrede"},
		{"notifications", "POST", "/api/notifications/read", map[string]any{}, "Oppgi ids eller all"},
	}
	for _, c := range cases {
		r := astrid.send(c.method, c.path, c.body)
		if !strings.Contains(string(r.body), c.want) {
			t.Errorf("%s: %d %s", c.name, r.code, r.body)
		}
	}
}
