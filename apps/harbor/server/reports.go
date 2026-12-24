package main

import (
	"bytes"
	"encoding/csv"
	"fmt"
	"net/url"
	"sort"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The three reports (SPEC, screens 29 to 31). A report's chart and table are the same rows, so the
// table's footer is the headline to the minor unit; every row names the list it is made of.

// report answers GET P/reports/{report}: sales, delivery or receivables, or receivables.csv.
func (c *Ctx) report() (any, error) {
	name := c.kc.R.PathValue("report")
	switch name {
	case "sales":
		return c.salesReport()
	case "delivery":
		return c.deliveryReport()
	case "receivables", "receivables.csv":
		if !can(c.a, "finance.read") {
			return nil, fail(403, "forbidden", say("Your role does not hold the permission finance.read.", "Rollen din har ikke rettigheten finance.read."))
		}
		if name == "receivables" {
			return c.receivablesReport()
		}
		if !can(c.a, "export.csv") {
			return nil, fail(403, "forbidden", say("Your role does not hold the permission export.csv.", "Rollen din har ikke rettigheten export.csv."))
		}
		return c.receivablesCSV()
	}
	return nil, fail(404, "notFound", say("There is no such report.", "Rapporten finnes ikke."))
}

// period reads from and to; without them it is the last `days` days up to `last`.
func (c *Ctx) period(days int, last string) (string, string, error) {
	q := c.kc.R.URL.Query()
	from, to := q.Get("from"), q.Get("to")
	for name, v := range map[string]string{"from": from, "to": to} {
		if v == "" {
			continue
		}
		if _, e := time.Parse("2006-01-02", v); e != nil {
			return "", "", invalid(name, say("Use a date as YYYY-MM-DD.", "Bruk en dato på formen ÅÅÅÅ-MM-DD."))
		}
	}
	if to == "" {
		to = last
	}
	if from == "" {
		from = mustDay(to).AddDate(0, 0, -days+1).Format("2006-01-02")
	}
	if from > to {
		return "", "", invalid("to", say("The last day is before the first.", "Den siste dagen er før den første."))
	}
	if mustDay(to).Sub(mustDay(from)) > 3*366*24*time.Hour {
		return "", "", invalid("from", say("Choose at most three years.", "Velg høyst tre år."))
	}
	return from, to, nil
}

// ---- sales ---------------------------------------------------------------------------------------

type salesRow struct {
	Key     string `json:"key"`
	Label   string `json:"label"`
	Orders  int64  `json:"orders"`
	Revenue int64  `json:"revenue"`
	Margin  *int64 `json:"margin"` // null for a role without margin.read
	Kind    string `json:"kind"`
	Query   string `json:"query"`
	cost    int64
	last    string
}

type conversionRow struct {
	Month    string `json:"month"`
	Answered int64  `json:"answered"`
	Won      int64  `json:"won"`
}

type lostRow struct {
	Reason string `json:"reason"`
	Count  int64  `json:"count"`
	Value  int64  `json:"value"`
	Query  string `json:"query"`
}

func placedQuery(from, to string) string {
	return "quick=placed&createdFrom=" + from + "&createdTo=" + to
}

// salesRows groups the lines of the orders placed in a period. An order's own total in NOK is
// spread over its lines, the last line taking what rounding leaves, so the sum is exact.
func salesRows(db DB, org, from, to, group string) ([]*salesRow, error) {
	rows, e := db.Query(`SELECT r.id,r.placed,r.customer,r.amount,r.amount_nok,coalesce(l.net,0),coalesce(l.quantity*l.cost,0),coalesce(p.category,'')
FROM (SELECT id,`+placedDay+` placed,customer,amount,amount_nok FROM records WHERE org=? AND kind='orders' AND status NOT IN ('draft','cancelled')) r
LEFT JOIN order_lines l ON l.order_id=r.id LEFT JOIN records p ON p.id=l.product WHERE r.placed>=? AND r.placed<=? ORDER BY r.id,l.position`, org, from, to)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	groups, out := map[string]*salesRow{}, []*salesRow{}
	add := func(key, label, order string, revenue, cost int64) {
		g := groups[key]
		if g == nil {
			g = &salesRow{Key: key, Label: label}
			groups[key], out = g, append(out, g)
		}
		g.Revenue += revenue
		g.cost += cost
		if g.last != order {
			g.Orders++
			g.last = order
		}
	}
	var order, key string       // the order being read and the group of its last line
	var given, total, sum int64 // NOK given to its lines, its NOK total, the net of its lines so far
	finish := func() {
		if order != "" && given != total {
			add(key, "", order, total-given, 0)
		}
	}
	for rows.Next() {
		var id, placed, customer, category string
		var amount, nok, net, cost int64
		if e = rows.Scan(&id, &placed, &customer, &amount, &nok, &net, &cost, &category); e != nil {
			return nil, e
		}
		if id != order {
			finish()
			order, given, total, sum = id, 0, nok, 0
		}
		switch group {
		case "customer":
			key = customer
		case "category":
			key = topCategory(category)
		default:
			key = weekStart(mustDay(placed)).Format("2006-01-02")
		}
		sum += net
		share := int64(0)
		if amount != 0 {
			share = sum*nok/amount - given
		}
		add(key, "", id, share, cost)
		given += share
	}
	finish()
	return out, rows.Err()
}

// topCategory is the first level of a category path ("Furniture/Desks").
func topCategory(path string) string {
	for i, r := range path {
		if r == '/' {
			return path[:i]
		}
	}
	return path
}

func (c *Ctx) salesReport() (any, error) {
	from, to, e := c.period(182, todayString())
	if e != nil {
		return nil, e
	}
	group := firstNonEmpty(c.kc.R.URL.Query().Get("group"), "week")
	if !contains([]string{"week", "category", "customer"}, group) {
		return nil, invalid("group", say("Use week, category or customer.", "Bruk week, category eller customer."))
	}
	db, margins := c.s.store.db, can(c.a, "margin.read")
	rows, e := salesRows(db, c.a.Org, from, to, group)
	if e != nil {
		return nil, e
	}
	if group == "week" {
		rows = everyWeek(rows, from, to)
	} else {
		sort.SliceStable(rows, func(i, j int) bool { return rows[i].Revenue > rows[j].Revenue })
	}
	var cost int64
	for _, r := range rows {
		cost += r.cost
		if margins {
			margin := r.Revenue - r.cost
			r.Margin = &margin
		}
		switch group {
		case "week":
			first, last := max(r.Key, from), min(mustDay(r.Key).AddDate(0, 0, 6).Format("2006-01-02"), to)
			r.Label, r.Kind, r.Query = r.Key, "orders", placedQuery(first, last)
		case "customer":
			_ = db.QueryRow(`SELECT title FROM records WHERE id=? AND org=?`, r.Key, c.a.Org).Scan(&r.Label)
			r.Kind, r.Query = "orders", "customer="+url.QueryEscape(r.Key)+"&"+placedQuery(from, to)
		default:
			r.Label = r.Key
		}
	}
	// The headline is the orders' own totals, not the sum of the rows.
	var revenue, orders int64
	if e = db.QueryRow(`SELECT coalesce(sum(amount_nok),0),count(*) FROM records WHERE org=? AND kind='orders' AND status NOT IN ('draft','cancelled') AND `+placedDay+`>=? AND `+placedDay+`<=?`, c.a.Org, from, to).Scan(&revenue, &orders); e != nil {
		return nil, e
	}
	out := Object{"from": from, "to": to, "group": group, "revenue": revenue, "orders": orders, "margin": nil, "rows": rows}
	if margins {
		out["margin"] = revenue - cost
	}
	if out["conversion"], e = conversion(db, c.a.Org, from, to); e != nil {
		return nil, e
	}
	out["lost"], e = lostValue(db, c.a.Org, from, to)
	return out, e
}

// everyWeek adds the weeks without an order, so the axis has no gaps.
func everyWeek(rows []*salesRow, from, to string) []*salesRow {
	at := map[string]*salesRow{}
	for _, r := range rows {
		at[r.Key] = r
	}
	out := []*salesRow{}
	for d := weekStart(mustDay(from)); d.Format("2006-01-02") <= to; d = d.AddDate(0, 0, 7) {
		key := d.Format("2006-01-02")
		if at[key] == nil {
			at[key] = &salesRow{Key: key}
		}
		out = append(out, at[key])
	}
	return out
}

// answeredStates are the quotations a customer saw and that are decided or can no longer be.
const answeredStates = `'accepted','declined','rejected','expired'`

// lostStates are the answered quotations that did not become an order (the list's view "Lost").
const lostStates = `'rejected','declined','expired'`

// conversion counts, per month the quotation was made, the answered ones and those that were won.
func conversion(db DB, org, from, to string) ([]conversionRow, error) {
	rows, e := db.Query(`SELECT substr(created,1,7) m,count(*),count(CASE WHEN status='accepted' THEN 1 END) FROM records WHERE org=? AND kind='quotations' AND status IN (`+answeredStates+`) AND substr(created,1,10)>=? AND substr(created,1,10)<=? GROUP BY m ORDER BY m`, org, from, to)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := []conversionRow{}
	for rows.Next() {
		var r conversionRow
		if e = rows.Scan(&r.Month, &r.Answered, &r.Won); e != nil {
			return nil, e
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

const lostReasonSQL = `coalesce(nullif(json_extract(data,'$.lostReason'),''),'other')`

func lostValue(db DB, org, from, to string) ([]lostRow, error) {
	rows, e := db.Query(`SELECT `+lostReasonSQL+` reason,count(*),sum(amount_nok) v FROM records WHERE org=? AND kind='quotations' AND status IN (`+lostStates+`) AND substr(created,1,10)>=? AND substr(created,1,10)<=? GROUP BY reason ORDER BY v DESC,reason`, org, from, to)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := []lostRow{}
	for rows.Next() {
		var r lostRow
		if e = rows.Scan(&r.Reason, &r.Count, &r.Value); e != nil {
			return nil, e
		}
		r.Query = "quick=lost&lostReason=" + url.QueryEscape(r.Reason) + "&createdFrom=" + from + "&createdTo=" + to
		out = append(out, r)
	}
	return out, rows.Err()
}

// ---- delivery ------------------------------------------------------------------------------------

type onTimeRow struct {
	Key    string `json:"key"`
	Label  string `json:"label"`
	Due    int64  `json:"due"`
	OnTime int64  `json:"onTime"`
	Kind   string `json:"kind"`
	Query  string `json:"query"`
}

func (c *Ctx) deliveryReport() (any, error) {
	yesterday := dayFrom(-1)
	from, to, e := c.period(91, yesterday)
	if e != nil {
		return nil, e
	}
	to = min(to, yesterday) // a day that is not over cannot be judged
	db := c.s.store.db
	weeks := []*onTimeRow{}
	at := map[string]*onTimeRow{}
	for d := weekStart(mustDay(from)); d.Format("2006-01-02") <= to; d = d.AddDate(0, 0, 7) {
		key := d.Format("2006-01-02")
		first, last := max(key, from), min(d.AddDate(0, 0, 6).Format("2006-01-02"), to)
		at[key] = &onTimeRow{Key: key, Label: key, Kind: "orders", Query: "quick=promised&from=" + first + "&to=" + last}
		weeks = append(weeks, at[key])
	}
	rows, e := db.Query(`SELECT date,count(*),count(CASE WHEN `+lateReasonSQL()+`='' THEN 1 END) FROM records WHERE org=? AND kind='orders' AND `+promisedSQL()+` AND date>=? AND date<=? GROUP BY date`, c.a.Org, from, to)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	for rows.Next() {
		var date string
		var due, onTime int64
		if e = rows.Scan(&date, &due, &onTime); e != nil {
			return nil, e
		}
		if w := at[weekStart(mustDay(date)).Format("2006-01-02")]; w != nil {
			w.Due += due
			w.OnTime += onTime
		}
	}
	if e = rows.Err(); e != nil {
		return nil, e
	}
	var due, onTime int64
	if e = db.QueryRow(`SELECT count(*),count(CASE WHEN `+lateReasonSQL()+`='' THEN 1 END) FROM records WHERE org=? AND kind='orders' AND `+promisedSQL()+` AND date>=? AND date<=?`, c.a.Org, from, to).Scan(&due, &onTime); e != nil {
		return nil, e
	}
	reasons, e := lateByReason(db, c.a.Org, from, to)
	if e != nil {
		return nil, e
	}
	suppliers := []*onTimeRow{}
	if can(c.a, "supply.read") {
		if suppliers, e = supplierRanking(db, c.a.Org, from, to); e != nil {
			return nil, e
		}
	}
	return Object{"from": from, "to": to, "due": due, "onTime": onTime, "rows": weeks, "reasons": reasons.Points, "suppliers": suppliers}, nil
}

// supplierRanking are the suppliers by the share of their purchases that came complete in time.
func supplierRanking(db DB, org, from, to string) ([]*onTimeRow, error) {
	rows, e := db.Query(`SELECT supplier,coalesce((SELECT title FROM records t WHERE t.id=x.supplier),supplier),count(*),sum(ontime) FROM (`+supplierPurchases+`) x GROUP BY supplier ORDER BY 1.0*sum(ontime)/count(*) DESC,count(*) DESC,supplier`, org, org, from, to)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := []*onTimeRow{}
	for rows.Next() {
		r := &onTimeRow{Kind: "purchases"}
		if e = rows.Scan(&r.Key, &r.Label, &r.Due, &r.OnTime); e != nil {
			return nil, e
		}
		r.Query = "quick=promised&supplier=" + url.QueryEscape(r.Key) + "&from=" + from + "&to=" + to
		out = append(out, r)
	}
	return out, rows.Err()
}

// ---- receivables ---------------------------------------------------------------------------------

func (c *Ctx) receivablesReport() (any, error) {
	rows, e := agedReceivables(c.s.store.db, c.a.Org)
	if e != nil {
		return nil, e
	}
	var buckets [5]int64
	var total, overdue int64
	for i, r := range rows {
		rows[i].Query = "direction=customer&quick=open&customer=" + url.QueryEscape(r.Customer)
		for b, v := range r.Buckets {
			buckets[b] += v
		}
		total += r.Total
		overdue += r.Overdue
	}
	return Object{"date": todayString(), "names": ageBuckets, "buckets": buckets, "total": total, "overdue": overdue, "rows": rows}, nil
}

func (c *Ctx) receivablesCSV() (any, error) {
	rows, e := agedReceivables(c.s.store.db, c.a.Org)
	if e != nil {
		return nil, e
	}
	nb := c.s.languageOf(c.r, c.a) == "nb"
	pick := func(en, no string) string {
		if nb {
			return no
		}
		return en
	}
	var buffer bytes.Buffer
	buffer.WriteString("\xef\xbb\xbf")
	writer := csv.NewWriter(&buffer)
	_ = writer.Write([]string{pick("customer", "kunde"), pick("invoices", "fakturaer"), pick("not due", "ikke forfalt"), "1-30", "31-60", "61-90", pick("over 90", "over 90"), pick("total", "sum"), "currency"})
	for _, r := range rows {
		line := []string{safeCSV(r.Name), fmt.Sprint(r.Invoices)}
		for _, v := range r.Buckets {
			line = append(line, money(v))
		}
		_ = writer.Write(append(line, money(r.Total), "NOK"))
	}
	writer.Flush()
	if e = writer.Error(); e != nil {
		return nil, e
	}
	if e = writeAudit(c.s.store.db, auditRow{Org: c.a.Org, Actor: c.a.ID, ActorName: c.a.Name, Command: newID("export"), Action: "export.csv", At: now(), Origin: "human", Summary: fmt.Sprintf("Receivables report, %d customers", len(rows))}, nil); e != nil {
		return nil, e
	}
	return klar.File{Name: "harbor-receivables-" + todayString() + ".csv", Type: "text/csv; charset=utf-8", Body: buffer.Bytes()}, nil
}
