package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"sort"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

func hashPassword(password string) string { return klar.HashPassword(password) }

// credentials finds the account klar signs in: only an active one with a password.
func credentials(db DB, email string) (int64, string, error) {
	var id int64
	var hash string
	err := db.QueryRow(`SELECT id,password FROM users WHERE email=? AND active=1 AND password<>''`, email).Scan(&id, &hash)
	return id, hash, err
}

// loadUser is the signed-in user of a request; an inactive account is signed out.
func loadUser(db DB, id int64) (*user, error) {
	var u user
	var driver sql.NullInt64
	if err := db.QueryRow(`SELECT u.id,u.email,u.name,u.role,u.driver_id,COALESCE(CASE WHEN json_valid(p.json) THEN json_extract(p.json,'$.locale') END,'')
		FROM users u LEFT JOIN preferences p ON p.user_id=u.id WHERE u.id=? AND u.active=1`, id).
		Scan(&u.ID, &u.Email, &u.Name, &u.Role, &driver, &u.Language); err != nil {
		return nil, err
	}
	if driver.Valid {
		u.DriverID = &driver.Int64
	}
	rows, err := db.Query("SELECT depot_id FROM user_depots WHERE user_id=? ORDER BY depot_id", id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var depot int64
		if err := rows.Scan(&depot); err != nil {
			return nil, err
		}
		u.Depots = append(u.Depots, depot)
	}
	return &u, rows.Err()
}

func (u *user) permissionList() []string {
	out := []string{}
	for permission, roles := range permissions {
		if contains(roles, u.Role) {
			out = append(out, permission)
		}
	}
	sort.Strings(out)
	return out
}

// sessionBody is what the client gets about the signed-in user: GET /api/session, sign-in
// and the demo switch.
func (s *Server) sessionBody(c *Ctx) (any, error) {
	u := c.User
	var prefs, ui string
	err := c.DB.QueryRow("SELECT json,ui FROM preferences WHERE user_id=?", u.ID).Scan(&prefs, &ui)
	if err == sql.ErrNoRows {
		prefs, ui, err = "{}", "", nil
	}
	if err != nil {
		return nil, err
	}
	if !json.Valid([]byte(prefs)) {
		prefs = "{}"
	}
	depots := u.Depots
	if depots == nil {
		depots = []int64{}
	}
	now := c.Now()
	return map[string]any{
		"id": u.ID, "email": u.Email, "name": u.Name, "role": u.Role, "driverId": u.DriverID,
		"depotIds": depots, "permissions": u.permissionList(), "preferences": json.RawMessage(prefs), "ui": ui,
		"zone": zoneFor(now), "now": now.UnixMilli(), "demo": s.demo,
	}, nil
}

func (s *Server) demoUserList(c *Ctx) (any, error) {
	out := []map[string]string{}
	for _, d := range demoUsers {
		var name, role string
		err := c.DB.QueryRow("SELECT name,role FROM users WHERE email=? AND active=1", d.email).Scan(&name, &role)
		if err == sql.ErrNoRows {
			continue
		}
		if err != nil {
			return nil, err
		}
		out = append(out, map[string]string{"email": d.email, "name": name, "role": role})
	}
	return out, nil
}

