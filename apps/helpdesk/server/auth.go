package main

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
	"strings"
	"time"
)

const sessionCookie = "hd_session"

// hashIterations is the PBKDF2 cost; test files lower it so sign-ins are quick.
var hashIterations = 20000

// User is the signed-in staff member as the API shows it. The hash never leaves the store.
type User struct {
	ID       int64  `json:"id"`
	Email    string `json:"email"`
	Name     string `json:"name"`
	Role     string `json:"role"`
	Active   bool   `json:"active"`
	Language string `json:"language"`
	Theme    string `json:"theme"`
}

func rank(role string) int {
	switch role {
	case "agent":
		return 1
	case "lead":
		return 2
	case "admin":
		return 3
	}
	return 0
}

// ---- passwords and sessions ----

func hashPassword(password string) (string, error) {
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		return "", err
	}
	return hashWith(password, salt)
}

func hashWith(password string, salt []byte) (string, error) {
	sum, err := pbkdf2.Key(sha256.New, password, salt, hashIterations, 32)
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("pbkdf2-sha256$%d$%s$%s", hashIterations, hex.EncodeToString(salt), hex.EncodeToString(sum)), nil
}

func checkPassword(stored, password string) bool {
	parts := strings.Split(stored, "$")
	if len(parts) != 4 {
		return false
	}
	salt, err := hex.DecodeString(parts[2])
	if err != nil {
		return false
	}
	again, err := hashWith(password, salt)
	return err == nil && subtle.ConstantTimeCompare([]byte(again), []byte(stored)) == 1
}

func newToken() string {
	b := make([]byte, 32)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func (s *Server) authenticate(r *http.Request) (*User, error) {
	ck, err := r.Cookie(sessionCookie)
	if err != nil || ck.Value == "" {
		return nil, nil
	}
	var u User
	var active int
	err = s.db.QueryRow(`SELECT u.id,u.email,u.name,u.role,u.active,u.language,u.theme FROM sessions s JOIN users u ON u.id=s.user_id WHERE s.token=? AND s.expires>? AND u.active=1`,
		ck.Value, s.now().Format(timeLayout)).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &active, &u.Language, &u.Theme)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	u.Active = active == 1
	return &u, nil
}

type credentials struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

func signIn(c *Ctx) (any, error) {
	var in credentials
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	f := map[string]string{}
	if email == "" {
		f["email"] = "Enter your email address."
	}
	if in.Password == "" {
		f["password"] = "Enter your password."
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	var recent int
	_ = c.db.QueryRow(`SELECT COUNT(*) FROM audit WHERE action='session.failed' AND detail=? AND at>?`, email, c.now.Add(-10*time.Minute).Format(timeLayout)).Scan(&recent)
	if recent >= 5 {
		return nil, fail(429, "tooManyAttempts", "Too many failed sign-ins. Wait ten minutes and try again.")
	}
	var u User
	var hash string
	var active int
	err := c.db.QueryRow(`SELECT id,email,name,role,active,language,theme,password_hash FROM users WHERE email=?`, email).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &active, &u.Language, &u.Theme, &hash)
	if errors.Is(err, sql.ErrNoRows) {
		hash = "pbkdf2-sha256$1$00$00" // keep the time of a failure alike
	} else if err != nil {
		return nil, err
	}
	if !checkPassword(hash, in.Password) || active != 1 || u.ID == 0 {
		// The transaction rolls back on an error, so the failure is recorded on its own.
		c.onFailure = func(db DB) error {
			_, err := db.Exec(`INSERT INTO audit(at,actor_id,actor_name,action,entity,entity_id,detail) VALUES(?,?,?,?,?,?,?)`,
				c.now.Format(timeLayout), nil, "anonymous", "session.failed", "session", 0, email)
			return err
		}
		return nil, fail(401, "invalidCredentials", "The email or password is not right.")
	}
	u.Active = true
	token := newToken()
	if _, err = c.db.Exec(`INSERT INTO sessions(token,user_id,created_at,expires) VALUES(?,?,?,?)`, token, u.ID, c.now.Format(timeLayout), c.now.Add(12*time.Hour).Format(timeLayout)); err != nil {
		return nil, err
	}
	c.user = &u
	if err = c.audit("session.create", "session", u.ID, ""); err != nil {
		return nil, err
	}
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: token, Path: "/", HttpOnly: true, SameSite: http.SameSiteLaxMode, MaxAge: 12 * 3600})
	return map[string]any{"user": u}, nil
}

func currentSession(c *Ctx) (any, error) { return map[string]any{"user": c.user}, nil }

func signOut(c *Ctx) (any, error) {
	if ck, err := c.r.Cookie(sessionCookie); err == nil {
		if _, err = c.db.Exec(`DELETE FROM sessions WHERE token=?`, ck.Value); err != nil {
			return nil, err
		}
	}
	if err := c.audit("session.delete", "session", c.user.ID, ""); err != nil {
		return nil, err
	}
	http.SetCookie(c.w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, MaxAge: -1})
	return empty{}, nil
}

type meInput struct {
	Name     string `json:"name"`
	Language string `json:"language"`
	Theme    string `json:"theme"`
}

func updateMe(c *Ctx) (any, error) {
	var in meInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	f := map[string]string{}
	in.Name = strings.TrimSpace(in.Name)
	if n := length(in.Name); n < 2 || n > 80 {
		f["name"] = "The name must be 2 to 80 characters."
	}
	if in.Language != "en" && in.Language != "nb" {
		f["language"] = "Choose en or nb."
	}
	if !contains([]string{"system", "light", "dark"}, in.Theme) {
		f["theme"] = "Choose system, light or dark."
	}
	if len(f) > 0 {
		return nil, invalid(f)
	}
	if _, err := c.db.Exec(`UPDATE users SET name=?,language=?,theme=? WHERE id=?`, in.Name, in.Language, in.Theme, c.user.ID); err != nil {
		return nil, err
	}
	c.user.Name, c.user.Language, c.user.Theme = in.Name, in.Language, in.Theme
	if err := c.audit("user.settings", "user", c.user.ID, in.Language+" "+in.Theme); err != nil {
		return nil, err
	}
	return map[string]any{"user": c.user}, nil
}
