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
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	sessionLifetime = 12 * time.Hour
	failuresAllowed = 5 // wrong passwords for one address inside a minute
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
		HttpOnly: true, SameSite: http.SameSiteStrictMode, Secure: c.R.TLS != nil,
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
func (a *App[U]) requestToken(r *http.Request) string {
	if token, ok := headerToken(r); ok && a.cfg.SessionHeader {
		return token
	}
	return a.cookieToken(r)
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
	token := a.requestToken(c.R)
	if token == "" {
		return c.Fail(401, "unauthenticated", "Sign in to continue.", "Logg inn for å fortsette.")
	}
	ended := c.Fail(401, "unauthenticated", "Your session has ended. Sign in again.", "Økten er avsluttet. Logg inn på nytt.")
	var id int64
	var expires string
	err := a.db.QueryRow(`SELECT user_id,expires_at FROM klar_sessions WHERE token_hash=?`, hashToken(token)).Scan(&id, &expires)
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
	c.User, c.userID, c.signedIn, c.token = u, id, true, token
	return nil
}

// SignIn makes the request, and the browser from now on, act as another user: the session
// the request came with (by header, cookie or both) ends and a new one begins (a client
// without cookies reads the new one from SessionToken). It is for a route of the application
// that switches user without a password, such as a demo switch; the password sign-in is
// POST /api/session. With Config.Tenant the request then acts in the new user's tenant;
// sql.ErrNoRows (from LoadUser or Config.Tenant) means the user may not sign in, and no
// session is made.
func (c *Ctx[U]) SignIn(userID int64) error {
	u, err := c.app.cfg.LoadUser(c.DB, userID)
	if err != nil {
		return err
	}
	// The new user's tenant (Config.Tenant) holds for the rest of the request: its audit
	// rows and the Session answer. It is settled first, so a refusal makes no session.
	oldUser, oldID, oldIn, oldTenant, oldTenanted := c.User, c.userID, c.signedIn, c.tenant, c.tenanted
	c.User, c.userID, c.signedIn, c.tenant, c.tenanted = u, userID, true, 0, false
	if err = c.resolveTenant(); err != nil {
		c.User, c.userID, c.signedIn, c.tenant, c.tenanted = oldUser, oldID, oldIn, oldTenant, oldTenanted
		return err
	}
	if err = c.endSession(); err != nil {
		return err
	}
	now := c.Now()
	if _, err = c.DB.Exec(`DELETE FROM klar_sessions WHERE expires_at<=?`, stamp(now)); err != nil {
		return err
	}
	token := newToken()
	if _, err = c.DB.Exec(`INSERT INTO klar_sessions(token_hash,user_id,created_at,expires_at) VALUES(?,?,?,?)`,
		hashToken(token), userID, stamp(now), stamp(now.Add(sessionLifetime))); err != nil {
		return err
	}
	c.setCookie(token, int(sessionLifetime.Seconds()))
	c.token = token
	return nil
}

// endSession ends every session the request carries: the header's and the cookie's, so
// neither stays usable after a sign-out.
func (c *Ctx[U]) endSession() error {
	header, _ := headerToken(c.R)
	if !c.app.cfg.SessionHeader {
		header = ""
	}
	for _, token := range []string{header, c.app.cookieToken(c.R)} {
		if token == "" {
			continue
		}
		if _, err := c.DB.Exec(`DELETE FROM klar_sessions WHERE token_hash=?`, hashToken(token)); err != nil {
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
	if a.tooManyFailures(email, c.Now()) {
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
	if !CheckPassword(in.Password, hash) || !known {
		a.recordFailure(email, c.Now())
		_ = writeAudit(c.DB, c.Now(), nil, "", nil, "auth.failed", "user", 0, "Failed sign-in for "+email, nil, "")
		return nil, c.Fail(401, "badCredentials", "The email or password is wrong.", "E-posten eller passordet er feil.")
	}
	if err = c.SignIn(id); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			// The account or its tenant may not sign in: the same answer and row as a
			// wrong password, so the answer does not tell that the password was right.
			a.recordFailure(email, c.Now())
			_ = writeAudit(c.DB, c.Now(), nil, "", nil, "auth.failed", "user", 0, "Failed sign-in for "+email, nil, "")
			return nil, c.Fail(401, "badCredentials", "The email or password is wrong.", "E-posten eller passordet er feil.")
		}
		return nil, err
	}
	_ = c.Audit("auth.login", "user", id, c.User.AuditName()+" signed in", nil)
	return a.cfg.Session(c)
}

// SignOut ends the request's session, as DELETE /api/session does, for an application's
// own sign-out route (one with another path or answer): the session the request came with
// (by header, cookie or both) ends, the cookie is cleared, and the audit row auth.logout
// is written. The user's other sessions go on; to end those too, call EndSessions. Only on
// a change route (not a GET or a Query): the session ends with the change's transaction,
// and a replay of the change answers 401, since its session has ended.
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
	if c.key == "" {
		return errors.New("klar: SignOut is only for a change; " + c.R.Method + " " + c.R.URL.Path + " is not one")
	}
	if err := c.endSession(); err != nil {
		return err
	}
	c.setCookie("", -1)
	c.token = ""
	return c.Audit("auth.logout", "user", c.userID, c.User.AuditName()+" signed out", nil)
}

// signOut is DELETE /api/session.
func (a *App[U]) signOut(c *Ctx[U]) (any, error) {
	c.Status = http.StatusNoContent
	return nil, c.SignOut()
}

// The throttle runs on Config.Now, so a test can step past its minute. A moment before the
// last failure (a clock set back) counts as inside the minute.
func (a *App[U]) tooManyFailures(email string, now time.Time) bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	cut := now.Add(-time.Minute)
	recent := a.failures[email][:0]
	for _, t := range a.failures[email] {
		if t.After(cut) {
			recent = append(recent, t)
		}
	}
	if len(recent) == 0 {
		delete(a.failures, email)
	} else {
		a.failures[email] = recent
	}
	return len(recent) >= failuresAllowed
}

func (a *App[U]) recordFailure(email string, now time.Time) {
	a.mu.Lock()
	defer a.mu.Unlock()
	// Made-up addresses must not fill the memory: past a bound, forget the old ones.
	if len(a.failures) >= 10_000 {
		for e, at := range a.failures {
			if now.Sub(at[len(at)-1]) > time.Minute {
				delete(a.failures, e)
			}
		}
	}
	a.failures[email] = append(a.failures[email], now)
}
