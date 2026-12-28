package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Checklists (S17): templates are seeded and read only; runs start from a hire or a
// termination; tasks are worked by their assignee or by a holder of checklists.manage.

// ---- templates ----

func (s *Server) checklistTemplates(q *req, db DB) (any, error) {
	if !q.user.can("checklists.manage") && !q.user.can("employee.create") {
		return nil, forbidden()
	}
	rows, err := db.Query(`SELECT id,kind,name,country,active,version,definition,items FROM checklist_templates ORDER BY kind,country,id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]any{}
	for rows.Next() {
		t, err := scanTemplate(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return map[string]any{"items": out, "total": len(out)}, rows.Err()
}

func scanTemplate(rows *sql.Rows) (map[string]any, error) {
	var id int64
	var kind, name, country, def, its string
	var active, version int
	if err := rows.Scan(&id, &kind, &name, &country, &active, &version, &def, &its); err != nil {
		return nil, err
	}
	return map[string]any{"id": id, "kind": kind, "name": name, "country": country, "active": active == 1, "version": version,
		"definition": json.RawMessage(def), "items": json.RawMessage(its)}, nil
}

func (s *Server) checklistTemplate(q *req, db DB) (any, error) {
	if !q.user.can("checklists.manage") && !q.user.can("employee.create") {
		return nil, forbidden()
	}
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT id,kind,name,country,active,version,definition,items FROM checklist_templates WHERE id=?`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	if !rows.Next() {
		return nil, notFound("The template")
	}
	return scanTemplate(rows)
}

// ---- lists ----

type runListRow struct {
	ID           int64  `json:"id"`
	EmployeeID   int64  `json:"employeeId"`
	EmployeeName string `json:"employeeName"`
	Kind         string `json:"kind"`
	AnchorDate   string `json:"anchorDate"`
	Status       string `json:"status"`
	ActiveNode   string `json:"activeNode"`
	StageEN      string `json:"stageEn"`
	StageNB      string `json:"stageNb"`
	Total        int    `json:"total"`
	Done         int    `json:"done"`
	Overdue      int    `json:"overdue"`
	NextOwner    string `json:"nextOwner"`
	NextDue      string `json:"nextDue"`
}

func runListSource(today string) string {
	return `(SELECT r.id AS id, r.employee_id AS emp, e.first_name AS first_name, e.last_name AS last_name, e.manager_id AS mgr, r.kind AS kind,
		r.anchor_date AS anchor, r.status AS status, r.active_node AS active, r.definition AS def,
		(SELECT COUNT(*) FROM checklist_tasks t WHERE t.run_id=r.id) AS total,
		(SELECT COUNT(*) FROM checklist_tasks t WHERE t.run_id=r.id AND t.status<>'open') AS done,
		(SELECT COUNT(*) FROM checklist_tasks t WHERE t.run_id=r.id AND t.status='open' AND t.due_date<'` + today + `') AS overdue,
		COALESCE((SELECT t.owner FROM checklist_tasks t WHERE t.run_id=r.id AND t.status='open' ORDER BY t.due_date,t.id LIMIT 1),'') AS next_owner,
		COALESCE((SELECT t.due_date FROM checklist_tasks t WHERE t.run_id=r.id AND t.status='open' ORDER BY t.due_date,t.id LIMIT 1),'') AS next_due
		FROM checklist_runs r JOIN employees e ON e.id=r.employee_id) c`
}

const runListColumns = `c.id,c.emp,c.first_name||' '||c.last_name,c.kind,c.anchor,c.status,c.active,c.def,c.total,c.done,c.overdue,c.next_owner,c.next_due`

func scanRunRow(rows *sql.Rows) (runListRow, error) {
	var r runListRow
	var def string
	if err := rows.Scan(&r.ID, &r.EmployeeID, &r.EmployeeName, &r.Kind, &r.AnchorDate, &r.Status, &r.ActiveNode, &def, &r.Total, &r.Done, &r.Overdue, &r.NextOwner, &r.NextDue); err != nil {
		return r, err
	}
	var d definition
	if json.Unmarshal([]byte(def), &d) == nil {
		if n := d.node(r.ActiveNode); n != nil {
			r.StageEN, r.StageNB = n.TitEN, n.TitNB
		}
	}
	return r, nil
}

// listChecklists is GET /checklists: kind, status (running by default), q, open, mine.
func (s *Server) listChecklists(q *req, db DB) (any, error) {
	l := klar.List{
		Columns: runListColumns,
		From:    runListSource(q.today()),
		Sorts: map[string]string{
			"anchorDate": "c.anchor", "employee": `c.last_name COLLATE NOCASE,c.first_name COLLATE NOCASE`,
			"progress": "CAST(c.done AS REAL)/MAX(c.total,1)", "overdue": "c.overdue", "nextDue": "c.next_due",
		},
		Sort: "anchorDate", Desc: true, Key: "c.id",
	}
	me := q.user.EmployeeID
	if !q.user.can("checklists.manage") {
		l.Where(`(c.emp=? OR c.mgr=? OR EXISTS (SELECT 1 FROM checklist_tasks k WHERE k.run_id=c.id AND k.assignee_id=?))`, me, me, me)
	}
	if k := q.param("kind"); k == "onboarding" || k == "offboarding" {
		l.Where(`c.kind=?`, k)
	}
	switch st := q.param("status"); st {
	case "", "running":
		l.Where(`c.status='running'`)
	case "done", "cancelled":
		l.Where(`c.status=?`, st)
	}
	if q.param("overdue") == "true" {
		l.Where(`c.overdue>0`)
	}
	if q.param("mine") == "true" {
		l.Where(`EXISTS (SELECT 1 FROM checklist_tasks k WHERE k.run_id=c.id AND k.status='open' AND k.assignee_id=?)`, me)
	}
	l.Search(q.param("q"), `c.first_name||' '||c.last_name`)
	return q.Page(&l, func(rows *sql.Rows) (any, error) { return scanRunRow(rows) })
}

// employeeChecklists is GET /employees/{id}/checklists: the runs of one person.
func (s *Server) employeeChecklists(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	e, err := loadEmployee(db, id)
	if err != nil {
		return nil, err
	}
	if s.groupsFor(db, q.user, e).Personal == accNone && !q.user.can("checklists.manage") {
		return nil, forbidden()
	}
	rows, err := db.Query(`SELECT `+runListColumns+` FROM `+runListSource(q.today())+` WHERE c.emp=? ORDER BY c.id DESC`, id)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []runListRow{}
	for rows.Next() {
		r, err := scanRunRow(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return map[string]any{"items": out, "total": len(out)}, rows.Err()
}

// ---- one run ----

type taskView struct {
	ID           int64  `json:"id"`
	NodeID       string `json:"nodeId"`
	ItemID       string `json:"itemId"`
	TitleEN      string `json:"titleEn"`
	TitleNB      string `json:"titleNb"`
	Owner        string `json:"owner"`
	AssigneeID   int64  `json:"assigneeId"`
	AssigneeName string `json:"assigneeName"`
	DueDate      string `json:"dueDate"`
	Kind         string `json:"kind"`
	Param        string `json:"param"`
	ParamNB      string `json:"paramNb"`
	Status       string `json:"status"`
	DoneByName   string `json:"doneByName"`
	DoneAt       Moment `json:"doneAt"`
	Note         string `json:"note"`
	Overdue      bool   `json:"overdue"`
	CanAct       bool   `json:"canAct"`
}

type nodeView struct {
	ID        string `json:"id"`
	Status    string `json:"status"` // waiting, active, done
	Visits    int    `json:"visits"`
	OpenTasks int    `json:"openTasks"`
	// Owners have the tasks of the stage, also of one that is ahead and has no task yet.
	Owners []string `json:"owners"`
}

type stepView struct {
	Seq     int    `json:"seq"`
	NodeID  string `json:"nodeId"`
	Outcome string `json:"outcome"`
	Label   string `json:"label"`
	ByName  string `json:"byName"`
	At      Moment `json:"at"`
}

func (s *Server) canSeeRun(q *req, db DB, r *runRow) bool {
	me := q.user.EmployeeID
	if q.user.can("checklists.manage") || r.employee == me {
		return true
	}
	var mgr sql.NullInt64
	_ = db.QueryRow(`SELECT manager_id FROM employees WHERE id=?`, r.employee).Scan(&mgr)
	if mgr.Valid && mgr.Int64 == me {
		return true
	}
	return count(db, `SELECT COUNT(*) FROM checklist_tasks WHERE run_id=? AND assignee_id=?`, r.id, me) > 0
}

func (s *Server) canDecide(q *req, db DB, r *runRow) bool {
	if q.user.can("checklists.manage") {
		return true
	}
	return count(db, `SELECT COUNT(*) FROM employees WHERE id=? AND manager_id=?`, r.employee, q.user.EmployeeID) > 0
}

// ownersOf names who works on a stage. A decision is made by the manager or HR (canDecide),
// and HR starts and ends a run.
func ownersOf(n defNode, items []item) []string {
	if n.Kind == "decision" {
		return []string{"manager", "hr"}
	}
	owners := []string{}
	for _, i := range items {
		if !slices.Contains(owners, i.Owner) {
			owners = append(owners, i.Owner)
		}
	}
	if len(owners) == 0 {
		return []string{"hr"}
	}
	return owners
}

// runDetail is the run as the client draws it: the definition, the status of every node,
// the log of moves and the tasks, so the client needs no engine.
func (s *Server) runDetail(q *req, db DB, id int64) (any, error) {
	r, err := loadRun(db, id)
	if err != nil {
		return nil, err
	}
	if !s.canSeeRun(q, db, r) {
		return nil, forbidden()
	}
	today, me := q.today(), q.user.EmployeeID
	manage := q.user.can("checklists.manage")
	out := map[string]any{"id": r.id, "employeeId": r.employee, "kind": r.kind, "anchorDate": r.anchor, "status": r.status,
		"activeNode": r.active, "version": r.version, "canManage": manage, "canDecide": s.canDecide(q, db, r)}
	out["employeeName"] = lookupName(db, `SELECT first_name||' '||last_name FROM employees WHERE id=?`, r.employee)
	var def string
	_ = db.QueryRow(`SELECT definition FROM checklist_runs WHERE id=?`, id).Scan(&def)
	out["definition"] = json.RawMessage(def)

	steps := []stepView{}
	rows, err := db.Query(`SELECT s.seq,s.node_id,s.outcome,s.label,COALESCE(e.first_name||' '||e.last_name,''),s.at FROM checklist_steps s LEFT JOIN employees e ON e.id=s.by_id WHERE s.run_id=? ORDER BY s.seq`, id)
	if err != nil {
		return nil, err
	}
	visited := map[string]int{}
	for rows.Next() {
		var v stepView
		var at string
		if err := rows.Scan(&v.Seq, &v.NodeID, &v.Outcome, &v.Label, &v.ByName, &at); err != nil {
			rows.Close()
			return nil, err
		}
		v.At = Moment(at)
		visited[v.NodeID]++
		steps = append(steps, v)
	}
	rows.Close()
	out["steps"] = steps

	tasks := []taskView{}
	open := map[string]int{}
	trows, err := db.Query(`SELECT t.id,t.node_id,t.item_id,t.title_en,t.title_nb,t.owner,COALESCE(t.assignee_id,0),COALESCE(a.first_name||' '||a.last_name,''),t.due_date,t.kind,t.param,t.status,
		COALESCE(d.first_name||' '||d.last_name,''),t.done_at,t.note FROM checklist_tasks t LEFT JOIN employees a ON a.id=t.assignee_id LEFT JOIN employees d ON d.id=t.done_by
		WHERE t.run_id=? ORDER BY t.id`, id)
	if err != nil {
		return nil, err
	}
	for trows.Next() {
		var t taskView
		var at string
		if err := trows.Scan(&t.ID, &t.NodeID, &t.ItemID, &t.TitleEN, &t.TitleNB, &t.Owner, &t.AssigneeID, &t.AssigneeName, &t.DueDate, &t.Kind, &t.Param, &t.Status, &t.DoneByName, &at, &t.Note); err != nil {
			trows.Close()
			return nil, err
		}
		t.DoneAt, t.ParamNB = Moment(at), paramNB(t.Param)
		t.Overdue = t.Status == "open" && t.DueDate < today
		t.CanAct = r.status == "running" && t.Status == "open" && (manage || (t.AssigneeID != 0 && t.AssigneeID == me))
		if t.Status == "open" {
			open[t.NodeID]++
		}
		tasks = append(tasks, t)
	}
	trows.Close()
	out["tasks"] = tasks

	nodes := []nodeView{}
	exits := []string{}
	for _, n := range r.def.Nodes {
		v := nodeView{ID: n.ID, Visits: visited[n.ID], OpenTasks: open[n.ID], Status: "waiting", Owners: ownersOf(n, r.items[n.ID])}
		if n.ID == r.active {
			v.Visits++
			v.Status = "active"
			if r.status == "done" && n.Kind == "output" {
				v.Status = "done"
			}
		} else if visited[n.ID] > 0 {
			v.Status = "done"
		}
		nodes = append(nodes, v)
	}
	if n := r.def.node(r.active); n != nil && n.Kind == "decision" && r.status == "running" {
		for _, e := range r.def.exits(n.ID) {
			if e.MaxVisits == nil || count(db, `SELECT COUNT(*) FROM checklist_steps WHERE run_id=? AND node_id=? AND label=?`, r.id, n.ID, e.Label) < *e.MaxVisits {
				exits = append(exits, e.Label)
			}
		}
	}
	out["nodes"] = nodes
	out["exits"] = exits
	return out, nil
}

func (s *Server) getChecklist(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	return s.runDetail(q, db, id)
}

// ---- task actions ----

type taskRow struct {
	id, run, assignee int64
	node, kind, owner string
	status, title     string
}

func loadTask(db DB, id int64) (*taskRow, error) {
	t := &taskRow{id: id}
	var a sql.NullInt64
	err := db.QueryRow(`SELECT run_id,node_id,kind,owner,status,title_en,assignee_id FROM checklist_tasks WHERE id=?`, id).Scan(&t.run, &t.node, &t.kind, &t.owner, &t.status, &t.title, &a)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, notFound("The task")
	}
	t.assignee = a.Int64
	return t, err
}

// taskFor loads a task and checks that the signed-in person may act on it: its assignee
// or a holder of checklists.manage. The run must be running and the task open.
func (s *Server) taskFor(q *req, db DB, strictAssignee bool) (*taskRow, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	t, err := loadTask(db, id)
	if err != nil {
		return nil, err
	}
	mine := t.assignee != 0 && t.assignee == q.user.EmployeeID
	if strictAssignee && !mine || !strictAssignee && !mine && !q.user.can("checklists.manage") {
		return nil, forbidden()
	}
	if t.status != "open" || count(db, `SELECT COUNT(*) FROM checklist_runs WHERE id=? AND status='running'`, t.run) == 0 {
		return nil, httpErr(409, "notOpen", q.say("The task is no longer open.", "Oppgaven er ikke lenger åpen."))
	}
	return t, nil
}

func (s *Server) finishTask(q *req, db DB, t *taskRow, status, note, verb string) (any, error) {
	now := s.stamp()
	if _, err := db.Exec(`UPDATE checklist_tasks SET status=?,done_by=?,done_at=?,note=?,version=version+1 WHERE id=?`, status, q.user.EmployeeID, now, note, t.id); err != nil {
		return nil, err
	}
	if err := advance(db, t.run, q.today(), now, q.user.EmployeeID); err != nil {
		return nil, err
	}
	if err := q.audit(db, "update", "checklist", t.run, fmt.Sprintf("%s the task \"%s\"", verb, t.title)); err != nil {
		return nil, err
	}
	return s.runDetail(q, db, t.run)
}

func (s *Server) taskDone(q *req, db DB) (any, error) {
	t, err := s.taskFor(q, db, false)
	if err != nil {
		return nil, err
	}
	switch t.kind {
	case "details":
		return nil, httpErr(409, "completesItself", q.say("This task completes itself when the details are saved on the record.", "Oppgaven fullføres av seg selv når opplysningene er lagret på personen."))
	case "document":
		return nil, httpErr(409, "completesItself", q.say("This task completes itself when the document is uploaded.", "Oppgaven fullføres av seg selv når dokumentet er lastet opp."))
	case "acknowledge":
		return nil, httpErr(409, "completesItself", q.say("This task completes itself when the person accepts the text.", "Oppgaven fullføres av seg selv når personen godtar teksten."))
	}
	return s.finishTask(q, db, t, "done", "", "Completed")
}

type skipInput struct {
	Note string `json:"note"`
}

func (s *Server) taskSkip(q *req, db DB) (any, error) {
	var in skipInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	t, err := s.taskFor(q, db, false)
	if err != nil {
		return nil, err
	}
	if (t.kind == "details" || t.kind == "document" || t.kind == "acknowledge") && !q.user.can("checklists.manage") {
		return nil, forbidden()
	}
	in.Note = strings.TrimSpace(in.Note)
	if in.Note == "" {
		return nil, fieldErrors(map[string]string{"note": q.say("Give a reason for skipping the task.", "Oppgi en grunn for å hoppe over oppgaven.")})
	}
	return s.finishTask(q, db, t, "skipped", in.Note, "Skipped")
}

func (s *Server) taskAcknowledge(q *req, db DB) (any, error) {
	t, err := s.taskFor(q, db, true)
	if err != nil {
		return nil, err
	}
	if t.kind != "acknowledge" {
		return nil, httpErr(409, "notAcknowledge", q.say("This task has no text to accept.", "Oppgaven har ingen tekst å godta."))
	}
	return s.finishTask(q, db, t, "done", "", "Accepted")
}

// Steps is how many steps the run had when the person was asked: a flow that loops can come to the same
// question again, and an answer to the one before is not an answer to it. Without it any answer counts.
type checklistDecisionInput struct {
	Label string `json:"label"`
	Note  string `json:"note"`
	Steps *int   `json:"steps"`
}

func (s *Server) checklistDecision(q *req, db DB) (any, error) {
	id, err := q.pathID("id")
	if err != nil {
		return nil, err
	}
	var in checklistDecisionInput
	if err := q.decode(&in); err != nil {
		return nil, err
	}
	r, err := loadRun(db, id)
	if err != nil {
		return nil, err
	}
	if !s.canDecide(q, db, r) {
		return nil, forbidden()
	}
	n := r.def.node(r.active)
	if r.status != "running" || n == nil || n.Kind != "decision" {
		return nil, httpErr(409, "notDecision", q.say("The checklist is not waiting for a decision.", "Sjekklisten venter ikke på en avgjørelse."))
	}
	if in.Steps != nil && *in.Steps != count(db, `SELECT COUNT(*) FROM checklist_steps WHERE run_id=?`, id) {
		return nil, httpErr(409, "movedOn", q.say("The checklist has moved on. Look at it again first.", "Sjekklisten har gått videre. Se på den på nytt først."))
	}
	var edge *defEdge
	for _, e := range r.def.exits(n.ID) {
		if e.Label == in.Label {
			e := e
			edge = &e
		}
	}
	if edge == nil {
		return nil, fieldErrors(map[string]string{"label": q.say("Choose one of the exits of the decision.", "Velg en av utgangene.")})
	}
	if edge.MaxVisits != nil && count(db, `SELECT COUNT(*) FROM checklist_steps WHERE run_id=? AND node_id=? AND label=?`, id, n.ID, edge.Label) >= *edge.MaxVisits {
		return nil, httpErr(409, "loopExhausted", q.say("This exit has been used the most times it allows.", "Denne utgangen er brukt så mange ganger den tillater."))
	}
	now := s.stamp()
	if err := move(db, r, *edge, "chosen", q.today(), now, q.user.EmployeeID); err != nil {
		return nil, err
	}
	if err := advance(db, id, q.today(), now, q.user.EmployeeID); err != nil {
		return nil, err
	}
	if err := q.audit(db, "update", "checklist", id, fmt.Sprintf("Answered \"%s\" at %s", edge.Label, n.TitEN)); err != nil {
		return nil, err
	}
	return s.runDetail(q, db, id)
}
