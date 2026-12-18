package klar

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	sessionLifetime    = 12 * time.Hour
	failuresAllowed    = 5 // wrong passwords for one address inside a minute
	ipFailuresAllowed  = 20
	maxThrottleEntries = 4096
)

// PasswordRounds is the work HashPassword puts into a new hash (PBKDF2 with SHA-256). A
// stored hash carries its own count, so raising this never locks anyone out. Lower it only
// in tests, where hashing hundreds of seeded users would take minutes.
var PasswordRounds = 600_000

// HashPassword returns the text to store for a password. It holds a random salt, so two
// calls with the same password give different texts; compare with CheckPassword.
func HashPassword(password string) string {
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		panic(err)
	}
	return hashWith(password, salt, PasswordRounds)
}

func hashWith(password string, salt []byte, rounds int) string {
	key, err := pbkdf2.Key(sha256.New, password, salt, rounds, 32)
	if err != nil {
		panic(err)
	}
	return fmt.Sprintf("pbkdf2$%d$%s$%s", rounds, hex.EncodeToString(salt), hex.EncodeToString(key))
}

// CheckPassword tells whether the password is the one the hash was made from. An empty or
// unreadable hash never matches.
func CheckPassword(password, hash string) bool {
	parts := strings.Split(hash, "$")
	if len(parts) != 4 || parts[0] != "pbkdf2" {
		return false
	}
	rounds, err := strconv.Atoi(parts[1])
	if err != nil || rounds < 1 {
		return false
	}
	salt, err := hex.DecodeString(parts[2])
	if err != nil {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(hashWith(password, salt, rounds)), []byte(hash)) == 1
}

// decoyHash is a hash no password matches, made once for the current PasswordRounds.
var decoy struct {
	sync.Mutex
	rounds int
	hash   string
}

func decoyHash() string {
	decoy.Lock()
	defer decoy.Unlock()
	if decoy.rounds != PasswordRounds {
		decoy.rounds, decoy.hash = PasswordRounds, HashPassword(newToken())
	}
	return decoy.hash
}

// EndSessions signs a user out everywhere: call it when a password changes or an account
// is closed.
func EndSessions(db DB, userID int64) error {
	_, err := db.Exec(`DELETE FROM klar_sessions WHERE user_id=?`, userID)
	return err
}

// The cookie holds a random token; the database holds only its hash, so a copy of the
// database cannot be used to sign in.
func newToken() string {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b)
}

func hashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

func (a *App[U]) cookieName() string { return a.cfg.Name + "_session" }

func (c *Ctx[U]) setCookie(value string, maxAge int) {
	http.SetCookie(c.W, &http.Cookie{
		Name: c.app.cookieName(), Value: value, Path: "/", MaxAge: maxAge,
		HttpOnly: true, SameSite: http.SameSiteStrictMode, Secure: c.app.cfg.CookieSecure || c.R.TLS != nil,
	})
}

// headerToken reads "Authorization: Bearer <token>" or "Token <token>". ok is true for
// either scheme, even with no token after it ("Token" alone is a token of ""), so such a
// header decides alone and a wrong or empty token there is a 401 even beside a cookie.
// Any other Authorization header is not the package's: ok is false.
func headerToken(r *http.Request) (token string, ok bool) {
	v := strings.TrimSpace(r.Header.Get("Authorization"))
	scheme, rest := v, ""
	if i := strings.IndexAny(v, " \t"); i >= 0 {
		scheme, rest = v[:i], v[i+1:]
	}
	if strings.EqualFold(scheme, "Bearer") || strings.EqualFold(scheme, "Token") {
		return strings.TrimSpace(rest), true
	}
	return "", false
}

func (a *App[U]) cookieToken(r *http.Request) string {
	if cookie, err := r.Cookie(a.cookieName()); err == nil {
		return cookie.Value
	}
	return ""
}

// requestToken is the session token the request carries: with Config.SessionHeader the
// Authorization header's when it has one of the package's schemes, else the cookie's.
func (a *App[U]) requestToken(r *http.Request) (token string, byHeader bool) {
	if token, ok := headerToken(r); ok && a.cfg.SessionHeader {
		return token, true
	}
	return a.cookieToken(r), false
}

// SessionToken is the token of the request's session: the one it came with, or the one
// SignIn made in this request; "" when there is none, and on a Public route until SignIn.
// It is only for a client that is not a browser (the RealWorld spec answers it as
// user.token), which sends it back as "Authorization: Token <token>" to an application
// with Config.SessionHeader. Never answer it from Config.Session or from any route the
// application's own page reads: that hands page scripts the HttpOnly cookie's secret.
func (c *Ctx[U]) SessionToken() string { return c.token }

