package main

import (
	klar "github.com/davidtoska/elm-klar/klar-go"

	"database/sql"
	"errors"
	"strconv"
	"time"
)

var studentStatuses = []string{"active", "leave", "graduated", "withdrawn", "admitted"}

type studentRow struct {
	ID        int64   `json:"id"`
	Number    string  `json:"number"`
	FirstName string  `json:"firstName"`
	LastName  string  `json:"lastName"`
	YearLevel int     `json:"yearLevel"`
	GroupID   *int64  `json:"groupId"`
	Group     string  `json:"group"`
	Status    string  `json:"status"`
	Version   int     `json:"version"`
	View      string  `json:"view"`
	Email     *string `json:"email,omitempty"`
	Phone     *string `json:"phone,omitempty"`
	// PrimaryGuardian is empty in a limited row (S4).
	PrimaryGuardian *string `json:"primaryGuardian,omitempty"`
	// AttendanceBp is the share of present marks over the last 30 days (S13); absent without marks.
	AttendanceBp *int `json:"attendanceBp,omitempty"`
	notes        string
	// Balance is what is open in the student's billing currency, only for `fees.read` (S30).
	Balance *studentMoney `json:"balance,omitempty"`
}

type studentMoney struct {
	Minor    int64  `json:"minor"`
	Currency string `json:"currency"`
}

// studentBalance is what is open on the invoices of a student in the billing currency.
const studentBalance = `COALESCE((SELECT sum(` + openSQL + `) FROM invoices i WHERE i.student_id=s.id AND i.currency=s.billing_currency),0)`

const primaryGuardianSQL = `COALESCE((SELECT gu.first_name||' '||gu.last_name FROM student_guardians sg JOIN guardians gu ON gu.id=sg.guardian_id
	WHERE sg.student_id=s.id AND sg.is_primary=1 LIMIT 1),'')`

// studentsSpec is the filter set of the students list; the list, the export and the bulk
// actions all read their matching rows through it, so they cannot disagree.
func (c *Ctx) studentsSpec() (*klar.List, error) {
	today := schoolDate(c.Now())
	t, _ := time.Parse("2006-01-02", today)
	since := t.AddDate(0, 0, -30).Format("2006-01-02")
	l := &klar.List{
		Columns: `s.id,s.number,s.first_name,s.last_name,s.year_level,s.group_id,COALESCE(g.name,''),s.status,s.version,s.email,s.phone,` + primaryGuardianSQL + `,s.notes,` + attendanceRate(since, today) + `,s.billing_currency,` + studentBalance,
		From:    `students s LEFT JOIN groups g ON g.id=s.group_id`,
		Sorts: map[string]string{"name": "s.sort_name", "number": "s.number", "yearLevel": "s.year_level",
			"group": "COALESCE(g.name,'')", "status": "s.status"},
		Sort: "name", Key: "s.id",
	}
	if c.User.Can("fees.read") {
		l.Sorts["balance"] = studentBalance
	}
	if c.User.Can("attendance.read") {
		l.Sorts["attendance"] = attendanceRate(since, today)
	}
	years, err := c.Ints("yearLevel")
	if err != nil {
		return nil, err
	}
	if len(years) > 0 {
		klar.In(l, "s.year_level", years)
	}
	groups, err := c.Ints("group")
	if err != nil {
		return nil, err
	}
	if len(groups) > 0 {
		klar.In(l, "s.group_id", groups)
	}
	statuses, err := c.Values("status", studentStatuses...)
	if err != nil {
		return nil, err
	}
	klar.In(l, "s.status", statuses)
	from, err := c.Date("from")
	if err != nil {
		return nil, err
	}
	to, err := c.Date("to")
	if err != nil {
		return nil, err
	}
	if from != "" {
		l.Where("s.enrolled_on >= ?", from)
	}
	if to != "" {
		l.Where("s.enrolled_on <= ?", to)
	}
	chronic, err := c.Bool("chronic")
	if err != nil {
		return nil, err
	}
	if chronic != nil {
		// The filter tells who has much absence, so it needs the permission to read absence.
		if err = c.Require("attendance.read"); err != nil {
			return nil, err
		}
	}
	if chronic != nil && *chronic {
		l.Where(chronicCondition(since, today, currentTermID(c.DB, today)))
		if !c.isOffice() { // a teacher reads the absence only of the students they see in full
			groups := []int64{0}
			for g := range c.fullGroups() {
				groups = append(groups, g)
			}
			klar.In(l, "s.group_id", groups)
		}
	}
	c.searchPeople(l, "s.first_name", "s.last_name", "s.number")
	return l, nil
}

