package main

import (
	"fmt"
	"testing"
)

func TestBulkUpdateIsAllOrNothing(t *testing.T) {
	a := newApp(t, 400)
	token := a.member()
	var list issueList
	a.get(token, "/api/v1/issues?project=1&type=task&open=1&pageSize=5").into(t, &list)
	ids := []int64{}
	for _, it := range list.Items {
		ids = append(ids, it.ID)
	}
	r := a.send(token, "POST", "/api/v1/issues/bulk", map[string]any{"ids": ids, "patch": map[string]any{"priority": "urgent", "addLabels": []string{"release"}}})
	expect(t, r, 200)
	var got issueList
	a.get(token, fmt.Sprintf("/api/v1/issues?project=1&type=task&priority=urgent&label=release&pageSize=200")).into(t, &got)
	if got.Total < len(ids) {
		t.Fatalf("only %d of %d issues changed", got.Total, len(ids))
	}
	// One issue from another project cannot take a sprint of project 1.
	var other int64
	_ = a.store.db.QueryRow(`SELECT id FROM issues WHERE project=2 LIMIT 1`).Scan(&other)
	var sprint int64
	_ = a.store.db.QueryRow(`SELECT id FROM sprints WHERE project=1 AND state='planned' LIMIT 1`).Scan(&sprint)
	before := a.count(`SELECT count(*) FROM issues WHERE sprint=?`, sprint)
	r = a.send(token, "POST", "/api/v1/issues/bulk", map[string]any{"ids": []int64{ids[0], other}, "patch": map[string]any{"sprintId": sprint}})
	expect(t, r, 422)
	var p Problem
	r.into(t, &p)
	if len(p.Failures) != 1 || p.Failures[0].ID != other || p.Failures[0].Fields["sprintId"] == "" {
		t.Fatalf("failures: %s", r.Raw)
	}
	if a.count(`SELECT count(*) FROM issues WHERE sprint=?`, sprint) != before {
		t.Fatal("a failed bulk update must change nothing")
	}
	expect(t, a.send(token, "POST", "/api/v1/issues/bulk", map[string]any{"ids": []int64{}, "patch": map[string]any{"priority": "low"}}), 422)
}

// TestBulkMovesIssuesIntoSprint follows the calls of the sprint plan screen: the backlog candidates of
// a project, a bulk move into a sprint and back out, and the shapes the Elm decoders read.
func TestBulkMovesIssuesIntoSprint(t *testing.T) {
	a := newApp(t, 600)
	member := a.member()
	var planned int64
	_ = a.store.db.QueryRow(`SELECT id FROM sprints WHERE project=1 AND state='planned' ORDER BY id LIMIT 1`).Scan(&planned)
	var cands struct{ Items []IssueRow }
	a.get(member, "/api/v1/issues?project=1&sprint=none&open=1&pageSize=3").into(t, &cands)
	if len(cands.Items) == 0 {
		t.Skip("seed has no open backlog issue")
	}
	ids := []int64{}
	for _, it := range cands.Items {
		ids = append(ids, it.ID)
	}
	expect(t, a.send(member, "POST", "/api/v1/issues/bulk", map[string]any{"ids": ids, "patch": map[string]any{"sprintId": planned}}), 200)
	var in struct {
		Items []IssueRow
		Total int
	}
	a.get(member, fmt.Sprintf("/api/v1/issues?sprint=%d&pageSize=200", planned)).into(t, &in)
	for _, id := range ids {
		found := false
		for _, it := range in.Items {
			found = found || (it.ID == id && it.SprintID != nil && *it.SprintID == planned)
		}
		if !found {
			t.Fatalf("issue %d should be in sprint %d", id, planned)
		}
	}
	expect(t, a.send(member, "POST", "/api/v1/issues/bulk", map[string]any{"ids": ids, "patch": map[string]any{"sprintId": nil}}), 200)
	if a.count(`SELECT count(*) FROM issues WHERE id IN (?,?,?) AND sprint IS NOT NULL`, ids[0], ids[len(ids)-1], ids[0]) != 0 {
		t.Fatal("issues should be back in the backlog")
	}
	// A member cannot plan a sprint lifecycle.
	expect(t, a.send(member, "POST", fmt.Sprintf("/api/v1/sprints/%d/start", planned), nil), 403)
	// A viewer cannot move issues.
	expect(t, a.send(a.viewer(), "POST", "/api/v1/issues/bulk", map[string]any{"ids": ids, "patch": map[string]any{"sprintId": planned}}), 403)
	// The project detail has what the project screen reads.
	var d map[string]any
	a.get(member, "/api/v1/projects/1").into(t, &d)
	for _, k := range []string{"leadId", "leadName", "description", "archived", "issueCount", "openCount", "workflow", "members", "labels"} {
		if _, ok := d[k]; !ok {
			t.Fatalf("project detail lacks %q: %v", k, d)
		}
	}
}
