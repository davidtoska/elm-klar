package main

import (
	"database/sql"
	"fmt"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

// oldDatabase builds a database at migration 6 with a few old rows and opens it, so migrations 7-10 run on it.
func oldDatabase(t *testing.T) *Store {
	t.Helper()
	path := filepath.Join(t.TempDir(), "old.sqlite")
	db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(path)+"?_pragma=foreign_keys(1)")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = db.Exec(`CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)`); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 6; i++ {
		if _, err = db.Exec(migrations[i].SQL); err != nil {
			t.Fatalf("migration %d: %v", i+1, err)
		}
		if _, err = db.Exec(`INSERT INTO schema_migrations VALUES(?,?)`, i+1, "2026-01-01T00:00:00Z"); err != nil {
			t.Fatal(err)
		}
	}
	for _, q := range []string{
		`INSERT INTO workspaces VALUES(1,'Old Co')`,
		`INSERT INTO users(workspace,email,name,role) VALUES(1,'lead@x.test','Lise','lead'),(1,'dev@x.test','Dag','member')`,
		`INSERT INTO projects(workspace,key,name,lead,created_at) VALUES(1,'OLD','Old project',1,'2026-01-01T00:00:00Z'),(1,'TWO','Second',2,'2026-01-01T00:00:00Z')`,
		`INSERT INTO project_members VALUES(1,2)`,
		`INSERT INTO workflow_statuses VALUES(1,'todo','To do','todo',0),(1,'doing','Doing','doing',1),(1,'done','Done','done',2),(2,'open','Open','todo',0),(2,'closed','Closed','done',1)`,
		`INSERT INTO issues(project,number,type,title,status,priority,estimate,reporter,created_at,updated_at) VALUES
			(1,1,'task','Estimated','todo',2,3,1,'2026-02-01T10:00:00Z','2026-02-02T10:00:00Z'),
			(1,2,'bug','Zero points','doing',2,0,2,'2026-02-03T10:00:00Z','2026-02-03T10:00:00Z'),
			(1,3,'story','Finished','done',3,5,2,'2026-02-04T10:00:00Z','2026-02-09T10:00:00Z'),
			(2,1,'task','Other','open',1,1,2,'2026-02-05T10:00:00Z','2026-02-05T10:00:00Z')`,
		`INSERT INTO comments(issue,author,body,created_at) VALUES(1,1,'One','2026-02-01T11:00:00Z'),(1,2,'Two','2026-02-01T12:00:00Z')`,
		`INSERT INTO saved_views(user,project,name,filters,shared,created_at) VALUES(1,NULL,'Mine','{"open":"1"}',0,'2026-02-01T11:00:00Z')`,
	} {
		if _, err = db.Exec(q); err != nil {
			t.Fatalf("%s: %v", q, err)
		}
	}
	db.Close()
	store, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.db.Close() })
	return store
}

