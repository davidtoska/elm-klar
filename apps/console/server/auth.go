package main

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"fmt"
	"net"
	"net/http"
	"strconv"
	"strings"
	"time"
)

// pbkdf2Rounds is a variable so test files can lower it (COMMON 1.5).
var pbkdf2Rounds = 100_000

// hashPassword writes `pbkdf2$<rounds>$<salt hex>$<key hex>`.
func hashPassword(password string, salt []byte) string {
	key, err := pbkdf2.Key(sha256.New, password, salt, pbkdf2Rounds, 32)
	if err != nil {
		panic(err)
	}
	return fmt.Sprintf("pbkdf2$%d$%s$%s", pbkdf2Rounds, hex.EncodeToString(salt), hex.EncodeToString(key))
}

// checkPassword compares in constant time. An empty or unreadable stored hash never matches,
// but still costs one hash, so timing does not show whether the account can sign in.
func checkPassword(stored, password string) bool {
	parts := strings.Split(stored, "$")
	if len(parts) != 4 || parts[0] != "pbkdf2" {
		_ = hashPassword(password, make([]byte, 16))
		return false
	}
	rounds, err := strconv.Atoi(parts[1])
	salt, err2 := hex.DecodeString(parts[2])
	if err != nil || err2 != nil || rounds < 1 {
		return false
	}
	key, err := pbkdf2.Key(sha256.New, password, salt, rounds, 32)
	if err != nil {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(hex.EncodeToString(key)), []byte(parts[3])) == 1
}

// User is the signed-in person. perms is the platform set for staff and the tenant set
// for a member, resolved on every request.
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
	// While a staff user views as a member (S8) the User is the member; actor is the staff user
	// and imp the running session.
	actor *User
	imp   *impersonation
}

// actorID is the user who really acts: the staff user during an impersonation (audit rows,
// idempotency keys), else the user.
func (u *User) actorID() int64 {
	if u.actor != nil {
		return u.actor.ID
	}
	return u.ID
}

func (u *User) scope() string {
	if u.Kind == "staff" {
		return "staff"
	}
	return "member"
}

// tenantState is what the tenant wrapper knows about the tenant of a route.
type tenantState struct{ Status string }

func (t *tenantState) closed() bool { return t.Status == "cancelled" || t.Status == "pendingDeletion" }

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

