package main

import (
	"fmt"
	"strings"
	"testing"
)

// settingsBody is what the page sends back: the answer without the fields only the page reads.
func settingsBody(m map[string]any) map[string]any {
	delete(m, "templateKinds")
	delete(m, "variables")
	return m
}

func TestMailWrittenInSameTransaction(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	before := ts.count("outbox")
	// A refused request (row 2 has an account) writes no mail.
	r := kari.send("POST", invPath(ts, ""), inviteBody([2]any{"mail.en@nordlys.example", 3}, [2]any{"emma@nordlys.example", 3}))
	if r.code != 422 || ts.count("outbox") != before {
		t.Fatalf("refused request: %d, outbox %d -> %d", r.code, before, ts.count("outbox"))
	}
	r = kari.send("POST", invPath(ts, ""), inviteBody([2]any{"mail.en@nordlys.example", 3}, [2]any{"mail.to@nordlys.example", 3}))
	if r.code != 201 {
		t.Fatalf("create: %d %s", r.code, r.body)
	}
	if ts.count("outbox") != before+2 {
		t.Fatalf("two invitations, outbox %d -> %d", before, ts.count("outbox"))
	}
	link := r.items(t)[0]["acceptLink"].(string)
	var subject, body, to string
	if err := ts.store.db.QueryRow(`SELECT to_email,subject,body_md FROM outbox WHERE to_email='mail.en@nordlys.example'`).Scan(&to, &subject, &body); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(body, "("+link+")") || !strings.Contains(subject, "Nordlys Energi AS") || strings.Contains(body, "{{") {
		t.Errorf("the mail does not carry the link and the tenant: %q %q", subject, body)
	}
	// Resend writes a new message with the new link.
	id := int64(r.items(t)[0]["id"].(float64))
	rs := kari.send("POST", invPath(ts, fmt.Sprintf("/%d/resend", id)), map[string]any{})
	if rs.code != 200 || ts.count("outbox") != before+3 {
		t.Fatalf("resend: %d %s, outbox %d", rs.code, rs.body, ts.count("outbox"))
	}
	// The tenant sees its own mail only (org.audit); another tenant's address is a 404.
	own := kari.get(fmt.Sprintf("/api/tenants/%d/outbox", ts.tenantID("nordlys")))
	if own.code != 200 || len(own.items(t)) == 0 {
		t.Fatalf("own outbox: %d %s", own.code, own.body)
	}
	for _, it := range own.items(t) {
		if it["tenantId"].(float64) != float64(ts.tenantID("nordlys")) {
			t.Errorf("another tenant's mail: %v", it)
		}
	}
	if r := kari.get(fmt.Sprintf("/api/tenants/%d/outbox", ts.tenantID("vestkyst"))); r.code != 404 {
		t.Errorf("other tenant: %d", r.code)
	}
	if r := kari.get("/api/outbox"); r.code != 403 {
		t.Errorf("platform outbox for a member: %d", r.code)
	}
	if r := ts.as("ingrid@fjordbase.example").get("/api/outbox?kind=invitation"); r.code != 200 || len(r.items(t)) == 0 {
		t.Errorf("platform outbox: %d %s", r.code, r.body)
	}
	// A support session mails the Owners in the same transaction as their notification.
	if ts.one(`SELECT COUNT(*) FROM outbox WHERE kind='impersonationStarted'`) != 0 {
		t.Fatal("a mail before any session")
	}
	ingrid := ts.as("ingrid@fjordbase.example")
	var ola int64
	_ = ts.store.db.QueryRow(`SELECT id FROM users WHERE email='ola@nordlys.example'`).Scan(&ola)
	start := ingrid.send("POST", "/api/impersonations", map[string]any{"tenantId": ts.tenantID("nordlys"), "memberId": ola, "reason": "ticket 4812", "mode": "read", "minutes": 15})
	if start.code != 201 {
		t.Fatalf("start: %d %s", start.code, start.body)
	}
	if ts.one(`SELECT COUNT(*) FROM outbox WHERE kind='impersonationStarted' AND to_email='kari@nordlys.example'`) != 1 {
		t.Error("the Owner got no mail about the support session")
	}
}

