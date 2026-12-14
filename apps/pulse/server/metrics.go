package main

import (
	"database/sql"
	"errors"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
)

// check collects field errors.
type check map[string]string

func (f check) text(field, value string, required bool, max int) string {
	v := strings.TrimSpace(value)
	if required && v == "" {
		f[field] = "Required."
	} else if len([]rune(v)) > max {
		f[field] = "At most " + strconv.Itoa(max) + " characters."
	}
	return v
}

func (f check) oneOf(field, value string, allowed ...string) {
	if !contains(allowed, value) {
		f[field] = "Must be one of: " + strings.Join(allowed, ", ") + "."
	}
}

func (f check) err() error {
	if len(f) == 0 {
		return nil
	}
	return invalid(f)
}

// ---- services

type Service struct {
	ID            int64  `json:"id"`
	Key           string `json:"key"`
	Name          string `json:"name"`
	Tier          int    `json:"tier"`
	Team          string `json:"team"`
	Description   string `json:"description"`
	Active        bool   `json:"active"`
	OpenIncidents int    `json:"openIncidents"`
}

const serviceSelect = `SELECT s.id,s.key,s.name,s.tier,s.team,s.description,s.active,(SELECT count(*) FROM incidents i WHERE i.service=s.id AND i.status<>'resolved') FROM services s`

func scanService(r interface{ Scan(...any) error }) (Service, error) {
	var s Service
	err := r.Scan(&s.ID, &s.Key, &s.Name, &s.Tier, &s.Team, &s.Description, &s.Active, &s.OpenIncidents)
	return s, err
}

