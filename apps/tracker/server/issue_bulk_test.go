package main

import (
	"fmt"
	"strings"
	"testing"
)

// pick answers the ids a query selects (at most limit), for a test that needs particular issues.
func (a *app) pick(query string, args ...any) []int64 {
	a.t.Helper()
	rows, err := a.store.db.Query(query, args...)
	if err != nil {
		a.t.Fatal(err)
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			a.t.Fatal(err)
		}
		out = append(out, id)
	}
	return out
}

func (a *app) bulk(token, path string, ids []int64, set map[string]any) reply {
	return a.send(token, "POST", path, map[string]any{"target": map[string]any{"ids": ids}, "set": set})
}

func (a *app) bulkOf(r reply) bulkResult {
	a.t.Helper()
	expect(a.t, r, 200)
	var out bulkResult
	r.into(a.t, &out)
	return out
}

func (a *app) keyOf(id int64) string {
	var k string
	_ = a.store.db.QueryRow(`SELECT p.key||'-'||i.number FROM issues i JOIN projects p ON p.id=i.project WHERE i.id=?`, id).Scan(&k)
	return k
}

func TestBulkSkipsInvalidAndReports(t *testing.T) {
	a := newApp(t, 600)
	token := a.member()
	web := a.projectID("WEB")
	backlog := a.pick(`SELECT id FROM issues WHERE project=? AND status='backlog' AND type<>'epic' AND deleted_at='' ORDER BY id LIMIT 1`, web)
	doing := a.pick(`SELECT id FROM issues WHERE project=? AND status='in_progress' AND type<>'epic' AND deleted_at='' ORDER BY id LIMIT 1`, web)
	if len(backlog) == 0 || len(doing) == 0 {
		t.Fatal("the seed has no backlog issue or no issue in progress in WEB")
	}
	ids := []int64{backlog[0], doing[0]}
	r := a.bulk(token, "/api/issues/bulk", ids, map[string]any{"status": "done"})
	got := a.bulkOf(r)
	if got.WillChange != 1 || len(got.Skipped) != 1 || got.Skipped[0].Reason != "noTransition" || got.Skipped[0].Count != 1 || got.Skipped[0].SampleKeys[0] != a.keyOf(backlog[0]) {
		t.Fatalf("answer: %s", r.Raw)
	}
	if !got.Applied || got.OperationID == 0 || !got.SingleProject {
		t.Fatalf("answer: %s", r.Raw)
	}
	var status string
	_ = a.store.db.QueryRow(`SELECT status FROM issues WHERE id=?`, doing[0]).Scan(&status)
	if status != "done" {
		t.Fatalf("the valid issue is %s", status)
	}
	_ = a.store.db.QueryRow(`SELECT status FROM issues WHERE id=?`, backlog[0]).Scan(&status)
	if status != "backlog" {
		t.Fatalf("the skipped issue moved to %s", status)
	}
	if a.count(`SELECT count(*) FROM bulk_ops WHERE id=? AND count=1`, got.OperationID) != 1 {
		t.Fatal("the operation is not recorded")
	}
	// The same change again changes nothing: the issue is already there.
	again := a.bulkOf(a.bulk(token, "/api/issues/bulk", []int64{doing[0]}, map[string]any{"status": "done"}))
	if again.WillChange != 0 || again.Unchanged != 1 || again.OperationID != 0 {
		t.Fatalf("second answer: %+v", again)
	}
	// A viewer cannot.
	expect(t, a.bulk(a.viewer(), "/api/issues/bulk", ids, map[string]any{"priority": "low"}), 403)
}

func TestBulkRefusesTheOldBody(t *testing.T) {
	a := newApp(t, 100)
	token := a.member()
	for _, body := range []map[string]any{
		{"ids": []int64{1}, "patch": map[string]any{"priority": "low"}},
		{"ids": []int64{1}, "target": map[string]any{"ids": []int64{1}}, "set": map[string]any{"priority": "low"}},
		{"target": map[string]any{"ids": []int64{1}}, "patch": map[string]any{"priority": "low"}, "set": map[string]any{"priority": "low"}},
	} {
		for _, path := range []string{"/api/issues/bulk", "/api/issues/bulk/preview"} {
			r := a.send(token, "POST", path, body)
			expect(t, r, 422)
		}
	}
}

