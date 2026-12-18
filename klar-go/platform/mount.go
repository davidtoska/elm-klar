package platform

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// AppSpec describes one application mounted into the modular monolith platform.
type AppSpec struct {
	// Name is the unique lowercase identifier of the app (^[a-z][a-z0-9_-]{0,31}$).
	Name string
	// Prefix is the URL mount prefix; defaults to "/apps/" + Name when empty.
	Prefix string
	// Permissions declares the complete set of action permissions this app recognizes.
	// Tenant admins cannot invent permissions outside this list when defining custom roles.
	Permissions []string
	// Migrations are applied automatically to each tenant's dedicated SQLite file on first open and on Mount.
	Migrations []klar.Migration
	// Handler builds the http.Handler for one authenticated, tenant-scoped request.
	// The request URL path has Prefix stripped (e.g. "/apps/ledger/api/orders" -> "/api/orders").
	Handler func(rc *RequestContext) http.Handler
}

// RequestContext is injected into every mounted app request after authentication,
// tenant lifecycle validation, database-per-tenant open, and 3-level access resolution.
type RequestContext struct {
	Platform *Platform
	User     PlatformUser
	Tenant   TenantInfo
	AppName  string
	DB       *sql.DB
	Access   *Access
	Session  UserSessionInfo
	APIKeyID int64
}

// Mount validates and registers an application under /apps/<name>/... (or spec.Prefix).
// It registers the app's migrations with the tenant DB pool and migrates any existing
// tenant databases for that app on startup.
func (p *Platform) Mount(spec AppSpec) error {
	if err := ValidateAppName(spec.Name); err != nil {
		return err
	}
	if spec.Handler == nil {
		return fmt.Errorf("platform: app %q Handler is required", spec.Name)
	}
	prefix := strings.TrimRight(strings.TrimSpace(spec.Prefix), "/")
	if prefix == "" {
		prefix = "/apps/" + spec.Name
	}
	if !strings.HasPrefix(prefix, "/") {
		return fmt.Errorf("platform: app %q Prefix must start with '/'", spec.Name)
	}
	spec.Prefix = prefix

	p.appsMu.RLock()
	_, exists := p.apps[spec.Name]
	p.appsMu.RUnlock()
	if exists {
		return fmt.Errorf("platform: app %q is already mounted", spec.Name)
	}
	copied := spec
	copied.Permissions = append([]string(nil), spec.Permissions...)
	copied.Migrations = append([]klar.Migration(nil), spec.Migrations...)

	if err := p.pool.RegisterMigrations(spec.Name, copied.Migrations); err != nil {
		return err
	}
	if err := p.pool.MigrateExisting(spec.Name); err != nil {
		return err
	}

	p.appsMu.Lock()
	if _, exists := p.apps[spec.Name]; exists {
		p.appsMu.Unlock()
		return fmt.Errorf("platform: app %q is already mounted", spec.Name)
	}
	p.apps[spec.Name] = &copied
	p.appOrder = append(p.appOrder, spec.Name)
	p.appsMu.Unlock()

	appRef := &copied
	p.mux.HandleFunc(prefix+"/", func(w http.ResponseWriter, r *http.Request) {
		p.serveMountedApp(appRef, w, r)
	})
	p.mux.HandleFunc(prefix, func(w http.ResponseWriter, r *http.Request) {
		p.serveMountedApp(appRef, w, r)
	})
	return nil
}

// MountedApps returns copies of all mounted AppSpecs in mount order.
func (p *Platform) MountedApps() []AppSpec {
	p.appsMu.RLock()
	defer p.appsMu.RUnlock()
	out := make([]AppSpec, 0, len(p.appOrder))
	for _, name := range p.appOrder {
		if a, ok := p.apps[name]; ok {
			cp := *a
			cp.Permissions = append([]string(nil), a.Permissions...)
			cp.Migrations = append([]klar.Migration(nil), a.Migrations...)
			out = append(out, cp)
		}
	}
	return out
}

