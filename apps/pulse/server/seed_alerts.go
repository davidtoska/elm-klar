package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"math"
	"math/rand/v2"
	"strings"
	"time"
)

// Area 5 of the seed (plan 3.4): the alert rule catalogue (46 rules, the 8 marked * in the small
// seed), four silences, and the last three hours replayed through the same evaluator the ticker runs,
// so the first screen has alerts that fire for a reason and a service status that follows from them.

type ruleSeedService struct {
	key, team, kind string
	tier            int
}

type seedRule struct {
	name, team          string
	scope, cond         string
	agg                 string
	window, forMin, rec int
	noData, level, act  string
	severity            string
	runbook             string
	disabled, smallOnly bool // smallOnly: part of the small seed
}

func ruleNodeJSON(n map[string]any) string {
	b, _ := json.Marshal(n)
	return string(b)
}

func groupNode(combinator string, children ...map[string]any) map[string]any {
	list := make([]any, len(children))
	for i, c := range children {
		list[i] = c
	}
	return map[string]any{"type": "group", "combinator": combinator, "not": false, "children": list}
}

func condNode(field, op string, values ...string) map[string]any {
	return map[string]any{"type": "condition", "field": field, "operator": op, "values": values}
}

func numStr(v float64) string {
	if v == math.Trunc(v) {
		return fmt.Sprintf("%d", int64(v))
	}
	return fmt.Sprintf("%.2f", v)
}

func ceilTo(v, step float64) float64 { return math.Ceil(v/step) * step }

// modelPeakP95 is the largest p95 latency the model gives a service on an ordinary busy day.
func modelPeakP95(s ruleSeedService) float64 {
	return paramsFor(s.key, s.kind, s.tier).baseLatency * 1.6 * 1.05 * 2.5
}

