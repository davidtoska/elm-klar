package main

import (
	"testing"
)

func getEditor(t *testing.T, a *app, token, key string) WorkflowEditor {
	t.Helper()
	r := a.get(token, "/api/projects/"+key+"/workflow")
	expect(t, r, 200)
	var e WorkflowEditor
	r.into(t, &e)
	return e
}

func putFlow(a *app, token, key string, e WorkflowEditor, remap map[string]string) reply {
	return a.send(token, "PUT", "/api/projects/"+key+"/workflow", map[string]any{
		"mode": e.Mode, "statuses": e.Statuses, "transitions": e.Transitions, "version": e.Version, "remap": remap,
	})
}

func TestCreateProjectFromTemplate(t *testing.T) {
	a := newApp(t, 100)
	admin := a.admin()
	nb := map[string]string{"Accept-Language": "nb"}
	r := a.get(admin, "/api/projects/key-free?key=WEB")
	expect(t, r, 200)
	if r.obj(t)["free"] != false {
		t.Fatal("WEB is taken")
	}
	if a.get(admin, "/api/projects/key-free?key=OPS").obj(t)["free"] != true {
		t.Fatal("OPS is free")
	}
	expect(t, a.get(a.member(), "/api/projects/key-free?key=OPS"), 403)
	r = a.call(admin, "GET", "/api/workflow-templates", nil, nb)
	expect(t, r, 200)
	var tpl struct {
		Items []WorkflowTemplate `json:"items"`
	}
	r.into(t, &tpl)
	if len(tpl.Items) != 3 || tpl.Items[1].Statuses[1].Name != "Under arbeid" {
		t.Fatalf("templates in Norwegian: %+v", tpl.Items)
	}
	mia := int64(a.count(`SELECT id FROM users WHERE email='mia@northwind.test'`))
	r = a.call(admin, "POST", "/api/projects", map[string]any{"key": "OPS", "name": "Drift", "template": "kanban", "members": []int64{mia}}, nb)
	expect(t, r, 201)
	e := getEditor(t, a, admin, "OPS")
	if e.Mode != "strict" || len(e.Statuses) != 4 || e.Statuses[0].Name != "Klar" || !e.Statuses[0].Initial || e.Transitions[0].Name != "Trekk" {
		t.Fatalf("kanban in Norwegian: %+v", e)
	}
	if e.Statuses[1].WipLimit == nil || *e.Statuses[1].WipLimit != 6 {
		t.Fatal("Doing has its limit")
	}
	if a.count(`SELECT count(*) FROM project_members m JOIN projects p ON p.id=m.project WHERE p.key='OPS'`) != 1 {
		t.Fatal("the member is on the project")
	}
	r = a.send(admin, "POST", "/api/projects", map[string]any{"key": "SCR", "name": "Scrum team", "template": "scrum"})
	expect(t, r, 201)
	if e = getEditor(t, a, admin, "SCR"); e.Statuses[2].Name != "In progress" || len(e.Transitions) != 14 {
		t.Fatalf("scrum in English: %+v", e)
	}
	expect(t, a.send(admin, "POST", "/api/projects", map[string]any{"key": "BAD", "name": "x", "template": "waterfall"}), 422)
	expect(t, a.send(admin, "POST", "/api/projects", map[string]any{"key": "OPS", "name": "Again"}), 422)
}

