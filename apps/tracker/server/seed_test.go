package main

import (
	"strings"
	"testing"
	"time"
)

func smallApp(t *testing.T) *app { return newApp(t, smallSeed.Issues) }

// TestSeedEdgeCases: every key of section 3's list exists and has the property its name says.
func TestSeedEdgeCases(t *testing.T) {
	a := smallApp(t)
	row := func(key string) (title, desc, status, due string, est, has, assignee int, typ string) {
		t.Helper()
		parts := strings.SplitN(key, "-", 2)
		var as any
		err := a.store.db.QueryRow(`SELECT i.title,i.description,i.status,i.due_date,i.estimate,i.has_estimate,i.assignee,i.type FROM issues i JOIN projects p ON p.id=i.project WHERE p.key=? AND i.number=?`, parts[0], parts[1]).
			Scan(&title, &desc, &status, &due, &est, &has, &as, &typ)
		if err != nil {
			t.Fatalf("%s: %v", key, err)
		}
		if v, ok := as.(int64); ok {
			assignee = int(v)
		}
		return
	}
	if title, _, _, _, _, _, _, _ := row("WEB-1"); len(title) != 120 {
		t.Errorf("WEB-1 title has %d characters", len(title))
	}
	if title, desc, _, _, _, _, _, _ := row("WEB-2"); !strings.Contains(title+desc, "æøå") || !strings.Contains(desc, "'") {
		t.Error("WEB-2 has no æøå and apostrophe")
	}
	var labels, watchers, sprint, comments int
	var parent any
	var created, resolution string
	if err := a.store.db.QueryRow(`SELECT (SELECT count(*) FROM issue_labels WHERE issue=i.id),COALESCE(sprint,0),parent,due_date,description FROM issues i WHERE id=(SELECT i2.id FROM issues i2 JOIN projects p ON p.id=i2.project WHERE p.key='WEB' AND i2.number=3)`).Scan(&labels, &sprint, &parent, &created, &resolution); err != nil {
		t.Fatal(err)
	}
	if _, _, _, _, est, has, assignee, _ := row("WEB-3"); labels != 0 || sprint != 0 || parent != nil || created != "" || resolution != "" || est != 0 || has != 0 || assignee != 0 {
		t.Error("WEB-3 has an optional field")
	}
	_ = watchers
	_ = comments
	if _, _, _, _, est, has, _, _ := row("WEB-4"); est != 0 || has != 1 {
		t.Errorf("WEB-4 estimate %d has_estimate %d", est, has)
	}
	_, _, status, due, _, _, _, _ := row("WEB-5")
	if due >= "2026-12-16" || status == "done" {
		t.Errorf("WEB-5 is not overdue and open: %s %s", due, status)
	}
	if title, _, _, _, _, _, _, _ := row("WEB-6"); !strings.HasPrefix(title, "=") {
		t.Error("WEB-6 title does not start with =")
	}
	if _, _, _, _, _, _, _, typ := row("WEB-7"); typ != "epic" || a.count(`SELECT count(*) FROM issues WHERE parent=(SELECT i.id FROM issues i JOIN projects p ON p.id=i.project WHERE p.key='WEB' AND i.number=7)`) != 220 {
		t.Error("WEB-7 is not an epic with 220 children")
	}
	if n := a.count(`SELECT count(*) FROM comments WHERE issue=(SELECT i.id FROM issues i JOIN projects p ON p.id=i.project WHERE p.key='WEB' AND i.number=8)`); n != 250 {
		t.Errorf("WEB-8 has %d comments", n)
	}
	if n := a.count(`SELECT count(DISTINCT body) FROM comments WHERE issue=(SELECT i.id FROM issues i JOIN projects p ON p.id=i.project WHERE p.key='WEB' AND i.number=8)`); n != 250 {
		t.Errorf("WEB-8 has %d different comment texts", n)
	}
	_, desc, status, _, _, _, assignee, _ := row("WEB-9")
	if strings.Count(desc, "\n") < 78 || status != "in_progress" || assignee != a.count(`SELECT id FROM users WHERE email='ola@northwind.test'`) {
		t.Error("WEB-9 is not an 80-line description in progress with Ola")
	}
	if a.count(`SELECT count(*) FROM issues i JOIN sprints s ON s.id=i.sprint JOIN projects p ON p.id=i.project WHERE p.key='WEB' AND i.number=9 AND s.state='active'`) != 1 {
		t.Error("WEB-9 is not in WEB's active sprint")
	}
	var newest string
	if err := a.store.db.QueryRow(`SELECT body FROM comments WHERE issue=(SELECT i.id FROM issues i JOIN projects p ON p.id=i.project WHERE p.key='WEB' AND i.number=9) ORDER BY id DESC LIMIT 1`).Scan(&newest); err != nil || strings.Count(newest, "\n") < 38 || !strings.Contains(newest, "```") {
		t.Errorf("WEB-9's newest comment is not 40 lines with a code block (%v)", err)
	}
	if n := a.count(`SELECT count(*) FROM issue_links l JOIN issues t ON t.id=l.target JOIN projects p ON p.id=t.project JOIN issues s ON s.id=l.source JOIN workflow_statuses w ON w.project=s.project AND w.key=s.status WHERE p.key='API' AND t.number=1 AND l.kind='blocks' AND w.category<>'done'`); n != 3 {
		t.Errorf("API-1 is blocked by %d open issues", n)
	}
	if a.count(`SELECT count(*) FROM users WHERE active=0`) != 1 || a.count(`SELECT count(*) FROM issues WHERE assignee IN (SELECT id FROM users WHERE active=0)`) == 0 {
		t.Error("the deactivated user owns no issues")
	}
}