func buildSeedRules(svcs []ruleSeedService, teams map[string]string) []seedRule {
	var out []seedRule
	svc := func(key string) *ruleSeedService {
		for i := range svcs {
			if svcs[i].key == key {
				return &svcs[i]
			}
		}
		return nil
	}
	onService := func(key string) string { return ruleNodeJSON(groupNode("all", condNode("service", "is", key))) }
	runbook := func(key string) string {
		return "1. Open the service page for `" + key + "` and look at the golden signals.\n2. Check the newest deploy and roll it back if the fault started right after it.\n3. Runbook: https://runbooks.brygga.example/" + key
	}
	teamKeys := []string{"storefront", "checkout", "payments", "fulfilment", "platform", "data"}

	tiers := []struct {
		tier       int
		rate       float64
		forMin     int
		level, act string
		sev        string
		small      bool
	}{{1, 2, 5, "critical", "page", "sev2", true}, {2, 3, 10, "critical", "page", "sev3", false}, {3, 5, 15, "warning", "notify", "", false}}
	for _, t := range tiers {
		out = append(out, seedRule{
			name: fmt.Sprintf("Tier %d error rate", t.tier), team: "platform",
			scope: ruleNodeJSON(groupNode("all", condNode("tier", "is", fmt.Sprint(t.tier)), condNode("kind", "is", "service"))),
			cond:  ruleNodeJSON(groupNode("all", condNode("error_rate", "gt", numStr(t.rate)))),
			agg:   "avg", window: 5, forMin: t.forMin, rec: 5, noData: "ok", level: t.level, act: t.act, severity: t.sev, smallOnly: t.small,
			runbook: "Find the services with the highest error rate on the Services page, then check their newest deploys.",
		})
	}
	for _, tk := range teamKeys {
		peak := 0.0
		for _, s := range svcs {
			if s.team == tk && s.kind == "service" {
				peak = math.Max(peak, modelPeakP95(s))
			}
		}
		threshold := 1000.0
		if peak > 0 {
			threshold = ceilTo(2.5*peak, 50)
		}
		out = append(out, seedRule{
			name: teams[tk] + " latency p95", team: tk,
			scope: ruleNodeJSON(groupNode("all", condNode("team", "is", tk), condNode("kind", "is", "service"))),
			cond:  ruleNodeJSON(groupNode("all", condNode("latency_p95", "gt", numStr(threshold)))),
			agg:   "avg", window: 5, forMin: 10, rec: 5, noData: "ok", level: "warning", act: "notify",
		})
	}
	for _, s := range svcs {
		if s.kind != "datastore" {
			continue
		}
		out = append(out, seedRule{
			name: s.key + " saturation", team: s.team, scope: onService(s.key),
			cond: ruleNodeJSON(groupNode("all", condNode("saturation", "gt", "90"))),
			agg:  "avg", window: 5, forMin: 15, rec: 5, noData: "ok", level: "warning", act: "notify",
		})
	}
	for _, key := range []string{"orders-db", "catalog-db"} {
		if s := svc(key); s != nil {
			out = append(out, seedRule{
				name: key + " saturation (critical)", team: s.team, scope: onService(key),
				cond: ruleNodeJSON(groupNode("all", condNode("saturation", "gt", "95"))),
				agg:  "avg", window: 5, forMin: 5, rec: 5, noData: "ok", level: "critical", act: "page", severity: "sev2", smallOnly: true,
				runbook: runbook(key),
			})
		}
	}
	for _, s := range svcs {
		if s.kind != "queue" {
			continue
		}
		out = append(out, seedRule{
			name: s.key + " saturation", team: s.team, scope: onService(s.key),
			cond: ruleNodeJSON(groupNode("all", condNode("saturation", "gt", "90"))),
			agg:  "avg", window: 5, forMin: 15, rec: 5, noData: "ok", level: "warning", act: "notify",
		})
	}
	for _, s := range svcs {
		if s.kind != "external" {
			continue
		}
		out = append(out, seedRule{
			name: s.key + " error rate", team: s.team, scope: onService(s.key),
			cond: ruleNodeJSON(groupNode("all", condNode("error_rate", "gt", "10"))),
			agg:  "avg", window: 5, forMin: 5, rec: 5, noData: "ok", level: "critical", act: "page", severity: "sev2",
			smallOnly: s.key == "card-acquirer", runbook: runbook(s.key),
		})
	}
	for _, s := range svcs {
		if s.tier != 1 || s.kind != "service" {
			continue
		}
		floor := paramsFor(s.key, s.kind, s.tier).baseRequests * 0.35 * 0.7
		out = append(out, seedRule{
			name: s.key + " traffic loss", team: s.team, scope: onService(s.key),
			cond: ruleNodeJSON(groupNode("all", condNode("requests", "lt", numStr(math.Round(0.2*floor))))),
			agg:  "avg", window: 5, forMin: 5, rec: 5, noData: "alert", level: "critical", act: "page", severity: "sev1", runbook: runbook(s.key),
		})
	}
	for _, tk := range teamKeys {
		out = append(out, seedRule{
			name: teams[tk] + " CPU", team: tk, scope: ruleNodeJSON(groupNode("all", condNode("team", "is", tk))),
			cond: ruleNodeJSON(groupNode("all", condNode("cpu", "gt", "85"))),
			agg:  "avg", window: 15, forMin: 15, rec: 5, noData: "ok", level: "warning", act: "notify",
		})
	}
	for _, tk := range teamKeys {
		out = append(out, seedRule{
			name: teams[tk] + " memory", team: tk, scope: ruleNodeJSON(groupNode("all", condNode("team", "is", tk))),
			cond: ruleNodeJSON(groupNode("all", condNode("memory", "gt", "90"))),
			agg:  "max", window: 15, forMin: 30, rec: 5, noData: "ok", level: "info", act: "none",
		})
	}
	out = append(out, seedRule{
		name: "Payments error rate", team: "payments", scope: onService("payments"),
		cond: ruleNodeJSON(groupNode("all", condNode("error_rate", "gt", "5"))),
		agg:  "avg", window: 1, forMin: 0, rec: 2, noData: "ok", level: "critical", act: "page", severity: "sev2", smallOnly: true,
		runbook: "1. Check the card acquirer on the Services page: if it is degraded, wait for it and keep the status page updated.\n2. If a payments deploy went out in the last 30 minutes, roll it back from the incident page.\n3. Look at the logs of `payments` for `level:error` and the newest 502 from the acquirer.\n4. Runbook: https://runbooks.brygga.example/payments",
	})
	if s := svc("shipping"); s != nil {
		out = append(out, seedRule{
			name: "Shipping error rate", team: s.team, scope: onService("shipping"),
			cond: ruleNodeJSON(groupNode("all", condNode("error_rate", "gt", "2"))),
			agg:  "avg", window: 5, forMin: 5, rec: 5, noData: "ok", level: "critical", act: "page", severity: "sev3", smallOnly: true, runbook: runbook("shipping"),
		})
	}
	if s := svc("invoicing"); s != nil {
		out = append(out, seedRule{
			name: "Invoicing p95", team: s.team, scope: onService("invoicing"),
			cond: ruleNodeJSON(groupNode("all", condNode("latency_p95", "gt", numStr(math.Ceil(2*modelPeakP95(*s)))))),
			agg:  "avg", window: 5, forMin: 5, rec: 5, noData: "ok", level: "critical", act: "page", severity: "sev2", smallOnly: true, runbook: runbook("invoicing"),
		})
	}
	if s := svc("image-proxy"); s != nil {
		out = append(out, seedRule{
			name: "Image proxy p95", team: s.team, scope: onService("image-proxy"),
			cond: ruleNodeJSON(groupNode("all", condNode("latency_p95", "gt", numStr(math.Ceil(2*modelPeakP95(*s)))))),
			agg:  "avg", window: 5, forMin: 10, rec: 5, noData: "ok", level: "warning", act: "notify", smallOnly: true,
		})
	}
	if s := svc("search"); s != nil {
		out = append(out, seedRule{
			name: "Search p95 (old)", team: s.team, scope: onService("search"),
			cond: ruleNodeJSON(groupNode("all", condNode("latency_p95", "gt", "400"))),
			agg:  "avg", window: 5, forMin: 5, rec: 5, noData: "ok", level: "warning", act: "notify", disabled: true,
		})
	}
	// X12: the two burn-rate rules of the multiwindow recipe. They read the availability SLO of each service
	// (a service without one has no data, and no_data is ok). Not in the small seed.
	out = append(out,
		seedRule{
			name: "SLO fast burn", team: "platform", scope: ruleNodeJSON(groupNode("all", condNode("kind", "is", "service"))),
			cond: ruleNodeJSON(groupNode("all", condNode("burn_rate_1h", "gt", "14.4"))),
			agg:  "avg", window: 5, forMin: 5, rec: 5, noData: "ok", level: "critical", act: "page", severity: "sev2",
			runbook: "The error budget is being spent 14 times faster than planned. Open the SLO, then the newest deploys of the service.",
		},
		seedRule{
			name: "SLO slow burn", team: "platform", scope: ruleNodeJSON(groupNode("all", condNode("kind", "is", "service"))),
			cond: ruleNodeJSON(groupNode("all", condNode("burn_rate_6h", "gt", "6"))),
			agg:  "avg", window: 5, forMin: 15, rec: 5, noData: "ok", level: "warning", act: "notify",
			runbook: "The error budget is being spent 6 times faster than planned. Look at the burn rate chart of the SLO.",
		},
	)
	long := "Payment-card scope: requests of every tier 1 and tier 2 service that touches card data stay between the agreed bounds (PCI)"
	for len([]rune(long)) < 120 {
		long += "."
	}
	long = string([]rune(long)[:120])
	return append(out, seedRule{
		name: long, team: "payments",
		scope: ruleNodeJSON(groupNode("all", condNode("tag", "is", "pci"), condNode("tier", "anyOf", "1", "2"))),
		cond:  ruleNodeJSON(groupNode("all", condNode("requests", "between", "10", "100000"))),
		agg:   "avg", window: 15, forMin: 15, rec: 5, noData: "ok", level: "info", act: "none",
	})
}