func newToken() string {
	b := make([]byte, 32)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

// authenticate finds the session of the request: the cookie is the only credential. A
// deactivated user's session stops working at once because the query joins users.active.
func (s *Server) authenticate(r *http.Request) (*User, error) {
	ck, err := r.Cookie(sessionCookie)
	if err != nil || ck.Value == "" {
		return nil, fail(401, "unauthenticated", "Sign in to continue.")
	}
	var u User
	var expires, seen string
	var impID int64
	hash := tokenHash(ck.Value)
	err = s.store.db.QueryRow(`SELECT u.id,u.kind,COALESCE(u.tenant_id,0),COALESCE(u.staff_role,''),COALESCE(u.role_id,0),u.email,u.name,u.mfa,s.expires_at,s.last_seen_at,COALESCE(s.impersonation_id,0)
FROM sessions s JOIN users u ON u.id=s.user_id WHERE s.token_hash=? AND u.active=1`, hash).
		Scan(&u.ID, &u.Kind, &u.TenantID, &u.StaffRole, &u.RoleID, &u.Email, &u.Name, &u.MFA, &expires, &seen, &impID)
	if err == sql.ErrNoRows {
		return nil, fail(401, "unauthenticated", "Your session has ended. Sign in again.")
	}
	if err != nil {
		return nil, err
	}
	now := s.now()
	if t, e := time.Parse(time.RFC3339, expires); e != nil || !t.After(now) {
		return nil, fail(401, "unauthenticated", "Your session has ended. Sign in again.")
	}
	u.tokenHash = hash
	if u.Kind == "staff" {
		u.perms = setOf(staffPlatform[u.StaffRole])
	} else if u.perms, err = memberPerms(s.store.db, u.RoleID); err != nil {
		return nil, err
	}
	if t, e := time.Parse(time.RFC3339, seen); e != nil || now.Sub(t) >= time.Minute {
		if _, err := s.store.db.Exec(`UPDATE sessions SET last_seen_at=? WHERE token_hash=?`, stamp(now), hash); err != nil {
			return nil, err
		}
		if _, err := s.store.db.Exec(`UPDATE users SET last_seen_at=? WHERE id=?`, stamp(now), u.ID); err != nil {
			return nil, err
		}
	}
	if impID != 0 && u.Kind == "staff" {
		return s.viewAs(r, &u, impID, now)
	}
	return &u, nil
}

// resolveTenant applies the tenant scope (section 2): another tenant is 404 for a member,
// the permission is 403, and a closed tenant is 409 for a member except on routes marked closedOK.
func (c *Ctx) resolveTenant() error {
	id, err := c.pathID("tenant")
	if err != nil {
		return err
	}
	u := c.user
	if u.Kind == "member" && u.TenantID != id {
		return fail(404, "notFound", c.msgNotFound())
	}
	var st tenantState
	err = c.s.store.db.QueryRow(`SELECT status FROM tenants WHERE id=?`, id).Scan(&st.Status)
	if err == sql.ErrNoRows {
		return fail(404, "notFound", c.msgNotFound())
	}
	if err != nil {
		return err
	}
	c.tenantID, c.tenant = id, &st
	if u.Kind == "member" {
		c.tperms = u.perms
	} else {
		c.tperms = setOf(staffTenantPerms(u.StaffRole))
	}
	if !c.tperms[c.rt.permission] {
		return fail(403, "forbidden", c.msgForbidden())
	}
	if u.Kind == "member" && st.closed() && !c.rt.closedOK {
		return fail(409, "tenantClosed", c.say("This organisation is closed.", "Organisasjonen er stengt."))
	}
	return nil
}

// tenantWriteState: a suspended tenant refuses every write outside the Billing group.
func (c *Ctx) tenantWriteState() error {
	if c.tenant.Status == "suspended" && !strings.HasPrefix(c.rt.permission, "billing.") {
		return fail(409, "tenantSuspended", c.say("This organisation is suspended.", "Organisasjonen er suspendert."))
	}
	return nil
}

// require checks a platform permission inside a handler (COMMON 1.6).
func (c *Ctx) require(permission string) error {
	if c.user == nil || c.user.Kind != "staff" || !c.user.perms[permission] {
		return fail(403, "forbidden", c.msgForbidden())
	}
	return nil
}

// requireTenant checks a tenant permission inside a handler of a tenant route.
func (c *Ctx) requireTenant(permission string) error {
	if !c.tperms[permission] {
		return fail(403, "forbidden", c.msgForbidden())
	}
	return nil
}

func (c *Ctx) ip() string { return ipOf(c.r) }

func ipOf(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

type loginBody struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

const (
	throttleLimit  = 5
	throttleWindow = time.Minute
)

// tooMany reports whether the address has used up its wrong passwords inside the window.
func (s *Server) tooMany(email string, now time.Time) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	keep := s.failures[email][:0]
	for _, t := range s.failures[email] {
		if now.Sub(t) < throttleWindow {
			keep = append(keep, t)
		}
	}
	s.failures[email] = keep
	return len(keep) >= throttleLimit
}

func (s *Server) noteFailure(email string, now time.Time) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.failures[email] = append(s.failures[email], now)
}

func (s *Server) clearFailures(email string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.failures, email)
}

