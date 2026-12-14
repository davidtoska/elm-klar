package main

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"errors"
	"sort"
	"strings"
	"time"
)

type AlertRule struct {
	ID            int64           `json:"id"`
	Name          string          `json:"name"`
	Description   string          `json:"description"`
	Severity      string          `json:"severity"`
	Rule          json.RawMessage `json:"rule"`
	WindowMinutes int             `json:"windowMinutes"`
	Enabled       bool            `json:"enabled"`
	Notify        string          `json:"notify"`
	Version       int             `json:"version"`
	CreatedAt     string          `json:"createdAt"`
	UpdatedAt     string          `json:"updatedAt"`
	Firing        int             `json:"firing"`
}

const alertSelect = `SELECT id,name,description,severity,rule,window_minutes,enabled,notify,version,created_at,updated_at FROM alert_rules`

func scanAlert(r interface{ Scan(...any) error }) (AlertRule, error) {
	var a AlertRule
	var rule string
	err := r.Scan(&a.ID, &a.Name, &a.Description, &a.Severity, &rule, &a.WindowMinutes, &a.Enabled, &a.Notify, &a.Version, &a.CreatedAt, &a.UpdatedAt)
	a.Rule = json.RawMessage(rule)
	return a, err
}

func alertFields(k serviceKeys) map[string]ruleField {
	keys := make([]string, 0, len(k.idByKey))
	for key := range k.idByKey {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	names := make([]string, len(metricSeeds))
	for i, m := range metricSeeds {
		names[i] = m.Name
	}
	return map[string]ruleField{
		"service": {kind: kindChoice, choices: keys},
		"metric":  {kind: kindChoice, choices: names},
		"value":   {kind: kindNumber},
		"tier":    {kind: kindNumber},
	}
}

// Firing is one series for which a rule is true right now.
type Firing struct {
	Rule     int64   `json:"rule"`
	Name     string  `json:"name"`
	Severity string  `json:"severity"`
	Service  string  `json:"service"`
	Metric   string  `json:"metric"`
	Value    float64 `json:"value"`
}

// evaluate runs one rule against the series: each series gives a row with the mean of its last
// window_minutes of samples.
func (s *Server) evaluate(db DB, a AlertRule, k serviceKeys) ([]Firing, error) {
	node, err := parseRule(string(a.Rule))
	if err != nil {
		return nil, err
	}
	var last int64
	if err = db.QueryRow(`SELECT COALESCE(MAX(ts),0) FROM metric_samples`).Scan(&last); err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT s.key,s.tier,m.name,AVG(x.value) FROM metric_series m JOIN services s ON s.id=m.service JOIN metric_samples x ON x.series=m.id WHERE x.ts>? AND x.ts<=? GROUP BY m.id ORDER BY s.tier,s.name,m.id`, last-int64(a.WindowMinutes)*60, last)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	fields := alertFields(k)
	out := []Firing{}
	for rows.Next() {
		var key, metric string
		var tier int
		var v float64
		if err = rows.Scan(&key, &tier, &metric, &v); err != nil {
			return nil, err
		}
		row := map[string]any{"service": key, "metric": metric, "value": v, "tier": float64(tier)}
		if node.eval(fields, row) {
			out = append(out, Firing{a.ID, a.Name, a.Severity, key, metric, float64(int64(v*100+0.5)) / 100})
		}
	}
	return out, rows.Err()
}

func (s *Server) allAlerts(db DB, where string) ([]AlertRule, error) {
	rows, err := db.Query(alertSelect + where + ` ORDER BY id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []AlertRule
	for rows.Next() {
		a, err := scanAlert(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return out, rows.Err()
}

func (s *Server) firingRules(db DB) ([]Firing, error) {
	k, err := s.serviceKeys(db)
	if err != nil {
		return nil, err
	}
	rules, err := s.allAlerts(db, ` WHERE enabled=1`)
	if err != nil {
		return nil, err
	}
	out := []Firing{}
	for _, a := range rules {
		f, err := s.evaluate(db, a, k)
		if err != nil {
			return nil, err
		}
		out = append(out, f...)
	}
	return out, nil
}

func (s *Server) listAlerts(c *Ctx) (any, error) {
	w := &where{}
	if q := c.q("q"); q != "" {
		w.add(`(name LIKE ? ESCAPE '\' OR description LIKE ? ESCAPE '\')`, likePattern(q), likePattern(q))
	}
	w.in("severity", c.csv("severity"))
	switch c.q("enabled") {
	case "true", "1":
		w.add("enabled=1")
	case "false", "0":
		w.add("enabled=0")
	}
	p := c.paging(25)
	var total int
	if err := c.db.QueryRow(`SELECT count(*) FROM alert_rules`+w.sql(), w.args...).Scan(&total); err != nil {
		return nil, err
	}
	order := c.sortClause(map[string]string{"name": "name", "severity": "severity", "updated": "updated_at"}, "id")
	rows, err := c.db.Query(alertSelect+w.sql()+` ORDER BY `+order+` LIMIT ? OFFSET ?`, append(w.args, p.Size, p.Offset)...)
	if err != nil {
		return nil, err
	}
	items := []AlertRule{}
	for rows.Next() {
		a, err := scanAlert(rows)
		if err != nil {
			rows.Close()
			return nil, err
		}
		items = append(items, a)
	}
	rows.Close()
	firing, err := s.firingRules(c.db)
	if err != nil {
		return nil, err
	}
	for i := range items {
		for _, f := range firing {
			if f.Rule == items[i].ID {
				items[i].Firing++
			}
		}
	}
	return Page{items, total, p.Page, p.Size}, nil
}

func (s *Server) getAlert(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	a, err := scanAlert(c.db.QueryRow(alertSelect+` WHERE id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	return a, err
}

func (s *Server) evaluateAlert(c *Ctx) (any, error) {
	a, err := s.getAlert(c)
	if err != nil {
		return nil, err
	}
	k, err := s.serviceKeys(c.db)
	if err != nil {
		return nil, err
	}
	f, err := s.evaluate(c.db, a.(AlertRule), k)
	return map[string]any{"firing": f, "evaluatedAt": time.Now().UTC().Format(time.RFC3339)}, err
}

type alertInput struct {
	Name          string          `json:"name"`
	Description   string          `json:"description"`
	Severity      string          `json:"severity"`
	Rule          json.RawMessage `json:"rule"`
	WindowMinutes int             `json:"windowMinutes"`
	Enabled       *bool           `json:"enabled"`
	Notify        string          `json:"notify"`
	Version       int             `json:"version"`
}

func (s *Server) checkAlert(c *Ctx, in alertInput) (name, desc, notify, rule string, err error) {
	f := check{}
	name = f.text("name", in.Name, true, 100)
	desc = f.text("description", in.Description, false, 500)
	f.oneOf("severity", in.Severity, "info", "warning", "critical")
	if in.WindowMinutes < 1 || in.WindowMinutes > 1440 {
		f["windowMinutes"] = "Between 1 and 1440 minutes."
	}
	notify = in.Notify
	if notify == "" {
		notify = "oncall"
	}
	f.oneOf("notify", notify, "oncall", "channel", "none")
	if len(in.Rule) == 0 {
		f["rule"] = "Required."
	} else {
		var buf bytes.Buffer
		if e := json.Compact(&buf, in.Rule); e != nil {
			f["rule"] = "Not valid JSON."
		} else if node, e := parseRule(buf.String()); e != nil {
			f["rule"] = e.Error()
		} else {
			k, e := s.serviceKeys(c.db)
			if e != nil {
				return "", "", "", "", e
			}
			if msg := node.validate(alertFields(k), false); msg != "" {
				f["rule"] = msg
			} else if len(node.Children) == 0 {
				f["rule"] = "Add at least one condition."
			}
			rule = buf.String()
		}
	}
	return name, desc, notify, rule, f.err()
}

func (s *Server) createAlert(c *Ctx) (int, any, error) {
	var in alertInput
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	name, desc, notify, rule, err := s.checkAlert(c, in)
	if err != nil {
		return 0, nil, err
	}
	enabled := in.Enabled == nil || *in.Enabled
	stamp := now()
	res, err := c.db.Exec(`INSERT INTO alert_rules(name,description,severity,rule,window_minutes,enabled,notify,created_by,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?)`,
		name, desc, in.Severity, rule, in.WindowMinutes, enabled, notify, c.actor.ID, stamp, stamp)
	if err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			return 0, nil, fieldError("name", "A rule with this name exists.")
		}
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	c.note("create", "alert_rule", id, "Created alert rule "+name)
	a, err := scanAlert(c.db.QueryRow(alertSelect+` WHERE id=?`, id))
	return 201, a, err
}

func (s *Server) updateAlert(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in alertInput
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	name, desc, notify, rule, err := s.checkAlert(c, in)
	if err != nil {
		return 0, nil, err
	}
	cur, err := scanAlert(c.db.QueryRow(alertSelect+` WHERE id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return 0, nil, errNotFound
	}
	if err != nil {
		return 0, nil, err
	}
	if in.Version != cur.Version {
		return 0, nil, &Problem{Status: 409, Code: "conflict", Message: "Someone else changed this rule. Review the current version.", Fields: map[string]string{}, Current: cur}
	}
	enabled := in.Enabled == nil || *in.Enabled
	if _, err = c.db.Exec(`UPDATE alert_rules SET name=?,description=?,severity=?,rule=?,window_minutes=?,enabled=?,notify=?,version=version+1,updated_at=? WHERE id=?`,
		name, desc, in.Severity, rule, in.WindowMinutes, enabled, notify, now(), id); err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			return 0, nil, fieldError("name", "A rule with this name exists.")
		}
		return 0, nil, err
	}
	summary := "Updated alert rule " + name
	if cur.Enabled != enabled {
		summary += map[bool]string{true: " (enabled)", false: " (disabled)"}[enabled]
	}
	c.note("update", "alert_rule", id, summary)
	a, err := scanAlert(c.db.QueryRow(alertSelect+` WHERE id=?`, id))
	return 200, a, err
}

func (s *Server) deleteAlert(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var name string
	if err = c.db.QueryRow(`SELECT name FROM alert_rules WHERE id=?`, id).Scan(&name); errors.Is(err, sql.ErrNoRows) {
		return 0, nil, errNotFound
	} else if err != nil {
		return 0, nil, err
	}
	if _, err = c.db.Exec(`UPDATE incidents SET alert_rule=NULL WHERE alert_rule=?`, id); err != nil {
		return 0, nil, err
	}
	if _, err = c.db.Exec(`DELETE FROM alert_rules WHERE id=?`, id); err != nil {
		return 0, nil, err
	}
	c.note("delete", "alert_rule", id, "Deleted alert rule "+name)
	return 204, nil, nil
}
