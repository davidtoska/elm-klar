package main

import (
	"crypto/ed25519"
	"strings"
	"testing"
	"time"
)

// testCertificate is a certificate valid from and to so many days from the test clock.
func testCertificate(t *testing.T, from, to int) string {
	text, err := seedCertificate(ed25519.NewKeyFromSeed(make([]byte, ed25519.SeedSize)), "idp.test.example", testNow.AddDate(0, 0, from), testNow.AddDate(0, 0, to))
	if err != nil {
		t.Fatal(err)
	}
	return text
}

func ssoBody(cert string, version any) map[string]any {
	return map[string]any{"entityId": "https://idp.test.example/metadata", "ssoUrl": "https://idp.test.example/sso", "certificatePem": cert, "version": version}
}

func wantCode(t *testing.T, r *result, status int, code, what string) {
	t.Helper()
	if r.code != status || (code != "" && r.obj(t)["code"] != code) {
		t.Errorf("%s: %d %s, want %d %s", what, r.code, r.body, status, code)
	}
}

func TestSsoSeedIsDeterministic(t *testing.T) {
	const rows = `SELECT * FROM sso_connections ORDER BY tenant_id`
	a, b := seedFresh(t, testToday, smallSeed), newTestServer(t)
	if a.count("sso_connections") != 3 || a.checksum(rows) != b.checksum(rows) {
		t.Errorf("%d connections, or two seeds gave different certificates", a.count("sso_connections"))
	}
	for slug, want := range map[string]string{"nordlys": "valid", "vestkyst": "expiring", "big-org": "expired"} {
		s, err := loadSso(b.store.db, b.tenantID(slug))
		if err != nil {
			t.Fatal(err)
		}
		cert, err := parseCertificate(s.Certificate)
		if err != nil {
			t.Fatal(err)
		}
		if got := certState(cert, testNow); got != want {
			t.Errorf("%s: %s, want %s", slug, got, want)
		}
	}
}

func TestSsoCertificateRules(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	path := ts.secPath("sso")
	first := kari.get(path).obj(t)
	if first["status"] != "active" || first["certificate"].(map[string]any)["state"] != "valid" || first["slug"] != "nordlys" {
		t.Fatalf("seeded connection: %v", first)
	}
	bad := kari.send("PUT", path, map[string]any{"entityId": "", "ssoUrl": "http://idp.example", "certificatePem": "-----BEGIN CERTIFICATE-----\nnope\n-----END CERTIFICATE-----", "version": first["version"]})
	if f := bad.obj(t)["fields"].(map[string]any); bad.code != 422 || f["entityId"] == nil || f["ssoUrl"] == nil || f["certificatePem"] == nil {
		t.Errorf("bad fields: %d %s", bad.code, bad.body)
	}
	version := first["version"]
	for _, x := range []struct {
		name            string
		from, to        int
		result, status  string
		state           string
		activate, wantC int
	}{
		{"valid", -10, 400, "passed", "tested", "valid", 1, 200},
		{"29 days left", -10, 29, "expiring", "tested", "expiring", 1, 200},
		{"expired yesterday", -400, -1, "expired", "draft", "expired", 1, 409},
		{"starts tomorrow", 1, 400, "notYetValid", "draft", "notYetValid", 1, 409},
	} {
		saved := kari.send("PUT", path, ssoBody(testCertificate(t, x.from, x.to), version))
		if saved.code != 200 {
			t.Fatalf("%s: save %d %s", x.name, saved.code, saved.body)
		}
		got := saved.obj(t)
		cert := got["certificate"].(map[string]any)
		if got["status"] != "draft" || got["lastTestAt"] != nil || cert["state"] != x.state || !strings.Contains(cert["subject"].(string), "idp.test.example") || len(cert["fingerprint"].(string)) != 95 {
			t.Errorf("%s: after the save %v", x.name, got)
		}
		tested := kari.send("POST", path+"/test", map[string]any{}).obj(t)
		if tested["lastTestResult"] != x.result || tested["status"] != x.status || tested["lastTestAt"] == nil {
			t.Errorf("%s: tested %v %v", x.name, tested["lastTestResult"], tested["status"])
		}
		on := kari.send("POST", path+"/activate", map[string]any{"active": true})
		if on.code != x.wantC {
			t.Errorf("%s: activate %d %s", x.name, on.code, on.body)
		}
		version = kari.get(path).obj(t)["version"]
	}
	wantCode(t, kari.send("PUT", path, ssoBody(testCertificate(t, -1, 90), 1)), 409, "conflict", "a stale version")
	// Reading needs security.read, changing sso.manage.
	emma, ola := ts.as("emma@nordlys.example"), ts.as("ola@nordlys.example")
	for who, c := range map[string]*client{"emma": emma, "ola": ola, "sindre": ts.as("sindre@fjordbase.example")} {
		wantCode(t, c.send("PUT", path, ssoBody(testCertificate(t, -1, 90), version)), 403, "forbidden", who+" saves")
		wantCode(t, c.send("POST", path+"/enforce", map[string]any{"enforced": true}), 403, "forbidden", who+" enforces")
	}
	wantCode(t, emma.get(path), 200, "", "emma reads")
}

