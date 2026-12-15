package main

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

// pbkdf2Rounds is the cost of a new hash. Test files lower it; a stored hash carries its
// own rounds, so the cost can change without breaking old hashes.
var pbkdf2Rounds = 100_000

const (
	maxFailures    = 5
	failureWindow  = time.Minute
	sessionSeconds = int(sessionLifetime / time.Second)
)

// hashPassword returns pbkdf2$<rounds>$<salt hex>$<key hex>.
func hashPassword(password string) string {
	salt := make([]byte, 16)
	_, _ = rand.Read(salt)
	return hashWith(password, salt, pbkdf2Rounds)
}

func hashWith(password string, salt []byte, rounds int) string {
	key, err := pbkdf2.Key(sha256.New, password, salt, rounds, 32)
	if err != nil {
		panic(err)
	}
	return "pbkdf2$" + strconv.Itoa(rounds) + "$" + hex.EncodeToString(salt) + "$" + hex.EncodeToString(key)
}

// checkPassword compares in constant time. An empty or malformed stored value never matches.
func checkPassword(password, stored string) bool {
	parts := strings.Split(stored, "$")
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
	return subtle.ConstantTimeCompare([]byte(hashWith(password, salt, rounds)), []byte(stored)) == 1
}

// throttle counts wrong passwords per address (COMMON 1.5); it lives on the Server so each
// test has its own.
type throttle struct {
	mu    sync.Mutex
	times map[string][]time.Time
}

func (t *throttle) recent(email string, now time.Time) []time.Time {
	kept := []time.Time{}
	for _, at := range t.times[email] {
		if now.Sub(at) < failureWindow {
			kept = append(kept, at)
		}
	}
	return kept
}

func (t *throttle) blocked(email string, now time.Time) bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	return len(t.recent(email, now)) >= maxFailures
}

func (t *throttle) add(email string, now time.Time) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.times == nil {
		t.times = map[string][]time.Time{}
	}
	t.times[email] = append(t.recent(email, now), now)
}

func (t *throttle) clear(email string) {
	t.mu.Lock()
	defer t.mu.Unlock()
	delete(t.times, email)
}

func newToken() string {
	b := make([]byte, 32)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

// startSession stores the hash of a new token and sets the cookie. The caller commits.
func (c *Ctx) startSession(tx DB, u *User) error {
	token := newToken()
	expires := c.now().Add(sessionLifetime)
	if _, err := tx.Exec(`DELETE FROM sessions WHERE expires_at <= ?`, c.stamp()); err != nil {
		return err
	}
	if _, err := tx.Exec(`INSERT INTO sessions(token_hash,user_id,created_at,expires_at) VALUES(?,?,?,?)`,
		hashToken(token), u.ID, c.stamp(), expires.UTC().Format(time.RFC3339)); err != nil {
		return err
	}
	if _, err := tx.Exec(`UPDATE users SET last_login_at=? WHERE id=?`, c.stamp(), u.ID); err != nil {
		return err
	}
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: token, Path: "/", HttpOnly: true,
		SameSite: http.SameSiteStrictMode, Expires: expires, MaxAge: sessionSeconds})
	return nil
}

// sessionBody is the answer of every session route: the user, the permissions, whether the
// server runs with --demo, and the stored preferences (null when there are none).
func sessionBody(db DB, u *User, demo bool) map[string]any {
	return map[string]any{"user": u, "permissions": permissionsOf(u), "demo": demo, "preferences": preferencesOf(db, u.ID)}
}

// signIn is the one change that needs no Idempotency-Key: a retry only opens another session.
func signIn(c *Ctx) (any, error) {
	var in struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	in.Email = strings.ToLower(strings.TrimSpace(in.Email))
	v := fieldErrors{}
	if in.Email == "" {
		v.add("email", "Enter your email address.")
	}
	if in.Password == "" {
		v.add("password", "Enter your password.")
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	s := c.srv
	if s.failures.blocked(in.Email, c.now()) {
		return nil, fail(429, "tooManyAttempts", "Too many attempts. Wait a minute and try again.")
	}
	var u User
	var stored string
	err := s.store.db.QueryRow(`SELECT id,email,name,role,password FROM users WHERE email=? AND active=1`, in.Email).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &stored)
	if err == sql.ErrNoRows {
		// An unknown address costs one hash too, so the timing does not show the account.
		checkPassword(in.Password, hashPassword("x"))
		s.failures.add(in.Email, c.now())
		return nil, fail(401, "badCredentials", "The email or password is not correct.")
	}
	if err != nil {
		return nil, err
	}
	if !checkPassword(in.Password, stored) {
		s.failures.add(in.Email, c.now())
		_ = writeAudit(s.store.db, &u, c.now(), "auth.failed", "user", u.ID, "")
		return nil, fail(401, "badCredentials", "The email or password is not correct.")
	}
	s.failures.clear(in.Email)
	tx, err := s.store.db.Begin()
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if err := c.startSession(tx, &u); err != nil {
		return nil, err
	}
	if err := writeAudit(tx, &u, c.now(), "auth.login", "user", u.ID, ""); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return sessionBody(s.store.db, &u, s.demo), nil
}

func clearCookie(c *Ctx) {
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: -1})
}

func signOut(c *Ctx) (any, error) {
	if ck, err := c.r.Cookie(sessionCookie); err == nil {
		if _, err := c.db.Exec(`DELETE FROM sessions WHERE token_hash=?`, hashToken(ck.Value)); err != nil {
			return nil, err
		}
	}
	if err := c.audit("auth.logout", "user", c.user.ID, ""); err != nil {
		return nil, err
	}
	clearCookie(c)
	return map[string]any{"ok": true}, nil
}

