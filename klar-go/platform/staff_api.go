package platform

import (
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"mime"
	"net/http"
	"os"
	"sort"
	"strconv"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// AllStaffPermissions is the fixed vocabulary of platform staff permissions.
var AllStaffPermissions = []string{
	"tenant.read",
	"tenant.write",
	"tenant.suspend",
	"tenant.delete",
	"user.read",
	"user.lock",
	"support.view",
	"support.act",
	"billing.read",
	"billing.adjust",
	"flags.write",
	"database.read",
	"database.export",
	"database.restore",
	"audit.read",
	"staff.manage",
}

var validStaffPermSet = func() map[string]bool {
	m := make(map[string]bool, len(AllStaffPermissions))
	for _, perm := range AllStaffPermissions {
		m[perm] = true
	}
	return m
}()

var builtinStaffRoles = map[string][]string{
	"read": {
		"tenant.read", "user.read", "billing.read", "database.read", "audit.read",
	},
	"support": {
		"tenant.read", "user.read", "user.lock", "support.view", "support.act", "audit.read",
	},
	"operations": {
		"tenant.read", "tenant.write", "tenant.suspend", "user.read",
		"database.read", "database.export", "database.restore", "flags.write", "audit.read",
	},
	"finance": {
		"tenant.read", "billing.read", "billing.adjust", "audit.read",
	},
	"owner": AllStaffPermissions,
}

// StaffMember describes a platform staff account (completely separate from tenant users).
type StaffMember struct {
	ID                int64    `json:"id"`
	Email             string   `json:"email"`
	Name              string   `json:"name"`
	Role              string   `json:"role"`
	CustomPermissions []string `json:"customPermissions"`
	ScopedTenants     []int64  `json:"scopedTenants"`
	ScopedApps        []string `json:"scopedApps"`
	TOTPEnabled       bool     `json:"totpEnabled"`
	Active            bool     `json:"active"`
	CreatedAt         string   `json:"createdAt"`
	UpdatedAt         string   `json:"updatedAt"`
}

type staffSession struct {
	TokenHash    string
	StaffID      int64
	CreatedAt    time.Time
	ExpiresAt    time.Time
	LastSeenAt   time.Time
	Address      string
	SecondFactor time.Time
}

func (p *Platform) registerStaffRoutes() {
	// Authentication & mandatory TOTP 2FA setup/confirm (allowed before second_factor_at is set).
	p.mux.HandleFunc("POST /platform-api/session", p.handleStaffSignIn)
	p.mux.HandleFunc("GET /platform-api/session", p.handleStaffSessionGet)
	p.mux.HandleFunc("DELETE /platform-api/session", p.handleStaffSignOut)
	p.mux.HandleFunc("POST /platform-api/totp/setup", p.handleStaffTOTPSetup)
	p.mux.HandleFunc("POST /platform-api/totp/confirm", p.handleStaffTOTPConfirm)

	// Overview
	p.mux.HandleFunc("GET /platform-api/overview", p.staffHandler("tenant.read", p.handleStaffOverview))

	// Tenants CRUD & lifecycle
	p.mux.HandleFunc("GET /platform-api/tenants", p.staffHandler("tenant.read", p.handleStaffListTenants))
	p.mux.HandleFunc("POST /platform-api/tenants", p.staffHandler("tenant.write", p.handleStaffCreateTenant))
	p.mux.HandleFunc("GET /platform-api/tenants/{id}", p.staffTenantHandler("tenant.read", p.handleStaffGetTenant))
	p.mux.HandleFunc("PATCH /platform-api/tenants/{id}", p.staffTenantHandler("tenant.write", p.handleStaffUpdateTenant))
	p.mux.HandleFunc("POST /platform-api/tenants/{id}/state", p.staffHandler("", p.handleStaffTransitionTenant))
	p.mux.HandleFunc("POST /platform-api/tenants/{id}/apps", p.staffTenantHandler("tenant.write", p.handleStaffSetTenantApp))
	p.mux.HandleFunc("POST /platform-api/tenants/{id}/delete-request", p.staffTenantHandler("tenant.delete", p.handleStaffRequestTenantDelete))

	// Cross-tenant users
	p.mux.HandleFunc("GET /platform-api/users", p.staffHandler("user.read", p.handleStaffListUsers))
	p.mux.HandleFunc("POST /platform-api/users/{id}/lock", p.staffTenantHandler("user.lock", p.handleStaffLockUser))
	p.mux.HandleFunc("POST /platform-api/users/{id}/unlock", p.staffTenantHandler("user.lock", p.handleStaffUnlockUser))
	p.mux.HandleFunc("POST /platform-api/users/{id}/end-sessions", p.staffTenantHandler("user.lock", p.handleStaffEndUserSessions))

	// Mounted apps
	p.mux.HandleFunc("GET /platform-api/apps", p.staffHandler("tenant.read", p.handleStaffListApps))

	// Tenant databases
	p.mux.HandleFunc("GET /platform-api/databases", p.staffHandler("database.read", p.handleStaffListDatabases))
	p.mux.HandleFunc("GET /platform-api/databases/{app}/{tenant}/export", p.staffTenantHandler("database.export", p.handleStaffExportDatabase))
	p.mux.HandleFunc("POST /platform-api/databases/{app}/{tenant}/restore-request", p.staffTenantHandler("database.restore", p.handleStaffRequestDatabaseRestore))

	// Two-person approvals
	p.mux.HandleFunc("GET /platform-api/approvals", p.staffHandler("audit.read", p.handleStaffListApprovals))
	p.mux.HandleFunc("POST /platform-api/approvals/{id}/approve", p.staffHandler("", p.handleStaffApprove))
	p.mux.HandleFunc("POST /platform-api/approvals/{id}/reject", p.staffHandler("", p.handleStaffReject))

	// Plans
	p.mux.HandleFunc("GET /platform-api/plans", p.staffHandler("billing.read", p.handleStaffListPlans))
	p.mux.HandleFunc("PUT /platform-api/plans/{key}", p.staffHandler("billing.adjust", p.handleStaffUpsertPlan))

	// Feature flags
	p.mux.HandleFunc("GET /platform-api/flags", p.staffHandler("tenant.read", p.handleStaffListFlags))
	p.mux.HandleFunc("PUT /platform-api/flags/{app}/{key}", p.staffHandler("flags.write", p.handleStaffUpsertFlag))
	p.mux.HandleFunc("PUT /platform-api/flags/{app}/{key}/overrides/{tenant}", p.staffTenantHandler("flags.write", p.handleStaffSetFlagOverride))
	p.mux.HandleFunc("DELETE /platform-api/flags/{app}/{key}/overrides/{tenant}", p.staffTenantHandler("flags.write", p.handleStaffDeleteFlagOverride))

	// Support requests & consent-enforced inspection
	p.mux.HandleFunc("GET /platform-api/support/requests", p.staffHandler("support.view", p.handleStaffListSupportRequests))
	p.mux.HandleFunc("POST /platform-api/support/requests", p.staffTenantHandler("support.view", p.handleStaffCreateSupportRequest))
	p.mux.HandleFunc("GET /platform-api/support/tenants/{tenant}", p.staffTenantHandler("support.view", p.handleStaffSupportInspectTenant))

	// Staff management & time-limited grants
	p.mux.HandleFunc("GET /platform-api/staff", p.staffHandler("staff.manage", p.handleStaffListStaff))
	p.mux.HandleFunc("POST /platform-api/staff", p.staffHandler("staff.manage", p.handleStaffCreateStaff))
	p.mux.HandleFunc("PATCH /platform-api/staff/{id}", p.staffHandler("staff.manage", p.handleStaffUpdateStaff))
	p.mux.HandleFunc("POST /platform-api/staff/{id}/deactivate", p.staffHandler("staff.manage", p.handleStaffDeactivateStaff))
	p.mux.HandleFunc("POST /platform-api/staff/{id}/grants", p.staffHandler("staff.manage", p.handleStaffCreateGrant))
	p.mux.HandleFunc("DELETE /platform-api/staff/{id}/grants/{grantId}", p.staffHandler("staff.manage", p.handleStaffRevokeGrant))

	// Immutable audit log
	p.mux.HandleFunc("GET /platform-api/audit", p.staffHandler("audit.read", p.handleStaffListAudit))
}

func (p *Platform) setStaffCookie(w http.ResponseWriter, r *http.Request, value string, maxAge int) {
	http.SetCookie(w, &http.Cookie{
		Name:     StaffSessionCookie,
		Value:    value,
		Path:     "/platform-api",
		MaxAge:   maxAge,
		HttpOnly: true,
		SameSite: http.SameSiteStrictMode,
		Secure:   p.cfg.CookieSecure || r.TLS != nil,
	})
}

func (p *Platform) loadStaff(db klar.DB, staffID int64) (StaffMember, error) {
	if db == nil {
		db = p.db
	}
	var s StaffMember
	var customRaw, tenantsRaw, appsRaw string
	var totpEn, active int
	err := db.QueryRow(
		`SELECT id, email, name, role, custom_permissions_json, scoped_tenants_json, scoped_apps_json,
		        totp_enabled, active, created_at, updated_at
		 FROM platform_staff WHERE id=?`,
		staffID,
	).Scan(&s.ID, &s.Email, &s.Name, &s.Role, &customRaw, &tenantsRaw, &appsRaw, &totpEn, &active, &s.CreatedAt, &s.UpdatedAt)
	if err != nil {
		return StaffMember{}, err
	}
	s.TOTPEnabled = totpEn != 0
	s.Active = active != 0
	s.CustomPermissions = []string{}
	_ = json.Unmarshal([]byte(customRaw), &s.CustomPermissions)
	s.ScopedTenants = []int64{}
	_ = json.Unmarshal([]byte(tenantsRaw), &s.ScopedTenants)
	s.ScopedApps = []string{}
	_ = json.Unmarshal([]byte(appsRaw), &s.ScopedApps)
	return s, nil
}

func (p *Platform) authenticateStaffCookie(r *http.Request) (StaffMember, staffSession, error) {
	cookie, err := r.Cookie(StaffSessionCookie)
	if err != nil || cookie.Value == "" {
		return StaffMember{}, staffSession{}, newProblem(r, http.StatusUnauthorized, "unauthenticated",
			"Staff sign-in is required.", "Ansattinnlogging er påkrevd.")
	}
	ended := newProblem(r, http.StatusUnauthorized, "unauthenticated",
		"Your staff session has ended. Sign in again.", "Ansattøkten er avsluttet. Logg inn på nytt.")

	tokHash := hashToken(cookie.Value)
	var ss staffSession
	var created, expires, lastSeen string
	var sf sql.NullString
	err = p.db.QueryRow(
		`SELECT staff_id, created_at, expires_at, last_seen_at, address, second_factor_at
		 FROM platform_staff_sessions WHERE token_hash=?`,
		tokHash,
	).Scan(&ss.StaffID, &created, &expires, &lastSeen, &ss.Address, &sf)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && expires <= stamp(p.now())) {
		return StaffMember{}, staffSession{}, ended
	}
	if err != nil {
		return StaffMember{}, staffSession{}, err
	}
	ss.TokenHash = tokHash
	ss.CreatedAt = parseMoment(created)
	ss.ExpiresAt = parseMoment(expires)
	ss.LastSeenAt = parseMoment(lastSeen)
	ss.SecondFactor = parseMoment(sf.String)

	staff, err := p.loadStaff(p.db, ss.StaffID)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && !staff.Active) {
		return StaffMember{}, staffSession{}, ended
	}
	if err != nil {
		return StaffMember{}, staffSession{}, err
	}
	if now := p.now(); now.Sub(ss.LastSeenAt) >= time.Minute {
		_, _ = p.db.Exec(`UPDATE platform_staff_sessions SET last_seen_at=?, address=? WHERE token_hash=?`,
			stamp(now), remoteHost(r), tokHash)
	}
	return staff, ss, nil
}

// staffEffectivePermissions computes all permissions held by staff from built-in role + custom permissions + active grants.
func (p *Platform) staffEffectivePermissions(staff StaffMember, tenantID int64) (map[string]bool, error) {
	perms := map[string]bool{}
	for _, perm := range builtinStaffRoles[staff.Role] {
		perms[perm] = true
	}
	for _, perm := range staff.CustomPermissions {
		if validStaffPermSet[perm] {
			perms[perm] = true
		}
	}
	// Add non-expired, non-revoked time-limited grants.
	rows, err := p.db.Query(
		`SELECT permission, tenant_id FROM platform_staff_grants
		 WHERE staff_id=? AND revoked_at IS NULL AND expires_at > ?`,
		staff.ID, stamp(p.now()),
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var perm string
		var gtid sql.NullInt64
		if err := rows.Scan(&perm, &gtid); err != nil {
			return nil, err
		}
		if !validStaffPermSet[perm] {
			continue
		}
		if gtid.Valid && gtid.Int64 > 0 && tenantID > 0 && gtid.Int64 != tenantID {
			continue
		}
		if gtid.Valid && gtid.Int64 > 0 && tenantID == 0 {
			// Tenant-scoped grant still grants access to the route (tenant check happens on the tenantID).
			perms[perm] = true
			continue
		}
		perms[perm] = true
	}
	return perms, rows.Err()
}

