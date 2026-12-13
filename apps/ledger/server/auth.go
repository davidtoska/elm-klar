package main

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"net/http"
	"strings"
	"time"
)

const pbkdf2Rounds = 100_000

func hashPassword(password string, salt []byte) []byte {
	key, err := pbkdf2.Key(sha256.New, password, salt, pbkdf2Rounds, 32)
	if err != nil {
		panic(err)
	}
	return key
}

func newSalt() []byte {
	salt := make([]byte, 16)
	_, _ = rand.Read(salt)
	return salt
}

// login checks email and password, opens a session and sets the cookie. It is the only
// write that needs no Idempotency-Key: a retry only opens another session.
func (s *Server) login(w http.ResponseWriter, r *http.Request) {
	if !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json") {
		writeProblem(w, fail(415, "unsupportedMedia", "Send the request as application/json."))
		return
	}
	var in struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	c := &Ctx{w: w, r: r}
	if err := c.decode(&in); err != nil {
		writeProblem(w, err)
		return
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
		writeProblem(w, err)
		return
	}
	var u User
	var salt, hash []byte
	err := s.store.db.QueryRow(`SELECT id,email,name,role,salt,hash FROM users WHERE email=? AND active=1`, in.Email).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &salt, &hash)
	if err == sql.ErrNoRows {
		// Spend the same time as a real check so the response does not reveal the account.
		hashPassword(in.Password, make([]byte, 16))
		writeProblem(w, fail(401, "badCredentials", "The email or password is not correct."))
		return
	}
	if err != nil {
		writeProblem(w, err)
		return
	}
	if subtle.ConstantTimeCompare(hashPassword(in.Password, salt), hash) != 1 {
		_ = writeAudit(s.store.db, &u, "auth.failed", "user", u.ID, "")
		writeProblem(w, fail(401, "badCredentials", "The email or password is not correct."))
		return
	}
	token := newToken()
	expires := time.Now().Add(sessionLifetime)
	tx, err := s.store.db.Begin()
	if err != nil {
		writeProblem(w, err)
		return
	}
	defer func() { _ = tx.Rollback() }()
	if _, err := tx.Exec(`DELETE FROM sessions WHERE expires < ?`, now()); err != nil {
		writeProblem(w, err)
		return
	}
	if _, err := tx.Exec(`INSERT INTO sessions(token,user_id,expires) VALUES(?,?,?)`, token, u.ID, expires.UTC().Format(time.RFC3339)); err != nil {
		writeProblem(w, err)
		return
	}
	if err := writeAudit(tx, &u, "auth.login", "user", u.ID, ""); err != nil {
		writeProblem(w, err)
		return
	}
	if err := tx.Commit(); err != nil {
		writeProblem(w, err)
		return
	}
	http.SetCookie(w, &http.Cookie{Name: sessionCookie, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, Expires: expires})
	writeJSON(w, 200, map[string]any{"user": u, "permissions": permissionsOf(&u)})
}

func logout(c *Ctx) (any, error) {
	if ck, err := c.r.Cookie(sessionCookie); err == nil {
		if _, err := c.db.Exec(`DELETE FROM sessions WHERE token=?`, ck.Value); err != nil {
			return nil, err
		}
	}
	if err := c.audit("auth.logout", "user", c.user.ID, ""); err != nil {
		return nil, err
	}
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, MaxAge: -1})
	return map[string]any{"ok": true}, nil
}

func permissionsOf(u *User) []string {
	out := []string{}
	for _, p := range []string{"read", "post", "approve", "audit"} {
		if u.can(p) {
			out = append(out, p)
		}
	}
	return out
}

func me(c *Ctx) (any, error) {
	return map[string]any{"user": c.user, "permissions": permissionsOf(c.user)}, nil
}

// currencies and VAT rates the client offers; the server validates against the same lists.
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
	return map[string]any{"baseCurrency": "NOK", "currencies": currencies, "vatRatesBp": vatRatesBp,
		"accountKinds": []string{"asset", "liability", "equity", "revenue", "expense"}}, nil
}
