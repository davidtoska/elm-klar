package main

import (
	"database/sql"
	"fmt"
)

// Home (plan screen 2): every block has its own endpoint, GET /api/me/home/{part}, so one
// block can fail and be retried alone. A part the user holds no permission for is 403;
// the client builds a block only when it holds the permission, so a role without it
// makes no request at all. Parts of the personal blocks are here, those of the company
// in home_company.go.

// homeParts names each part with the permission it needs.
var homeParts = map[string]string{
	"me":               "leave.request",
	"team":             "leave.viewTeam",
	"company":          "reports.view",
	"headcountByMonth": "reports.view",
	"hiresAndLeavers":  "reports.view",
	"byDepartment":     "reports.view",
	"activity":         "audit.view",
}

func (s *Server) homePart(q *req, db DB) (any, error) {
	part := q.r.PathValue("part")
	permission, known := homeParts[part]
	if !known {
		return nil, notFound("The home block")
	}
	if !q.user.can(permission) {
		return nil, forbidden()
	}
	switch part {
	case "me":
		return s.homeMe(q, db)
	case "team":
		return s.homeTeam(q, db)
	case "company":
		return s.homeCompany(q, db)
	case "headcountByMonth":
		return s.homeHeadcountByMonth(q, db)
	case "hiresAndLeavers":
		return s.homeHiresAndLeavers(q, db)
	case "byDepartment":
		return s.homeByDepartment(q, db)
	}
	return s.homeActivity(q, db)
}

type homeTask struct {
	ID      int64  `json:"id"`
	RunID   int64  `json:"runId"`
	Title   string `json:"title"`
	DueDate string `json:"dueDate"`
	Done    bool   `json:"done"`
}

type homeLeave struct {
	ID        int64  `json:"id"`
	Type      string `json:"type"`
	StartDate string `json:"startDate"`
	EndDate   string `json:"endDate"`
	AmountC   int    `json:"amountC"`
	Status    string `json:"status"`
	Open      bool   `json:"open"`
}

type homeChange struct {
	Kind          string `json:"kind"`
	EffectiveFrom string `json:"effectiveFrom"`
	Title         string `json:"title"`
	Reason        string `json:"reason"`
}

// homeMe is "My time off", my tasks and my scheduled changes. A person who has not started
// yet (a new hire) also gets the facts of the first day.
func (s *Server) homeMe(q *req, db DB) (any, error) {
	today := s.today()
	e, err := loadEmployee(db, q.user.EmployeeID)
	if err != nil {
		return nil, err
	}
	out := map[string]any{"today": today, "newHire": e.HireDate > today}
	if e.HireDate > today {
		out["firstDay"] = map[string]any{"date": e.HireDate, "managerName": e.ManagerName, "location": e.Location}
	}
	// the vacation balance of the current leave year
	var year int
	fmt.Sscanf(today[:4], "%d", &year)
	le, err := loadLeaveEmployee(db, e.ID)
	if err != nil {
		return nil, err
	}
	a, err := availableFor(db, le, "vacation", year, today, fmt.Sprintf("%04d-12-31", year), 0)
	if err != nil {
		return nil, err
	}
	out["vacation"] = map[string]any{"year": year, "availableC": a.AvailableC, "balanceC": a.BalanceC, "pendingC": a.PendingC, "grantedC": a.GrantedC}
	// the next leave of mine, pending or approved, from today on
	var next homeLeave
	err = db.QueryRow(`SELECT id,kind,start_date,end_date,amount_c,status,is_open FROM leave_requests
		WHERE employee_id=? AND status IN ('pending','approved') AND end_date>=? ORDER BY start_date,id LIMIT 1`, e.ID, today).
		Scan(&next.ID, &next.Type, &next.StartDate, &next.EndDate, &next.AmountC, &next.Status, &next.Open)
	switch {
	case err == sql.ErrNoRows:
		out["nextLeave"] = nil
	case err != nil:
		return nil, err
	default:
		out["nextLeave"] = next
	}
	tasks, err := homeTasks(q, db, e.ID)
	if err != nil {
		return nil, err
	}
	out["tasks"] = tasks
	out["tasksTotal"] = count(db, `SELECT COUNT(*) FROM checklist_tasks t JOIN checklist_runs r ON r.id=t.run_id WHERE r.employee_id=? AND r.status='running' AND r.kind='onboarding'`, e.ID)
	out["tasksDone"] = count(db, `SELECT COUNT(*) FROM checklist_tasks t JOIN checklist_runs r ON r.id=t.run_id WHERE r.employee_id=? AND r.status='running' AND r.kind='onboarding' AND t.status<>'open'`, e.ID)
	changes, err := homeChanges(db, e.ID, today)
	if err != nil {
		return nil, err
	}
	out["scheduled"] = changes
	return out, nil
}

