package main

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"reflect"
	"strconv"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Alert rules (plan 3.1 alerting, 5.3, 6.1): CRUD with the two whitelists, the enabled switch and the
// ?service= filter. A rule belongs to a team; lead and engineer change only their own team's rules.

var (
	alertLevels   = []string{"critical", "warning", "info"}
	alertAggs     = []string{"avg", "max", "min", "last"}
	alertActions  = []string{"none", "notify", "page"}
	alertSeverity = []string{"sev1", "sev2", "sev3", "sev4"}
	alertWindows  = []int{1, 5, 15, 60}
)

type alertRuleBody struct {
	Name             string          `json:"name"`
	Description      string          `json:"description"`
	TeamKey          string          `json:"teamKey"`
	Level            string          `json:"level"`
	Scope            json.RawMessage `json:"scope"`
	Condition        json.RawMessage `json:"condition"`
	Agg              string          `json:"agg"`
	WindowMinutes    int             `json:"windowMinutes"`
	ForMinutes       int             `json:"forMinutes"`
	RecoverMinutes   *int            `json:"recoverMinutes"`
	NoData           string          `json:"noData"`
	Action           string          `json:"action"`
	IncidentSeverity string          `json:"incidentSeverity"`
	RunbookMd        string          `json:"runbookMd"`
	Enabled          *bool           `json:"enabled"`
	Version          int             `json:"version"`
}

type alertRuleRow struct {
	ID               int64           `json:"id"`
	Name             string          `json:"name"`
	Description      string          `json:"description"`
	Team             teamRef         `json:"team"`
	Level            string          `json:"level"`
	Scope            json.RawMessage `json:"scope"`
	Condition        json.RawMessage `json:"condition"`
	Agg              string          `json:"agg"`
	WindowMinutes    int             `json:"windowMinutes"`
	ForMinutes       int             `json:"forMinutes"`
	RecoverMinutes   int             `json:"recoverMinutes"`
	NoData           string          `json:"noData"`
	Action           string          `json:"action"`
	IncidentSeverity *string         `json:"incidentSeverity"`
	RunbookMd        string          `json:"runbookMd"`
	Enabled          bool            `json:"enabled"`
	Version          int             `json:"version"`
	CreatedBy        string          `json:"createdBy"`
	CreatedAt        int64           `json:"createdAt"`
	UpdatedAt        int64           `json:"updatedAt"`
	Firing           int             `json:"firing"`
	Pending          int             `json:"pending"`
	Services         int             `json:"services"`
}

type ruleStateRow struct {
	ServiceKey  string          `json:"serviceKey"`
	ServiceName string          `json:"serviceName"`
	State       string          `json:"state"`
	Since       int64           `json:"since"`
	Values      json.RawMessage `json:"values"`
}

type alertRuleDetail struct {
	alertRuleRow
	States []ruleStateRow `json:"states"`
	Trail  []auditNote    `json:"trail"`
}

const alertRuleFrom = `alert_rules r JOIN teams t ON t.id=r.team_id JOIN users u ON u.id=r.created_by`
const alertRuleColumns = `r.id,r.name,r.description,t.id,t.key,t.name,t.color_hex,r.level,r.scope_json,r.condition_json,r.agg,r.window_minutes,r.for_minutes,r.recover_minutes,r.no_data,r.action,r.incident_severity,r.runbook_md,r.enabled,r.version,u.name,r.created_at,r.updated_at,
(SELECT COUNT(*) FROM alert_states a WHERE a.rule_id=r.id AND a.state='firing'),(SELECT COUNT(*) FROM alert_states a WHERE a.rule_id=r.id AND a.state='pending')`

// alertRuleFields is the whitelist of the rule list's filter bar (the rule= parameter).
var alertRuleFields = map[string]ruleField{
	"level":  {kind: kindChoice, column: "r.level", choices: alertLevels},
	"action": {kind: kindChoice, column: "r.action", choices: alertActions},
	"team":   {kind: kindText, column: "t.key"},
}

func scanAlertRule(rows interface{ Scan(...any) error }) (alertRuleRow, error) {
	var r alertRuleRow
	var scope, cond, created, updated string
	var severity sql.NullString
	err := rows.Scan(&r.ID, &r.Name, &r.Description, &r.Team.ID, &r.Team.Key, &r.Team.Name, &r.Team.ColorHex, &r.Level, &scope, &cond, &r.Agg, &r.WindowMinutes, &r.ForMinutes,
		&r.RecoverMinutes, &r.NoData, &r.Action, &severity, &r.RunbookMd, &r.Enabled, &r.Version, &r.CreatedBy, &created, &updated, &r.Firing, &r.Pending)
	r.Scope, r.Condition = json.RawMessage(scope), json.RawMessage(cond)
	if severity.Valid {
		r.IncidentSeverity = &severity.String
	}
	r.CreatedAt, r.UpdatedAt = stampMillis(created), stampMillis(updated)
	return r, err
}

