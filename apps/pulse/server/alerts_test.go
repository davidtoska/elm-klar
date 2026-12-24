package main

import (
	"encoding/json"
	"math"
	"net/url"
	"testing"
	"time"
)

// ---- helpers ----

func scopeOn(service string) string  { return ruleJSON("all", condJSON("service", "is", service)) }
func errorRateAbove(v string) string { return ruleJSON("all", condJSON("error_rate", "gt", v)) }

// ruleBody is a valid alert rule body; over replaces or adds fields.
func ruleBody(name, scope, condition string, over map[string]any) map[string]any {
	b := map[string]any{
		"name": name, "description": "", "teamKey": "payments", "level": "warning",
		"scope": json.RawMessage(scope), "condition": json.RawMessage(condition),
		"agg": "avg", "windowMinutes": 1, "forMinutes": 0, "recoverMinutes": 5, "noData": "ok",
		"action": "notify", "runbookMd": "", "version": 1,
	}
	for k, v := range over {
		b[k] = v
	}
	return b
}

func (x *testServer) createRule(role string, body map[string]any) int64 {
	x.t.Helper()
	w := x.send(role, "POST", "/api/alert-rules", body)
	expect(x.t, w, 201)
	var out struct {
		ID int64 `json:"id"`
	}
	decodeBody(x.t, w, &out)
	return out.ID
}

func (x *testServer) stateOf(rule, service string) string {
	x.t.Helper()
	var st string
	err := x.store.db.QueryRow(`SELECT a.state FROM alert_states a JOIN alert_rules r ON r.id=a.rule_id JOIN services s ON s.id=a.service_id WHERE r.name=? AND s.key=?`, rule, service).Scan(&st)
	if err != nil {
		return "none"
	}
	return st
}

func (x *testServer) eventCount(rule, service string) int {
	x.t.Helper()
	var n int
	if err := x.store.db.QueryRow(`SELECT COUNT(*) FROM alert_events e JOIN alert_rules r ON r.id=e.rule_id JOIN services s ON s.id=e.service_id WHERE r.name=? AND s.key=?`, rule, service).Scan(&n); err != nil {
		x.t.Fatal(err)
	}
	return n
}

func (x *testServer) burst(service string) {
	x.t.Helper()
	expect(x.t, x.send("engineer", "POST", "/api/simulator/scenarios", map[string]string{"scenario": "errorBurst", "service": service}), 201)
}

// firingPayments is a frozen-clock server where "Error burst" on payments has run for two steps.
func firingPayments(t *testing.T) (*testServer, *simClock) {
	x, clk := newClockServer(t, "frozen")
	x.burst("payments")
	x.step(true, 1, 60)
	x.step(true, 1, 60)
	return x, clk
}

// ---- rule evaluation ----

func TestRuleEvalNested(t *testing.T) {
	// (cpu > 80 or not (memory <= 90 or saturation > 50)) and requests between 10 and 100
	raw := ruleJSON("all",
		map[string]any{"type": "group", "combinator": "any", "not": false, "children": []any{
			condJSON("cpu", "gt", "80"),
			map[string]any{"type": "group", "combinator": "any", "not": true, "children": []any{
				condJSON("memory", "lte", "90"),
				condJSON("saturation", "gt", "50"),
			}},
		}},
		condJSON("requests", "between", "10", "100"))
	n, err := parseRule(raw)
	if err != nil || n.validate(conditionFields, false) != nil {
		t.Fatalf("rule refused: %v %v", err, n.validate(conditionFields, false))
	}
	row := func(cpu, mem, sat, req float64) map[string]any {
		return map[string]any{"cpu": cpu, "memory": mem, "saturation": sat, "requests": req}
	}
	for _, c := range []struct {
		name string
		row  map[string]any
		want bool
	}{
		{"cpu alone", row(85, 10, 90, 50), true},
		{"memory and calm saturation", row(10, 95, 20, 50), true},
		{"memory with busy saturation", row(10, 95, 60, 50), false},
		{"outside the request band", row(85, 10, 10, 500), false},
		{"nothing holds", row(10, 10, 10, 50), false},
	} {
		if got := n.eval(conditionFields, c.row); got != c.want {
			t.Errorf("%s: %v, want %v", c.name, got, c.want)
		}
	}
	// Depth is limited to three groups; a fourth is refused, naming the problem.
	deep := ruleJSON("all", map[string]any{"type": "group", "combinator": "all", "children": []any{
		map[string]any{"type": "group", "combinator": "all", "children": []any{
			map[string]any{"type": "group", "combinator": "all", "children": []any{condJSON("cpu", "gt", "1")}}}}}})
	d, _ := parseRule(deep)
	if d.validate(conditionFields, false) == nil {
		t.Error("a rule four groups deep was accepted")
	}
	// A field outside the whitelist is refused.
	bad, _ := parseRule(ruleJSON("all", condJSON("disk", "gt", "1")))
	if bad.validate(conditionFields, false) == nil {
		t.Error("an unknown field was accepted")
	}
}

