package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"math/rand/v2"
	"sort"
	"time"
)

// Area 7 of the seed (plan 3.4): twelve incidents numbered from 1000, in both sizes. INC-1000 is the
// oldest and has 240 timeline events. The last four follow the scripted faults of the last 24 hours:
// two resolved, one mitigated (waiting for resolve) and one acknowledged by Fulfilment's on-call
// person. S17 adds the incidents the paging episodes of the last 30 days derive.

type seedInc struct {
	title, severity, status, service string
	ago                              time.Duration // opened this long before now (not used by a scripted one)
	length                           time.Duration // opened to resolved
	scripted                         bool
	events                           int      // timeline length; 0 for the natural one
	ackBy                            string   // a person's name; "" for whoever level 1 pages
	pageNames                        []string // the people paged first, when level 1 should not decide
}

var seedIncidentList = []seedInc{
	{title: "Card payments failing with acquirer timeouts", severity: "sev1", status: "resolved", service: "payments", ago: 28 * 24 * time.Hour, length: 9 * time.Hour, events: 240},
	{title: "Catalogue database running out of connections", severity: "sev3", status: "resolved", service: "catalog-db", ago: 21*24*time.Hour + 3*time.Hour, length: 70 * time.Minute},
	{title: "Customers cannot sign in with BankID", severity: "sev2", status: "resolved", service: "bankid-gateway", ago: 17*24*time.Hour + 5*time.Hour, length: 95 * time.Minute},
	{title: "Storefront returns the maintenance page", severity: "sev1", status: "resolved", service: "api-gateway", ago: 12*24*time.Hour + 2*time.Hour, length: 3 * time.Hour},
	{title: "Event bus backlog growing without bound", severity: "sev3", status: "resolved", service: "event-bus", ago: 9*24*time.Hour + 6*time.Hour, length: 150 * time.Minute},
	{title: "=SUM(A1:A9) shown in exported invoice cells", severity: "sev4", status: "resolved", service: "invoicing", ago: 6*24*time.Hour + 4*time.Hour, length: 5 * time.Hour},
	{title: "Search results stale after index rebuild", severity: "sev4", status: "resolved", service: "search", ago: 4*24*time.Hour + time.Hour, length: 80 * time.Minute},
	{title: "Checkout takes over ten seconds to respond", severity: "sev2", status: "resolved", service: "checkout", ago: 2*24*time.Hour + 7*time.Hour, length: 105 * time.Minute},
	{title: "Orders database saturated, checkout slow", severity: "sev2", status: "resolved", service: "orders-db", scripted: true},
	{title: "Search returns 500 for a share of requests", severity: "sev2", status: "resolved", service: "search", scripted: true},
	{title: "Invoice PDFs fail to render", severity: "sev2", status: "mitigated", service: "invoicing", scripted: true},
	{title: "Shipping labels cannot be created", severity: "sev3", status: "acknowledged", service: "shipping", scripted: true, ackBy: "Mari Eide", pageNames: []string{"Mari Eide"}},
}

type seedEvent struct {
	at     time.Time
	kind   string
	actor  any
	body   string
	data   any
	public bool
}