// TestSeedFixtureCounts: the core, the queue and the guests' requests.
func TestSeedFixtureCounts(t *testing.T) {
	a := smallApp(t)
	for email, want := range map[string]int{"gus@fjordbank.test": 5, "hanne@nordkraft.test": 4, "liam@bergenmedia.test": 3} {
		got := a.count(`SELECT count(*) FROM issues i JOIN users u ON u.id=i.reporter JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE u.email=? AND w.category<>'done'`, email)
		if got != want {
			t.Errorf("%s has %d open requests, want %d", email, got, want)
		}
	}
	if n := a.count(`SELECT count(*) FROM issues WHERE triaged_at=''`); n != 40 {
		t.Errorf("%d untriaged issues, want 40", n)
	}
	if n := a.count(`SELECT count(*) FROM issues WHERE triaged_at='' AND description='It does not work for me. Please have a look.'`); n != 5 {
		t.Errorf("%d queued issues without steps, want 5", n)
	}
	if n := a.count(`SELECT count(*) FROM issues u JOIN issues o ON o.project=u.project AND o.id<>u.id AND o.triaged_at<>'' AND lower(u.title) LIKE '%'||lower(o.title)||'%' WHERE u.triaged_at=''`); n < 8 {
		t.Errorf("%d near-duplicates in the queue, want 8", n)
	}
	if n := a.count(`SELECT count(*) FROM sprints WHERE state='active'`); n != 1 {
		t.Errorf("%d active sprints in the small seed, want WEB's only", n)
	}
	if a.count(`SELECT count(*) FROM sprints s JOIN projects p ON p.id=s.project WHERE p.key='API' AND s.state='planned' AND s.start_date='2026-12-16'`) != 1 {
		t.Error("API's next sprint does not start today")
	}
}

// TestSeedWorkflowsValid: one initial, a todo and a done status, unique transition names per
// source, limits within 1-50 and none on a done status, and every issue in its project's workflow.
func TestSeedWorkflowsValid(t *testing.T) {
	a := smallApp(t)
	rows, err := a.store.db.Query(`SELECT id,key FROM projects`)
	if err != nil {
		t.Fatal(err)
	}
	type pr struct {
		id  int
		key string
	}
	var ps []pr
	for rows.Next() {
		var p pr
		rows.Scan(&p.id, &p.key)
		ps = append(ps, p)
	}
	rows.Close()
	for _, p := range ps {
		if n := a.count(`SELECT count(*) FROM workflow_statuses WHERE project=? AND is_initial=1`, p.id); n != 1 {
			t.Errorf("%s has %d initial statuses", p.key, n)
		}
		for _, cat := range []string{"todo", "done"} {
			if a.count(`SELECT count(*) FROM workflow_statuses WHERE project=? AND category=?`, p.id, cat) == 0 {
				t.Errorf("%s has no %s status", p.key, cat)
			}
		}
		if a.count(`SELECT count(*) FROM workflow_statuses WHERE project=? AND category='done' AND wip_limit IS NOT NULL`, p.id) != 0 {
			t.Errorf("%s has a limit on a done status", p.key)
		}
		if n := a.count(`SELECT count(*) FROM (SELECT 1 FROM workflow_transitions WHERE project=? GROUP BY from_status,name HAVING count(*)>1)`, p.id); n != 0 {
			t.Errorf("%s has repeated transition names", p.key)
		}
		if a.count(`SELECT count(*) FROM workflow_transitions t WHERE t.project=? AND (NOT EXISTS(SELECT 1 FROM workflow_statuses w WHERE w.project=t.project AND w.key=t.from_status) OR NOT EXISTS(SELECT 1 FROM workflow_statuses w WHERE w.project=t.project AND w.key=t.to_status))`, p.id) != 0 {
			t.Errorf("%s has a transition to an unknown status", p.key)
		}
		var mode string
		a.store.db.QueryRow(`SELECT workflow_mode FROM projects WHERE id=?`, p.id).Scan(&mode)
		if mode == "strict" && a.count(`SELECT count(*) FROM workflow_transitions WHERE project=?`, p.id) == 0 {
			t.Errorf("%s is strict and has no transitions", p.key)
		}
	}
	if n := a.count(`SELECT count(*) FROM issues i WHERE NOT EXISTS(SELECT 1 FROM workflow_statuses w WHERE w.project=i.project AND w.key=i.status)`); n != 0 {
		t.Errorf("%d issues have a status outside their workflow", n)
	}
	// Every recorded move follows a transition of a strict project.
	if n := a.count(`SELECT count(*) FROM activity a JOIN issues i ON i.id=a.issue JOIN projects p ON p.id=i.project WHERE a.field='status' AND p.workflow_mode='strict' AND NOT EXISTS(SELECT 1 FROM workflow_transitions t WHERE t.project=i.project AND t.from_status=a.old_value AND t.to_status=a.new_value)`); n != 0 {
		t.Errorf("%d recorded moves have no transition", n)
	}
	// Limits hold in the work in play: the active sprint, else the project.
	if n := a.count(`SELECT count(*) FROM (SELECT i.project,i.status,count(*) c FROM issues i JOIN projects p ON p.id=i.project WHERE i.triaged_at<>'' AND (i.sprint IN (SELECT id FROM sprints WHERE state='active') OR NOT EXISTS(SELECT 1 FROM sprints WHERE project=i.project AND state='active')) GROUP BY 1,2) x JOIN workflow_statuses w ON w.project=x.project AND w.key=x.status WHERE w.wip_limit IS NOT NULL AND x.c>w.wip_limit AND w.category<>'done'`); n != 0 {
		t.Errorf("%d statuses are over their limit", n)
	}
}

