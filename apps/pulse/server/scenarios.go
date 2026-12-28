package main

import (
	"database/sql"
	"errors"
	"math/rand/v2"
	"time"
)

// The simulator's routes (plan 6.1, 5.x): named scenarios that break the system on purpose, the
// faults they leave, and the step endpoint of a frozen clock.

const maxInjectedFaults = 2

var scenarioNames = []struct{ key, en, nb string }{
	{"badDeploy", "Bad deploy", "Dårlig utrulling"},
	{"dbSaturation", "Database saturation", "Metning i databasen"},
	{"providerTimeout", "External provider timeout", "Tidsavbrudd hos ekstern leverandør"},
	{"errorBurst", "Error burst", "Feilsalve"},
}

type faultRow struct {
	ID          int64   `json:"id"`
	ServiceKey  string  `json:"serviceKey"`
	ServiceName string  `json:"serviceName"`
	Kind        string  `json:"kind"`
	Cause       string  `json:"cause"`
	Magnitude   float64 `json:"magnitude"`
	StartedAt   int64   `json:"startedAt"`
	PlannedEnd  int64   `json:"plannedEnd"`
	EndedAt     *int64  `json:"endedAt"`
	DeployID    *int64  `json:"deployId"`
	Scenario    string  `json:"scenario"`
	InjectedBy  string  `json:"injectedBy"`
	Waiting     bool    `json:"waiting"`
}

const faultSelect = `SELECT e.id,s.key,s.name,e.kind,e.cause,e.magnitude,e.started_at,e.planned_end,e.ended_at,e.deploy_id,COALESCE(e.scenario,''),COALESCE(u.name,'') FROM fault_episodes e JOIN services s ON s.id=e.service_id LEFT JOIN users u ON u.id=e.injected_by `

func scanFaults(rows *sql.Rows, now time.Time) ([]faultRow, error) {
	defer rows.Close()
	out := []faultRow{}
	for rows.Next() {
		var f faultRow
		var started, planned string
		var ended sql.NullString
		var deploy sql.NullInt64
		if err := rows.Scan(&f.ID, &f.ServiceKey, &f.ServiceName, &f.Kind, &f.Cause, &f.Magnitude, &started, &planned, &ended, &deploy, &f.Scenario, &f.InjectedBy); err != nil {
			return nil, err
		}
		f.StartedAt, f.PlannedEnd = stampMillis(started), stampMillis(planned)
		if ended.Valid {
			ms := stampMillis(ended.String)
			f.EndedAt = &ms
		}
		if deploy.Valid {
			f.DeployID = &deploy.Int64
		}
		f.Waiting = ended.Valid == false && parseStamp(started).After(now)
		out = append(out, f)
	}
	return out, rows.Err()
}

type chainStep struct {
	Key string `json:"key"`
	At  *int64 `json:"at"`
	// Ref is what the step opens: a service key, a rule id or an incident number; "" for nothing yet.
	Ref string `json:"ref"`
}