// authenticate resolves the session token (header or cookie) to the user, or answers 401.
func (a *App[U]) authenticate(c *Ctx[U]) error {
	if a.cfg.Authenticate != nil {
		u, uid, err := a.cfg.Authenticate(c.R)
		if errors.Is(err, sql.ErrNoRows) {
			return c.Fail(401, "unauthenticated", "Sign in to continue.", "Logg inn for å fortsette.")
		}
		if err != nil {
			return err
		}
		_, hasHeader := headerToken(c.R)
		c.User, c.userID, c.signedIn, c.byHeader = u, uid, true, a.cfg.SessionHeader && hasHeader
		return nil
	}
	token, byHeader := a.requestToken(c.R)
	if token == "" {
		return c.Fail(401, "unauthenticated", "Sign in to continue.", "Logg inn for å fortsette.")
	}
	ended := c.Fail(401, "unauthenticated", "Your session has ended. Sign in again.", "Økten er avsluttet. Logg inn på nytt.")
	var id int64
	var created, expires, seen string
	var second sql.NullString
	err := a.db.QueryRow(`SELECT user_id,created_at,expires_at,COALESCE(last_seen_at,created_at),second_factor_at FROM klar_sessions WHERE token_hash=?`,
		hashToken(token)).Scan(&id, &created, &expires, &seen, &second)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && expires <= stamp(c.Now())) {
		return ended
	}
	if err != nil {
		return err
	}
	u, err := a.cfg.LoadUser(a.db, id)
	if errors.Is(err, sql.ErrNoRows) {
		return ended
	}
	if err != nil {
		return err
	}
	c.User, c.userID, c.signedIn, c.token, c.byHeader = u, id, true, token, byHeader
	c.session = Session{Started: moment(created), LastSeen: moment(seen), Address: remoteHost(c.R), SecondFactor: moment(second.String)}
	return a.checkSession(c)
}

// authenticateIfAny is authenticate for an Anyone route: no session, an ended one, a wrong
// token, or a tenant that Config.Tenant refuses leaves the request anonymous instead of
// refusing it. Only a real fault (the database, LoadUser, a wrong answer from Config.Tenant)
// fails.
func (a *App[U]) authenticateIfAny(c *Ctx[U]) error {
	if a.cfg.Authenticate == nil {
		if token, _ := a.requestToken(c.R); token == "" {
			return nil
		}
	}
	err := a.authenticate(c)
	if err == nil {
		if err = c.resolveTenant(); err == nil {
			return nil
		}
	}
	var p *Problem
	if !errors.Is(err, sql.ErrNoRows) && !errors.As(err, &p) {
		return err
	}
	var nobody U
	c.User, c.userID, c.signedIn, c.token, c.byHeader, c.tenant, c.tenanted = nobody, 0, false, "", false, 0, false
	c.session = Session{}
	return nil
}

// SignIn makes the request, and the browser from now on, act as another user: the session
// the request came with (by header, cookie or both) ends and a new one begins (a client
// without cookies reads the new one from SessionToken). It is for a route of the application
// that switches user without a password, such as a demo switch; the password sign-in is
// POST /api/session. With Config.Tenant the request then acts in the new user's tenant;
// sql.ErrNoRows (from LoadUser, Config.SessionPolicy or Config.Tenant) means the user may
// not sign in, and no session is made; a Problem from Config.SessionPolicy refuses it too.
// On an Anyone change, each live session it ends gets the audit row auth.logout.
func (c *Ctx[U]) SignIn(userID int64) error {
	if c.system != "" {
		return errors.New("klar: SignIn in a Run; a job has no session")
	}
	u, err := c.app.cfg.LoadUser(c.DB, userID)
	if err != nil {
		return err
	}
	// The new user's tenant (Config.Tenant) holds for the rest of the request: its audit
	// rows and the Session answer. It is settled first, so a refusal makes no session.
	// Config.SessionPolicy is asked first, of the session about to be made.
	now := c.Now()
	oldUser, oldID, oldIn, oldTenant, oldTenanted, oldSession := c.User, c.userID, c.signedIn, c.tenant, c.tenanted, c.session
	c.User, c.userID, c.signedIn, c.tenant, c.tenanted = u, userID, true, 0, false
	c.session = Session{Started: moment(stamp(now)), LastSeen: moment(stamp(now)), Address: remoteHost(c.R)}
	if c.app.cfg.SessionPolicy != nil {
		err = c.app.cfg.SessionPolicy(c)
		c.policyRefused = err != nil
	}
	if err == nil {
		err = c.resolveTenant()
	}
	if err != nil {
		c.User, c.userID, c.signedIn, c.tenant, c.tenanted, c.session = oldUser, oldID, oldIn, oldTenant, oldTenanted, oldSession
		return err
	}
	ended, err := c.endSession()
	if err != nil {
		return err
	}
	if err = c.auditEnded(ended, oldTenant); err != nil {
		return err
	}
	if _, err = c.DB.Exec(`DELETE FROM klar_sessions WHERE expires_at<=?`, stamp(now)); err != nil {
		return err
	}
	token := newToken()
	if _, err = c.DB.Exec(`INSERT INTO klar_sessions(token_hash,user_id,created_at,expires_at,last_seen_at,address) VALUES(?,?,?,?,?,?)`,
		hashToken(token), userID, stamp(now), stamp(now.Add(sessionLifetime)), stamp(now), c.session.Address); err != nil {
		return err
	}
	c.setCookie(token, int(sessionLifetime.Seconds()))
	c.token = token
	return nil
}

