package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"
)

type workEmployee struct {
	Email      string `json:"email"`
	Name       string `json:"name"`
	Role       string `json:"role"`
	Department string `json:"department"`
}
type workTask struct {
	ID          string         `json:"id"`
	Title       string         `json:"title"`
	Description string         `json:"description"`
	Assignee    string         `json:"assignee"`
	Project     string         `json:"project"`
	Due         string         `json:"due"`
	Priority    string         `json:"priority"`
	Status      string         `json:"status"`
	Checklist   []checkItem    `json:"checklist"`
	Comments    []workComment  `json:"comments"`
	Decisions   []workDecision `json:"decisions"`
	CalendarID  string         `json:"calendarId"`
	EventID     string         `json:"eventId"`
	Version     int            `json:"version"`
}
type checkItem struct {
	Title string `json:"title"`
	Done  bool   `json:"done"`
}
type workComment struct {
	Author string `json:"author"`
	Text   string `json:"text"`
	At     string `json:"at"`
}
type workDecision struct {
	Approver string `json:"approver"`
	Decision string `json:"decision"`
	Comment  string `json:"comment"`
	At       string `json:"at"`
}
type workAudit struct {
	Actor  string `json:"actor"`
	Action string `json:"action"`
	TaskID string `json:"taskId"`
	At     string `json:"at"`
}

var workDepartments = []string{"Operations", "Engineering", "Finance", "People", "Sales", "Logistics", "Customer success", "Compliance"}
var workProjects = []string{"Warehouse launch", "Platform", "Procurement", "Operations", "Customer portal", "Security review", "Annual planning", "Supply chain", "New markets", "People development", "Data migration", "Quality program"}
var demoWorkRoles = map[string]string{"ada@example.com": "admin", "bob@example.com": "manager", "cleo@example.com": "employee", "dana@example.com": "manager", "evan@example.com": "auditor", "frida@example.com": "employee"}

func putWorkTask(tx *sql.Tx, t *workTask) error {
	raw, err := json.Marshal(t)
	if err != nil {
		return err
	}
	_, err = tx.Exec(`INSERT INTO work_tasks(id,title,assignee,project,due,priority,status,version,record) VALUES(?,?,?,?,?,?,?,?,?)
ON CONFLICT(id) DO UPDATE SET title=excluded.title,assignee=excluded.assignee,project=excluded.project,due=excluded.due,priority=excluded.priority,status=excluded.status,version=excluded.version,record=excluded.record`, t.ID, t.Title, t.Assignee, t.Project, t.Due, t.Priority, t.Status, t.Version, string(raw))
	return err
}