func TestAggOverWindow(t *testing.T) {
	series := func(vals ...float64) map[int64]float64 {
		m := map[int64]float64{}
		for i, v := range vals {
			m[int64(100+i)] = v
		}
		return m
	}
	pc := pointCache{
		{1, "cpu"}:      series(10, 20, 30, 40, 50),
		{1, "errors"}:   series(1, 1, 1, 1, 1),
		{1, "requests"}: series(100, 100, 100, 100, 0),
		{2, "requests"}: series(0, 0, 0),
	}
	near := func(a, b float64) bool { return math.Abs(a-b) < 1e-9 }
	for _, c := range []struct {
		agg    string
		window int64
		want   float64
	}{{"avg", 5, 30}, {"max", 5, 50}, {"min", 5, 10}, {"last", 5, 50}, {"avg", 3, 40}, {"min", 2, 40}, {"max", 1, 50}} {
		if got, ok := pc.windowValue(1, "cpu", c.agg, 104, c.window); !ok || !near(got, c.want) {
			t.Errorf("%s over %d: %v %v, want %v", c.agg, c.window, got, ok, c.want)
		}
	}
	// error_rate is the sum of errors over the sum of requests, whatever agg says.
	if got, ok := pc.windowValue(1, "error_rate", "max", 104, 5); !ok || !near(got, 100*5.0/400) {
		t.Errorf("error_rate %v %v", got, ok)
	}
	if got, ok := pc.windowValue(1, "error_rate", "avg", 104, 1); ok {
		// the newest minute has no requests: that is no data, not a division by zero
		t.Errorf("error_rate with no requests: %v", got)
	}
	if _, ok := pc.windowValue(2, "error_rate", "avg", 102, 3); ok {
		t.Error("a rate over zero requests must be no data")
	}
	if _, ok := pc.windowValue(1, "memory", "avg", 104, 5); ok {
		t.Error("a metric with no points must be no data")
	}
	if _, ok := pc.windowValue(1, "cpu", "avg", 300, 5); ok {
		t.Error("a window past the data must be no data")
	}
}

func TestPendingThenFiring(t *testing.T) {
	t.Parallel()
	x, _ := newClockServer(t, "frozen")
	x.createRule("engineer", ruleBody("Pending test", scopeOn("payments"), errorRateAbove("5"), map[string]any{"forMinutes": 3}))
	x.burst("payments")
	want := []string{"pending", "pending", "pending", "firing", "firing"}
	for i, w := range want {
		x.step(true, 1, 60)
		if got := x.stateOf("Pending test", "payments"); got != w {
			t.Fatalf("step %d: %s, want %s", i+1, got, w)
		}
	}
	if n := x.eventCount("Pending test", "payments"); n != 1 {
		t.Fatalf("%d events, want one (into firing)", n)
	}
}

func TestForZeroFiresAtOnce(t *testing.T) {
	t.Parallel()
	x, _ := newClockServer(t, "frozen")
	if got := x.stateOf("Payments error rate", "payments"); got != "ok" {
		t.Fatalf("before the burst: %s", got)
	}
	seeded := x.eventCount("Payments error rate", "payments") // the seeded history has its own events
	x.burst("payments")
	x.step(true, 1, 60)
	if got := x.stateOf("Payments error rate", "payments"); got != "firing" {
		t.Fatalf("after one step: %s", got)
	}
	x.step(true, 1, 60)
	if got := x.stateOf("Payments error rate", "payments"); got != "firing" || x.eventCount("Payments error rate", "payments") != seeded+1 {
		t.Fatalf("after two steps: %s with %d events (seeded %d)", got, x.eventCount("Payments error rate", "payments"), seeded)
	}
}