func (p *Platform) getMountedApp(name string) (*AppSpec, bool) {
	p.appsMu.RLock()
	defer p.appsMu.RUnlock()
	a, ok := p.apps[name]
	return a, ok
}

func (p *Platform) declaredAppPermissions(name string) []string {
	a, ok := p.getMountedApp(name)
	if !ok {
		return nil
	}
	return a.Permissions
}

func (p *Platform) serveMountedApp(spec *AppSpec, w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	if err := p.checkOrigin(r); err != nil {
		writeProblem(w, r, err)
		return
	}

	user, sess, tenantID, keyID, keyScopes, err := p.authenticateUserOrAPIKey(r)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if tenantID <= 0 {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "noTenant",
			"No active tenant is selected for this account.",
			"Ingen aktiv leietaker er valgt for denne kontoen."))
		return
	}

	tenant, err := p.GetTenant(tenantID)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}

	// Enforce tenant lifecycle state.
	switch tenant.State {
	case TenantSuspended:
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "tenantSuspended",
			"This tenant is suspended.",
			"Denne leietakeren er suspendert."))
		return
	case TenantClosed:
		writeProblem(w, r, newProblem(r, http.StatusConflict, "tenantClosed",
			"This tenant is closed.",
			"Denne leietakeren er stengt."))
		return
	case TenantDeleted:
		writeProblem(w, r, newProblem(r, http.StatusConflict, "tenantDeleted",
			"This tenant has been deleted.",
			"Denne leietakeren er slettet."))
		return
	}

	// Enforce tenant security policy on interactive user sessions (not API keys).
	if keyID == 0 {
		if err := p.enforceTenantSessionPolicy(r, user, tenant, sess); err != nil {
			writeProblem(w, r, err)
			return
		}
	}

	// Resolve 3-level access (app enablement + plan + user roles/groups + scopes).
	var access *Access
	if keyID > 0 && user.ID == 0 {
		// Tenant-level API key: check app enabled & plan allowed, build access from keyScopes.
		access, err = p.resolveTenantAPIKeyAccess(tenant.ID, spec.Name, keyScopes)
	} else {
		access, err = p.resolveAccess(tenant.ID, user.ID, spec.Name, keyID > 0, keyScopes)
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if !access.HasAppAccess {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "appAccessDenied",
			"You do not have access to this application.",
			"Du har ikke tilgang til denne applikasjonen."))
		return
	}

	tenantDB, releaseDB, err := p.pool.Acquire(spec.Name, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer releaseDB()

	rc := &RequestContext{
		Platform: p,
		User:     user,
		Tenant:   tenant,
		AppName:  spec.Name,
		DB:       tenantDB,
		Access:   access,
		Session:  sess,
		APIKeyID: keyID,
	}

	cloned := r.Clone(r.Context())
	trimmed := strings.TrimPrefix(r.URL.Path, spec.Prefix)
	if trimmed == "" {
		trimmed = "/"
	}
	cloned.URL.Path = trimmed
	if r.URL.RawPath != "" {
		rawTrimmed := strings.TrimPrefix(r.URL.RawPath, spec.Prefix)
		if rawTrimmed == "" {
			rawTrimmed = "/"
		}
		cloned.URL.RawPath = rawTrimmed
	}

	h := spec.Handler(rc)
	if h == nil {
		writeProblem(w, r, fmt.Errorf("platform: app %q returned nil handler", spec.Name))
		return
	}
	h.ServeHTTP(w, cloned)
}