func TestMigrationsBackfill(t *testing.T) {
	store := oldDatabase(t)
	one := func(q string, args ...any) int {
		var n int
		if err := store.db.QueryRow(q, args...).Scan(&n); err != nil {
			t.Fatalf("%s: %v", q, err)
		}
		return n
	}
	if store.schemaVersion() != len(migrations) || len(migrations) < 10 {
		t.Fatalf("schema %d of %d", store.schemaVersion(), len(migrations))
	}
	for project := 1; project <= 2; project++ {
		if n := one(`SELECT count(*) FROM workflow_statuses WHERE project=? AND is_initial=1`, project); n != 1 {
			t.Errorf("project %d has %d initial statuses", project, n)
		}
	}
	if one(`SELECT is_initial FROM workflow_statuses WHERE project=1 AND key='todo'`) != 1 {
		t.Error("the lowest position is the initial status")
	}
	if one(`SELECT is_lead FROM project_members WHERE project=1 AND user=1`) != 1 || one(`SELECT is_lead FROM project_members WHERE project=1 AND user=2`) != 0 {
		t.Error("is_lead follows projects.lead, and the lead is a member")
	}
	if one(`SELECT count(*) FROM issues WHERE rank<>id*1024`) != 0 {
		t.Error("rank = id * 1024")
	}
	if one(`SELECT count(*) FROM issues WHERE triaged_at=''`) != 0 {
		t.Error("no issue is untriaged after the backfill")
	}
	if one(`SELECT has_estimate FROM issues WHERE project=1 AND number=1`) != 1 || one(`SELECT has_estimate FROM issues WHERE project=1 AND number=2`) != 0 {
		t.Error("has_estimate is estimate > 0")
	}
	if one(`SELECT count(*) FROM issues WHERE project=1 AND number=3 AND resolution='done' AND closed_at='2026-02-09T10:00:00Z'`) != 1 || one(`SELECT count(*) FROM issues WHERE closed_at<>''`) != 1 {
		t.Error("only the done issue is closed, with its resolution")
	}
	if one(`SELECT comment_count FROM issues WHERE project=1 AND number=1`) != 2 {
		t.Error("comment_count is backfilled")
	}
	if one(`SELECT count(*) FROM saved_views WHERE json='{"open":"1"}'`) != 1 {
		t.Error("the saved view's filters became json")
	}
	// The default issue list reads the partial index.
	rows, err := store.db.Query(`EXPLAIN QUERY PLAN SELECT i.id FROM issues i WHERE i.deleted_at = '' ORDER BY i.updated_at DESC, i.id DESC LIMIT 50`)
	if err != nil {
		t.Fatal(err)
	}
	plan := ""
	for rows.Next() {
		var a, b, c int
		var detail string
		if err = rows.Scan(&a, &b, &c, &detail); err != nil {
			t.Fatal(err)
		}
		plan += detail + "\n"
	}
	rows.Close()
	if !strings.Contains(plan, "issues_updated_live") {
		t.Errorf("the default issue list does not use issues_updated_live:\n%s", plan)
	}
	// The table list of the migrated database, for the report.
	names, _ := store.db.Query(`SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name`)
	var list []string
	for names.Next() {
		var n string
		_ = names.Scan(&n)
		list = append(list, n)
	}
	names.Close()
	t.Logf("tables after migration %d: %s", store.schemaVersion(), strings.Join(list, ", "))
	for _, want := range []string{"releases", "workflow_transitions", "issue_links", "watchers", "sprint_issues", "sprint_days", "project_days", "sprint_capacity", "notifications", "notification_settings", "bulk_ops"} {
		if !strings.Contains(strings.Join(list, ","), want) {
			t.Errorf("table %s is missing", want)
		}
	}
}

func TestPrivateProjectIsInvisible(t *testing.T) {
	a := newApp(t, 300)
	lab := a.count(`SELECT id FROM projects WHERE key='LAB'`)
	if a.count(`SELECT count(*) FROM projects WHERE key='LAB' AND visibility='private'`) != 1 {
		t.Fatal("LAB is private in the seed")
	}
	issue := a.count(`SELECT id FROM issues WHERE project=? LIMIT 1`, lab)
	// LAB is a Simple project without sprints in the seed: give it one for the walk.
	if _, err := a.store.db.Exec(`INSERT INTO sprints(project,name,state,start_date,end_date,created_at) VALUES(?,'LAB Sprint 1','planned','2027-01-04','2027-01-17','2026-12-01T00:00:00Z')`, lab); err != nil {
		t.Fatal(err)
	}
	sprint := a.count(`SELECT id FROM sprints WHERE project=? LIMIT 1`, lab)
	vera, tora := a.viewer(), a.login("tora@northwind.test", "tracker-lead-2")
	made, err := a.store.db.Exec(`INSERT INTO releases(project,name) VALUES(?,'lab 1.0')`, lab)
	if err != nil {
		t.Fatal(err)
	}
	release, _ := made.LastInsertId()
	if made, err = a.store.db.Exec(`INSERT INTO attachments(issue,name,mime,size,bytes,created_by,created_at) VALUES(?,'LAB-plan.txt','text/plain',5,'LAB-1',1,'2026-12-01T00:00:00Z')`, issue); err != nil {
		t.Fatal(err)
	}
	attachment, _ := made.LastInsertId()
	replace := func(pattern string) (string, bool) {
		id := func(name string, v int) string { return strings.Replace(pattern, "{"+name+"}", strconv.Itoa(v), 1) }
		switch {
		case strings.Contains(pattern, "/projects/{id}"):
			return id("id", lab), true
		case strings.Contains(pattern, "/sprints/{id}"), strings.Contains(pattern, "/print/sprint/{id}"):
			return id("id", sprint), true
		case strings.Contains(pattern, "/releases/{id}"), strings.Contains(pattern, "/print/release/{id}"):
			return id("id", int(release)), true
		case strings.Contains(pattern, "/attachments/{id}"):
			return id("id", int(attachment)), true
		case strings.Contains(pattern, "/issues/{id}"):
			return id("id", issue), true
		case strings.Contains(pattern, "{tile}"):
			return strings.Replace(pattern, "{tile}", "untriaged", 1), false
		case strings.Contains(pattern, "{key}"):
			return strings.Replace(pattern, "{key}", "LAB-1", 1), true
		}
		return pattern, false
	}
	leaks := func(raw []byte) bool {
		s := string(raw)
		return strings.Contains(s, `"LAB"`) || strings.Contains(s, "LAB-") || strings.Contains(s, "Research Lab")
	}
	walked := 0
	for _, rt := range a.srv().app.Routes() {
		if rt.Kind != "read" {
			continue
		}
		path, byID := replace(rt.Pattern)
		if strings.Contains(path, "{") {
			t.Errorf("route %s has a parameter the test does not fill", rt.Pattern)
			continue
		}
		for _, query := range []string{"", "?project=LAB", "?q=LAB"} {
			if byID && query != "" {
				continue
			}
			r := a.get(vera, path+query)
			walked++
			switch {
			case byID && r.Status != 404 && r.Status != 403:
				t.Errorf("GET %s as a non-member: %d, want 404", path, r.Status)
			case r.Status == 200 && leaks(r.Raw):
				t.Errorf("GET %s%s as a non-member leaks LAB: %.200s", path, query, r.Raw)
			}
		}
	}
	if walked < 20 {
		t.Fatalf("only %d requests walked", walked)
	}
	// A member and an admin do see it.
	expect(t, a.get(tora, fmt.Sprintf("/api/projects/%d", lab)), 200)
	expect(t, a.get(a.admin(), fmt.Sprintf("/api/issues/%d", issue)), 200)
	expect(t, a.get(tora, fmt.Sprintf("/api/issues/%d", issue)), 200)
}

