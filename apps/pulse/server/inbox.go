package main

import (
	"cmp"
	"fmt"
	"slices"
)

// The alert inbox (plan 6.3 screen 10, slice X5): what needs a person now. One row per open incident with
// its paging alerts, and one row per firing alert that nobody has taken: its action is notify or none, or
// it pages but its incident is over. An alert under an active silence is left out at once, also before the
// evaluator has moved its state.

type inboxRow struct {
	Key         string          `json:"key"` // incident-1010 or alert-55: stable while the row lives
	Kind        string          `json:"kind"`
	Level       string          `json:"level"`
	NeedsAck    bool            `json:"needsAck"`
	Title       string          `json:"title"`
	ServiceKey  string          `json:"serviceKey"`
	ServiceName string          `json:"serviceName"`
	At          int64           `json:"at"`
	EventID     *int64          `json:"eventId"`
	RuleID      *int64          `json:"ruleId"`
	Action      string          `json:"action,omitempty"`
	Values      any             `json:"values"`
	Incident    *incidentOut    `json:"incident"`
	Alerts      []alertEventRow `json:"alerts"`
	// SameService is how many alerts of the service "acknowledge all" would take, this one included.
	SameService int `json:"sameService"`
}

var levelOfSeverity = map[string]string{"sev1": "critical", "sev2": "critical", "sev3": "warning", "sev4": "info"}

// looseAlerts are the firing alerts nobody has taken that no open incident holds, oldest first.
func (c *Ctx) looseAlerts() ([]alertEventRow, error) {
	rows, err := c.DB.Query(`SELECT ` + alertEventColumns + `,r.id,s.id FROM alert_states a
JOIN alert_events e ON e.id=(SELECT MAX(x.id) FROM alert_events x WHERE x.rule_id=a.rule_id AND x.service_id=a.service_id AND x.to_state='firing')
JOIN alert_rules r ON r.id=a.rule_id JOIN services s ON s.id=a.service_id LEFT JOIN users u ON u.id=e.acked_by
WHERE a.state='firing' AND e.acked_by IS NULL AND (r.action<>'page' OR NOT EXISTS(
 SELECT 1 FROM incident_alerts ia JOIN incidents i ON i.id=ia.incident_id JOIN alert_events y ON y.id=ia.alert_event_id
 WHERE i.status<>'resolved' AND y.rule_id=a.rule_id AND y.service_id=a.service_id))
ORDER BY e.at,e.id`)
	if err != nil {
		return nil, err
	}
	type found struct {
		row           alertEventRow
		rule, service int64
	}
	var all []found
	for rows.Next() {
		var f found
		if f.row, err = scanAlertEvent(extraScan{rows, []any{&f.rule, &f.service}}); err != nil {
			rows.Close()
			return nil, err
		}
		all = append(all, f)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return nil, err
	}
	now := c.Now()
	sil, err := loadSilences(c.DB, now)
	if err != nil {
		return nil, err
	}
	e := &evaluator{sil: sil}
	out := []alertEventRow{}
	for _, f := range all {
		if !e.silenced(f.rule, f.service, now) {
			out = append(out, f.row)
		}
	}
	return out, nil
}

// extraScan lets a scan function of fewer columns read a row that has more behind them.
type extraScan struct {
	r     interface{ Scan(...any) error }
	extra []any
}

func (x extraScan) Scan(dest ...any) error { return x.r.Scan(append(dest, x.extra...)...) }

