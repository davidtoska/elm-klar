package main

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"math"
	"sort"
	"strconv"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The two reports (screens 39 and 40, E1). They read mrr_monthly and usage_monthly and add no
// table. The running month is what the tenants carry now, so its closing MRR is the dashboard's
// MRR tile. All of them need `report.read`.

const maxReportMonths = 24

type monthSpan struct {
	From, To string // YYYY-MM
	Months   []string
}

func parseMonth(s string) (time.Time, bool) {
	t, err := time.Parse("2006-01", s)
	return t, err == nil && len(s) == 7
}

// reportRange reads `from` and `to` as months: the last 12 months when absent; refused with 422
// on the field `range` when they are not months, in the wrong order, in the future or over 24.
func (c *Ctx) reportRange() (monthSpan, error) {
	cur := monthStart(today(c.Now()))
	from, to := cur.AddDate(0, -11, 0), cur
	bad := func() error {
		return c.Invalid("range", "Choose months from the first to the current one, at most 24 months.", "Velg måneder til og med inneværende måned, høyst 24 måneder.")
	}
	if raw := c.Param("from"); raw != "" {
		t, ok := parseMonth(raw)
		if !ok {
			return monthSpan{}, bad()
		}
		from = t
	}
	if raw := c.Param("to"); raw != "" {
		t, ok := parseMonth(raw)
		if !ok {
			return monthSpan{}, bad()
		}
		to = t
	}
	if c.Param("from") != "" && c.Param("to") == "" {
		to = cur
	}
	if from.After(to) || to.After(cur) {
		return monthSpan{}, bad()
	}
	s := monthSpan{From: from.Format("2006-01"), To: to.Format("2006-01")}
	for t := from; !t.After(to); t = t.AddDate(0, 1, 0) {
		s.Months = append(s.Months, t.Format("2006-01"))
	}
	if len(s.Months) > maxReportMonths {
		return monthSpan{}, bad()
	}
	return s, nil
}

type mrrCell struct {
	nok, native int64
	cur         string
}

// mrrOf: tenant id to MRR for one month. A closed month comes from mrr_monthly with the month's
// rate; the running month from the tenants, as the dashboard's tile sums them.
func (c *Ctx) mrrOf(month string) (map[int64]mrrCell, error) {
	out := map[int64]mrrCell{}
	if month == today(c.Now()).Format("2006-01") {
		rows, err := c.DB.Query(`SELECT t.id,t.currency,t.mrr_nok_minor,COALESCE(m.mrr_minor,-1) FROM tenants t
LEFT JOIN mrr_monthly m ON m.month=? AND m.tenant_id=t.id WHERE t.status='active' AND t.mrr_nok_minor>0`, month)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		for rows.Next() {
			var id, nok, native int64
			var cur string
			if err := rows.Scan(&id, &cur, &nok, &native); err != nil {
				return nil, err
			}
			if native < 0 {
				native, cur = nok, "NOK"
			}
			out[id] = mrrCell{nok, native, cur}
		}
		return out, rows.Err()
	}
	rows, err := c.DB.Query(`SELECT m.tenant_id,m.currency,m.mrr_minor,
CASE WHEN m.currency='NOK' THEN m.mrr_minor ELSE (m.mrr_minor*COALESCE(f.nok_num,1)+COALESCE(f.nok_den,1)/2)/COALESCE(f.nok_den,1) END
FROM mrr_monthly m LEFT JOIN fx_rates f ON f.month=m.month AND f.currency=m.currency WHERE m.month=?`, month)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var id, native, nok int64
		var cur string
		if err := rows.Scan(&id, &cur, &native, &nok); err != nil {
			return nil, err
		}
		out[id] = mrrCell{nok, native, cur}
	}
	return out, rows.Err()
}

type revenueMonth struct {
	Month        string `json:"month"`
	Opening      int64  `json:"opening"`
	New          int64  `json:"new"`
	Expansion    int64  `json:"expansion"`
	Contraction  int64  `json:"contraction"`
	Churn        int64  `json:"churn"`
	Reactivation int64  `json:"reactivation"`
	Net          int64  `json:"net"`
	Closing      int64  `json:"closing"`
}

type revenueGroup struct {
	Currency string         `json:"currency"`
	Months   []revenueMonth `json:"months"`
	Total    revenueMonth   `json:"total"`
}

type fxRate struct {
	Month    string  `json:"month"`
	Currency string  `json:"currency"`
	Num      int64   `json:"num"`
	Den      int64   `json:"den"`
	Rate     float64 `json:"rate"`
}

func addPrefix(list []string, first string) string {
	t, _ := parseMonth(first)
	return t.AddDate(0, -1, 0).Format("2006-01")
}