func (p *Platform) resolveTenantAPIKeyAccess(tenantID int64, appName string, keyScopes []string) (*Access, error) {
	acc := &Access{
		TenantID:    tenantID,
		AppName:     appName,
		Permissions: map[string]AccessScope{},
	}
	var enabled int
	err := p.db.QueryRow(`SELECT enabled FROM platform_tenant_apps WHERE tenant_id=? AND app_name=?`, tenantID, appName).Scan(&enabled)
	if errors.Is(err, sql.ErrNoRows) || enabled == 0 {
		return acc, nil
	}
	if err != nil {
		return nil, err
	}
	allowedByPlan, err := p.planAllowsApp(tenantID, appName)
	if err != nil || !allowedByPlan {
		return acc, err
	}
	declared := p.declaredAppPermissions(appName)
	declaredSet := map[string]bool{}
	for _, dp := range declared {
		declaredSet[dp] = true
	}
	for _, ks := range keyScopes {
		if ks == "*" {
			for _, dp := range declared {
				acc.Permissions[dp] = ScopeAll
			}
			continue
		}
		if len(declaredSet) == 0 || declaredSet[ks] {
			acc.Permissions[ks] = ScopeAll
		}
	}
	if len(acc.Permissions) > 0 {
		acc.HasAppAccess = true
	}
	return acc, nil
}

func (p *Platform) enforceTenantSessionTTL(r *http.Request, tenant TenantInfo, sess UserSessionInfo) error {
	now := p.now()
	if tenant.SecurityPolicy.SessionTTLMinutes > 0 {
		maxLife := time.Duration(tenant.SecurityPolicy.SessionTTLMinutes) * time.Minute
		if now.Sub(sess.CreatedAt) >= maxLife {
			_, _ = p.db.Exec(`DELETE FROM platform_user_sessions WHERE token_hash=?`, sess.TokenHash)
			return newProblem(r, http.StatusUnauthorized, "unauthenticated",
				"Your session has ended. Sign in again.",
				"Økten er avsluttet. Logg inn på nytt.")
		}
	}
	return nil
}

func (p *Platform) enforceTenantSessionPolicy(r *http.Request, user PlatformUser, tenant TenantInfo, sess UserSessionInfo) error {
	if err := p.enforceTenantSessionTTL(r, tenant, sess); err != nil {
		return err
	}
	need2FA := user.TOTPEnabled || tenant.SecurityPolicy.Require2FA
	if need2FA && sess.SecondFactor.IsZero() {
		return newProblem(r, http.StatusForbidden, "secondFactorRequired",
			"Two-factor verification is required.",
			"Tofaktorbekreftelse er påkrevd.")
	}
	return nil
}

// --- Unified user session routes (/api/health, /api/session, /api/session/totp, /api/session/tenant) ---

func (p *Platform) registerSessionRoutes() {
	healthHandler := func(w http.ResponseWriter, r *http.Request) {
		var one int
		if err := p.db.QueryRow(`SELECT 1`).Scan(&one); err != nil {
			writeProblem(w, r, newProblem(r, http.StatusServiceUnavailable, "unavailable",
				"Database unavailable.", "Databasen er utilgjengelig."))
			return
		}
		mounted := p.MountedApps()
		names := make([]string, 0, len(mounted))
		for _, a := range mounted {
			names = append(names, a.Name)
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"status": "ok",
			"apps":   names,
		})
	}
	p.mux.HandleFunc("GET /api/health", healthHandler)
	p.mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})
	p.mux.HandleFunc("GET /readyz", healthHandler)

	p.mux.HandleFunc("POST /api/session", p.handleUserSignIn)
	p.mux.HandleFunc("GET /api/session", p.handleUserSessionGet)
	p.mux.HandleFunc("DELETE /api/session", p.handleUserSignOut)
	p.mux.HandleFunc("POST /api/session/totp", p.handleUserVerifyTOTP)
	p.mux.HandleFunc("POST /api/session/tenant", p.handleUserSwitchTenant)
}

func (p *Platform) setUserCookie(w http.ResponseWriter, r *http.Request, value string, maxAge int) {
	http.SetCookie(w, &http.Cookie{
		Name:     UserSessionCookie,
		Value:    value,
		Path:     "/",
		MaxAge:   maxAge,
		HttpOnly: true,
		SameSite: http.SameSiteStrictMode,
		Secure:   p.cfg.CookieSecure || r.TLS != nil,
	})
}

