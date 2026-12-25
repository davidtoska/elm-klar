package main

import (
	"encoding/json"
	"fmt"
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
