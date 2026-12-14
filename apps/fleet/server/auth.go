package main

import (
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/json"
	"net/http"
	"strings"
	"time"
)

const sessionHours = 12

// pbkdf2Rounds is a variable so tests can lower it (the harness sets 1000).
var pbkdf2Rounds = 60000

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

func (s *Server) currentUser(r *http.Request) *user {
	c, err := r.Cookie(sessionCookie)
	if err != nil || c.Value == "" {
		return nil
	}
	var u user
	var driver sql.NullInt64
	var expires string
	err = s.store.db.QueryRow(`SELECT u.id,u.email,u.name,u.role,u.driver_id,s.expires_at FROM sessions s
		JOIN users u ON u.id=s.user_id WHERE s.token=?`, c.Value).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &driver, &expires)
	if err != nil {
		return nil
	}
	if t, err := time.Parse(time.RFC3339, expires); err != nil || t.Before(s.now()) {
		return nil
	}
	if driver.Valid {
		u.DriverID = &driver.Int64
	}
	u.Depots = s.depotsOf(u.ID)
	return &u
}

// depotsOf lists the depots a user dispatches for; none means all (plan section 2).
func (s *Server) depotsOf(userID int64) []int64 {
	rows, err := s.store.db.Query("SELECT depot_id FROM user_depots WHERE user_id=? ORDER BY depot_id", userID)
	if err != nil {
		return nil
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		if rows.Scan(&id) == nil {
			out = append(out, id)
		}
	}
	return out
}

func (s *Server) registerAuth() {
	s.mux.HandleFunc("POST /api/session", s.signIn)
	s.mux.HandleFunc("DELETE /api/session", s.signOut)
	s.mux.HandleFunc("GET /api/session", func(w http.ResponseWriter, r *http.Request) {
		u := s.currentUser(r)
		if u == nil {
			respondError(w, apiError(401, "unauthenticated", "Sign in to continue."))
			return
		}
		respond(w, 200, u, nil)
	})
	s.mux.HandleFunc("GET /api/demo-users", func(w http.ResponseWriter, r *http.Request) {
		if !s.demo {
			respond(w, 200, []any{}, nil)
			return
		}
		rows, err := s.store.db.Query("SELECT email,name,role FROM users ORDER BY id")
		if err != nil {
			respondError(w, err)
			return
		}
		defer rows.Close()
		out := []map[string]string{}
		for rows.Next() {
			var email, name, role string
			if err := rows.Scan(&email, &name, &role); err != nil {
				respondError(w, err)
				return
			}
			out = append(out, map[string]string{"email": email, "name": name, "role": role})
		}
		respond(w, 200, out, nil)
	})
}

func (s *Server) signIn(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, 4096)
	var in struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if err := json.NewDecoder(r.Body).Decode(&in); err != nil {
		respondError(w, apiError(400, "badRequest", "The request body is not valid."))
		return
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	var problems []fieldError
	if email == "" {
		problems = append(problems, fieldError{"email", "Enter your email."})
	}
	if in.Password == "" {
		problems = append(problems, fieldError{"password", "Enter your password."})
	}
	if problems != nil {
		respondError(w, validation(problems...))
		return
	}
	var u user
	var driver sql.NullInt64
	var salt, hash []byte
	err := s.store.db.QueryRow("SELECT id,email,name,role,driver_id,salt,hash FROM users WHERE email=?", email).Scan(&u.ID, &u.Email, &u.Name, &u.Role, &driver, &salt, &hash)
	if err == sql.ErrNoRows {
		salt, hash = make([]byte, 16), make([]byte, 32) // same work for unknown users
	} else if err != nil {
		respondError(w, err)
		return
	}
	given := hashPassword(in.Password, salt)
	if err == sql.ErrNoRows || subtle.ConstantTimeCompare(given, hash) != 1 {
		respondError(w, apiError(401, "badCredentials", "Email or password is wrong."))
		return
	}
	if driver.Valid {
		u.DriverID = &driver.Int64
	}
	tok := token()
	now := s.now().UTC()
	tx, err := s.store.db.Begin()
	if err != nil {
		respondError(w, err)
		return
	}
	defer tx.Rollback()
	_, err = tx.Exec("INSERT INTO sessions(token,user_id,created_at,expires_at) VALUES(?,?,?,?)", tok, u.ID, now.Format(time.RFC3339), now.Add(sessionHours*time.Hour).Format(time.RFC3339))
	if err == nil {
		err = auditRow(tx, now, u.ID, u.Name, "auth.login", "session", u.ID, "Signed in", nil, "")
	}
	if err == nil {
		err = tx.Commit()
	}
	if err != nil {
		respondError(w, err)
		return
	}
	http.SetCookie(w, &http.Cookie{Name: sessionCookie, Value: tok, Path: "/", HttpOnly: true, SameSite: http.SameSiteLaxMode, MaxAge: sessionHours * 3600})
	respond(w, 200, u, nil)
}

func (s *Server) signOut(w http.ResponseWriter, r *http.Request) {
	if c, err := r.Cookie(sessionCookie); err == nil {
		if u := s.currentUser(r); u != nil {
			_ = auditRow(s.store.db, s.now(), u.ID, u.Name, "auth.logout", "session", u.ID, "Signed out", nil, "")
		}
		_, _ = s.store.db.Exec("DELETE FROM sessions WHERE token=?", c.Value)
	}
	http.SetCookie(w, &http.Cookie{Name: sessionCookie, Value: "", Path: "/", HttpOnly: true, MaxAge: -1})
	w.WriteHeader(http.StatusNoContent)
}
