package main

import (
	"database/sql"
	"encoding/json"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

func hashPassword(password string) string { return klar.HashPassword(password) }

// credentials finds the account klar signs in: only an active one with a password.
func credentials(db DB, email string) (int64, string, error) {
	var id int64
	var hash string
	err := db.QueryRow(`SELECT id,password_hash FROM users WHERE email=? AND active=1 AND password_hash<>''`, email).Scan(&id, &hash)
	return id, hash, err
}

// loadUserByID is the signed-in user of a request; an inactive account is signed out.
func loadUserByID(db DB, id int64) (*User, error) {
	var u User
	var staff, guardian sql.NullInt64
	err := db.QueryRow(`SELECT id,name,email,role,staff_id,guardian_id FROM users WHERE id=? AND active=1`, id).Scan(&u.ID, &u.Name, &u.Email, &u.Role, &staff, &guardian)
	if err != nil {
		return nil, err
	}
	u.StaffID, u.GuardianID = staff.Int64, guardian.Int64
	return &u, nil
}

type schoolInfo struct {
	Name                      string `json:"name"`
	RegisterLockDays          int    `json:"registerLockDays"`
	AbsenceLimitBp            int    `json:"absenceLimitBp"`
	AbsenceWarnBp             int    `json:"absenceWarnBp"`
	AbsenceLimitFromYear      int    `json:"absenceLimitFromYear"`
	PortalShowsRunningAverage bool   `json:"portalShowsRunningAverage"`
}

// sessionBody is what the client gets about the signed-in user.
func (s *Server) sessionBody(c *Ctx) (any, error) {
	u := c.User
	now := c.Now()
	today := schoolDate(now)
	var prefs json.RawMessage
	var raw string
	if err := c.DB.QueryRow(`SELECT json FROM preferences WHERE user_id=?`, u.ID).Scan(&raw); err == nil {
		prefs = json.RawMessage(raw)
	}
	var homeroom sql.NullInt64
	if u.StaffID != 0 {
		_ = c.DB.QueryRow(`SELECT id FROM groups WHERE homeroom_teacher_id=? ORDER BY id LIMIT 1`, u.StaffID).Scan(&homeroom)
	}
	var sc schoolInfo
	var portal int
	_ = c.DB.QueryRow(`SELECT name,register_lock_days,absence_limit_bp,absence_warn_bp,absence_limit_from_year,portal_shows_running_average FROM school_settings WHERE id=1`).
		Scan(&sc.Name, &sc.RegisterLockDays, &sc.AbsenceLimitBp, &sc.AbsenceWarnBp, &sc.AbsenceLimitFromYear, &portal)
	sc.PortalShowsRunningAverage = portal == 1
	var language any
	if u.GuardianID != 0 {
		var l string
		if c.DB.QueryRow(`SELECT language FROM guardians WHERE id=?`, u.GuardianID).Scan(&l) == nil {
			language = l // the portal starts in the guardian's language until they choose another
		}
	}
	body := map[string]any{
		"language":        language,
		"user":            map[string]any{"id": u.ID, "name": u.Name, "email": u.Email, "role": u.Role},
		"role":            u.Role,
		"permissions":     permissionsOf(u.Role),
		"preferences":     prefs,
		"demo":            s.demo,
		"nowMs":           now.UnixMilli(),
		"zone":            zoneEras(now),
		"school":          sc,
		"staffId":         nilIfZero(u.StaffID),
		"guardianId":      nilIfZero(u.GuardianID),
		"homeroomGroupId": nullInt(homeroom),
		"currentTermId":   nilIfZero(currentTermID(c.DB, today)),
		"enrolmentTermId": nilIfZero(enrolmentTermID(c.DB, today)),
	}
	return body, nil
}

func nilIfZero(n int64) any {
	if n == 0 {
		return nil
	}
	return n
}

type preferencesIn struct {
	Locale  string `json:"locale"`
	Mode    string `json:"mode"`
	Density string `json:"density"`
}

// putPreferences takes the object Settings.encodePreferences writes: nine tokens in all.
func (s *Server) putPreferences(c *Ctx) (any, error) {
	var in preferencesIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	v := c.Fields()
	if in.Locale != "en" && in.Locale != "nb" {
		v.Add("locale", "Choose en or nb.", "Velg en eller nb.")
	}
	if in.Mode != "light" && in.Mode != "dark" && in.Mode != "system" {
		v.Add("mode", "Choose light, dark or system.", "Velg light, dark eller system.")
	}
	if in.Density != "compact" && in.Density != "normal" && in.Density != "comfortable" {
		v.Add("density", "Choose compact, normal or comfortable.", "Velg compact, normal eller comfortable.")
	}
	if err := v.Err(); err != nil {
		return nil, err
	}
	b, _ := json.Marshal(in)
	if _, err := c.DB.Exec(`INSERT INTO preferences(user_id,json) VALUES(?,?) ON CONFLICT(user_id) DO UPDATE SET json=excluded.json`, c.User.ID, string(b)); err != nil {
		return nil, err
	}
	if err := c.Audit("preferences.update", "user", c.User.ID, "Preferences changed", nil); err != nil {
		return nil, err
	}
	return json.RawMessage(b), nil
}

type demoUser struct {
	Name  string `json:"name"`
	Email string `json:"email"`
	Role  string `json:"role"`
}

func demoUsers(db DB) ([]demoUser, error) {
	rows, err := db.Query(`SELECT name,email,role FROM users WHERE password_hash<>'' AND active=1 ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []demoUser{}
	for rows.Next() {
		var d demoUser
		if err = rows.Scan(&d.Name, &d.Email, &d.Role); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

func (s *Server) listDemoUsers(c *Ctx) (any, error) { return demoUsers(c.DB) }

// demoSession is POST /api/demo-session (COMMON 1.5): only with --demo, only a demo user.
func (s *Server) demoSession(c *Ctx) (any, error) {
	var in struct {
		Email string `json:"email"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	var id int64
	err := c.DB.QueryRow(`SELECT id FROM users WHERE email=? AND password_hash<>'' AND active=1`, strings.ToLower(strings.TrimSpace(in.Email))).Scan(&id)
	if err != nil {
		return nil, c.NotFound()
	}
	old := c.User.Name
	if err = c.SignIn(id); err != nil {
		return nil, err
	}
	if err = c.Audit("auth.switch", "user", id, old+" switched to "+c.User.Name, nil); err != nil {
		return nil, err
	}
	return s.sessionBody(c)
}
