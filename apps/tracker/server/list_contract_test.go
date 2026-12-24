package main

import (
	"fmt"
	"regexp"
	"strings"
	"testing"
	"time"
)

const filterFrom = `issues i JOIN projects p ON p.id=i.project LEFT JOIN workflow_statuses ws ON ws.project=i.project AND ws.key=i.status WHERE i.deleted_at=''`

// filterCase is one filter of plan section 6 with an independent SQL statement for what it must match.
type filterCase struct {
	name, query, cond string
	mayBeEmpty        bool
}

func (a *app) oneString(query string) string {
	a.t.Helper()
	var s string
	if err := a.store.db.QueryRow(query).Scan(&s); err != nil {
		a.t.Fatalf("%s: %v", query, err)
	}
	return s
}

func filterCases(a *app) []filterCase {
	today := osloDate(time.Now())
	status := a.oneString(`SELECT key FROM workflow_statuses WHERE project=(SELECT id FROM projects WHERE key='WEB') AND category='doing' ORDER BY position LIMIT 1`)
	label := a.oneString(`SELECT l.name FROM labels l JOIN issue_labels il ON il.label=l.id GROUP BY l.name ORDER BY count(*) DESC LIMIT 1`)
	epic := a.oneString(`SELECT p.key||'-'||x.number FROM issues x JOIN projects p ON p.id=x.project WHERE x.type='epic' AND EXISTS(SELECT 1 FROM issues c WHERE c.parent=x.id) ORDER BY x.id LIMIT 1`)
	mid := a.oneString(`SELECT substr(updated_at,1,10) FROM issues ORDER BY updated_at LIMIT 1 OFFSET (SELECT count(*)/2 FROM issues)`)
	due := a.oneString(`SELECT due_date FROM issues WHERE due_date<>'' ORDER BY due_date LIMIT 1 OFFSET (SELECT count(*)/2 FROM issues WHERE due_date<>'')`)
	created := a.oneString(`SELECT substr(created_at,1,10) FROM issues ORDER BY created_at LIMIT 1 OFFSET (SELECT count(*)/2 FROM issues)`)
	word := a.oneString(`SELECT title FROM issues WHERE title LIKE '% %' ORDER BY id LIMIT 1`)
	word = strings.Fields(word)[0]
	done := `COALESCE(ws.category,'todo')='done'`
	blocked := `EXISTS(SELECT 1 FROM issue_links k JOIN issues b ON b.id=k.source LEFT JOIN workflow_statuses bs ON bs.project=b.project AND bs.key=b.status WHERE k.kind='blocks' AND k.target=i.id AND b.deleted_at='' AND COALESCE(bs.category,'todo')<>'done')`
	ada := a.oneString(`SELECT id FROM users WHERE email='ada@northwind.test'`)
	return []filterCase{
		{name: "project", query: "project=WEB", cond: "p.key='WEB'"},
		{name: "projects", query: "project=WEB,API", cond: "p.key IN ('WEB','API')"},
		{name: "status", query: "project=WEB&status=" + status, cond: "p.key='WEB' AND i.status='" + status + "'"},
		{name: "statusNot", query: "project=WEB&statusNot=" + status, cond: "p.key='WEB' AND i.status<>'" + status + "'"},
		{name: "category done", query: "category=done", cond: done},
		{name: "category open", query: "category=open", cond: "NOT (" + done + ")"},
		{name: "category doing", query: "category=doing", cond: "ws.category='doing'"},
		{name: "category todo", query: "category=todo", cond: "COALESCE(ws.category,'todo')='todo'"},
		{name: "type", query: "type=bug", cond: "i.type='bug'"},
		{name: "typeNot", query: "typeNot=epic,task", cond: "i.type NOT IN ('epic','task')"},
		{name: "priority", query: "priority=urgent,high", cond: "i.priority IN (4,3)"},
		{name: "priorityNot", query: "priorityNot=low,medium", cond: "i.priority NOT IN (1,2)"},
		{name: "assignee none", query: "assignee=none", cond: "i.assignee IS NULL"},
		{name: "assignee ids", query: "assignee=2,3", cond: "i.assignee IN (2,3)"},
		{name: "assignee me", query: "assignee=me", cond: "i.assignee=" + ada},
		{name: "assignee ids and none", query: "assignee=2,none", cond: "(i.assignee=2 OR i.assignee IS NULL)"},
		{name: "assigneeNot", query: "assigneeNot=2", cond: "(i.assignee IS NULL OR i.assignee<>2)"},
		{name: "assigneeNot none", query: "assigneeNot=none", cond: "i.assignee IS NOT NULL"},
		{name: "reporter", query: "reporter=2", cond: "i.reporter=2"},
		{name: "reporter me", query: "reporter=me", cond: "i.reporter=" + ada, mayBeEmpty: true},
		{name: "sprint active", query: "sprint=active", cond: "i.sprint IN (SELECT id FROM sprints WHERE state='active')"},
		{name: "sprint none", query: "sprint=none", cond: "i.sprint IS NULL"},
		{name: "sprint id", query: "sprint=1", cond: "i.sprint=1"},
		{name: "sprintNot none", query: "sprintNot=none", cond: "i.sprint IS NOT NULL"},
		{name: "sprintNot active", query: "sprintNot=active", cond: "(i.sprint IS NULL OR i.sprint NOT IN (SELECT id FROM sprints WHERE state='active'))"},
		{name: "label", query: "label=" + label, cond: "EXISTS(SELECT 1 FROM issue_labels il JOIN labels l ON l.id=il.label WHERE il.issue=i.id AND l.name='" + label + "')"},
		{name: "labelNot", query: "labelNot=" + label, cond: "NOT EXISTS(SELECT 1 FROM issue_labels il JOIN labels l ON l.id=il.label WHERE il.issue=i.id AND l.name='" + label + "')"},
		{name: "parent key", query: "parent=" + epic, cond: "i.parent=(SELECT x.id FROM issues x JOIN projects xp ON xp.id=x.project WHERE xp.key||'-'||x.number='" + epic + "')"},
		{name: "parent none", query: "parent=none", cond: "i.parent IS NULL"},
		{name: "blocked", query: "blocked=1", cond: blocked, mayBeEmpty: true},
		{name: "not blocked", query: "blocked=0", cond: "NOT " + blocked},
		{name: "overdue", query: "overdue=1", cond: "i.due_date<>'' AND i.due_date<'" + today + "' AND NOT (" + done + ")"},
		{name: "not overdue", query: "overdue=0", cond: "NOT (i.due_date<>'' AND i.due_date<'" + today + "' AND NOT (" + done + "))"},
		{name: "triaged", query: "triaged=1", cond: "i.triaged_at<>''"},
		{name: "untriaged", query: "triaged=0", cond: "i.triaged_at=''", mayBeEmpty: true},
		{name: "watching", query: "watching=1", cond: "EXISTS(SELECT 1 FROM watchers w WHERE w.issue=i.id AND w.user=" + ada + ")", mayBeEmpty: true},
		{name: "not watching", query: "watching=0", cond: "NOT EXISTS(SELECT 1 FROM watchers w WHERE w.issue=i.id AND w.user=" + ada + ")"},
		{name: "archived", query: "archived=1", cond: "p.archived=1", mayBeEmpty: true},
		{name: "not archived", query: "archived=0", cond: "p.archived=0"},
		{name: "from", query: "from=" + mid, cond: "substr(i.updated_at,1,10)>='" + mid + "'"},
		{name: "to", query: "to=" + mid, cond: "substr(i.updated_at,1,10)<='" + mid + "'"},
		{name: "dueFrom", query: "dueFrom=" + due, cond: "i.due_date<>'' AND i.due_date>='" + due + "'"},
		{name: "dueTo", query: "dueTo=" + due, cond: "i.due_date<>'' AND i.due_date<='" + due + "'"},
		{name: "createdFrom", query: "createdFrom=" + created, cond: "substr(i.created_at,1,10)>='" + created + "'"},
		{name: "createdTo", query: "createdTo=" + created, cond: "substr(i.created_at,1,10)<='" + created + "'"},
		{name: "q title", query: "q=" + word, cond: "(i.title LIKE '%" + word + "%' OR p.key||'-'||i.number='" + strings.ToUpper(word) + "')"},
		{name: "q percent is literal", query: "q=%25", cond: "instr(i.title,'%')>0 OR 0", mayBeEmpty: true},
		{name: "q underscore is literal", query: "q=_", cond: "instr(i.title,'_')>0", mayBeEmpty: true},
		{name: "q key", query: "q=web-12", cond: "p.key||'-'||i.number='WEB-12' OR i.title LIKE '%web-12%'"},
		{name: "q number", query: "q=12", cond: "i.number=12 OR i.title LIKE '%12%'"},
		{name: "combined", query: "category=open&type=bug,story&priorityNot=low&assigneeNot=none", cond: "NOT (" + done + ") AND i.type IN ('bug','story') AND i.priority<>1 AND i.assignee IS NOT NULL"},
	}
}

