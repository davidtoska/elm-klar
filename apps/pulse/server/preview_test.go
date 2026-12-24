package main

import (
	"encoding/json"
	"testing"
	"time"
)

type previewOut struct {
	Services    int `json:"services"`
	MatchingNow []struct {
		ServiceKey string `json:"serviceKey"`
	} `json:"matchingNow"`
	Firings []struct {
		ServiceKey string `json:"serviceKey"`
		From       int64  `json:"from"`
		To         *int64 `json:"to"`
	} `json:"firings"`
	PerHour []int `json:"perHour"`
	Total   int   `json:"total"`
}

func previewBodyFor(scope, cond string, over map[string]any) map[string]any {
	b := map[string]any{"scope": json.RawMessage(scope), "condition": json.RawMessage(cond), "agg": "avg", "windowMinutes": 5, "forMinutes": 5, "recoverMinutes": 5, "noData": "ok"}
	for k, v := range over {
		b[k] = v
	}
	return b
}

func TestPreviewReplay(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	began := time.Now()
	w := x.send("engineer", "POST", "/api/alert-rules/preview", previewBodyFor(scopeOn("shipping"), errorRateAbove("2"), nil))
	expect(t, w, 200)
	if took := time.Since(began); took > 500*time.Millisecond {
		t.Errorf("preview took %v", took)
	}
	var p previewOut
	decodeBody(t, w, &p)
	if p.Services != 1 || len(p.PerHour) != 24 {
		t.Fatalf("services %d, perHour %d", p.Services, len(p.PerHour))
	}
	// The scripted shipping fault (T-25 min, magnitude 4) is on now: one firing, still open.
	if p.Total != 1 || len(p.Firings) != 1 || p.Firings[0].To != nil || p.Firings[0].ServiceKey != "shipping" {
		t.Fatalf("firings: %+v", p.Firings)
	}
	if len(p.MatchingNow) != 1 || p.PerHour[23] != 1 {
		t.Errorf("matching %v, per hour %v", p.MatchingNow, p.PerHour)
	}
	sum := 0
	for _, n := range p.PerHour {
		sum += n
	}
	if sum != p.Total {
		t.Errorf("per hour adds to %d, total %d", sum, p.Total)
	}
	// The saved rule "Payments error rate" on the green payments service: nothing fires.
	var q previewOut
	w = x.send("viewer", "POST", "/api/alert-rules/preview", previewBodyFor(scopeOn("payments"), errorRateAbove("5"), map[string]any{"windowMinutes": 1, "forMinutes": 0}))
	if w.Code != 403 {
		t.Errorf("viewer: %d", w.Code)
	}
	w = x.send("engineer", "POST", "/api/alert-rules/preview", previewBodyFor(scopeOn("payments"), errorRateAbove("5"), map[string]any{"windowMinutes": 1, "forMinutes": 0}))
	expect(t, w, 200)
	decodeBody(t, w, &q)
	if q.Total != 0 || len(q.PerHour) != 24 {
		t.Errorf("payments preview: %+v", q)
	}
	// A bad condition is a 422 on the field; a scope that matches nothing is allowed (a draft).
	w = x.send("engineer", "POST", "/api/alert-rules/preview", previewBodyFor(scopeOn("payments"), `{"type":"group","combinator":"all","not":false,"children":[]}`, nil))
	expect(t, w, 422)
	w = x.send("engineer", "POST", "/api/alert-rules/preview", previewBodyFor(scopeOn("no-such-service"), errorRateAbove("1"), nil))
	expect(t, w, 200)
}

func TestPreviewWritesNothing(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	tables := []string{"alert_rules", "alert_states", "alert_events", "silences", "klar_audit"}
	x.login("engineer")
	before := map[string]int{}
	for _, tb := range tables {
		func() {
			defer func() { recover() }()
			before[tb] = x.count(tb)
		}()
	}
	for i := 0; i < 3; i++ {
		expect(t, x.send("engineer", "POST", "/api/alert-rules/preview", previewBodyFor(scopeOn("shipping"), errorRateAbove("2"), nil)), 200)
	}
	for tb, n := range before {
		if got := x.count(tb); got != n {
			t.Errorf("%s: %d rows, was %d", tb, got, n)
		}
	}
	// It is a Query route: no Idempotency-Key needed.
	w := x.do(req{as: "engineer", method: "POST", path: "/api/alert-rules/preview", body: previewBodyFor(scopeOn("shipping"), errorRateAbove("2"), nil), key: "-"})
	expect(t, w, 200)
}

