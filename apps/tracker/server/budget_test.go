package main

import (
	"fmt"
	"regexp"
	"strings"
	"testing"
	"time"
)

// Speed at the full seed (COMMON 2.6), left out with -short. scripts/perf.mjs measures against the
// real budgets on an idle machine; the limit here is wide, because other work may be running.

// TestListBudgets: every list answers its first page, its last page and a search, and every report,
// tile and board answers, within 500 ms.
func TestListBudgets(t *testing.T) {
	if testing.Short() {
		t.Skip("full seed")
	}
	a := newApp(t, fullSeed.Issues)
	a.atSeedDay()
	ada, mia, gus := a.admin(), a.member(), a.login("gus@fjordbank.test", "tracker-guest-1")
	const budget = 500 * time.Millisecond
	timed := func(token, path string) map[string]any {
		t.Helper()
		a.get(token, path) // the first answer also warms the database's cache
		began := time.Now()
		r := a.get(token, path)
		took := time.Since(began)
		t.Logf("%7.1f ms  %s", float64(took.Microseconds())/1000, path)
		if took > budget {
			t.Errorf("%s took %s", path, took.Round(time.Millisecond))
		}
		expect(t, r, 200)
		if len(r.Raw) > 0 && r.Raw[0] == '{' {
			return r.obj(t)
		}
		return nil
	}
	for _, path := range []string{"/api/issues?", "/api/issues?project=WEB&", "/api/issues?assignee=me&category=open&", "/api/issues?sort=priority&dir=desc&",
		"/api/issues?sort=title&", "/api/activity?", "/api/sprints?", "/api/trash?", "/api/audit?", "/api/admin/users?"} {
		total, _ := timed(ada, path+"pageSize=50")["total"].(float64)
		if total > 50 {
			timed(ada, fmt.Sprintf("%spageSize=50&page=%d", path, (int(total)+49)/50))
		}
	}
	for _, path := range []string{"/api/issues?q=checkout", "/api/issues/summary?category=open", "/api/issues?blocked=1", "/api/issues?overdue=1", "/api/trash?q=checkout", "/api/admin/users?q=dahl",
		"/api/projects", "/api/projects/WEB/overview", "/api/projects/WEB/backlog", "/api/projects/WEB/roadmap", "/api/projects/WEB/activity", "/api/board?project=WEB",
		"/api/board?project=WEB&scope=all", "/api/board?project=WEB&lanes=assignee", "/api/issue-keys/WEB-7", "/api/releases?project=WEB", "/api/calendar?from=2026-12-01&to=2026-12-31", "/api/triage",
		"/api/search?q=checkout", "/api/search?kind=comments&q=customer", "/api/changes", "/api/reports/velocity?project=WEB", "/api/reports/flow?project=WEB",
		"/api/reports/cycle-time?project=WEB", "/api/reports/aging?project=WEB", "/api/views"} {
		timed(ada, path)
	}
	for _, tile := range []string{"mine", "due", "blocked", "untriaged", "burndown", "created-closed", "by-status", "my-projects"} {
		timed(mia, "/api/dashboard/"+tile)
	}
	for _, path := range []string{"/api/issues", "/api/changes", "/api/notifications", "/api/search?q=checkout"} {
		timed(mia, path)
		timed(gus, path)
	}
}

var scanned = regexp.MustCompile(`^SCAN (\w+)`)