// endSession ends every session the request carries: the header's and the cookie's, so
// neither stays usable after a sign-out. It returns the users whose live sessions ended.
func (c *Ctx[U]) endSession() ([]int64, error) {
	header, _ := headerToken(c.R)
	if !c.app.cfg.SessionHeader {
		header = ""
	}
	var ended []int64
	for _, token := range []string{header, c.app.cookieToken(c.R)} {
		if token == "" {
			continue
		}
		var id int64
		var expires string
		err := c.DB.QueryRow(`DELETE FROM klar_sessions WHERE token_hash=? RETURNING user_id,expires_at`, hashToken(token)).Scan(&id, &expires)
		if errors.Is(err, sql.ErrNoRows) {
			continue
		}
		if err != nil {
			return nil, err
		}
		if expires > stamp(c.Now()) {
			ended = append(ended, id)
		}
	}
	return ended, nil
}

// auditEnded writes auth.logout for each user whose session an Anyone change ended
// without reading it (no session was read, or SignIn replaced it), so no session ends
// without a trace.
func (c *Ctx[U]) auditEnded(ended []int64, tenant int64) error {
	if !c.anyone || !c.changing {
		return nil
	}
	var t any
	if tenant != 0 {
		t = tenant
	}
	seen := map[int64]bool{}
	for _, id := range ended {
		if seen[id] {
			continue
		}
		seen[id] = true
		name := ""
		if u, err := c.app.cfg.LoadUser(c.DB, id); err == nil {
			name = u.AuditName()
		} else if !errors.Is(err, sql.ErrNoRows) {
			return err
		}
		c.audited = true
		if err := writeAudit(c.DB, c.Now(), id, name, t, "auth.logout", "user", id, name+" signed out", nil, c.key); err != nil {
			return err
		}
	}
	return nil
}

// signIn is POST /api/session. It takes no Idempotency-Key: repeating it only makes
// another session.
func (a *App[U]) signIn(c *Ctx[U]) (any, error) {
	var in struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	f := c.Fields()
	if email == "" {
		f.Add("email", "Enter an email address.", "Skriv inn en e-postadresse.")
	}
	if in.Password == "" {
		f.Add("password", "Enter a password.", "Skriv inn et passord.")
	}
	if err := f.Err(); err != nil {
		return nil, err
	}
	if a.tooManyFailures(email, remoteHost(c.R), c.Now()) {
		return nil, c.Fail(429, "tooManyAttempts", "Too many attempts. Wait a minute and try again.", "For mange forsøk. Vent ett minutt og prøv igjen.")
	}
	id, hash, err := a.cfg.Credentials(c.DB, email)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	known := err == nil
	if !known {
		// An unknown address costs one check too, so timing does not show whether it exists.
		hash = decoyHash()
	}
	ip := remoteHost(c.R)
	if !CheckPassword(in.Password, hash) || !known {
		a.recordFailure(email, ip, c.Now())
		_ = writeAudit(c.DB, c.Now(), nil, "", nil, "auth.failed", "user", 0, "Failed sign-in for "+email, nil, "")
		return nil, c.Fail(401, "badCredentials", "The email or password is wrong.", "E-posten eller passordet er feil.")
	}
	if err = c.SignIn(id); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			// The account or its tenant may not sign in: the same answer and row as a
			// wrong password, so the answer does not tell that the password was right.
			a.recordFailure(email, ip, c.Now())
			_ = writeAudit(c.DB, c.Now(), nil, "", nil, "auth.failed", "user", 0, "Failed sign-in for "+email, nil, "")
			return nil, c.Fail(401, "badCredentials", "The email or password is wrong.", "E-posten eller passordet er feil.")
		}
		var p *Problem
		if c.policyRefused && errors.As(err, &p) {
			// Config.SessionPolicy refused the session (an address outside the allow-list):
			// a failure like a wrong password, with the policy's code in the trail.
			a.recordFailure(email, ip, c.Now())
			_ = writeAudit(c.DB, c.Now(), nil, "", nil, "auth.failed", "user", 0, "Failed sign-in for "+email+": "+p.Code, map[string]string{"code": p.Code}, "")
		}
		return nil, err
	}
	_ = c.Audit("auth.login", "user", id, c.User.AuditName()+" signed in", nil)
	return a.cfg.Session(c)
}

