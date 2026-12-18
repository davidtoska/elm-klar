package platform

import (
	"bytes"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"mime"
	"net/http"
	"sort"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

func (p *Platform) registerTenantAdminRoutes() {
	// Invitation acceptance (unauthenticated or authenticated invitee).
	p.mux.HandleFunc("POST /account-api/invitations/accept", p.handleAcceptInvitation)

	// --- My Account (/account-api/me/...) ---
	p.mux.HandleFunc("GET /account-api/me/profile", p.userHandler(true, p.handleMeProfileGet))
	p.mux.HandleFunc("PATCH /account-api/me/profile", p.userHandler(false, p.handleMeProfileUpdate))
	p.mux.HandleFunc("POST /account-api/me/password", p.userHandler(false, p.handleMeChangePassword))
	p.mux.HandleFunc("POST /account-api/me/totp/setup", p.userHandler(true, p.handleMeTOTPSetup))
	p.mux.HandleFunc("POST /account-api/me/totp/confirm", p.userHandler(true, p.handleMeTOTPConfirm))
	p.mux.HandleFunc("GET /account-api/me/sessions", p.userHandler(false, p.handleMeListSessions))
	p.mux.HandleFunc("DELETE /account-api/me/sessions/{id}", p.userHandler(false, p.handleMeRevokeSession))
	p.mux.HandleFunc("GET /account-api/me/api-keys", p.userHandler(false, p.handleMeListAPIKeys))
	p.mux.HandleFunc("POST /account-api/me/api-keys", p.userHandler(false, p.handleMeCreateAPIKey))
	p.mux.HandleFunc("DELETE /account-api/me/api-keys/{id}", p.userHandler(false, p.handleMeRevokeAPIKey))
	p.mux.HandleFunc("GET /account-api/me/apps", p.userHandler(false, p.handleMeApps))
	p.mux.HandleFunc("POST /account-api/me/access-requests", p.userHandler(false, p.handleMeCreateAccessRequest))

	// --- Tenant Admin (/account-api/...) ---
	// Users & Invitations
	p.mux.HandleFunc("GET /account-api/users", p.tenantAdminHandler(p.handleTenantListUsers))
	p.mux.HandleFunc("POST /account-api/invitations", p.tenantAdminHandler(p.handleTenantCreateInvitation))
	p.mux.HandleFunc("POST /account-api/users/{id}/deactivate", p.tenantAdminHandler(p.handleTenantDeactivateUser))
	p.mux.HandleFunc("POST /account-api/users/{id}/end-sessions", p.tenantAdminHandler(p.handleTenantEndUserSessions))
	p.mux.HandleFunc("POST /account-api/users/{id}/reset-2fa", p.tenantAdminHandler(p.handleTenantResetUser2FA))
	p.mux.HandleFunc("POST /account-api/users/{id}/roles", p.tenantAdminHandler(p.handleTenantSetUserRoles))

	// Roles
	p.mux.HandleFunc("GET /account-api/roles", p.tenantAdminHandler(p.handleTenantListRoles))
	p.mux.HandleFunc("POST /account-api/roles", p.tenantAdminHandler(p.handleTenantCreateRole))
	p.mux.HandleFunc("PATCH /account-api/roles/{id}", p.tenantAdminHandler(p.handleTenantUpdateRole))
	p.mux.HandleFunc("DELETE /account-api/roles/{id}", p.tenantAdminHandler(p.handleTenantDeleteRole))

	// Groups / Teams
	p.mux.HandleFunc("GET /account-api/groups", p.tenantAdminHandler(p.handleTenantListGroups))
	p.mux.HandleFunc("POST /account-api/groups", p.tenantAdminHandler(p.handleTenantCreateGroup))
	p.mux.HandleFunc("POST /account-api/groups/{id}/members", p.tenantAdminHandler(p.handleTenantAddGroupMember))
	p.mux.HandleFunc("DELETE /account-api/groups/{id}/members/{userId}", p.tenantAdminHandler(p.handleTenantRemoveGroupMember))
	p.mux.HandleFunc("POST /account-api/groups/{id}/roles", p.tenantAdminHandler(p.handleTenantAddGroupRole))
	p.mux.HandleFunc("DELETE /account-api/groups/{id}/roles/{roleId}", p.tenantAdminHandler(p.handleTenantRemoveGroupRole))

	// App access
	p.mux.HandleFunc("GET /account-api/apps", p.tenantAdminHandler(p.handleTenantListApps))
	p.mux.HandleFunc("POST /account-api/apps/{app}/access", p.tenantAdminHandler(p.handleTenantGrantAppAccess))

	// Security policy & org settings
	p.mux.HandleFunc("GET /account-api/security-policy", p.tenantAdminHandler(p.handleTenantGetSecurityPolicy))
	p.mux.HandleFunc("PUT /account-api/security-policy", p.tenantAdminHandler(p.handleTenantUpdateSecurityPolicy))
	p.mux.HandleFunc("GET /account-api/settings", p.tenantAdminHandler(p.handleTenantGetSettings))
	p.mux.HandleFunc("PUT /account-api/settings", p.tenantAdminHandler(p.handleTenantUpdateSettings))

	// Plan & usage (read-only)
	p.mux.HandleFunc("GET /account-api/plan", p.tenantAdminHandler(p.handleTenantGetPlan))

	// Tenant API keys
	p.mux.HandleFunc("GET /account-api/api-keys", p.tenantAdminHandler(p.handleTenantListAPIKeys))
	p.mux.HandleFunc("POST /account-api/api-keys", p.tenantAdminHandler(p.handleTenantCreateAPIKey))
	p.mux.HandleFunc("DELETE /account-api/api-keys/{id}", p.tenantAdminHandler(p.handleTenantRevokeAPIKey))

	// Tenant audit & CSV export
	p.mux.HandleFunc("GET /account-api/audit", p.tenantAdminHandler(p.handleTenantListAudit))
	p.mux.HandleFunc("GET /account-api/audit/export", p.tenantAdminHandler(p.handleTenantExportAuditCSV))

	// Support access consent
	p.mux.HandleFunc("GET /account-api/support-requests", p.tenantAdminHandler(p.handleTenantListSupportRequests))
	p.mux.HandleFunc("POST /account-api/support-requests/{id}/approve", p.tenantAdminHandler(p.handleTenantApproveSupport))
	p.mux.HandleFunc("POST /account-api/support-requests/{id}/deny", p.tenantAdminHandler(p.handleTenantDenySupport))
	p.mux.HandleFunc("POST /account-api/support-requests/{id}/revoke", p.tenantAdminHandler(p.handleTenantRevokeSupport))

	// Data export & deletion request
	p.mux.HandleFunc("GET /account-api/data/export", p.tenantAdminHandler(p.handleTenantExportData))
	p.mux.HandleFunc("POST /account-api/data/delete-request", p.tenantAdminHandler(p.handleTenantRequestDeletion))

	// Access overview, periodic access reviews & access requests
	p.mux.HandleFunc("GET /account-api/access-overview", p.tenantAdminHandler(p.handleTenantAccessOverview))
	p.mux.HandleFunc("GET /account-api/access-reviews", p.tenantAdminHandler(p.handleTenantListAccessReviews))
	p.mux.HandleFunc("POST /account-api/access-reviews", p.tenantAdminHandler(p.handleTenantCreateAccessReview))
	p.mux.HandleFunc("POST /account-api/access-reviews/{id}/complete", p.tenantAdminHandler(p.handleTenantCompleteAccessReview))
	p.mux.HandleFunc("GET /account-api/access-requests", p.tenantAdminHandler(p.handleTenantListAccessRequests))
	p.mux.HandleFunc("POST /account-api/access-requests/{id}/decide", p.tenantAdminHandler(p.handleTenantDecideAccessRequest))
}

func (p *Platform) requireOperationalTenant(r *http.Request, tenantID int64) (TenantInfo, error) {
	if tenantID <= 0 {
		return TenantInfo{}, newProblem(r, http.StatusForbidden, "noTenant",
			"No active tenant selected.", "Ingen aktiv leietaker er valgt.")
	}
	tenant, err := p.GetTenant(tenantID)
	if errors.Is(err, sql.ErrNoRows) {
		return TenantInfo{}, notFoundProblem(r)
	}
	if err != nil {
		return TenantInfo{}, err
	}
	switch tenant.State {
	case TenantSuspended:
		return TenantInfo{}, newProblem(r, http.StatusForbidden, "tenantSuspended",
			"This tenant is suspended.", "Denne leietakeren er suspendert.")
	case TenantClosed:
		return TenantInfo{}, newProblem(r, http.StatusConflict, "tenantClosed",
			"This tenant is closed.", "Denne leietakeren er stengt.")
	case TenantDeleted:
		return TenantInfo{}, newProblem(r, http.StatusConflict, "tenantDeleted",
			"This tenant has been deleted.", "Denne leietakeren er slettet.")
	}
	return tenant, nil
}

func (p *Platform) userHandler(allowBefore2FA bool, fn func(w http.ResponseWriter, r *http.Request, user PlatformUser, sess UserSessionInfo, tenantID int64)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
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
			if allowBefore2FA {
				if err := p.enforceTenantSessionTTL(r, t, sess); err != nil {
					writeProblem(w, r, err)
					return
				}
			} else {
				if err := p.enforceTenantSessionPolicy(r, user, t, sess); err != nil {
					writeProblem(w, r, err)
					return
				}
			}
		} else if !allowBefore2FA && user.TOTPEnabled && sess.SecondFactor.IsZero() {
			writeProblem(w, r, newProblem(r, http.StatusForbidden, "secondFactorRequired",
				"Two-factor verification is required.", "Tofaktorbekreftelse er påkrevd."))
			return
		}
		fn(w, r, user, sess, tenantID)
	}
}

func (p *Platform) tenantAdminHandler(fn func(w http.ResponseWriter, r *http.Request, user PlatformUser, tenant TenantInfo)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if err := p.checkOrigin(r); err != nil {
			writeProblem(w, r, err)
			return
		}
		user, sess, tenantID, err := p.authenticateUserCookie(r)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		tenant, err := p.requireOperationalTenant(r, tenantID)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		if err := p.enforceTenantSessionPolicy(r, user, tenant, sess); err != nil {
			writeProblem(w, r, err)
			return
		}
		isAdmin, err := p.IsTenantAdmin(tenant.ID, user.ID)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		if !isAdmin {
			writeProblem(w, r, newProblem(r, http.StatusForbidden, "forbidden",
				"Tenant administrator access is required.", "Tilgang som leietakeradministrator er påkrevd."))
			return
		}
		fn(w, r, user, tenant)
	}
}

// =========================================================================
// My Account (/account-api/me/...)
// =========================================================================

func (p *Platform) handleMeProfileGet(w http.ResponseWriter, r *http.Request, user PlatformUser, sess UserSessionInfo, tenantID int64) {
	writeJSON(w, http.StatusOK, user)
}

