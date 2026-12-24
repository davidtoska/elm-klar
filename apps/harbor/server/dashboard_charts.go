package main

import (
	"fmt"
	"net/url"
	"time"
)

// The charts of the dashboard. Every chart answers the same shape: named series, and points with
// a label (a date, a code or a name), one value per series, and the list a point opens, if any.

type chartPoint struct {
	Label  string     `json:"label"`
	Values []*float64 `json:"values"`
	Kind   string     `json:"kind"`
	Query  string     `json:"query"`
}

type chart struct {
	ID     string       `json:"id"`
	Unit   string       `json:"unit"` // nok (minor units), count, percent or hours
	Series []string     `json:"series"`
	Points []chartPoint `json:"points"`
	// Total is a number the chart's caption names (the lines planned for today).
	Total int64 `json:"total"`
}

var charts = map[string]func(s *Server, a Actor) (*chart, error){
	"intake-shipped": (*Server).intakeShipped, "on-time": (*Server).onTimeGauge, "late-reasons": (*Server).lateReasonsChart,
	"picks-hour": (*Server).picksPerHour, "receipts-day": (*Server).receiptsPerDay,
	"supplier-on-time": (*Server).supplierOnTime, "purchases-supplier": (*Server).purchasesBySupplier,
	"receivables-aged": (*Server).receivablesAged, "cash-in": (*Server).cashIn,
	"booked-hours": (*Server).bookedHours, "deliveries-planned": (*Server).deliveriesPlanned,
	"returns-cause": (*Server).returnsByCause, "holds-week": (*Server).holdsPerWeek,
	"sign-ins": (*Server).signIns, "changes-day": (*Server).changesPerDay,
}

// dashboardChart answers GET P/dashboard-charts/{chart} for a chart of the person's own row.
func (c *Ctx) dashboardChart() (any, error) {
	name := c.kc.R.PathValue("chart")
	draw, ok := charts[name]
	if !ok {
		return nil, fail(404, "notFound", say("There is no such chart.", "Diagrammet finnes ikke."))
	}
	if !contains(boards[c.a.Role].Charts, name) {
		return nil, fail(403, "forbidden", say("Your role's dashboard does not have this chart.", "Oversikten for rollen din har ikke dette diagrammet."))
	}
	out, e := draw(c.s, c.a)
	if e != nil {
		return nil, e
	}
	out.ID = name
	return out, nil
}

func value(v float64) *float64 { return &v }

// dated is a chart with one point per day or per week from a day on, all zero.
func dated(unit string, start time.Time, points, step int, series ...string) *chart {
	out := &chart{Unit: unit, Series: series}
	for i := 0; i < points; i++ {
		p := chartPoint{Label: start.AddDate(0, 0, i*step).Format("2006-01-02")}
		for range series {
			p.Values = append(p.Values, value(0))
		}
		out.Points = append(out.Points, p)
	}
	return out
}

// addSums adds the rows of a query (a day and a number) to a series of a dated chart.
func (out *chart) addSums(db DB, series, step int, query string, args ...any) error {
	rows, e := db.Query(query, args...)
	if e != nil {
		return e
	}
	defer rows.Close()
	start := mustDay(out.Points[0].Label)
	for rows.Next() {
		var at string
		var sum float64
		if e = rows.Scan(&at, &sum); e != nil {
			return e
		}
		if i := int(mustDay(at).Sub(start).Hours()/24) / step; at >= out.Points[0].Label && i < len(out.Points) {
			*out.Points[i].Values[series] += sum
		}
	}
	return rows.Err()
}

func (s *Server) intakeShipped(a Actor) (*chart, error) {
	start := weekStart(clock().UTC()).AddDate(0, 0, -7*25)
	from := start.Format("2006-01-02")
	out := dated("nok", start, 26, 7, "intake", "shipped")
	if e := out.addSums(s.store.db, 0, 7, `SELECT `+placedDay+` d, sum(amount_nok) FROM records WHERE org=? AND kind='orders' AND status NOT IN ('draft','cancelled') AND date>=? AND `+placedDay+`>=? GROUP BY d`, a.Org, mustDay(from).AddDate(0, 0, -7).Format("2006-01-02"), from); e != nil {
		return nil, e
	}
	return out, out.addSums(s.store.db, 1, 7, shippedSQL, a.Org, from)
}

