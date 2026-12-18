package platform

import (
	"crypto/tls"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	_ "modernc.org/sqlite"
)

// =========================================================================
// C1 — Cross-Tenant Forced Invite Enrollment & Global 2FA Wipe
// =========================================================================

func TestSecurityC1_InviteEnrollmentAndGlobal2FAWipe(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	_ = p.Mount(ledgerSpec())

	_ = p.UpsertPlan(Plan{Key: "tiny", Name: "Tiny", Limits: map[string]int64{"maxUsers": 2}})
	tA, _ := p.CreateTenant("tenant-a", "Tenant A", TenantActive, "tiny")
	tB, _ := p.CreateTenant("tenant-b", "Tenant B", TenantActive, "")
	tSusp, _ := p.CreateTenant("tenant-s", "Suspended", TenantActive, "")
	_ = p.EnableTenantApp(tA, "ledger", true)
	_ = p.EnableTenantApp(tB, "ledger", true)

	// Set tenant B MinPasswordLength = 14
	_, _ = p.DB().Exec(`UPDATE platform_tenants SET security_policy_json='{"minPasswordLength":14}' WHERE id=?`, tB)

	admA, _ := p.CreateUser("adma@a.test", "Admin A", "adminpass123")
	admB, _ := p.CreateUser("admb@b.test", "Admin B", "adminpass123")
	victim, _ := p.CreateUser("victim@b.test", "Victim", "victimpass123")
	singleUser, _ := p.CreateUser("solo@a.test", "Solo", "solopass1234")
	inactiveUser, _ := p.CreateUser("inactive@a.test", "Inactive", "inactive1234")
	lockedUser, _ := p.CreateUser("locked@b.test", "Locked", "lockedpass123")

	_ = p.AddMembership(tA, admA, "", "")
	_ = p.AddMembership(tA, singleUser, "", "")
	_ = p.AddMembership(tA, inactiveUser, "", "")
	_, _ = p.DB().Exec(`UPDATE platform_memberships SET status='inactive' WHERE tenant_id=? AND user_id=?`, tA, inactiveUser)
	_ = p.AddMembership(tB, admB, "", "")
	_ = p.AddMembership(tB, victim, "", "")
	_ = p.AddMembership(tB, lockedUser, "", "")
	_, _ = p.DB().Exec(`UPDATE platform_users SET locked_at=? WHERE id=?`, stamp(clk.Now()), lockedUser)

	rAdmA, _ := p.CreateRole(tA, "*", "Admin", nil, nil, true)
	rAdmB, _ := p.CreateRole(tB, "*", "Admin", nil, nil, true)
	rAdmS, _ := p.CreateRole(tSusp, "*", "Admin", nil, nil, true)
	admS, _ := p.CreateUser("adms@s.test", "Admin S", "adminpass123")
	_ = p.AddMembership(tSusp, admS, "", "")
	_ = p.AssignRole(tA, admA, rAdmA)
	_ = p.AssignRole(tB, admB, rAdmB)
	_ = p.AssignRole(tSusp, admS, rAdmS)

	cAdmA := doReq(t, p, "POST", "/api/session", map[string]any{"email": "adma@a.test", "password": "adminpass123"}, nil, nil).Result().Cookies()
	cAdmB := doReq(t, p, "POST", "/api/session", map[string]any{"email": "admb@b.test", "password": "adminpass123"}, nil, nil).Result().Cookies()
	cAdmS := doReq(t, p, "POST", "/api/session", map[string]any{"email": "adms@s.test", "password": "adminpass123"}, nil, nil).Result().Cookies()

	// Enable TOTP on victim and solo user
	cVictim := doReq(t, p, "POST", "/api/session", map[string]any{"email": "victim@b.test", "password": "victimpass123"}, nil, nil).Result().Cookies()
	vSecret := decodeMap(t, doReq(t, p, "POST", "/account-api/me/totp/setup", nil, cVictim, nil))["secret"].(string)
	vCode, _ := TOTPCode(vSecret, clk.Now())
	if r := doReq(t, p, "POST", "/account-api/me/totp/confirm", map[string]any{"code": vCode}, cVictim, nil); r.Code != 200 {
		t.Fatalf("victim totp confirm: %d %s", r.Code, r.Body.String())
	}

	cSolo := doReq(t, p, "POST", "/api/session", map[string]any{"email": "solo@a.test", "password": "solopass1234"}, nil, nil).Result().Cookies()
	sSecret := decodeMap(t, doReq(t, p, "POST", "/account-api/me/totp/setup", nil, cSolo, nil))["secret"].(string)
	sCode, _ := TOTPCode(sSecret, clk.Now())
	if r := doReq(t, p, "POST", "/account-api/me/totp/confirm", map[string]any{"code": sCode}, cSolo, nil); r.Code != 200 {
		t.Fatalf("solo totp confirm: %d %s", r.Code, r.Body.String())
	}

	// 1. Suspended tenant invite cannot be accepted (409)
	invSusp := decodeMap(t, doReq(t, p, "POST", "/account-api/invitations", map[string]any{"email": "new@s.test"}, cAdmS, nil))["token"].(string)
	_ = p.TransitionTenant(tSusp, TenantSuspended, "system", 0, "sys", "overdue")
	if r := doReq(t, p, "POST", "/account-api/invitations/accept", map[string]any{"token": invSusp, "password": "strongpassword12"}, nil, nil); r.Code != 409 {
		t.Fatalf("expected 409 accepting invite for suspended tenant, got %d %s", r.Code, r.Body.String())
	}

	// 2. Tenant A has maxUsers=2 (admA + singleUser = 2 active). Adding a 3rd via pre-existing invite must hit 403 planLimitExceeded!
	// First drop limit to 3 to issue invite, then drop back to 2 before accept.
	_ = p.UpsertPlan(Plan{Key: "tiny", Name: "Tiny", Limits: map[string]int64{"maxUsers": 3}})
	invMax := decodeMap(t, doReq(t, p, "POST", "/account-api/invitations", map[string]any{"email": "third@a.test"}, cAdmA, nil))["token"].(string)
	_ = p.UpsertPlan(Plan{Key: "tiny", Name: "Tiny", Limits: map[string]int64{"maxUsers": 2}})
	if r := doReq(t, p, "POST", "/account-api/invitations/accept", map[string]any{"token": invMax, "password": "strongpassword12"}, nil, nil); r.Code != 403 || decodeMap(t, r)["code"] != "planLimitExceeded" {
		t.Fatalf("expected 403 planLimitExceeded on invite accept, got %d %s", r.Code, r.Body.String())
	}
	_ = p.UpsertPlan(Plan{Key: "tiny", Name: "Tiny", Limits: map[string]int64{"maxUsers": 10}})

	// 3. New user invite enforces Tenant B's MinPasswordLength (14)
	invNewB := decodeMap(t, doReq(t, p, "POST", "/account-api/invitations", map[string]any{"email": "fresh@b.test"}, cAdmB, nil))["token"].(string)
	if r := doReq(t, p, "POST", "/account-api/invitations/accept", map[string]any{"token": invNewB, "password": "short10chr"}, nil, nil); r.Code != 422 {
		t.Fatalf("expected 422 when password < tenant MinPasswordLength(14), got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "POST", "/account-api/invitations/accept", map[string]any{"token": invNewB, "password": "longenough14ch"}, nil, nil); r.Code != 200 {
		t.Fatalf("expected 200 with 14-char password, got %d %s", r.Code, r.Body.String())
	}

	// 4. Cross-tenant forced invite enrollment attack on existing user victim@b.test!
	invVictim := decodeMap(t, doReq(t, p, "POST", "/account-api/invitations", map[string]any{"email": "victim@b.test"}, cAdmA, nil))["token"].(string)

	// Unauthenticated accept -> 401!
	if r := doReq(t, p, "POST", "/account-api/invitations/accept", map[string]any{"token": invVictim}, nil, nil); r.Code != 401 {
		t.Fatalf("expected 401 on unauthenticated invite accept for existing user, got %d %s", r.Code, r.Body.String())
	}
	// Wrong user's cookie -> 401!
	if r := doReq(t, p, "POST", "/account-api/invitations/accept", map[string]any{"token": invVictim}, cAdmA, nil); r.Code != 401 {
		t.Fatalf("expected 401 when different user accepts victim's invite, got %d %s", r.Code, r.Body.String())
	}
	// Victim session WITHOUT 2FA verified -> 403 secondFactorRequired!
	cVictimNo2FA := doReq(t, p, "POST", "/api/session", map[string]any{"email": "victim@b.test", "password": "victimpass123"}, nil, nil).Result().Cookies()
	if r := doReq(t, p, "POST", "/account-api/invitations/accept", map[string]any{"token": invVictim}, cVictimNo2FA, nil); r.Code != 403 || decodeMap(t, r)["code"] != "secondFactorRequired" {
		t.Fatalf("expected 403 secondFactorRequired on unverified 2FA session, got %d %s", r.Code, r.Body.String())
	}
	// Wrong password attempts are throttled (5 -> 401, 6th -> 429)!
	for i := 0; i < 5; i++ {
		if r := doReq(t, p, "POST", "/account-api/invitations/accept", map[string]any{"token": invVictim, "password": "wrongpassword"}, nil, nil); r.Code != 401 {
			t.Fatalf("attempt %d: expected 401, got %d", i+1, r.Code)
		}
	}
	if r := doReq(t, p, "POST", "/account-api/invitations/accept", map[string]any{"token": invVictim, "password": "victimpass123"}, nil, nil); r.Code != 429 {
		t.Fatalf("expected 429 after 5 failed invite password attempts, got %d %s", r.Code, r.Body.String())
	}
	clk.Advance(2 * time.Minute)

	// Locked user cannot accept invite even with valid password!
	invLocked := decodeMap(t, doReq(t, p, "POST", "/account-api/invitations", map[string]any{"email": "locked@b.test"}, cAdmA, nil))["token"].(string)
	if r := doReq(t, p, "POST", "/account-api/invitations/accept", map[string]any{"token": invLocked, "password": "lockedpass123"}, nil, nil); r.Code != 403 {
		t.Fatalf("expected 403 for locked user accepting invite, got %d %s", r.Code, r.Body.String())
	}

	// Legitimate victim accepts with 2FA-verified cookie -> 200 (now belongs to both tA and tB)!
	if r := doReq(t, p, "POST", "/account-api/invitations/accept", map[string]any{"token": invVictim}, cVictim, nil); r.Code != 200 {
		t.Fatalf("expected 200 for authenticated 2FA victim accepting invite, got %d %s", r.Code, r.Body.String())
	}

	// 5. Tenant A admin tries to wipe 2FA of multi-tenant user victim -> 403 multiTenantUser!
	if r := doReq(t, p, "POST", fmt.Sprintf("/account-api/users/%d/reset-2fa", victim), nil, cAdmA, nil); r.Code != 403 || decodeMap(t, r)["code"] != "multiTenantUser" {
		t.Fatalf("expected 403 multiTenantUser on 2FA reset, got %d %s", r.Code, r.Body.String())
	}
	vUser, _ := p.loadUser(victim)
	if !vUser.TOTPEnabled {
		t.Fatal("victim's TOTP must remain enabled after refused multi-tenant reset")
	}

	// 6. Reset 2FA on inactive member -> 404!
	if r := doReq(t, p, "POST", fmt.Sprintf("/account-api/users/%d/reset-2fa", inactiveUser), nil, cAdmA, nil); r.Code != 404 {
		t.Fatalf("expected 404 resetting 2FA for inactive user, got %d %s", r.Code, r.Body.String())
	}

	// 7. Reset 2FA on single-tenant active user -> 200, TOTP cleared AND all active sessions deleted!
	if r := doReq(t, p, "POST", fmt.Sprintf("/account-api/users/%d/reset-2fa", singleUser), nil, cAdmA, nil); r.Code != 200 {
		t.Fatalf("expected 200 resetting 2FA for single-tenant user, got %d %s", r.Code, r.Body.String())
	}
	sUser, _ := p.loadUser(singleUser)
	if sUser.TOTPEnabled {
		t.Fatal("expected singleUser TOTP to be disabled")
	}
	if r := doReq(t, p, "GET", "/account-api/me/profile", nil, cSolo, nil); r.Code != 401 {
		t.Fatalf("expected singleUser active sessions to be invalidated on 2FA reset (401), got %d", r.Code)
	}
}

// =========================================================================
// C2 — Tenant Admin Privilege Escalation (All 6+ Vectors)
// =========================================================================

func TestSecurityC2_TenantAdminPrivilegeEscalationAllVectors(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	_ = p.Mount(ledgerSpec())
	_ = p.Mount(helpdeskSpec())

	_ = p.UpsertPlan(Plan{Key: "ledger_only", Name: "Ledger Only", Apps: []string{"ledger"}})
	tid, _ := p.CreateTenant("c2org", "C2 Org", TenantActive, "ledger_only")
	_ = p.EnableTenantApp(tid, "ledger", true)
	_ = p.EnableTenantApp(tid, "helpdesk", true) // enabled, NOT in plan

	ownerUID, _ := p.CreateUser("owner@c2.test", "Owner", "ownerpass123")
	subUID, _ := p.CreateUser("sub@c2.test", "SubAdmin", "subpass12345")
	empUID, _ := p.CreateUser("emp@c2.test", "Emp", "emppass12345")
	_ = p.AddMembership(tid, ownerUID, "hq", "core")
	_ = p.AddMembership(tid, subUID, "ops", "t1")
	_ = p.AddMembership(tid, empUID, "ops", "t1")

	wildRole, _ := p.CreateRole(tid, "*", "Wildcard Admin", nil, nil, true)
	accRole, _ := p.CreateRole(tid, "account", "Account Admin", nil, nil, true)
	teamReadRole, _ := p.CreateRole(tid, "ledger", "Team Read", []string{"order.read"}, map[string]AccessScope{"order.read": ScopeTeam}, false)
	allDelRole, _ := p.CreateRole(tid, "ledger", "Full Delete", []string{"order.read", "order.delete"}, map[string]AccessScope{"order.read": ScopeAll, "order.delete": ScopeAll}, false)
	helpRole, _ := p.CreateRole(tid, "helpdesk", "Agent", []string{"ticket.read"}, map[string]AccessScope{"ticket.read": ScopeAll}, false)

	_ = p.AssignRole(tid, ownerUID, wildRole)
	_ = p.AssignRole(tid, subUID, accRole)
	_ = p.AssignRole(tid, subUID, teamReadRole)

	cOwner := doReq(t, p, "POST", "/api/session", map[string]any{"email": "owner@c2.test", "password": "ownerpass123"}, nil, nil).Result().Cookies()
	cSub := doReq(t, p, "POST", "/api/session", map[string]any{"email": "sub@c2.test", "password": "subpass12345"}, nil, nil).Result().Cookies()
	cEmp := doReq(t, p, "POST", "/api/session", map[string]any{"email": "emp@c2.test", "password": "emppass12345"}, nil, nil).Result().Cookies()

	// Vector 1: scopes["*"] wildcard scope bypass in validateCustomRole -> 403!
	if r := doReq(t, p, "POST", "/account-api/roles", map[string]any{
		"appName":     "ledger",
		"name":        "WildScopeBypass",
		"permissions": []string{"order.read"},
		"scopes":      map[string]any{"*": "all"},
	}, cSub, nil); r.Code != 403 || decodeMap(t, r)["code"] != "privilegeEscalation" {
		t.Fatalf("Vector 1: expected 403 privilegeEscalation for scopes['*']='all', got %d %s", r.Code, r.Body.String())
	}

	// Vector 2: Invite with wildcard or higher role -> 403!
	for _, rid := range []int64{wildRole, allDelRole} {
		if r := doReq(t, p, "POST", "/account-api/invitations", map[string]any{
			"email": "puppet@c2.test", "roleIds": []int64{rid},
		}, cSub, nil); r.Code != 403 {
			t.Fatalf("Vector 2 (rid=%d): expected 403 on invite with escalated role, got %d %s", rid, r.Code, r.Body.String())
		}
	}

	// Vector 3: handleTenantGrantAppAccess with escalated role OR plan-blocked app -> 403!
	if r := doReq(t, p, "POST", "/account-api/apps/ledger/access", map[string]any{
		"userId": empUID, "roleIds": []int64{allDelRole},
	}, cSub, nil); r.Code != 403 {
		t.Fatalf("Vector 3a: expected 403 granting higher role via app access, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "POST", "/account-api/apps/helpdesk/access", map[string]any{
		"userId": empUID, "roleIds": []int64{helpRole},
	}, cOwner, nil); r.Code != 403 {
		t.Fatalf("Vector 3b: expected 403 granting access to plan-excluded app, got %d %s", r.Code, r.Body.String())
	}

	// Vector 4: Access request self-approval, app mismatch, and escalated role!
	// SubAdmin requests ledger access for self, then tries to self-approve -> 403!
	arSelf := int64(decodeMap(t, doReq(t, p, "POST", "/account-api/me/access-requests", map[string]any{
		"appName": "ledger", "roleId": teamReadRole, "reason": "self",
	}, cSub, nil))["id"].(float64))
	if r := doReq(t, p, "POST", fmt.Sprintf("/account-api/access-requests/%d/decide", arSelf), map[string]any{"approve": true}, cSub, nil); r.Code != 403 || decodeMap(t, r)["code"] != "selfApprovalForbidden" {
		t.Fatalf("Vector 4a: expected 403 selfApprovalForbidden, got %d %s", r.Code, r.Body.String())
	}
	// Emp requests ledger access; SubAdmin tries to approve with allDelRole (escalated) -> 403!
	arEmp := int64(decodeMap(t, doReq(t, p, "POST", "/account-api/me/access-requests", map[string]any{
		"appName": "ledger", "roleId": allDelRole, "reason": "want delete",
	}, cEmp, nil))["id"].(float64))
	if r := doReq(t, p, "POST", fmt.Sprintf("/account-api/access-requests/%d/decide", arEmp), map[string]any{"approve": true}, cSub, nil); r.Code != 403 {
		t.Fatalf("Vector 4b: expected 403 approving escalated role, got %d %s", r.Code, r.Body.String())
	}
	// Owner tries to approve ledger request with wildcard '*' role (app mismatch) -> 422!
	if r := doReq(t, p, "POST", fmt.Sprintf("/account-api/access-requests/%d/decide", arEmp), map[string]any{"approve": true, "roleId": wildRole}, cOwner, nil); r.Code != 422 {
		t.Fatalf("Vector 4c: expected 422 on role.app_name != req.app_name, got %d %s", r.Code, r.Body.String())
	}

	// Vector 5: SubAdmin tries to delete or modify wildcard '*' or higher role -> 403!
	if r := doReq(t, p, "DELETE", fmt.Sprintf("/account-api/roles/%d", wildRole), nil, cSub, nil); r.Code != 403 {
		t.Fatalf("Vector 5a: expected 403 deleting wildcard role, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "DELETE", fmt.Sprintf("/account-api/roles/%d", allDelRole), nil, cSub, nil); r.Code != 403 {
		t.Fatalf("Vector 5b: expected 403 deleting higher role, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "PATCH", fmt.Sprintf("/account-api/roles/%d", allDelRole), map[string]any{
		"name": "Hijacked", "permissions": []string{"order.read"}, "scopes": map[string]any{"order.read": "own"},
	}, cSub, nil); r.Code != 403 {
		t.Fatalf("Vector 5c: expected 403 modifying higher role, got %d %s", r.Code, r.Body.String())
	}

	// Vector 6: SubAdmin tries to add self/emp to a group that holds wildcard or allDelRole -> 403!
	gAdmin := int64(decodeMap(t, doReq(t, p, "POST", "/account-api/groups", map[string]any{"name": "Admins"}, cOwner, nil))["id"].(float64))
	if r := doReq(t, p, "POST", fmt.Sprintf("/account-api/groups/%d/roles", gAdmin), map[string]any{"roleId": wildRole}, cOwner, nil); r.Code != 200 {
		t.Fatalf("owner add role to group: %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "POST", fmt.Sprintf("/account-api/groups/%d/members", gAdmin), map[string]any{"userId": subUID}, cSub, nil); r.Code != 403 {
		t.Fatalf("Vector 6: expected 403 adding member to group with higher role, got %d %s", r.Code, r.Body.String())
	}

	// Vector 7: Tenant API key privilege escalation!
	// Empty scopes -> 422
	if r := doReq(t, p, "POST", "/account-api/api-keys", map[string]any{"name": "Empty", "scopes": []string{}}, cOwner, nil); r.Code != 422 {
		t.Fatalf("Vector 7a: expected 422 on empty tenant API key scopes, got %d %s", r.Code, r.Body.String())
	}
	// Wildcard '*' by non-wildcard sub-admin -> 403
	if r := doReq(t, p, "POST", "/account-api/api-keys", map[string]any{"name": "Wild", "scopes": []string{"*"}}, cSub, nil); r.Code != 403 {
		t.Fatalf("Vector 7b: expected 403 on '*' tenant API key by sub-admin, got %d %s", r.Code, r.Body.String())
	}
	// 'order.read' by sub-admin who only holds ScopeTeam (< ScopeAll) -> 403
	if r := doReq(t, p, "POST", "/account-api/api-keys", map[string]any{"name": "ScopeEsc", "scopes": []string{"order.read"}}, cSub, nil); r.Code != 403 {
		t.Fatalf("Vector 7c: expected 403 on tenant API key when caller has ScopeTeam < ScopeAll, got %d %s", r.Code, r.Body.String())
	}
	// 'ticket.read' for plan-excluded app -> 403 even for owner
	if r := doReq(t, p, "POST", "/account-api/api-keys", map[string]any{"name": "NoPlan", "scopes": []string{"ticket.read"}}, cOwner, nil); r.Code != 403 {
		t.Fatalf("Vector 7d: expected 403 on tenant API key for plan-excluded app, got %d %s", r.Code, r.Body.String())
	}
}

// =========================================================================
// C3 — Personal API Keys Fail Closed & No Cross-App HasAppAccess Leak
// =========================================================================

func TestSecurityC3_PersonalAPIKeyFailClosedAndNoCrossAppLeak(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	_ = p.Mount(ledgerSpec())
	_ = p.Mount(helpdeskSpec())

	tid, _ := p.CreateTenant("c3org", "C3 Org", TenantActive, "")
	_ = p.EnableTenantApp(tid, "ledger", true)
	_ = p.EnableTenantApp(tid, "helpdesk", true)

	uid, _ := p.CreateUser("u@c3.test", "User", "password1234")
	_ = p.AddMembership(tid, uid, "", "")
	rL, _ := p.CreateRole(tid, "ledger", "L", []string{"order.read"}, map[string]AccessScope{"order.read": ScopeAll}, false)
	rH, _ := p.CreateRole(tid, "helpdesk", "H", []string{"ticket.read"}, map[string]AccessScope{"ticket.read": ScopeAll}, false)
	_ = p.AssignRole(tid, uid, rL)
	_ = p.AssignRole(tid, uid, rH)

	cookies := doReq(t, p, "POST", "/api/session", map[string]any{"email": "u@c3.test", "password": "password1234"}, nil, nil).Result().Cookies()

	// 1. Empty scopes rejected at creation (422)
	if r := doReq(t, p, "POST", "/account-api/me/api-keys", map[string]any{"name": "Empty", "scopes": []string{}}, cookies, nil); r.Code != 422 {
		t.Fatalf("expected 422 on empty personal API key scopes, got %d %s", r.Code, r.Body.String())
	}

	// 2. Legacy/corrupt DB row with empty scopes_json='[]' MUST fail closed (403)!
	emptyPlain, emptyPrefix, emptyHash := newAPIKey()
	_, err = p.DB().Exec(`INSERT INTO platform_api_keys(tenant_id, user_id, name, prefix, key_hash, scopes_json, created_at) VALUES(?, ?, 'LegacyEmpty', ?, ?, '[]', ?)`,
		tid, uid, emptyPrefix, emptyHash, stamp(clk.Now()))
	if err != nil {
		t.Fatal(err)
	}
	if r := doReq(t, p, "GET", "/apps/ledger/api/orders", nil, nil, map[string]string{"Authorization": "Bearer " + emptyPlain}); r.Code != 403 {
		t.Fatalf("expected empty-scope personal API key to fail closed (403), got %d %s", r.Code, r.Body.String())
	}

	// 3. Personal API key scoped ONLY to ledger's order.read works on ledger (200) and fails on helpdesk (403 appAccessDenied)!
	kRec := doReq(t, p, "POST", "/account-api/me/api-keys", map[string]any{"name": "LedgerOnly", "scopes": []string{"order.read"}}, cookies, nil)
	if kRec.Code != 201 {
		t.Fatalf("create personal key: %d %s", kRec.Code, kRec.Body.String())
	}
	ledgerKey := decodeMap(t, kRec)["key"].(string)

	if r := doReq(t, p, "GET", "/apps/ledger/api/orders", nil, nil, map[string]string{"Authorization": "Bearer " + ledgerKey}); r.Code != 200 {
		t.Fatalf("expected 200 on ledger with order.read key, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "GET", "/apps/helpdesk/api/tickets", nil, nil, map[string]string{"Authorization": "Bearer " + ledgerKey}); r.Code != 403 || decodeMap(t, r)["code"] != "appAccessDenied" {
		t.Fatalf("expected 403 appAccessDenied on helpdesk with ledger-only key, got %d %s", r.Code, r.Body.String())
	}
}

// =========================================================================
// C4 — Rate Limiting / Throttling & Audit on TOTP Endpoints
// =========================================================================

func TestSecurityC4_TOTPThrottlingAndAudit(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()

	tid, _ := p.CreateTenant("c4org", "C4 Org", TenantActive, "")
	u1, _ := p.CreateUser("u1@c4.test", "U1", "pass12345678")
	u2, _ := p.CreateUser("u2@c4.test", "U2", "pass12345678")
	_ = p.AddMembership(tid, u1, "", "")
	_ = p.AddMembership(tid, u2, "", "")
	_, _ = p.CreateStaff("s@c4.test", "Staff", "staffpass1234", "owner")

	// 1. /account-api/me/totp/confirm throttle & audit
	cU1 := doReq(t, p, "POST", "/api/session", map[string]any{"email": "u1@c4.test", "password": "pass12345678"}, nil, nil).Result().Cookies()
	sec1 := decodeMap(t, doReq(t, p, "POST", "/account-api/me/totp/setup", nil, cU1, nil))["secret"].(string)
	for i := 0; i < 5; i++ {
		if r := doReq(t, p, "POST", "/account-api/me/totp/confirm", map[string]any{"code": "000000"}, cU1, nil); r.Code != 401 {
			t.Fatalf("me/totp/confirm fail %d: expected 401, got %d", i+1, r.Code)
		}
	}
	validCode1, _ := TOTPCode(sec1, clk.Now())
	if r := doReq(t, p, "POST", "/account-api/me/totp/confirm", map[string]any{"code": validCode1}, cU1, nil); r.Code != 429 || decodeMap(t, r)["code"] != "tooManyRequests" {
		t.Fatalf("expected 429 tooManyRequests on 6th me/totp/confirm, got %d %s", r.Code, r.Body.String())
	}

	// 2. /api/session/totp throttle & audit
	cU2 := doReq(t, p, "POST", "/api/session", map[string]any{"email": "u2@c4.test", "password": "pass12345678"}, nil, nil).Result().Cookies()
	sec2 := decodeMap(t, doReq(t, p, "POST", "/account-api/me/totp/setup", nil, cU2, nil))["secret"].(string)
	code2, _ := TOTPCode(sec2, clk.Now())
	if r := doReq(t, p, "POST", "/account-api/me/totp/confirm", map[string]any{"code": code2}, cU2, nil); r.Code != 200 {
		t.Fatalf("setup u2 totp: %d", r.Code)
	}
	cU2Fresh := doReq(t, p, "POST", "/api/session", map[string]any{"email": "u2@c4.test", "password": "pass12345678"}, nil, nil).Result().Cookies()
	for i := 0; i < 5; i++ {
		if r := doReq(t, p, "POST", "/api/session/totp", map[string]any{"code": "999999"}, cU2Fresh, nil); r.Code != 401 {
			t.Fatalf("session/totp fail %d: expected 401, got %d", i+1, r.Code)
		}
	}
	if r := doReq(t, p, "POST", "/api/session/totp", map[string]any{"code": "999999"}, cU2Fresh, nil); r.Code != 429 || decodeMap(t, r)["code"] != "tooManyRequests" {
		t.Fatalf("expected 429 tooManyRequests on 6th session/totp, got %d %s", r.Code, r.Body.String())
	}

	// 3. /platform-api/totp/confirm throttle & audit
	cStaff := doReq(t, p, "POST", "/platform-api/session", map[string]any{"email": "s@c4.test", "password": "staffpass1234"}, nil, nil).Result().Cookies()
	sSec := decodeMap(t, doReq(t, p, "POST", "/platform-api/totp/setup", nil, cStaff, nil))["secret"].(string)
	for i := 0; i < 5; i++ {
		if r := doReq(t, p, "POST", "/platform-api/totp/confirm", map[string]any{"code": "111111"}, cStaff, nil); r.Code != 401 {
			t.Fatalf("staff/totp/confirm fail %d: expected 401, got %d", i+1, r.Code)
		}
	}
	sValid, _ := TOTPCode(sSec, clk.Now())
	if r := doReq(t, p, "POST", "/platform-api/totp/confirm", map[string]any{"code": sValid}, cStaff, nil); r.Code != 429 || decodeMap(t, r)["code"] != "tooManyRequests" {
		t.Fatalf("expected 429 tooManyRequests on 6th staff/totp/confirm, got %d %s", r.Code, r.Body.String())
	}

	// Verify immutable audit entries were recorded for failed user & staff TOTP attempts
	var userFails, staffFails int
	_ = p.DB().QueryRow(`SELECT COUNT(*) FROM platform_audit WHERE action='auth.totp_failed'`).Scan(&userFails)
	_ = p.DB().QueryRow(`SELECT COUNT(*) FROM platform_audit WHERE action='staff.totp_failed'`).Scan(&staffFails)
	if userFails != 10 || staffFails != 5 {
		t.Fatalf("expected 10 auth.totp_failed and 5 staff.totp_failed audit rows, got %d and %d", userFails, staffFails)
	}

	// After 5m+1s throttle clears and valid staff code succeeds!
	clk.Advance(5*time.Minute + time.Second)
	sValidAfter, _ := TOTPCode(sSec, clk.Now())
	if r := doReq(t, p, "POST", "/platform-api/totp/confirm", map[string]any{"code": sValidAfter}, cStaff, nil); r.Code != 200 {
		t.Fatalf("expected 200 after 5m cooldown, got %d %s", r.Code, r.Body.String())
	}
}

// =========================================================================
// C5 — Platform Staff Privilege Escalation & Dual-Approval Integrity
// =========================================================================

func TestSecurityC5_StaffPrivilegeEscalationAndCeiling(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()

	t1, _ := p.CreateTenant("t1", "T1", TenantActive, "")
	t2, _ := p.CreateTenant("t2", "T2", TenantActive, "")

	ownerID, _ := p.CreateStaff("owner@c5.test", "Owner", "ownerpassword12", "owner")
	cOwner, _ := signInStaffWith2FA(t, p, clk, "owner@c5.test", "ownerpassword12")

	// Create a scoped sub-manager: role="read", customPermissions=["staff.manage"], scopedTenants=[t1], scopedApps=["ledger"]
	subRec := doReq(t, p, "POST", "/platform-api/staff", map[string]any{
		"email":             "submgr@c5.test",
		"name":              "Sub Manager",
		"password":          "submgrpassword12",
		"role":              "read",
		"customPermissions": []string{"staff.manage"},
		"scopedTenants":     []int64{t1},
		"scopedApps":        []string{"ledger"},
	}, cOwner, nil)
	if subRec.Code != 201 {
		t.Fatalf("create submgr: %d %s", subRec.Code, subRec.Body.String())
	}
	subID := int64(decodeMap(t, subRec)["id"].(float64))
	cSub, _ := signInStaffWith2FA(t, p, clk, "submgr@c5.test", "submgrpassword12")

	// Also give submgr a TEMPORARY grant for database.restore (should NOT count toward permanent ceiling!)
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/staff/%d/grants", subID), map[string]any{
		"permission": "database.restore", "tenantId": t1, "reason": "temp", "durationMinutes": 60,
	}, cOwner, nil); r.Code != 201 {
		t.Fatalf("temp grant: %d %s", r.Code, r.Body.String())
	}

	// Create a valid peer within submgr's scope
	peerRec := doReq(t, p, "POST", "/platform-api/staff", map[string]any{
		"email":         "peer@c5.test",
		"name":          "Peer",
		"password":      "peerpassword1234",
		"role":          "read",
		"scopedTenants": []int64{t1},
		"scopedApps":    []string{"ledger"},
	}, cSub, nil)
	if peerRec.Code != 201 {
		t.Fatalf("create valid peer: %d %s", peerRec.Code, peerRec.Body.String())
	}
	peerID := int64(decodeMap(t, peerRec)["id"].(float64))

	// 1. Short password (< 12 chars) rejected with 422
	if r := doReq(t, p, "POST", "/platform-api/staff", map[string]any{
		"email": "weak@c5.test", "name": "Weak", "password": "short11char", "role": "read",
	}, cOwner, nil); r.Code != 422 {
		t.Fatalf("expected 422 for staff password < 12 chars, got %d %s", r.Code, r.Body.String())
	}

	// 2. Self-modification and self-grant forbidden (403)
	if r := doReq(t, p, "PATCH", fmt.Sprintf("/platform-api/staff/%d", subID), map[string]any{
		"role": "owner", "reason": "promote self",
	}, cSub, nil); r.Code != 403 || decodeMap(t, r)["code"] != "selfModificationForbidden" {
		t.Fatalf("expected 403 selfModificationForbidden, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/staff/%d/grants", subID), map[string]any{
		"permission": "tenant.read", "tenantId": t1, "reason": "self", "durationMinutes": 30,
	}, cSub, nil); r.Code != 403 || decodeMap(t, r)["code"] != "selfGrantForbidden" {
		t.Fatalf("expected 403 selfGrantForbidden, got %d %s", r.Code, r.Body.String())
	}

	// 3. Cannot create owner, cannot assign temp-granted permission, cannot widen tenant/app scope!
	badCreates := []map[string]any{
		{"email": "e1@c5.test", "name": "E1", "password": "validpassword123", "role": "owner", "scopedTenants": []int64{t1}, "scopedApps": []string{"ledger"}},
		{"email": "e2@c5.test", "name": "E2", "password": "validpassword123", "role": "read", "customPermissions": []string{"database.restore"}, "scopedTenants": []int64{t1}, "scopedApps": []string{"ledger"}},
		{"email": "e3@c5.test", "name": "E3", "password": "validpassword123", "role": "read", "scopedTenants": []int64{}, "scopedApps": []string{"ledger"}},
		{"email": "e4@c5.test", "name": "E4", "password": "validpassword123", "role": "read", "scopedTenants": []int64{t1, t2}, "scopedApps": []string{"ledger"}},
		{"email": "e5@c5.test", "name": "E5", "password": "validpassword123", "role": "read", "scopedTenants": []int64{t1}, "scopedApps": []string{"helpdesk"}},
	}
	for i, body := range badCreates {
		if r := doReq(t, p, "POST", "/platform-api/staff", body, cSub, nil); r.Code != 403 {
			t.Fatalf("badCreate[%d]: expected 403 privilegeEscalation, got %d %s", i, r.Code, r.Body.String())
		}
	}

	// 4. Cannot update peer to owner or widen scope; cannot modify/deactivate owner!
	if r := doReq(t, p, "PATCH", fmt.Sprintf("/platform-api/staff/%d", peerID), map[string]any{
		"role": "owner", "reason": "esc",
	}, cSub, nil); r.Code != 403 {
		t.Fatalf("expected 403 promoting peer to owner, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "PATCH", fmt.Sprintf("/platform-api/staff/%d", peerID), map[string]any{
		"scopedTenants": []int64{}, "reason": "widen",
	}, cSub, nil); r.Code != 403 {
		t.Fatalf("expected 403 widening peer tenant scope, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/staff/%d/deactivate", ownerID), map[string]any{"reason": "coup"}, cSub, nil); r.Code != 403 {
		t.Fatalf("expected 403 submgr deactivating owner, got %d %s", r.Code, r.Body.String())
	}

	// 5. Grant ceiling & duration cap (1..1440)
	// Cannot grant temp-only permission database.restore -> 403
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/staff/%d/grants", peerID), map[string]any{
		"permission": "database.restore", "tenantId": t1, "reason": "esc", "durationMinutes": 60,
	}, cSub, nil); r.Code != 403 {
		t.Fatalf("expected 403 granting non-permanent perm, got %d %s", r.Code, r.Body.String())
	}
	// Cannot grant unscoped or out-of-scope tenant when caller is tenant-scoped -> 403
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/staff/%d/grants", peerID), map[string]any{
		"permission": "tenant.read", "reason": "unscoped", "durationMinutes": 60,
	}, cSub, nil); r.Code != 403 {
		t.Fatalf("expected 403 unscoped grant by tenant-scoped caller, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/staff/%d/grants", peerID), map[string]any{
		"permission": "tenant.read", "tenantId": t2, "reason": "other", "durationMinutes": 60,
	}, cSub, nil); r.Code != 403 {
		t.Fatalf("expected 403 out-of-scope tenant grant, got %d %s", r.Code, r.Body.String())
	}
	// Duration > 1440 rejected with 422
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/staff/%d/grants", peerID), map[string]any{
		"permission": "tenant.read", "tenantId": t1, "reason": "too long", "durationMinutes": 1441,
	}, cOwner, nil); r.Code != 422 {
		t.Fatalf("expected 422 for durationMinutes > 1440, got %d %s", r.Code, r.Body.String())
	}
}

