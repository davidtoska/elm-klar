package main

import (
	"fmt"
	"strings"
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
	// What the project holds when it is archived: a comment, a file, a relation, a bulk change that could
	// still be undone, an issue in the trash, one that waits for triage, a planned sprint and a release.
	ids := []int64{}
	rows, err := a.store.db.Query(`SELECT i.id FROM issues i WHERE project=2 AND deleted_at='' AND type='task' AND NOT EXISTS(SELECT 1 FROM issues c WHERE c.parent=i.id) ORDER BY id LIMIT 5`)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			t.Fatal(err)
		}
		ids = append(ids, id)
	}
	rows.Close()
	issue, waiting, trashed, other, bulk := ids[0], ids[1], ids[2], ids[3], ids[4]
	made := func(r reply, status int) int64 {
		t.Helper()
		expect(t, r, status)
		return int64(r.obj(t)["id"].(float64))
	}
	comment := made(a.send(admin, "POST", fmt.Sprintf("/api/issues/%d/comments", issue), map[string]any{"body": "Before"}), 201)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/issues/%d/links", issue), map[string]any{"kind": "relates", "target": fmt.Sprint(other)}), 201)
	link := a.count(`SELECT max(id) FROM issue_links`)
	expect(t, a.send(admin, "DELETE", fmt.Sprintf("/api/issues/%d", trashed), nil), 204)
	if _, err = a.store.db.Exec(`UPDATE issues SET priority=1 WHERE id=?`, bulk); err != nil {
		t.Fatal(err)
	}
	undo := a.send(admin, "POST", "/api/issues/bulk", map[string]any{"target": map[string]any{"ids": []int64{bulk}}, "set": map[string]any{"priority": "urgent"}})
	expect(t, undo, 200)
	operation := int64(undo.obj(t)["operationId"].(float64))
	sprint := made(a.send(admin, "POST", "/api/sprints", map[string]any{"projectId": 2, "name": "Late sprint", "startDate": "2027-03-01", "endDate": "2027-03-14"}), 201)
	release := made(a.send(admin, "POST", "/api/releases", map[string]any{"projectId": 2, "name": "9.9"}), 201)
	if _, err = a.store.db.Exec(`UPDATE issues SET triaged_at='' WHERE id=?`, waiting); err != nil {
		t.Fatal(err)
	}
	expect(t, a.send(admin, "PUT", "/api/projects/API", map[string]any{"archived": true}), 200)
	version := a.count(`SELECT version FROM issues WHERE id=?`, issue)
	state := func() string {
		var s string
		if err := a.store.db.QueryRow(`SELECT (SELECT group_concat(id||':'||version||':'||title||':'||rank||':'||deleted_at||':'||triaged_at||':'||comment_count) FROM issues WHERE project=2)
 ||(SELECT group_concat(id||':'||version||':'||state||':'||capacity) FROM sprints WHERE project=2)||(SELECT group_concat(id||':'||version||':'||state) FROM releases WHERE project=2)
 ||(SELECT group_concat(id||':'||version||':'||body||':'||deleted_at) FROM comments)||(SELECT count(*) FROM issue_links)`).Scan(&s); err != nil {
			t.Fatal(err)
		}
		return s
	}
	before := state()
	at := func(format string, id int64) string { return fmt.Sprintf(format, id) }
	for _, c := range []struct {
		method, path string
		body         any
	}{
		{"POST", "/api/issues", map[string]any{"projectId": 2, "title": "New in archived"}},
		{"PATCH", fmt.Sprintf("/api/issues/%d", issue), map[string]any{"set": map[string]any{"title": "Changed"}, "version": 1}},
		{"PUT", at("/api/issues/%d", issue), map[string]any{"title": "Changed", "version": version}},
		{"DELETE", at("/api/issues/%d", issue), nil},
		{"POST", at("/api/issues/%d/restore", trashed), nil},
		{"DELETE", at("/api/trash/%d", trashed), nil},
		{"POST", at("/api/issues/%d/comments", issue), map[string]any{"body": "After"}},
		{"PUT", at("/api/comments/%d", comment), map[string]any{"body": "After", "version": 1}},
		{"DELETE", at("/api/comments/%d", comment), nil},
		{"POST", at("/api/issues/%d/links", issue), map[string]any{"kind": "relates", "target": fmt.Sprint(bulk)}},
		{"DELETE", at("/api/issues/%d/links/", issue) + fmt.Sprint(link), nil},
		{"POST", at("/api/issues/%d/triage", waiting), map[string]any{"action": "accept"}},
		{"POST", at("/api/issues/%d/rank", issue), map[string]any{"before": other}},
		{"POST", "/api/board/move", map[string]any{"issue": issue, "version": version, "status": "done"}},
		{"PUT", at("/api/sprints/%d", sprint), map[string]any{"name": "Later", "version": 1}},
		{"PUT", at("/api/sprints/%d/capacity", sprint), map[string]any{"members": []any{}}},
		{"POST", at("/api/sprints/%d/start", sprint), map[string]any{}},
		{"POST", at("/api/sprints/%d/close", sprint), map[string]any{}},
		{"PUT", at("/api/releases/%d", release), map[string]any{"name": "9.8", "version": 1}},
		{"POST", at("/api/releases/%d/release", release), map[string]any{"version": 1}},
		{"POST", "/api/releases", map[string]any{"projectId": 2, "name": "10"}},
		{"PUT", "/api/projects/API/members", map[string]any{"userIds": []int64{}}},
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
	// Undo of a bulk change skips the issue and says why, as the bulk change itself does.
	undone := a.send(admin, "POST", at("/api/bulk/%d/undo", operation), nil)
	expect(t, undone, 200)
	if undone.obj(t)["undone"].(float64) != 0 || !strings.Contains(string(undone.Raw), "projectArchived") {
		t.Fatalf("undo: %s", undone.Raw)
	}
	if after := state(); after != before {
		t.Fatalf("the archived project changed:\n%s\n%s", before, after)
	}
	// The client reads from each row that nothing can be changed.
	for _, path := range []string{at("/api/issues/%d", issue), at("/api/sprints/%d", sprint), at("/api/releases/%d", release)} {
		if a.get(admin, path).obj(t)["archived"] != true {
			t.Fatalf("%s does not say archived", path)
		}
	}
	for _, path := range []string{"/api/issues?project=API&pageSize=1", "/api/trash?project=API&pageSize=1"} {
		if r := a.get(admin, path); !strings.Contains(string(r.Raw), `"archived":true`) {
			t.Fatalf("%s: %s", path, r.Raw)
		}
	}
	if q := a.get(admin, "/api/triage"); strings.Contains(string(q.Raw), `"projectKey":"API"`) {
		t.Fatalf("an archived project waits for triage: %s", q.Raw)
	}
	// Watching is the person's own.
	expect(t, a.send(admin, "PUT", at("/api/issues/%d/watch", issue), nil), 200)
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