// demoSession ends the caller's session and starts one as another demo user (COMMON 1.5).
// It exists only with --demo and takes no Idempotency-Key.
func (s *Server) demoSession(c *Ctx) (any, error) {
	var in struct {
		Email string `json:"email"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	email := strings.ToLower(strings.TrimSpace(in.Email))
	if _, ok := demoUserByEmail(email); !ok {
		return nil, notFound()
	}
	var id int64
	if err := c.DB.QueryRow("SELECT id FROM users WHERE email=? AND active=1", email).Scan(&id); err != nil {
		if err == sql.ErrNoRows {
			return nil, notFound()
		}
		return nil, err
	}
	old := c.User.Name
	if err := c.SignIn(id); err != nil {
		return nil, err
	}
	if err := c.Audit("auth.switch", "user", id, "Switched from "+old+" to "+c.User.Name, nil); err != nil {
		return nil, err
	}
	return s.sessionBody(c)
}

var (
	localeTokens  = []string{"en", "nb"}
	modeTokens    = []string{"light", "dark", "system"}
	densityTokens = []string{"compact", "normal", "comfortable"}
)

// savePreferences is PUT /api/preferences: the one object of COMMON 1.14 and nothing else.
func (s *Server) savePreferences(c *Ctx) (any, error) {
	var in struct {
		Locale  string `json:"locale"`
		Mode    string `json:"mode"`
		Density string `json:"density"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var problems []fieldError
	check := func(field, value string, allowed []string) {
		if !contains(allowed, value) {
			problems = append(problems, fieldError{field, "Use one of: " + strings.Join(allowed, ", ") + ".", "Bruk én av: " + strings.Join(allowed, ", ") + "."})
		}
	}
	check("locale", in.Locale, localeTokens)
	check("mode", in.Mode, modeTokens)
	check("density", in.Density, densityTokens)
	if problems != nil {
		return nil, validation(problems...)
	}
	text, _ := json.Marshal(map[string]string{"locale": in.Locale, "mode": in.Mode, "density": in.Density})
	if _, err := c.db.Exec(`INSERT INTO preferences(user_id,json) VALUES(?,?)
		ON CONFLICT(user_id) DO UPDATE SET json=excluded.json`, c.u.ID, string(text)); err != nil {
		return nil, err
	}
	c.audit("preferences.update", "user", c.u.ID, "Changed preferences", nil)
	return json.RawMessage(text), nil
}

const maxUIBytes = 2048

// saveUI is PUT /api/preferences/ui: Fleet's own text (last depot, sidebar state), at most 2 KiB.
func (s *Server) saveUI(c *Ctx) (any, error) {
	var in struct {
		UI string `json:"ui"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if len(in.UI) > maxUIBytes {
		return nil, fieldProblem("ui", "Use at most 2 KiB.", "Bruk høyst 2 KiB.")
	}
	if _, err := c.db.Exec(`INSERT INTO preferences(user_id,ui) VALUES(?,?)
		ON CONFLICT(user_id) DO UPDATE SET ui=excluded.ui`, c.u.ID, in.UI); err != nil {
		return nil, err
	}
	c.audit("preferences.ui", "user", c.u.ID, "Changed interface settings", nil)
	return map[string]any{"ui": in.UI}, nil
}

const minPasswordLength = 10

// changePassword is PUT /api/session/password: the current and a new password; the user's
// other sessions end, this one is renewed.
func (s *Server) changePassword(c *Ctx) (any, error) {
	var in struct {
		Current string `json:"current"`
		New     string `json:"new"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var stored string
	if err := c.db.QueryRow("SELECT password FROM users WHERE id=?", c.u.ID).Scan(&stored); err != nil {
		return nil, err
	}
	var problems []fieldError
	if in.Current == "" || !klar.CheckPassword(in.Current, stored) {
		problems = append(problems, fieldError{"current", "The current password is wrong.", "Det nåværende passordet er feil."})
	}
	switch {
	case len([]rune(in.New)) < minPasswordLength:
		problems = append(problems, fieldError{"new", fmt.Sprintf("Use at least %d characters.", minPasswordLength), fmt.Sprintf("Bruk minst %d tegn.", minPasswordLength)})
	case in.New == in.Current:
		problems = append(problems, fieldError{"new", "Choose a password that is different from the current one.", "Velg et passord som er forskjellig fra det nåværende."})
	}
	if problems != nil {
		return nil, validation(problems...)
	}
	now := c.now().UTC().Format(time.RFC3339)
	if _, err := c.db.Exec("UPDATE users SET password=?,version=version+1,updated_at=? WHERE id=?", hashPassword(in.New), now, c.u.ID); err != nil {
		return nil, err
	}
	if err := klar.EndSessions(c.db, c.u.ID); err != nil {
		return nil, err
	}
	if err := c.SignIn(c.u.ID); err != nil {
		return nil, err
	}
	c.audit("auth.password", "user", c.u.ID, "Changed own password", nil)
	return map[string]any{"changed": true}, nil
}

// rules is GET /api/rules: the planning rules row, camelCase, for every signed-in user.
func (s *Server) rules(c *Ctx) (any, error) {
	rows, err := c.db.Query("SELECT * FROM planning_rules WHERE id=1")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	names, err := rows.Columns()
	if err != nil {
		return nil, err
	}
	if !rows.Next() {
		return nil, notFound()
	}
	values := make([]any, len(names))
	targets := make([]any, len(names))
	for i := range values {
		targets[i] = &values[i]
	}
	if err := rows.Scan(targets...); err != nil {
		return nil, err
	}
	out := map[string]any{}
	for i, name := range names {
		if name == "id" || name == "created_at" || name == "updated_at" {
			continue
		}
		out[camel(name)] = values[i]
	}
	return out, rows.Err()
}

// camel turns a column name like max_shift_min into maxShiftMin.
func camel(name string) string {
	parts := strings.Split(name, "_")
	for i := 1; i < len(parts); i++ {
		if parts[i] != "" {
			parts[i] = strings.ToUpper(parts[i][:1]) + parts[i][1:]
		}
	}
	return strings.Join(parts, "")
}