// fillServices adds the number of services each rule's scope holds now.
func fillRuleServices(db DB, r *alertRuleRow) error {
	n, err := parseRule(string(r.Scope))
	if err != nil {
		return nil
	}
	ids, err := scopeServices(db, n, "")
	r.Services = len(ids)
	return err
}

func (c *Ctx) idParam(name string) (int64, error) {
	id, err := strconv.ParseInt(c.R.PathValue(name), 10, 64)
	if err != nil || id < 1 {
		return 0, c.NotFound()
	}
	return id, nil
}

func (c *Ctx) loadAlertRule(id int64) (*alertRuleDetail, error) {
	row, err := scanAlertRule(c.DB.QueryRow(`SELECT `+alertRuleColumns+` FROM `+alertRuleFrom+` WHERE r.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	if err = fillRuleServices(c.DB, &row); err != nil {
		return nil, err
	}
	d := &alertRuleDetail{alertRuleRow: row, States: []ruleStateRow{}}
	rows, err := c.DB.Query(`SELECT s.key,s.name,a.state,a.since,a.values_json FROM alert_states a JOIN services s ON s.id=a.service_id WHERE a.rule_id=? ORDER BY s.name`, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var st ruleStateRow
		var since, values string
		if err = rows.Scan(&st.ServiceKey, &st.ServiceName, &st.State, &since, &values); err != nil {
			rows.Close()
			return nil, err
		}
		st.Since, st.Values = stampMillis(since), json.RawMessage(values)
		d.States = append(d.States, st)
	}
	rows.Close()
	if d.Trail, err = trailOf(c.DB, "alertRule", fmtID(id)); err != nil {
		return nil, err
	}
	return d, nil
}

func (s *Server) listAlertRules(c *Ctx) (any, error) {
	l := &klar.List{
		Columns: alertRuleColumns, From: alertRuleFrom, Key: "r.id",
		Sorts: map[string]string{
			"name": "r.name COLLATE NOCASE", "level": "CASE r.level WHEN 'critical' THEN 0 WHEN 'warning' THEN 1 ELSE 2 END", "team": "t.name COLLATE NOCASE",
			"enabled": "r.enabled", "updatedAt": "r.updated_at", "action": "r.action",
			"firing": "(SELECT COUNT(*) FROM alert_states a WHERE a.rule_id=r.id AND a.state='firing')",
		},
		Sort: "name",
	}
	levels, err := c.Values("level", alertLevels...)
	if err != nil {
		return nil, err
	}
	klar.In(l, "r.level", levels)
	actions, err := c.Values("action", alertActions...)
	if err != nil {
		return nil, err
	}
	klar.In(l, "r.action", actions)
	teams, err := c.Values("team")
	if err != nil {
		return nil, err
	}
	klar.In(l, "t.key", teams)
	switch c.Param("enabled") {
	case "1":
		l.Where("r.enabled=1")
	case "0":
		l.Where("r.enabled=0")
	case "":
	default:
		return nil, c.Invalid("enabled", "Use 1 or 0.", "Bruk 1 eller 0.")
	}
	l.Search(c.Param("q"), "r.name", "r.description")
	if err = c.ruleList(l, alertRuleFields); err != nil {
		return nil, err
	}
	if key := c.Param("service"); key != "" {
		ids, err := c.rulesHolding(key)
		if err != nil {
			return nil, err
		}
		if ids == nil {
			return nil, c.Invalid("service", "No such service.", "Ingen slik tjeneste.")
		}
		if len(ids) == 0 {
			l.Where("0")
		} else {
			klar.In(l, "r.id", ids)
		}
	}
	page, err := c.Page(l, func(rows *sql.Rows) (any, error) { return scanAlertRule(rows) })
	if err != nil {
		return nil, err
	}
	items := page.Items.([]any)
	for i, it := range items {
		row := it.(alertRuleRow)
		if err = fillRuleServices(c.DB, &row); err != nil {
			return nil, err
		}
		items[i] = row
	}
	return page, nil
}

// rulesHolding returns the ids of the rules whose scope holds the service; nil for an unknown service.
func (c *Ctx) rulesHolding(key string) ([]int64, error) {
	var sid int64
	if err := c.DB.QueryRow(`SELECT id FROM services WHERE key=?`, key).Scan(&sid); err != nil {
		return nil, nil
	}
	rows, err := c.DB.Query(`SELECT id,scope_json FROM alert_rules ORDER BY id`)
	if err != nil {
		return nil, err
	}
	type pair struct {
		id    int64
		scope string
	}
	var all []pair
	for rows.Next() {
		var p pair
		if err = rows.Scan(&p.id, &p.scope); err != nil {
			rows.Close()
			return nil, err
		}
		all = append(all, p)
	}
	rows.Close()
	out := []int64{}
	for _, p := range all {
		n, err := parseRule(p.scope)
		if err != nil {
			continue
		}
		ids, err := scopeServices(c.DB, n, "s.id=?", sid)
		if err != nil {
			return nil, err
		}
		if len(ids) > 0 {
			out = append(out, p.id)
		}
	}
	return out, nil
}

func (s *Server) getAlertRule(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	return c.loadAlertRule(id)
}

type alertChecked struct {
	teamID   int64
	scope    string
	cond     string
	severity any
	recover  int
	noData   string
	enabled  *bool
}

func compactJSON(raw json.RawMessage) string {
	var b bytes.Buffer
	if err := json.Compact(&b, raw); err != nil {
		return ""
	}
	return b.String()
}

// checkAlertRule validates a body against the whitelists and the database (plan 6.1).
func (c *Ctx) checkAlertRule(b *alertRuleBody) (*alertChecked, error) {
	f := map[string]string{}
	out := &alertChecked{recover: 5, noData: "ok", enabled: b.Enabled}
	b.Name = trimSpace(b.Name)
	if n := utf8.RuneCountInString(b.Name); n < 1 || n > 200 {
		f["name"] = c.Say("Enter a name of 1 to 200 characters.", "Skriv et navn på 1 til 200 tegn.")
	}
	if utf8.RuneCountInString(b.Description) > 2000 {
		f["description"] = c.Say("Use at most 2000 characters.", "Bruk høyst 2000 tegn.")
	}
	if utf8.RuneCountInString(b.RunbookMd) > 20000 {
		f["runbookMd"] = c.Say("Use at most 20 000 characters.", "Bruk høyst 20 000 tegn.")
	}
	if err := c.DB.QueryRow(`SELECT id FROM teams WHERE key=?`, b.TeamKey).Scan(&out.teamID); errors.Is(err, sql.ErrNoRows) {
		f["teamKey"] = c.Say("Choose a team.", "Velg et team.")
	} else if err != nil {
		return nil, err
	}
	if !contains(alertLevels, b.Level) {
		f["level"] = c.Say("Choose critical, warning or info.", "Velg critical, warning eller info.")
	}
	if !contains(alertAggs, b.Agg) {
		f["agg"] = c.Say("Choose avg, max, min or last.", "Velg avg, max, min eller last.")
	}
	okWindow := false
	for _, w := range alertWindows {
		okWindow = okWindow || w == b.WindowMinutes
	}
	if !okWindow {
		f["windowMinutes"] = c.Say("Choose 1, 5, 15 or 60 minutes.", "Velg 1, 5, 15 eller 60 minutter.")
	}
	if b.ForMinutes < 0 || b.ForMinutes > 60 {
		f["forMinutes"] = c.Say("Use 0 to 60 minutes.", "Bruk 0 til 60 minutter.")
	}
	if b.RecoverMinutes != nil {
		if *b.RecoverMinutes < 0 || *b.RecoverMinutes > 30 {
			f["recoverMinutes"] = c.Say("Use 0 to 30 minutes.", "Bruk 0 til 30 minutter.")
		}
		out.recover = *b.RecoverMinutes
	}
	if b.NoData != "" {
		out.noData = b.NoData
	}
	if out.noData != "ok" && out.noData != "alert" {
		f["noData"] = c.Say("Choose ok or alert.", "Velg ok eller alert.")
	}
	if !contains(alertActions, b.Action) {
		f["action"] = c.Say("Choose none, notify or page.", "Velg none, notify eller page.")
	}
	if b.Action == "page" {
		if !contains(alertSeverity, b.IncidentSeverity) {
			f["incidentSeverity"] = c.Say("A rule that pages needs a severity from sev1 to sev4.", "En regel som varsler på vakt trenger en alvorlighet fra sev1 til sev4.")
		} else {
			out.severity = b.IncidentSeverity
		}
	}
	if problem := c.checkRuleJSON(b.Scope, scopeFields, true); problem != "" {
		f["scope"] = problem
	} else {
		out.scope = compactJSON(b.Scope)
	}
	if problem := c.checkRuleJSON(b.Condition, conditionFields, false); problem != "" {
		f["condition"] = problem
	} else {
		out.cond = canonicalRule(b.Condition, conditionFields)
	}
	if len(f) > 0 {
		return nil, c.invalid(f)
	}
	return out, nil
}

// checkRuleJSON returns the first problem with a scope (needsService) or a condition, or "".
func (c *Ctx) checkRuleJSON(raw json.RawMessage, fields map[string]ruleField, scope bool) string {
	if len(bytes.TrimSpace(raw)) == 0 || string(bytes.TrimSpace(raw)) == "null" {
		if scope {
			return c.Say("Choose which services the rule covers.", "Velg hvilke tjenester regelen gjelder.")
		}
		return c.Say("Add a condition.", "Legg til et vilkår.")
	}
	n, err := parseRule(string(raw))
	if err != nil {
		return c.Say("The rule is not a valid rule.", "Regelen er ikke en gyldig regel.")
	}
	if p := n.validate(fields, false); p != nil {
		return c.Say(p.en, p.nb)
	}
	if n.completeConditions() == 0 {
		if scope {
			return c.Say("Choose which services the rule covers: a scope with no condition would cover nothing.", "Velg hvilke tjenester regelen gjelder: et omfang uten vilkår dekker ingenting.")
		}
		return c.Say("Add a condition.", "Legg til et vilkår.")
	}
	if scope {
		ids, err := scopeServices(c.DB, n, "")
		if err == nil && len(ids) == 0 {
			return c.Say("The scope matches no service.", "Omfanget treffer ingen tjeneste.")
		}
	}
	return ""
}

func trimSpace(s string) string {
	return string(bytes.TrimSpace([]byte(s)))
}

func (c *Ctx) ruleConflict(id int64) error {
	cur, e := c.loadAlertRule(id)
	if e != nil {
		return e
	}
	return &Problem{Status: 409, Code: "conflict", Message: c.Say("Someone else saved this rule first.", "Noen andre lagret denne regelen først."), Fields: map[string]string{}, Current: cur}
}

func (s *Server) createAlertRule(c *Ctx) (any, error) {
	var b alertRuleBody
	if err := c.Decode(&b); err != nil {
		return nil, err
	}
	ck, err := c.checkAlertRule(&b)
	if err != nil {
		return nil, err
	}
	if err = c.ownsTeam(ck.teamID); err != nil {
		return nil, err
	}
	enabled := true
	if ck.enabled != nil {
		enabled = *ck.enabled
	}
	now := stamp(c.Now())
	res, err := c.DB.Exec(`INSERT INTO alert_rules(name,description,team_id,level,scope_json,condition_json,agg,window_minutes,for_minutes,recover_minutes,no_data,action,incident_severity,runbook_md,enabled,created_by,created_at,updated_at)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		b.Name, b.Description, ck.teamID, b.Level, ck.scope, ck.cond, b.Agg, b.WindowMinutes, b.ForMinutes, ck.recover, ck.noData, b.Action, ck.severity, b.RunbookMd, enabled, c.User.ID, now, now)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err = c.Audit("alertRule.create", "alertRule", fmtID(id), "Created alert rule "+b.Name, nil); err != nil {
		return nil, err
	}
	c.Status = 201
	return c.loadAlertRule(id)
}

func (s *Server) updateAlertRule(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	old, err := c.loadAlertRule(id)
	if err != nil {
		return nil, err
	}
	var b alertRuleBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if err = c.ownsTeam(old.Team.ID); err != nil {
		return nil, err
	}
	if b.Version != old.Version {
		return nil, c.ruleConflict(id)
	}
	ck, err := c.checkAlertRule(&b)
	if err != nil {
		return nil, err
	}
	if ck.teamID != old.Team.ID {
		if err = c.ownsTeam(ck.teamID); err != nil {
			return nil, err
		}
	}
	enabled := old.Enabled
	if ck.enabled != nil {
		enabled = *ck.enabled
	}
	res, err := c.DB.Exec(`UPDATE alert_rules SET name=?,description=?,team_id=?,level=?,scope_json=?,condition_json=?,agg=?,window_minutes=?,for_minutes=?,recover_minutes=?,no_data=?,action=?,incident_severity=?,runbook_md=?,enabled=?,updated_at=?,version=version+1 WHERE id=? AND version=?`,
		b.Name, b.Description, ck.teamID, b.Level, ck.scope, ck.cond, b.Agg, b.WindowMinutes, b.ForMinutes, ck.recover, ck.noData, b.Action, ck.severity, b.RunbookMd, enabled, stamp(c.Now()), id, b.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, c.ruleConflict(id)
	}
	var changes []change
	add := func(field string, from, to any) {
		if !reflect.DeepEqual(from, to) {
			changes = append(changes, change{field, from, to})
		}
	}
	add("name", old.Name, b.Name)
	add("description", old.Description, b.Description)
	add("team", old.Team.Key, b.TeamKey)
	add("level", old.Level, b.Level)
	add("scope", compactJSON(old.Scope), ck.scope)
	add("condition", compactJSON(old.Condition), ck.cond)
	add("agg", old.Agg, b.Agg)
	add("windowMinutes", old.WindowMinutes, b.WindowMinutes)
	add("forMinutes", old.ForMinutes, b.ForMinutes)
	add("recoverMinutes", old.RecoverMinutes, ck.recover)
	add("noData", old.NoData, ck.noData)
	add("action", old.Action, b.Action)
	add("runbookMd", old.RunbookMd, b.RunbookMd)
	add("enabled", old.Enabled, enabled)
	if changes == nil {
		changes = []change{}
	}
	if err = c.Audit("alertRule.update", "alertRule", fmtID(id), "Updated alert rule "+b.Name, map[string]any{"changes": changes}); err != nil {
		return nil, err
	}
	return c.loadAlertRule(id)
}

type enabledBody struct {
	Enabled *bool `json:"enabled"`
	Version int   `json:"version"`
}

// setAlertRuleEnabled is PATCH /alert-rules/:id/enabled. It is a person's change, so it bumps version.
func (s *Server) setAlertRuleEnabled(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	old, err := c.loadAlertRule(id)
	if err != nil {
		return nil, err
	}
	var b enabledBody
	if err = c.Decode(&b); err != nil {
		return nil, err
	}
	if b.Enabled == nil {
		return nil, c.invalid(map[string]string{"enabled": c.Say("Say true or false.", "Si true eller false.")})
	}
	if err = c.ownsTeam(old.Team.ID); err != nil {
		return nil, err
	}
	if b.Version != old.Version {
		return nil, c.ruleConflict(id)
	}
	res, err := c.DB.Exec(`UPDATE alert_rules SET enabled=?,updated_at=?,version=version+1 WHERE id=? AND version=?`, *b.Enabled, stamp(c.Now()), id, b.Version)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, c.ruleConflict(id)
	}
	word := "Turned off"
	if *b.Enabled {
		word = "Turned on"
	}
	if err = c.Audit("alertRule.enabled", "alertRule", fmtID(id), word+" alert rule "+old.Name, map[string]any{"changes": []change{{"enabled", old.Enabled, *b.Enabled}}}); err != nil {
		return nil, err
	}
	return c.loadAlertRule(id)
}