func (p *Platform) staffHasPermission(staff StaffMember, perm string, tenantID int64, appName string) (bool, error) {
	if !staff.Active {
		return false, nil
	}
	// Check explicit tenant scope restriction if configured (unless a grant explicitly covers that tenant).
	if tenantID > 0 && len(staff.ScopedTenants) > 0 {
		inScope := false
		for _, id := range staff.ScopedTenants {
			if id == tenantID {
				inScope = true
				break
			}
		}
		if !inScope {
			// Check if an active tenant-specific grant explicitly covers (staff, perm, tenantID).
			var cnt int
			_ = p.db.QueryRow(
				`SELECT COUNT(*) FROM platform_staff_grants
				 WHERE staff_id=? AND permission=? AND tenant_id=? AND revoked_at IS NULL AND expires_at > ?`,
				staff.ID, perm, tenantID, stamp(p.now()),
			).Scan(&cnt)
			if cnt == 0 {
				return false, nil
			}
		}
	}
	if appName != "" && len(staff.ScopedApps) > 0 {
		inApp := false
		for _, a := range staff.ScopedApps {
			if a == appName {
				inApp = true
				break
			}
		}
		if !inApp {
			return false, nil
		}
	}

	// Check built-in role & custom permissions.
	for _, rp := range builtinStaffRoles[staff.Role] {
		if rp == perm {
			return true, nil
		}
	}
	for _, cp := range staff.CustomPermissions {
		if cp == perm {
			return true, nil
		}
	}
	// Check active, non-expired time-limited grants.
	var grantCount int
	err := p.db.QueryRow(
		`SELECT COUNT(*) FROM platform_staff_grants
		 WHERE staff_id=? AND permission=? AND revoked_at IS NULL AND expires_at > ?
		   AND (tenant_id IS NULL OR tenant_id = 0 OR tenant_id = ?)`,
		staff.ID, perm, stamp(p.now()), tenantID,
	).Scan(&grantCount)
	if err != nil {
		return false, err
	}
	return grantCount > 0, nil
}

func (p *Platform) staffCanScopeTenant(staff StaffMember, tenantID int64) bool {
	if len(staff.ScopedTenants) == 0 {
		return true
	}
	for _, id := range staff.ScopedTenants {
		if id == tenantID {
			return true
		}
	}
	return false
}

func (p *Platform) staffCanScopeApp(staff StaffMember, appName string) bool {
	if len(staff.ScopedApps) == 0 {
		return true
	}
	for _, a := range staff.ScopedApps {
		if a == appName {
			return true
		}
	}
	return false
}

// staffPermanentPermissions returns only permissions permanently held by staff via
// built-in role and custom permissions (explicitly excluding temporary grants).
func staffPermanentPermissions(staff StaffMember) map[string]bool {
	perms := map[string]bool{}
	for _, perm := range builtinStaffRoles[staff.Role] {
		perms[perm] = true
	}
	for _, perm := range staff.CustomPermissions {
		if validStaffPermSet[perm] {
			perms[perm] = true
		}
	}
	return perms
}

// staffHasAnyGrant reports whether staff holds perm via role, custom permissions,
// OR any active time-limited grant (including tenant-scoped grants). Used only for
// route-level pre-checks on tenant-scoped endpoints that enforce strict tenant/app
// checks via staffHasPermission inside the handler.
func (p *Platform) staffHasAnyGrant(staff StaffMember, perm string) (bool, error) {
	if !staff.Active {
		return false, nil
	}
	if staffPermanentPermissions(staff)[perm] {
		return true, nil
	}
	var cnt int
	err := p.db.QueryRow(
		`SELECT COUNT(*) FROM platform_staff_grants
		 WHERE staff_id=? AND permission=? AND revoked_at IS NULL AND expires_at > ?`,
		staff.ID, perm, stamp(p.now()),
	).Scan(&cnt)
	if err != nil {
		return false, err
	}
	return cnt > 0, nil
}

func validateStaffPermissionsCeiling(r *http.Request, caller StaffMember, role string, customPerms []string) error {
	callerPerms := staffPermanentPermissions(caller)
	for _, perm := range builtinStaffRoles[role] {
		if !callerPerms[perm] {
			return newProblem(r, http.StatusForbidden, "privilegeEscalation",
				"You cannot assign a role containing permission "+perm+" that you do not permanently hold.",
				"Du kan ikke tildele en rolle som inneholder rettigheten "+perm+" som du ikke permanent har selv.")
		}
	}
	for _, perm := range customPerms {
		if !callerPerms[perm] {
			return newProblem(r, http.StatusForbidden, "privilegeEscalation",
				"You cannot assign permission "+perm+" that you do not permanently hold.",
				"Du kan ikke tildele rettigheten "+perm+" som du ikke permanent har selv.")
		}
	}
	return nil
}

func validateStaffScopeSubset(r *http.Request, caller StaffMember, targetTenants []int64, targetApps []string) error {
	if len(caller.ScopedTenants) > 0 {
		if len(targetTenants) == 0 {
			return newProblem(r, http.StatusForbidden, "privilegeEscalation",
				"You cannot grant unscoped tenant access when your own account is tenant-scoped.",
				"Du kan ikke gi ubegrenset leietakertilgang når kontoen din er avgrenset til spesifikke leietakere.")
		}
		allowed := make(map[int64]bool, len(caller.ScopedTenants))
		for _, id := range caller.ScopedTenants {
			allowed[id] = true
		}
		for _, id := range targetTenants {
			if !allowed[id] {
				return newProblem(r, http.StatusForbidden, "privilegeEscalation",
					"You cannot grant access to tenants outside your own scope.",
					"Du kan ikke gi tilgang til leietakere utenfor ditt eget område.")
			}
		}
	}
	if len(caller.ScopedApps) > 0 {
		if len(targetApps) == 0 {
			return newProblem(r, http.StatusForbidden, "privilegeEscalation",
				"You cannot grant unscoped app access when your own account is app-scoped.",
				"Du kan ikke gi ubegrenset applikasjonstilgang når kontoen din er avgrenset til spesifikke applikasjoner.")
		}
		allowed := make(map[string]bool, len(caller.ScopedApps))
		for _, a := range caller.ScopedApps {
			allowed[a] = true
		}
		for _, a := range targetApps {
			if !allowed[a] {
				return newProblem(r, http.StatusForbidden, "privilegeEscalation",
					"You cannot grant access to applications outside your own scope.",
					"Du kan ikke gi tilgang til applikasjoner utenfor ditt eget område.")
			}
		}
	}
	return nil
}

func (p *Platform) staffCanActOnUser(r *http.Request, staff StaffMember, perm string, targetUserID int64) error {
	var exists int
	if err := p.db.QueryRow(`SELECT COUNT(*) FROM platform_users WHERE id=?`, targetUserID).Scan(&exists); err != nil {
		return err
	}
	if exists == 0 {
		return notFoundProblem(r)
	}
	rows, err := p.db.Query(`SELECT tenant_id FROM platform_memberships WHERE user_id=?`, targetUserID)
	if err != nil {
		return err
	}
	var tenantIDs []int64
	for rows.Next() {
		var tid int64
		if err := rows.Scan(&tid); err != nil {
			rows.Close()
			return err
		}
		tenantIDs = append(tenantIDs, tid)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}

	if len(staff.ScopedTenants) > 0 {
		if len(tenantIDs) == 0 {
			return newProblem(r, http.StatusForbidden, "forbidden",
				"Target user is outside your tenant scope.", "Brukeren er utenfor ditt leietakerområde.")
		}
		for _, tid := range tenantIDs {
			if !p.staffCanScopeTenant(staff, tid) {
				return newProblem(r, http.StatusForbidden, "forbidden",
					"Target user belongs to tenants outside your scope.", "Brukeren tilhører leietakere utenfor ditt område.")
			}
		}
	}

	if len(tenantIDs) == 0 {
		ok, err := p.staffHasPermission(staff, perm, 0, "")
		if err != nil {
			return err
		}
		if !ok {
			return newProblem(r, http.StatusForbidden, "forbidden",
				"Your staff role does not permit "+perm+".", "Ansattrollen din har ikke lov til "+perm+".")
		}
		return nil
	}
	for _, tid := range tenantIDs {
		ok, err := p.staffHasPermission(staff, perm, tid, "")
		if err != nil {
			return err
		}
		if !ok {
			return newProblem(r, http.StatusForbidden, "forbidden",
				"Target user belongs to tenants outside your "+perm+" permission.",
				"Brukeren tilhører leietakere utenfor din "+perm+"-rettighet.")
		}
	}
	return nil
}

func sqlInInt64(ids []int64) (string, []any) {
	ph := make([]string, len(ids))
	args := make([]any, len(ids))
	for i, id := range ids {
		ph[i] = "?"
		args[i] = id
	}
	return "(" + strings.Join(ph, ",") + ")", args
}

func sqlInString(vals []string) (string, []any) {
	ph := make([]string, len(vals))
	args := make([]any, len(vals))
	for i, v := range vals {
		ph[i] = "?"
		args[i] = v
	}
	return "(" + strings.Join(ph, ",") + ")", args
}

func tenantPlatformMetadata(t TenantInfo) map[string]any {
	m := map[string]any{
		"id":        t.ID,
		"slug":      t.Slug,
		"name":      t.Name,
		"state":     t.State,
		"planKey":   t.PlanKey,
		"createdAt": t.CreatedAt,
		"updatedAt": t.UpdatedAt,
	}
	if t.DeletedAt != "" {
		m["deletedAt"] = t.DeletedAt
	}
	return m
}

func staffRedactedBefore2FA(s StaffMember) map[string]any {
	return map[string]any{
		"id":          s.ID,
		"email":       s.Email,
		"name":        s.Name,
		"totpEnabled": s.TOTPEnabled,
		"active":      s.Active,
	}
}

func (p *Platform) staffHandler(perm string, fn func(w http.ResponseWriter, r *http.Request, staff StaffMember)) http.HandlerFunc {
	return p.staffHandlerInternal(perm, false, fn)
}

func (p *Platform) staffTenantHandler(perm string, fn func(w http.ResponseWriter, r *http.Request, staff StaffMember)) http.HandlerFunc {
	return p.staffHandlerInternal(perm, true, fn)
}

func (p *Platform) staffHandlerInternal(perm string, allowTenantScopedGrant bool, fn func(w http.ResponseWriter, r *http.Request, staff StaffMember)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if err := p.checkOrigin(r); err != nil {
			writeProblem(w, r, err)
			return
		}
		staff, ss, err := p.authenticateStaffCookie(r)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		// Mandatory TOTP 2FA gate for all staff admin routes.
		if ss.SecondFactor.IsZero() {
			writeProblem(w, r, newProblem(r, http.StatusForbidden, "secondFactorRequired",
				"Two-factor verification is required for platform staff.",
				"Tofaktorbekreftelse er påkrevd for plattformansatte."))
			return
		}
		if perm != "" {
			var ok bool
			if allowTenantScopedGrant {
				ok, err = p.staffHasAnyGrant(staff, perm)
			} else {
				ok, err = p.staffHasPermission(staff, perm, 0, "")
			}
			if err != nil {
				writeProblem(w, r, err)
				return
			}
			if !ok {
				writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden",
					"Your staff role does not permit "+perm+".",
					"Ansattrollen din har ikke lov til "+perm+"."))
				return
			}
		}
		fn(w, r, staff)
	}
}

