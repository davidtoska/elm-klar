package main

import (
	"fmt"
	"testing"
)

// reviewCandidate finds a WEB issue outside "review" with a transition into it, and a lead login.
func (a *app) reviewCandidate() (id int64, version int) {
	a.t.Helper()
	web := a.projectID("WEB")
	err := a.store.db.QueryRow(`SELECT i.id,i.version FROM issues i
		JOIN workflow_transitions w ON w.project=i.project AND w.from_status=i.status AND w.to_status='review'
		WHERE i.project=? AND i.deleted_at='' AND i.triaged_at<>'' AND i.type<>'epic' AND i.status<>'review' LIMIT 1`, web).Scan(&id, &version)
	if err != nil {
		a.t.Fatalf("no issue can move into review: %v", err)
	}
	return id, version
}

func (a *app) ivar() string { return a.login("ivar@northwind.test", "tracker-lead-1") }

func (a *app) moveBody(id int64, version int, status string, extra map[string]any) map[string]any {
	body := map[string]any{"issue": id, "version": version, "status": status}
	for k, v := range extra {
		body[k] = v
	}
	return body
}

func TestWipLimitRefuses(t *testing.T) {
	a := newApp(t, 300)
	web := a.projectID("WEB")
	if n := wipCount(a.store.db, web, "review"); n != 5 {
		t.Fatalf("WEB holds %d in review at the start, the demo fixture says 5", n)
	}
	id, version := a.reviewCandidate()
	body := a.moveBody(id, version, "review", nil)
	expect(t, a.send(a.viewer(), "POST", "/api/board/move", body), 403)
	r := a.send(a.member(), "POST", "/api/board/move", body)
	expect(t, r, 409)
	var p problemBody
	r.into(t, &p)
	if p.Code != "wipLimitReached" {
		t.Fatalf("body: %s", r.Raw)
	}
	if a.count(`SELECT count(*) FROM issues WHERE id=? AND version=?`, id, version) != 1 {
		t.Fatal("a refused move changed the issue")
	}
	// A member cannot override; the issue page's PATCH is guarded the same way.
	expect(t, a.send(a.member(), "POST", "/api/board/move", a.moveBody(id, version, "review", map[string]any{"override": true, "reason": "urgent"})), 403)
	r = a.send(a.member(), "PATCH", fmt.Sprintf("/api/issues/%d", id), map[string]any{"version": version, "set": map[string]any{"status": "review"}})
	expect(t, r, 409)
	// The board says the column is full: limit 5, count 5, and the same number as the server's WIP count.
	var board struct {
		Columns []BoardColumn `json:"columns"`
	}
	a.get(a.member(), "/api/board?project=WEB").into(t, &board)
	found := false
	for _, col := range board.Columns {
		if col.Key == "review" {
			found = true
			if col.Limit == nil || *col.Limit != 5 || col.Count != 5 || col.Count != wipCount(a.store.db, web, "review") {
				t.Fatalf("review column: limit %v count %d", col.Limit, col.Count)
			}
		}
	}
	if !found {
		t.Fatal("no review column")
	}
}

func TestWipOverrideAudited(t *testing.T) {
	a := newApp(t, 300)
	id, version := a.reviewCandidate()
	ivar := a.ivar()
	expect(t, a.send(ivar, "POST", "/api/board/move", a.moveBody(id, version, "review", nil)), 409)
	r := a.send(ivar, "POST", "/api/board/move", a.moveBody(id, version, "review", map[string]any{"override": true, "reason": "x"}))
	expect(t, r, 422)
	r = a.send(ivar, "POST", "/api/board/move", a.moveBody(id, version, "review", map[string]any{"override": true, "reason": "Release blocker"}))
	expect(t, r, 200)
	if a.count(`SELECT count(*) FROM issues WHERE id=? AND status='review' AND version=?`, id, version+1) != 1 {
		t.Fatal("the override should have moved the card")
	}
	if a.count(`SELECT count(*) FROM klar_audit WHERE action='board.override' AND entity_id=? AND detail LIKE '%Release blocker%'`, id) != 1 {
		t.Fatal("the override and its reason belong in the audit log")
	}
}

