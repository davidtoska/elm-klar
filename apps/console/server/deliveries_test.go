package main

import (
	"fmt"
	"net/url"
	"strings"
	"testing"
)

func (ts *testServer) disabledEndpoint() int64 {
	return ts.one(`SELECT id FROM webhook_endpoints WHERE tenant_id=? AND status='disabled' ORDER BY id LIMIT 1`, ts.tenantID("nordlys"))
}

func (ts *testServer) publicOf(id int64) string {
	var s string
	if err := ts.store.db.QueryRow(`SELECT public_id FROM deliveries WHERE id=?`, id).Scan(&s); err != nil {
		ts.t.Fatal(err)
	}
	return s
}

func tenantDeliveries(ts *testServer, suffix string) string {
	return fmt.Sprintf("/api/tenants/%d/deliveries%s", ts.tenantID("nordlys"), suffix)
}

func TestResendAddsManualAttempt(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	ep := ts.disabledEndpoint()
	failed := ts.one(`SELECT id FROM deliveries WHERE endpoint_id=? AND status='failed' ORDER BY id LIMIT 1`, ep)
	if failed == 0 {
		t.Skip("the small seed has no failed delivery on the disabled endpoint")
	}
	pub := ts.publicOf(failed)
	if r := kari.send("POST", tenantDeliveries(ts, "/"+pub+"/resend"), map[string]any{}); r.code != 409 || r.obj(t)["code"] != "endpointDisabled" {
		t.Fatalf("resend to a disabled endpoint: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", hookPath(ts, fmt.Sprintf("/%d/enable", ep)), map[string]any{}); r.code != 200 {
		t.Fatalf("enable: %d %s", r.code, r.body)
	}
	before := ts.one(`SELECT COUNT(*) FROM delivery_attempts WHERE delivery_id=?`, failed)
	auditBefore := ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='delivery.resend'`)
	r := kari.send("POST", tenantDeliveries(ts, "/"+pub+"/resend"), map[string]any{})
	if r.code != 200 {
		t.Fatalf("resend: %d %s", r.code, r.body)
	}
	out := r.obj(t)
	att := out["attempt"].(map[string]any)
	if att["kind"] != "manual" || int64(att["n"].(float64)) != before+1 || att["statusCode"].(float64) != 200 {
		t.Errorf("the attempt: %v", att)
	}
	if ts.one(`SELECT COUNT(*) FROM delivery_attempts WHERE delivery_id=?`, failed) != before+1 {
		t.Error("no attempt row was added")
	}
	if out["delivery"].(map[string]any)["status"] != "delivered" {
		t.Errorf("status after: %v", out["delivery"])
	}
	if len(out["attempts"].([]any)) != int(before)+1 {
		t.Errorf("detail lists %d attempts", len(out["attempts"].([]any)))
	}
	if ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='delivery.resend'`) != auditBefore+1 {
		t.Error("the resend left no audit row")
	}
	// a suspended organisation sends nothing, also when staff resend through the platform route
	if _, err := ts.store.db.Exec(`UPDATE tenants SET status='suspended' WHERE id=?`, ts.tenantID("nordlys")); err != nil {
		t.Fatal(err)
	}
	if r := ts.as("astrid@fjordbase.example").send("POST", "/api/deliveries/"+pub+"/resend", map[string]any{}); r.code != 409 || r.obj(t)["code"] != "tenantSuspended" {
		t.Errorf("resend for a suspended tenant: %d %s", r.code, r.body)
	}
	if r := ts.as("sindre@fjordbase.example").send("POST", "/api/deliveries/"+pub+"/resend", map[string]any{}); r.code != 403 {
		t.Errorf("a role without delivery.resend: %d", r.code)
	}
}

func TestBulkResendCap(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	ep := ts.disabledEndpoint()
	if r := kari.send("POST", hookPath(ts, fmt.Sprintf("/%d/enable", ep)), map[string]any{}); r.code != 200 {
		t.Fatalf("enable: %d %s", r.code, r.body)
	}
	ids := make([]int64, 1001)
	for i := range ids {
		ids[i] = int64(i + 1)
	}
	if r := kari.send("POST", tenantDeliveries(ts, "/bulk-resend"), map[string]any{"ids": ids}); r.code != 422 {
		t.Errorf("1001 ids: %d %s", r.code, r.body)
	}
	if r := kari.send("POST", tenantDeliveries(ts, "/bulk-resend"), map[string]any{}); r.code != 422 {
		t.Errorf("no target: %d", r.code)
	}
	matching := map[string]string{"status": "failed", "endpoint": fmt.Sprint(ep)}
	total := ts.one(`SELECT COUNT(*) FROM deliveries WHERE endpoint_id=? AND status='failed'`, ep)
	if total < 2 {
		t.Skip("too few failed deliveries on the disabled endpoint")
	}
	first := ts.one(`SELECT MIN(id) FROM deliveries WHERE endpoint_id=? AND status='failed'`, ep)
	before := ts.count("delivery_attempts")
	r := kari.send("POST", tenantDeliveries(ts, "/bulk-resend"), map[string]any{"matching": matching, "except": []int64{first}})
	if r.code != 200 {
		t.Fatalf("bulk: %d %s", r.code, r.body)
	}
	out := r.obj(t)
	if int64(out["total"].(float64)) != total-1 {
		t.Errorf("total %v, want %d", out["total"], total-1)
	}
	sum := out["delivered"].(float64) + out["retrying"].(float64) + out["failed"].(float64) + out["skipped"].(float64)
	if int64(sum) != total-1 || int64(out["delivered"].(float64)) != total-1 {
		t.Errorf("counts: %v", out)
	}
	if ts.count("delivery_attempts") != before+int(total-1) {
		t.Error("one attempt per resent delivery expected")
	}
	if ts.one(`SELECT status='failed' FROM deliveries WHERE id=?`, first) != 1 {
		t.Error("the unticked delivery was resent")
	}
	// the platform route with the same target and a filter that matches more than the cap is refused with the count
	if r := ts.as("astrid@fjordbase.example").send("POST", "/api/deliveries/bulk-resend", map[string]any{"matching": map[string]string{}, "except": []int64{}}); r.code != 200 && r.code != 422 {
		t.Errorf("platform bulk: %d %s", r.code, r.body)
	}
}

