package platform

import (
	"encoding/base64"
	"fmt"
	"net/http"
	"testing"
	"time"
)

func signInStaffWith2FA(t *testing.T, p *Platform, clk *testClock, email, password string) ([]*http.Cookie, string) {
	t.Helper()
	rec := doReq(t, p, "POST", "/platform-api/session", map[string]any{"email": email, "password": password}, nil, nil)
	if rec.Code != 200 {
		t.Fatalf("staff sign in %s: %d %s", email, rec.Code, rec.Body.String())
	}
	cookies := rec.Result().Cookies()
	if len(cookies) != 1 || cookies[0].Name != StaffSessionCookie || cookies[0].Path != "/platform-api" {
		t.Fatalf("expected staff cookie on /platform-api, got %+v", cookies)
	}

	// Setup TOTP
	rec = doReq(t, p, "POST", "/platform-api/totp/setup", nil, cookies, nil)
	if rec.Code != 200 {
		t.Fatalf("staff totp setup: %d %s", rec.Code, rec.Body.String())
	}
	secret := decodeMap(t, rec)["secret"].(string)
	code, err := TOTPCode(secret, clk.Now())
	if err != nil {
		t.Fatal(err)
	}
	rec = doReq(t, p, "POST", "/platform-api/totp/confirm", map[string]any{"code": code}, cookies, nil)
	if rec.Code != 200 {
		t.Fatalf("staff totp confirm: %d %s", rec.Code, rec.Body.String())
	}
	return cookies, secret
}

func TestStaffMandatory2FAReplayAndSessionIsolation(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now, StaffSessionTTL: 2 * time.Hour})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()

	_, _ = p.CreateStaff("owner@platform.test", "Owner", "ownerpass123", "owner")

	// Sign in with password only -> admin routes MUST reject with 403 secondFactorRequired!
	rec := doReq(t, p, "POST", "/platform-api/session", map[string]any{"email": "owner@platform.test", "password": "ownerpass123"}, nil, nil)
	if rec.Code != 200 {
		t.Fatalf("sign in: %d", rec.Code)
	}
	cookies := rec.Result().Cookies()
	r := doReq(t, p, "GET", "/platform-api/overview", nil, cookies, nil)
	if r.Code != 403 || decodeMap(t, r)["code"] != "secondFactorRequired" {
		t.Fatalf("expected 403 secondFactorRequired before 2FA, got %d %s", r.Code, r.Body.String())
	}

	// Setup & confirm TOTP
	r = doReq(t, p, "POST", "/platform-api/totp/setup", nil, cookies, nil)
	secret := decodeMap(t, r)["secret"].(string)
	code, _ := TOTPCode(secret, clk.Now())
	r = doReq(t, p, "POST", "/platform-api/totp/confirm", map[string]any{"code": code}, cookies, nil)
	if r.Code != 200 {
		t.Fatalf("confirm 2FA: %d %s", r.Code, r.Body.String())
	}

	// Replaying the EXACT same TOTP code on a new session MUST fail!
	rec2 := doReq(t, p, "POST", "/platform-api/session", map[string]any{"email": "owner@platform.test", "password": "ownerpass123"}, nil, nil)
	cookies2 := rec2.Result().Cookies()
	rReplay := doReq(t, p, "POST", "/platform-api/totp/confirm", map[string]any{"code": code}, cookies2, nil)
	if rReplay.Code != 401 {
		t.Fatalf("expected 401 on replayed TOTP code, got %d %s", rReplay.Code, rReplay.Body.String())
	}

	// Overview works with 2FA-confirmed session
	r = doReq(t, p, "GET", "/platform-api/overview", nil, cookies, nil)
	if r.Code != 200 {
		t.Fatalf("overview after 2FA: %d %s", r.Code, r.Body.String())
	}

	// Shorter staff session TTL (2h): advancing clock 2h+1m ends session!
	clk.Advance(2*time.Hour + time.Minute)
	r = doReq(t, p, "GET", "/platform-api/overview", nil, cookies, nil)
	if r.Code != 401 {
		t.Fatalf("expected 401 after staff session TTL expiry, got %d", r.Code)
	}
}

