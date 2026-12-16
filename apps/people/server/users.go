package main

import (
	"crypto/rand"
	"database/sql"
	"math/big"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// ---- users (plan screen 31): one account per employee ----

type accountRow struct {
	ID         int64  `json:"id"`
	EmployeeID int64  `json:"employeeId"`
	Name       string `json:"name"`
	Number     string `json:"number"`
	Email      string `json:"email"`
	Role       string `json:"role"`
	Active     bool   `json:"active"`
	Version    int    `json:"version"`
	LastSignIn Moment `json:"lastSignIn"`
	Self       bool   `json:"self"`
}

const accountColumns = `u.id,u.employee_id,e.first_name||' '||e.last_name,e.number,u.email,u.role,u.active,u.version,
	COALESCE((SELECT MAX(a.at) FROM klar_audit a WHERE a.user_id=u.id AND a.action='auth.login'),'')`

func scanAccount(rows interface{ Scan(...any) error }, viewer int64) (accountRow, error) {
	var a accountRow
	var last string
	err := rows.Scan(&a.ID, &a.EmployeeID, &a.Name, &a.Number, &a.Email, &a.Role, &a.Active, &a.Version, &last)
	a.LastSignIn, a.Self = Moment(last), a.ID == viewer
	return a, err
}

// listUsers answers GET /api/users: filters role and active, search over name, email
// and number.
func (s *Server) listUsers(q *req, db DB) (any, error) {
	l := klar.List{
		Columns: accountColumns,
		From:    `users u JOIN employees e ON e.id=u.employee_id`,
		Sorts: map[string]string{"name": byPerson, "email": "u.email COLLATE NOCASE", "role": "u.role", "active": "u.active",
			"lastSignIn": `COALESCE((SELECT MAX(a.at) FROM klar_audit a WHERE a.user_id=u.id AND a.action='auth.login'),'')`},
		Sort: "name", Key: "u.id",
	}
	if v := q.param("role"); v != "" {
		if !knownRole(v) {
			return nil, fieldErrors(map[string]string{"role": q.say("Unknown role.", "Ukjent rolle.")})
		}
		l.Where(`u.role=?`, v)
	}
	switch q.param("active") {
	case "1", "true":
		l.Where(`u.active=1`)
	case "0", "false":
		l.Where(`u.active=0`)
	}
	l.Search(q.param("q"), `e.first_name||' '||e.last_name`, "u.email", "e.number")
	return q.Page(&l, func(rows *sql.Rows) (any, error) { return scanAccount(rows, q.user.ID) })
}

func loadAccount(db DB, id, viewer int64) (accountRow, error) {
	a, err := scanAccount(db.QueryRow(`SELECT `+accountColumns+` FROM users u JOIN employees e ON e.id=u.employee_id WHERE u.id=?`, id), viewer)
	if err == sql.ErrNoRows {
		return a, notFound("The user")
	}
	return a, err
}

// activeAdmins counts the active accounts that hold the admin role, other than one.
func activeAdmins(db DB, except int64) int {
	return count(db, `SELECT COUNT(*) FROM users WHERE role=? AND active=1 AND id<>?`, roleAdmin, except)
}

// createUser answers POST /api/users: an account for an employee who has none.
func (s *Server) createUser(q *req, db DB) (any, error) {
	var in struct {
		EmployeeID int64  `json:"employeeId"`
		Email      string `json:"email"`
		Role       string `json:"role"`
	}
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	in.Email = strings.TrimSpace(in.Email)
	fields := map[string]string{}
	var workEmail string
	switch err := db.QueryRow(`SELECT email FROM employees WHERE id=?`, in.EmployeeID).Scan(&workEmail); {
	case err == sql.ErrNoRows || in.EmployeeID == 0:
		fields["employeeId"] = q.say("Choose an employee.", "Velg en ansatt.")
	case err != nil:
		return nil, err
	case count(db, `SELECT COUNT(*) FROM users WHERE employee_id=?`, in.EmployeeID) > 0:
		fields["employeeId"] = q.say("This employee already has an account.", "Denne ansatte har allerede en konto.")
	}
	if in.Email == "" {
		in.Email = workEmail
	}
	if !emailPattern.MatchString(in.Email) {
		fields["email"] = q.say("Enter an email address like name@company.example.", "Skriv inn en e-postadresse som navn@firma.example.")
	} else if count(db, `SELECT COUNT(*) FROM users WHERE email=?`, in.Email) > 0 {
		fields["email"] = q.say("Another account uses this email.", "En annen konto bruker denne e-posten.")
	}
	if !knownRole(in.Role) {
		fields["role"] = q.say("Choose a role.", "Velg en rolle.")
	}
	if len(fields) > 0 {
		return nil, fieldErrors(fields)
	}
	password := temporaryPassword()
	res, err := db.Exec(`INSERT INTO users(employee_id,email,role,password_hash) VALUES(?,?,?,?)`, in.EmployeeID, in.Email, in.Role, hashPassword(password))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	a, err := loadAccount(db, id, q.user.ID)
	if err != nil {
		return nil, err
	}
	if err := q.audit(db, "create", "user", id, "Created the account of "+a.Name+" as "+roleLabels[a.Role][0]); err != nil {
		return nil, err
	}
	return created{map[string]any{"user": a, "temporaryPassword": password}}, nil
}

// updateUser answers PUT /api/users/{id}: the role and whether the account is active.
// Nobody deactivates their own account, and the last active administrator keeps both
// the role and the account. A deactivated account is signed out everywhere.
func (s *Server) updateUser(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int     `json:"version"`
		Role    *string `json:"role"`
		Active  *bool   `json:"active"`
	}
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	old, err := loadAccount(db, id, q.user.ID)
	if err != nil {
		return nil, err
	}
	if in.Version != old.Version {
		e := httpErr(409, "conflict", q.say("Someone else changed this account. Review the current values and save again.", "Noen andre har endret denne kontoen. Se gjennom gjeldende verdier og lagre igjen."))
		e.Current = old
		return nil, e
	}
	role, active := old.Role, old.Active
	if in.Role != nil {
		if !knownRole(*in.Role) {
			return nil, fieldErrors(map[string]string{"role": q.say("Choose a role.", "Velg en rolle.")})
		}
		role = *in.Role
	}
	if in.Active != nil {
		active = *in.Active
	}
	if !active && old.Active && id == q.user.ID {
		return nil, httpErr(422, "ownAccount", q.say("You cannot deactivate your own account.", "Du kan ikke deaktivere din egen konto."))
	}
	if old.Role == roleAdmin && old.Active && (role != roleAdmin || !active) && activeAdmins(db, id) == 0 {
		return nil, httpErr(422, "lastAdmin", q.say("This is the last active administrator.", "Dette er siste aktive administrator."))
	}
	if role == old.Role && active == old.Active {
		return old, nil
	}
	flag := 0
	if active {
		flag = 1
	}
	if _, err := db.Exec(`UPDATE users SET role=?,active=?,version=version+1 WHERE id=?`, role, flag, id); err != nil {
		return nil, err
	}
	summary := []string{}
	if role != old.Role {
		summary = append(summary, "role "+roleLabels[old.Role][0]+" to "+roleLabels[role][0])
	}
	if active != old.Active && active {
		summary = append(summary, "activated")
	} else if active != old.Active {
		summary = append(summary, "deactivated")
		if err := klar.EndSessions(db, id); err != nil {
			return nil, err
		}
	}
	if err := q.auditChanges(db, "update", "user", id, "Changed the account of "+old.Name+": "+strings.Join(summary, ", "),
		klar.Change{Field: "role", From: old.Role, To: role}, klar.Change{Field: "active", From: old.Active, To: active}); err != nil {
		return nil, err
	}
	return loadAccount(db, id, q.user.ID)
}

// temporaryPassword is the one-time password of a new account, shown once to the
// administrator who made it (the person changes it at the first sign-in).
func temporaryPassword() string {
	const alphabet = "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	out := make([]byte, 14)
	for i := range out {
		n, _ := rand.Int(rand.Reader, big.NewInt(int64(len(alphabet))))
		out[i] = alphabet[n.Int64()]
	}
	return string(out)
}
