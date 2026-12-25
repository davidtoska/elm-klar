package main

import (
	"database/sql"
	"encoding/json"
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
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
	// The rejection that reopened the task: what is to be corrected, until both have approved.
	Rejection *workDecision `json:"rejection,omitempty"`
	Version   int           `json:"version"`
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

func workError(code int, message string) error { return apiError(code, "workplace", message) }
func workManager(role string) bool             { return role == "admin" || role == "manager" }
func getWorkEmployee(tx *sql.Tx, email string) (workEmployee, error) {
	e := workEmployee{}
	err := tx.QueryRow("SELECT email,name,role,department FROM work_employees WHERE email=?", email).Scan(&e.Email, &e.Name, &e.Role, &e.Department)
	return e, err
}
func auditWork(tx *sql.Tx, email, id, action string) error {
	_, err := tx.Exec("INSERT INTO work_audit(actor,action,task_id,at) VALUES(?,?,?,?)", email, action, id, now())
	if err != nil {
		return err
	}
	// The workplace keeps work_audit and also writes the shared audit_log (plan 7).
	_, err = tx.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,detail) VALUES(?,?,(SELECT COALESCE((SELECT name FROM work_employees WHERE email=?),'')),?,?,?,?,'{}')`,
		time.Now().UnixMilli(), email, email, "work."+action, "task", id, action)
	return err
}

// This HTTP boundary reads one session and a bounded SQL page. It deliberately
// bypasses the legacy calendar aggregate loader for directory/task requests.
func (a *application) serveWorkplace(w http.ResponseWriter, q *request) {
	tx, err := a.store.db.Begin()
	if err != nil {
		sendError(w, q.r, err)
		return
	}
	defer tx.Rollback()
	cookie, e := q.r.Cookie(sessionCookie)
	if e != nil {
		sendError(w, q.r, workError(401, "Sign in first."))
		return
	}
	var raw string
	if err = tx.QueryRow("SELECT users.record FROM sessions JOIN users ON users.email=sessions.email WHERE sessions.token=? AND sessions.created_utc>?", sessionKey(cookie.Value), a.sessionSince()).Scan(&raw); err != nil {
		sendError(w, q.r, workError(401, "Sign in first."))
		return
	}
	var u user
	if err = json.Unmarshal([]byte(raw), &u); err != nil {
		sendError(w, q.r, err)
		return
	}
	q.u = &u
	// Newly registered accounts get the lowest role; the first account bootstraps
	// an empty non-demo organization, within the same write transaction.
	var n int
	if err = tx.QueryRow("SELECT COUNT(*) FROM work_employees").Scan(&n); err != nil {
		sendError(w, q.r, err)
		return
	}
	role := "employee"
	if n == 0 {
		if _, err = tx.Exec(`INSERT INTO work_employees(email,name,role,department)
SELECT email,json_extract(record,'$.name'),'admin','Operations' FROM users ORDER BY rowid LIMIT 1`); err != nil {
			sendError(w, q.r, err)
			return
		}
	}
	if _, err = tx.Exec("INSERT OR IGNORE INTO work_employees(email,name,role,department) VALUES(?,?,?,?)", u.Email, u.Name, role, "Operations"); err != nil {
		sendError(w, q.r, err)
		return
	}
	me, err := getWorkEmployee(tx, u.Email)
	if err != nil {
		sendError(w, q.r, err)
		return
	}
	// A create (POST) sent again with its Idempotency-Key gets the first answer.
	scope := idempotencyScope(q)
	key := q.r.Header.Get(idempotencyHeader)
	if scope != "" {
		rp, e := findReplay(tx, key, scope)
		if e != nil {
			sendError(w, q.r, e)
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
		sendError(w, q.r, err)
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
		if _, err = tx.Exec("UPDATE work_employees SET role=?,department=?,version=version+1 WHERE email=?", next, dept, email); err != nil {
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
		if title == "" || utf8.RuneCountInString(title) > 160 || err != nil || e.Role == "auditor" {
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
			if n := len(t.Decisions); n > 0 && t.Decisions[n-1].Decision == "reject" {
				last := t.Decisions[n-1]
				t.Rejection = &last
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
			t.Status, t.Rejection = "done", nil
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
		if err = putEvent(tx, &c, ev); err != nil {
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
	event, err := eventByID(tx, t.CalendarID, t.EventID)
	if err != nil {
		return err
	}
	if event == nil {
		return workError(409, "The linked event was removed.")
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
	return putEvent(tx, &c, updated)
}