func (p *Platform) handleMeProfileUpdate(w http.ResponseWriter, r *http.Request, user PlatformUser, sess UserSessionInfo, tenantID int64) {
	var in struct {
		Name        *string        `json:"name"`
		Preferences map[string]any `json:"preferences"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	newName := user.Name
	if in.Name != nil && strings.TrimSpace(*in.Name) != "" {
		newName = strings.TrimSpace(*in.Name)
	}
	newPrefs := user.Preferences
	if in.Preferences != nil {
		newPrefs = in.Preferences
	}
	prefsJSON, err := json.Marshal(newPrefs)
	if err != nil {
		writeProblem(w, r, validationProblem(r, map[string]string{"preferences": say(r, "Invalid preferences.", "Ugyldige innstillinger.")}))
		return
	}
	if len(prefsJSON) > maxProfileJSONBytes {
		writeProblem(w, r, validationProblem(r, map[string]string{"preferences": say(r, "Preferences exceed the 64 KiB limit.", "Innstillinger overstiger grensen på 64 KiB.")}))
		return
	}
	if _, err := p.db.Exec(
		`UPDATE platform_users SET name=?, preferences_json=?, updated_at=? WHERE id=?`,
		newName, string(prefsJSON), stamp(p.now()), user.ID,
	); err != nil {
		writeProblem(w, r, err)
		return
	}
	var auditTID *int64
	if tenantID > 0 {
		auditTID = ptrInt64(tenantID)
	}
	_ = p.WriteAudit(p.db, "user", user.ID, newName, auditTID, "account", "me.profile_update", "user", fmt.Sprintf("%d", user.ID), "", nil)
	updated, _ := p.loadUser(user.ID)
	writeJSON(w, http.StatusOK, updated)
}

func (p *Platform) handleMeChangePassword(w http.ResponseWriter, r *http.Request, user PlatformUser, sess UserSessionInfo, tenantID int64) {
	var in struct {
		CurrentPassword string `json:"currentPassword"`
		NewPassword     string `json:"newPassword"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	// Enforce the strictest MinPasswordLength across all active tenants the user belongs to.
	minLen := 8
	if rows, err := p.db.Query(`
		SELECT t.security_policy_json
		FROM platform_memberships m
		JOIN platform_tenants t ON t.id = m.tenant_id
		WHERE m.user_id = ? AND m.status = 'active' AND t.state IN ('trial','active')`, user.ID); err == nil {
		for rows.Next() {
			var raw string
			if rows.Scan(&raw) == nil {
				var pol TenantSecurityPolicy
				if json.Unmarshal([]byte(raw), &pol) == nil && pol.MinPasswordLength > minLen {
					minLen = pol.MinPasswordLength
				}
			}
		}
		rows.Close()
	}
	fields := map[string]string{}
	if in.CurrentPassword == "" {
		fields["currentPassword"] = say(r, "Current password is required.", "Nåværende passord er påkrevd.")
	}
	if len(in.NewPassword) < minLen {
		fields["newPassword"] = say(r,
			fmt.Sprintf("Password must be at least %d characters.", minLen),
			fmt.Sprintf("Passordet må være minst %d tegn.", minLen))
	}
	if len(fields) > 0 {
		writeProblem(w, r, validationProblem(r, fields))
		return
	}

	pwThrottleKey := "pw:" + user.Email
	nowTime := p.now()
	if p.userThrottle.tooMany(pwThrottleKey, nowTime) {
		writeProblem(w, r, newProblem(r, http.StatusTooManyRequests, "tooManyAttempts",
			"Too many failed attempts. Wait a minute and try again.",
			"For mange mislykkede forsøk. Vent ett minutt og prøv igjen."))
		return
	}

	var curHash string
	if err := p.db.QueryRow(`SELECT password_hash FROM platform_users WHERE id=?`, user.ID).Scan(&curHash); err != nil {
		writeProblem(w, r, err)
		return
	}
	if !klar.CheckPassword(in.CurrentPassword, curHash) {
		p.userThrottle.record(pwThrottleKey, nowTime)
		writeProblem(w, r, newProblem(r, http.StatusUnauthorized, "badCredentials",
			"Current password is incorrect.", "Nåværende passord er feil."))
		return
	}

	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()
	if _, err := tx.Exec(`UPDATE platform_users SET password_hash=?, updated_at=? WHERE id=?`,
		klar.HashPassword(in.NewPassword), stamp(p.now()), user.ID); err != nil {
		writeProblem(w, r, err)
		return
	}
	// Security rule: changing password immediately ends all OTHER sessions of this user.
	res, err := tx.Exec(`DELETE FROM platform_user_sessions WHERE user_id=? AND token_hash <> ?`, user.ID, sess.TokenHash)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	ended, _ := res.RowsAffected()
	var auditTID *int64
	if tenantID > 0 {
		auditTID = ptrInt64(tenantID)
	}
	if err := p.WriteAudit(tx, "user", user.ID, user.Name, auditTID, "account", "me.password_change", "user", fmt.Sprintf("%d", user.ID), "", map[string]any{"otherSessionsEnded": ended}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"changed": true, "otherSessionsEnded": ended})
}

func (p *Platform) handleMeTOTPSetup(w http.ResponseWriter, r *http.Request, user PlatformUser, sess UserSessionInfo, tenantID int64) {
	if user.TOTPEnabled {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "totpAlreadyEnabled",
			"Two-factor authentication is already enabled.", "Tofaktorautentisering er allerede aktivert."))
		return
	}
	secret, err := GenerateTOTPSecret()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if _, err := p.db.Exec(`UPDATE platform_users SET totp_secret=?, totp_last_step=-1, updated_at=? WHERE id=?`,
		secret, stamp(p.now()), user.ID); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"secret": secret,
		"uri":    TOTPProvisioningURI(p.cfg.Issuer, user.Email, secret),
	})
}

func (p *Platform) handleMeTOTPConfirm(w http.ResponseWriter, r *http.Request, user PlatformUser, sess UserSessionInfo, tenantID int64) {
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
	var lastStep int64
	if err := tx.QueryRow(`SELECT totp_secret, totp_last_step FROM platform_users WHERE id=?`, user.ID).Scan(&secret, &lastStep); err != nil {
		writeProblem(w, r, err)
		return
	}
	if secret == "" {
		writeProblem(w, r, newProblem(r, http.StatusBadRequest, "totpNotSetup",
			"Set up two-factor authentication first.", "Sett opp tofaktorautentisering først."))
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
		_ = p.WriteAudit(p.db, "user", user.ID, user.Name, auditTID, "account", "auth.totp_failed", "user", fmt.Sprintf("%d", user.ID), "", nil)
		writeProblem(w, r, newProblem(r, http.StatusUnauthorized, "invalidCode",
			"The verification code is invalid or already used.", "Bekreftelseskoden er ugyldig eller allerede brukt."))
		return
	}
	now := stamp(nowTime)
	if _, err := tx.Exec(`UPDATE platform_users SET totp_enabled=1, totp_last_step=?, updated_at=? WHERE id=?`, step, now, user.ID); err != nil {
		writeProblem(w, r, err)
		return
	}
	if _, err := tx.Exec(`UPDATE platform_user_sessions SET second_factor_at=? WHERE token_hash=?`, now, sess.TokenHash); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := p.WriteAudit(tx, "user", user.ID, user.Name, auditTID, "account", "me.totp_enable", "user", fmt.Sprintf("%d", user.ID), "", nil); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"totpEnabled": true, "secondFactorVerified": true})
}

