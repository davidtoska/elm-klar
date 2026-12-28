package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"
	"time"
	"unicode/utf8"
)

// Incidents, the write side (plan 3.2, 6.1). Rule V: a transition takes no version; only PATCH does.
// A refusal is decided before anything is written, so a bulk request can skip a refused incident and
// carry on inside the same transaction.

const reopenWindow = 7 * 24 * time.Hour

// refused is a state refusal: it becomes a 409 with the incident as "current", or a skip in a bulk.
type refused struct {
	code   string
	en, nb string
}

func (r *refused) Error() string { return r.en }

// problem turns an error of the apply functions into the answer.
func (c *Ctx) problem(err error, number int64) error {
	var r *refused
	if !errors.As(err, &r) {
		return err
	}
	p := &Problem{Status: 409, Code: r.code, Message: c.Say(r.en, r.nb), Fields: map[string]string{}}
	if o, e := c.incidentByNumber(number); e == nil {
		if d, e := c.incidentDetailOf(o); e == nil {
			p.Current = d
		}
	}
	return p
}

func badTransition(o *incidentOut, verb string) error {
	label := incidentLabel(o.Number)
	status := map[string]string{"triggered": "utløst", "acknowledged": "bekreftet", "mitigated": "begrenset", "resolved": "løst"}[o.Status]
	if o.Status == verb {
		return &refused{"badTransition", label + " is already " + o.Status + ".", label + " er allerede " + status + "."}
	}
	return &refused{"badTransition", label + " is " + o.Status + " and cannot be " + verb + ".",
		label + " er " + status + " og kan ikke " + map[string]string{"acknowledged": "bekreftes", "mitigated": "begrenses", "resolved": "løses", "reopened": "gjenåpnes", "escalated": "eskaleres", "paged": "tilføres ansvarlige", "merged": "slås sammen"}[verb] + "."}
}

func (c *Ctx) auditIncident(action string, o *incidentOut, summary string, detail any) error {
	return c.Audit(action, "incident", o.Number, summary, detail)
}

func (c *Ctx) applyAck(o *incidentOut) error {
	switch o.Status {
	case "triggered":
	case "acknowledged":
		who := ""
		if o.AckedBy != nil {
			who = o.AckedBy.Name
		}
		return &refused{"alreadyAcknowledged", "Already acknowledged by " + who + ".", "Allerede bekreftet av " + who + "."}
	default:
		return badTransition(o, "acknowledged")
	}
	now := c.Now()
	if _, err := c.DB.Exec(`UPDATE incidents SET status='acknowledged',acked_at=?,acked_by=?,next_escalation_at=NULL WHERE id=?`, stamp(now), c.User.ID, o.id); err != nil {
		return err
	}
	if _, err := c.DB.Exec(`UPDATE pages SET acked_at=? WHERE incident_id=? AND user_id=? AND acked_at IS NULL`, stamp(now), o.id, c.User.ID); err != nil {
		return err
	}
	if _, err := addIncidentEvent(c.DB, o.id, now, "ack", c.User.ID, c.User.Name+" acknowledged the incident", map[string]any{"userId": c.User.ID}); err != nil {
		return err
	}
	return c.auditIncident("incident.ack", o, c.User.Name+" acknowledged "+incidentLabel(o.Number), nil)
}

func (c *Ctx) applyMitigate(o *incidentOut) error {
	if o.Status != "acknowledged" {
		return badTransition(o, "mitigated")
	}
	now := c.Now()
	if _, err := c.DB.Exec(`UPDATE incidents SET status='mitigated',mitigated_at=? WHERE id=?`, stamp(now), o.id); err != nil {
		return err
	}
	if _, err := addIncidentEvent(c.DB, o.id, now, "status", c.User.ID, "Mitigated", map[string]any{"to": "mitigated"}); err != nil {
		return err
	}
	return c.auditIncident("incident.mitigate", o, c.User.Name+" mitigated "+incidentLabel(o.Number), nil)
}

// firingAlerts counts the (rule, service) pairs of the incident's alerts that are firing now.
func firingAlerts(db DB, incidentID int64) (int, error) {
	var n int
	err := db.QueryRow(`SELECT COUNT(DISTINCT e.rule_id||'/'||e.service_id) FROM incident_alerts ia JOIN alert_events e ON e.id=ia.alert_event_id
JOIN alert_states st ON st.rule_id=e.rule_id AND st.service_id=e.service_id WHERE ia.incident_id=? AND st.state='firing'`, incidentID).Scan(&n)
	return n, err
}