// revenueGroups walks the months once and fills one table for all tenants in NOK (key "") or one
// per currency (key the currency). Movements are signed, so closing = opening + net.
func (c *Ctx) revenueGroups(span monthSpan, each bool) (map[string][]revenueMonth, error) {
	before := addPrefix(span.Months, span.Months[0])
	prev, err := c.mrrOf(before)
	if err != nil {
		return nil, err
	}
	first := map[int64]string{}
	fr, err := c.DB.Query(`SELECT tenant_id,MIN(month) FROM mrr_monthly GROUP BY tenant_id`)
	if err != nil {
		return nil, err
	}
	for fr.Next() {
		var id int64
		var m string
		if err := fr.Scan(&id, &m); err != nil {
			_ = fr.Close()
			return nil, err
		}
		first[id] = m
	}
	_ = fr.Close()
	valueOf := func(cell mrrCell) (string, int64) {
		if each {
			return cell.cur, cell.native
		}
		return "", cell.nok
	}
	out := map[string][]revenueMonth{}
	row := func(group string, i int) *revenueMonth {
		if _, ok := out[group]; !ok {
			out[group] = make([]revenueMonth, len(span.Months))
			for j, m := range span.Months {
				out[group][j].Month = m
			}
		}
		return &out[group][i]
	}
	for i, month := range span.Months {
		cur, err := c.mrrOf(month)
		if err != nil {
			return nil, err
		}
		prevMonth := before
		if i > 0 {
			prevMonth = span.Months[i-1]
		}
		for id, p := range prev {
			g, pv := valueOf(p)
			r := row(g, i)
			r.Opening += pv
			if _, ok := cur[id]; !ok {
				r.Churn -= pv
			}
		}
		for id, q := range cur {
			g, qv := valueOf(q)
			r := row(g, i)
			r.Closing += qv
			p, ok := prev[id]
			if !ok {
				if f, had := first[id]; had && f < prevMonth {
					r.Reactivation += qv
				} else {
					r.New += qv
				}
				continue
			}
			_, pv := valueOf(p)
			if d := qv - pv; d > 0 {
				r.Expansion += d
			} else {
				r.Contraction += d
			}
		}
		prev = cur
	}
	for _, rows := range out {
		for i := range rows {
			rows[i].Net = rows[i].New + rows[i].Expansion + rows[i].Contraction + rows[i].Churn + rows[i].Reactivation
		}
	}
	return out, nil
}

func revenueTotal(rows []revenueMonth) revenueMonth {
	t := revenueMonth{}
	if len(rows) == 0 {
		return t
	}
	t.Month = "total"
	t.Opening, t.Closing = rows[0].Opening, rows[len(rows)-1].Closing
	for _, r := range rows {
		t.New += r.New
		t.Expansion += r.Expansion
		t.Contraction += r.Contraction
		t.Churn += r.Churn
		t.Reactivation += r.Reactivation
		t.Net += r.Net
	}
	return t
}

func (c *Ctx) revenueCurrency() (bool, error) {
	switch c.Param("currency") {
	case "", "nok":
		return false, nil
	case "each":
		return true, nil
	}
	return false, c.Invalid("currency", "Choose NOK or each currency.", "Velg NOK eller hver valuta.")
}

type revenueAnswer struct {
	From       string         `json:"from"`
	To         string         `json:"to"`
	Currency   string         `json:"currency"`
	Months     []revenueMonth `json:"months"`
	Total      revenueMonth   `json:"total"`
	Currencies []revenueGroup `json:"currencies"`
	Rates      []fxRate       `json:"rates"`
}

func (c *Ctx) revenue() (*revenueAnswer, error) {
	span, err := c.reportRange()
	if err != nil {
		return nil, err
	}
	each, err := c.revenueCurrency()
	if err != nil {
		return nil, err
	}
	all, err := c.revenueGroups(span, false)
	if err != nil {
		return nil, err
	}
	months := all[""]
	if months == nil {
		months = []revenueMonth{}
		for _, m := range span.Months {
			months = append(months, revenueMonth{Month: m})
		}
	}
	ans := &revenueAnswer{From: span.From, To: span.To, Currency: "nok", Months: months, Total: revenueTotal(months), Currencies: []revenueGroup{}, Rates: []fxRate{}}
	if each {
		ans.Currency = "each"
		per, err := c.revenueGroups(span, true)
		if err != nil {
			return nil, err
		}
		keys := []string{}
		for k := range per {
			keys = append(keys, k)
		}
		sort.Strings(keys)
		for _, k := range keys {
			ans.Currencies = append(ans.Currencies, revenueGroup{k, per[k], revenueTotal(per[k])})
		}
	}
	rows, err := c.DB.Query(`SELECT month,currency,nok_num,nok_den FROM fx_rates WHERE month>=? AND month<=? ORDER BY month,currency`, span.From, span.To)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var r fxRate
		if err := rows.Scan(&r.Month, &r.Currency, &r.Num, &r.Den); err != nil {
			return nil, err
		}
		if r.Den != 0 {
			r.Rate = math.Round(float64(r.Num)/float64(r.Den)*10000) / 10000
		}
		ans.Rates = append(ans.Rates, r)
	}
	return ans, rows.Err()
}

