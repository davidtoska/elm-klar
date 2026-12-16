package main

import (
	"bytes"
	"encoding/csv"
	"strconv"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The usage of one organisation against its plan (screen 33, S18): this month, last month, the
// last 30 days, the last 12 months. Reading needs `usage.read`, the CSV `usage.export`.

type usagePeriod struct {
	Key         string
	From, To    time.Time // days, inclusive; for months the first day of the first and last month
	Granularity string    // "day" or "month"
}

func today(now time.Time) time.Time {
	n := now.UTC()
	return time.Date(n.Year(), n.Month(), n.Day(), 0, 0, 0, 0, time.UTC)
}

func monthStart(t time.Time) time.Time {
	return time.Date(t.Year(), t.Month(), 1, 0, 0, 0, 0, time.UTC)
}

func periodOf(key string, now time.Time) (usagePeriod, bool) {
	d := today(now)
	switch key {
	case "", "thisMonth":
		return usagePeriod{"thisMonth", monthStart(d), d, "day"}, true
	case "lastMonth":
		first := monthStart(d).AddDate(0, -1, 0)
		return usagePeriod{"lastMonth", first, monthStart(d).AddDate(0, 0, -1), "day"}, true
	case "last30":
		return usagePeriod{"last30", d.AddDate(0, 0, -29), d, "day"}, true
	case "last12":
		return usagePeriod{"last12", monthStart(d).AddDate(0, -11, 0), monthStart(d), "month"}, true
	}
	return usagePeriod{}, false
}

func (c *Ctx) usagePeriod() (usagePeriod, error) {
	p, ok := periodOf(c.Param("period"), c.Now())
	if !ok {
		return p, c.Invalid("period", "Choose this month, last month, last 30 days or last 12 months.", "Velg denne måneden, forrige måned, siste 30 dager eller siste 12 måneder.")
	}
	return p, nil
}

// labels are the days or the months of a period, as written in the tables.
func (p usagePeriod) labels() []string {
	out := []string{}
	if p.Granularity == "month" {
		for t := p.From; !t.After(p.To); t = t.AddDate(0, 1, 0) {
			out = append(out, t.Format("2006-01"))
		}
		return out
	}
	for t := p.From; !t.After(p.To); t = t.AddDate(0, 0, 1) {
		out = append(out, t.Format("2006-01-02"))
	}
	return out
}

type meter struct {
	Metric           string  `json:"metric"`
	Used             int64   `json:"used"`
	Included         int64   `json:"included"`
	HardCap          bool    `json:"hardCap"`
	Percent          float64 `json:"percent"`
	Projected        int64   `json:"projected"`
	ProjectedPercent float64 `json:"projectedPercent"`
	Over             bool    `json:"over"`
}

func percentOf(a, b int64) float64 {
	if b <= 0 {
		return 0
	}
	return float64(a*1000/b) / 10
}

// getUsageSummary: GET T/usage/summary. The meters are for one month: last month when the period
// is "lastMonth", else this month. A projection is made only for the month that is running.
func getUsageSummary(c *Ctx) (any, error) {
	p, err := c.usagePeriod()
	if err != nil {
		return nil, err
	}
	d := today(c.Now())
	month, running := d.Format("2006-01"), true
	if p.Key == "lastMonth" {
		month, running = p.From.Format("2006-01"), false
	}
	meters := []meter{}
	for _, metric := range usageMetrics {
		included, used, hard, err := planLimitOf(c.DB, c.Tenant(), metric, month)
		if err != nil {
			return nil, err
		}
		m := meter{Metric: metric, Used: used, Included: included, HardCap: hard && metric == "api_calls", Percent: percentOf(used, included)}
		m.Projected = used
		if running && metric != "storage_gb" && d.Day() > 0 {
			days := int64(monthStart(d).AddDate(0, 1, -1).Day())
			m.Projected = used * days / int64(d.Day())
		}
		m.ProjectedPercent = percentOf(m.Projected, included)
		m.Over = included > 0 && used >= included
		meters = append(meters, m)
	}
	var plan, planName, currency string
	var seats, members int
	if err := c.DB.QueryRow(`SELECT t.plan_key,COALESCE(p.name,t.plan_key),t.currency,t.seats FROM tenants t LEFT JOIN plans p ON p.key=t.plan_key WHERE t.id=?`, c.Tenant()).Scan(&plan, &planName, &currency, &seats); err != nil {
		return nil, err
	}
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM users WHERE tenant_id=? AND kind='member' AND active=1`, c.Tenant()).Scan(&members); err != nil {
		return nil, err
	}
	capped := false
	for _, m := range meters {
		capped = capped || (m.HardCap && m.Over)
	}
	return map[string]any{
		"period": p.Key, "month": month, "granularity": p.Granularity, "meters": meters,
		"seats": map[string]any{"used": members, "included": seats},
		"plan":  map[string]any{"key": plan, "name": planName, "currency": currency}, "hardCapReached": capped && running,
	}, nil
}

type usageSeries struct {
	Metric   string  `json:"metric"`
	Included int64   `json:"included"`
	Values   []int64 `json:"values"`
}

// seriesOf reads the quantities of every metric over the period, a zero for a day or month with no row.
func (c *Ctx) seriesOf(p usagePeriod) ([]string, []usageSeries, error) {
	labels := p.labels()
	at := map[string]int{}
	for i, l := range labels {
		at[l] = i
	}
	out := []usageSeries{}
	for _, metric := range usageMetrics {
		included, _, _, err := planLimitOf(c.DB, c.Tenant(), metric, "")
		if err != nil {
			return nil, nil, err
		}
		s := usageSeries{Metric: metric, Included: included, Values: make([]int64, len(labels))}
		var q string
		var args []any
		if p.Granularity == "month" {
			q, args = `SELECT month,quantity FROM usage_monthly WHERE tenant_id=? AND metric=? AND month>=? AND month<=?`, []any{c.Tenant(), metric, labels[0], labels[len(labels)-1]}
		} else {
			q, args = `SELECT day,quantity FROM usage_daily WHERE tenant_id=? AND metric=? AND day>=? AND day<=?`, []any{c.Tenant(), metric, labels[0], labels[len(labels)-1]}
		}
		rows, err := c.DB.Query(q, args...)
		if err != nil {
			return nil, nil, err
		}
		for rows.Next() {
			var l string
			var n int64
			if err := rows.Scan(&l, &n); err != nil {
				_ = rows.Close()
				return nil, nil, err
			}
			if i, ok := at[l]; ok {
				s.Values[i] = n
			}
		}
		_ = rows.Close()
		out = append(out, s)
	}
	return labels, out, nil
}

// getUsageSeries: GET T/usage/series. `granularity` says whether the labels are days or months.
func getUsageSeries(c *Ctx) (any, error) {
	p, err := c.usagePeriod()
	if err != nil {
		return nil, err
	}
	labels, series, err := c.seriesOf(p)
	if err != nil {
		return nil, err
	}
	return map[string]any{"period": p.Key, "granularity": p.Granularity, "labels": labels, "series": series}, nil
}

// getUsageHeatmap: GET T/usage/heatmap. Requests of the last seven days by weekday (Monday first)
// and hour (UTC): 7 x 24 counts.
func getUsageHeatmap(c *Ctx) (any, error) {
	cells := make([][]int, 7)
	for i := range cells {
		cells[i] = make([]int, 24)
	}
	rows, err := c.DB.Query(`SELECT substr(at,1,10),CAST(substr(at,12,2) AS INTEGER),COUNT(*) FROM api_requests WHERE tenant_id=? AND at>=? GROUP BY 1,2`,
		c.Tenant(), stamp(c.Now().Add(-requestRetention)))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	maxCount, total := 0, 0
	for rows.Next() {
		var day string
		var hour, n int
		if err := rows.Scan(&day, &hour, &n); err != nil {
			return nil, err
		}
		t, err := time.Parse("2006-01-02", day)
		if err != nil || hour < 0 || hour > 23 {
			continue
		}
		wd := (int(t.Weekday()) + 6) % 7
		cells[wd][hour] += n
		maxCount, total = max(maxCount, cells[wd][hour]), total+n
	}
	return map[string]any{"cells": cells, "max": maxCount, "total": total}, rows.Err()
}

type keyUsage struct {
	KeyID  int64  `json:"keyId"`
	Name   string `json:"name"`
	Prefix string `json:"prefix"`
	Calls  int    `json:"calls"`
	Errors int    `json:"errors"`
	LastAt *int64 `json:"lastAt"`
}

// getUsageByKey: GET T/usage/by-key. Calls per key in the last seven days, most active first.
func getUsageByKey(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT k.id,k.name,k.prefix,COUNT(*),COALESCE(SUM(r.status>=400),0),MAX(r.at) FROM api_requests r JOIN api_keys k ON k.id=r.key_id
WHERE r.tenant_id=? AND r.at>=? GROUP BY k.id ORDER BY 4 DESC,k.id LIMIT 100`, c.Tenant(), stamp(c.Now().Add(-requestRetention)))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []keyUsage{}
	for rows.Next() {
		var k keyUsage
		var last string
		if err := rows.Scan(&k.KeyID, &k.Name, &k.Prefix, &k.Calls, &k.Errors, &last); err != nil {
			return nil, err
		}
		k.LastAt = moment(last)
		out = append(out, k)
	}
	return map[string]any{"items": out}, rows.Err()
}

// exportUsage: GET T/usage/export.csv (usage.export): one row per day or month and metric.
func exportUsage(c *Ctx) (any, error) {
	p, err := c.usagePeriod()
	if err != nil {
		return nil, err
	}
	labels, series, err := c.seriesOf(p)
	if err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.Write([]byte{0xEF, 0xBB, 0xBF})
	out := csv.NewWriter(&buf)
	_ = out.Write([]string{c.Say("period", "periode"), "metric", c.Say("quantity", "mengde"), c.Say("included", "inkludert")})
	rows := 0
	for i, l := range labels {
		for _, s := range series {
			_ = out.Write([]string{l, s.Metric, strconv.FormatInt(s.Values[i], 10), strconv.FormatInt(s.Included, 10)})
			rows++
		}
	}
	out.Flush()
	file := klar.File{Name: "console-usage-" + c.Now().UTC().Format("2006-01-02") + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}
	return file, c.audit("export.csv", "tenant", c.Tenant(), c.User.Name+" exported usage", map[string]any{"rows": rows, "period": p.Key})
}
