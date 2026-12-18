package platform

import (
	"fmt"
	"strings"
	"testing"
)

func TestTenantAdminCrossTenantIsolationAndLastAdminGuard(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	_ = p.Mount(ledgerSpec())

	tA, _ := p.CreateTenant("alpha", "Alpha AS", TenantActive, "")
	tB, _ := p.CreateTenant("beta", "Beta AS", TenantActive, "")
	_ = p.EnableTenantApp(tA, "ledger", true)
	_ = p.EnableTenantApp(tB, "ledger", true)

	admA, _ := p.CreateUser("admin@alpha.test", "Admin A", "pass12345")
	admB, _ := p.CreateUser("admin@beta.test", "Admin B", "pass12345")
	userB, _ := p.CreateUser("user@beta.test", "User B", "pass12345")
	_ = p.AddMembership(tA, admA, "", "")
	_ = p.AddMembership(tB, admB, "", "")
	_ = p.AddMembership(tB, userB, "", "")

	roleAdmA, _ := p.CreateRole(tA, "*", "Admin", nil, nil, true)
	roleAdmB, _ := p.CreateRole(tB, "*", "Admin", nil, nil, true)
	roleUserB, _ := p.CreateRole(tB, "ledger", "Viewer", []string{"order.read"}, map[string]AccessScope{"order.read": ScopeOwn}, false)
	_ = p.AssignRole(tA, admA, roleAdmA)
	_ = p.AssignRole(tB, admB, roleAdmB)
	_ = p.AssignRole(tB, userB, roleUserB)

	cookiesA := doReq(t, p, "POST", "/api/session", map[string]any{"email": "admin@alpha.test", "password": "pass12345"}, nil, nil).Result().Cookies()
	cookiesB := doReq(t, p, "POST", "/api/session", map[string]any{"email": "admin@beta.test", "password": "pass12345"}, nil, nil).Result().Cookies()

	// Create resources in Tenant B
	gB := decodeMap(t, doReq(t, p, "POST", "/account-api/groups", map[string]any{"name": "Beta Team"}, cookiesB, nil))
	gBID := int64(gB["id"].(float64))
	kB := decodeMap(t, doReq(t, p, "POST", "/account-api/api-keys", map[string]any{"name": "Beta Key", "scopes": []string{"order.read"}}, cookiesB, nil))
	kBID := int64(kB["id"].(float64))
	revB := decodeMap(t, doReq(t, p, "POST", "/account-api/access-reviews", map[string]any{"title": "Q4 Review"}, cookiesB, nil))
	revBID := int64(revB["id"].(float64))

	// Tenant A admin attempting ANY action against Tenant B resources MUST get 404!
	crossChecks := []struct {
		method string
		path   string
		body   any
	}{
		{"POST", fmt.Sprintf("/account-api/users/%d/deactivate", userB), nil},
		{"POST", fmt.Sprintf("/account-api/users/%d/end-sessions", userB), nil},
		{"POST", fmt.Sprintf("/account-api/users/%d/reset-2fa", userB), nil},
		{"POST", fmt.Sprintf("/account-api/users/%d/roles", userB), map[string]any{"roleIds": []int64{roleAdmA}}},
		{"PATCH", fmt.Sprintf("/account-api/roles/%d", roleUserB), map[string]any{"name": "Hacked", "permissions": []string{"order.read"}}},
		{"DELETE", fmt.Sprintf("/account-api/roles/%d", roleUserB), nil},
		{"POST", fmt.Sprintf("/account-api/groups/%d/members", gBID), map[string]any{"userId": admA}},
		{"DELETE", fmt.Sprintf("/account-api/api-keys/%d", kBID), nil},
		{"POST", fmt.Sprintf("/account-api/access-reviews/%d/complete", revBID), nil},
	}
	for _, tc := range crossChecks {
		r := doReq(t, p, tc.method, tc.path, tc.body, cookiesA, nil)
		if r.Code != 404 {
			t.Errorf("cross-tenant %s %s: expected 404, got %d %s", tc.method, tc.path, r.Code, r.Body.String())
		}
	}

	// Last active admin guard in Tenant A: cannot deactivate self, strip own role, or delete admin role!
	if r := doReq(t, p, "POST", fmt.Sprintf("/account-api/users/%d/deactivate", admA), nil, cookiesA, nil); r.Code != 409 || decodeMap(t, r)["code"] != "lastAdmin" {
		t.Fatalf("expected 409 lastAdmin on deactivate, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "POST", fmt.Sprintf("/account-api/users/%d/roles", admA), map[string]any{"roleIds": []int64{}}, cookiesA, nil); r.Code != 409 {
		t.Fatalf("expected 409 lastAdmin on clearing roles, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "DELETE", fmt.Sprintf("/account-api/roles/%d", roleAdmA), nil, cookiesA, nil); r.Code != 409 {
		t.Fatalf("expected 409 lastAdmin on deleting admin role, got %d %s", r.Code, r.Body.String())
	}
}

func TestTenantAdminPrivilegeEscalationPrevention(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	_ = p.Mount(ledgerSpec())
	_ = p.Mount(helpdeskSpec())

	_ = p.UpsertPlan(Plan{Key: "ledger_only", Name: "Ledger Only", Apps: []string{"ledger"}})
	tid, _ := p.CreateTenant("esc", "Escalation Test", TenantActive, "ledger_only")
	_ = p.EnableTenantApp(tid, "ledger", true)
	_ = p.EnableTenantApp(tid, "helpdesk", true) // enabled on tenant, but NOT allowed by plan!

	// Create an Account-only admin who only holds order.read (ScopeTeam) in ledger!
	uid, _ := p.CreateUser("subadmin@esc.test", "Sub Admin", "pass12345")
	_ = p.AddMembership(tid, uid, "ops", "team1")
	accAdminRole, _ := p.CreateRole(tid, "account", "Account Admin", nil, nil, true)
	ledgerLimitedRole, _ := p.CreateRole(tid, "ledger", "Team Reader", []string{"order.read"}, map[string]AccessScope{"order.read": ScopeTeam}, false)
	_ = p.AssignRole(tid, uid, accAdminRole)
	_ = p.AssignRole(tid, uid, ledgerLimitedRole)

	cookies := doReq(t, p, "POST", "/api/session", map[string]any{"email": "subadmin@esc.test", "password": "pass12345"}, nil, nil).Result().Cookies()

	// 1. Undeclared permission -> 422!
	r := doReq(t, p, "POST", "/account-api/roles", map[string]any{
		"appName": "ledger", "name": "BadPerm", "permissions": []string{"order.nuke"},
	}, cookies, nil)
	if r.Code != 422 {
		t.Fatalf("expected 422 for undeclared permission, got %d %s", r.Code, r.Body.String())
	}

	// 2. App not included in plan -> 403 planLimitExceeded!
	r = doReq(t, p, "POST", "/account-api/roles", map[string]any{
		"appName": "helpdesk", "name": "Agent", "permissions": []string{"ticket.read"},
	}, cookies, nil)
	if r.Code != 403 || decodeMap(t, r)["code"] != "planLimitExceeded" {
		t.Fatalf("expected 403 planLimitExceeded, got %d %s", r.Code, r.Body.String())
	}

	// 3. Granting permission caller does NOT hold (order.delete) -> 403 privilegeEscalation!
	r = doReq(t, p, "POST", "/account-api/roles", map[string]any{
		"appName": "ledger", "name": "EscalatePerm", "permissions": []string{"order.read", "order.delete"},
		"scopes": map[string]any{"order.read": "own", "order.delete": "own"},
	}, cookies, nil)
	if r.Code != 403 || decodeMap(t, r)["code"] != "privilegeEscalation" {
		t.Fatalf("expected 403 privilegeEscalation on extra perm, got %d %s", r.Code, r.Body.String())
	}

	// 4. Granting WIDER scope than caller holds (ScopeAll > ScopeTeam) -> 403 privilegeEscalation!
	r = doReq(t, p, "POST", "/account-api/roles", map[string]any{
		"appName": "ledger", "name": "EscalateScope", "permissions": []string{"order.read"},
		"scopes": map[string]any{"order.read": "all"},
	}, cookies, nil)
	if r.Code != 403 || decodeMap(t, r)["code"] != "privilegeEscalation" {
		t.Fatalf("expected 403 privilegeEscalation on wider scope, got %d %s", r.Code, r.Body.String())
	}

	// 5. Role strictly within caller's permissions and scope (ScopeOwn <= ScopeTeam) -> 201!
	r = doReq(t, p, "POST", "/account-api/roles", map[string]any{
		"appName": "ledger", "name": "OwnReader", "permissions": []string{"order.read"},
		"scopes": map[string]any{"order.read": "own"},
	}, cookies, nil)
	if r.Code != 201 {
		t.Fatalf("expected 201 for valid bounded role, got %d %s", r.Code, r.Body.String())
	}
}

func TestTenantAdminFlowsAndMyAccount(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	_ = p.Mount(ledgerSpec())

	_ = p.UpsertPlan(Plan{Key: "pro", Name: "Pro", Limits: map[string]int64{"maxUsers": 10}, PriceMinor: 99900, Currency: "NOK"})
	tid, _ := p.CreateTenant("fjord", "Fjord AS", TenantActive, "pro")
	_ = p.EnableTenantApp(tid, "ledger", true)

	adminID, _ := p.CreateUser("admin@fjord.test", "Admin", "adminpass123")
	_ = p.AddMembership(tid, adminID, "hq", "core")
	admRole, _ := p.CreateRole(tid, "*", "Owner", nil, nil, true)
	readerRole, _ := p.CreateRole(tid, "ledger", "Reader", []string{"order.read"}, map[string]AccessScope{"order.read": ScopeAll}, false)
	writerRole, _ := p.CreateRole(tid, "ledger", "Writer", []string{"order.read", "order.write"}, map[string]AccessScope{"order.read": ScopeAll, "order.write": ScopeAll}, false)
	_ = p.AssignRole(tid, adminID, admRole)

	adminCookies := doReq(t, p, "POST", "/api/session", map[string]any{"email": "admin@fjord.test", "password": "adminpass123"}, nil, nil).Result().Cookies()

	// 1. Invite a new user & accept invitation
	invRec := doReq(t, p, "POST", "/account-api/invitations", map[string]any{
		"email": "nora@fjord.test", "roleIds": []int64{readerRole},
	}, adminCookies, nil)
	if invRec.Code != 201 {
		t.Fatalf("create invite: %d %s", invRec.Code, invRec.Body.String())
	}
	invToken := decodeMap(t, invRec)["token"].(string)

	accRec := doReq(t, p, "POST", "/account-api/invitations/accept", map[string]any{
		"token": invToken, "name": "Nora", "password": "norapassword1", "department": "sales", "team": "oslo",
	}, nil, nil)
	if accRec.Code != 200 {
		t.Fatalf("accept invite: %d %s", accRec.Code, accRec.Body.String())
	}

	// Nora signs in on 2 separate sessions
	noraS1 := doReq(t, p, "POST", "/api/session", map[string]any{"email": "nora@fjord.test", "password": "norapassword1"}, nil, nil).Result().Cookies()
	noraS2 := doReq(t, p, "POST", "/api/session", map[string]any{"email": "nora@fjord.test", "password": "norapassword1"}, nil, nil).Result().Cookies()

	// Nora changes password on S1 -> S2 MUST be immediately ended while S1 stays valid!
	pwRec := doReq(t, p, "POST", "/account-api/me/password", map[string]any{
		"currentPassword": "norapassword1", "newPassword": "newstrongpass99",
	}, noraS1, nil)
	if pwRec.Code != 200 || decodeMap(t, pwRec)["otherSessionsEnded"].(float64) != 1 {
		t.Fatalf("change password: %d %s", pwRec.Code, pwRec.Body.String())
	}
	if r := doReq(t, p, "GET", "/account-api/me/profile", nil, noraS2, nil); r.Code != 401 {
		t.Fatalf("expected other session S2 to be ended (401), got %d", r.Code)
	}
	if r := doReq(t, p, "GET", "/account-api/me/profile", nil, noraS1, nil); r.Code != 200 {
		t.Fatalf("expected current session S1 to stay valid, got %d", r.Code)
	}

	// 2. Nora requests Writer access via My Account -> Tenant admin approves -> Nora can write orders!
	reqRec := doReq(t, p, "POST", "/account-api/me/access-requests", map[string]any{
		"appName": "ledger", "roleId": writerRole, "reason": "Need to post invoices",
	}, noraS1, nil)
	if reqRec.Code != 201 {
		t.Fatalf("access request: %d %s", reqRec.Code, reqRec.Body.String())
	}
	arID := int64(decodeMap(t, reqRec)["id"].(float64))

	if r := doReq(t, p, "POST", "/apps/ledger/api/orders", map[string]any{"title": "Before approval"}, noraS1, nil); r.Code != 403 {
		t.Fatalf("expected 403 before writer approval, got %d", r.Code)
	}
	decRec := doReq(t, p, "POST", fmt.Sprintf("/account-api/access-requests/%d/decide", arID), map[string]any{"approve": true}, adminCookies, nil)
	if decRec.Code != 200 {
		t.Fatalf("decide access request: %d %s", decRec.Code, decRec.Body.String())
	}
	if r := doReq(t, p, "POST", "/apps/ledger/api/orders", map[string]any{"title": "Nora Invoice #1"}, noraS1, nil); r.Code != 201 {
		t.Fatalf("expected 201 after writer approval, got %d %s", r.Code, r.Body.String())
	}

	// 3. Tenant Security Policy require2FA blocks Nora until she enrolls & confirms TOTP!
	polRec := doReq(t, p, "PUT", "/account-api/security-policy", map[string]any{"require2FA": true}, adminCookies, nil)
	if polRec.Code != 200 {
		t.Fatalf("set security policy: %d", polRec.Code)
	}
	if r := doReq(t, p, "GET", "/apps/ledger/api/orders", nil, noraS1, nil); r.Code != 403 || decodeMap(t, r)["code"] != "secondFactorRequired" {
		t.Fatalf("expected 403 secondFactorRequired under require2FA policy, got %d %s", r.Code, r.Body.String())
	}
	setupRec := doReq(t, p, "POST", "/account-api/me/totp/setup", nil, noraS1, nil)
	noraSecret := decodeMap(t, setupRec)["secret"].(string)
	noraCode, _ := TOTPCode(noraSecret, clk.Now())
	if r := doReq(t, p, "POST", "/account-api/me/totp/confirm", map[string]any{"code": noraCode}, noraS1, nil); r.Code != 200 {
		t.Fatalf("nora confirm 2FA: %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "GET", "/apps/ledger/api/orders", nil, noraS1, nil); r.Code != 200 {
		t.Fatalf("expected 200 after Nora confirms 2FA, got %d %s", r.Code, r.Body.String())
	}

	// Admin also confirms 2FA to continue admin calls under require2FA policy
	aSetup := doReq(t, p, "POST", "/account-api/me/totp/setup", nil, adminCookies, nil)
	aCode, _ := TOTPCode(decodeMap(t, aSetup)["secret"].(string), clk.Now())
	_ = doReq(t, p, "POST", "/account-api/me/totp/confirm", map[string]any{"code": aCode}, adminCookies, nil)

	// 4. Tenant API key: plaintext returned once, works as Bearer token, fails after revoke!
	keyRec := doReq(t, p, "POST", "/account-api/api-keys", map[string]any{
		"name": "CI Sync", "scopes": []string{"order.read"}, "expiresInDays": 30,
	}, adminCookies, nil)
	if keyRec.Code != 201 {
		t.Fatalf("create api key: %d %s", keyRec.Code, keyRec.Body.String())
	}
	keyData := decodeMap(t, keyRec)
	keyPlain := keyData["key"].(string)
	keyID := int64(keyData["id"].(float64))

	// List never leaks plaintext or hash
	listKeys := doReq(t, p, "GET", "/account-api/api-keys", nil, adminCookies, nil)
	if strings.Contains(listKeys.Body.String(), keyPlain) {
		t.Fatal("API key list must never return plaintext key")
	}

	// Scoped Bearer key reads orders (200), cannot write orders (403)
	if r := doReq(t, p, "GET", "/apps/ledger/api/orders", nil, nil, map[string]string{"Authorization": "Bearer " + keyPlain}); r.Code != 200 {
		t.Fatalf("api key GET orders: %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "POST", "/apps/ledger/api/orders", map[string]any{"title": "Nope"}, nil, map[string]string{"Authorization": "Bearer " + keyPlain}); r.Code != 403 {
		t.Fatalf("api key POST orders should be 403, got %d", r.Code)
	}
	// Revoke key -> 401
	_ = doReq(t, p, "DELETE", fmt.Sprintf("/account-api/api-keys/%d", keyID), nil, adminCookies, nil)
	if r := doReq(t, p, "GET", "/apps/ledger/api/orders", nil, nil, map[string]string{"Authorization": "Bearer " + keyPlain}); r.Code != 401 {
		t.Fatalf("revoked api key should be 401, got %d", r.Code)
	}

	// 5. Access overview (JSON + CSV), periodic access reviews, audit CSV, and tenant data export!
	ovJSON := doReq(t, p, "GET", "/account-api/access-overview", nil, adminCookies, nil)
	if ovJSON.Code != 200 || decodeMap(t, ovJSON)["total"].(float64) < 2 {
		t.Fatalf("access overview: %d %s", ovJSON.Code, ovJSON.Body.String())
	}
	ovCSV := doReq(t, p, "GET", "/account-api/access-overview?format=csv", nil, adminCookies, nil)
	if ovCSV.Code != 200 || !strings.Contains(ovCSV.Body.String(), "nora@fjord.test") {
		t.Fatalf("access overview CSV: %d %s", ovCSV.Code, ovCSV.Body.String())
	}
	revCreate := doReq(t, p, "POST", "/account-api/access-reviews", map[string]any{"title": "2026 Annual Review"}, adminCookies, nil)
	if revCreate.Code != 201 {
		t.Fatalf("create access review: %d", revCreate.Code)
	}
	revID := int64(decodeMap(t, revCreate)["id"].(float64))
	if r := doReq(t, p, "POST", fmt.Sprintf("/account-api/access-reviews/%d/complete", revID), nil, adminCookies, nil); r.Code != 200 {
		t.Fatalf("complete access review: %d", r.Code)
	}

	audCSV := doReq(t, p, "GET", "/account-api/audit/export", nil, adminCookies, nil)
	if audCSV.Code != 200 || !strings.Contains(audCSV.Body.String(), "tenant.invite") {
		t.Fatalf("audit csv export: %d %s", audCSV.Code, audCSV.Body.String())
	}

	dataExp := doReq(t, p, "GET", "/account-api/data/export", nil, adminCookies, nil)
	if dataExp.Code != 200 {
		t.Fatalf("data export: %d %s", dataExp.Code, dataExp.Body.String())
	}
	dbs := decodeMap(t, dataExp)["databases"].(map[string]any)
	if dbs["ledger"].(map[string]any)["sqliteBase64"] == "" {
		t.Fatal("expected sqliteBase64 snapshot for ledger in tenant data export")
	}
}