// scanStudentRow reads one row of studentsSpec; contact data and the primary guardian stay
// out of a limited row.
func (c *Ctx) scanStudentRow(groupsFull map[int64]bool) func(*sql.Rows) (studentRow, error) {
	return func(rows *sql.Rows) (studentRow, error) {
		var r studentRow
		var group sql.NullInt64
		var email, phone, guardian, notes string
		var rate sql.NullInt64
		var money studentMoney
		if err := rows.Scan(&r.ID, &r.Number, &r.FirstName, &r.LastName, &r.YearLevel, &group, &r.Group, &r.Status, &r.Version, &email, &phone, &guardian, &notes, &rate, &money.Currency, &money.Minor); err != nil {
			return r, err
		}
		if group.Valid {
			r.GroupID = &group.Int64
		}
		if c.User.Can("fees.read") {
			r.Balance = &money
		}
		r.View = "limited"
		if c.studentFull(group, groupsFull) {
			r.View = "full"
			r.notes = notes
			r.Email, r.Phone, r.PrimaryGuardian = &email, &phone, &guardian
			if rate.Valid {
				v := int(rate.Int64)
				r.AttendanceBp = &v
			}
		}
		return r, nil
	}
}

func (s *Server) studentsList(c *Ctx) (any, error) {
	l, err := c.studentsSpec()
	if err != nil {
		return nil, err
	}
	scan := c.scanStudentRow(c.fullGroups())
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scan(rows) })
}

type guardianRef struct {
	ID               int64  `json:"id"`
	FirstName        string `json:"firstName"`
	LastName         string `json:"lastName"`
	Relation         string `json:"relation"`
	IsPrimary        bool   `json:"isPrimary"`
	IsBilling        bool   `json:"isBilling"`
	ReceivesMessages bool   `json:"receivesMessages"`
	PortalAccess     bool   `json:"portalAccess"`
	Email            string `json:"email"`
	Phone            string `json:"phone"`
}

type auditRow struct {
	ID      int64  `json:"id"`
	At      int64  `json:"at"`
	User    string `json:"user"`
	Action  string `json:"action"`
	Summary string `json:"summary"`
	Detail  string `json:"detail"`
}