// issueFilterTable runs one case per filter of plan section 6 (TestIssueListFilters calls it).
func issueFilterTable(t *testing.T, a *app) {
	admin := a.admin()
	for _, fc := range filterCases(a) {
		t.Run(fc.name, func(t *testing.T) {
			want := a.count(`SELECT count(*) FROM ` + filterFrom + ` AND (` + fc.cond + `)`)
			if want == 0 && !fc.mayBeEmpty {
				t.Fatalf("the seed has no row for %q: the case would prove nothing", fc.query)
			}
			var got issueList
			r := a.get(admin, "/api/issues?pageSize=5&"+fc.query)
			expect(t, r, 200)
			r.into(t, &got)
			if got.Total != want {
				t.Fatalf("%s: total %d, SQL says %d", fc.query, got.Total, want)
			}
			var sum IssueSummary
			r = a.get(admin, "/api/issues/summary?"+fc.query)
			expect(t, r, 200)
			r.into(t, &sum)
			if sum.Total != want {
				t.Fatalf("%s: summary total %d, SQL says %d", fc.query, sum.Total, want)
			}
		})
	}
}

func TestIssueSummaryMatchesList(t *testing.T) {
	a := newApp(t, 1500)
	token := a.admin()
	for _, query := range []string{
		"", "project=WEB", "category=open&type=bug", "assignee=none&sprint=none", "overdue=1&priority=high,urgent", "labelNot=frontend&typeNot=epic",
	} {
		var list issueList
		var sum IssueSummary
		r := a.get(token, "/api/issues?pageSize=1&"+query)
		expect(t, r, 200)
		r.into(t, &list)
		r = a.get(token, "/api/issues/summary?"+query)
		expect(t, r, 200)
		r.into(t, &sum)
		if sum.Total != list.Total {
			t.Errorf("%q: summary total %d, list total %d", query, sum.Total, list.Total)
		}
		// The other numbers agree with the rows themselves.
		var all issueList
		a.get(token, "/api/issues?pageSize=200&"+query).into(t, &all)
		if list.Total <= 200 {
			points, unest, open, overdue := 0, 0, 0, 0
			today := osloDate(time.Now())
			for _, it := range all.Items {
				points += it.Estimate
				if it.Estimate == 0 {
					unest++
				}
				if it.StatusCategory != "done" {
					open++
					if it.DueDate != "" && it.DueDate < today {
						overdue++
					}
				}
			}
			if sum.Points != points || sum.Unestimated != unest || sum.Open != open || sum.Overdue != overdue {
				t.Errorf("%q: summary %+v, rows say points %d unestimated %d open %d overdue %d", query, sum, points, unest, open, overdue)
			}
		}
	}
	// A guest's summary counts only what the guest may see.
	var guest IssueSummary
	g := a.as(roleGuest)
	if g != "" {
		a.get(g, "/api/issues/summary").into(t, &guest)
		var gl issueList
		a.get(g, "/api/issues?pageSize=1").into(t, &gl)
		if guest.Total != gl.Total {
			t.Errorf("guest summary %d, list %d", guest.Total, gl.Total)
		}
	}
	expect(t, a.get(token, "/api/issues/summary?open=1"), 422)
}

