package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Sick leave without a known last day (S28, plan 3.2). An open spell reaches to today:
// roll-forward moves its end date and adds the day rows until somebody closes it. Long
// spells give the manager two tasks, the follow-up plan and the dialogue meeting, on the
// days the country's policy names.

// openInput makes the rest of the rules read an open spell as one that ends today. It
// answers whether the input is an open spell: sick leave with no last day.
func (in *leaveInput) openInput(today string) bool {
	if in.Type != "sick" || in.EndDate != "" {
		return false
	}
	in.EndDate = max(today, in.StartDate)
	return true
}

// graded scales the days of a graded sick leave: at 50 % a whole day counts 50.
func graded(days []workDay, percent int) []workDay {
	if percent <= 0 || percent >= 100 {
		return days
	}
	out := make([]workDay, len(days))
	for i, d := range days {
		out[i] = workDay{d.Day, max(1, d.PartC*percent/100)}
	}
	return out
}

func calendarDays(from, to string) int {
	a, ok1 := parseDate(from)
	b, ok2 := parseDate(to)
	if !ok1 || !ok2 {
		return 0
	}
	return int(b.Sub(a).Hours()/24) + 1
}

// mayRegisterFor says whether a manager may register an absence for a direct report: sick
// and care leave only, which need no approval.
func mayRegisterFor(q *req, e *leaveEmployee, typ string) bool {
	return e.ManagerID == q.user.EmployeeID && q.user.can("leave.viewTeam") && (typ == "sick" || typ == "care")
}

// openSpellOf is the id of the person's sick leave without a last day, or nil.
func openSpellOf(db DB, employee int64) any {
	if id := count(db, `SELECT COALESCE(MAX(id),0) FROM leave_requests WHERE employee_id=? AND is_open=1 AND status='approved'`, employee); id != 0 {
		return id
	}
	return nil
}

type openSpell struct {
	id, employee  int64
	start, end    string
	grade         int
	certificate   bool
	lastDay       string // the last day of employment, or ""
	needsCertFrom int    // the policy's self-certified calendar days
}

// growOpenSpells brings every open spell up to today: the days since its end date get
// their rows and their ledger posting. A day another approved request already covers is
// not counted twice. A spell of a person whose employment ends is closed on the last day.
func growOpenSpells(db DB, today, now string) error {
	rows, err := db.Query(`SELECT r.id,r.employee_id,r.start_date,r.end_date,r.grade_percent,r.needs_certificate,e.termination_date FROM leave_requests r
		JOIN employees e ON e.id=r.employee_id WHERE r.is_open=1 AND r.status='approved' ORDER BY r.id`)
	if err != nil {
		return err
	}
	var list []openSpell
	for rows.Next() {
		var o openSpell
		if err := rows.Scan(&o.id, &o.employee, &o.start, &o.end, &o.grade, &o.certificate, &o.lastDay); err != nil {
			rows.Close()
			return err
		}
		list = append(list, o)
	}
	rows.Close()
	for _, o := range list {
		until := today
		if o.lastDay != "" && o.lastDay < today {
			until = o.lastDay
		}
		if err := growSpell(db, o, until, now); err != nil {
			return err
		}
		if until < today {
			if _, err := db.Exec(`UPDATE leave_requests SET is_open=0 WHERE id=?`, o.id); err != nil {
				return err
			}
			if err := cancelFollowUps(db, o.id, now); err != nil {
				return err
			}
		}
	}
	return nil
}