func TestGuestSeesOnlyOwnRequests(t *testing.T) {
	a := newApp(t, 600)
	gus := a.login("gus@fjordbank.test", "tracker-guest-1")
	var hanneID int
	var hanneKey string
	hanne := a.count(`SELECT id FROM users WHERE email='hanne@nordkraft.test'`)
	if err := a.store.db.QueryRow(`SELECT i.id,p.key||'-'||i.number FROM issues i JOIN projects p ON p.id=i.project WHERE p.key='SUP' AND i.reporter=? LIMIT 1`, hanne).Scan(&hanneID, &hanneKey); err != nil {
		t.Fatalf("Hanne has no request: %v", err)
	}
	mine := a.count(`SELECT count(*) FROM issues i JOIN users u ON u.id=i.reporter WHERE u.email='gus@fjordbank.test'`)
	var list issueList
	r := a.get(gus, "/api/issues?pageSize=200")
	expect(t, r, 200)
	r.into(t, &list)
	if list.Total != mine || mine == 0 {
		t.Fatalf("Gus sees %d issues, he reported %d", list.Total, mine)
	}
	for _, it := range list.Items {
		if it.ProjectKey != "SUP" {
			t.Errorf("Gus sees %s", it.Key)
		}
	}
	expect(t, a.get(gus, fmt.Sprintf("/api/issues/%d", hanneID)), 404)
	expect(t, a.get(gus, "/api/issue-keys/"+hanneKey), 404)
	expect(t, a.get(gus, fmt.Sprintf("/api/issues/%d/comments", hanneID)), 404)
	expect(t, a.get(gus, fmt.Sprintf("/api/issues/%d/activity", hanneID)), 404)
	if s := a.get(gus, "/api/search?q="+hanneKey); strings.Contains(string(s.Raw), `"key":"`+hanneKey+`"`) {
		t.Errorf("search shows Hanne's request: %.200s", s.Raw)
	}
	if s := a.get(gus, "/api/projects"); strings.Contains(string(s.Raw), `"key":"WEB"`) || !strings.Contains(string(s.Raw), `"key":"SUP"`) {
		t.Errorf("a guest sees the projects they are a member of: %.200s", s.Raw)
	}
	own := a.count(`SELECT i.id FROM issues i JOIN users u ON u.id=i.reporter WHERE u.email='gus@fjordbank.test' LIMIT 1`)
	expect(t, a.get(gus, fmt.Sprintf("/api/issues/%d", own)), 200)
	expect(t, a.get(gus, fmt.Sprintf("/api/issues/%d/comments", own)), 200)
	// The deactivated person of the seed keeps the issues they own and cannot sign in.
	if a.count(`SELECT count(*) FROM users WHERE active=0`) != 1 {
		t.Error("one user is deactivated in the seed")
	}
}
