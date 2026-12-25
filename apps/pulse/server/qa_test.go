package main

import (
	"encoding/json"
	"fmt"
	"math"
	"strings"
	"testing"
	"time"
)

// What two testers found by using the app with every role, kept as tests. Small seed, frozen clock
// 13 December 2026 12:00 UTC.

func (x *testServer) items(role, path string) []map[string]any {
	x.t.Helper()
	w := x.get(role, path)
	expect(x.t, w, 200)
	var page struct{ Items []map[string]any }
	decodeBody(x.t, w, &page)
	return page.Items
}

func TestServicesListCountsOpenIncidents(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	open := 0
	for _, row := range x.items("viewer", "/api/services?pageSize=100") {
		key := row["key"].(string)
		detail := asMap(t, x.get("viewer", "/api/services/"+key))
		if row["openIncidents"] != detail["openIncidents"] {
			t.Errorf("%s: the list says %v, the service %v", key, row["openIncidents"], detail["openIncidents"])
		}
		if (key == "shipping" || key == "invoicing") && row["openIncidents"].(float64) != 1 {
			t.Errorf("%s: %v open incidents", key, row["openIncidents"])
		}
		open += int(row["openIncidents"].(float64))
	}
	if open < 2 {
		t.Fatalf("%d open incidents in the list", open)
	}
}

func TestServiceSearchPutsTheNameFirst(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	rows := x.items("engineer", "/api/services?sort=match&dir=asc&q=Payments")
	if len(rows) < 2 || rows[0]["key"] != "payments" {
		t.Fatalf("search for payments: %v", rows)
	}
	if rows = x.items("engineer", "/api/services?sort=match&dir=asc&q=card-a"); len(rows) == 0 || rows[0]["key"] != "card-acquirer" {
		t.Fatalf("search for card-a: %v", rows)
	}
}

func TestOldWindowReadsTheHours(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	read := func(since, until time.Time) (step float64, values int) {
		w := x.get("viewer", fmt.Sprintf("/api/metrics/query?metric=error_rate&services=payments&since=%d&until=%d", ms(since), ms(until)))
		expect(t, w, 200)
		m := asMap(t, w)
		for _, v := range m["series"].([]any)[0].(map[string]any)["values"].([]any) {
			if v != nil {
				values++
			}
		}
		return m["step"].(float64), values
	}
	old := testNow.Add(-28 * 24 * time.Hour)
	if step, n := read(old, old.Add(4*time.Hour)); step != 3600 || n != 4 {
		t.Errorf("four hours a month ago: step %v, %d values", step, n)
	}
	if step, n := read(testNow.Add(-24*time.Hour), testNow); step != 600 || n < 140 {
		t.Errorf("the last day: step %v, %d values", step, n)
	}
}

func TestSimulatorChainFillsIn(t *testing.T) {
	x, n, _ := badDeploy(t)
	chain := asMap(t, x.get("engineer", "/api/simulator"))["chain"].([]any)
	last := 0.0
	for _, raw := range chain {
		step := raw.(map[string]any)
		at, ok := step["at"].(float64)
		if !ok || step["ref"] == "" {
			t.Fatalf("%v has no time or reference: %v", step["key"], chain)
		}
		if at < last {
			t.Fatalf("%v is before the step above it: %v", step["key"], chain)
		}
		last = at
		if k := step["key"]; (k == "incident" || k == "page") && step["ref"] != fmt.Sprint(n) {
			t.Fatalf("%v opens %v, want %d", k, step["ref"], n)
		}
	}
	if len(chain) != 6 {
		t.Fatalf("chain: %v", chain)
	}
}