func growSpell(db DB, o openSpell, until, now string) error {
	if o.end >= until {
		return nil
	}
	e, err := loadLeaveEmployee(db, o.employee)
	if err != nil {
		return err
	}
	all, _, err := workingDays(db, e, dayAfter(o.end), until, false, false)
	if err != nil {
		return err
	}
	days := make([]workDay, 0, len(all))
	for _, d := range graded(all, o.grade) {
		if count(db, `SELECT COUNT(*) FROM leave_days WHERE employee_id=? AND day=?`, o.employee, d.Day) == 0 {
			days = append(days, d)
		}
	}
	if err := insertLeaveDays(db, o.id, e, "sick", days); err != nil {
		return err
	}
	if err := postTaken(db, o.id, o.employee, "sick", days, 0, now); err != nil {
		return err
	}
	p, err := policyFor(db, "sick", e.Country)
	if err != nil {
		return err
	}
	needs := o.certificate || (p.SelfcertMaxDays > 0 && calendarDays(o.start, until) > p.SelfcertMaxDays && !hasCertificate(db, o.id))
	_, err = db.Exec(`UPDATE leave_requests SET end_date=?,amount_c=amount_c+?,days=(amount_c+?+99)/100,needs_certificate=?,version=version+1,updated_at=? WHERE id=?`,
		until, sumParts(days), sumParts(days), boolInt(needs), now, o.id)
	return err
}

// makeFollowUps gives the manager the tasks that have come due on spells still running:
// once per spell and kind, however often it is called.
func makeFollowUps(db DB, today, now string) error {
	rows, err := db.Query(`SELECT r.id,r.start_date,e.manager_id,e.first_name||' '||e.last_name,p.followup_plan_day,p.dialogue_meeting_day
		FROM leave_requests r JOIN employees e ON e.id=r.employee_id
		JOIN leave_policies p ON p.type_code='sick' AND p.country=CASE WHEN EXISTS (SELECT 1 FROM leave_policies x WHERE x.type_code='sick' AND x.country=e.country) THEN e.country ELSE 'NO' END
		WHERE r.kind='sick' AND r.status='approved' AND r.start_date<=? AND r.end_date>=? AND e.manager_id IS NOT NULL AND e.status<>'terminated' ORDER BY r.id`,
		today, today)
	if err != nil {
		return err
	}
	type spell struct {
		id, manager   int64
		start, name   string
		plan, meeting int
	}
	var list []spell
	for rows.Next() {
		var x spell
		if err := rows.Scan(&x.id, &x.start, &x.manager, &x.name, &x.plan, &x.meeting); err != nil {
			rows.Close()
			return err
		}
		list = append(list, x)
	}
	rows.Close()
	for _, x := range list {
		for _, k := range []struct {
			kind string
			day  int
		}{{"plan", x.plan}, {"meeting", x.meeting}} {
			if k.day <= 0 || calendarDays(x.start, today) < k.day {
				continue
			}
			first, _ := parseDate(x.start)
			due := first.AddDate(0, 0, k.day-1).Format(dateLayout)
			res, err := db.Exec(`INSERT INTO sick_followups(request_id,kind,assignee_id,due_day,created_at) VALUES(?,?,?,?,?) ON CONFLICT DO NOTHING`, x.id, k.kind, x.manager, due, now)
			if err != nil {
				return err
			}
			if n, _ := res.RowsAffected(); n == 0 {
				continue
			}
			if err := notify(db, x.manager, "sick."+k.kind, map[string]any{"name": x.name, "date": due}, "leave", x.id, now); err != nil {
				return err
			}
		}
	}
	return nil
}

func cancelFollowUps(db DB, request int64, now string) error {
	_, err := db.Exec(`UPDATE sick_followups SET status='cancelled',done_at=? WHERE request_id=? AND status='open'`, now, request)
	return err
}

type returnInput struct {
	LastDay string `json:"lastDay"`
}

