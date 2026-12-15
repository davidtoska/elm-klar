package main

import (
	"fmt"
	"strings"
	"testing"
)

func TestIssueListFilters(t *testing.T) {
	a := newApp(t, 1500)
	token := a.member()
	var all issueList
	r := a.get(a.admin(), "/api/issues?pageSize=10")
	expect(t, r, 200)
	r.into(t, &all)
	if all.Total != 1500 || len(all.Items) != 10 || all.Page != 1 {
		t.Fatalf("total %d items %d page %d", all.Total, len(all.Items), all.Page)
	}
	// Pages do not overlap; there is one paging form, so offset and limit are refused.
	var p2 issueList
	a.get(token, "/api/issues?pageSize=10&page=2").into(t, &p2)
	if p2.Items[0].ID == all.Items[0].ID || p2.Page != 2 {
		t.Fatal("page 2 must differ from page 1")
	}
	expect(t, a.get(token, "/api/issues?limit=10&offset=10"), 422)
	// A page size above the cap is refused; the cap itself is allowed.
	expect(t, a.get(token, "/api/issues?pageSize=5000"), 422)
	var big issueList
	a.get(token, "/api/issues?pageSize=200").into(t, &big)
	if len(big.Items) != 200 {
		t.Fatalf("cap gave %d rows", len(big.Items))
	}
	// Sort by priority descending then ascending.
	var hi, lo issueList
	a.get(token, "/api/issues?sort=priority&dir=desc&pageSize=5").into(t, &hi)
	a.get(token, "/api/issues?sort=priority&dir=asc&pageSize=5").into(t, &lo)
	if hi.Items[0].Priority != "urgent" || lo.Items[0].Priority != "low" {
		t.Fatalf("priority sort: %s then %s", hi.Items[0].Priority, lo.Items[0].Priority)
	}
	// A sort key outside the list is refused, not injected.
	expect(t, a.get(token, "/api/issues?sort=title;DROP+TABLE+issues"), 422)
	// Filters combine and the total follows them.
	var f issueList
	a.get(token, "/api/issues?type=bug&priority=high,urgent&category=open&pageSize=200").into(t, &f)
	if f.Total == 0 || f.Total >= 1500 {
		t.Fatalf("filter total %d", f.Total)
	}
	for _, it := range f.Items {
		if it.Type != "bug" || (it.Priority != "high" && it.Priority != "urgent") || it.StatusCategory == "done" {
			t.Fatalf("row outside filter: %+v", it)
		}
	}
	var web issueList
	a.get(token, "/api/issues?project=WEB&pageSize=200").into(t, &web)
	for _, it := range web.Items {
		if it.ProjectKey != "WEB" {
			t.Fatalf("project filter leaked %s", it.Key)
		}
	}
	var q issueList
	a.get(token, "/api/issues?q="+web.Items[0].Key).into(t, &q)
	if q.Total != 1 || q.Items[0].Key != web.Items[0].Key {
		t.Fatalf("key search found %d", q.Total)
	}
	var none issueList
	a.get(token, "/api/issues?assignee=none&sprint=none&pageSize=200").into(t, &none)
	for _, it := range none.Items {
		if it.AssigneeID != nil || it.SprintID != nil {
			t.Fatal("assignee=none and sprint=none must match only unassigned backlog rows")
		}
	}
	var mine issueList
	a.get(token, "/api/issues?assignee=me&pageSize=200").into(t, &mine)
	for _, it := range mine.Items {
		if it.AssigneeName != "Mia Dahl" {
			t.Fatalf("assignee=me returned %s", it.AssigneeName)
		}
	}
	// One case per filter of plan section 6, checked against an independent SQL count.
	issueFilterTable(t, a)
}