func TestIssueListNotFilters(t *testing.T) {
	a := newApp(t, 1500)
	token := a.admin()
	ids := func(query string) map[int64]bool {
		out := map[int64]bool{}
		for page := 1; ; page++ {
			var l issueList
			r := a.get(token, fmt.Sprintf("/api/issues?pageSize=200&page=%d&%s", page, query))
			expect(t, r, 200)
			r.into(t, &l)
			for _, it := range l.Items {
				out[it.ID] = true
			}
			if len(l.Items) < 200 {
				return out
			}
		}
	}
	all := ids("")
	// For each pair, the filter and its negation split the issues with no overlap and no gap.
	for _, pair := range [][2]string{
		{"typeNot=bug", "type=bug"},
		{"priorityNot=urgent,high", "priority=urgent,high"},
		{"assigneeNot=2", "assignee=2"},
		{"assigneeNot=none", "assignee=none"},
		{"sprintNot=none", "sprint=none"},
		{"sprintNot=active", "sprint=active"},
		{"labelNot=frontend", "label=frontend"},
		{"project=WEB&statusNot=done", "project=WEB&status=done"},
	} {
		neg, pos := ids(pair[0]), ids(pair[1])
		if len(neg) == 0 || len(pos) == 0 {
			t.Errorf("%s / %s: one side is empty (%d, %d)", pair[0], pair[1], len(neg), len(pos))
		}
		for id := range neg {
			if pos[id] {
				t.Errorf("%s and %s both match issue %d", pair[0], pair[1], id)
			}
		}
		webOnly := strings.HasPrefix(pair[0], "project=")
		if !webOnly && len(neg)+len(pos) != len(all) {
			t.Errorf("%s + %s: %d + %d rows, but %d issues", pair[0], pair[1], len(neg), len(pos), len(all))
		}
	}
	// status needs exactly one project.
	for _, q := range []string{"status=done", "statusNot=done", "project=WEB,API&status=done"} {
		r := a.get(token, "/api/issues?"+q)
		expect(t, r, 422)
		if f, _ := r.obj(t)["fields"].(map[string]any); len(f) == 0 {
			t.Errorf("%s: no field message", q)
		}
	}
	expect(t, a.get(token, "/api/issues/summary?status=done"), 422)
}