// One alert that recovers is one line in the timeline; "All n" is for several.
func TestOneRecoveryOneEvent(t *testing.T) {
	x, n, _ := badDeploy(t)
	id := x.scalar(`SELECT id FROM incidents WHERE number=?`, n)
	x.mustExec(`DELETE FROM incident_alerts WHERE incident_id=? AND alert_event_id<>(SELECT MIN(alert_event_id) FROM incident_alerts WHERE incident_id=?)`, id, id)
	rule := x.scalar(`SELECT e.rule_id FROM alert_events e JOIN incident_alerts ia ON ia.alert_event_id=e.id WHERE ia.incident_id=?`, id)
	service := x.scalar(`SELECT e.service_id FROM alert_events e JOIN incident_alerts ia ON ia.alert_event_id=e.id WHERE ia.incident_id=?`, id)
	x.mustExec(`UPDATE alert_states SET state='ok' WHERE rule_id=? AND service_id=?`, rule, service)
	if err := alertRecovered(x.store.db, testNow.Add(20*time.Minute), rule, service); err != nil {
		t.Fatal(err)
	}
	if got := x.scalar(`SELECT COUNT(*) FROM incident_events WHERE incident_id=? AND kind='recovered'`, id); got != 1 {
		t.Fatalf("%d recovered events", got)
	}
}

func TestDecimalCommaInARule(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	id := x.createRule("admin", ruleBody("Comma", scopeOn("payments"), errorRateAbove("2,5"), nil))
	cond, _ := json.Marshal(asMap(t, x.get("admin", fmt.Sprintf("/api/alert-rules/%d", id)))["condition"])
	if !strings.Contains(string(cond), `"2.5"`) || !strings.Contains(string(cond), `"not"`) {
		t.Fatalf("stored %s", cond)
	}
	w := x.send("admin", "POST", "/api/alert-rules", ruleBody("Word", scopeOn("payments"), errorRateAbove("many"), nil))
	expect(t, w, 422)
	if text := asMap(t, w)["fields"].(map[string]any)["condition"].(string); strings.Contains(text, "error_rate") || !strings.Contains(text, "many") {
		t.Fatalf("message %q", text)
	}
	expect(t, x.send("admin", "POST", "/api/alert-rules/preview", map[string]any{"scope": json.RawMessage(scopeOn("payments")), "condition": json.RawMessage(errorRateAbove("0,3")),
		"agg": "avg", "windowMinutes": 5, "forMinutes": 1, "recoverMinutes": 5}), 200)
}

// The words of a refusal stand on their own in a bulk answer: which incident, why, and no question.
func TestResolveRefusalText(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	w := x.send("lead", "POST", "/api/incidents/bulk", map[string]any{"action": "resolve", "numbers": []int{1008, 1011}})
	expect(t, w, 200)
	reasons := map[float64]string{}
	for _, raw := range asMap(t, w)["skipped"].([]any) {
		s := raw.(map[string]any)
		reasons[s["number"].(float64)] = s["reason"].(string)
	}
	if reasons[1011] != "1 linked alert is still firing." || reasons[1008] != "INC-1008 is already resolved." {
		t.Fatalf("reasons: %v", reasons)
	}
	w = x.send("lead", "POST", "/api/incidents/bulk", map[string]any{"action": "resolve", "numbers": []int{1011}, "force": true})
	expect(t, w, 200)
	if done := asMap(t, w)["done"].([]any); len(done) != 1 {
		t.Fatalf("forced: %v", w.Body.String())
	}
}

