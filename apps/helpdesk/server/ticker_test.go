package main

import (
	"fmt"
	"math/rand/v2"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"
)

// Tests of slice S19: the ticker, the catch-up, the change feed and the notification writers.

func has(list []string, v string) bool { return contains(list, v) }

func activeTickets(t *testing.T, e *env) int {
	return count(t, e, `SELECT COUNT(*) FROM tickets t WHERE `+activeSQL)
}

func (e *env) userID(email string) int64 {
	var id int64
	if err := e.store.db.QueryRow(`SELECT id FROM users WHERE email=?`, email).Scan(&id); err != nil {
		e.t.Fatal(err)
	}
	return id
}

// midEnv is the desk at a tenth of the full size: the ten per cent rules need a desk of that size.
func midEnv(t *testing.T) *env {
	t.Helper()
	s, err := newServer(filepath.Join(t.TempDir(), "mid.sqlite"), func() time.Time { return testNow }, true, t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	if err = seedDemo(s.store, testNow, midSeed); err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(s)
	t.Cleanup(func() { ts.Close(); s.app.Close() })
	return &env{t, s.store, ts, s, ""}
}

func TestSimulateKeepsInvariants(t *testing.T) {
	e := midEnv(t)
	before := activeTickets(t, e)
	closed := map[int64]int{}
	rows, err := e.store.db.Query(`SELECT id,version FROM tickets WHERE status='closed'`)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var id int64
		var v int
		rows.Scan(&id, &v)
		closed[id] = v
	}
	rows.Close()
	rng := rand.New(rand.NewPCG(5, 9))
	now := testNow
	for i := 0; i < 300; i++ {
		now = now.Add(40 * time.Second)
		tx, err := e.store.db.Begin()
		if err != nil {
			t.Fatal(err)
		}
		if err = simulateStep(tx, now, rng); err != nil {
			tx.Rollback()
			t.Fatalf("step %d: %v", i, err)
		}
		if err = tx.Commit(); err != nil {
			t.Fatal(err)
		}
	}
	if n := count(t, e, `SELECT COUNT(*) FROM tickets t WHERE `+activeSQL+` AND (next_due_at='' OR at_risk_at='')`); n != 0 {
		t.Errorf("%d active tickets without their due times", n)
	}
	for id, v := range closed {
		if got := count(t, e, `SELECT version FROM tickets WHERE id=?`, id); got != v {
			t.Errorf("closed ticket %d changed", id)
		}
	}
	if n := count(t, e, `SELECT COUNT(*) FROM tickets t JOIN users u ON u.id=t.assignee_id WHERE u.active=0 AND `+activeSQL); n != 0 {
		t.Errorf("%d active tickets assigned to a deactivated user", n)
	}
	after := activeTickets(t, e)
	if diff := after - before; diff*10 >= before || -diff*10 >= before {
		t.Errorf("active tickets went from %d to %d: 10 %% or more", before, after)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE user_name='System' AND action LIKE 'ticket.%' AND at>?`, stamp(testNow)) < 20 {
		t.Error("the ticker wrote too few audit rows")
	}
}

func TestSimulateLeavesRecentlyChangedTickets(t *testing.T) {
	e := newEnv(t)
	// Every ticket was changed a moment ago: only a customer reply may touch one.
	if _, err := e.store.db.Exec(`UPDATE tickets SET updated_at=?`, stamp(testNow)); err != nil {
		t.Fatal(err)
	}
	var snapshot int
	e.store.db.QueryRow(`SELECT COALESCE(SUM(version),0) FROM tickets WHERE status NOT IN ('pending','solved')`).Scan(&snapshot)
	rng := rand.New(rand.NewPCG(1, 2))
	for i := 0; i < 100; i++ {
		for _, f := range []func(DB, time.Time, *rand.Rand, bool) error{stepTake, stepReply, stepSolve, stepCsat} {
			if err := f(e.store.db, testNow.Add(time.Minute), rng, false); err != nil {
				t.Fatal(err)
			}
		}
	}
	var again int
	e.store.db.QueryRow(`SELECT COALESCE(SUM(version),0) FROM tickets WHERE status NOT IN ('pending','solved')`).Scan(&again)
	if again != snapshot {
		t.Error("a ticket changed in the last ten minutes was touched")
	}
}

func TestDemoCatchUp(t *testing.T) {
	e := midEnv(t)
	later := testNow.Add(5 * 24 * time.Hour)
	line, err := demoCatchUp(e.store, later)
	if err != nil || line == "" {
		t.Fatalf("catch-up: %q %v", line, err)
	}
	active := activeTickets(t, e)
	breached := count(t, e, `SELECT COUNT(*) FROM tickets t WHERE `+activeSQL+` AND (first_response_breached_at<>'' OR resolution_breached_at<>'')`)
	if active == 0 || breached*100 >= active*15 {
		t.Errorf("%d of %d active tickets are breached after the catch-up", breached, active)
	}
	yesterday := stamp(later.Add(-48 * time.Hour))
	if count(t, e, `SELECT COUNT(*) FROM tickets WHERE created_at>?`, yesterday) == 0 {
		t.Error("no arrivals in the last two days")
	}
	// A second run has nothing to catch up.
	if line, err = demoCatchUp(e.store, later); err != nil || line != "" {
		t.Errorf("second catch-up: %q %v", line, err)
	}
	if line, _ = demoCatchUp(e.store, later.Add(30*24*time.Hour)); line == "" || count(t, e, `SELECT COUNT(*) FROM tickets WHERE created_at>?`, stamp(later.Add(time.Hour))) != 0 {
		t.Error("a gap over 14 days must be refused with a line")
	}
}

func TestChangesSince(t *testing.T) {
	e := newEnv(t)
	ada := e.agent()
	var feed struct {
		Latest   int64    `json:"latest"`
		Entities []string `json:"entities"`
	}
	if ada.get("/api/changes", &feed) != 200 || feed.Latest < 1 || len(feed.Entities) != 0 {
		t.Fatalf("feed without since: %+v", feed)
	}
	start := feed.Latest
	id := e.openTicketIn(1)
	if status, _ := e.lead().write("POST", "/api/demo/customer-reply", map[string]any{"ticketId": id}); status != 200 {
		t.Fatal(status)
	}
	if ada.get(fmt.Sprintf("/api/changes?since=%d", start), &feed) != 200 || feed.Latest <= start || !has(feed.Entities, "ticket") {
		t.Errorf("feed after a write: %+v", feed)
	}
	again := feed.Latest
	if ada.get(fmt.Sprintf("/api/changes?since=%d", again), &feed) != 200 || len(feed.Entities) != 0 || feed.Latest != again {
		t.Errorf("feed with nothing new: %+v", feed)
	}
	if ada.get("/api/changes?since=abc", nil) != 422 {
		t.Error("a bad since must be 422")
	}
	if e.anon().get("/api/changes", nil) != 401 {
		t.Error("the feed needs a session")
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE id>?`, again) != 0 {
		t.Error("reading the feed wrote an audit row")
	}
}