// chainOf is what has happened since a fault began, in order: the deploy, the fault, the first rule on its
// service that waits and then fires, the incident that holds the alert, and the first page of that incident.
// A fault that no deploy caused has no step for one: it would wait for something that never comes.
// Only what came after the scenario was run counts (rememberAlerts): the minute it is run in can already hold
// an alert of the fault before it.
func chainOf(db DB, f faultRow) ([]chainStep, error) {
	var deploy, fault, pending, firing, incident, page chainStep
	deploy.Key, fault.Key, pending.Key, firing.Key, incident.Key, page.Key = "deploy", "fault", "rulePending", "ruleFiring", "incident", "page"
	at := func(s string) *int64 { ms := stampMillis(s); return &ms }
	if f.DeployID != nil {
		var when string
		if err := db.QueryRow(`SELECT at FROM deploys WHERE id=?`, *f.DeployID).Scan(&when); err != nil && !errors.Is(err, sql.ErrNoRows) {
			return nil, err
		} else if err == nil {
			deploy.At, deploy.Ref = at(when), f.ServiceKey
		}
	}
	out := func() ([]chainStep, error) {
		steps := []chainStep{deploy, fault, pending, firing, incident, page}
		if f.DeployID == nil {
			steps = steps[1:]
		}
		return steps, nil
	}
	if f.Waiting {
		return out()
	}
	fault.At, fault.Ref = &f.StartedAt, f.ServiceKey
	start := stamp(time.UnixMilli(f.StartedAt))
	var before, event, rule, forMinutes int64
	var waiting, when string
	if err := db.QueryRow(`SELECT event_before,pending_before FROM fault_episodes WHERE id=?`, f.ID).Scan(&before, &waiting); err != nil {
		return nil, err
	}
	err := db.QueryRow(`SELECT e.id,e.rule_id,e.at,r.for_minutes FROM alert_events e JOIN alert_rules r ON r.id=e.rule_id JOIN services s ON s.id=e.service_id
WHERE s.key=? AND e.to_state='firing' AND e.at>=? AND e.id>? ORDER BY e.at,(r.action='page') DESC,e.id LIMIT 1`, f.ServiceKey, start, before).Scan(&event, &rule, &when, &forMinutes)
	if errors.Is(err, sql.ErrNoRows) {
		err = db.QueryRow(`SELECT a.rule_id,a.since FROM alert_states a JOIN services s ON s.id=a.service_id WHERE s.key=? AND a.state='pending' AND a.since>=?
AND (a.since>? OR a.rule_id NOT IN(SELECT value FROM json_each(?))) ORDER BY a.since,a.rule_id LIMIT 1`, f.ServiceKey, start, start, waiting).Scan(&rule, &when)
		if errors.Is(err, sql.ErrNoRows) {
			return out()
		}
		if err != nil {
			return nil, err
		}
		pending.At, pending.Ref = at(when), fmtID(rule)
		return out()
	}
	if err != nil {
		return nil, err
	}
	firing.At, firing.Ref = at(when), fmtID(rule)
	// A rule waits for its minutes before it fires; the wait itself is a state, not an event. A rule that was
	// already waiting when the fault began waits for this fault from then on.
	since := parseStamp(when).Add(-time.Duration(forMinutes) * time.Minute)
	if begun := time.UnixMilli(f.StartedAt); since.Before(begun) {
		since = begun
	}
	pending.At, pending.Ref = at(stamp(since)), fmtID(rule)
	var id, number int64
	var opened string
	err = db.QueryRow(`SELECT i.id,i.number,MAX(i.opened_at,e.at) FROM alert_events e JOIN incident_alerts ia ON ia.alert_event_id=e.id JOIN incidents i ON i.id=ia.incident_id JOIN services s ON s.id=e.service_id
WHERE s.key=? AND e.to_state='firing' AND e.at>=? AND e.id>? ORDER BY e.at,e.id LIMIT 1`, f.ServiceKey, start, before).Scan(&id, &number, &opened)
	if errors.Is(err, sql.ErrNoRows) {
		return out()
	}
	if err != nil {
		return nil, err
	}
	incident.At, incident.Ref = at(opened), fmtID(number)
	var sent sql.NullString
	if err = db.QueryRow(`SELECT MIN(sent_at) FROM pages WHERE incident_id=? AND sent_at>=?`, id, opened).Scan(&sent); err != nil {
		return nil, err
	}
	if sent.Valid {
		page.At, page.Ref = at(sent.String), fmtID(number)
	}
	return out()
}

// rememberAlerts writes down what the alerts of the service are at the moment a scenario is run on it, so
// chainOf can tell what the fault did from what was there already.
func rememberAlerts(db DB, episodeID, serviceID int64) error {
	_, err := db.Exec(`UPDATE fault_episodes SET event_before=(SELECT COALESCE(MAX(id),0) FROM alert_events),
pending_before=(SELECT json_group_array(rule_id) FROM alert_states WHERE service_id=? AND state='pending') WHERE id=?`, serviceID, episodeID)
	return err
}