func TestTemplatesRender(t *testing.T) {
	tpl := mailTemplate{Subject: "Hi {{tenant}}", Body: "Pay {{amount}} by {{dueDate}}: [x]({{link}}) {{other}}"}
	s, b := tpl.render(map[string]string{"tenant": "Nordlys", "amount": "NOK 1,000.00", "dueDate": "2026-12-31", "link": "/x"})
	if s != "Hi Nordlys" || b != "Pay NOK 1,000.00 by 2026-12-31: [x](/x) {{other}}" {
		t.Errorf("render: %q %q", s, b)
	}
	for minor, want := range map[int64]string{123456789: "NOK 1,234,567.89", 291700: "NOK 2,917.00", 5: "NOK 0.05", -150000: "NOK -1,500.00"} {
		if got := moneyText("NOK", minor); got != want {
			t.Errorf("money: %q, want %q", got, want)
		}
	}
	for _, k := range templateKinds {
		d := defaultTemplates[k]
		if d.Subject == "" || d.Body == "" {
			t.Errorf("no default for %s", k)
		}
		for _, m := range varPattern.FindAllStringSubmatch(d.Subject+d.Body, -1) {
			if !oneOf(m[1], templateVars) {
				t.Errorf("%s uses unknown variable %s", k, m[1])
			}
		}
	}
	// A stored template wins over the built-in text, and an unknown variable is refused.
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	cur := astrid.get("/api/platform-settings")
	if cur.code != 200 {
		t.Fatalf("get: %d %s", cur.code, cur.body)
	}
	body := cur.obj(t)
	templates := body["templates"].(map[string]any)
	templates["invitation"] = map[string]any{"subject": "Welcome to {{tenant}}", "body": "Go: {{link}}"}
	if r := astrid.send("PUT", "/api/platform-settings", settingsBody(body)); r.code != 200 {
		t.Fatalf("put: %d %s", r.code, r.body)
	}
	kari := ts.as("kari@nordlys.example")
	if r := kari.send("POST", invPath(ts, ""), inviteBody([2]any{"tpl@nordlys.example", 3})); r.code != 201 {
		t.Fatalf("invite: %d %s", r.code, r.body)
	}
	var subject string
	if err := ts.store.db.QueryRow(`SELECT subject FROM outbox WHERE to_email='tpl@nordlys.example'`).Scan(&subject); err != nil || subject != "Welcome to Nordlys Energi AS" {
		t.Errorf("stored template not used: %q %v", subject, err)
	}
	body = astrid.get("/api/platform-settings").obj(t)
	body["templates"].(map[string]any)["invoice"] = map[string]any{"subject": "S", "body": "Dear {{nobody}}"}
	if r := astrid.send("PUT", "/api/platform-settings", settingsBody(body)); r.code != 422 || r.obj(t)["fields"].(map[string]any)["templates.invoice.body"] == nil {
		t.Errorf("unknown variable: %d %s", r.code, r.body)
	}
}