// returnFromSick closes an open spell on its last day of absence. The person, a manager
// above them and a holder of leave.override may do it.
func (s *Server) returnFromSick(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in returnInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	l, err := s.loadLeave(db, id, q.user)
	if err != nil {
		return nil, err
	}
	if !canSeeLeaveOf(db, q.user, l.EmployeeID) && !q.user.can("leave.override") {
		return nil, notFound("The leave request")
	}
	if !canReturn(db, q.user, l.EmployeeID) {
		return nil, forbidden()
	}
	if !l.Open || l.Status != "approved" {
		return nil, httpErr(409, "notOpen", q.say("This absence already has a last day.", "Dette fraværet har allerede en siste dag."))
	}
	today, now := s.today(), s.stamp()
	last, ok := parseDate(in.LastDay)
	switch {
	case !ok:
		return nil, fieldErrors(map[string]string{"lastDay": q.say("Enter the last day of absence.", "Oppgi siste fraværsdag.")})
	case in.LastDay < l.StartDate:
		return nil, fieldErrors(map[string]string{"lastDay": q.say("The last day cannot be before the first day.", "Siste dag kan ikke være før første dag.")})
	case last.Format(dateLayout) > today:
		return nil, fieldErrors(map[string]string{"lastDay": q.say("The last day cannot be after today.", "Siste dag kan ikke være etter i dag.")})
	}
	back, err := reverseDays(db, id, l.EmployeeID, "sick", dayAfter(in.LastDay), today, "Back at work", q.user.EmployeeID, now)
	if err != nil {
		return nil, err
	}
	amount := l.AmountC - back
	e, err := loadLeaveEmployee(db, l.EmployeeID)
	if err != nil {
		return nil, err
	}
	needs := l.NeedsCertificate
	if p, err := policyFor(db, "sick", e.Country); err != nil {
		return nil, err
	} else if needs && calendarDays(l.StartDate, in.LastDay) <= p.SelfcertMaxDays {
		// Only the length asked for the certificate, unless there are too many spells.
		needs = p.SelfcertMaxSpells > 0 && sickSpells(db, l.EmployeeID, today, id)+1 > p.SelfcertMaxSpells
	}
	if _, err := db.Exec(`UPDATE leave_requests SET is_open=0,end_date=?,amount_c=?,days=?,needs_certificate=?,version=version+1,updated_at=? WHERE id=?`,
		in.LastDay, amount, wholeDays(amount), boolInt(needs), now, id); err != nil {
		return nil, err
	}
	if err := cancelFollowUps(db, id, now); err != nil {
		return nil, err
	}
	if err := endOnLeave(db, l.EmployeeID, today); err != nil {
		return nil, err
	}
	if l.EmployeeID != q.user.EmployeeID {
		if err := notify(db, l.EmployeeID, "leave.returned", map[string]any{"by": q.user.Name, "date": in.LastDay}, "leave", id, now); err != nil {
			return nil, err
		}
	}
	if err := q.audit(db, "return", "leave", id, fmt.Sprintf("%s is back at work; the last day of absence was %s", l.EmployeeName, in.LastDay)); err != nil {
		return nil, err
	}
	return s.leaveDetail(q, db, id)
}

func canReturn(db DB, u *User, employee int64) bool {
	return employee == u.EmployeeID || u.can("leave.override") || (u.can("leave.viewTeam") && reportsTo(db, employee, u.EmployeeID))
}

// sickSpells counts the sick spells of the last twelve months, leaving one out.
func sickSpells(db DB, employee int64, today string, exclude int64) int {
	t, _ := parseDate(today)
	return count(db, `SELECT COUNT(*) FROM leave_requests WHERE employee_id=? AND kind='sick' AND status IN ('pending','approved') AND start_date>=? AND id<>?`,
		employee, t.AddDate(-1, 0, 0).Format(dateLayout), exclude)
}

// spellFacts is what the request page says about a sick leave: which day of the
// employer's period it is, and the follow-up tasks.
type spellFacts struct {
	Day          int        `json:"day"`
	EmployerDays int        `json:"employerDays"`
	CanReturn    bool       `json:"canReturn"`
	FollowUps    []followUp `json:"followUps"`
}

type followUp struct {
	ID         int64  `json:"id"`
	RequestID  int64  `json:"requestId"`
	EmployeeID int64  `json:"employeeId"`
	Name       string `json:"employeeName"`
	Kind       string `json:"kind"`
	DueDay     string `json:"dueDay"`
	Status     string `json:"status"`
	Note       string `json:"note"`
	DoneByName string `json:"doneByName"`
	DoneAt     Moment `json:"doneAt"`
	StartDate  string `json:"startDate"`
	Day        int    `json:"day"`
	CreatedAt  Moment `json:"createdAt"`
	CanDo      bool   `json:"canDo"`
	assignee   int64
}