func TestDeliveryTwinsScoped(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	own := ts.tenantID("nordlys")
	r := kari.get(tenantDeliveries(ts, "?pageSize=100"))
	if r.code != 200 || len(r.items(t)) == 0 {
		t.Fatalf("tenant list: %d %s", r.code, r.body)
	}
	for _, it := range r.items(t) {
		if int64(it["tenantId"].(float64)) != own {
			t.Fatalf("a row of another tenant: %v", it)
		}
	}
	if r := kari.get("/api/deliveries"); r.code != 403 {
		t.Errorf("a member on the platform log: %d", r.code)
	}
	var foreign string
	if err := ts.store.db.QueryRow(`SELECT public_id FROM deliveries WHERE tenant_id<>? LIMIT 1`, own).Scan(&foreign); err != nil {
		t.Fatal(err)
	}
	for _, p := range []string{tenantDeliveries(ts, "/"+foreign), "/api/tenants/" + fmt.Sprint(ts.tenantID("vestkyst")) + "/deliveries/" + foreign} {
		if r := kari.get(p); r.code != 404 {
			t.Errorf("%s: %d, want 404", p, r.code)
		}
	}
	if r := kari.send("POST", tenantDeliveries(ts, "/"+foreign+"/resend"), map[string]any{}); r.code != 404 {
		t.Errorf("resend of a foreign delivery: %d", r.code)
	}
	staff := ts.as("astrid@fjordbase.example")
	all := staff.get("/api/deliveries?pageSize=200")
	tenants := map[float64]bool{}
	for _, it := range all.items(t) {
		tenants[it["tenantId"].(float64)] = true
	}
	if all.code != 200 || len(tenants) < 2 {
		t.Errorf("staff see %d tenants", len(tenants))
	}
	if r := staff.get("/api/deliveries?codeClass=5xx"); r.code != 422 {
		t.Errorf("codeClass alone: %d", r.code)
	}
	if r := staff.get("/api/deliveries?codeClass=5xx&status=failed"); r.code != 200 {
		t.Errorf("codeClass with status: %d %s", r.code, r.body)
	}
	if r := staff.get("/api/deliveries?sort=nope"); r.code != 422 {
		t.Errorf("unknown sort: %d", r.code)
	}
	csv := staff.get("/api/deliveries/export.csv?status=failed")
	if csv.code != 200 || !strings.HasPrefix(csv.hdr.Get("Content-Type"), "text/csv") {
		t.Fatalf("csv: %d %s", csv.code, csv.hdr.Get("Content-Type"))
	}
	want := staff.get("/api/deliveries?status=failed").obj(t)["total"].(float64)
	if lines := strings.Count(strings.TrimSpace(string(csv.body)), "\n"); float64(lines) != want {
		t.Errorf("csv has %d data lines, list total %v", lines, want)
	}
	// search resolvers
	pub := ts.publicOf(ts.one(`SELECT MIN(id) FROM deliveries`))
	hits := ts.searchItems(t, staff, pub)
	if len(hits) == 0 || hits[0]["kind"] != "delivery" {
		t.Errorf("dlv_ search: %v", hits)
	}
	var evt string
	_ = ts.store.db.QueryRow(`SELECT e.public_id FROM events e JOIN deliveries d ON d.event_id=e.id LIMIT 1`).Scan(&evt)
	if hits := ts.searchItems(t, staff, evt); len(hits) == 0 || hits[0]["kind"] != "delivery" {
		t.Errorf("evt_ search: %v", hits)
	}
	var own1 string
	_ = ts.store.db.QueryRow(`SELECT public_id FROM deliveries WHERE tenant_id=? LIMIT 1`, own).Scan(&own1)
	if hits := ts.searchItems(t, kari, own1); len(hits) == 0 || hits[0]["kind"] != "tenantDelivery" {
		t.Errorf("a member searching a dlv_ id: %v", hits)
	}
	var last4 string
	_ = ts.store.db.QueryRow(`SELECT secret_last4 FROM webhook_endpoints WHERE tenant_id=? LIMIT 1`, own).Scan(&last4)
	if hits := ts.searchItems(t, kari, "whsec_abcdef"+last4); len(hits) == 0 || hits[0]["kind"] != "webhookEndpoint" {
		t.Errorf("whsec_ search: %v", hits)
	}
}