func getSession(c *Ctx) (any, error) { return sessionBody(c.db, c.user, c.srv.demo), nil }

// demoUserList answers GET /api/demo-users (registered with --demo only): no passwords.
func demoUserList(c *Ctx) (any, error) {
	items := []map[string]any{}
	for _, d := range demoUsers {
		var active bool
		_ = c.db.QueryRow(`SELECT active FROM users WHERE email=?`, d.Email).Scan(&active)
		items = append(items, map[string]any{"name": d.Name, "email": d.Email, "role": d.Role, "active": active})
	}
	return map[string]any{"items": items}, nil
}

// demoSwitch ends the caller's session and starts one as another demo user, with no password.
func demoSwitch(c *Ctx) (any, error) {
	var in struct {
		Email string `json:"email"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	isDemo := false
	for _, d := range demoUsers {
		isDemo = isDemo || d.Email == email
	}
	var next User
	if isDemo {
		err := c.db.QueryRow(`SELECT id,email,name,role FROM users WHERE email=? AND active=1`, email).Scan(&next.ID, &next.Email, &next.Name, &next.Role)
		if err == sql.ErrNoRows {
			isDemo = false
		} else if err != nil {
			return nil, err
		}
	}
	if !isDemo {
		return nil, fail(404, "notFound", "That is not a demo user.")
	}
	tx, err := c.srv.store.db.Begin()
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	if ck, err := c.r.Cookie(sessionCookie); err == nil {
		if _, err := tx.Exec(`DELETE FROM sessions WHERE token_hash=?`, hashToken(ck.Value)); err != nil {
			return nil, err
		}
	}
	if err := c.startSession(tx, &next); err != nil {
		return nil, err
	}
	if err := writeAudit(tx, c.user, c.now(), "auth.switch", "user", next.ID, next.Email); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return sessionBody(c.srv.store.db, &next, true), nil
}

// health needs no session: it runs SELECT 1 and names the last migration.
func health(c *Ctx) (any, error) {
	var one int
	if err := c.db.QueryRow(`SELECT 1`).Scan(&one); err != nil {
		return nil, err
	}
	return map[string]any{"status": "ok", "app": "ledger", "schema": migrations[len(migrations)-1].version}, nil
}

// currencies and VAT rates the client offers; the server validates against the same lists.
// accountKinds are the five kinds of account, in the order of the chart.
var accountKinds = []string{"asset", "liability", "equity", "revenue", "expense"}

var currencies = []string{"NOK", "EUR", "USD", "SEK", "GBP", "DKK"}
var vatRatesBp = []int{0, 1200, 1500, 2500}

func validCurrency(code string) bool {
	for _, c := range currencies {
		if c == code {
			return true
		}
	}
	return false
}

func meta(c *Ctx) (any, error) {
	type vatRow struct {
		Code      string `json:"code"`
		Name      string `json:"name"`
		NameNb    string `json:"nameNb"`
		RateBp    int    `json:"rateBp"`
		Direction string `json:"direction"`
		Account   string `json:"account"`
		Reverse   string `json:"reverseAccount"`
		Group     string `json:"returnGroup"`
		Active    bool   `json:"active"`
	}
	vrows, err := c.db.Query(`SELECT v.code,v.name,v.name_nb,v.rate_bp,v.direction,COALESCE(a.code,''),COALESCE(r.code,''),v.return_group,v.active
FROM vat_codes v LEFT JOIN accounts a ON a.id=v.account_id LEFT JOIN accounts r ON r.id=v.reverse_account_id ORDER BY CAST(v.code AS INTEGER)`)
	if err != nil {
		return nil, err
	}
	defer vrows.Close()
	codes := []vatRow{}
	for vrows.Next() {
		var v vatRow
		var active int
		if err := vrows.Scan(&v.Code, &v.Name, &v.NameNb, &v.RateBp, &v.Direction, &v.Account, &v.Reverse, &v.Group, &active); err != nil {
			return nil, err
		}
		v.Active = active == 1
		codes = append(codes, v)
	}
	if err := vrows.Err(); err != nil {
		return nil, err
	}
	type chartRow struct {
		ID       int64  `json:"id"`
		Code     string `json:"code"`
		Name     string `json:"name"`
		NameNb   string `json:"nameNb"`
		Kind     string `json:"kind"`
		ParentID *int64 `json:"parentId"`
		Postable bool   `json:"postable"`
		Active   bool   `json:"active"`
		System   bool   `json:"system"`
		VatCode  string `json:"vatCode"`
	}
	arows, err := c.db.Query(`SELECT id,code,name,name_nb,kind,parent_id,postable,active,system_key<>'',vat_code FROM accounts ORDER BY code`)
	if err != nil {
		return nil, err
	}
	defer arows.Close()
	accounts := []chartRow{}
	for arows.Next() {
		var a chartRow
		var postable, active, system int
		if err := arows.Scan(&a.ID, &a.Code, &a.Name, &a.NameNb, &a.Kind, &a.ParentID, &postable, &active, &system, &a.VatCode); err != nil {
			return nil, err
		}
		a.Postable, a.Active, a.System = postable == 1, active == 1, system == 1
		accounts = append(accounts, a)
	}
	if err := arows.Err(); err != nil {
		return nil, err
	}
	return map[string]any{"baseCurrency": "NOK", "currencies": currencies, "vatRatesBp": vatRatesBp,
		"accountKinds": accountKinds, "vatCodes": codes, "roles": roles, "today": c.today, "chart": accounts}, nil
}