func TestNoFlapNearThreshold(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	id := x.createRule("admin", ruleBody("Flap test", scopeOn("payments"), ruleJSON("all", condJSON("cpu", "gt", "50")), map[string]any{"recoverMinutes": 3}))
	rules, err := loadAlertRules(x.store.db)
	if err != nil {
		t.Fatal(err)
	}
	var mine []*alertRule
	for _, r := range rules {
		if r.id == id {
			mine = append(mine, r)
		}
	}
	var sid int64
	x.store.db.QueryRow(`SELECT id FROM services WHERE key='payments'`).Scan(&sid)
	pts := pointCache{{sid, "cpu"}: map[int64]float64{}}
	e, err := newEvaluator(x.store.db, mine, pts, testNow)
	if err != nil {
		t.Fatal(err)
	}
	// Above, below, above, then below for good: firing stays until it has been below for 3 minutes.
	values := []float64{60, 40, 60, 40, 40, 40, 40}
	wantState := []string{"firing", "firing", "firing", "firing", "firing", "firing", "ok"}
	for i, v := range values {
		at := testNow.Add(time.Duration(i) * time.Minute)
		pts[pointKey{sid, "cpu"}][minuteOf(at)] = v
		if err = e.step(at); err != nil {
			t.Fatal(err)
		}
		if got := x.stateOf("Flap test", "payments"); got != wantState[i] {
			t.Fatalf("minute %d (value %v): %s, want %s", i, v, got, wantState[i])
		}
	}
	if n := x.eventCount("Flap test", "payments"); n != 2 {
		t.Fatalf("%d events, want 2 (firing, recovered)", n)
	}
}

func TestSilenceSuppresses(t *testing.T) {
	t.Parallel()
	x, _ := newClockServer(t, "frozen")
	w := x.send("engineer", "POST", "/api/silences", map[string]any{
		"name": "Payments maintenance", "scope": json.RawMessage(scopeOn("payments")), "reason": "Planned",
		"startsAt": testNow.Add(-time.Minute).UnixMilli(), "endsAt": testNow.Add(time.Hour).UnixMilli(),
	})
	expect(t, w, 201)
	id := int64(asMap(t, w)["id"].(float64))
	seeded := x.eventCount("Payments error rate", "payments")
	x.burst("payments")
	x.step(true, 2, 60)
	if got := x.stateOf("Payments error rate", "payments"); got != "silenced" {
		t.Fatalf("under a silence: %s", got)
	}
	if n := x.eventCount("Payments error rate", "payments") - seeded; n != 0 {
		t.Fatalf("a silenced alert wrote %d events", n)
	}
	// Ending the silence lets the alert fire at once (the condition still holds).
	expect(t, x.send("engineer", "POST", "/api/silences/"+itoa(int(id))+"/end", map[string]any{}), 200)
	expect(t, x.send("engineer", "POST", "/api/silences/"+itoa(int(id))+"/end", map[string]any{}), 409)
	x.step(true, 1, 60)
	if got := x.stateOf("Payments error rate", "payments"); got != "firing" || x.eventCount("Payments error rate", "payments") != seeded+1 {
		t.Fatalf("after the silence: %s with %d events (seeded %d)", got, x.eventCount("Payments error rate", "payments"), seeded)
	}
}