func (p *Platform) handleUserSignIn(w http.ResponseWriter, r *http.Request) {
	if err := p.checkOrigin(r); err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		Email    string `json:"email"`
		Password string `json:"password"`
		TenantID int64  `json:"tenantId"`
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
	if p.userThrottle.tooMany(email, now) || (ip != "" && p.ipThrottle.tooMany(ip, now)) {
		writeProblem(w, r, newProblem(r, http.StatusTooManyRequests, "tooManyAttempts",
			"Too many attempts. Wait a minute and try again.",
			"For mange forsøk. Vent ett minutt og prøv igjen."))
		return
	}

	var id int64
	var name, pwHash string
	var lockedAt, disabledAt sql.NullString
	err := p.db.QueryRow(
		`SELECT id, name, password_hash, locked_at, disabled_at FROM platform_users WHERE email=?`,
		email,
	).Scan(&id, &name, &pwHash, &lockedAt, &disabledAt)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, err)
		return
	}
	known := err == nil && lockedAt.String == "" && disabledAt.String == ""
	if !known {
		pwHash = decoyHash()
	}
	if !klar.CheckPassword(in.Password, pwHash) || !known {
		p.userThrottle.record(email, now)
		if ip != "" {
			p.ipThrottle.record(ip, now)
		}
		_ = p.WriteAudit(p.db, "user", 0, email, nil, "", "auth.failed", "user", "0", "", map[string]string{"email": email})
		writeProblem(w, r, newProblem(r, http.StatusUnauthorized, "badCredentials",
			"The email or password is wrong.",
			"E-posten eller passordet er feil."))
		return
	}

	activeTenantID, err := p.chooseUserTenant(id, in.TenantID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}

	if oldCookie, err := r.Cookie(UserSessionCookie); err == nil && oldCookie.Value != "" {
		_, _ = p.db.Exec(`DELETE FROM platform_user_sessions WHERE token_hash=?`, hashToken(oldCookie.Value))
	}
	_, _ = p.db.Exec(`DELETE FROM platform_user_sessions WHERE expires_at<=?`, stamp(now))

	token := newToken()
	var tidVal any
	if activeTenantID > 0 {
		tidVal = activeTenantID
	}
	expiresAt := now.Add(p.cfg.UserSessionTTL)
	if _, err := p.db.Exec(
		`INSERT INTO platform_user_sessions(token_hash, user_id, tenant_id, created_at, expires_at, last_seen_at, address)
		 VALUES(?, ?, ?, ?, ?, ?, ?)`,
		hashToken(token), id, tidVal, stamp(now), stamp(expiresAt), stamp(now), remoteHost(r),
	); err != nil {
		writeProblem(w, r, err)
		return
	}
	var auditTID *int64
	if activeTenantID > 0 {
		auditTID = ptrInt64(activeTenantID)
	}
	_ = p.WriteAudit(p.db, "user", id, name, auditTID, "", "auth.login", "user", fmt.Sprintf("%d", id), "", nil)

	p.setUserCookie(w, r, token, int(p.cfg.UserSessionTTL.Seconds()))
	payload, err := p.buildUserSessionPayload(id, activeTenantID, false)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, payload)
}

func (p *Platform) handleUserSessionGet(w http.ResponseWriter, r *http.Request) {
	user, sess, tenantID, err := p.authenticateUserCookie(r)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if tenantID > 0 {
		t, err := p.GetTenant(tenantID)
		if err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				writeProblem(w, r, newProblem(r, http.StatusUnauthorized, "unauthenticated",
					"Tenant is unavailable.", "Leietakeren er utilgjengelig."))
				return
			}
			writeProblem(w, r, err)
			return
		}
		if err := p.enforceTenantSessionTTL(r, t, sess); err != nil {
			writeProblem(w, r, err)
			return
		}
	}
	payload, err := p.buildUserSessionPayload(user.ID, tenantID, !sess.SecondFactor.IsZero())
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, payload)
}