func TestBulkDryRunWritesNothing(t *testing.T) {
	a := newApp(t, 600)
	token := a.member()
	web := a.projectID("WEB")
	ids := a.pick(`SELECT id FROM issues WHERE project=? AND priority<>4 AND type<>'epic' AND deleted_at='' ORDER BY id LIMIT 8`, web)
	set := map[string]any{"priority": "urgent", "assigneeId": 1}
	stamp := func() int {
		return a.count(`SELECT count(*) FROM activity`)*1000003 + a.count(`SELECT count(*) FROM bulk_ops`)*1009 + a.count(`SELECT sum(version) FROM issues`)
	}
	before := stamp()
	audits := a.count(`SELECT count(*) FROM klar_audit`)
	preview := a.bulkOf(a.send(token, "POST", "/api/issues/bulk/preview", map[string]any{"target": map[string]any{"ids": ids}, "set": set}))
	if a.count(`SELECT count(*) FROM klar_audit`) != audits {
		t.Fatal("a preview wrote an audit row")
	}
	dry := a.bulkOf(a.send(token, "POST", "/api/issues/bulk", map[string]any{"target": map[string]any{"ids": ids}, "set": set, "dryRun": true}))
	if stamp() != before {
		t.Fatal("a preview or a dry run wrote something")
	}
	if preview.Applied || dry.Applied || preview.OperationID != 0 || dry.OperationID != 0 {
		t.Fatalf("answers: %+v %+v", preview, dry)
	}
	applied := a.bulkOf(a.bulk(token, "/api/issues/bulk", ids, set))
	if applied.WillChange != preview.WillChange || applied.Unchanged != preview.Unchanged || fmt.Sprint(applied.Skipped) != fmt.Sprint(preview.Skipped) || dry.WillChange != preview.WillChange {
		t.Fatalf("the preview said %+v, the apply %+v", preview, applied)
	}
	if preview.WillChange == 0 {
		t.Fatal("the test changed nothing")
	}
}

func TestBulkMatchingWithExcept(t *testing.T) {
	a := newApp(t, 600)
	token := a.member()
	match := map[string]string{"project": "WEB", "type": "task", "category": "open"}
	var list issueList
	a.get(token, "/api/issues?project=WEB&type=task&category=open&pageSize=200").into(t, &list)
	if list.Total < 5 {
		t.Fatalf("only %d tasks match", list.Total)
	}
	skip := list.Items[0]
	body := map[string]any{"target": map[string]any{"matching": match, "except": []int64{skip.ID}}, "set": map[string]any{"priority": "urgent"}}
	preview := a.bulkOf(a.send(token, "POST", "/api/issues/bulk/preview", body))
	if preview.Total != list.Total-1 {
		t.Fatalf("the preview counts %d of %d matching", preview.Total, list.Total)
	}
	got := a.bulkOf(a.send(token, "POST", "/api/issues/bulk", body))
	if got.WillChange != preview.WillChange || got.Total != preview.Total {
		t.Fatalf("preview %+v, apply %+v", preview, got)
	}
	if n := a.count(`SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.project=? AND i.type='task' AND w.category<>'done' AND i.deleted_at='' AND i.priority=4`, a.projectID("WEB")); n < list.Total-1 {
		t.Fatalf("%d urgent tasks, want at least %d", n, list.Total-1)
	}
	var pr int
	_ = a.store.db.QueryRow(`SELECT priority FROM issues WHERE id=?`, skip.ID).Scan(&pr)
	if priorityNames[pr] != skip.Priority {
		t.Fatalf("the excluded issue changed from %s to %s", skip.Priority, priorityNames[pr])
	}
	// A filter the list does not know is refused, as the list refuses it.
	body["target"] = map[string]any{"matching": map[string]string{"nonsense": "1"}}
	expect(t, a.send(token, "POST", "/api/issues/bulk/preview", body), 422)
	// A target needs ids or matching, not both and not neither.
	body["target"] = map[string]any{}
	expect(t, a.send(token, "POST", "/api/issues/bulk/preview", body), 422)
}