const followUpSelect = `SELECT f.id,f.request_id,r.employee_id,e.first_name||' '||e.last_name,f.kind,f.due_day,f.status,f.note,COALESCE(b.first_name||' '||b.last_name,''),COALESCE(f.done_at,''),r.start_date,f.created_at,f.assignee_id
	FROM sick_followups f JOIN leave_requests r ON r.id=f.request_id JOIN employees e ON e.id=r.employee_id LEFT JOIN employees b ON b.id=f.done_by`

func (s *Server) scanFollowUp(row interface{ Scan(...any) error }, u *User) (followUp, error) {
	var f followUp
	err := row.Scan(&f.ID, &f.RequestID, &f.EmployeeID, &f.Name, &f.Kind, &f.DueDay, &f.Status, &f.Note, &f.DoneByName, &f.DoneAt, &f.StartDate, &f.CreatedAt, &f.assignee)
	f.Day = calendarDays(f.StartDate, s.today())
	f.CanDo = f.Status == "open" && (f.assignee == u.EmployeeID || u.can("leave.override"))
	return f, err
}

func (s *Server) spellOf(q *req, db DB, l *leaveRequest) (*spellFacts, error) {
	if l.Type != "sick" || l.Status != "approved" {
		return nil, nil
	}
	e, err := loadLeaveEmployee(db, l.EmployeeID)
	if err != nil {
		return nil, err
	}
	p, err := policyFor(db, "sick", e.Country)
	if err != nil {
		return nil, err
	}
	f := &spellFacts{Day: max(0, calendarDays(l.StartDate, min(s.today(), l.EndDate))), EmployerDays: p.EmployerPeriodDays,
		CanReturn: l.Open && canReturn(db, q.user, l.EmployeeID), FollowUps: []followUp{}}
	rows, err := db.Query(followUpSelect+` WHERE f.request_id=? ORDER BY f.due_day,f.id`, l.ID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		x, err := s.scanFollowUp(rows, q.user)
		if err != nil {
			return nil, err
		}
		f.FollowUps = append(f.FollowUps, x)
	}
	return f, rows.Err()
}

type followUpInput struct {
	Note  string `json:"note"`
	Event int64  `json:"event"` // newestEvent of the leave request as the client saw it
}

// completeFollowUp marks a follow-up as held. Only the manager it was given to and a
// holder of leave.override may do it; for others the task does not exist.
func (s *Server) completeFollowUp(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in followUpInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	f, err := s.scanFollowUp(db.QueryRow(followUpSelect+` WHERE f.id=?`, id), q.user)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && f.assignee != q.user.EmployeeID && !q.user.can("leave.override")) {
		return nil, notFound("The follow-up")
	}
	if err != nil {
		return nil, err
	}
	if f.Status != "open" {
		return nil, httpErr(409, "notOpen", q.say("This follow-up is already closed.", "Denne oppfølgingen er allerede lukket."))
	}
	note := strings.TrimSpace(in.Note)
	if len([]rune(note)) > 500 {
		return nil, fieldErrors(map[string]string{"note": q.say("The note can be at most 500 characters.", "Notatet kan være på høyst 500 tegn.")})
	}
	if _, err := db.Exec(`UPDATE sick_followups SET status='done',note=?,done_by=?,done_at=? WHERE id=?`, note, q.user.EmployeeID, s.stamp(), id); err != nil {
		return nil, err
	}
	what := map[string]string{"plan": "follow-up plan", "meeting": "dialogue meeting"}[f.Kind]
	if err := q.audit(db, "followup", "leave", f.RequestID, fmt.Sprintf("Marked the %s for %s as done", what, f.Name)); err != nil {
		return nil, err
	}
	return s.scanFollowUp(db.QueryRow(followUpSelect+` WHERE f.id=?`, id), q.user)
}