func TestCreateIssueValidation(t *testing.T) {
	a := newApp(t, 200)
	token := a.member()
	r := a.send(token, "POST", "/api/issues", map[string]any{"projectId": 1, "title": "  ", "type": "saga", "estimate": 500, "priority": "asap", "dueDate": "tomorrow"})
	expect(t, r, 422)
	var p Problem
	r.into(t, &p)
	for _, f := range []string{"title", "type", "estimate", "priority", "dueDate"} {
		if p.Fields[f] == "" {
			t.Errorf("no message for %s: %v", f, p.Fields)
		}
	}
	if a.count(`SELECT count(*) FROM issues`) != 200 {
		t.Fatal("a rejected create must not insert")
	}
	// Domain rules: the parent must be an epic of the same project.
	var epicIssue, storyIssue IssueDetail
	a.send(token, "POST", "/api/issues", map[string]any{"projectId": 1, "title": "An epic", "type": "epic"}).into(t, &epicIssue)
	a.send(token, "POST", "/api/issues", map[string]any{"projectId": 1, "title": "A story", "type": "story"}).into(t, &storyIssue)
	epic, story := epicIssue.ID, storyIssue.ID
	r = a.send(token, "POST", "/api/issues", map[string]any{"projectId": 1, "title": "Child", "parentId": story})
	expect(t, r, 422)
	r = a.send(token, "POST", "/api/issues", map[string]any{"projectId": 1, "title": "Child", "parentId": epic, "labels": []string{"frontend"}, "estimate": 3, "priority": "high"})
	expect(t, r, 201)
	var d IssueDetail
	r.into(t, &d)
	if d.ParentID == nil || *d.ParentID != epic || d.Key == "" || d.Estimate != 3 || len(d.Labels) != 1 || d.Version != 1 {
		t.Fatalf("created issue: %+v", d)
	}
	r = a.send(token, "POST", "/api/issues", map[string]any{"projectId": 1, "title": "Child", "unknownField": 1})
	expect(t, r, 400)
}

func TestPutConflictReturnsCurrent(t *testing.T) {
	a := newApp(t, 200)
	token := a.member()
	r := a.send(token, "POST", "/api/issues", map[string]any{"projectId": 1, "title": "Versioned"})
	var d IssueDetail
	r.into(t, &d)
	path := fmt.Sprintf("/api/issues/%d", d.ID)
	r = a.send(token, "PUT", path, map[string]any{"version": 1, "status": "in_progress", "assigneeId": 3})
	expect(t, r, 200)
	r.into(t, &d)
	if d.Version != 2 || d.Status != "in_progress" || d.AssigneeID == nil {
		t.Fatalf("after update: %+v", d)
	}
	r = a.send(token, "PUT", path, map[string]any{"version": 1, "title": "Stale"})
	expect(t, r, 409)
	var p Problem
	r.into(t, &p)
	if p.Code != "conflict" || p.Current == nil {
		t.Fatalf("conflict body: %s", r.Raw)
	}
	expect(t, a.send(token, "PUT", path, map[string]any{"title": "No version"}), 422)
	expect(t, a.send(token, "PUT", path, map[string]any{"version": 2, "status": "nonsense"}), 422)
	var act struct{ Items []ActivityRow }
	a.get(token, path+"/activity").into(t, &act)
	fields := map[string]bool{}
	for _, it := range act.Items {
		fields[it.Kind+":"+it.Field] = true
	}
	if !fields["created:"] || !fields["changed:status"] || !fields["changed:assignee"] {
		t.Fatalf("history: %v", fields)
	}
	byKey := a.get(token, "/api/issue-keys/"+strings.ToLower(d.Key))
	expect(t, byKey, 200)
	expect(t, a.get(token, "/api/issues/99999999"), 404)
}

func TestEpicCannotCloseWithOpenChildren(t *testing.T) {
	a := newApp(t, 200)
	token := a.admin()
	r := a.send(token, "POST", "/api/issues", map[string]any{"projectId": 1, "title": "Epic", "type": "epic"})
	var epic IssueDetail
	r.into(t, &epic)
	expect(t, a.send(token, "POST", "/api/issues", map[string]any{"projectId": 1, "title": "Child", "parentId": epic.ID}), 201)
	r = a.send(token, "PUT", fmt.Sprintf("/api/issues/%d", epic.ID), map[string]any{"version": 1, "status": "done"})
	expect(t, r, 422)
	var p Problem
	r.into(t, &p)
	if p.Fields["status"] == "" {
		t.Fatalf("no status message: %s", r.Raw)
	}
	expect(t, a.send(token, "DELETE", fmt.Sprintf("/api/issues/%d", epic.ID), nil), 422)
}
