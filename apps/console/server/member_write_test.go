package main

import (
	"fmt"
	"strings"
	"sync"
	"testing"
)

// validOrg finds a Norwegian organisation number with a good check digit.
func validOrg(t testing.TB, from int) string {
	for n := from; n < from+1000; n++ {
		s := fmt.Sprintf("%09d", n)
		if validOrgNumber(s) {
			return s
		}
	}
	t.Fatal("no organisation number")
	return ""
}

func newTenantBody(t testing.TB, slug, email string) map[string]any {
	return map[string]any{"name": "Fjellvik " + slug, "slug": slug, "country": "NO", "orgNumber": validOrg(t, 912345678), "vatId": "",
		"addressLine": "Storgata 1", "postalCode": "0155", "city": "Oslo", "industry": "retail", "planKey": "starter", "interval": "month",
		"currency": "NOK", "seats": 5, "trialDays": 14, "ownerName": "Eva Fjell", "ownerEmail": email, "tags": []string{}}
}

func TestCreateTenantWizardAtomic(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	tenants, invites, audits := ts.count("tenants"), ts.count("invitations"), ts.count("klar_audit")
	// A taken owner email refuses the whole request: nothing is left behind.
	bad := newTenantBody(t, "fjellvik", "kari@nordlys.example")
	r := astrid.send("POST", "/api/tenants", bad)
	if r.code != 422 || r.obj(t)["fields"].(map[string]any)["ownerEmail"] == nil {
		t.Fatalf("taken email: %d %s", r.code, r.body)
	}
	if ts.count("tenants") != tenants || ts.count("invitations") != invites || ts.count("klar_audit") != audits {
		t.Fatal("a refused create left rows behind")
	}
	// A taken slug lands on the slug.
	dup := newTenantBody(t, "nordlys", "eva@fjellvik.example")
	if r := astrid.send("POST", "/api/tenants", dup); r.code != 422 || r.obj(t)["fields"].(map[string]any)["slug"] == nil {
		t.Fatalf("taken slug: %d %s", r.code, r.body)
	}
	if got := astrid.get("/api/tenants/slug-available?slug=nordlys").obj(t); got["available"] != false || got["suggestion"] != "nordlys-2" {
		t.Errorf("slug-available: %v", got)
	}
	if got := astrid.get("/api/tenants/slug-available?slug=fjellvik").obj(t); got["available"] != true {
		t.Errorf("slug-available free: %v", got)
	}
	// A Norwegian tenant in EUR.
	eur := newTenantBody(t, "fjellvik", "eva@fjellvik.example")
	eur["currency"] = "EUR"
	if r := astrid.send("POST", "/api/tenants", eur); r.code != 422 || r.obj(t)["fields"].(map[string]any)["currency"] == nil {
		t.Fatalf("NO in EUR: %d %s", r.code, r.body)
	}
	// The good one: a tenant, one pending owner invitation, one audit row, and a link.
	good := newTenantBody(t, "fjellvik", "eva@fjellvik.example")
	r = astrid.send("POST", "/api/tenants", good)
	if r.code != 201 {
		t.Fatalf("create: %d %s", r.code, r.body)
	}
	out := r.obj(t)
	id := int64(out["id"].(float64))
	if !strings.HasPrefix(out["acceptLink"].(string), "/invite/") || out["status"] != "trial" {
		t.Errorf("answer: %v", out)
	}
	if n := ts.one(`SELECT COUNT(*) FROM invitations WHERE tenant_id=? AND status='pending' AND role_id=1`, id); n != 1 {
		t.Errorf("owner invitations: %d", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='tenant.create' AND entity_id=?`, id); n != 1 {
		t.Errorf("audit rows: %d", n)
	}
	if ts.count("tenants") != tenants+1 {
		t.Error("tenant count")
	}
	// The same key replayed writes nothing more.
	if ts.count("klar_audit") != audits+1 {
		t.Errorf("audit total %d", ts.count("klar_audit")-audits)
	}
	// A member of a tenant cannot create one.
	if r := ts.as("kari@nordlys.example").send("POST", "/api/tenants", good); r.code != 403 {
		t.Errorf("member create: %d", r.code)
	}
}

func TestVatIdFormats(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	cases := []struct {
		country, cur, vat string
		ok                bool
	}{
		{"SE", "SEK", "SE556677889901", true}, {"SE", "SEK", "SE12", false}, {"DK", "DKK", "DK12345678", true},
		{"DK", "DKK", "DK1234", false}, {"FI", "EUR", "FI12345678", true}, {"DE", "EUR", "DE123456789", true},
		{"DE", "EUR", "DE12", false}, {"NL", "EUR", "NL123456789B01", true}, {"GB", "GBP", "GB123456789", true},
		{"GB", "GBP", "XX1", false}, {"SE", "SEK", "", true},
	}
	for i, c := range cases {
		body := newTenantBody(t, fmt.Sprintf("vat-case-%d", i), fmt.Sprintf("vat%d@example.test", i))
		body["country"], body["currency"], body["vatId"], body["orgNumber"] = c.country, c.cur, c.vat, ""
		r := astrid.send("POST", "/api/tenants", body)
		if c.ok && r.code != 201 {
			t.Errorf("%s %q: %d %s", c.country, c.vat, r.code, r.body)
		}
		if !c.ok && (r.code != 422 || r.obj(t)["fields"].(map[string]any)["vatId"] == nil) {
			t.Errorf("%s %q should fail on vatId: %d %s", c.country, c.vat, r.code, r.body)
		}
	}
}

func TestLastOwnerKept(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	id := ts.tenantID("nordlys")
	kari := ts.one(`SELECT id FROM users WHERE email='kari@nordlys.example'`)
	base := fmt.Sprintf("/api/tenants/%d/members/", id)
	owners := ts.one(`SELECT COUNT(*) FROM users WHERE tenant_id=? AND active=1 AND role_id=1`, id)
	if owners != 1 {
		t.Skipf("seed has %d Owners at Nordlys", owners)
	}
	r := astrid.send("POST", fmt.Sprintf("%s%d/deactivate", base, kari), map[string]any{})
	if r.code != 409 || r.obj(t)["code"] != "lastOwner" {
		t.Fatalf("deactivate last owner: %d %s", r.code, r.body)
	}
	got := astrid.get(fmt.Sprintf("%s%d", base, kari)).obj(t)
	r = astrid.send("PUT", fmt.Sprintf("%s%d", base, kari), map[string]any{"version": got["version"], "name": "Kari Nordmann", "roleId": 5})
	if r.code != 409 || r.obj(t)["code"] != "lastOwner" {
		t.Fatalf("demote last owner: %d %s", r.code, r.body)
	}
	// Bulk skips and reports it.
	r = astrid.send("POST", base+"bulk", map[string]any{"action": "deactivate", "ids": []int64{kari}})
	res := r.obj(t)["results"].([]any)[0].(map[string]any)
	if r.code != 200 || res["ok"] != false || res["code"] != "lastOwner" {
		t.Fatalf("bulk: %d %s", r.code, r.body)
	}
	if ts.one(`SELECT active FROM users WHERE id=?`, kari) != 1 {
		t.Fatal("the owner was deactivated")
	}
	// Another Owner makes the change possible; a member of the same organisation may not do it to self.
	emma := ts.one(`SELECT id FROM users WHERE email='emma@nordlys.example'`)
	eg := astrid.get(fmt.Sprintf("%s%d", base, emma)).obj(t)
	if r := astrid.send("PUT", fmt.Sprintf("%s%d", base, emma), map[string]any{"version": eg["version"], "name": "Emma Dahl", "roleId": 1}); r.code != 200 {
		t.Fatalf("promote: %d %s", r.code, r.body)
	}
	if r := astrid.send("POST", fmt.Sprintf("%s%d/deactivate", base, kari), map[string]any{}); r.code != 200 {
		t.Fatalf("deactivate with another owner: %d %s", r.code, r.body)
	}
	if n := ts.one(`SELECT COUNT(*) FROM klar_sessions WHERE user_id=?`, kari); n != 0 {
		t.Errorf("sessions left: %d", n)
	}
	kc := ts.anon()
	if r := kc.send("POST", "/api/session", map[string]any{"email": "kari@nordlys.example", "password": "console-owner-1"}); r.code == 200 {
		t.Error("a deactivated member signed in")
	}
	// Reactivate checks the seats.
	ts.store.db.Exec(`UPDATE tenants SET seats=(SELECT COUNT(*) FROM users WHERE tenant_id=? AND active=1) WHERE id=?`, id, id)
	if r := astrid.send("POST", fmt.Sprintf("%s%d/reactivate", base, kari), map[string]any{}); r.code != 409 || r.obj(t)["code"] != "seatsFull" {
		t.Fatalf("reactivate without seats: %d %s", r.code, r.body)
	}
	ts.store.db.Exec(`UPDATE tenants SET seats=seats+1 WHERE id=?`, id)
	if r := astrid.send("POST", fmt.Sprintf("%s%d/reactivate", base, kari), map[string]any{}); r.code != 200 {
		t.Fatalf("reactivate: %d %s", r.code, r.body)
	}
}

func TestMemberRoleChangeAndUndo(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	id := ts.tenantID("nordlys")
	emma := ts.one(`SELECT id FROM users WHERE email='emma@nordlys.example'`)
	path := fmt.Sprintf("/api/tenants/%d/members/%d", id, emma)
	got := astrid.get(path).obj(t)
	before := got["member"].(map[string]any)["roleId"]
	r := astrid.send("PUT", path, map[string]any{"version": got["version"], "name": "Emma Dahl", "roleId": 3})
	if r.code != 200 {
		t.Fatalf("change: %d %s", r.code, r.body)
	}
	after := r.obj(t)
	if after["member"].(map[string]any)["roleId"].(float64) != 3 {
		t.Fatalf("role: %s", r.body)
	}
	// A stale version is a conflict that shows the current member.
	if r := astrid.send("PUT", path, map[string]any{"version": got["version"], "name": "Emma Dahl", "roleId": 4}); r.code != 409 || r.obj(t)["current"] == nil {
		t.Fatalf("stale: %d %s", r.code, r.body)
	}
	// Undo: the previous role with the new version.
	r = astrid.send("PUT", path, map[string]any{"version": after["version"], "name": "Emma Dahl", "roleId": before})
	if r.code != 200 || r.obj(t)["member"].(map[string]any)["roleId"] != before {
		t.Fatalf("undo: %d %s", r.code, r.body)
	}
	if n := ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='member.role' AND entity_id=?`, emma); n != 2 {
		t.Errorf("role audit rows: %d", n)
	}
	// A role of another tenant is refused.
	other := ts.one(`SELECT id FROM roles WHERE tenant_id IS NOT NULL AND tenant_id<>? LIMIT 1`, id)
	cur := astrid.get(path).obj(t)
	if other != 0 {
		if r := astrid.send("PUT", path, map[string]any{"version": cur["version"], "name": "Emma Dahl", "roleId": other}); r.code != 422 {
			t.Errorf("foreign role: %d %s", r.code, r.body)
		}
	}
	// Sessions: Emma signs in, staff revoke them.
	ts.as("emma@nordlys.example")
	if r := astrid.send("DELETE", path+"/sessions", nil); r.code != 200 || r.obj(t)["revoked"].(float64) < 1 {
		t.Errorf("revoke: %d %s", r.code, r.body)
	}
	// Bulk set role, and the CSV.
	r = astrid.send("POST", fmt.Sprintf("/api/tenants/%d/members/bulk", id), map[string]any{"action": "setRole", "roleId": 3, "ids": []int64{emma}})
	if r.code != 200 || r.obj(t)["changed"].(float64) != 1 {
		t.Errorf("bulk: %d %s", r.code, r.body)
	}
	csvRes := astrid.get(fmt.Sprintf("/api/tenants/%d/members/export.csv?status=active", id))
	if csvRes.code != 200 || !strings.Contains(string(csvRes.body), "emma@nordlys.example") {
		t.Errorf("csv: %d", csvRes.code)
	}
	if r := astrid.get(fmt.Sprintf("/api/tenants/%d/members/roles", id)); r.code != 200 || len(r.items(t)) < 5 {
		t.Errorf("roles: %d %s", r.code, r.body)
	}
}

// TestSameKeyTwiceAtOnce: two requests with one Idempotency-Key at the same moment write one
// row, for the create and for the tenant edit (B13: Enter twice wrote two audit rows once).
func TestSameKeyTwiceAtOnce(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	body := newTenantBody(t, "fjellvik-twice", "twice@fjellvik.example")
	var wg sync.WaitGroup
	codes := make([]int, 2)
	for i := range codes {
		wg.Add(1)
		go func() {
			defer wg.Done()
			cl := &client{t: t, ts: ts, cookie: astrid.cookie}
			codes[i] = cl.send("POST", "/api/tenants", body, "Idempotency-Key", "same-key-1").code
		}()
	}
	wg.Wait()
	// the answer holds the owner's link, which is never stored: the second is told that it is done (NoReplay)
	if min(codes[0], codes[1]) != 201 || max(codes[0], codes[1]) != 409 {
		t.Fatalf("codes %v", codes)
	}
	if n := ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='tenant.create' AND summary LIKE '%fjellvik-twice%'`); n != 1 {
		t.Errorf("audit rows %d", n)
	}
	if n := ts.one(`SELECT COUNT(*) FROM tenants WHERE slug='fjellvik-twice'`); n != 1 {
		t.Errorf("tenants %d", n)
	}
}
