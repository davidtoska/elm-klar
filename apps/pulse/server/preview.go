package main

import (
	"encoding/json"
	"sort"
	"strings"
	"time"
)

// The rule preview (plan 5.3, 6.1) and the replay both it and the seeded history use. A rule that is
// not saved yet is run over the last 24 hours of stored minute points with the same state machine the
// evaluator runs (advanceState), so "would have fired N times" is what the evaluator would have done.

// replayEvent is one transition into or out of firing found by a replay.
type replayEvent struct {
	min      int64 // Unix minute
	from, to string
	values   map[string]float64
}

// replayRule moves one (rule, service) pair from ok through the minutes fromMin..toMin on the points of pc
// and returns the moves into and out of firing. silenced says whether a minute is under a silence (nil: never).
func replayRule(r *alertRule, sid int64, pc pointCache, fromMin, toMin int64, silenced func(min int64) bool) []replayEvent {
	var out []replayEvent
	var cur *alertState
	forDur, recDur := time.Duration(r.forMin)*time.Minute, time.Duration(r.recover)*time.Minute
	for m := fromMin; m <= toMin; m++ {
		vals, noData := pc.ruleValues(r, sid, m)
		now := time.Unix(m*60, 0).UTC()
		next := advanceState(cur, r.holds(vals, noData), silenced != nil && silenced(m), now, forDur, recDur)
		from := "ok"
		if cur != nil {
			from = cur.state
		}
		if (next.state == "firing") != (from == "firing") {
			out = append(out, replayEvent{min: m, from: from, to: next.state, values: vals})
		}
		cur = &next
	}
	return out
}

type previewBody struct {
	Scope          json.RawMessage `json:"scope"`
	Condition      json.RawMessage `json:"condition"`
	Agg            string          `json:"agg"`
	WindowMinutes  int             `json:"windowMinutes"`
	ForMinutes     int             `json:"forMinutes"`
	RecoverMinutes *int            `json:"recoverMinutes"`
	NoData         string          `json:"noData"`
}

type previewMatch struct {
	ServiceKey  string             `json:"serviceKey"`
	ServiceName string             `json:"serviceName"`
	Values      map[string]float64 `json:"values"`
}

type previewFiring struct {
	ServiceKey  string             `json:"serviceKey"`
	ServiceName string             `json:"serviceName"`
	From        int64              `json:"from"`
	To          *int64             `json:"to"`
	Values      map[string]float64 `json:"values"`
}

type previewAnswer struct {
	Services    int             `json:"services"`
	MatchingNow []previewMatch  `json:"matchingNow"`
	Firings     []previewFiring `json:"firings"`
	PerHour     []int           `json:"perHour"`
	Total       int             `json:"total"`
	Since       int64           `json:"since"`
	Until       int64           `json:"until"`
}