func (p *Platform) handleUserSignOut(w http.ResponseWriter, r *http.Request) {
	if err := p.checkOrigin(r); err != nil {
		writeProblem(w, r, err)
		return
	}
	if cookie, err := r.Cookie(UserSessionCookie); err == nil && cookie.Value != "" {
		var uid int64
		var tid sql.NullInt64
		if err := p.db.QueryRow(
			`DELETE FROM platform_user_sessions WHERE token_hash=? RETURNING user_id, tenant_id`,
			hashToken(cookie.Value),
		).Scan(&uid, &tid); err == nil {
			var name string
			_ = p.db.QueryRow(`SELECT name FROM platform_users WHERE id=?`, uid).Scan(&name)
			var auditTID *int64
			if tid.Valid && tid.Int64 > 0 {
				auditTID = ptrInt64(tid.Int64)
			}
			_ = p.WriteAudit(p.db, "user", uid, name, auditTID, "", "auth.logout", "user", fmt.Sprintf("%d", uid), "", nil)
		}
	}
	p.setUserCookie(w, r, "", -1)
	w.WriteHeader(http.StatusNoContent)
}

func (p *Platform) handleUserVerifyTOTP(w http.ResponseWriter, r *http.Request) {
	if err := p.checkOrigin(r); err != nil {
		writeProblem(w, r, err)
		return
	}
	user, sess, tenantID, err := p.authenticateUserCookie(r)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if tenantID > 0 {
		t, err := p.GetTenant(tenantID)
		if err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				writeProblem(w, r, newProblem(r, http.StatusUnauthorized, "unauthenticated",
					"Tenant is unavailable.", "Leietakeren er utilgjengelig."))
				return
			}
			writeProblem(w, r, err)
			return
		}
		if err := p.enforceTenantSessionTTL(r, t, sess); err != nil {
			writeProblem(w, r, err)
			return
		}
	}
	var in struct {
		Code string `json:"code"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	throttleKey := fmt.Sprintf("user:%d", user.ID)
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
	var enabled int
	var lastStep int64
	if err := tx.QueryRow(`SELECT totp_secret, totp_enabled, totp_last_step FROM platform_users WHERE id=?`, user.ID).Scan(&secret, &enabled, &lastStep); err != nil {
		writeProblem(w, r, err)
		return
	}
	if enabled == 0 || secret == "" {
		writeProblem(w, r, newProblem(r, http.StatusBadRequest, "totpNotEnabled",
			"Two-factor authentication is not enabled on this account.",
			"Tofaktorautentisering er ikke aktivert på denne kontoen."))
		return
	}
	var auditTID *int64
	if tenantID > 0 {
		auditTID = ptrInt64(tenantID)
	}
	step, ok := VerifyTOTP(secret, in.Code, nowTime, lastStep)
	if !ok {
		_ = tx.Rollback()
		p.totpThrottle.record(throttleKey, nowTime)
		_ = p.WriteAudit(p.db, "user", user.ID, user.Name, auditTID, "", "auth.totp_failed", "user", fmt.Sprintf("%d", user.ID), "", nil)
		writeProblem(w, r, newProblem(r, http.StatusUnauthorized, "invalidCode",
			"The verification code is invalid or already used.",
			"Bekreftelseskoden er ugyldig eller allerede brukt."))
		return
	}
	now := stamp(nowTime)
	if _, err := tx.Exec(`UPDATE platform_users SET totp_last_step=?, updated_at=? WHERE id=?`, step, now, user.ID); err != nil {
		writeProblem(w, r, err)
		return
	}
	if _, err := tx.Exec(`UPDATE platform_user_sessions SET second_factor_at=? WHERE token_hash=?`, now, sess.TokenHash); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := p.WriteAudit(tx, "user", user.ID, user.Name, auditTID, "", "auth.totp_verified", "user", fmt.Sprintf("%d", user.ID), "", nil); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	payload, err := p.buildUserSessionPayload(user.ID, tenantID, true)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, payload)
}

func (p *Platform) handleUserSwitchTenant(w http.ResponseWriter, r *http.Request) {
	if err := p.checkOrigin(r); err != nil {
		writeProblem(w, r, err)
		return
	}
	user, sess, _, err := p.authenticateUserCookie(r)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		TenantID int64 `json:"tenantId"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	var status string
	err = p.db.QueryRow(
		`SELECT status FROM platform_memberships WHERE tenant_id=? AND user_id=?`,
		in.TenantID, user.ID,
	).Scan(&status)
	if errors.Is(err, sql.ErrNoRows) || status != "active" {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if _, err := p.db.Exec(`UPDATE platform_user_sessions SET tenant_id=? WHERE token_hash=?`, in.TenantID, sess.TokenHash); err != nil {
		writeProblem(w, r, err)
		return
	}
	payload, err := p.buildUserSessionPayload(user.ID, in.TenantID, !sess.SecondFactor.IsZero())
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, payload)
}

