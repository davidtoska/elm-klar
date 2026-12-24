package main

import (
	"fmt"
	"net/http"
	"testing"
)

// One definition: the dashboard tile, the CSAT report of the same days, the agents report
// and the organisation list count the same ratings.
func TestCsatDefinition(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	for _, days := range []int{7, 30, 90} {
		var tile CsatTile
		if lead.get(fmt.Sprintf("/api/dashboard/csat?scope=all&days=%d", days), &tile) != 200 {
			t.Fatal("tile")
		}
		var rep CsatReport
		if lead.get("/api/reports/csat?"+tile.Query, &rep) != 200 {
			t.Fatalf("report for %q", tile.Query)
		}
		if rep.CsatScore != tile.CsatScore {
			t.Fatalf("%d days: tile %+v, report %+v", days, tile.CsatScore, rep.CsatScore)
		}
	}
	var rep CsatReport
	lead.get("/api/reports/csat?"+reportPeriod, &rep)
	if rep.Ratings < 3 || rep.Requests < rep.Ratings {
		t.Fatalf("the seed has too few ratings: %+v", rep.CsatScore)
	}
	if rep.Requests <= rep.Ratings {
		t.Fatalf("customers who did not answer are not counted: %+v", rep.CsatScore)
	}
	for _, m := range rep.Comments {
		if millis(string(m.At)) <= 0 {
			t.Fatalf("a rating without its time: %+v", m)
		}
	}
	sum, good, buckets := 0, 0, 0
	for i, n := range rep.Scores {
		sum += n
		if i+1 >= csatGood {
			good += n
		}
	}
	for _, b := range rep.Buckets {
		buckets += b.Ratings
	}
	if sum != rep.Ratings || buckets != rep.Ratings || rep.GoodPercent != percentOf(good, sum) {
		t.Fatalf("parts do not add up: %+v", rep)
	}
	if got := listTotal(t, lead, rep.BadQuery); got != rep.Bad || rep.Bad != rep.Scores[0]+rep.Scores[1] {
		t.Fatalf("bad ratings: report %d, list %d", rep.Bad, got)
	}
	for _, m := range rep.Comments {
		if m.Comment == "" || m.Score < 1 {
			t.Fatalf("comment row %+v", m)
		}
	}
	var agents struct {
		Items []AgentResult `json:"items"`
	}
	e.admin().get("/api/reports/agents?"+reportPeriod, &agents)
	assigned := 0
	for _, a := range agents.Items {
		assigned += a.Csat.Ratings
	}
	if want := count(t, e, `SELECT COUNT(*) FROM tickets WHERE csat IS NOT NULL AND assignee_id IS NOT NULL AND created_at>='2026' AND created_at<'2027'`); assigned != want {
		t.Fatalf("agents have %d ratings, the tickets %d", assigned, want)
	}
	// The organisation list: the same share over the last 90 days.
	var ninety CsatTile
	lead.get("/api/dashboard/csat?scope=all&days=90", &ninety)
	if ninety.Ratings > 0 {
		var orgs struct {
			Items []Organisation `json:"items"`
		}
		lead.get("/api/organisations?pageSize=100", &orgs)
		some := false
		for _, o := range orgs.Items {
			some = some || o.Csat != nil
			if o.Csat != nil && (*o.Csat < 0 || *o.Csat > 100) {
				t.Fatalf("organisation %d: %v", o.ID, *o.Csat)
			}
		}
		if !some {
			t.Fatal("no organisation shows the ratings of the tile")
		}
	}
}