// getInbox is GET /alerts/inbox: what still needs an acknowledge first, then by level, newest first.
func (s *Server) getInbox(c *Ctx) (any, error) {
	loose, err := c.looseAlerts()
	if err != nil {
		return nil, err
	}
	per := map[string]int{}
	for _, a := range loose {
		if a.Action != "page" {
			per[a.ServiceKey]++
		}
	}
	out := []inboxRow{}
	for _, a := range loose {
		id, rule := a.ID, a.RuleID
		out = append(out, inboxRow{Key: "alert-" + fmtID(id), Kind: "alert", Level: a.Level, NeedsAck: true, Title: a.RuleName, ServiceKey: a.ServiceKey, ServiceName: a.ServiceName,
			At: a.At, EventID: &id, RuleID: &rule, Action: a.Action, Values: a.Values, Alerts: []alertEventRow{}, SameService: per[a.ServiceKey]})
	}
	// Incidents only for those who may read them; an alert row carries nothing of one.
	if c.User.Can("incident.read") {
		rows, err := c.DB.Query(`SELECT ` + incidentColumns + ` FROM ` + incidentFrom + ` WHERE i.status<>'resolved' ORDER BY i.number`)
		if err != nil {
			return nil, err
		}
		var open []incidentOut
		for rows.Next() {
			o, err := scanIncident(rows)
			if err != nil {
				rows.Close()
				return nil, err
			}
			open = append(open, o)
		}
		rows.Close()
		if err = rows.Err(); err != nil {
			return nil, err
		}
		for i := range open {
			o := &open[i]
			alerts, err := c.pagingAlerts(o.id)
			if err != nil {
				return nil, err
			}
			out = append(out, inboxRow{Key: fmt.Sprintf("incident-%d", o.Number), Kind: "incident", Level: levelOfSeverity[o.Severity], NeedsAck: o.Status == "triggered",
				Title: o.Title, ServiceKey: o.Service.Key, ServiceName: o.Service.Name, At: o.OpenedAt, Incident: o, Alerts: alerts, SameService: per[o.Service.Key]})
		}
	}
	rank := func(r inboxRow) int {
		n := slices.Index([]string{"critical", "warning", "info"}, r.Level)
		if !r.NeedsAck {
			n += 3
		}
		return n
	}
	slices.SortFunc(out, func(a, b inboxRow) int {
		return cmp.Or(cmp.Compare(rank(a), rank(b)), cmp.Compare(b.At, a.At), cmp.Compare(a.Key, b.Key))
	})
	return out, nil
}

// pagingAlerts are the alerts an incident holds, one per rule and service (the newest event), oldest first.
func (c *Ctx) pagingAlerts(incidentID int64) ([]alertEventRow, error) {
	rows, err := c.DB.Query(`SELECT `+alertEventColumns+` FROM `+alertEventFrom+` WHERE e.id IN (
 SELECT MAX(x.id) FROM alert_events x JOIN incident_alerts ia ON ia.alert_event_id=x.id WHERE ia.incident_id=? AND x.to_state='firing' GROUP BY x.rule_id,x.service_id)
ORDER BY e.at,e.id`, incidentID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []alertEventRow{}
	for rows.Next() {
		a, err := scanAlertEvent(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return out, rows.Err()
}

type ackManyBody struct {
	seen
	ServiceKey string `json:"serviceKey"`
	RuleID     int64  `json:"ruleId"`
}

// ackMany is POST /alerts/ack: every alert of a service, or of a rule, that the inbox lists alone. An alert
// that pages is acknowledged through its incident and is never touched here.
func (s *Server) ackMany(c *Ctx) (any, error) {
	var b ackManyBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	if (b.ServiceKey == "") == (b.RuleID == 0) {
		msg := c.Say("Name a service or a rule, not both.", "Oppgi en tjeneste eller en regel, ikke begge.")
		return nil, c.invalid(map[string]string{"serviceKey": msg, "ruleId": msg})
	}
	var there int
	if err := c.DB.QueryRow(`SELECT (SELECT COUNT(*) FROM services WHERE key=?)+(SELECT COUNT(*) FROM alert_rules WHERE id=?)`, b.ServiceKey, b.RuleID).Scan(&there); err != nil {
		return nil, err
	}
	if there == 0 {
		return nil, c.NotFound()
	}
	loose, err := c.looseAlerts()
	if err != nil {
		return nil, err
	}
	ids := []int64{}
	for _, a := range loose {
		if a.Action == "page" || (b.ServiceKey != "" && a.ServiceKey != b.ServiceKey) || (b.RuleID != 0 && a.RuleID != b.RuleID) {
			continue
		}
		if _, err = c.DB.Exec(`UPDATE alert_events SET acked_by=?,acked_at=? WHERE id=?`, c.User.ID, stamp(c.Now()), a.ID); err != nil {
			return nil, err
		}
		if err = c.Audit("alert.ack", "alert", fmtID(a.ID), c.User.Name+" acknowledged "+a.RuleName+" on "+a.ServiceKey, nil); err != nil {
			return nil, err
		}
		ids = append(ids, a.ID)
	}
	if len(ids) == 0 {
		return nil, c.Fail(409, "nothingToAcknowledge", "There is nothing left to acknowledge.", "Det er ingenting igjen å bekrefte.")
	}
	return map[string]any{"done": len(ids), "eventIds": ids}, nil
}
