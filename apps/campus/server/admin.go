package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Administration (S22): users, the roles map, the audit list and the school settings. Roles are
// code (the `permissions` map): nothing here edits them.

var staffRoles = []string{roleAdministrator, roleRegistrar, roleTeacher, roleBursar}

const minPasswordLength = 12

func (s *Server) usersList(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `u.id,u.name,u.email,u.role,u.active,u.staff_id,u.guardian_id,u.version`,
		From:    `users u`,
		Sorts:   map[string]string{"name": "lower(u.name)", "email": "lower(u.email)", "role": "u.role"},
		Sort:    "name", Key: "u.id",
	}
	l.Where("u.name<>'System'")
	roles, err := c.Values("role", roleAdministrator, roleRegistrar, roleTeacher, roleBursar, roleGuardian)
	if err != nil {
		return nil, err
	}
	klar.In(l, "u.role", roles)
	active, err := c.Bool("active")
	if err != nil {
		return nil, err
	}
	if active != nil {
		l.Where("u.active=?", *active)
	}
	c.searchPeople(l, "u.name", "u.email")
	return c.Page(l, func(rows *sql.Rows) (any, error) {
		var id, version int64
		var name, email, role string
		var active bool
		var staff, guardian sql.NullInt64
		if err := rows.Scan(&id, &name, &email, &role, &active, &staff, &guardian, &version); err != nil {
			return nil, err
		}
		return map[string]any{"id": id, "name": name, "email": email, "role": role, "active": active,
			"staffId": nullInt(staff), "guardianId": nullInt(guardian), "version": version}, nil
	})
}

type userIn struct {
	Version  int64  `json:"version"`
	Name     string `json:"name"`
	Email    string `json:"email"`
	Role     string `json:"role"`
	Password string `json:"password"`
	StaffID  *int64 `json:"staffId"`
	Active   *bool  `json:"active"`
}

func (c *Ctx) userState(id int64) (map[string]any, error) {
	var name, email, role string
	var active bool
	var staff, guardian sql.NullInt64
	var version int64
	err := c.DB.QueryRow(`SELECT name,email,role,active,staff_id,guardian_id,version FROM users WHERE id=?`, id).
		Scan(&name, &email, &role, &active, &staff, &guardian, &version)
	if err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "name": name, "email": email, "role": role, "active": active,
		"staffId": nullInt(staff), "guardianId": nullInt(guardian), "version": version}, nil
}

func (c *Ctx) validateUser(in *userIn, id int64, creating bool) error {
	v := c.Fields()
	in.Name, in.Email = strings.TrimSpace(in.Name), strings.ToLower(strings.TrimSpace(in.Email))
	if in.Name == "" {
		v.Add("name", "Required.", "Må fylles ut.")
	}
	if !strings.Contains(in.Email, "@") || strings.ContainsAny(in.Email, " \t") {
		v.Add("email", "Enter an email address.", "Skriv inn en e-postadresse.")
	} else {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM users WHERE lower(email)=? AND id<>?`, in.Email, id).Scan(&n)
		if n > 0 {
			v.Add("email", "Another user has this email.", "En annen bruker har denne e-postadressen.")
		}
	}
	if !contains(staffRoles, in.Role) {
		v.Add("role", "Choose administrator, registrar or teacher.", "Velg administrator, registrar eller lærer.")
	}
	if creating || in.Password != "" {
		if utf8.RuneCountInString(in.Password) < minPasswordLength {
			v.Add("password", "Use at least 12 characters.", "Bruk minst 12 tegn.")
		}
	}
	if in.StaffID != nil && *in.StaffID != 0 {
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM staff WHERE id=?`, *in.StaffID).Scan(&n)
		if n == 0 {
			v.Add("staffId", "Choose a member of staff.", "Velg en ansatt.")
		}
	}
	return v.Err()
}

func (s *Server) userCreate(c *Ctx) (any, error) {
	var in userIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if err := c.validateUser(&in, 0, true); err != nil {
		return nil, err
	}
	var staff any
	if in.StaffID != nil && *in.StaffID != 0 {
		staff = *in.StaffID
	}
	res, err := c.DB.Exec(`INSERT INTO users(email,name,role,password_hash,active,staff_id) VALUES(?,?,?,?,1,?)`,
		in.Email, in.Name, in.Role, hashPassword(in.Password), staff)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.Audit("user.create", "user", id, "User created: "+in.Name+" ("+in.Role+")", map[string]any{"email": in.Email, "role": in.Role}); err != nil {
		return nil, err
	}
	return c.userState(id)
}

