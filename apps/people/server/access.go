package main

import (
	"fmt"
	"strings"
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

func (s *Server) detailFor(db DB, e *employeeRecord, g groups) (employeeDetail, error) {
	d := employeeDetail{listedEmployee: e.listed(), PreferredName: e.PreferredName, State: e.state(s.today()), Country: e.Country,
		Version: e.Version, UpdatedAt: Moment(e.UpdatedAt), Access: g}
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
	g := s.groupsFor(db, q.user, e)
	d, err := s.detailFor(db, e, g)
	if err != nil {
		return nil, err
	}
	if g.Compensation != accNone {
		writeAccessLog(db, q.user.EmployeeID, e.ID, "compensation", q.today())
	}
	return d, nil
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
	pageNo, size := q.intParam("page", 1), q.intParam("pageSize", 25)
	if pageNo < 1 || size < 1 || size > 200 {
		return nil, fieldErrors(map[string]string{"page": "page must be 1 or more and pageSize between 1 and 200"})
	}
	where := `employee_id=?`
	if g.Compensation == accNone {
		where += ` AND field NOT IN ('salary','salaryMinor','currency','bonusPercent')`
	}
	if g.Personal == accNone {
		where += ` AND field NOT IN ('birthDate','address','gender','nationalId','bankAccount','privatePhone') AND field NOT LIKE 'contacts.%' AND field NOT LIKE 'emergency%'`
	}
	if g.Employment == accNone {
		where += ` AND field NOT IN ('jobFamily','level','ftePercent','workDays','probationEnd','noticeMonths')`
	}
	total := count(db, `SELECT COUNT(*) FROM history WHERE `+where, id)
	rows, err := db.Query(`SELECT id,at,actor,field,old_value,new_value FROM history WHERE `+where+` ORDER BY id DESC LIMIT ? OFFSET ?`, id, size, (pageNo-1)*size)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []historyEntry{}
	for rows.Next() {
		var h historyEntry
		if err := rows.Scan(&h.ID, &h.At, &h.Actor, &h.Field, &h.Old, &h.New); err != nil {
			return nil, err
		}
		items = append(items, h)
	}
	return page{items, total, pageNo, size}, rows.Err()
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
	sqlText := `SELECT at,'audit',user_name,summary FROM audit_log WHERE entity='employee' AND entity_id=?1
		UNION ALL SELECT r.created_at,'job',COALESCE(u.first_name||' '||u.last_name,''),'Job record from '||r.effective_from||' ('||r.reason||')'||CASE WHEN r.cancelled_at IS NULL THEN '' ELSE ', cancelled' END
			FROM employment_records r LEFT JOIN employees u ON u.id=r.created_by WHERE r.employee_id=?1`
	if g.Compensation != accNone {
		sqlText += ` UNION ALL SELECT r.created_at,'pay',COALESCE(u.first_name||' '||u.last_name,''),'Pay record from '||r.effective_from||' ('||r.reason||')'||CASE WHEN r.cancelled_at IS NULL THEN '' ELSE ', cancelled' END
			FROM compensation_records r LEFT JOIN employees u ON u.id=r.created_by WHERE r.employee_id=?1`
	}
	pageNo, size := q.intParam("page", 1), q.intParam("pageSize", 25)
	if pageNo < 1 || size < 1 || size > 200 {
		return nil, fieldErrors(map[string]string{"page": "page must be 1 or more and pageSize between 1 and 200"})
	}
	total := count(db, `SELECT COUNT(*) FROM (`+sqlText+`)`, id)
	rows, err := db.Query(sqlText+` ORDER BY 1 DESC,2 LIMIT ?2 OFFSET ?3`, id, size, (pageNo-1)*size)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []trailEntry{}
	for rows.Next() {
		var t trailEntry
		if err := rows.Scan(&t.At, &t.Kind, &t.Actor, &t.Summary); err != nil {
			return nil, err
		}
		items = append(items, t)
	}
	return page{items, total, pageNo, size}, rows.Err()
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