func TestNotificationWriters(t *testing.T) {
	e := newEnv(t)
	adaID := e.userID("agent@helpdesk.test")
	lead := e.lead()
	ada := e.agent()
	id := e.openTicketIn(1)
	var queue int64
	e.store.db.QueryRow(`SELECT queue_id FROM tickets WHERE id=?`, id).Scan(&queue)
	e.store.db.Exec(`INSERT OR IGNORE INTO queue_members(queue_id,user_id) VALUES(?,?)`, queue, adaID)
	e.store.db.Exec(`UPDATE tickets SET assignee_id=NULL WHERE id=?`, id)
	kinds := func() map[string]int {
		out := map[string]int{}
		rows, err := e.store.db.Query(`SELECT kind FROM notifications WHERE user_id=?`, adaID)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		for rows.Next() {
			var k string
			rows.Scan(&k)
			out[k]++
		}
		return out
	}
	if status, body := putTicket(t, lead, id, map[string]any{"assigneeId": adaID}); status != 200 {
		t.Fatalf("assign: %d %s", status, body)
	}
	if kinds()["assigned"] != 1 {
		t.Errorf("assignment: %v", kinds())
	}
	// Assigning to oneself is no news.
	if status, _ := putTicket(t, ada, id, map[string]any{"assigneeId": adaID, "priority": "high"}); status != 200 || kinds()["assigned"] != 1 {
		t.Errorf("self assignment notified: %v", kinds())
	}
	if status, _ := lead.write("POST", "/api/demo/customer-reply", map[string]any{"ticketId": id}); status != 200 || kinds()["customerReply"] != 1 {
		t.Errorf("customer reply: %v", kinds())
	}
	// The sweep: a clock that runs out tells the assignee once.
	if _, err := e.store.db.Exec(`UPDATE tickets SET assignee_id=?,first_response_due=?,resolution_due=?,next_due_at=?,first_responded_at=NULL,
	  first_response_breached_at='',resolution_breached_at='' WHERE id=?`, adaID, stamp(testNow.Add(-time.Hour)), stamp(testNow.Add(-time.Hour)), stamp(testNow.Add(-time.Hour)), id); err != nil {
		t.Fatal(err)
	}
	tx, _ := e.store.db.Begin()
	if err := runScheduled(tx, testNow); err != nil {
		t.Fatal(err)
	}
	tx.Commit()
	if kinds()["slaBreached"] == 0 {
		t.Errorf("breach: %v", kinds())
	}
	// A bad rating needs a solved ticket.
	e.store.db.Exec(`UPDATE tickets SET status='solved',csat=NULL WHERE id=?`, id)
	if status, _ := lead.write("POST", "/api/demo/csat", map[string]any{"ticketId": id, "score": 2, "comment": "Slow"}); status != 200 || kinds()["badRating"] != 1 {
		t.Errorf("bad rating: %v", kinds())
	}
	if status, _ := lead.write("POST", "/api/demo/csat", map[string]any{"ticketId": id, "score": 9}); status != 422 {
		t.Errorf("score 9: %d", status)
	}
	var list struct {
		Items  []Notification `json:"items"`
		Unread int            `json:"unread"`
	}
	if ada.get("/api/notifications", &list) != 200 || len(list.Items) != list.Unread || list.Unread < 4 || list.Items[0].Kind != "badRating" {
		t.Errorf("list: %+v", list)
	}
	var other struct {
		Items []Notification `json:"items"`
	}
	lead.get("/api/notifications", &other)
	for _, n := range other.Items {
		if n.Kind == "badRating" && n.TicketID != nil && *n.TicketID == id {
			t.Error("a notification of Ada's reached the lead")
		}
	}
}

func TestDemoNewTicketAndRoutesNeedDemo(t *testing.T) {
	e := newEnv(t)
	before := count(t, e, `SELECT COUNT(*) FROM tickets`)
	if status, _ := e.agent().write("POST", "/api/demo/new-ticket", map[string]any{}); status != 200 {
		t.Fatal(status)
	}
	if count(t, e, `SELECT COUNT(*) FROM tickets`) != before+1 {
		t.Error("no ticket made")
	}
	if status, _ := e.observer().write("POST", "/api/demo/new-ticket", map[string]any{}); status != 403 {
		t.Errorf("observer: %d", status)
	}
}