func (p *Platform) chooseUserTenant(userID, requested int64) (int64, error) {
	if requested > 0 {
		var status string
		err := p.db.QueryRow(`SELECT status FROM platform_memberships WHERE tenant_id=? AND user_id=?`, requested, userID).Scan(&status)
		if err == nil && status == "active" {
			return requested, nil
		}
		if err != nil && !errors.Is(err, sql.ErrNoRows) {
			return 0, err
		}
	}
	var tid int64
	err := p.db.QueryRow(
		`SELECT m.tenant_id FROM platform_memberships m
		 JOIN platform_tenants t ON t.id = m.tenant_id
		 WHERE m.user_id=? AND m.status='active' AND t.state IN ('trial','active')
		 ORDER BY m.tenant_id LIMIT 1`,
		userID,
	).Scan(&tid)
	if err == nil {
		return tid, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return 0, err
	}
	err = p.db.QueryRow(
		`SELECT tenant_id FROM platform_memberships WHERE user_id=? AND status='active' ORDER BY tenant_id LIMIT 1`,
		userID,
	).Scan(&tid)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, nil
	}
	return tid, err
}

func (p *Platform) loadUser(userID int64) (PlatformUser, error) {
	var u PlatformUser
	var totpEnabled int
	var lockedAt, disabledAt sql.NullString
	var prefsRaw string
	err := p.db.QueryRow(
		`SELECT id, email, name, totp_enabled, locked_at, disabled_at, preferences_json, created_at, updated_at
		 FROM platform_users WHERE id=?`,
		userID,
	).Scan(&u.ID, &u.Email, &u.Name, &totpEnabled, &lockedAt, &disabledAt, &prefsRaw, &u.CreatedAt, &u.UpdatedAt)
	if err != nil {
		return PlatformUser{}, err
	}
	u.TOTPEnabled = totpEnabled != 0
	u.LockedAt = lockedAt.String
	u.DisabledAt = disabledAt.String
	u.Preferences = map[string]any{}
	_ = json.Unmarshal([]byte(prefsRaw), &u.Preferences)
	return u, nil
}