func seedIncidents(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error {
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
	for n, in := range seedIncidentList {
		number := int64(1000 + n)
		var serviceID int64
		var policy sql.NullInt64
		var serviceName string
		if err := tx.QueryRow(`SELECT id,name,policy_id FROM services WHERE key=?`, in.service).Scan(&serviceID, &serviceName, &policy); err != nil {
			continue
		}
		opened, length := now.Add(-in.ago).Truncate(time.Minute), in.length
		var episodeID, deployID any
		var alerts []seedAlertLink
		if in.scripted {
			var start, planned time.Time
			var before time.Duration
			for _, e := range scriptedEpisodes {
				if e.service == in.service {
					before, length = e.before, e.length
				}
			}
			var st, pe string
			var eid int64
			var dep sql.NullInt64
			if err := tx.QueryRow(`SELECT id,started_at,planned_end,deploy_id FROM fault_episodes WHERE service_id=? AND started_at=?`, serviceID, stamp(now.Add(-before))).Scan(&eid, &st, &pe, &dep); err == nil {
				episodeID, start, planned = eid, parseStamp(st), parseStamp(pe)
				if dep.Valid {
					deployID = dep.Int64
				}
			} else {
				start, planned = now.Add(-before), now.Add(-before+length)
			}
			opened = start.Add(5 * time.Minute)
			var err error
			if alerts, err = linkedAlerts(tx, serviceID, start.Add(-5*time.Minute), planned.Add(60*time.Minute)); err != nil {
				return err
			}
			for _, a := range alerts {
				if a.firing {
					opened = a.at
					break
				}
			}
			length = planned.Sub(opened) + time.Duration(5+rng.IntN(15))*time.Minute
		}
		_ = deployID
		ackDelay := time.Duration(1+rng.IntN(6)) * time.Minute
		acked := opened.Add(ackDelay)
		var mitigated, resolved time.Time
		if in.status != "acknowledged" {
			mitigated = opened.Add(length * 6 / 10)
			if in.scripted && in.status == "mitigated" {
				mitigated = opened.Add(length - 5*time.Minute)
			}
		}
		if in.status == "resolved" {
			resolved = opened.Add(length)
		}
		// Who is paged and who answers.
		var p1, p2 int64
		var levels []levelRec
		if policy.Valid {
			levels, _, _ = policyLevels(tx, policy.Int64)
		}
		if len(levels) > 0 {
			p1, _ = levelPerson(tx, levels[0], opened)
		}
		if len(levels) > 1 {
			p2, _ = levelPerson(tx, levels[1], opened.Add(time.Duration(levels[0].Delay)*time.Minute))
		}
		var paged []int64
		if len(in.pageNames) > 0 {
			for _, name := range in.pageNames {
				paged = append(paged, userByName(name))
			}
			p1, p2 = paged[0], 0
		} else if p1 != 0 {
			paged = []int64{p1}
		}
		if p1 == 0 {
			p1 = responders[2]
			paged = []int64{p1}
		}
		acker := p1
		if in.ackBy != "" {
			acker = userByName(in.ackBy)
		}
		secondPage := p2 != 0 && p2 != p1 && ackDelay > 4*time.Minute
		if secondPage {
			acker = p2
		}
		var steps int
		var nextEsc any
		steps = 1
		if secondPage {
			steps = 2
		}
		if in.status == "triggered" {
			nextEsc = stamp(now.Add(5 * time.Minute))
		}
		var mit, res any
		if !mitigated.IsZero() {
			mit = stamp(mitigated)
		}
		if !resolved.IsZero() {
			res = stamp(resolved)
		}
		source := "manual"
		if len(alerts) > 0 || n%3 != 2 {
			source = "alert"
		}
		impact := in.severity == "sev1" || in.severity == "sev2"
		cmd := any(nil)
		if in.severity == "sev1" || in.severity == "sev2" {
			cmd = responders[1]
		}
		r, err := tx.Exec(`INSERT INTO incidents(number,title,severity,status,service_id,policy_id,commander_id,summary_md,source,customer_impact,opened_at,acked_at,acked_by,mitigated_at,resolved_at,escalation_level,next_escalation_at,episode_id)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
			number, in.title, in.severity, in.status, serviceID, policy, cmd,
			fmt.Sprintf("%s was degraded. Responders worked from the timeline below; the follow-up is in the notes.", serviceName), source, impact,
			stamp(opened), stamp(acked), acker, mit, res, steps, nextEsc, episodeID)
		if err != nil {
			return err
		}
		id, _ := r.LastInsertId()
		if _, err = tx.Exec(`INSERT INTO incident_services(incident_id,service_id) VALUES(?,?)`, id, serviceID); err != nil {
			return err
		}
		// Timeline.
		var ev []seedEvent
		ev = append(ev, seedEvent{at: opened, kind: "opened", body: "Opened from an alert", data: map[string]any{"source": source, "severity": in.severity}})
		if source == "manual" {
			ev[0].actor, ev[0].body = acker, "Declared by "+userName(acker)
		}
		if len(alerts) == 0 && source == "alert" {
			ev = append(ev, seedEvent{at: opened, kind: "alert", body: serviceName + " error rate is above its threshold", data: map[string]any{"synthetic": true}})
		}
		for _, a := range alerts {
			kind, body := "alert", a.rule+" is firing on "+serviceName
			if !a.firing {
				kind, body = "recovered", a.rule+" has recovered on "+serviceName
			}
			if a.at.After(now) {
				continue
			}
			ev = append(ev, seedEvent{at: a.at, kind: kind, body: body, data: map[string]any{"alertEventId": a.id}})
			if a.firing {
				if _, err = tx.Exec(`INSERT OR IGNORE INTO incident_alerts(incident_id,alert_event_id) VALUES(?,?)`, id, a.id); err != nil {
					return err
				}
				if _, err = tx.Exec(`UPDATE alert_events SET incident_id=? WHERE id=?`, id, a.id); err != nil {
					return err
				}
			}
		}
		for i, uid := range paged {
			ev = append(ev, seedEvent{at: opened, kind: "page", body: fmt.Sprintf("Paged %s by push", userName(uid)), data: map[string]any{"userId": uid, "level": 1, "channel": "push", "i": i}})
			if _, err = tx.Exec(`INSERT INTO pages(incident_id,user_id,level,channel,sent_at,acked_at,result) VALUES(?,?,1,'push',?,?,'sent')`, id, uid, stamp(opened), pageAck(uid, acker, acked)); err != nil {
				return err
			}
		}
		if secondPage {
			at := opened.Add(5 * time.Minute)
			ev = append(ev, seedEvent{at: at, kind: "escalate", body: "Escalated to level 2", data: map[string]any{"level": 2, "step": 2}},
				seedEvent{at: at, kind: "page", body: fmt.Sprintf("Paged %s by sms", userName(p2)), data: map[string]any{"userId": p2, "level": 2, "channel": "sms"}})
			if _, err = tx.Exec(`INSERT INTO pages(incident_id,user_id,level,channel,sent_at,acked_at,result) VALUES(?,?,2,'sms',?,?,'sent')`, id, p2, stamp(at), stamp(acked)); err != nil {
				return err
			}
		}
		if in.ackBy == "" && !secondPage {
			acker = p1
		}
		ev = append(ev, seedEvent{at: acked, kind: "ack", actor: acker, body: userName(acker) + " acknowledged the incident", data: map[string]any{"userId": acker}})
		// Notes, by phase, between the acknowledge and the end (or now).
		end := now.Add(-time.Minute)
		if !resolved.IsZero() {
			end = resolved.Add(-time.Minute)
		}
		if !mitigated.IsZero() && mitigated.Before(end) && resolved.IsZero() {
			end = mitigated
		}
		span := end.Sub(acked)
		count := 2 + rng.IntN(5)
		if in.events > 0 {
			count = in.events - 12 // the fixed events are counted below
		}
		if in.status == "acknowledged" {
			count = 2
		}
		hyp, act, ver := notesOf("hypothesis"), notesOf("action"), notesOf("verification")
		for i := 0; i < count; i++ {
			frac := float64(i+1) / float64(count+1)
			pool := hyp
			phase := "hypothesis"
			switch {
			case frac > 0.66 && in.status != "acknowledged":
				pool, phase = ver, "verification"
			case frac > 0.33:
				pool, phase = act, "action"
			}
			text := fillService(pool[(i*7+n)%len(pool)], serviceName)
			if i >= len(pool) {
				text += fmt.Sprintf(" (%s-%d)", in.service, 1+i%4)
			}
			who := responders[(i+n)%len(responders)]
			if in.byAcker(i) {
				who = acker
			}
			ev = append(ev, seedEvent{at: acked.Add(time.Duration(float64(span) * frac)), kind: "note", actor: who, body: text, data: map[string]any{"phase": phase}})
		}
		if in.events > 0 {
			ev = append(ev, seedEvent{at: opened.Add(length / 3), kind: "severity", actor: responders[1], body: "Severity changed from sev2 to sev1", data: map[string]any{"from": "sev2", "to": "sev1"}},
				seedEvent{at: opened.Add(length / 3), kind: "assign", actor: responders[1], body: "Marcus Lindqvist is now commander", data: map[string]any{"role": "commander", "userId": responders[1]}},
				seedEvent{at: opened.Add(length/3 + 10*time.Minute), kind: "update", actor: responders[1], body: "We are investigating failing card payments.", public: true},
				seedEvent{at: opened.Add(length*6/10 + time.Minute), kind: "update", actor: responders[1], body: "The cause is identified and a fix is rolling out.", public: true})
		}
		if !mitigated.IsZero() {
			ev = append(ev, seedEvent{at: mitigated, kind: "status", actor: acker, body: "Mitigated", data: map[string]any{"to": "mitigated"}})
		}
		if !resolved.IsZero() {
			ev = append(ev, seedEvent{at: resolved, kind: "status", actor: acker, body: "Resolved", data: map[string]any{"to": "resolved"}})
		}
		sort.SliceStable(ev, func(i, j int) bool { return ev[i].at.Before(ev[j].at) })
		if in.events > 0 && len(ev) > in.events {
			// Keep the fixed events and drop notes from the middle until the length is exact.
			for i := len(ev) - 1; i >= 0 && len(ev) > in.events; i-- {
				if ev[i].kind == "note" {
					ev = append(ev[:i], ev[i+1:]...)
				}
			}
		}
		for len(ev) < in.events { // pad with follow-up notes
			i := len(ev)
			ev = append(ev, seedEvent{at: acked.Add(time.Duration(i) * span / time.Duration(in.events+1)), kind: "note", actor: responders[i%len(responders)], body: fillService(act[i%len(act)], serviceName) + fmt.Sprintf(" (%s-%d)", in.service, 1+i%4)})
			sort.SliceStable(ev, func(a, b int) bool { return ev[a].at.Before(ev[b].at) })
		}
		for _, e := range ev {
			raw := "{}"
			if e.data != nil {
				raw = jsonText(e.data)
			}
			if _, err = tx.Exec(`INSERT INTO incident_events(incident_id,at,kind,actor_id,body_md,data_json,is_public) VALUES(?,?,?,?,?,?,?)`, id, stamp(e.at), e.kind, e.actor, e.body, raw, e.public); err != nil {
				return err
			}
		}
		if err = systemAudit(tx, opened, sys, "incident.open", "incident", fmtID(number), fmt.Sprintf("%s opened: %s", incidentLabel(number), in.title)); err != nil {
			return err
		}
		if !resolved.IsZero() {
			if err = systemAudit(tx, resolved, sys, "incident.resolve", "incident", fmtID(number), incidentLabel(number)+" resolved"); err != nil {
				return err
			}
		}
	}
	// The next number a declared incident gets.
	next := 1000 + len(seedIncidentList)
	if size.incidentHistory {
		var err error
		if next, err = seedPagingIncidents(tx, rng, now, next); err != nil {
			return err
		}
	}
	_, err := tx.Exec(`INSERT OR REPLACE INTO sequences(name,next) VALUES('incident',?)`, next)
	return err
}

// in says whether note i is written by the person who acknowledged (every third note).
func (in seedInc) byAcker(i int) bool { return i%3 == 0 }

func pageAck(uid, acker int64, at time.Time) any {
	if uid == acker {
		return stamp(at)
	}
	return nil
}

type seedAlertLink struct {
	id     int64
	at     time.Time
	firing bool
	rule   string
}

// linkedAlerts are the paging alert events of a service in a window: they open and close the incident.
func linkedAlerts(db DB, serviceID int64, from, to time.Time) ([]seedAlertLink, error) {
	rows, err := db.Query(`SELECT e.id,e.at,e.to_state,r.name FROM alert_events e JOIN alert_rules r ON r.id=e.rule_id
WHERE e.service_id=? AND r.action='page' AND e.at>=? AND e.at<=? ORDER BY e.at,e.id`, serviceID, stamp(from), stamp(to))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []seedAlertLink
	for rows.Next() {
		var a seedAlertLink
		var at, state string
		if err = rows.Scan(&a.id, &at, &state, &a.rule); err != nil {
			return nil, err
		}
		a.at, a.firing = parseStamp(at), state == "firing"
		out = append(out, a)
	}
	return out, rows.Err()
}

func jsonText(v any) string {
	b, err := json.Marshal(v)
	if err != nil {
		return "{}"
	}
	return string(b)
}
