package main

import (
	"fmt"
	"testing"
)

func TestProjectHealth(t *testing.T) {
	a := newApp(t, 300)
	var list struct {
		Items []ProjectRow `json:"items"`
	}
	a.get(a.admin(), "/api/projects?archived=1").into(t, &list)
	kinds := map[string]int{}
	for _, p := range list.Items {
		if p.Health != "onTrack" && p.Health != "atRisk" && p.Health != "offTrack" {
			t.Fatalf("%s has health %q", p.Key, p.Health)
		}
		kinds[p.Health]++
	}
	if len(kinds) < 2 {
		t.Fatalf("the seed should show at least two kinds of health, got %v", kinds)
	}
	// An overdue open epic turns a project off track.
	if _, err := a.store.db.Exec(`INSERT INTO issues(project,number,type,title,status,priority,reporter,due_date,created_at,updated_at) VALUES(2,9001,'epic','Late epic','todo',2,1,'2020-01-01','2026-01-01T00:00:00Z','2026-01-01T00:00:00Z')`); err != nil {
		t.Fatal(err)
	}
	var d ProjectDetail
	r0 := a.get(a.admin(), "/api/projects/API")
	r0.into(t, &d)
	if d.Health != "offTrack" {
		t.Fatalf("API with an overdue epic is %q", d.Health)
	}
}

func TestProjectOverviewNumbers(t *testing.T) {
	a := newApp(t, 300)
	r := a.get(a.admin(), "/api/projects/WEB/overview")
	expect(t, r, 200)
	var o struct {
		Numbers map[string]int `json:"numbers"`
		Series  []OverviewDay  `json:"series"`
	}
	r.into(t, &o)
	open := a.count(`SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.project=1 AND i.deleted_at='' AND w.category<>'done'`)
	if o.Numbers["open"] != open {
		t.Fatalf("open %d, want %d", o.Numbers["open"], open)
	}
	if len(o.Series) != 30 {
		t.Fatalf("series has %d days", len(o.Series))
	}
	created := 0
	for _, d := range o.Series {
		created += d.Created
	}
	if want := a.count(`SELECT count(*) FROM issues WHERE project=1 AND deleted_at='' AND substr(created_at,1,10)>=?`, o.Series[0].Date); created != want {
		t.Fatalf("created %d, want %d", created, want)
	}
	expect(t, a.get(a.admin(), "/api/projects/1/overview"), 200)
	expect(t, a.get(a.admin(), "/api/projects/NOPE/overview"), 404)
	expect(t, a.get(a.admin(), "/api/projects/WEB/activity?pageSize=5"), 200)
}

func TestMembersRules(t *testing.T) {
	a := newApp(t, 300)
	admin := a.admin()
	var d ProjectDetail
	a.get(admin, "/api/projects/WEB").into(t, &d)
	ids := []int64{}
	for _, m := range d.Members {
		ids = append(ids, m.ID)
	}
	// The lead must stay.
	without := []int64{}
	for _, id := range ids {
		if d.LeadID == nil || id != *d.LeadID {
			without = append(without, id)
		}
	}
	expect(t, a.send(admin, "PUT", "/api/projects/WEB/members", map[string]any{"userIds": without}), 422)
	// A member with open issues cannot go without unassign.
	var victim int64
	for _, id := range without {
		if a.count(`SELECT count(*) FROM issues i LEFT JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.project=1 AND i.assignee=? AND i.deleted_at='' AND COALESCE(w.category,'todo')<>'done'`, id) > 0 {
			victim = id
			break
		}
	}
	if victim == 0 {
		t.Fatal("the seed has no member of WEB with open issues")
	}
	rest := []int64{}
	for _, id := range ids {
		if id != victim {
			rest = append(rest, id)
		}
	}
	r := a.send(admin, "PUT", "/api/projects/WEB/members", map[string]any{"userIds": rest})
	expect(t, r, 409)
	if r.obj(t)["code"] != "memberHasIssues" {
		t.Fatalf("code: %s", r.Raw)
	}
	expect(t, a.send(admin, "PUT", "/api/projects/WEB/members", map[string]any{"userIds": rest, "unassign": true}), 200)
	if n := a.count(`SELECT count(*) FROM issues WHERE project=1 AND assignee=? AND deleted_at=''`, victim); n != 0 {
		t.Fatalf("%d issues still assigned to the removed member", n)
	}
}