func (p *Platform) handleMeListSessions(w http.ResponseWriter, r *http.Request, user PlatformUser, sess UserSessionInfo, tenantID int64) {
	limit := parseListLimit(r, 200, 1000)
	rows, err := p.db.Query(
		`SELECT token_hash, created_at, expires_at, last_seen_at, address, second_factor_at
		 FROM platform_user_sessions WHERE user_id=? AND expires_at > ? ORDER BY created_at DESC LIMIT ?`,
		user.ID, stamp(p.now()), limit,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var th, created, expires, lastSeen, addr string
		var sf sql.NullString
		if err := rows.Scan(&th, &created, &expires, &lastSeen, &addr, &sf); err != nil {
			writeProblem(w, r, err)
			return
		}
		shortID := th
		if len(shortID) > 16 {
			shortID = shortID[:16]
		}
		items = append(items, map[string]any{
			"id":                   shortID,
			"createdAt":            created,
			"expiresAt":            expires,
			"lastSeenAt":           lastSeen,
			"address":              addr,
			"secondFactorVerified": sf.String != "",
			"current":              th == sess.TokenHash,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleMeRevokeSession(w http.ResponseWriter, r *http.Request, user PlatformUser, sess UserSessionInfo, tenantID int64) {
	id := strings.TrimSpace(r.PathValue("id"))
	if len(id) != 16 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	res, err := p.db.Exec(`DELETE FROM platform_user_sessions WHERE user_id=? AND substr(token_hash, 1, 16)=?`, user.ID, id)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (p *Platform) handleMeListAPIKeys(w http.ResponseWriter, r *http.Request, user PlatformUser, sess UserSessionInfo, tenantID int64) {
	if _, err := p.requireOperationalTenant(r, tenantID); err != nil {
		writeProblem(w, r, err)
		return
	}
	limit := parseListLimit(r, 200, 1000)
	rows, err := p.db.Query(
		`SELECT id, name, prefix, scopes_json, expires_at, revoked_at, last_used_at, created_at
		 FROM platform_api_keys WHERE tenant_id=? AND user_id=? ORDER BY id DESC LIMIT ?`,
		tenantID, user.ID, limit,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := scanAPIKeys(rows)
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleMeCreateAPIKey(w http.ResponseWriter, r *http.Request, user PlatformUser, sess UserSessionInfo, tenantID int64) {
	if _, err := p.requireOperationalTenant(r, tenantID); err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		Name          string   `json:"name"`
		Scopes        []string `json:"scopes"`
		ExpiresInDays int      `json:"expiresInDays"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Name = strings.TrimSpace(in.Name)
	fields := map[string]string{}
	if in.Name == "" {
		fields["name"] = say(r, "Name is required.", "Navn er påkrevd.")
	}
	cleanedScopes := make([]string, 0, len(in.Scopes))
	for _, sc := range in.Scopes {
		sc = strings.TrimSpace(sc)
		if sc == "" {
			fields["scopes"] = say(r, "Scopes must not contain empty values.", "Omfang kan ikke inneholde tomme verdier.")
			break
		}
		cleanedScopes = append(cleanedScopes, sc)
	}
	if len(cleanedScopes) == 0 && fields["scopes"] == "" {
		fields["scopes"] = say(r, "At least one scope is required.", "Minst ett omfang er påkrevd.")
	}
	if in.ExpiresInDays < 0 || in.ExpiresInDays > 3650 {
		fields["expiresInDays"] = say(r, "Expiration must be between 0 and 3650 days.", "Utløpstid må være mellom 0 og 3650 dager.")
	}
	if len(fields) > 0 {
		writeProblem(w, r, validationProblem(r, fields))
		return
	}
	in.Scopes = cleanedScopes
	scopesJSON, _ := json.Marshal(in.Scopes)
	plain, prefix, keyHash := newAPIKey()
	now := p.now()
	var expVal any
	var expStr string
	if in.ExpiresInDays > 0 {
		expStr = stamp(now.Add(time.Duration(in.ExpiresInDays) * 24 * time.Hour))
		expVal = expStr
	}
	res, err := p.db.Exec(
		`INSERT INTO platform_api_keys(tenant_id, user_id, name, prefix, key_hash, scopes_json, expires_at, created_at)
		 VALUES(?, ?, ?, ?, ?, ?, ?, ?)`,
		tenantID, user.ID, in.Name, prefix, keyHash, string(scopesJSON), expVal, stamp(now),
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	kid, _ := res.LastInsertId()
	_ = p.WriteAudit(p.db, "user", user.ID, user.Name, ptrInt64(tenantID), "account", "me.api_key_create", "api_key", fmt.Sprintf("%d", kid), "", map[string]any{"prefix": prefix})
	writeJSON(w, http.StatusCreated, map[string]any{
		"id":        kid,
		"name":      in.Name,
		"prefix":    prefix,
		"key":       plain, // Returned ONCE only!
		"scopes":    in.Scopes,
		"expiresAt": expStr,
		"createdAt": stamp(now),
	})
}

func (p *Platform) handleMeRevokeAPIKey(w http.ResponseWriter, r *http.Request, user PlatformUser, sess UserSessionInfo, tenantID int64) {
	if _, err := p.requireOperationalTenant(r, tenantID); err != nil {
		writeProblem(w, r, err)
		return
	}
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	res, err := p.db.Exec(
		`UPDATE platform_api_keys SET revoked_at=? WHERE id=? AND tenant_id=? AND user_id=? AND revoked_at IS NULL`,
		stamp(p.now()), id, tenantID, user.ID,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	_ = p.WriteAudit(p.db, "user", user.ID, user.Name, ptrInt64(tenantID), "account", "me.api_key_revoke", "api_key", fmt.Sprintf("%d", id), "", nil)
	w.WriteHeader(http.StatusNoContent)
}

func (p *Platform) handleMeApps(w http.ResponseWriter, r *http.Request, user PlatformUser, sess UserSessionInfo, tenantID int64) {
	items := []*Access{}
	if tenantID > 0 {
		for _, app := range p.MountedApps() {
			if acc, err := p.ResolveAccess(tenantID, user.ID, app.Name); err == nil && acc.HasAppAccess {
				items = append(items, acc)
			}
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleMeCreateAccessRequest(w http.ResponseWriter, r *http.Request, user PlatformUser, sess UserSessionInfo, tenantID int64) {
	if _, err := p.requireOperationalTenant(r, tenantID); err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		AppName string `json:"appName"`
		RoleID  *int64 `json:"roleId"`
		Reason  string `json:"reason"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := ValidateAppName(in.AppName); err != nil {
		writeProblem(w, r, validationProblem(r, map[string]string{"appName": err.Error()}))
		return
	}
	now := stamp(p.now())
	var ridVal any
	if in.RoleID != nil && *in.RoleID > 0 {
		// Verify role belongs to the same tenant!
		var cnt int
		_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_roles WHERE id=? AND tenant_id=?`, *in.RoleID, tenantID).Scan(&cnt)
		if cnt == 0 {
			writeProblem(w, r, notFoundProblem(r))
			return
		}
		ridVal = *in.RoleID
	}
	res, err := p.db.Exec(
		`INSERT INTO platform_access_requests(tenant_id, user_id, app_name, role_id, reason, status, created_at)
		 VALUES(?, ?, ?, ?, ?, 'pending', ?)`,
		tenantID, user.ID, in.AppName, ridVal, strings.TrimSpace(in.Reason), now,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	reqID, _ := res.LastInsertId()
	_ = p.WriteAudit(p.db, "user", user.ID, user.Name, ptrInt64(tenantID), in.AppName, "access.request", "access_request", fmt.Sprintf("%d", reqID), strings.TrimSpace(in.Reason), nil)
	writeJSON(w, http.StatusCreated, map[string]any{
		"id":        reqID,
		"tenantId":  tenantID,
		"userId":    user.ID,
		"appName":   in.AppName,
		"roleId":    in.RoleID,
		"reason":    strings.TrimSpace(in.Reason),
		"status":    "pending",
		"createdAt": now,
	})
}

// =========================================================================
// Tenant Admin — Users & Invitations
// =========================================================================

func (p *Platform) handleTenantListUsers(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	limit := parseListLimit(r, 200, 1000)
	rows, err := p.db.Query(`
		SELECT u.id, u.email, u.name, u.totp_enabled, m.status, m.department, m.team, m.created_at
		FROM platform_memberships m
		JOIN platform_users u ON u.id = m.user_id
		WHERE m.tenant_id = ?
		ORDER BY u.id LIMIT ?`, tenant.ID, limit)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var uid int64
		var email, name, status, dept, team, createdAt string
		var totp int
		if err := rows.Scan(&uid, &email, &name, &totp, &status, &dept, &team, &createdAt); err != nil {
			writeProblem(w, r, err)
			return
		}
		items = append(items, map[string]any{
			"id":          uid,
			"email":       email,
			"name":        name,
			"totpEnabled": totp != 0,
			"status":      status,
			"department":  dept,
			"team":        team,
			"createdAt":   createdAt,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleTenantCreateInvitation(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	var in struct {
		Email      string  `json:"email"`
		RoleIDs    []int64 `json:"roleIds"`
		Department string  `json:"department"`
		Team       string  `json:"team"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Email = normalizeEmail(in.Email)
	in.Department = strings.TrimSpace(in.Department)
	in.Team = strings.TrimSpace(in.Team)
	if in.Email == "" {
		writeProblem(w, r, validationProblem(r, map[string]string{"email": say(r, "Email is required.", "E-post er påkrevd.")}))
		return
	}

	// Enforce plan maxUsers entitlement.
	var curUsers int64
	_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_memberships WHERE tenant_id=? AND status='active'`, tenant.ID).Scan(&curUsers)
	if err := p.CheckEntitlement(tenant.ID, "maxUsers", curUsers); err != nil {
		writeProblem(w, r, err)
		return
	}

	// Verify all requested roleIds belong to this tenant AND do not exceed caller's privileges.
	for _, rid := range in.RoleIDs {
		if _, err := p.validateRoleAssignment(r, p.db, admin, tenant, rid); err != nil {
			writeProblem(w, r, err)
			return
		}
	}
	if in.RoleIDs == nil {
		in.RoleIDs = []int64{}
	}
	rolesJSON, _ := json.Marshal(in.RoleIDs)
	token := newToken()
	now := p.now()
	expiresAt := now.Add(7 * 24 * time.Hour)

	res, err := p.db.Exec(
		`INSERT INTO platform_invitations(tenant_id, email, role_ids_json, department, team, token_hash, expires_at, created_by, created_at)
		 VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		tenant.ID, in.Email, string(rolesJSON), in.Department, in.Team, hashToken(token), stamp(expiresAt), admin.ID, stamp(now),
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	invID, _ := res.LastInsertId()
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "tenant.invite", "invitation", fmt.Sprintf("%d", invID), "", map[string]any{
		"email": in.Email, "roleIds": in.RoleIDs, "department": in.Department, "team": in.Team,
	})
	writeJSON(w, http.StatusCreated, map[string]any{
		"id":         invID,
		"tenantId":   tenant.ID,
		"email":      in.Email,
		"roleIds":    in.RoleIDs,
		"department": in.Department,
		"team":       in.Team,
		"token":      token, // Plaintext invite token returned once
		"expiresAt":  stamp(expiresAt),
		"createdAt":  stamp(now),
	})
}

func (p *Platform) handleAcceptInvitation(w http.ResponseWriter, r *http.Request) {
	if err := p.checkOrigin(r); err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		Token      string `json:"token"`
		Name       string `json:"name"`
		Password   string `json:"password"`
		Department string `json:"department"` // ignored: taken strictly from invitation record
		Team       string `json:"team"`       // ignored: taken strictly from invitation record
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	if strings.TrimSpace(in.Token) == "" {
		writeProblem(w, r, validationProblem(r, map[string]string{"token": say(r, "Invitation token is required.", "Invitasjonskode er påkrevd.")}))
		return
	}

	// Check optional authenticated session cookie BEFORE opening a write transaction.
	cookieUser, cookieSess, _, cookieErr := p.authenticateUserCookie(r)

	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()

	nowTime := p.now()
	now := stamp(nowTime)

	var invID, tenantID int64
	var email, roleIDsRaw, invDept, invTeam, expiresAt string
	var acceptedAt sql.NullString
	err = tx.QueryRow(
		`SELECT id, tenant_id, email, role_ids_json, COALESCE(department, ''), COALESCE(team, ''), expires_at, accepted_at
		 FROM platform_invitations WHERE token_hash=?`,
		hashToken(in.Token),
	).Scan(&invID, &tenantID, &email, &roleIDsRaw, &invDept, &invTeam, &expiresAt, &acceptedAt)
	if errors.Is(err, sql.ErrNoRows) || acceptedAt.String != "" || expiresAt <= now {
		writeProblem(w, r, newProblem(r, http.StatusBadRequest, "invalidInvitation",
			"The invitation is invalid or has expired.", "Invitasjonen er ugyldig eller utløpt."))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}

	// Verify tenant is in trial or active state (reject suspended/closed/deleted with 409).
	tenant, err := p.getTenantDB(tx, tenantID)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if tenant.State != TenantTrial && tenant.State != TenantActive {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "tenantUnavailable",
			"This tenant is not accepting invitations.", "Denne leietakeren godtar ikke invitasjoner."))
		return
	}

	var userID int64
	var existingPwHash string
	var existingTOTPEnabled int
	var lockedAt, disabledAt sql.NullString
	err = tx.QueryRow(
		`SELECT id, password_hash, totp_enabled, locked_at, disabled_at FROM platform_users WHERE email=?`,
		email,
	).Scan(&userID, &existingPwHash, &existingTOTPEnabled, &lockedAt, &disabledAt)
	if errors.Is(err, sql.ErrNoRows) {
		// Enforce tenant minimum password length (at least 8).
		minLen := 8
		if tenant.SecurityPolicy.MinPasswordLength > minLen {
			minLen = tenant.SecurityPolicy.MinPasswordLength
		}
		if len(in.Password) < minLen {
			writeProblem(w, r, validationProblem(r, map[string]string{
				"password": say(r,
					fmt.Sprintf("Password must be at least %d characters.", minLen),
					fmt.Sprintf("Passordet må være minst %d tegn.", minLen)),
			}))
			return
		}
		// Enforce maxUsers entitlement before creating membership.
		var curUsers int64
		_ = tx.QueryRow(`SELECT COUNT(*) FROM platform_memberships WHERE tenant_id=? AND status='active'`, tenantID).Scan(&curUsers)
		if err := p.checkEntitlementDB(tx, tenantID, "maxUsers", curUsers); err != nil {
			writeProblem(w, r, err)
			return
		}

		name := strings.TrimSpace(in.Name)
		if name == "" {
			name = email
		}
		res, err := tx.Exec(
			`INSERT INTO platform_users(email, name, password_hash, created_at, updated_at) VALUES(?, ?, ?, ?, ?)`,
			email, name, klar.HashPassword(in.Password), now, now,
		)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		userID, _ = res.LastInsertId()
	} else if err != nil {
		writeProblem(w, r, err)
		return
	} else {
		// Existing user: NEVER allow unauthenticated enrollment!
		// Require EITHER an authenticated session cookie belonging to this exact user (with 2FA if enabled)
		// OR a valid password matching user.password_hash (with sign-in throttle checked).
		if cookieErr == nil && cookieUser.ID == userID {
			if lockedAt.String != "" || disabledAt.String != "" {
				writeProblem(w, r, newProblem(r, http.StatusForbidden, "accountUnavailable",
					"This account is locked or disabled.", "Denne kontoen er låst eller deaktivert."))
				return
			}
			if existingTOTPEnabled != 0 && cookieSess.SecondFactor.IsZero() {
				writeProblem(w, r, newProblem(r, http.StatusForbidden, "secondFactorRequired",
					"Two-factor verification is required.", "Tofaktorbekreftelse er påkrevd."))
				return
			}
		} else if in.Password != "" {
			if p.userThrottle.tooMany(email, nowTime) {
				writeProblem(w, r, newProblem(r, http.StatusTooManyRequests, "tooManyAttempts",
					"Too many attempts. Wait a minute and try again.",
					"For mange forsøk. Vent ett minutt og prøv igjen."))
				return
			}
			if !klar.CheckPassword(in.Password, existingPwHash) {
				_ = tx.Rollback()
				p.userThrottle.record(email, nowTime)
				_ = p.WriteAudit(p.db, "user", userID, email, ptrInt64(tenantID), "account", "auth.invite_accept_failed", "invitation", fmt.Sprintf("%d", invID), "", nil)
				writeProblem(w, r, newProblem(r, http.StatusUnauthorized, "badCredentials",
					"The password is wrong.", "Passordet er feil."))
				return
			}
			if lockedAt.String != "" || disabledAt.String != "" {
				writeProblem(w, r, newProblem(r, http.StatusForbidden, "accountUnavailable",
					"This account is locked or disabled.", "Denne kontoen er låst eller deaktivert."))
				return
			}
			if existingTOTPEnabled != 0 {
				writeProblem(w, r, newProblem(r, http.StatusForbidden, "secondFactorRequired",
					"Two-factor verification is required. Sign in first to accept this invitation.",
					"Tofaktorbekreftelse er påkrevd. Logg inn først for å godta invitasjonen."))
				return
			}
		} else {
			writeProblem(w, r, newProblem(r, http.StatusUnauthorized, "authenticationRequired",
				"Sign in as this user or supply your account password to accept the invitation.",
				"Logg inn som denne brukeren eller oppgi passordet ditt for å godta invitasjonen."))
			return
		}

		// Enforce maxUsers entitlement if the user is not already an active member of this tenant.
		var existingStatus string
		memErr := tx.QueryRow(`SELECT status FROM platform_memberships WHERE tenant_id=? AND user_id=?`, tenantID, userID).Scan(&existingStatus)
		if errors.Is(memErr, sql.ErrNoRows) || existingStatus != "active" {
			var curUsers int64
			_ = tx.QueryRow(`SELECT COUNT(*) FROM platform_memberships WHERE tenant_id=? AND status='active'`, tenantID).Scan(&curUsers)
			if err := p.checkEntitlementDB(tx, tenantID, "maxUsers", curUsers); err != nil {
				writeProblem(w, r, err)
				return
			}
		}
	}

	if _, err := tx.Exec(
		`INSERT INTO platform_memberships(tenant_id, user_id, status, department, team, created_at)
		 VALUES(?, ?, 'active', ?, ?, ?)
		 ON CONFLICT(tenant_id, user_id) DO UPDATE SET status='active', department=excluded.department, team=excluded.team`,
		tenantID, userID, invDept, invTeam, now,
	); err != nil {
		writeProblem(w, r, err)
		return
	}

	var roleIDs []int64
	_ = json.Unmarshal([]byte(roleIDsRaw), &roleIDs)
	for _, rid := range roleIDs {
		_, _ = tx.Exec(`INSERT OR IGNORE INTO platform_member_roles(tenant_id, user_id, role_id) VALUES(?, ?, ?)`, tenantID, userID, rid)
	}
	if _, err := tx.Exec(`UPDATE platform_invitations SET accepted_at=? WHERE id=?`, now, invID); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := p.WriteAudit(tx, "user", userID, email, ptrInt64(tenantID), "account", "tenant.invite_accept", "invitation", fmt.Sprintf("%d", invID), "", nil); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"userId": userID, "tenantId": tenantID, "email": email, "accepted": true})
}

func (p *Platform) verifyUserInTenant(db klar.DB, tenantID, userID int64) (bool, error) {
	var cnt int
	err := db.QueryRow(`SELECT COUNT(*) FROM platform_memberships WHERE tenant_id=? AND user_id=?`, tenantID, userID).Scan(&cnt)
	return cnt > 0, err
}

func (p *Platform) verifyActiveUserInTenant(db klar.DB, tenantID, userID int64) (bool, error) {
	var cnt int
	err := db.QueryRow(`SELECT COUNT(*) FROM platform_memberships WHERE tenant_id=? AND user_id=? AND status='active'`, tenantID, userID).Scan(&cnt)
	return cnt > 0, err
}

func (p *Platform) handleTenantDeactivateUser(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	targetID, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()

	inTenant, err := p.verifyUserInTenant(tx, tenant.ID, targetID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if !inTenant {
		writeProblem(w, r, notFoundProblem(r))
		return
	}

	// Enforce last active admin and wildcard owner protection!
	wildAdmins, err := p.activeWildcardAdminIDs(tx, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if containsInt64(wildAdmins, targetID) {
		wildCaller, err := p.callerHasWildcardAdminDB(tx, tenant.ID, admin.ID)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		if !wildCaller {
			writeProblem(w, r, newProblem(r, http.StatusForbidden, "privilegeEscalation",
				"Only a wildcard administrator can deactivate a wildcard administrator.",
				"Bare en global administrator kan deaktivere en global administrator."))
			return
		}
		if len(wildAdmins) == 1 {
			writeProblem(w, r, newProblem(r, http.StatusConflict, "lastAdmin",
				"At least one active wildcard administrator is required per tenant.",
				"Minst én aktiv global administrator er påkrevd per leietaker."))
			return
		}
	}
	adminIDs, err := p.activeTenantAdminIDs(tx, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if len(adminIDs) == 1 && adminIDs[0] == targetID {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "lastAdmin",
			"At least one active administrator is required per tenant.",
			"Minst én aktiv administrator er påkrevd per leietaker."))
		return
	}

	if _, err := tx.Exec(`UPDATE platform_memberships SET status='inactive' WHERE tenant_id=? AND user_id=?`, tenant.ID, targetID); err != nil {
		writeProblem(w, r, err)
		return
	}
	_, _ = tx.Exec(`DELETE FROM platform_user_sessions WHERE user_id=? AND tenant_id=?`, targetID, tenant.ID)
	if err := p.WriteAudit(tx, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "tenant.user_deactivate", "user", fmt.Sprintf("%d", targetID), "", nil); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"userId": targetID, "status": "inactive"})
}

func (p *Platform) handleTenantEndUserSessions(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	targetID, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if ok, err := p.verifyUserInTenant(p.db, tenant.ID, targetID); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	res, err := p.db.Exec(`DELETE FROM platform_user_sessions WHERE user_id=? AND tenant_id=?`, targetID, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	ended, _ := res.RowsAffected()
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "tenant.user_end_sessions", "user", fmt.Sprintf("%d", targetID), "", map[string]any{"ended": ended})
	writeJSON(w, http.StatusOK, map[string]any{"userId": targetID, "ended": ended})
}

func (p *Platform) handleTenantResetUser2FA(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	targetID, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()

	if ok, err := p.verifyActiveUserInTenant(tx, tenant.ID, targetID); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, notFoundProblem(r))
		return
	}

	// Never let one tenant admin wipe 2FA for a user belonging to multiple tenants!
	var membershipCount int
	if err := tx.QueryRow(`SELECT COUNT(*) FROM platform_memberships WHERE user_id=?`, targetID).Scan(&membershipCount); err != nil {
		writeProblem(w, r, err)
		return
	}
	if membershipCount > 1 {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "multiTenantUser",
			"Cannot reset 2FA for a user belonging to multiple tenants; contact platform support.",
			"Kan ikke tilbakestille tofaktorautentisering for en bruker som tilhører flere leietakere; kontakt plattformstøtte."))
		return
	}

	if _, err := tx.Exec(`UPDATE platform_users SET totp_secret='', totp_enabled=0, totp_last_step=-1, updated_at=? WHERE id=?`,
		stamp(p.now()), targetID); err != nil {
		writeProblem(w, r, err)
		return
	}
	if _, err := tx.Exec(`DELETE FROM platform_user_sessions WHERE user_id=?`, targetID); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := p.WriteAudit(tx, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "tenant.user_reset_2fa", "user", fmt.Sprintf("%d", targetID), "", nil); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"userId": targetID, "totpEnabled": false})
}

