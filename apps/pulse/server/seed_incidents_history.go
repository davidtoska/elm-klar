package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"slices"
	"sort"
	"strings"
	"time"
)

// The incidents of the paging episodes of the last 30 days (plan 3.4, S17). They are derived, not
// invented: every firing alert event of a rule that pages, in the 30 days before the scripted last
// 26 hours, is grouped by rule G in time order (join an open incident that has the service or a
// critical dependency of it, reopen one of the same rule and service resolved less than 30 minutes
// before, otherwise open a new one). Level 1 is paged from the on-call schedule at the opening
// minute, the person acknowledges after 1-6 minutes (a second page when it took longer than four),
// and the incident resolves 5-20 minutes after its last alert recovered. Only the full seed has
// them: the small seed keeps its twelve (seedSize.incidentHistory).

type derivedAlert struct {
	id        int64
	at        time.Time
	rule      string
	ruleID    int64
	serviceID int64
	service   string
	recovered time.Time // zero when no recovery follows
}

type derivedIncident struct {
	severity, title, serviceKey, serviceName string
	serviceID                                int64
	policy                                   sql.NullInt64
	services                                 map[int64]bool
	alerts                                   []derivedAlert
	reopens                                  []time.Time
	opened, end                              time.Time // first alert; last recovery (or last alert plus 30 minutes)
	gap                                      time.Duration
	kind                                     string
}

func (d *derivedIncident) resolvedAt() time.Time { return d.end.Add(d.gap) }

// pagedAlert is one firing of a rule that pages: what rule G groups into incidents.
type pagedAlert struct {
	a        derivedAlert
	key      string
	policy   sql.NullInt64
	severity string
}

func seedPagingIncidents(tx *sql.Tx, rng *rand.Rand, now time.Time, next int) (int, error) {
	from, to := now.Add(-30*24*time.Hour), now.Add(-26*time.Hour)
	rows, err := tx.Query(`SELECT e.id,e.at,r.name,e.rule_id,e.service_id,s.key,s.name,s.policy_id,COALESCE(r.incident_severity,'sev3'),
COALESCE((SELECT MIN(o.at) FROM alert_events o WHERE o.rule_id=e.rule_id AND o.service_id=e.service_id AND o.to_state='ok' AND o.at>e.at),'')
FROM alert_events e JOIN alert_rules r ON r.id=e.rule_id JOIN services s ON s.id=e.service_id
WHERE e.to_state='firing' AND r.action='page' AND e.incident_id IS NULL AND e.at>=? AND e.at<? ORDER BY e.at,e.id`, stamp(from), stamp(to))
	if err != nil {
		return next, err
	}
	var events []pagedAlert
	for rows.Next() {
		var f pagedAlert
		var at, rec string
		if err = rows.Scan(&f.a.id, &at, &f.a.rule, &f.a.ruleID, &f.a.serviceID, &f.key, &f.a.service, &f.policy, &f.severity, &rec); err != nil {
			rows.Close()
			return next, err
		}
		f.a.at = parseStamp(at)
		if rec != "" {
			f.a.recovered = parseStamp(rec)
		}
		events = append(events, f)
	}
	rows.Close()
	incs, err := groupPaging(tx, rng, events)
	if err != nil {
		return next, err
	}
	return writePagingIncidents(tx, rng, next, incs)
}

