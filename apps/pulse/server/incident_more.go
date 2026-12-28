package main

import (
	"database/sql"
	"errors"
	"fmt"
	"net/url"
	"slices"
	"time"
)

// Incidents, the write side continued: reopen, merge, bulk actions and deploy rollback.

// reopenIncident is POST /incidents/:number/reopen: within 7 days of the resolve, by incident.manage.
func (s *Server) reopenIncident(c *Ctx) (any, error) {
	n, err := c.numberParam()
	if err != nil {
		return nil, err
	}
	o, err := c.incidentByNumber(n)
	if err != nil {
		return nil, err
	}
	if o.Status != "resolved" || o.MergedInto != nil {
		return nil, c.problem(badTransition(&o, "reopened"), n)
	}
	now := c.Now()
	if o.ResolvedAt != nil && now.Sub(time.UnixMilli(*o.ResolvedAt)) > reopenWindow {
		return nil, c.problem(&refused{"reopenWindow", "It was resolved more than 7 days ago and cannot be reopened. Declare a new incident.", "Den ble løst for mer enn 7 dager siden og kan ikke gjenåpnes. Opprett en ny sak."}, n)
	}
	if _, err = c.DB.Exec(`UPDATE incidents SET status='acknowledged',resolved_at=NULL,mitigated_at=NULL,acked_at=COALESCE(acked_at,?),acked_by=COALESCE(acked_by,?),next_escalation_at=NULL WHERE id=?`, stamp(now), c.User.ID, o.id); err != nil {
		return nil, err
	}
	if _, err = addIncidentEvent(c.DB, o.id, now, "reopen", c.User.ID, c.User.Name+" reopened the incident", map[string]any{"by": "person"}); err != nil {
		return nil, err
	}
	if err = c.auditIncident("incident.reopen", &o, c.User.Name+" reopened "+incidentLabel(n), nil); err != nil {
		return nil, err
	}
	if o, err = c.incidentByNumber(n); err != nil {
		return nil, err
	}
	return c.incidentDetailOf(o)
}

type mergeBody struct {
	IntoNumber int64 `json:"intoNumber"`
}

