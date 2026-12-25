package main

import (
	"fmt"
	"strings"
	"time"
)

// The named filters (`quick=<name>`) of the record lists. A dashboard tile, a report's bar and the
// list it opens all use the condition written here, so their numbers cannot differ.

// openOrderStates are the orders that still have work in them.
const openOrderStates = `'confirmed','fulfilling','on hold'`

// riskHorizon is how many days ahead a line that is not covered puts its order at risk.
const riskHorizon = 14

func dayFrom(days int) string { return clock().UTC().AddDate(0, 0, days).Format("2006-01-02") }

// weekStart is the Monday of the week a date is in.
func weekStart(t time.Time) time.Time {
	t = time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, time.UTC)
	return t.AddDate(0, 0, -((int(t.Weekday()) + 6) % 7))
}

// condition is one named filter: SQL over the columns of `records`, and its arguments.
type condition func(a Actor) (string, []any)

// orderedPurchase is a purchase the supplier has been asked to deliver.
const orderedPurchase = `status NOT IN ('draft','awaiting approval','approved','rejected','cancelled')`

func fixed(sql string) condition { return func(Actor) (string, []any) { return sql, nil } }

// atRisk: an open order that has an exception, is late, or has a line due within riskHorizon
// days that neither a reservation nor a delivery covers (SPEC, screen 2).
func atRisk(Actor) (string, []any) {
	return `(status IN (` + openOrderStates + `) AND (instr(flags,' exc:')>0 OR (date!='' AND date<?) OR EXISTS (SELECT 1 FROM order_lines l WHERE l.order_id=records.id AND l.reserved+l.delivered<l.quantity AND l.due<=?)))`,
		[]any{todayString(), dayFrom(riskHorizon)}
}

// inMyWarehouses keeps a warehouse member's own warehouses (an empty list means all of them);
// other roles see every warehouse.
func inMyWarehouses(a Actor) (string, []any) {
	if a.Role != "warehouse" {
		return "1", nil
	}
	const mine = `(SELECT warehouses FROM memberships WHERE org=? AND actor=?)`
	return `(` + mine + `='' OR instr(','||` + mine + `||',', ','||records.warehouse||',')>0)`, []any{a.Org, a.ID, a.Org, a.ID}
}

// mine adds the warehouse scope to a condition.
func mine(sql string, args ...func() any) condition {
	return func(a Actor) (string, []any) {
		scope, scopeArgs := inMyWarehouses(a)
		var values []any
		for _, v := range args {
			values = append(values, v())
		}
		return `(` + sql + ` AND ` + scope + `)`, append(values, scopeArgs...)
	}
}

func onDay(days int) func() any { return func() any { return dayFrom(days) } }

// awaitingMe: the document waits for a decision and the first step that is not approved has the
// actor as a seat. A document without stored steps (the seed's) waits for the role that decides first.
func awaitingMe(status, firstRole string) condition {
	const step = `(SELECT s.value FROM json_each(records.data,'$.approval.steps') s WHERE json_extract(s.value,'$.state')!='approved' ORDER BY s.key LIMIT 1)`
	return func(a Actor) (string, []any) {
		return `(status='` + status + `' AND CASE WHEN json_extract(data,'$.approval.steps') IS NULL THEN ?=? ELSE EXISTS (SELECT 1 FROM json_each(` + step + `,'$.seats') seat WHERE json_extract(seat.value,'$.actor')=?) END)`,
			[]any{a.Role, firstRole, a.ID}
	}
}

func quotationsWaiting(a Actor) (string, []any) {
	if a.Role == "sales" {
		// My own that I must finish or send.
		return `(owner=? AND status IN ('draft','approved'))`, []any{a.ID}
	}
	return awaitingMe("in review", "commercial")(a)
}

func weekFilter(a Actor) (string, []any) {
	monday := weekStart(clock().UTC())
	return `(date>=? AND date<? AND status!='cancelled')`, []any{monday.Format("2006-01-02"), monday.AddDate(0, 0, 7).Format("2006-01-02")}
}