// previewRule is POST /alert-rules/preview: reads only, writes nothing (it is registered through Query).
func (s *Server) previewRule(c *Ctx) (any, error) {
	var b previewBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	f := map[string]string{}
	r := &alertRule{agg: "avg", window: 5, recover: 5, noData: "ok"}
	if b.Agg != "" {
		r.agg = b.Agg
	}
	if !contains(alertAggs, r.agg) {
		f["agg"] = c.Say("Choose avg, max, min or last.", "Velg avg, max, min eller last.")
	}
	if b.WindowMinutes != 0 {
		r.window = int64(b.WindowMinutes)
	}
	okWindow := false
	for _, w := range alertWindows {
		okWindow = okWindow || int64(w) == r.window
	}
	if !okWindow {
		f["windowMinutes"] = c.Say("Choose 1, 5, 15 or 60 minutes.", "Velg 1, 5, 15 eller 60 minutter.")
	}
	if b.ForMinutes < 0 || b.ForMinutes > 60 {
		f["forMinutes"] = c.Say("Use 0 to 60 minutes.", "Bruk 0 til 60 minutter.")
	}
	r.forMin = int64(b.ForMinutes)
	if b.RecoverMinutes != nil {
		if *b.RecoverMinutes < 0 || *b.RecoverMinutes > 30 {
			f["recoverMinutes"] = c.Say("Use 0 to 30 minutes.", "Bruk 0 til 30 minutter.")
		}
		r.recover = int64(*b.RecoverMinutes)
	}
	if b.NoData != "" {
		r.noData = b.NoData
	}
	if r.noData != "ok" && r.noData != "alert" {
		f["noData"] = c.Say("Choose ok or alert.", "Velg ok eller alert.")
	}
	var scope *ruleNode
	if problem := c.previewRuleJSON(b.Scope, scopeFields, true); problem != "" {
		f["scope"] = problem
	} else {
		scope, _ = parseRule(string(b.Scope))
	}
	if problem := c.previewRuleJSON(b.Condition, conditionFields, false); problem != "" {
		f["condition"] = problem
	} else {
		r.cond, _ = parseRule(string(b.Condition))
	}
	if len(f) > 0 {
		return nil, c.invalid(f)
	}
	r.cond.referenced(&r.fields)
	ids, err := scopeServices(c.DB, scope, "")
	if err != nil {
		return nil, err
	}
	now := c.Now().UTC().Truncate(time.Minute)
	nowMin := minuteOf(now)
	startMin := nowMin - 1439
	back, metrics := r.window, []string{"requests", "errors"}
	for _, f := range r.fields {
		if strings.HasPrefix(f, "burn_rate") {
			back = burnLookback
		} else {
			metrics = append(metrics, f) // error_rate is no series: it is read from the two above
		}
	}
	pc, err := loadPointCache(c.DB, startMin-back, nowMin, metrics...)
	if err != nil {
		return nil, err
	}
	earliest := map[int64]int64{}
	for k, series := range pc {
		if k.metric == sloAllowedMetric {
			continue
		}
		for m := range series {
			if e, ok := earliest[k.service]; !ok || m < e {
				earliest[k.service] = m
			}
		}
	}
	names, err := serviceNames(c.DB)
	if err != nil {
		return nil, err
	}
	out := previewAnswer{Services: len(ids), MatchingNow: []previewMatch{}, Firings: []previewFiring{}, PerHour: make([]int, 24),
		Since: startMin * 60000, Until: nowMin * 60000}
	for _, sid := range ids {
		if vals, noData := pc.ruleValues(r, sid, nowMin); !noData && r.holds(vals, false) {
			out.MatchingNow = append(out.MatchingNow, previewMatch{ServiceKey: names[sid][0], ServiceName: names[sid][1], Values: vals})
		}
		from, ok := earliest[sid]
		if !ok {
			continue
		}
		if from < startMin {
			from = startMin
		}
		var open *previewFiring
		for _, ev := range replayRule(r, sid, pc, from, nowMin, nil) {
			if ev.to == "firing" {
				out.Firings = append(out.Firings, previewFiring{ServiceKey: names[sid][0], ServiceName: names[sid][1], From: ev.min * 60000, Values: ev.values})
				open = &out.Firings[len(out.Firings)-1]
				if h := int((ev.min - startMin) / 60); h >= 0 && h < 24 {
					out.PerHour[h]++
				}
			} else if open != nil {
				to := ev.min * 60000
				open.To = &to
				open = nil
			}
		}
	}
	sort.SliceStable(out.Firings, func(i, j int) bool { return out.Firings[i].From < out.Firings[j].From })
	out.Total = len(out.Firings)
	return out, nil
}

// previewRuleJSON is checkRuleJSON without the rule that a scope must match a service: a form that is
// still being filled in is allowed to say "matches 0 of 32".
func (c *Ctx) previewRuleJSON(raw json.RawMessage, fields map[string]ruleField, scope bool) string {
	n, err := parseRule(string(raw))
	if err != nil || n == nil {
		if scope {
			return c.Say("Choose which services the rule covers.", "Velg hvilke tjenester regelen gjelder.")
		}
		return c.Say("Add a condition.", "Legg til et vilkår.")
	}
	if p := n.validate(fields, false); p != nil {
		return c.Say(p.en, p.nb)
	}
	if n.completeConditions() == 0 {
		if scope {
			return c.Say("Choose which services the rule covers.", "Velg hvilke tjenester regelen gjelder.")
		}
		return c.Say("Add a condition.", "Legg til et vilkår.")
	}
	return ""
}

// serviceNames maps a service id to its key and name.
func serviceNames(db DB) (map[int64][2]string, error) {
	rows, err := db.Query(`SELECT id,key,name FROM services`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64][2]string{}
	for rows.Next() {
		var id int64
		var k, n string
		if err = rows.Scan(&id, &k, &n); err != nil {
			return nil, err
		}
		out[id] = [2]string{k, n}
	}
	return out, rows.Err()
}
