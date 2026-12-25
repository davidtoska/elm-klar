package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
)

// The checklist runner (plan 3.2, 6): the server is the only authority on a run. A run
// holds a copy of its template's definition and items; advance() moves it along the
// definition until it has to wait for people, for a date or for a decision.

func (d *definition) node(id string) *defNode {
	for i := range d.Nodes {
		if d.Nodes[i].ID == id {
			return &d.Nodes[i]
		}
	}
	return nil
}

func (d *definition) exits(id string) []defEdge {
	out := []defEdge{}
	for _, e := range d.Edges {
		if e.From == id {
			out = append(out, e)
		}
	}
	return out
}

// validateDefinition refuses a definition the runner could not walk: not one input and
// one output, an edge to nowhere, a decision without two labelled exits, a stage with
// other than one exit, or a loop no edge bounds with maxVisits.
func validateDefinition(d *definition) error {
	ids := map[string]bool{}
	inputs, outputs := 0, 0
	for _, n := range d.Nodes {
		if n.ID == "" || ids[n.ID] {
			return fmt.Errorf("node id %q is empty or used twice", n.ID)
		}
		ids[n.ID] = true
		switch n.Kind {
		case "input":
			inputs++
		case "output":
			outputs++
		case "task", "wait", "decision":
		default:
			return fmt.Errorf("node %q has the unknown kind %q", n.ID, n.Kind)
		}
	}
	if inputs != 1 || outputs != 1 {
		return errors.New("a definition needs exactly one input and one output")
	}
	for _, e := range d.Edges {
		if !ids[e.From] || !ids[e.To] {
			return fmt.Errorf("edge %s -> %s joins an unknown node", e.From, e.To)
		}
		if e.MaxVisits != nil && *e.MaxVisits < 1 {
			return errors.New("maxVisits must be at least 1")
		}
	}
	for _, n := range d.Nodes {
		ex := d.exits(n.ID)
		switch n.Kind {
		case "output":
			if len(ex) != 0 {
				return errors.New("the output has no exit")
			}
		case "decision":
			if len(ex) < 2 {
				return fmt.Errorf("decision %q needs two or more exits", n.ID)
			}
			for _, e := range ex {
				if e.Label == "" {
					return fmt.Errorf("every exit of decision %q needs a label", n.ID)
				}
			}
		default:
			if len(ex) != 1 {
				return fmt.Errorf("node %q needs exactly one exit", n.ID)
			}
		}
	}
	// Without the bounded edges the graph must have no cycle.
	state := map[string]int{}
	var visit func(id string) bool
	visit = func(id string) bool {
		state[id] = 1
		for _, e := range d.exits(id) {
			if e.MaxVisits != nil {
				continue
			}
			if state[e.To] == 1 || (state[e.To] == 0 && visit(e.To)) {
				return true
			}
		}
		state[id] = 2
		return false
	}
	for _, n := range d.Nodes {
		if state[n.ID] == 0 && visit(n.ID) {
			return errors.New("a loop has no edge with maxVisits")
		}
	}
	return nil
}

type runRow struct {
	id, employee int64
	kind, anchor string
	status       string
	active       string
	version      int
	def          definition
	items        map[string][]item
}

func loadRun(db DB, id int64) (*runRow, error) {
	r := &runRow{id: id}
	var def, its string
	err := db.QueryRow(`SELECT employee_id,kind,anchor_date,status,active_node,version,definition,items FROM checklist_runs WHERE id=?`, id).
		Scan(&r.employee, &r.kind, &r.anchor, &r.status, &r.active, &r.version, &def, &its)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, notFound("The checklist")
	}
	if err != nil {
		return nil, err
	}
	if err = json.Unmarshal([]byte(def), &r.def); err != nil {
		return nil, err
	}
	if err = json.Unmarshal([]byte(its), &r.items); err != nil {
		return nil, err
	}
	return r, nil
}

// startRun makes a run from the active template of a kind (the person's country first,
// then the one for any country), opens the first stages' tasks and advances as far as it
// can. It returns 0 when there is no template. A person has one running run per kind.
func startRun(db DB, kind string, emp int64, anchor, today, now string, by int64) (int64, error) {
	if count(db, `SELECT COUNT(*) FROM checklist_runs WHERE employee_id=? AND kind=? AND status='running'`, emp, kind) > 0 {
		return 0, nil
	}
	var tid int64
	var version int
	var def, its string
	err := db.QueryRow(`SELECT t.id,t.version,t.definition,t.items FROM checklist_templates t, employees e
		WHERE e.id=? AND t.kind=? AND t.active=1 AND t.country IN (e.country,'') ORDER BY t.country DESC,t.id LIMIT 1`, emp, kind).Scan(&tid, &version, &def, &its)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, nil
	}
	if err != nil {
		return 0, err
	}
	var d definition
	if err = json.Unmarshal([]byte(def), &d); err != nil {
		return 0, err
	}
	if err = validateDefinition(&d); err != nil {
		return 0, err
	}
	start := ""
	for _, n := range d.Nodes {
		if n.Kind == "input" {
			start = n.ID
		}
	}
	res, err := db.Exec(`INSERT INTO checklist_runs(template_id,template_version,definition,items,employee_id,kind,anchor_date,status,active_node,started_at)
		VALUES(?,?,?,?,?,?,?,'running',?,?)`, tid, version, def, its, emp, kind, anchor, start, now)
	if err != nil {
		return 0, err
	}
	id, _ := res.LastInsertId()
	return id, advance(db, id, today, now, by)
}