func TestShiftsAreWhole(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	// Aisha is on call until Monday 09:00 Oslo; the shift began before the day that is asked for.
	r := x.shifts("viewer", 1, utc(2026, 12, 13, 12, 0), utc(2026, 12, 15, 0, 0))
	first, last := r.Final[0], r.Final[len(r.Final)-1]
	if first.User.Name != "Aisha Rahman" || first.StartsAt >= ms(utc(2026, 12, 13, 12, 0)) || last.EndsAt <= ms(utc(2026, 12, 15, 0, 0)) {
		t.Fatalf("cut at the edges: %+v ... %+v", first, last)
	}
	oslo, _ := time.LoadLocation("Europe/Oslo")
	mine := x.items("admin", "/api/oncall/mine")
	if len(mine) < 3 {
		t.Fatalf("mine: %v", mine)
	}
	starts, ends := mine[0]["startsAt"].(float64), mine[len(mine)-1]["endsAt"].(float64)
	for _, edge := range []float64{starts, ends} {
		if at := time.UnixMilli(int64(edge)).In(oslo); at.Hour() != 9 || at.Minute() != 0 {
			t.Errorf("a shift is cut at %v", at)
		}
	}
	ics := x.get("admin", "/api/oncall/mine.ics").Body.String()
	if strings.Contains(ics, "DTSTART:20261213T120000Z") || !strings.Contains(ics, "DTSTART:20261213T080000Z") {
		t.Fatalf("calendar: %.400s", ics)
	}
	// An override that is over cuts the shift it stood in.
	x.mustExec(`INSERT INTO overrides(schedule_id,user_id,starts_at,ends_at,reason,created_by) VALUES(1,5,?,?,'',1)`, stamp(utc(2026, 12, 13, 9, 0)), stamp(utc(2026, 12, 13, 10, 0)))
	if r = x.shifts("viewer", 1, utc(2026, 12, 13, 12, 0), utc(2026, 12, 15, 0, 0)); r.Final[0].StartsAt != ms(utc(2026, 12, 13, 10, 0)) {
		t.Fatalf("after an override: %+v", r.Final[0])
	}
}

// Nobody is paged for a closed account, so nobody is shown for it.
func TestDeactivatedPersonIsNotOnCall(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	aisha := x.userID("Aisha")
	duties := asMap(t, x.get("admin", userPath(aisha)))["duties"].([]any)
	if len(duties) == 0 || duties[0].(map[string]any)["now"] != true {
		t.Fatalf("duties: %v", duties)
	}
	expect(t, x.send("admin", "POST", userPath(aisha)+"/deactivate", map[string]any{}), 200)
	if e := x.nowFor("Payments primary"); !e.Gap || e.Current != nil {
		t.Fatalf("still on call: %+v", e.Current)
	}
	policy := x.scalar(`SELECT policy_id FROM services WHERE key='payments'`)
	level := asMap(t, x.get("admin", fmt.Sprintf("/api/policies/%d/now", policy)))["levels"].([]any)[0].(map[string]any)
	if level["gap"] != true || level["user"] != nil {
		t.Fatalf("level 1: %v", level)
	}
	r := x.shifts("viewer", 1, utc(2026, 12, 13, 0, 0), utc(2026, 12, 14, 0, 0))
	if r.Final[0].User == nil || r.Final[0].EndsAt != ms(testNow) || len(r.Gaps) != 1 {
		t.Fatalf("the shift before the account was closed is theirs, the rest a gap: %+v", r.Final)
	}
	// And back.
	expect(t, x.send("viewer", "POST", userPath(aisha)+"/activate", map[string]any{}), 403)
	expect(t, x.send("admin", "POST", userPath(aisha)+"/activate", map[string]any{}), 200)
	expect(t, x.send("admin", "POST", userPath(aisha)+"/activate", map[string]any{}), 409)
	if e := x.nowFor("Payments primary"); e.Gap || e.Current.User.Name != "Aisha Rahman" {
		t.Fatalf("after activating: %+v", e)
	}
	delete(x.cookies, "engineer")
	expect(t, x.get("engineer", "/api/session"), 200)
}

func TestSeedStatusAgreesWithItself(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	fired := x.scalar(`SELECT CAST(strftime('%s',MIN(a.since)) AS INTEGER) FROM alert_states a JOIN services s ON s.id=a.service_id JOIN alert_rules r ON r.id=a.rule_id WHERE s.key='shipping' AND a.state='firing' AND r.level='critical'`)
	if got := asMap(t, x.get("viewer", "/api/services/shipping"))["statusSince"].(float64); int64(got) != fired*1000 {
		t.Errorf("shipping is out since %v, its alert fires since %v", got, fired*1000)
	}
	m := asMap(t, x.do(req{method: "GET", path: "/api/public/status"}))
	raw, _ := json.Marshal(m)
	if !strings.Contains(string(raw), "Legacy batch window") {
		t.Error("the active maintenance is not on the public page")
	}
	if got := x.publicComponent("Partner integrations")["status"]; got != "maintenance" {
		t.Errorf("Partner integrations is %v", got)
	}
}

