package main

import (
	"database/sql"
	"strconv"
	"time"
)

// The reports (plan screens 25 and 26). Both answer `{ summary, series, rows }` from one set of
// rows, so the chart, the table and the headline agree. The period is `from`..`to` (at most 750
// days, default the last 30 days), `depot` is optional. Day, week and month groupings read
// daily_stats; the others read the covering index on stops.

const maxReportDays = 750

type reportFrame struct {
	From, To string
	Depot    int64
	Group    string
}

// reportFrame reads and checks the period, the depot and the grouping; an unknown grouping is 422.
func (c *Ctx) reportFrame(groups []string, fallback string) (reportFrame, error) {
	var f reportFrame
	v := c.r.URL.Query()
	today := c.s.today()
	f.From, f.To = v.Get("from"), v.Get("to")
	if f.To == "" {
		f.To = today
	}
	if f.From == "" {
		f.From = addDays(f.To, -29)
	}
	if !isDate(f.From) {
		return f, fieldProblem("from", "Use a date like 2026-12-01.", "Bruk en dato som 2026-12-01.")
	}
	if !isDate(f.To) {
		return f, fieldProblem("to", "Use a date like 2026-12-01.", "Bruk en dato som 2026-12-01.")
	}
	a, _ := time.Parse("2006-01-02", f.From)
	b, _ := time.Parse("2006-01-02", f.To)
	if b.Before(a) {
		return f, fieldProblem("to", "The end cannot be before the start.", "Slutten kan ikke være før starten.")
	}
	if b.Sub(a) > maxReportDays*24*time.Hour {
		return f, fieldProblem("from", "The period is at most 750 days.", "Perioden er høyst 750 dager.")
	}
	var err error
	if f.Depot, err = c.dashDepot(); err != nil {
		return f, err
	}
	f.Group = v.Get("group")
	if f.Group == "" {
		f.Group = fallback
	}
	ok := false
	for _, g := range groups {
		ok = ok || g == f.Group
	}
	if !ok {
		return f, fieldProblem("group", "Choose one of the groupings.", "Velg en av grupperingene.")
	}
	return f, nil
}

type onTimeRow struct {
	Key     string   `json:"key"`
	Label   string   `json:"label"`
	Windowd int      `json:"windowed"`
	OnTime  int      `json:"onTime"`
	Late    int      `json:"late"`
	LateMin int      `json:"lateMin"`
	Rate    *float64 `json:"rate"`
}

type onTimePoint struct {
	Key   string   `json:"key"`
	Label string   `json:"label"`
	Rate  *float64 `json:"rate"`
}

type lateReason struct {
	Reason  string `json:"reason"`
	Count   int    `json:"count"`
	Minutes int    `json:"minutes"`
}

// timeKey is the SQL expression that names the bucket of a day: the day, the Monday of its week or its month.
var timeKeys = map[string]string{
	"day":   "day",
	"week":  "date(day,'weekday 0','-6 days')",
	"month": "substr(day,1,7)",
}

// entityKeys are the groupings of stops: the key column, the table that names it and the name.
var entityKeys = map[string][3]string{
	"customer": {"s.customer_id", "customers", "name"},
	"driver":   {"COALESCE(s.driver_id,0)", "drivers", "name"},
	"area":     {"s.area_id", "areas", "name"},
}