func TestAgentReport(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	ada := e.agent()
	id := e.userID("agent@helpdesk.test")
	var rep struct {
		Items []AgentResult `json:"items"`
	}
	mine := func() AgentResult {
		t.Helper()
		if ada.get("/api/reports/agents?"+reportPeriod, &rep) != 200 {
			t.Fatal("report")
		}
		for _, a := range rep.Items {
			if got := listTotal(t, ada, a.Query); got != a.Tickets {
				t.Fatalf("%s: report %d tickets, list %d", a.Name, a.Tickets, got)
			}
			if got := listTotal(t, ada, a.SolvedQuery); got != a.Solved {
				t.Fatalf("%s: report %d solved, list %d", a.Name, a.Solved, got)
			}
		}
		for _, a := range rep.Items {
			if a.ID == id {
				return a
			}
		}
		t.Fatal("Ada is not in the report")
		return AgentResult{}
	}
	before := mine()
	if before.Tickets == 0 || before.MedianFirstResponse == nil {
		t.Fatalf("Ada's row: %+v", before)
	}
	// One more solved ticket with one reply counts as solved and one-touch; a reopened one as reopened.
	var ticket, reopened int64
	if err := e.store.db.QueryRow(`SELECT id FROM tickets WHERE status='open' AND queue_id<>6 ORDER BY id LIMIT 1`).Scan(&ticket); err != nil {
		t.Fatal(err)
	}
	if err := e.store.db.QueryRow(`SELECT id FROM tickets WHERE status='open' AND queue_id<>6 AND id<>? ORDER BY id LIMIT 1`, ticket).Scan(&reopened); err != nil {
		t.Fatal(err)
	}
	for _, x := range []int64{ticket, reopened} {
		e.store.db.Exec(`UPDATE tickets SET assignee_id=? WHERE id=?`, id, x)
	}
	base := mine()
	e.store.db.Exec(`UPDATE tickets SET status='solved',reopen_count=0,csat=5 WHERE id=?`, ticket)
	e.store.db.Exec(`DELETE FROM messages WHERE ticket_id=? AND author_kind='agent'`, ticket)
	e.store.db.Exec(`INSERT INTO messages(ticket_id,author_kind,author_name,internal,body,created_at) VALUES(?,'agent','Ada',0,'Done.','2026-12-01T10:00:00Z')`, ticket)
	e.store.db.Exec(`UPDATE tickets SET status='solved',reopen_count=1 WHERE id=?`, reopened)
	after := mine()
	share := func(p float64, whole int) int { return int(p*float64(whole)/100 + 0.5) }
	if after.Solved != base.Solved+2 || share(after.OneTouchPercent, after.Solved) != share(base.OneTouchPercent, base.Solved)+1 ||
		share(after.ReopenPercent, after.Solved) != share(base.ReopenPercent, base.Solved)+1 || after.Csat.Ratings != base.Csat.Ratings+1 {
		t.Fatalf("before %+v\nafter %+v", base, after)
	}
	e.store.db.Exec(`INSERT INTO suggestions(ticket_id,revision,kind,created_at,decided_by,approved,decided_at) VALUES(?,1,'queue','2026-12-01T10:00:00Z',?,1,'2026-12-01T10:00:00Z'),(?,1,'reply','2026-12-01T10:00:00Z',?,0,'2026-12-01T10:00:00Z')`, ticket, id, ticket, id)
	if a := mine(); a.Proposals != after.Proposals+2 || a.ProposalsAccepted != after.ProposalsAccepted+1 {
		t.Fatalf("proposals: %+v", a)
	}
	// The restricted queue: an agent outside it does not get its tickets counted.
	var all struct {
		Items []AgentResult `json:"items"`
	}
	e.admin().get("/api/reports/agents?"+reportPeriod, &all)
	total := func(rows []AgentResult) (n int) {
		for _, a := range rows {
			n += a.Tickets
		}
		return n
	}
	if hidden := count(t, e, `SELECT COUNT(*) FROM tickets t JOIN queues q ON q.id=t.queue_id WHERE q.restricted=1 AND t.assignee_id IS NOT NULL`); total(all.Items)-total(rep.Items) > hidden {
		t.Fatalf("admin sees %d, Ada %d, hidden %d", total(all.Items), total(rep.Items), hidden)
	}
	if m := median([]int{9, 1, 4}); m == nil || *m != 4 {
		t.Fatal("median of three")
	}
	if m := median([]int{10, 2}); m == nil || *m != 6 || median(nil) != nil {
		t.Fatal("median of two, and of none")
	}
	if st := ada.get("/api/reports/agents?from=2024-01-01&to=2026-12-31", nil); st != 422 {
		t.Fatalf("over 731 days: %d", st)
	}
	if st := (&client{e: e, http: http.DefaultClient}).get("/api/reports/agents", nil); st != 401 {
		t.Fatalf("signed out: %d", st)
	}
}