func TestWipIgnoresUntriagedAndDeleted(t *testing.T) {
	a := newApp(t, 300)
	web := a.projectID("WEB")
	var ids []int64
	rows, err := a.store.db.Query(`SELECT id FROM issues WHERE project=? AND status='review' AND deleted_at='' AND triaged_at<>'' ORDER BY id`, web)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var id int64
		_ = rows.Scan(&id)
		ids = append(ids, id)
	}
	rows.Close()
	if len(ids) < 2 {
		t.Fatalf("only %d in review", len(ids))
	}
	if _, err = a.store.db.Exec(`UPDATE issues SET deleted_at='2026-12-16T09:00:00Z' WHERE id=?`, ids[0]); err != nil {
		t.Fatal(err)
	}
	if n := wipCount(a.store.db, web, "review"); n != 4 {
		t.Fatalf("a deleted issue still counts: %d", n)
	}
	if _, err = a.store.db.Exec(`UPDATE issues SET triaged_at='' WHERE id=?`, ids[1]); err != nil {
		t.Fatal(err)
	}
	if n := wipCount(a.store.db, web, "review"); n != 3 {
		t.Fatalf("an untriaged issue still counts: %d", n)
	}
	id, version := a.reviewCandidate()
	expect(t, a.send(a.member(), "POST", "/api/board/move", a.moveBody(id, version, "review", nil)), 200)
}

func TestBoardMoveSetsRankAndStatus(t *testing.T) {
	a := newApp(t, 300)
	web := a.projectID("WEB")
	var id int64
	var version int
	var target string
	err := a.store.db.QueryRow(`SELECT i.id,i.version,w.to_status FROM issues i
		JOIN workflow_transitions w ON w.project=i.project AND w.from_status=i.status
		JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=w.to_status AND ws.wip_limit IS NULL AND ws.category<>'done'
		WHERE i.project=? AND i.deleted_at='' AND i.triaged_at<>'' AND i.type<>'epic'
		AND EXISTS(SELECT 1 FROM issues o WHERE o.project=i.project AND o.status=w.to_status AND o.deleted_at='' AND o.triaged_at<>'' AND o.id<>i.id) LIMIT 1`, web).Scan(&id, &version, &target)
	if err != nil {
		t.Fatalf("no movable card: %v", err)
	}
	var neighbour, neighbourRank int64
	if err = a.store.db.QueryRow(`SELECT id,rank FROM issues WHERE project=? AND status=? AND deleted_at='' AND triaged_at<>'' AND id<>? ORDER BY rank LIMIT 1`, web, target, id).Scan(&neighbour, &neighbourRank); err != nil {
		t.Fatal(err)
	}
	r := a.send(a.member(), "POST", "/api/board/move", a.moveBody(id, version, target, map[string]any{"before": neighbour}))
	expect(t, r, 200)
	var rank int64
	var status string
	var after int
	_ = a.store.db.QueryRow(`SELECT rank,status,version FROM issues WHERE id=?`, id).Scan(&rank, &status, &after)
	if status != target || after != version+1 || rank >= neighbourRank {
		t.Fatalf("status %q version %d rank %d (neighbour %d)", status, after, rank, neighbourRank)
	}
	if a.count(`SELECT count(*) FROM activity WHERE issue=? AND field='status' AND version_after=?`, id, version+1) != 1 {
		t.Fatal("the move writes one activity row")
	}
	// A stale version is a conflict, a neighbour from another project is a 422.
	expect(t, a.send(a.member(), "POST", "/api/board/move", a.moveBody(id, version, target, nil)), 409)
	var other int64
	_ = a.store.db.QueryRow(`SELECT id FROM issues WHERE project<>? LIMIT 1`, web).Scan(&other)
	expect(t, a.send(a.member(), "POST", "/api/board/move", a.moveBody(id, version+1, target, map[string]any{"after": other})), 422)
}