// shippedSQL is the net value in NOK of the goods that left, per day: the ledger's shipments at the
// price per unit of the order's lines of that product. Only the orders with a shipment since the
// day are priced.
const shippedSQL = `WITH moved AS MATERIALIZED (SELECT substr(m.at,1,10) d, -m.quantity q, m.product, s.parent FROM movements m JOIN records s ON s.id=m.record
WHERE m.org=? AND m.at>=? AND m.kind='shipment')
SELECT moved.d, sum(moved.q*p.unit) FROM moved
JOIN (SELECT l.order_id, l.product, 1.0*sum(l.net)/sum(l.quantity)*o.amount_nok/nullif(o.amount,0) unit FROM order_lines l JOIN records o ON o.id=l.order_id WHERE l.order_id IN (SELECT parent FROM moved) AND l.quantity>0 GROUP BY l.order_id,l.product) p ON p.order_id=moved.parent AND p.product=moved.product
GROUP BY moved.d`

func (s *Server) onTimeGauge(a Actor) (*chart, error) {
	t, e := s.tileValue(a, "on-time", tiles["on-time"])
	if e != nil {
		return nil, e
	}
	p := chartPoint{Label: "on-time", Values: []*float64{nil}, Kind: t.Kind, Query: t.Query}
	if t.Value != nil {
		p.Values[0] = value(float64(*t.Value) / 100)
	}
	return &chart{Unit: "percent", Series: []string{"on-time"}, Points: []chartPoint{p}, Total: t.Total}, nil
}

// lateReasonsChart counts the orders of 90 days that were not on time in full, by reason. Each bar
// opens exactly those orders.
func (s *Server) lateReasonsChart(a Actor) (*chart, error) {
	return lateByReason(s.store.db, a.Org, dayFrom(-90), dayFrom(-1))
}

func lateByReason(db DB, org, from, to string) (*chart, error) {
	rows, e := db.Query(`SELECT `+lateReasonSQL()+` reason, count(*) FROM records WHERE org=? AND kind='orders' AND date>=? AND date<=? GROUP BY reason`, org, from, to)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	counts := map[string]int64{}
	for rows.Next() {
		var reason string
		var n int64
		if e = rows.Scan(&reason, &n); e != nil {
			return nil, e
		}
		counts[reason] = n
	}
	out := &chart{Unit: "count", Series: []string{"orders"}, Points: []chartPoint{}}
	for _, reason := range lateReasons {
		if n := counts[reason]; n > 0 {
			out.Total += n
			out.Points = append(out.Points, chartPoint{Label: reason, Values: []*float64{value(float64(n))}, Kind: "orders", Query: "reason=" + reason + "&from=" + from + "&to=" + to})
		}
	}
	return out, rows.Err()
}

// picksPerHour counts the deliveries packed today per hour of the organisation's day, in the
// person's warehouses; Total is what today still has planned.
func (s *Server) picksPerHour(a Actor) (*chart, error) {
	zone, e := time.LoadLocation("Europe/Oslo")
	if e != nil {
		return nil, e
	}
	today := clock().In(zone).Format("2006-01-02")
	scope, args := inMyWarehouses(a)
	rows, e := s.store.db.Query(`SELECT k.at FROM klar_audit k JOIN records ON records.id=k.entity_id WHERE k.at>=? AND k.entity='shipments' AND k.action='pack' AND records.org=? AND `+scope,
		append([]any{dayFrom(-1), a.Org}, args...)...)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	hours := make([]float64, 24)
	first, last := 7, 16
	for rows.Next() {
		var raw string
		if e = rows.Scan(&raw); e != nil {
			return nil, e
		}
		if at, e := time.Parse(time.RFC3339Nano, raw); e == nil && at.In(zone).Format("2006-01-02") == today {
			h := at.In(zone).Hour()
			hours[h]++
			first, last = min(first, h), max(last, h)
		}
	}
	if e = rows.Err(); e != nil {
		return nil, e
	}
	out := &chart{Unit: "count", Series: []string{"picks"}}
	for h := first; h <= last; h++ {
		out.Points = append(out.Points, chartPoint{Label: fmt.Sprintf("%02d", h), Values: []*float64{value(hours[h])}})
	}
	planned, _, e := s.measure(a, tiles["picks-today"], tiles["picks-today"].query())
	out.Total = planned
	return out, e
}

func (s *Server) receiptsPerDay(a Actor) (*chart, error) {
	start := mustDay(dayFrom(-13))
	out := dated("count", start, 14, 1, "receipts")
	scope, args := inMyWarehouses(a)
	return out, out.addSums(s.store.db, 0, 1, `SELECT substr(coalesce(json_extract(data,'$.receivedAt'),created),1,10) d, count(*) FROM records WHERE org=? AND kind='receipts' AND `+scope+` AND d>=? GROUP BY d`,
		append(append([]any{a.Org}, args...), out.Points[0].Label)...)
}

