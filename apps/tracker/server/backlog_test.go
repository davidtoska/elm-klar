package main

import (
	"fmt"
	"testing"
)

func TestBacklogOrderAndCap(t *testing.T) {
	a := newApp(t, 600)
	admin := a.admin()
	id := a.projectID("WEB")
	r := a.get(admin, fmt.Sprintf("/api/projects/%d/backlog", id))
	expect(t, r, 200)
	var b BacklogAnswer
	r.into(t, &b)
	want := a.count(`SELECT count(*) FROM issues i JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status
 WHERE i.project=? AND i.deleted_at='' AND i.triaged_at<>'' AND ws.category<>'done'`, id)
	if b.Total != want || len(b.Items) != want || b.Truncated {
		t.Fatalf("total %d items %d truncated %v, want %d", b.Total, len(b.Items), b.Truncated, want)
	}
	if want == 0 {
		t.Fatal("the small seed has an empty backlog")
	}
	points := 0
	for i, it := range b.Items {
		points += it.Estimate
		if it.StatusCategory == "done" {
			t.Fatalf("%s is done and sits in the backlog", it.Key)
		}
		if i > 0 && it.Rank < b.Items[i-1].Rank {
			t.Fatalf("rank goes down at %s", it.Key)
		}
	}
	if points != b.Points {
		t.Fatalf("points %d, items sum %d", b.Points, points)
	}
	// reordering one issue changes the order the API gives
	first, second := b.Items[0], b.Items[1]
	moved := a.send(admin, "POST", fmt.Sprintf("/api/issues/%d/rank", second.ID), map[string]any{"before": first.ID})
	expect(t, moved, 200)
	r = a.get(admin, fmt.Sprintf("/api/projects/%d/backlog", id))
	expect(t, r, 200)
	var after BacklogAnswer
	r.into(t, &after)
	if after.Items[0].ID != second.ID {
		t.Fatalf("first is %s, want %s", after.Items[0].Key, second.Key)
	}
	expect(t, a.get(admin, "/api/projects/99999/backlog"), 404)
}

func TestVelocityIsMeanOfLastThree(t *testing.T) {
	a := newApp(t, 600)
	id := a.projectID("API")
	rows, err := a.store.db.Query(`SELECT completed_points FROM sprints WHERE project=? AND state='closed' ORDER BY end_date DESC, id DESC LIMIT 3`, id)
	if err != nil {
		t.Fatal(err)
	}
	sum, n := 0, 0
	for rows.Next() {
		var p int
		if err = rows.Scan(&p); err != nil {
			t.Fatal(err)
		}
		sum += p
		n++
	}
	rows.Close()
	if n == 0 {
		t.Fatal("API has no closed sprint")
	}
	want := int(float64(sum)/float64(n) + 0.5)
	rep := a.report(a.admin(), a.sprintOf("API", "planned", false))
	if rep.Velocity != want {
		t.Fatalf("velocity %d, want %d (mean of %d sprints)", rep.Velocity, want, n)
	}
	r := a.get(a.admin(), fmt.Sprintf("/api/projects/%d/backlog", id))
	var b BacklogAnswer
	r.into(t, &b)
	if b.Velocity != want {
		t.Fatalf("backlog velocity %d, want %d", b.Velocity, want)
	}
}

func TestCapacityValidation(t *testing.T) {
	a := newApp(t, 600)
	admin := a.admin()
	sprint := a.sprintOf("WEB", "planned", false)
	path := fmt.Sprintf("/api/sprints/%d/capacity", sprint)
	var user int64
	if err := a.store.db.QueryRow(`SELECT user FROM project_members WHERE project=? ORDER BY user LIMIT 1`, a.projectID("WEB")).Scan(&user); err != nil {
		t.Fatal(err)
	}
	var outsider int64
	if err := a.store.db.QueryRow(`SELECT id FROM users WHERE id NOT IN (SELECT user FROM project_members WHERE project=?) LIMIT 1`, a.projectID("WEB")).Scan(&outsider); err != nil {
		t.Fatal(err)
	}
	body := func(u int64, pts int) map[string]any {
		return map[string]any{"members": []map[string]any{{"user": u, "points": pts}}}
	}
	expect(t, a.send(admin, "PUT", path, body(user, 201)), 422)
	expect(t, a.send(admin, "PUT", path, body(user, -1)), 422)
	expect(t, a.send(admin, "PUT", path, body(outsider, 5)), 422)
	expect(t, a.send(admin, "PUT", path, map[string]any{"members": []any{}}), 422)
	expect(t, a.send(a.viewer(), "PUT", path, body(user, 5)), 403)
	r := a.send(admin, "PUT", path, body(user, 200))
	expect(t, r, 200)
	if got := a.count(`SELECT points FROM sprint_capacity WHERE sprint=? AND user=?`, sprint, user); got != 200 {
		t.Fatalf("stored %d", got)
	}
	want := a.count(`SELECT sum(points) FROM sprint_capacity WHERE sprint=?`, sprint)
	if got := a.count(`SELECT capacity FROM sprints WHERE id=?`, sprint); got != want {
		t.Fatalf("sprint capacity %d, rows sum %d", got, want)
	}
	closed := a.sprintOf("WEB", "closed", false)
	expect(t, a.send(admin, "PUT", fmt.Sprintf("/api/sprints/%d/capacity", closed), body(user, 5)), 409)
}