// signIn is the one write without an Idempotency-Key: a retry only opens another session.
func signIn(c *Ctx) (any, error) {
	var in loginBody
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	in.Email = strings.ToLower(strings.TrimSpace(in.Email))
	v := fieldErrors{}
	if in.Email == "" {
		v.add("email", c.say("Enter your email address.", "Skriv inn e-postadressen din."))
	}
	if in.Password == "" {
		v.add("password", c.say("Enter your password.", "Skriv inn passordet ditt."))
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	now := c.now()
	if c.s.tooMany(in.Email, now) {
		return nil, fail(429, "tooManyAttempts", c.say("Too many attempts. Wait a minute and try again.", "For mange forsøk. Vent ett minutt og prøv igjen."))
	}
	var u User
	var hash string
	var active int
	err := c.db.QueryRow(`SELECT id,kind,COALESCE(tenant_id,0),COALESCE(staff_role,''),COALESCE(role_id,0),email,name,mfa,password_hash,active FROM users WHERE email=?`, in.Email).
		Scan(&u.ID, &u.Kind, &u.TenantID, &u.StaffRole, &u.RoleID, &u.Email, &u.Name, &u.MFA, &hash, &active)
	found := err == nil
	if err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	if !checkPassword(hash, in.Password) || !found || active != 1 {
		c.s.noteFailure(in.Email, now)
		row := auditRow{Action: "auth.failed", Entity: "user", Summary: "Failed sign-in for " + in.Email, ActorKind: "system", UserName: "System"}
		if found {
			row.UserID, row.UserName, row.EntityID = u.ID, u.Name, u.ID
			row.ActorKind, row.TenantID = actorKindOf(&u), tenantOf(&u)
		}
		if err := c.writeRow(c.db, row); err != nil {
			return nil, err
		}
		return nil, fail(401, "badCredentials", c.say("The email or password is not correct.", "E-postadressen eller passordet er feil."))
	}
	c.s.clearFailures(in.Email)
	return c.openSession(&u, "auth.login", u.Name+" signed in")
}

// openSession stores a new session for u, audits it, sets the cookie and answers like GET
// /api/session. Sign-in and the demo switch both end here.
func (c *Ctx) openSession(up *User, action, summary string) (any, error) {
	u := *up
	tx, err := c.s.store.db.Begin()
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	token, err := c.insertSession(tx, u.ID)
	if err != nil {
		return nil, err
	}
	if err := c.writeRow(tx, auditRow{UserID: u.ID, UserName: u.Name, Action: action, Entity: "user", EntityID: u.ID,
		Summary: summary, ActorKind: actorKindOf(&u), TenantID: tenantOf(&u)}); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	c.setSessionCookie(token)
	if u.Kind == "staff" {
		u.perms = setOf(staffPlatform[u.StaffRole])
	} else if u.perms, err = memberPerms(c.db, u.RoleID); err != nil {
		return nil, err
	}
	return c.s.sessionAnswer(c.db, &u)
}

// insertSession stores a new session of the user inside the caller's transaction and returns
// the token (only its hash is stored). Sign-in and the invitation accept both use it.
func (c *Ctx) insertSession(db DB, userID int64) (string, error) {
	now := c.now()
	token := newToken()
	ua := c.r.UserAgent()
	if len(ua) > 200 {
		ua = ua[:200]
	}
	if _, err := db.Exec(`DELETE FROM sessions WHERE expires_at < ?`, stamp(now)); err != nil {
		return "", err
	}
	if _, err := db.Exec(`INSERT INTO sessions(token_hash,user_id,created_at,expires_at,last_seen_at,ip,user_agent) VALUES(?,?,?,?,?,?,?)`,
		tokenHash(token), userID, stamp(now), stamp(now.Add(sessionLifetime)), stamp(now), c.ip(), ua); err != nil {
		return "", err
	}
	if _, err := db.Exec(`UPDATE users SET last_seen_at=? WHERE id=?`, stamp(now), userID); err != nil {
		return "", err
	}
	return token, nil
}

// setSessionCookie sends the cookie after the transaction that stored the session committed.
func (c *Ctx) setSessionCookie(token string) {
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: int(sessionLifetime / time.Second)}) // relative: Expires from a --clock in the past makes the browser drop the cookie
}

func actorKindOf(u *User) string {
	if u.Kind == "staff" {
		return "staff"
	}
	return "user"
}

func tenantOf(u *User) int64 { return u.TenantID }

func signOut(c *Ctx) (any, error) {
	if c.user.imp != nil {
		if err := c.endImpersonation(c.user.imp, "signedOut"); err != nil {
			return nil, err
		}
	}
	if _, err := c.db.Exec(`DELETE FROM sessions WHERE token_hash=?`, c.user.tokenHash); err != nil {
		return nil, err
	}
	if err := c.audit("auth.logout", "user", c.user.ID, c.user.Name+" signed out", nil); err != nil {
		return nil, err
	}
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, MaxAge: -1})
	return map[string]any{"ok": true}, nil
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
	prefs, err := loadPreferences(db, u.actorID())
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
	if u.Kind == "member" {
		tenantID = u.TenantID
	} else {
		staffRole = u.StaffRole
	}
	out := map[string]any{
		"user": map[string]any{"id": u.ID, "name": u.Name, "email": u.Email, "kind": u.Kind, "staffRole": staffRole,
			"tenantId": tenantID, "roleId": nullable(u.RoleID), "roleName": roleName, "mfa": u.MFA},
		"scope": u.scope(), "tenantId": tenantID, "permissions": u.permissionList(),
		"preferences": prefs, "pollMs": s.pollMs, "demo": s.demo,
	}
	for k, v := range extra {
		out[k] = v
	}
	return out, nil
}

func nullable(id int64) any {
	if id == 0 {
		return nil
	}
	return id
}

func getSession(c *Ctx) (any, error) { return c.s.sessionAnswer(c.db, c.user) }