// otherAdministrators counts the active administrators besides `id`.
func (c *Ctx) otherAdministrators(id int64) int {
	var n int
	_ = c.DB.QueryRow(`SELECT count(*) FROM users WHERE role=? AND active=1 AND id<>? AND name<>'System'`, roleAdministrator, id).Scan(&n)
	return n
}

func (s *Server) userUpdate(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in userIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	before, err := c.userState(id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if in.Version < 1 {
		return nil, c.Invalid("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if before["role"] == roleGuardian {
		return nil, c.Fail(409, "guardianAccount", "A guardian account is managed from the guardian's record.", "En vergekonto styres fra vergens oppføring.")
	}
	if err = c.validateUser(&in, id, false); err != nil {
		return nil, err
	}
	active := in.Active == nil || *in.Active
	if !active && id == c.User.ID {
		return nil, c.Fail(409, "selfDeactivate", "You cannot deactivate yourself.", "Du kan ikke deaktivere deg selv.")
	}
	wasAdmin := before["role"] == roleAdministrator && before["active"] == true
	if wasAdmin && (in.Role != roleAdministrator || !active) && c.otherAdministrators(id) == 0 {
		return nil, c.Fail(409, "lastAdministrator", "The last administrator cannot be demoted or deactivated.", "Den siste administratoren kan ikke endres eller deaktiveres.")
	}
	staff := before["staffId"] // unchanged unless the body names one (0 clears it)
	if in.StaffID != nil {
		staff = nil
		if *in.StaffID != 0 {
			staff = *in.StaffID
		}
	}
	res, err := c.DB.Exec(`UPDATE users SET name=?,email=?,role=?,active=?,staff_id=?,version=version+1 WHERE id=? AND version=?`,
		in.Name, in.Email, in.Role, active, staff, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, _ := c.userState(id)
		return nil, changedFirst(c, "user", current)
	}
	if in.Password != "" {
		if _, err = c.DB.Exec(`UPDATE users SET password_hash=? WHERE id=?`, hashPassword(in.Password), id); err != nil {
			return nil, err
		}
	}
	after, _ := c.userState(id)
	var changes []change
	for _, k := range []string{"name", "email", "role", "active", "staffId"} {
		if before[k] != after[k] {
			changes = append(changes, change{Field: k, From: before[k], To: after[k]})
		}
	}
	if in.Password != "" {
		changes = append(changes, change{Field: "password", From: "", To: "changed"})
	}
	if err = c.Audit("user.update", "user", id, "User changed: "+in.Name, changes); err != nil {
		return nil, err
	}
	return after, nil
}

// permissionAreas groups the permission names for the matrix: the part before the dot.
func (s *Server) rolesGet(c *Ctx) (any, error) {
	names := make([]string, 0, len(permissions))
	for p := range permissions {
		names = append(names, p)
	}
	sort.Strings(names)
	list := make([]map[string]any, 0, len(names))
	for _, p := range names {
		roles := append([]string{}, permissions[p]...)
		sort.Strings(roles)
		list = append(list, map[string]any{"name": p, "area": strings.SplitN(p, ".", 2)[0], "roles": roles})
	}
	return map[string]any{"roles": []string{roleAdministrator, roleRegistrar, roleTeacher, roleBursar, roleGuardian}, "permissions": list}, nil
}

func (s *Server) auditList(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: `a.id,a.at,a.user_id,a.user_name,a.action,a.entity,a.entity_id,a.summary,a.detail`,
		From:    `klar_audit a`,
		Sorts:   map[string]string{"at": "a.at"},
		Sort:    "at", Desc: true, Key: "a.id",
	}
	for _, f := range []struct{ param, column string }{{"entity", "a.entity"}, {"action", "a.action"}} {
		if v := c.Param(f.param); v != "" {
			l.Where(f.column+"=?", v)
		}
	}
	users, err := c.Ints("user")
	if err != nil {
		return nil, err
	}
	klar.In(l, "a.user_id", users)
	from, err := c.Date("from")
	if err != nil {
		return nil, err
	}
	to, err := c.Date("to")
	if err != nil {
		return nil, err
	}
	if from != "" {
		l.Where("substr(a.at,1,10)>=?", from)
	}
	if to != "" {
		l.Where("substr(a.at,1,10)<=?", to)
	}
	// the search reads what the reader sees
	c.searchPeople(l, c.Say("say_stored('en',a.action,a.summary)", "say_stored('nb',a.action,a.summary)"), "a.user_name")
	return c.Page(l, func(rows *sql.Rows) (any, error) {
		var id int64
		var user, entityID sql.NullInt64
		var at, name, action, entity, summary, detail string
		if err := rows.Scan(&id, &at, &user, &name, &action, &entity, &entityID, &summary, &detail); err != nil {
			return nil, err
		}
		return map[string]any{"id": id, "at": at, "userId": nullInt(user), "user": name, "action": action, "entity": entity,
			"entityId": nullInt(entityID), "summary": c.stored(action, summary), "detail": rawJSON(detail)}, nil
	})
}

// ---- the school ----

type bandIn struct {
	Mark  string `json:"mark"`
	MinBp int64  `json:"minBp"`
}

type schoolIn struct {
	Version                   int64    `json:"version"`
	RegisterLockDays          int64    `json:"registerLockDays"`
	AbsenceLimitBp            int64    `json:"absenceLimitBp"`
	AbsenceWarnBp             int64    `json:"absenceWarnBp"`
	AbsenceLimitFromYear      int64    `json:"absenceLimitFromYear"`
	PortalShowsRunningAverage bool     `json:"portalShowsRunningAverage"`
	Bands                     []bandIn `json:"bands"`
}

func (s *Server) schoolGet(c *Ctx) (any, error) {
	var name string
	var version, lock, limit, warn, from, scale int64
	var portal bool
	err := c.DB.QueryRow(`SELECT name,version,register_lock_days,absence_limit_bp,absence_warn_bp,absence_limit_from_year,portal_shows_running_average,COALESCE(grade_scale_id,0) FROM school_settings WHERE id=1`).
		Scan(&name, &version, &lock, &limit, &warn, &from, &portal, &scale)
	if err != nil {
		return nil, err
	}
	bands, err := rowsToList(c.DB, `SELECT mark,min_bp FROM grade_bands WHERE scale_id=? ORDER BY min_bp DESC,id`, []string{"mark", "minBp"}, scale)
	if err != nil {
		return nil, err
	}
	terms, err := rowsToList(c.DB, `SELECT id,name,starts_on,ends_on,status,version FROM terms ORDER BY starts_on`, []string{"id", "name", "startsOn", "endsOn", "status", "version"})
	if err != nil {
		return nil, err
	}
	periods, err := rowsToList(c.DB, `SELECT number,starts_min,ends_min FROM periods ORDER BY number`, []string{"number", "startsMin", "endsMin"})
	if err != nil {
		return nil, err
	}
	return map[string]any{"name": name, "version": version, "registerLockDays": lock, "absenceLimitBp": limit, "absenceWarnBp": warn,
		"absenceLimitFromYear": from, "portalShowsRunningAverage": portal, "bands": bands, "terms": terms, "periods": periods}, nil
}

// checkBands puts a problem on the band it belongs to (`bands.<mark>`): a limit is 0 to 100 percent, and a
// mark starts lower than the next higher mark, or that mark could never be reached.
func checkBands(v *klar.Fields, list []bandIn) {
	bands := append([]bandIn{}, list...)
	sort.Slice(bands, func(i, j int) bool { return bands[i].Mark > bands[j].Mark })
	for i, b := range bands {
		switch {
		case b.MinBp < 0 || b.MinBp > 10000:
			v.Add("bands."+b.Mark, "Use a number from 0 to 100.", "Bruk et tall fra 0 til 100.")
		case i > 0 && b.MinBp >= bands[i-1].MinBp && bands[i-1].MinBp >= 0:
			above := bands[i-1]
			v.Add("bands."+b.Mark, fmt.Sprintf("Must be lower than the limit of mark %s, %s %%.", above.Mark, percentText(above.MinBp, ".")),
				fmt.Sprintf("Må være lavere enn grensen for karakteren %s, %s %%.", above.Mark, percentText(above.MinBp, ",")))
		}
	}
}

// percentText writes basis points as percent, with the decimals only when there are any.
func percentText(bp int64, point string) string {
	text := fmt.Sprintf("%d%s%02d", bp/100, point, bp%100)
	return strings.TrimSuffix(strings.TrimRight(text, "0"), point)
}

func (s *Server) schoolPut(c *Ctx) (any, error) {
	var in schoolIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	v := c.Fields()
	if in.Version < 1 {
		v.Add("version", "Send the version you read.", "Send versjonen du leste.")
	}
	if in.RegisterLockDays < 0 || in.RegisterLockDays > 60 {
		v.Add("registerLockDays", "Use 0 to 60 days.", "Bruk 0 til 60 dager.")
	}
	if in.AbsenceLimitBp < 100 || in.AbsenceLimitBp > 5000 {
		v.Add("absenceLimitBp", "Use 1 to 50 percent.", "Bruk 1 til 50 prosent.")
	}
	if in.AbsenceWarnBp < 0 || in.AbsenceWarnBp >= in.AbsenceLimitBp {
		v.Add("absenceWarnBp", "The warning level must be below the limit.", "Varselnivået må ligge under grensen.")
	}
	if in.AbsenceLimitFromYear < 1 || in.AbsenceLimitFromYear > 13 {
		v.Add("absenceLimitFromYear", "Use a year from 1 to 13.", "Bruk et årstrinn fra 1 til 13.")
	}
	var scale int64
	_ = c.DB.QueryRow(`SELECT COALESCE(grade_scale_id,0) FROM school_settings WHERE id=1`).Scan(&scale)
	known := map[string]bool{}
	rows, err := c.DB.Query(`SELECT mark FROM grade_bands WHERE scale_id=?`, scale)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var m string
		if rows.Scan(&m) == nil {
			known[m] = true
		}
	}
	rows.Close()
	if len(in.Bands) > 0 {
		seen := map[string]bool{}
		for _, b := range in.Bands {
			if !known[b.Mark] || seen[b.Mark] {
				v.Add("bands", "The bands must be the marks of the scale, each once.", "Båndene må være karakterene i skalaen, hver én gang.")
				break
			}
			seen[b.Mark] = true
		}
		if len(seen) != len(known) {
			v.Add("bands", "Send every band of the scale.", "Send alle båndene i skalaen.")
		}
		checkBands(v, in.Bands)
	}
	if err = v.Err(); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE school_settings SET register_lock_days=?,absence_limit_bp=?,absence_warn_bp=?,absence_limit_from_year=?,portal_shows_running_average=?,version=version+1 WHERE id=1 AND version=?`,
		in.RegisterLockDays, in.AbsenceLimitBp, in.AbsenceWarnBp, in.AbsenceLimitFromYear, in.PortalShowsRunningAverage, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, _ := s.schoolGet(c)
		return nil, changedFirst(c, "setting", current)
	}
	for _, b := range in.Bands {
		if _, err = c.DB.Exec(`UPDATE grade_bands SET min_bp=? WHERE scale_id=? AND mark=?`, b.MinBp, scale, b.Mark); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("school.update", "school", 1, "School settings changed", in); err != nil {
		return nil, err
	}
	return s.schoolGet(c)
}

type termDatesIn struct {
	Version  int64  `json:"version"`
	StartsOn string `json:"startsOn"`
	EndsOn   string `json:"endsOn"`
}

// termDates is PUT /api/terms/{id}/dates: only while the term is planned, and never overlapping another.
func (s *Server) termDates(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in termDatesIn
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	t, err := loadTerm(c.DB, id)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if t.status != "planned" {
		return nil, c.Fail(409, "termNotPlanned", "The dates can only change while the term is planned.", "Datoene kan bare endres mens terminen er planlagt.")
	}
	v := c.Fields()
	a, errA := time.Parse("2006-01-02", in.StartsOn)
	b, errB := time.Parse("2006-01-02", in.EndsOn)
	if errA != nil {
		v.Add("startsOn", "Enter a date.", "Skriv inn en dato.")
	}
	if errB != nil {
		v.Add("endsOn", "Enter a date.", "Skriv inn en dato.")
	}
	if errA == nil && errB == nil {
		if !b.After(a) {
			v.Add("endsOn", "The end must be after the start.", "Slutten må komme etter starten.")
		}
		var n int
		_ = c.DB.QueryRow(`SELECT count(*) FROM terms WHERE id<>? AND starts_on<=? AND ends_on>=?`, id, in.EndsOn, in.StartsOn).Scan(&n)
		if n > 0 {
			v.Add("startsOn", "The dates overlap another term.", "Datoene overlapper en annen termin.")
		}
	}
	if err = v.Err(); err != nil {
		return nil, err
	}
	res, err := c.DB.Exec(`UPDATE terms SET starts_on=?,ends_on=?,version=version+1 WHERE id=? AND version=?`, in.StartsOn, in.EndsOn, id, in.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		current, _ := loadTerm(c.DB, id)
		return nil, changedFirst(c, "term", map[string]any{"id": id, "version": current.version, "startsOn": current.startsOn, "endsOn": current.endsOn})
	}
	if err = c.Audit("term.dates", "term", id, "Term dates changed: "+t.name,
		[]change{{Field: "startsOn", From: t.startsOn, To: in.StartsOn}, {Field: "endsOn", From: t.endsOn, To: in.EndsOn}}); err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "version": t.version + 1, "startsOn": in.StartsOn, "endsOn": in.EndsOn}, nil
}

// rawJSON passes a stored JSON text through as JSON, and anything else as a string.
func rawJSON(s string) any {
	if json.Valid([]byte(s)) {
		return json.RawMessage(s)
	}
	return s
}
