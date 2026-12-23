package main

import (
	"database/sql"
	"math/rand/v2"
	"sort"
	"time"
)

// Area 10 of the seed (plan X2): the incidents of the 24 months before the ones area 7 writes. In the
// full seed they are derived from the fault episodes older than 31 days by the rule of plan 3.4: for
// each service an episode reaches and each enabled rule that pages and holds that service, the rule's
// condition is read from the model at the episode's middle minute; where it holds, the rule fired at
// the start plus its "for" and recovered at the end plus its recovery time. The firings go through
// rule G like the newer ones. The small seed has no old episodes, so a fixed number of firings is made
// up on the services its paging rules hold. Alert events and metrics are kept 90 days, so these
// incidents link to neither. Their numbers end at INC-999: a lower number is always an older incident.
func seedHistory(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error {
	until := now.Add(-31 * 24 * time.Hour)
	var oldest sql.NullString
	if err := tx.QueryRow(`SELECT MIN(opened_at) FROM incidents`).Scan(&oldest); err != nil {
		return err
	}
	if oldest.Valid {
		if t := parseStamp(oldest.String).Add(-24 * time.Hour); t.Before(until) {
			until = t
		}
	}
	from := now.AddDate(-2, 0, 0)
	var events []pagedAlert
	var err error
	if size.pastFaults > 0 {
		events, err = madeUpFirings(tx, rng, from, until, size.pastFaults)
	} else {
		events, err = pastFirings(tx, from, until)
	}
	if err != nil {
		return err
	}
	incs, err := groupPaging(tx, rng, events)
	if err != nil {
		return err
	}
	if _, err = writePagingIncidents(tx, rng, 1000-len(incs), incs); err != nil {
		return err
	}
	return auditHistory(tx, until)
}

// auditHistory writes the audit rows people's own actions would have left: the deploys before a
// moment, and who acknowledged, noted and mitigated the older incidents.
func auditHistory(tx *sql.Tx, until time.Time) error {
	if _, err := tx.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary)
SELECT d.at,d.author_id,u.name,'deploy.create','deploy',CAST(d.id AS TEXT),u.name||' deployed '||d.version_tag||' of '||s.name
FROM deploys d JOIN users u ON u.id=d.author_id JOIN services s ON s.id=d.service_id WHERE d.at<? ORDER BY d.at,d.id`, stamp(until)); err != nil {
		return err
	}
	_, err := tx.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary)
SELECT e.at,e.actor_id,u.name,CASE e.kind WHEN 'ack' THEN 'incident.ack' WHEN 'note' THEN 'incident.note' ELSE 'incident.mitigate' END,'incident',CAST(i.number AS TEXT),
u.name||CASE e.kind WHEN 'ack' THEN ' acknowledged INC-' WHEN 'note' THEN ' added a note to INC-' ELSE ' mitigated INC-' END||i.number
FROM incident_events e JOIN incidents i ON i.id=e.incident_id JOIN users u ON u.id=e.actor_id
WHERE i.number<1000 AND (e.kind IN('ack','note') OR (e.kind='status' AND e.body_md='Mitigated')) ORDER BY e.at,e.id`)
	return err
}

// pagingScope is a rule that pages with the services it holds.
type pagingScope struct {
	rule     *alertRule
	severity string
	services []int64
}

type pagedService struct {
	key, name string
	policy    sql.NullInt64
}

func pagingScopes(tx *sql.Tx) ([]pagingScope, map[int64]pagedService, error) {
	rules, err := loadAlertRules(tx)
	if err != nil {
		return nil, nil, err
	}
	var out []pagingScope
	for _, r := range rules {
		if r.action != "page" {
			continue
		}
		p := pagingScope{rule: r}
		if err = tx.QueryRow(`SELECT COALESCE(incident_severity,'sev3') FROM alert_rules WHERE id=?`, r.id).Scan(&p.severity); err != nil {
			return nil, nil, err
		}
		if p.services, err = scopeServices(tx, r.scope, ""); err != nil {
			return nil, nil, err
		}
		if len(p.services) > 0 {
			out = append(out, p)
		}
	}
	services := map[int64]pagedService{}
	rows, err := tx.Query(`SELECT id,key,name,policy_id FROM services`)
	if err != nil {
		return nil, nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var id int64
		var s pagedService
		if err = rows.Scan(&id, &s.key, &s.name, &s.policy); err != nil {
			return nil, nil, err
		}
		services[id] = s
	}
	return out, services, rows.Err()
}