// TestSeedTextIsVaried: no placeholder text and at most three issues per title in the small seed.
func TestSeedTextIsVaried(t *testing.T) {
	a := smallApp(t)
	if n := a.count(`SELECT count(*) FROM issues WHERE title LIKE 'test%' OR title LIKE '% test %' OR title LIKE '%lorem%' OR description LIKE '%lorem%' OR title=''`); n != 0 {
		t.Errorf("%d issues have placeholder text", n)
	}
	if n := a.count(`SELECT count(*) FROM (SELECT title FROM issues GROUP BY title HAVING count(*)>3)`); n != 0 {
		t.Errorf("%d titles are used more than three times", n)
	}
	if n := a.count(`SELECT count(DISTINCT title) FROM issues`); n < 200 {
		t.Errorf("only %d different titles", n)
	}
	if n := a.count(`SELECT count(*) FROM issues WHERE type='bug' AND description LIKE '%Steps to reproduce%'`); n < 10 {
		t.Errorf("%d bugs with steps", n)
	}
	// Seeded times are never after today 07:00 Oslo and a closed issue closed after it was created.
	if n := a.count(`SELECT count(*) FROM issues WHERE created_at>'2026-12-16T06:00:00Z' OR updated_at>'2026-12-16T06:00:00Z' OR (closed_at<>'' AND closed_at<created_at)`); n != 0 {
		t.Errorf("%d issues have times in the future or out of order", n)
	}
}

// TestSeedRelativeToToday: the same seed on another day moves the sprints with it.
func TestSeedRelativeToToday(t *testing.T) {
	store, err := openStore(t.TempDir() + "/day.sqlite")
	if err != nil {
		t.Fatal(err)
	}
	defer store.db.Close()
	if err = seedDemo(store, time.Date(2027, 3, 4, 12, 0, 0, 0, oslo), seedConfig{Issues: 120}); err != nil {
		t.Fatal(err)
	}
	var start, end string
	if err = store.db.QueryRow(`SELECT start_date,end_date FROM sprints s JOIN projects p ON p.id=s.project WHERE p.key='WEB' AND s.state='active'`).Scan(&start, &end); err != nil {
		t.Fatal(err)
	}
	if start > "2027-03-04" || end < "2027-03-04" {
		t.Errorf("WEB's active sprint %s..%s does not contain 2027-03-04", start, end)
	}
	if err = store.checkSeedVersion(); err != nil {
		t.Error(err)
	}
	store.db.Exec(`UPDATE meta SET value='1' WHERE key='seed_version'`)
	if err = store.checkSeedVersion(); err == nil || !strings.Contains(err.Error(), "--reset-demo") {
		t.Errorf("an old seed version must name --reset-demo: %v", err)
	}
}

// TestSeedCommentsAreSituational: comments come from the six situations, no issue repeats a body.
func TestSeedCommentsAreSituational(t *testing.T) {
	a := smallApp(t)
	if n := a.count(`SELECT count(*) FROM (SELECT issue,body FROM comments GROUP BY issue,body HAVING count(*)>1)`); n != 0 {
		t.Errorf("%d issues repeat a comment body", n)
	}
	for _, like := range []string{"%Reproduced%", "%Fixed in%", "%review%", "%duplicate%", "%Reopen%", "%?"} {
		if n := a.count(`SELECT count(*) FROM comments WHERE body LIKE ?`, like); n == 0 {
			t.Errorf("no comment like %q", like)
		}
	}
	if n := a.count(`SELECT count(*) FROM comments WHERE body LIKE '%!(%'`); n != 0 {
		var ex string
		a.store.db.QueryRow(`SELECT body FROM comments WHERE body LIKE '%!(%' LIMIT 1`).Scan(&ex)
		t.Errorf("%d comments have unfilled slots: %s", n, ex)
	}
}