func TestSsoEnforceNeedsTestAndDomain(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	path := ts.secPath("sso")
	version := kari.get(path).obj(t)["version"]
	if r := kari.send("PUT", path, ssoBody(testCertificate(t, -1, 90), version)); r.code != 200 {
		t.Fatalf("save: %d %s", r.code, r.body)
	}
	enforce := func(on bool) *result {
		return kari.send("POST", path+"/enforce", map[string]any{"enforced": on})
	}
	wantCode(t, kari.send("POST", path+"/activate", map[string]any{"active": true}), 409, "ssoNotTested", "activate a draft")
	wantCode(t, enforce(true), 409, "ssoNotActive", "enforce a draft")
	wantCode(t, kari.send("POST", path+"/test", map[string]any{}), 200, "", "test")
	wantCode(t, enforce(true), 409, "ssoNotActive", "enforce what is only tested")
	wantCode(t, kari.send("POST", path+"/activate", map[string]any{"active": true}), 200, "", "activate")
	if _, err := ts.store.db.Exec(`UPDATE domains SET status='failed' WHERE name='nordlys.example'`); err != nil {
		t.Fatal(err)
	}
	wantCode(t, enforce(true), 409, "ssoNeedsDomain", "no verified domain")
	domain := ts.one(`SELECT id FROM domains WHERE name='nordlys.example'`)
	if r := kari.send("POST", ts.secPath("domains/")+itoa(domain)+"/verify", map[string]any{}); r.obj(t)["status"] != "verified" {
		t.Fatalf("verify: %s", r.body)
	}
	if _, err := ts.store.db.Exec(`UPDATE users SET email='kari.gjest@annet.example' WHERE id=(SELECT MAX(id) FROM users WHERE tenant_id=? AND active=1 AND kind='member')`, ts.tenantID("nordlys")); err != nil {
		t.Fatal(err)
	}
	r := enforce(true)
	wantCode(t, r, 200, "", "enforce")
	out := r.obj(t)
	outside := out["outside"].(map[string]any)
	if out["enforced"] != true || outside["count"] != float64(1) || outside["members"].([]any)[0].(map[string]any)["email"] != "kari.gjest@annet.example" {
		t.Errorf("answer: %v", outside)
	}
	version, logged := ts.count("sso_connections"), ts.count("klar_audit")
	wantCode(t, enforce(true), 200, "", "twice")
	if ts.count("klar_audit") != logged || ts.count("sso_connections") != version {
		t.Error("the second press did something")
	}
	wantCode(t, kari.send("PUT", path, ssoBody(testCertificate(t, -1, 90), out["version"])), 409, "ssoEnforced", "edit while required")
	wantCode(t, kari.send("DELETE", ts.secPath("domains/")+itoa(domain), nil), 409, "ssoNeedsDomain", "remove the last verified domain")
	wantCode(t, enforce(false), 200, "", "relax")
	wantCode(t, kari.send("DELETE", ts.secPath("domains/")+itoa(domain), nil), 200, "", "remove the domain afterwards")
	wantCode(t, kari.send("POST", path+"/activate", map[string]any{"active": false}), 200, "", "deactivate")
	// An organisation with no connection has nothing to test.
	other := ts.one(`SELECT id FROM tenants WHERE slug='dunning-demo'`)
	astrid := ts.as("astrid@fjordbase.example")
	if got := astrid.get("/api/tenants/" + itoa(other) + "/sso").obj(t); got["status"] != "none" || got["version"] != float64(0) {
		t.Errorf("no connection: %v", got)
	}
	open := ts.tenantID("over-cap")
	wantCode(t, astrid.send("POST", "/api/tenants/"+itoa(open)+"/sso/test", map[string]any{}), 409, "ssoNotConfigured", "test nothing")
}

