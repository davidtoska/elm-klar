package main

import (
	"encoding/json"
	"sort"
	"time"
)

// The alert history of the seed (plan 3.4): for each fault episode of the last 90 days, each service
// it reaches (itself and, along critical sync edges, up to two hops of dependents) and each enabled
// rule that holds that service, the model's minute values are run through the same state machine the
// evaluator uses (advanceState). Where the rule fires, one event into firing and one out of it are
// written. Episodes that are still near enough to now to be seen by the three-hour replay of
// replayAlerts are left to that replay, so no pair gets its events twice.

type historySpan struct{ from, to int64 } // Unix minutes

// metricsOf are the stored metrics a rule's condition reads.
func metricsOf(fields []string) []string {
	var out []string
	for _, f := range fields {
		if f == "error_rate" {
			out = append(out, "errors", "requests")
		} else {
			out = append(out, f)
		}
	}
	return out
}

// modelPoints fills a point cache with the model's minute values for one service over a span.
func modelPoints(pc pointCache, ms *modelService, metrics []string, from, to int64) {
	for _, metric := range metrics {
		k := pointKey{ms.id, metric}
		if pc[k] == nil {
			pc[k] = map[int64]float64{}
		}
		for m := from; m <= to; m++ {
			pc[k][m] = valueAt(ms, metric, m)
		}
	}
}

func deriveAlertHistory(db DB, now time.Time, replayFromMin int64) error {
	model, err := loadModel(db)
	if err != nil {
		return err
	}
	rules, err := loadAlertRules(db)
	if err != nil {
		return err
	}
	scope := map[int64][]int64{}
	for _, r := range rules {
		if scope[r.id], err = scopeServices(db, r.scope, ""); err != nil {
			return err
		}
	}
	dependents := map[int64][]int64{}
	rows, err := db.Query(`SELECT service_id,depends_on_id FROM service_dependencies WHERE critical=1 AND mode='sync'`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var a, b int64
		if err = rows.Scan(&a, &b); err != nil {
			rows.Close()
			return err
		}
		dependents[b] = append(dependents[b], a)
	}
	rows.Close()
	rulesOf := map[int64][]*alertRule{} // service -> rules whose scope holds it
	for _, r := range rules {
		for _, sid := range scope[r.id] {
			rulesOf[sid] = append(rulesOf[sid], r)
		}
	}
	type epi struct {
		sid        int64
		start, end int64
	}
	var episodes []epi
	rows, err = db.Query(`SELECT service_id,started_at,COALESCE(ended_at,planned_end) FROM fault_episodes WHERE started_at>=? ORDER BY started_at,id`, stamp(now.Add(-90*24*time.Hour)))
	if err != nil {
		return err
	}
	for rows.Next() {
		var e epi
		var a, b string
		if err = rows.Scan(&e.sid, &a, &b); err != nil {
			rows.Close()
			return err
		}
		e.start, e.end = minuteOf(parseStamp(a)), minuteOf(parseStamp(b))
		episodes = append(episodes, e)
	}
	rows.Close()
	spans := map[[2]int64][]historySpan{}
	for _, e := range episodes {
		seen := map[int64]bool{e.sid: true}
		frontier := []int64{e.sid}
		for hop := 0; hop < 3 && len(frontier) > 0; hop++ {
			var next []int64
			for _, sid := range frontier {
				for _, r := range rulesOf[sid] {
					to := e.end + r.recover + r.window + 15
					if to >= replayFromMin {
						continue
					}
					key := [2]int64{r.id, sid}
					spans[key] = append(spans[key], historySpan{e.start - 15, to})
				}
				for _, d := range dependents[sid] {
					if !seen[d] {
						seen[d] = true
						next = append(next, d)
					}
				}
			}
			frontier = next
		}
	}
	type found struct {
		rule, service int64
		ev            replayEvent
	}
	var all []found
	ruleByID := map[int64]*alertRule{}
	for _, r := range rules {
		ruleByID[r.id] = r
	}
	for key, list := range spans {
		r, ms := ruleByID[key[0]], model.byID[key[1]]
		if ms == nil {
			continue
		}
		sort.Slice(list, func(i, j int) bool { return list[i].from < list[j].from })
		merged := []historySpan{list[0]}
		for _, s := range list[1:] {
			if last := &merged[len(merged)-1]; s.from <= last.to {
				if s.to > last.to {
					last.to = s.to
				}
			} else {
				merged = append(merged, s)
			}
		}
		for i := 0; i < len(merged); i++ {
			s := merged[i]
			var events []replayEvent
			for {
				// A busy day can keep a rule firing after the fault has ended: follow it until it recovers,
				// so that every firing has its end. A span that reaches the next one takes it in.
				for i+1 < len(merged) && merged[i+1].from <= s.to {
					i++
					s.to = max(s.to, merged[i].to)
				}
				pc := pointCache{}
				modelPoints(pc, ms, metricsOf(r.fields), s.from-r.window, s.to)
				events = replayRule(r, key[1], pc, s.from, s.to, nil)
				if len(events) == 0 || events[len(events)-1].to != "firing" {
					break
				}
				if s.to >= replayFromMin-1 {
					events = events[:len(events)-1] // still firing where the replay begins: it is the replay's to write
					break
				}
				s.to = min(s.to+240, replayFromMin-1)
			}
			for _, ev := range events {
				all = append(all, found{key[0], key[1], ev})
			}
		}
	}
	sort.Slice(all, func(i, j int) bool {
		a, b := all[i], all[j]
		if a.ev.min != b.ev.min {
			return a.ev.min < b.ev.min
		}
		if a.rule != b.rule {
			return a.rule < b.rule
		}
		return a.service < b.service
	})
	sys, _ := systemUser(db)
	names, err := serviceNames(db)
	if err != nil {
		return err
	}
	for _, f := range all {
		at := time.Unix(f.ev.min*60, 0).UTC()
		raw, _ := json.Marshal(f.ev.values)
		res, err := db.Exec(`INSERT INTO alert_events(rule_id,service_id,from_state,to_state,at,values_json) VALUES(?,?,?,?,?,?)`,
			f.rule, f.service, f.ev.from, f.ev.to, stamp(at), string(raw))
		if err != nil {
			return err
		}
		id, _ := res.LastInsertId()
		action, verb := "alert.firing", " is firing on "
		if f.ev.to != "firing" {
			action, verb = "alert.recovered", " has recovered on "
		}
		if err = systemAudit(db, at, sys, action, "alert", fmtID(id), ruleByID[f.rule].name+verb+names[f.service][0]); err != nil {
			return err
		}
	}
	return nil
}
