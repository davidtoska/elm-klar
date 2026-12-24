package main

import (
	"strconv"
)

// The failed-deliveries report (plan screen 26). The headline is the first-attempt rate: stops
// delivered on the order's first attempt over stops delivered or failed. Failures by reason are
// the bar chart, failure rate by area and weekday the heat map, the table is by customer or area.

type failureRow struct {
	Key         string   `json:"key"`
	Label       string   `json:"label"`
	Delivered   int      `json:"delivered"`
	Failed      int      `json:"failed"`
	FirstOK     int      `json:"firstOk"`
	Attempts    int      `json:"attempts"`
	FailureRate *float64 `json:"failureRate"`
	PerDelivery *float64 `json:"attemptsPerDelivered"`
}

type reasonCount struct {
	Reason string `json:"reason"`
	Count  int    `json:"count"`
}

type heatCell struct {
	AreaID  int64    `json:"areaId"`
	Weekday int      `json:"weekday"`
	Failed  int      `json:"failed"`
	Total   int      `json:"total"`
	Rate    *float64 `json:"rate"`
}

type heatArea struct {
	ID   int64  `json:"id"`
	Name string `json:"name"`
}

// stopCounts counts the stops of the period by key, weekday (0 is Sunday; ” by customer), status and attempt.
// Both sums of the report are made of these few rows, which come in order straight from an index.
func stopCounts(group, clause string) string {
	key, day, index, by := "customer_id", "''", " INDEXED BY stops_customer", "1,3,4"
	if group == "area" {
		key, day, index, by = "area_id", "strftime('%w',day)", " INDEXED BY stops_weekday", "1,2,3,4"
	}
	return "(SELECT " + key + " AS k," + day + " AS w,status,attempt,COUNT(*) AS n FROM stops" + index + " WHERE day>=? AND day<=?" + clause + " GROUP BY " + by + ") s"
}

func (c *Ctx) failureRows(f reportFrame) ([]failureRow, error) {
	e := entityKeys[f.Group]
	clause, args := depotAnd("depot_id", f.Depot, []any{f.From, f.To})
	rows, err := c.db.Query("SELECT s.k,COALESCE((SELECT "+e[2]+" FROM "+e[1]+" t WHERE t.id=s.k),''),"+
		"SUM(s.n*(s.status IN ('delivered','partial'))),SUM(s.n*(s.status='failed')),"+
		"SUM(s.n*(s.status IN ('delivered','partial') AND s.attempt=1)) FROM "+stopCounts(f.Group, clause)+
		" GROUP BY s.k HAVING SUM(s.n*(s.status IN ('delivered','partial','failed')))>0 ORDER BY 2,1 LIMIT 200", args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []failureRow{}
	for rows.Next() {
		var r failureRow
		var key int64
		if err := rows.Scan(&key, &r.Label, &r.Delivered, &r.Failed, &r.FirstOK); err != nil {
			return nil, err
		}
		r.Key = strconv.FormatInt(key, 10)
		r.Attempts = r.Delivered + r.Failed
		r.FailureRate = rateOf(r.Failed, r.Attempts)
		if r.Delivered > 0 {
			v := float64(r.Attempts) / float64(r.Delivered)
			r.PerDelivery = &v
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

// reportFailures is GET /api/reports/failures.
func (s *Server) reportFailures(c *Ctx) (any, error) {
	f, err := c.reportFrame([]string{"area", "customer"}, "area")
	if err != nil {
		return nil, err
	}
	rows, err := c.failureRows(f)
	if err != nil {
		return nil, err
	}
	clause, args := depotAnd("depot_id", f.Depot, []any{f.From, f.To})
	var delivered, failed, first int
	if err := c.db.QueryRow("SELECT COALESCE(SUM(delivered),0),COALESCE(SUM(failed),0),COALESCE(SUM(first_attempt_ok),0) FROM daily_stats WHERE day>=? AND day<=?"+clause, args...).
		Scan(&delivered, &failed, &first); err != nil {
		return nil, err
	}
	series := []reasonCount{}
	rs, err := c.db.Query("SELECT CASE WHEN failure_reason='' THEN 'other' ELSE failure_reason END,COUNT(*) FROM stops WHERE status='failed' AND day>=? AND day<=?"+clause+
		" GROUP BY 1 ORDER BY 2 DESC,1", args...)
	if err != nil {
		return nil, err
	}
	for rs.Next() {
		var r reasonCount
		if err := rs.Scan(&r.Reason, &r.Count); err != nil {
			rs.Close()
			return nil, err
		}
		series = append(series, r)
	}
	rs.Close()
	// areas x Monday..Saturday: strftime %w is 0 for Sunday, so Sunday is left out
	areas, cells := []heatArea{}, []heatCell{}
	hs, err := c.db.Query("SELECT s.k,COALESCE((SELECT name FROM areas a WHERE a.id=s.k),''),(CAST(s.w AS INTEGER)+6)%7,"+
		"SUM(s.n*(s.status='failed')),SUM(s.n*(s.status IN ('delivered','partial','failed'))) FROM "+stopCounts("area", clause)+
		" WHERE s.w<>'0' GROUP BY 1,3 HAVING SUM(s.n*(s.status IN ('delivered','partial','failed')))>0 ORDER BY 2,3", args...)
	if err != nil {
		return nil, err
	}
	defer hs.Close()
	seen := map[int64]bool{}
	for hs.Next() {
		var cell heatCell
		var name string
		if err := hs.Scan(&cell.AreaID, &name, &cell.Weekday, &cell.Failed, &cell.Total); err != nil {
			return nil, err
		}
		cell.Rate = rateOf(cell.Failed, cell.Total)
		if !seen[cell.AreaID] {
			seen[cell.AreaID] = true
			areas = append(areas, heatArea{ID: cell.AreaID, Name: name})
		}
		cells = append(cells, cell)
	}
	if err := hs.Err(); err != nil {
		return nil, err
	}
	return map[string]any{
		"summary": map[string]any{
			"from": f.From, "to": f.To, "depot": f.Depot, "group": f.Group, "delivered": delivered, "failed": failed, "firstOk": first,
			"firstAttemptRate": rateOf(first, delivered+failed), "failureRate": rateOf(failed, delivered+failed),
		},
		"series": series, "rows": rows, "heat": map[string]any{"areas": areas, "cells": cells},
	}, nil
}

// reportFailuresExport is GET /api/reports/failures/export.csv: the table as the query describes it.
func (s *Server) reportFailuresExport(c *Ctx) (any, error) {
	f, err := c.reportFrame([]string{"area", "customer"}, "area")
	if err != nil {
		return nil, err
	}
	rows, err := c.failureRows(f)
	if err != nil {
		return nil, err
	}
	lang := c.Say(langEN, langNB)
	out := s.csvStart("failures-"+f.Group, lang, []string{pick(lang, "Group", "Gruppe"), pick(lang, "Delivered", "Levert"), pick(lang, "Failed", "Feilet"),
		pick(lang, "First attempt", "Første forsøk"), pick(lang, "Failure rate (%)", "Feilrate (%)"), pick(lang, "Attempts per delivered", "Forsøk per levert")})
	num := func(p *float64, scale float64) string {
		if p == nil {
			return ""
		}
		return strconv.FormatFloat(*p*scale, 'f', 1, 64)
	}
	for _, r := range rows {
		if !out.row(r.Label, strconv.Itoa(r.Delivered), strconv.Itoa(r.Failed), strconv.Itoa(r.FirstOK), num(r.FailureRate, 100), num(r.PerDelivery, 1)) {
			break
		}
	}
	return out.finish(), nil
}