// An archived service has left the lists, and its measurements are still there to read.
func TestArchivedServiceKeepsItsMeasurements(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	path := fmt.Sprintf("/api/metrics/query?metric=error_rate&since=%d&until=%d", ms(testNow.Add(-time.Hour)), ms(testNow))
	series := func(extra string) []any {
		w := x.get("admin", path+extra)
		expect(t, w, 200)
		return asMap(t, w)["series"].([]any)
	}
	all := len(series(""))
	expect(t, x.send("admin", "DELETE", "/api/services/event-bus", nil), 204)
	got := series("&services=event-bus")
	if len(got) != 1 {
		t.Fatalf("%d series", len(got))
	}
	measured := 0
	for _, v := range got[0].(map[string]any)["values"].([]any) {
		if v != nil {
			measured++
		}
	}
	if measured < 50 {
		t.Fatalf("%d minutes with a measurement", measured)
	}
	if n := len(series("")); n != all-1 {
		t.Fatalf("%d services without a filter, want %d", n, all-1)
	}
	expect(t, x.get("admin", path+"&services=no-such"), 422)
}

// A rule nobody has evaluated yet still says which service its chart is about.
func TestNewRuleNamesItsService(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	id := x.createRule("admin", ruleBody("Fresh", scopeOn("invoicing"), errorRateAbove("50"), nil))
	d := asMap(t, x.get("admin", fmt.Sprintf("/api/alert-rules/%d", id)))
	if len(d["states"].([]any)) != 0 || d["measured"] != "invoicing" {
		t.Fatalf("states %v, measured %v", d["states"], d["measured"])
	}
	if err := evaluateAlerts(x.store.db, testNow); err != nil {
		t.Fatal(err)
	}
	d = asMap(t, x.get("admin", fmt.Sprintf("/api/alert-rules/%d", id)))
	if len(d["states"].([]any)) != 1 || d["measured"] != "invoicing" {
		t.Fatalf("after an evaluation: states %v, measured %v", d["states"], d["measured"])
	}
}

func TestDeleteOverride(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	body := map[string]any{"userId": 5, "startsAt": ms(utc(2026, 12, 20, 18, 0)), "endsAt": ms(utc(2026, 12, 20, 20, 0)), "reason": "Wrong person"}
	w := x.send("lead", "POST", "/api/schedules/1/overrides", body)
	expect(t, w, 201)
	path := fmt.Sprintf("/api/overrides/%d", int(asMap(t, w)["id"].(float64)))
	expect(t, x.send("viewer", "DELETE", path, nil), 403)
	expect(t, x.send("engineer", "DELETE", path, nil), 403) // Aisha neither takes it nor made it
	expect(t, x.send("lead", "DELETE", path, nil), 200)
	expect(t, x.send("lead", "DELETE", path, nil), 404)
	expect(t, x.send("lead", "POST", "/api/schedules/1/overrides", body), 201) // the hours are free again
	// Who was on call yesterday is history.
	x.mustExec(`INSERT INTO overrides(id,schedule_id,user_id,starts_at,ends_at,reason,created_by) VALUES(900,1,5,?,?,'',1)`, stamp(utc(2026, 12, 12, 9, 0)), stamp(utc(2026, 12, 12, 10, 0)))
	expect(t, x.send("lead", "DELETE", "/api/overrides/900", nil), 422)
}

