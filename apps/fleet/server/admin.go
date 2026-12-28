package main

import (
	"database/sql"
	"fmt"
	"net/mail"
	"sort"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Administration (plan screen 29): the accounts, the fixed roles and their permissions.

var roleNames = []string{"admin", "manager", "dispatcher", "mechanic", "driver", "viewer"}

type account struct {
	ID         int64   `json:"id"`
	Email      string  `json:"email"`
	Name       string  `json:"name"`
	Role       string  `json:"role"`
	Active     bool    `json:"active"`
	DriverID   *int64  `json:"driverId"`
	DriverName string  `json:"driverName"`
	DepotIDs   []int64 `json:"depotIds"`
	Version    int     `json:"version"`
	UpdatedAt  int64   `json:"updatedAt"`
}

// accountSelect leaves out the ticker's actor, System: it is no person, so it is neither listed nor changed here.
const accountSelect = `SELECT u.id,u.email,u.name,u.role,u.active,u.driver_id,COALESCE(d.name,''),u.version,CASE WHEN u.updated_at='' THEN u.created_at ELSE u.updated_at END
	FROM users u LEFT JOIN drivers d ON d.id=u.driver_id WHERE u.email<>'` + systemEmail + `'`

func scanAccount(row scanner) (account, error) {
	var a account
	var driver sql.NullInt64
	var updated string
	err := row.Scan(&a.ID, &a.Email, &a.Name, &a.Role, &a.Active, &driver, &a.DriverName, &a.Version, &updated)
	if driver.Valid {
		a.DriverID = &driver.Int64
	}
	a.DepotIDs, a.UpdatedAt = []int64{}, millis(updated)
	return a, err
}

// accountDepots is which depots each user dispatches for.
func accountDepots(db DB) (map[int64][]int64, error) {
	rows, err := db.Query("SELECT user_id,depot_id FROM user_depots ORDER BY user_id,depot_id")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64][]int64{}
	for rows.Next() {
		var u, d int64
		if err := rows.Scan(&u, &d); err != nil {
			return nil, err
		}
		out[u] = append(out[u], d)
	}
	return out, rows.Err()
}

// userList is GET /api/users: every account, active or not. A carrier has tens of them, so
// the list is whole and the client's table sorts and searches it.
func (s *Server) userList(c *Ctx) (any, error) {
	depots, err := accountDepots(c.db)
	if err != nil {
		return nil, err
	}
	rows, err := c.db.Query(accountSelect + " ORDER BY u.active DESC,u.name,u.id")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []account{}
	for rows.Next() {
		a, err := scanAccount(rows)
		if err != nil {
			return nil, err
		}
		if own := depots[a.ID]; own != nil {
			a.DepotIDs = own
		}
		items = append(items, a)
	}
	return map[string]any{"items": items}, rows.Err()
}

func (c *Ctx) accountOf(id int64) (account, error) {
	a, err := scanAccount(c.db.QueryRow(accountSelect+" AND u.id=?", id))
	if err == sql.ErrNoRows {
		return a, notFound()
	}
	if err != nil {
		return a, err
	}
	depots, err := accountDepots(c.db)
	if own := depots[id]; own != nil {
		a.DepotIDs = own
	}
	return a, err
}

type accountIn struct {
	Version  int     `json:"version"`
	Email    string  `json:"email"`
	Name     string  `json:"name"`
	Role     string  `json:"role"`
	DriverID *int64  `json:"driverId"`
	DepotIDs []int64 `json:"depotIds"`
	Password string  `json:"password"`
}

func checkNewPassword(p *problems, value string) {
	if len([]rune(value)) < minPasswordLength {
		p.add("password", fmt.Sprintf("Use at least %d characters.", minPasswordLength), fmt.Sprintf("Bruk minst %d tegn.", minPasswordLength))
	}
	tooLong(p, "password", value, 200)
}