// getSimulator is GET /simulator: the ticker, the active faults and the chain of the newest
// injected fault.
func (s *Server) getSimulator(c *Ctx) (any, error) {
	now := c.Now()
	rows, err := c.DB.Query(faultSelect+`WHERE e.ended_at IS NULL AND e.planned_end>? ORDER BY e.started_at DESC, e.id DESC`, stamp(now))
	if err != nil {
		return nil, err
	}
	active, err := scanFaults(rows, now)
	if err != nil {
		return nil, err
	}
	chain := []chainStep{}
	rows, err = c.DB.Query(faultSelect + `WHERE e.injected_by IS NOT NULL ORDER BY e.id DESC LIMIT 1`)
	if err != nil {
		return nil, err
	}
	newest, err := scanFaults(rows, now)
	if err != nil {
		return nil, err
	}
	if len(newest) == 1 {
		if chain, err = chainOf(c.DB, newest[0]); err != nil {
			return nil, err
		}
	}
	names := []map[string]string{}
	for _, n := range scenarioNames {
		names = append(names, map[string]string{"key": n.key, "name": c.Say(n.en, n.nb)})
	}
	return map[string]any{
		"mode": s.simMode, "running": s.simRunning, "intervalMs": s.simInterval.Milliseconds(),
		"now": now.UnixMilli(), "scenarios": names, "faults": active, "chain": chain, "limit": maxInjectedFaults,
	}, nil
}

type scenarioIn struct {
	seen
	Scenario string `json:"scenario"`
	Service  string `json:"service"`
}