// getRevenueReport: GET /api/reports/revenue (report.read).
func getRevenueReport(c *Ctx) (any, error) { return c.revenue() }

func csvFile(c *Ctx, name string, header []string, rows [][]string) (klar.File, error) {
	var buf bytes.Buffer
	buf.Write([]byte{0xEF, 0xBB, 0xBF})
	out := csv.NewWriter(&buf)
	_ = out.Write(header)
	for _, r := range rows {
		_ = out.Write(r)
	}
	out.Flush()
	return klar.File{Name: "console-" + name + "-" + c.Now().UTC().Format("2006-01-02") + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()}, out.Error()
}

// exportRevenueReport: GET /api/reports/revenue.csv (report.read), audited.
func exportRevenueReport(c *Ctx) (any, error) {
	ans, err := c.revenue()
	if err != nil {
		return nil, err
	}
	header := []string{c.Say("month", "måned"), c.Say("currency", "valuta"), c.Say("opening", "inngående"), c.Say("new", "nye"), c.Say("expansion", "utvidelse"),
		c.Say("contraction", "nedgang"), c.Say("churn", "frafall"), c.Say("reactivation", "reaktivert"), "net", c.Say("closing", "utgående")}
	line := func(cur string, r revenueMonth) []string {
		return []string{r.Month, cur, minorText(r.Opening), minorText(r.New), minorText(r.Expansion), minorText(r.Contraction), minorText(r.Churn),
			minorText(r.Reactivation), minorText(r.Net), minorText(r.Closing)}
	}
	rows := [][]string{}
	for _, m := range ans.Months {
		rows = append(rows, line("NOK", m))
	}
	for _, g := range ans.Currencies {
		for _, m := range g.Months {
			rows = append(rows, line(g.Currency, m))
		}
	}
	file, err := csvFile(c, "revenue", header, rows)
	if err != nil {
		return nil, err
	}
	return file, c.audit("export.csv", "report", 0, c.User.Name+" exported the revenue report", map[string]any{"rows": len(rows), "query": c.R.URL.RawQuery})
}

// ---- usage ----

func (c *Ctx) reportMetric() (string, error) {
	metric := c.Param("metric")
	if metric == "" {
		return "api_calls", nil
	}
	for _, m := range usageMetrics {
		if m == metric {
			return metric, nil
		}
	}
	return "", c.Invalid("metric", "Choose API calls, events delivered or storage.", "Velg API-kall, leverte hendelser eller lagring.")
}

type usageMonth struct {
	Month string `json:"month"`
	Total int64  `json:"total"`
}

// getUsageReport: GET /api/reports/usage (report.read): the total of one metric per month.
func getUsageReport(c *Ctx) (any, error) {
	span, err := c.reportRange()
	if err != nil {
		return nil, err
	}
	metric, err := c.reportMetric()
	if err != nil {
		return nil, err
	}
	totals := map[string]int64{}
	rows, err := c.DB.Query(`SELECT month,COALESCE(SUM(quantity),0) FROM usage_monthly WHERE metric=? AND month>=? AND month<=? GROUP BY month`, metric, span.From, span.To)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var m string
		var q int64
		if err := rows.Scan(&m, &q); err != nil {
			return nil, err
		}
		totals[m] = q
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	months := []usageMonth{}
	var sum int64
	for _, m := range span.Months {
		months = append(months, usageMonth{m, totals[m]})
		sum += totals[m]
	}
	return map[string]any{"metric": metric, "from": span.From, "to": span.To, "months": months, "total": sum}, nil
}

type usageTenant struct {
	TenantID  int64   `json:"tenantId"`
	Slug      string  `json:"slug"`
	Name      string  `json:"name"`
	PlanKey   string  `json:"planKey"`
	PlanName  string  `json:"planName"`
	Quantity  int64   `json:"quantity"`
	Included  int64   `json:"included"`
	Share     float64 `json:"share"`
	OverQuota bool    `json:"overQuota"`
}

type usageTenantPage struct {
	*Page
	Metric     string `json:"metric"`
	Month      string `json:"month"`
	MonthTotal int64  `json:"monthTotal"`
}