// checkAccount holds every rule of the user form; it writes nothing. Only a driver keeps a
// driver record and only a dispatcher keeps depots: what the role does not use is dropped.
func (c *Ctx) checkAccount(in accountIn, id int64) (accountIn, error) {
	var p problems
	in.Name, in.Email = strings.TrimSpace(in.Name), strings.ToLower(strings.TrimSpace(in.Email))
	if in.Name == "" {
		p.add("name", "Enter the person's name.", "Skriv inn navnet på personen.")
	}
	tooLong(&p, "name", in.Name, 80)
	address, err := mail.ParseAddress(in.Email)
	if err != nil || address.Address != in.Email || !strings.Contains(in.Email[strings.LastIndex(in.Email, "@")+1:], ".") {
		p.add("email", "Enter an email address like name@example.com.", "Skriv inn en e-postadresse som navn@eksempel.no.")
	} else {
		tooLong(&p, "email", in.Email, 120)
		var n int
		if err := c.db.QueryRow("SELECT COUNT(*) FROM users WHERE email=? AND id<>?", in.Email, id).Scan(&n); err != nil {
			return in, err
		}
		if n > 0 {
			p.add("email", "Another user has this email address.", "En annen bruker har denne e-postadressen.")
		}
	}
	if !contains(roleNames, in.Role) {
		p.add("role", "Choose a role.", "Velg en rolle.")
	}
	if in.Role != "driver" {
		in.DriverID = nil
	} else if err := c.checkLinkedDriver(&p, in.DriverID, id); err != nil {
		return in, err
	}
	if in.Role != "dispatcher" {
		in.DepotIDs = nil
	}
	seen := map[int64]bool{}
	var depots []int64
	for _, depot := range in.DepotIDs {
		if seen[depot] {
			continue
		}
		seen[depot] = true
		var n int
		if err := c.db.QueryRow("SELECT COUNT(*) FROM depots WHERE id=?", depot).Scan(&n); err != nil {
			return in, err
		}
		if n == 0 {
			p.add("depotIds", "There is no such depot.", "Det finnes ikke et slikt depot.")
		}
		depots = append(depots, depot)
	}
	in.DepotIDs = depots
	if id == 0 {
		checkNewPassword(&p, in.Password)
	}
	if len(p) > 0 {
		return in, validation(p...)
	}
	return in, nil
}

// checkLinkedDriver: a user with the driver role signs in as one active driver, and no two
// active accounts are the same driver.
func (c *Ctx) checkLinkedDriver(p *problems, driver *int64, id int64) error {
	if driver == nil {
		p.add("driverId", "Choose which driver this user is.", "Velg hvilken sjåfør brukeren er.")
		return nil
	}
	var active bool
	switch err := c.db.QueryRow("SELECT active FROM drivers WHERE id=?", *driver).Scan(&active); {
	case err == sql.ErrNoRows:
		p.add("driverId", "There is no such driver.", "Det finnes ingen slik sjåfør.")
		return nil
	case err != nil:
		return err
	case !active:
		p.add("driverId", "That driver is no longer active.", "Sjåføren er ikke lenger aktiv.")
	}
	var other string
	switch err := c.db.QueryRow("SELECT email FROM users WHERE driver_id=? AND active=1 AND id<>? LIMIT 1", *driver, id).Scan(&other); {
	case err == sql.ErrNoRows:
	case err != nil:
		return err
	default:
		p.add("driverId", "This driver already signs in as "+other+".", "Denne sjåføren logger allerede inn som "+other+".")
	}
	return nil
}

func (c *Ctx) saveDepots(id int64, depots []int64) error {
	if _, err := c.db.Exec("DELETE FROM user_depots WHERE user_id=?", id); err != nil {
		return err
	}
	for _, depot := range depots {
		if _, err := c.db.Exec("INSERT INTO user_depots(user_id,depot_id) VALUES(?,?)", id, depot); err != nil {
			return err
		}
	}
	return nil
}