func firingOf(p pagingScope, sid int64, s pagedService, at, recovered time.Time) pagedAlert {
	return pagedAlert{key: s.key, policy: s.policy, severity: p.severity,
		a: derivedAlert{at: at, recovered: recovered, rule: p.rule.name, ruleID: p.rule.id, serviceID: sid, service: s.name}}
}

func madeUpFirings(tx *sql.Tx, rng *rand.Rand, from, until time.Time, n int) ([]pagedAlert, error) {
	scopes, services, err := pagingScopes(tx)
	if err != nil || len(scopes) == 0 {
		return nil, err
	}
	step := until.Sub(from) / time.Duration(n)
	var out []pagedAlert
	for i := 0; i < n; i++ {
		p := scopes[rng.IntN(len(scopes))]
		sid := p.services[rng.IntN(len(p.services))]
		at := from.Add(time.Duration(i)*step + time.Duration(rng.IntN(int(step/time.Minute)*3/4))*time.Minute)
		out = append(out, firingOf(p, sid, services[sid], at, at.Add(time.Duration(15+rng.IntN(100))*time.Minute)))
	}
	return out, nil
}

// pastFirings derives the firings of the paging rules from the fault episodes of a span.
func pastFirings(tx *sql.Tx, from, until time.Time) ([]pagedAlert, error) {
	scopes, services, err := pagingScopes(tx)
	if err != nil {
		return nil, err
	}
	rulesOf := map[int64][]pagingScope{}
	for _, p := range scopes {
		for _, sid := range p.services {
			rulesOf[sid] = append(rulesOf[sid], p)
		}
	}
	model, err := loadModel(tx)
	if err != nil {
		return nil, err
	}
	dependents := map[int64][]int64{}
	rows, err := tx.Query(`SELECT service_id,depends_on_id FROM service_dependencies WHERE critical=1 AND mode='sync'`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var a, b int64
		if err = rows.Scan(&a, &b); err != nil {
			rows.Close()
			return nil, err
		}
		dependents[b] = append(dependents[b], a)
	}
	rows.Close()
	rows, err = tx.Query(`SELECT service_id,started_at,COALESCE(ended_at,planned_end) FROM fault_episodes WHERE started_at>=? AND started_at<? ORDER BY started_at,id`, stamp(from), stamp(until))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []pagedAlert
	for rows.Next() {
		var source int64
		var a, b string
		if err = rows.Scan(&source, &a, &b); err != nil {
			return nil, err
		}
		start, end := parseStamp(a), parseStamp(b)
		middle := (minuteOf(start) + minuteOf(end)) / 2
		seen, frontier := map[int64]bool{source: true}, []int64{source}
		for hop := 0; hop < 3 && len(frontier) > 0; hop++ {
			var next []int64
			for _, sid := range frontier {
				ms := model.byID[sid]
				for _, p := range rulesOf[sid] {
					fired := start.Add(time.Duration(p.rule.forMin) * time.Minute)
					if ms == nil || fired.After(end) {
						continue
					}
					pc := pointCache{}
					modelPoints(pc, ms, metricsOf(p.rule.fields), middle-p.rule.window, middle)
					if vals, noData := pc.ruleValues(p.rule, sid, middle); p.rule.holds(vals, noData) {
						out = append(out, firingOf(p, sid, services[sid], fired, end.Add(time.Duration(p.rule.recover)*time.Minute)))
					}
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
	sort.SliceStable(out, func(i, j int) bool { return out[i].a.at.Before(out[j].a.at) })
	return out, rows.Err()
}
