package main

import (
	"fmt"
	mrand "math/rand/v2"
	"testing"
)

// Tests of S16: the ticker, the changes feed and the notifications.

const overlapSQL = `SELECT COUNT(*) FROM leave_requests a JOIN leave_requests b ON a.employee_id=b.employee_id AND a.id<b.id
	AND a.start_date<=b.end_date AND b.start_date<=a.end_date
	WHERE a.status IN ('pending','approved') AND b.status IN ('pending','approved')`

func TestSimulate300StepsKeepsInvariants(t *testing.T) {
	s, _ := newTestServer(t, smallSeed.employees)
	requests := count(s.db, `SELECT COUNT(*) FROM leave_requests`)
	decided := count(s.db, `SELECT COUNT(*) FROM leave_requests WHERE status IN ('approved','rejected')`)
	overlaps := count(s.db, overlapSQL)
	r := mrand.New(mrand.NewPCG(7, 1))
	for i := 0; i < 300; i++ {
		if err := s.simulateStep(r); err != nil {
			t.Fatalf("step %d: %v", i, err)
		}
	}
	if got := count(s.db, `SELECT COUNT(*) FROM leave_requests`); got < requests+40 {
		t.Errorf("300 steps made only %d new requests", got-requests)
	}
	if got := count(s.db, `SELECT COUNT(*) FROM leave_requests WHERE status IN ('approved','rejected')`); got <= decided {
		t.Errorf("no request was decided: %d before and after", decided)
	}
	if got := count(s.db, overlapSQL); got != overlaps {
		t.Errorf("overlapping requests went from %d to %d", overlaps, got)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM checklist_tasks t JOIN checklist_runs r ON r.id=t.run_id WHERE r.status='running' AND t.status='open' AND t.node_id<>r.active_node`); n != 0 {
		t.Errorf("%d open tasks outside the active stage of their run", n)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM checklist_tasks WHERE status<>'open' AND done_at<>''`); n < 10 {
		t.Errorf("only %d checklist tasks are done", n)
	}
	if got := ledgerProblems(t, s, s.today()); len(got) > 0 {
		t.Fatalf("%d ledger problems, first: %v", len(got), got[0])
	}
	if n := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE user_name='System'`); n < 100 {
		t.Errorf("only %d audit rows by System", n)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE idempotency_key LIKE 'sim-%' AND (user_id IS NOT NULL OR user_name<>'System')`); n != 0 {
		t.Errorf("%d System rows still name a user", n)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM klar_sessions`); n != 0 {
		t.Errorf("%d short sessions of the ticker were left behind", n)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM `+allNotices); n == 0 {
		t.Error("the ticker made no notification")
	}
}

func TestTickerLeavesRecentRecordsAlone(t *testing.T) {
	s, _ := newTestServer(t, smallSeed.employees)
	pending := count(s.db, `SELECT COUNT(*) FROM leave_requests WHERE status='pending'`)
	if pending == 0 {
		t.Fatal("the small seed has no pending request")
	}
	// every pending request was changed a minute ago
	if _, err := s.db.Exec(`UPDATE leave_requests SET updated_at=? WHERE status='pending'`, s.now().UTC().Add(-60*1e9).Format("2006-01-02T15:04:05Z")); err != nil {
		t.Fatal(err)
	}
	audit := count(s.db, `SELECT COUNT(*) FROM klar_audit`)
	r := mrand.New(mrand.NewPCG(3, 3))
	for i := 0; i < 60; i++ {
		if err := s.simDecision(r); err != nil {
			t.Fatal(err)
		}
	}
	if got := count(s.db, `SELECT COUNT(*) FROM leave_requests WHERE status='pending'`); got != pending {
		t.Errorf("pending went from %d to %d", pending, got)
	}
	if got := count(s.db, `SELECT COUNT(*) FROM klar_audit`); got != audit {
		t.Errorf("the ticker wrote %d audit rows for records that were just changed", got-audit)
	}
}

