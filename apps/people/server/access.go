package main

import (
	"database/sql"
	"fmt"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Field access (plan section 2): five groups, each none, limited, view or edit,
// from the permissions of the viewer and their relation to the employee.
const (
	accNone    = "none"
	accLimited = "limited"
	accView    = "view"
	accEdit    = "edit"
)

type groups struct {
	Public       string `json:"public"`
	Personal     string `json:"personal"`
	Employment   string `json:"employment"`
	Compensation string `json:"compensation"`
	Documents    string `json:"documents"`
}

func seen(level string) bool { return level == accView || level == accEdit }

// isAbove says whether boss is anywhere above person in the manager chain (12 levels).
func isAbove(db DB, boss, person int64) bool {
	for i := 0; i < 12 && person != 0; i++ {
		var m int64
		if err := db.QueryRow(`SELECT COALESCE(manager_id,0) FROM employees WHERE id=?`, person).Scan(&m); err != nil {
			return false
		}
		if m == boss {
			return boss != 0
		}
		person = m
	}
	return false
}

// groupsFor is the one place that says what a user may do with an employee.
func (s *Server) groupsFor(db DB, u *User, e *employeeRecord) groups {
	self := u.EmployeeID == e.ID
	report := !self && isAbove(db, u.EmployeeID, e.ID)
	g := groups{Public: accView, Personal: accNone, Employment: accNone, Compensation: accNone, Documents: accNone}
	if u.can("personal.editAll") {
		g.Public = accEdit
	}
	switch {
	case u.can("personal.editAll"), self && u.can("profile.editOwn"):
		g.Personal = accEdit
	case self, u.can("personal.viewAll"):
		g.Personal = accView
	case report && u.can("personal.viewTeam"):
		g.Personal = accLimited
	}
	if self || report || u.can("employment.viewAll") {
		g.Employment = accView
	}
	if u.can("employment.change") {
		g.Employment = accEdit
	}
	if self || u.can("compensation.viewAll") || (report && u.can("compensation.viewTeam")) {
		g.Compensation = accView
		if u.can("compensation.change") {
			g.Compensation = accEdit
		}
	}
	if self {
		g.Documents = accView
	}
	if u.can("documents.manage") {
		g.Documents = accEdit
	}
	return g
}

// writeAccessLog notes that viewer read a group of another person's record: one
// row per viewer, employee, group and day.
func writeAccessLog(db DB, viewer, employee int64, group, day string) {
	if viewer == employee {
		return
	}
	_, _ = db.Exec(`INSERT OR IGNORE INTO access_log(viewer_id,employee_id,grp,day) VALUES(?,?,?,?)`, viewer, employee, group, day)
}

type contact struct {
	Position int    `json:"position"`
	Name     string `json:"name"`
	Relation string `json:"relation"`
	Phone    string `json:"phone"`
}

func loadContacts(db DB, id int64) ([]contact, error) {
	rows, err := db.Query(`SELECT position,name,relation,phone FROM emergency_contacts WHERE employee_id=? ORDER BY position`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []contact{}
	for rows.Next() {
		var c contact
		if err := rows.Scan(&c.Position, &c.Name, &c.Relation, &c.Phone); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

// maskID shows the last four characters of an identifier.
func maskID(s string) string {
	if len(s) <= 4 {
		return s
	}
	return strings.Repeat("*", len(s)-4) + s[len(s)-4:]
}

// employeeDetail adds the groups the viewer may see. A pointer that is nil is
// omitted from the JSON, so the client cannot show what it was not sent.
type employeeDetail struct {
	listedEmployee
	PreferredName     string      `json:"preferredName"`
	State             string      `json:"state"`
	Country           string      `json:"country"`
	BirthDate         *string     `json:"birthDate,omitempty"`
	Address           *string     `json:"address,omitempty"`
	Gender            *string     `json:"gender,omitempty"`
	NationalID        *string     `json:"nationalId,omitempty"`
	BankAccount       *string     `json:"bankAccount,omitempty"`
	PrivatePhone      *string     `json:"privatePhone,omitempty"`
	Contacts          *[]contact  `json:"contacts,omitempty"`
	EmergencyName     *string     `json:"emergencyName,omitempty"`
	EmergencyPhone    *string     `json:"emergencyPhone,omitempty"`
	EmergencyRelation *string     `json:"emergencyRelation,omitempty"`
	JobFamily         *string     `json:"jobFamily,omitempty"`
	Level             *int        `json:"level,omitempty"`
	FtePercent        *int        `json:"ftePercent,omitempty"`
	WorkDays          *string     `json:"workDays,omitempty"`
	ProbationEnd      *string     `json:"probationEnd,omitempty"`
	NoticeMonths      *int        `json:"noticeMonths,omitempty"`
	TerminationDate   *string     `json:"terminationDate,omitempty"`
	TerminationReason *string     `json:"terminationReason,omitempty"`
	SalaryMinor       *int        `json:"salaryMinor,omitempty"`
	Currency          *string     `json:"currency,omitempty"`
	BonusPercent      *int        `json:"bonusPercent,omitempty"`
	Version           int         `json:"version"`
	UpdatedAt         Moment      `json:"updatedAt"`
	Access            groups      `json:"access"`
	Chain             []chainLink `json:"chain"`
	Can               abilities   `json:"can"`
}

// abilities is what the viewer may open or start from the record, so that the client offers
// no tab, button or form that the routes refuse. Each repeats the rule of its route.
type abilities struct {
	Leave          bool `json:"leave"`          // the Time off tab
	Reviews        bool `json:"reviews"`        // the Reviews tab
	Activity       bool `json:"activity"`       // the trail and the access log
	ReportAbsence  bool `json:"reportAbsence"`  // register sick or care leave for the person
	ProposeChange  bool `json:"proposeChange"`  // propose a job or pay change
	ConfirmPrinted bool `json:"confirmPrinted"` // issue the employment confirmation
}

func (s *Server) abilitiesFor(db DB, u *User, e *employeeRecord) abilities {
	self, gone := u.EmployeeID == e.ID, e.Status == "terminated"
	employed := !gone && e.HireDate <= s.today()
	above := !self && isAbove(db, u.EmployeeID, e.ID)
	return abilities{
		Leave:         canSeeLeaveOf(db, u, e.ID),
		Reviews:       u.can("reviews.participate") && (self || u.can("reviews.manage") || e.ManagerID == u.EmployeeID),
		Activity:      self || u.can("audit.view"),
		ReportAbsence: !self && !gone && (u.can("leave.override") || (e.ManagerID == u.EmployeeID && u.can("leave.viewTeam"))),
		ProposeChange: !gone && above && u.can("employment.propose"),
		// The person, a manager above and those who change the record: they answer for its text,
		// which says that the person is employed.
		ConfirmPrinted: employed && (self || (above && u.can("personal.viewTeam")) || u.can("employment.change") || u.can("compensation.change")),
	}
}

// chainLink is one manager above an employee, nearest first.
type chainLink struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
}

// managerChain walks manager_id upward, at most 12 levels, nearest manager first.
func managerChain(db DB, id int64) ([]chainLink, error) {
	rows, err := db.Query(`WITH RECURSIVE up(id,depth) AS (SELECT manager_id,1 FROM employees WHERE id=?1 AND manager_id IS NOT NULL AND manager_id<>0
		UNION ALL SELECT e.manager_id,up.depth+1 FROM employees e JOIN up ON e.id=up.id WHERE e.manager_id IS NOT NULL AND e.manager_id<>0 AND up.depth<12)
		SELECT e.id,e.first_name||' '||e.last_name FROM up JOIN employees e ON e.id=up.id ORDER BY up.depth`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []chainLink{}
	for rows.Next() {
		var c chainLink
		if err := rows.Scan(&c.ID, &c.Name); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

func (s *Server) detailFor(db DB, u *User, e *employeeRecord, g groups) (employeeDetail, error) {
	d := employeeDetail{listedEmployee: e.listed(), PreferredName: e.PreferredName, State: e.state(s.today()), Country: e.Country,
		Version: e.Version, UpdatedAt: Moment(e.UpdatedAt), Access: g, Can: s.abilitiesFor(db, u, e)}
	chain, err := managerChain(db, e.ID)
	if err != nil {
		return d, err
	}
	d.Chain = chain
	if g.Personal != accNone {
		d.PrivatePhone = &e.PrivatePhone
		cs, err := loadContacts(db, e.ID)
		if err != nil {
			return d, err
		}
		d.Contacts = &cs
		var n, p, r string
		if len(cs) > 0 {
			n, p, r = cs[0].Name, cs[0].Phone, cs[0].Relation
		}
		d.EmergencyName, d.EmergencyPhone, d.EmergencyRelation = &n, &p, &r
	}
	if seen(g.Personal) {
		masked, bank := maskID(e.NationalID), e.BankAccount
		d.BirthDate, d.Address, d.Gender, d.NationalID, d.BankAccount = &e.BirthDate, &e.Address, &e.Gender, &masked, &bank
	}
	if g.Employment != accNone {
		d.JobFamily, d.Level, d.FtePercent, d.WorkDays, d.ProbationEnd, d.NoticeMonths = &e.JobFamily, &e.Level, &e.FtePercent, &e.WorkDays, &e.ProbationEnd, &e.NoticeMonths
		d.TerminationDate, d.TerminationReason = &e.TerminationDate, &e.TerminationReason
	}
	if g.Compensation != accNone {
		d.SalaryMinor, d.Currency, d.BonusPercent = &e.SalaryMinor, &e.Currency, &e.BonusPercent
	}
	return d, nil
}

// getEmployee answers one employee, as of a day when asOf is given. Reading the
// compensation group of another person writes the access log (once a day).
func (s *Server) getEmployee(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	if v := q.param("asOf"); v != "" {
		if err := overlayAsOf(db, e, v, q.today()); err != nil {
			return nil, err
		}
	}
	viewer, preview, err := s.viewerOf(q, db)
	if err != nil {
		return nil, err
	}
	g := s.groupsFor(db, viewer, e)
	d, err := s.detailFor(db, viewer, e, g)
	if err != nil {
		return nil, err
	}
	if g.Compensation != accNone && !preview {
		writeAccessLog(db, q.user.EmployeeID, e.ID, "compensation", q.today())
	}
	return d, nil
}

// viewerOf is the user whose access a read answers: the caller, or with ?viewAs=<userId>
// (permission roles.manage) another account, so an administrator sees what that person
// would get. ?grants= lists unsaved matrix cells as role:permission:1|0, comma separated;
// they replace the saved grants of that role in the preview only. A preview writes no
// access_log row.
func (s *Server) viewerOf(q *req, db DB) (*User, bool, error) {
	raw := q.param("viewAs")
	if raw == "" {
		return q.user, false, nil
	}
	if !q.user.can("roles.manage") {
		return nil, false, forbidden()
	}
	id, err := strconv.ParseInt(raw, 10, 64)
	if err != nil {
		return nil, false, fieldErrors(map[string]string{"viewAs": q.say("viewAs must be a user id.", "viewAs må være en bruker-id.")})
	}
	u, err := s.loadUser(db, id)
	if err != nil {
		return nil, false, notFound("The user")
	}
	if cells := q.param("grants"); cells != "" {
		grants := map[string]bool{}
		for k, v := range u.grants {
			grants[k] = v
		}
		for _, cell := range strings.Split(cells, ",") {
			parts := strings.Split(cell, ":")
			if len(parts) != 3 || !knownRole(parts[0]) || !knownPermission(parts[1]) || (parts[2] != "0" && parts[2] != "1") {
				return nil, false, fieldErrors(map[string]string{"grants": q.say("grants is a list of role:permission:1 or :0.", "grants er en liste av rolle:tillatelse:1 eller :0.")})
			}
			if parts[0] == u.Role {
				grants[parts[1]] = parts[2] == "1"
			}
		}
		u.grants = grants
	}
	return u, true, nil
}

// fieldGroup names the group a history field belongs to.
func fieldGroup(field string) string {
	switch {
	case oneOf(field, []string{"salary", "salaryMinor", "currency", "bonusPercent"}):
		return "compensation"
	case oneOf(field, []string{"birthDate", "address", "gender", "nationalId", "bankAccount", "privatePhone"}),
		strings.HasPrefix(field, "contacts."), strings.HasPrefix(field, "emergency"):
		return "personal"
	case oneOf(field, []string{"jobFamily", "level", "ftePercent", "workDays", "probationEnd", "noticeMonths"}):
		return "employment"
	}
	return "public"
}

type historyEntry struct {
	ID    int64  `json:"id"`
	At    Moment `json:"at"`
	Actor string `json:"actor"`
	Field string `json:"field"`
	Old   string `json:"old"`
	New   string `json:"new"`
}

// employeeHistory lists the personal-field changes; fields of a group the viewer
// may not see are left out.
func (s *Server) employeeHistory(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	g := s.groupsFor(db, q.user, e)
	l := klar.List{
		Columns: `id,at,actor,field,old_value,new_value`,
		From:    `history`,
		Sorts:   map[string]string{"at": "at"},
		Sort:    "at", Desc: true, Key: "id",
	}
	l.Where(`employee_id=?`, id)
	if g.Compensation == accNone {
		l.Where(`field NOT IN ('salary','salaryMinor','currency','bonusPercent')`)
	}
	if g.Personal == accNone {
		l.Where(`field NOT IN ('birthDate','address','gender','nationalId','bankAccount','privatePhone') AND field NOT LIKE 'contacts.%' AND field NOT LIKE 'emergency%'`)
	}
	if g.Employment == accNone {
		l.Where(`field NOT IN ('jobFamily','level','ftePercent','workDays','probationEnd','noticeMonths')`)
	}
	return q.Page(&l, func(rows *sql.Rows) (any, error) {
		var h historyEntry
		err := rows.Scan(&h.ID, &h.At, &h.Actor, &h.Field, &h.Old, &h.New)
		return h, err
	})
}

type trailEntry struct {
	At      Moment `json:"at"`
	Kind    string `json:"kind"`
	Actor   string `json:"actor"`
	Summary string `json:"summary"`
}

// employeeTrail merges audit rows about the employee with the creation of their
// job and pay records. Allowed for the person and for audit.view.
func (s *Server) employeeTrail(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	if id != q.user.EmployeeID && !q.user.can("audit.view") {
		return nil, forbidden()
	}
	g := s.groupsFor(db, q.user, e)
	from := `SELECT at AS at,'audit' AS kind,user_name AS actor,summary AS summary FROM klar_audit WHERE entity='employee' AND entity_id=?
		UNION ALL SELECT r.created_at,'job',COALESCE(u.first_name||' '||u.last_name,'System'),'Job record from '||r.effective_from||' ('||r.reason||')'||CASE WHEN r.cancelled_at IS NULL THEN '' ELSE ', cancelled' END
			FROM employment_records r LEFT JOIN employees u ON u.id=r.created_by WHERE r.employee_id=?`
	args := []any{id, id}
	if g.Compensation != accNone {
		from += ` UNION ALL SELECT r.created_at,'pay',COALESCE(u.first_name||' '||u.last_name,'System'),'Pay record from '||r.effective_from||' ('||r.reason||')'||CASE WHEN r.cancelled_at IS NULL THEN '' ELSE ', cancelled' END
			FROM compensation_records r LEFT JOIN employees u ON u.id=r.created_by WHERE r.employee_id=?`
		args = append(args, id)
	}
	// Newest first; the same moment lists audit, then job, then pay (kind in order).
	l := klar.List{
		Columns:  `t.at,t.kind,t.actor,t.summary`,
		From:     `(` + from + `) t`,
		FromArgs: args,
		Sorts:    map[string]string{"at": "t.at"},
		Sort:     "at", Desc: true,
		Key: `(CASE t.kind WHEN 'audit' THEN 3 WHEN 'job' THEN 2 ELSE 1 END)`,
	}
	return q.Page(&l, func(rows *sql.Rows) (any, error) {
		var t trailEntry
		err := rows.Scan(&t.At, &t.Kind, &t.Actor, &t.Summary)
		t.Summary = q.trailText(t.Summary)
		return t, err
	})
}

type accessLogEntry struct {
	Viewer string `json:"viewer"`
	Group  string `json:"group"`
	Day    string `json:"day"`
}

// employeeAccessLog tells a person (or the audit role) who read their private groups.
func (s *Server) employeeAccessLog(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	if _, err := loadEmployee(db, id); err != nil {
		return nil, err
	}
	if id != q.user.EmployeeID && !q.user.can("audit.view") {
		return nil, forbidden()
	}
	rows, err := db.Query(`SELECT COALESCE(v.first_name||' '||v.last_name,'?'),a.grp,a.day FROM access_log a LEFT JOIN employees v ON v.id=a.viewer_id
		WHERE a.employee_id=? ORDER BY a.day DESC,a.viewer_id LIMIT 200`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []accessLogEntry{}
	for rows.Next() {
		var a accessLogEntry
		if err := rows.Scan(&a.Viewer, &a.Group, &a.Day); err != nil {
			return nil, err
		}
		items = append(items, a)
	}
	return map[string]any{"items": items, "total": len(items)}, rows.Err()
}

var _ = fmt.Sprint
