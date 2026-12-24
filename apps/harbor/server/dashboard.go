package main

import (
	"database/sql"
	"net/url"
)

// The dashboard (SPEC, screen 2): every role has its own row of tiles and charts. A tile is a
// number about one list; it is counted with the same List and the same filters as the list it
// opens, so the tile's `total` is that list's `total` (TestDashboardTilesMatchLists).

// tile is one number: the list it opens (`kind` and `query`, also the client's address) and what
// it shows beside the count.
type tile struct {
	kind  string
	query func() string
	unit  string // count, nok (minor units) or percent (basis points)
	value string // SQL over the matching rows; empty: the count
	// previous is the query of the period before, for a tile that is compared with it.
	previous func() string
}

func words(s string) func() string { return func() string { return s } }

// onTimeSQL is the share of orders on time in full, in basis points, of the rows it reads.
func onTimeSQL() string {
	return `CAST(round(10000.0*sum(CASE WHEN ` + lateReasonSQL() + `='' THEN 1 ELSE 0 END)/count(*)) AS INTEGER)`
}

// shortageSQL is what the missing units of the orders cost to buy, in NOK.
const shortageSQL = `sum((SELECT coalesce(sum((l.quantity-l.delivered-l.reserved)*l.cost),0) FROM order_lines l WHERE l.order_id=records.id AND l.quantity>l.delivered+l.reserved))`

// marginSQL is the margin of the orders in basis points of their net. Costs are kept in NOK.
const marginSQL = `CAST(round(10000.0*(sum(amount_nok)-sum((SELECT coalesce(sum(l.quantity*l.cost),0) FROM order_lines l WHERE l.order_id=records.id)))/nullif(sum(amount_nok),0)) AS INTEGER)`

func last30DaysQuery() string { return "quick=promised&from=" + dayFrom(-30) + "&to=" + dayFrom(-1) }

var tiles = map[string]tile{
	"open-orders":        {kind: "orders", query: words("quick=open"), unit: "nok", value: "sum(amount_nok)"},
	"orders-at-risk":     {kind: "orders", query: words("quick=at-risk")},
	"quotations-waiting": {kind: "quotations", query: words("quick=waiting")},
	"on-time":            {kind: "orders", query: last30DaysQuery, unit: "percent", value: "on-time"},
	"receipts-today":     {kind: "purchases", query: words("quick=today")},
	"picks-today":        {kind: "shipments", query: words("quick=pick-today")},
	"short-week":         {kind: "shipments", query: words("quick=short-week")},
	"failed-deliveries":  {kind: "shipments", query: words("quick=failed")},
	"below-reorder":      {kind: "stock-levels", query: words("below=true")},
	"purchases-late":     {kind: "purchases", query: words("quick=late")},
	"purchases-to-ack":   {kind: "purchases", query: words("status=placed")},
	"shortage-value":     {kind: "orders", query: words("quick=shortage"), unit: "nok", value: shortageSQL},
	"invoices-to-match":  {kind: "invoices", query: words("direction=supplier&status=issued")},
	"receivables-late":   {kind: "invoices", query: words("direction=customer&overdue=true"), unit: "nok", value: openNOKSum},
	"disputes":           {kind: "invoices", query: words("status=disputed")},
	"credit-hold":        {kind: "orders", query: words("quick=credit")},
	"unscheduled":        {kind: "work-items", query: words("quick=unscheduled")},
	"bookings-week":      {kind: "bookings", query: words("quick=week")},
	"utilisation":        {kind: "bookings", query: words("quick=week"), unit: "percent", value: "utilisation"},
	"stock-on-hold":      {kind: "stock-levels", query: words("held=true")},
	"orders-on-hold":     {kind: "orders", query: words("quick=hold")},
	"returns-open":       {kind: "returns", query: words("quick=open")},
	"returns-to-inspect": {kind: "returns", query: words("status=received")},
	"approvals":          {kind: "purchases", query: words("quick=waiting")},
	"approvals-all":      {kind: "purchases", query: func() string { return "status=" + url.QueryEscape("awaiting approval") }},
	"margin-month": {kind: "orders", query: words("quick=this-month"), unit: "percent", value: marginSQL,
		previous: words("quick=last-month")},
	"members-active": {kind: "memberships", query: words("status=active")},
	"members-today":  {kind: "memberships", query: words("quick=today")},
	"outbox-failed":  {kind: "outbox", query: words("status=failed")},
	"policies-on":    {kind: "policies", query: words("status=active")},
}

type board struct{ Tiles, Charts []string }

var salesCharts = []string{"intake-shipped", "on-time", "late-reasons"}

var salesBoard = board{[]string{"open-orders", "orders-at-risk", "quotations-waiting", "on-time"}, salesCharts}

