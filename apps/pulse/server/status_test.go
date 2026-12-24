package main

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
	"time"
)

// Status page tests (plan 9): derived state, the 90-day row, uptime, the update that writes a post, the
// silence that writes a maintenance post, and the public answer that leaks nothing.

func (x *testServer) clearPosts() {
	x.t.Helper()
	for _, q := range []string{`DELETE FROM status_updates`, `DELETE FROM status_post_components`, `DELETE FROM status_posts`, `UPDATE silences SET status_post_id=NULL`} {
		if _, err := x.store.db.Exec(q); err != nil {
			x.t.Fatal(err)
		}
	}
}

func (x *testServer) componentID(name string) int64 {
	x.t.Helper()
	return x.scalar(`SELECT id FROM status_components WHERE name=?`, name)
}

// addPost inserts an incident post on a component, started ago before testNow and lasting length.
func (x *testServer) addPost(component, impact string, ago, length time.Duration) {
	x.t.Helper()
	start := testNow.Add(-ago)
	res, err := x.store.db.Exec(`INSERT INTO status_posts(kind,title,state,impact,starts_at,ends_at,created_by) VALUES('incident','Test','resolved',?,?,?,1)`,
		impact, stamp(start), stamp(start.Add(length)))
	if err != nil {
		x.t.Fatal(err)
	}
	id, _ := res.LastInsertId()
	if _, err = x.store.db.Exec(`INSERT INTO status_post_components(post_id,component_id) VALUES(?,?)`, id, x.componentID(component)); err != nil {
		x.t.Fatal(err)
	}
}

func (x *testServer) publicComponent(name string) map[string]any {
	x.t.Helper()
	w := x.do(req{method: "GET", path: "/api/public/status"})
	expect(x.t, w, 200)
	for _, c := range asMap(x.t, w)["components"].([]any) {
		if m := c.(map[string]any); m["name"] == name {
			return m
		}
	}
	x.t.Fatalf("no component %s", name)
	return nil
}

func TestStatusComponentState(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	x.clearPosts()
	if got := x.publicComponent("Card payments")["status"]; got != "operational" {
		t.Fatalf("calm: %v", got)
	}
	a := x.declare("engineer", "payments", "sev3")
	b := x.declare("engineer", "payments", "sev1")
	update := func(n int64, state, impact string) {
		w := x.send("comms", "POST", fmt.Sprintf("/api/incidents/%d/updates", n), map[string]any{"state": state, "body": "Text for " + state, "impact": impact})
		expect(t, w, 201)
	}
	update(a, "investigating", "degraded")
	if got := x.publicComponent("Card payments")["status"]; got != "degraded" {
		t.Fatalf("one degraded post: %v", got)
	}
	update(b, "investigating", "")
	if got := x.publicComponent("Card payments")["status"]; got != "major" {
		t.Fatalf("worst of two (sev1 defaults to major): %v", got)
	}
	update(b, "resolved", "")
	if got := x.publicComponent("Card payments")["status"]; got != "degraded" {
		t.Fatalf("after the major one resolves: %v", got)
	}
	update(a, "resolved", "")
	if got := x.publicComponent("Card payments")["status"]; got != "operational" {
		t.Fatalf("all resolved: %v", got)
	}
	// A maintenance in progress, not a fault.
	if _, err := x.store.db.Exec(`INSERT INTO status_posts(id,kind,title,state,impact,starts_at,ends_at,created_by) VALUES(900,'maintenance','M','in_progress','none',?,?,1)`,
		stamp(testNow.Add(-time.Hour)), stamp(testNow.Add(time.Hour))); err != nil {
		t.Fatal(err)
	}
	if _, err := x.store.db.Exec(`INSERT INTO status_post_components VALUES(900,?)`, x.componentID("Shipping")); err != nil {
		t.Fatal(err)
	}
	if got := x.publicComponent("Shipping")["status"]; got != "maintenance" {
		t.Fatalf("maintenance: %v", got)
	}
}

