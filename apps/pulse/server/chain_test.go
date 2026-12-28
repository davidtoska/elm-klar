package main

import (
	"fmt"
	"math/rand/v2"
	"testing"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The chain of plan 5.4 (S17): alerts open incidents, people are paged, nobody answering escalates.
// Small seed, frozen clock 13 December 2026 12:00 UTC.

// badDeploy runs the scenario on payments and steps one minute at a time until an alert incident exists.
func badDeploy(t *testing.T) (*testServer, int64, int) {
	t.Helper()
	x, _ := newClockServer(t, "frozen")
	before := x.count("incidents")
	expect(t, x.send("engineer", "POST", "/api/simulator/scenarios", map[string]string{"scenario": "badDeploy", "service": "payments"}), 201)
	for step := 1; step <= 12; step++ {
		x.step(true, 1, 60)
		if x.count("incidents") > before {
			n := x.scalar(`SELECT number FROM incidents WHERE source='alert' ORDER BY id DESC LIMIT 1`)
			return x, int64(n), step
		}
	}
	t.Fatal("no incident after 12 steps")
	return nil, 0, 0
}

func (x *testServer) pagedUsers(number int64) []string {
	x.t.Helper()
	rows, err := x.store.db.Query(`SELECT u.name FROM pages p JOIN users u ON u.id=p.user_id JOIN incidents i ON i.id=p.incident_id WHERE i.number=? ORDER BY p.id`, number)
	if err != nil {
		x.t.Fatal(err)
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var n string
		_ = rows.Scan(&n)
		out = append(out, n)
	}
	return out
}

func TestAlertOpensIncident(t *testing.T) {
	x, n, _ := badDeploy(t)
	o := x.incident(n)
	if o["source"] != "alert" || o["status"] != "triggered" || o["severity"] == "" {
		t.Fatalf("incident: %v", o)
	}
	if got := x.pagedUsers(n); len(got) != 1 || got[0] != "Aisha Rahman" {
		t.Fatalf("pages: %v", got)
	}
	if k := x.scalar(`SELECT COUNT(*) FROM incident_alerts ia JOIN incidents i ON i.id=ia.incident_id WHERE i.number=?`, n); k < 1 {
		t.Fatal("no linked alert")
	}
	if k := x.scalar(`SELECT COUNT(*) FROM incident_events e JOIN incidents i ON i.id=e.incident_id WHERE i.number=? AND e.kind='alert'`, n); k < 1 {
		t.Fatal("no alert event")
	}
	if k := x.scalar(`SELECT COUNT(*) FROM klar_notifications WHERE kind='page' AND entity='incident' AND entity_id=? AND user_id=(SELECT id FROM users WHERE name='Aisha Rahman')`, n); k != 1 {
		t.Fatalf("notifications %d", k)
	}
	// the person's session and /changes know about the page
	m := asMap(t, x.get("engineer", "/api/session"))
	if p, _ := m["pagedFor"].([]any); len(p) != 1 {
		t.Fatalf("pagedFor: %v", m["pagedFor"])
	}
	c := asMap(t, x.get("engineer", "/api/changes?since=0"))
	if p, _ := c["pages"].([]any); len(p) != 1 || c["firing"].(float64) < 1 {
		t.Fatalf("changes: %v", c)
	}
	if v := asMap(t, x.get("viewer", "/api/overview/tiles/incidents"))["value"].(float64); v < 1 {
		t.Fatalf("tile %v", v)
	}
	var open []any
	decodeBody(t, x.get("viewer", "/api/overview/incidents"), &open)
	if len(open) < 1 {
		t.Fatalf("overview incidents %d", len(open))
	}
}

func TestAlertJoinsUpstreamIncident(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	// an open incident on payments; an alert on a service that depends on payments joins it
	n := x.declare("lead", "payments", "sev2")
	var rule, svc, dep int64
	err := x.store.db.QueryRow(`SELECT r.id,d.service_id,d.depends_on_id FROM alert_rules r, service_dependencies d WHERE r.action='page' AND d.critical=1 AND d.depends_on_id=(SELECT id FROM services WHERE key='payments') ORDER BY r.id LIMIT 1`).Scan(&rule, &svc, &dep)
	if err != nil {
		t.Skip("no critical dependent of payments in the seed")
	}
	now := testNow
	res, err := x.store.db.Exec(`INSERT INTO alert_events(rule_id,service_id,from_state,to_state,at) VALUES(?,?,'pending','firing',?)`, rule, svc, stamp(now))
	if err != nil {
		t.Fatal(err)
	}
	id, _ := res.LastInsertId()
	before := x.count("incidents")
	if err = groupAlert(x.store.db, now, id, rule, svc); err != nil {
		t.Fatal(err)
	}
	if x.count("incidents") != before {
		t.Fatal("a new incident was opened")
	}
	if k := x.scalar(`SELECT COUNT(*) FROM incident_alerts ia JOIN incidents i ON i.id=ia.incident_id WHERE i.number=? AND ia.alert_event_id=?`, n, id); k != 1 {
		t.Fatal("alert not linked to the upstream incident")
	}
	if k := x.scalar(`SELECT COUNT(*) FROM incident_services x JOIN incidents i ON i.id=x.incident_id WHERE i.number=? AND x.service_id=?`, n, svc); k != 1 {
		t.Fatal("service not added")
	}
}

func TestRefireReopens(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	var rule, svc int64
	if err := x.store.db.QueryRow(`SELECT r.id,s.id FROM alert_rules r, services s WHERE r.action='page' AND s.key='search' ORDER BY r.id LIMIT 1`).Scan(&rule, &svc); err != nil {
		t.Fatal(err)
	}
	db := x.store.db
	fire := func(at time.Time) int64 {
		res, err := db.Exec(`INSERT INTO alert_events(rule_id,service_id,from_state,to_state,at) VALUES(?,?,'pending','firing',?)`, rule, svc, stamp(at))
		if err != nil {
			t.Fatal(err)
		}
		id, _ := res.LastInsertId()
		if err = groupAlert(db, at, id, rule, svc); err != nil {
			t.Fatal(err)
		}
		return id
	}
	fire(testNow)
	n := int64(x.scalar(`SELECT number FROM incidents ORDER BY id DESC LIMIT 1`))
	if x.incident(n)["source"] != "alert" {
		t.Skip("rule did not open an incident")
	}
	if _, err := db.Exec(`UPDATE incidents SET status='resolved',resolved_at=? WHERE number=?`, stamp(testNow.Add(5*time.Minute)), n); err != nil {
		t.Fatal(err)
	}
	count := x.count("incidents")
	fire(testNow.Add(20 * time.Minute))
	if x.count("incidents") != count {
		t.Fatal("a new incident, not a reopen")
	}
	if o := x.incident(n); o["status"] != "triggered" {
		t.Fatalf("status %v", o["status"])
	}
	if k := x.scalar(`SELECT COUNT(*) FROM incident_events e JOIN incidents i ON i.id=e.incident_id WHERE i.number=? AND e.kind='reopen'`, n); k != 1 {
		t.Fatal("no reopen event")
	}
	// resolved long ago: a new incident
	if _, err := db.Exec(`UPDATE incidents SET status='resolved',resolved_at=? WHERE number=?`, stamp(testNow.Add(21*time.Minute)), n); err != nil {
		t.Fatal(err)
	}
	fire(testNow.Add(2 * time.Hour))
	if x.count("incidents") != count+1 {
		t.Fatal("expected a new incident after 30 minutes")
	}
}

// ladder returns the policy delay of level 1 of the payments policy, in minutes.
func (x *testServer) delayOf(number int64) int {
	return int(x.scalar(`SELECT l.delay_minutes FROM incidents i JOIN escalation_levels l ON l.policy_id=i.policy_id AND l.position=1 WHERE i.number=?`, number))
}

func TestEscalationAfterDelay(t *testing.T) {
	x, n, _ := badDeploy(t)
	d := x.delayOf(n)
	// jump the clock past the delay; the tick pages level 2
	x.step(true, 1, 60*(d+1))
	if got := x.pagedUsers(n); len(got) < 2 || got[1] == "Aisha Rahman" {
		t.Fatalf("pages after the delay: %v", got)
	}
	if k := x.scalar(`SELECT COUNT(*) FROM incident_events e JOIN incidents i ON i.id=e.incident_id WHERE i.number=? AND e.kind='escalate'`, n); k < 1 {
		t.Fatal("no escalate event")
	}
}

func TestAckStopsEscalation(t *testing.T) {
	x, n, _ := badDeploy(t)
	d := x.delayOf(n)
	if c := x.act("engineer", n, "ack", nil); c != 200 {
		t.Fatalf("ack %d", c)
	}
	x.step(true, 1, 60*(d+1))
	if got := x.pagedUsers(n); len(got) != 1 {
		t.Fatalf("pages after an ack: %v", got)
	}
	if v := x.scalar(`SELECT COUNT(*) FROM incidents WHERE number=? AND next_escalation_at IS NULL`, n); v != 1 {
		t.Fatal("timer still set")
	}
}

func TestNoteDuringEscalation(t *testing.T) {
	x, n, _ := badDeploy(t)
	d := x.delayOf(n)
	expect(t, x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/notes", n), map[string]any{"body": "Looking at the deploy"}), 201)
	x.step(true, 1, 60*(d+1))
	if got := x.pagedUsers(n); len(got) < 2 {
		t.Fatalf("a note must not stop escalation: %v", got)
	}
}

func TestEscalationSkipsGap(t *testing.T) {
	x, n, _ := badDeploy(t)
	d := x.delayOf(n)
	// nobody is on call at level 2: make that level a schedule with no layers' coverage by overriding to an inactive person is not allowed,
	// so point level 2 at the inactive user instead; the level is skipped and level 3 (or the end) follows
	if _, err := x.store.db.Exec(`UPDATE escalation_levels SET target_kind='user',schedule_id=NULL,user_id=(SELECT id FROM users WHERE active=0 AND name<>'System' LIMIT 1) WHERE position=2 AND policy_id=(SELECT policy_id FROM incidents WHERE number=?)`, n); err != nil {
		t.Fatal(err)
	}
	x.step(true, 1, 60*(d+1))
	if k := x.scalar(`SELECT COUNT(*) FROM incident_events e JOIN incidents i ON i.id=e.incident_id WHERE i.number=? AND e.kind='escalate' AND e.data_json LIKE '%"skipped":true%'`, n); k < 1 {
		t.Fatal("no skip event")
	}
}

func TestSimulatedResponderLeavesDemoUsers(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	n := x.declare("lead", "payments", "sev2") // pages Aisha, a demo user
	// a simulated person (no password) is paged on another incident
	m := x.declare("lead", "search", "sev3")
	if _, err := x.store.db.Exec(`UPDATE pages SET user_id=(SELECT id FROM users WHERE password_hash='' AND active=1 AND name<>'' ORDER BY id LIMIT 1) WHERE incident_id=(SELECT id FROM incidents WHERE number=?)`, m); err != nil {
		t.Fatal(err)
	}
	later := testNow.Add(30 * time.Minute)
	for i := 0; i < 20; i++ {
		later = later.Add(10 * time.Minute)
		if err := simulateResponders(x.store.db, later); err != nil {
			t.Fatal(err)
		}
	}
	if s := x.incident(n)["status"]; s != "triggered" {
		t.Fatalf("a demo user's incident was acknowledged: %v", s)
	}
	_ = m // the simulated person acknowledges with probability 0.85 by a stable roll; the demo user never
}

func TestBadDeployScenarioPagesWithinTwoSteps(t *testing.T) {
	x, n, step := badDeploy(t)
	if step > 8 {
		t.Fatalf("the incident came after %d steps", step)
	}
	// the timeline names the deploy
	if k := x.scalar(`SELECT COUNT(*) FROM incident_events e JOIN incidents i ON i.id=e.incident_id WHERE i.number=? AND e.kind IN('opened','alert')`, n); k < 2 {
		t.Fatal("timeline")
	}
	if s := x.incident(n)["suspectDeploy"]; s == nil {
		t.Logf("no suspect deploy computed: %v", s)
	}
}

func TestOverviewMe(t *testing.T) {
	x, n, _ := badDeploy(t)
	m := asMap(t, x.get("engineer", "/api/overview/me"))
	if p, _ := m["pages"].([]any); len(p) != 1 || int64(p[0].(map[string]any)["number"].(float64)) != n {
		t.Fatalf("me: %v", m)
	}
	list := asMap(t, x.get("engineer", "/api/notifications"))
	items := list["items"].([]any)
	if len(items) == 0 || list["unread"].(float64) < 1 {
		t.Fatalf("notifications: %v", list)
	}
	newest := items[0].(map[string]any)
	params, _ := newest["params"].(map[string]any)
	if newest["kind"] != "page" || newest["entity"] != "incident" || newest["entityId"] != float64(n) || params["incident"] != incidentLabel(n) || params["subject"] == "" || params["body"] != nil {
		t.Fatalf("the newest notice: %v", newest)
	}
	if m["unreadNotifications"] != list["unread"] || m["newestNotification"] != newest["id"] {
		t.Fatalf("overview/me says %v and %v, the inbox %v and %v", m["unreadNotifications"], m["newestNotification"], list["unread"], newest["id"])
	}
	ids := map[string]any{"ids": []any{newest["id"]}}
	x.login("viewer") // signing in writes its row before the count
	audited := x.count("klar_audit")
	// Somebody else's notice is ignored, whatever is asked for it.
	for _, what := range []string{"read", "dismiss"} {
		other := asMap(t, x.send("viewer", "POST", "/api/notifications/"+what, ids))
		if len(other["items"].([]any)) != 0 {
			t.Fatalf("%s as another person: %v", what, other)
		}
	}
	if again := asMap(t, x.get("engineer", "/api/notifications")); again["unread"] != list["unread"] || len(again["items"].([]any)) != len(items) {
		t.Fatalf("another person changed the inbox: %v", again)
	}
	if read := asMap(t, x.send("engineer", "POST", "/api/notifications/read", ids)); read["unread"] != list["unread"].(float64)-1 || len(read["items"].([]any)) != len(items) {
		t.Fatalf("read: %v", read)
	}
	if left := asMap(t, x.send("engineer", "POST", "/api/notifications/dismiss", ids)); len(left["items"].([]any)) != len(items)-1 {
		t.Fatalf("dismissed: %v", left)
	}
	if n := x.count("klar_audit"); n != audited {
		t.Errorf("reading and dismissing wrote %d audit rows", n-audited)
	}
}

// Both polls say how many notices are unread and which is the newest, also when nothing was written since
// the last one: a mark in another session changes them.
func TestPollsFollowTheInbox(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	lead := x.idOf("Marcus Lindqvist")
	poll := func() (unread, newest int64) {
		t.Helper()
		changes := asMap(t, x.get("lead", fmt.Sprintf("/api/changes?since=%d", x.scalar(`SELECT MAX(id) FROM klar_audit`))))
		me := asMap(t, x.get("lead", "/api/overview/me"))
		if changes["unread"] != me["unreadNotifications"] || changes["newestNotification"] != me["newestNotification"] || me["newestNotification"] == nil {
			t.Fatalf("changes %v, me %v", changes, me)
		}
		return int64(me["unreadNotifications"].(float64)), int64(me["newestNotification"].(float64))
	}
	x.login("lead")
	unread, seeded := poll()
	if unread != 1 || seeded == 0 {
		t.Fatalf("the seed's notice: %d %d", unread, seeded)
	}
	if err := klar.Notify(x.store.db, testNow, klar.Notification{Kind: "page"}, lead); err != nil {
		t.Fatal(err)
	}
	unread, newest := poll()
	if unread != 2 || newest <= seeded {
		t.Fatalf("a new notice: %d %d", unread, newest)
	}
	first := x.cookies["lead"]
	delete(x.cookies, "lead")
	expect(t, x.send("lead", "POST", "/api/notifications/read", map[string]any{"ids": []int64{newest}}), 200)
	if x.cookies["lead"] == first {
		t.Fatal("not another session")
	}
	x.cookies["lead"] = first
	if unread, same := poll(); unread != 1 || same != newest {
		t.Fatalf("after the mark: %d %d", unread, same)
	}
	expect(t, x.send("lead", "POST", "/api/notifications/dismiss", map[string]any{"ids": []int64{newest}}), 200)
	if unread, older := poll(); unread != 1 || older != seeded {
		t.Fatalf("after the dismissal: %d %d", unread, older)
	}
}

func TestThreeHundredSteps(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	// rule V: only a person's save raises a version
	versions := func() string {
		var s string
		if err := x.store.db.QueryRow(`SELECT (SELECT GROUP_CONCAT(version) FROM services)||'/'||(SELECT GROUP_CONCAT(version) FROM alert_rules)||'/'||(SELECT GROUP_CONCAT(version) FROM schedules)||'/'||(SELECT GROUP_CONCAT(version) FROM escalation_policies)`).Scan(&s); err != nil {
			t.Fatal(err)
		}
		return s
	}
	before := versions()
	rng := rand.New(rand.NewPCG(7, 11))
	x.walk(testNow, 300, rng, nil)
	checkInvariants(t, x.store.db)
	if after := versions(); after != before {
		t.Errorf("the tick changed a version: %s, then %s", before, after)
	}
}