func TestStaffLastOwnerGuardAndDangerousReasons(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()

	owner1ID, _ := p.CreateStaff("o1@platform.test", "Owner One", "pass12345", "owner")
	o1Cookies, _ := signInStaffWith2FA(t, p, clk, "o1@platform.test", "pass12345")

	// Deactivating without reason -> 422
	r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/staff/%d/deactivate", owner1ID), map[string]any{"reason": ""}, o1Cookies, nil)
	if r.Code != 422 {
		t.Fatalf("expected 422 missing reason, got %d", r.Code)
	}

	// Deactivating the LAST owner -> 409 lastOwner!
	r = doReq(t, p, "POST", fmt.Sprintf("/platform-api/staff/%d/deactivate", owner1ID), map[string]any{"reason": "leaving"}, o1Cookies, nil)
	if r.Code != 409 || decodeMap(t, r)["code"] != "lastOwner" {
		t.Fatalf("expected 409 lastOwner, got %d %s", r.Code, r.Body.String())
	}

	// Self-modification via PATCH -> 403 selfModificationForbidden!
	r = doReq(t, p, "PATCH", fmt.Sprintf("/platform-api/staff/%d", owner1ID), map[string]any{"role": "read", "reason": "demote"}, o1Cookies, nil)
	if r.Code != 403 || decodeMap(t, r)["code"] != "selfModificationForbidden" {
		t.Fatalf("expected 403 selfModificationForbidden on self-PATCH, got %d %s", r.Code, r.Body.String())
	}

	// Creating a second owner (with >= 12 char password) allows deactivating the first!
	r = doReq(t, p, "POST", "/platform-api/staff", map[string]any{
		"email": "o2@platform.test", "name": "Owner Two", "password": "owner2password12", "role": "owner",
	}, o1Cookies, nil)
	if r.Code != 201 {
		t.Fatalf("create second owner: %d %s", r.Code, r.Body.String())
	}
	o2Cookies, _ := signInStaffWith2FA(t, p, clk, "o2@platform.test", "owner2password12")

	r = doReq(t, p, "POST", fmt.Sprintf("/platform-api/staff/%d/deactivate", owner1ID), map[string]any{"reason": "offboarded"}, o2Cookies, nil)
	if r.Code != 200 {
		t.Fatalf("deactivate owner1 with owner2 active: %d %s", r.Code, r.Body.String())
	}
	// Owner1's session is immediately terminated!
	r = doReq(t, p, "GET", "/platform-api/overview", nil, o1Cookies, nil)
	if r.Code != 401 {
		t.Fatalf("expected deactivated staff session to be terminated (401), got %d", r.Code)
	}
}