func (c *Ctx) applyResolve(o *incidentOut, force bool) error {
	if o.Status == "resolved" {
		return badTransition(o, "resolved")
	}
	if !force {
		n, err := firingAlerts(c.DB, o.id)
		if err != nil {
			return err
		}
		if n > 0 {
			if n == 1 {
				return &refused{"alertStillFiring", "1 linked alert is still firing.", "1 tilknyttet varsel utløses fortsatt."}
			}
			return &refused{"alertStillFiring", fmt.Sprintf("%d linked alerts are still firing.", n), fmt.Sprintf("%d tilknyttede varsler utløses fortsatt.", n)}
		}
	}
	now := c.Now()
	if _, err := c.DB.Exec(`UPDATE incidents SET status='resolved',resolved_at=?,next_escalation_at=NULL WHERE id=?`, stamp(now), o.id); err != nil {
		return err
	}
	if _, err := addIncidentEvent(c.DB, o.id, now, "status", c.User.ID, "Resolved", map[string]any{"to": "resolved", "force": force}); err != nil {
		return err
	}
	return c.auditIncident("incident.resolve", o, c.User.Name+" resolved "+incidentLabel(o.Number), nil)
}

// transitionRoute makes the handler of ack, mitigate and resolve.
func (s *Server) transitionRoute(apply func(c *Ctx, o *incidentOut) error) handler {
	return func(c *Ctx) (any, error) {
		n, err := c.numberParam()
		if err != nil {
			return nil, err
		}
		o, err := c.incidentByNumber(n)
		if err != nil {
			return nil, err
		}
		if err = apply(c, &o); err != nil {
			return nil, c.problem(err, n)
		}
		o, err = c.incidentByNumber(n)
		if err != nil {
			return nil, err
		}
		return c.incidentDetailOf(o)
	}
}

func (s *Server) ackIncident(c *Ctx) (any, error) {
	return s.transitionRoute(func(c *Ctx, o *incidentOut) error { return c.applyAck(o) })(c)
}

func (s *Server) mitigateIncident(c *Ctx) (any, error) {
	return s.transitionRoute(func(c *Ctx, o *incidentOut) error { return c.applyMitigate(o) })(c)
}

type resolveBody struct {
	seen
	Force bool `json:"force"`
}

func (s *Server) resolveIncident(c *Ctx) (any, error) {
	var b resolveBody
	if c.R.ContentLength != 0 {
		if err := c.Decode(&b); err != nil {
			return nil, err
		}
	}
	return s.transitionRoute(func(c *Ctx, o *incidentOut) error { return c.applyResolve(o, b.Force) })(c)
}

type declareBody struct {
	Title          string `json:"title"`
	Severity       string `json:"severity"`
	ServiceKey     string `json:"serviceKey"`
	PolicyID       *int64 `json:"policyId"`
	Summary        string `json:"summary"`
	CustomerImpact bool   `json:"customerImpact"`
}