// trailOf is the record's audit trail in the language of the request, at most 100 rows, newest first.
func (c *Ctx) trailOf(entity string, id int64) ([]auditRow, error) {
	rows, err := c.DB.Query(`SELECT id,at,user_name,action,summary,detail FROM klar_audit WHERE entity=? AND entity_id=? ORDER BY at DESC, id DESC LIMIT 100`, entity, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []auditRow{}
	for rows.Next() {
		var a auditRow
		var at string
		if err = rows.Scan(&a.ID, &at, &a.User, &a.Action, &a.Summary, &a.Detail); err != nil {
			return nil, err
		}
		a.At, a.Summary = millis(at), c.stored(a.Action, a.Summary)
		out = append(out, a)
	}
	return out, rows.Err()
}

func (s *Server) studentGet(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var r studentRow
	var group sql.NullInt64
	var dob, enrolledOn, address, postal, city, notes, medical, currency, email, phone string
	var leftOn sql.NullString
	err = c.DB.QueryRow(`SELECT s.id,s.number,s.first_name,s.last_name,s.year_level,s.group_id,COALESCE(g.name,''),s.status,s.version,
		s.date_of_birth,s.enrolled_on,s.left_on,s.email,s.phone,s.address,s.postal_code,s.city,s.notes,s.medical_note,s.billing_currency
		FROM students s LEFT JOIN groups g ON g.id=s.group_id WHERE s.id=?`, id).
		Scan(&r.ID, &r.Number, &r.FirstName, &r.LastName, &r.YearLevel, &group, &r.Group, &r.Status, &r.Version,
			&dob, &enrolledOn, &leftOn, &email, &phone, &address, &postal, &city, &notes, &medical, &currency)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if group.Valid {
		r.GroupID = &group.Int64
	}
	r.View = "limited"
	if !c.studentFull(group, c.fullGroups()) {
		return r, nil
	}
	r.View = "full"
	out := map[string]any{
		"id": r.ID, "number": r.Number, "firstName": r.FirstName, "lastName": r.LastName, "yearLevel": r.YearLevel,
		"groupId": r.GroupID, "group": r.Group, "status": r.Status, "version": r.Version, "view": r.View,
		"email": email, "phone": phone, "dateOfBirth": dob, "enrolledOn": enrolledOn, "leftOn": nullString(leftOn),
		"address": address, "postalCode": postal, "city": city, "notes": notes, "billingCurrency": currency,
	}
	if c.User.Can("student.medical") {
		out["medicalNote"] = medical
	}
	guardians := []guardianRef{}
	if c.User.Can("guardian.read") {
		rows, err := c.DB.Query(`SELECT g.id,g.first_name,g.last_name,sg.relation,sg.is_primary,sg.is_billing,sg.receives_messages,sg.portal_access,g.email,g.phone
			FROM student_guardians sg JOIN guardians g ON g.id=sg.guardian_id WHERE sg.student_id=? ORDER BY sg.is_primary DESC, g.sort_name, g.id`, id)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		for rows.Next() {
			var g guardianRef
			if err = rows.Scan(&g.ID, &g.FirstName, &g.LastName, &g.Relation, &g.IsPrimary, &g.IsBilling, &g.ReceivesMessages, &g.PortalAccess, &g.Email, &g.Phone); err != nil {
				return nil, err
			}
			guardians = append(guardians, g)
		}
		if err = rows.Err(); err != nil {
			return nil, err
		}
	}
	out["guardians"] = guardians
	trail, err := c.trailOf("student", id)
	if err != nil {
		return nil, err
	}
	out["trail"] = trail
	return out, nil
}

func nullString(v sql.NullString) any {
	if v.Valid {
		return v.String
	}
	return nil
}

// dashboardTile answers one number per tile so each tile fails alone.
func (s *Server) dashboardTile(c *Ctx) (any, error) {
	tile := c.R.PathValue("tile")
	today := schoolDate(c.Now())
	var n int
	var err error
	switch tile {
	case "students":
		if err = c.Require("student.read"); err != nil {
			return nil, err
		}
		err = c.DB.QueryRow(`SELECT count(*) FROM students WHERE status='active'`).Scan(&n)
	case "sections":
		if err = c.Require("section.read"); err != nil {
			return nil, err
		}
		err = c.DB.QueryRow(`SELECT count(*) FROM sections WHERE term_id=? AND status<>'cancelled'`, currentTermID(c.DB, today)).Scan(&n)
	case "sectionsFull":
		if err = c.Require("section.read"); err != nil {
			return nil, err
		}
		err = c.DB.QueryRow(`SELECT count(*) FROM sections WHERE term_id=? AND status<>'cancelled' AND enrolled_count>=capacity`, currentTermID(c.DB, today)).Scan(&n)
	case "registersMissing":
		if err = c.Require("attendance.read"); err != nil {
			return nil, err
		}
		n, err = c.registersMissing()
	case "attendanceRate":
		if err = c.Require("report.read"); err != nil {
			return nil, err
		}
		t, _ := time.Parse("2006-01-02", today)
		var marks, lost sql.NullInt64
		err = c.DB.QueryRow(`SELECT sum(marks),sum(absent)+sum(excused) FROM student_days WHERE date>? AND date<=?`, t.AddDate(0, 0, -30).Format("2006-01-02"), today).Scan(&marks, &lost)
		if marks.Int64 > 0 {
			n = rateBp(int(marks.Int64-lost.Int64), int(marks.Int64))
		}
	case "sectionsToApprove":
		if err = c.Require("grades.approve"); err != nil {
			return nil, err
		}
		n, err = c.sectionsToApprove()
	case "unexplainedToday":
		if err = c.Require("attendance.amend"); err != nil {
			return nil, err
		}
		err = c.DB.QueryRow(`SELECT count(*) FROM attendance_marks WHERE date=? AND status='absent' AND excused_by_notice_id IS NULL`, today).Scan(&n)
	case "lessonsWithoutCover":
		if err = c.Require("timetable.write"); err != nil {
			return nil, err
		}
		n, err = uncoveredLessons(c.DB, today)
	case "invoicesOverdue", "invoicesToIssue":
		if err = c.Require("fees.write"); err != nil {
			return nil, err
		}
		n, err = feeTiles(c.DB, tile, today)
	case "applicationsToReview", "offersLapsed":
		if err = c.Require("admissions.read"); err != nil {
			return nil, err
		}
		n, err = admissionTiles(c.DB, tile, today)
	default:
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	return map[string]any{"tile": tile, "value": n}, nil
}

// changes is the cheap poll of COMMON 1.17: the latest audit id and the entities after `since`.
func (s *Server) changes(c *Ctx) (any, error) {
	since := int64(0)
	if v := c.Param("since"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil || n < 0 {
			return nil, c.Invalid("since", "Must be a whole number.", "Må være et heltall.")
		}
		since = n
	}
	rows, err := c.DB.Query(`SELECT DISTINCT entity FROM klar_audit WHERE id>? AND entity<>'' ORDER BY entity`, since)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	entities := []string{}
	for rows.Next() {
		var e string
		if err = rows.Scan(&e); err != nil {
			return nil, err
		}
		entities = append(entities, e)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	rows.Close()
	unread, newest, err := c.Unread()
	return map[string]any{"latest": lastAuditID(c.DB), "entities": entities, "unread": unread, "newestNotification": newest}, err
}