// TestSeedHistoryAgreesWithEvaluator runs the real evaluator minute by minute over one seeded firing
// and gets the same two events the seed derived.
func TestSeedHistoryAgreesWithEvaluator(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	var rule, service int64
	var firedAt, okAt string
	err := x.store.db.QueryRow(`SELECT f.rule_id,f.service_id,f.at,o.at FROM alert_events f JOIN alert_events o ON o.rule_id=f.rule_id AND o.service_id=f.service_id AND o.to_state='ok' AND o.id>f.id
WHERE f.to_state='firing' AND f.at<? ORDER BY f.at LIMIT 1`, stamp(testNow.Add(-4*time.Hour))).Scan(&rule, &service, &firedAt, &okAt)
	if err != nil {
		t.Fatalf("no seeded history before the replay window: %v", err)
	}
	tx, err := x.store.db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback()
	if _, err = tx.Exec(`DELETE FROM incident_alerts; DELETE FROM alert_events; DELETE FROM alert_states; DELETE FROM silences`); err != nil {
		t.Fatal(err)
	}
	rules, err := loadAlertRules(tx)
	if err != nil {
		t.Fatal(err)
	}
	var only []*alertRule
	for _, r := range rules {
		if r.id == rule {
			only = append(only, r)
		}
	}
	model, err := loadModel(tx)
	if err != nil {
		t.Fatal(err)
	}
	from, to := minuteOf(parseStamp(firedAt))-90, minuteOf(parseStamp(okAt))+60
	pc := pointCache{}
	modelPoints(pc, model.byID[service], metricsOf(only[0].fields), from-60, to)
	e, err := newEvaluator(tx, only, pc, time.Unix(from*60, 0))
	if err != nil {
		t.Fatal(err)
	}
	for m := from; m <= to; m++ {
		if err = e.step(time.Unix(m*60, 0)); err != nil {
			t.Fatal(err)
		}
	}
	rows, err := tx.Query(`SELECT to_state,at FROM alert_events WHERE service_id=? ORDER BY id`, service)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var got [][2]string
	for rows.Next() {
		var s, at string
		rows.Scan(&s, &at)
		got = append(got, [2]string{s, at})
	}
	// The window may hold a neighbouring episode's events too; the seeded pair must be among them in order.
	if len(got) < 2 || got[0] != [2]string{"firing", firedAt} {
		t.Fatalf("evaluator events %v, seeded firing %s and ok %s", got, firedAt, okAt)
	}
	found := false
	for _, g := range got {
		found = found || g == [2]string{"ok", okAt}
	}
	if !found {
		t.Errorf("no recovery at %s in %v", okAt, got)
	}
}

// TestRuleCatalogueQuietOnCleanDay: 24 hours of the model without any episode fire no rule.
func TestRuleCatalogueQuietOnCleanDay(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	rules, err := loadAlertRules(x.store.db)
	if err != nil {
		t.Fatal(err)
	}
	model, err := loadModel(x.store.db)
	if err != nil {
		t.Fatal(err)
	}
	for _, ms := range model.byID {
		ms.effects, ms.maxLen = nil, 0
	}
	nowMin := minuteOf(testNow)
	for _, r := range rules {
		ids, _ := scopeServices(x.store.db, r.scope, "")
		for _, sid := range ids {
			pc := pointCache{}
			modelPoints(pc, model.byID[sid], metricsOf(r.fields), nowMin-1440-r.window, nowMin)
			if ev := replayRule(r, sid, pc, nowMin-1439, nowMin, nil); len(ev) > 0 {
				t.Errorf("rule %q fires on %s on a clean day at minute %d", r.name, model.byID[sid].key, ev[0].min)
			}
		}
	}
}

func TestSeedEdgeCasesLongRuleName(t *testing.T) {
	// Rule 12 of the full catalogue is the 120-character one (the small seed does not carry it).
	var svcs []ruleSeedService
	teams := map[string]string{"storefront": "Storefront", "checkout": "Checkout", "payments": "Payments", "fulfilment": "Fulfilment", "platform": "Platform", "data": "Data"}
	for _, s := range seedServices {
		svcs = append(svcs, ruleSeedService{s.key, s.team, s.kind, s.tier})
	}
	list := buildSeedRules(svcs, teams)
	if n := len([]rune(list[len(list)-1].name)); n != 120 {
		t.Fatalf("long rule name has %d characters", n)
	}
}
