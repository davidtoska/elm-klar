package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"slices"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Alerts (plan 6.1): the firing list, the events of one rule, acknowledge and unacknowledge. An alert
// is a (rule, service) pair in state firing; its newest firing event is what a person acknowledges.
// Incidents join in S16: an alert with action page will then be acknowledged through its incident.

type alertEventRow struct {
	ID          int64           `json:"id"`
	RuleID      int64           `json:"ruleId"`
	RuleName    string          `json:"ruleName"`
	Level       string          `json:"level"`
	Action      string          `json:"action"`
	ServiceKey  string          `json:"serviceKey"`
	ServiceName string          `json:"serviceName"`
	From        string          `json:"from"`
	To          string          `json:"to"`
	At          int64           `json:"at"`
	Values      json.RawMessage `json:"values"`
	IncidentID  *int64          `json:"incidentId"`
	AckedBy     *string         `json:"ackedBy"`
	AckedAt     *int64          `json:"ackedAt"`
}

const alertEventColumns = `e.id,e.rule_id,r.name,r.level,r.action,s.key,s.name,e.from_state,e.to_state,e.at,e.values_json,e.incident_id,u.name,e.acked_at`
const alertEventFrom = `alert_events e JOIN alert_rules r ON r.id=e.rule_id JOIN services s ON s.id=e.service_id LEFT JOIN users u ON u.id=e.acked_by`

func scanAlertEvent(rows interface{ Scan(...any) error }) (alertEventRow, error) {
	var e alertEventRow
	var at, values string
	var incident sql.NullInt64
	var by, acked sql.NullString
	err := rows.Scan(&e.ID, &e.RuleID, &e.RuleName, &e.Level, &e.Action, &e.ServiceKey, &e.ServiceName, &e.From, &e.To, &at, &values, &incident, &by, &acked)
	e.At, e.Values = stampMillis(at), json.RawMessage(values)
	if incident.Valid {
		e.IncidentID = &incident.Int64
	}
	if by.Valid {
		e.AckedBy = &by.String
	}
	if acked.Valid {
		ms := stampMillis(acked.String)
		e.AckedAt = &ms
	}
	return e, err
}

// listEvents is the list of alert events under a condition the caller wrote (the rule's id).
func (c *Ctx) listEvents(cond string) (any, error) {
	l := &klar.List{
		Columns: alertEventColumns, From: alertEventFrom, Key: "e.id",
		Sorts: map[string]string{"at": "e.at", "service": "s.name COLLATE NOCASE", "to": "e.to_state"},
		Sort:  "at", Desc: true,
	}
	l.Where(cond)
	services, err := c.Values("service")
	if err != nil {
		return nil, err
	}
	klar.In(l, "s.key", services)
	states, err := c.Values("to", "ok", "pending", "firing", "silenced")
	if err != nil {
		return nil, err
	}
	klar.In(l, "e.to_state", states)
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanAlertEvent(rows) })
}

// listFiring is GET /alerts: the alerts that are firing now, one row each with their newest firing event.
func (s *Server) listFiring(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: alertEventColumns,
		From: `alert_states a JOIN alert_events e ON e.id=(SELECT MAX(x.id) FROM alert_events x WHERE x.rule_id=a.rule_id AND x.service_id=a.service_id AND x.to_state='firing')
JOIN alert_rules r ON r.id=a.rule_id JOIN services s ON s.id=a.service_id LEFT JOIN users u ON u.id=e.acked_by`,
		Key: "e.id",
		Sorts: map[string]string{
			"at": "e.at", "level": "CASE r.level WHEN 'critical' THEN 0 WHEN 'warning' THEN 1 ELSE 2 END",
			"service": "s.name COLLATE NOCASE", "rule": "r.name COLLATE NOCASE",
		},
		Sort: "level",
	}
	l.Where("a.state='firing'")
	levels, err := c.Values("level", alertLevels...)
	if err != nil {
		return nil, err
	}
	klar.In(l, "r.level", levels)
	services, err := c.Values("service")
	if err != nil {
		return nil, err
	}
	klar.In(l, "s.key", services)
	switch c.Param("acked") {
	case "1":
		l.Where("e.acked_by IS NOT NULL")
	case "0":
		l.Where("e.acked_by IS NULL")
	case "":
	default:
		return nil, c.Invalid("acked", "Use 1 or 0.", "Bruk 1 eller 0.")
	}
	l.Search(c.Param("q"), "r.name", "s.name", "s.key")
	return c.Page(l, func(rows *sql.Rows) (any, error) { return scanAlertEvent(rows) })
}