// boards is the row of each role. An external role has none: its home is the portal.
var boards = map[string]board{
	"sales":       salesBoard,
	"commercial":  salesBoard,
	"warehouse":   {[]string{"receipts-today", "picks-today", "short-week", "failed-deliveries"}, []string{"picks-hour", "receipts-day"}},
	"procurement": {[]string{"below-reorder", "purchases-late", "purchases-to-ack", "shortage-value"}, []string{"supplier-on-time", "purchases-supplier"}},
	"finance":     {[]string{"invoices-to-match", "receivables-late", "disputes", "credit-hold"}, []string{"receivables-aged", "cash-in"}},
	"planner":     {[]string{"unscheduled", "bookings-week", "utilisation", "failed-deliveries"}, []string{"booked-hours", "deliveries-planned"}},
	"quality":     {[]string{"stock-on-hold", "orders-on-hold", "returns-open", "returns-to-inspect"}, []string{"returns-cause", "holds-week"}},
	"manager":     {[]string{"approvals", "margin-month", "on-time", "orders-at-risk"}, salesCharts},
	"auditor":     {[]string{"approvals-all", "margin-month", "on-time", "orders-at-risk"}, salesCharts},
	"admin":       {[]string{"members-active", "members-today", "outbox-failed", "policies-on"}, []string{"sign-ins", "changes-day"}},
}

// tileAnswer is one tile. Value is null when there is nothing to measure (no order was due).
type tileAnswer struct {
	ID       string `json:"id"`
	Kind     string `json:"kind"`
	Query    string `json:"query"`
	Unit     string `json:"unit"`
	Total    int64  `json:"total"`
	Value    *int64 `json:"value"`
	Previous *int64 `json:"previous"`
}

// dashboard answers GET P/dashboard: which tiles and charts the person's role has, in order.
func (c *Ctx) dashboard() (any, error) {
	b, ok := boards[c.a.Role]
	if !ok {
		return nil, fail(403, "forbidden", say("Your role has no dashboard.", "Rollen din har ingen oversikt."))
	}
	return Object{"tiles": b.Tiles, "charts": b.Charts}, nil
}

// dashboardTile answers GET P/dashboard/{tile} for a tile of the person's own row.
func (c *Ctx) dashboardTile() (any, error) {
	name := c.kc.R.PathValue("tile")
	t, ok := tiles[name]
	if !ok {
		return nil, fail(404, "notFound", say("There is no such tile.", "Ruten på oversikten finnes ikke."))
	}
	if !contains(boards[c.a.Role].Tiles, name) {
		return nil, fail(403, "forbidden", say("Your role's dashboard does not have this tile.", "Oversikten for rollen din har ikke denne ruten."))
	}
	return c.s.tileValue(c.a, name, t)
}

// listFor is the list a tile counts: the one its address opens, before the request's filters.
func (s *Server) listFor(a Actor, kind string) (*List, error) {
	if kind == "stock-levels" {
		l := levelsList(a)
		return l, s.scopeWarehouses(l, a, "s.warehouse")
	}
	return recordList(a, kind), nil
}

func (s *Server) tileValue(a Actor, name string, t tile) (*tileAnswer, error) {
	out := &tileAnswer{ID: name, Kind: t.kind, Query: t.query(), Unit: firstNonEmpty(t.unit, "count")}
	total, value, e := s.measure(a, t, out.Query)
	if e != nil {
		return nil, e
	}
	out.Total, out.Value = total, value
	if t.previous != nil {
		if _, out.Previous, e = s.measure(a, t, t.previous()); e != nil {
			return nil, e
		}
	}
	return out, nil
}

// measure counts the rows of the tile's list and computes its value over the same rows.
func (s *Server) measure(a Actor, t tile, query string) (int64, *int64, error) {
	l, e := s.listFor(a, t.kind)
	if e != nil {
		return 0, nil, e
	}
	v, e := url.ParseQuery(query)
	if e != nil {
		return 0, nil, e
	}
	if e = l.apply(v, ""); e != nil {
		return 0, nil, e
	}
	expression := t.value
	switch t.value {
	case "":
		expression = "count(*)"
	case "on-time":
		expression = onTimeSQL()
	case "utilisation":
		expression = "0"
	}
	var total int64
	var value sql.NullInt64
	if e = s.store.db.QueryRow(`SELECT count(*), `+expression+` FROM `+l.From+l.whereSQL(), append(append([]any{}, l.FromArgs...), l.args...)...).Scan(&total, &value); e != nil {
		return 0, nil, e
	}
	if t.value == "utilisation" {
		if value.Int64, e = teamUtilisation(s.store.db, a.Org); e != nil {
			return 0, nil, e
		}
		value.Valid = true
	}
	if t.unit == "nok" {
		value.Valid = true // no rows: nothing is owed
	}
	if !value.Valid {
		return total, nil, nil
	}
	return total, &value.Int64, nil
}