// homeTasks are the open checklist tasks assigned to the person, the next due first.
func homeTasks(q *req, db DB, employee int64) ([]homeTask, error) {
	rows, err := db.Query(`SELECT t.id,t.run_id,CASE WHEN ?='nb' THEN t.title_nb ELSE t.title_en END,t.due_date FROM checklist_tasks t JOIN checklist_runs r ON r.id=t.run_id
		WHERE t.assignee_id=? AND t.status='open' AND r.status='running' ORDER BY t.due_date,t.id LIMIT 8`, q.say("en", "nb"), employee)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []homeTask{}
	for rows.Next() {
		var t homeTask
		if err := rows.Scan(&t.ID, &t.RunID, &t.Title, &t.DueDate); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

// homeChanges lists the records of a person that start after today: job records and pay
// records. The person sees their own, so the pay record is allowed here.
func homeChanges(db DB, employee int64, today string) ([]homeChange, error) {
	rows, err := db.Query(`SELECT 'job',effective_from,title,reason FROM employment_records WHERE employee_id=? AND cancelled_at IS NULL AND effective_from>?
		UNION ALL SELECT 'pay',effective_from,'',reason FROM compensation_records WHERE employee_id=? AND cancelled_at IS NULL AND effective_from>?
		ORDER BY 2,1`, employee, today, employee, today)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []homeChange{}
	for rows.Next() {
		var c homeChange
		if err := rows.Scan(&c.Kind, &c.EffectiveFrom, &c.Title, &c.Reason); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

type teamRow struct {
	ID        int64  `json:"id"`
	Name      string `json:"name"`
	Title     string `json:"title"`
	State     string `json:"state"`
	AwayUntil string `json:"awayUntil"`
	// AwayOpen: the absence of today has no last day yet, so awayUntil is empty.
	AwayOpen        bool   `json:"awayOpen"`
	VacationLeftC   int    `json:"vacationLeftC"`
	ReviewStatus    string `json:"reviewStatus"`
	ProbationEnd    string `json:"probationEnd"`
	HireDate        string `json:"hireDate"`
	TerminationDate string `json:"terminationDate"`
}

// homeTeam lists the direct reports of the signed-in person.
func (s *Server) homeTeam(q *req, db DB) (any, error) {
	today := s.today()
	var year int
	fmt.Sscanf(today[:4], "%d", &year)
	rows, err := db.Query(employeeSelect+` WHERE e.manager_id=? AND e.status<>'terminated' ORDER BY e.last_name COLLATE NOCASE,e.first_name COLLATE NOCASE`, q.user.EmployeeID)
	if err != nil {
		return nil, err
	}
	var people []employeeRecord
	for rows.Next() {
		var e employeeRecord
		if err := e.scan(rows); err != nil {
			rows.Close()
			return nil, err
		}
		people = append(people, e)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()
	out := []teamRow{}
	for i := range people {
		e := &people[i]
		r := teamRow{ID: e.ID, Name: e.FirstName + " " + e.LastName, Title: e.Title, State: e.state(today), ProbationEnd: e.ProbationEnd, HireDate: e.HireDate, TerminationDate: e.TerminationDate}
		// a person who is away today is away until the last day of the approved request that covers today;
		// without its name SQLite takes the index on the status and reads every approved request
		_ = db.QueryRow(`SELECT COALESCE(MAX(end_date),'') FROM leave_requests INDEXED BY leave_employee WHERE employee_id=? AND status='approved' AND start_date<=? AND end_date>=? AND EXISTS (SELECT 1 FROM leave_days d WHERE d.request_id=leave_requests.id AND d.day=?)`,
			e.ID, today, today, today).Scan(&r.AwayUntil)
		if openSpellOf(db, e.ID) != nil {
			r.AwayUntil, r.AwayOpen = "", true
		}
		_ = db.QueryRow(`SELECT f.status FROM review_cycles c CROSS JOIN review_forms f ON f.cycle_id=c.id AND f.employee_id=? AND f.kind='manager' ORDER BY c.id DESC LIMIT 1`, e.ID).Scan(&r.ReviewStatus)
		le, err := loadLeaveEmployee(db, e.ID)
		if err != nil {
			return nil, err
		}
		a, err := availableFor(db, le, "vacation", year, today, fmt.Sprintf("%04d-12-31", year), 0)
		if err != nil {
			return nil, err
		}
		r.VacationLeftC = a.AvailableC
		out = append(out, r)
	}
	return map[string]any{"items": out, "total": len(out), "today": today}, nil
}
