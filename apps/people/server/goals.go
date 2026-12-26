package main

import (
	"fmt"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Goals (plan screen 18, S19b). A person's goals are for the person, the managers above them
// and `reviews.manage`: they read, add, edit and update. For anyone else a goal does not
// exist (404), also when they work with reviews themselves.

var goalStatuses = []string{"open", "achieved", "missed", "dropped"}

type goalUpdate struct {
	ID       int64  `json:"id"`
	Progress int    `json:"progress"`
	Status   string `json:"status"`
	Note     string `json:"note"`
	By       string `json:"by"`
	At       Moment `json:"at"`
}

type goal struct {
	ID          int64        `json:"id"`
	EmployeeID  int64        `json:"employeeId"`
	Employee    string       `json:"employeeName"`
	Title       string       `json:"title"`
	Description string       `json:"description"`
	Status      string       `json:"status"`
	Progress    int          `json:"progress"`
	DueDate     string       `json:"dueDate"`
	Version     int          `json:"version"`
	Updates     []goalUpdate `json:"updates"`
}

type goalInput struct {
	EmployeeID  int64  `json:"employeeId"` // 0: the writer's own
	Title       string `json:"title"`
	Description string `json:"description"`
	DueDate     string `json:"dueDate"`
	Version     int    `json:"version"`
}

type goalUpdateInput struct {
	Progress int    `json:"progress"`
	Status   string `json:"status"`
	Note     string `json:"note"`
	Version  int    `json:"version"`
}

// seesGoals: the person, a manager above them, and reviews.manage.
func seesGoals(db DB, u *User, employee int64) (bool, error) {
	if employee == 0 {
		return false, nil
	}
	if employee == u.EmployeeID || u.can("reviews.manage") {
		return true, nil
	}
	chain, err := managerChain(db, employee)
	if err != nil {
		return false, err
	}
	for _, m := range chain {
		if m.ID == u.EmployeeID {
			return true, nil
		}
	}
	return false, nil
}

const goalSelect = `SELECT g.id,g.employee_id,e.first_name||' '||e.last_name,g.title,g.description,g.status,g.progress,g.due_date,g.version
	FROM goals g JOIN employees e ON e.id=g.employee_id `

func loadGoals(db DB, where string, args ...any) ([]goal, error) {
	rows, err := db.Query(goalSelect+where, args...)
	if err != nil {
		return nil, err
	}
	out := []goal{}
	for rows.Next() {
		g := goal{Updates: []goalUpdate{}}
		if err := rows.Scan(&g.ID, &g.EmployeeID, &g.Employee, &g.Title, &g.Description, &g.Status, &g.Progress, &g.DueDate, &g.Version); err != nil {
			rows.Close()
			return nil, err
		}
		out = append(out, g)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}
	for i := range out {
		updates, err := db.Query(`SELECT u.id,u.progress,u.status,u.note,COALESCE(e.first_name||' '||e.last_name,''),u.at
			FROM goal_updates u LEFT JOIN employees e ON e.id=u.by_id WHERE u.goal_id=? ORDER BY u.id DESC LIMIT 100`, out[i].ID)
		if err != nil {
			return nil, err
		}
		for updates.Next() {
			var u goalUpdate
			if err := updates.Scan(&u.ID, &u.Progress, &u.Status, &u.Note, &u.By, &u.At); err != nil {
				updates.Close()
				return nil, err
			}
			out[i].Updates = append(out[i].Updates, u)
		}
		updates.Close()
		if err := updates.Err(); err != nil {
			return nil, err
		}
	}
	return out, nil
}

// goalByID is the goal in the path, 404 for someone who may not see it.
func (q *req) goalByID(db DB) (*goal, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	list, err := loadGoals(db, `WHERE g.id=?`, id)
	if err != nil {
		return nil, err
	}
	if len(list) == 0 {
		return nil, notFound("The goal")
	}
	if ok, err := seesGoals(db, q.user, list[0].EmployeeID); err != nil || !ok {
		if err != nil {
			return nil, err
		}
		return nil, notFound("The goal")
	}
	return &list[0], nil
}

func (s *Server) listGoals(q *req, db DB) (any, error) {
	employee := q.user.EmployeeID
	if q.param("employee") != "" {
		employee = int64(q.intParam("employee", 0))
	}
	if ok, err := seesGoals(db, q.user, employee); err != nil || !ok {
		if err != nil {
			return nil, err
		}
		return nil, notFound("The employee")
	}
	list, err := loadGoals(db, `WHERE g.employee_id=? ORDER BY g.status<>'open',g.due_date,g.id`, employee)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": list}, nil
}

func (q *req) checkGoal(in *goalInput) error {
	in.Title, in.Description = strings.TrimSpace(in.Title), strings.TrimSpace(in.Description)
	fe := map[string]string{}
	if n := len([]rune(in.Title)); n == 0 || n > 120 {
		fe["title"] = q.say("The title is 1 to 120 characters.", "Tittelen er 1 til 120 tegn.")
	}
	if len([]rune(in.Description)) > 1000 {
		fe["description"] = q.say("At most 1000 characters.", "Høyst 1000 tegn.")
	}
	if _, err := time.Parse("2006-01-02", in.DueDate); err != nil {
		fe["dueDate"] = q.say("Choose a due date.", "Velg en frist.")
	}
	if len(fe) > 0 {
		return fieldErrors(fe)
	}
	return nil
}

// goalConflict refuses a write made from an older version, and answers with the goal as it is now.
func (q *req) goalConflict(version int, g *goal) error {
	if version == g.Version {
		return nil
	}
	e := httpErr(409, "conflict", q.say("The goal was changed elsewhere.", "Målet er endret et annet sted."))
	e.Current = g
	return e
}

func (s *Server) createGoal(q *req, db DB) (any, error) {
	var in goalInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if in.EmployeeID == 0 {
		in.EmployeeID = q.user.EmployeeID
	}
	if ok, err := seesGoals(db, q.user, in.EmployeeID); err != nil || !ok {
		if err != nil {
			return nil, err
		}
		return nil, notFound("The employee")
	}
	if err := q.checkGoal(&in); err != nil {
		return nil, err
	}
	if in.DueDate < q.today() {
		return nil, fieldErrors(map[string]string{"dueDate": q.say("The due date of a new goal is today or later.", "Fristen for et nytt mål er i dag eller senere.")})
	}
	res, err := db.Exec(`INSERT INTO goals(employee_id,title,description,due_date) VALUES(?,?,?,?)`, in.EmployeeID, in.Title, in.Description, in.DueDate)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	list, err := loadGoals(db, `WHERE g.id=?`, id)
	if err != nil {
		return nil, err
	}
	if err := q.audit(db, "create", "goal", id, "Added a goal for "+list[0].Employee); err != nil {
		return nil, err
	}
	return created{list[0]}, nil
}

func (s *Server) updateGoal(q *req, db DB) (any, error) {
	g, err := q.goalByID(db)
	if err != nil {
		return nil, err
	}
	var in goalInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	if err := q.checkGoal(&in); err != nil {
		return nil, err
	}
	if err := q.goalConflict(in.Version, g); err != nil {
		return nil, err
	}
	if _, err := db.Exec(`UPDATE goals SET title=?,description=?,due_date=?,version=version+1 WHERE id=?`, in.Title, in.Description, in.DueDate, g.ID); err != nil {
		return nil, err
	}
	if err := q.auditChanges(db, "update", "goal", g.ID, "Edited a goal of "+g.Employee, klar.Change{Field: "title", From: g.Title, To: in.Title},
		klar.Change{Field: "description", From: g.Description, To: in.Description}, klar.Change{Field: "dueDate", From: g.DueDate, To: in.DueDate}); err != nil {
		return nil, err
	}
	return oneGoal(db, g.ID)
}

func (s *Server) addGoalUpdate(q *req, db DB) (any, error) {
	g, err := q.goalByID(db)
	if err != nil {
		return nil, err
	}
	var in goalUpdateInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	in.Note = strings.TrimSpace(in.Note)
	fe := map[string]string{}
	if in.Progress < 0 || in.Progress > 100 {
		fe["progress"] = q.say("The progress is 0 to 100.", "Fremdriften er 0 til 100.")
	}
	if !oneOf(in.Status, goalStatuses) {
		fe["status"] = q.say("Choose a status.", "Velg en status.")
	}
	if len([]rune(in.Note)) > 500 {
		fe["note"] = q.say("At most 500 characters.", "Høyst 500 tegn.")
	}
	if len(fe) > 0 {
		return nil, fieldErrors(fe)
	}
	if err := q.goalConflict(in.Version, g); err != nil {
		return nil, err
	}
	if in.Status == "achieved" {
		in.Progress = 100
	}
	if _, err := db.Exec(`UPDATE goals SET progress=?,status=?,version=version+1 WHERE id=?`, in.Progress, in.Status, g.ID); err != nil {
		return nil, err
	}
	if _, err := db.Exec(`INSERT INTO goal_updates(goal_id,progress,status,note,by_id,at) VALUES(?,?,?,?,?,?)`, g.ID, in.Progress, in.Status, in.Note, q.user.EmployeeID, q.now().UTC().Format(time.RFC3339)); err != nil {
		return nil, err
	}
	if err := q.auditChanges(db, "update", "goal", g.ID, fmt.Sprintf("Updated a goal of %s to %d %%", g.Employee, in.Progress),
		klar.Change{Field: "progress", From: g.Progress, To: in.Progress}, klar.Change{Field: "status", From: g.Status, To: in.Status}, klar.Change{Field: "note", From: "", To: in.Note}); err != nil {
		return nil, err
	}
	return oneGoal(db, g.ID)
}

func oneGoal(db DB, id int64) (any, error) {
	list, err := loadGoals(db, `WHERE g.id=?`, id)
	if err != nil || len(list) == 0 {
		return nil, err
	}
	return list[0], nil
}