// supplierPurchases are the purchases due in a period with whether each came complete by its day.
const supplierPurchases = `SELECT p.supplier, p.date due, CASE WHEN p.status IN ('received','cancelled remainder') AND r.last<=p.date THEN 1 ELSE 0 END ontime
FROM records p LEFT JOIN (SELECT parent, max(substr(coalesce(json_extract(data,'$.receivedAt'),created),1,10)) last FROM records WHERE org=? AND kind='receipts' GROUP BY parent) r ON r.parent=p.id
WHERE p.org=? AND p.kind='purchases' AND p.` + orderedPurchase + ` AND p.date>=? AND p.date<=?`

func (s *Server) supplierOnTime(a Actor) (*chart, error) {
	start := weekStart(clock().UTC()).AddDate(0, 0, -7*12)
	due, onTime := dated("count", start, 13, 7, "due"), dated("count", start, 13, 7, "on-time")
	from, to := due.Points[0].Label, dayFrom(-1)
	if e := due.addSums(s.store.db, 0, 7, `SELECT due, count(*) FROM (`+supplierPurchases+`) GROUP BY due`, a.Org, a.Org, from, to); e != nil {
		return nil, e
	}
	if e := onTime.addSums(s.store.db, 0, 7, `SELECT due, sum(ontime) FROM (`+supplierPurchases+`) GROUP BY due`, a.Org, a.Org, from, to); e != nil {
		return nil, e
	}
	out := &chart{Unit: "percent", Series: []string{"on-time"}}
	for i, p := range due.Points {
		out.Points = append(out.Points, chartPoint{Label: p.Label, Values: []*float64{share(*onTime.Points[i].Values[0], *p.Values[0])}})
	}
	return out, nil
}

// share is part of whole in percent, null when there is no whole.
func share(part, whole float64) *float64 {
	if whole == 0 {
		return nil
	}
	return value(float64(int64(1000*part/whole+0.5)) / 10)
}

func (s *Server) purchasesBySupplier(a Actor) (*chart, error) {
	return s.named("nok", "purchases", `SELECT coalesce((SELECT t.title FROM records t WHERE t.id=records.supplier),supplier), sum(amount_nok) v, 'purchases', 'supplier='||supplier FROM records
WHERE org=? AND kind='purchases' AND status NOT IN ('draft','awaiting approval','rejected','cancelled') AND `+placedDay+`>=? GROUP BY supplier ORDER BY v DESC, supplier LIMIT 8`, a.Org, dayFrom(-90))
}

// named is a chart of one series whose rows are a label, a number and the list the bar opens.
func (s *Server) named(unit, series, query string, args ...any) (*chart, error) {
	rows, e := s.store.db.Query(query, args...)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := &chart{Unit: unit, Series: []string{series}, Points: []chartPoint{}}
	for rows.Next() {
		var p chartPoint
		var v float64
		if e = rows.Scan(&p.Label, &v, &p.Kind, &p.Query); e != nil {
			return nil, e
		}
		p.Values = []*float64{value(v)}
		out.Points = append(out.Points, p)
	}
	return out, rows.Err()
}

// receivablesAged is the open debt of the eight largest debtors by age, one stacked bar each.
func (s *Server) receivablesAged(a Actor) (*chart, error) {
	aged, e := agedReceivables(s.store.db, a.Org)
	if e != nil {
		return nil, e
	}
	out := &chart{Unit: "nok", Series: ageBuckets, Points: []chartPoint{}}
	for i, c := range aged {
		out.Total += c.Total
		if i >= 8 {
			continue
		}
		p := chartPoint{Label: c.Name, Kind: "invoices", Query: "direction=customer&quick=open&customer=" + url.QueryEscape(c.Customer)}
		for _, v := range c.Buckets {
			p.Values = append(p.Values, value(float64(v)))
		}
		out.Points = append(out.Points, p)
	}
	return out, nil
}

func (s *Server) cashIn(a Actor) (*chart, error) {
	out := dated("nok", weekStart(clock().UTC()).AddDate(0, 0, -7*11), 12, 7, "cash")
	return out, out.addSums(s.store.db, 0, 7, `SELECT substr(coalesce(json_extract(data,'$.paidAt'),created),1,10) d, sum(amount_nok) FROM records WHERE org=? AND kind='payments' AND customer!='' AND d>=? GROUP BY d`, a.Org, out.Points[0].Label)
}

// teamWeek is the booked and the working hours of an installation team this week.
type teamWeek struct {
	Name          string
	Booked, Hours float64
}