func TestTwoPersonApprovalForTenantDeleteAndDatabaseRestore(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	_ = p.Mount(ledgerSpec())

	_, _ = p.CreateStaff("o1@platform.test", "Owner One", "pass12345", "owner")
	_, _ = p.CreateStaff("o2@platform.test", "Owner Two", "pass12345", "owner")
	_, _ = p.CreateStaff("reader@platform.test", "Reader", "pass12345", "read")

	o1, _ := signInStaffWith2FA(t, p, clk, "o1@platform.test", "pass12345")
	o2, _ := signInStaffWith2FA(t, p, clk, "o2@platform.test", "pass12345")
	reader, _ := signInStaffWith2FA(t, p, clk, "reader@platform.test", "pass12345")

	// Create tenant with ledger data
	tid, _ := p.CreateTenant("target", "Target Co", TenantActive, "")
	_ = p.EnableTenantApp(tid, "ledger", true)
	db, _ := p.Pool().Open("ledger", tid)
	_, _ = db.Exec(`INSERT INTO orders(title, owner_id) VALUES('Safe Snapshot', 1)`)

	// Export clean snapshot via staff API
	expRec := doReq(t, p, "GET", fmt.Sprintf("/platform-api/databases/ledger/%d/export", tid), nil, o1, nil)
	if expRec.Code != 200 {
		t.Fatalf("export db: %d %s", expRec.Code, expRec.Body.String())
	}
	snapshotB64 := base64.StdEncoding.EncodeToString(expRec.Body.Bytes())

	// Add an accidental bad row
	_, _ = db.Exec(`INSERT INTO orders(title, owner_id) VALUES('Accidental Bad Row', 1)`)

	// 1. Two-person approval for database.restore
	r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/databases/ledger/%d/restore-request", tid), map[string]any{
		"reason":     "Rollback accidental import",
		"dataBase64": snapshotB64,
	}, o1, nil)
	if r.Code != 201 {
		t.Fatalf("restore-request: %d %s", r.Code, r.Body.String())
	}
	restoreApprovalID := int64(decodeMap(t, r)["id"].(float64))

	// Self-approval MUST be rejected with 403 selfApprovalForbidden!
	r = doReq(t, p, "POST", fmt.Sprintf("/platform-api/approvals/%d/approve", restoreApprovalID), nil, o1, nil)
	if r.Code != 403 || decodeMap(t, r)["code"] != "selfApprovalForbidden" {
		t.Fatalf("expected 403 selfApprovalForbidden, got %d %s", r.Code, r.Body.String())
	}
	// Reader without database.restore permission MUST be rejected!
	r = doReq(t, p, "POST", fmt.Sprintf("/platform-api/approvals/%d/approve", restoreApprovalID), nil, reader, nil)
	if r.Code != 403 {
		t.Fatalf("expected 403 for reader approving restore, got %d", r.Code)
	}
	// Second owner approves -> executes restore atomically!
	r = doReq(t, p, "POST", fmt.Sprintf("/platform-api/approvals/%d/approve", restoreApprovalID), nil, o2, nil)
	if r.Code != 200 || decodeMap(t, r)["status"] != "executed" {
		t.Fatalf("o2 approve restore: %d %s", r.Code, r.Body.String())
	}
	dbAfter, _ := p.Pool().Open("ledger", tid)
	var cnt int
	_ = dbAfter.QueryRow(`SELECT COUNT(*) FROM orders`).Scan(&cnt)
	if cnt != 1 {
		t.Fatalf("expected 1 row after approved restore, got %d", cnt)
	}

	// 2. Two-person approval for tenant.delete (requires tenant closed first!)
	r = doReq(t, p, "POST", fmt.Sprintf("/platform-api/tenants/%d/delete-request", tid), map[string]any{"reason": "Customer requested"}, o1, nil)
	if r.Code != 409 {
		t.Fatalf("expected 409 when requesting delete on active tenant, got %d", r.Code)
	}
	// Transition active -> closed (requires reason!)
	r = doReq(t, p, "POST", fmt.Sprintf("/platform-api/tenants/%d/state", tid), map[string]any{"state": "closed", "reason": "Closing account"}, o1, nil)
	if r.Code != 200 {
		t.Fatalf("close tenant: %d %s", r.Code, r.Body.String())
	}
	// Request delete
	r = doReq(t, p, "POST", fmt.Sprintf("/platform-api/tenants/%d/delete-request", tid), map[string]any{"reason": "GDPR erasure"}, o1, nil)
	if r.Code != 201 {
		t.Fatalf("delete-request: %d %s", r.Code, r.Body.String())
	}
	delApprovalID := int64(decodeMap(t, r)["id"].(float64))

	// Self-approval rejected
	if r := doReq(t, p, "POST", fmt.Sprintf("/platform-api/approvals/%d/approve", delApprovalID), nil, o1, nil); r.Code != 403 {
		t.Fatalf("expected 403 self-approval on tenant delete, got %d", r.Code)
	}
	// Second owner approves -> deletes tenant DB & marks tenant deleted!
	r = doReq(t, p, "POST", fmt.Sprintf("/platform-api/approvals/%d/approve", delApprovalID), nil, o2, nil)
	if r.Code != 200 {
		t.Fatalf("o2 approve delete: %d %s", r.Code, r.Body.String())
	}
	tenantInfo, _ := p.GetTenant(tid)
	if tenantInfo.State != TenantDeleted {
		t.Fatalf("expected tenant state deleted, got %s", tenantInfo.State)
	}
	st, _ := p.Pool().Stats("ledger", tid)
	if st.Exists {
		t.Fatal("expected tenant ledger DB file to be deleted")
	}

	// Verify immutable audit log recorded BOTH requestedBy and approvedBy!
	auditRec := doReq(t, p, "GET", "/platform-api/audit?action=tenant.delete", nil, o2, nil)
	items := decodeMap(t, auditRec)["items"].([]any)
	if len(items) != 1 {
		t.Fatalf("expected 1 tenant.delete audit row, got %d", len(items))
	}
	detail := items[0].(map[string]any)["detail"].(map[string]any)
	if detail["requestedBy"] == nil || detail["approvedBy"] == nil || detail["requestedBy"] == detail["approvedBy"] {
		t.Fatalf("expected distinct requestedBy and approvedBy in audit detail: %+v", detail)
	}
}

