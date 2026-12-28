package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"fmt"
	"slices"
	"sort"
	"strings"
	"sync"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Administration (S22): users, the role matrix, the profile. The permission set of a role is
// read from role_permissions and cached; PUT /api/roles reloads the cache in the same
// request, so a change takes effect on the next one.

// rolePermissionsSQL is migration 16: the table, filled from the Go map of permissions.go.
func rolePermissionsSQL() string {
	var b strings.Builder
	b.WriteString("CREATE TABLE role_permissions(role TEXT NOT NULL, permission TEXT NOT NULL, PRIMARY KEY(role, permission));\n")
	keys := make([]string, 0, len(permissions))
	for p := range permissions {
		keys = append(keys, p)
	}
	sort.Strings(keys)
	for _, p := range keys {
		for _, r := range permissions[p] {
			fmt.Fprintf(&b, "INSERT INTO role_permissions(role,permission) VALUES('%s','%s');\n", r, p)
		}
	}
	return b.String()
}

var (
	grantMu sync.RWMutex
	grants  map[string]map[string]bool // permission -> role -> true; nil until loaded
)

// loadGrants reads role_permissions into the cache.
func loadGrants(db DB) error {
	rows, err := db.Query(`SELECT role,permission FROM role_permissions`)
	if err != nil {
		return err
	}
	defer rows.Close()
	next := map[string]map[string]bool{}
	for rows.Next() {
		var role, perm string
		if err := rows.Scan(&role, &perm); err != nil {
			return err
		}
		if next[perm] == nil {
			next[perm] = map[string]bool{}
		}
		next[perm][role] = true
	}
	if err := rows.Err(); err != nil {
		return err
	}
	grantMu.Lock()
	grants = next
	grantMu.Unlock()
	return nil
}

func cachedGrant(role, permission string) (allowed, known bool) {
	grantMu.RLock()
	defer grantMu.RUnlock()
	if grants == nil {
		return false, false
	}
	return grants[permission][role], true
}

// ---- users ----

// UserRow is one line of the users table. Version is a digest of what the user form edits: a save names
// the one it was made from, and a sign-in, which also writes the row, does not change it.
type UserRow struct {
	ID        int64  `json:"id"`
	Email     string `json:"email"`
	Name      string `json:"name"`
	Role      string `json:"role"`
	Active    bool   `json:"active"`
	LastLogin string `json:"lastLoginAt"`
	Created   string `json:"createdAt"`
	Version   string `json:"version"`
}

const userColumns = `id,email,name,role,active,COALESCE(last_login_at,''),created_at`

func scanUser(r interface{ Scan(...any) error }) (*UserRow, error) {
	var u UserRow
	err := r.Scan(&u.ID, &u.Email, &u.Name, &u.Role, &u.Active, &u.LastLogin, &u.Created)
	digest := sha256.Sum256([]byte(u.Name + "\n" + u.Email + "\n" + u.Role))
	u.Version = hex.EncodeToString(digest[:])[:16]
	return &u, err
}

func loadUserRow(db DB, id int64) (*UserRow, error) {
	u, err := scanUser(db.QueryRow(`SELECT `+userColumns+` FROM users WHERE id=?`, id))
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That user does not exist.")
	}
	return u, err
}