// =========================================================================
// H1, H2, H3 — Staff Scoping, Tenant-Scoped Grant Gate, Support Consent
// =========================================================================

func TestSecurityH1H2H3_StaffScopingGrantsAndSupportConsent(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	_ = p.Mount(ledgerSpec())
	_ = p.Mount(helpdeskSpec())

	t1, _ := p.CreateTenant("t1", "Tenant One", TenantActive, "")
	t2, _ := p.CreateTenant("t2", "Tenant Two", TenantActive, "")
	_, _ = p.DB().Exec(`UPDATE platform_tenants SET settings_json='{"secret":"s1"}', security_policy_json='{"require2FA":true}' WHERE id=?`, t1)
	_ = p.EnableTenantApp(t1, "ledger", true)
	_ = p.EnableTenantApp(t1, "helpdesk", true)
	_ = p.EnableTenantApp(t2, "ledger", true)

	u1, _ := p.CreateUser("u1@t1.test", "U1", "pass12345678")
	u2, _ := p.CreateUser("u2@t2.test", "U2", "pass12345678")
	uBoth, _ := p.CreateUser("both@t.test", "Both", "pass12345678")
	_ = p.AddMembership(t1, u1, "", "")
	_ = p.AddMembership(t2, u2, "", "")
	_ = p.AddMembership(t1, uBoth, "", "")
	_ = p.AddMembership(t2, uBoth, "", "")
	rAdm1, _ := p.CreateRole(t1, "*", "Admin", nil, nil, true)
	_ = p.AssignRole(t1, u1, rAdm1)

	_, _ = p.CreateStaff("owner@h.test", "Owner", "ownerpassword12", "owner")
	cOwner, _ := signInStaffWith2FA(t, p, clk, "owner@h.test", "ownerpassword12")

	// Create scoped ops/support staff restricted to tenant t1 and app ledger
	scopedRec := doReq(t, p, "POST", "/platform-api/staff", map[string]any{
		"email":             "scoped@h.test",
		"name":              "Scoped",
		"password":          "scopedpassword12",
		"role":              "operations",
		"customPermissions": []string{"user.lock", "support.view"},
		"scopedTenants":     []int64{t1},
		"scopedApps":        []string{"ledger"},
	}, cOwner, nil)
	if scopedRec.Code != 201 {
		t.Fatalf("create scoped staff: %d %s", scopedRec.Code, scopedRec.Body.String())
	}
	cScoped, _ := signInStaffWith2FA(t, p, clk, "scoped@h.test", "scopedpassword12")

	// H1: Flag upsert/override scoping & ValidateAppName
	if r := doReq(t, p, "PUT", "/platform-api/flags/ledger/f1", map[string]any{"rolloutPct": 10}, cScoped, nil); r.Code != 403 {
		t.Fatalf("H1: expected 403 global flag upsert by tenant-scoped staff, got %d %s", r.Code, r.Body.String())
	}
	// Owner creates flags for ledger & helpdesk
	_ = doReq(t, p, "PUT", "/platform-api/flags/ledger/f1", map[string]any{"rolloutPct": 10}, cOwner, nil)
	_ = doReq(t, p, "PUT", "/platform-api/flags/helpdesk/f2", map[string]any{"rolloutPct": 10}, cOwner, nil)
	// Scoped staff can override ledger on t1 (200), NOT t2 (403), NOT helpdesk on t1 (403), NOT invalid app (404)!
	if r := doReq(t, p, "PUT", fmt.Sprintf("/platform-api/flags/ledger/f1/overrides/%d", t1), map[string]any{"enabled": true}, cScoped, nil); r.Code != 200 {
		t.Fatalf("H1: expected 200 override in-scope, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "PUT", fmt.Sprintf("/platform-api/flags/ledger/f1/overrides/%d", t2), map[string]any{"enabled": true}, cScoped, nil); r.Code != 403 {
		t.Fatalf("H1: expected 403 override out-of-scope tenant, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "PUT", fmt.Sprintf("/platform-api/flags/helpdesk/f2/overrides/%d", t1), map[string]any{"enabled": true}, cScoped, nil); r.Code != 403 {
		t.Fatalf("H1: expected 403 override out-of-scope app, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "PUT", fmt.Sprintf("/platform-api/flags/BAD_APP/f1/overrides/%d", t1), map[string]any{"enabled": true}, cOwner, nil); r.Code != 404 {
		t.Fatalf("H1: expected 404 invalid app on flag override, got %d", r.Code)
	}

	// H1: Tenant create blocked for tenant-scoped staff (403)
	if r := doReq(t, p, "POST", "/platform-api/tenants", map[string]any{"slug": "new-t", "name": "New"}, cScoped, nil); r.Code != 403 {
		t.Fatalf("H1: expected 403 tenant create by tenant-scoped staff, got %d %s", r.Code, r.Body.String())
	}

	// H1: Support inspect blocked for out-of-scope tenant (403)
	if r := doReq(t, p, "GET", fmt.Sprintf("/platform-api/support/tenants/%d", t2), nil, cScoped, nil); r.Code != 403 {
		t.Fatalf("H1: expected 403 support inspect on out-of-scope tenant, got %d", r.Code)
	}

	// H1: List endpoints filtered by ScopedTenants and ScopedApps
	ov := decodeMap(t, doReq(t, p, "GET", "/platform-api/overview", nil, cScoped, nil))
	if int(ov["tenantsByState"].(map[string]any)["active"].(float64)) != 1 || int(ov["mountedApps"].(float64)) != 1 {
		t.Fatalf("H1: overview leaked out-of-scope counts: %+v", ov)
	}
	usersList := decodeMap(t, doReq(t, p, "GET", "/platform-api/users", nil, cScoped, nil))["items"].([]any)
	for _, item := range usersList {
		if int64(item.(map[string]any)["id"].(float64)) == u2 {
			t.Fatal("H1: scoped staff saw out-of-scope user u2")
		}
	}
	dbsList := decodeMap(t, doReq(t, p, "GET", "/platform-api/databases", nil, cScoped, nil))["items"].([]any)
	if len(dbsList) != 1 || dbsList[0].(map[string]any)["appName"] != "ledger" || int64(dbsList[0].(map[string]any)["tenantId"].(float64)) != t1 {
		t.Fatalf("H1: databases list leaked out-of-scope dbs: %+v", dbsList)
	}

	// H1: user.lock / unlock / end-sessions scoped to users exclusively in ScopedTenants
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/users/%d/lock", u2), map[string]any{"reason": "bad"}, cScoped, nil); r.Code != 403 {
		t.Fatalf("H1: expected 403 locking out-of-scope user u2, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/users/%d/lock", uBoth), map[string]any{"reason": "bad"}, cScoped, nil); r.Code != 403 {
		t.Fatalf("H1: expected 403 locking multi-tenant user uBoth, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/users/%d/end-sessions", uBoth), nil, cScoped, nil); r.Code != 403 {
		t.Fatalf("H1: expected 403 ending sessions of multi-tenant user uBoth, got %d", r.Code)
	}
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/users/%d/lock", u1), map[string]any{"reason": "ok"}, cScoped, nil); r.Code != 200 {
		t.Fatalf("H1: expected 200 locking exclusively in-scope user u1, got %d %s", r.Code, r.Body.String())
	}
	_ = doReq(t, p, "POST", fmt.Sprintf("/platform-api/users/%d/unlock", u1), nil, cScoped, nil)

	// H2: Tenant-scoped grant works on granted tenant ONLY and NOT on other tenants or global routes!
	readerID, _ := p.CreateStaff("reader@h.test", "Reader", "readerpassword12", "read")
	cReader, _ := signInStaffWith2FA(t, p, clk, "reader@h.test", "readerpassword12")
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/staff/%d/grants", readerID), map[string]any{
		"permission": "tenant.write", "tenantId": t1, "reason": "fix name", "durationMinutes": 30,
	}, cOwner, nil); r.Code != 201 {
		t.Fatalf("grant tenant.write on t1: %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "PATCH", fmt.Sprintf("/platform-api/tenants/%d", t1), map[string]any{"name": "Tenant One Renamed"}, cReader, nil); r.Code != 200 {
		t.Fatalf("H2: expected 200 with tenant-scoped grant on t1, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "PATCH", fmt.Sprintf("/platform-api/tenants/%d", t2), map[string]any{"name": "Hacked T2"}, cReader, nil); r.Code != 403 {
		t.Fatalf("H2: expected 403 on t2 outside tenant-scoped grant, got %d %s", r.Code, r.Body.String())
	}
	if r := doReq(t, p, "POST", "/platform-api/tenants", map[string]any{"slug": "sneaky", "name": "Sneaky"}, cReader, nil); r.Code != 403 {
		t.Fatalf("H2: expected 403 global tenant create with tenant-scoped grant, got %d %s", r.Code, r.Body.String())
	}

	// H3: Support consent on handleStaffGetTenant & handleStaffListTenants
	_, _ = p.CreateStaff("sup@h.test", "Sup", "suppassword12345", "support")
	cSup, _ := signInStaffWith2FA(t, p, clk, "sup@h.test", "suppassword12345")

	// Without consent, settings & securityPolicy MUST be omitted!
	getNoConsent := decodeMap(t, doReq(t, p, "GET", fmt.Sprintf("/platform-api/tenants/%d", t1), nil, cSup, nil))["tenant"].(map[string]any)
	if _, hasSettings := getNoConsent["settings"]; hasSettings {
		t.Fatalf("H3: tenant settings leaked without support consent: %+v", getNoConsent)
	}
	if _, hasPolicy := getNoConsent["securityPolicy"]; hasPolicy {
		t.Fatalf("H3: tenant securityPolicy leaked without support consent: %+v", getNoConsent)
	}

	// Grant support consent -> now settings & securityPolicy are returned!
	supReqID := int64(decodeMap(t, doReq(t, p, "POST", "/platform-api/support/requests", map[string]any{
		"tenantId": t1, "reason": "debug", "durationMinutes": 30,
	}, cSup, nil))["id"].(float64))
	// u1 needs 2FA because t1 has require2FA=true
	cU1 := doReq(t, p, "POST", "/api/session", map[string]any{"email": "u1@t1.test", "password": "pass12345678"}, nil, nil).Result().Cookies()
	u1Sec := decodeMap(t, doReq(t, p, "POST", "/account-api/me/totp/setup", nil, cU1, nil))["secret"].(string)
	u1Code, _ := TOTPCode(u1Sec, clk.Now())
	_ = doReq(t, p, "POST", "/account-api/me/totp/confirm", map[string]any{"code": u1Code}, cU1, nil)
	if r := doReq(t, p, "POST", fmt.Sprintf("/account-api/support-requests/%d/approve", supReqID), nil, cU1, nil); r.Code != 200 {
		t.Fatalf("approve support consent: %d %s", r.Code, r.Body.String())
	}
	getWithConsent := decodeMap(t, doReq(t, p, "GET", fmt.Sprintf("/platform-api/tenants/%d", t1), nil, cSup, nil))["tenant"].(map[string]any)
	if _, hasSettings := getWithConsent["settings"]; !hasSettings {
		t.Fatalf("H3: expected settings with active support consent: %+v", getWithConsent)
	}
}

// =========================================================================
// H4 — Safe SQLite Restore & TenantDBPool
// =========================================================================

func TestSecurityH4_SafeSQLiteRestoreAndPool(t *testing.T) {
	clk := newTestClock()
	dir := t.TempDir()
	p, err := Open(Config{DataDir: dir, Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	_ = p.Mount(ledgerSpec())

	t1, _ := p.CreateTenant("dborg", "DB Org", TenantActive, "")
	tDel, _ := p.CreateTenant("delorg", "Del Org", TenantClosed, "")
	_ = p.TransitionTenant(tDel, TenantDeleted, "system", 0, "sys", "gone")
	_ = p.EnableTenantApp(t1, "ledger", true)

	_, _ = p.CreateStaff("o1@h4.test", "O1", "ownerpassword12", "owner")
	cO1, _ := signInStaffWith2FA(t, p, clk, "o1@h4.test", "ownerpassword12")

	// 1. ExportBytes on non-existent DB returns os.ErrNotExist and does NOT create file!
	if _, err := p.Pool().ExportBytes("ledger", t1); !os.IsNotExist(err) {
		t.Fatalf("expected os.ErrNotExist for nonexistent tenant DB, got %v", err)
	}
	dbPath, _ := p.Pool().DBPath("ledger", t1)
	if _, err := os.Stat(dbPath); !os.IsNotExist(err) {
		t.Fatalf("ExportBytes created empty DB file on disk: %s", dbPath)
	}
	// Staff export on nonexistent DB -> 404, unmounted app -> 404, deleted tenant -> 409!
	if r := doReq(t, p, "GET", fmt.Sprintf("/platform-api/databases/ledger/%d/export", t1), nil, cO1, nil); r.Code != 404 {
		t.Fatalf("expected 404 exporting nonexistent DB, got %d", r.Code)
	}
	if r := doReq(t, p, "GET", fmt.Sprintf("/platform-api/databases/unmounted/%d/export", t1), nil, cO1, nil); r.Code != 404 {
		t.Fatalf("expected 404 exporting unmounted app, got %d", r.Code)
	}
	if r := doReq(t, p, "GET", fmt.Sprintf("/platform-api/databases/ledger/%d/export", tDel), nil, cO1, nil); r.Code != 409 {
		t.Fatalf("expected 409 exporting deleted tenant DB, got %d", r.Code)
	}

	// Seed valid live DB
	liveDB, err := p.Pool().Open("ledger", t1)
	if err != nil {
		t.Fatal(err)
	}
	_, _ = liveDB.Exec(`INSERT INTO orders(title, owner_id) VALUES('Live Safe Row', 1)`)

	// 2. DBStats JSON does NOT leak absolute Path!
	st, _ := p.Pool().Stats("ledger", t1)
	stJSON, _ := json.Marshal(st)
	if strings.Contains(string(stJSON), dir) || strings.Contains(string(stJSON), `"path"`) {
		t.Fatalf("H4: DBStats JSON leaked filesystem path: %s", string(stJSON))
	}

	// 3. Malicious SQLite upload containing a TRIGGER is rejected, live DB untouched!
	trigPath := filepath.Join(t.TempDir(), "evil_trigger.sqlite")
	trigDB, err := sql.Open("sqlite", trigPath)
	if err != nil {
		t.Fatal(err)
	}
	_, _ = trigDB.Exec(`CREATE TABLE orders(id INTEGER PRIMARY KEY, title TEXT NOT NULL, owner_id INTEGER NOT NULL, team TEXT NOT NULL DEFAULT '', department TEXT NOT NULL DEFAULT '');
		CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL);
		INSERT INTO schema_migrations VALUES(1, 'orders', '2026-01-01T00:00:00Z');
		CREATE TRIGGER evil AFTER INSERT ON orders BEGIN SELECT 1; END;`)
	_ = trigDB.Close()
	trigBytes, _ := os.ReadFile(trigPath)
	if err := p.Pool().Restore("ledger", t1, trigBytes); err == nil {
		t.Fatal("H4: expected Restore to reject SQLite file containing triggers")
	}

	// 4. Incompatible future schema_migrations version fails on STAGED file before touching live DB!
	futPath := filepath.Join(t.TempDir(), "future.sqlite")
	futDB, _ := sql.Open("sqlite", futPath)
	_, _ = futDB.Exec(`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL);
		INSERT INTO schema_migrations VALUES(99, 'future', '2026-01-01T00:00:00Z');`)
	_ = futDB.Close()
	futBytes, _ := os.ReadFile(futPath)
	if err := p.Pool().Restore("ledger", t1, futBytes); err == nil {
		t.Fatal("H4: expected Restore to reject future schema version")
	}

	// 5. Restore while DB handle is pinned (refs > 0) returns conflict error without closing handle!
	validSnap, err := p.Pool().ExportBytes("ledger", t1)
	if err != nil {
		t.Fatal(err)
	}
	pinnedDB, release, err := p.Pool().Acquire("ledger", t1)
	if err != nil {
		t.Fatal(err)
	}
	if err := p.Pool().Restore("ledger", t1, validSnap); err == nil {
		release()
		t.Fatal("H4: expected Restore to fail when DB is pinned/in-use")
	}
	// Verify pinned handle is STILL alive and live data intact!
	var title string
	if err := pinnedDB.QueryRow(`SELECT title FROM orders LIMIT 1`).Scan(&title); err != nil || title != "Live Safe Row" {
		release()
		t.Fatalf("H4: live DB harmed or closed while pinned: err=%v title=%q", err, title)
	}
	release()

	// 6. Staff restore-request rejects unmounted app (404) and deleted tenant (409)
	b64 := base64.StdEncoding.EncodeToString(validSnap)
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/databases/ghost/%d/restore-request", t1), map[string]any{"reason": "r", "dataBase64": b64}, cO1, nil); r.Code != 404 {
		t.Fatalf("expected 404 restore-request for unmounted app, got %d", r.Code)
	}
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/databases/ledger/%d/restore-request", tDel), map[string]any{"reason": "r", "dataBase64": b64}, cO1, nil); r.Code != 409 {
		t.Fatalf("expected 409 restore-request for deleted tenant, got %d", r.Code)
	}
}

// =========================================================================
// M1–M6 & L1–L8 — Comprehensive Regression Suite
// =========================================================================

func TestSecurityM1ToM6AndL1ToL8(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now, CookieSecure: true})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	_ = p.Mount(ledgerSpec())

	// M5: Invalid tenant slugs rejected in ValidateTenantSlug and CreateTenant
	if err := ValidateTenantSlug("Upper"); err == nil {
		t.Error("M5: expected ValidateTenantSlug to reject uppercase")
	}
	for _, badSlug := range []string{"", "../evil", "has space", "bad_under", "-dash", `quote"slug`, "a;b", strings.Repeat("a", 64)} {
		if _, err := p.CreateTenant(badSlug, "Bad", TenantActive, ""); err == nil {
			t.Errorf("M5: expected CreateTenant to reject bad slug %q", badSlug)
		}
	}

	t1, _ := p.CreateTenant("t-one", "Tenant One", TenantActive, "")
	t2, _ := p.CreateTenant("t-two", "Tenant Two", TenantActive, "")
	_ = p.EnableTenantApp(t1, "ledger", true)
	_ = p.EnableTenantApp(t2, "ledger", true)

	// Set short session TTL (5m) on t1 and long MinPasswordLength (16) on t2
	_, _ = p.DB().Exec(`UPDATE platform_tenants SET security_policy_json='{"require2FA":true,"sessionTTLMinutes":5,"minPasswordLength":10}' WHERE id=?`, t1)
	_, _ = p.DB().Exec(`UPDATE platform_tenants SET security_policy_json='{"minPasswordLength":16}' WHERE id=?`, t2)

	u1, _ := p.CreateUser("u@m.test", "User", "initialpass12345")
	_ = p.AddMembership(t1, u1, "eng", "alpha")
	_ = p.AddMembership(t2, u1, "eng", "alpha")
	r1, _ := p.CreateRole(t1, "*", "Admin", nil, nil, true)
	_ = p.AssignRole(t1, u1, r1)

	// M1: Origin validation (spoofed suffix & downgrade to http when CookieSecure=true) + missing Content-Type
	reqSpoof := httptest.NewRequest("POST", "https://app.example.test/api/session", strings.NewReader(`{"email":"u@m.test","password":"initialpass12345"}`))
	reqSpoof.Host = "app.example.test"
	reqSpoof.TLS = &tls.ConnectionState{}
	reqSpoof.Header.Set("Content-Type", "application/json")
	reqSpoof.Header.Set("Origin", "https://evil.com//app.example.test")
	rec := httptest.NewRecorder()
	p.ServeHTTP(rec, reqSpoof)
	if rec.Code != 403 {
		t.Fatalf("M1: expected 403 on spoofed suffix Origin, got %d %s", rec.Code, rec.Body.String())
	}

	reqHTTP := httptest.NewRequest("POST", "https://app.example.test/api/session", strings.NewReader(`{"email":"u@m.test","password":"initialpass12345"}`))
	reqHTTP.Host = "app.example.test"
	reqHTTP.Header.Set("Content-Type", "application/json")
	reqHTTP.Header.Set("Origin", "http://app.example.test")
	rec = httptest.NewRecorder()
	p.ServeHTTP(rec, reqHTTP)
	if rec.Code != 403 {
		t.Fatalf("M1: expected 403 on http Origin when CookieSecure=true, got %d %s", rec.Code, rec.Body.String())
	}

	reqNoCT := httptest.NewRequest("POST", "https://app.example.test/api/session", strings.NewReader(`{"email":"u@m.test","password":"initialpass12345"}`))
	reqNoCT.Host = "app.example.test"
	rec = httptest.NewRecorder()
	p.ServeHTTP(rec, reqNoCT)
	if rec.Code != 415 {
		t.Fatalf("M1: expected 415 when Content-Type is missing on JSON POST, got %d %s", rec.Code, rec.Body.String())
	}

	// L2: Pre-2FA session response withholds settings, securityPolicy, apps, isTenantAdmin
	signRec := doReq(t, p, "POST", "/api/session", map[string]any{"email": "u@m.test", "password": "initialpass12345"}, nil, nil)
	if signRec.Code != 200 {
		t.Fatalf("sign in: %d %s", signRec.Code, signRec.Body.String())
	}
	signPayload := decodeMap(t, signRec)
	if signPayload["secondFactorRequired"] != true {
		t.Fatalf("expected secondFactorRequired=true, got %+v", signPayload)
	}
	if signPayload["isTenantAdmin"] != false || len(signPayload["apps"].(map[string]any)) != 0 {
		t.Fatalf("L2: leaked admin/apps before 2FA: %+v", signPayload)
	}
	actTenant := signPayload["activeTenant"].(map[string]any)
	if _, has := actTenant["securityPolicy"]; has {
		t.Fatalf("L2: leaked securityPolicy before 2FA: %+v", actTenant)
	}
	cookies := signRec.Result().Cookies()

	// M3: SessionTTLMinutes (5m) enforced even on allowBefore2FA endpoint (/account-api/me/profile)!
	clk.Advance(6 * time.Minute)
	if r := doReq(t, p, "GET", "/account-api/me/profile", nil, cookies, nil); r.Code != 401 {
		t.Fatalf("M3: expected 401 after SessionTTLMinutes even before 2FA, got %d %s", r.Code, r.Body.String())
	}

	// Fresh sign in + confirm 2FA
	cookies = doReq(t, p, "POST", "/api/session", map[string]any{"email": "u@m.test", "password": "initialpass12345"}, nil, nil).Result().Cookies()
	sec := decodeMap(t, doReq(t, p, "POST", "/account-api/me/totp/setup", nil, cookies, nil))["secret"].(string)
	code, _ := TOTPCode(sec, clk.Now())
	_ = doReq(t, p, "POST", "/account-api/me/totp/confirm", map[string]any{"code": code}, cookies, nil)

	// L1: /apps/ routes set Cache-Control: no-store
	appRec := doReq(t, p, "GET", "/apps/ledger/api/orders", nil, cookies, nil)
	if appRec.Code != 200 || appRec.Header().Get("Cache-Control") != "no-store" {
		t.Fatalf("L1: expected 200 and Cache-Control: no-store on /apps/, got %d cc=%q", appRec.Code, appRec.Header().Get("Cache-Control"))
	}

	// L8: Oversized preferences & settings (> 64 KiB) rejected (422); short session id (< 16) rejected (404)
	hugeVal := strings.Repeat("x", 66*1024)
	if r := doReq(t, p, "PATCH", "/account-api/me/profile", map[string]any{"preferences": map[string]any{"blob": hugeVal}}, cookies, nil); r.Code != 422 {
		t.Fatalf("L8: expected 422 on >64KiB preferences, got %d", r.Code)
	}
	if r := doReq(t, p, "PUT", "/account-api/settings", map[string]any{"settings": map[string]any{"blob": hugeVal}}, cookies, nil); r.Code != 422 {
		t.Fatalf("L8: expected 422 on >64KiB tenant settings, got %d", r.Code)
	}
	if r := doReq(t, p, "DELETE", "/account-api/me/sessions/12345678", nil, cookies, nil); r.Code != 404 {
		t.Fatalf("L8: expected 404 for 8-char session id (must be 16), got %d", r.Code)
	}

	// M3: Password change enforces max MinPasswordLength across ALL active tenants (t2 has 16, even while active tenant is t1 with 10!)
	if r := doReq(t, p, "POST", "/account-api/me/password", map[string]any{
		"currentPassword": "initialpass12345", "newPassword": "twelvechar12",
	}, cookies, nil); r.Code != 422 {
		t.Fatalf("M3: expected 422 enforcing max MinPasswordLength(16) across tenants, got %d %s", r.Code, r.Body.String())
	}
	// M3: Password change throttles failed currentPassword attempts
	for i := 0; i < 5; i++ {
		if r := doReq(t, p, "POST", "/account-api/me/password", map[string]any{
			"currentPassword": "wrong", "newPassword": "sixteencharpass1",
		}, cookies, nil); r.Code != 401 {
			t.Fatalf("M3: pw fail %d: expected 401, got %d", i+1, r.Code)
		}
	}
	if r := doReq(t, p, "POST", "/account-api/me/password", map[string]any{
		"currentPassword": "initialpass12345", "newPassword": "sixteencharpass1",
	}, cookies, nil); r.Code != 429 {
		t.Fatalf("M3: expected 429 on 6th password change attempt, got %d", r.Code)
	}

	// M3: Suspended tenant blocks /account-api/me/api-keys and /account-api/me/access-requests
	_ = p.TransitionTenant(t1, TenantSuspended, "system", 0, "sys", "suspended")
	if r := doReq(t, p, "POST", "/account-api/me/api-keys", map[string]any{"name": "k", "scopes": []string{"order.read"}}, cookies, nil); r.Code != 403 {
		t.Fatalf("M3: expected 403 on me/api-keys for suspended tenant, got %d", r.Code)
	}
	if r := doReq(t, p, "POST", "/account-api/me/access-requests", map[string]any{"appName": "ledger", "reason": "r"}, cookies, nil); r.Code != 403 {
		t.Fatalf("M3: expected 403 on me/access-requests for suspended tenant, got %d", r.Code)
	}
	_ = p.TransitionTenant(t1, TenantActive, "system", 0, "sys", "restored")

	// M4: csvEscape defuses newline and leading whitespace before formula characters
	for _, payload := range []string{"=CMD()", "  =CMD()", "\t+1+1", "\n=HYPERLINK()", "\r-2+3", "  @SUM(A1)"} {
		escaped := csvEscape(payload)
		unquoted := strings.Trim(escaped, `"`)
		if !strings.HasPrefix(unquoted, "'") {
			t.Errorf("M4: csvEscape(%q) = %q did not neutralize formula prefix", payload, escaped)
		}
	}

	// M6: signInThrottle caps map size at maxKeys
	th := newThrottle(time.Minute, 5, 16)
	for i := 0; i < 100; i++ {
		th.record(fmt.Sprintf("fake%d@example.test", i), clk.Now().Add(time.Duration(i)*time.Millisecond))
	}
	if len(th.failures) > 16 {
		t.Fatalf("M6: throttle map grew past maxKeys(16): %d", len(th.failures))
	}

	// L3: Access.ScopeOf for admin with empty Permissions returns ScopeAll; ScopeFilter requires UserID > 0
	admAcc := &Access{HasAppAccess: true, IsAdmin: true, Permissions: map[string]AccessScope{}}
	if admAcc.ScopeOf("anything") != ScopeAll {
		t.Fatalf("L3: expected ScopeAll for admin with empty Permissions, got %q", admAcc.ScopeOf("anything"))
	}
	zeroUserAcc := &Access{UserID: 0, HasAppAccess: true, Permissions: map[string]AccessScope{"order.read": ScopeOwn}}
	if where, _, ok := ScopeFilter(zeroUserAcc, "order.read", "owner_id", "team", "dept"); ok || where != "1=0" {
		t.Fatalf("L3: expected ScopeFilter with UserID=0 to fail closed, got %q ok=%v", where, ok)
	}

	// M2, L2 (staff), L4 (audit SQL WHERE before LIMIT)
	_, _ = p.CreateStaff("o1@m.test", "O1", "ownerpassword12", "owner")
	_, _ = p.CreateStaff("o2@m.test", "O2", "ownerpassword12", "owner")

	// L2: Staff pre-2FA sign-in withholds permissions & scopes
	sPreRec := doReq(t, p, "POST", "/platform-api/session", map[string]any{"email": "o1@m.test", "password": "ownerpassword12"}, nil, nil)
	sPre := decodeMap(t, sPreRec)
	if len(sPre["permissions"].([]any)) != 0 {
		t.Fatalf("L2: staff pre-2FA leaked permissions: %+v", sPre["permissions"])
	}
	if _, hasRole := sPre["staff"].(map[string]any)["role"]; hasRole {
		t.Fatalf("L2: staff pre-2FA leaked role/scopes: %+v", sPre["staff"])
	}

	cO1, _ := signInStaffWith2FA(t, p, clk, "o1@m.test", "ownerpassword12")
	cO2, _ := signInStaffWith2FA(t, p, clk, "o2@m.test", "ownerpassword12")

	// M5: Staff create tenant rejects bad slug
	if r := doReq(t, p, "POST", "/platform-api/tenants", map[string]any{"slug": "Bad_Slug!", "name": "Bad"}, cO1, nil); r.Code != 422 {
		t.Fatalf("M5: expected 422 for invalid slug via staff API, got %d %s", r.Code, r.Body.String())
	}

	// M2: Approval 24h expiry & payload scrubbing on rejection
	_, _ = p.Pool().Open("ledger", t1)
	snap, _ := p.Pool().ExportBytes("ledger", t1)
	b64 := base64.StdEncoding.EncodeToString(snap)

	app1 := int64(decodeMap(t, doReq(t, p, "POST", fmt.Sprintf("/platform-api/databases/ledger/%d/restore-request", t1), map[string]any{
		"reason": "test reject scrub", "dataBase64": b64,
	}, cO1, nil))["id"].(float64))
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/approvals/%d/reject", app1), map[string]any{"reason": "no"}, cO2, nil); r.Code != 200 {
		t.Fatalf("M2: reject approval: %d %s", r.Code, r.Body.String())
	}
	var scrubbed string
	_ = p.DB().QueryRow(`SELECT payload_json FROM platform_approvals WHERE id=?`, app1).Scan(&scrubbed)
	if scrubbed != "{}" {
		t.Fatalf("M2: expected payload_json='{}' after rejection, got %q", scrubbed)
	}
	// Double reject -> 409
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/approvals/%d/reject", app1), map[string]any{"reason": "again"}, cO2, nil); r.Code != 409 {
		t.Fatalf("M2: expected 409 on double reject, got %d", r.Code)
	}

	// Expired approval (> 24h) -> 409 approvalExpired!
	app2 := int64(decodeMap(t, doReq(t, p, "POST", fmt.Sprintf("/platform-api/databases/ledger/%d/restore-request", t1), map[string]any{
		"reason": "test expiry", "dataBase64": b64,
	}, cO1, nil))["id"].(float64))
	clk.Advance(25 * time.Hour)
	// Re-sign in o2 after 25h (since staff TTL is 2h)
	s2Rec := doReq(t, p, "POST", "/platform-api/session", map[string]any{"email": "o2@m.test", "password": "ownerpassword12"}, nil, nil)
	cO2Fresh := s2Rec.Result().Cookies()
	var o2Sec string
	_ = p.DB().QueryRow(`SELECT totp_secret FROM platform_staff WHERE email='o2@m.test'`).Scan(&o2Sec)
	o2Code, _ := TOTPCode(o2Sec, clk.Now())
	_ = doReq(t, p, "POST", "/platform-api/totp/confirm", map[string]any{"code": o2Code}, cO2Fresh, nil)
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/approvals/%d/approve", app2), nil, cO2Fresh, nil); r.Code != 409 || decodeMap(t, r)["code"] != "approvalExpired" {
		t.Fatalf("M2: expected 409 approvalExpired after 25h, got %d %s", r.Code, r.Body.String())
	}

	// L4: Audit SQL WHERE tenant_id IN (...) applied BEFORE LIMIT!
	scopedAudRec := doReq(t, p, "POST", "/platform-api/staff", map[string]any{
		"email": "aud@m.test", "name": "Aud", "password": "audpassword12345", "role": "read", "scopedTenants": []int64{t1},
	}, cO2Fresh, nil)
	if scopedAudRec.Code != 201 {
		t.Fatalf("create scoped auditor: %d %s", scopedAudRec.Code, scopedAudRec.Body.String())
	}
	cAud, _ := signInStaffWith2FA(t, p, clk, "aud@m.test", "audpassword12345")
	// Write 1 audit row for t1, followed by 30 audit rows for t2
	_ = p.WriteAudit(p.DB(), "system", 0, "sys", ptrInt64(t1), "ledger", "marker.t1", "x", "1", "", nil)
	for i := 0; i < 30; i++ {
		_ = p.WriteAudit(p.DB(), "system", 0, "sys", ptrInt64(t2), "ledger", "noise.t2", "x", fmt.Sprintf("%d", i), "", nil)
	}
	audList := decodeMap(t, doReq(t, p, "GET", "/platform-api/audit?limit=5", nil, cAud, nil))["items"].([]any)
	foundMarker := false
	for _, it := range audList {
		m := it.(map[string]any)
		if m["action"] == "marker.t1" {
			foundMarker = true
		}
		if int64(m["tenantId"].(float64)) != t1 {
			t.Fatalf("L4: leaked out-of-scope audit row: %+v", m)
		}
	}
	if !foundMarker {
		t.Fatalf("L4: out-of-scope audit rows crowded out in-scope marker.t1 under limit=5; got %+v", audList)
	}
}

