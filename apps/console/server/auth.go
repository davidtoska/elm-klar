package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"net"
	"net/http"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

const sessionCookie = "console_session"

// User is the signed-in person. perms is the platform set for staff outside a tenant and the
// tenant set for a member, or for staff inside a tenant (Config.Tenant swaps it per request).
type User struct {
	ID        int64
	Kind      string
	TenantID  int64
	StaffRole string
	RoleID    int64
	Email     string
	Name      string
	MFA       string
	perms     map[string]bool
	tokenHash string
	// tenantStatus is the status of the tenant of the route, when there is one.
	tenantStatus string
	// While a staff user views as a member (S8) the User is the member; actor is the staff user
	// and imp the running session.
	actor *User
	imp   *impersonation
}

func (u *User) Can(permission string) bool { return u.perms[permission] }

// AuditName is the person who really acts: the staff user during an impersonation.
func (u *User) AuditName() string {
	if u.actor != nil {
		return u.actor.Name
	}
	return u.Name
}

func (u *User) scope() string {
	if u.Kind == "staff" {
		return "staff"
	}
	return "member"
}

func (u *User) closedTenant() bool {
	return u.tenantStatus == "cancelled" || u.tenantStatus == "pendingDeletion"
}

// memberPerms resolves a member's tenant permissions from role_permissions with the base role
// (one indexed query, no cache). A custom role starts from its base role's grants, then its
// own rows grant or deny on top.
func memberPerms(db DB, roleID int64) (map[string]bool, error) {
	rows, err := db.Query(`SELECT rp.role_id, rp.permission, rp.access, r.base_role_id
FROM role_permissions rp, roles r
WHERE r.id = ? AND (rp.role_id = r.id OR rp.role_id = r.base_role_id)`, roleID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	base, own := map[string]bool{}, map[string]bool{}
	var custom bool
	for rows.Next() {
		var rid int64
		var perm, access string
		var baseID sql.NullInt64
		if err := rows.Scan(&rid, &perm, &access, &baseID); err != nil {
			return nil, err
		}
		custom = custom || baseID.Valid
		if rid == roleID {
			own[perm] = access == "granted"
			if !baseID.Valid {
				base[perm] = access == "granted"
			}
			continue
		}
		if access == "granted" {
			base[perm] = true
		}
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	out := map[string]bool{}
	for p := range base {
		if base[p] {
			out[p] = true
		}
	}
	if custom {
		for p, granted := range own {
			if granted {
				out[p] = true
			} else {
				delete(out, p)
			}
		}
	}
	return out, nil
}

func tokenHash(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// loadUser is Config.LoadUser: an active user with the platform permissions (staff) or the
// tenant permissions of the role (member). A deactivated user's session stops at once.
func loadUser(db klar.DB, id int64) (*User, error) {
	var u User
	err := db.QueryRow(`SELECT id,kind,COALESCE(tenant_id,0),COALESCE(staff_role,''),COALESCE(role_id,0),email,name,mfa FROM users WHERE id=? AND active=1`, id).
		Scan(&u.ID, &u.Kind, &u.TenantID, &u.StaffRole, &u.RoleID, &u.Email, &u.Name, &u.MFA)
	if err != nil {
		return nil, err
	}
	if u.Kind == "staff" {
		u.perms = setOf(staffPlatform[u.StaffRole])
	} else if u.perms, err = memberPerms(db, u.RoleID); err != nil {
		return nil, err
	}
	return &u, nil
}

// credentials is Config.Credentials.
func credentials(db klar.DB, email string) (int64, string, error) {
	var id int64
	var hash string
	err := db.QueryRow(`SELECT id,password_hash FROM users WHERE email=? AND active=1`, email).Scan(&id, &hash)
	return id, hash, err
}

func ipOf(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func deviceOf(r *http.Request) string {
	ua := r.UserAgent()
	if len(ua) > 200 {
		ua = ua[:200]
	}
	return ua
}

// KLAR-GO GAP: klar_sessions holds no last seen moment, address, device or support view.
// session_info keeps them per token; touchSession keeps it up to date on every request.
// It answers the impersonation the session carries (0 for none). A session the cookie does
// not name for this user (a sign-in under another user's cookie) has none.
func (s *Server) touchSession(c *klar.Ctx[*User], u *User, hash string) (int64, error) {
	if hash == "" {
		return 0, nil
	}
	var seen sql.NullString
	var imp sql.NullInt64
	err := c.DB.QueryRow(`SELECT i.last_seen_at, i.impersonation_id FROM klar_sessions s LEFT JOIN session_info i ON i.token_hash=s.token_hash
WHERE s.token_hash=? AND s.user_id=?`, hash, u.ID).Scan(&seen, &imp)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, nil
	}
	if err != nil {
		return 0, err
	}
	now := c.Now()
	if !seen.Valid {
		_, err = c.DB.Exec(`INSERT OR IGNORE INTO session_info(token_hash,last_seen_at,ip,user_agent) VALUES(?,?,?,?)`, hash, stamp(now), ipOf(c.R), deviceOf(c.R))
		return imp.Int64, err
	}
	if t, e := time.Parse(time.RFC3339, seen.String); e != nil || now.Sub(t) >= time.Minute {
		if _, err = c.DB.Exec(`UPDATE session_info SET last_seen_at=? WHERE token_hash=?`, stamp(now), hash); err != nil {
			return 0, err
		}
		_, err = c.DB.Exec(`UPDATE users SET last_seen_at=? WHERE id=?`, stamp(now), u.ID)
	}
	return imp.Int64, err
}

// tenant is Config.Tenant: it settles the session's support view, then the tenant of the
// route (section 2): another tenant is 404 for a member, a closed tenant is 409 for a member
// except on routes marked closedOK, and the user is the one of that tenant's permissions.
func (s *Server) tenant(c *klar.Ctx[*User], asked int64) (int64, *User, error) {
	u := c.User
	if ck, err := c.R.Cookie(sessionCookie); err == nil && ck.Value != "" {
		u.tokenHash = tokenHash(ck.Value)
	}
	if err := s.policyGate(c, u); err != nil {
		return 0, nil, err
	}
	impID, err := s.touchSession(c, u, u.tokenHash)
	if err != nil {
		return 0, nil, err
	}
	switch {
	case impID == 0 || u.Kind != "staff":
	case c.R.Method == http.MethodDelete && c.R.URL.Path == "/api/session":
		err = s.endViewOnSignOut(c, u, impID)
	default:
		u, err = s.viewAs(c, u, impID)
	}
	if err != nil {
		return 0, nil, err
	}
	if rt, ok := s.byRoute[c.R.Pattern]; ok && u.imp != nil && rt.scope != "platform" && !rt.impOK {
		if err := impersonationGate(c, rt, u.imp); err != nil {
			return 0, nil, err
		}
	}
	if asked == 0 {
		return u.TenantID, u, nil
	}
	if u.Kind == "member" && u.TenantID != asked {
		return 0, nil, sql.ErrNoRows
	}
	err = c.DB.QueryRow(`SELECT status FROM tenants WHERE id=?`, asked).Scan(&u.tenantStatus)
	if err != nil {
		return 0, nil, err
	}
	in := u
	if u.Kind == "staff" {
		copied := *u
		copied.perms = setOf(staffTenantPerms(u.StaffRole))
		in = &copied
	}
	if in.Kind == "member" && in.closedTenant() && !s.closedOK[c.R.Pattern] {
		return 0, nil, &klar.Problem{Status: 409, Code: "tenantClosed", Fields: map[string]string{},
			Message: say(c.R, "This organisation is closed.", "Organisasjonen er stengt.")}
	}
	return asked, in, nil
}

func say(r *http.Request, en, nb string) string {
	if h := r.Header.Get("Accept-Language"); len(h) >= 2 && (h[:2] == "nb" || h[:2] == "no" || h[:2] == "nn") {
		return nb
	}
	return en
}

// sessionBody is Config.Session. A request that opened a session (sign-in, the demo switch,
// an accepted invitation) sets the cookie; its address and device are noted here.
func (s *Server) sessionBody(c *Ctx) (any, error) {
	for _, ck := range (&http.Response{Header: c.W.Header()}).Cookies() {
		if ck.Name != sessionCookie || ck.Value == "" {
			continue
		}
		now := c.Now()
		if _, err := c.DB.Exec(`DELETE FROM session_info WHERE token_hash NOT IN (SELECT token_hash FROM klar_sessions)`); err != nil {
			return nil, err
		}
		c.User.tokenHash = tokenHash(ck.Value)
		first := ""
		if c.User.Kind == "member" {
			p, err := loadPolicy(c.DB, c.User.TenantID)
			if err != nil {
				return nil, err
			}
			if !policyIPAllowed(p.AllowedIPs, ipOf(c.R)) {
				return nil, c.Fail(403, "ipNotAllowed", "Your organisation only allows sign-in from certain addresses.", "Organisasjonen din tillater bare innlogging fra bestemte adresser.")
			}
			if p.RequireMfa && c.User.MFA == "totp" {
				first = "pending"
			}
		}
		if _, err := c.DB.Exec(`INSERT OR REPLACE INTO session_info(token_hash,last_seen_at,ip,user_agent,mfa) VALUES(?,?,?,?,?)`,
			c.User.tokenHash, stamp(now), ipOf(c.R), deviceOf(c.R), first); err != nil {
			return nil, err
		}
		if _, err := c.DB.Exec(`UPDATE users SET last_seen_at=? WHERE id=?`, stamp(now), c.User.ID); err != nil {
			return nil, err
		}
		// The sign-in row klar wrote for this request gets its address and device.
		if _, err := c.DB.Exec(`INSERT OR REPLACE INTO audit_context(audit_id,actor_kind,ip,user_agent)
SELECT MAX(id), ?, ?, ? FROM klar_audit WHERE user_id=?`, actorKindOf(c.User), ipOf(c.R), deviceOf(c.R), c.User.ID); err != nil {
			return nil, err
		}
	}
	if c.R.Method == http.MethodGet {
		if err := s.policyGate(c.Ctx, c.User); err != nil {
			return nil, err
		}
	}
	return s.sessionAnswer(c.DB, c.User)
}

func actorKindOf(u *User) string {
	if u.Kind == "staff" {
		return "staff"
	}
	return "user"
}

// permissionList is the user's permission names in catalogue order.
func (u *User) permissionList() []string {
	order := platformPermissions
	if u.Kind != "staff" {
		order = allTenantPermissions()
	}
	out := []string{}
	for _, p := range order {
		if u.perms[p] {
			out = append(out, p)
		}
	}
	return out
}

// sessionAnswer is the body of GET /api/session and of a successful sign-in.
func (s *Server) sessionAnswer(db DB, u *User) (any, error) {
	roleName := ""
	if u.Kind == "member" {
		if err := db.QueryRow(`SELECT name FROM roles WHERE id=?`, u.RoleID).Scan(&roleName); err != nil {
			return nil, err
		}
	}
	prefs, err := loadPreferences(db, preferenceOwner(u))
	if err != nil {
		return nil, err
	}
	extra := map[string]any{}
	if u.imp != nil && u.actor != nil {
		var tenantName string
		var theme sql.NullString
		if err := db.QueryRow(`SELECT name,theme FROM tenants WHERE id=?`, u.imp.TenantID).Scan(&tenantName, &theme); err != nil {
			return nil, err
		}
		if theme.Valid && theme.String != "" {
			prefs["theme"] = theme.String // the tenant's own theme while viewing as its member
		}
		extra["actor"] = map[string]any{"id": u.actor.ID, "name": u.actor.Name, "email": u.actor.Email, "staffRole": u.actor.StaffRole}
		extra["impersonation"] = map[string]any{"id": u.imp.ID, "mode": u.imp.Mode, "reason": u.imp.Reason,
			"startedAt": u.imp.StartedAt.UnixMilli(), "endsAt": u.imp.EndsAt.UnixMilli(),
			// the time left by the server's own clock: the browser's clock may differ (--clock)
			"leftMs": u.imp.EndsAt.Sub(s.now()).Milliseconds(), "tenantId": u.imp.TenantID, "tenantName": tenantName}
	}
	var tenantID any
	var staffRole any
	closed := false
	if u.Kind == "member" {
		tenantID = u.TenantID
		var status string
		if err := db.QueryRow(`SELECT status FROM tenants WHERE id=?`, u.TenantID).Scan(&status); err != nil {
			return nil, err
		}
		closed = status == "cancelled" || status == "pendingDeletion"
	} else {
		staffRole = u.StaffRole
	}
	second, err := s.secondFactor(db, u)
	if err != nil {
		return nil, err
	}
	out := map[string]any{
		"secondFactor": second,
		"user": map[string]any{"id": u.ID, "name": u.Name, "email": u.Email, "kind": u.Kind, "staffRole": staffRole,
			"tenantId": tenantID, "roleId": nullable(u.RoleID), "roleName": roleName, "mfa": u.MFA},
		"scope": u.scope(), "tenantId": tenantID, "permissions": u.permissionList(),
		"preferences": prefs, "pollMs": s.pollMs, "demo": s.demo, "tenantClosed": closed,
	}
	for k, v := range extra {
		out[k] = v
	}
	return out, nil
}

// preferenceOwner is the user whose preferences apply: the staff user during an impersonation.
func preferenceOwner(u *User) int64 {
	if u.actor != nil {
		return u.actor.ID
	}
	return u.ID
}

func nullable(id int64) any {
	if id == 0 {
		return nil
	}
	return id
}