func TestSilenceRules(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	good := func(over map[string]any) map[string]any {
		b := map[string]any{"name": "S", "scope": json.RawMessage(scopeOn("payments")), "reason": "",
			"startsAt": testNow.UnixMilli(), "endsAt": testNow.Add(time.Hour).UnixMilli()}
		for k, v := range over {
			b[k] = v
		}
		return b
	}
	expect(t, x.send("viewer", "POST", "/api/silences", good(nil)), 403)
	expect(t, x.send("engineer", "POST", "/api/silences", good(map[string]any{"endsAt": testNow.Add(15 * 24 * time.Hour).UnixMilli()})), 422)
	expect(t, x.send("engineer", "POST", "/api/silences", good(map[string]any{"endsAt": testNow.UnixMilli()})), 422)
	expect(t, x.send("engineer", "POST", "/api/silences", good(map[string]any{"scope": json.RawMessage(ruleJSON("all"))})), 422)
	expect(t, x.send("engineer", "POST", "/api/silences", good(map[string]any{"ruleId": 9999})), 422)
	w := x.get("comms", "/api/silences?state=active")
	expect(t, w, 200)
	m := asMap(t, w)
	if len(m["items"].([]any)) != 1 {
		t.Fatalf("active silences: %v", m["items"])
	}
	w = x.get("comms", "/api/silences?pageSize=50")
	if len(asMap(t, w)["items"].([]any)) != 4 {
		t.Fatalf("silences: %s", w.Body.String())
	}
}

func TestNoDataPolicy(t *testing.T) {
	t.Parallel()
	x, _ := newClockServer(t, "frozen")
	expect(t, x.send("admin", "POST", "/api/services", map[string]any{"key": "ghost-svc", "name": "Ghost", "kind": "service", "tier": 3, "teamKey": "payments", "tags": []string{}, "dependsOn": []any{}}), 201)
	x.createRule("admin", ruleBody("Ghost quiet", scopeOn("ghost-svc"), errorRateAbove("5"), map[string]any{"noData": "ok"}))
	x.createRule("admin", ruleBody("Ghost loud", scopeOn("ghost-svc"), errorRateAbove("5"), map[string]any{"noData": "alert"}))
	x.step(true, 1, 60)
	if got := x.stateOf("Ghost quiet", "ghost-svc"); got != "ok" {
		t.Errorf("no data with policy ok: %s", got)
	}
	if got := x.stateOf("Ghost loud", "ghost-svc"); got != "firing" {
		t.Errorf("no data with policy alert: %s", got)
	}
}

func TestTickDoesNotBumpVersion(t *testing.T) {
	t.Parallel()
	x, _ := newClockServer(t, "frozen")
	version := func(path string) float64 { return asMap(t, x.get("admin", path))["version"].(float64) }
	sv, rv := version("/api/services/payments"), 0.0
	var ruleID int64
	x.store.db.QueryRow(`SELECT id FROM alert_rules WHERE name='Payments error rate'`).Scan(&ruleID)
	rv = version("/api/alert-rules/" + itoa(int(ruleID)))
	x.burst("payments")
	x.step(true, 2, 60)
	if got := asMap(t, x.get("admin", "/api/services/payments"))["status"]; got != "outage" {
		t.Fatalf("payments reads %v while its rule fires", got)
	}
	if version("/api/services/payments") != sv || version("/api/alert-rules/"+itoa(int(ruleID))) != rv {
		t.Fatal("a tick changed a version")
	}
	// The list agrees, and the overview tile counts the firing alerts.
	tile := asMap(t, x.get("viewer", "/api/overview/tiles/alerts"))
	if tile["value"].(float64) < 2 {
		t.Fatalf("alerts tile: %v", tile)
	}
	// Recovery: after the fault ends and the recovery time passes the status is operational again.
	x.step(true, 30, 60)
	if got := asMap(t, x.get("admin", "/api/services/payments"))["status"]; got != "operational" {
		t.Fatalf("payments reads %v after the fault", got)
	}
}

// ---- acknowledge ----

func firstFiring(t *testing.T, x *testServer) int {
	t.Helper()
	w := x.get("engineer", "/api/alerts?service=payments&pageSize=50")
	expect(t, w, 200)
	items := asMap(t, w)["items"].([]any)
	if len(items) == 0 {
		t.Fatalf("nothing firing on payments: %s", w.Body.String())
	}
	return int(items[0].(map[string]any)["id"].(float64))
}