func listUsers(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT ` + userColumns + ` FROM users ORDER BY name COLLATE NOCASE`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []*UserRow{}
	for rows.Next() {
		u, err := scanUser(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, u)
	}
	return map[string]any{"items": out, "total": len(out)}, rows.Err()
}

type userInput struct {
	Name     string `json:"name"`
	Email    string `json:"email"`
	Role     string `json:"role"`
	Password string `json:"password"`
	Version  string `json:"version"`
}

func (in *userInput) validate(db DB, id int64, needPassword bool) error {
	v := fieldErrors{}
	in.Name, in.Email = strings.TrimSpace(in.Name), strings.ToLower(strings.TrimSpace(in.Email))
	if in.Name == "" {
		v.add("name", "Enter a name.")
	}
	if !emailPattern.MatchString(in.Email) {
		v.add("email", "Enter an email address.")
	} else {
		var n int
		if err := db.QueryRow(`SELECT COUNT(*) FROM users WHERE email=? AND id<>?`, in.Email, id).Scan(&n); err == nil && n > 0 {
			v.add("email", "Another user has this email address.")
		}
	}
	if !validRole(in.Role) {
		v.add("role", "Choose one of the roles.")
	}
	if (needPassword || in.Password != "") && len([]rune(in.Password)) < 10 {
		v.add("password", "Use at least 10 characters.")
	}
	return v.err()
}

func createUser(c *Ctx) (any, error) {
	var in userInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if err := in.validate(c.db, 0, true); err != nil {
		return nil, err
	}
	res, err := c.db.Exec(`INSERT INTO users(email,name,role,password,created_at) VALUES(?,?,?,?,?)`,
		in.Email, in.Name, in.Role, hashPassword(in.Password), c.stamp())
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.audit("user.create", "user", id, in.Name+" ("+in.Role+")"); err != nil {
		return nil, err
	}
	c.status = 201
	return loadUserRow(c.db, id)
}

// activeAdmins counts the active users that hold user.manage, leaving out one id.
func activeAdmins(db DB, except int64) (int, error) {
	rows, err := db.Query(`SELECT role FROM users WHERE active=1 AND id<>?`, except)
	if err != nil {
		return 0, err
	}
	defer rows.Close()
	n := 0
	for rows.Next() {
		var role string
		if err := rows.Scan(&role); err != nil {
			return 0, err
		}
		if roleHas(role, "user.manage") {
			n++
		}
	}
	return n, rows.Err()
}

func updateUser(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	cur, err := loadUserRow(c.db, id)
	if err != nil {
		return nil, err
	}
	var in userInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if err := in.validate(c.db, id, false); err != nil {
		return nil, err
	}
	if in.Role != cur.Role && roleHas(cur.Role, "user.manage") && !roleHas(in.Role, "user.manage") {
		if id == c.user.ID {
			return nil, fail(409, "self", "You cannot take user management from your own account.")
		}
		if n, err := activeAdmins(c.db, id); err != nil {
			return nil, err
		} else if n == 0 && cur.Active {
			return nil, fail(409, "lastAdmin", "The last administrator keeps the role.")
		}
	}
	if in.Version != cur.Version {
		p := fail(409, "conflict", "Someone else changed this user. Review their version before saving.").(*Problem)
		p.Current = cur
		return nil, p
	}
	if _, err := c.db.Exec(`UPDATE users SET name=?,email=?,role=? WHERE id=?`, in.Name, in.Email, in.Role, id); err != nil {
		return nil, err
	}
	if in.Password != "" {
		if err := storePassword(c.db, id, in.Password); err != nil {
			return nil, err
		}
	}
	var changes []klar.Change
	for _, f := range [][3]string{{"name", cur.Name, in.Name}, {"email", cur.Email, in.Email}, {"role", cur.Role, in.Role}} {
		if f[1] != f[2] {
			changes = append(changes, klar.Change{Field: f[0], From: f[1], To: f[2]})
		}
	}
	if err := c.Audit("user.update", "user", id, in.Name, changes); err != nil {
		return nil, err
	}
	return loadUserRow(c.db, id)
}

// asItIs answers a press that finds things as it wants them: pressed again after its answer was lost, or after
// a colleague did it. Nothing is changed, and nothing is told in the log.
func (c *Ctx) asItIs(out any, err error) (any, error) {
	c.NoAudit()
	return out, err
}

func setUserActive(active bool) handler {
	return func(c *Ctx) (any, error) {
		id, err := c.id()
		if err != nil {
			return nil, err
		}
		cur, err := loadUserRow(c.db, id)
		if err != nil {
			return nil, err
		}
		if cur.Active == active {
			return c.asItIs(cur, nil)
		}
		if !active {
			if id == c.user.ID {
				return nil, fail(409, "self", "You cannot deactivate your own account.")
			}
			if roleHas(cur.Role, "user.manage") {
				if n, err := activeAdmins(c.db, id); err != nil {
					return nil, err
				} else if n == 0 {
					return nil, fail(409, "lastAdmin", "The last active administrator cannot be deactivated.")
				}
			}
		}
		if _, err := c.db.Exec(`UPDATE users SET active=? WHERE id=?`, boolInt(active), id); err != nil {
			return nil, err
		}
		action := "user.activate"
		if !active {
			action = "user.deactivate"
			if err := klar.EndSessions(c.db, id); err != nil {
				return nil, err
			}
		}
		if err := c.audit(action, "user", id, cur.Name); err != nil {
			return nil, err
		}
		return loadUserRow(c.db, id)
	}
}

// storePassword gives a user a new password and signs them out everywhere.
func storePassword(db DB, id int64, password string) error {
	if _, err := db.Exec(`UPDATE users SET password=? WHERE id=?`, hashPassword(password), id); err != nil {
		return err
	}
	return klar.EndSessions(db, id)
}

func setUserPassword(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	cur, err := loadUserRow(c.db, id)
	if err != nil {
		return nil, err
	}
	var in struct {
		Password string `json:"password"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if len([]rune(in.Password)) < 10 {
		return nil, fieldErrors{"password": "Use at least 10 characters."}.err()
	}
	if err := storePassword(c.db, id, in.Password); err != nil {
		return nil, err
	}
	if id == c.user.ID {
		if err := c.SignIn(id); err != nil {
			return nil, err
		}
	}
	return cur, c.audit("user.password", "user", id, cur.Name)
}

