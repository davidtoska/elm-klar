package main

import (
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"testing"
	"time"
)

// press sends a change as the client does after a lost answer: the same change has the same key, so what
// decides whether it is done or replayed is only whether the body is another (Klar.Api.Keys).
func (x *testServer) press(role, path string, body map[string]any) (w *httptest.ResponseRecorder, replayed bool) {
	x.t.Helper()
	raw, err := json.Marshal(body)
	if err != nil {
		x.t.Fatal(err)
	}
	key := fmt.Sprintf("press-%x", sha256.Sum256(append([]byte(role+path), raw...)))[:60]
	w = x.do(req{as: role, method: "POST", path: path, body: string(raw), key: key})
	return w, w.Header().Get("Idempotent-Replay") == "true"
}

func (x *testServer) done(role, path string, body map[string]any) {
	x.t.Helper()
	w, replayed := x.press(role, path, body)
	if w.Code >= 300 || replayed {
		x.t.Fatalf("%s %v: %d, replayed %v: %s", path, body, w.Code, replayed, w.Body.String())
	}
}

func (x *testServer) repeated(role, path string, body map[string]any) {
	x.t.Helper()
	if w, replayed := x.press(role, path, body); w.Code >= 300 || !replayed {
		x.t.Fatalf("%s %v is the same press and was not replayed: %d", path, body, w.Code)
	}
}

// Everything that happens to an incident changes what the client says it saw, so a change wanted once more
// after a lost answer is carried out. The version does not do that (rule V).
func TestTheSameChangeOfAnIncidentLater(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	n := x.declare("lead", "payments", "sev2")
	at := fmt.Sprintf("/api/incidents/%d/", n)
	seen := func() map[string]any {
		return map[string]any{"force": true, "seen": fmt.Sprint(int64(x.incident(n)["revision"].(float64)))}
	}
	status := func(want string) {
		t.Helper()
		if got := x.incident(n)["status"]; got != want {
			t.Fatalf("the incident is %v, want %s", got, want)
		}
	}

	first := seen()
	x.done("lead", at+"ack", first)
	x.repeated("lead", at+"ack", first)
	x.done("lead", at+"mitigate", seen())
	status("mitigated")
	first = seen()
	x.done("lead", at+"resolve", first)
	x.repeated("lead", at+"resolve", first)
	x.done("lead", at+"reopen", seen())
	status("acknowledged")
	x.done("lead", at+"mitigate", seen())
	status("mitigated")
	x.done("lead", at+"resolve", seen())
	status("resolved")
	x.done("lead", at+"reopen", seen())
	status("acknowledged")

	pages := func() int64 {
		return x.scalar(`SELECT COUNT(*) FROM pages WHERE incident_id=(SELECT id FROM incidents WHERE number=?)`, n)
	}
	for _, call := range []struct {
		path string
		more map[string]any
	}{{"escalate", nil}, {"responders", map[string]any{"userId": x.idOf("Aisha Rahman")}}} {
		for i := 0; i < 2; i++ {
			before := pages()
			body := map[string]any{"seen": seen()["seen"]}
			for k, v := range call.more {
				body[k] = v
			}
			x.done("lead", at+call.path, body)
			x.repeated("lead", at+call.path, body)
			if got := pages(); got != before+1 {
				t.Fatalf("%s number %d: %d pages, want one more than %d", call.path, i+1, got, before)
			}
		}
	}
}

// An alert opens a resolved incident again: the inbox, the banner's poll and the incident all say something
// new, so Acknowledge is not answered with the outcome of the one before.
func TestAcknowledgeAgainAfterAnAlertOpenedIt(t *testing.T) {
	x, clk := noisyPayments(t)
	aisha := x.idOf("Aisha Rahman")
	read := func() (int64, string) {
		t.Helper()
		_, open := x.inboxOf("engineer", "payments")
		if len(open) != 1 {
			t.Fatalf("%d open incidents", len(open))
		}
		in := open[0].Incident
		if got := int64(x.incident(in.Number)["revision"].(float64)); got != in.Revision {
			t.Fatalf("the incident says %d, the inbox %d", got, in.Revision)
		}
		return in.Number, fmt.Sprint(in.Revision)
	}
	n, first := read()
	at := fmt.Sprintf("/api/incidents/%d/ack", n)
	x.done("engineer", at, map[string]any{"seen": first})
	if code := x.act("engineer", n, "resolve", map[string]any{"force": true}); code != 200 {
		t.Fatalf("resolve: %d", code)
	}
	var event, rule, service int64
	if err := x.store.db.QueryRow(`SELECT e.id,e.rule_id,e.service_id FROM alert_events e JOIN incident_alerts ia ON ia.alert_event_id=e.id JOIN incidents i ON i.id=ia.incident_id WHERE i.number=? AND e.to_state='firing' ORDER BY e.id DESC LIMIT 1`, n).Scan(&event, &rule, &service); err != nil {
		t.Fatal(err)
	}
	if err := groupAlert(x.store.db, clk.now(), event, rule, service); err != nil {
		t.Fatal(err)
	}
	same, second := read()
	if same != n || second == first || x.incident(n)["status"] != "triggered" {
		t.Fatalf("incident %d was not opened again: %d, %s then %s", n, same, first, second)
	}
	x.mustExec(`INSERT INTO pages(incident_id,user_id,level,channel,sent_at,result) SELECT id,?,1,'push',?,'sent' FROM incidents WHERE number=?`, aisha, stamp(clk.now()), n)
	pages := asMap(t, x.get("engineer", "/api/overview/me"))["pages"].([]any)
	if len(pages) == 0 || fmt.Sprint(int64(pages[0].(map[string]any)["revision"].(float64))) != second {
		t.Fatalf("the banner's poll says %v, want revision %s", pages, second)
	}
	x.done("engineer", at, map[string]any{"seen": second})
	if got := x.incident(n)["status"]; got != "acknowledged" {
		t.Fatalf("after the second acknowledge: %v", got)
	}
}