func teamWeeks(db DB, org string) ([]teamWeek, error) {
	monday := weekStart(clock().UTC())
	rows, e := db.Query(`SELECT r.name, coalesce((SELECT sum(b.end_ms-b.start_ms) FROM booking_slots b WHERE b.org=r.org AND b.resource=r.id AND b.active=1 AND b.start_ms>=? AND b.start_ms<?),0)/3600000.0,
coalesce((SELECT sum(json_extract(h.value,'$.to')-json_extract(h.value,'$.from')) FROM json_each(r.hours) h),0)/60.0
FROM resources r WHERE r.org=? AND r.kind='team' ORDER BY r.name`, monday.UnixMilli(), monday.AddDate(0, 0, 7).UnixMilli(), org)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	var out []teamWeek
	for rows.Next() {
		var t teamWeek
		if e = rows.Scan(&t.Name, &t.Booked, &t.Hours); e != nil {
			return nil, e
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

// teamUtilisation is the teams' booked share of their working hours this week, in basis points.
func teamUtilisation(db DB, org string) (int64, error) {
	teams, e := teamWeeks(db, org)
	var booked, hours float64
	for _, t := range teams {
		booked += t.Booked
		hours += t.Hours
	}
	if e != nil || hours == 0 {
		return 0, e
	}
	return int64(10000*booked/hours + 0.5), nil
}

func (s *Server) bookedHours(a Actor) (*chart, error) {
	teams, e := teamWeeks(s.store.db, a.Org)
	out := &chart{Unit: "hours", Series: []string{"booked", "free"}, Points: []chartPoint{}}
	for _, t := range teams {
		out.Points = append(out.Points, chartPoint{Label: t.Name, Values: []*float64{value(t.Booked), value(max(0, t.Hours-t.Booked))}})
	}
	return out, e
}

func (s *Server) deliveriesPlanned(a Actor) (*chart, error) {
	out := dated("count", mustDay(todayString()), 14, 1, "deliveries")
	return out, out.addSums(s.store.db, 0, 1, `SELECT date, count(*) FROM records WHERE org=? AND kind='shipments' AND status IN ('planned','picking','packed','dispatched') AND date>=? AND date<=? GROUP BY date`, a.Org, todayString(), dayFrom(13))
}

// returnsByCause counts the returns asked for in 90 days by their cause.
func (s *Server) returnsByCause(a Actor) (*chart, error) {
	return s.named("count", "returns", `SELECT coalesce(json_extract(data,'$.cause'),'other') cause, count(*), 'returns', 'cause='||coalesce(json_extract(data,'$.cause'),'other')||'&from='||?||'&to='||? FROM records WHERE org=? AND kind='returns' AND date>=? AND date<=? GROUP BY cause ORDER BY 2 DESC, 1`, dayFrom(-90), dayFrom(0), a.Org, dayFrom(-90), dayFrom(0))
}

func (s *Server) holdsPerWeek(a Actor) (*chart, error) {
	out := dated("count", weekStart(clock().UTC()).AddDate(0, 0, -7*11), 12, 7, "opened", "released")
	from := out.Points[0].Label
	// A hold is opened by a receipt of damaged goods or by a person; only a person releases it.
	if e := out.addSums(s.store.db, 0, 7, `SELECT substr(json_extract(data,'$.received'),1,10) d, count(*) FROM records WHERE org=? AND kind='stock' AND instr(flags,' damaged ')>0 AND d>=? GROUP BY d`, a.Org, from); e != nil {
		return nil, e
	}
	for series, action := range []string{"hold", "release"} {
		if e := out.addSums(s.store.db, series, 7, `SELECT substr(k.at,1,10) d, count(*) FROM `+auditFrom+` WHERE k.at>=? AND k.entity='stock' AND k.action=? AND `+auditOrg+`=? GROUP BY d`, from, action, a.Org); e != nil {
			return nil, e
		}
	}
	return out, nil
}

func (s *Server) signIns(a Actor) (*chart, error) {
	out := dated("count", mustDay(dayFrom(-13)), 14, 1, "sign-ins")
	return out, out.addSums(s.store.db, 0, 1, `SELECT substr(k.at,1,10) d, count(*) FROM klar_audit k JOIN memberships m ON m.rowid=k.user_id WHERE k.at>=? AND k.action='auth.login' AND m.org=? GROUP BY d`, out.Points[0].Label, a.Org)
}

func (s *Server) changesPerDay(a Actor) (*chart, error) {
	out := dated("count", mustDay(dayFrom(-13)), 14, 1, "people", "system")
	for series, origin := range []string{"human", "system"} {
		if e := out.addSums(s.store.db, series, 1, `SELECT substr(k.at,1,10) d, count(*) FROM `+auditFrom+` WHERE k.at>=? AND json_extract(k.detail,'$.origin')=? AND `+auditOrg+`=? GROUP BY d`, out.Points[0].Label, origin, a.Org); e != nil {
			return nil, e
		}
	}
	return out, nil
}