func seedAlerts(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error {
	rows, err := tx.Query(`SELECT s.key,t.key,s.kind,s.tier FROM services s JOIN teams t ON t.id=s.team_id ORDER BY s.id`)
	if err != nil {
		return err
	}
	var svcs []ruleSeedService
	for rows.Next() {
		var s ruleSeedService
		if err = rows.Scan(&s.key, &s.team, &s.kind, &s.tier); err != nil {
			rows.Close()
			return err
		}
		svcs = append(svcs, s)
	}
	rows.Close()
	teams := map[string]string{}
	teamIDs := map[string]int64{}
	rows, err = tx.Query(`SELECT id,key,name FROM teams`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var id int64
		var key, name string
		if err = rows.Scan(&id, &key, &name); err != nil {
			rows.Close()
			return err
		}
		teams[key], teamIDs[key] = name, id
	}
	rows.Close()
	var admin int64
	if err = tx.QueryRow(`SELECT id FROM users WHERE role='admin' AND active=1 ORDER BY id LIMIT 1`).Scan(&admin); err != nil {
		return err
	}
	list := buildSeedRules(svcs, teams)
	if size.name == "small" {
		kept := list[:0]
		for _, r := range list {
			if r.smallOnly {
				kept = append(kept, r)
			}
		}
		list = kept
	} else {
		// Rule 12 is the one with the long name.
		last := list[len(list)-1]
		list = append(list[:len(list)-1], seedRule{})
		copy(list[12:], list[11:])
		list[11] = last
	}
	created := stamp(now.Add(-90 * 24 * time.Hour))
	for _, r := range list {
		var severity any
		if r.severity != "" {
			severity = r.severity
		}
		if _, err = tx.Exec(`INSERT INTO alert_rules(name,description,team_id,level,scope_json,condition_json,agg,window_minutes,for_minutes,recover_minutes,no_data,action,incident_severity,runbook_md,enabled,created_by,created_at,updated_at)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
			r.name, "", teamIDs[r.team], r.level, r.scope, r.cond, r.agg, r.window, r.forMin, r.rec, r.noData, r.act, severity, r.runbook, !r.disabled, admin, created, created); err != nil {
			return err
		}
	}
	h := time.Hour
	silences := []struct {
		name, reason, scope string
		from, to            time.Time
		page                bool
	}{
		{"Catalog reindex", "Reindexing the catalog database after the schema change.", "catalog-db", now.Add(-30 * h), now.Add(-26 * h), false},
		{"Search index maintenance", "Planned rebuild of the search index.", "search", now.Add(20 * h), now.Add(22 * h), true},
		{"Legacy batch window", "The nightly batch is being rewritten; its alerts are noise until Monday.", "legacy-batch,task-queue", now.Add(-1 * h), now.Add(5 * h), true},
		{"Card acquirer test window", "The acquirer ran certification tests against the sandbox.", "card-acquirer", now.Add(-7 * 24 * h), now.Add(-7*24*h + 2*h), false},
	}
	for _, s := range silences {
		var one int
		keys := strings.Split(s.scope, ",")
		if tx.QueryRow(`SELECT 1 FROM services WHERE key=?`, keys[0]).Scan(&one) != nil {
			continue
		}
		if _, err = tx.Exec(`INSERT INTO silences(name,scope_json,starts_at,ends_at,reason,on_status_page,created_by) VALUES(?,?,?,?,?,?,?)`,
			s.name, ruleNodeJSON(groupNode("all", condNode("service", "anyOf", keys...))), stamp(s.from), stamp(s.to), s.reason, s.page, admin); err != nil {
			return err
		}
	}
	if size.name != "small" {
		if err = seedMoreSilences(tx, rng, now, admin); err != nil {
			return err
		}
	}
	return replayAlerts(tx, now, size)
}

// seedMoreSilences adds 26 silences to the four of the small seed (plan 3.4: 30 in all): planned
// work in the past 60 days, one active and a few scheduled. None touches a service of the scripted
// faults of the last 24 hours, so the first screen keeps its firing alerts.
func seedMoreSilences(tx *sql.Tx, rng *rand.Rand, now time.Time, admin int64) error {
	pool := []string{"recommendations", "email-worker", "sms-gateway", "webhooks", "notifications", "image-proxy-cache", "catalog", "pricing", "cart", "accounts", "ledger-sync", "redis-cache", "object-store", "search-index", "fraud-scoring"}
	reasons := []string{"Planned database maintenance.", "Rolling restart after a library upgrade.", "Load test against the staging path.", "Certificate rotation.", "Migrating the queue to new hardware.", "Vendor maintenance window."}
	h := time.Hour
	for i := 0; i < 26; i++ {
		key := pool[rng.IntN(len(pool))]
		var one int
		if tx.QueryRow(`SELECT 1 FROM services WHERE key=?`, key).Scan(&one) != nil {
			continue
		}
		length := time.Duration(1+rng.IntN(10)) * h
		var from time.Time
		switch {
		case i < 20: // past
			from = now.Add(-time.Duration(2+rng.IntN(58*24)) * h).Truncate(time.Hour)
		case i < 22: // active
			from = now.Add(-30 * time.Minute)
			length = time.Duration(3+rng.IntN(5)) * h
		default: // scheduled
			from = now.Add(time.Duration(6+rng.IntN(100)) * h).Truncate(time.Hour)
		}
		if _, err := tx.Exec(`INSERT INTO silences(name,scope_json,starts_at,ends_at,reason,on_status_page,created_by) VALUES(?,?,?,?,?,?,?)`,
			"Maintenance "+key, ruleNodeJSON(groupNode("all", condNode("service", "anyOf", key))), stamp(from), stamp(from.Add(length)),
			reasons[rng.IntN(len(reasons))], rng.IntN(3) == 0, admin); err != nil {
			return err
		}
	}
	return nil
}

// replayAlerts runs the evaluator minute by minute over the last three hours (or as far back as the
// stored minute points reach), then derives the service status, so the seed's history agrees with
// what the ticker would have written.
func replayAlerts(db DB, now time.Time, size seedSize) error {
	nowMin := minuteOf(now)
	span := int64(179)
	if int64(size.minutePoints-1) < span {
		span = int64(size.minutePoints - 1)
	}
	if err := deriveAlertHistory(db, now, nowMin-span); err != nil {
		return err
	}
	rules, err := loadAlertRules(db)
	if err != nil {
		return err
	}
	pts, err := loadPointCache(db, nowMin-span-burnLookback, nowMin)
	if err != nil {
		return err
	}
	e, err := newEvaluator(db, rules, pts, now.Add(-24*time.Hour))
	if err != nil {
		return err
	}
	e.seeding = true
	for m := nowMin - span; m <= nowMin; m++ {
		if err = e.step(time.Unix(m*60, 0)); err != nil {
			return err
		}
	}
	return e.deriveStatus(now)
}