func (p *Platform) handleStaffSignIn(w http.ResponseWriter, r *http.Request) {
	if err := p.checkOrigin(r); err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	email := normalizeEmail(in.Email)
	fields := map[string]string{}
	if email == "" {
		fields["email"] = say(r, "Enter an email address.", "Skriv inn en e-postadresse.")
	}
	if in.Password == "" {
		fields["password"] = say(r, "Enter a password.", "Skriv inn et passord.")
	}
	if len(fields) > 0 {
		writeProblem(w, r, validationProblem(r, fields))
		return
	}

	now := p.now()
	ip := clientIP(r)
	if p.staffThrottle.tooMany(email, now) || (ip != "" && p.ipThrottle.tooMany(ip, now)) {
		writeProblem(w, r, newProblem(r, http.StatusTooManyRequests, "tooManyAttempts",
			"Too many attempts. Wait a minute and try again.",
			"For mange forsøk. Vent ett minutt og prøv igjen."))
		return
	}

	var id int64
	var name, pwHash string
	var active int
	err := p.db.QueryRow(
		`SELECT id, name, password_hash, active FROM platform_staff WHERE email=?`,
		email,
	).Scan(&id, &name, &pwHash, &active)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, err)
		return
	}
	known := err == nil && active != 0
	if !known {
		pwHash = decoyHash()
	}
	if !klar.CheckPassword(in.Password, pwHash) || !known {
		p.staffThrottle.record(email, now)
		if ip != "" {
			p.ipThrottle.record(ip, now)
		}
		_ = p.WriteAudit(p.db, "staff", 0, email, nil, "", "staff.auth_failed", "staff", "0", "", map[string]string{"email": email})
		writeProblem(w, r, newProblem(r, http.StatusUnauthorized, "badCredentials",
			"The email or password is wrong.",
			"E-posten eller passordet er feil."))
		return
	}

	if oldCookie, err := r.Cookie(StaffSessionCookie); err == nil && oldCookie.Value != "" {
		_, _ = p.db.Exec(`DELETE FROM platform_staff_sessions WHERE token_hash=?`, hashToken(oldCookie.Value))
	}
	_, _ = p.db.Exec(`DELETE FROM platform_staff_sessions WHERE expires_at<=?`, stamp(now))

	token := newToken()
	expiresAt := now.Add(p.cfg.StaffSessionTTL)
	if _, err := p.db.Exec(
		`INSERT INTO platform_staff_sessions(token_hash, staff_id, created_at, expires_at, last_seen_at, address)
		 VALUES(?, ?, ?, ?, ?, ?)`,
		hashToken(token), id, stamp(now), stamp(expiresAt), stamp(now), remoteHost(r),
	); err != nil {
		writeProblem(w, r, err)
		return
	}
	_ = p.WriteAudit(p.db, "staff", id, name, nil, "", "staff.login", "staff", fmt.Sprintf("%d", id), "", nil)

	p.setStaffCookie(w, r, token, int(p.cfg.StaffSessionTTL.Seconds()))
	staff, err := p.loadStaff(p.db, id)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"staff":                staffRedactedBefore2FA(staff),
		"permissions":          []string{},
		"secondFactorVerified": false,
		"secondFactorRequired": true,
	})
}

func (p *Platform) handleStaffSessionGet(w http.ResponseWriter, r *http.Request) {
	staff, ss, err := p.authenticateStaffCookie(r)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	verified := !ss.SecondFactor.IsZero()
	if !verified {
		writeJSON(w, http.StatusOK, map[string]any{
			"staff":                staffRedactedBefore2FA(staff),
			"permissions":          []string{},
			"secondFactorVerified": false,
			"secondFactorRequired": true,
		})
		return
	}
	permsMap, err := p.staffEffectivePermissions(staff, 0)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"staff":                staff,
		"permissions":          mapKeysSorted(permsMap),
		"secondFactorVerified": true,
		"secondFactorRequired": false,
	})
}

func (p *Platform) handleStaffSignOut(w http.ResponseWriter, r *http.Request) {
	if err := p.checkOrigin(r); err != nil {
		writeProblem(w, r, err)
		return
	}
	if cookie, err := r.Cookie(StaffSessionCookie); err == nil && cookie.Value != "" {
		var sid int64
		if err := p.db.QueryRow(
			`DELETE FROM platform_staff_sessions WHERE token_hash=? RETURNING staff_id`,
			hashToken(cookie.Value),
		).Scan(&sid); err == nil {
			var name string
			_ = p.db.QueryRow(`SELECT name FROM platform_staff WHERE id=?`, sid).Scan(&name)
			_ = p.WriteAudit(p.db, "staff", sid, name, nil, "", "staff.logout", "staff", fmt.Sprintf("%d", sid), "", nil)
		}
	}
	p.setStaffCookie(w, r, "", -1)
	w.WriteHeader(http.StatusNoContent)
}

func (p *Platform) handleStaffTOTPSetup(w http.ResponseWriter, r *http.Request) {
	if err := p.checkOrigin(r); err != nil {
		writeProblem(w, r, err)
		return
	}
	staff, _, err := p.authenticateStaffCookie(r)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if staff.TOTPEnabled {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "totpAlreadyEnabled",
			"Two-factor authentication is already enabled.",
			"Tofaktorautentisering er allerede aktivert."))
		return
	}
	secret, err := GenerateTOTPSecret()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if _, err := p.db.Exec(
		`UPDATE platform_staff SET totp_secret=?, totp_last_step=-1, updated_at=? WHERE id=?`,
		secret, stamp(p.now()), staff.ID,
	); err != nil {
		writeProblem(w, r, err)
		return
	}
	uri := TOTPProvisioningURI(p.cfg.Issuer+" Staff", staff.Email, secret)
	writeJSON(w, http.StatusOK, map[string]any{
		"secret": secret,
		"uri":    uri,
	})
}

func (p *Platform) handleStaffTOTPConfirm(w http.ResponseWriter, r *http.Request) {
	if err := p.checkOrigin(r); err != nil {
		writeProblem(w, r, err)
		return
	}
	staff, ss, err := p.authenticateStaffCookie(r)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		Code string `json:"code"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	throttleKey := fmt.Sprintf("staff:%d", staff.ID)
	nowTime := p.now()
	if p.totpThrottle.tooMany(throttleKey, nowTime) {
		writeProblem(w, r, newProblem(r, http.StatusTooManyRequests, "tooManyRequests",
			"Too many failed verification attempts. Wait a few minutes and try again.",
			"For mange mislykkede bekreftelsesforsøk. Vent noen minutter og prøv igjen."))
		return
	}

	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()

	var secret string
	var lastStep int64
	if err := tx.QueryRow(`SELECT totp_secret, totp_last_step FROM platform_staff WHERE id=?`, staff.ID).Scan(&secret, &lastStep); err != nil {
		writeProblem(w, r, err)
		return
	}
	if secret == "" {
		writeProblem(w, r, newProblem(r, http.StatusBadRequest, "totpNotSetup",
			"Set up two-factor authentication first.",
			"Sett opp tofaktorautentisering først."))
		return
	}
	step, ok := VerifyTOTP(secret, in.Code, nowTime, lastStep)
	if !ok {
		_ = tx.Rollback()
		p.totpThrottle.record(throttleKey, nowTime)
		_ = p.WriteAudit(p.db, "staff", staff.ID, staff.Name, nil, "", "staff.totp_failed", "staff", fmt.Sprintf("%d", staff.ID), "", nil)
		writeProblem(w, r, newProblem(r, http.StatusUnauthorized, "invalidCode",
			"The verification code is invalid or already used.",
			"Bekreftelseskoden er ugyldig eller allerede brukt."))
		return
	}
	now := stamp(nowTime)
	if _, err := tx.Exec(`UPDATE platform_staff SET totp_enabled=1, totp_last_step=?, updated_at=? WHERE id=?`, step, now, staff.ID); err != nil {
		writeProblem(w, r, err)
		return
	}
	if _, err := tx.Exec(`UPDATE platform_staff_sessions SET second_factor_at=? WHERE token_hash=?`, now, ss.TokenHash); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, nil, "", "staff.totp_confirmed", "staff", fmt.Sprintf("%d", staff.ID), "", nil); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	updated, err := p.loadStaff(p.db, staff.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	permsMap, _ := p.staffEffectivePermissions(updated, 0)
	writeJSON(w, http.StatusOK, map[string]any{
		"staff":                updated,
		"permissions":          mapKeysSorted(permsMap),
		"secondFactorVerified": true,
		"secondFactorRequired": false,
	})
}

// --- Overview ---

func (p *Platform) handleStaffOverview(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	byState := map[string]int{
		"trial": 0, "active": 0, "suspended": 0, "closed": 0, "deleted": 0,
	}
	var rows *sql.Rows
	var err error
	if len(staff.ScopedTenants) > 0 {
		inSQL, args := sqlInInt64(staff.ScopedTenants)
		rows, err = p.db.Query(`SELECT state, COUNT(*) FROM platform_tenants WHERE id IN `+inSQL+` GROUP BY state`, args...)
	} else {
		rows, err = p.db.Query(`SELECT state, COUNT(*) FROM platform_tenants GROUP BY state`)
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	for rows.Next() {
		var st string
		var cnt int
		if err := rows.Scan(&st, &cnt); err == nil {
			byState[st] = cnt
		}
	}
	rows.Close()

	var activeUsers, mrrMinor, pendingApprovals, pendingSupport int64
	if len(staff.ScopedTenants) > 0 {
		inSQL, args := sqlInInt64(staff.ScopedTenants)
		_ = p.db.QueryRow(`
			SELECT COUNT(DISTINCT u.id)
			FROM platform_users u
			JOIN platform_memberships m ON m.user_id = u.id
			WHERE m.tenant_id IN `+inSQL+` AND u.locked_at IS NULL AND u.disabled_at IS NULL`, args...).Scan(&activeUsers)
		_ = p.db.QueryRow(`
			SELECT COALESCE(SUM(pl.price_minor), 0)
			FROM platform_tenants t
			JOIN platform_plans pl ON pl.key = t.plan_key
			WHERE t.state = 'active' AND t.id IN `+inSQL, args...).Scan(&mrrMinor)
		if len(staff.ScopedApps) > 0 {
			appIn, appArgs := sqlInString(staff.ScopedApps)
			allArgs := append(append([]any{}, args...), appArgs...)
			_ = p.db.QueryRow(`
				SELECT COUNT(*) FROM platform_approvals
				WHERE status='pending' AND target_tenant_id IN `+inSQL+` AND (target_app='' OR target_app IN `+appIn+`)`, allArgs...).Scan(&pendingApprovals)
		} else {
			_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_approvals WHERE status='pending' AND target_tenant_id IN `+inSQL, args...).Scan(&pendingApprovals)
		}
		_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_support_requests WHERE status='pending' AND tenant_id IN `+inSQL, args...).Scan(&pendingSupport)
	} else {
		_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_users WHERE locked_at IS NULL AND disabled_at IS NULL`).Scan(&activeUsers)
		_ = p.db.QueryRow(`
			SELECT COALESCE(SUM(pl.price_minor), 0)
			FROM platform_tenants t
			JOIN platform_plans pl ON pl.key = t.plan_key
			WHERE t.state = 'active'`).Scan(&mrrMinor)
		if len(staff.ScopedApps) > 0 {
			appIn, appArgs := sqlInString(staff.ScopedApps)
			_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_approvals WHERE status='pending' AND (target_app='' OR target_app IN `+appIn+`)`, appArgs...).Scan(&pendingApprovals)
		} else {
			_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_approvals WHERE status='pending'`).Scan(&pendingApprovals)
		}
		_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_support_requests WHERE status='pending'`).Scan(&pendingSupport)
	}

	mountedApps := 0
	for _, a := range p.MountedApps() {
		if p.staffCanScopeApp(staff, a.Name) {
			mountedApps++
		}
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"tenantsByState":   byState,
		"activeUsers":      activeUsers,
		"mrrMinor":         mrrMinor,
		"mountedApps":      mountedApps,
		"pendingApprovals": pendingApprovals,
		"pendingSupport":   pendingSupport,
	})
}

// --- Tenants CRUD & lifecycle ---

func (p *Platform) handleStaffListTenants(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	limit := parseListLimit(r, 200, 1000)
	var rows *sql.Rows
	var err error
	if len(staff.ScopedTenants) > 0 {
		inSQL, args := sqlInInt64(staff.ScopedTenants)
		args = append(args, limit)
		rows, err = p.db.Query(
			`SELECT id, slug, name, state, plan_key, settings_json, security_policy_json, created_at, updated_at, deleted_at
			 FROM platform_tenants WHERE id IN `+inSQL+` ORDER BY id LIMIT ?`,
			args...,
		)
	} else {
		rows, err = p.db.Query(
			`SELECT id, slug, name, state, plan_key, settings_json, security_policy_json, created_at, updated_at, deleted_at
			 FROM platform_tenants ORDER BY id LIMIT ?`,
			limit,
		)
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	type scannedTenant struct {
		tenant      TenantInfo
		settingsRaw string
		policyRaw   string
	}
	var scanned []scannedTenant
	for rows.Next() {
		var t TenantInfo
		var stateStr, settingsRaw, policyRaw string
		var deletedAt sql.NullString
		if err := rows.Scan(&t.ID, &t.Slug, &t.Name, &stateStr, &t.PlanKey, &settingsRaw, &policyRaw, &t.CreatedAt, &t.UpdatedAt, &deletedAt); err != nil {
			writeProblem(w, r, err)
			return
		}
		t.State = TenantState(stateStr)
		t.DeletedAt = deletedAt.String
		scanned = append(scanned, scannedTenant{tenant: t, settingsRaw: settingsRaw, policyRaw: policyRaw})
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		writeProblem(w, r, err)
		return
	}

	out := make([]any, 0, len(scanned))
	for _, s := range scanned {
		t := s.tenant
		hasFull := staff.Role == "owner"
		if !hasFull {
			if ok, _ := p.staffHasPermission(staff, "tenant.write", t.ID, ""); ok {
				hasFull = true
			} else if sup, _ := p.HasSupportAccess(staff.ID, t.ID); sup {
				hasFull = true
			}
		}
		if hasFull {
			t.Settings = map[string]any{}
			_ = json.Unmarshal([]byte(s.settingsRaw), &t.Settings)
			_ = json.Unmarshal([]byte(s.policyRaw), &t.SecurityPolicy)
			out = append(out, t)
		} else {
			out = append(out, tenantPlatformMetadata(t))
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": out, "total": len(out)})
}

func (p *Platform) handleStaffCreateTenant(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	if len(staff.ScopedTenants) > 0 {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden",
			"Tenant-scoped staff cannot create new tenants.", "Leietakeravgrensede ansatte kan ikke opprette nye leietakere."))
		return
	}
	if ok, err := p.staffHasPermission(staff, "tenant.write", 0, ""); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden", "Forbidden.", "Ingen tilgang."))
		return
	}
	var in struct {
		Slug    string      `json:"slug"`
		Name    string      `json:"name"`
		State   TenantState `json:"state"`
		PlanKey string      `json:"planKey"`
		Apps    []string    `json:"apps"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Slug = strings.ToLower(strings.TrimSpace(in.Slug))
	in.Name = strings.TrimSpace(in.Name)
	if in.State == "" {
		in.State = TenantTrial
	}
	fields := map[string]string{}
	if in.Slug == "" {
		fields["slug"] = say(r, "Slug is required.", "Slug er påkrevd.")
	} else if err := ValidateTenantSlug(in.Slug); err != nil {
		fields["slug"] = say(r, "Slug must be lowercase letters, digits, and hyphens (max 63 chars).", "Slug må bestå av små bokstaver, tall og bindestrek (maks 63 tegn).")
	}
	if in.Name == "" {
		fields["name"] = say(r, "Name is required.", "Navn er påkrevd.")
	}
	if !ValidTenantState(in.State) || in.State == TenantDeleted {
		fields["state"] = say(r, "Invalid initial state.", "Ugyldig starttilstand.")
	}
	if len(fields) > 0 {
		writeProblem(w, r, validationProblem(r, fields))
		return
	}
	for _, app := range in.Apps {
		if err := ValidateAppName(app); err != nil {
			writeProblem(w, r, validationProblem(r, map[string]string{"apps": err.Error()}))
			return
		}
		if ok, err := p.staffHasPermission(staff, "tenant.write", 0, app); err != nil {
			writeProblem(w, r, err)
			return
		} else if !ok {
			writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden", "App outside your scope.", "Applikasjon utenfor ditt område."))
			return
		}
	}

	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()

	now := stamp(p.now())
	res, err := tx.Exec(
		`INSERT INTO platform_tenants(slug, name, state, plan_key, settings_json, security_policy_json, created_at, updated_at)
		 VALUES(?, ?, ?, ?, '{}', '{}', ?, ?)`,
		in.Slug, in.Name, string(in.State), in.PlanKey, now, now,
	)
	if err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			writeProblem(w, r, newProblem(r, http.StatusConflict, "duplicateSlug",
				"A tenant with that slug already exists.", "En leietaker med den slugen finnes allerede."))
			return
		}
		writeProblem(w, r, err)
		return
	}
	tid, _ := res.LastInsertId()
	for _, app := range in.Apps {
		if _, err := tx.Exec(`INSERT OR REPLACE INTO platform_tenant_apps(tenant_id, app_name, enabled) VALUES(?, ?, 1)`, tid, app); err != nil {
			writeProblem(w, r, err)
			return
		}
	}
	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, ptrInt64(tid), "", "tenant.create", "tenant", fmt.Sprintf("%d", tid), "", map[string]any{
		"slug": in.Slug, "name": in.Name, "state": in.State, "planKey": in.PlanKey,
	}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	t, _ := p.GetTenant(tid)
	writeJSON(w, http.StatusCreated, t)
}