func TestSsoRequiredOnPasswordSignIn(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	password := func(email, pw string) *result {
		return ts.anon().send("POST", "/api/session", map[string]any{"email": email, "password": pw})
	}
	page := ts.anon().get("/api/sso/nordlys").obj(t)
	people := page["members"].([]any)
	if page["tenantName"] != "Nordlys Energi AS" || len(people) != 3 {
		t.Fatalf("the provider's page: %v", page)
	}
	wantCode(t, ts.anon().get("/api/sso/big-org"), 404, "notFound", "a draft connection")
	wantCode(t, ts.anon().get("/api/sso/nope"), 404, "notFound", "an unknown organisation")
	wantCode(t, password("emma@nordlys.example", "console-member-1"), 200, "", "not required yet")
	wantCode(t, kari.send("POST", ts.secPath("sso/enforce"), map[string]any{"enforced": true}), 200, "", "enforce")
	r := password("emma@nordlys.example", "console-member-1")
	wantCode(t, r, 409, "ssoRequired", "Emma's password")
	if cur := r.obj(t)["current"].(map[string]any); cur["slug"] != "nordlys" || len(r.cks) != 0 {
		t.Errorf("the offer: %v, cookies %v", cur, r.cks)
	}
	wantCode(t, password("emma@nordlys.example", "wrong"), 401, "badCredentials", "a wrong password says nothing about single sign-on")
	wantCode(t, password("kari@nordlys.example", "console-owner-1"), 200, "", "the Owner's own password")
	wantCode(t, password("sindre@fjordbase.example", "console-viewer-1"), 200, "", "staff")
	emma := ts.anon()
	emmaID := ts.one(`SELECT id FROM users WHERE email='emma@nordlys.example'`)
	in := emma.send("POST", "/api/sso/nordlys", map[string]any{"memberId": emmaID})
	if in.code != 200 || in.obj(t)["user"].(map[string]any)["name"] != "Emma Dahl" {
		t.Fatalf("sign in at the provider: %d %s", in.code, in.body)
	}
	wantCode(t, emma.get(ts.secPath("members")), 200, "", "the session works")
	if n := ts.one(`SELECT COUNT(*) FROM klar_audit WHERE action='auth.sso' AND user_id=?`, emmaID); n != 1 {
		t.Errorf("%d audit rows of the sign-in", n)
	}
	vestkyst := ts.one(`SELECT id FROM users WHERE tenant_id=? LIMIT 1`, ts.tenantID("vestkyst"))
	wantCode(t, ts.anon().send("POST", "/api/sso/nordlys", map[string]any{"memberId": vestkyst}), 422, "", "another organisation's member")
	// The certificate runs out: the provider stops, the Owner's password still works.
	ts.clockAt(testNow.Add(600 * 24 * time.Hour))
	wantCode(t, ts.anon().get("/api/sso/nordlys"), 409, "ssoCertificateExpired", "an expired certificate")
	wantCode(t, password("kari@nordlys.example", "console-owner-1"), 200, "", "the Owner gets in to replace it")
	// Without --demo the provider does not exist.
	cfg := testConfig(false)
	wantCode(t, newTestServerCfg(t, cfg).anon().get("/api/sso/nordlys"), 404, "", "no provider without --demo")
}