var quickFilters = map[string]map[string]condition{
	"orders": {
		"open":       fixed(`status IN (` + openOrderStates + `)`),
		"at-risk":    atRisk,
		"late":       func(Actor) (string, []any) { return lateSQL() },
		"shortage":   fixed(`(instr(flags,' exc:shortage ')>0 OR instr(flags,' short ')>0)`),
		"credit":     fixed(`instr(flags,' exc:credit ')>0`),
		"hold":       fixed(`instr(flags,' exc:hold ')>0`),
		"to-invoice": fixed(`(status='fulfilled' AND json_extract(data,'$.financial')='not invoiced')`),
		"promised":   func(Actor) (string, []any) { return promisedSQL(), nil },
		"placed":     fixed(`status NOT IN ('draft','cancelled')`),
		"this-month": func(Actor) (string, []any) { return placedBetween(monthStart(0), monthStart(1)) },
		"last-month": func(Actor) (string, []any) { return placedBetween(monthStart(-1), monthStart(0)) },
	},
	"quotations": {
		"mine-draft": func(a Actor) (string, []any) { return `(owner=? AND status='draft')`, []any{a.ID} },
		"review":     fixed(`status='in review'`),
		"expiring":   func(Actor) (string, []any) { return expiringSQL(7) },
		"lost":       fixed(`status IN (` + lostStates + `)`),
		"waiting":    quotationsWaiting,
		"asked":      fixed(`(status IN ('draft','rejected') AND json_extract(data,'$.changeRequest') IS NOT NULL)`),
	},
	"purchases": {
		"today":    mine(`status IN ('placed','acknowledged','partially received') AND date=?`, onDay(0)),
		"late":     func(Actor) (string, []any) { return lateSQL() },
		"waiting":  awaitingMe("awaiting approval", "manager"),
		"promised": fixed(orderedPurchase),
	},
	"invoices": {"open": fixed(openReceivableSQL)},
	"products": {
		"active": fixed(`status='active'`),
		"below":  fixed(`(status='active' AND ` + productBelowSQL + `)`),
	},
	"shipments": {
		"pick-today": mine(`status IN ('planned','picking') AND date<=?`, onDay(0)),
		"short-week": mine(`instr(flags,' short ')>0 AND date>=?`, func() any { return weekStart(clock().UTC()).Format("2006-01-02") }),
		"failed":     mine(`status='delivery failed'`),
	},
	"work-items": {
		"unscheduled": fixed(backlogSQL),
	},
	"rfqs":     {"open": fixed(`status IN ('open','answered')`)},
	"bookings": {"week": weekFilter},
	"returns": {
		"open": fixed(`status NOT IN ('resolved','rejected')`),
	},
	"memberships": {
		"today": func(Actor) (string, []any) {
			return `EXISTS (SELECT 1 FROM klar_audit k JOIN memberships m ON m.rowid=k.user_id WHERE k.action='auth.login' AND k.at>=? AND m.org=records.org AND m.actor=json_extract(records.data,'$.actor'))`, []any{todayString()}
		},
	},
}

// quickFilter is the `quick` parameter of a kind's list.
func quickFilter(a Actor, kind string) func(*List, []string) error {
	return func(l *List, values []string) error {
		if len(values) != 1 || quickFilters[kind][values[0]] == nil {
			return invalid("quick", say("Unsupported filter value.", "Filterverdien støttes ikke."))
		}
		where, args := quickFilters[kind][values[0]](a)
		l.Where(where, args...)
		return nil
	}
}

// dayFilter compares a day of the record with the parameter.
func dayFilter(expression, operator string) func(*List, []string) error {
	return func(l *List, values []string) error {
		if len(values) != 1 {
			return invalid("date", say("Use one date.", "Bruk én dato."))
		}
		if _, e := time.Parse("2006-01-02", values[0]); e != nil {
			return invalid("date", say("Use a date as YYYY-MM-DD.", "Bruk en dato på formen ÅÅÅÅ-MM-DD."))
		}
		l.Where(expression+operator+"?", values[0])
		return nil
	}
}

