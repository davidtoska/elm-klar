package main

import (
	"fmt"
	"testing"
)

func runFor(t *testing.T, c *client, name, kind string) map[string]any {
	t.Helper()
	got := c.get("/api/checklists?kind=" + kind + "&status=running&q=" + name)
	if got.status != 200 || len(items(got)) == 0 {
		t.Fatalf("no %s run for %s: %d %s", kind, name, got.status, got.raw)
	}
	return items(got)[0]
}

func detail(t *testing.T, c *client, id any) map[string]any {
	t.Helper()
	got := c.get(fmt.Sprintf("/api/checklists/%d", int64(id.(float64))))
	if got.status != 200 {
		t.Fatalf("run %v: %d %s", id, got.status, got.raw)
	}
	return got.body
}

func taskOf(d map[string]any, item string) map[string]any {
	for _, x := range d["tasks"].([]any) {
		m := x.(map[string]any)
		if m["itemId"] == item {
			return m
		}
	}
	return nil
}

func nodeStatus(d map[string]any, node string) (string, int) {
	for _, x := range d["nodes"].([]any) {
		m := x.(map[string]any)
		if m["id"] == node {
			return m["status"].(string), int(m["visits"].(float64))
		}
	}
	return "", 0
}

// Every stage names who works on it, also the ones ahead.
func TestStagesHaveOwners(t *testing.T) {
	_, r := setup(t)
	for _, x := range detail(t, r.hr, float64(1))["nodes"].([]any) {
		n := x.(map[string]any)
		owners := fmt.Sprint(n["owners"])
		if owners == "[]" || (n["id"] == "probation" && owners != "[manager hr]") {
			t.Errorf("%v: %v", n["id"], owners)
		}
	}
}