// What the timeline says about how an incident began agrees with its source and its linked alerts.
func TestSeededIncidentsAgreeOnTheirOrigin(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	// INC-999 and before are older than the alert events are kept: the page says so.
	if n := x.scalar(`SELECT COUNT(*) FROM incidents i WHERE number>=1000 AND (source='alert')<>EXISTS(SELECT 1 FROM incident_alerts a WHERE a.incident_id=i.id)`); n != 0 {
		t.Errorf("%d incidents whose source does not match their linked alerts", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM incidents i WHERE (source='manual')<>EXISTS(SELECT 1 FROM incident_events e WHERE e.incident_id=i.id AND e.kind='opened' AND e.body_md LIKE 'Declared by %')`); n != 0 {
		t.Errorf("%d incidents whose first event does not match their source", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM incidents i WHERE source='manual' AND EXISTS(SELECT 1 FROM incident_events e WHERE e.incident_id=i.id AND e.kind='alert')`); n != 0 {
		t.Errorf("%d declared incidents with an alert in the timeline", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM incident_events e JOIN incidents i ON i.id=e.incident_id WHERE i.number=1000`); n != 240 {
		t.Errorf("INC-1000 has %d events, want 240", n)
	}
}

// With no fault anywhere, no rule of the full seed holds at any hour of the year: not at the evening peak, on Black
// Friday or in the week before Christmas. So what fires in the demo is a fault, whatever the time of day.
func TestSeedRulesAreQuietWithoutFaults(t *testing.T) {
	t.Parallel()
	var svcs []ruleSeedService
	teams := map[string]string{"storefront": "Storefront", "checkout": "Checkout", "payments": "Payments", "fulfilment": "Fulfilment", "platform": "Platform", "data": "Data"}
	for _, s := range seedServices {
		svcs = append(svcs, ruleSeedService{s.key, s.team, s.kind, s.tier})
	}
	checked := 0
	for _, r := range buildSeedRules(svcs, teams) {
		scope, err := parseRule(r.scope)
		cond, err2 := parseRule(r.cond)
		if err != nil || err2 != nil || r.disabled {
			continue
		}
		var fields []string
		cond.referenced(&fields)
		if strings.HasPrefix(fields[0], "burn_rate") { // read from the SLO, not from the model
			continue
		}
		for i, s := range svcs {
			if !scope.eval(scopeFields, map[string]any{"service": s.key, "team": s.team, "kind": s.kind, "tier": fmt.Sprint(s.tier), "tag": "pci"}) {
				continue
			}
			checked++
			ms := &modelService{id: int64(i + 1), key: s.key, svcParams: paramsFor(s.key, s.kind, s.tier)}
			for at := utc(2026, 1, 1, 0, 0); at.Year() == 2026; at = at.Add(5 * time.Hour) {
				row := map[string]any{}
				for _, f := range fields {
					if f == "error_rate" {
						row[f] = 100 * valueAt(ms, "errors", at.Unix()/60) / math.Max(1, valueAt(ms, "requests", at.Unix()/60))
					} else {
						row[f] = valueAt(ms, f, at.Unix()/60)
					}
				}
				if cond.eval(conditionFields, row) {
					t.Errorf("%q holds for %s at %s without a fault: %v", r.name, s.key, at.Format("2006-01-02 15:04"), row)
					break
				}
			}
		}
	}
	if checked < 100 {
		t.Fatalf("only %d pairs of rule and service checked", checked)
	}
}

// An escalation and Add responder answer with the page they sent, so the person hears who was paged.
func TestPagingAnswersWhoWasPaged(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	n := x.declare("engineer", "payments", "sev2")
	d := asMap(t, x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/escalate", n), map[string]any{}))
	paged, _ := d["paged"].(map[string]any)
	pages := d["pages"].([]any)
	if paged == nil || paged["level"].(float64) != 2 || paged["id"] != pages[len(pages)-1].(map[string]any)["id"] {
		t.Fatalf("escalated: paged %v of %v", d["paged"], pages)
	}
	jonas := x.scalar(`SELECT id FROM users WHERE name='Jonas Økland'`)
	d = asMap(t, x.send("engineer", "POST", fmt.Sprintf("/api/incidents/%d/responders", n), map[string]any{"userId": jonas}))
	if paged, _ = d["paged"].(map[string]any); paged == nil || paged["user"].(map[string]any)["name"] != "Jonas Økland" || paged["level"].(float64) != 0 {
		t.Fatalf("added: paged %v", d["paged"])
	}
	if d = x.incident(n); d["paged"] != nil {
		t.Errorf("reading the incident says paged %v", d["paged"])
	}
}

// happened is the steps of the simulator's chain that have a time, by key, in milliseconds.
func (x *testServer) happened() map[string]int64 {
	x.t.Helper()
	out := map[string]int64{}
	last := int64(0)
	for _, raw := range asMap(x.t, x.get("engineer", "/api/simulator"))["chain"].([]any) {
		step := raw.(map[string]any)
		if at, ok := step["at"].(float64); ok {
			if int64(at) < last {
				x.t.Fatalf("%v is before the step above it", step["key"])
			}
			last = int64(at)
			out[step["key"].(string)] = last
		}
	}
	return out
}

// pulse-f3-5: a scenario run on a service in the minute the fault before it was ended starts its own chain.
func TestSimulatorChainOfASecondFault(t *testing.T) {
	t.Parallel()
	x, clk := newClockServer(t, "frozen")
	usual, _ := x.pointOf("payments", "latency_p95", tierMinute, minuteOf(testNow)*60)
	slow := strings.Replace(errorRateAbove(fmt.Sprint(math.Round(usual*2))), "error_rate", "latency_p95", 1)
	x.createRule("admin", ruleBody("Slow payments", scopeOn("payments"), slow, map[string]any{"forMinutes": 2}))
	run := func(scenario string) {
		t.Helper()
		expect(t, x.send("engineer", "POST", "/api/simulator/scenarios", map[string]string{"scenario": scenario, "service": "payments"}), 201)
	}
	run("errorBurst")
	fired := 0
	for ; fired < 12 && x.happened()["ruleFiring"] == 0; fired++ {
		x.step(true, 1, 60)
	}
	if got := x.happened(); got["ruleFiring"] != clk.now().UnixMilli() || got["page"] == 0 {
		t.Fatalf("the first fault: %v", got)
	}
	first := x.scalar(`SELECT MAX(id) FROM fault_episodes`)
	expect(t, x.send("engineer", "POST", "/api/simulator/faults/"+fmtID(int64(first))+"/end", map[string]string{}), 200)
	run("providerTimeout")
	if got := x.happened(); len(got) != 1 || got["fault"] != clk.now().UnixMilli() {
		t.Fatalf("right after the second scenario only the fault has happened: %v", got)
	}
	// what the second fault sets off is in its chain, and never before it (happened checks the order)
	begun := clk.now().UnixMilli()
	for i := 0; i < 20 && x.happened()["ruleFiring"] == 0; i++ {
		x.step(true, 1, 60)
	}
	if got := x.happened(); got["rulePending"] <= begun || got["ruleFiring"] != got["rulePending"]+2*60000 {
		t.Fatalf("the second fault: %v", got)
	}
}

// The same for a rule that was waiting already: it is not the new fault's until it fires, and then it has
// waited for this fault since the fault began.
func TestSimulatorChainOfAWaitingRule(t *testing.T) {
	t.Parallel()
	x, clk := newClockServer(t, "frozen")
	rule := x.createRule("admin", ruleBody("Waits", scopeOn("search"), errorRateAbove("1"), map[string]any{"forMinutes": 5, "windowMinutes": 1}))
	x.mustExec(`UPDATE alert_rules SET enabled=0 WHERE id<>?`, rule)
	run := func() {
		t.Helper()
		expect(t, x.send("engineer", "POST", "/api/simulator/scenarios", map[string]string{"scenario": "errorBurst", "service": "search"}), 201)
	}
	run()
	x.step(true, 1, 60)
	if n := x.scalar(`SELECT COUNT(*) FROM alert_states WHERE rule_id=? AND state='pending' AND since=?`, rule, stamp(clk.now())); n != 1 {
		t.Fatal("the rule is not pending")
	}
	if got := x.happened(); got["rulePending"] != clk.now().UnixMilli() {
		t.Fatalf("the first fault: %v", got)
	}
	run()
	begun := clk.now().UnixMilli()
	if got := x.happened(); len(got) != 1 {
		t.Fatalf("a rule that waited before the scenario: %v", got)
	}
	x.step(true, 5, 60)
	if got := x.happened(); got["rulePending"] != begun || got["ruleFiring"] != clk.now().UnixMilli() {
		t.Fatalf("the rule fired: %v", got)
	}
}