func (p *Platform) handleStaffGetTenant(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if ok, err := p.staffHasPermission(staff, "tenant.read", id, ""); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	t, err := p.GetTenant(id)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var userCount int
	_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_memberships WHERE tenant_id=? AND status='active'`, id).Scan(&userCount)
	apps := []string{}
	if rows, err := p.db.Query(`SELECT app_name FROM platform_tenant_apps WHERE tenant_id=? AND enabled=1 ORDER BY app_name`, id); err == nil {
		for rows.Next() {
			var a string
			if rows.Scan(&a) == nil && p.staffCanScopeApp(staff, a) {
				apps = append(apps, a)
			}
		}
		rows.Close()
	}

	// Omit tenant-internal Settings and SecurityPolicy unless staff holds active support consent,
	// tenant.write on this tenant, or the owner role.
	hasFull := staff.Role == "owner"
	if !hasFull {
		if ok, _ := p.staffHasPermission(staff, "tenant.write", id, ""); ok {
			hasFull = true
		} else if sup, _ := p.HasSupportAccess(staff.ID, id); sup {
			hasFull = true
		}
	}
	var tenantPayload any = tenantPlatformMetadata(t)
	if hasFull {
		tenantPayload = t
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"tenant":    tenantPayload,
		"userCount": userCount,
		"apps":      apps,
	})
}

func (p *Platform) handleStaffUpdateTenant(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if ok, err := p.staffHasPermission(staff, "tenant.write", id, ""); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden", "Tenant outside your scope.", "Leietaker utenfor ditt område."))
		return
	}
	var in struct {
		Name    *string `json:"name"`
		PlanKey *string `json:"planKey"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()

	t, err := p.getTenantDB(tx, id)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	newName := t.Name
	if in.Name != nil && strings.TrimSpace(*in.Name) != "" {
		newName = strings.TrimSpace(*in.Name)
	}
	newPlan := t.PlanKey
	if in.PlanKey != nil {
		newPlan = *in.PlanKey
	}
	if _, err := tx.Exec(`UPDATE platform_tenants SET name=?, plan_key=?, updated_at=? WHERE id=?`, newName, newPlan, stamp(p.now()), id); err != nil {
		if strings.Contains(err.Error(), "FOREIGN KEY") {
			writeProblem(w, r, validationProblem(r, map[string]string{
				"planKey": say(r, "Unknown plan key.", "Ukjent plannøkkel."),
			}))
			return
		}
		writeProblem(w, r, err)
		return
	}
	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, ptrInt64(id), "", "tenant.update", "tenant", fmt.Sprintf("%d", id), "", map[string]any{
		"name": newName, "planKey": newPlan,
	}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	updated, _ := p.GetTenant(id)
	writeJSON(w, http.StatusOK, updated)
}

func (p *Platform) handleStaffTransitionTenant(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		State  TenantState `json:"state"`
		Reason string      `json:"reason"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	if in.State == TenantDeleted {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "approvalRequired",
			"Deleting a tenant requires two-person approval via delete-request.",
			"Sletting av en leietaker krever to-persons godkjenning via delete-request."))
		return
	}
	if !ValidTenantState(in.State) {
		writeProblem(w, r, validationProblem(r, map[string]string{
			"state": say(r, "Invalid tenant state.", "Ugyldig leietakertilstand."),
		}))
		return
	}

	reqPerm := "tenant.write"
	if in.State == TenantSuspended || in.State == TenantClosed {
		reqPerm = "tenant.suspend"
	}
	ok, err := p.staffHasPermission(staff, reqPerm, id, "")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if !ok {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden",
			"Your staff role does not permit "+reqPerm+" on this tenant.",
			"Ansattrollen din har ikke lov til "+reqPerm+" på denne leietakeren."))
		return
	}
	if (in.State == TenantSuspended || in.State == TenantClosed) && strings.TrimSpace(in.Reason) == "" {
		writeProblem(w, r, validationProblem(r, map[string]string{
			"reason": say(r, "A written reason is required.", "En skriftlig begrunnelse er påkrevd."),
		}))
		return
	}

	err = p.TransitionTenant(id, in.State, "staff", staff.ID, staff.Name, strings.TrimSpace(in.Reason))
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	t, _ := p.GetTenant(id)
	writeJSON(w, http.StatusOK, t)
}

func (p *Platform) handleStaffSetTenantApp(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		AppName string `json:"appName"`
		Enabled bool   `json:"enabled"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := ValidateAppName(in.AppName); err != nil {
		writeProblem(w, r, validationProblem(r, map[string]string{"appName": err.Error()}))
		return
	}
	if ok, err := p.staffHasPermission(staff, "tenant.write", id, in.AppName); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden", "Out of scope.", "Utenfor ditt område."))
		return
	}
	if err := p.EnableTenantApp(id, in.AppName, in.Enabled); err != nil {
		if strings.Contains(err.Error(), "FOREIGN KEY") {
			writeProblem(w, r, notFoundProblem(r))
			return
		}
		writeProblem(w, r, err)
		return
	}
	_ = p.WriteAudit(p.db, "staff", staff.ID, staff.Name, ptrInt64(id), in.AppName, "tenant.app_toggle", "tenant_app", in.AppName, "", map[string]any{
		"enabled": in.Enabled,
	})
	writeJSON(w, http.StatusOK, map[string]any{"tenantId": id, "appName": in.AppName, "enabled": in.Enabled})
}

// --- Two-person approval workflow ---

