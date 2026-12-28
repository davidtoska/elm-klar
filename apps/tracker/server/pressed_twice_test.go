package main

import (
	"fmt"
	"testing"
)

// The page gives every press that sets a state a key of its own (Api.writeAnew), so a press repeated after a
// lost answer runs the handler again. It finds things as it wants them: it is answered as the first, writes
// nothing in the log, and raises no version that somebody else has read.
func TestAPressRepeatedAfterALostAnswerIsNoSecondChange(t *testing.T) {
	a := newApp(t, 250)
	admin := a.admin()
	one := func(query string, args ...any) int {
		t.Helper()
		id := a.count(query, args...)
		if id == 0 {
			t.Fatalf("nothing: %s", query)
		}
		return id
	}
	ada := one(`SELECT id FROM users WHERE email='ada@northwind.test'`)
	project := one(`SELECT id FROM projects WHERE key='API'`)
	sprint := one(`SELECT COALESCE(max(id),0) FROM sprints WHERE project=? AND state<>'closed'`, project)
	member := one(`SELECT max(user) FROM project_members WHERE project=? AND is_lead=0`, project)
	extra := one(`SELECT max(id) FROM users WHERE active=1 AND role<>'guest' AND id NOT IN (SELECT user FROM project_members WHERE project=?)`, project)
	label := one(`SELECT min(id) FROM labels WHERE project=?`, project)
	first := one(`SELECT id FROM issues WHERE project=? AND deleted_at='' ORDER BY rank,id LIMIT 1`, project)
	last := one(`SELECT id FROM issues WHERE project=? AND deleted_at='' ORDER BY rank DESC,id DESC LIMIT 1`, project)
	quiet := one(`SELECT min(id) FROM projects p WHERE archived=0 AND NOT EXISTS (SELECT 1 FROM sprints WHERE project=p.id AND state='active')`)
	if _, err := a.store.db.Exec(`INSERT INTO notifications(user,issue,kind,actor,at,read_at,dismissed_at) VALUES(?,?,'assigned',?,?,'','')`, ada, first, member, "2026-01-01T00:00:00Z"); err != nil {
		t.Fatal(err)
	}
	var views []int
	for _, name := range []string{"One", "Two"} {
		r := a.send(admin, "POST", "/api/views", map[string]any{"name": name, "json": map[string]any{"type": "task"}})
		expect(t, r, 201)
		views = append([]int{int(r.obj(t)["id"].(float64))}, views...)
	}
	file := previewOf(t, a.sendCSV(admin, "API", "twice", "Title;Note\nOne;Two\n"), 201)
	members := []int{extra}
	rows, err := a.store.db.Query(`SELECT user FROM project_members WHERE project=?`, project)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var id int
		if err := rows.Scan(&id); err != nil {
			t.Fatal(err)
		}
		members = append(members, id)
	}
	rows.Close()

	state := func() [2]int {
		return [2]int{
			a.count(`SELECT count(*) FROM klar_audit`),
			a.count(`SELECT (SELECT sum(version) FROM issues)+(SELECT sum(version) FROM sprints)+(SELECT sum(version) FROM users)+(SELECT sum(version) FROM saved_views)`),
		}
	}
	for _, c := range []struct {
		method, path string
		body         any
	}{
		{"PUT", fmt.Sprintf("/api/sprints/%d/capacity", sprint), map[string]any{"members": []any{map[string]any{"user": member, "points": 77}}}},
		{"PUT", fmt.Sprintf("/api/issues/%d/watch", last), nil},
		{"DELETE", fmt.Sprintf("/api/issues/%d/watch", last), nil},
		{"POST", "/api/notifications/read", map[string]any{"issues": []int{first}}},
		{"POST", "/api/notifications/dismiss", map[string]any{"issues": []int{first}}},
		{"PUT", "/api/notification-settings", map[string]any{"assigned": false}},
		{"PATCH", fmt.Sprintf("/api/labels/%d", label), map[string]any{"name": "pressed twice"}},
		{"PUT", fmt.Sprintf("/api/projects/%d", quiet), map[string]any{"archived": true}},
		{"PUT", fmt.Sprintf("/api/projects/%d", quiet), map[string]any{"archived": false}},
		{"PUT", fmt.Sprintf("/api/projects/%d/members", project), map[string]any{"userIds": members}},
		{"PUT", "/api/views/order", map[string]any{"ids": views}},
		{"POST", fmt.Sprintf("/api/issues/%d/rank", last), map[string]any{"after": first}},
		{"POST", fmt.Sprintf("/api/issues/%d/rank", last), map[string]any{"before": first}},
		{"PUT", fmt.Sprintf("/api/imports/%d/mapping", file.ID), map[string]any{"mapping": map[string]int{"title": 1}}},
		{"POST", "/api/issues/bulk", map[string]any{"target": map[string]any{"ids": []int{first}}, "set": map[string]any{"sprintId": sprint}}},
	} {
		before := state()
		if r := a.send(admin, c.method, c.path, c.body); r.Status != 200 {
			t.Fatalf("%s: %d %s", c.path, r.Status, r.Raw)
		}
		once := state()
		if once[0] != before[0]+1 {
			t.Errorf("%s: the first press wrote %d rows in the log", c.path, once[0]-before[0])
		}
		if r := a.send(admin, c.method, c.path, c.body); r.Status != 200 {
			t.Fatalf("%s again: %d %s", c.path, r.Status, r.Raw)
		}
		if again := state(); again != once {
			t.Errorf("%s again: the log and the versions went from %v to %v", c.path, once, again)
		}
	}

	// A bulk edit that finds none left.
	before := state()
	r := a.send(admin, "POST", "/api/issues/bulk", map[string]any{"target": map[string]any{"ids": []int{999999}}, "set": map[string]any{"priority": "high"}})
	if r.Status != 200 || r.obj(t)["willChange"].(float64) != 0 || state() != before {
		t.Errorf("a bulk edit of nothing: %d %s, %v to %v", r.Status, r.Raw, before, state())
	}
}