// Additive, transactional initialization: never replace an existing calendar or
// workspace. Synthetic directory members are not login accounts.
func (s *store) initializeWorkplace(demo bool) error {
	_, err := s.db.Exec(`CREATE TABLE IF NOT EXISTS work_employees(email TEXT PRIMARY KEY,name TEXT NOT NULL,role TEXT NOT NULL,department TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS work_employee_department ON work_employees(department,name);
CREATE TABLE IF NOT EXISTS work_tasks(id TEXT PRIMARY KEY,title TEXT NOT NULL,assignee TEXT NOT NULL,project TEXT NOT NULL,due TEXT NOT NULL,priority TEXT NOT NULL,status TEXT NOT NULL,version INTEGER NOT NULL,record TEXT NOT NULL CHECK(json_valid(record)));
CREATE INDEX IF NOT EXISTS work_task_due ON work_tasks(due,id);
CREATE INDEX IF NOT EXISTS work_task_status ON work_tasks(status,due,id);
CREATE INDEX IF NOT EXISTS work_task_assignee ON work_tasks(assignee,due,id);
CREATE INDEX IF NOT EXISTS work_task_project ON work_tasks(project,due,id);
CREATE TABLE IF NOT EXISTS work_audit(id INTEGER PRIMARY KEY,actor TEXT NOT NULL,action TEXT NOT NULL,task_id TEXT NOT NULL,at TEXT NOT NULL);`)
	if err != nil {
		return err
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var count int
	if err = tx.QueryRow("SELECT COUNT(*) FROM metadata WHERE key='workplace-v1'").Scan(&count); err != nil {
		return err
	}
	if count != 0 {
		return nil
	}
	d, err := loadState(tx)
	if err != nil {
		return err
	}
	if demo {
		for _, person := range []struct{ name, email string }{{"Dana Solberg", "dana@example.com"}, {"Evan Lund", "evan@example.com"}, {"Frida Nilsen", "frida@example.com"}} {
			if d.findUser(person.email) == nil {
				if _, err = d.createUser(person.name, person.email, demoPassword(), "Europe/Oslo"); err != nil {
					return err
				}
			}
		}
		if err = saveState(tx, d); err != nil {
			return err
		}
	}
	for i, u := range d.Users {
		role := "employee"
		if i == 0 {
			role = "admin"
		}
		if demo && demoWorkRoles[u.Email] != "" {
			role = demoWorkRoles[u.Email]
		}
		if _, err = tx.Exec("INSERT INTO work_employees VALUES(?,?,?,?)", u.Email, u.Name, role, workDepartments[i%len(workDepartments)]); err != nil {
			return err
		}
	}
	if demo {
		firstNames := []string{"Alex", "Morgan", "Sam", "Robin", "Jamie", "Taylor", "Charlie", "Jordan", "Avery", "Riley"}
		lastNames := []string{"Berg", "Hansen", "Olsen", "Lund", "Dahl", "Nilsen", "Solberg", "Strand", "Moen", "Vik"}
		for i := 0; i < 5000; i++ {
			email := fmt.Sprintf("employee%04d@example.test", i+1)
			role := "employee"
			if i%25 == 0 {
				role = "manager"
			}
			name := fmt.Sprintf("%s %s %04d", firstNames[i%10], lastNames[(i/10)%10], i+1)
			if _, err = tx.Exec("INSERT INTO work_employees VALUES(?,?,?,?)", email, name, role, workDepartments[i%8]); err != nil {
				return err
			}
		}
		today := time.Now().In(location("Europe/Oslo"))
		for i := 0; i < 30000; i++ {
			assignee := fmt.Sprintf("employee%04d@example.test", i%5000+1)
			// The first forty items give the six sign-in identities useful work.
			if i < 40 {
				assignee = []string{"cleo@example.com", "frida@example.com", "bob@example.com", "dana@example.com"}[i%4]
			}
			status := []string{"todo", "in-progress", "review", "done", "rejected"}[i%5]
			if i == 0 {
				status = "todo"
			}
			if i == 1 {
				status = "review"
			}
			t := &workTask{ID: fmt.Sprintf("TASK-%06d", i+1), Title: fmt.Sprintf("%s · %s %05d", workProjects[i%12], []string{"Prepare release", "Verify delivery", "Review controls", "Coordinate rollout", "Resolve exceptions"}[(i/12)%5], i+1), Description: "Deliver the agreed scope, attach the outcome as a comment and request two independent approval steps.", Assignee: assignee, Project: workProjects[i%12], Due: today.AddDate(0, 0, i%61-20).Format("2006-01-02"), Priority: []string{"normal", "high", "urgent"}[i%3], Status: status, Checklist: []checkItem{{"Prepare deliverable", status == "review" || status == "done"}, {"Verify with the team", status == "review" || status == "done"}}, Comments: []workComment{}, Decisions: []workDecision{}, Version: 1}
			if status == "done" {
				t.Decisions = []workDecision{{"bob@example.com", "approve", "Operations verified", now()}, {"ada@example.com", "approve", "Leadership verified", now()}}
			}
			if status == "rejected" {
				t.Decisions = []workDecision{{"dana@example.com", "reject", "Please include the verification results.", now()}}
			}
			if err = putWorkTask(tx, t); err != nil {
				return err
			}
		}
		if _, err = tx.Exec("INSERT INTO work_audit(actor,action,task_id,at) VALUES(?,?,?,?)", "system", "Initialized 5,006 employees and 30,000 work items", "", now()); err != nil {
			return err
		}
		if err = seedWorkCalendars(d); err != nil {
			return err
		}
		if err = saveState(tx, d); err != nil {
			return err
		}
	}
	if _, err = tx.Exec("INSERT INTO metadata(key,value) VALUES('workplace-v1','1')"); err != nil {
		return err
	}
	return tx.Commit()
}

func seedWorkCalendars(d *state) error {
	owner := d.findUser("ada@example.com")
	if owner == nil {
		return nil
	}
	today := time.Now().In(location("Europe/Oslo"))
	for index, department := range workDepartments {
		c := d.createCalendar(owner, object{"summary": department + " planning", "timeZone": "Europe/Oslo"})
		for _, email := range []string{"bob@example.com", "cleo@example.com", "dana@example.com", "evan@example.com", "frida@example.com"} {
			if d.findUser(email) == nil {
				continue
			}
			role := "reader"
			if demoWorkRoles[email] == "manager" {
				role = "writer"
			}
			if demoWorkRoles[email] == "auditor" {
				role = "freeBusyReader"
			}
			c.ACL = append(c.ACL, object{"id": "user:" + email, "role": role, "scope": object{"type": "user", "value": email}})
		}
		for i := 0; i < 300; i++ {
			day := today.AddDate(0, 0, i/2-30).Format("2006-01-02")
			hour := 8 + (i%2)*5 + (index % 3)
			body := object{"summary": fmt.Sprintf("%s · %s %03d", department, []string{"Delivery review", "Team planning", "Capacity check"}[i%3], i+1), "description": "Department coordination meeting in the large-data consumer experiment.", "location": fmt.Sprintf("Room %d", index+1), "start": object{"dateTime": fmt.Sprintf("%sT%02d:00:00", day, hour), "timeZone": "Europe/Oslo"}, "end": object{"dateTime": fmt.Sprintf("%sT%02d:45:00", day, hour), "timeZone": "Europe/Oslo"}}
			if i%50 == 0 {
				body["attendees"] = []object{{"email": "cleo@example.com"}, {"email": "frida@example.com"}}
			}
			ev, err := d.shapeEvent(c, owner, body, nil)
			if err != nil {
				return err
			}
			c.Events[str(ev["id"])] = ev
		}
	}
	return nil
}

func workError(code int, message string) error { return apiError(code, "workplace", message) }
func workManager(role string) bool             { return role == "admin" || role == "manager" }
func getWorkEmployee(tx *sql.Tx, email string) (workEmployee, error) {
	e := workEmployee{}
	err := tx.QueryRow("SELECT email,name,role,department FROM work_employees WHERE email=?", email).Scan(&e.Email, &e.Name, &e.Role, &e.Department)
	return e, err
}
func auditWork(tx *sql.Tx, email, id, action string) error {
	_, err := tx.Exec("INSERT INTO work_audit(actor,action,task_id,at) VALUES(?,?,?,?)", email, action, id, now())
	return err
}

// This HTTP boundary reads one session and a bounded SQL page. It deliberately
// bypasses the legacy calendar aggregate loader for directory/task requests.
func (a *application) serveWorkplace(w http.ResponseWriter, q *request) {
	tx, err := a.store.db.Begin()
	if err != nil {
		sendError(w, err)
		return
	}
	defer tx.Rollback()
	cookie, e := q.r.Cookie("calendar_session")
	if e != nil {
		sendError(w, workError(401, "Sign in first."))
		return
	}
	var raw string
	if err = tx.QueryRow("SELECT users.record FROM sessions JOIN users ON users.email=sessions.email WHERE sessions.token=?", cookie.Value).Scan(&raw); err != nil {
		sendError(w, workError(401, "Sign in first."))
		return
	}
	var u user
	if err = json.Unmarshal([]byte(raw), &u); err != nil {
		sendError(w, err)
		return
	}
	q.u = &u
	// Newly registered accounts get the lowest role; the first account bootstraps
	// an empty non-demo organization, within the same write transaction.
	var n int
	if err = tx.QueryRow("SELECT COUNT(*) FROM work_employees").Scan(&n); err != nil {
		sendError(w, err)
		return
	}
	role := "employee"
	if n == 0 {
		if _, err = tx.Exec(`INSERT INTO work_employees(email,name,role,department)
SELECT email,json_extract(record,'$.name'),'admin','Operations' FROM users ORDER BY rowid LIMIT 1`); err != nil {
			sendError(w, err)
			return
		}
	}
	if _, err = tx.Exec("INSERT OR IGNORE INTO work_employees VALUES(?,?,?,?)", u.Email, u.Name, role, "Operations"); err != nil {
		sendError(w, err)
		return
	}
	me, err := getWorkEmployee(tx, u.Email)
	if err != nil {
		sendError(w, err)
		return
	}
	// A create (POST) sent again with its Idempotency-Key gets the first answer.
	scope := idempotencyScope(q)
	key := q.r.Header.Get(idempotencyHeader)
	if scope != "" {
		rp, e := findReplay(tx, key, scope)
		if e != nil {
			sendError(w, e)
			return
		}
		if rp != nil {
			writeReplay(w, rp)
			return
		}
	}
	result, err := a.workplaceRoute(tx, q, me)
	if err == nil && scope != "" {
		var encoded []byte
		if encoded, err = json.Marshal(result); err == nil {
			err = storeReplay(tx, key, scope, http.StatusOK, append(encoded, '\n'))
		}
	}
	if err == nil {
		err = tx.Commit()
	}
	if err != nil {
		sendError(w, err)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	json.NewEncoder(w).Encode(result)
}

func workPage(q *request) (int, error) {
	s := q.r.URL.Query().Get("page")
	if s == "" {
		return 0, nil
	}
	n, e := strconv.Atoi(s)
	if e != nil || n < 0 || n > 1000000 {
		return 0, workError(400, "Invalid page.")
	}
	return n, nil
}

const workPageSize = 25

func (a *application) workSnapshot(tx *sql.Tx, q *request, me workEmployee) (object, error) {
	page, err := workPage(q)
	if err != nil {
		return nil, err
	}
	v := q.r.URL.Query()
	where := "1=1"
	args := []any{}
	if search := strings.TrimSpace(v.Get("q")); search != "" {
		where += ` AND (title LIKE ? ESCAPE '\' OR id LIKE ? ESCAPE '\')`
		needle := "%" + escapeLike(search) + "%"
		args = append(args, needle, needle)
	}
	for _, key := range []string{"status", "project", "assignee", "priority"} {
		if value := v.Get(key); value != "" {
			where += " AND " + key + "=?"
			args = append(args, value)
		}
	}
	if v.Get("mine") == "true" {
		where += " AND assignee=?"
		args = append(args, me.Email)
	}
	if v.Get("overdue") == "true" {
		where += " AND due<? AND status NOT IN ('done','rejected')"
		args = append(args, time.Now().In(location("Europe/Oslo")).Format("2006-01-02"))
	}
	var total int
	if err = tx.QueryRow("SELECT COUNT(*) FROM work_tasks WHERE "+where, args...).Scan(&total); err != nil {
		return nil, err
	}
	sortColumn := v.Get("sort")
	if !map[string]bool{"title": true, "assignee": true, "project": true, "due": true, "status": true, "priority": true}[sortColumn] {
		sortColumn = "due"
	}
	direction := "ASC"
	if v.Get("direction") == "desc" {
		direction = "DESC"
	}
	rows, err := tx.Query("SELECT record FROM work_tasks WHERE "+where+" ORDER BY "+sortColumn+" "+direction+",id LIMIT ? OFFSET ?", append(args, workPageSize, page*workPageSize)...)
	if err != nil {
		return nil, err
	}
	tasks := []*workTask{}
	for rows.Next() {
		var raw string
		var task workTask
		if err = rows.Scan(&raw); err != nil {
			rows.Close()
			return nil, err
		}
		if err = json.Unmarshal([]byte(raw), &task); err != nil {
			rows.Close()
			return nil, err
		}
		tasks = append(tasks, &task)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return nil, err
	}
	employees, employeeTotal, err := searchWorkEmployees(tx, v.Get("people"), page)
	if err != nil {
		return nil, err
	}
	stats := object{}
	for key, query := range map[string]string{"employees": "SELECT COUNT(*) FROM work_employees", "tasks": "SELECT COUNT(*) FROM work_tasks", "review": "SELECT COUNT(*) FROM work_tasks WHERE status='review'", "done": "SELECT COUNT(*) FROM work_tasks WHERE status='done'", "mine": "SELECT COUNT(*) FROM work_tasks WHERE assignee=? AND status NOT IN ('done','rejected')"} {
		var n int
		var e error
		if key == "mine" {
			e = tx.QueryRow(query, me.Email).Scan(&n)
		} else {
			e = tx.QueryRow(query).Scan(&n)
		}
		if e != nil {
			return nil, e
		}
		stats[key] = n
	}
	projects := []object{}
	rows, err = tx.Query("SELECT project,COUNT(*),SUM(status='done'),SUM(status='review') FROM work_tasks GROUP BY project ORDER BY project")
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var name string
		var total, done, review int
		if err = rows.Scan(&name, &total, &done, &review); err != nil {
			rows.Close()
			return nil, err
		}
		projects = append(projects, object{"name": name, "total": total, "done": done, "review": review})
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return nil, err
	}
	audit := []workAudit{}
	rows, err = tx.Query("SELECT actor,action,task_id,at FROM work_audit ORDER BY id DESC LIMIT 50")
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var e workAudit
		if err = rows.Scan(&e.Actor, &e.Action, &e.TaskID, &e.At); err != nil {
			rows.Close()
			return nil, err
		}
		audit = append(audit, e)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return nil, err
	}
	calendars := []object{}
	// Only the few calendars, never their events, are needed for the schedule picker.
	rows, err = tx.Query("SELECT record FROM calendars ORDER BY id")
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var raw string
		var c calendar
		if err = rows.Scan(&raw); err != nil {
			rows.Close()
			return nil, err
		}
		if err = json.Unmarshal([]byte(raw), &c); err != nil {
			rows.Close()
			return nil, err
		}
		if roleRank[roleOf(&c, q.u)] >= 3 {
			calendars = append(calendars, object{"id": c.ID, "name": c.Summary})
		}
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return nil, err
	}
	return object{"me": me.Email, "role": me.Role, "employees": employees, "employeeTotal": employeeTotal, "tasks": tasks, "total": total, "page": page, "stats": stats, "projects": projects, "audit": audit, "calendars": calendars}, nil
}
func escapeLike(s string) string {
	return strings.NewReplacer("\\", "\\\\", "%", "\\%", "_", "\\_").Replace(s)
}
func searchWorkEmployees(tx *sql.Tx, search string, page int) ([]workEmployee, int, error) {
	needle := "%" + escapeLike(strings.TrimSpace(search)) + "%"
	where := ` WHERE (name LIKE ? ESCAPE '\' OR email LIKE ? ESCAPE '\' OR department LIKE ? ESCAPE '\')`
	var total int
	if err := tx.QueryRow("SELECT COUNT(*) FROM work_employees"+where, needle, needle, needle).Scan(&total); err != nil {
		return nil, 0, err
	}
	rows, err := tx.Query("SELECT email,name,role,department FROM work_employees"+where+" ORDER BY name,email LIMIT ? OFFSET ?", needle, needle, needle, workPageSize, page*workPageSize)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()
	people := []workEmployee{}
	for rows.Next() {
		var e workEmployee
		if err = rows.Scan(&e.Email, &e.Name, &e.Role, &e.Department); err != nil {
			return nil, 0, err
		}
		people = append(people, e)
	}
	return people, total, rows.Err()
}