func (p *Platform) handleStaffRequestTenantDelete(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if ok, err := p.staffHasPermission(staff, "tenant.delete", id, ""); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden", "Tenant outside your scope.", "Leietaker utenfor ditt område."))
		return
	}
	var in struct {
		Reason string `json:"reason"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Reason == "" {
		writeProblem(w, r, validationProblem(r, map[string]string{
			"reason": say(r, "A written reason is required to delete a tenant.", "En skriftlig begrunnelse er påkrevd for å slette en leietaker."),
		}))
		return
	}

	t, err := p.GetTenant(id)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if !CanTransitionTenant(t.State, TenantDeleted) {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "invalidTransition",
			fmt.Sprintf("Tenant must be closed before deletion (current state: %s).", t.State),
			fmt.Sprintf("Leietakeren må være stengt før sletting (nåværende tilstand: %s).", t.State)))
		return
	}

	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()

	now := stamp(p.now())
	res, err := tx.Exec(
		`INSERT INTO platform_approvals(kind, target_tenant_id, target_app, payload_json, reason, requested_by, status, created_at)
		 VALUES('tenant.delete', ?, '', '{}', ?, ?, 'pending', ?)`,
		id, in.Reason, staff.ID, now,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	appID, _ := res.LastInsertId()
	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, ptrInt64(id), "", "approval.request", "approval", fmt.Sprintf("%d", appID), in.Reason, map[string]any{
		"kind": "tenant.delete", "targetTenantId": id,
	}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"id":             appID,
		"kind":           "tenant.delete",
		"targetTenantId": id,
		"reason":         in.Reason,
		"requestedBy":    staff.ID,
		"status":         "pending",
		"createdAt":      now,
	})
}

func (p *Platform) handleStaffRequestDatabaseRestore(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	appName := r.PathValue("app")
	if err := ValidateAppName(appName); err != nil {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if _, mounted := p.getMountedApp(appName); !mounted {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	tenantID, err := parsePathID(r, "tenant")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if ok, err := p.staffHasPermission(staff, "database.restore", tenantID, appName); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden", "Out of scope.", "Utenfor ditt område."))
		return
	}
	t, err := p.GetTenant(tenantID)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if t.State == TenantDeleted {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "tenantDeleted",
			"Cannot restore database for a deleted tenant.", "Kan ikke gjenopprette database for en slettet leietaker."))
		return
	}

	var in struct {
		Reason     string `json:"reason"`
		DataBase64 string `json:"dataBase64"`
	}
	// Allow larger JSON body for SQLite snapshot restore requests (up to 32 MiB).
	if err := decodeJSON(w, r, &in, 32<<20); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Reason = strings.TrimSpace(in.Reason)
	fields := map[string]string{}
	if in.Reason == "" {
		fields["reason"] = say(r, "A written reason is required to restore a database.", "En skriftlig begrunnelse er påkrevd for å gjenopprette en database.")
	}
	rawBytes, decErr := base64.StdEncoding.DecodeString(in.DataBase64)
	if decErr != nil || len(rawBytes) < len(sqliteMagicHeader) || string(rawBytes[:len(sqliteMagicHeader)]) != sqliteMagicHeader {
		fields["dataBase64"] = say(r, "Valid base64-encoded SQLite file is required.", "Gyldig base64-kodet SQLite-fil er påkrevd.")
	}
	if len(fields) > 0 {
		writeProblem(w, r, validationProblem(r, fields))
		return
	}

	payloadJSON, _ := json.Marshal(map[string]string{"dataBase64": in.DataBase64})
	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()

	now := stamp(p.now())
	res, err := tx.Exec(
		`INSERT INTO platform_approvals(kind, target_tenant_id, target_app, payload_json, reason, requested_by, status, created_at)
		 VALUES('database.restore', ?, ?, ?, ?, ?, 'pending', ?)`,
		tenantID, appName, string(payloadJSON), in.Reason, staff.ID, now,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	appID, _ := res.LastInsertId()
	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, ptrInt64(tenantID), appName, "approval.request", "approval", fmt.Sprintf("%d", appID), in.Reason, map[string]any{
		"kind": "database.restore", "targetTenantId": tenantID, "targetApp": appName, "sizeBytes": len(rawBytes),
	}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"id":             appID,
		"kind":           "database.restore",
		"targetTenantId": tenantID,
		"targetApp":      appName,
		"reason":         in.Reason,
		"requestedBy":    staff.ID,
		"status":         "pending",
		"createdAt":      now,
	})
}

func (p *Platform) handleStaffListApprovals(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	limit := parseListLimit(r, 200, 1000)
	where := []string{"1=1"}
	args := []any{}
	if len(staff.ScopedTenants) > 0 {
		inSQL, tArgs := sqlInInt64(staff.ScopedTenants)
		where = append(where, "target_tenant_id IN "+inSQL)
		args = append(args, tArgs...)
	}
	if len(staff.ScopedApps) > 0 {
		appIn, aArgs := sqlInString(staff.ScopedApps)
		where = append(where, "(target_app = '' OR target_app IN "+appIn+")")
		args = append(args, aArgs...)
	}
	args = append(args, limit)
	rows, err := p.db.Query(
		`SELECT id, kind, target_tenant_id, target_app, reason, requested_by, approved_by, status, created_at, decided_at
		 FROM platform_approvals WHERE `+strings.Join(where, " AND ")+` ORDER BY id DESC LIMIT ?`,
		args...,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var id, targetTenant, requestedBy int64
		var approvedBy sql.NullInt64
		var kind, targetApp, reason, status, createdAt string
		var decidedAt sql.NullString
		if err := rows.Scan(&id, &kind, &targetTenant, &targetApp, &reason, &requestedBy, &approvedBy, &status, &createdAt, &decidedAt); err != nil {
			writeProblem(w, r, err)
			return
		}
		item := map[string]any{
			"id":             id,
			"kind":           kind,
			"targetTenantId": targetTenant,
			"targetApp":      targetApp,
			"reason":         reason,
			"requestedBy":    requestedBy,
			"status":         status,
			"createdAt":      createdAt,
		}
		if approvedBy.Valid {
			item["approvedBy"] = approvedBy.Int64
		}
		if decidedAt.String != "" {
			item["decidedAt"] = decidedAt.String
		}
		items = append(items, item)
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleStaffApprove(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}

	var kind, targetApp, payloadRaw, reason, status, createdAt string
	var targetTenant, requestedBy int64
	err = p.db.QueryRow(
		`SELECT kind, target_tenant_id, target_app, payload_json, reason, requested_by, status, created_at
		 FROM platform_approvals WHERE id=?`,
		id,
	).Scan(&kind, &targetTenant, &targetApp, &payloadRaw, &reason, &requestedBy, &status, &createdAt)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if status != "pending" {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "approvalNotPending",
			"This approval request is no longer pending.", "Denne godkjenningsforespørselen venter ikke lenger."))
		return
	}
	if p.now().Sub(parseMoment(createdAt)) > 24*time.Hour {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "approvalExpired",
			"This approval request has expired.", "Denne godkjenningsforespørselen har utløpt."))
		return
	}

	// Approver MUST hold the exact same dangerous permission and scope.
	ok, err := p.staffHasPermission(staff, kind, targetTenant, targetApp)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if !ok {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden",
			"Approving this request requires "+kind+".", "Godkjenning av denne forespørselen krever "+kind+"."))
		return
	}

	// Strict two-person rule: requester CANNOT approve their own request!
	if staff.ID == requestedBy {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "selfApprovalForbidden",
			"A second staff member must approve this action.",
			"En annen ansatt må godkjenne denne handlingen."))
		return
	}

	now := stamp(p.now())
	// Atomically claim the pending approval so concurrent approve calls cannot execute twice.
	claimRes, err := p.db.Exec(
		`UPDATE platform_approvals SET status='approved', approved_by=?, decided_at=? WHERE id=? AND status='pending'`,
		staff.ID, now, id,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if n, _ := claimRes.RowsAffected(); n == 0 {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "approvalNotPending",
			"This approval request is no longer pending.", "Denne godkjenningsforespørselen venter ikke lenger."))
		return
	}
	revertClaim := func() {
		_, _ = p.db.Exec(`UPDATE platform_approvals SET status='pending', approved_by=NULL, decided_at=NULL WHERE id=? AND status='approved'`, id)
	}

	// Execute the dangerous operation before marking executed.
	switch kind {
	case "tenant.delete":
		t, err := p.GetTenant(targetTenant)
		if err != nil {
			revertClaim()
			writeProblem(w, r, err)
			return
		}
		if !CanTransitionTenant(t.State, TenantDeleted) {
			revertClaim()
			writeProblem(w, r, newProblem(r, http.StatusConflict, "invalidTransition",
				fmt.Sprintf("Tenant cannot be deleted from state %s.", t.State),
				fmt.Sprintf("Leietakeren kan ikke slettes fra tilstand %s.", t.State)))
			return
		}
		// Delete all mounted app databases for this tenant.
		for _, app := range p.MountedApps() {
			if err := p.pool.DeleteTenantDB(app.Name, targetTenant); err != nil {
				revertClaim()
				writeProblem(w, r, err)
				return
			}
		}
		// Also end all user sessions scoped to this tenant.
		tx, err := p.db.Begin()
		if err != nil {
			revertClaim()
			writeProblem(w, r, err)
			return
		}
		defer tx.Rollback()
		if _, err := tx.Exec(`DELETE FROM platform_user_sessions WHERE tenant_id=?`, targetTenant); err != nil {
			revertClaim()
			writeProblem(w, r, err)
			return
		}
		if _, err := tx.Exec(`UPDATE platform_api_keys SET revoked_at=? WHERE tenant_id=? AND revoked_at IS NULL`, now, targetTenant); err != nil {
			revertClaim()
			writeProblem(w, r, err)
			return
		}
		if _, err := tx.Exec(`DELETE FROM platform_invitations WHERE tenant_id=?`, targetTenant); err != nil {
			revertClaim()
			writeProblem(w, r, err)
			return
		}
		if _, err := tx.Exec(`UPDATE platform_support_requests SET status='expired', decided_at=COALESCE(decided_at, ?) WHERE tenant_id=? AND status IN ('pending', 'approved')`, now, targetTenant); err != nil {
			revertClaim()
			writeProblem(w, r, err)
			return
		}
		if _, err := tx.Exec(`UPDATE platform_tenants SET state='deleted', deleted_at=?, updated_at=? WHERE id=?`, now, now, targetTenant); err != nil {
			revertClaim()
			writeProblem(w, r, err)
			return
		}
		if _, err := tx.Exec(`UPDATE platform_approvals SET status='executed', payload_json='{}' WHERE id=?`, id); err != nil {
			revertClaim()
			writeProblem(w, r, err)
			return
		}
		if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, ptrInt64(targetTenant), "", "tenant.delete", "tenant", fmt.Sprintf("%d", targetTenant), reason, map[string]any{
			"approvalId":  id,
			"requestedBy": requestedBy,
			"approvedBy":  staff.ID,
		}); err != nil {
			revertClaim()
			writeProblem(w, r, err)
			return
		}
		if err := tx.Commit(); err != nil {
			revertClaim()
			writeProblem(w, r, err)
			return
		}

	case "database.restore":
		t, err := p.GetTenant(targetTenant)
		if errors.Is(err, sql.ErrNoRows) {
			revertClaim()
			writeProblem(w, r, notFoundProblem(r))
			return
		}
		if err != nil {
			revertClaim()
			writeProblem(w, r, err)
			return
		}
		if t.State == TenantDeleted {
			revertClaim()
			writeProblem(w, r, newProblem(r, http.StatusConflict, "tenantDeleted",
				"Cannot restore a database for a deleted tenant.",
				"Kan ikke gjenopprette en database for en slettet leietaker."))
			return
		}
		if _, mounted := p.getMountedApp(targetApp); !mounted {
			revertClaim()
			writeProblem(w, r, newProblem(r, http.StatusUnprocessableEntity, "appNotMounted",
				"Application is not mounted on this server.",
				"Applikasjonen er ikke montert på denne serveren."))
			return
		}
		var payload struct {
			DataBase64 string `json:"dataBase64"`
		}
		if err := json.Unmarshal([]byte(payloadRaw), &payload); err != nil {
			revertClaim()
			writeProblem(w, r, err)
			return
		}
		rawBytes, err := base64.StdEncoding.DecodeString(payload.DataBase64)
		if err != nil {
			revertClaim()
			writeProblem(w, r, newProblem(r, http.StatusBadRequest, "badPayload", "Corrupt restore payload.", "Skadet gjenopprettingsdata."))
			return
		}
		if err := p.pool.Restore(targetApp, targetTenant, rawBytes); err != nil {
			revertClaim()
			var prob *klar.Problem
			if errors.As(err, &prob) {
				writeProblem(w, r, prob)
				return
			}
			writeProblem(w, r, newProblem(r, http.StatusUnprocessableEntity, "restoreFailed",
				"Database restore failed. Verify that the file is a valid SQLite backup matching the app schema.",
				"Gjenoppretting av databasen feilet. Kontroller at filen er en gyldig SQLite-sikkerhetskopi som passer til appskjemaet."))
			return
		}
		tx, err := p.db.Begin()
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		defer tx.Rollback()
		if _, err := tx.Exec(`UPDATE platform_approvals SET status='executed', payload_json='{}' WHERE id=?`, id); err != nil {
			writeProblem(w, r, err)
			return
		}
		if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, ptrInt64(targetTenant), targetApp, "database.restore", "database", fmt.Sprintf("%s:%d", targetApp, targetTenant), reason, map[string]any{
			"approvalId":  id,
			"requestedBy": requestedBy,
			"approvedBy":  staff.ID,
			"sizeBytes":   len(rawBytes),
		}); err != nil {
			writeProblem(w, r, err)
			return
		}
		if err := tx.Commit(); err != nil {
			writeProblem(w, r, err)
			return
		}
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"id":          id,
		"kind":        kind,
		"status":      "executed",
		"requestedBy": requestedBy,
		"approvedBy":  staff.ID,
		"decidedAt":   now,
	})
}

func (p *Platform) handleStaffReject(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		Reason string `json:"reason"`
	}
	_ = decodeJSON(w, r, &in, maxJSONBody)

	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()

	var kind, targetApp, status string
	var targetTenant, requestedBy int64
	err = tx.QueryRow(
		`SELECT kind, target_tenant_id, target_app, requested_by, status FROM platform_approvals WHERE id=?`, id,
	).Scan(&kind, &targetTenant, &targetApp, &requestedBy, &status)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	ok, err := p.staffHasPermission(staff, kind, targetTenant, targetApp)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if !ok && staff.ID != requestedBy {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden", "Forbidden.", "Ingen tilgang."))
		return
	}
	if status != "pending" {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "approvalNotPending", "Approval is no longer pending.", "Godkjenningen venter ikke lenger."))
		return
	}
	now := stamp(p.now())
	res, err := tx.Exec(
		`UPDATE platform_approvals SET status='rejected', approved_by=?, decided_at=?, payload_json='{}' WHERE id=? AND status='pending'`,
		staff.ID, now, id,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if n, _ := res.RowsAffected(); n != 1 {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "approvalNotPending", "Approval is no longer pending.", "Godkjenningen venter ikke lenger."))
		return
	}
	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, ptrInt64(targetTenant), targetApp, "approval.reject", "approval", fmt.Sprintf("%d", id), strings.TrimSpace(in.Reason), map[string]any{
		"kind": kind, "requestedBy": requestedBy, "rejectedBy": staff.ID,
	}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"id": id, "status": "rejected", "decidedAt": now})
}

// --- Cross-tenant Users ---

func (p *Platform) handleStaffListUsers(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	limit := parseListLimit(r, 200, 1000)
	var rows *sql.Rows
	var err error
	if len(staff.ScopedTenants) > 0 {
		inSQL, args := sqlInInt64(staff.ScopedTenants)
		args = append(args, limit)
		rows, err = p.db.Query(
			`SELECT DISTINCT u.id, u.email, u.name, u.totp_enabled, u.locked_at, u.disabled_at, u.created_at, u.updated_at
			 FROM platform_users u
			 JOIN platform_memberships m ON m.user_id = u.id
			 WHERE m.tenant_id IN `+inSQL+`
			 ORDER BY u.id LIMIT ?`,
			args...,
		)
	} else {
		rows, err = p.db.Query(
			`SELECT id, email, name, totp_enabled, locked_at, disabled_at, created_at, updated_at
			 FROM platform_users ORDER BY id LIMIT ?`,
			limit,
		)
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []PlatformUser{}
	for rows.Next() {
		var u PlatformUser
		var totpEn int
		var lockedAt, disabledAt sql.NullString
		if err := rows.Scan(&u.ID, &u.Email, &u.Name, &totpEn, &lockedAt, &disabledAt, &u.CreatedAt, &u.UpdatedAt); err != nil {
			writeProblem(w, r, err)
			return
		}
		u.TOTPEnabled = totpEn != 0
		u.LockedAt = lockedAt.String
		u.DisabledAt = disabledAt.String
		items = append(items, u)
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleStaffLockUser(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := p.staffCanActOnUser(r, staff, "user.lock", id); err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		Reason string `json:"reason"`
	}
	_ = decodeJSON(w, r, &in, maxJSONBody)
	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()
	now := stamp(p.now())
	res, err := tx.Exec(`UPDATE platform_users SET locked_at=?, updated_at=? WHERE id=?`, now, now, id)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	_, _ = tx.Exec(`DELETE FROM platform_user_sessions WHERE user_id=?`, id)
	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, nil, "", "user.lock", "user", fmt.Sprintf("%d", id), strings.TrimSpace(in.Reason), nil); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"userId": id, "lockedAt": now})
}

func (p *Platform) handleStaffUnlockUser(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := p.staffCanActOnUser(r, staff, "user.lock", id); err != nil {
		writeProblem(w, r, err)
		return
	}
	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()
	now := stamp(p.now())
	res, err := tx.Exec(`UPDATE platform_users SET locked_at=NULL, updated_at=? WHERE id=?`, now, id)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, nil, "", "user.unlock", "user", fmt.Sprintf("%d", id), "", nil); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"userId": id, "locked": false})
}

func (p *Platform) handleStaffEndUserSessions(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := p.staffCanActOnUser(r, staff, "user.lock", id); err != nil {
		writeProblem(w, r, err)
		return
	}
	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()
	res, err := tx.Exec(`DELETE FROM platform_user_sessions WHERE user_id=?`, id)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	ended, _ := res.RowsAffected()
	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, nil, "", "user.end_sessions", "user", fmt.Sprintf("%d", id), "", map[string]any{"ended": ended}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"userId": id, "ended": ended})
}

// --- Mounted apps & tenant databases ---

func (p *Platform) handleStaffListApps(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	mounted := p.MountedApps()
	items := make([]map[string]any, 0, len(mounted))
	for _, a := range mounted {
		if !p.staffCanScopeApp(staff, a.Name) {
			continue
		}
		var tenantCount int
		if len(staff.ScopedTenants) > 0 {
			inSQL, args := sqlInInt64(staff.ScopedTenants)
			qArgs := append([]any{a.Name}, args...)
			_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_tenant_apps WHERE app_name=? AND enabled=1 AND tenant_id IN `+inSQL, qArgs...).Scan(&tenantCount)
		} else {
			_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_tenant_apps WHERE app_name=? AND enabled=1`, a.Name).Scan(&tenantCount)
		}
		items = append(items, map[string]any{
			"name":           a.Name,
			"prefix":         a.Prefix,
			"permissions":    a.Permissions,
			"migrationCount": len(a.Migrations),
			"tenantCount":    tenantCount,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleStaffListDatabases(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	limit := parseListLimit(r, 200, 1000)
	where := []string{"enabled = 1"}
	args := []any{}
	if len(staff.ScopedTenants) > 0 {
		inSQL, tArgs := sqlInInt64(staff.ScopedTenants)
		where = append(where, "tenant_id IN "+inSQL)
		args = append(args, tArgs...)
	}
	if len(staff.ScopedApps) > 0 {
		appIn, aArgs := sqlInString(staff.ScopedApps)
		where = append(where, "app_name IN "+appIn)
		args = append(args, aArgs...)
	}
	args = append(args, limit)
	rows, err := p.db.Query(`SELECT tenant_id, app_name FROM platform_tenant_apps WHERE `+strings.Join(where, " AND ")+` ORDER BY app_name, tenant_id LIMIT ?`, args...)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []DBStats{}
	for rows.Next() {
		var tid int64
		var appName string
		if err := rows.Scan(&tid, &appName); err != nil {
			writeProblem(w, r, err)
			return
		}
		if st, err := p.pool.Stats(appName, tid); err == nil {
			items = append(items, st)
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleStaffExportDatabase(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	appName := r.PathValue("app")
	if err := ValidateAppName(appName); err != nil {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if _, mounted := p.getMountedApp(appName); !mounted {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	tenantID, err := parsePathID(r, "tenant")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if ok, err := p.staffHasPermission(staff, "database.export", tenantID, appName); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden", "Out of scope.", "Utenfor ditt område."))
		return
	}
	t, err := p.GetTenant(tenantID)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if t.State == TenantDeleted {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "tenantDeleted",
			"Cannot export database for a deleted tenant.", "Kan ikke eksportere database for en slettet leietaker."))
		return
	}
	data, err := p.pool.ExportBytes(appName, tenantID)
	if os.IsNotExist(err) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	_ = p.WriteAudit(p.db, "staff", staff.ID, staff.Name, ptrInt64(tenantID), appName, "database.export", "database", fmt.Sprintf("%s:%d", appName, tenantID), "", map[string]any{
		"sizeBytes": len(data),
	})
	w.Header().Set("Content-Type", "application/vnd.sqlite3")
	w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{
		"filename": fmt.Sprintf("%s_tenant_%d.sqlite", appName, tenantID),
	}))
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(data)
}

// --- Plans & feature flags ---

func (p *Platform) handleStaffListPlans(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	plans, err := p.ListPlans()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": plans, "total": len(plans)})
}

func (p *Platform) handleStaffUpsertPlan(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	if len(staff.ScopedTenants) > 0 || len(staff.ScopedApps) > 0 {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden",
			"Scoped staff members cannot modify global subscription plans.",
			"Avgrensede ansatte kan ikke endre globale abonnementsplaner."))
		return
	}
	key := strings.TrimSpace(r.PathValue("key"))
	if key == "" {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	var in Plan
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Key = key
	if err := p.UpsertPlan(in); err != nil {
		writeProblem(w, r, validationProblem(r, map[string]string{"plan": err.Error()}))
		return
	}
	_ = p.WriteAudit(p.db, "staff", staff.ID, staff.Name, nil, "", "plan.upsert", "plan", key, "", in)
	pl, _ := p.GetPlan(key)
	writeJSON(w, http.StatusOK, pl)
}

func (p *Platform) handleStaffListFlags(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	limit := parseListLimit(r, 200, 1000)
	var rows *sql.Rows
	var err error
	if len(staff.ScopedApps) > 0 {
		appIn, args := sqlInString(staff.ScopedApps)
		args = append(args, limit)
		rows, err = p.db.Query(`SELECT app_name, key, description, rollout_pct, default_on FROM platform_flags WHERE app_name IN `+appIn+` ORDER BY app_name, key LIMIT ?`, args...)
	} else {
		rows, err = p.db.Query(`SELECT app_name, key, description, rollout_pct, default_on FROM platform_flags ORDER BY app_name, key LIMIT ?`, limit)
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []FeatureFlag{}
	for rows.Next() {
		var f FeatureFlag
		var def int
		if err := rows.Scan(&f.AppName, &f.Key, &f.Description, &f.RolloutPct, &def); err != nil {
			writeProblem(w, r, err)
			return
		}
		f.DefaultOn = def != 0
		items = append(items, f)
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleStaffUpsertFlag(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	appName := r.PathValue("app")
	key := r.PathValue("key")
	if err := ValidateAppName(appName); err != nil || strings.TrimSpace(key) == "" {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if len(staff.ScopedTenants) > 0 {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden",
			"Tenant-scoped staff cannot modify global feature flags.", "Leietakeravgrensede ansatte kan ikke endre globale funksjonsflagg."))
		return
	}
	if ok, err := p.staffHasPermission(staff, "flags.write", 0, appName); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden", "App outside your scope.", "Applikasjon utenfor ditt område."))
		return
	}
	var in struct {
		Description string `json:"description"`
		RolloutPct  int    `json:"rolloutPct"`
		DefaultOn   bool   `json:"defaultOn"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	flag := FeatureFlag{AppName: appName, Key: key, Description: in.Description, RolloutPct: in.RolloutPct, DefaultOn: in.DefaultOn}
	if err := p.UpsertFlag(flag); err != nil {
		writeProblem(w, r, validationProblem(r, map[string]string{"rolloutPct": err.Error()}))
		return
	}
	_ = p.WriteAudit(p.db, "staff", staff.ID, staff.Name, nil, appName, "flag.upsert", "flag", appName+":"+key, "", flag)
	writeJSON(w, http.StatusOK, flag)
}