// reportMonth reads `month`: the last full month when absent; 422 when not a month or after the current.
func (c *Ctx) reportMonth() (string, error) {
	cur := monthStart(today(c.Now()))
	raw := c.Param("month")
	if raw == "" {
		return cur.AddDate(0, -1, 0).Format("2006-01"), nil
	}
	t, ok := parseMonth(raw)
	if !ok || t.After(cur) {
		return "", c.Invalid("month", "Choose a month up to the current one.", "Velg en måned til og med inneværende.")
	}
	return raw, nil
}

func usageTenantList(c *Ctx) (*listSpec, string, string, error) {
	metric, err := c.reportMetric()
	if err != nil {
		return nil, "", "", err
	}
	month, err := c.reportMonth()
	if err != nil {
		return nil, "", "", err
	}
	l := newList(c, `t.id,t.slug,t.name,t.plan_key,p.name,u.quantity,COALESCE(l.included,0)`,
		`usage_monthly u JOIN tenants t ON t.id=u.tenant_id JOIN plans p ON p.key=t.plan_key LEFT JOIN plan_limits l ON l.plan_id=p.id AND l.metric=u.metric`,
		`t.id`, map[string]string{"quantity": `u.quantity`, "share": `u.quantity`, "name": `t.name COLLATE NOCASE`}, "quantity", "desc")
	l.Where(`u.metric=? AND u.month=?`, metric, month)
	l.Search(c.Param("q"), "t.name", "t.slug")
	if vals := l.values("plan"); len(vals) > 0 {
		l.in("t.plan_key", vals)
	}
	if on, err := c.Bool("overQuota"); err != nil {
		l.err = err
	} else if on != nil && *on {
		l.Where(`l.included>0 AND u.quantity>l.included`)
	}
	return l, metric, month, nil
}

func (c *Ctx) usageMonthTotal(metric, month string) (int64, error) {
	var total int64
	err := c.DB.QueryRow(`SELECT COALESCE(SUM(quantity),0) FROM usage_monthly WHERE metric=? AND month=?`, metric, month).Scan(&total)
	return total, err
}

func shareOf(q, total int64) float64 {
	if total <= 0 {
		return 0
	}
	return math.Round(float64(q)*1000/float64(total)) / 10
}

// getUsageReportTenants: GET /api/reports/usage/tenants (report.read): the list contract.
func getUsageReportTenants(c *Ctx) (any, error) {
	l, metric, month, err := usageTenantList(c)
	if err != nil {
		return nil, err
	}
	total, err := c.usageMonthTotal(metric, month)
	if err != nil {
		return nil, err
	}
	page, err := c.page(l, func(rows *sql.Rows) (any, error) {
		var it usageTenant
		if err := rows.Scan(&it.TenantID, &it.Slug, &it.Name, &it.PlanKey, &it.PlanName, &it.Quantity, &it.Included); err != nil {
			return nil, err
		}
		it.Share = shareOf(it.Quantity, total)
		it.OverQuota = it.Included > 0 && it.Quantity > it.Included
		return it, nil
	})
	if err != nil {
		return nil, err
	}
	return usageTenantPage{page, metric, month, total}, nil
}

// exportUsageReportTenants: GET /api/reports/usage/tenants.csv (report.read), audited.
func exportUsageReportTenants(c *Ctx) (any, error) {
	l, metric, month, err := usageTenantList(c)
	if err != nil {
		return nil, err
	}
	total, err := c.usageMonthTotal(metric, month)
	if err != nil {
		return nil, err
	}
	file, n, err := c.csvExport(l, "usage", []string{c.Say("organisation", "organisasjon"), c.Say("plan", "plan"), c.Say("metric", "måling"), c.Say("month", "måned"),
		c.Say("quantity", "mengde"), c.Say("included", "inkludert"), c.Say("share %", "andel %"), c.Say("over quota", "over kvote")}, func(rows *sql.Rows) ([]string, error) {
		var id, q, included int64
		var slug, name, planKey, planName string
		if err := rows.Scan(&id, &slug, &name, &planKey, &planName, &q, &included); err != nil {
			return nil, err
		}
		over := c.Say("no", "nei")
		if included > 0 && q > included {
			over = c.Say("yes", "ja")
		}
		return []string{guardCell(name), guardCell(planName), metric, month, strconv.FormatInt(q, 10), strconv.FormatInt(included, 10),
			strconv.FormatFloat(shareOf(q, total), 'f', 1, 64), over}, nil
	})
	if err != nil {
		return nil, err
	}
	return file, c.audit("export.csv", "report", 0, c.User.Name+" exported the usage report", map[string]any{"rows": n, "query": c.R.URL.RawQuery})
}