func (a *application) workplaceRoute(tx *sql.Tx, q *request, me workEmployee) (any, error) {
	p, b, m := q.parts, q.body, q.r.Method
	if len(p) == 2 && m == "GET" {
		return a.workSnapshot(tx, q, me)
	}
	if len(p) == 3 && p[2] == "people" && m == "GET" {
		people, total, err := searchWorkEmployees(tx, q.r.URL.Query().Get("q"), 0)
		return object{"items": people, "total": total}, err
	}
	if len(p) == 3 && p[2] == "employees" && m == "POST" {
		if me.Role != "admin" {
			return nil, workError(403, "Only administrators can change organization roles.")
		}
		email, next, dept := str(b["email"]), str(b["role"]), strings.TrimSpace(str(b["department"]))
		if email == me.Email {
			return nil, workError(400, "Ask another administrator to change your role.")
		}
		if next != "admin" && next != "manager" && next != "employee" && next != "facilities" && next != "auditor" {
			return nil, workError(400, "Unknown organization role.")
		}
		if dept == "" || len(dept) > 100 {
			return nil, workError(400, "Department is required (up to 100 characters).")
		}
		old, err := getWorkEmployee(tx, email)
		if err != nil {
			return nil, workError(404, "Employee not found.")
		}
		if str(b["previousRole"]) != old.Role || str(b["previousDepartment"]) != old.Department {
			return nil, workError(409, "Employee changed. Refresh before saving.")
		}
		if _, err = tx.Exec("UPDATE work_employees SET role=?,department=? WHERE email=?", next, dept, email); err != nil {
			return nil, err
		}
		if err = auditWork(tx, me.Email, "", "Changed "+email+" to "+next+" / "+dept); err != nil {
			return nil, err
		}
		return object{"ok": true}, nil
	}
	if len(p) == 3 && p[2] == "tasks" && m == "POST" {
		if !workManager(me.Role) {
			return nil, workError(403, "Only managers and administrators can assign work.")
		}
		title, assignee, due := strings.TrimSpace(str(b["title"])), str(b["assignee"]), str(b["due"])
		e, err := getWorkEmployee(tx, assignee)
		if title == "" || len(title) > 160 || err != nil || e.Role == "auditor" {
			return nil, workError(400, "Provide a title (up to 160 characters) and an employee who can do work.")
		}
		if _, err = time.Parse("2006-01-02", due); err != nil {
			return nil, workError(400, "Due date must be a valid YYYY-MM-DD date.")
		}
		priority := str(b["priority"])
		if priority != "normal" && priority != "high" && priority != "urgent" {
			return nil, workError(400, "Choose normal, high or urgent priority.")
		}
		items := []checkItem{}
		for _, line := range strings.Split(str(b["checklist"]), "\n") {
			if line = strings.TrimSpace(line); line != "" {
				items = append(items, checkItem{line, false})
			}
		}
		if len(items) == 0 || len(items) > 50 {
			return nil, workError(400, "Add between 1 and 50 checklist items.")
		}
		t := &workTask{ID: "TASK-" + newID()[:12], Title: title, Description: str(b["description"]), Assignee: assignee, Project: strings.TrimSpace(str(b["project"])), Due: due, Priority: priority, Status: "todo", Checklist: items, Comments: []workComment{}, Decisions: []workDecision{}, Version: 1}
		if t.Project == "" {
			return nil, workError(400, "Project is required.")
		}
		if err = putWorkTask(tx, t); err != nil {
			return nil, err
		}
		if err = auditWork(tx, me.Email, t.ID, "Assigned "+title+" to "+assignee); err != nil {
			return nil, err
		}
		return object{"ok": true, "id": t.ID}, nil
	}
	if len(p) != 4 || p[2] != "tasks" || m != "POST" {
		return nil, workError(404, "Workplace route not found.")
	}
	var raw string
	var t workTask
	if err := tx.QueryRow("SELECT record FROM work_tasks WHERE id=?", p[3]).Scan(&raw); err != nil {
		return nil, workError(404, "Task not found.")
	}
	if err := json.Unmarshal([]byte(raw), &t); err != nil {
		return nil, err
	}
	if number(b["version"]) != t.Version {
		return nil, workError(409, "This task changed in another session. Refresh before trying again.")
	}
	action := str(b["action"])
	canWork := me.Role != "auditor" && (me.Email == t.Assignee || workManager(me.Role))
	switch action {
	case "start", "check", "submit", "reopen":
		if !canWork {
			return nil, workError(403, "Only the assignee or a manager can update this work.")
		}
		if action == "reopen" {
			if t.Status != "rejected" {
				return nil, workError(409, "Only rejected work can be reopened.")
			}
			t.Status, t.Decisions = "in-progress", []workDecision{}
		} else {
			if t.Status != "todo" && t.Status != "in-progress" {
				return nil, workError(409, "Work cannot change during review or after completion.")
			}
			switch action {
			case "start":
				t.Status = "in-progress"
			case "check":
				value, ok := b["index"].(float64)
				i := int(value)
				if !ok || value != float64(i) || i < 0 || i >= len(t.Checklist) {
					return nil, workError(400, "Unknown checklist item.")
				}
				done, ok := b["done"].(bool)
				if !ok {
					return nil, workError(400, "Checklist state must be true or false.")
				}
				t.Checklist[i].Done = done
			case "submit":
				for _, c := range t.Checklist {
					if !c.Done {
						return nil, workError(400, "Complete the checklist before requesting approval.")
					}
				}
				t.Status = "review"
			}
		}
	case "approve", "reject":
		if t.Status != "review" {
			return nil, workError(409, "This task is not awaiting approval.")
		}
		if me.Email == t.Assignee {
			return nil, workError(403, "You cannot approve your own work.")
		}
		needed := "manager"
		if len(t.Decisions) == 1 {
			needed = "admin"
		}
		if me.Role != needed {
			return nil, workError(403, "This step requires the "+needed+" role.")
		}
		comment := strings.TrimSpace(str(b["comment"]))
		if action == "reject" && comment == "" {
			return nil, workError(400, "Give a reason for rejection.")
		}
		for _, d := range t.Decisions {
			if d.Approver == me.Email {
				return nil, workError(403, "Each approval step requires a different person.")
			}
		}
		t.Decisions = append(t.Decisions, workDecision{me.Email, action, comment, now()})
		if action == "reject" {
			t.Status = "rejected"
		} else if len(t.Decisions) == 2 {
			t.Status = "done"
		}
	case "comment":
		if me.Role == "auditor" {
			return nil, workError(403, "Auditors have read-only access.")
		}
		text := strings.TrimSpace(str(b["comment"]))
		if text == "" || len(text) > 4000 {
			return nil, workError(400, "Comment must contain 1 to 4000 characters.")
		}
		t.Comments = append(t.Comments, workComment{me.Email, text, now()})
	case "schedule":
		if !workManager(me.Role) {
			return nil, workError(403, "Only managers can schedule work.")
		}
		if t.EventID != "" {
			return nil, workError(409, "This task already has a calendar event.")
		}
		// Load just the destination calendar for this exceptional cross-domain write.
		var c calendar
		calID := str(b["calendarId"])
		if err := tx.QueryRow("SELECT record FROM calendars WHERE id=?", calID).Scan(&raw); err != nil {
			return nil, workError(404, "Calendar not found.")
		}
		if err := json.Unmarshal([]byte(raw), &c); err != nil {
			return nil, err
		}
		if _, err := requireRole(&c, q.u, "writer"); err != nil {
			return nil, err
		}
		day, err := time.Parse("2006-01-02", t.Due)
		if err != nil {
			return nil, workError(400, "Task has an invalid due date.")
		}
		d := emptyState()
		d.Users = []*user{q.u}
		ev, err := d.shapeEvent(&c, q.u, object{"summary": t.Title, "description": "Work item: " + t.ID + "\n" + t.Description, "start": object{"date": t.Due}, "end": object{"date": day.AddDate(0, 0, 1).Format("2006-01-02")}, "attendees": []object{{"email": t.Assignee}}}, nil)
		if err != nil {
			return nil, err
		}
		rawEvent, err := json.Marshal(ev)
		if err != nil {
			return nil, err
		}
		if _, err = tx.Exec("INSERT INTO events VALUES(?,?,?)", c.ID, str(ev["id"]), string(rawEvent)); err != nil {
			return nil, err
		}
		t.CalendarID, t.EventID = c.ID, str(ev["id"])
	case "reassign":
		if !workManager(me.Role) {
			return nil, workError(403, "Only managers can reassign work.")
		}
		if t.Status == "review" || t.Status == "done" {
			return nil, workError(409, "Reopen work before reassigning it.")
		}
		e, err := getWorkEmployee(tx, str(b["assignee"]))
		if err != nil || e.Role == "auditor" {
			return nil, workError(400, "Choose an employee who can do work.")
		}
		if t.EventID != "" {
			if err = reassignWorkEvent(tx, q.u, &t, e.Email); err != nil {
				return nil, err
			}
		}
		t.Assignee = e.Email
	default:
		return nil, workError(400, "Unknown task action.")
	}
	t.Version++
	if err := putWorkTask(tx, &t); err != nil {
		return nil, err
	}
	if err := auditWork(tx, me.Email, t.ID, action+": "+t.Title); err != nil {
		return nil, err
	}
	return object{"ok": true}, nil
}