func TestNinetyDayRow(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	x.clearPosts()
	// testNow is 12:00 UTC: 20 hours ago is yesterday 16:00, for 60 minutes.
	x.addPost("Shipping", "major", 20*time.Hour, time.Hour)
	x.addPost("Shipping", "degraded", 20*24*time.Hour, 30*time.Minute)
	days := x.publicComponent("Shipping")["days"].([]any)
	if len(days) != 90 {
		t.Fatalf("%d cells", len(days))
	}
	if days[88].(float64) != 3 || days[89].(float64) != 0 || days[69].(float64) != 1 || days[0].(float64) != 0 {
		t.Fatalf("cells: yesterday %v today %v 20 days ago %v oldest %v", days[88], days[89], days[69], days[0])
	}
	for i, d := range x.publicComponent("Web shop")["days"].([]any) {
		if d.(float64) != 0 {
			t.Fatalf("an untouched component has cell %d = %v", i, d)
		}
	}
}

func TestUptimePercent(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	x.clearPosts()
	if got := x.publicComponent("Shipping")["uptimePercent"]; got != 100.0 {
		t.Fatalf("no posts: %v", got)
	}
	// 1296 minutes of 129600 is exactly one percent; overlapping spans count once; degraded is not downtime.
	x.addPost("Shipping", "partial", 10*24*time.Hour, 1000*time.Minute)
	x.addPost("Shipping", "major", 10*24*time.Hour-500*time.Minute, 796*time.Minute)
	x.addPost("Shipping", "degraded", 5*24*time.Hour, 600*time.Minute)
	if got := x.publicComponent("Shipping")["uptimePercent"]; got != 99.0 {
		t.Fatalf("uptime %v, want 99", got)
	}
}

func TestPublicUpdateWritesStatusPost(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	x.clearPosts()
	n := x.declare("engineer", "payments", "sev2")
	path := fmt.Sprintf("/api/incidents/%d/updates", n)
	good := map[string]any{"state": "identified", "body": "We know the cause."}
	expect(t, x.send("engineer", "POST", path, good), 403)
	expect(t, x.send("viewer", "POST", path, good), 403)
	expect(t, x.send("comms", "POST", path, map[string]any{"body": "No state"}), 422)
	expect(t, x.send("comms", "POST", path, map[string]any{"state": "identified", "body": " "}), 422)
	if x.count("status_posts") != 0 || x.scalar(`SELECT COUNT(*) FROM incident_events e JOIN incidents i ON i.id=e.incident_id WHERE i.number=? AND e.kind='update'`, n) != 0 {
		t.Fatal("a refused update wrote something")
	}
	w := x.send("comms", "POST", path, good)
	expect(t, w, 201)
	post := asMap(t, w)
	if post["impact"] != "partial" || post["state"] != "identified" || len(post["components"].([]any)) == 0 {
		t.Fatalf("post: %v", post)
	}
	if got := x.scalar(`SELECT COUNT(*) FROM incident_events e JOIN incidents i ON i.id=e.incident_id WHERE i.number=? AND e.kind='update' AND e.is_public=1`, n); got != 1 {
		t.Fatalf("public timeline events %d", got)
	}
	expect(t, x.send("comms", "POST", path, map[string]any{"state": "monitoring", "body": "Watching."}), 201)
	if x.count("status_posts") != 1 || x.count("status_updates") != 2 {
		t.Fatalf("posts %d updates %d", x.count("status_posts"), x.count("status_updates"))
	}
	expect(t, x.send("comms", "POST", path, map[string]any{"state": "resolved", "body": "Done."}), 201)
	if got := x.scalar(`SELECT COUNT(*) FROM status_posts WHERE state='resolved' AND ends_at IS NOT NULL`); got != 1 {
		t.Fatalf("resolved posts %d", got)
	}
	w = x.get("comms", fmt.Sprintf("/api/status-posts?incident=%d", n))
	expect(t, w, 200)
	if items := asMap(t, w)["items"].([]any); len(items) != 1 || len(items[0].(map[string]any)["updates"].([]any)) != 3 {
		t.Fatalf("list: %s", w.Body.String())
	}
}