func TestAlertAckTwice(t *testing.T) {
	x, _ := firingPayments(t)
	id := firstFiring(t, x)
	path := "/api/alerts/" + itoa(id) + "/ack"
	w := x.send("engineer", "POST", path, map[string]any{})
	expect(t, w, 200)
	if asMap(t, w)["ackedBy"] != "Aisha Rahman" {
		t.Fatalf("acked by: %s", w.Body.String())
	}
	w = x.send("lead", "POST", path, map[string]any{})
	expect(t, w, 409)
	m := asMap(t, w)
	if m["code"] != "alreadyAcknowledged" || m["message"] == "" {
		t.Fatalf("second ack: %s", w.Body.String())
	}
	expect(t, x.send("viewer", "POST", path, map[string]any{}), 403)
	expect(t, x.send("engineer", "POST", "/api/alerts/999999/ack", map[string]any{}), 404)
	if got := asMap(t, x.get("engineer", "/api/alerts?acked=0&service=payments"))["total"].(float64); got != 0 {
		t.Fatalf("%v unacknowledged payments alerts after the ack", got)
	}
}

func TestAlertUnack(t *testing.T) {
	x, clk := firingPayments(t)
	id := firstFiring(t, x)
	ack := func(role string) {
		expect(t, x.send(role, "POST", "/api/alerts/"+itoa(id)+"/ack", map[string]any{}), 200)
	}
	body := map[string]int{"eventId": id}
	expect(t, x.send("engineer", "POST", "/api/alerts/unack", body), 409) // not acknowledged yet
	ack("engineer")
	expect(t, x.send("lead", "POST", "/api/alerts/unack", body), 403) // only the person who acknowledged
	expect(t, x.send("engineer", "POST", "/api/alerts/unack", body), 200)
	if asMap(t, x.get("engineer", "/api/alerts?service=payments"))["items"].([]any)[0].(map[string]any)["ackedBy"] != nil {
		t.Fatal("still acknowledged after unack")
	}
	ack("lead")
	clk.advance(11 * time.Second)
	expect(t, x.send("lead", "POST", "/api/alerts/unack", body), 409) // more than 10 seconds
}

// ---- rules: save, conflict, filter ----

func TestRuleSaveRejectsEmptyScope(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	post := func(over map[string]any) map[string]any {
		w := x.send("admin", "POST", "/api/alert-rules", ruleBody("Bad", scopeOn("payments"), errorRateAbove("5"), over))
		expect(t, w, 422)
		return asMap(t, w)["fields"].(map[string]any)
	}
	if f := post(map[string]any{"scope": json.RawMessage(ruleJSON("all"))}); f["scope"] == nil {
		t.Errorf("empty scope: %v", f)
	}
	if f := post(map[string]any{"scope": json.RawMessage(ruleJSON("all", condJSON("service", "is")))}); f["scope"] == nil {
		t.Errorf("a scope condition without a value: %v", f)
	}
	if f := post(map[string]any{"scope": json.RawMessage(scopeOn("no-such-service"))}); f["scope"] == nil {
		t.Errorf("a scope that matches nothing: %v", f)
	}
	if f := post(map[string]any{"scope": json.RawMessage(ruleJSON("all", condJSON("status", "is", "outage")))}); f["scope"] == nil {
		t.Errorf("a scope field outside the whitelist: %v", f)
	}
	if f := post(map[string]any{"condition": json.RawMessage(ruleJSON("all"))}); f["condition"] == nil {
		t.Errorf("empty condition: %v", f)
	}
	if f := post(map[string]any{"condition": json.RawMessage(ruleJSON("all", condJSON("disk", "gt", "1")))}); f["condition"] == nil {
		t.Errorf("condition field outside the whitelist: %v", f)
	}
	if f := post(map[string]any{"action": "page"}); f["incidentSeverity"] == nil {
		t.Errorf("page without a severity: %v", f)
	}
	if f := post(map[string]any{"windowMinutes": 7, "forMinutes": 61, "recoverMinutes": 31, "agg": "median"}); f["windowMinutes"] == nil || f["forMinutes"] == nil || f["recoverMinutes"] == nil || f["agg"] == nil {
		t.Errorf("ranges: %v", f)
	}
	if x.count("alert_rules") != 8 {
		t.Fatalf("a refused rule was saved: %d rules", x.count("alert_rules"))
	}
	// A rule outside the person's team is refused with the team's name.
	w := x.send("engineer", "POST", "/api/alert-rules", ruleBody("Foreign", scopeOn("payments"), errorRateAbove("5"), map[string]any{"teamKey": "storefront"}))
	expect(t, w, 403)
	if asMap(t, w)["code"] != "notYourTeam" {
		t.Fatalf("foreign team: %s", w.Body.String())
	}
	expect(t, x.send("viewer", "POST", "/api/alert-rules", ruleBody("Viewer", scopeOn("payments"), errorRateAbove("5"), nil)), 403)
}