func (p *Platform) handleStaffSetFlagOverride(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	appName := r.PathValue("app")
	key := r.PathValue("key")
	if err := ValidateAppName(appName); err != nil || strings.TrimSpace(key) == "" {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	tenantID, err := parsePathID(r, "tenant")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if ok, err := p.staffHasPermission(staff, "flags.write", tenantID, appName); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden", "Out of scope.", "Utenfor ditt område."))
		return
	}
	var in struct {
		Enabled bool `json:"enabled"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := p.SetFlagOverride(appName, key, tenantID, in.Enabled); err != nil {
		if strings.Contains(err.Error(), "FOREIGN KEY") {
			writeProblem(w, r, notFoundProblem(r))
			return
		}
		writeProblem(w, r, err)
		return
	}
	_ = p.WriteAudit(p.db, "staff", staff.ID, staff.Name, ptrInt64(tenantID), appName, "flag.override", "flag", appName+":"+key, "", map[string]any{"enabled": in.Enabled})
	writeJSON(w, http.StatusOK, FlagOverride{AppName: appName, Key: key, TenantID: tenantID, Enabled: in.Enabled})
}

func (p *Platform) handleStaffDeleteFlagOverride(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	appName := r.PathValue("app")
	key := r.PathValue("key")
	if err := ValidateAppName(appName); err != nil || strings.TrimSpace(key) == "" {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	tenantID, err := parsePathID(r, "tenant")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if ok, err := p.staffHasPermission(staff, "flags.write", tenantID, appName); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden", "Out of scope.", "Utenfor ditt område."))
		return
	}
	if err := p.DeleteFlagOverride(appName, key, tenantID); err != nil {
		writeProblem(w, r, err)
		return
	}
	_ = p.WriteAudit(p.db, "staff", staff.ID, staff.Name, ptrInt64(tenantID), appName, "flag.override_delete", "flag", appName+":"+key, "", nil)
	w.WriteHeader(http.StatusNoContent)
}

// --- Support requests (consent-enforced) ---

// HasSupportAccess reports whether staffID currently holds active, tenant-approved, non-expired
// support access to tenantID.
func (p *Platform) HasSupportAccess(staffID, tenantID int64) (bool, error) {
	var cnt int
	err := p.db.QueryRow(
		`SELECT COUNT(*)
		 FROM platform_support_requests sr
		 JOIN platform_staff s ON s.id = sr.staff_id
		 WHERE sr.staff_id=? AND sr.tenant_id=? AND sr.status='approved'
		   AND s.active=1 AND sr.expires_at IS NOT NULL AND sr.expires_at > ?`,
		staffID, tenantID, stamp(p.now()),
	).Scan(&cnt)
	if err != nil {
		return false, err
	}
	return cnt > 0, nil
}

func (p *Platform) handleStaffCreateSupportRequest(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	var in struct {
		TenantID        int64  `json:"tenantId"`
		Reason          string `json:"reason"`
		DurationMinutes int    `json:"durationMinutes"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if in.DurationMinutes <= 0 {
		in.DurationMinutes = 60
	}
	if in.DurationMinutes > 480 {
		in.DurationMinutes = 480
	}
	fields := map[string]string{}
	if in.TenantID <= 0 {
		fields["tenantId"] = say(r, "Tenant is required.", "Leietaker er påkrevd.")
	}
	if in.Reason == "" {
		fields["reason"] = say(r, "Reason is required.", "Begrunnelse er påkrevd.")
	}
	if len(fields) > 0 {
		writeProblem(w, r, validationProblem(r, fields))
		return
	}
	if _, err := p.GetTenant(in.TenantID); errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if ok, err := p.staffHasPermission(staff, "support.view", in.TenantID, ""); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden", "Tenant outside your scope.", "Leietaker utenfor ditt område."))
		return
	}
	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()
	now := stamp(p.now())
	res, err := tx.Exec(
		`INSERT INTO platform_support_requests(staff_id, tenant_id, reason, duration_minutes, status, created_at)
		 VALUES(?, ?, ?, ?, 'pending', ?)`,
		staff.ID, in.TenantID, in.Reason, in.DurationMinutes, now,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	reqID, _ := res.LastInsertId()
	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, ptrInt64(in.TenantID), "", "support.request", "support_request", fmt.Sprintf("%d", reqID), in.Reason, map[string]any{
		"durationMinutes": in.DurationMinutes,
	}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"id":              reqID,
		"staffId":         staff.ID,
		"tenantId":        in.TenantID,
		"reason":          in.Reason,
		"durationMinutes": in.DurationMinutes,
		"status":          "pending",
		"createdAt":       now,
	})
}