// SignOut ends the request's session, as DELETE /api/session does, for an application's
// own sign-out route (one with another path or answer): the session the request came with
// (by header, cookie or both) ends, the cookie is cleared, and the audit row auth.logout
// is written. The user's other sessions go on; to end those too, call EndSessions. On an
// Anyone change that read no session, each live session it ends gets auth.logout too.
// Only on a change route (not a GET or a Query): the session ends with the change's
// transaction, and a replay of the change answers 401, since its session has ended.
//
// Call it last, after everything that may still refuse the change: the cookie is cleared
// at once (as SignIn sets it at once), so a refusal after SignOut rolls the session back
// in the database while the browser has dropped its cookie. A user whom Config.Tenant
// refuses (a closed or deleted tenant) never reaches the application's route; only the
// package's DELETE /api/session goes on outside the tenant, so the client falls back to
// that one when its own route answers 404.
//
//	app.Route("DELETE /api/v1/session", klar.SignedIn, func(c *klar.Ctx[*User]) (any, error) {
//		return map[string]bool{"signedOut": true}, c.SignOut()
//	})
func (c *Ctx[U]) SignOut() error {
	if c.system != "" {
		return errors.New("klar: SignOut in a Run; a job has no session")
	}
	if !c.changing {
		return errors.New("klar: SignOut is only for a change; " + c.R.Method + " " + c.R.URL.Path + " is not one")
	}
	ended, err := c.endSession()
	if err != nil {
		return err
	}
	c.setCookie("", -1)
	c.token = ""
	if !c.signedIn {
		return c.auditEnded(ended, 0) // an Anyone change that read no session
	}
	return c.Audit("auth.logout", "user", c.userID, c.User.AuditName()+" signed out", nil)
}

// signOut is DELETE /api/session.
func (a *App[U]) signOut(c *Ctx[U]) (any, error) {
	c.Status = http.StatusNoContent
	return nil, c.SignOut()
}

// The throttle runs on Config.Now, so a test can step past its minute. A moment before the
// last failure (a clock set back) counts as inside the minute.
func (a *App[U]) tooManyFailures(email, ip string, now time.Time) bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	if throttleTooMany(a.failures, email, failuresAllowed, now) {
		return true
	}
	if ip != "" && throttleTooMany(a.ipFailures, ip, ipFailuresAllowed, now) {
		return true
	}
	return false
}

func (a *App[U]) recordFailure(email, ip string, now time.Time) {
	a.mu.Lock()
	defer a.mu.Unlock()
	throttleRecord(a.failures, email, maxThrottleEntries, now)
	if ip != "" {
		throttleRecord(a.ipFailures, ip, maxThrottleEntries, now)
	}
}

func throttleTooMany(m map[string][]time.Time, key string, limit int, now time.Time) bool {
	cut := now.Add(-time.Minute)
	recent := m[key][:0]
	for _, t := range m[key] {
		if t.After(cut) {
			recent = append(recent, t)
		}
	}
	if len(recent) == 0 {
		delete(m, key)
	} else {
		m[key] = recent
	}
	return len(recent) >= limit
}

func throttleRecord(m map[string][]time.Time, key string, maxEntries int, now time.Time) {
	if _, exists := m[key]; !exists && len(m) >= maxEntries {
		cut := now.Add(-time.Minute)
		var oldestKey string
		var oldestAt time.Time
		for k, at := range m {
			if len(at) == 0 || !at[len(at)-1].After(cut) {
				delete(m, k)
				continue
			}
			last := at[len(at)-1]
			if oldestKey == "" || last.Before(oldestAt) {
				oldestKey = k
				oldestAt = last
			}
		}
		if len(m) >= maxEntries && oldestKey != "" {
			delete(m, oldestKey)
		}
	}
	m[key] = append(m[key], now)
}