func TestArchivedProjectIsReadOnly(t *testing.T) {
	a := newApp(t, 300)
	admin := a.admin()
	// An active sprint blocks archiving.
	if a.count(`SELECT count(*) FROM sprints WHERE project=2 AND state='active'`) > 0 {
		expect(t, a.send(admin, "PUT", "/api/projects/API", map[string]any{"archived": true}), 409)
		if _, err := a.store.db.Exec(`UPDATE sprints SET state='closed' WHERE project=2 AND state='active'`); err != nil {
			t.Fatal(err)
		}
	}
	expect(t, a.send(admin, "PUT", "/api/projects/API", map[string]any{"archived": true}), 200)
	issue := a.count(`SELECT id FROM issues WHERE project=2 AND deleted_at='' LIMIT 1`)
	for _, c := range []struct {
		method, path string
		body         any
	}{
		{"POST", "/api/issues", map[string]any{"projectId": 2, "title": "New in archived"}},
		{"PATCH", fmt.Sprintf("/api/issues/%d", issue), map[string]any{"set": map[string]any{"title": "Changed"}, "version": 1}},
		{"POST", "/api/sprints", map[string]any{"projectId": 2, "name": "S", "startDate": "2027-03-01", "endDate": "2027-03-14"}},
		{"PUT", "/api/projects/API/workflow", map[string]any{"statuses": []any{}}},
		{"POST", "/api/projects/API/labels", map[string]any{"name": "late", "color": "#112233"}},
		{"PUT", "/api/projects/API", map[string]any{"description": "late"}},
	} {
		r := a.send(admin, c.method, c.path, c.body)
		expect(t, r, 409)
		if r.obj(t)["code"] != "projectArchived" {
			t.Fatalf("%s %s: %s", c.method, c.path, r.Raw)
		}
	}
	// Unarchiving is allowed and opens the project again.
	expect(t, a.send(admin, "PUT", "/api/projects/API", map[string]any{"archived": false}), 200)
	expect(t, a.send(admin, "POST", "/api/issues", map[string]any{"projectId": 2, "title": "Back again"}), 201)
}

func TestDeactivatedNotAssignable(t *testing.T) {
	a := newApp(t, 300)
	admin := a.admin()
	gone := a.count(`SELECT id FROM users WHERE active=0 LIMIT 1`)
	if gone == 0 {
		t.Fatal("the seed has a deactivated user")
	}
	var users struct {
		Items []UserRow `json:"items"`
	}
	a.get(admin, "/api/users").into(t, &users)
	for _, u := range users.Items {
		if u.ID == int64(gone) {
			t.Fatal("a deactivated user is in the picker")
		}
	}
	issue := a.count(`SELECT id FROM issues WHERE project=1 AND deleted_at='' LIMIT 1`)
	r := a.send(admin, "PATCH", fmt.Sprintf("/api/issues/%d", issue), map[string]any{"set": map[string]any{"assigneeId": gone}, "version": a.count(`SELECT version FROM issues WHERE id=?`, issue)})
	expect(t, r, 422)
}

func TestLabelRenameAndDeleteInUse(t *testing.T) {
	a := newApp(t, 300)
	admin := a.admin()
	var l LabelRow
	expect(t, a.send(admin, "POST", "/api/projects/WEB/labels", map[string]any{"name": "temp-one", "color": "#112233"}), 201)
	a.get(admin, "/api/labels?project=WEB").into(t, &struct{}{})
	id := a.count(`SELECT id FROM labels WHERE project=1 AND name='temp-one'`)
	r := a.send(admin, "PATCH", fmt.Sprintf("/api/labels/%d", id), map[string]any{"name": "temp-two"})
	expect(t, r, 200)
	r.into(t, &l)
	if l.Name != "temp-two" {
		t.Fatalf("renamed to %q", l.Name)
	}
	other := a.count(`SELECT id FROM labels WHERE project=1 AND name<>'temp-two' LIMIT 1`)
	expect(t, a.send(admin, "PATCH", fmt.Sprintf("/api/labels/%d", id), map[string]any{"name": a.labelName(other)}), 422)
	// A label on issues is not deleted without force.
	used := a.count(`SELECT label FROM issue_labels il JOIN labels l ON l.id=il.label WHERE l.project=1 GROUP BY label LIMIT 1`)
	if used == 0 {
		t.Fatal("the seed has a label in use in WEB")
	}
	r = a.send(admin, "DELETE", fmt.Sprintf("/api/labels/%d", used), nil)
	expect(t, r, 409)
	expect(t, a.send(admin, "DELETE", fmt.Sprintf("/api/labels/%d?force=1", used), nil), 204)
	expect(t, a.send(admin, "DELETE", fmt.Sprintf("/api/labels/%d", id), nil), 204)
}

func (a *app) labelName(id int) string {
	var n string
	_ = a.store.db.QueryRow(`SELECT name FROM labels WHERE id=?`, id).Scan(&n)
	return n
}