// Acknowledge for a whole service names the alerts that were on the screen, so one that fired since is taken.
func TestAcknowledgeAllAgainAfterANewAlert(t *testing.T) {
	x, _ := noisyPayments(t)
	body := func() map[string]any {
		alerts, _ := x.inboxOf("engineer", "payments")
		ids := []int64{}
		for _, a := range alerts {
			ids = append(ids, *a.EventID)
		}
		return map[string]any{"serviceKey": "payments", "seen": fmt.Sprint(ids)}
	}
	first := body()
	x.done("engineer", "/api/alerts/ack", first)
	x.repeated("engineer", "/api/alerts/ack", first)
	x.createRule("lead", ruleBody("Inbox four", scopeOn("payments"), errorRateAbove("1"), nil))
	x.step(true, 1, 60)
	if alerts, _ := x.inboxOf("engineer", "payments"); len(alerts) != 1 {
		t.Fatalf("%d alerts after the new rule, want 1", len(alerts))
	}
	x.done("engineer", "/api/alerts/ack", body())
	if alerts, _ := x.inboxOf("engineer", "payments"); len(alerts) != 0 {
		t.Fatalf("%d alerts are left", len(alerts))
	}
}

// The other changes that say what was seen accept it, and are done again when it is another.
func TestSeenIsAcceptedWhereTheClientSendsIt(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	n := x.declare("lead", "payments", "sev3")
	x.done("lead", "/api/incidents/bulk", map[string]any{"action": "ack", "numbers": []int64{n}, "seen": "1 1000:1"})
	x.mustExec(`UPDATE incidents SET status='triggered' WHERE number=?`, n)
	x.done("lead", "/api/incidents/bulk", map[string]any{"action": "ack", "numbers": []int64{n}, "seen": "1 1000:2"})
	if got := x.incident(n)["status"]; got != "acknowledged" {
		t.Errorf("the second bulk acknowledge left it %v", got)
	}

	id := x.scalar(`SELECT id FROM error_groups WHERE status='unresolved' ORDER BY id LIMIT 1`)
	resolve := map[string]any{"status": "resolved", "ids": []int64{id}, "seen": "1 1:1"}
	x.done("engineer", "/api/errors/bulk", resolve)
	item := x.scalar(`SELECT id FROM action_items WHERE status='open' ORDER BY id LIMIT 1`)
	x.done("engineer", "/api/action-items/bulk", map[string]any{"action": "done", "ids": []int64{item}, "seen": "1 1:1"})
	x.done("engineer", "/api/simulator/scenarios", map[string]any{"scenario": "errorBurst", "service": "search", "seen": ""})

	at, _ := x.startPostmortem()
	ask := func() map[string]any {
		return map[string]any{"reviewerIds": []int64{x.idOf("Marcus Lindqvist")}, "seen": fmt.Sprint(asMap(t, x.get("engineer", at))["version"])}
	}
	x.done("engineer", at+"/request-review", ask())
	x.done("lead", at+"/review", map[string]any{"decision": "reject", "comment": "Not yet.", "seen": "2"})
	x.done("engineer", at+"/request-review", ask())
	if got := asMap(t, x.get("engineer", at))["status"]; got != "in_review" {
		t.Errorf("asked for a review once more, and it is %v", got)
	}
}

// "Silence for an hour" sends no moment: the press again after a lost answer is the same press, also when
// the clock has moved.
func TestSilenceFromNow(t *testing.T) {
	x, clk := noisyPayments(t)
	alerts, _ := x.inboxOf("engineer", "payments")
	body := map[string]any{"name": "One hour", "scope": json.RawMessage(scopeOn("payments")), "ruleId": *alerts[0].RuleID, "minutes": 60, "seen": fmt.Sprint(*alerts[0].EventID)}
	start := clk.now()
	x.done("engineer", "/api/silences", body)
	clk.advance(7 * time.Second)
	x.repeated("engineer", "/api/silences", body)
	var starts, ends string
	if err := x.store.db.QueryRow(`SELECT starts_at,ends_at FROM silences WHERE name='One hour'`).Scan(&starts, &ends); err != nil {
		t.Fatal(err)
	}
	if starts != stamp(start.Truncate(time.Second)) || ends != stamp(start.Truncate(time.Second).Add(time.Hour)) {
		t.Errorf("from %s to %s, want an hour from %s", starts, ends, stamp(start))
	}
	if n := x.scalar(`SELECT COUNT(*) FROM silences WHERE name='One hour'`); n != 1 {
		t.Errorf("%d silences, want 1", n)
	}
	for _, bad := range []map[string]any{{"minutes": -1}, {"minutes": 14*24*60 + 1}, {"minutes": 60, "startsAt": start.UnixMilli()}, {"minutes": 60, "endsAt": start.UnixMilli()}} {
		b := map[string]any{"name": "Bad", "scope": json.RawMessage(scopeOn("payments"))}
		for k, v := range bad {
			b[k] = v
		}
		w := x.send("engineer", "POST", "/api/silences", b)
		expect(t, w, 422)
		if fields, _ := asMap(t, w)["fields"].(map[string]any); fields["minutes"] == nil {
			t.Errorf("%v: %s", bad, w.Body.String())
		}
	}
	id := x.scalar(`SELECT id FROM silences WHERE name='One hour'`)
	body["version"] = 1
	expect(t, x.send("engineer", "PUT", fmt.Sprintf("/api/silences/%d", id), body), 422)
}