func TestStaffExpiringGrantsAndSupportConsent(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()

	_, _ = p.CreateStaff("owner@platform.test", "Owner", "pass12345", "owner")
	supportID, _ := p.CreateStaff("sup@platform.test", "Support", "pass12345", "support")

	ownerCookies, _ := signInStaffWith2FA(t, p, clk, "owner@platform.test", "pass12345")
	supCookies, _ := signInStaffWith2FA(t, p, clk, "sup@platform.test", "pass12345")

	// Support lacks flags.write -> 403
	r := doReq(t, p, "PUT", "/platform-api/flags/ledger/beta", map[string]any{"rolloutPct": 10}, supCookies, nil)
	if r.Code != 403 {
		t.Fatalf("expected 403 before grant, got %d", r.Code)
	}

	// Owner gives Support a 30-minute time-limited grant for flags.write
	r = doReq(t, p, "POST", fmt.Sprintf("/platform-api/staff/%d/grants", supportID), map[string]any{
		"permission":      "flags.write",
		"reason":          "Incident hotfix",
		"durationMinutes": 30,
	}, ownerCookies, nil)
	if r.Code != 201 {
		t.Fatalf("create grant: %d %s", r.Code, r.Body.String())
	}

	// Support can now write flags!
	r = doReq(t, p, "PUT", "/platform-api/flags/ledger/beta", map[string]any{"rolloutPct": 10}, supCookies, nil)
	if r.Code != 200 {
		t.Fatalf("expected 200 with active grant, got %d %s", r.Code, r.Body.String())
	}

	// Advance clock 31 minutes -> grant auto-expires!
	clk.Advance(31 * time.Minute)
	r = doReq(t, p, "PUT", "/platform-api/flags/ledger/beta", map[string]any{"rolloutPct": 20}, supCookies, nil)
	if r.Code != 403 {
		t.Fatalf("expected 403 after grant expiry, got %d", r.Code)
	}

	// Support consent workflow
	tid, _ := p.CreateTenant("cust", "Customer AS", TenantActive, "")
	adminUID, _ := p.CreateUser("admin@cust.test", "Cust Admin", "pass12345")
	_ = p.AddMembership(tid, adminUID, "", "")
	admRole, _ := p.CreateRole(tid, "*", "Admin", nil, nil, true)
	_ = p.AssignRole(tid, adminUID, admRole)
	adminRec := doReq(t, p, "POST", "/api/session", map[string]any{"email": "admin@cust.test", "password": "pass12345"}, nil, nil)
	adminCookies := adminRec.Result().Cookies()

	// Without consent -> 403 supportConsentRequired!
	r = doReq(t, p, "GET", fmt.Sprintf("/platform-api/support/tenants/%d", tid), nil, supCookies, nil)
	if r.Code != 403 || decodeMap(t, r)["code"] != "supportConsentRequired" {
		t.Fatalf("expected 403 supportConsentRequired, got %d %s", r.Code, r.Body.String())
	}

	// Support requests access for 15 minutes
	r = doReq(t, p, "POST", "/platform-api/support/requests", map[string]any{
		"tenantId": tid, "reason": "Investigate invoice bug", "durationMinutes": 15,
	}, supCookies, nil)
	if r.Code != 201 {
		t.Fatalf("create support req: %d %s", r.Code, r.Body.String())
	}
	reqID := int64(decodeMap(t, r)["id"].(float64))

	// Still refused while pending
	if r := doReq(t, p, "GET", fmt.Sprintf("/platform-api/support/tenants/%d", tid), nil, supCookies, nil); r.Code != 403 {
		t.Fatalf("expected 403 while pending, got %d", r.Code)
	}

	// Tenant admin approves support request!
	r = doReq(t, p, "POST", fmt.Sprintf("/account-api/support-requests/%d/approve", reqID), nil, adminCookies, nil)
	if r.Code != 200 {
		t.Fatalf("approve support req: %d %s", r.Code, r.Body.String())
	}

	// Support can now inspect tenant!
	r = doReq(t, p, "GET", fmt.Sprintf("/platform-api/support/tenants/%d", tid), nil, supCookies, nil)
	if r.Code != 200 {
		t.Fatalf("expected 200 after consent, got %d %s", r.Code, r.Body.String())
	}

	// Advance clock 16 minutes -> consent auto-expires!
	clk.Advance(16 * time.Minute)
	r = doReq(t, p, "GET", fmt.Sprintf("/platform-api/support/tenants/%d", tid), nil, supCookies, nil)
	if r.Code != 403 {
		t.Fatalf("expected 403 after consent expiry, got %d", r.Code)
	}
}