func (c *Ctx) loadAlertEvent(id int64) (alertEventRow, error) {
	e, err := scanAlertEvent(c.DB.QueryRow(`SELECT `+alertEventColumns+` FROM `+alertEventFrom+` WHERE e.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return e, c.NotFound()
	}
	return e, err
}

// ackAlert is POST /alerts/:id/ack. The first person wins; the second gets 409 naming the first.
func (s *Server) ackAlert(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	ev, err := c.loadAlertEvent(id)
	if err != nil {
		return nil, err
	}
	if ev.AckedBy != nil {
		return nil, c.alreadyAcked(ev)
	}
	var state string
	if err = c.DB.QueryRow(`SELECT state FROM alert_states a JOIN alert_events e ON e.rule_id=a.rule_id AND e.service_id=a.service_id WHERE e.id=?`, id).Scan(&state); err != nil || state != "firing" || ev.To != "firing" {
		return nil, c.Fail(409, "notFiring", "That alert is no longer firing.", "Den varslingen utløses ikke lenger.")
	}
	res, err := c.DB.Exec(`UPDATE alert_events SET acked_by=?,acked_at=? WHERE id=? AND acked_by IS NULL`, c.User.ID, stamp(c.Now()), id)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		cur, e := c.loadAlertEvent(id)
		if e != nil {
			return nil, e
		}
		return nil, c.alreadyAcked(cur)
	}
	if err = c.Audit("alert.ack", "alert", fmtID(id), c.User.Name+" acknowledged "+ev.RuleName+" on "+ev.ServiceKey, nil); err != nil {
		return nil, err
	}
	return c.loadAlertEvent(id)
}

func (c *Ctx) alreadyAcked(ev alertEventRow) error {
	who := ""
	if ev.AckedBy != nil {
		who = *ev.AckedBy
	}
	return &Problem{Status: 409, Code: "alreadyAcknowledged", Message: c.Say("Already acknowledged by "+who+".", "Allerede bekreftet av "+who+"."),
		Fields: map[string]string{}, Current: ev}
}

// unackWindow is how long after an acknowledge it can be undone (plan 6.1).
const unackWindow = 10 * time.Second

type unackBody struct {
	EventID  int64   `json:"eventId"`
	EventIDs []int64 `json:"eventIds"`
}

// unackAlert is POST /alerts/unack: the person who acknowledged takes it back within 10 seconds. With
// eventIds it takes back all of them ("acknowledge all"), or none when one cannot be.
func (s *Server) unackAlert(c *Ctx) (any, error) {
	var b unackBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	ids := b.EventIDs
	if b.EventID != 0 {
		ids = append(ids, b.EventID)
	}
	if len(ids) == 0 || len(ids) > 500 || slices.ContainsFunc(ids, func(id int64) bool { return id < 1 }) {
		return nil, c.invalid(map[string]string{"eventId": c.Say("Name the alert.", "Si hvilken varsling.")})
	}
	var ev alertEventRow
	for _, id := range ids {
		var err error
		if ev, err = c.unack(id); err != nil {
			return nil, err
		}
	}
	if b.EventID == 0 {
		return map[string]any{"done": len(ids)}, nil
	}
	return ev, nil
}

func (c *Ctx) unack(id int64) (alertEventRow, error) {
	ev, err := c.loadAlertEvent(id)
	if err != nil {
		return ev, err
	}
	if ev.AckedBy == nil || ev.AckedAt == nil {
		return ev, c.Fail(409, "notAcknowledged", "That alert is not acknowledged.", "Den varslingen er ikke bekreftet.")
	}
	var by int64
	if err = c.DB.QueryRow(`SELECT acked_by FROM alert_events WHERE id=?`, id).Scan(&by); err != nil {
		return ev, err
	}
	if by != c.User.ID {
		return ev, c.Fail(403, "notYourAck", "Only the person who acknowledged can undo it.", "Bare den som bekreftet kan angre.")
	}
	if c.Now().Sub(time.UnixMilli(*ev.AckedAt)) > unackWindow {
		return ev, c.Fail(409, "tooLate", "It is more than 10 seconds since you acknowledged.", "Det er mer enn 10 sekunder siden du bekreftet.")
	}
	if _, err = c.DB.Exec(`UPDATE alert_events SET acked_by=NULL,acked_at=NULL WHERE id=?`, id); err != nil {
		return ev, err
	}
	if err = c.Audit("alert.unack", "alert", fmtID(id), c.User.Name+" undid the acknowledge of "+ev.RuleName+" on "+ev.ServiceKey, nil); err != nil {
		return ev, err
	}
	return c.loadAlertEvent(id)
}

// alertTile is the overview's alert tile: how many alerts fire, by level.
func alertTile(db DB) (map[string]any, error) {
	rows, err := db.Query(`SELECT r.level,COUNT(*) FROM alert_states a JOIN alert_rules r ON r.id=a.rule_id WHERE a.state='firing' GROUP BY r.level`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	by := map[string]int{"critical": 0, "warning": 0, "info": 0}
	total := 0
	for rows.Next() {
		var level string
		var n int
		if err = rows.Scan(&level, &n); err != nil {
			return nil, err
		}
		by[level] = n
		total += n
	}
	return map[string]any{"name": "alerts", "value": total, "byLevel": by}, rows.Err()
}
