package main

import (
	"encoding/json"
	"math"
	"sort"
	"time"
)

// The evaluator (plan 3.2 and 6.4 step 4): every tick it reads the last 60 minutes of minute points
// once, runs every enabled rule against the services in its scope and moves each (rule, service)
// pair through ok, pending, firing and silenced. It never touches alert_rules or services, so a tick
// never bumps a version (rule V); what it writes lives in alert_states, alert_events and
// service_status.

type alertRule struct {
	id                      int64
	name, level, agg        string
	noData, action          string
	window, forMin, recover int64
	scope, cond             *ruleNode
	fields                  []string
}

// loadAlertRules reads the enabled rules; a rule whose JSON does not read is left out.
func loadAlertRules(db DB) ([]*alertRule, error) {
	rows, err := db.Query(`SELECT id,name,level,agg,no_data,action,window_minutes,for_minutes,recover_minutes,scope_json,condition_json FROM alert_rules WHERE enabled=1 ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []*alertRule
	for rows.Next() {
		r := &alertRule{}
		var scope, cond string
		if err = rows.Scan(&r.id, &r.name, &r.level, &r.agg, &r.noData, &r.action, &r.window, &r.forMin, &r.recover, &scope, &cond); err != nil {
			return nil, err
		}
		var e1, e2 error
		r.scope, e1 = parseRule(scope)
		r.cond, e2 = parseRule(cond)
		if e1 != nil || e2 != nil {
			continue
		}
		r.cond.referenced(&r.fields)
		out = append(out, r)
	}
	return out, rows.Err()
}

// pointCache holds minute values by service and metric: the 60 minutes the evaluator needs, loaded once.
type pointKey struct {
	service int64
	metric  string
}
type pointCache map[pointKey]map[int64]float64

func loadMinutePoints(db DB, fromMin, toMin int64, metrics []string, onlySlo bool) (pointCache, error) {
	args := []any{tierMinute, fromMin * 60, toMin * 60}
	only := " WHERE 1=1"
	if onlySlo {
		only += ` AND m.service_id IN (SELECT service_id FROM slos WHERE sli='availability')`
	}
	if len(metrics) > 0 {
		only += ` AND m.metric IN (` + placeholders(len(metrics)) + `)`
		for _, m := range metrics {
			args = append(args, m)
		}
	}
	rows, err := db.Query(`SELECT m.service_id,m.metric,p.ts,p.value FROM metric_series m CROSS JOIN metric_points p ON p.series_id=m.id AND p.tier=? AND p.ts>=? AND p.ts<=?`+only, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	pc := pointCache{}
	for rows.Next() {
		var k pointKey
		var ts int64
		var v float64
		if err = rows.Scan(&k.service, &k.metric, &ts, &v); err != nil {
			return nil, err
		}
		series := pc[k]
		if series == nil {
			series = make(map[int64]float64, toMin-fromMin+1)
			pc[k] = series
		}
		series[ts/60] = v
	}
	return pc, rows.Err()
}

func (pc pointCache) sum(service int64, metric string, from, to int64) (float64, bool) {
	total, any := 0.0, false
	series := pc[pointKey{service, metric}]
	for m := from; m <= to; m++ {
		if v, ok := series[m]; ok {
			total += v
			any = true
		}
	}
	return total, any
}

// windowValue is the value of one field over the last `window` minutes, the current one included
// (plan 3.2). error_rate is always sum of errors over sum of requests; the others use agg. ok is false
// when there is no data: no point in the window, or no requests for a rate.
func (pc pointCache) windowValue(service int64, field, agg string, nowMin, window int64) (float64, bool) {
	from := nowMin - window + 1
	if v, ok, burnField := pc.burnRate(service, field, nowMin); burnField {
		return v, ok
	}
	if field == "error_rate" {
		errs, ok1 := pc.sum(service, "errors", from, nowMin)
		reqs, ok2 := pc.sum(service, "requests", from, nowMin)
		if !ok1 || !ok2 || reqs == 0 {
			return 0, false
		}
		return 100 * errs / reqs, true
	}
	series := pc[pointKey{service, field}]
	var vals []float64
	for m := from; m <= nowMin; m++ {
		if v, ok := series[m]; ok {
			vals = append(vals, v)
		}
	}
	if len(vals) == 0 {
		return 0, false
	}
	switch agg {
	case "max":
		return slicesMax(vals), true
	case "min":
		return slicesMin(vals), true
	case "last":
		return vals[len(vals)-1], true
	}
	sum := 0.0
	for _, v := range vals {
		sum += v
	}
	return sum / float64(len(vals)), true
}

func slicesMax(v []float64) float64 {
	m := v[0]
	for _, x := range v {
		m = math.Max(m, x)
	}
	return m
}

func slicesMin(v []float64) float64 {
	m := v[0]
	for _, x := range v {
		m = math.Min(m, x)
	}
	return m
}

type alertState struct {
	state, since, clearSince, values string
}

type activeSilence struct {
	id, rule     int64 // rule 0 means every rule
	start, end   time.Time
	onStatusPage bool
	services     map[int64]bool
}

type evaluator struct {
	db     DB
	rules  []*alertRule
	scope  map[int64][]int64
	states map[[2]int64]*alertState
	sil    []activeSilence
	pts    pointCache
	sys    int64
	keys   map[int64]string
	// seeding is set while the seed replays history: no incident is opened for what it writes (area 7 owns them).
	seeding bool
}

// newEvaluator loads what a run of steps needs: scopes, the stored states, the silences that end after
// silencesFrom, and the service keys for the audit text.
func newEvaluator(db DB, rules []*alertRule, pts pointCache, silencesFrom time.Time) (*evaluator, error) {
	e := &evaluator{db: db, rules: rules, pts: pts, scope: map[int64][]int64{}, states: map[[2]int64]*alertState{}, keys: map[int64]string{}}
	e.sys, _ = systemUser(db)
	for _, r := range rules {
		ids, err := scopeServices(db, r.scope, "")
		if err != nil {
			return nil, err
		}
		e.scope[r.id] = ids
	}
	rows, err := db.Query(`SELECT id,key FROM services`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var id int64
		var key string
		if err = rows.Scan(&id, &key); err != nil {
			rows.Close()
			return nil, err
		}
		e.keys[id] = key
	}
	rows.Close()
	rows, err = db.Query(`SELECT rule_id,service_id,state,since,COALESCE(clear_since,''),values_json FROM alert_states`)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var k [2]int64
		st := &alertState{}
		if err = rows.Scan(&k[0], &k[1], &st.state, &st.since, &st.clearSince, &st.values); err != nil {
			rows.Close()
			return nil, err
		}
		e.states[k] = st
	}
	rows.Close()
	if e.sil, err = loadSilences(db, silencesFrom); err != nil {
		return nil, err
	}
	return e, nil
}

func loadSilences(db DB, endsAfter time.Time) ([]activeSilence, error) {
	rows, err := db.Query(`SELECT id,scope_json,COALESCE(rule_id,0),starts_at,ends_at,on_status_page FROM silences WHERE ends_at>? ORDER BY id`, stamp(endsAfter))
	if err != nil {
		return nil, err
	}
	type raw struct {
		s     activeSilence
		scope string
	}
	var list []raw
	for rows.Next() {
		var x raw
		var a, b string
		if err = rows.Scan(&x.s.id, &x.scope, &x.s.rule, &a, &b, &x.s.onStatusPage); err != nil {
			rows.Close()
			return nil, err
		}
		x.s.start, x.s.end = parseStamp(a), parseStamp(b)
		list = append(list, x)
	}
	rows.Close()
	out := []activeSilence{}
	for _, x := range list {
		n, err := parseRule(x.scope)
		if err != nil {
			continue
		}
		ids, err := scopeServices(db, n, "")
		if err != nil {
			return nil, err
		}
		x.s.services = map[int64]bool{}
		for _, id := range ids {
			x.s.services[id] = true
		}
		out = append(out, x.s)
	}
	return out, nil
}

func (e *evaluator) silenced(rule, service int64, now time.Time) bool {
	for _, s := range e.sil {
		if !now.Before(s.start) && now.Before(s.end) && (s.rule == 0 || s.rule == rule) && s.services[service] {
			return true
		}
	}
	return false
}

// step runs every rule once at now (truncated to the minute) and writes what changed.
func (e *evaluator) step(now time.Time) error {
	now = now.UTC().Truncate(time.Minute)
	nowMin := minuteOf(now)
	seen := map[[2]int64]bool{}
	for _, r := range e.rules {
		for _, sid := range e.scope[r.id] {
			key := [2]int64{r.id, sid}
			seen[key] = true
			if err := e.evalOne(r, sid, key, now, nowMin); err != nil {
				return err
			}
		}
	}
	var gone [][2]int64
	for key := range e.states {
		if !seen[key] {
			gone = append(gone, key)
		}
	}
	sort.Slice(gone, func(i, j int) bool {
		if gone[i][0] != gone[j][0] {
			return gone[i][0] < gone[j][0]
		}
		return gone[i][1] < gone[j][1]
	})
	for _, key := range gone {
		st := e.states[key]
		if st.state == "firing" {
			if _, err := e.event(key, "firing", "ok", now, st.values); err != nil {
				return err
			}
		}
		if _, err := e.db.Exec(`DELETE FROM alert_states WHERE rule_id=? AND service_id=?`, key[0], key[1]); err != nil {
			return err
		}
		if st.state == "firing" && !e.seeding {
			if err := alertRecovered(e.db, now, key[0], key[1]); err != nil {
				return err
			}
		}
		delete(e.states, key)
	}
	return nil
}

func (e *evaluator) ruleByID(id int64) *alertRule {
	for _, r := range e.rules {
		if r.id == id {
			return r
		}
	}
	return nil
}

// values reads the fields the condition names; noData is true when one of them has no data.
func (e *evaluator) values(r *alertRule, sid, nowMin int64) (map[string]float64, bool) {
	return e.pts.ruleValues(r, sid, nowMin)
}

// ruleValues is the value of every field the rule's condition names, over the rule's window.
func (pc pointCache) ruleValues(r *alertRule, sid, nowMin int64) (map[string]float64, bool) {
	vals := map[string]float64{}
	noData := false
	for _, f := range r.fields {
		v, ok := pc.windowValue(sid, f, r.agg, nowMin, r.window)
		if !ok {
			noData = true
			continue
		}
		vals[f] = math.Round(v*1000) / 1000
	}
	return vals, noData
}

// holds says whether the rule's condition is true for these values; without data it follows no_data.
func (r *alertRule) holds(vals map[string]float64, noData bool) bool {
	if noData {
		return r.noData == "alert"
	}
	row := map[string]any{}
	for f, v := range vals {
		row[f] = v
	}
	return r.cond.eval(conditionFields, row)
}

// advanceState is the state machine of plan 3.2 for one (rule, service) pair and one minute: the
// evaluator, the preview and the seeded history all move a pair with this one function, so they agree.
// cur is nil for a pair that has no state yet (ok).
func advanceState(cur *alertState, holds, silenced bool, now time.Time, forDur, recoverDur time.Duration) alertState {
	curState := "ok"
	next := alertState{state: "ok", since: stamp(now)}
	if cur != nil {
		curState = cur.state
		next = *cur
	}
	if silenced {
		if curState != "silenced" {
			next.state, next.since, next.clearSince = "silenced", stamp(now), ""
		}
		return next
	}
	base := curState
	if base == "silenced" {
		base = "ok"
	}
	switch base {
	case "ok":
		next.state, next.clearSince = "ok", ""
		if curState == "silenced" || cur == nil || holds {
			next.since = stamp(now)
		}
		if holds {
			next.state = "pending"
			if forDur == 0 {
				next.state = "firing"
			}
		}
	case "pending":
		if !holds {
			next.state, next.since = "ok", stamp(now)
		} else if now.Sub(parseStamp(next.since)) >= forDur {
			next.state, next.since = "firing", stamp(now)
		}
	case "firing":
		if holds {
			next.clearSince = ""
		} else {
			if next.clearSince == "" {
				next.clearSince = stamp(now)
			}
			if now.Sub(parseStamp(next.clearSince)) >= recoverDur {
				next.state, next.since, next.clearSince = "ok", stamp(now), ""
			}
		}
	}
	return next
}

func (e *evaluator) evalOne(r *alertRule, sid int64, key [2]int64, now time.Time, nowMin int64) error {
	vals, noData := e.values(r, sid, nowMin)
	holds := r.holds(vals, noData)
	cur := e.states[key]
	curState := "ok"
	if cur != nil {
		curState = cur.state
	}
	rawValues, _ := json.Marshal(vals)
	next := advanceState(cur, holds, e.silenced(r.id, sid, now), now, time.Duration(r.forMin)*time.Minute, time.Duration(r.recover)*time.Minute)
	if next.state != "ok" {
		next.values = string(rawValues)
	} else if cur == nil {
		next.values = "{}"
	}
	var firedEvent int64
	transition := (next.state == "firing") != (curState == "firing")
	if transition {
		id, err := e.event(key, curState, next.state, now, string(rawValues))
		if err != nil {
			return err
		}
		firedEvent = id
	}
	if cur != nil && cur.state == next.state && cur.since == next.since && cur.clearSince == next.clearSince && (next.state == "ok" || cur.values == next.values) {
		return nil
	}
	if next.values == "" {
		next.values = "{}"
	}
	var clear any
	if next.clearSince != "" {
		clear = next.clearSince
	}
	if _, err := e.db.Exec(`INSERT INTO alert_states(rule_id,service_id,state,since,clear_since,values_json) VALUES(?,?,?,?,?,?)
ON CONFLICT(rule_id,service_id) DO UPDATE SET state=excluded.state,since=excluded.since,clear_since=excluded.clear_since,values_json=excluded.values_json`,
		key[0], key[1], next.state, next.since, clear, next.values); err != nil {
		return err
	}
	e.states[key] = &next
	if e.seeding {
		return nil
	}
	if transition && next.state == "firing" {
		return groupAlert(e.db, now, firedEvent, key[0], key[1])
	}
	if transition && next.state == "ok" {
		return alertRecovered(e.db, now, key[0], key[1])
	}
	return nil
}

// event writes the one alert_events row of a transition into or out of firing, and its audit row.
func (e *evaluator) event(key [2]int64, from, to string, now time.Time, values string) (int64, error) {
	if values == "" {
		values = "{}"
	}
	res, err := e.db.Exec(`INSERT INTO alert_events(rule_id,service_id,from_state,to_state,at,values_json) VALUES(?,?,?,?,?,?)`,
		key[0], key[1], from, to, stamp(now), values)
	if err != nil {
		return 0, err
	}
	id, _ := res.LastInsertId()
	name := "rule " + fmtID(key[0])
	if r := e.ruleByID(key[0]); r != nil {
		name = r.name
	}
	action, verb := "alert.firing", " is firing on "
	if to != "firing" {
		action, verb = "alert.recovered", " has recovered on "
	}
	return id, systemAudit(e.db, now, e.sys, action, "alert", fmtID(id), name+verb+e.keys[key[1]])
}

// deriveStatus writes service_status from the states and the silences (plan 3.2): maintenance while a
// silence that is on the status page covers the service, otherwise outage for a firing critical rule,
// degraded for a firing warning rule, else operational. A row changes only when the status does.
func (e *evaluator) deriveStatus(now time.Time) error {
	now = now.UTC().Truncate(time.Minute)
	level := map[int64]string{}
	for _, r := range e.rules {
		level[r.id] = r.level
	}
	want, began := map[int64]string{}, map[int64]string{}
	set := func(id int64, status, since string) {
		if want[id] != status || since < began[id] {
			want[id], began[id] = status, since
		}
	}
	for key, st := range e.states {
		if st.state != "firing" {
			continue
		}
		switch level[key[0]] {
		case "critical":
			set(key[1], "outage", st.since)
		case "warning":
			if want[key[1]] != "outage" {
				set(key[1], "degraded", st.since)
			}
		}
	}
	for _, s := range e.sil {
		if s.onStatusPage && !now.Before(s.start) && now.Before(s.end) {
			for id := range s.services {
				set(id, "maintenance", stamp(s.start))
			}
		}
	}
	current := map[int64]string{}
	rows, err := e.db.Query(`SELECT service_id,status FROM service_status`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var id int64
		var st string
		if err = rows.Scan(&id, &st); err != nil {
			rows.Close()
			return err
		}
		current[id] = st
	}
	rows.Close()
	var ids []int64
	rows, err = e.db.Query(`SELECT id FROM services WHERE archived_at IS NULL ORDER BY id`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		ids = append(ids, id)
	}
	rows.Close()
	for _, id := range ids {
		status := want[id]
		if status == "" {
			status = "operational"
		}
		if cur, ok := current[id]; ok && cur == status && !(e.seeding && status != "operational") {
			continue
		}
		since := stamp(now)
		// The replay of the seed looks back over hours: a status began when its first alert fired.
		if e.seeding && began[id] != "" {
			since = began[id]
		}
		if _, err = e.db.Exec(`INSERT INTO service_status(service_id,status,since) VALUES(?,?,?)
ON CONFLICT(service_id) DO UPDATE SET status=excluded.status,since=excluded.since`, id, status, since); err != nil {
			return err
		}
	}
	return nil
}

// evaluateAlerts is step 4 of a tick: one pass at now.
func evaluateAlerts(db DB, now time.Time) error {
	now = now.UTC().Truncate(time.Minute)
	nowMin := minuteOf(now)
	rules, err := loadAlertRules(db)
	if err != nil {
		return err
	}
	pts, err := loadRulePoints(db, rules, nowMin)
	if err != nil {
		return err
	}
	e, err := newEvaluator(db, rules, pts, now.Add(-time.Hour))
	if err != nil {
		return err
	}
	if err = e.step(now); err != nil {
		return err
	}
	return e.deriveStatus(now)
}