func TestHireStartsRun(t *testing.T) {
	s, r := setup(t)
	body := hireBody(s, "run.starter@people.example")
	got := r.hr.write("POST", "/api/employees", body)
	if got.status != 201 {
		t.Fatalf("hire: %d %s", got.status, got.raw)
	}
	id := idOf(got)
	if n := count(s.db, `SELECT COUNT(*) FROM checklist_runs WHERE employee_id=? AND kind='onboarding' AND status='running' AND anchor_date='2027-02-01'`, id); n != 1 {
		t.Fatalf("onboarding runs: %d", n)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM checklist_tasks t JOIN checklist_runs r ON r.id=t.run_id WHERE r.employee_id=? AND t.node_id='before' AND t.status='open'`, id); n < 3 {
		t.Fatalf("tasks of the first stage: %d", n)
	}
}

func TestTerminationStartsRun(t *testing.T) {
	s, r := setup(t)
	if got := r.hr.write("POST", "/api/employees/20/termination", map[string]any{"lastDay": "2026-12-20", "reason": "resignation"}); got.status != 200 {
		t.Fatalf("terminate: %d %s", got.status, got.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM checklist_runs WHERE employee_id=20 AND kind='offboarding' AND status='running' AND anchor_date='2026-12-20'`); n != 1 {
		t.Fatalf("offboarding runs: %d", n)
	}
	if got := r.hr.write("DELETE", "/api/employees/20/termination", nil); got.status != 204 && got.status != 200 {
		t.Fatalf("undo: %d", got.status)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM checklist_runs WHERE employee_id=20 AND kind='offboarding' AND status='running'`); n != 0 {
		t.Fatalf("a run is left after the undo: %d", n)
	}
}

// The new hire's first stage: a self-completing details task, an acknowledgement and two
// plain tasks; the stage completes with the last, the run then waits for the start date,
// which roll-forward reaches.
func TestStageCompletesWhenTasksDone(t *testing.T) {
	s, r := setup(t)
	nh := signIn(t, r.hr.base, "newhire@people.example", "people-newhire-1")
	run := runFor(t, r.hr, "Sofie", "onboarding")
	d := detail(t, nh, run["id"])
	if d["activeNode"] != "before" {
		t.Fatalf("active node %v", d["activeNode"])
	}
	// The text to accept is there in both languages.
	if h := taskOf(d, "handbook"); h["param"] == h["paramNb"] || h["paramNb"] != "Jeg har lest personalhåndboken og godtar den." {
		t.Fatalf("the handbook in Norwegian: %v", h["paramNb"])
	}
	bank, ack, laptop := taskOf(d, "bank"), taskOf(d, "handbook"), taskOf(d, "laptop")
	// A self-completing task refuses a manual tick with the reason.
	got := nh.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/done", int64(bank["id"].(float64))), map[string]any{})
	if got.status != 409 || got.body["code"] != "completesItself" {
		t.Fatalf("tick of a details task: %d %s", got.status, got.raw)
	}
	if got := nh.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/done", int64(ack["id"].(float64))), map[string]any{}); got.status != 409 {
		t.Fatalf("tick of an acknowledgement: %d", got.status)
	}
	// The employee may not do the IT task; HR may.
	if got := nh.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/done", int64(laptop["id"].(float64))), map[string]any{}); got.status != 403 {
		t.Fatalf("an employee ticked an IT task: %d", got.status)
	}
	if got := r.hr.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/done", int64(laptop["id"].(float64))), map[string]any{}); got.status != 200 {
		t.Fatalf("hr ticks the IT task: %d %s", got.status, got.raw)
	}
	// Saving the bank details completes the task.
	e := nh.get("/api/employees/27")
	if got := nh.write("PUT", "/api/employees/27", map[string]any{"bankAccount": "NO9386011117947", "version": e.body["version"]}); got.status != 200 {
		t.Fatalf("save bank: %d %s", got.status, got.raw)
	}
	d = detail(t, nh, run["id"])
	if taskOf(d, "bank")["status"] != "done" {
		t.Fatalf("details task: %v", taskOf(d, "bank"))
	}
	if st, _ := nodeStatus(d, "before"); st != "active" {
		t.Fatalf("the stage completed with the acknowledgement open: %s", st)
	}
	// Acknowledge: only the assignee, and it records who.
	if got := r.hr.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/acknowledge", int64(ack["id"].(float64))), map[string]any{}); got.status != 403 {
		t.Fatalf("hr accepted for the employee: %d", got.status)
	}
	got = nh.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/acknowledge", int64(ack["id"].(float64))), map[string]any{})
	if got.status != 200 {
		t.Fatalf("acknowledge: %d %s", got.status, got.raw)
	}
	if taskOf(got.body, "handbook")["doneByName"] != "Sofie Dahl" {
		t.Fatalf("who accepted: %v", taskOf(got.body, "handbook"))
	}
	if got.body["activeNode"] != "wait" {
		t.Fatalf("after the last task: %v", got.body["activeNode"])
	}
	// The wait completes when the start date comes (roll-forward).
	atDate(s, "2026-12-10")
	s.ensureRolled()
	if a := queryString(t, s.db, `SELECT active_node FROM checklist_runs WHERE id=?`, int64(run["id"].(float64))); a != "day1" {
		t.Fatalf("after the start date: %s", a)
	}
	atDate(s, "2026-12-01")
}

func TestSkipNeedsNote(t *testing.T) {
	_, r := setup(t)
	run := runFor(t, r.hr, "Sofie", "onboarding")
	d := detail(t, r.hr, run["id"])
	id := int64(taskOf(d, "laptop")["id"].(float64))
	got := r.hr.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/skip", id), map[string]any{"note": " "})
	if got.status != 422 || fieldOf(got, "note") == "" {
		t.Fatalf("skip without a note: %d %s", got.status, got.raw)
	}
	if got := r.hr.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/skip", id), map[string]any{"note": "Has own laptop"}); got.status != 200 {
		t.Fatalf("skip: %d %s", got.status, got.raw)
	}
	// A self-completing task is skipped only by checklists.manage.
	bank := int64(taskOf(d, "bank")["id"].(float64))
	nh := signIn(t, r.hr.base, "newhire@people.example", "people-newhire-1")
	if got := nh.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/skip", bank), map[string]any{"note": "later"}); got.status != 403 {
		t.Fatalf("employee skipped a details task: %d", got.status)
	}
}

func TestDetailsTaskCompletesItself(t *testing.T) {
	s, r := setup(t)
	// Someone with the details already on file gets the task done at once.
	if _, err := s.db.Exec(`UPDATE employees SET address='Storgata 1' WHERE id=20`); err != nil {
		t.Fatal(err)
	}
	if got := r.hr.write("POST", "/api/employees/20/termination", map[string]any{"lastDay": "2026-12-20", "reason": "resignation"}); got.status != 200 {
		t.Fatalf("terminate: %d", got.status)
	}
	if _, err := s.db.Exec(`UPDATE checklist_tasks SET status='done',done_at='x' WHERE run_id IN (SELECT id FROM checklist_runs WHERE employee_id=20) AND node_id='notice'`); err != nil {
		t.Fatal(err)
	}
	if err := advance(s.db, int64(count(s.db, `SELECT id FROM checklist_runs WHERE employee_id=20`)), "2026-12-01", "now", 0); err != nil {
		t.Fatal(err)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM checklist_tasks t JOIN checklist_runs r ON r.id=t.run_id WHERE r.employee_id=20 AND t.item_id='address' AND t.status='done'`); n != 1 {
		t.Fatalf("filled details: %d", n)
	}
}