func (p *Platform) handleStaffListSupportRequests(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	limit := parseListLimit(r, 200, 1000)
	var rows *sql.Rows
	var err error
	if len(staff.ScopedTenants) > 0 {
		inSQL, args := sqlInInt64(staff.ScopedTenants)
		args = append(args, limit)
		rows, err = p.db.Query(
			`SELECT sr.id, sr.staff_id, COALESCE(st.name, ''), COALESCE(st.email, ''), sr.tenant_id, sr.reason, sr.duration_minutes, sr.status, sr.approved_by, sr.expires_at, sr.created_at, sr.decided_at
			 FROM platform_support_requests sr
			 LEFT JOIN platform_staff st ON st.id = sr.staff_id
			 WHERE sr.tenant_id IN `+inSQL+` ORDER BY sr.id DESC LIMIT ?`,
			args...,
		)
	} else {
		rows, err = p.db.Query(
			`SELECT sr.id, sr.staff_id, COALESCE(st.name, ''), COALESCE(st.email, ''), sr.tenant_id, sr.reason, sr.duration_minutes, sr.status, sr.approved_by, sr.expires_at, sr.created_at, sr.decided_at
			 FROM platform_support_requests sr
			 LEFT JOIN platform_staff st ON st.id = sr.staff_id
			 ORDER BY sr.id DESC LIMIT ?`,
			limit,
		)
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var id, sid, tid int64
		var dur int
		var staffName, staffEmail, reason, status, createdAt string
		var approvedBy sql.NullInt64
		var expiresAt, decidedAt sql.NullString
		if err := rows.Scan(&id, &sid, &staffName, &staffEmail, &tid, &reason, &dur, &status, &approvedBy, &expiresAt, &createdAt, &decidedAt); err != nil {
			writeProblem(w, r, err)
			return
		}
		if status == "approved" && expiresAt.String != "" && expiresAt.String <= stamp(p.now()) {
			status = "expired"
		}
		item := map[string]any{
			"id":              id,
			"staffId":         sid,
			"staffName":       staffName,
			"staffEmail":      staffEmail,
			"tenantId":        tid,
			"reason":          reason,
			"durationMinutes": dur,
			"status":          status,
			"createdAt":       createdAt,
		}
		if approvedBy.Valid {
			item["approvedBy"] = approvedBy.Int64
		}
		if expiresAt.String != "" {
			item["expiresAt"] = expiresAt.String
		}
		if decidedAt.String != "" {
			item["decidedAt"] = decidedAt.String
		}
		items = append(items, item)
	}
	if err := rows.Err(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleStaffSupportInspectTenant(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	tenantID, err := parsePathID(r, "tenant")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if ok, err := p.staffHasPermission(staff, "support.view", tenantID, ""); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden",
			"Tenant outside your scope.", "Leietaker utenfor ditt område."))
		return
	}
	hasAccess, err := p.HasSupportAccess(staff.ID, tenantID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if !hasAccess {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "supportConsentRequired",
			"Active tenant admin consent is required for support access.",
			"Aktivt samtykke fra leietakeradministrator er påkrevd for støttetilgang."))
		return
	}
	t, err := p.GetTenant(tenantID)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	_ = p.WriteAudit(p.db, "staff", staff.ID, staff.Name, ptrInt64(tenantID), "", "support.view_tenant", "tenant", fmt.Sprintf("%d", tenantID), "", nil)
	writeJSON(w, http.StatusOK, map[string]any{"tenant": t, "supportAccess": true})
}

// --- Staff management & time-limited grants ---

func (p *Platform) activeStaffManagersCount(db klar.DB, excludeStaffID int64) (int, error) {
	if db == nil {
		db = p.db
	}
	rows, err := db.Query(`SELECT id, role, custom_permissions_json FROM platform_staff WHERE active=1 AND id <> ?`, excludeStaffID)
	if err != nil {
		return 0, err
	}
	defer rows.Close()
	count := 0
	for rows.Next() {
		var id int64
		var role, customRaw string
		if err := rows.Scan(&id, &role, &customRaw); err != nil {
			return 0, err
		}
		has := false
		for _, perm := range builtinStaffRoles[role] {
			if perm == "staff.manage" {
				has = true
				break
			}
		}
		if !has {
			var custom []string
			_ = json.Unmarshal([]byte(customRaw), &custom)
			for _, perm := range custom {
				if perm == "staff.manage" {
					has = true
					break
				}
			}
		}
		if has {
			count++
		}
	}
	return count, rows.Err()
}

