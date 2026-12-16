package main

import (
	"fmt"
	"testing"
)

// formCases is every rule of the issue form: the body that breaks it and the field that must carry
// the message. The form shows the message on that field, so each needs both languages.
func formCases(a *app, token string) []struct {
	name  string
	field string
	body  map[string]any
} {
	web := a.projectID("WEB")
	api := a.projectID("API")
	var story, otherSprint int64
	_ = a.store.db.QueryRow(`SELECT id FROM issues WHERE project=? AND type='story' LIMIT 1`, web).Scan(&story)
	_ = a.store.db.QueryRow(`SELECT id FROM sprints WHERE project=? LIMIT 1`, api).Scan(&otherSprint)
	with := func(extra map[string]any) map[string]any {
		b := map[string]any{"projectId": web, "title": "Form rule"}
		for k, v := range extra {
			b[k] = v
		}
		return b
	}
	long := make([]byte, 201)
	for i := range long {
		long[i] = 'x'
	}
	return []struct {
		name  string
		field string
		body  map[string]any
	}{
		{"no title", "title", with(map[string]any{"title": "   "})},
		{"long title", "title", with(map[string]any{"title": string(long)})},
		{"bad type", "type", with(map[string]any{"type": "saga"})},
		{"bad priority", "priority", with(map[string]any{"priority": "asap"})},
		{"estimate too high", "estimate", with(map[string]any{"estimate": 101})},
		{"unknown status", "status", with(map[string]any{"status": "nowhere"})},
		{"unknown assignee", "assigneeId", with(map[string]any{"assigneeId": 99999})},
		{"sprint of another project", "sprintId", with(map[string]any{"sprintId": otherSprint})},
		{"parent is not an epic", "parentId", with(map[string]any{"parentId": story})},
		{"bad start date", "startDate", with(map[string]any{"startDate": "soon"})},
		{"bad due date", "dueDate", with(map[string]any{"dueDate": "tomorrow"})},
		{"due before start", "dueDate", with(map[string]any{"startDate": "2026-03-10", "dueDate": "2026-03-01"})},
		{"unknown label", "labels", with(map[string]any{"labels": []string{"no-such-label"}})},
		{"no project", "projectId", map[string]any{"title": "No project"}},
		{"unknown project", "projectId", map[string]any{"projectId": 99999, "title": "Nowhere"}},
	}
}

func TestIssueFormFieldMessages(t *testing.T) {
	a := newApp(t, 200)
	token := a.member()
	nb := map[string]string{"Accept-Language": "nb"}
	en := map[string]string{"Accept-Language": "en-GB,en;q=0.9"}
	before := a.count(`SELECT count(*) FROM issues`)
	for _, c := range formCases(a, token) {
		r := a.call(token, "POST", "/api/issues", c.body, en)
		expect(t, r, 422)
		var pe problemBody
		r.into(t, &pe)
		r = a.call(token, "POST", "/api/issues", c.body, nb)
		expect(t, r, 422)
		var pn problemBody
		r.into(t, &pn)
		if pe.Fields[c.field] == "" || pn.Fields[c.field] == "" {
			t.Errorf("%s: no message on %s: en %v nb %v", c.name, c.field, pe.Fields, pn.Fields)
			continue
		}
		if pe.Fields[c.field] == pn.Fields[c.field] {
			t.Errorf("%s: the message on %s is the same in both languages: %q", c.name, c.field, pe.Fields[c.field])
		}
	}
	if a.count(`SELECT count(*) FROM issues`) != before {
		t.Fatal("a rejected create must not insert")
	}
	// The same rules hold on the full-record PUT of the edit form.
	d := a.newIssue(token, a.projectID("WEB"), nil)
	path := fmt.Sprintf("/api/issues/%d", d.ID)
	for _, c := range formCases(a, token) {
		if c.field == "projectId" {
			continue
		}
		body := map[string]any{"version": d.Version}
		for k, v := range c.body {
			if k != "projectId" {
				body[k] = v
			}
		}
		r := a.call(token, "PUT", path, body, nb)
		expect(t, r, 422)
		var p problemBody
		r.into(t, &p)
		if p.Fields[c.field] == "" {
			t.Errorf("PUT %s: no message on %s: %v", c.name, c.field, p.Fields)
		}
	}
	if a.count(`SELECT version FROM issues WHERE id=?`, d.ID) != d.Version {
		t.Fatal("a rejected PUT must not change the issue")
	}
}

func TestCreateDefaultsAndTriageRule(t *testing.T) {
	a := newApp(t, 200)
	mia := a.member()
	web := a.projectID("WEB")
	d := a.newIssue(mia, web, map[string]any{"title": "Only a title"})
	var first string
	_ = a.store.db.QueryRow(`SELECT key FROM workflow_statuses WHERE project=? ORDER BY position LIMIT 1`, web).Scan(&first)
	if d.Status != first || d.Priority != "medium" || d.Type != "task" || d.Version != 1 || d.Estimate != 0 || d.AssigneeID != nil {
		t.Fatalf("defaults: status %q (first %q) priority %q type %q version %d", d.Status, first, d.Priority, d.Type, d.Version)
	}
	if d.Untriaged {
		t.Fatal("an issue created by a member is triaged at creation")
	}
	// A guest's request waits in the triage queue; a guest can only write to a project they are in.
	gus := a.login("gus@fjordbank.test", "tracker-guest-1")
	g := a.newIssue(gus, a.projectID("SUP"), map[string]any{"title": "Gus asks"})
	if !g.Untriaged || g.ReporterName != "Gus Fjeld" {
		t.Fatalf("guest request: untriaged %v reporter %q", g.Untriaged, g.ReporterName)
	}
	r := a.get(gus, fmt.Sprintf("/api/issues/%d", g.ID))
	expect(t, r, 200)
	var again IssueDetail
	r.into(t, &again)
	if !again.Untriaged {
		t.Fatal("the guest's request is still untriaged when read back")
	}
	if c := a.count(`SELECT count(*) FROM issues WHERE project=? AND title='Gus asks'`, web); c != 0 {
		t.Fatal("the guest's request landed in WEB")
	}
	before := a.count(`SELECT count(*) FROM issues`)
	r = a.send(gus, "POST", "/api/issues", map[string]any{"projectId": web, "title": "Into WEB"})
	if r.Status != 403 && r.Status != 404 && r.Status != 422 {
		t.Fatalf("a guest creating in WEB got %d: %s", r.Status, r.Raw)
	}
	if a.count(`SELECT count(*) FROM issues`) != before {
		t.Fatal("a guest created an issue in a project they are not in")
	}
	expect(t, a.send(gus, "POST", "/api/issues", map[string]any{"projectId": a.projectID("SUP"), "title": "Urgent please", "priority": "urgent"}), 403)
	expect(t, a.send(a.viewer(), "POST", "/api/issues", map[string]any{"projectId": web, "title": "Viewer"}), 403)
	// Two sends with one Idempotency-Key create one issue.
	n := a.count(`SELECT count(*) FROM issues`)
	body := map[string]any{"projectId": web, "title": "Twice"}
	expect(t, a.sendKey(mia, "POST", "/api/issues", "same-key", body), 201)
	a.sendKey(mia, "POST", "/api/issues", "same-key", body)
	if a.count(`SELECT count(*) FROM issues`) != n+1 {
		t.Fatal("one key must create one issue")
	}
}