var rfc3339 = regexp.MustCompile(`"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}`)

func TestMomentsAreUnixMs(t *testing.T) {
	a := newApp(t, 200)
	admin := a.admin()
	member := a.member()
	// An issue, a comment and a view exist with fresh moments next to the seeded ones.
	var d IssueDetail
	a.send(member, "POST", "/api/issues", map[string]any{"projectId": 1, "title": "Moments"}).into(t, &d)
	a.send(member, "POST", fmt.Sprintf("/api/issues/%d/comments", d.ID), map[string]any{"body": "hello"})
	a.send(member, "POST", "/api/views", map[string]any{"projectId": 1, "name": "Mine", "json": map[string]any{"type": "bug"}})
	paths := []string{
		"/api/session", "/api/users", "/api/projects", "/api/projects/1", "/api/labels?project=1",
		"/api/issues?pageSize=50", "/api/issues/summary", fmt.Sprintf("/api/issues/%d", d.ID), "/api/issue-keys/" + d.Key,
		fmt.Sprintf("/api/issues/%d/comments", d.ID), fmt.Sprintf("/api/issues/%d/activity", d.ID),
		"/api/activity", "/api/releases?project=1", "/api/releases/1", "/api/sprints", "/api/sprints/1", "/api/sprints/1/burndown",
		"/api/views", "/api/dashboard", "/api/board?project=1", "/api/projects/1/roadmap", "/api/search?q=moments", "/api/audit",
	}
	for _, p := range paths {
		r := a.get(admin, p)
		if r.Status == 404 {
			continue
		}
		if r.Status != 200 {
			t.Fatalf("%s: %d %s", p, r.Status, r.Raw)
		}
		if m := rfc3339.Find(r.Raw); m != nil {
			t.Errorf("%s still has an RFC 3339 moment: %s", p, m)
		}
	}
	var one IssueRow
	a.get(admin, fmt.Sprintf("/api/issues/%d", d.ID)).into(t, &one)
	if raw := a.get(admin, fmt.Sprintf("/api/issues/%d", d.ID)).obj(t); raw["createdAt"] == nil {
		t.Fatal("no createdAt")
	} else if ms, ok := raw["createdAt"].(float64); !ok || ms < 1.6e12 || ms > 4e12 {
		t.Fatalf("createdAt %v is not Unix milliseconds", raw["createdAt"])
	}
	if one.CreatedAt == "" {
		t.Fatal("a moment must survive the round trip")
	}
}

func TestSessionHasZoneChanges(t *testing.T) {
	a := newApp(t, 100)
	var s struct {
		Today string
		Zone  ZoneInfo
	}
	a.get(a.member(), "/api/session").into(t, &s)
	if s.Zone.Name != "Europe/Oslo" || s.Zone.OffsetMinutes == 0 {
		t.Fatalf("zone %+v", s.Zone)
	}
	// One year back and two ahead: three summer-time seasons, two changes each.
	if n := len(s.Zone.Changes); n < 5 || n > 8 {
		t.Fatalf("%d changes in three years", n)
	}
	prev := int64(0)
	for _, c := range s.Zone.Changes {
		if c.At <= prev || (c.OffsetMinutes != 60 && c.OffsetMinutes != 120) {
			t.Fatalf("bad change %+v after %d", c, prev)
		}
		prev = c.At
	}
	first, last := time.UnixMilli(s.Zone.Changes[0].At), time.UnixMilli(prev)
	if last.Sub(first) < 2*365*24*time.Hour {
		t.Fatalf("changes span only %s", last.Sub(first))
	}
}
