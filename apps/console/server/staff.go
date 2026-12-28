package main

import (
	"database/sql"
	"net/mail"
	"strings"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Staff administration (E3): the people of Fjordbase who sign in to the platform, and the fixed
// role table. The last active admin is always kept, and nobody deactivates themselves or changes
// their own role.

type staffItem struct {
	ID         int64  `json:"id"`
	Name       string `json:"name"`
	Email      string `json:"email"`
	Role       string `json:"role"`
	Active     bool   `json:"active"`
	MFA        string `json:"mfa"`
	LastSeenAt *int64 `json:"lastSeenAt"`
	Version    int    `json:"version"`
}

func loadStaff(db DB, id int64) (*staffItem, error) {
	var it staffItem
	var seen sql.NullString
	var active int
	err := db.QueryRow(`SELECT id,name,email,COALESCE(staff_role,''),active,mfa,last_seen_at,version FROM users WHERE id=? AND kind='staff'`, id).
		Scan(&it.ID, &it.Name, &it.Email, &it.Role, &active, &it.MFA, &seen, &it.Version)
	if err != nil {
		return nil, err
	}
	it.Active, it.LastSeenAt = active == 1, nullMoment(seen)
	return &it, nil
}

// listStaff: GET /api/staff (staff.read): every staff person and the role table.
func listStaff(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT id FROM users WHERE kind='staff' ORDER BY active DESC,name COLLATE NOCASE`)
	if err != nil {
		return nil, err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			_ = rows.Close()
			return nil, err
		}
		ids = append(ids, id)
	}
	_ = rows.Close()
	items := []staffItem{}
	for _, id := range ids {
		it, err := loadStaff(c.DB, id)
		if err != nil {
			return nil, err
		}
		items = append(items, *it)
	}
	roles := []map[string]any{}
	for _, r := range staffRoles {
		roles = append(roles, map[string]any{"role": r, "permissions": staffPlatform[r]})
	}
	return map[string]any{"items": items, "roles": roles, "permissions": platformPermissions}, nil
}

// activeAdmins counts the active admins other than one person.
func activeAdminsExcept(db DB, id int64) (int, error) {
	var n int
	err := db.QueryRow(`SELECT COUNT(*) FROM users WHERE kind='staff' AND staff_role='admin' AND active=1 AND id<>?`, id).Scan(&n)
	return n, err
}

func lastAdmin(c *Ctx) *Problem {
	return c.Fail(409, "lastAdmin", "At least one active admin must remain.", "Minst én aktiv administrator må bli igjen.")
}

type staffInput struct {
	Name     string `json:"name"`
	Email    string `json:"email"`
	Role     string `json:"role"`
	Password string `json:"password"`
	Version  int    `json:"version"`
}

func (in *staffInput) check(c *Ctx, creating bool) error {
	v := c.Fields()
	in.Name, in.Email = strings.TrimSpace(in.Name), strings.ToLower(strings.TrimSpace(in.Email))
	if n := utf8.RuneCountInString(in.Name); n < 1 || n > 120 {
		v.Add("name", "Enter a name of 1 to 120 characters.", "Skriv inn et navn på 1 til 120 tegn.")
	}
	if !oneOf(in.Role, staffRoles) {
		v.Add("role", "Choose one of the five staff roles.", "Velg en av de fem personalrollene.")
	}
	if creating {
		if a, err := mail.ParseAddress(in.Email); err != nil || a.Address != in.Email || len(in.Email) > 200 {
			v.Add("email", "Enter a valid email address.", "Skriv inn en gyldig e-postadresse.")
		} else {
			var used int
			if err := c.DB.QueryRow(`SELECT COUNT(*) FROM users WHERE email=?`, in.Email).Scan(&used); err != nil {
				return err
			}
			if used > 0 {
				v.Add("email", "This address already has an account.", "Denne adressen har allerede en konto.")
			}
		}
		if utf8.RuneCountInString(in.Password) < 10 {
			v.Add("password", "Use at least 10 characters.", "Bruk minst 10 tegn.")
		}
	}
	return v.Err()
}

// createStaff: POST /api/staff (staff.manage). The first password is set here; the outbox gets
// the welcome message (it never holds the password).
func createStaff(c *Ctx) (any, error) {
	var in staffInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := in.check(c, true); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`INSERT INTO users(kind,staff_role,email,name,password_hash,active,mfa,created_at) VALUES('staff',?,?,?,?,1,'none',?)`,
		in.Role, in.Email, in.Name, klar.HashPassword(in.Password), stamp(c.Now()))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := mailIn(c.DB, c.Now(), 0, in.Email, "staffInvited", "Your Fjordbase staff account",
		"Hello "+in.Name+",\n\n"+c.User.Name+" created a staff account for you with the role **"+in.Role+"**.\n\nSign in at /sign-in with this address. Ask "+c.User.Name+" for the first password.", "staff", id); err != nil {
		return nil, err
	}
	if err := c.audit("staff.create", "staff", id, c.User.Name+" added "+in.Name+" as "+in.Role, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return loadStaff(c.DB, id)
}

// putStaff: PUT /api/staff/{id} (staff.manage): name and role, with the version that was read.
func putStaff(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in staffInput
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	old, err := loadStaff(c.DB, id)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if err := in.check(c, false); err != nil {
		return nil, err
	}
	if old.Active && old.Role == "admin" && in.Role != "admin" {
		if n, err := activeAdminsExcept(c.DB, id); err != nil {
			return nil, err
		} else if n == 0 {
			return nil, lastAdmin(c)
		}
	}
	// The person who saves cannot undo a role they have just lost, so nobody changes their own.
	if id == c.User.ID && in.Role != old.Role {
		return nil, c.Fail(409, "cannotChangeOwnRole", "You cannot change your own role. Ask another administrator.", "Du kan ikke endre din egen rolle. Be en annen administrator om det.")
	}
	res, err := c.DB.Exec(`UPDATE users SET name=?,staff_role=?,version=version+1 WHERE id=? AND kind='staff' AND version=?`, in.Name, in.Role, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, _ := loadStaff(c.DB, id)
		return nil, &Problem{Status: 409, Code: "conflict", Fields: map[string]string{}, Current: current,
			Message: c.Say("Someone else changed this person. Compare and choose.", "Noen andre har endret denne personen. Sammenlign og velg.")}
	}
	diff := []change{}
	if old.Name != in.Name {
		diff = append(diff, change{Field: "name", From: old.Name, To: in.Name})
	}
	if old.Role != in.Role {
		diff = append(diff, change{Field: "role", From: old.Role, To: in.Role})
	}
	if err := c.audit("staff.update", "staff", id, c.User.Name+" edited "+in.Name, changes(diff...)); err != nil {
		return nil, err
	}
	return loadStaff(c.DB, id)
}

func setStaffActive(c *Ctx, active bool) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	it, err := loadStaff(c.DB, id)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if !active {
		if id == c.User.ID {
			return nil, c.Fail(409, "cannotDeactivateSelf", "You cannot deactivate yourself.", "Du kan ikke deaktivere deg selv.")
		}
		if it.Active && it.Role == "admin" {
			if n, err := activeAdminsExcept(c.DB, id); err != nil {
				return nil, err
			} else if n == 0 {
				return nil, lastAdmin(c)
			}
		}
	}
	if it.Active == active {
		return c.asItIs(it, nil)
	}
	flag, action, word := 0, "staff.deactivate", " deactivated "
	if active {
		flag, action, word = 1, "staff.reactivate", " reactivated "
	}
	if _, err := c.DB.Exec(`UPDATE users SET active=?,version=version+1 WHERE id=?`, flag, id); err != nil {
		return nil, err
	}
	if !active {
		if _, err := c.DB.Exec(`DELETE FROM klar_sessions WHERE user_id=?`, id); err != nil {
			return nil, err
		}
	}
	if err := c.audit(action, "staff", id, c.User.Name+word+it.Name, nil); err != nil {
		return nil, err
	}
	return loadStaff(c.DB, id)
}

// deactivateStaff and reactivateStaff: POST /api/staff/{id}/deactivate and /reactivate.
func deactivateStaff(c *Ctx) (any, error) { return setStaffActive(c, false) }
func reactivateStaff(c *Ctx) (any, error) { return setStaffActive(c, true) }