// runScenario is POST /simulator/scenarios.
func (s *Server) runScenario(c *Ctx) (any, error) {
	var in scenarioIn
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	fields := map[string]string{}
	known := false
	for _, n := range scenarioNames {
		known = known || n.key == in.Scenario
	}
	if !known {
		fields["scenario"] = c.Say("Pick one of the four scenarios.", "Velg ett av de fire scenarioene.")
	}
	var serviceID int64
	if err := c.DB.QueryRow(`SELECT id FROM services WHERE key=? AND archived_at IS NULL`, in.Service).Scan(&serviceID); err != nil {
		fields["service"] = c.Say("Pick a service that exists.", "Velg en tjeneste som finnes.")
	}
	if len(fields) > 0 {
		return nil, c.invalid(fields)
	}
	now := c.Now()
	var active int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM fault_episodes WHERE injected_by IS NOT NULL AND ended_at IS NULL AND planned_end>?`, stamp(now)).Scan(&active); err != nil {
		return nil, err
	}
	if active >= maxInjectedFaults {
		return nil, c.Fail(409, "tooManyFaults", "Two injected faults are active. End one first.", "To injiserte feil er aktive. Avslutt én først.")
	}
	minute := now.Truncate(time.Minute)
	var kind, cause string
	var magnitude float64
	var deployID any
	start, length := minute, 15*time.Minute
	switch in.Scenario {
	case "errorBurst":
		kind, cause, magnitude = "errors", "injected", 8
	case "dbSaturation":
		kind, cause, magnitude, length = "saturation", "capacity", 16, 20*time.Minute
	case "providerTimeout":
		kind, cause, magnitude, length = "latency", "external", 6, 20*time.Minute
	case "badDeploy":
		// The deploy is recorded now; the fault starts at the second minute boundary after it (60 to
		// 120 s later), so the first one-minute step still shows the old error rate.
		id, err := recordDeploy(c.DB, serviceID, c.User.ID, now, "Injected by the simulator", rand.New(rand.NewPCG(uint64(now.Unix()), uint64(serviceID))))
		if err != nil {
			return nil, err
		}
		kind, cause, magnitude, deployID = "errors", "deploy", 20, id
		start, length = minute.Add(2*time.Minute), 20*time.Minute
	}
	id, err := insertEpisode(c.DB, serviceID, kind, cause, magnitude, start, start.Add(length), deployID, c.User.ID, in.Scenario)
	if err != nil {
		return nil, err
	}
	if err = rememberAlerts(c.DB, id, serviceID); err != nil {
		return nil, err
	}
	if err = writePoints(c.DB, now, minuteOf(now), minuteOf(now)/60); err != nil {
		return nil, err
	}
	if err = c.Audit("simulator.scenario", "episode", fmtID(id), c.User.Name+" ran the scenario "+in.Scenario+" on "+in.Service, map[string]any{"scenario": in.Scenario, "service": in.Service}); err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(faultSelect+`WHERE e.id=?`, id)
	if err != nil {
		return nil, err
	}
	list, err := scanFaults(rows, now)
	if err != nil || len(list) != 1 {
		return nil, err
	}
	c.Status = 201
	return list[0], nil
}

// endFault is POST /simulator/faults/:id/end.
func (s *Server) endFault(c *Ctx) (any, error) {
	var id int64
	if err := c.DB.QueryRow(`SELECT id FROM fault_episodes WHERE id=?`, c.R.PathValue("id")).Scan(&id); err != nil {
		return nil, c.NotFound()
	}
	var started string
	var ended sql.NullString
	if err := c.DB.QueryRow(`SELECT started_at,ended_at FROM fault_episodes WHERE id=?`, id).Scan(&started, &ended); err != nil {
		return nil, err
	}
	now := c.Now()
	if ended.Valid {
		return nil, c.Fail(409, "alreadyEnded", "That fault has already ended.", "Den feilen er allerede avsluttet.")
	}
	end := now.Truncate(time.Second)
	if st := parseStamp(started); st.After(end) {
		end = st // a waiting fault ends before it starts: it never happens
	}
	if _, err := c.DB.Exec(`UPDATE fault_episodes SET ended_at=? WHERE id=?`, stamp(end), id); err != nil {
		return nil, err
	}
	if err := writePoints(c.DB, now, minuteOf(now), minuteOf(now)/60); err != nil {
		return nil, err
	}
	if err := c.Audit("simulator.end", "episode", fmtID(id), c.User.Name+" ended fault "+fmtID(id), nil); err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(faultSelect+`WHERE e.id=?`, id)
	if err != nil {
		return nil, err
	}
	list, err := scanFaults(rows, now)
	if err != nil || len(list) != 1 {
		return nil, err
	}
	return list[0], nil
}

type stepIn struct {
	Steps   int `json:"steps"`
	Seconds int `json:"seconds"`
}

// simulatorStep is POST /simulator/step (only with --clock): advance the frozen clock and run steps.
func (s *Server) simulatorStep(c *Ctx) (any, error) {
	in := stepIn{Steps: 1, Seconds: 60}
	if c.R.ContentLength != 0 {
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
	}
	fields := map[string]string{}
	if in.Steps < 1 || in.Steps > 60 {
		fields["steps"] = c.Say("Use 1 to 60 steps.", "Bruk 1 til 60 steg.")
	}
	if in.Seconds < 1 || in.Seconds > 3600 {
		fields["seconds"] = c.Say("Use 1 to 3600 seconds.", "Bruk 1 til 3600 sekunder.")
	}
	if len(fields) > 0 {
		return nil, c.invalid(fields)
	}
	s.stepMu.Lock()
	defer s.stepMu.Unlock()
	before := s.clk.now()
	for i := 0; i < in.Steps; i++ {
		s.clk.advance(time.Duration(in.Seconds) * time.Second)
		if err := simulateStep(c.DB, s.clk.now(), s.rng); err != nil {
			s.clk.set(before)
			return nil, err
		}
	}
	if err := c.Audit("simulator.step", "simulator", "", c.User.Name+" advanced the clock", map[string]any{"steps": in.Steps, "seconds": in.Seconds}); err != nil {
		s.clk.set(before)
		return nil, err
	}
	return map[string]any{"now": s.clk.now().UnixMilli(), "steps": in.Steps}, nil
}