// TestDefaultListsUseIndexes explains the first page of every list whose table grows, with the
// columns, tables and scope the handlers use, and refuses a scan of a table of over 5 000 rows
// that no index helps.
func TestDefaultListsUseIndexes(t *testing.T) {
	if testing.Short() {
		t.Skip("full seed")
	}
	a := newApp(t, fullSeed.Issues)
	member := `i.deleted_at = '' AND +i.project IN (SELECT v.id FROM projects v WHERE (v.visibility='workspace' OR v.id IN (SELECT project FROM project_members WHERE user=4)))`
	queries := map[string]string{
		"all issues, admin":  `SELECT i.id FROM issues i WHERE i.deleted_at = '' ORDER BY i.updated_at DESC, i.id DESC LIMIT 50`,
		"all issues, member": `SELECT i.id FROM issues i WHERE ` + member + ` ORDER BY i.updated_at DESC, i.id DESC LIMIT 50`,
		"my issues":          `SELECT ` + issueColumns + ` FROM ` + issueTables + ` WHERE ` + member + ` AND i.assignee=4 ORDER BY i.updated_at DESC, i.id DESC LIMIT 50`,
		"triage":             `SELECT ` + issueColumns + ` FROM ` + issueTables + ` WHERE i.deleted_at = '' AND i.triaged_at='' AND i.project IN (1,2) ORDER BY i.created_at, i.id LIMIT 100`,
		"backlog":            `SELECT i.id FROM issues i WHERE i.project=1 AND i.deleted_at='' AND i.triaged_at<>'' ORDER BY i.rank LIMIT 2000`,
		"activity":           `SELECT a.id FROM activity a WHERE a.issue NOT IN (SELECT i.id FROM issues i WHERE i.deleted_at<>'') ORDER BY a.at DESC, a.id DESC LIMIT 50`,
		"issue activity":     `SELECT ` + activityColumns + ` FROM activity a ` + activityJoins + ` WHERE a.issue=1 ORDER BY a.at DESC, a.id DESC LIMIT 50`,
		"comments":           `SELECT ` + commentColumns + ` FROM comments c JOIN users u ON u.id=c.author WHERE c.issue=1 ORDER BY c.id LIMIT 50`,
		"notifications":      `SELECT n.id FROM notifications n WHERE n.user=4 ORDER BY n.id DESC LIMIT 200`,
		"trash":              `SELECT i.id FROM issues i JOIN projects p ON p.id=i.project WHERE i.deleted_at<>'' ORDER BY i.deleted_at DESC, i.id DESC LIMIT 50`,
		"audit":              `SELECT a.id,a.at,a.summary FROM klar_audit a ORDER BY a.id DESC LIMIT 50`,
		"audit of an issue":  `SELECT a.id FROM klar_audit a WHERE a.entity='issue' AND a.entity_id=7 ORDER BY a.id DESC LIMIT 50`,
		"children":           `SELECT i.id FROM issues i WHERE i.parent=7 AND i.deleted_at='' ORDER BY i.number LIMIT 300`,
		"sprint's issues":    `SELECT i.id FROM issues i WHERE i.sprint=1 AND i.deleted_at=''`,
		"files":              attachmentSelect + ` WHERE a.issue=1 AND a.deleted_at='' ORDER BY a.id`,
	}
	for name, query := range queries {
		rows, err := a.store.db.Query("EXPLAIN QUERY PLAN " + query)
		if err != nil {
			t.Errorf("%s: %v", name, err)
			continue
		}
		var plan []string
		for rows.Next() {
			var id, parent, unused int
			var detail string
			if err = rows.Scan(&id, &parent, &unused, &detail); err != nil {
				t.Fatal(err)
			}
			plan = append(plan, detail)
		}
		rows.Close()
		t.Logf("%s: %s", name, strings.Join(plan, " | "))
		if !strings.Contains(query, " WHERE ") && !strings.Contains(strings.Join(plan, " "), "TEMP B-TREE") {
			continue // read in the order of the primary key and stopped by the LIMIT
		}
		for _, line := range plan {
			hit := scanned.FindStringSubmatch(line)
			if hit == nil || strings.Contains(line, "USING") {
				continue
			}
			table := hit[1]
			// The plan names a table by its alias: "projects v" stands for v.
			for _, named := range regexp.MustCompile(`\b(\w+) `+table+`\b`).FindAllStringSubmatch(query, -1) {
				if a.count(`SELECT count(*) FROM sqlite_master WHERE type='table' AND name=?`, named[1]) == 1 {
					table = named[1]
					break
				}
			}
			if n := a.count(`SELECT count(*) FROM ` + table); n > 5000 {
				t.Errorf("%s scans %s (%d rows) without an index: %s", name, table, n, strings.Join(plan, " | "))
			}
		}
	}
}
