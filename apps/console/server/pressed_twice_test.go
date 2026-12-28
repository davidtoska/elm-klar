package main

import (
	"fmt"
	"strings"
	"testing"
)

// The page gives every press that sets a state a key of its own (Context.writeAnew), so a press repeated
// after a lost answer runs the handler again. It finds things as it wants them: it is answered as the first,
// writes nothing in the log, and raises no version that somebody else has read.
func TestAPressRepeatedAfterALostAnswerIsNoSecondChange(t *testing.T) {
	ts := newTestServer(t)
	astrid, kari := ts.as("astrid@fjordbase.example"), ts.as("kari@nordlys.example")
	nordlys, vestkyst := ts.tenantID("nordlys"), ts.tenantID("vestkyst")
	tenant := func(rest string) string { return fmt.Sprintf("/api/tenants/%d/%s", nordlys, rest) }
	flag := flagPath("new-export-pipeline", "/environments/production/overrides")
	member := ts.one(`SELECT id FROM users WHERE tenant_id=? AND active=1 AND role_id=5 ORDER BY id DESC LIMIT 1`, nordlys)
	ts.as("emma@nordlys.example")
	emma := ts.one(`SELECT id FROM users WHERE email='emma@nordlys.example'`)
	if r := astrid.send("POST", tenant("notes"), map[string]any{"body": "Call them about the export."}); r.code >= 300 {
		t.Fatalf("a note: %d %s", r.code, r.body)
	}
	note := ts.one(`SELECT MAX(id) FROM tenant_notes`)
	domain := ts.one(`SELECT id FROM domains WHERE name='mail.nordlys.example'`)
	saved := kari.send("PUT", ts.secPath("sso"), ssoBody(testCertificate(t, -1, 90), kari.get(ts.secPath("sso")).obj(t)["version"]))
	if saved.code != 200 {
		t.Fatalf("sso: %d %s", saved.code, saved.body)
	}
	plan := ts.one(`SELECT id FROM plans WHERE key='starter'`)
	versions := func() string {
		return fmt.Sprint(ts.one(`SELECT SUM(version) FROM tenants`), ts.one(`SELECT SUM(version) FROM users`),
			ts.one(`SELECT SUM(version) FROM subscriptions`), ts.one(`SELECT SUM(version) FROM sso_connections`))
	}
	ids := []int64{nordlys, vestkyst}
	for _, c := range []struct {
		who          *client
		method, path string
		body         any
	}{
		{astrid, "PUT", overridePath("new-export-pipeline", "production", nordlys), map[string]any{"variation": "off", "note": "Hits a bug"}},
		{astrid, "POST", flag + "/bulk", map[string]any{"ids": ids, "variation": "on", "note": "Pilot", "comment": "Pilot customers"}},
		{astrid, "PUT", tenant("subscription/payment-sim"), map[string]any{"sim": "insufficientFunds"}},
		{astrid, "POST", "/api/tenants/bulk", map[string]any{"action": "addTag", "tag": "twice", "ids": ids}},
		{astrid, "POST", "/api/tenants/bulk", map[string]any{"action": "removeTag", "tag": "twice", "ids": ids}},
		{astrid, "POST", tenant("notes/resolve"), map[string]any{"noteId": note, "resolved": true}},
		{astrid, "POST", fmt.Sprintf("/api/plans/%d/move-subscriptions", plan), map[string]any{"confirm": "starter"}},
		{astrid, "POST", "/api/billing/run", map[string]any{}},
		{kari, "POST", tenant("members/bulk"), map[string]any{"action": "setRole", "roleId": 4, "ids": []int64{member}}},
		{kari, "POST", tenant("members/bulk"), map[string]any{"action": "deactivate", "ids": []int64{member}}},
		{kari, "DELETE", tenant(fmt.Sprintf("members/%d/sessions", emma)), nil},
		{kari, "PUT", "/api/profile", map[string]any{"name": "Kari the Second"}},
		{kari, "PUT", tenant("support-access"), map[string]any{"until": "7d"}},
		{kari, "PUT", tenant("support-access"), map[string]any{"until": "open"}},
		{kari, "PUT", tenant("support-access"), map[string]any{"until": "off"}},
		{kari, "POST", tenant(fmt.Sprintf("domains/%d/verify", domain)), map[string]any{}},
		{kari, "POST", tenant("sso/test"), map[string]any{}},
	} {
		what := fmt.Sprintf("%s %s %v", c.method, c.path, c.body)
		logged := ts.count("klar_audit")
		first := c.who.send(c.method, c.path, c.body)
		if first.code != 200 {
			t.Errorf("%s: %d %s", what, first.code, first.body)
			continue
		}
		once, seen := ts.count("klar_audit"), versions()
		if once == logged && !strings.HasSuffix(c.path, "move-subscriptions") && !strings.HasSuffix(c.path, "billing/run") {
			t.Errorf("%s: the first press wrote nothing in the log", what)
		}
		if r := c.who.send(c.method, c.path, c.body); r.code != 200 {
			t.Errorf("%s again: %d %s", what, r.code, r.body)
		}
		if n := ts.count("klar_audit"); n != once {
			t.Errorf("%s again: %d more rows in the log", what, n-once)
		}
		if v := versions(); v != seen {
			t.Errorf("%s again: the versions went from %s to %s", what, seen, v)
		}
	}
	// neither is on trial, so nobody got more days: what adds something tells nothing either when it added nothing
	logged := ts.count("klar_audit")
	if r := astrid.send("POST", "/api/tenants/extend-trials", map[string]any{"ids": ids, "days": 7, "reason": "A longer look"}); r.code != 200 || r.obj(t)["extended"] != float64(0) {
		t.Errorf("extend no trial: %d %s", r.code, r.body)
	}
	if n := ts.count("klar_audit"); n != logged {
		t.Errorf("extend no trial: %d rows in the log", n-logged)
	}
}

// An answer that holds a secret is given once: the same press asked again is told that it is done, and the
// secret is in no answer the server keeps (Ctx.NoReplay).
func TestASecretIsAnsweredOnce(t *testing.T) {
	ts := newTestServer(t)
	astrid, kari := ts.as("astrid@fjordbase.example"), ts.as("kari@nordlys.example")
	ola := ts.as("ola@nordlys.example")
	pending := ts.one(`SELECT MIN(id) FROM invitations WHERE tenant_id=? AND status='pending'`, ts.tenantID("nordlys"))
	for i, c := range []struct {
		who    *client
		path   string
		body   any
		status int
		secret string
	}{
		{kari, invPath(ts, ""), inviteBody([2]any{"once@nordlys.example", 3}), 201, "acceptLink"},
		{kari, invPath(ts, fmt.Sprintf("/%d/resend", pending)), map[string]any{}, 200, "acceptLink"},
		{astrid, "/api/tenants", newTenantBody(t, "fjellvik-once", "once@fjellvik.example"), 201, "acceptLink"},
		{ola, "/api/mfa/enrol", map[string]any{}, 200, "secret"},
	} {
		key := fmt.Sprintf("once-%d", i)
		first := c.who.send("POST", c.path, c.body, "Idempotency-Key", key)
		if first.code != c.status || !strings.Contains(string(first.body), `"`+c.secret+`"`) {
			t.Errorf("%s: %d %s", c.path, first.code, first.body)
			continue
		}
		logged := ts.count("klar_audit")
		again := c.who.send("POST", c.path, c.body, "Idempotency-Key", key)
		if again.code != 409 || again.problem(t).Code != "alreadyDone" || ts.count("klar_audit") != logged {
			t.Errorf("%s again: %d %s", c.path, again.code, again.body)
		}
	}
}