func TestRuleConflict409(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	id := x.createRule("engineer", ruleBody("Conflict test", scopeOn("payments"), errorRateAbove("5"), nil))
	path := "/api/alert-rules/" + itoa(int(id))
	w := x.send("engineer", "PUT", path, ruleBody("Conflict test 2", scopeOn("payments"), errorRateAbove("6"), nil))
	expect(t, w, 200)
	if asMap(t, w)["version"].(float64) != 2 {
		t.Fatalf("version after save: %s", w.Body.String())
	}
	w = x.send("lead", "PUT", path, ruleBody("Conflict test 3", scopeOn("payments"), errorRateAbove("7"), nil))
	expect(t, w, 409)
	m := asMap(t, w)
	if m["code"] != "conflict" || m["current"].(map[string]any)["name"] != "Conflict test 2" {
		t.Fatalf("conflict body: %s", w.Body.String())
	}
	// The switch is a person's change too: it needs the current version and bumps it.
	expect(t, x.send("engineer", "PATCH", path+"/enabled", map[string]any{"enabled": false, "version": 1}), 409)
	w = x.send("engineer", "PATCH", path+"/enabled", map[string]any{"enabled": false, "version": 2})
	expect(t, w, 200)
	if m = asMap(t, w); m["enabled"] != false || m["version"].(float64) != 3 {
		t.Fatalf("after the switch: %s", w.Body.String())
	}
	expect(t, x.send("engineer", "DELETE", path, nil), 204)
	expect(t, x.get("engineer", path), 404)
}

func TestAlertRulesByService(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	names := func(path string) map[string]bool {
		w := x.get("comms", path)
		expect(t, w, 200)
		out := map[string]bool{}
		for _, it := range asMap(t, w)["items"].([]any) {
			out[it.(map[string]any)["name"].(string)] = true
		}
		return out
	}
	p := names("/api/alert-rules?service=payments&pageSize=100")
	if !p["Payments error rate"] || !p["Tier 1 error rate"] || p["Shipping error rate"] || p["card-acquirer error rate"] {
		t.Fatalf("rules holding payments: %v", p)
	}
	s := names("/api/alert-rules?service=shipping&pageSize=100")
	if !s["Shipping error rate"] || s["Payments error rate"] {
		t.Fatalf("rules holding shipping: %v", s)
	}
	expect(t, x.get("comms", "/api/alert-rules?service=nope"), 422)
	if all := names("/api/alert-rules?pageSize=100"); len(all) != 8 {
		t.Fatalf("%d rules in the small seed", len(all))
	}
	if crit := names("/api/alert-rules?level=critical&pageSize=100"); crit["Image proxy p95"] {
		t.Fatalf("level filter: %v", crit)
	}
	expect(t, x.get("comms", "/api/alert-rules?level=loud"), 422)
	if x.get("comms", "/api/alert-rules").Code != 200 {
		t.Fatal("comms reads rules")
	}
	// The detail carries the states per service and the events of a rule are paged.
	var id int64
	x.store.db.QueryRow(`SELECT id FROM alert_rules WHERE name='Shipping error rate'`).Scan(&id)
	d := asMap(t, x.get("comms", "/api/alert-rules/"+itoa(int(id))))
	states := d["states"].([]any)
	if len(states) != 1 || states[0].(map[string]any)["state"] != "firing" {
		t.Fatalf("shipping rule states: %v", states)
	}
	ev := asMap(t, x.get("comms", "/api/alert-rules/"+itoa(int(id))+"/events"))
	if ev["total"].(float64) < 1 {
		t.Fatalf("events: %v", ev)
	}
}