func (p *Platform) handleTenantSetUserRoles(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	targetID, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		RoleIDs []int64 `json:"roleIds"`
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

	if ok, err := p.verifyActiveUserInTenant(tx, tenant.ID, targetID); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, notFoundProblem(r))
		return
	}

	// Prevent non-wildcard admins from stripping wildcard owner roles and preserve last wildcard admin.
	wildBefore, err := p.activeWildcardAdminIDs(tx, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if containsInt64(wildBefore, targetID) {
		wildCaller, err := p.callerHasWildcardAdminDB(tx, tenant.ID, admin.ID)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		if !wildCaller {
			writeProblem(w, r, newProblem(r, http.StatusForbidden, "privilegeEscalation",
				"Only a wildcard administrator can modify roles of a wildcard administrator.",
				"Bare en global administrator kan endre roller for en global administrator."))
			return
		}
	}

	// Verify every role belongs to caller's tenant and does not exceed caller's own permissions.
	for _, rid := range in.RoleIDs {
		if _, err := p.validateRoleAssignment(r, tx, admin, tenant, rid); err != nil {
			writeProblem(w, r, err)
			return
		}
	}

	if _, err := tx.Exec(`DELETE FROM platform_member_roles WHERE tenant_id=? AND user_id=?`, tenant.ID, targetID); err != nil {
		writeProblem(w, r, err)
		return
	}
	for _, rid := range in.RoleIDs {
		if _, err := tx.Exec(`INSERT OR IGNORE INTO platform_member_roles(tenant_id, user_id, role_id) VALUES(?, ?, ?)`, tenant.ID, targetID, rid); err != nil {
			writeProblem(w, r, err)
			return
		}
	}

	// Verify tenant still has at least 1 active admin (and wildcard admin if one existed) after the change!
	adminsAfter, err := p.activeTenantAdminIDs(tx, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if len(adminsAfter) == 0 {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "lastAdmin",
			"At least one active administrator is required per tenant.",
			"Minst én aktiv administrator er påkrevd per leietaker."))
		return
	}
	if len(wildBefore) > 0 {
		wildAfter, err := p.activeWildcardAdminIDs(tx, tenant.ID)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		if len(wildAfter) == 0 {
			writeProblem(w, r, newProblem(r, http.StatusConflict, "lastAdmin",
				"At least one active wildcard administrator is required per tenant.",
				"Minst én aktiv global administrator er påkrevd per leietaker."))
			return
		}
	}

	if err := p.WriteAudit(tx, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "tenant.user_roles_set", "user", fmt.Sprintf("%d", targetID), "", map[string]any{"roleIds": in.RoleIDs}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"userId": targetID, "roleIds": in.RoleIDs})
}

// =========================================================================
// Tenant Admin — Roles (with privilege escalation prevention!)
// =========================================================================

func containsInt64(ids []int64, target int64) bool {
	for _, id := range ids {
		if id == target {
			return true
		}
	}
	return false
}

// callerHasWildcardAdminDB reports whether user holds a tenant-wide '*' admin role using db.
func (p *Platform) callerHasWildcardAdminDB(db klar.DB, tenantID, userID int64) (bool, error) {
	if db == nil {
		db = p.db
	}
	var cnt int
	err := db.QueryRow(`
		SELECT COUNT(*) FROM platform_roles r
		WHERE r.tenant_id=? AND r.app_name='*' AND r.is_admin=1
		  AND (
		    r.id IN (SELECT role_id FROM platform_member_roles WHERE tenant_id=? AND user_id=?)
		    OR r.id IN (
		      SELECT gr.role_id FROM platform_group_roles gr
		      JOIN platform_group_members gm ON gm.group_id = gr.group_id
		      JOIN platform_groups g ON g.id = gm.group_id
		      WHERE g.tenant_id=? AND gm.user_id=?
		    )
		  )`, tenantID, tenantID, userID, tenantID, userID).Scan(&cnt)
	return cnt > 0, err
}

// callerHasWildcardAdmin reports whether user holds a tenant-wide '*' admin role.
func (p *Platform) callerHasWildcardAdmin(tenantID, userID int64) (bool, error) {
	return p.callerHasWildcardAdminDB(p.db, tenantID, userID)
}

func (p *Platform) validateCustomRole(r *http.Request, db klar.DB, admin PlatformUser, tenant TenantInfo, appName string, permissions []string, scopes map[string]AccessScope, isAdmin bool) error {
	if db == nil {
		db = p.db
	}
	if appName == "*" || appName == "account" {
		wild, err := p.callerHasWildcardAdminDB(db, tenant.ID, admin.ID)
		if err != nil {
			return err
		}
		if appName == "*" && !wild {
			return newProblem(r, http.StatusForbidden, "privilegeEscalation",
				"You cannot create a wildcard admin role without holding one.",
				"Du kan ikke opprette en global administratorrolle uten å ha den selv.")
		}
		return nil
	}

	spec, mounted := p.getMountedApp(appName)
	if !mounted {
		return validationProblem(r, map[string]string{
			"appName": say(r, "Unknown application.", "Ukjent applikasjon."),
		})
	}
	// Verify tenant has app enabled and plan allows it.
	var enabled int
	if err := db.QueryRow(`SELECT enabled FROM platform_tenant_apps WHERE tenant_id=? AND app_name=?`, tenant.ID, appName).Scan(&enabled); err != nil || enabled == 0 {
		return newProblem(r, http.StatusForbidden, "appNotEnabled",
			"This application is not enabled for your tenant.", "Denne applikasjonen er ikke aktivert for leietakeren.")
	}
	allowedByPlan, err := p.planAllowsAppDB(db, tenant.ID, appName)
	if err != nil {
		return err
	}
	if !allowedByPlan {
		return newProblem(r, http.StatusForbidden, "planLimitExceeded",
			"Your plan does not include this application.", "Planen din inkluderer ikke denne applikasjonen.")
	}

	// Validate every permission is declared by the mounted app.
	declaredSet := map[string]bool{}
	for _, dp := range spec.Permissions {
		declaredSet[dp] = true
	}
	for _, perm := range permissions {
		if len(declaredSet) > 0 && !declaredSet[perm] {
			return validationProblem(r, map[string]string{
				"permissions": say(r, "Undeclared permission for app "+appName+": "+perm, "Ukjent rettighet for app "+appName+": "+perm),
			})
		}
	}
	for perm, sc := range scopes {
		if perm != "*" && len(declaredSet) > 0 && !declaredSet[perm] {
			return validationProblem(r, map[string]string{
				"scopes": say(r, "Undeclared permission in scopes: "+perm, "Ukjent rettighet i omfang: "+perm),
			})
		}
		if !ValidScope(sc) {
			return validationProblem(r, map[string]string{
				"scopes": say(r, "Invalid scope: "+string(sc), "Ugyldig omfang: "+string(sc)),
			})
		}
	}

	// Privilege escalation check: caller CANNOT grant permissions or wider scopes than caller holds!
	callerAccess, err := p.resolveAccessDB(db, tenant.ID, admin.ID, appName, false, nil)
	if err != nil {
		return err
	}
	if isAdmin && !callerAccess.IsAdmin {
		return newProblem(r, http.StatusForbidden, "privilegeEscalation",
			"You cannot grant admin rights for "+appName+" that you do not hold.",
			"Du kan ikke gi administratorrettigheter for "+appName+" som du ikke selv har.")
	}
	for _, perm := range permissions {
		if !callerAccess.Can(perm) {
			return newProblem(r, http.StatusForbidden, "privilegeEscalation",
				"You cannot grant permission "+perm+" that you do not hold.",
				"Du kan ikke gi rettigheten "+perm+" som du ikke selv har.")
		}
		wantedScope := scopes[perm]
		if !ValidScope(wantedScope) {
			if wild, ok := scopes["*"]; ok && ValidScope(wild) {
				wantedScope = wild
			} else if isAdmin {
				wantedScope = ScopeAll
			} else {
				wantedScope = ScopeOwn
			}
		}
		if scopeRank(wantedScope) > scopeRank(callerAccess.ScopeOf(perm)) {
			return newProblem(r, http.StatusForbidden, "privilegeEscalation",
				"You cannot grant wider scope ("+string(wantedScope)+") for "+perm+" than you hold.",
				"Du kan ikke gi videre omfang ("+string(wantedScope)+") for "+perm+" enn du selv har.")
		}
	}
	return nil
}