func reassignWorkEvent(tx *sql.Tx, u *user, t *workTask, next string) error {
	var raw string
	var c calendar
	var event object
	if err := tx.QueryRow("SELECT record FROM calendars WHERE id=?", t.CalendarID).Scan(&raw); err != nil {
		return workError(409, "The linked calendar was removed.")
	}
	if err := json.Unmarshal([]byte(raw), &c); err != nil {
		return err
	}
	if _, err := requireRole(&c, u, "writer"); err != nil {
		return err
	}
	if err := tx.QueryRow("SELECT record FROM events WHERE calendar_id=? AND id=?", t.CalendarID, t.EventID).Scan(&raw); err != nil {
		return workError(409, "The linked event was removed.")
	}
	if err := json.Unmarshal([]byte(raw), &event); err != nil {
		return err
	}
	people := []object{}
	found := false
	for _, p := range objects(event["attendees"]) {
		if str(p["email"]) == t.Assignee && p["organizer"] != true {
			continue
		}
		if str(p["email"]) == next {
			found = true
		}
		people = append(people, p)
	}
	if !found {
		people = append(people, object{"email": next, "responseStatus": "needsAction"})
	}
	d := emptyState()
	d.Users = []*user{u}
	updated, err := d.shapeEvent(&c, u, object{"attendees": people}, event)
	if err != nil {
		return err
	}
	encoded, err := json.Marshal(updated)
	if err != nil {
		return err
	}
	_, err = tx.Exec("UPDATE events SET record=? WHERE calendar_id=? AND id=?", string(encoded), c.ID, t.EventID)
	return err
}
