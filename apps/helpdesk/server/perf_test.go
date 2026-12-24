package main

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"
)

// The tests of this file measure (COMMON 2.6, plan section 6) and are skipped with -short:
// both sizes run without it, the mid seed first.

func sized(t *testing.T, run func(t *testing.T, e *env)) {
	if testing.Short() {
		t.Skip("the speed tests run without -short")
	}
	for _, size := range []struct {
		name string
		seedSize
	}{{"mid", midSeed}, {"full", fullSeed}} {
		t.Run(size.name, func(t *testing.T) {
			s, err := newServer(filepath.Join(t.TempDir(), "speed.sqlite"), func() time.Time { return testNow }, true, nil)
			if err != nil {
				t.Fatal(err)
			}
			if err = seedDemo(s.store, testNow, size.seedSize); err != nil {
				t.Fatal(err)
			}
			ts := httptest.NewServer(s)
			t.Cleanup(func() { ts.Close(); s.app.Close() })
			run(t, &env{t, s.store, ts, s, ""})
		})
	}
}

// TestListBudgets: every list answers page 1, its last page and a search within 500 ms (the
// budgets of 100 and 250 ms with room for other work on the machine; scripts/perf.mjs holds
// the real ones), and so does everything else a page asks for when it opens.
func TestListBudgets(t *testing.T) {
	sized(t, func(t *testing.T, e *env) {
		lead, admin := e.lead(), e.admin()
		type ask struct {
			who  *client
			path string
		}
		var asks []ask
		for _, list := range []struct {
			who     *client
			path, q string
		}{
			{lead, "/api/tickets", "invoice"}, {lead, "/api/inbox?view=unassigned", ""}, {lead, "/api/customers", "berg"},
			{lead, "/api/organisations", "nordic"}, {lead, "/api/audit", "ticket"}, {lead, "/api/automation-runs", "refund"},
			{lead, "/api/kb/articles", "invoice"}, {admin, "/api/users?page=1", "a"},
		} {
			join := "?"
			if strings.Contains(list.path, "?") {
				join = "&"
			}
			var first struct{ Total, PageSize int }
			if status := list.who.get(list.path, &first); status != http.StatusOK || first.PageSize == 0 {
				t.Fatalf("%s: %d %+v", list.path, status, first)
			}
			last := max(1, (first.Total+first.PageSize-1)/first.PageSize)
			asks = append(asks, ask{list.who, list.path})
			if !strings.Contains(list.path, "page=") {
				asks = append(asks, ask{list.who, fmt.Sprintf("%s%spage=%d", list.path, join, last)})
			}
			if list.q != "" {
				asks = append(asks, ask{list.who, list.path + join + "q=" + url.QueryEscape(list.q)})
			}
		}
		for _, tile := range []string{"counts", "compliance", "csat", "flow", "byQueue", "slaStates", "backlogAge", "dueNext", "badRatings", "agentLoad", "mrrAtRisk"} {
			asks = append(asks, ask{lead, "/api/dashboard/" + tile + "?scope=all"}, ask{lead, "/api/dashboard/" + tile + "?scope=queues"})
		}
		for _, report := range []string{"sla", "volume", "csat", "agents"} {
			asks = append(asks, ask{lead, "/api/reports/" + report + "?from=2024-12-01&to=2026-12-01"})
		}
		long := count(t, e, `SELECT ticket_id FROM messages GROUP BY ticket_id ORDER BY COUNT(*) DESC LIMIT 1`)
		asks = append(asks, ask{lead, fmt.Sprintf("/api/tickets/%d", long)}, ask{lead, "/api/search?q=refund"}, ask{lead, "/api/changes?since=0"})
		const budget = 500 * time.Millisecond
		for _, a := range asks {
			best := time.Hour
			for i := 0; i < 3; i++ {
				began := time.Now()
				if status := a.who.get(a.path, nil); status != http.StatusOK {
					t.Errorf("%s: %d", a.path, status)
					break
				}
				best = min(best, time.Since(began))
			}
			t.Logf("%4d ms  %s", best.Milliseconds(), a.path)
			if best > budget {
				t.Errorf("%s took %s, more than %s", a.path, best.Round(time.Millisecond), budget)
			}
		}
	})
}

// TestDefaultListsUseIndexes: the first page of each list, in its default order, reads no
// table of more than 5 000 rows from end to end. A scan along an index in the order of the
// list stops after one page and is allowed.
func TestDefaultListsUseIndexes(t *testing.T) {
	sized(t, func(t *testing.T, e *env) {
		lists := map[string]string{
			"tickets": `SELECT t.id FROM tickets t ORDER BY t.created_at DESC, t.id DESC LIMIT 25`,
			"inbox":   ticketColumns + ticketFrom + ` WHERE t.status IN ('new','open') AND t.assignee_id IS NULL ORDER BY t.next_due_at, t.id LIMIT 25`,
			"customers": `SELECT ` + customerColumnList("t.queue_id<>0") + ` FROM ` + customerFrom +
				` ORDER BY cu.name COLLATE NOCASE, cu.id LIMIT 25`,
			"audit":           `SELECT a.id,a.at,a.summary FROM klar_audit a ORDER BY a.at DESC, a.id DESC LIMIT 25`,
			"automation runs": `SELECT r.id,a.name,t.subject FROM automation_runs r JOIN automations a ON a.id=r.automation_id JOIN tickets t ON t.id=r.ticket_id ORDER BY r.at DESC, r.id DESC LIMIT 25`,
			"messages":        `SELECT id FROM messages WHERE ticket_id=1 ORDER BY id DESC LIMIT 50`,
			"attachments":     `SELECT id FROM attachments WHERE ticket_id=1 AND message_id IS NOT NULL`,
			"notifications":   `SELECT id FROM notifications WHERE user_id=1 ORDER BY id DESC LIMIT 25`,
		}
		scan := regexp.MustCompile(`^SCAN (\w+)`)
		for name, query := range lists {
			rows, err := e.store.db.Query("EXPLAIN QUERY PLAN " + query)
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
			sorted := strings.Contains(strings.Join(plan, "|"), "USE TEMP B-TREE FOR ORDER BY")
			for _, step := range plan {
				match := scan.FindStringSubmatch(step)
				if match == nil || (strings.Contains(step, "INDEX") && !sorted) {
					continue
				}
				table := match[1]
				if alias := regexp.MustCompile(`(?i)(?:FROM|JOIN)\s+(\w+)\s+` + table + `\b`).FindStringSubmatch(query); alias != nil {
					table = alias[1]
				}
				if n := count(t, e, `SELECT COUNT(*) FROM `+table); n > 5000 {
					t.Errorf("%s reads all %d rows of %s: %s", name, n, table, step)
				}
			}
		}
	})
}

// TestTicketListTables: every sort alone and with every filter that names another table
// finds its columns, and the total does not depend on the sort.
func TestTicketListTables(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	for _, filter := range []string{"", "&org=1", "&organisation=1", "&plan=enterprise", "&q=refund", "&customer=1", "&topic=1", "&tag=1", "&queue=1"} {
		want := -1
		for sort := range ticketSorts {
			var page struct {
				Total int
				Items []Ticket
			}
			if status := lead.get("/api/tickets?sort="+sort+filter, &page); status != http.StatusOK {
				t.Errorf("sort=%s%s: %d", sort, filter, status)
				continue
			}
			if want < 0 {
				want = page.Total
			}
			if page.Total != want || len(page.Items) != min(25, want) {
				t.Errorf("sort=%s%s: %d of %d rows, want a total of %d", sort, filter, len(page.Items), page.Total, want)
			}
		}
	}
}
