package main

import (
	"math"
	"strconv"
	"time"
)

// GET /changes (COMMON 1.17 plus now and telemetry) and the overview's tiles and recent deploys.

func (s *Server) getChanges(c *Ctx) (any, error) {
	since := int64(0)
	if v := c.Param("since"); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil || n < 0 {
			return nil, c.invalid(map[string]string{"since": c.Say("Use an audit id.", "Bruk en revisjons-id.")})
		}
		since = n
	}
	var latest int64
	if err := c.DB.QueryRow(`SELECT COALESCE(MAX(id),0) FROM klar_audit`).Scan(&latest); err != nil {
		return nil, err
	}
	entities := []string{}
	if latest > since {
		rows, err := c.DB.Query(`SELECT DISTINCT entity FROM klar_audit WHERE id>? ORDER BY entity`, since)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var e string
			if err = rows.Scan(&e); err != nil {
				rows.Close()
				return nil, err
			}
			entities = append(entities, e)
		}
		rows.Close()
	}
	newest, err := newestMinute(c.DB)
	if err != nil {
		return nil, err
	}
	pages, err := pagedFor(c.DB, c.User.ID)
	if err != nil {
		return nil, err
	}
	firing, err := firingCount(c.DB)
	if err != nil {
		return nil, err
	}
	unread, note, err := c.Unread()
	if err != nil {
		return nil, err
	}
	return map[string]any{"latest": latest, "entities": entities, "unread": unread, "newestNotification": note, "now": c.Now().UnixMilli(), "telemetry": newest * 60, "pages": pages, "firing": firing}, nil
}

// tilePoints returns, per minute of the last 120, the platform sum or mean of a metric.
func tilePoints(c *Ctx, metrics string, tierOne bool, mean bool) (map[string]map[int64]float64, error) {
	nowMin := minuteOf(c.Now())
	q := `SELECT m.metric,p.ts,` + map[bool]string{true: "AVG", false: "SUM"}[mean] + `(p.value) FROM metric_series m JOIN services sv ON sv.id=m.service_id AND sv.archived_at IS NULL` +
		map[bool]string{true: " AND sv.tier=1", false: ""}[tierOne] +
		` CROSS JOIN metric_points p ON p.series_id=m.id AND p.tier=60 AND p.ts>? AND p.ts<=? WHERE m.metric IN (` + metrics + `) GROUP BY m.metric,p.ts`
	rows, err := c.DB.Query(q, (nowMin-120)*60, nowMin*60)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]map[int64]float64{}
	for rows.Next() {
		var metric string
		var ts int64
		var v float64
		if err = rows.Scan(&metric, &ts, &v); err != nil {
			return nil, err
		}
		if out[metric] == nil {
			out[metric] = map[int64]float64{}
		}
		out[metric][ts/60] = v
	}
	return out, rows.Err()
}

// ratioOver is 100 * errors / requests over minutes [from, to]; NaN when there are no requests.
func ratioOver(d map[string]map[int64]float64, from, to int64) float64 {
	var e, r float64
	for m := from; m <= to; m++ {
		e += d["errors"][m]
		r += d["requests"][m]
	}
	if r == 0 {
		return nan
	}
	return 100 * e / r
}

func meanOver(d map[int64]float64, from, to int64) float64 {
	sum, n := 0.0, 0
	for m := from; m <= to; m++ {
		if v, ok := d[m]; ok {
			sum += v
			n++
		}
	}
	if n == 0 {
		return nan
	}
	return sum / float64(n)
}

func tileOut(name, unit string, value, previous float64, trend []float64, places int) map[string]any {
	t := make([]*float64, len(trend))
	for i, v := range trend {
		t[i] = roundTo(v, places)
	}
	var change *float64
	if !math.IsNaN(value) && !math.IsNaN(previous) {
		change = roundTo(value-previous, places)
	}
	return map[string]any{"name": name, "unit": unit, "value": roundTo(value, places), "previous": roundTo(previous, places), "change": change, "trend": t}
}

// getTile is GET /overview/tiles/:name. The incidents and alerts tiles answer zero until their slices.
func (s *Server) getTile(c *Ctx) (any, error) {
	name := c.R.PathValue("name")
	nowMin := minuteOf(c.Now())
	switch name {
	case "incidents":
		return incidentTile(c.DB)
	case "alerts":
		return alertTile(c.DB)
	case "errorRate":
		d, err := tilePoints(c, `'errors','requests'`, false, false)
		if err != nil {
			return nil, err
		}
		trend := make([]float64, 12)
		for i := range trend {
			trend[i] = ratioOver(d, nowMin-59+int64(i)*5, nowMin-55+int64(i)*5)
		}
		return tileOut(name, "%", ratioOver(d, nowMin-59, nowMin), ratioOver(d, nowMin-119, nowMin-60), trend, 2), nil
	case "latency":
		d, err := tilePoints(c, `'latency_p95'`, true, true)
		if err != nil {
			return nil, err
		}
		p := d["latency_p95"]
		trend := make([]float64, 12)
		for i := range trend {
			trend[i] = meanOver(p, nowMin-59+int64(i)*5, nowMin-55+int64(i)*5)
		}
		return tileOut(name, "ms", meanOver(p, nowMin-59, nowMin), meanOver(p, nowMin-119, nowMin-60), trend, 0), nil
	}
	return nil, c.NotFound()
}

// getOverviewDeploys is GET /overview/deploys: the last 8 deploys, each marked when a fault
// started on the same service within 15 minutes after it.
func (s *Server) getOverviewDeploys(c *Ctx) (any, error) {
	type row struct {
		deployRow
		FollowedByFault bool `json:"followedByFault"`
	}
	rows, err := c.DB.Query(`SELECT `+deployColumns+`, EXISTS(SELECT 1 FROM fault_episodes e WHERE e.service_id=d.service_id AND e.started_at>=d.at AND e.started_at<=strftime('%Y-%m-%dT%H:%M:%SZ', d.at, '+15 minutes'))
FROM `+deployFrom+` WHERE d.at<=? ORDER BY d.at DESC, d.id DESC LIMIT 8`, stamp(c.Now().Add(time.Second)))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []row{}
	for rows.Next() {
		var r deployRow
		var at string
		var rb *string
		var f bool
		if err = rows.Scan(&r.ID, &r.ServiceKey, &r.ServiceName, &r.VersionTag, &r.CommitSha, &r.AuthorID, &r.AuthorName, &at, &r.Status, &r.Note, &rb, &r.RolledBackBy, &f); err != nil {
			return nil, err
		}
		r.At = stampMillis(at)
		if rb != nil {
			ms := stampMillis(*rb)
			r.RolledBackAt = &ms
		}
		out = append(out, row{r, f})
	}
	return out, rows.Err()
}