func (s *Server) deleteAlertRule(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	old, err := c.loadAlertRule(id)
	if err != nil {
		return nil, err
	}
	if err = c.ownsTeam(old.Team.ID); err != nil {
		return nil, err
	}
	var live int
	if err = c.DB.QueryRow(`SELECT COUNT(*) FROM silences WHERE rule_id=? AND ends_at>?`, id, stamp(c.Now())).Scan(&live); err != nil {
		return nil, err
	}
	if live > 0 {
		return nil, c.Fail(409, "inUse", "A silence that has not ended names this rule. End it first.", "En demping som ikke er avsluttet nevner denne regelen. Avslutt den først.")
	}
	for _, q := range []string{`DELETE FROM silences WHERE rule_id=?`, `DELETE FROM incident_alerts WHERE alert_event_id IN (SELECT id FROM alert_events WHERE rule_id=?)`, `DELETE FROM alert_events WHERE rule_id=?`, `DELETE FROM alert_states WHERE rule_id=?`, `DELETE FROM alert_rules WHERE id=?`} {
		if _, err = c.DB.Exec(q, id); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("alertRule.delete", "alertRule", fmtID(id), "Deleted alert rule "+old.Name, nil); err != nil {
		return nil, err
	}
	c.Status = 204
	return nil, nil
}

func (s *Server) listRuleEvents(c *Ctx) (any, error) {
	id, err := c.idParam("id")
	if err != nil {
		return nil, err
	}
	var one int
	if err = c.DB.QueryRow(`SELECT 1 FROM alert_rules WHERE id=?`, id).Scan(&one); err != nil {
		return nil, c.NotFound()
	}
	return c.listEvents(fmt.Sprintf("e.rule_id=%d", id))
}