// reopenFollowUp takes back a "done" by whoever said it (or a holder of leave.override), while
// the person is still away. The note stays, for the next time. It reads no body; the client sends the
// event it saw in it (events.go).
func (s *Server) reopenFollowUp(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	f, err := s.scanFollowUp(db.QueryRow(followUpSelect+` WHERE f.id=?`, id), q.user)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && f.assignee != q.user.EmployeeID && !q.user.can("leave.override")) {
		return nil, notFound("The follow-up")
	}
	if err != nil {
		return nil, err
	}
	mine := count(db, `SELECT COUNT(*) FROM sick_followups WHERE id=? AND done_by=?`, id, q.user.EmployeeID) > 0
	if f.Status != "done" || openSpellOf(db, f.EmployeeID) != any(int(f.RequestID)) || (!mine && !q.user.can("leave.override")) {
		return nil, httpErr(409, "nothingToRevoke", q.say("This follow-up can no longer be reopened.", "Denne oppfølgingen kan ikke lenger åpnes igjen."))
	}
	if _, err := db.Exec(`UPDATE sick_followups SET status='open',done_by=NULL,done_at=NULL WHERE id=?`, id); err != nil {
		return nil, err
	}
	what := map[string]string{"plan": "follow-up plan", "meeting": "dialogue meeting"}[f.Kind]
	if err := q.audit(db, "followup.reopen", "leave", f.RequestID, fmt.Sprintf("Reopened the %s for %s", what, f.Name)); err != nil {
		return nil, err
	}
	return s.scanFollowUp(db.QueryRow(followUpSelect+` WHERE f.id=?`, id), q.user)
}

// seedSick gives the demo company sick leave that is still open: two reports of the
// `manager` demo user (one in the employer's period, one past four weeks) and, in the full
// company, one past seven weeks and some thirty more.
func seedSick(tx *seedTx, today time.Time) error {
	now := today.Format(dateLayout) + "T07:00:00Z"
	todayS := today.Format(dateLayout)
	start := func(id int64, daysAgo, grade int) error {
		from := today.AddDate(0, 0, -daysAgo).Format(dateLayout)
		e, err := loadLeaveEmployee(tx, id)
		if err != nil || e.HireDate > from || e.Status != "active" ||
			count(tx, `SELECT COUNT(*) FROM leave_requests WHERE employee_id=? AND status IN ('pending','approved') AND end_date>=?`, id, from) > 0 {
			return nil // somebody else will do
		}
		res, err := tx.Exec(`INSERT INTO leave_requests(employee_id,kind,start_date,end_date,days,status,created_at,grade_percent,is_open,updated_at) VALUES(?,'sick',?,?,0,'approved',?,?,1,?)`,
			id, from, dayBefore(from), from+"T07:30:00Z", grade, now)
		if err != nil {
			return err
		}
		request, _ := res.LastInsertId()
		return growSpell(tx, openSpell{id: request, employee: id, start: from, end: dayBefore(from), grade: grade}, todayS, now)
	}
	rows, err := tx.Query(`SELECT id,manager_id FROM employees WHERE status='active' AND manager_id IS NOT NULL AND id NOT BETWEEN 20 AND 31 ORDER BY id`)
	if err != nil {
		return err
	}
	var team, others []int64
	for rows.Next() {
		var id, manager int64
		if err := rows.Scan(&id, &manager); err != nil {
			rows.Close()
			return err
		}
		if manager == 21 {
			team = append(team, id)
		} else {
			others = append(others, id)
		}
	}
	rows.Close()
	open := func() int { return count(tx, `SELECT COUNT(*) FROM leave_requests WHERE is_open=1`) }
	try := func(ids []int64, want, daysAgo, grade int) error {
		for _, id := range ids {
			if open() >= want {
				return nil
			}
			if err := start(id, daysAgo, grade); err != nil {
				return err
			}
		}
		return nil
	}
	if err := try(team, 1, 28, 50); err != nil {
		return err
	}
	if err := try(team, 2, 2, 100); err != nil {
		return err
	}
	if len(others) > 1000 {
		if err := try(others, 3, 51, 60); err != nil {
			return err
		}
		for k := 0; k < 30; k++ {
			if err := try(others[40+k*70:], 4+k, 1+k*2, []int{100, 100, 50}[k%3]); err != nil {
				return err
			}
		}
	}
	if err := updateOnLeave(tx, todayS, todayS); err != nil {
		return err
	}
	return makeFollowUps(tx, todayS, now)
}