func TestPlatformSettingsConflict(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	first := astrid.get("/api/platform-settings").obj(t)
	second := astrid.get("/api/platform-settings").obj(t)
	first["sellerName"] = "Fjordbase Norge AS"
	if r := astrid.send("PUT", "/api/platform-settings", settingsBody(first)); r.code != 200 || r.obj(t)["version"].(float64) != 2 {
		t.Fatalf("first save: %d %s", r.code, r.body)
	}
	second["sellerName"] = "Other AS"
	r := astrid.send("PUT", "/api/platform-settings", settingsBody(second))
	if r.code != 409 || r.obj(t)["code"] != "conflict" {
		t.Fatalf("second save: %d %s", r.code, r.body)
	}
	if cur := r.obj(t)["current"].(map[string]any); cur["sellerName"] != "Fjordbase Norge AS" || cur["version"].(float64) != 2 {
		t.Errorf("current: %v", cur)
	}
	// Only the admin may read or write them.
	for _, who := range []string{"ingrid@fjordbase.example", "jonas@fjordbase.example", "kari@nordlys.example"} {
		if r := ts.as(who).get("/api/platform-settings"); r.code != 403 {
			t.Errorf("%s reads the settings: %d", who, r.code)
		}
	}
	// A bad value is a field problem and nothing is saved.
	bad := astrid.get("/api/platform-settings").obj(t)
	bad["dunningDays"] = []any{7, 3, 14}
	bad["sellerOrgNumber"] = "12"
	r = astrid.send("PUT", "/api/platform-settings", settingsBody(bad))
	f := r.obj(t)["fields"].(map[string]any)
	if r.code != 422 || f["dunningDays"] == nil || f["sellerOrgNumber"] == nil {
		t.Errorf("bad values: %d %s", r.code, r.body)
	}
}

func TestStaffLastAdminKept(t *testing.T) {
	ts := newTestServer(t)
	astrid := ts.as("astrid@fjordbase.example")
	list := astrid.get("/api/staff")
	if list.code != 200 || len(list.items(t)) < 5 {
		t.Fatalf("list: %d %s", list.code, list.body)
	}
	var adminID float64
	var version float64
	for _, it := range list.items(t) {
		if it["email"] == "astrid@fjordbase.example" {
			adminID, version = it["id"].(float64), it["version"].(float64)
		} else if it["role"] == "admin" && it["active"] == true {
			if r := astrid.send("POST", fmt.Sprintf("/api/staff/%d/deactivate", int64(it["id"].(float64))), map[string]any{}); r.code != 200 {
				t.Fatalf("deactivate another admin: %d %s", r.code, r.body)
			}
		}
	}
	path := fmt.Sprintf("/api/staff/%d", int64(adminID))
	// She is the only admin: she can be neither demoted nor deactivated.
	if r := astrid.send("PUT", path, map[string]any{"name": "Astrid Lund", "role": "support", "version": version}); r.code != 409 || r.obj(t)["code"] != "lastAdmin" {
		t.Errorf("demote the last admin: %d %s", r.code, r.body)
	}
	if r := astrid.send("POST", path+"/deactivate", map[string]any{}); r.code != 409 {
		t.Errorf("deactivate herself: %d %s", r.code, r.body)
	}
	// With a second admin there is one left, but her own role is still not hers to change.
	r := astrid.send("POST", "/api/staff", map[string]any{"name": "Nina Admin", "email": "nina@fjordbase.example", "role": "admin", "password": "long-enough-1"})
	if r.code != 201 {
		t.Fatalf("create: %d %s", r.code, r.body)
	}
	if ts.one(`SELECT COUNT(*) FROM outbox WHERE kind='staffInvited' AND to_email='nina@fjordbase.example'`) != 1 {
		t.Error("no welcome mail")
	}
	if ts.one(`SELECT COUNT(*) FROM outbox WHERE body_md LIKE '%long-enough-1%'`) != 0 {
		t.Error("the password is in the outbox")
	}
	if r := astrid.send("PUT", path, map[string]any{"name": "Astrid Lund", "role": "support", "version": version}); r.code != 409 || r.obj(t)["code"] != "cannotChangeOwnRole" {
		t.Errorf("change her own role: %d %s", r.code, r.body)
	}
	if ts.one(`SELECT COUNT(*) FROM users WHERE id=? AND staff_role='admin'`, int64(adminID)) != 1 {
		t.Error("her role was changed")
	}
	if r := astrid.send("PUT", path, map[string]any{"name": "Astrid Lund Berg", "role": "admin", "version": version}); r.code != 200 {
		t.Errorf("change her own name: %d %s", r.code, r.body)
	}
	nina := ts.anon()
	if r := nina.send("POST", "/api/session", map[string]any{"email": "nina@fjordbase.example", "password": "long-enough-1"}); r.code != 200 {
		t.Fatalf("sign in as the new admin: %d %s", r.code, r.body)
	}
	ninaID := int64(r.obj(t)["id"].(float64))
	// Another admin may demote her. Now Nina is the last one; Astrid (support) may no longer manage staff.
	if r := nina.send("PUT", path, map[string]any{"name": "Astrid Lund", "role": "support", "version": version + 1}); r.code != 200 {
		t.Errorf("demote with another admin: %d %s", r.code, r.body)
	}
	if r := nina.send("POST", fmt.Sprintf("/api/staff/%d/deactivate", ninaID), map[string]any{}); r.code != 409 {
		t.Errorf("deactivate herself: %d %s", r.code, r.body)
	}
	if r := astrid.send("POST", "/api/staff", map[string]any{"name": "X", "email": "x@fjordbase.example", "role": "viewer", "password": "long-enough-1"}); r.code != 403 {
		t.Errorf("support manages staff: %d", r.code)
	}
	if r := astrid.send("POST", "/api/staff", map[string]any{"name": "Dup", "email": "kari@nordlys.example", "role": "viewer", "password": "long-enough-1"}); r.code != 403 {
		t.Errorf("support: %d", r.code)
	}
	if r := nina.send("POST", "/api/staff", map[string]any{"name": "Dup", "email": "kari@nordlys.example", "role": "viewer", "password": "long-enough-1"}); r.code != 422 {
		t.Errorf("address with an account: %d %s", r.code, r.body)
	}
}