// openTasks makes the tasks of a stage. A "details" task whose fields are already filled
// in, and a "document" task whose document is there, is done at once. The days count from
// the anchor of the run; a stage that comes again (an extended probation) counts them from
// today, for its first dates have passed.
func openTasks(db DB, r *runRow, node, today, now string) error {
	from := r.anchor
	if today > from && count(db, `SELECT COUNT(*) FROM checklist_steps WHERE run_id=? AND node_id=?`, r.id, node) > 0 {
		from = today
	}
	var manager sql.NullInt64
	if err := db.QueryRow(`SELECT manager_id FROM employees WHERE id=?`, r.employee).Scan(&manager); err != nil {
		return err
	}
	for _, it := range r.items[node] {
		var assignee any
		switch it.Owner {
		case "employee":
			assignee = r.employee
		case "manager":
			if manager.Valid {
				assignee = manager.Int64
			}
		}
		status, doneAt := "open", ""
		if (it.Kind == "details" && detailsFilled(db, r.employee, it.Param)) || (it.Kind == "document" && hasDocument(db, r.employee, it.Param)) {
			status, doneAt = "done", now
		}
		if _, err := db.Exec(`INSERT INTO checklist_tasks(run_id,node_id,item_id,title_en,title_nb,owner,assignee_id,due_date,kind,param,status,done_at)
			VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`, r.id, node, it.ID, it.TitEN, it.TitNB, it.Owner, assignee, dayShift(from, it.Due), it.Kind, it.Param, status, doneAt); err != nil {
			return err
		}
	}
	return nil
}

// detailsFilled tells whether every personal field a "details" task names is filled in.
func detailsFilled(db DB, emp int64, param string) bool {
	for _, f := range strings.Split(param, ",") {
		col, ok := editColumns[strings.TrimSpace(f)]
		if !ok {
			return false
		}
		var v string
		if err := db.QueryRow(`SELECT `+col+` FROM employees WHERE id=?`, emp).Scan(&v); err != nil || strings.TrimSpace(v) == "" {
			return false
		}
	}
	return true
}

// refreshDetails completes the "details" tasks of a person whose fields are now filled
// in, and lets the runs move on.
func refreshDetails(db DB, emp int64, today, now string) error {
	rows, err := db.Query(`SELECT t.id,t.run_id,t.param FROM checklist_tasks t JOIN checklist_runs r ON r.id=t.run_id
		WHERE r.employee_id=? AND r.status='running' AND t.status='open' AND t.kind='details'`, emp)
	if err != nil {
		return err
	}
	type tk struct {
		id, run int64
		param   string
	}
	var list []tk
	for rows.Next() {
		var t tk
		if err := rows.Scan(&t.id, &t.run, &t.param); err != nil {
			rows.Close()
			return err
		}
		list = append(list, t)
	}
	rows.Close()
	for _, t := range list {
		if !detailsFilled(db, emp, t.param) {
			continue
		}
		if _, err := db.Exec(`UPDATE checklist_tasks SET status='done',done_at=?,version=version+1 WHERE id=?`, now, t.id); err != nil {
			return err
		}
		if err := advance(db, t.run, today, now, 0); err != nil {
			return err
		}
	}
	return nil
}

// move records the step out of the active node along an edge and enters the next node.
func move(db DB, r *runRow, e defEdge, outcome, today, now string, by int64) error {
	seq := count(db, `SELECT COALESCE(MAX(seq),0)+1 FROM checklist_steps WHERE run_id=?`, r.id)
	if _, err := db.Exec(`INSERT INTO checklist_steps(run_id,seq,node_id,outcome,label,by_id,at) VALUES(?,?,?,?,?,?,?)`, r.id, seq, r.active, outcome, e.Label, by, now); err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE checklist_runs SET active_node=?,version=version+1 WHERE id=?`, e.To, r.id); err != nil {
		return err
	}
	r.active = e.To
	if n := r.def.node(e.To); n != nil && n.Kind == "task" {
		return openTasks(db, r, e.To, today, now)
	}
	return nil
}

// advance loops: complete a stage with no open task, complete a wait whose date has
// come, stop at a decision, finish at the output.
func advance(db DB, id int64, today, now string, by int64) error {
	for guard := 0; guard < 100; guard++ {
		r, err := loadRun(db, id)
		if err != nil {
			return err
		}
		if r.status != "running" {
			return nil
		}
		n := r.def.node(r.active)
		if n == nil {
			return fmt.Errorf("run %d is at the unknown node %q", id, r.active)
		}
		switch n.Kind {
		case "decision":
			return nil
		case "output":
			_, err = db.Exec(`UPDATE checklist_runs SET status='done',finished_at=?,version=version+1 WHERE id=?`, now, id)
			return err
		case "task":
			if count(db, `SELECT COUNT(*) FROM checklist_tasks WHERE run_id=? AND node_id=? AND status='open'`, id, n.ID) > 0 {
				return nil
			}
		case "wait":
			if today < r.anchor {
				return nil
			}
		}
		if err = move(db, r, r.def.exits(n.ID)[0], "completed", today, now, by); err != nil {
			return err
		}
	}
	return fmt.Errorf("run %d does not stop", id)
}

// advanceWaits is roll-forward's part: runs whose date has come move past their wait.
func advanceWaits(db DB, today, now string) error {
	rows, err := db.Query(`SELECT id FROM checklist_runs WHERE status='running' AND anchor_date<=?`, today)
	if err != nil {
		return err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	rows.Close()
	for _, id := range ids {
		if err := advance(db, id, today, now, 0); err != nil {
			return err
		}
	}
	return nil
}

// cancelRuns cancels the running runs of a kind for a person (a termination undone).
func cancelRuns(db DB, emp int64, kind, now string) error {
	_, err := db.Exec(`UPDATE checklist_runs SET status='cancelled',finished_at=?,version=version+1 WHERE employee_id=? AND kind=? AND status='running'`, now, emp, kind)
	return err
}