// ---- profile ----

func putProfile(c *Ctx) (any, error) {
	var in struct {
		Name string `json:"name"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	in.Name = strings.TrimSpace(in.Name)
	if in.Name == "" {
		return nil, fieldErrors{"name": "Enter a name."}.err()
	}
	if in.Name == c.user.Name {
		return c.asItIs(c.srv.sessionBody(c))
	}
	if _, err := c.db.Exec(`UPDATE users SET name=? WHERE id=?`, in.Name, c.user.ID); err != nil {
		return nil, err
	}
	if err := c.Audit("user.profile", "user", c.user.ID, in.Name, []klar.Change{{Field: "name", From: c.user.Name, To: in.Name}}); err != nil {
		return nil, err
	}
	c.user.Name = in.Name
	return c.srv.sessionBody(c)
}

func changeOwnPassword(c *Ctx) (any, error) {
	var in struct {
		Current string `json:"current"`
		New     string `json:"new"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var hash string
	if err := c.db.QueryRow(`SELECT password FROM users WHERE id=?`, c.user.ID).Scan(&hash); err != nil {
		return nil, err
	}
	v := fieldErrors{}
	if !klar.CheckPassword(in.Current, hash) {
		v.add("current", "That is not your current password.")
	}
	if len([]rune(in.New)) < 10 {
		v.add("new", "Use at least 10 characters.")
	}
	if err := v.err(); err != nil {
		return nil, err
	}
	if err := storePassword(c.db, c.user.ID, in.New); err != nil {
		return nil, err
	}
	if err := c.SignIn(c.user.ID); err != nil { // this browser stays signed in, the others do not
		return nil, err
	}
	if err := c.audit("user.password", "user", c.user.ID, c.user.Name); err != nil {
		return nil, err
	}
	return map[string]any{"ok": true}, nil
}

// ---- roles ----

// rolesOut is the matrix, and the version a save has to name: a digest of what the matrix says, so it
// changes with every permission and needs no counter.
type rolesOut struct {
	Roles       []string   `json:"roles"`
	Permissions []grantOut `json:"permissions"`
	Version     string     `json:"version"`
}

type grantOut struct {
	Permission string   `json:"permission"`
	Roles      []string `json:"roles"`
}

func listRoles(_ *Ctx) (any, error) { return currentRoles(), nil }

func currentRoles() rolesOut {
	keys := make([]string, 0, len(permissions))
	for p := range permissions {
		keys = append(keys, p)
	}
	sort.Strings(keys)
	items, digest := []grantOut{}, sha256.New()
	for _, p := range keys {
		held := []string{}
		for _, r := range roles {
			if roleHas(r, p) {
				held = append(held, r)
			}
		}
		items = append(items, grantOut{Permission: p, Roles: held})
		fmt.Fprintf(digest, "%s:%s\n", p, strings.Join(held, ","))
	}
	return rolesOut{Roles: roles, Permissions: items, Version: hex.EncodeToString(digest.Sum(nil))[:16]}
}

// rolesOf is a set of roles in a fixed order.
func rolesOf(roles []string) []string {
	return slices.Compact(slices.Sorted(slices.Values(roles)))
}

func heldBy(m rolesOut, permission string) []string {
	for _, p := range m.Permissions {
		if p.Permission == permission {
			return rolesOf(p.Roles)
		}
	}
	return nil
}

// putRoles replaces the matrix. The admin keeps every permission; unknown roles and permissions
// are refused, and so is a save made from a matrix that someone else has changed since; the cache is
// reloaded before the answer.
func putRoles(c *Ctx) (any, error) {
	var in struct {
		Permissions []struct {
			Permission string   `json:"permission"`
			Roles      []string `json:"roles"`
		} `json:"permissions"`
		Version string `json:"version"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	seen := map[string]bool{}
	for _, p := range in.Permissions {
		if _, ok := permissions[p.Permission]; !ok {
			return nil, fail(422, "unknownPermission", "Unknown permission "+p.Permission+".")
		}
		seen[p.Permission] = true
		hasAdmin := false
		for _, r := range p.Roles {
			if !validRole(r) {
				return nil, fail(422, "unknownRole", "Unknown role "+r+".")
			}
			hasAdmin = hasAdmin || r == roleAdmin
		}
		if !hasAdmin {
			return nil, fail(422, "adminFixed", "The administrator keeps every permission.")
		}
	}
	if len(seen) != len(permissions) {
		return nil, fail(422, "incomplete", "Send every permission.")
	}
	// The matrix may already say what is asked for: the answer to the first press was lost, or two agree. The
	// version is a digest of the matrix and comes back when a change is taken back, so it cannot tell one press
	// from the next; the page sends each with a key of its own, and a second run is answered as the first.
	cur := currentRoles()
	same := true
	for _, p := range in.Permissions {
		same = same && slices.Equal(rolesOf(p.Roles), heldBy(cur, p.Permission))
	}
	if same {
		return c.asItIs(cur, nil)
	}
	if in.Version != cur.Version {
		p := fail(409, "conflict", "Someone else changed the roles. Review their changes before saving.").(*Problem)
		p.Current = cur
		return nil, p
	}
	var before, after []string
	old, _ := c.db.Query(`SELECT role||':'||permission FROM role_permissions`)
	for old.Next() {
		var s string
		_ = old.Scan(&s)
		before = append(before, s)
	}
	_ = old.Close()
	if _, err := c.db.Exec(`DELETE FROM role_permissions`); err != nil {
		return nil, err
	}
	for _, p := range in.Permissions {
		for _, r := range p.Roles {
			after = append(after, r+":"+p.Permission)
			if _, err := c.db.Exec(`INSERT OR IGNORE INTO role_permissions(role,permission) VALUES(?,?)`, r, p.Permission); err != nil {
				return nil, err
			}
		}
	}
	if err := loadGrants(c.db); err != nil {
		return nil, err
	}
	added, removed := setDiff(after, before), setDiff(before, after)
	if err := c.Audit("role.update", "system", 0, fmt.Sprintf("%d granted, %d removed", len(added), len(removed)),
		[]klar.Change{{Field: "granted", From: "", To: strings.Join(added, ", ")}, {Field: "removed", From: strings.Join(removed, ", "), To: ""}}); err != nil {
		return nil, err
	}
	return listRoles(c)
}

func setDiff(a, b []string) []string {
	in := map[string]bool{}
	for _, s := range b {
		in[s] = true
	}
	var out []string
	for _, s := range a {
		if !in[s] {
			out = append(out, s)
		}
	}
	sort.Strings(out)
	return out
}

func (s *Server) adminRoutes() {
	a, h := s.app, s.handle
	a.Route("GET /api/users", "user.manage", h(listUsers))
	a.Route("POST /api/users", "user.manage", h(createUser))
	a.Route("PUT /api/users/{id}", "user.manage", h(updateUser))
	a.Route("POST /api/users/{id}/deactivate", "user.manage", h(setUserActive(false)))
	a.Route("POST /api/users/{id}/activate", "user.manage", h(setUserActive(true)))
	a.Route("POST /api/users/{id}/password", "user.manage", h(setUserPassword))
	a.Route("GET /api/roles", "user.manage", h(listRoles))
	a.Route("PUT /api/roles", "role.manage", h(putRoles))
	a.Route("PUT /api/session/profile", klar.SignedIn, h(putProfile))
	a.Route("POST /api/session/password", klar.SignedIn, h(changeOwnPassword))
	a.Route("GET /api/audit/export.csv", "audit.read", h(exportAudit))
}