// userCreate is POST /api/users.
func (s *Server) userCreate(c *Ctx) (any, error) {
	var in accountIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	in, err := c.checkAccount(in, 0)
	if err != nil {
		return nil, err
	}
	now := stamp(c.now())
	r, err := c.db.Exec("INSERT INTO users(email,name,role,password,active,driver_id,created_at,updated_at) VALUES(?,?,?,?,1,?,?,?)",
		in.Email, in.Name, in.Role, hashPassword(in.Password), in.DriverID, now, now)
	if err != nil {
		return nil, err
	}
	id, _ := r.LastInsertId()
	if err := c.saveDepots(id, in.DepotIDs); err != nil {
		return nil, err
	}
	c.audit("user.create", "user", id, "Created user "+in.Email+" as "+in.Role, nil)
	c.Status = 201
	return c.accountOf(id)
}

// accountForWrite loads the account of the address and refuses a stale version.
func (c *Ctx) accountForWrite(version int) (account, error) {
	id, err := c.pathID("id")
	if err != nil {
		return account{}, err
	}
	cur, err := c.accountOf(id)
	if err != nil {
		return cur, err
	}
	if version < 1 {
		return cur, fieldProblem("version", "Send the version you loaded.", "Send med versjonen du lastet.")
	}
	if version != cur.Version {
		return cur, conflictWith("Someone else changed "+cur.Name+". Load the latest and try again.",
			"Noen andre har endret "+cur.Name+". Last inn siste versjon og prøv igjen.", cur)
	}
	return cur, nil
}

// keepAnAdmin refuses to take the last active administrator away: nobody could then give the
// role back.
func (c *Ctx) keepAnAdmin(cur account) error {
	if cur.Role != "admin" || !cur.Active {
		return nil
	}
	var others int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM users WHERE role='admin' AND active=1 AND password<>'' AND id<>?", cur.ID).Scan(&others); err != nil {
		return err
	}
	if others > 0 {
		return nil
	}
	return apiError(409, "lastAdmin", cur.Name+" is the last active administrator. Make another user an administrator first.",
		cur.Name+" er den siste aktive administratoren. Gjør en annen bruker til administrator først.")
}

// userUpdate is PUT /api/users/{id}. A new role, driver or depot list holds from the user's
// next request: loadUser reads the account every time.
func (s *Server) userUpdate(c *Ctx) (any, error) {
	var in accountIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.accountForWrite(in.Version)
	if err != nil {
		return nil, err
	}
	in, err = c.checkAccount(in, cur.ID)
	if err != nil {
		return nil, err
	}
	if in.Role != "admin" {
		if err := c.keepAnAdmin(cur); err != nil {
			return nil, err
		}
	}
	if _, err := c.db.Exec("UPDATE users SET email=?,name=?,role=?,driver_id=?,version=version+1,updated_at=? WHERE id=?",
		in.Email, in.Name, in.Role, in.DriverID, stamp(c.now()), cur.ID); err != nil {
		return nil, err
	}
	if err := c.saveDepots(cur.ID, in.DepotIDs); err != nil {
		return nil, err
	}
	next, err := c.accountOf(cur.ID)
	if err != nil {
		return nil, err
	}
	changes := []map[string]any{}
	before, err := c.depotCodes(cur.DepotIDs)
	if err != nil {
		return nil, err
	}
	after, err := c.depotCodes(next.DepotIDs)
	if err != nil {
		return nil, err
	}
	for _, f := range [][3]string{{"email", cur.Email, next.Email}, {"name", cur.Name, next.Name}, {"role", cur.Role, next.Role},
		{"driver", cur.DriverName, next.DriverName}, {"depots", before, after}} {
		if f[1] != f[2] {
			changes = append(changes, map[string]any{"field": f[0], "from": f[1], "to": f[2]})
		}
	}
	c.audit("user.update", "user", cur.ID, "Edited user "+next.Email, map[string]any{"changes": changes})
	return next, nil
}

func (c *Ctx) depotCodes(ids []int64) (string, error) {
	codes := []string{}
	for _, id := range ids {
		var code string
		if err := c.db.QueryRow("SELECT code FROM depots WHERE id=?", id).Scan(&code); err != nil {
			return "", err
		}
		codes = append(codes, code)
	}
	return strings.Join(codes, ", "), nil
}

func (c *Ctx) versionIn() (int, error) {
	var in struct {
		Version int `json:"version"`
	}
	err := c.decode(&in)
	return in.Version, err
}