func TestBoardCapsCardsPerColumn(t *testing.T) {
	a := newApp(t, 300)
	web := a.projectID("WEB")
	if _, err := a.store.db.Exec(`UPDATE issues SET status='in_progress', sprint=NULL WHERE id IN (SELECT id FROM issues WHERE project=? AND deleted_at='' AND triaged_at<>'' ORDER BY id LIMIT 70)`, web); err != nil {
		t.Fatal(err)
	}
	var board struct {
		Scope   string        `json:"scope"`
		Columns []BoardColumn `json:"columns"`
	}
	a.get(a.member(), "/api/board?project=WEB&scope=all").into(t, &board)
	for _, col := range board.Columns {
		if len(col.Items) > 50 || col.More != col.Count-len(col.Items) {
			t.Fatalf("%s: %d cards, count %d, more %d", col.Key, len(col.Items), col.Count, col.More)
		}
		for i := 1; i < len(col.Items); i++ {
			if col.Items[i].Rank < col.Items[i-1].Rank {
				t.Fatalf("%s is not in rank order", col.Key)
			}
		}
		if col.Key == "in_progress" && (len(col.Items) != 50 || col.More < 1) {
			t.Fatalf("in_progress: %d cards, more %d", len(col.Items), col.More)
		}
	}
}

func TestRankMidpointAndRebalance(t *testing.T) {
	a := newApp(t, 300)
	web := a.projectID("WEB")
	ids := []int64{}
	rows, _ := a.store.db.Query(`SELECT id FROM issues WHERE project=? AND deleted_at='' ORDER BY id LIMIT 3`, web)
	for rows.Next() {
		var id int64
		_ = rows.Scan(&id)
		ids = append(ids, id)
	}
	rows.Close()
	x, y, z := ids[0], ids[1], ids[2]
	set := func(id, rank int64) { _, _ = a.store.db.Exec(`UPDATE issues SET rank=? WHERE id=?`, rank, id) }
	rankOf := func(id int64) (n int64) {
		_ = a.store.db.QueryRow(`SELECT rank FROM issues WHERE id=?`, id).Scan(&n)
		return
	}
	_, _ = a.store.db.Exec(`UPDATE issues SET rank=rank+10000000 WHERE project=?`, web)
	set(x, 1000)
	set(y, 3000)
	set(z, 5000)
	member := a.member()
	expect(t, a.send(member, "POST", fmt.Sprintf("/api/issues/%d/rank", z), map[string]any{"after": x}), 200)
	if a.count(`SELECT count(*) FROM klar_audit WHERE action='update' AND entity='issue' AND entity_id=? AND summary=?`, z, "Moved "+keyOf(a.store.db, z)+" in the plan") != 1 {
		t.Error("a new rank is not named in the audit log")
	}
	if rankOf(z) != 2000 {
		t.Fatalf("midpoint: %d", rankOf(z))
	}
	// Squeeze: x=1000, y=1001, then z goes before y. No room, so the project is rebalanced first.
	set(x, 1000)
	set(y, 1001)
	set(z, 5000)
	versions := func() string {
		var s string
		_ = a.store.db.QueryRow(`SELECT group_concat(id||':'||version||':'||updated_at) FROM (SELECT * FROM issues WHERE project=? ORDER BY id)`, web).Scan(&s)
		return s
	}
	before := versions()
	expect(t, a.send(member, "POST", fmt.Sprintf("/api/issues/%d/rank", z), map[string]any{"before": y}), 200)
	if !(rankOf(x) < rankOf(z) && rankOf(z) < rankOf(y)) {
		t.Fatalf("order after the rebalance: x %d z %d y %d", rankOf(x), rankOf(z), rankOf(y))
	}
	if versions() != before {
		t.Fatal("a rebalance must change no version and no updated_at")
	}
	expect(t, a.send(a.viewer(), "POST", fmt.Sprintf("/api/issues/%d/rank", z), map[string]any{"before": y}), 403)
	expect(t, a.send(member, "POST", fmt.Sprintf("/api/issues/%d/rank", z), map[string]any{}), 422)
}