// declareIncident is POST /incidents: a person opens an incident, and level 1 of the policy is paged.
func (s *Server) declareIncident(c *Ctx) (any, error) {
	var b declareBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	f := map[string]string{}
	b.Title, b.Summary = strings.TrimSpace(b.Title), strings.TrimSpace(b.Summary)
	if n := utf8.RuneCountInString(b.Title); n < 5 || n > 140 {
		f["title"] = c.Say("Use 5 to 140 characters.", "Bruk 5 til 140 tegn.")
	}
	if !slices.Contains(incidentSeverities, b.Severity) {
		f["severity"] = c.Say("Choose sev1, sev2, sev3 or sev4.", "Velg sev1, sev2, sev3 eller sev4.")
	}
	if utf8.RuneCountInString(b.Summary) > 4000 {
		f["summary"] = c.Say("Use at most 4000 characters.", "Bruk høyst 4000 tegn.")
	}
	var serviceID int64
	var servicePolicy sql.NullInt64
	err := c.DB.QueryRow(`SELECT id,policy_id FROM services WHERE key=? AND archived_at IS NULL`, b.ServiceKey).Scan(&serviceID, &servicePolicy)
	if errors.Is(err, sql.ErrNoRows) {
		f["serviceKey"] = c.Say("Choose a service that exists.", "Velg en tjeneste som finnes.")
	} else if err != nil {
		return nil, err
	}
	policy := servicePolicy
	if b.PolicyID != nil {
		var one int
		if err = c.DB.QueryRow(`SELECT 1 FROM escalation_policies WHERE id=?`, *b.PolicyID).Scan(&one); err != nil {
			f["policyId"] = c.Say("Choose an escalation policy that exists.", "Velg en eskaleringsregel som finnes.")
		} else {
			policy = sql.NullInt64{Int64: *b.PolicyID, Valid: true}
		}
	} else if !policy.Valid && f["serviceKey"] == "" {
		f["policyId"] = c.Say("This service has no escalation policy. Choose one.", "Denne tjenesten har ingen eskaleringsregel. Velg en.")
	}
	if len(f) > 0 {
		return nil, c.invalid(f)
	}
	now := c.Now()
	number, err := nextNumber(c.DB, "incident", 1000)
	if err != nil {
		return nil, err
	}
	var pol any
	if policy.Valid {
		pol = policy.Int64
	}
	res, err := c.DB.Exec(`INSERT INTO incidents(number,title,severity,status,service_id,policy_id,summary_md,source,customer_impact,opened_at) VALUES(?,?,?,'triggered',?,?,?,'manual',?,?)`,
		number, b.Title, b.Severity, serviceID, pol, b.Summary, b.CustomerImpact, stamp(now))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if _, err = c.DB.Exec(`INSERT INTO incident_services(incident_id,service_id) VALUES(?,?)`, id, serviceID); err != nil {
		return nil, err
	}
	if _, err = addIncidentEvent(c.DB, id, now, "opened", c.User.ID, "Declared by "+c.User.Name, map[string]any{"source": "manual", "severity": b.Severity}); err != nil {
		return nil, err
	}
	o, err := c.incidentByNumber(number)
	if err != nil {
		return nil, err
	}
	if _, err = escalateStep(c.DB, &o, now, nil, false); err != nil {
		return nil, err
	}
	if err = c.auditIncident("incident.declare", &o, c.User.Name+" declared "+incidentLabel(number)+": "+b.Title, map[string]any{"severity": b.Severity, "service": b.ServiceKey}); err != nil {
		return nil, err
	}
	if o, err = c.incidentByNumber(number); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.incidentDetailOf(o)
}

type noteBody struct {
	Body string `json:"body"`
}