func TestBulkTooMany(t *testing.T) {
	a := newApp(t, 100)
	token := a.member()
	ids := make([]int64, maxBulk+1)
	for i := range ids {
		ids[i] = int64(i + 1)
	}
	r := a.bulk(token, "/api/issues/bulk", ids, map[string]any{"priority": "low"})
	expect(t, r, 422)
	var p problemBody
	r.into(t, &p)
	if p.Code != "tooMany" || p.Matches != maxBulk+1 || len(p.Fields) != 0 || !strings.Contains(p.Message, fmt.Sprint(maxBulk+1)) {
		t.Fatalf("answer: %s", r.Raw)
	}
}

func TestBulkAcrossProjects(t *testing.T) {
	a := newApp(t, 600)
	token := a.member()
	web, api := a.projectID("WEB"), a.projectID("API")
	one := a.pick(`SELECT id FROM issues WHERE project=? AND status='in_progress' AND type<>'epic' AND deleted_at='' ORDER BY id LIMIT 2`, web)
	two := a.pick(`SELECT id FROM issues WHERE project=? AND status='in_progress' AND type<>'epic' AND deleted_at='' ORDER BY id LIMIT 2`, api)
	ids := append(append([]int64{}, one...), two...)
	if len(one) == 0 || len(two) == 0 {
		t.Fatal("the seed has no issue in progress in WEB or API")
	}
	// A status key belongs to one project; the server says so.
	r := a.bulk(token, "/api/issues/bulk/preview", ids, map[string]any{"status": "done"})
	expect(t, r, 422)
	var p problemBody
	r.into(t, &p)
	if p.Fields["set.status"] == "" {
		t.Fatalf("no message on the status: %s", r.Raw)
	}
	expect(t, a.bulk(token, "/api/issues/bulk/preview", ids, map[string]any{"sprintId": 1}), 422)
	// A category is resolved per project.
	got := a.bulkOf(a.bulk(token, "/api/issues/bulk", ids, map[string]any{"category": "done"}))
	if got.SingleProject || got.WillChange != len(ids) {
		t.Fatalf("answer: %+v", got)
	}
	for _, id := range ids {
		if cat := a.count(`SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.id=? AND w.category='done'`, id); cat != 1 {
			t.Fatalf("issue %d is not done", id)
		}
	}
	// A sprint kind is resolved per project; a project without one skips its issues with that reason.
	next := a.bulkOf(a.bulk(token, "/api/issues/bulk/preview", ids, map[string]any{"sprint": "next"}))
	if next.SingleProject || next.WillChange+next.Unchanged+skippedCount(next) != len(ids) {
		t.Fatalf("answer: %+v", next)
	}
}

func skippedCount(r bulkResult) int {
	n := 0
	for _, s := range r.Skipped {
		n += s.Count
	}
	return n
}