// groupPaging is rule G over firings in time order.
func groupPaging(tx *sql.Tx, rng *rand.Rand, events []pagedAlert) ([]*derivedIncident, error) {
	deps := map[int64]map[int64]bool{}
	drows, err := tx.Query(`SELECT service_id,depends_on_id FROM service_dependencies WHERE critical=1`)
	if err != nil {
		return nil, err
	}
	for drows.Next() {
		var a, b int64
		if err = drows.Scan(&a, &b); err != nil {
			drows.Close()
			return nil, err
		}
		if deps[a] == nil {
			deps[a] = map[int64]bool{}
		}
		deps[a][b] = true
	}
	drows.Close()

	var incs []*derivedIncident
	for _, f := range events {
		end := f.a.recovered
		if end.IsZero() {
			end = f.a.at.Add(30 * time.Minute)
		}
		var home *derivedIncident
		for _, in := range incs { // (1) join an open incident
			if f.a.at.After(in.resolvedAt()) {
				continue
			}
			hit := in.services[f.a.serviceID]
			for dep := range deps[f.a.serviceID] {
				hit = hit || in.services[dep]
			}
			if hit {
				home = in
				break
			}
		}
		if home == nil { // (2) reopen one of the same rule and service resolved under 30 minutes ago
			for _, in := range incs {
				if f.a.at.After(in.resolvedAt()) && f.a.at.Sub(in.resolvedAt()) < reopenByAlertWindow {
					for _, a := range in.alerts {
						if a.ruleID == f.a.ruleID && a.serviceID == f.a.serviceID {
							home = in
							in.reopens = append(in.reopens, f.a.at)
							break
						}
					}
				}
				if home != nil {
					break
				}
			}
		}
		if home == nil { // (3) a new incident
			home = &derivedIncident{severity: f.severity, serviceKey: f.key, serviceName: f.a.service, serviceID: f.a.serviceID, policy: f.policy,
				services: map[int64]bool{}, opened: f.a.at, gap: time.Duration(5+rng.IntN(16)) * time.Minute, kind: faultKindOf(f.a.rule)}
			incs = append(incs, home)
		}
		home.services[f.a.serviceID] = true
		home.alerts = append(home.alerts, f.a)
		if end.After(home.end) {
			home.end = end
		}
	}
	return incs, nil
}

// faultKindOf picks the title family of a rule from its name.
func faultKindOf(rule string) string {
	r := strings.ToLower(rule)
	switch {
	case strings.Contains(r, "latency") || strings.Contains(r, "slow") || strings.Contains(r, "p95"):
		return "latency"
	case strings.Contains(r, "error") || strings.Contains(r, "5xx") || strings.Contains(r, "failure"):
		return "errors"
	case strings.Contains(r, "cpu") || strings.Contains(r, "memory") || strings.Contains(r, "saturation") || strings.Contains(r, "disk") || strings.Contains(r, "queue"):
		return "saturation"
	}
	return "outage"
}