// mergeIncident is POST /incidents/:number/merge: this incident is folded into an open, different one.
func (s *Server) mergeIncident(c *Ctx) (any, error) {
	n, err := c.numberParam()
	if err != nil {
		return nil, err
	}
	o, err := c.incidentByNumber(n)
	if err != nil {
		return nil, err
	}
	var b mergeBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if b.IntoNumber == n {
		return nil, c.invalid(map[string]string{"intoNumber": c.Say("Choose a different incident.", "Velg en annen sak.")})
	}
	t, err := c.incidentByNumber(b.IntoNumber)
	var p *Problem
	if errors.As(err, &p) && p.Status == 404 {
		return nil, c.invalid(map[string]string{"intoNumber": c.Say("No such incident.", "Ingen slik sak.")})
	} else if err != nil {
		return nil, err
	}
	if o.Status == "resolved" {
		return nil, c.problem(badTransition(&o, "merged"), n)
	}
	if t.Status == "resolved" {
		return nil, c.problem(&refused{"badTransition", incidentLabel(t.Number) + " is resolved: choose an open incident to merge into.", incidentLabel(t.Number) + " er løst: velg en åpen sak å slå sammen med."}, n)
	}
	now := c.Now()
	for _, q := range []string{
		`INSERT OR IGNORE INTO incident_services(incident_id,service_id) SELECT ?,service_id FROM incident_services WHERE incident_id=?`,
		`INSERT OR IGNORE INTO incident_alerts(incident_id,alert_event_id) SELECT ?,alert_event_id FROM incident_alerts WHERE incident_id=?`,
	} {
		if _, err = c.DB.Exec(q, t.id, o.id); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`UPDATE alert_events SET incident_id=? WHERE incident_id=?`, t.id, o.id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE incidents SET status='resolved',resolved_at=?,merged_into_id=?,next_escalation_at=NULL WHERE id=?`, stamp(now), t.id, o.id); err != nil {
		return nil, err
	}
	if _, err = addIncidentEvent(c.DB, o.id, now, "merge", c.User.ID, "Merged into "+incidentLabel(t.Number), map[string]any{"into": t.Number}); err != nil {
		return nil, err
	}
	if _, err = addIncidentEvent(c.DB, t.id, now, "merge", c.User.ID, incidentLabel(n)+" was merged into this incident", map[string]any{"from": n}); err != nil {
		return nil, err
	}
	if err = c.auditIncident("incident.merge", &o, c.User.Name+" merged "+incidentLabel(n)+" into "+incidentLabel(t.Number), nil); err != nil {
		return nil, err
	}
	if t, err = c.incidentByNumber(t.Number); err != nil {
		return nil, err
	}
	return c.incidentDetailOf(t)
}

const bulkIncidentLimit = 500

type bulkBody struct {
	seen
	Action  string  `json:"action"`
	Numbers []int64 `json:"numbers"`
	Q       string  `json:"q"`
	Rule    string  `json:"rule"`
	Matches bool    `json:"matching"`
	Except  []int64 `json:"except"`
	Force   bool    `json:"force"`
	// CommanderID is the person the "assign" action makes commander (incident.manage).
	CommanderID int64 `json:"commanderId"`
}

type bulkSkip struct {
	Number int64  `json:"number"`
	Code   string `json:"code"`
	Reason string `json:"reason"`
}

// bulkIncidents is POST /incidents/bulk: ack, mitigate or resolve many. A refused incident is skipped
// with its reason; the rest are done.
func (s *Server) bulkIncidents(c *Ctx) (any, error) {
	var b bulkBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	if !slices.Contains([]string{"ack", "mitigate", "resolve", "assign"}, b.Action) {
		return nil, c.invalid(map[string]string{"action": c.Say("Choose ack, mitigate, resolve or assign.", "Velg ack, mitigate, resolve eller assign.")})
	}
	if b.Action == "assign" {
		if err := c.Require("incident.manage"); err != nil {
			return nil, err
		}
		if !c.activeUser(b.CommanderID) {
			return nil, c.invalid(map[string]string{"commanderId": c.Say("Choose an active person.", "Velg en aktiv person.")})
		}
	}
	var numbers []int64
	switch {
	case b.Matches && len(b.Numbers) > 0:
		return nil, c.invalid(map[string]string{"numbers": c.Say("Send numbers or matching, not both.", "Send numre eller matching, ikke begge.")})
	case b.Matches:
		saved := c.R.URL.RawQuery
		q := url.Values{}
		if b.Q != "" {
			q.Set("q", b.Q)
		}
		if b.Rule != "" {
			q.Set("rule", b.Rule)
		}
		c.R.URL.RawQuery = q.Encode()
		l, err := c.incidentsList()
		c.R.URL.RawQuery = saved
		if err != nil {
			return nil, err
		}
		l.Columns = "i.number"
		l.Sort, l.Desc = "number", false
		skip := map[int64]bool{}
		for _, x := range b.Except {
			skip[x] = true
		}
		if _, err = c.All(l, bulkIncidentLimit+len(b.Except)+1, func(rows *sql.Rows) error {
			var x int64
			if err := rows.Scan(&x); err != nil {
				return err
			}
			if !skip[x] {
				numbers = append(numbers, x)
			}
			return nil
		}); err != nil {
			return nil, err
		}
	case len(b.Numbers) > 0:
		numbers = slices.Clone(b.Numbers)
		slices.Sort(numbers)
		numbers = slices.Compact(numbers)
	default:
		return nil, c.invalid(map[string]string{"numbers": c.Say("Choose incidents.", "Velg saker.")})
	}
	if len(numbers) > bulkIncidentLimit {
		return nil, c.invalid(map[string]string{"numbers": c.Say("A bulk change touches at most 500 incidents. Narrow the list.", "En massehandling gjelder høyst 500 saker. Snevre inn listen.")})
	}
	done, skipped := []int64{}, []bulkSkip{}
	for _, n := range numbers {
		o, err := c.incidentByNumber(n)
		var p *Problem
		if errors.As(err, &p) && p.Status == 404 {
			skipped = append(skipped, bulkSkip{n, "notFound", c.Say("No such incident.", "Ingen slik sak.")})
			continue
		} else if err != nil {
			return nil, err
		}
		switch b.Action {
		case "ack":
			err = c.applyAck(&o)
		case "mitigate":
			err = c.applyMitigate(&o)
		case "assign":
			err = c.applyCommander(&o, b.CommanderID)
		default:
			err = c.applyResolve(&o, b.Force)
		}
		var r *refused
		switch {
		case errors.As(err, &r):
			skipped = append(skipped, bulkSkip{n, r.code, c.Say(r.en, r.nb)})
		case err != nil:
			return nil, err
		default:
			done = append(done, n)
		}
	}
	if err := c.Audit("incident.bulk", "incident", "", fmt.Sprintf("%s: %s %d of %d incidents", c.User.Name, b.Action, len(done), len(numbers)), map[string]any{"action": b.Action, "done": len(done), "skipped": len(skipped)}); err != nil {
		return nil, err
	}
	return map[string]any{"done": done, "skipped": skipped}, nil
}

// applyCommander makes a person the commander of an open incident; a resolved one is refused, the same person is a no-op skip.
func (c *Ctx) applyCommander(o *incidentOut, userID int64) error {
	if o.Status == "resolved" {
		return &refused{"resolved", "This incident is resolved.", "Saken er løst."}
	}
	if o.Commander != nil && o.Commander.ID == userID {
		return &refused{"alreadyCommander", "This person already commands it.", "Personen leder den allerede."}
	}
	var name string
	if err := c.DB.QueryRow(`SELECT name FROM users WHERE id=?`, userID).Scan(&name); err != nil {
		return err
	}
	if _, err := addIncidentEvent(c.DB, o.id, c.Now(), "assign", c.User.ID, name+" is now commander", map[string]any{"role": "commander", "userId": userID}); err != nil {
		return err
	}
	if _, err := c.DB.Exec(`UPDATE incidents SET commander_id=?,version=version+1 WHERE id=?`, userID, o.id); err != nil {
		return err
	}
	return c.auditIncident("incident.update", o, c.User.Name+" made "+name+" commander of "+incidentLabel(o.Number), nil)
}

// rollbackDeploy is POST /deploys/:id/rollback: the deploy is marked rolled back, every open incident
// of the service gets a rollback event, and the fault episode that deploy caused ends at once.
func (s *Server) rollbackDeploy(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	var serviceID, teamID int64
	var status, tag, key string
	err = c.DB.QueryRow(`SELECT d.service_id,s.team_id,d.status,d.version_tag,s.key FROM deploys d JOIN services s ON s.id=d.service_id WHERE d.id=?`, id).Scan(&serviceID, &teamID, &status, &tag, &key)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if err = c.ownsTeam(teamID); err != nil {
		return nil, err
	}
	if status == "rolled_back" {
		return nil, c.Fail(409, "alreadyRolledBack", "This deploy has already been rolled back.", "Denne utrullingen er allerede rullet tilbake.")
	}
	now := c.Now()
	if _, err = c.DB.Exec(`UPDATE deploys SET status='rolled_back',rolled_back_at=?,rolled_back_by=? WHERE id=?`, stamp(now), c.User.ID, id); err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT i.id FROM incidents i WHERE i.status<>'resolved' AND (i.service_id=? OR EXISTS(SELECT 1 FROM incident_services x WHERE x.incident_id=i.id AND x.service_id=?))`, serviceID, serviceID)
	if err != nil {
		return nil, err
	}
	var open []int64
	for rows.Next() {
		var x int64
		if err = rows.Scan(&x); err != nil {
			rows.Close()
			return nil, err
		}
		open = append(open, x)
	}
	rows.Close()
	for _, x := range open {
		if _, err = addIncidentEvent(c.DB, x, now, "rollback", c.User.ID, fmt.Sprintf("Rolled back %s of %s", tag, key), map[string]any{"deployId": id, "versionTag": tag, "service": key}); err != nil {
			return nil, err
		}
	}
	// An episode that deploy caused ends now (a waiting one never starts).
	erows, err := c.DB.Query(`SELECT id,started_at FROM fault_episodes WHERE deploy_id=? AND ended_at IS NULL`, id)
	if err != nil {
		return nil, err
	}
	type ep struct {
		id    int64
		start time.Time
	}
	var eps []ep
	for erows.Next() {
		var e ep
		var st string
		if err = erows.Scan(&e.id, &st); err != nil {
			erows.Close()
			return nil, err
		}
		e.start = parseStamp(st)
		eps = append(eps, e)
	}
	erows.Close()
	for _, e := range eps {
		end := now.Truncate(time.Second)
		if e.start.After(end) {
			end = e.start
		}
		if _, err = c.DB.Exec(`UPDATE fault_episodes SET ended_at=? WHERE id=?`, stamp(end), e.id); err != nil {
			return nil, err
		}
	}
	if len(eps) > 0 {
		if err = writePoints(c.DB, now, minuteOf(now), minuteOf(now)/60); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("deploy.rollback", "deploy", id, c.User.Name+" rolled back "+tag+" of "+key, map[string]any{"incidents": len(open), "episodes": len(eps)}); err != nil {
		return nil, err
	}
	rows2, err := c.DB.Query(`SELECT `+deployColumns+` FROM `+deployFrom+` WHERE d.id=?`, id)
	if err != nil {
		return nil, err
	}
	defer rows2.Close()
	if !rows2.Next() {
		return nil, c.NotFound()
	}
	return scanDeploy(rows2)
}