func (s *Server) listServices(c *Ctx) (any, error) {
	rows, err := c.db.Query(serviceSelect + ` ORDER BY s.tier,s.name`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Service{}
	for rows.Next() {
		sv, err := scanService(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, sv)
	}
	return map[string]any{"items": out}, rows.Err()
}

func (s *Server) getService(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	sv, err := scanService(c.db.QueryRow(serviceSelect+` WHERE s.id=?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	series, err := s.catalog(c.db, id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"service": sv, "series": series}, nil
}

var slug = regexp.MustCompile(`^[a-z][a-z0-9-]{1,30}$`)

type serviceInput struct {
	Key         string `json:"key"`
	Name        string `json:"name"`
	Tier        int    `json:"tier"`
	Team        string `json:"team"`
	Description string `json:"description"`
	Active      *bool  `json:"active"`
}

func (s *Server) createService(c *Ctx) (int, any, error) {
	var in serviceInput
	if err := c.decode(&in); err != nil {
		return 0, nil, err
	}
	f := check{}
	key := f.text("key", in.Key, true, 31)
	if key != "" && !slug.MatchString(key) {
		f["key"] = "Use lowercase letters, digits and dashes, starting with a letter."
	}
	name := f.text("name", in.Name, true, 80)
	if in.Tier < 1 || in.Tier > 3 {
		f["tier"] = "Tier is 1, 2 or 3."
	}
	team := f.text("team", in.Team, false, 80)
	desc := f.text("description", in.Description, false, 500)
	if err := f.err(); err != nil {
		return 0, nil, err
	}
	res, err := c.db.Exec(`INSERT INTO services(key,name,tier,team,description) VALUES(?,?,?,?,?)`, key, name, in.Tier, team, desc)
	if err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			return 0, nil, fieldError("key", "That key is already used.")
		}
		return 0, nil, err
	}
	id, _ := res.LastInsertId()
	for _, m := range metricSeeds {
		if _, err = c.db.Exec(`INSERT INTO metric_series(service,name,unit) VALUES(?,?,?)`, id, m.Name, m.Unit); err != nil {
			return 0, nil, err
		}
	}
	c.note("create", "service", id, "Created service "+key)
	sv, err := scanService(c.db.QueryRow(serviceSelect+` WHERE s.id=?`, id))
	return 201, sv, err
}

func (s *Server) updateService(c *Ctx) (int, any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return 0, nil, err
	}
	var in serviceInput
	if err = c.decode(&in); err != nil {
		return 0, nil, err
	}
	f := check{}
	name := f.text("name", in.Name, true, 80)
	if in.Tier < 1 || in.Tier > 3 {
		f["tier"] = "Tier is 1, 2 or 3."
	}
	team := f.text("team", in.Team, false, 80)
	desc := f.text("description", in.Description, false, 500)
	if err = f.err(); err != nil {
		return 0, nil, err
	}
	active := true
	if in.Active != nil {
		active = *in.Active
	}
	res, err := c.db.Exec(`UPDATE services SET name=?,tier=?,team=?,description=?,active=? WHERE id=?`, name, in.Tier, team, desc, active, id)
	if err != nil {
		return 0, nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return 0, nil, errNotFound
	}
	c.note("update", "service", id, "Updated service "+name)
	sv, err := scanService(c.db.QueryRow(serviceSelect+` WHERE s.id=?`, id))
	return 200, sv, err
}

// ---- users

func (s *Server) listUsers(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT id,name,email,role,team FROM users WHERE active=1 ORDER BY name`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Actor{}
	for rows.Next() {
		var a Actor
		if err = rows.Scan(&a.ID, &a.Name, &a.Email, &a.Role, &a.Team); err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return map[string]any{"items": out}, rows.Err()
}

// ---- metrics

type SeriesInfo struct {
	ID      int64   `json:"id"`
	Service string  `json:"service"`
	Name    string  `json:"name"`
	Unit    string  `json:"unit"`
	Last    float64 `json:"last"`
	LastAt  string  `json:"lastAt"`
}

// catalog lists the series (of one service, or all) with their latest sample.
func (s *Server) catalog(db DB, service int64) ([]SeriesInfo, error) {
	q := `SELECT m.id,s.key,m.name,m.unit,COALESCE((SELECT value FROM metric_samples WHERE series=m.id ORDER BY ts DESC LIMIT 1),0),COALESCE((SELECT ts FROM metric_samples WHERE series=m.id ORDER BY ts DESC LIMIT 1),0) FROM metric_series m JOIN services s ON s.id=m.service`
	var args []any
	if service > 0 {
		q += ` WHERE s.id=?`
		args = append(args, service)
	}
	rows, err := db.Query(q+` ORDER BY s.tier,s.name,m.id`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []SeriesInfo{}
	for rows.Next() {
		var m SeriesInfo
		var ts int64
		if err = rows.Scan(&m.ID, &m.Service, &m.Name, &m.Unit, &m.Last, &ts); err != nil {
			return nil, err
		}
		m.LastAt = time.Unix(ts, 0).UTC().Format(time.RFC3339)
		out = append(out, m)
	}
	return out, rows.Err()
}

func (s *Server) metricCatalog(c *Ctx) (any, error) {
	items, err := s.catalog(c.db, 0)
	return map[string]any{"items": items}, err
}

type Point struct {
	T int64   `json:"t"`
	V float64 `json:"v"`
}

type Series struct {
	Service string  `json:"service"`
	Metric  string  `json:"metric"`
	Unit    string  `json:"unit"`
	Points  []Point `json:"points"`
}

// metricSeries answers from, to, step and agg for one metric of one service, or of every service.
func (s *Server) metricSeries(c *Ctx) (any, error) {
	metric := c.q("metric")
	if metric == "" {
		return nil, fieldError("metric", "Name a metric.")
	}
	var last int64
	if err := c.db.QueryRow(`SELECT COALESCE(MAX(ts),0) FROM metric_samples`).Scan(&last); err != nil {
		return nil, err
	}
	to, from := last+1, last+1-24*3600
	if v, ok := parseTimeParam(c.q("to")); ok {
		to = v
	}
	ranges := map[string]int64{"1h": 3600, "6h": 6 * 3600, "24h": 24 * 3600, "7d": 7 * 24 * 3600}
	if v, ok := parseTimeParam(c.q("from")); ok {
		from = v
	} else if r := c.q("range"); r != "" {
		// range: the last 1h, 6h, 24h or 7d before to (by default the newest sample)
		span, ok := ranges[r]
		if !ok {
			return nil, fieldError("range", "Use 1h, 6h, 24h or 7d.")
		}
		from = to - span
	} else if c.q("to") != "" {
		from = to - 24*3600
	}
	if to <= from {
		return nil, fieldError("to", "to must be after from.")
	}
	step := int64(300)
	if n, err := strconv.ParseInt(c.q("step"), 10, 64); err == nil && n > 0 {
		step = (n + 299) / 300 * 300
	} else {
		step = max(300, (to-from)/240/300*300)
	}
	if (to-from)/step > 2000 {
		return nil, fieldError("step", "That would return more than 2000 points; use a larger step.")
	}
	agg := map[string]string{"": "AVG", "avg": "AVG", "max": "MAX", "min": "MIN", "sum": "SUM"}[c.q("agg")]
	if agg == "" {
		return nil, fieldError("agg", "Use avg, max, min or sum.")
	}
	q := `SELECT s.key,m.id,m.unit,(x.ts/?)*? AS t,` + agg + `(x.value) FROM metric_series m JOIN services s ON s.id=m.service JOIN metric_samples x ON x.series=m.id WHERE m.name=? AND x.ts>=? AND x.ts<?`
	args := []any{step, step, metric, from, to}
	if svc := c.q("service"); svc != "" {
		q += ` AND s.key=?`
		args = append(args, svc)
	}
	rows, err := c.db.Query(q+` GROUP BY m.id,t ORDER BY s.tier,s.name,t`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	bySvc := map[string]*Series{}
	var order []string
	for rows.Next() {
		var key, unit string
		var id, t int64
		var v float64
		if err = rows.Scan(&key, &id, &unit, &t, &v); err != nil {
			return nil, err
		}
		sr := bySvc[key]
		if sr == nil {
			sr = &Series{Service: key, Metric: metric, Unit: unit, Points: []Point{}}
			bySvc[key] = sr
			order = append(order, key)
		}
		sr.Points = append(sr.Points, Point{t, float64(int64(v*100+0.5)) / 100})
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	out := []*Series{}
	for _, k := range order {
		out = append(out, bySvc[k])
	}
	if c.q("service") != "" && len(out) == 0 {
		return nil, errNotFound
	}
	return map[string]any{"from": from, "to": to, "step": step, "agg": strings.ToLower(agg), "series": out}, nil
}

// ---- overview

func (s *Server) overview(c *Ctx) (any, error) {
	cat, err := s.catalog(c.db, 0)
	if err != nil {
		return nil, err
	}
	svcs, err := s.listServices(c)
	if err != nil {
		return nil, err
	}
	incidents, err := listIncidentRows(c.db, `WHERE i.status<>'resolved'`, nil, `ORDER BY i.started_at DESC`, 10, 0)
	if err != nil {
		return nil, err
	}
	firing, err := s.firingRules(c.db)
	if err != nil {
		return nil, err
	}
	var maxTS int64
	if err = c.db.QueryRow(`SELECT COALESCE(MAX(ts),0) FROM log_lines`).Scan(&maxTS); err != nil {
		return nil, err
	}
	levels := map[string]int{}
	rows, err := c.db.Query(`SELECT level,count(*) FROM log_lines WHERE ts>=? GROUP BY level`, maxTS-3600)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var l string
		var n int
		if err = rows.Scan(&l, &n); err != nil {
			return nil, err
		}
		levels[l] = n
	}
	keys := []string{}
	byService := map[string][]SeriesInfo{}
	for _, m := range cat {
		if _, ok := byService[m.Service]; !ok {
			keys = append(keys, m.Service)
		}
		byService[m.Service] = append(byService[m.Service], m)
	}
	sort.Strings(keys)
	return map[string]any{
		"services":      svcs.(map[string]any)["items"],
		"metrics":       byService,
		"openIncidents": incidents,
		"firing":        firing,
		"logLevels1h":   levels,
	}, rows.Err()
}