func writePagingIncidents(tx *sql.Tx, rng *rand.Rand, next int, incs []*derivedIncident) (int, error) {
	sys, _ := systemUser(tx)
	userByName := func(name string) int64 {
		var id int64
		_ = tx.QueryRow(`SELECT id FROM users WHERE name=?`, name).Scan(&id)
		return id
	}
	userName := func(id int64) string {
		var n string
		_ = tx.QueryRow(`SELECT name FROM users WHERE id=?`, id).Scan(&n)
		return n
	}
	responders := []int64{userByName("Aisha Rahman"), userByName("Marcus Lindqvist"), userByName("Jonas Økland"), userByName("Ingrid Solberg")}
	hyp, act, ver := notesOf("hypothesis"), notesOf("action"), notesOf("verification")
	// Titles within 20 numbers of each other differ, on both sides of the incidents that exist already.
	var recent, following []string
	if trows, err := tx.Query(`SELECT title FROM incidents ORDER BY number`); err == nil {
		for trows.Next() {
			var t string
			if trows.Scan(&t) == nil {
				recent = append(recent, t)
			}
		}
		trows.Close()
	}
	if next < 1000 {
		recent, following = nil, recent[:min(20, len(recent))]
	}
	for i, in := range incs {
		number := int64(next)
		next++
		var title string
		for try := 0; try < 40; try++ {
			var pool []string
			for _, p := range incidentTitlePatterns {
				if p.kind == in.kind {
					pool = append(pool, p.text)
				}
			}
			title = fillService(pool[rng.IntN(len(pool))], in.serviceName)
			dup := false
			for _, r := range recent {
				dup = dup || r == title
			}
			if len(incs)-i <= 20 {
				dup = dup || slices.Contains(following, title)
			}
			if !dup {
				break
			}
			if try == 39 {
				title += " (" + in.serviceKey + ")"
			}
		}
		recent = append(recent, title)
		if len(recent) > 20 {
			recent = recent[1:]
		}
		opened := in.opened.Truncate(time.Minute)
		ackDelay := time.Duration(1+rng.IntN(6)) * time.Minute
		acked := opened.Add(ackDelay)
		resolved := in.resolvedAt().Truncate(time.Minute)
		if resolved.Before(acked.Add(3 * time.Minute)) {
			resolved = acked.Add(3 * time.Minute)
		}
		mitigated := acked.Add((resolved.Sub(acked) * 6 / 10).Truncate(time.Minute))

		var levels []levelRec
		if in.policy.Valid {
			levels, _, _ = policyLevels(tx, in.policy.Int64)
		}
		var p1, p2 int64
		if len(levels) > 0 {
			p1, _ = levelPerson(tx, levels[0], opened)
		}
		if len(levels) > 1 {
			p2, _ = levelPerson(tx, levels[1], opened.Add(time.Duration(levels[0].Delay)*time.Minute))
		}
		if p1 == 0 {
			p1 = responders[2]
		}
		acker := p1
		secondPage := p2 != 0 && p2 != p1 && ackDelay > 4*time.Minute
		if secondPage {
			acker = p2
		}
		cmd := any(nil)
		if in.severity == "sev1" || in.severity == "sev2" {
			cmd = responders[1]
		}
		steps := 1
		if secondPage {
			steps = 2
		}
		r, err := tx.Exec(`INSERT INTO incidents(number,title,severity,status,service_id,policy_id,commander_id,summary_md,source,customer_impact,opened_at,acked_at,acked_by,mitigated_at,resolved_at,escalation_level)
VALUES(?,?,?,'resolved',?,?,?,?,'alert',?,?,?,?,?,?,?)`,
			number, title, in.severity, in.serviceID, in.policy, cmd,
			fmt.Sprintf("%s was degraded. Responders worked from the timeline below; the follow-up is in the notes.", in.serviceName),
			in.severity == "sev1" || in.severity == "sev2", stamp(opened), stamp(acked), acker, stamp(mitigated), stamp(resolved), steps)
		if err != nil {
			return next, err
		}
		id, _ := r.LastInsertId()
		ids := make([]int64, 0, len(in.services))
		for sid := range in.services {
			ids = append(ids, sid)
		}
		sort.Slice(ids, func(i, j int) bool { return ids[i] < ids[j] })
		for _, sid := range ids {
			if _, err = tx.Exec(`INSERT INTO incident_services(incident_id,service_id) VALUES(?,?)`, id, sid); err != nil {
				return next, err
			}
		}
		ev := []seedEvent{{at: opened, kind: "opened", body: "Opened by alert: " + in.alerts[0].rule + " is firing on " + in.alerts[0].service, data: map[string]any{"source": "alert", "severity": in.severity}}}
		for _, a := range in.alerts {
			firing := seedEvent{at: a.at, kind: "alert", body: a.rule + " is firing on " + a.service}
			if a.id != 0 {
				firing.data = map[string]any{"alertEventId": a.id}
			}
			ev = append(ev, firing)
			if !a.recovered.IsZero() && a.recovered.Before(resolved) {
				ev = append(ev, seedEvent{at: a.recovered, kind: "recovered", body: a.rule + " has recovered on " + a.service, data: map[string]any{"ruleId": a.ruleID, "serviceId": a.serviceID}})
			}
			if a.id == 0 { // older than the alert events are kept
				continue
			}
			if _, err = tx.Exec(`INSERT OR IGNORE INTO incident_alerts(incident_id,alert_event_id) VALUES(?,?)`, id, a.id); err != nil {
				return next, err
			}
			if _, err = tx.Exec(`UPDATE alert_events SET incident_id=? WHERE id=?`, id, a.id); err != nil {
				return next, err
			}
		}
		for _, at := range in.reopens {
			ev = append(ev, seedEvent{at: at, kind: "reopen", body: "Reopened: the alert fired again", data: map[string]any{"by": "alert"}})
		}
		ev = append(ev, seedEvent{at: opened, kind: "page", body: fmt.Sprintf("Paged %s by push", userName(p1)), data: map[string]any{"userId": p1, "level": 1, "channel": "push"}})
		if _, err = tx.Exec(`INSERT INTO pages(incident_id,user_id,level,channel,sent_at,acked_at,result) VALUES(?,?,1,'push',?,?,'sent')`, id, p1, stamp(opened), pageAck(p1, acker, acked)); err != nil {
			return next, err
		}
		if secondPage {
			at := opened.Add(5 * time.Minute)
			ev = append(ev, seedEvent{at: at, kind: "escalate", body: "Escalated to level 2", data: map[string]any{"level": 2, "step": 2}},
				seedEvent{at: at, kind: "page", body: fmt.Sprintf("Paged %s by sms", userName(p2)), data: map[string]any{"userId": p2, "level": 2, "channel": "sms"}})
			if _, err = tx.Exec(`INSERT INTO pages(incident_id,user_id,level,channel,sent_at,acked_at,result) VALUES(?,?,2,'sms',?,?,'sent')`, id, p2, stamp(at), stamp(acked)); err != nil {
				return next, err
			}
		}
		ev = append(ev, seedEvent{at: acked, kind: "ack", actor: acker, body: userName(acker) + " acknowledged the incident", data: map[string]any{"userId": acker}})
		span := resolved.Add(-time.Minute).Sub(acked)
		count := 2 + rng.IntN(5)
		for i := 0; i < count; i++ {
			frac := float64(i+1) / float64(count+1)
			pool, phase := hyp, "hypothesis"
			switch {
			case frac > 0.66:
				pool, phase = ver, "verification"
			case frac > 0.33:
				pool, phase = act, "action"
			}
			who := responders[(i+int(number))%len(responders)]
			if i%3 == 0 {
				who = acker
			}
			ev = append(ev, seedEvent{at: acked.Add(time.Duration(float64(span) * frac)).Truncate(time.Minute).Add(time.Minute), kind: "note", actor: who,
				body: fillService(pool[(i*7+int(number))%len(pool)], in.serviceName), data: map[string]any{"phase": phase}})
		}
		ev = append(ev, seedEvent{at: mitigated, kind: "status", actor: acker, body: "Mitigated", data: map[string]any{"to": "mitigated"}},
			seedEvent{at: resolved, kind: "status", actor: acker, body: "Resolved", data: map[string]any{"to": "resolved"}})
		sort.SliceStable(ev, func(i, j int) bool { return ev[i].at.Before(ev[j].at) })
		for _, e := range ev {
			raw := "{}"
			if e.data != nil {
				raw = jsonText(e.data)
			}
			if _, err = tx.Exec(`INSERT INTO incident_events(incident_id,at,kind,actor_id,body_md,data_json,is_public) VALUES(?,?,?,?,?,?,?)`, id, stamp(e.at), e.kind, e.actor, e.body, raw, e.public); err != nil {
				return next, err
			}
		}
		if err = systemAudit(tx, opened, sys, "incident.open", "incident", fmtID(number), fmt.Sprintf("%s was opened by %s", incidentLabel(number), in.alerts[0].rule)); err != nil {
			return next, err
		}
		if err = systemAudit(tx, resolved, sys, "incident.resolve", "incident", fmtID(number), incidentLabel(number)+" resolved"); err != nil {
			return next, err
		}
	}
	return next, nil
}