// directionFilter is whose invoice it is: `customer` or `supplier`.
func directionFilter(l *List, values []string) error {
	if len(values) != 1 || (values[0] != "customer" && values[0] != "supplier") {
		return invalid("direction", say("Use customer or supplier.", "Bruk customer eller supplier."))
	}
	return flagFilter("flags")(l, []string{"dir:" + values[0]})
}

func monthStart(offset int) string {
	t := clock().UTC()
	return time.Date(t.Year(), t.Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, offset, 0).Format("2006-01-02")
}

// placedDay is the day an order or a purchase was placed; a draft counts from the day it was made.
const placedDay = `substr(coalesce(nullif(json_extract(data,'$.placedAt'),''),created),1,10)`

func placedBetween(from, to string) (string, []any) {
	return `(status NOT IN ('draft','cancelled') AND ` + placedDay + `>=? AND ` + placedDay + `<?)`, []any{from, to}
}

// ---- on time in full ---------------------------------------------------------------------------

// Why an order was not delivered in full by its promised day. A completed order keeps the reason
// it was given when its last delivery arrived (`lateReason`, the flag ` late:<code> `); one that
// is still open is late for its present exception, or just not delivered yet.
var lateReasons = []string{"delay", "shortage", "hold", "credit", "failed", "transport", "open"}

// promisedSQL: an order whose promised day has passed, so that it was on time or not.
func promisedSQL() string {
	return fmt.Sprintf(`(date!='' AND date<'%s' AND status NOT IN ('draft','cancelled'))`, todayString())
}

// lateReasonSQL is the reason code of an order, ” when it was on time in full or is not due yet.
func lateReasonSQL() string {
	pick := func(prefix, otherwise string) string {
		var b strings.Builder
		b.WriteString("CASE")
		for _, code := range lateReasons {
			if code != "open" {
				fmt.Fprintf(&b, " WHEN instr(flags,' %s:%s ')>0 THEN '%s'", prefix, code, code)
			}
		}
		return b.String() + " ELSE '" + otherwise + "' END"
	}
	return `(CASE WHEN NOT ` + promisedSQL() + ` THEN '' WHEN status IN ('fulfilled','closed') THEN ` + pick("late", "") + ` ELSE ` + pick("exc", "open") + ` END)`
}

// lateReasonFilter is the orders list's `reason`: one code, or `any` for every late order.
func lateReasonFilter(l *List, values []string) error {
	if len(values) == 1 && values[0] == "any" {
		l.Where(lateReasonSQL() + `!=''`)
		return nil
	}
	if len(values) != 1 || !contains(lateReasons, values[0]) {
		return invalid("reason", say("Unsupported filter value.", "Filterverdien støttes ikke."))
	}
	l.Where(lateReasonSQL()+`=?`, values[0])
	return nil
}

// lateReasonOf is the code an order gets when its last goods arrive today, ” when that is in time.
func (o Operation) lateReasonOf(order Record) (string, error) {
	promised := ""
	for _, l := range objects(order.Data, "lines") {
		promised = max(promised, day(str(l, "due")))
	}
	if promised = max(promised, day(str(order.Data, "due"))); promised == "" || todayString() <= promised {
		return "", nil
	}
	switch str(order.Data, "exception") {
	case "supplier delay":
		return "delay", nil
	case "shortage":
		return "shortage", nil
	case "hold":
		return "hold", nil
	case "credit":
		return "credit", nil
	case "delivery failed":
		return "failed", nil
	}
	var failed, short int
	e := o.db.QueryRow(`SELECT count(CASE WHEN json_extract(data,'$.failureEvidence') IS NOT NULL THEN 1 END), count(CASE WHEN instr(flags,' short ')>0 THEN 1 END) FROM records WHERE org=? AND kind='shipments' AND parent=?`, order.Org, order.ID).Scan(&failed, &short)
	switch {
	case e != nil:
		return "", e
	case failed > 0:
		return "failed", nil
	case short > 0:
		return "shortage", nil
	}
	return "transport", nil
}
