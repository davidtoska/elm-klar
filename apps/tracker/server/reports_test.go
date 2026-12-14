package main

import (
	"testing"
)

func TestReports(t *testing.T) {
	a := newApp(t, 1200)
	token := a.viewer()
	r := a.get(token, "/api/dashboard")
	expect(t, r, 200)
	d := r.obj(t)
	if len(d["weekly"].([]any)) != 12 || len(d["byStatus"].([]any)) == 0 || d["totals"].(map[string]any)["issues"].(float64) != 1200 {
		t.Fatalf("dashboard: %s", r.Raw)
	}
	r = a.get(token, "/api/board?project=WEB&sprint=active")
	expect(t, r, 200)
	var board struct {
		Columns []BoardColumn
	}
	r.into(t, &board)
	if len(board.Columns) != 5 {
		t.Fatalf("%d columns", len(board.Columns))
	}
	expect(t, a.get(token, "/api/board"), 422)
	r = a.get(token, "/api/roadmap?project=API")
	expect(t, r, 200)
	var road struct {
		Items []EpicRow
	}
	r.into(t, &road)
	if len(road.Items) == 0 || road.Items[0].StartDate == "" {
		t.Fatalf("roadmap: %s", r.Raw)
	}
	var first IssueRow
	var list issueList
	a.get(token, "/api/issues?pageSize=1").into(t, &list)
	first = list.Items[0]
	r = a.get(token, "/api/search?q="+first.Key)
	expect(t, r, 200)
	var found struct{ Issues []IssueRow }
	r.into(t, &found)
	if len(found.Issues) == 0 || found.Issues[0].Key != first.Key {
		t.Fatalf("search for %s: %s", first.Key, r.Raw)
	}
	expect(t, a.get(token, "/api/activity?pageSize=20"), 200)
	expect(t, a.get(token, "/api/projects"), 200)
	expect(t, a.get(token, "/api/users?q=ada"), 200)
	expect(t, a.get(token, "/api/demo-users"), 200)
}