func TestAcknowledgeRecordsWho(t *testing.T) {
	s, r := setup(t)
	run := runFor(t, r.hr, "Sofie", "onboarding")
	nh := signIn(t, r.hr.base, "newhire@people.example", "people-newhire-1")
	d := detail(t, nh, run["id"])
	id := int64(taskOf(d, "handbook")["id"].(float64))
	if got := nh.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/acknowledge", id), map[string]any{}); got.status != 200 {
		t.Fatalf("acknowledge: %d", got.status)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM checklist_tasks WHERE id=? AND status='done' AND done_by=27 AND done_at<>''`, id); n != 1 {
		t.Fatalf("who and when are not recorded")
	}
	if got := nh.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/acknowledge", id), map[string]any{}); got.status != 409 {
		t.Fatalf("a second acceptance: %d", got.status)
	}
}

// The seeded run at the probation decision: Extended loops back to First month once, a
// second Extended is refused, Confirmed finishes the run.
func TestDecisionLoopsOnce(t *testing.T) {
	_, r := setup(t)
	var run map[string]any
	for _, it := range items(r.hr.get("/api/checklists?kind=onboarding&status=running&pageSize=200")) {
		if it["activeNode"] == "probation" {
			run = it
		}
	}
	if run == nil {
		t.Fatal("the seed has no run at the probation decision")
	}
	path := fmt.Sprintf("/api/checklists/%d/decision", int64(run["id"].(float64)))
	if got := r.employee.write("POST", path, map[string]any{"label": "Extended"}); got.status != 403 {
		t.Fatalf("an unrelated employee decided: %d", got.status)
	}
	if got := r.hr.write("POST", path, map[string]any{"label": "Nonsense"}); got.status != 422 {
		t.Fatalf("an unknown label: %d", got.status)
	}
	steps := len(detail(t, r.hr, run["id"])["steps"].([]any))
	if got := r.hr.write("POST", path, map[string]any{"label": "Extended", "steps": steps - 1}); got.status != 409 || got.body["code"] != "movedOn" {
		t.Fatalf("an answer to the step before: %d %s", got.status, got.raw)
	}
	got := r.hr.write("POST", path, map[string]any{"label": "Extended", "steps": steps})
	if got.status != 200 || got.body["activeNode"] != "month1" {
		t.Fatalf("extended: %d %s", got.status, got.raw)
	}
	if st, visits := nodeStatus(got.body, "month1"); st != "active" || visits != 2 {
		t.Fatalf("month1: %s %d", st, visits)
	}
	// The tasks that come again count their days from today: none is overdue when it is made.
	due := map[string]string{"goals": "2026-12-22", "benefits": "2026-12-29"}
	for _, x := range got.body["tasks"].([]any) {
		m := x.(map[string]any)
		if m["status"] == "open" {
			if m["overdue"] != false || m["dueDate"] != due[m["itemId"].(string)] {
				t.Errorf("%v again: due %v, overdue %v", m["itemId"], m["dueDate"], m["overdue"])
			}
			if g := r.hr.write("POST", fmt.Sprintf("/api/checklist-tasks/%d/done", int64(m["id"].(float64))), map[string]any{}); g.status != 200 {
				t.Fatalf("task: %d %s", g.status, g.raw)
			}
		}
	}
	d := detail(t, r.hr, run["id"])
	if d["activeNode"] != "probation" {
		t.Fatalf("back at the decision: %v", d["activeNode"])
	}
	if got := r.hr.write("POST", path, map[string]any{"label": "Extended"}); got.status != 409 || got.body["code"] != "loopExhausted" {
		t.Fatalf("second extension: %d %s", got.status, got.raw)
	}
	got = r.hr.write("POST", path, map[string]any{"label": "Confirmed"})
	if got.status != 200 || got.body["status"] != "done" {
		t.Fatalf("confirmed: %d %s", got.status, got.raw)
	}
	// Both answers can be read afterwards, with who gave them.
	answers := []string{}
	for _, x := range got.body["steps"].([]any) {
		if m := x.(map[string]any); m["outcome"] == "chosen" {
			answers = append(answers, fmt.Sprint(m["label"], " by ", m["byName"]))
		}
	}
	if fmt.Sprint(answers) != "[Extended by Kari Moen Confirmed by Kari Moen]" {
		t.Errorf("the answers: %v", answers)
	}
}

func TestDefinitionValidation(t *testing.T) {
	for _, d := range []definition{onboardingDef(), offboardingDef()} {
		if err := validateDefinition(&d); err != nil {
			t.Fatalf("a seeded definition is refused: %v", err)
		}
	}
	// A loop with no maxVisits is refused.
	d := onboardingDef()
	d.Edges[7].MaxVisits = nil
	if err := validateDefinition(&d); err == nil {
		t.Fatal("an unbounded loop was accepted")
	}
	// An edge to nowhere, a decision with one exit, a second input.
	d = onboardingDef()
	d.Edges[0].To = "nowhere"
	if validateDefinition(&d) == nil {
		t.Fatal("an edge to an unknown node was accepted")
	}
	d = onboardingDef()
	d.Edges = d.Edges[:7]
	if validateDefinition(&d) == nil {
		t.Fatal("a decision with one exit was accepted")
	}
	d = onboardingDef()
	d.Nodes[1].Kind = "input"
	if validateDefinition(&d) == nil {
		t.Fatal("two inputs were accepted")
	}
}

func TestChecklistScopes(t *testing.T) {
	_, r := setup(t)
	run := runFor(t, r.hr, "Sofie", "onboarding")
	if got := r.employee.get(fmt.Sprintf("/api/checklists/%d", int64(run["id"].(float64)))); got.status != 403 {
		t.Fatalf("an unrelated employee read a run: %d", got.status)
	}
	if got := r.employee.get("/api/checklist-templates"); got.status != 403 {
		t.Fatalf("templates for an employee: %d", got.status)
	}
	if got := r.hr.get("/api/checklist-templates"); got.status != 200 || len(items(got)) != 3 {
		t.Fatalf("templates: %d %s", got.status, got.raw)
	}
}