func (p *Platform) handleStaffListStaff(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	limit := parseListLimit(r, 200, 1000)
	rows, err := p.db.Query(
		`SELECT id, email, name, role, custom_permissions_json, scoped_tenants_json, scoped_apps_json,
		        totp_enabled, active, created_at, updated_at
		 FROM platform_staff ORDER BY id LIMIT ?`,
		limit,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []StaffMember{}
	for rows.Next() {
		var s StaffMember
		var customRaw, tenantsRaw, appsRaw string
		var totpEn, active int
		if err := rows.Scan(&s.ID, &s.Email, &s.Name, &s.Role, &customRaw, &tenantsRaw, &appsRaw, &totpEn, &active, &s.CreatedAt, &s.UpdatedAt); err != nil {
			writeProblem(w, r, err)
			return
		}
		s.TOTPEnabled = totpEn != 0
		s.Active = active != 0
		s.CustomPermissions = []string{}
		_ = json.Unmarshal([]byte(customRaw), &s.CustomPermissions)
		s.ScopedTenants = []int64{}
		_ = json.Unmarshal([]byte(tenantsRaw), &s.ScopedTenants)
		s.ScopedApps = []string{}
		_ = json.Unmarshal([]byte(appsRaw), &s.ScopedApps)
		items = append(items, s)
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleStaffCreateStaff(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	var in struct {
		Email             string   `json:"email"`
		Name              string   `json:"name"`
		Password          string   `json:"password"`
		Role              string   `json:"role"`
		CustomPermissions []string `json:"customPermissions"`
		ScopedTenants     []int64  `json:"scopedTenants"`
		ScopedApps        []string `json:"scopedApps"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Email = normalizeEmail(in.Email)
	in.Name = strings.TrimSpace(in.Name)
	if in.Role == "" {
		in.Role = "read"
	}
	fields := map[string]string{}
	if in.Email == "" {
		fields["email"] = say(r, "Email is required.", "E-post er påkrevd.")
	}
	if len(in.Password) < 12 {
		fields["password"] = say(r, "Staff password must be at least 12 characters.", "Ansattpassord må være minst 12 tegn.")
	}
	if _, ok := builtinStaffRoles[in.Role]; !ok {
		fields["role"] = say(r, "Unknown staff role.", "Ukjent ansattrolle.")
	}
	for _, perm := range in.CustomPermissions {
		if !validStaffPermSet[perm] {
			fields["customPermissions"] = say(r, "Unknown staff permission: "+perm, "Ukjent ansattrettighet: "+perm)
			break
		}
	}
	if len(fields) > 0 {
		writeProblem(w, r, validationProblem(r, fields))
		return
	}
	if in.CustomPermissions == nil {
		in.CustomPermissions = []string{}
	}
	if in.ScopedTenants == nil {
		in.ScopedTenants = []int64{}
	}
	if in.ScopedApps == nil {
		in.ScopedApps = []string{}
	}
	// Privilege ceiling: caller cannot assign permissions they do not permanently hold
	// or grant wider tenant/app scopes than their own!
	if err := validateStaffPermissionsCeiling(r, staff, in.Role, in.CustomPermissions); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := validateStaffScopeSubset(r, staff, in.ScopedTenants, in.ScopedApps); err != nil {
		writeProblem(w, r, err)
		return
	}
	customJSON, _ := json.Marshal(in.CustomPermissions)
	tenantsJSON, _ := json.Marshal(in.ScopedTenants)
	appsJSON, _ := json.Marshal(in.ScopedApps)

	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()
	now := stamp(p.now())
	res, err := tx.Exec(
		`INSERT INTO platform_staff(email, name, password_hash, role, custom_permissions_json, scoped_tenants_json, scoped_apps_json, active, created_at, updated_at)
		 VALUES(?, ?, ?, ?, ?, ?, ?, 1, ?, ?)`,
		in.Email, in.Name, klar.HashPassword(in.Password), in.Role, string(customJSON), string(tenantsJSON), string(appsJSON), now, now,
	)
	if err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			writeProblem(w, r, newProblem(r, http.StatusConflict, "duplicateEmail",
				"A staff member with that email already exists.", "En ansatt med den e-postadressen finnes allerede."))
			return
		}
		writeProblem(w, r, err)
		return
	}
	newID, _ := res.LastInsertId()
	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, nil, "", "staff.create", "staff", fmt.Sprintf("%d", newID), "", map[string]any{
		"email": in.Email, "role": in.Role,
	}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	created, _ := p.loadStaff(p.db, newID)
	writeJSON(w, http.StatusCreated, created)
}

func (p *Platform) handleStaffUpdateStaff(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if id == staff.ID {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "selfModificationForbidden",
			"Staff members cannot modify their own role or permissions.",
			"Ansatte kan ikke endre sin egen rolle eller sine egne rettigheter."))
		return
	}
	var in struct {
		Role              *string  `json:"role"`
		CustomPermissions []string `json:"customPermissions"`
		ScopedTenants     []int64  `json:"scopedTenants"`
		ScopedApps        []string `json:"scopedApps"`
		Reason            string   `json:"reason"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Reason == "" {
		writeProblem(w, r, validationProblem(r, map[string]string{
			"reason": say(r, "A written reason is required when changing staff permissions.", "En skriftlig begrunnelse er påkrevd ved endring av ansattes rettigheter."),
		}))
		return
	}

	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()

	target, err := p.loadStaff(tx, id)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}

	newRole := target.Role
	if in.Role != nil {
		if _, ok := builtinStaffRoles[*in.Role]; !ok {
			writeProblem(w, r, validationProblem(r, map[string]string{"role": say(r, "Unknown staff role.", "Ukjent ansattrolle.")}))
			return
		}
		newRole = *in.Role
	}
	newCustom := target.CustomPermissions
	if in.CustomPermissions != nil {
		for _, perm := range in.CustomPermissions {
			if !validStaffPermSet[perm] {
				writeProblem(w, r, validationProblem(r, map[string]string{"customPermissions": "Unknown permission: " + perm}))
				return
			}
		}
		newCustom = in.CustomPermissions
	}
	newTenants := target.ScopedTenants
	if in.ScopedTenants != nil {
		newTenants = in.ScopedTenants
	}
	newApps := target.ScopedApps
	if in.ScopedApps != nil {
		newApps = in.ScopedApps
	}

	// Privilege ceiling: caller must permanently hold all existing & new target permissions and scopes!
	if err := validateStaffPermissionsCeiling(r, staff, target.Role, target.CustomPermissions); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := validateStaffScopeSubset(r, staff, target.ScopedTenants, target.ScopedApps); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := validateStaffPermissionsCeiling(r, staff, newRole, newCustom); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := validateStaffScopeSubset(r, staff, newTenants, newApps); err != nil {
		writeProblem(w, r, err)
		return
	}

	// Ensure last active staff.manage holder cannot be demoted!
	willKeepManage := false
	for _, perm := range builtinStaffRoles[newRole] {
		if perm == "staff.manage" {
			willKeepManage = true
			break
		}
	}
	if !willKeepManage {
		for _, perm := range newCustom {
			if perm == "staff.manage" {
				willKeepManage = true
				break
			}
		}
	}
	if !willKeepManage {
		others, err := p.activeStaffManagersCount(tx, id)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		if others == 0 {
			writeProblem(w, r, newProblem(r, http.StatusConflict, "lastOwner",
				"At least one active staff member must retain staff.manage.",
				"Minst én aktiv ansatt må beholde staff.manage."))
			return
		}
	}

	customJSON, _ := json.Marshal(newCustom)
	tenantsJSON, _ := json.Marshal(newTenants)
	appsJSON, _ := json.Marshal(newApps)
	if _, err := tx.Exec(
		`UPDATE platform_staff SET role=?, custom_permissions_json=?, scoped_tenants_json=?, scoped_apps_json=?, updated_at=? WHERE id=?`,
		newRole, string(customJSON), string(tenantsJSON), string(appsJSON), stamp(p.now()), id,
	); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, nil, "", "staff.update", "staff", fmt.Sprintf("%d", id), in.Reason, map[string]any{
		"role": newRole, "customPermissions": newCustom, "scopedTenants": newTenants, "scopedApps": newApps,
	}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	updated, _ := p.loadStaff(p.db, id)
	writeJSON(w, http.StatusOK, updated)
}

func (p *Platform) handleStaffDeactivateStaff(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		Reason string `json:"reason"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Reason == "" {
		writeProblem(w, r, validationProblem(r, map[string]string{
			"reason": say(r, "A written reason is required to deactivate staff.", "En skriftlig begrunnelse er påkrevd for å deaktivere en ansatt."),
		}))
		return
	}

	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()

	target, err := p.loadStaff(tx, id)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	} else if err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := validateStaffPermissionsCeiling(r, staff, target.Role, target.CustomPermissions); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := validateStaffScopeSubset(r, staff, target.ScopedTenants, target.ScopedApps); err != nil {
		writeProblem(w, r, err)
		return
	}

	// Safety invariant: always at least 1 active staff member with staff.manage.
	others, err := p.activeStaffManagersCount(tx, id)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if others == 0 {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "lastOwner",
			"Cannot deactivate the last active staff member with staff.manage.",
			"Kan ikke deaktivere den siste aktive ansatte med staff.manage."))
		return
	}

	now := stamp(p.now())
	if _, err := tx.Exec(`UPDATE platform_staff SET active=0, updated_at=? WHERE id=?`, now, id); err != nil {
		writeProblem(w, r, err)
		return
	}
	// Immediately end all staff sessions, revoke active grants, and revoke all support access!
	_, _ = tx.Exec(`DELETE FROM platform_staff_sessions WHERE staff_id=?`, id)
	_, _ = tx.Exec(`UPDATE platform_staff_grants SET revoked_at=? WHERE staff_id=? AND revoked_at IS NULL`, now, id)
	_, _ = tx.Exec(`UPDATE platform_support_requests SET status='revoked', decided_at=? WHERE staff_id=? AND status IN ('pending','approved')`, now, id)

	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, nil, "", "staff.deactivate", "staff", fmt.Sprintf("%d", id), in.Reason, nil); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"staffId": id, "active": false})
}

func (p *Platform) handleStaffCreateGrant(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	targetID, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if targetID == staff.ID {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "selfGrantForbidden",
			"Staff members cannot grant permissions to themselves.",
			"Ansatte kan ikke gi rettigheter til seg selv."))
		return
	}
	var in struct {
		Permission      string `json:"permission"`
		TenantID        *int64 `json:"tenantId"`
		Reason          string `json:"reason"`
		DurationMinutes int    `json:"durationMinutes"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Reason = strings.TrimSpace(in.Reason)
	fields := map[string]string{}
	if !validStaffPermSet[in.Permission] {
		fields["permission"] = say(r, "Unknown staff permission.", "Ukjent ansattrettighet.")
	}
	if in.Reason == "" {
		fields["reason"] = say(r, "Reason is required.", "Begrunnelse er påkrevd.")
	}
	if in.DurationMinutes < 1 || in.DurationMinutes > 1440 {
		fields["durationMinutes"] = say(r, "Duration must be between 1 and 1440 minutes (24 hours).", "Varighet må være mellom 1 og 1440 minutter (24 timer).")
	}
	if len(fields) > 0 {
		writeProblem(w, r, validationProblem(r, fields))
		return
	}

	target, err := p.loadStaff(p.db, targetID)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}

	// Privilege ceiling: caller must permanently hold the granted permission (excluding temp grants)
	// and cannot widen tenant or app scope beyond their own.
	callerPerms := staffPermanentPermissions(staff)
	if !callerPerms[in.Permission] {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "privilegeEscalation",
			"You cannot grant permission "+in.Permission+" that you do not permanently hold.",
			"Du kan ikke gi rettigheten "+in.Permission+" som du ikke permanent har selv."))
		return
	}
	if len(staff.ScopedTenants) > 0 {
		if in.TenantID == nil || *in.TenantID <= 0 || !p.staffCanScopeTenant(staff, *in.TenantID) {
			writeProblem(w, r, newProblem(r, http.StatusForbidden, "privilegeEscalation",
				"Tenant-scoped staff can only grant permissions scoped to tenants within their own scope.",
				"Leietakeravgrensede ansatte kan bare gi rettigheter innenfor sitt eget leietakerområde."))
			return
		}
	}
	if len(staff.ScopedApps) > 0 {
		if err := validateStaffScopeSubset(r, StaffMember{ScopedApps: staff.ScopedApps}, nil, target.ScopedApps); err != nil {
			writeProblem(w, r, err)
			return
		}
	}

	now := p.now()
	expiresAt := now.Add(time.Duration(in.DurationMinutes) * time.Minute)
	var tidVal any
	if in.TenantID != nil && *in.TenantID > 0 {
		tidVal = *in.TenantID
	}

	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()
	res, err := tx.Exec(
		`INSERT INTO platform_staff_grants(staff_id, permission, tenant_id, reason, expires_at, granted_by, created_at)
		 VALUES(?, ?, ?, ?, ?, ?, ?)`,
		targetID, in.Permission, tidVal, in.Reason, stamp(expiresAt), staff.ID, stamp(now),
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	gid, _ := res.LastInsertId()
	if err := p.WriteAudit(tx, "staff", staff.ID, staff.Name, in.TenantID, "", "staff.grant_create", "staff_grant", fmt.Sprintf("%d", gid), in.Reason, map[string]any{
		"staffId": targetID, "permission": in.Permission, "expiresAt": stamp(expiresAt),
	}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"id":         gid,
		"staffId":    targetID,
		"permission": in.Permission,
		"tenantId":   in.TenantID,
		"reason":     in.Reason,
		"expiresAt":  stamp(expiresAt),
		"grantedBy":  staff.ID,
		"createdAt":  stamp(now),
	})
}

func (p *Platform) handleStaffRevokeGrant(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	targetID, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	grantID, err := parsePathID(r, "grantId")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if targetID == staff.ID {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "selfGrantForbidden",
			"Staff members cannot revoke their own temporary grants.",
			"Ansatte kan ikke trekke tilbake sine egne midlertidige rettigheter."))
		return
	}
	target, err := p.loadStaff(p.db, targetID)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var perm string
	var grantTID sql.NullInt64
	var revokedAt sql.NullString
	err = p.db.QueryRow(
		`SELECT permission, tenant_id, revoked_at FROM platform_staff_grants WHERE id=? AND staff_id=?`,
		grantID, targetID,
	).Scan(&perm, &grantTID, &revokedAt)
	if errors.Is(err, sql.ErrNoRows) || revokedAt.String != "" {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	callerPerms := staffPermanentPermissions(staff)
	if !callerPerms[perm] {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "privilegeEscalation",
			"You cannot revoke grant "+perm+" that you do not permanently hold.",
			"Du kan ikke trekke tilbake rettigheten "+perm+" som du ikke permanent har selv."))
		return
	}
	if len(staff.ScopedTenants) > 0 {
		if !grantTID.Valid || grantTID.Int64 <= 0 || !p.staffCanScopeTenant(staff, grantTID.Int64) {
			writeProblem(w, r, newProblem(r, http.StatusForbidden, "privilegeEscalation",
				"Grant is outside your tenant scope.",
				"Rettigheten er utenfor ditt leietakerområde."))
			return
		}
	}
	if len(staff.ScopedApps) > 0 {
		if err := validateStaffScopeSubset(r, StaffMember{ScopedApps: staff.ScopedApps}, nil, target.ScopedApps); err != nil {
			writeProblem(w, r, err)
			return
		}
	}

	now := stamp(p.now())
	res, err := p.db.Exec(
		`UPDATE platform_staff_grants SET revoked_at=? WHERE id=? AND staff_id=? AND revoked_at IS NULL`,
		now, grantID, targetID,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	_ = p.WriteAudit(p.db, "staff", staff.ID, staff.Name, nil, "", "staff.grant_revoke", "staff_grant", fmt.Sprintf("%d", grantID), "", map[string]any{"staffId": targetID})
	w.WriteHeader(http.StatusNoContent)
}

// --- Immutable Audit ---

func (p *Platform) handleStaffListAudit(w http.ResponseWriter, r *http.Request, staff StaffMember) {
	q := r.URL.Query()
	where := []string{"1=1"}
	args := []any{}
	if actorKind := strings.TrimSpace(q.Get("actorKind")); actorKind != "" {
		where = append(where, "actor_kind = ?")
		args = append(args, actorKind)
	}
	if action := strings.TrimSpace(q.Get("action")); action != "" {
		where = append(where, "action = ?")
		args = append(args, action)
	}
	if tidStr := strings.TrimSpace(q.Get("tenantId")); tidStr != "" {
		if tid, err := strconv.ParseInt(tidStr, 10, 64); err == nil && tid > 0 {
			where = append(where, "tenant_id = ?")
			args = append(args, tid)
		}
	}
	if len(staff.ScopedTenants) > 0 {
		inSQL, tArgs := sqlInInt64(staff.ScopedTenants)
		where = append(where, "tenant_id IN "+inSQL)
		args = append(args, tArgs...)
	}
	if len(staff.ScopedApps) > 0 {
		inSQL, aArgs := sqlInString(staff.ScopedApps)
		where = append(where, "app_name IN "+inSQL)
		args = append(args, aArgs...)
	}
	limit := parseListLimit(r, 100, 1000)
	args = append(args, limit)
	rows, err := p.db.Query(
		`SELECT id, at, actor_kind, actor_id, actor_name, tenant_id, app_name, action, entity, entity_id, reason, detail_json
		 FROM platform_audit WHERE `+strings.Join(where, " AND ")+` ORDER BY id DESC LIMIT ?`,
		args...,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []AuditEntry{}
	for rows.Next() {
		var e AuditEntry
		var tid sql.NullInt64
		var detail string
		if err := rows.Scan(&e.ID, &e.At, &e.ActorKind, &e.ActorID, &e.ActorName, &tid, &e.AppName, &e.Action, &e.Entity, &e.EntityID, &e.Reason, &detail); err != nil {
			writeProblem(w, r, err)
			return
		}
		if tid.Valid {
			v := tid.Int64
			if !p.staffCanScopeTenant(staff, v) {
				continue
			}
			e.TenantID = &v
		} else if len(staff.ScopedTenants) > 0 {
			continue
		}
		if len(staff.ScopedApps) > 0 && !p.staffCanScopeApp(staff, e.AppName) {
			continue
		}
		e.Detail = json.RawMessage(detail)
		items = append(items, e)
	}
	if err := rows.Err(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func mapKeysSorted(m map[string]bool) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}