func TestChangesNamesEntities(t *testing.T) {
	s, r := setup(t)
	first := r.hr.get("/api/changes?since=0")
	if first.status != 200 {
		t.Fatalf("changes: %d %s", first.status, first.raw)
	}
	latest := int64(first.body["latest"].(float64))
	quiet := r.hr.get(fmt.Sprintf("/api/changes?since=%d", latest))
	if got := quiet.body["entities"].([]any); len(got) != 0 {
		t.Fatalf("nothing happened but entities are %v", got)
	}
	if err := s.simVacation(mrand.New(mrand.NewPCG(1, 1))); err != nil {
		t.Fatal(err)
	}
	after := r.hr.get(fmt.Sprintf("/api/changes?since=%d", latest))
	names := map[string]bool{}
	for _, e := range after.body["entities"].([]any) {
		names[e.(string)] = true
	}
	if !names["leave"] || after.body["latest"].(float64) <= float64(latest) {
		t.Fatalf("a request was made but the feed says %s", after.raw)
	}
	if bad := r.hr.get("/api/changes?since=-4"); bad.status != 422 {
		t.Errorf("since=-4: %d", bad.status)
	}
	if anon := (&client{t: t, base: r.hr.base}).get("/api/changes"); anon.status != 401 {
		t.Errorf("changes without a session: %d", anon.status)
	}
}

func TestNotificationsReadAndDismiss(t *testing.T) {
	s, r := setup(t)
	me := myEmployeeID(t, r.employee)
	now := s.stamp()
	if _, err := s.db.Exec(`DELETE FROM klar_notifications`); err != nil { // those of the seed
		t.Fatal(err)
	}
	for i := 0; i < 3; i++ {
		if err := notify(s.db, me, "leave.approved", map[string]any{"type": "vacation", "startDate": "2027-01-11", "endDate": "2027-01-15", "by": "Henrik Solberg"}, "leave", int64(i+1), now); err != nil {
			t.Fatal(err)
		}
	}
	if err := notify(s.db, me+1, "leave.approved", map[string]any{}, "leave", 9, now); err != nil {
		t.Fatal(err)
	}
	got := r.employee.get("/api/notifications")
	list := items(got)
	if got.status != 200 || len(list) != 3 || got.body["unread"].(float64) != 3 {
		t.Fatalf("list: %d %s", got.status, got.raw)
	}
	if list[0]["entityId"].(float64) != 3 || list[0]["unread"] != true {
		t.Fatalf("newest first and unread: %v", list[0])
	}
	if list[0]["params"].(map[string]any)["by"] != "Henrik Solberg" {
		t.Errorf("params lost: %v", list[0])
	}
	first := int64(list[2]["id"].(float64))
	if rd := r.employee.write("POST", "/api/notifications/read", map[string]any{"ids": []int64{first}}); rd.status != 200 || rd.body["unread"].(float64) != 2 {
		t.Fatalf("read one: %d %s", rd.status, rd.raw)
	}
	if again := r.employee.get("/api/notifications"); again.body["unread"].(float64) != 2 {
		t.Fatalf("the read state is not kept: %s", again.raw)
	}
	// somebody else's number does nothing
	other := int64(count(s.db, `SELECT MAX(n.id) FROM klar_notifications n JOIN users u ON u.id=n.user_id WHERE u.employee_id=?`, me+1))
	if rd := r.employee.write("POST", "/api/notifications/read", map[string]any{"ids": []int64{other}}); rd.status != 200 {
		t.Fatalf("read a stranger's: %d", rd.status)
	}
	if d := r.employee.write("POST", "/api/notifications/dismiss", map[string]any{"ids": []int64{other}}); d.status != 200 || len(items(d)) != 3 {
		t.Errorf("dismiss a stranger's: %d %s", d.status, d.raw)
	}
	if other == 0 || count(s.db, `SELECT COUNT(*) FROM klar_notifications WHERE id=? AND read_at IS NULL AND dismissed_at IS NULL`, other) != 1 {
		t.Error("a person marked another person's notification")
	}
	newest := int64(list[0]["id"].(float64))
	if d := r.employee.write("POST", "/api/notifications/dismiss", map[string]any{"ids": []int64{newest}}); d.status != 200 || d.body["unread"].(float64) != 1 {
		t.Fatalf("dismiss: %d %s", d.status, d.raw)
	}
	if after := items(r.employee.get("/api/notifications")); len(after) != 2 {
		t.Errorf("a dismissed notification is still listed: %d", len(after))
	}
	if rd := r.employee.write("POST", "/api/notifications/read", map[string]any{"ids": []any{list[1]["id"], list[2]["id"]}}); rd.body["unread"].(float64) != 0 {
		t.Errorf("read all: %s", rd.raw)
	}
	if feed := r.employee.get("/api/changes"); feed.body["unread"].(float64) != 0 {
		t.Errorf("the feed's unread count: %s", feed.raw)
	}
	if n := count(s.db, `SELECT COUNT(*) FROM klar_audit WHERE action='request.write'`); n != 0 {
		t.Errorf("%d audit rows for the bell", n)
	}
}