// validateRoleAssignment loads roleID in tenant and verifies that admin holds sufficient
// permissions and plan/app entitlements to assign or manage that role.
func (p *Platform) validateRoleAssignment(r *http.Request, db klar.DB, admin PlatformUser, tenant TenantInfo, roleID int64) (string, error) {
	if db == nil {
		db = p.db
	}
	var rApp, rPermsRaw, rScopesRaw string
	var rAdmin int
	err := db.QueryRow(`SELECT app_name, permissions_json, scopes_json, is_admin FROM platform_roles WHERE id=? AND tenant_id=?`, roleID, tenant.ID).
		Scan(&rApp, &rPermsRaw, &rScopesRaw, &rAdmin)
	if errors.Is(err, sql.ErrNoRows) {
		return "", notFoundProblem(r)
	}
	if err != nil {
		return "", err
	}
	var rPerms []string
	_ = json.Unmarshal([]byte(rPermsRaw), &rPerms)
	var rScopes map[string]AccessScope
	_ = json.Unmarshal([]byte(rScopesRaw), &rScopes)
	if err := p.validateCustomRole(r, db, admin, tenant, rApp, rPerms, rScopes, rAdmin != 0); err != nil {
		return "", err
	}
	return rApp, nil
}

func (p *Platform) handleTenantListRoles(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	limit := parseListLimit(r, 200, 1000)
	rows, err := p.db.Query(
		`SELECT id, app_name, name, permissions_json, scopes_json, is_admin, created_at
		 FROM platform_roles WHERE tenant_id=? ORDER BY app_name, name LIMIT ?`, tenant.ID, limit)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var id int64
		var appName, name, permsRaw, scopesRaw, createdAt string
		var isAdmin int
		if err := rows.Scan(&id, &appName, &name, &permsRaw, &scopesRaw, &isAdmin, &createdAt); err != nil {
			writeProblem(w, r, err)
			return
		}
		var perms []string
		_ = json.Unmarshal([]byte(permsRaw), &perms)
		var scopes map[string]string
		_ = json.Unmarshal([]byte(scopesRaw), &scopes)
		items = append(items, map[string]any{
			"id":          id,
			"appName":     appName,
			"name":        name,
			"permissions": perms,
			"scopes":      scopes,
			"isAdmin":     isAdmin != 0,
			"createdAt":   createdAt,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleTenantCreateRole(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	var in struct {
		AppName     string                 `json:"appName"`
		Name        string                 `json:"name"`
		Permissions []string               `json:"permissions"`
		Scopes      map[string]AccessScope `json:"scopes"`
		IsAdmin     bool                   `json:"isAdmin"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Name = strings.TrimSpace(in.Name)
	if in.Name == "" || in.AppName == "" {
		writeProblem(w, r, validationProblem(r, map[string]string{"name": say(r, "App name and role name are required.", "Appnavn og rollenavn er påkrevd.")}))
		return
	}
	if in.Permissions == nil {
		in.Permissions = []string{}
	}
	if in.Scopes == nil {
		in.Scopes = map[string]AccessScope{}
	}
	if err := p.validateCustomRole(r, p.db, admin, tenant, in.AppName, in.Permissions, in.Scopes, in.IsAdmin); err != nil {
		writeProblem(w, r, err)
		return
	}
	rid, err := p.CreateRole(tenant.ID, in.AppName, in.Name, in.Permissions, in.Scopes, in.IsAdmin)
	if err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			writeProblem(w, r, newProblem(r, http.StatusConflict, "duplicateRole", "A role with that name already exists.", "En rolle med det navnet finnes allerede."))
			return
		}
		writeProblem(w, r, err)
		return
	}
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), in.AppName, "role.create", "role", fmt.Sprintf("%d", rid), "", in)
	writeJSON(w, http.StatusCreated, map[string]any{
		"id":          rid,
		"tenantId":    tenant.ID,
		"appName":     in.AppName,
		"name":        in.Name,
		"permissions": in.Permissions,
		"scopes":      in.Scopes,
		"isAdmin":     in.IsAdmin,
	})
}

func (p *Platform) handleTenantUpdateRole(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	roleID, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if _, err := p.validateRoleAssignment(r, p.db, admin, tenant, roleID); err != nil {
		writeProblem(w, r, err)
		return
	}
	var appName, curName string
	err = p.db.QueryRow(`SELECT app_name, name FROM platform_roles WHERE id=? AND tenant_id=?`, roleID, tenant.ID).Scan(&appName, &curName)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		Name        string                 `json:"name"`
		Permissions []string               `json:"permissions"`
		Scopes      map[string]AccessScope `json:"scopes"`
		IsAdmin     bool                   `json:"isAdmin"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	if strings.TrimSpace(in.Name) == "" {
		in.Name = curName
	}
	if in.Permissions == nil {
		in.Permissions = []string{}
	}
	if in.Scopes == nil {
		in.Scopes = map[string]AccessScope{}
	}
	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()
	if err := p.validateCustomRole(r, tx, admin, tenant, appName, in.Permissions, in.Scopes, in.IsAdmin); err != nil {
		writeProblem(w, r, err)
		return
	}
	wildBefore, err := p.activeWildcardAdminIDs(tx, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	permsJSON, _ := json.Marshal(in.Permissions)
	scopesJSON, _ := json.Marshal(in.Scopes)
	adm := 0
	if in.IsAdmin {
		adm = 1
	}

	if _, err := tx.Exec(
		`UPDATE platform_roles SET name=?, permissions_json=?, scopes_json=?, is_admin=? WHERE id=? AND tenant_id=?`,
		strings.TrimSpace(in.Name), string(permsJSON), string(scopesJSON), adm, roleID, tenant.ID,
	); err != nil {
		writeProblem(w, r, err)
		return
	}
	adminsAfter, err := p.activeTenantAdminIDs(tx, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if len(adminsAfter) == 0 {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "lastAdmin",
			"At least one active administrator is required per tenant.", "Minst én aktiv administrator er påkrevd per leietaker."))
		return
	}
	if len(wildBefore) > 0 {
		wildAfter, err := p.activeWildcardAdminIDs(tx, tenant.ID)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		if len(wildAfter) == 0 {
			writeProblem(w, r, newProblem(r, http.StatusConflict, "lastAdmin",
				"At least one active wildcard administrator is required per tenant.", "Minst én aktiv global administrator er påkrevd per leietaker."))
			return
		}
	}
	if err := p.WriteAudit(tx, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), appName, "role.update", "role", fmt.Sprintf("%d", roleID), "", in); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"id": roleID, "appName": appName, "name": strings.TrimSpace(in.Name),
		"permissions": in.Permissions, "scopes": in.Scopes, "isAdmin": in.IsAdmin,
	})
}

func (p *Platform) handleTenantDeleteRole(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	roleID, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()
	if _, err := p.validateRoleAssignment(r, tx, admin, tenant, roleID); err != nil {
		writeProblem(w, r, err)
		return
	}
	wildBefore, err := p.activeWildcardAdminIDs(tx, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	res, err := tx.Exec(`DELETE FROM platform_roles WHERE id=? AND tenant_id=?`, roleID, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	adminsAfter, err := p.activeTenantAdminIDs(tx, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if len(adminsAfter) == 0 {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "lastAdmin",
			"At least one active administrator is required per tenant.", "Minst én aktiv administrator er påkrevd per leietaker."))
		return
	}
	if len(wildBefore) > 0 {
		wildAfter, err := p.activeWildcardAdminIDs(tx, tenant.ID)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		if len(wildAfter) == 0 {
			writeProblem(w, r, newProblem(r, http.StatusConflict, "lastAdmin",
				"At least one active wildcard administrator is required per tenant.", "Minst én aktiv global administrator er påkrevd per leietaker."))
			return
		}
	}
	if err := p.WriteAudit(tx, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "role.delete", "role", fmt.Sprintf("%d", roleID), "", nil); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// =========================================================================
// Tenant Admin — Groups / Teams
// =========================================================================

func (p *Platform) handleTenantListGroups(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	limit := parseListLimit(r, 200, 1000)
	rows, err := p.db.Query(`SELECT id, name, description, created_at FROM platform_groups WHERE tenant_id=? ORDER BY name LIMIT ?`, tenant.ID, limit)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var id int64
		var name, desc, createdAt string
		if err := rows.Scan(&id, &name, &desc, &createdAt); err != nil {
			writeProblem(w, r, err)
			return
		}
		items = append(items, map[string]any{"id": id, "name": name, "description": desc, "createdAt": createdAt})
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleTenantCreateGroup(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	var in struct {
		Name        string `json:"name"`
		Description string `json:"description"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Name = strings.TrimSpace(in.Name)
	if in.Name == "" {
		writeProblem(w, r, validationProblem(r, map[string]string{"name": say(r, "Group name is required.", "Gruppenavn er påkrevd.")}))
		return
	}
	now := stamp(p.now())
	res, err := p.db.Exec(`INSERT INTO platform_groups(tenant_id, name, description, created_at) VALUES(?, ?, ?, ?)`,
		tenant.ID, in.Name, strings.TrimSpace(in.Description), now)
	if err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			writeProblem(w, r, newProblem(r, http.StatusConflict, "duplicateGroup", "Group already exists.", "Gruppen finnes allerede."))
			return
		}
		writeProblem(w, r, err)
		return
	}
	gid, _ := res.LastInsertId()
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "group.create", "group", fmt.Sprintf("%d", gid), "", in)
	writeJSON(w, http.StatusCreated, map[string]any{"id": gid, "name": in.Name, "description": strings.TrimSpace(in.Description), "createdAt": now})
}

func (p *Platform) handleTenantAddGroupMember(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	gid, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		UserID int64 `json:"userId"`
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

	var cnt int
	_ = tx.QueryRow(`SELECT COUNT(*) FROM platform_groups WHERE id=? AND tenant_id=?`, gid, tenant.ID).Scan(&cnt)
	if cnt == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if ok, err := p.verifyActiveUserInTenant(tx, tenant.ID, in.UserID); err != nil {
		writeProblem(w, r, err)
		return
	} else if !ok {
		writeProblem(w, r, notFoundProblem(r))
		return
	}

	// Validate EVERY role currently attached to this group against the caller's privileges!
	roleRows, err := tx.Query(`SELECT role_id FROM platform_group_roles WHERE group_id=?`, gid)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var groupRoleIDs []int64
	for roleRows.Next() {
		var rid int64
		if err := roleRows.Scan(&rid); err != nil {
			roleRows.Close()
			writeProblem(w, r, err)
			return
		}
		groupRoleIDs = append(groupRoleIDs, rid)
	}
	roleRows.Close()
	if err := roleRows.Err(); err != nil {
		writeProblem(w, r, err)
		return
	}
	for _, rid := range groupRoleIDs {
		if _, err := p.validateRoleAssignment(r, tx, admin, tenant, rid); err != nil {
			writeProblem(w, r, err)
			return
		}
	}

	if _, err := tx.Exec(`INSERT OR IGNORE INTO platform_group_members(group_id, user_id, created_at) VALUES(?, ?, ?)`,
		gid, in.UserID, stamp(p.now())); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := p.WriteAudit(tx, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "group.member_add", "group", fmt.Sprintf("%d", gid), "", map[string]any{"userId": in.UserID}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"groupId": gid, "userId": in.UserID})
}

func (p *Platform) handleTenantRemoveGroupMember(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	gid, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	uid, err := parsePathID(r, "userId")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()
	var cnt int
	_ = tx.QueryRow(`SELECT COUNT(*) FROM platform_groups WHERE id=? AND tenant_id=?`, gid, tenant.ID).Scan(&cnt)
	if cnt == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	wildBefore, err := p.activeWildcardAdminIDs(tx, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if containsInt64(wildBefore, uid) {
		wildCaller, err := p.callerHasWildcardAdminDB(tx, tenant.ID, admin.ID)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		if !wildCaller {
			writeProblem(w, r, newProblem(r, http.StatusForbidden, "privilegeEscalation",
				"Only a wildcard administrator can remove a wildcard administrator from a group.",
				"Bare en global administrator kan fjerne en global administrator fra en gruppe."))
			return
		}
	}
	res, err := tx.Exec(`DELETE FROM platform_group_members WHERE group_id=? AND user_id=?`, gid, uid)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	adminsAfter, err := p.activeTenantAdminIDs(tx, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if len(adminsAfter) == 0 {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "lastAdmin",
			"At least one active administrator is required per tenant.", "Minst én aktiv administrator er påkrevd per leietaker."))
		return
	}
	if len(wildBefore) > 0 {
		wildAfter, err := p.activeWildcardAdminIDs(tx, tenant.ID)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		if len(wildAfter) == 0 {
			writeProblem(w, r, newProblem(r, http.StatusConflict, "lastAdmin",
				"At least one active wildcard administrator is required per tenant.", "Minst én aktiv global administrator er påkrevd per leietaker."))
			return
		}
	}
	if err := p.WriteAudit(tx, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "group.member_remove", "group", fmt.Sprintf("%d", gid), "", map[string]any{"userId": uid}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (p *Platform) handleTenantAddGroupRole(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	gid, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var cnt int
	_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_groups WHERE id=? AND tenant_id=?`, gid, tenant.ID).Scan(&cnt)
	if cnt == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	var in struct {
		RoleID int64 `json:"roleId"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	if _, err := p.validateRoleAssignment(r, p.db, admin, tenant, in.RoleID); err != nil {
		writeProblem(w, r, err)
		return
	}
	if _, err := p.db.Exec(`INSERT OR IGNORE INTO platform_group_roles(group_id, role_id) VALUES(?, ?)`, gid, in.RoleID); err != nil {
		writeProblem(w, r, err)
		return
	}
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "group.role_add", "group", fmt.Sprintf("%d", gid), "", map[string]any{"roleId": in.RoleID})
	writeJSON(w, http.StatusOK, map[string]any{"groupId": gid, "roleId": in.RoleID})
}

func (p *Platform) handleTenantRemoveGroupRole(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	gid, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	rid, err := parsePathID(r, "roleId")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()
	var cnt int
	_ = tx.QueryRow(`SELECT COUNT(*) FROM platform_groups WHERE id=? AND tenant_id=?`, gid, tenant.ID).Scan(&cnt)
	if cnt == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if _, err := p.validateRoleAssignment(r, tx, admin, tenant, rid); err != nil {
		writeProblem(w, r, err)
		return
	}
	wildBefore, err := p.activeWildcardAdminIDs(tx, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	res, err := tx.Exec(`DELETE FROM platform_group_roles WHERE group_id=? AND role_id=?`, gid, rid)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	adminsAfter, err := p.activeTenantAdminIDs(tx, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if len(adminsAfter) == 0 {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "lastAdmin",
			"At least one active administrator is required per tenant.", "Minst én aktiv administrator er påkrevd per leietaker."))
		return
	}
	if len(wildBefore) > 0 {
		wildAfter, err := p.activeWildcardAdminIDs(tx, tenant.ID)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		if len(wildAfter) == 0 {
			writeProblem(w, r, newProblem(r, http.StatusConflict, "lastAdmin",
				"At least one active wildcard administrator is required per tenant.", "Minst én aktiv global administrator er påkrevd per leietaker."))
			return
		}
	}
	if err := p.WriteAudit(tx, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "group.role_remove", "group", fmt.Sprintf("%d", gid), "", map[string]any{"roleId": rid}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// =========================================================================
// App Access, Security Policy, Org Settings, Plan & Usage, Tenant API Keys
// =========================================================================

func (p *Platform) handleTenantListApps(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	rows, err := p.db.Query(`SELECT app_name, enabled FROM platform_tenant_apps WHERE tenant_id=? ORDER BY app_name`, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var enabledApps []string
	for rows.Next() {
		var appName string
		var en int
		if err := rows.Scan(&appName, &en); err != nil {
			rows.Close()
			writeProblem(w, r, err)
			return
		}
		if en != 0 {
			enabledApps = append(enabledApps, appName)
		}
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		writeProblem(w, r, err)
		return
	}
	items := make([]map[string]any, 0, len(enabledApps))
	for _, appName := range enabledApps {
		allowed, err := p.planAllowsApp(tenant.ID, appName)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		items = append(items, map[string]any{
			"appName":       appName,
			"enabled":       true,
			"allowedByPlan": allowed,
			"permissions":   p.declaredAppPermissions(appName),
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleTenantGrantAppAccess(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	appName := r.PathValue("app")
	if err := ValidateAppName(appName); err != nil {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if _, mounted := p.getMountedApp(appName); !mounted {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	var enabled int
	if err := p.db.QueryRow(`SELECT enabled FROM platform_tenant_apps WHERE tenant_id=? AND app_name=?`, tenant.ID, appName).Scan(&enabled); err != nil || enabled == 0 {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "appNotEnabled",
			"This application is not enabled for your tenant.", "Denne applikasjonen er ikke aktivert for leietakeren."))
		return
	}
	allowedByPlan, err := p.planAllowsApp(tenant.ID, appName)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if !allowedByPlan {
		writeProblem(w, r, newProblem(r, http.StatusForbidden, "planLimitExceeded",
			"Your plan does not include this application.", "Planen din inkluderer ikke denne applikasjonen."))
		return
	}

	var in struct {
		UserID  int64   `json:"userId"`
		GroupID int64   `json:"groupId"`
		RoleIDs []int64 `json:"roleIds"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	if in.UserID <= 0 && in.GroupID <= 0 {
		writeProblem(w, r, validationProblem(r, map[string]string{
			"target": say(r, "Specify a valid userId or groupId.", "Oppgi en gyldig userId eller groupId."),
		}))
		return
	}
	for _, rid := range in.RoleIDs {
		roleApp, err := p.validateRoleAssignment(r, p.db, admin, tenant, rid)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		if roleApp != appName {
			writeProblem(w, r, notFoundProblem(r))
			return
		}
	}
	if in.UserID > 0 {
		if ok, err := p.verifyActiveUserInTenant(p.db, tenant.ID, in.UserID); err != nil {
			writeProblem(w, r, err)
			return
		} else if !ok {
			writeProblem(w, r, notFoundProblem(r))
			return
		}
		for _, rid := range in.RoleIDs {
			if _, err := p.db.Exec(`INSERT OR IGNORE INTO platform_member_roles(tenant_id, user_id, role_id) VALUES(?, ?, ?)`, tenant.ID, in.UserID, rid); err != nil {
				writeProblem(w, r, err)
				return
			}
		}
	}
	if in.GroupID > 0 {
		var cnt int
		_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_groups WHERE id=? AND tenant_id=?`, in.GroupID, tenant.ID).Scan(&cnt)
		if cnt == 0 {
			writeProblem(w, r, notFoundProblem(r))
			return
		}
		for _, rid := range in.RoleIDs {
			if _, err := p.db.Exec(`INSERT OR IGNORE INTO platform_group_roles(group_id, role_id) VALUES(?, ?)`, in.GroupID, rid); err != nil {
				writeProblem(w, r, err)
				return
			}
		}
	}
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), appName, "app.access_grant", "app", appName, "", in)
	writeJSON(w, http.StatusOK, map[string]any{"appName": appName, "granted": true})
}

func (p *Platform) handleTenantGetSecurityPolicy(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	writeJSON(w, http.StatusOK, tenant.SecurityPolicy)
}

func (p *Platform) handleTenantUpdateSecurityPolicy(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	var pol TenantSecurityPolicy
	if err := decodeJSON(w, r, &pol, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	fields := map[string]string{}
	if pol.SessionTTLMinutes != 0 && (pol.SessionTTLMinutes < 5 || pol.SessionTTLMinutes > 43200) {
		fields["sessionTTLMinutes"] = say(r, "Session timeout must be 0 or between 5 and 43200 minutes.", "Sesjonsutløp må være 0 eller mellom 5 og 43200 minutter.")
	}
	if pol.MinPasswordLength != 0 && (pol.MinPasswordLength < 8 || pol.MinPasswordLength > 128) {
		fields["minPasswordLength"] = say(r, "Minimum password length must be 0 or between 8 and 128.", "Minimum passordlengde må være 0 eller mellom 8 og 128.")
	}
	if len(fields) > 0 {
		writeProblem(w, r, validationProblem(r, fields))
		return
	}
	polJSON, _ := json.Marshal(pol)
	if _, err := p.db.Exec(`UPDATE platform_tenants SET security_policy_json=?, updated_at=? WHERE id=?`,
		string(polJSON), stamp(p.now()), tenant.ID); err != nil {
		writeProblem(w, r, err)
		return
	}
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "tenant.security_policy_update", "tenant", fmt.Sprintf("%d", tenant.ID), "", pol)
	writeJSON(w, http.StatusOK, pol)
}

func (p *Platform) handleTenantGetSettings(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	writeJSON(w, http.StatusOK, map[string]any{
		"name":     tenant.Name,
		"slug":     tenant.Slug,
		"settings": tenant.Settings,
	})
}

func (p *Platform) handleTenantUpdateSettings(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	var in struct {
		Name     *string        `json:"name"`
		Settings map[string]any `json:"settings"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	name := tenant.Name
	if in.Name != nil && strings.TrimSpace(*in.Name) != "" {
		name = strings.TrimSpace(*in.Name)
	}
	settings := tenant.Settings
	if in.Settings != nil {
		settings = in.Settings
	}
	sJSON, err := json.Marshal(settings)
	if err != nil {
		writeProblem(w, r, validationProblem(r, map[string]string{"settings": say(r, "Invalid settings.", "Ugyldige innstillinger.")}))
		return
	}
	if len(sJSON) > maxProfileJSONBytes {
		writeProblem(w, r, validationProblem(r, map[string]string{"settings": say(r, "Settings exceed the 64 KiB limit.", "Innstillinger overstiger grensen på 64 KiB.")}))
		return
	}
	if _, err := p.db.Exec(`UPDATE platform_tenants SET name=?, settings_json=?, updated_at=? WHERE id=?`,
		name, string(sJSON), stamp(p.now()), tenant.ID); err != nil {
		writeProblem(w, r, err)
		return
	}
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "tenant.settings_update", "tenant", fmt.Sprintf("%d", tenant.ID), "", in)
	writeJSON(w, http.StatusOK, map[string]any{"name": name, "slug": tenant.Slug, "settings": settings})
}

func (p *Platform) handleTenantGetPlan(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	plan, _ := p.GetPlan(tenant.PlanKey)
	var activeUsers int64
	_ = p.db.QueryRow(`SELECT COUNT(*) FROM platform_memberships WHERE tenant_id=? AND status='active'`, tenant.ID).Scan(&activeUsers)
	var totalBytes int64
	for _, app := range p.MountedApps() {
		if st, err := p.pool.Stats(app.Name, tenant.ID); err == nil {
			totalBytes += st.SizeBytes
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"plan": plan,
		"usage": map[string]any{
			"users":        activeUsers,
			"storageBytes": totalBytes,
		},
	})
}

func (p *Platform) handleTenantListAPIKeys(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	limit := parseListLimit(r, 200, 1000)
	rows, err := p.db.Query(
		`SELECT id, name, prefix, scopes_json, expires_at, revoked_at, last_used_at, created_at
		 FROM platform_api_keys WHERE tenant_id=? AND user_id IS NULL ORDER BY id DESC LIMIT ?`,
		tenant.ID, limit,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := scanAPIKeys(rows)
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleTenantCreateAPIKey(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	var in struct {
		Name          string   `json:"name"`
		Scopes        []string `json:"scopes"`
		ExpiresInDays int      `json:"expiresInDays"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Name = strings.TrimSpace(in.Name)
	fields := map[string]string{}
	if in.Name == "" {
		fields["name"] = say(r, "Name is required.", "Navn er påkrevd.")
	}
	cleanedScopes := make([]string, 0, len(in.Scopes))
	for _, sc := range in.Scopes {
		sc = strings.TrimSpace(sc)
		if sc == "" {
			fields["scopes"] = say(r, "Scopes must not contain empty values.", "Omfang kan ikke inneholde tomme verdier.")
			break
		}
		cleanedScopes = append(cleanedScopes, sc)
	}
	if len(cleanedScopes) == 0 && fields["scopes"] == "" {
		fields["scopes"] = say(r, "At least one scope is required.", "Minst ett omfang er påkrevd.")
	}
	if in.ExpiresInDays < 0 || in.ExpiresInDays > 3650 {
		fields["expiresInDays"] = say(r, "Expiration must be between 0 and 3650 days.", "Utløpstid må være mellom 0 og 3650 dager.")
	}
	if len(fields) > 0 {
		writeProblem(w, r, validationProblem(r, fields))
		return
	}
	in.Scopes = cleanedScopes

	wildAdmin, err := p.callerHasWildcardAdmin(tenant.ID, admin.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}

	// Precompute enabled + plan-allowed mounted apps and caller access per app.
	type enabledApp struct {
		spec        AppSpec
		declaredSet map[string]bool
		callerAcc   *Access
	}
	mounted := p.MountedApps()
	allDeclared := map[string]bool{}
	var allowedApps []enabledApp
	for _, app := range mounted {
		dset := map[string]bool{}
		for _, dp := range app.Permissions {
			dset[dp] = true
			allDeclared[dp] = true
		}
		var en int
		if err := p.db.QueryRow(`SELECT enabled FROM platform_tenant_apps WHERE tenant_id=? AND app_name=?`, tenant.ID, app.Name).Scan(&en); err != nil || en == 0 {
			continue
		}
		if ok, err := p.planAllowsApp(tenant.ID, app.Name); err != nil || !ok {
			continue
		}
		acc, err := p.ResolveAccess(tenant.ID, admin.ID, app.Name)
		if err != nil {
			writeProblem(w, r, err)
			return
		}
		allowedApps = append(allowedApps, enabledApp{spec: app, declaredSet: dset, callerAcc: acc})
	}

	for _, sc := range in.Scopes {
		if sc == "*" {
			if !wildAdmin {
				writeProblem(w, r, newProblem(r, http.StatusForbidden, "privilegeEscalation",
					"Wildcard API keys require wildcard tenant administrator access.",
					"Globale API-nøkler krever global leietakeradministratortilgang."))
				return
			}
			continue
		}
		matchedAllowedApp := false
		for _, ea := range allowedApps {
			if ea.declaredSet[sc] {
				matchedAllowedApp = true
				if ea.callerAcc.ScopeOf(sc) != ScopeAll {
					writeProblem(w, r, newProblem(r, http.StatusForbidden, "privilegeEscalation",
						"You must hold "+sc+" with full (all) scope to issue a tenant API key for it.",
						"Du må ha "+sc+" med fullt (all) omfang for å utstede en leietaker-API-nøkkel for det."))
					return
				}
			}
		}
		if !matchedAllowedApp {
			if allDeclared[sc] {
				writeProblem(w, r, newProblem(r, http.StatusForbidden, "privilegeEscalation",
					"Scope "+sc+" belongs to an application that is not enabled or included in your plan.",
					"Omfanget "+sc+" tilhører en applikasjon som ikke er aktivert eller inkludert i planen."))
				return
			}
			writeProblem(w, r, validationProblem(r, map[string]string{
				"scopes": say(r, "Unknown API key scope: "+sc, "Ukjent API-nøkkelomfang: "+sc),
			}))
			return
		}
	}

	scopesJSON, _ := json.Marshal(in.Scopes)
	plain, prefix, keyHash := newAPIKey()
	now := p.now()
	var expVal any
	var expStr string
	if in.ExpiresInDays > 0 {
		expStr = stamp(now.Add(time.Duration(in.ExpiresInDays) * 24 * time.Hour))
		expVal = expStr
	}
	res, err := p.db.Exec(
		`INSERT INTO platform_api_keys(tenant_id, user_id, name, prefix, key_hash, scopes_json, expires_at, created_at)
		 VALUES(?, NULL, ?, ?, ?, ?, ?, ?)`,
		tenant.ID, in.Name, prefix, keyHash, string(scopesJSON), expVal, stamp(now),
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	kid, _ := res.LastInsertId()
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "tenant.api_key_create", "api_key", fmt.Sprintf("%d", kid), "", map[string]any{"prefix": prefix})
	writeJSON(w, http.StatusCreated, map[string]any{
		"id":        kid,
		"name":      in.Name,
		"prefix":    prefix,
		"key":       plain, // Plaintext returned ONCE!
		"scopes":    in.Scopes,
		"expiresAt": expStr,
		"createdAt": stamp(now),
	})
}

func (p *Platform) handleTenantRevokeAPIKey(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	res, err := p.db.Exec(
		`UPDATE platform_api_keys SET revoked_at=? WHERE id=? AND tenant_id=? AND revoked_at IS NULL`,
		stamp(p.now()), id, tenant.ID,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "tenant.api_key_revoke", "api_key", fmt.Sprintf("%d", id), "", nil)
	w.WriteHeader(http.StatusNoContent)
}

func scanAPIKeys(rows *sql.Rows) []map[string]any {
	items := []map[string]any{}
	for rows.Next() {
		var id int64
		var name, prefix, scopesRaw, createdAt string
		var exp, rev, used sql.NullString
		if err := rows.Scan(&id, &name, &prefix, &scopesRaw, &exp, &rev, &used, &createdAt); err != nil {
			continue
		}
		var scopes []string
		_ = json.Unmarshal([]byte(scopesRaw), &scopes)
		items = append(items, map[string]any{
			"id":         id,
			"name":       name,
			"prefix":     prefix,
			"scopes":     scopes,
			"expiresAt":  exp.String,
			"revokedAt":  rev.String,
			"lastUsedAt": used.String,
			"createdAt":  createdAt,
		})
	}
	return items
}

// =========================================================================
// Tenant Audit, Support Consent, Data Export, Access Overview & Reviews
// =========================================================================

func (p *Platform) fetchTenantAudit(tenantID int64) ([]AuditEntry, error) {
	rows, err := p.db.Query(
		`SELECT id, at, actor_kind, actor_id, actor_name, tenant_id, app_name, action, entity, entity_id, reason, detail_json
		 FROM platform_audit WHERE tenant_id=? ORDER BY id DESC LIMIT 1000`,
		tenantID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []AuditEntry{}
	for rows.Next() {
		var e AuditEntry
		var tid sql.NullInt64
		var detail string
		if err := rows.Scan(&e.ID, &e.At, &e.ActorKind, &e.ActorID, &e.ActorName, &tid, &e.AppName, &e.Action, &e.Entity, &e.EntityID, &e.Reason, &detail); err != nil {
			return nil, err
		}
		if tid.Valid {
			v := tid.Int64
			e.TenantID = &v
		}
		e.Detail = json.RawMessage(detail)
		items = append(items, e)
	}
	return items, rows.Err()
}

func (p *Platform) handleTenantListAudit(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	items, err := p.fetchTenantAudit(tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleTenantExportAuditCSV(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	items, err := p.fetchTenantAudit(tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var buf bytes.Buffer
	buf.WriteString("id,at,actor_kind,actor_id,actor_name,app_name,action,entity,entity_id,reason\n")
	for _, e := range items {
		fmt.Fprintf(&buf, "%d,%s,%s,%d,%s,%s,%s,%s,%s,%s\n",
			e.ID, csvEscape(e.At), csvEscape(e.ActorKind), e.ActorID, csvEscape(e.ActorName),
			csvEscape(e.AppName), csvEscape(e.Action), csvEscape(e.Entity), csvEscape(e.EntityID), csvEscape(e.Reason))
	}
	w.Header().Set("Content-Type", "text/csv; charset=utf-8")
	w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": tenant.Slug + "-audit.csv"}))
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(buf.Bytes())
}

func (p *Platform) handleTenantListSupportRequests(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	limit := parseListLimit(r, 200, 1000)
	rows, err := p.db.Query(
		`SELECT sr.id, sr.staff_id, s.name, s.email, sr.reason, sr.duration_minutes, sr.status, sr.approved_by, sr.expires_at, sr.created_at, sr.decided_at
		 FROM platform_support_requests sr
		 JOIN platform_staff s ON s.id = sr.staff_id
		 WHERE sr.tenant_id=? ORDER BY sr.id DESC LIMIT ?`,
		tenant.ID, limit,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var id, sid int64
		var sName, sEmail, reason, status, createdAt string
		var dur int
		var approvedBy sql.NullInt64
		var expiresAt, decidedAt sql.NullString
		if err := rows.Scan(&id, &sid, &sName, &sEmail, &reason, &dur, &status, &approvedBy, &expiresAt, &createdAt, &decidedAt); err != nil {
			writeProblem(w, r, err)
			return
		}
		if status == "approved" && expiresAt.String != "" && expiresAt.String <= stamp(p.now()) {
			status = "expired"
		}
		items = append(items, map[string]any{
			"id":              id,
			"staffId":         sid,
			"staffName":       sName,
			"staffEmail":      sEmail,
			"reason":          reason,
			"durationMinutes": dur,
			"status":          status,
			"expiresAt":       expiresAt.String,
			"createdAt":       createdAt,
			"decidedAt":       decidedAt.String,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleTenantApproveSupport(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	tx, err := p.db.Begin()
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer tx.Rollback()
	var dur int
	var status string
	err = tx.QueryRow(`SELECT duration_minutes, status FROM platform_support_requests WHERE id=? AND tenant_id=?`, id, tenant.ID).Scan(&dur, &status)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if status != "pending" {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "notPending", "Support request is not pending.", "Støtteforespørselen venter ikke lenger."))
		return
	}
	now := p.now()
	expiresAt := now.Add(time.Duration(dur) * time.Minute)
	if _, err := tx.Exec(
		`UPDATE platform_support_requests SET status='approved', approved_by=?, expires_at=?, decided_at=? WHERE id=? AND tenant_id=?`,
		admin.ID, stamp(expiresAt), stamp(now), id, tenant.ID,
	); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := p.WriteAudit(tx, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "support.approve", "support_request", fmt.Sprintf("%d", id), "", map[string]any{"expiresAt": stamp(expiresAt)}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"id": id, "status": "approved", "expiresAt": stamp(expiresAt)})
}

func (p *Platform) handleTenantDenySupport(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	p.decideSupport(w, r, admin, tenant, "denied", "support.deny")
}

func (p *Platform) handleTenantRevokeSupport(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	p.decideSupport(w, r, admin, tenant, "revoked", "support.revoke")
}

func (p *Platform) decideSupport(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo, newStatus, action string) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	now := stamp(p.now())
	res, err := p.db.Exec(
		`UPDATE platform_support_requests SET status=?, decided_at=? WHERE id=? AND tenant_id=? AND status IN ('pending','approved')`,
		newStatus, now, id, tenant.ID,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", action, "support_request", fmt.Sprintf("%d", id), "", nil)
	writeJSON(w, http.StatusOK, map[string]any{"id": id, "status": newStatus})
}

func (p *Platform) handleTenantExportData(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	dbExports := map[string]any{}
	rows, err := p.db.Query(`SELECT app_name FROM platform_tenant_apps WHERE tenant_id=? AND enabled=1 ORDER BY app_name`, tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var apps []string
	for rows.Next() {
		var a string
		if rows.Scan(&a) == nil {
			apps = append(apps, a)
		}
	}
	rows.Close()

	for _, appName := range apps {
		st, err := p.pool.Stats(appName, tenant.ID)
		if err != nil {
			continue
		}
		entry := map[string]any{"stats": st}
		if st.Exists {
			if raw, err := p.pool.ExportBytes(appName, tenant.ID); err == nil {
				entry["sqliteBase64"] = base64.StdEncoding.EncodeToString(raw)
			}
		}
		dbExports[appName] = entry
	}
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "tenant.data_export", "tenant", fmt.Sprintf("%d", tenant.ID), "", map[string]any{"apps": apps})
	writeJSON(w, http.StatusOK, map[string]any{
		"tenant":     tenant,
		"exportedAt": stamp(p.now()),
		"databases":  dbExports,
	})
}

func (p *Platform) handleTenantRequestDeletion(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	var in struct {
		Reason string `json:"reason"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Reason == "" {
		writeProblem(w, r, validationProblem(r, map[string]string{"reason": say(r, "Reason is required.", "Begrunnelse er påkrevd.")}))
		return
	}
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "tenant.deletion_requested", "tenant", fmt.Sprintf("%d", tenant.ID), in.Reason, nil)
	writeJSON(w, http.StatusAccepted, map[string]any{
		"tenantId":  tenant.ID,
		"requested": true,
		"reason":    in.Reason,
	})
}

type accessOverviewRow struct {
	UserID      int64                  `json:"userId"`
	Email       string                 `json:"email"`
	Name        string                 `json:"name"`
	Department  string                 `json:"department"`
	Team        string                 `json:"team"`
	AppName     string                 `json:"appName"`
	Roles       []string               `json:"roles"`
	Permissions map[string]AccessScope `json:"permissions"`
}

func (p *Platform) buildAccessOverview(tenantID int64) ([]accessOverviewRow, error) {
	rows, err := p.db.Query(`
		SELECT u.id, u.email, u.name, m.department, m.team
		FROM platform_memberships m
		JOIN platform_users u ON u.id = m.user_id
		WHERE m.tenant_id=? AND m.status='active'
		ORDER BY u.id`, tenantID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	type member struct {
		id                    int64
		email, name, dept, tm string
	}
	var members []member
	for rows.Next() {
		var m member
		if err := rows.Scan(&m.id, &m.email, &m.name, &m.dept, &m.tm); err != nil {
			return nil, err
		}
		members = append(members, m)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	apps := p.MountedApps()
	out := []accessOverviewRow{}
	for _, m := range members {
		for _, app := range apps {
			acc, err := p.ResolveAccess(tenantID, m.id, app.Name)
			if err != nil || !acc.HasAppAccess {
				continue
			}
			out = append(out, accessOverviewRow{
				UserID:      m.id,
				Email:       m.email,
				Name:        m.name,
				Department:  m.dept,
				Team:        m.tm,
				AppName:     app.Name,
				Roles:       acc.Roles,
				Permissions: acc.Permissions,
			})
		}
	}
	return out, nil
}

func (p *Platform) handleTenantAccessOverview(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	overview, err := p.buildAccessOverview(tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if q := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("q"))); q != "" {
		filtered := overview[:0]
		for _, row := range overview {
			if strings.Contains(strings.ToLower(row.Email), q) ||
				strings.Contains(strings.ToLower(row.Name), q) ||
				strings.Contains(strings.ToLower(row.AppName), q) {
				filtered = append(filtered, row)
			}
		}
		overview = filtered
	}
	if r.URL.Query().Get("format") == "csv" {
		var buf bytes.Buffer
		buf.WriteString("user_id,email,name,department,team,app_name,roles,permissions\n")
		for _, row := range overview {
			perms := make([]string, 0, len(row.Permissions))
			for k, v := range row.Permissions {
				perms = append(perms, k+":"+string(v))
			}
			sort.Strings(perms)
			fmt.Fprintf(&buf, "%d,%s,%s,%s,%s,%s,%s,%s\n",
				row.UserID, csvEscape(row.Email), csvEscape(row.Name),
				csvEscape(row.Department), csvEscape(row.Team), csvEscape(row.AppName),
				csvEscape(strings.Join(row.Roles, ";")), csvEscape(strings.Join(perms, ";")))
		}
		w.Header().Set("Content-Type", "text/csv; charset=utf-8")
		w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": tenant.Slug + "-access-overview.csv"}))
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(buf.Bytes())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": overview, "total": len(overview)})
}

func (p *Platform) handleTenantListAccessReviews(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	limit := parseListLimit(r, 200, 1000)
	rows, err := p.db.Query(
		`SELECT id, title, status, created_by, completed_by, snapshot_json, created_at, completed_at
		 FROM platform_access_reviews WHERE tenant_id=? ORDER BY id DESC LIMIT ?`,
		tenant.ID, limit,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var id, createdBy int64
		var completedBy sql.NullInt64
		var title, status, snap, createdAt string
		var completedAt sql.NullString
		if err := rows.Scan(&id, &title, &status, &createdBy, &completedBy, &snap, &createdAt, &completedAt); err != nil {
			writeProblem(w, r, err)
			return
		}
		item := map[string]any{
			"id":        id,
			"title":     title,
			"status":    status,
			"createdBy": createdBy,
			"snapshot":  json.RawMessage(snap),
			"createdAt": createdAt,
		}
		if completedBy.Valid {
			item["completedBy"] = completedBy.Int64
		}
		if completedAt.String != "" {
			item["completedAt"] = completedAt.String
		}
		items = append(items, item)
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleTenantCreateAccessReview(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	var in struct {
		Title string `json:"title"`
	}
	if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
		writeProblem(w, r, err)
		return
	}
	in.Title = strings.TrimSpace(in.Title)
	if in.Title == "" {
		in.Title = "Access Review " + p.now().UTC().Format("2006-01-02")
	}
	overview, err := p.buildAccessOverview(tenant.ID)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	snapJSON, _ := json.Marshal(overview)
	now := stamp(p.now())
	res, err := p.db.Exec(
		`INSERT INTO platform_access_reviews(tenant_id, title, status, created_by, snapshot_json, created_at)
		 VALUES(?, ?, 'open', ?, ?, ?)`,
		tenant.ID, in.Title, admin.ID, string(snapJSON), now,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	rid, _ := res.LastInsertId()
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "access_review.create", "access_review", fmt.Sprintf("%d", rid), "", map[string]any{"title": in.Title, "rows": len(overview)})
	writeJSON(w, http.StatusCreated, map[string]any{
		"id": rid, "title": in.Title, "status": "open", "createdBy": admin.ID, "snapshot": overview, "createdAt": now,
	})
}

func (p *Platform) handleTenantCompleteAccessReview(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	now := stamp(p.now())
	res, err := p.db.Exec(
		`UPDATE platform_access_reviews SET status='completed', completed_by=?, completed_at=? WHERE id=? AND tenant_id=? AND status='open'`,
		admin.ID, now, id, tenant.ID,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	_ = p.WriteAudit(p.db, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), "account", "access_review.complete", "access_review", fmt.Sprintf("%d", id), "", nil)
	writeJSON(w, http.StatusOK, map[string]any{"id": id, "status": "completed", "completedBy": admin.ID, "completedAt": now})
}

func (p *Platform) handleTenantListAccessRequests(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	limit := parseListLimit(r, 200, 1000)
	rows, err := p.db.Query(
		`SELECT ar.id, ar.user_id, u.email, u.name, ar.app_name, ar.role_id, ar.reason, ar.status, ar.created_at, ar.decided_at
		 FROM platform_access_requests ar
		 JOIN platform_users u ON u.id = ar.user_id
		 WHERE ar.tenant_id=? ORDER BY ar.id DESC LIMIT ?`,
		tenant.ID, limit,
	)
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	defer rows.Close()
	items := []map[string]any{}
	for rows.Next() {
		var id, uid int64
		var roleID sql.NullInt64
		var email, name, appName, reason, status, createdAt string
		var decidedAt sql.NullString
		if err := rows.Scan(&id, &uid, &email, &name, &appName, &roleID, &reason, &status, &createdAt, &decidedAt); err != nil {
			writeProblem(w, r, err)
			return
		}
		item := map[string]any{
			"id": id, "userId": uid, "email": email, "name": name,
			"appName": appName, "reason": reason, "status": status, "createdAt": createdAt, "decidedAt": decidedAt.String,
		}
		if roleID.Valid {
			item["roleId"] = roleID.Int64
		}
		items = append(items, item)
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "total": len(items)})
}

func (p *Platform) handleTenantDecideAccessRequest(w http.ResponseWriter, r *http.Request, admin PlatformUser, tenant TenantInfo) {
	id, err := parsePathID(r, "id")
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	var in struct {
		Approve bool  `json:"approve"`
		RoleID  int64 `json:"roleId"`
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
	var uid int64
	var reqRoleID sql.NullInt64
	var appName, status string
	err = tx.QueryRow(`SELECT user_id, app_name, role_id, status FROM platform_access_requests WHERE id=? AND tenant_id=?`, id, tenant.ID).
		Scan(&uid, &appName, &reqRoleID, &status)
	if errors.Is(err, sql.ErrNoRows) {
		writeProblem(w, r, notFoundProblem(r))
		return
	}
	if err != nil {
		writeProblem(w, r, err)
		return
	}
	if status != "pending" {
		writeProblem(w, r, newProblem(r, http.StatusConflict, "notPending", "Access request is no longer pending.", "Tilgangsforespørselen venter ikke lenger."))
		return
	}
	newStatus := "denied"
	if in.Approve {
		if uid == admin.ID {
			writeProblem(w, r, newProblem(r, http.StatusForbidden, "selfApprovalForbidden",
				"You cannot approve your own access request.",
				"Du kan ikke godkjenne din egen tilgangsforespørsel."))
			return
		}
		newStatus = "approved"
		roleToAssign := in.RoleID
		if roleToAssign == 0 && reqRoleID.Valid {
			roleToAssign = reqRoleID.Int64
		}
		if roleToAssign > 0 {
			roleApp, err := p.validateRoleAssignment(r, tx, admin, tenant, roleToAssign)
			if err != nil {
				writeProblem(w, r, err)
				return
			}
			if roleApp != appName {
				writeProblem(w, r, validationProblem(r, map[string]string{
					"roleId": say(r, "Role does not belong to the requested application.", "Rollen tilhører ikke den forespurte applikasjonen."),
				}))
				return
			}
			_, _ = tx.Exec(`INSERT OR IGNORE INTO platform_member_roles(tenant_id, user_id, role_id) VALUES(?, ?, ?)`, tenant.ID, uid, roleToAssign)
		}
	}
	now := stamp(p.now())
	if _, err := tx.Exec(`UPDATE platform_access_requests SET status=?, decided_by=?, decided_at=? WHERE id=? AND tenant_id=?`,
		newStatus, admin.ID, now, id, tenant.ID); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := p.WriteAudit(tx, "user", admin.ID, admin.Name, ptrInt64(tenant.ID), appName, "access_request."+newStatus, "access_request", fmt.Sprintf("%d", id), "", map[string]any{"userId": uid}); err != nil {
		writeProblem(w, r, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, r, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"id": id, "status": newStatus})
}