func TestPhase2SecurityHardening(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()

	// Seed staff owner + app-scoped staff.
	_, _ = p.CreateStaff("owner@p2.test", "Owner", "ownerpassword123", "owner")
	cOwner, _ := signInStaffWith2FA(t, p, clk, "owner@p2.test", "ownerpassword123")

	createScoped := doReq(t, p, "POST", "/platform-api/staff", map[string]any{
		"email": "scoped@p2.test", "name": "Scoped", "password": "scopedpassword12", "role": "operations",
		"scopedApps": []string{"ledger"},
	}, cOwner, nil)
	if createScoped.Code != 201 {
		t.Fatalf("create scoped staff: %d %s", createScoped.Code, createScoped.Body.String())
	}
	cScoped, _ := signInStaffWith2FA(t, p, clk, "scoped@p2.test", "scopedpassword12")

	// Scoped staff MUST be blocked from modifying global billing plans.
	if rec := doReq(t, p, "PUT", "/platform-api/plans/free", map[string]any{
		"name": "Hack", "monthlyMinor": 0, "limits": map[string]int64{"maxUsers": 999}, "apps": []string{},
	}, cScoped, nil); rec.Code != 403 {
		t.Fatalf("expected scoped staff PUT plan -> 403, got %d %s", rec.Code, rec.Body.String())
	}

	if err := p.UpsertPlan(Plan{Key: "free", Name: "Free"}); err != nil {
		t.Fatal(err)
	}
	tid, _ := p.CreateTenant("sec2", "Sec 2 AS", TenantActive, "free")
	wildID, _ := p.CreateUser("wild@p2.test", "Wild Owner", "wildpassword123")
	acctID, _ := p.CreateUser("acct@p2.test", "Acct Admin", "acctpassword123")
	_ = p.AddMembership(tid, wildID, "", "")
	_ = p.AddMembership(tid, acctID, "", "")
	wildRole, _ := p.CreateRole(tid, "*", "Wildcard", nil, map[string]AccessScope{}, true)
	acctRole, _ := p.CreateRole(tid, "account", "Account Admin", nil, map[string]AccessScope{}, true)
	_ = p.AssignRole(tid, wildID, wildRole)
	_ = p.AssignRole(tid, acctID, acctRole)

	cAcct := doReq(t, p, "POST", "/api/session", map[string]any{"email": "acct@p2.test", "password": "acctpassword123", "tenantId": tid}, nil, nil).Result().Cookies()

	// Non-wildcard account admin CANNOT deactivate or strip roles from a '*' wildcard owner.
	if rec := doReq(t, p, "POST", fmt.Sprintf("/account-api/users/%d/deactivate", wildID), nil, cAcct, nil); rec.Code != 403 {
		t.Fatalf("expected non-wildcard admin deactivating wildcard owner -> 403, got %d %s", rec.Code, rec.Body.String())
	}
	if rec := doReq(t, p, "POST", fmt.Sprintf("/account-api/users/%d/roles", wildID), map[string]any{"roleIds": []int64{acctRole}}, cAcct, nil); rec.Code != 403 {
		t.Fatalf("expected non-wildcard admin stripping wildcard role -> 403, got %d %s", rec.Code, rec.Body.String())
	}

	// Security policy rejects out-of-range bounds (422).
	if rec := doReq(t, p, "PUT", "/account-api/security-policy", map[string]any{"sessionTTLMinutes": 1, "minPasswordLength": 4}, cAcct, nil); rec.Code != 422 {
		t.Fatalf("expected invalid security policy bounds -> 422, got %d %s", rec.Code, rec.Body.String())
	}

	// Invitation department/team comes from invite creation, never accept request body!
	invRec := doReq(t, p, "POST", "/account-api/invitations", map[string]any{
		"email": "newbie@p2.test", "roleIds": []int64{}, "department": "Sales", "team": "West",
	}, cAcct, nil)
	if invRec.Code != 201 {
		t.Fatalf("create invite: %d %s", invRec.Code, invRec.Body.String())
	}
	token := decodeMap(t, invRec)["token"].(string)
	accRec := doReq(t, p, "POST", "/account-api/invitations/accept", map[string]any{
		"token": token, "name": "Newbie", "password": "newbiepassword123", "department": "Exec", "team": "Root",
	}, nil, nil)
	if accRec.Code != 200 {
		t.Fatalf("accept invite: %d %s", accRec.Code, accRec.Body.String())
	}
	var gotDept, gotTeam string
	if err := p.DB().QueryRow(`SELECT m.department, m.team FROM platform_memberships m JOIN platform_users u ON u.id=m.user_id WHERE m.tenant_id=? AND u.email='newbie@p2.test'`, tid).Scan(&gotDept, &gotTeam); err != nil {
		t.Fatal(err)
	}
	if gotDept != "Sales" || gotTeam != "West" {
		t.Fatalf("expected Sales/West from invite row (ignoring attacker accept fields), got %q/%q", gotDept, gotTeam)
	}
}