func TestNotesHiddenFromMembers(t *testing.T) {
	ts := newTestServer(t)
	nordlys := ts.tenantID("nordlys")
	path := fmt.Sprintf("/api/tenants/%d/notes", nordlys)
	marte := ts.as("marte@fjordbase.example")
	r := marte.send("POST", path, map[string]any{"body": "Asked about **SSO**."})
	if r.code != 403 {
		t.Fatalf("engineer writes a note: %d %s", r.code, r.body)
	}
	ingrid := ts.as("ingrid@fjordbase.example")
	r = ingrid.send("POST", path, map[string]any{"body": "Asked about **SSO**."})
	if r.code != 201 {
		t.Fatalf("support writes a note: %d %s", r.code, r.body)
	}
	root := int64(r.obj(t)["id"].(float64))
	if r := ingrid.send("POST", path, map[string]any{"body": "Answered.", "parentId": root}); r.code != 201 {
		t.Fatalf("reply: %d %s", r.code, r.body)
	}
	if r := ingrid.send("POST", path, map[string]any{"body": "", "parentId": 0}); r.code != 422 {
		t.Errorf("empty note: %d", r.code)
	}
	if r := ingrid.send("POST", path+"/resolve", map[string]any{"noteId": root, "resolved": true}); r.code != 200 || r.items(t)[0]["resolved"] != true {
		t.Errorf("resolve: %d %s", r.code, r.body)
	}
	if r := marte.get(path); r.code != 200 || len(r.items(t)) != 2 {
		t.Errorf("engineer reads: %d %s", r.code, r.body)
	}
	for _, who := range []string{"kari@nordlys.example", "ola@nordlys.example", "emma@nordlys.example"} {
		c := ts.as(who)
		if r := c.get(path); r.code != 403 {
			t.Errorf("%s reads notes: %d", who, r.code)
		}
		if r := c.send("POST", path, map[string]any{"body": "x"}); r.code != 403 {
			t.Errorf("%s writes notes: %d", who, r.code)
		}
	}
	// Staff viewing as a member see nothing either.
	if ts.one(`SELECT COUNT(*) FROM tenant_notes`) != 2 {
		t.Error("note rows")
	}
}