// onTimeRows is the report's table: one row per bucket or per customer, driver or area.
func (c *Ctx) onTimeRows(f reportFrame) ([]onTimeRow, error) {
	var rows *sql.Rows
	var err error
	if expr, ok := timeKeys[f.Group]; ok {
		clause, args := depotAnd("depot_id", f.Depot, []any{f.From, f.To})
		rows, err = c.db.Query("SELECT "+expr+" AS k,"+expr+",SUM(windowed),SUM(on_time),SUM(late_min_sum) FROM daily_stats WHERE day>=? AND day<=?"+clause+
			" GROUP BY k HAVING SUM(windowed)>0 ORDER BY k", args...)
	} else {
		e, index := entityKeys[f.Group], ""
		if f.Group == "customer" {
			index = " INDEXED BY stops_customer" // in the order of the customers: no sorting of every stop
		}
		clause, args := depotAnd("s.depot_id", f.Depot, []any{f.From, f.To})
		rows, err = c.db.Query("SELECT "+e[0]+" AS k,COALESCE((SELECT "+e[2]+" FROM "+e[1]+" t WHERE t.id="+e[0]+"),''),SUM(s.on_time IS NOT NULL),SUM(s.on_time=1),SUM(s.late_min) FROM stops s"+index+" WHERE s.day>=? AND s.day<=?"+clause+
			" GROUP BY k HAVING SUM(s.on_time IS NOT NULL)>0 ORDER BY 2,1 LIMIT 200", args...)
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []onTimeRow{}
	for rows.Next() {
		var r onTimeRow
		var key any
		if err := rows.Scan(&key, &r.Label, &r.Windowd, &r.OnTime, &r.LateMin); err != nil {
			return nil, err
		}
		switch k := key.(type) {
		case int64:
			r.Key = strconv.FormatInt(k, 10)
		case string:
			r.Key = k
		}
		if _, timed := timeKeys[f.Group]; timed {
			r.Label = r.Key
		}
		r.Late = r.Windowd - r.OnTime
		r.Rate = rateOf(r.OnTime, r.Windowd)
		out = append(out, r)
	}
	return out, rows.Err()
}

// reportOnTime is GET /api/reports/on-time.
func (s *Server) reportOnTime(c *Ctx) (any, error) {
	f, err := c.reportFrame([]string{"day", "week", "month", "customer", "driver", "area"}, "day")
	if err != nil {
		return nil, err
	}
	rows, err := c.onTimeRows(f)
	if err != nil {
		return nil, err
	}
	// The headline is read from the period itself, not from the rows: it does not move with the grouping.
	clause, args := depotAnd("depot_id", f.Depot, []any{f.From, f.To})
	var windowed, onTime, lateMin int
	if err := c.db.QueryRow("SELECT COALESCE(SUM(windowed),0),COALESCE(SUM(on_time),0),COALESCE(SUM(late_min_sum),0) FROM daily_stats WHERE day>=? AND day<=?"+clause, args...).
		Scan(&windowed, &onTime, &lateMin); err != nil {
		return nil, err
	}
	target, err := s.onTimeTarget(c)
	if err != nil {
		return nil, err
	}
	series := make([]onTimePoint, 0, len(rows))
	for _, r := range rows {
		series = append(series, onTimePoint{Key: r.Key, Label: r.Label, Rate: r.Rate})
	}
	reasons := []lateReason{}
	lclause, largs := depotAnd("depot_id", f.Depot, []any{f.From, f.To})
	rs, err := c.db.Query("SELECT late_reason,COUNT(*),COALESCE(SUM(late_min),0) FROM stops WHERE day>=? AND day<=? AND on_time=0 AND late_reason<>''"+lclause+
		" GROUP BY late_reason ORDER BY 3 DESC, 1", largs...)
	if err != nil {
		return nil, err
	}
	defer rs.Close()
	for rs.Next() {
		var l lateReason
		if err := rs.Scan(&l.Reason, &l.Count, &l.Minutes); err != nil {
			return nil, err
		}
		reasons = append(reasons, l)
	}
	if err := rs.Err(); err != nil {
		return nil, err
	}
	return map[string]any{
		"summary": map[string]any{
			"from": f.From, "to": f.To, "depot": f.Depot, "group": f.Group, "windowed": windowed, "onTime": onTime,
			"late": windowed - onTime, "lateMin": lateMin, "rate": rateOf(onTime, windowed), "targetPercent": target,
		},
		"series": series, "rows": rows, "lateReasons": reasons,
	}, rs.Err()
}

// reportOnTimeExport is GET /api/reports/on-time/export.csv: the table as the query describes it.
func (s *Server) reportOnTimeExport(c *Ctx) (any, error) {
	f, err := c.reportFrame([]string{"day", "week", "month", "customer", "driver", "area"}, "day")
	if err != nil {
		return nil, err
	}
	rows, err := c.onTimeRows(f)
	if err != nil {
		return nil, err
	}
	lang := c.Say(langEN, langNB)
	out := s.csvStart("on-time-"+f.Group, lang, []string{pick(lang, "Group", "Gruppe"), pick(lang, "With a window", "Med vindu"),
		pick(lang, "On time", "I tide"), pick(lang, "Late", "Forsinket"), pick(lang, "Late minutes", "Minutter forsinket"), pick(lang, "On-time rate (%)", "Punktlighet (%)")})
	for _, r := range rows {
		rate := ""
		if r.Rate != nil {
			rate = strconv.FormatFloat(*r.Rate*100, 'f', 1, 64)
		}
		if !out.row(r.Label, strconv.Itoa(r.Windowd), strconv.Itoa(r.OnTime), strconv.Itoa(r.Late), strconv.Itoa(r.LateMin), rate) {
			break
		}
	}
	return out.finish(), nil
}
