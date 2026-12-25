package main

import (
	"fmt"
	"testing"
)

// A member who may change roles cannot change their own, also when another Owner remains
// (console-f1-4, the same fault among the members).
func TestMemberKeepsOwnRole(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	tenant := ts.tenantID("nordlys")
	id := ts.one(`SELECT id FROM users WHERE email='kari@nordlys.example'`)
	ts.exec(`UPDATE users SET role_id=1 WHERE id=(SELECT MIN(id) FROM users WHERE tenant_id=? AND active=1 AND kind='member' AND id<>?)`, tenant, id)
	path := fmt.Sprintf("/api/tenants/%d/members/%d", tenant, id)
	own := kari.get(path).obj(t)
	r := kari.send("PUT", path, map[string]any{"version": own["version"], "name": "Kari Nordmann", "roleId": 5})
	if r.code != 409 || r.obj(t)["code"] != "self" {
		t.Fatalf("change her own role: %d %s", r.code, r.body)
	}
	if ts.one(`SELECT role_id FROM users WHERE id=?`, id) != 1 {
		t.Fatal("her role was changed")
	}
	if r := kari.send("PUT", path, map[string]any{"version": own["version"], "name": "Kari N.", "roleId": 1}); r.code != 200 {
		t.Fatalf("change her own name: %d %s", r.code, r.body)
	}
}

// An unknown variable is reported on the part of the message that holds it (console-f1-2).
func TestTemplateVariableFieldNamed(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	for _, part := range []string{"subject", "body"} {
		body := astrid.get("/api/platform-settings").obj(t)
		body["templates"].(map[string]any)["dunning1"].(map[string]any)[part] = "Faktura {{ukjent}}"
		r := astrid.send("PUT", "/api/platform-settings", settingsBody(body))
		if r.code != 422 {
			t.Fatalf("%s: %d %s", part, r.code, r.body)
		}
		fields := r.obj(t)["fields"].(map[string]any)
		if len(fields) != 1 || fields["templates.dunning1."+part] == nil {
			t.Errorf("%s: %v", part, fields)
		}
	}
}

// The history of a subscription keeps the billing interval before and after (console-f1-6).
func TestChangeKeepsInterval(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	plan, seats, interval, end := ts.subRow("nordlys")
	other := map[string]string{"month": "year", "year": "month"}[interval]
	word := map[string]string{"month": "billed monthly", "year": "billed yearly"}[other]
	body := map[string]any{"planKey": plan, "interval": other, "seats": seats}
	p := kari.send("POST", ts.tenantPath("nordlys", "subscription/preview-change"), body).obj(t)
	body["effect"], body["previewTotalMinor"] = p["effect"], p["totalMinor"]
	if r := kari.send("POST", ts.tenantPath("nordlys", "subscription/change"), body); r.code != 200 {
		t.Fatalf("change: %d %s", r.code, r.body)
	}
	newest := func() map[string]any {
		s := kari.get(ts.tenantPath("nordlys", "subscription")).obj(t)
		return s["changes"].([]any)[0].(map[string]any)
	}
	if ch := newest(); ch["kind"] != "scheduled" || ch["fromInterval"] != interval || ch["toInterval"] != other {
		t.Errorf("scheduled: %v", ch)
	}
	if ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='subscription.schedule' AND summary LIKE ?`, "%, "+word) != 1 {
		t.Error("the audit log does not name the interval")
	}
	if r := kari.send("POST", ts.tenantPath("nordlys", "subscription/cancel-change"), nil); r.code != 200 {
		t.Fatalf("cancel: %d %s", r.code, r.body)
	}
	if ch := newest(); ch["kind"] != "cancelChange" || ch["fromInterval"] != interval || ch["toInterval"] != other {
		t.Errorf("cancelled: %v", ch)
	}
	if _, _, now, e := ts.subRow("nordlys"); now != interval || e != end {
		t.Errorf("the subscription changed: %s %s", now, e)
	}
}