func (p *Platform) authenticateUserCookie(r *http.Request) (PlatformUser, UserSessionInfo, int64, error) {
	cookie, err := r.Cookie(UserSessionCookie)
	if err != nil || cookie.Value == "" {
		return PlatformUser{}, UserSessionInfo{}, 0, newProblem(r, http.StatusUnauthorized, "unauthenticated",
			"Sign in to continue.", "Logg inn for å fortsette.")
	}
	ended := newProblem(r, http.StatusUnauthorized, "unauthenticated",
		"Your session has ended. Sign in again.", "Økten er avsluttet. Logg inn på nytt.")

	tokHash := hashToken(cookie.Value)
	var sess UserSessionInfo
	var tid sql.NullInt64
	var created, expires, lastSeen string
	var sf sql.NullString
	err = p.db.QueryRow(
		`SELECT user_id, tenant_id, created_at, expires_at, last_seen_at, address, second_factor_at
		 FROM platform_user_sessions WHERE token_hash=?`,
		tokHash,
	).Scan(&sess.UserID, &tid, &created, &expires, &lastSeen, &sess.Address, &sf)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && expires <= stamp(p.now())) {
		return PlatformUser{}, UserSessionInfo{}, 0, ended
	}
	if err != nil {
		return PlatformUser{}, UserSessionInfo{}, 0, err
	}
	sess.TokenHash = tokHash
	sess.CreatedAt = parseMoment(created)
	sess.ExpiresAt = parseMoment(expires)
	sess.LastSeenAt = parseMoment(lastSeen)
	sess.SecondFactor = parseMoment(sf.String)
	if tid.Valid {
		sess.TenantID = tid.Int64
	}

	user, err := p.loadUser(sess.UserID)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && (user.LockedAt != "" || user.DisabledAt != "")) {
		return PlatformUser{}, UserSessionInfo{}, 0, ended
	}
	if err != nil {
		return PlatformUser{}, UserSessionInfo{}, 0, err
	}

	if now := p.now(); now.Sub(sess.LastSeenAt) >= time.Minute {
		_, _ = p.db.Exec(`UPDATE platform_user_sessions SET last_seen_at=?, address=? WHERE token_hash=?`,
			stamp(now), remoteHost(r), tokHash)
	}

	tenantID := sess.TenantID
	if hdr := strings.TrimSpace(r.Header.Get("X-Tenant-ID")); hdr != "" {
		reqTID, parseErr := strconv.ParseInt(hdr, 10, 64)
		if parseErr != nil || reqTID <= 0 {
			return PlatformUser{}, UserSessionInfo{}, 0, notFoundProblem(r)
		}
		var status string
		err := p.db.QueryRow(`SELECT status FROM platform_memberships WHERE tenant_id=? AND user_id=?`, reqTID, user.ID).Scan(&status)
		if errors.Is(err, sql.ErrNoRows) || status != "active" {
			return PlatformUser{}, UserSessionInfo{}, 0, notFoundProblem(r)
		}
		if err != nil {
			return PlatformUser{}, UserSessionInfo{}, 0, err
		}
		tenantID = reqTID
	} else if tenantID == 0 {
		tenantID, _ = p.chooseUserTenant(user.ID, 0)
	}
	sess.TenantID = tenantID
	return user, sess, tenantID, nil
}

func (p *Platform) authenticateUserOrAPIKey(r *http.Request) (PlatformUser, UserSessionInfo, int64, int64, []string, error) {
	auth := strings.TrimSpace(r.Header.Get("Authorization"))
	if len(auth) >= 6 && strings.EqualFold(auth[:6], "bearer") && (len(auth) == 6 || auth[6] == ' ' || auth[6] == '\t') {
		rawKey := strings.TrimSpace(auth[6:])
		if rawKey == "" {
			return PlatformUser{}, UserSessionInfo{}, 0, 0, nil, newProblem(r, http.StatusUnauthorized, "unauthenticated",
				"Invalid API key.", "Ugyldig API-nøkkel.")
		}
		var keyID, tenantID int64
		var userID sql.NullInt64
		var scopesRaw string
		var expiresAt, revokedAt, lastUsedAt sql.NullString
		nowTime := p.now()
		err := p.db.QueryRow(
			`SELECT id, tenant_id, user_id, scopes_json, expires_at, revoked_at, last_used_at FROM platform_api_keys WHERE key_hash=?`,
			hashToken(rawKey),
		).Scan(&keyID, &tenantID, &userID, &scopesRaw, &expiresAt, &revokedAt, &lastUsedAt)
		if errors.Is(err, sql.ErrNoRows) || (err == nil && (revokedAt.String != "" || (expiresAt.String != "" && expiresAt.String <= stamp(nowTime)))) {
			return PlatformUser{}, UserSessionInfo{}, 0, 0, nil, newProblem(r, http.StatusUnauthorized, "unauthenticated",
				"Invalid or expired API key.", "Ugyldig eller utløpt API-nøkkel.")
		}
		if err != nil {
			return PlatformUser{}, UserSessionInfo{}, 0, 0, nil, err
		}
		if lastUsedAt.String == "" || lastUsedAt.String <= stamp(nowTime.Add(-time.Minute)) {
			_, _ = p.db.Exec(`UPDATE platform_api_keys SET last_used_at=? WHERE id=?`, stamp(nowTime), keyID)
		}
		var scopes []string
		_ = json.Unmarshal([]byte(scopesRaw), &scopes)

		var u PlatformUser
		if userID.Valid && userID.Int64 > 0 {
			u, err = p.loadUser(userID.Int64)
			if err != nil || u.LockedAt != "" || u.DisabledAt != "" {
				return PlatformUser{}, UserSessionInfo{}, 0, 0, nil, newProblem(r, http.StatusUnauthorized, "unauthenticated",
					"API key owner is unavailable.", "Eieren av API-nøkkelen er utilgjengelig.")
			}
		} else {
			u = PlatformUser{ID: 0, Name: "API Key"}
		}
		return u, UserSessionInfo{UserID: u.ID, TenantID: tenantID}, tenantID, keyID, scopes, nil
	}

	user, sess, tenantID, err := p.authenticateUserCookie(r)
	return user, sess, tenantID, 0, nil, err
}