func TestRollForwardNotifications(t *testing.T) {
	s, _ := newTestServer(t, smallSeed.employees)
	if _, err := s.db.Exec(`UPDATE employees SET hire_date='2020-12-03' WHERE id=30`); err != nil {
		t.Fatal(err)
	}
	if _, err := s.db.Exec(`UPDATE employees SET probation_end='2026-12-17' WHERE id=31 AND manager_id IS NOT NULL`); err != nil {
		t.Fatal(err)
	}
	var boss int64
	if err := s.db.QueryRow(`SELECT manager_id FROM employees WHERE id=31`).Scan(&boss); err != nil || boss == 0 {
		t.Skip("person 31 has no manager in this seed")
	}
	before := count(s.db, `SELECT COUNT(*) FROM `+allNotices)
	if err := rollForward(s.db, "2026-12-04", "2026-12-04T08:00:00Z"); err != nil {
		t.Fatal(err)
	}
	if got := count(s.db, `SELECT COUNT(*) FROM `+allNotices+` WHERE employee_id=30 AND kind='work.anniversary' AND params LIKE '%"years":6%'`); got != 1 {
		t.Errorf("anniversary notices for person 30: %d", got)
	}
	if got := count(s.db, `SELECT COUNT(*) FROM `+allNotices+` WHERE employee_id=? AND kind='probation.ends' AND entity_id=31`, boss); got != 1 {
		t.Errorf("probation notices for the manager: %d", got)
	}
	// a second roll to the same day writes nothing more
	mid := count(s.db, `SELECT COUNT(*) FROM `+allNotices)
	if mid <= before {
		t.Fatalf("no notification was written")
	}
	if err := rollForward(s.db, "2026-12-04", "2026-12-04T09:00:00Z"); err != nil {
		t.Fatal(err)
	}
	if got := count(s.db, `SELECT COUNT(*) FROM `+allNotices); got != mid {
		t.Errorf("a second roll wrote %d more", got-mid)
	}
}

func TestSeedHasNotifications(t *testing.T) {
	s, _ := newTestServer(t, smallSeed.employees)
	total := count(s.db, `SELECT COUNT(*) FROM `+allNotices)
	unread := count(s.db, `SELECT COUNT(*) FROM `+allNotices+` WHERE read_at IS NULL`)
	if total < 10 || unread == 0 || unread == total {
		t.Fatalf("the small seed has %d notifications, %d unread", total, unread)
	}
	if late := count(s.db, `SELECT COUNT(*) FROM klar_notifications a JOIN klar_notifications b ON b.user_id=a.user_id AND b.id>a.id WHERE b.at<a.at`); late != 0 {
		t.Errorf("%d notices are older than the one before", late)
	}
	if bad := count(s.db, `SELECT COUNT(*) FROM `+allNotices+` WHERE kind='leave.waiting' AND employee_id NOT IN (SELECT manager_id FROM employees WHERE manager_id IS NOT NULL)`); bad != 0 {
		t.Errorf("%d waiting notices go to someone who manages nobody", bad)
	}
}