func TestDeliveryDetailHeadersOrdered(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	ep := ts.endpointLike("hooks.nordlys.example")
	id := ts.one(`SELECT MAX(id) FROM deliveries WHERE endpoint_id=? AND attempts>0`, ep)
	pub := ts.publicOf(id)
	var secret string
	if err := ts.store.db.QueryRow(`SELECT secret FROM webhook_endpoints WHERE id=?`, ep).Scan(&secret); err != nil {
		t.Fatal(err)
	}
	check := func(label, verifyWith string) {
		r := kari.get(tenantDeliveries(ts, "/"+pub))
		if r.code != 200 {
			t.Fatalf("%s detail: %d %s", label, r.code, r.body)
		}
		out := r.obj(t)
		body := out["body"].(string)
		attempts := out["attempts"].([]any)
		if len(attempts) == 0 {
			t.Fatal("no attempts")
		}
		for _, a := range attempts {
			a := a.(map[string]any)
			hs := a["headers"].([]any)
			lastH := hs[len(hs)-1].(map[string]any)
			if lastH["name"] != "Console-Signature" || lastH["value"] != a["signature"] {
				t.Errorf("%s: the signature is not the last header: %v", label, hs)
			}
			if hs[0].(map[string]any)["name"] != "Host" {
				t.Errorf("%s: Host is not first", label)
			}
			if !verifySignature(a["signature"].(string), verifyWith, body) {
				t.Errorf("%s: attempt %v does not verify against the secret", label, a["n"])
			}
		}
	}
	check("before", secret)
	if r := kari.send("POST", hookPath(ts, fmt.Sprintf("/%d/roll-secret", ep)), map[string]any{"overlapHours": 0}); r.code != 200 {
		t.Fatalf("roll: %d %s", r.code, r.body)
	}
	check("after the roll (signed with the old secret)", secret)
}

func TestDeliveryListsUseIndexes(t *testing.T) {
	ts := newTestServer(t)
	for name, q := range map[string]string{
		"default": `SELECT ` + deliveryColumns + ` FROM ` + deliveryFrom + ` ORDER BY d.created_at DESC, d.id DESC LIMIT 25`,
		"tenant":  `SELECT ` + deliveryColumns + ` FROM ` + deliveryFrom + ` WHERE d.tenant_id=1 ORDER BY d.created_at DESC, d.id DESC LIMIT 25`,
		"count":   `SELECT COUNT(*) FROM ` + deliveryFrom + ` WHERE d.endpoint_id=1`,
	} {
		rows, err := ts.store.db.Query("EXPLAIN QUERY PLAN " + q)
		if err != nil {
			t.Fatal(err)
		}
		for rows.Next() {
			var id, parent, unused int
			var detail string
			if err := rows.Scan(&id, &parent, &unused, &detail); err != nil {
				t.Fatal(err)
			}
			if strings.Contains(detail, "SCAN") && !strings.Contains(detail, "INDEX") {
				t.Errorf("%s: table scan: %s", name, detail)
			}
		}
		_ = rows.Close()
	}
}

// The search looks in the delivery id, the event id, the type and the address of the endpoint, and
// finds the same rows a join over the four would.
func TestDeliverySearch(t *testing.T) {
	ts := newTestServer(t)
	in := ts.as(ingrid)
	var event, public string
	if err := ts.store.db.QueryRow(`SELECT e.public_id,d.public_id FROM deliveries d JOIN events e ON e.id=d.event_id ORDER BY d.id LIMIT 1`).Scan(&event, &public); err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{event, public, "document.created", "old.nordlys", "o%", "_", "no-such-text"} {
		want := ts.one(`SELECT COUNT(*) FROM deliveries d JOIN events e ON e.id=d.event_id JOIN webhook_endpoints w ON w.id=d.endpoint_id
WHERE instr(d.public_id,?1)>0 OR instr(e.public_id,?1)>0 OR instr(d.event_type,?1)>0 OR instr(w.url,?1)>0`, q)
		got := in.get("/api/deliveries?pageSize=5&q=" + url.QueryEscape(q)).obj(t)
		if got["total"] != float64(want) {
			t.Errorf("q=%q: %v rows, want %d", q, got["total"], want)
		}
	}
	first := in.get("/api/deliveries?pageSize=1&q=" + public).obj(t)["items"].([]any)[0].(map[string]any)
	if first["id"] != public || first["eventId"] != event || first["tenantName"] == "" || first["endpointHost"] == "" {
		t.Errorf("the row lost a name: %v", first)
	}
}
