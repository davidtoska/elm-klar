package main

import (
	"fmt"
)

// Delegations (plan 3.2): a person names a deputy for a period. While it holds the deputy is
// a second approver of the manager step, of the requests made in it (chainFrom) and of the
// ones that already waited (seatDeputies). When it ends, the deputy's open seats go.

type delegation struct {
	ID           int64  `json:"id"`
	ManagerID    int64  `json:"managerId"`
	ManagerName  string `json:"managerName"`
	DelegateID   int64  `json:"delegateId"`
	DelegateName string `json:"delegateName"`
	FromDate     string `json:"fromDate"`
	ToDate       string `json:"toDate"`
	CreatedAt    Moment `json:"createdAt"`
	Active       bool   `json:"active"`
	Mine         bool   `json:"mine"`
}

const delegationSelect = `SELECT d.id,d.manager_id,m.first_name||' '||m.last_name,d.delegate_id,x.first_name||' '||x.last_name,d.from_date,d.to_date,d.created_at
	FROM delegations d JOIN employees m ON m.id=d.manager_id JOIN employees x ON x.id=d.delegate_id`

func (s *Server) loadDelegations(db DB, me int64, where string, args ...any) ([]delegation, error) {
	rows, err := db.Query(delegationSelect+where, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	today := s.today()
	out := []delegation{}
	for rows.Next() {
		var d delegation
		if err := rows.Scan(&d.ID, &d.ManagerID, &d.ManagerName, &d.DelegateID, &d.DelegateName, &d.FromDate, &d.ToDate, &d.CreatedAt); err != nil {
			return nil, err
		}
		d.Active, d.Mine = d.FromDate <= today && d.ToDate >= today, d.ManagerID == me
		out = append(out, d)
	}
	return out, rows.Err()
}

// listDelegations answers the deputies the user has named and the ones they are, those of
// today and those ahead. A period that is over stays in the table and in the audit trail.
func (s *Server) listDelegations(q *req, db DB) (any, error) {
	me := q.user.EmployeeID
	return s.loadDelegations(db, me, ` WHERE (d.manager_id=? OR d.delegate_id=?) AND d.to_date>=? ORDER BY d.from_date,d.id`, me, me, s.today())
}

type delegationInput struct {
	DelegateID int64  `json:"delegateId"`
	FromDate   string `json:"fromDate"`
	ToDate     string `json:"toDate"`
}

// holdsOverride says whether the employee's account has a role with leave.override.
func holdsOverride(db DB, employee int64) bool {
	return count(db, `SELECT COUNT(*) FROM users u JOIN role_permissions p ON p.role=u.role WHERE u.employee_id=? AND u.active=1 AND p.permission='leave.override'`, employee) > 0
}

func (s *Server) createDelegation(q *req, db DB) (any, error) {
	var in delegationInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	me := q.user.EmployeeID
	f := map[string]string{}
	from, ok1 := parseDate(in.FromDate)
	to, ok2 := parseDate(in.ToDate)
	if !ok1 {
		f["fromDate"] = q.say("Enter the first day as YYYY-MM-DD.", "Skriv første dag som ÅÅÅÅ-MM-DD.")
	}
	if !ok2 {
		f["toDate"] = q.say("Enter the last day as YYYY-MM-DD.", "Skriv siste dag som ÅÅÅÅ-MM-DD.")
	}
	if ok1 && ok2 && to.Before(from) {
		f["toDate"] = q.say("The last day cannot be before the first day.", "Siste dag kan ikke være før første dag.")
	}
	switch {
	case in.DelegateID == 0:
		f["delegateId"] = q.say("Choose who acts for you.", "Velg hvem som handler for deg.")
	case in.DelegateID == me:
		f["delegateId"] = q.say("You cannot be your own deputy.", "Du kan ikke være din egen stedfortreder.")
	case !canAct(db, in.DelegateID, me):
		f["delegateId"] = q.say("This person cannot act as a deputy.", "Denne personen kan ikke være stedfortreder.")
	case count(db, `SELECT COUNT(*) FROM employees WHERE manager_id=? AND status<>'terminated'`, in.DelegateID) == 0 && !holdsOverride(db, in.DelegateID):
		f["delegateId"] = q.say("A deputy must lead a team or work in HR.", "En stedfortreder må lede et team eller jobbe i HR.")
	}
	if len(f) > 0 {
		return nil, fieldErrors(f)
	}
	now := s.stamp()
	res, err := db.Exec(`INSERT INTO delegations(manager_id,delegate_id,from_date,to_date,created_at) VALUES(?,?,?,?,?)`, me, in.DelegateID, in.FromDate, in.ToDate, now)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := q.audit(db, "create", "delegation", id, fmt.Sprintf("%s named %s as deputy from %s to %s", q.user.Name, lookupName(db, `SELECT first_name||' '||last_name FROM employees WHERE id=?`, in.DelegateID), in.FromDate, in.ToDate)); err != nil {
		return nil, err
	}
	if err := seatDeputies(db, s.today(), now); err != nil {
		return nil, err
	}
	list, err := s.loadDelegations(db, me, ` WHERE d.id=?`, id)
	if err != nil || len(list) == 0 {
		return nil, err
	}
	return created{list[0]}, nil
}

func (s *Server) deleteDelegation(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	list, err := s.loadDelegations(db, q.user.EmployeeID, ` WHERE d.id=? AND d.manager_id=? AND d.to_date>=?`, id, q.user.EmployeeID, s.today())
	if err != nil {
		return nil, err
	}
	if len(list) == 0 {
		return nil, notFound("The deputy")
	}
	if _, err := db.Exec(`DELETE FROM delegations WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := seatDeputies(db, s.today(), s.stamp()); err != nil {
		return nil, err
	}
	return nil, q.audit(db, "delete", "delegation", id, fmt.Sprintf("%s ended the deputy %s", q.user.Name, list[0].DelegateName))
}

// seatDeputies brings the pending requests in line with the delegations that hold today: a
// deputy gets a seat beside a manager who has not decided, and an open seat goes when its
// delegation no longer holds. It runs when a delegation is made or ended and when the day
// changes, and changes nothing the second time.
func seatDeputies(db DB, today, now string) error {
	if _, err := db.Exec(`DELETE FROM approval_approvers WHERE rowid IN (
		SELECT a.rowid FROM leave_requests r JOIN approval_steps s ON s.subject='leave' AND s.subject_id=r.id JOIN approval_approvers a ON a.step_id=s.id
		WHERE r.status='pending' AND a.decision='pending' AND a.acting_for IS NOT NULL
		AND NOT EXISTS (SELECT 1 FROM delegations d WHERE d.manager_id=a.acting_for AND d.delegate_id=a.employee_id AND d.from_date<=? AND d.to_date>=?))`, today, today); err != nil {
		return err
	}
	rows, err := db.Query(`SELECT DISTINCT s.id,r.id,r.employee_id,r.kind,r.start_date,r.end_date,e.first_name||' '||e.last_name,d.manager_id,d.delegate_id
		FROM delegations d JOIN approval_approvers a ON a.employee_id=d.manager_id AND a.decision='pending' AND a.acting_for IS NULL
		JOIN approval_steps s ON s.id=a.step_id AND s.subject='leave' AND s.label='Manager'
		JOIN leave_requests r ON r.id=s.subject_id AND r.status='pending' JOIN employees e ON e.id=r.employee_id
		WHERE d.from_date<=? AND d.to_date>=?
		AND NOT EXISTS (SELECT 1 FROM approval_approvers x WHERE x.step_id=s.id AND (x.employee_id=d.delegate_id OR x.decision='approved'))
		ORDER BY r.id,d.id`, today, today)
	if err != nil {
		return err
	}
	type seat struct {
		step, request, requester, manager, deputy int64
		kind, start, end, name                    string
	}
	var seats []seat
	for rows.Next() {
		var x seat
		if err := rows.Scan(&x.step, &x.request, &x.requester, &x.kind, &x.start, &x.end, &x.name, &x.manager, &x.deputy); err != nil {
			rows.Close()
			return err
		}
		seats = append(seats, x)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	for _, x := range seats {
		if !canAct(db, x.deputy, x.requester) {
			continue
		}
		res, err := db.Exec(`INSERT INTO approval_approvers(step_id,employee_id,acting_for) VALUES(?,?,?) ON CONFLICT DO NOTHING`, x.step, x.deputy, x.manager)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			continue // the deputy of two managers of the same step
		}
		if err := notify(db, x.deputy, "leave.waiting", map[string]any{"type": x.kind, "startDate": x.start, "endDate": x.end, "by": x.name}, "leave", x.request, now); err != nil {
			return err
		}
	}
	return nil
}