func TestWorkflowSaveValidation(t *testing.T) {
	a := newApp(t, 100)
	admin := a.admin()
	e := getEditor(t, a, admin, "LAB")
	cases := map[string]func(w *WorkflowEditor){
		"no done":        func(w *WorkflowEditor) { w.Statuses[2].Category = "doing" },
		"two initial":    func(w *WorkflowEditor) { w.Statuses[1].Initial = true },
		"limit on done":  func(w *WorkflowEditor) { n := 3; w.Statuses[2].WipLimit = &n },
		"limit too high": func(w *WorkflowEditor) { n := 51; w.Statuses[1].WipLimit = &n },
		"same key":       func(w *WorkflowEditor) { w.Statuses[1].Key = w.Statuses[0].Key },
		"same name": func(w *WorkflowEditor) {
			w.Transitions = []TransitionInfo{{From: "todo", To: "in_progress", Name: "Go"}, {From: "todo", To: "done", Name: "Go"}}
		},
		"too many": func(w *WorkflowEditor) {
			for i := 0; i < 10; i++ {
				w.Statuses = append(w.Statuses, WorkflowStatus{Key: "extra_" + string(rune('a'+i)), Name: "Extra", Category: "doing"})
			}
		},
	}
	for name, change := range cases {
		w := e
		w.Statuses = append([]WorkflowStatus{}, e.Statuses...)
		w.Transitions = append([]TransitionInfo{}, e.Transitions...)
		change(&w)
		if r := putFlow(a, admin, "LAB", w, nil); r.Status != 422 {
			t.Errorf("%s: %d %s", name, r.Status, r.Raw)
		}
	}
	expect(t, putFlow(a, a.viewer(), "LAB", e, nil), 403)
	w := e
	w.Statuses = append(append([]WorkflowStatus{}, e.Statuses[:2]...), WorkflowStatus{Key: "qa", Name: "QA", Category: "doing"}, e.Statuses[2])
	r := putFlow(a, admin, "LAB", w, nil)
	expect(t, r, 200)
	if got := getEditor(t, a, admin, "LAB"); len(got.Statuses) != 4 || got.Version != e.Version+1 {
		t.Fatalf("saved: %+v", got)
	}
}

func TestWorkflowRemapMovesIssues(t *testing.T) {
	a := newApp(t, 100)
	admin := a.admin()
	e := getEditor(t, a, admin, "WEB")
	n := e.Counts["review"]
	if n == 0 {
		t.Skip("no issue in review in this seed")
	}
	w := e
	w.Statuses = nil
	for _, st := range e.Statuses {
		if st.Key != "review" {
			w.Statuses = append(w.Statuses, st)
		}
	}
	w.Transitions = nil
	for _, tr := range e.Transitions {
		if tr.From != "review" && tr.To != "review" {
			w.Transitions = append(w.Transitions, tr)
		}
	}
	expect(t, putFlow(a, admin, "WEB", w, nil), 422)
	before := a.count(`SELECT count(*) FROM issues i JOIN projects p ON p.id=i.project WHERE p.key='WEB' AND i.status='in_progress'`)
	expect(t, putFlow(a, admin, "WEB", w, map[string]string{"review": "in_progress"}), 200)
	if got := a.count(`SELECT count(*) FROM issues i JOIN projects p ON p.id=i.project WHERE p.key='WEB' AND i.status='in_progress'`); got != before+n {
		t.Fatalf("moved %d, want %d", got-before, n)
	}
	if a.count(`SELECT count(*) FROM issues i JOIN projects p ON p.id=i.project WHERE p.key='WEB' AND i.status='review'`) != 0 {
		t.Fatal("nothing is left in review")
	}
}

func TestWorkflowUnreachableStatusRefused(t *testing.T) {
	a := newApp(t, 100)
	admin := a.admin()
	e := getEditor(t, a, admin, "WEB")
	w := e
	w.Transitions = nil
	for _, tr := range e.Transitions {
		if tr.To != "cancelled" {
			w.Transitions = append(w.Transitions, tr)
		}
	}
	r := putFlow(a, admin, "WEB", w, nil)
	expect(t, r, 422)
	var p problemBody
	r.into(t, &p)
	if p.Fields["statuses.5"] == "" {
		t.Fatalf("the unreachable status has the message: %v", p.Fields)
	}
	w.Mode = "free" // in a free project every status is reachable
	expect(t, putFlow(a, admin, "WEB", w, nil), 200)
}

func TestWorkflowConflict(t *testing.T) {
	a := newApp(t, 100)
	admin := a.admin()
	e := getEditor(t, a, admin, "LAB")
	w := e
	w.Statuses = append([]WorkflowStatus{}, e.Statuses...)
	w.Statuses[1].Name = "Working"
	expect(t, putFlow(a, admin, "LAB", w, nil), 200)
	w.Statuses[1].Name = "Busy"
	r := putFlow(a, admin, "LAB", w, nil) // still the old version
	expect(t, r, 409)
	var p problemBody
	r.into(t, &p)
	if p.Code != "conflict" || p.Current == nil {
		t.Fatalf("409 with current: %+v", p)
	}
}
