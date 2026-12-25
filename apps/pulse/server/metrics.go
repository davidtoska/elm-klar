package main

import (
	"database/sql"
	"fmt"
	"math"
	"strconv"
	"strings"
	"time"
)

// Metric reads (plan 5.1, 6.1): GET /metrics/query and GET /metrics/matrix, and the numbers the
// services list shows. Points come from metric_points; a tick the table does not hold but the
// retention window covers is filled from the model, which gives the same number (3.3).

const retentionMinutes = 24 * 60
const retentionHours = 90 * 24

var nan = math.NaN()

// metricReader reads series for one request.
type metricReader struct {
	db    DB
	now   time.Time
	model *telemetryModel
}

func (r *metricReader) nowMinute() int64 { return minuteOf(r.now) }

func (r *metricReader) loaded() (*telemetryModel, error) {
	if r.model == nil {
		m, err := loadModel(r.db)
		if err != nil {
			return nil, err
		}
		r.model = m
	}
	return r.model, nil
}

// ticks returns n values of one metric of one service, one per tier second from `from` (Unix
// seconds, a multiple of the tier). NaN marks a tick with no data. When shift is not 0 the values
// come from the model alone, `shift` seconds earlier (the compare series).
func (r *metricReader) ticks(serviceID int64, metric string, tier, from int64, n int, shift int64) ([]float64, error) {
	out := make([]float64, n)
	for i := range out {
		out[i] = nan
	}
	nowMin := r.nowMinute()
	// valid reports whether the tick at ts can have a value at all.
	valid := func(ts int64) bool {
		if tier == tierMinute {
			return ts/60 <= nowMin && ts/60 > nowMin-retentionMinutes
		}
		return ts/3600 <= nowMin/60 && ts/3600 > nowMin/60-retentionHours
	}
	var seriesID int64
	err := r.db.QueryRow(`SELECT id FROM metric_series WHERE service_id=? AND metric=?`, serviceID, metric).Scan(&seriesID)
	if err == sql.ErrNoRows {
		return out, nil
	}
	if err != nil {
		return nil, err
	}
	if shift == 0 {
		rows, err := r.db.Query(`SELECT ts,value FROM metric_points WHERE series_id=? AND tier=? AND ts>=? AND ts<?`, seriesID, tier, from, from+int64(n)*tier)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var ts int64
			var v float64
			if err = rows.Scan(&ts, &v); err != nil {
				rows.Close()
				return nil, err
			}
			out[(ts-from)/tier] = v
		}
		rows.Close()
	}
	var ms *modelService
	for i := range out {
		ts := from + int64(i)*tier
		if shift == 0 && (!math.IsNaN(out[i]) || !valid(ts)) {
			continue
		}
		if ms == nil {
			m, err := r.loaded()
			if err != nil {
				return nil, err
			}
			if ms = m.byID[serviceID]; ms == nil {
				return out, nil
			}
		}
		at := ts - shift
		if tier == tierMinute {
			out[i] = valueAt(ms, metric, at/60)
		} else if mean, _, ok := hourStats(ms, metric, at, nowMin); ok {
			out[i] = mean
		}
	}
	return out, nil
}

// bucketSums folds ticks into buckets of `per` ticks: the sum and the count of the ticks that hold data.
func bucketSums(ticks []float64, per int) (sum []float64, count []int) {
	n := len(ticks) / per
	sum, count = make([]float64, n), make([]int, n)
	for i, v := range ticks {
		if !math.IsNaN(v) && i/per < n {
			sum[i/per] += v
			count[i/per]++
		}
	}
	return
}

// stepFor is the bucket size of a range and the tier it reads (the table of plan 5.1). Minute values are
// kept for a day, so a short range that begins earlier reads the hours, which are kept for 90 days.
func stepFor(since, until, now time.Time) (step, tier int64) {
	span := until.Sub(since)
	if span <= 24*time.Hour && since.Before(now.Add(-(retentionMinutes+10)*time.Minute)) {
		return 3600, tierHour
	}
	switch {
	case span <= time.Hour:
		return 60, tierMinute
	case span <= 6*time.Hour:
		return 120, tierMinute
	case span <= 24*time.Hour:
		return 600, tierMinute
	case span <= 7*24*time.Hour:
		return 3600, tierHour
	}
	return 86400, tierHour
}

func roundTo(v float64, places int) *float64 {
	if math.IsNaN(v) || math.IsInf(v, 0) {
		return nil
	}
	k := math.Pow(10, float64(places))
	r := math.Round(v*k) / k
	return &r
}

