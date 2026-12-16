package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"time"
)

// Moved out of workplace.go without change: departments, projects, the demo roles and the
// seed of the workplace tables.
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
func (s *store) createWorkplaceTables() error {
	_, err := s.db.Exec(`CREATE TABLE IF NOT EXISTS work_employees(email TEXT PRIMARY KEY,name TEXT NOT NULL,role TEXT NOT NULL,department TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS work_employee_department ON work_employees(department,name);
CREATE TABLE IF NOT EXISTS work_tasks(id TEXT PRIMARY KEY,title TEXT NOT NULL,assignee TEXT NOT NULL,project TEXT NOT NULL,due TEXT NOT NULL,priority TEXT NOT NULL,status TEXT NOT NULL,version INTEGER NOT NULL,record TEXT NOT NULL CHECK(json_valid(record)));
CREATE INDEX IF NOT EXISTS work_task_due ON work_tasks(due,id);
CREATE INDEX IF NOT EXISTS work_task_status ON work_tasks(status,due,id);
CREATE INDEX IF NOT EXISTS work_task_assignee ON work_tasks(assignee,due,id);
CREATE INDEX IF NOT EXISTS work_task_project ON work_tasks(project,due,id);
CREATE TABLE IF NOT EXISTS work_audit(id INTEGER PRIMARY KEY,actor TEXT NOT NULL,action TEXT NOT NULL,task_id TEXT NOT NULL,at TEXT NOT NULL);`)
	return err
}

func (s *store) initializeWorkplace(demo bool) error {
	spec := seedSpecOf(s.seedSize)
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
		if _, err = tx.Exec("INSERT INTO work_employees(email,name,role,department) VALUES(?,?,?,?)", u.Email, u.Name, role, workDepartments[i%len(workDepartments)]); err != nil {
			return err
		}
	}
	if demo {
		firstNames := []string{"Alex", "Morgan", "Sam", "Robin", "Jamie", "Taylor", "Charlie", "Jordan", "Avery", "Riley"}
		lastNames := []string{"Berg", "Hansen", "Olsen", "Lund", "Dahl", "Nilsen", "Solberg", "Strand", "Moen", "Vik"}
		for n := 0; n < spec.synthetic; n++ {
			i := spec.syntheticIndex(n)
			email := fmt.Sprintf("employee%04d@example.test", i+1)
			role := "employee"
			if i%25 == 0 {
				role = "manager"
			}
			name := fmt.Sprintf("%s %s %04d", firstNames[i%10], lastNames[(i/10)%10], i+1)
			if _, err = tx.Exec("INSERT INTO work_employees(email,name,role,department) VALUES(?,?,?,?)", email, name, role, workDepartments[i%8]); err != nil {
				return err
			}
		}
		today := s.now().In(location("Europe/Oslo"))
		for i := 0; i < spec.tasks; i++ {
			assignee := fmt.Sprintf("employee%04d@example.test", spec.syntheticIndex(i%spec.synthetic)+1)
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
		if _, err = tx.Exec("INSERT INTO work_audit(actor,action,task_id,at) VALUES(?,?,?,?)", "system", fmt.Sprintf("Initialized %d employees and %d work items", spec.synthetic+6, spec.tasks), "", now()); err != nil {
			return err
		}
		if spec.departmentMeetings {
			if err = seedWorkCalendars(d, s.now(), s.rng()); err != nil {
				return err
			}
		}
		if err = saveState(tx, d); err != nil {
			return err
		}
		if err = putStagedEvents(tx, d); err != nil {
			return err
		}
	}
	if _, err = tx.Exec("INSERT INTO metadata(key,value) VALUES('workplace-v1','1')"); err != nil {
		return err
	}
	return tx.Commit()
}

func seedWorkCalendars(d *state, now time.Time, rng *pcg) error {
	owner := d.findUser("ada@example.com")
	if owner == nil {
		return nil
	}
	today := now.In(location("Europe/Oslo"))
	for index, department := range workDepartments {
		c := d.createCalendar(owner, object{"id": rng.id() + "@group.calendar.local", "summary": department + " planning", "timeZone": "Europe/Oslo"})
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
			stampSeedEvent(ev, rng)
			c.Events[str(ev["id"])] = ev
		}
	}
	return nil
}