// addNote is POST /incidents/:number/notes: append-only, no version, allowed in every state.
func (s *Server) addNote(c *Ctx) (any, error) {
	n, err := c.numberParam()
	if err != nil {
		return nil, err
	}
	o, err := c.incidentByNumber(n)
	if err != nil {
		return nil, err
	}
	var b noteBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	b.Body = strings.TrimSpace(b.Body)
	if k := utf8.RuneCountInString(b.Body); k < 1 || k > 4000 {
		return nil, c.invalid(map[string]string{"body": c.Say("Write 1 to 4000 characters.", "Skriv 1 til 4000 tegn.")})
	}
	id, err := addIncidentEvent(c.DB, o.id, c.Now(), "note", c.User.ID, b.Body, nil)
	if err != nil {
		return nil, err
	}
	if err = c.auditIncident("incident.note", &o, c.User.Name+" added a note to "+incidentLabel(n), nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.eventByID(id)
}

// escalateIncident is POST /incidents/:number/escalate: the next step at once, with the person as actor.
func (s *Server) escalateIncident(c *Ctx) (any, error) {
	n, err := c.numberParam()
	if err != nil {
		return nil, err
	}
	o, err := c.incidentByNumber(n)
	if err != nil {
		return nil, err
	}
	if o.Status != "triggered" && o.Status != "acknowledged" {
		return nil, c.problem(badTransition(&o, "escalated"), n)
	}
	max := 0
	if d, err := c.incidentDetailOf(o); err != nil {
		return nil, err
	} else if d.Policy != nil {
		max = d.Policy.MaxStep
	}
	if max == 0 || o.EscalationLevel >= max {
		return nil, c.Fail(409, "noMoreLevels", "Every level has been paged already.", "Alle nivåer er allerede varslet.")
	}
	people, err := escalateStep(c.DB, &o, c.Now(), c.User.ID, o.Status == "acknowledged")
	if err != nil {
		return nil, err
	}
	if len(people) == 0 {
		// The remaining levels had nobody to page; the events say so.
		if err = c.auditIncident("incident.escalate", &o, c.User.Name+" escalated "+incidentLabel(n)+" with nobody left to page", nil); err != nil {
			return nil, err
		}
	} else if err = c.auditIncident("incident.escalate", &o, c.User.Name+" escalated "+incidentLabel(n)+" to "+strings.Join(people, ", "), nil); err != nil {
		return nil, err
	}
	if o, err = c.incidentByNumber(n); err != nil {
		return nil, err
	}
	return c.detailWithPage(o, len(people) > 0)
}

// detailWithPage is the incident with the page that was just sent, so the person hears who was paged.
func (c *Ctx) detailWithPage(o incidentOut, sent bool) (any, error) {
	d, err := c.incidentDetailOf(o)
	if err != nil || !sent {
		return d, err
	}
	for i := range d.Pages {
		if d.Paged == nil || d.Pages[i].ID > d.Paged.ID {
			d.Paged = &d.Pages[i]
		}
	}
	return d, nil
}

type responderBody struct {
	seen
	UserID     *int64 `json:"userId"`
	ScheduleID *int64 `json:"scheduleId"`
	Message    string `json:"message"`
}

// addResponder is POST /incidents/:number/responders: page one person, or whoever is on call on a schedule.
func (s *Server) addResponder(c *Ctx) (any, error) {
	n, err := c.numberParam()
	if err != nil {
		return nil, err
	}
	o, err := c.incidentByNumber(n)
	if err != nil {
		return nil, err
	}
	var b responderBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	b.Message = strings.TrimSpace(b.Message)
	f := map[string]string{}
	if utf8.RuneCountInString(b.Message) > 500 {
		f["message"] = c.Say("Use at most 500 characters.", "Bruk høyst 500 tegn.")
	}
	var uid int64
	switch {
	case (b.UserID == nil) == (b.ScheduleID == nil):
		f["userId"] = c.Say("Choose one person or one schedule.", "Velg én person eller én vaktplan.")
	case b.UserID != nil:
		uid = *b.UserID
		if !c.activeUser(uid) {
			f["userId"] = c.Say("Choose an active person.", "Velg en aktiv person.")
		}
	default:
		sc, err := loadSchedule(c.DB, *b.ScheduleID, c.Now())
		if errors.Is(err, sql.ErrNoRows) {
			f["scheduleId"] = c.Say("Choose a schedule that exists.", "Velg en vaktplan som finnes.")
		} else if err != nil {
			return nil, err
		} else if uid = sc.onCall(c.Now()).UserID; uid == 0 || !c.activeUser(uid) {
			f["scheduleId"] = c.Say("Nobody is on call on that schedule right now.", "Ingen har vakt på den vaktplanen nå.")
		}
	}
	if len(f) > 0 {
		return nil, c.invalid(f)
	}
	if o.Status == "resolved" {
		return nil, c.problem(badTransition(&o, "paged"), n)
	}
	now := c.Now()
	name, err := pagePerson(c.DB, &o, now, uid, 0, "push", c.User.ID, b.Message)
	if err != nil {
		return nil, err
	}
	if err = c.auditIncident("incident.responder", &o, c.User.Name+" paged "+name+" for "+incidentLabel(n), nil); err != nil {
		return nil, err
	}
	if o, err = c.incidentByNumber(n); err != nil {
		return nil, err
	}
	return c.detailWithPage(o, true)
}

// patchIncident is PATCH /incidents/:number: title (incident.respond); severity, commander, comms and
// services (incident.manage). The version guards it.
func (s *Server) patchIncident(c *Ctx) (any, error) {
	n, err := c.numberParam()
	if err != nil {
		return nil, err
	}
	o, err := c.incidentByNumber(n)
	if err != nil {
		return nil, err
	}
	var raw map[string]json.RawMessage
	if err = c.Decode(&raw); err != nil {
		return nil, err
	}
	for k := range raw {
		if !slices.Contains([]string{"title", "severity", "commanderId", "commsId", "services", "version"}, k) {
			return nil, c.Fail(400, "badRequest", "The request body is not valid.", "Forespørselen er ugyldig.")
		}
	}
	for k := range raw {
		if k != "title" && k != "version" {
			if err = c.Require("incident.manage"); err != nil {
				return nil, err
			}
			break
		}
	}
	var version int
	if v, ok := raw["version"]; ok {
		if json.Unmarshal(v, &version) != nil {
			return nil, c.Fail(400, "badRequest", "The request body is not valid.", "Forespørselen er ugyldig.")
		}
	}
	if version != o.Version {
		d, err := c.incidentDetailOf(o)
		if err != nil {
			return nil, err
		}
		return nil, &Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else changed this incident first.", "Noen andre endret denne saken først."), Fields: map[string]string{}, Current: d}
	}
	f := map[string]string{}
	bad := func(k string) { f[k] = c.Say("This value is not valid.", "Denne verdien er ikke gyldig.") }
	title, severity := o.Title, o.Severity
	if v, ok := raw["title"]; ok {
		if json.Unmarshal(v, &title) != nil {
			bad("title")
		}
		title = strings.TrimSpace(title)
		if k := utf8.RuneCountInString(title); k < 5 || k > 140 {
			f["title"] = c.Say("Use 5 to 140 characters.", "Bruk 5 til 140 tegn.")
		}
	}
	if v, ok := raw["severity"]; ok {
		if json.Unmarshal(v, &severity) != nil || !slices.Contains(incidentSeverities, severity) {
			f["severity"] = c.Say("Choose sev1, sev2, sev3 or sev4.", "Velg sev1, sev2, sev3 eller sev4.")
		}
	}
	person := func(key string, was *personOut) (*int64, bool) {
		v, ok := raw[key]
		if !ok {
			if was == nil {
				return nil, false
			}
			return &was.ID, false
		}
		var id *int64
		if json.Unmarshal(v, &id) != nil || (id != nil && !c.activeUser(*id)) {
			f[key] = c.Say("Choose an active person.", "Velg en aktiv person.")
			return nil, false
		}
		return id, true
	}
	commander, commanderSet := person("commanderId", o.Commander)
	comms, commsSet := person("commsId", o.Comms)
	var serviceIDs []int64
	var serviceKeys []string
	_, servicesSet := raw["services"]
	if servicesSet {
		if json.Unmarshal(raw["services"], &serviceKeys) != nil || len(serviceKeys) < 1 || len(serviceKeys) > 20 {
			f["services"] = c.Say("Choose 1 to 20 services.", "Velg 1 til 20 tjenester.")
		}
		for _, k := range serviceKeys {
			var id int64
			if err = c.DB.QueryRow(`SELECT id FROM services WHERE key=? AND archived_at IS NULL`, k).Scan(&id); err != nil || slices.Contains(serviceIDs, id) {
				f["services"] = c.Say("Each service must exist, once.", "Hver tjeneste må finnes, én gang.")
				break
			}
			serviceIDs = append(serviceIDs, id)
		}
	}
	if len(f) > 0 {
		return nil, c.invalid(f)
	}
	now := c.Now()
	changed := false
	if title != o.Title {
		changed = true
		if _, err = addIncidentEvent(c.DB, o.id, now, "status", c.User.ID, "Title changed to: "+title, map[string]any{"field": "title", "from": o.Title, "to": title}); err != nil {
			return nil, err
		}
	}
	if severity != o.Severity {
		changed = true
		if _, err = addIncidentEvent(c.DB, o.id, now, "severity", c.User.ID, fmt.Sprintf("Severity changed from %s to %s", o.Severity, severity), map[string]any{"from": o.Severity, "to": severity}); err != nil {
			return nil, err
		}
	}
	for _, p := range []struct {
		set  bool
		role string
		to   *int64
		was  *personOut
	}{{commanderSet, "commander", commander, o.Commander}, {commsSet, "comms", comms, o.Comms}} {
		if !p.set || (p.to == nil && p.was == nil) || (p.to != nil && p.was != nil && *p.to == p.was.ID) {
			continue
		}
		changed = true
		body := "Cleared the " + p.role
		var who any
		if p.to != nil {
			var name string
			_ = c.DB.QueryRow(`SELECT name FROM users WHERE id=?`, *p.to).Scan(&name)
			body, who = name+" is now "+p.role, *p.to
		}
		if _, err = addIncidentEvent(c.DB, o.id, now, "assign", c.User.ID, body, map[string]any{"role": p.role, "userId": who}); err != nil {
			return nil, err
		}
	}
	primary := o.serviceID
	if servicesSet {
		changed = true
		primary = serviceIDs[0]
		if _, err = c.DB.Exec(`DELETE FROM incident_services WHERE incident_id=?`, o.id); err != nil {
			return nil, err
		}
		for _, id := range serviceIDs {
			if _, err = c.DB.Exec(`INSERT INTO incident_services(incident_id,service_id) VALUES(?,?)`, o.id, id); err != nil {
				return nil, err
			}
		}
		if _, err = addIncidentEvent(c.DB, o.id, now, "assign", c.User.ID, "Services: "+strings.Join(serviceKeys, ", "), map[string]any{"field": "services", "services": serviceKeys}); err != nil {
			return nil, err
		}
	}
	if changed {
		if _, err = c.DB.Exec(`UPDATE incidents SET title=?,severity=?,commander_id=?,comms_id=?,service_id=?,version=version+1 WHERE id=?`, title, severity, commander, comms, primary, o.id); err != nil {
			return nil, err
		}
		if err = c.auditIncident("incident.update", &o, c.User.Name+" updated "+incidentLabel(n), nil); err != nil {
			return nil, err
		}
	}
	if o, err = c.incidentByNumber(n); err != nil {
		return nil, err
	}
	return c.incidentDetailOf(o)
}