func (p *Platform) buildUserSessionPayload(userID, activeTenantID int64, secondFactorDone bool) (map[string]any, error) {
	user, err := p.loadUser(userID)
	if err != nil {
		return nil, err
	}
	rows, err := p.db.Query(
		`SELECT t.id, t.slug, t.name, t.state, t.plan_key, m.department, m.team
		 FROM platform_memberships m
		 JOIN platform_tenants t ON t.id = m.tenant_id
		 WHERE m.user_id=? AND m.status='active'
		 ORDER BY t.id`,
		userID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	type tenantBrief struct {
		ID         int64       `json:"id"`
		Slug       string      `json:"slug"`
		Name       string      `json:"name"`
		State      TenantState `json:"state"`
		PlanKey    string      `json:"planKey"`
		Department string      `json:"department"`
		Team       string      `json:"team"`
	}
	tenants := []tenantBrief{}
	for rows.Next() {
		var tb tenantBrief
		var stateStr string
		if err := rows.Scan(&tb.ID, &tb.Slug, &tb.Name, &stateStr, &tb.PlanKey, &tb.Department, &tb.Team); err != nil {
			return nil, err
		}
		tb.State = TenantState(stateStr)
		tenants = append(tenants, tb)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}

	var activeTenant any
	appsAccess := map[string]*Access{}
	isAdmin := false
	need2FA := user.TOTPEnabled
	var loadedTenant *TenantInfo
	if activeTenantID > 0 {
		if t, err := p.GetTenant(activeTenantID); err == nil {
			loadedTenant = &t
			if t.SecurityPolicy.Require2FA {
				need2FA = true
			}
		}
	}
	secondFactorRequired := need2FA && !secondFactorDone
	if secondFactorRequired {
		user.Preferences = nil
		if loadedTenant != nil {
			activeTenant = map[string]any{
				"id":      loadedTenant.ID,
				"slug":    loadedTenant.Slug,
				"name":    loadedTenant.Name,
				"state":   loadedTenant.State,
				"planKey": loadedTenant.PlanKey,
			}
		}
	} else if loadedTenant != nil {
		activeTenant = loadedTenant
		isAdmin, _ = p.IsTenantAdmin(activeTenantID, userID)
		for _, app := range p.MountedApps() {
			if acc, err := p.ResolveAccess(activeTenantID, userID, app.Name); err == nil && acc.HasAppAccess {
				appsAccess[app.Name] = acc
			}
		}
	}

	return map[string]any{
		"user":                 user,
		"activeTenant":         activeTenant,
		"tenants":              tenants,
		"isTenantAdmin":        isAdmin,
		"apps":                 appsAccess,
		"secondFactorVerified": secondFactorDone,
		"secondFactorRequired": secondFactorRequired,
	}, nil
}