// Session is what the package knows of the request's session, for Config.SessionPolicy and
// for Config.Session (the answer may say a second factor is still due). Ctx.Session gives
// it; it is the zero Session when the request has none (a Public route, an Anyone route
// without one).
type Session struct {
	// Started is when the session was made (the sign-in). Every session ends twelve hours
	// after it at the latest, whatever the policy says.
	Started time.Time
	// LastSeen is when the session was last used before this request, to the minute
	// (Started for its first). It moves on each request only while Config.SessionPolicy
	// is set.
	LastSeen time.Time
	// Address is the client address of this request: the host of its RemoteAddr, without
	// the port ("203.0.113.7", "2001:db8::1"), so an allow-list compares it as it is. The
	// package reads no forwarding header: a proxy in front must pass the client's own
	// address as RemoteAddr. It is what the package records in klar_sessions.address with
	// the use.
	Address string
	// SecondFactor is when Ctx.ConfirmSecondFactor ran on the session; zero until then.
	SecondFactor time.Time
}

// Session is the request's session as the package keeps it (see Session); after SignIn,
// the new one.
func (c *Ctx[U]) Session() Session { return c.session }

// ConfirmSecondFactor notes on the request's session that its second factor (a code the
// application checked) is done: from now on Ctx.Session().SecondFactor is this moment, and
// Config.SessionPolicy stops asking for it. Only on a change route (not a GET or a Query),
// as SignOut: it holds only when the change does, and a refused change confirms nothing.
// Outside a change, or without a session, it is a mistake of the program (an error, so a
// 500).
func (c *Ctx[U]) ConfirmSecondFactor() error {
	if !c.changing {
		return errors.New("klar: ConfirmSecondFactor is only for a change; " + c.R.Method + " " + c.R.URL.Path + " is not one")
	}
	if c.token == "" {
		return errors.New("klar: ConfirmSecondFactor on " + c.R.Method + " " + c.R.URL.Path + ", which has no session")
	}
	now := c.Now()
	if _, err := c.DB.Exec(`UPDATE klar_sessions SET second_factor_at=? WHERE token_hash=?`, stamp(now), hashToken(c.token)); err != nil {
		return err
	}
	c.session.SecondFactor = moment(stamp(now))
	return nil
}

// moment reads a stored moment; zero for NULL or text that is none.
func moment(s string) time.Time {
	t, err := time.Parse(time.RFC3339, s)
	if err != nil {
		return time.Time{}
	}
	return t
}

// remoteHost is the client address of the request: the host of RemoteAddr.
func remoteHost(r *http.Request) string {
	if host, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
		return host
	}
	return r.RemoteAddr
}

// checkSession runs Config.SessionPolicy on the session authenticate read. nil lets the
// request go on and notes its use (LastSeen, Address); sql.ErrNoRows ends the session (the
// row is deleted, the cookie cleared) with the 401 of an ended one; a Problem is the
// answer and keeps the session, except on DELETE /api/session, which always goes on.
func (a *App[U]) checkSession(c *Ctx[U]) error {
	if a.cfg.SessionPolicy == nil {
		return nil
	}
	err := a.cfg.SessionPolicy(c)
	if errors.Is(err, sql.ErrNoRows) {
		if _, err = a.db.Exec(`DELETE FROM klar_sessions WHERE token_hash=?`, hashToken(c.token)); err != nil {
			return err
		}
		if !c.byHeader {
			c.setCookie("", -1)
		}
		return c.Fail(401, "unauthenticated", "Your session has ended. Sign in again.", "Økten er avsluttet. Logg inn på nytt.")
	}
	if err != nil {
		var p *Problem
		if errors.As(err, &p) && c.R.Pattern == "DELETE /api/session" {
			return nil // signing out always works
		}
		return err
	}
	// At most one write a minute per session: LastSeen is to the minute, and the stored
	// address is that of the last use written.
	if now := c.Now(); now.Sub(c.session.LastSeen) >= time.Minute {
		_, err = a.db.Exec(`UPDATE klar_sessions SET last_seen_at=?,address=? WHERE token_hash=?`, stamp(now), c.session.Address, hashToken(c.token))
	}
	return err
}