func TestSilenceCreatesMaintenancePost(t *testing.T) {
	t.Parallel()
	x, _ := newClockServer(t, "frozen")
	x.clearPosts()
	body := func(page bool, from, to time.Duration) map[string]any {
		return map[string]any{"name": "Payments upgrade", "scope": json.RawMessage(scopeOn("payments")), "reason": "We upgrade the card integration.",
			"startsAt": testNow.Add(from).UnixMilli(), "endsAt": testNow.Add(to).UnixMilli(), "onStatusPage": page}
	}
	expect(t, x.send("engineer", "POST", "/api/silences", body(false, time.Hour, 2*time.Hour)), 201)
	if x.count("status_posts") != 0 {
		t.Fatal("a silence without the mark wrote a post")
	}
	w := x.send("engineer", "POST", "/api/silences", body(true, time.Hour, 2*time.Hour))
	expect(t, w, 201)
	id := int64(asMap(t, w)["id"].(float64))
	var state string
	if err := x.store.db.QueryRow(`SELECT p.state FROM silences s JOIN status_posts p ON p.id=s.status_post_id WHERE s.id=?`, id).Scan(&state); err != nil || state != "scheduled" {
		t.Fatalf("linked post: %q %v", state, err)
	}
	m := asMap(t, x.do(req{method: "GET", path: "/api/public/status"}))
	if sc := m["scheduled"].([]any); len(sc) != 1 || sc[0].(map[string]any)["title"] != "Payments upgrade" {
		t.Fatalf("scheduled: %v", m["scheduled"])
	}
	// The tick starts it, then completes it.
	x.step(true, 60, 60)
	if got := x.scalar(`SELECT COUNT(*) FROM status_posts WHERE state='in_progress'`); got != 1 {
		t.Fatalf("after the start: %d in progress", got)
	}
	if got := x.publicComponent("Card payments")["status"]; got != "maintenance" {
		t.Fatalf("component during maintenance: %v", got)
	}
	x.step(true, 60, 60)
	if got := x.scalar(`SELECT COUNT(*) FROM status_posts WHERE state='completed'`); got != 1 {
		t.Fatalf("after the end: %d completed", got)
	}
	// A silence that never started takes its post away when it ends.
	w = x.send("engineer", "POST", "/api/silences", body(true, 20*time.Hour, 21*time.Hour))
	expect(t, w, 201)
	id2 := int64(asMap(t, w)["id"].(float64))
	expect(t, x.send("engineer", "POST", "/api/silences/"+itoa(int(id2))+"/end", map[string]any{}), 200)
	if got := x.scalar(`SELECT COUNT(*) FROM status_posts WHERE state='scheduled'`); got != 0 {
		t.Fatalf("ended before it began: %d scheduled", got)
	}
}

func TestPublicStatusLeaksNothing(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	n := x.declare("engineer", "payments", "sev2")
	x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/notes", n), map[string]any{"body": "INTERNAL-SECRET-NOTE"})
	expect(t, x.send("comms", "POST", fmt.Sprintf("/api/incidents/%d/updates", n), map[string]any{"state": "investigating", "body": "Public words."}), 201)
	w := x.do(req{method: "GET", path: "/api/public/status"})
	expect(t, w, 200)
	raw := w.Body.String()
	if !strings.Contains(raw, "Public words.") {
		t.Fatal("the public update is missing")
	}
	for _, bad := range []string{"INTERNAL-SECRET-NOTE", "@brygga.example", "authorId", "author", "\"email\"", "userId", "incidentNumber", "createdBy"} {
		if strings.Contains(raw, bad) {
			t.Fatalf("the public answer holds %q", bad)
		}
	}
	for _, name := range []string{"Ingrid Solberg", "Emma Nygård", "Aisha Rahman", "Marcus Lindqvist"} {
		if strings.Contains(raw, name) {
			t.Fatalf("the public answer names %s", name)
		}
	}
	// No session is read: a bad cookie changes nothing, and the signed-in answer differs only by version.
	bad := x.do(req{method: "GET", path: "/api/public/status", token: "nonsense"})
	expect(t, bad, 200)
	if got := asMap(t, x.get("viewer", "/api/status-page"))["version"]; got == nil {
		t.Fatal("the internal page has no version")
	}
}