type metricGroup struct {
	key, name string
	services  []int64
}

type seriesOut struct {
	Key     string     `json:"key"`
	Name    string     `json:"name"`
	Values  []*float64 `json:"values"`
	Compare []*float64 `json:"compare"`
}

type queryOut struct {
	Metric  string      `json:"metric"`
	Unit    string      `json:"unit"`
	Step    int64       `json:"step"`
	Compare string      `json:"compare"`
	Times   []int64     `json:"times"`
	Since   int64       `json:"since"`
	Until   int64       `json:"until"`
	Series  []seriesOut `json:"series"`
}

const maxQuerySeries = 60

// queryScope resolves services= or scope= to the services in play, with their team, tier and kind.
type scopedService struct {
	id               int64
	key, name        string
	teamKey, teamNme string
	tier             int
	kind             string
}

func (c *Ctx) scopedServices(l *filter) ([]scopedService, error) {
	rows, err := c.DB.Query(`SELECT s.id,s.key,s.name,t.key,t.name,s.tier,s.kind FROM `+l.from+l.condition()+` ORDER BY s.tier, s.name COLLATE NOCASE, s.id`, l.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []scopedService
	for rows.Next() {
		var s scopedService
		if err = rows.Scan(&s.id, &s.key, &s.name, &s.teamKey, &s.teamNme, &s.tier, &s.kind); err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	return out, rows.Err()
}

func (s *Server) queryMetrics(c *Ctx) (any, error) {
	fields := map[string]string{}
	metric := c.Param("metric")
	if metric != "error_rate" && metricIndex(metric) < 0 {
		fields["metric"] = c.Say("Unknown metric: "+metric, "Ukjent måling: "+metric)
	}
	groupBy := c.Param("groupBy")
	switch groupBy {
	case "":
		groupBy = "service"
	case "service", "team", "tier", "kind", "none":
	default:
		fields["groupBy"] = c.Say("Use service, team, tier, kind or none.", "Bruk service, team, tier, kind eller none.")
	}
	agg := c.Param("agg")
	switch agg {
	case "":
		agg = "avg"
		if metric == "requests" || metric == "errors" {
			agg = "sum"
		}
	case "sum", "avg", "max", "min":
	default:
		fields["agg"] = c.Say("Use sum, avg, max or min.", "Bruk sum, avg, max eller min.")
	}
	compare := c.Param("compare")
	var shift int64
	switch compare {
	case "", "off":
		compare = "off"
	case "day":
		shift = 86400
	case "week":
		shift = 7 * 86400
	default:
		fields["compare"] = c.Say("Use off, day or week.", "Bruk off, day eller week.")
	}
	until := c.Now()
	if v := c.Param("until"); v != "" {
		ms, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			fields["until"] = c.Say("Use Unix milliseconds.", "Bruk Unix-millisekunder.")
		} else {
			until = time.UnixMilli(ms).UTC()
		}
	}
	since := until.Add(-time.Hour)
	if v := c.Param("since"); v != "" {
		ms, err := strconv.ParseInt(v, 10, 64)
		if err != nil {
			fields["since"] = c.Say("Use Unix milliseconds.", "Bruk Unix-millisekunder.")
		} else {
			since = time.UnixMilli(ms).UTC()
		}
	}
	if _, bad := fields["since"]; !bad && !since.Before(until) {
		fields["since"] = c.Say("The start must be before the end.", "Starten må være før slutten.")
	} else if until.Sub(since) > 91*24*time.Hour {
		fields["since"] = c.Say("The range is at most 90 days.", "Perioden er høyst 90 dager.")
	}

	l := &filter{from: serviceFrom}
	if raw := c.Param("services"); raw == "" {
		l.and("s.archived_at IS NULL")
	} else { // a service asked for by name keeps its history after it is archived
		keys := []string{}
		for _, k := range strings.Split(raw, ",") {
			if k = strings.TrimSpace(k); k != "" {
				keys = append(keys, k)
			}
		}
		if len(keys) > maxQuerySeries {
			fields["services"] = c.Say("At most 60 services.", "Høyst 60 tjenester.")
		}
		l.in("s.key", keys)
	}
	c.ruleFilter(l, serviceFields)
	for k, v := range l.fields {
		fields[k] = v
	}
	if len(fields) > 0 {
		return nil, c.invalid(fields)
	}
	services, err := c.scopedServices(l)
	if err != nil {
		return nil, err
	}
	if raw := c.Param("services"); raw != "" {
		have := map[string]bool{}
		for _, sv := range services {
			have[sv.key] = true
		}
		for _, k := range strings.Split(raw, ",") {
			if k = strings.TrimSpace(k); k != "" && !have[k] {
				return nil, c.invalid(map[string]string{"services": c.Say("Unknown service: "+k, "Ukjent tjeneste: "+k)})
			}
		}
	}
	var groups []*metricGroup
	index := map[string]*metricGroup{}
	for _, sv := range services {
		key, name := sv.key, sv.name
		switch groupBy {
		case "team":
			key, name = sv.teamKey, sv.teamNme
		case "tier":
			key = strconv.Itoa(sv.tier)
			name = c.Say("Tier "+key, "Nivå "+key)
		case "kind":
			key, name = sv.kind, sv.kind
		case "none":
			key, name = "all", c.Say("All services", "Alle tjenester")
		}
		g := index[key]
		if g == nil {
			g = &metricGroup{key: key, name: name}
			index[key] = g
			groups = append(groups, g)
		}
		g.services = append(g.services, sv.id)
	}
	if len(groups) > maxQuerySeries {
		return nil, c.invalid(map[string]string{"services": c.Say("At most 60 series. Group the answer.", "Høyst 60 serier. Grupper svaret.")})
	}

	step, tier := stepFor(since, until, c.Now())
	n := int((until.Sub(since) + time.Duration(step)*time.Second - 1) / (time.Duration(step) * time.Second))
	if n < 1 {
		n = 1
	}
	last := until.Unix() / step * step
	first := last - int64(n-1)*step
	per := int(step / tier)
	reader := &metricReader{db: c.DB, now: c.Now()}
	out := queryOut{Metric: metric, Unit: metricUnits[metric], Step: step, Compare: compare, Since: first * 1000, Until: (last + step) * 1000}
	for i := 0; i < n; i++ {
		out.Times = append(out.Times, (first+int64(i)*step)*1000)
	}
	for _, g := range groups {
		so := seriesOut{Key: g.key, Name: g.name}
		so.Values, err = reader.groupValues(g.services, metric, agg, tier, first, n*per, per, 0)
		if err != nil {
			return nil, err
		}
		if shift != 0 {
			if so.Compare, err = reader.groupValues(g.services, metric, agg, tier, first, n*per, per, shift); err != nil {
				return nil, err
			}
		}
		out.Series = append(out.Series, so)
	}
	if out.Series == nil {
		out.Series = []seriesOut{}
	}
	return out, nil
}

// groupValues is the bucketed series of a group of services: each service's buckets are the mean of
// its ticks (error_rate: summed errors over summed requests), and the group combines them by agg.
func (r *metricReader) groupValues(ids []int64, metric, agg string, tier, from int64, ticks, per int, shift int64) ([]*float64, error) {
	buckets := ticks / per
	out := make([]*float64, buckets)
	if metric == "error_rate" {
		errSum, reqSum := make([]float64, buckets), make([]float64, buckets)
		seen := make([]bool, buckets)
		for _, id := range ids {
			e, err := r.ticks(id, "errors", tier, from, ticks, shift)
			if err != nil {
				return nil, err
			}
			q, err := r.ticks(id, "requests", tier, from, ticks, shift)
			if err != nil {
				return nil, err
			}
			for i := range e {
				if !math.IsNaN(e[i]) && !math.IsNaN(q[i]) && i/per < buckets {
					errSum[i/per] += e[i]
					reqSum[i/per] += q[i]
					seen[i/per] = true
				}
			}
		}
		for i := range out {
			if seen[i] && reqSum[i] > 0 {
				out[i] = roundTo(100*errSum[i]/reqSum[i], 4)
			}
		}
		return out, nil
	}
	acc := make([]float64, buckets)
	cnt := make([]int, buckets)
	for _, id := range ids {
		t, err := r.ticks(id, metric, tier, from, ticks, shift)
		if err != nil {
			return nil, err
		}
		sum, count := bucketSums(t, per)
		for i := range sum {
			if count[i] == 0 {
				continue
			}
			v := sum[i] / float64(count[i])
			switch {
			case cnt[i] == 0:
				acc[i] = v
			case agg == "max":
				acc[i] = math.Max(acc[i], v)
			case agg == "min":
				acc[i] = math.Min(acc[i], v)
			default:
				acc[i] += v
			}
			cnt[i]++
		}
	}
	for i := range out {
		if cnt[i] == 0 {
			continue
		}
		v := acc[i]
		if agg == "avg" {
			v /= float64(cnt[i])
		}
		out[i] = roundTo(v, 4)
	}
	return out, nil
}

type matrixRow struct {
	Key     string     `json:"key"`
	Name    string     `json:"name"`
	Tier    int        `json:"tier"`
	Kind    string     `json:"kind"`
	TeamKey string     `json:"teamKey"`
	Cells   []*float64 `json:"cells"`
}

// getMatrix is GET /metrics/matrix?hours=24: the error rate of every service in every one of the
// last hours, the running hour last.
func (s *Server) getMatrix(c *Ctx) (any, error) {
	hours := 24
	if v := c.Param("hours"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 || n > 48 {
			return nil, c.invalid(map[string]string{"hours": c.Say("Use a whole number from 1 to 48.", "Bruk et helt tall fra 1 til 48.")})
		}
		hours = n
	}
	l := &filter{from: serviceFrom}
	l.and("s.archived_at IS NULL")
	services, err := c.scopedServices(l)
	if err != nil {
		return nil, err
	}
	reader := &metricReader{db: c.DB, now: c.Now()}
	current := c.Now().Unix() / 3600
	first := (current - int64(hours) + 1) * 3600
	times := make([]int64, hours)
	for i := range times {
		times[i] = (first + int64(i)*3600) * 1000
	}
	rows := make([]matrixRow, 0, len(services))
	for _, sv := range services {
		cells, err := reader.groupValues([]int64{sv.id}, "error_rate", "avg", tierHour, first, hours, 1, 0)
		if err != nil {
			return nil, err
		}
		rows = append(rows, matrixRow{Key: sv.key, Name: sv.name, Tier: sv.tier, Kind: sv.kind, TeamKey: sv.teamKey, Cells: cells})
	}
	return map[string]any{"hours": times, "rows": rows}, nil
}

// ---- the services list ----

// telemetryJoin gives a services query the error rate and the p95 of the last hour as tm.e, tm.r
// and tm.p95, for sorting. CROSS JOIN keeps the series first: SQLite otherwise reads all of metric_points. The two moments are numbers computed from the clock, never from the request.
func telemetryJoin(now time.Time) string {
	to := minuteOf(now) * 60
	from := to - 59*60
	return fmt.Sprintf(` LEFT JOIN (SELECT ms.service_id AS sid,
  SUM(CASE WHEN ms.metric='errors' THEN p.value END) AS e,
  SUM(CASE WHEN ms.metric='requests' THEN p.value END) AS r,
  AVG(CASE WHEN ms.metric='latency_p95' THEN p.value END) AS p95
 FROM metric_series ms CROSS JOIN metric_points p ON p.series_id=ms.id AND p.tier=60 AND p.ts>=%d AND p.ts<=%d
 WHERE ms.metric IN('errors','requests','latency_p95') GROUP BY ms.service_id) tm ON tm.sid=s.id`, from, to)
}

const sortErrorRate = `COALESCE(100.0*tm.e/NULLIF(tm.r,0),0)`
const sortP95 = `COALESCE(tm.p95,0)`

// summary fills the error rate and p95 of the last hour and the 24 hourly error rates of a service.
func (r *metricReader) summary(row *serviceRow) error {
	now := r.nowMinute()
	from := (now - 59) * 60
	e, err := r.ticks(row.id, "errors", tierMinute, from, 60, 0)
	if err != nil {
		return err
	}
	q, err := r.ticks(row.id, "requests", tierMinute, from, 60, 0)
	if err != nil {
		return err
	}
	var se, sq float64
	for i := range e {
		if !math.IsNaN(e[i]) && !math.IsNaN(q[i]) {
			se += e[i]
			sq += q[i]
		}
	}
	if sq > 0 {
		row.ErrorRate = *roundTo(100*se/sq, 4)
	}
	p, err := r.ticks(row.id, "latency_p95", tierMinute, from, 60, 0)
	if err != nil {
		return err
	}
	sum, count := bucketSums(p, 60)
	if count[0] > 0 {
		row.P95 = *roundTo(sum[0]/float64(count[0]), 2)
	}
	hours := 24
	vals, err := r.groupValues([]int64{row.id}, "error_rate", "avg", tierHour, (now/60-int64(hours)+1)*3600, hours, 1, 0)
	if err != nil {
		return err
	}
	row.Spark = make([]float64, hours)
	for i, v := range vals {
		if v != nil {
			row.Spark[i] = *v
		}
	}
	return nil
}