// TestAlertRulesRuleFilter: the filter bar of the rule list travels as rule= (level, action, team).
func TestAlertRulesRuleFilter(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	filter := `{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"level","operator":"is","values":["critical"]}]}`
	w := x.get("comms", "/api/alert-rules?pageSize=100&rule="+url.QueryEscape(filter))
	expect(t, w, 200)
	items := asMap(t, w)["items"].([]any)
	if len(items) == 0 {
		t.Fatal("no critical rule")
	}
	for _, it := range items {
		if it.(map[string]any)["level"] != "critical" {
			t.Fatalf("rule filter let through %v", it)
		}
	}
	bad := `{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"nope","operator":"is","values":["x"]}]}`
	expect(t, x.get("comms", "/api/alert-rules?rule="+url.QueryEscape(bad)), 422)
}

// TestSeedRuleCatalogue checks the full catalogue of plan 3.4 without seeding a million lines: 48 rules,
// the long name at position 12 of the full seed, every scope and condition valid, and the 8 starred.
func TestSeedRuleCatalogue(t *testing.T) {
	var svcs []ruleSeedService
	teams := map[string]string{"storefront": "Storefront", "checkout": "Checkout", "payments": "Payments", "fulfilment": "Fulfilment", "platform": "Platform", "data": "Data"}
	for _, s := range seedServices {
		svcs = append(svcs, ruleSeedService{s.key, s.team, s.kind, s.tier})
	}
	list := buildSeedRules(svcs, teams)
	if len(list) != 48 {
		t.Fatalf("%d rules, want 48", len(list))
	}
	small := 0
	for _, r := range list {
		if r.smallOnly {
			small++
		}
		scope, err := parseRule(r.scope)
		cond, err2 := parseRule(r.cond)
		if err != nil || err2 != nil || scope.validate(scopeFields, false) != nil || cond.validate(conditionFields, false) != nil ||
			scope.completeConditions() == 0 || cond.completeConditions() == 0 {
			t.Errorf("rule %q is not valid", r.name)
		}
		if r.act == "page" && r.severity == "" {
			t.Errorf("rule %q pages without a severity", r.name)
		}
	}
	if small != 8 {
		t.Errorf("%d rules marked for the small seed, want 8", small)
	}
	if long := list[len(list)-1]; len([]rune(long.name)) != 120 {
		t.Errorf("long name has %d characters", len([]rune(long.name)))
	}
}

func TestSeedAlerts(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	if n := x.count("alert_rules"); n != 8 {
		t.Fatalf("%d rules in the small seed", n)
	}
	if n := x.count("silences"); n != 4 {
		t.Fatalf("%d silences", n)
	}
	// What the scripted faults of the last hour should have set off, and nothing that has ended.
	for rule, service := range map[string]string{"Shipping error rate": "shipping", "Image proxy p95": "image-proxy"} {
		if got := x.stateOf(rule, service); got != "firing" {
			t.Errorf("%s on %s: %s", rule, service, got)
		}
	}
	if got := x.stateOf("Payments error rate", "payments"); got != "ok" {
		t.Errorf("payments starts green: %s", got)
	}
	var firing int
	x.store.db.QueryRow(`SELECT COUNT(*) FROM alert_states WHERE state='firing'`).Scan(&firing)
	if firing < 2 {
		t.Errorf("%d alerts firing at the test clock, want at least 2", firing)
	}
	// Service status follows the alerts: shipping fails (critical), image-proxy is degraded (warning).
	status := map[string]string{}
	rows, _ := x.store.db.Query(`SELECT s.key,st.status FROM service_status st JOIN services s ON s.id=st.service_id`)
	for rows.Next() {
		var k, v string
		rows.Scan(&k, &v)
		status[k] = v
	}
	rows.Close()
	if status["shipping"] != "outage" || status["image-proxy"] != "degraded" || status["legacy-batch"] != "maintenance" || status["payments"] != "operational" {
		t.Fatalf("statuses: %v", status)
	}
}