// asItIs answers a write that finds things as it wants them, as a press repeated after a lost answer does: no
// second row in the log and no raised version that somebody else has read.
func (c *Ctx) asItIs(out any, err error) (any, error) {
	c.NoAudit()
	return out, err
}

func (c *Ctx) setActive(cur account, active bool, action, summary string) (any, error) {
	if _, err := c.db.Exec("UPDATE users SET active=?,version=version+1,updated_at=? WHERE id=?", active, stamp(c.now()), cur.ID); err != nil {
		return nil, err
	}
	c.audit(action, "user", cur.ID, summary+cur.Email, nil)
	return c.accountOf(cur.ID)
}

// userDeactivate is POST /api/users/{id}/deactivate: the account's sessions end at once.
func (s *Server) userDeactivate(c *Ctx) (any, error) {
	version, err := c.versionIn()
	if err != nil {
		return nil, err
	}
	cur, err := c.accountForWrite(version)
	if err != nil {
		return nil, err
	}
	if !cur.Active {
		return nil, apiError(409, "wrongState", cur.Name+" is already deactivated.", cur.Name+" er allerede deaktivert.")
	}
	if err := c.keepAnAdmin(cur); err != nil {
		return nil, err
	}
	if cur.ID == c.u.ID {
		return nil, apiError(409, "ownAccount", "You cannot deactivate your own account.", "Du kan ikke deaktivere din egen konto.")
	}
	if err := klar.EndSessions(c.db, cur.ID); err != nil {
		return nil, err
	}
	return c.setActive(cur, false, "user.deactivate", "Deactivated user ")
}

// userReactivate is POST /api/users/{id}/reactivate.
func (s *Server) userReactivate(c *Ctx) (any, error) {
	version, err := c.versionIn()
	if err != nil {
		return nil, err
	}
	cur, err := c.accountForWrite(version)
	if err != nil {
		return nil, err
	}
	if cur.Active {
		return nil, apiError(409, "wrongState", cur.Name+" is already active.", cur.Name+" er allerede aktiv.")
	}
	if cur.Role == "driver" {
		var p problems
		if err := c.checkLinkedDriver(&p, cur.DriverID, cur.ID); err != nil {
			return nil, err
		}
		if len(p) > 0 {
			return nil, apiError(409, "driverTaken", p[0].En, p[0].NB)
		}
	}
	return c.setActive(cur, true, "user.reactivate", "Reactivated user ")
}

// userPassword is POST /api/users/{id}/password: a new password for somebody else; the
// person is signed out everywhere. One's own goes through /api/session/password, which asks
// for the current one.
func (s *Server) userPassword(c *Ctx) (any, error) {
	var in struct {
		Version  int    `json:"version"`
		Password string `json:"password"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.accountForWrite(in.Version)
	if err != nil {
		return nil, err
	}
	if cur.ID == c.u.ID {
		return nil, apiError(409, "ownAccount", "Change your own password under Settings.", "Endre ditt eget passord under Innstillinger.")
	}
	var p problems
	checkNewPassword(&p, in.Password)
	if len(p) > 0 {
		return nil, validation(p...)
	}
	if _, err := c.db.Exec("UPDATE users SET password=?,version=version+1,updated_at=? WHERE id=?", hashPassword(in.Password), stamp(c.now()), cur.ID); err != nil {
		return nil, err
	}
	if err := klar.EndSessions(c.db, cur.ID); err != nil {
		return nil, err
	}
	c.audit("user.password", "user", cur.ID, "Set a new password for "+cur.Email, nil)
	return c.accountOf(cur.ID)
}

// roleList is GET /api/roles: the table of plan section 2 as the server enforces it.
func (s *Server) roleList(c *Ctx) (any, error) {
	names := []string{}
	for permission := range permissions {
		names = append(names, permission)
	}
	sort.Strings(names)
	roles := []map[string]any{}
	for _, role := range roleNames {
		roles = append(roles, map[string]any{"role": role, "permissions": (&user{Role: role}).permissionList()})
	}
	return map[string]any{"permissions": names, "roles": roles}, nil
}