func TestBulkUndoSkipsTouched(t *testing.T) {
	a := newApp(t, 600)
	token := a.member()
	web := a.projectID("WEB")
	ids := a.pick(`SELECT id FROM issues WHERE project=? AND priority<>4 AND type<>'epic' AND deleted_at='' ORDER BY id LIMIT 3`, web)
	before := map[int64]int{}
	for _, id := range ids {
		var pr int
		_ = a.store.db.QueryRow(`SELECT priority FROM issues WHERE id=?`, id).Scan(&pr)
		before[id] = pr
	}
	op := a.bulkOf(a.bulk(token, "/api/issues/bulk", ids, map[string]any{"priority": "urgent"}))
	if op.WillChange != 3 {
		t.Fatalf("answer: %+v", op)
	}
	// Someone changes the priority of one issue again: it is not the bulk edit's to put back.
	var version int
	_ = a.store.db.QueryRow(`SELECT version FROM issues WHERE id=?`, ids[0]).Scan(&version)
	expect(t, a.send(a.lead(), "PATCH", fmt.Sprintf("/api/issues/%d", ids[0]), map[string]any{"version": version, "set": map[string]any{"priority": "low"}}), 200)
	path := fmt.Sprintf("/api/bulk/%d/undo", op.OperationID)
	expect(t, a.send(a.lead(), "POST", path, nil), 404) // another person's operation
	r := a.send(token, "POST", path, nil)
	expect(t, r, 200)
	var undone undoResult
	r.into(t, &undone)
	if undone.Undone != 2 || len(undone.Skipped) != 1 || undone.Skipped[0].Reason != "touched" || undone.Skipped[0].SampleKeys[0] != a.keyOf(ids[0]) {
		t.Fatalf("answer: %s", r.Raw)
	}
	for _, id := range ids[1:] {
		var pr int
		_ = a.store.db.QueryRow(`SELECT priority FROM issues WHERE id=?`, id).Scan(&pr)
		if pr != before[id] {
			t.Fatalf("issue %d has priority %d, was %d", id, pr, before[id])
		}
	}
	var pr int
	_ = a.store.db.QueryRow(`SELECT priority FROM issues WHERE id=?`, ids[0]).Scan(&pr)
	if priorityNames[pr] != "low" {
		t.Fatal("the touched issue was put back")
	}
	expect(t, a.send(token, "POST", path, nil), 409) // already undone
}

// TestBulkMovesIssuesIntoSprint follows the calls of the sprint plan screen: the backlog candidates of
// a project, a bulk move into a sprint and back out, and the shapes the Elm decoders read.
func TestBulkMovesIssuesIntoSprint(t *testing.T) {
	a := newApp(t, 600)
	member := a.member()
	var planned int64
	_ = a.store.db.QueryRow(`SELECT id FROM sprints WHERE project=1 AND state='planned' ORDER BY id LIMIT 1`).Scan(&planned)
	var cands struct{ Items []IssueRow }
	a.get(member, "/api/issues?project=1&sprint=none&category=open&pageSize=3").into(t, &cands)
	if len(cands.Items) == 0 {
		t.Skip("seed has no open backlog issue")
	}
	ids := []int64{}
	for _, it := range cands.Items {
		ids = append(ids, it.ID)
	}
	got := a.bulkOf(a.bulk(member, "/api/issues/bulk", ids, map[string]any{"sprintId": planned}))
	if got.WillChange != len(ids) {
		t.Fatalf("answer: %+v", got)
	}
	var in struct {
		Items []IssueRow
		Total int
	}
	a.get(member, fmt.Sprintf("/api/issues?sprint=%d&pageSize=200", planned)).into(t, &in)
	for _, id := range ids {
		found := false
		for _, it := range in.Items {
			found = found || (it.ID == id && it.SprintID != nil && *it.SprintID == planned)
		}
		if !found {
			t.Fatalf("issue %d should be in sprint %d", id, planned)
		}
	}
	a.bulkOf(a.bulk(member, "/api/issues/bulk", ids, map[string]any{"sprint": "none"}))
	if a.count(`SELECT count(*) FROM issues WHERE id IN (?,?,?) AND sprint IS NOT NULL`, ids[0], ids[len(ids)-1], ids[0]) != 0 {
		t.Fatal("issues should be back in the backlog")
	}
	// A member cannot plan a sprint lifecycle.
	expect(t, a.send(member, "POST", fmt.Sprintf("/api/sprints/%d/start", planned), nil), 403)
	// A viewer cannot move issues.
	expect(t, a.bulk(a.viewer(), "/api/issues/bulk", ids, map[string]any{"sprintId": planned}), 403)
	// The project detail has what the project screen reads.
	var d map[string]any
	a.get(member, "/api/projects/1").into(t, &d)
	for _, k := range []string{"leadId", "leadName", "description", "archived", "issueCount", "openCount", "workflow", "members", "labels"} {
		if _, ok := d[k]; !ok {
			t.Fatalf("project detail lacks %q: %v", k, d)
		}
	}
}
