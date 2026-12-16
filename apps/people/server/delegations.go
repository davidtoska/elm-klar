package main

import (
	"fmt"
)

// Delegations (plan 3.2): a person names a deputy for a period. A request made while
// it holds gets the deputy as a second approver of the manager step.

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

// listDelegations answers the deputies the user has named and the ones they are.
func (s *Server) listDelegations(q *req, db DB) (any, error) {
	me := q.user.EmployeeID
	return s.loadDelegations(db, me, ` WHERE d.manager_id=? OR d.delegate_id=? ORDER BY d.to_date DESC,d.id DESC`, me, me)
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
	list, err := s.loadDelegations(db, q.user.EmployeeID, ` WHERE d.id=? AND d.manager_id=?`, id, q.user.EmployeeID)
	if err != nil {
		return nil, err
	}
	if len(list) == 0 {
		return nil, notFound("The deputy")
	}
	if _, err := db.Exec(`DELETE FROM delegations WHERE id=?`, id); err != nil {
		return nil, err
	}
	return nil, q.audit(db, "delete", "delegation", id, fmt.Sprintf("%s ended the deputy %s", q.user.Name, list[0].DelegateName))
}
