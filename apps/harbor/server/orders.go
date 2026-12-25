package main

import (
	"database/sql"
	"errors"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"time"
)

// Signature A (plan section 5 A): availability that is counted once across the lines of a
// document and across other open orders. The database part reads one grouped query per table;
// `allocate` is the pure rule and is what the tests pin down.

// supplyEvent is quantity that arrives on a date: an open purchase line or a transfer on its way.
type supplyEvent struct {
	Product, Warehouse, Date, Purchase string
	Quantity                           int64
}

// demandLine is a line that asks for stock: this document's own (Own) or another open order's
// unreserved remainder.
type demandLine struct {
	ID, Product, Warehouse, Due string
	Position                    int
	Quantity, Reserved          int64
	Own                         bool
}

type incomingPart struct {
	Quantity int64  `json:"quantity"`
	Date     string `json:"date"`
	Purchase string `json:"purchase"`
}

type lineAvailability struct {
	Line     string         `json:"line"`
	Reserved int64          `json:"reserved"`
	InStock  int64          `json:"inStock"`
	Incoming []incomingPart `json:"incoming"`
	Transfer string         `json:"transfer"`
	Short    int64          `json:"short"`
	Earliest string         `json:"earliest"`
}

type pairKey struct{ product, warehouse string }

// allocate runs the rule: per (product, warehouse) the demand in due order (an earlier promise
// wins; another order before this document on the same day), each line taking free stock first,
// then incoming supply dated on or before its due date. `free` is on hand - held - reserved.
// `fallback` gives the earliest date when no later supply covers a shortage.
func allocate(lines []demandLine, free map[pairKey]int64, events []supplyEvent, fallback func(product string) string) map[string]lineAvailability {
	left := map[pairKey]int64{}
	for k, v := range free {
		left[k] = max(0, v)
	}
	sort.SliceStable(events, func(i, j int) bool { return events[i].Date < events[j].Date })
	remaining := make([]int64, len(events))
	for i, ev := range events {
		remaining[i] = ev.Quantity
	}
	sort.SliceStable(lines, func(i, j int) bool {
		a, b := lines[i], lines[j]
		if a.Product != b.Product {
			return a.Product < b.Product
		}
		if a.Warehouse != b.Warehouse {
			return a.Warehouse < b.Warehouse
		}
		if a.Due != b.Due {
			return a.Due < b.Due
		}
		if a.Own != b.Own {
			return !a.Own
		}
		return a.Position < b.Position
	})
	out := map[string]lineAvailability{}
	for _, l := range lines {
		k := pairKey{l.Product, l.Warehouse}
		need := max(0, l.Quantity-l.Reserved)
		take := min(need, left[k])
		left[k] -= take
		need -= take
		parts := []incomingPart{}
		for i, ev := range events {
			if need == 0 || ev.Date > l.Due {
				break
			}
			if ev.Product != l.Product || ev.Warehouse != l.Warehouse || remaining[i] == 0 {
				continue
			}
			got := min(need, remaining[i])
			remaining[i] -= got
			need -= got
			parts = append(parts, incomingPart{got, ev.Date, ev.Purchase})
		}
		if !l.Own {
			continue
		}
		a := lineAvailability{Line: l.ID, Reserved: l.Reserved, InStock: l.Reserved + take, Incoming: parts, Short: need}
		if need > 0 {
			var later int64
			for i, ev := range events {
				if ev.Product == l.Product && ev.Warehouse == l.Warehouse && ev.Date > l.Due && remaining[i] > 0 {
					later += remaining[i]
					if later >= need {
						a.Earliest = ev.Date
						break
					}
				}
			}
			if a.Earliest == "" && fallback != nil {
				a.Earliest = fallback(l.Product)
			}
		}
		out[l.ID] = a
	}
	return out
}

// availabilityOf reads what `allocate` needs for one document's lines and answers per line.
func availabilityOf(db DB, org, document string, own []demandLine, today time.Time) (map[string]lineAvailability, error) {
	products := map[string]bool{}
	for _, l := range own {
		products[l.Product] = true
	}
	if len(products) == 0 {
		return map[string]lineAvailability{}, nil
	}
	in, args := inList(products)
	free := map[pairKey]int64{}
	byProduct := map[string]map[string]int64{}
	rows, e := db.Query(`SELECT product, warehouse, on_hand-held-reserved FROM stock_levels WHERE org=? AND product IN (`+in+`)`, append([]any{org}, args...)...)
	if e != nil {
		return nil, e
	}
	for rows.Next() {
		var p, w string
		var q int64
		if e = rows.Scan(&p, &w, &q); e != nil {
			rows.Close()
			return nil, e
		}
		free[pairKey{p, w}] = q
		if byProduct[p] == nil {
			byProduct[p] = map[string]int64{}
		}
		byProduct[p][w] = q
	}
	rows.Close()
	var events []supplyEvent
	rows, e = db.Query(`SELECT pl.product, COALESCE(p.warehouse,''), pl.due, pl.purchase_id, pl.quantity-pl.received FROM purchase_lines pl JOIN records p ON p.id=pl.purchase_id
		WHERE pl.org=? AND pl.product IN (`+in+`) AND pl.quantity>pl.received AND p.status IN ('approved','placed','acknowledged','delayed','partially received')
		UNION ALL SELECT product, warehouse, date, id, json_extract(data,'$.quantity') FROM records WHERE org=? AND kind='transfers' AND status='in transit' AND product IN (`+in+`)`, append(append([]any{org}, args...), append([]any{org}, args...)...)...)
	if e != nil {
		return nil, e
	}
	for rows.Next() {
		var ev supplyEvent
		if e = rows.Scan(&ev.Product, &ev.Warehouse, &ev.Date, &ev.Purchase, &ev.Quantity); e != nil {
			rows.Close()
			return nil, e
		}
		events = append(events, ev)
	}
	rows.Close()
	lines := append([]demandLine{}, own...)
	rows, e = db.Query(`SELECT ol.order_id||'/'||ol.line, ol.product, COALESCE(o.warehouse,''), ol.due, ol.quantity-ol.delivered, ol.reserved FROM order_lines ol JOIN records o ON o.id=ol.order_id
		WHERE ol.org=? AND ol.order_id!=? AND ol.product IN (`+in+`) AND o.status IN ('confirmed','fulfilling','on hold') AND ol.quantity-ol.delivered-ol.reserved>0`, append([]any{org, document}, args...)...)
	if e != nil {
		return nil, e
	}
	for rows.Next() {
		var d demandLine
		if e = rows.Scan(&d.ID, &d.Product, &d.Warehouse, &d.Due, &d.Quantity, &d.Reserved); e != nil {
			rows.Close()
			return nil, e
		}
		lines = append(lines, d)
	}
	rows.Close()
	out := allocate(lines, free, events, func(string) string { return workday(today, 10).Format("2006-01-02") })
	// Transfer advice: another warehouse whose free stock covers the shortage in time.
	transit := map[[2]string]int{}
	rows, e = db.Query(`SELECT from_warehouse, to_warehouse, transit_days FROM lanes WHERE org=?`, org)
	if e != nil {
		return nil, e
	}
	for rows.Next() {
		var f, t string
		var d int
		if e = rows.Scan(&f, &t, &d); e != nil {
			rows.Close()
			return nil, e
		}
		transit[[2]string{f, t}] = d
	}
	rows.Close()
	for _, l := range own {
		a := out[l.ID]
		if a.Short == 0 {
			continue
		}
		for w, q := range byProduct[l.Product] {
			days, ok := transit[[2]string{w, l.Warehouse}]
			if w == l.Warehouse || q < a.Short || !ok || workday(today, days).Format("2006-01-02") > l.Due {
				continue
			}
			if a.Transfer == "" || w < a.Transfer {
				a.Transfer = w
			}
		}
		out[l.ID] = a
	}
	return out, nil
}

func inList(set map[string]bool) (string, []any) {
	keys := make([]string, 0, len(set))
	for k := range set {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	args := make([]any, len(keys))
	for i, k := range keys {
		args[i] = k
	}
	return strings.TrimSuffix(strings.Repeat("?,", len(keys)), ","), args
}

// orderLineView is one line of the order workspace.
type orderLineView struct {
	ID           string           `json:"id"`
	Position     int              `json:"position"`
	Product      string           `json:"product"`
	ProductTitle string           `json:"productTitle"`
	Site         string           `json:"site"`
	Quantity     int64            `json:"quantity"`
	Reserved     int64            `json:"reserved"`
	Delivered    int64            `json:"delivered"`
	Net          int64            `json:"net"`
	Vat          int64            `json:"vat"`
	Cost         int64            `json:"cost"`
	CurrentCost  int64            `json:"currentCost"`
	Due          string           `json:"due"`
	LateQuantity int64            `json:"lateQuantity"` // units the customer accepted on RevisedDue instead
	RevisedDue   string           `json:"revisedDue"`
	SiteName     string           `json:"siteName"`
	Availability lineAvailability `json:"availability"`
}

// orderView is the typed block of the order workspace (screen 9).
func orderView(db DB, org string, r Record, today time.Time) (Object, error) {
	warehouse := str(r.Data, "warehouse")
	rows, e := db.Query(`SELECT ol.line, ol.position, ol.product, COALESCE(p.title,ol.product), ol.site, ol.quantity, ol.reserved, ol.delivered, ol.net, ol.vat_bp, ol.cost,
		COALESCE(json_extract(p.data,'$.cost'),ol.cost), ol.due FROM order_lines ol LEFT JOIN records p ON p.id=ol.product WHERE +ol.org=? AND ol.order_id=? ORDER BY ol.position`, org, r.ID)
	if e != nil {
		return nil, e
	}
	lines := []orderLineView{}
	for rows.Next() {
		var l orderLineView
		if e = rows.Scan(&l.ID, &l.Position, &l.Product, &l.ProductTitle, &l.Site, &l.Quantity, &l.Reserved, &l.Delivered, &l.Net, &l.Vat, &l.Cost, &l.CurrentCost, &l.Due); e != nil {
			rows.Close()
			return nil, e
		}
		if l.Cost == 0 {
			// The cost was not noted when the line was made (requests quoted before the line kept it).
			l.Cost = l.CurrentCost
		}
		lines = append(lines, l)
	}
	rows.Close()
	stored := map[string]Object{}
	for _, l := range objects(r.Data, "lines") {
		stored[str(l, "id")] = l
	}
	names := map[string]string{}
	for i := range lines {
		l := &lines[i]
		if _, known := names[l.Site]; !known {
			names[l.Site] = siteName(db, org, r.Customer, l.Site)
		}
		l.SiteName = names[l.Site]
		l.LateQuantity, l.RevisedDue = lateUnits(stored[l.ID])
	}
	own := []demandLine{}
	for _, l := range lines {
		if r.Status == "cancelled" || r.Status == "closed" {
			break // nothing more is delivered, so nothing is missing
		}
		own = append(own, demandLine{ID: l.ID, Product: l.Product, Warehouse: warehouse, Due: l.Due, Position: l.Position, Quantity: l.Quantity - l.Delivered, Reserved: l.Reserved, Own: true})
	}
	avail, e := availabilityOf(db, org, r.ID, own, today)
	if e != nil {
		return nil, e
	}
	var net, vat, quotedCost, currentCost, reserved, short int64
	for i := range lines {
		l := &lines[i]
		l.Availability = avail[l.ID]
		if l.Availability.Incoming == nil {
			l.Availability.Incoming = []incomingPart{}
		}
		net += l.Net
		vat += (l.Net*l.Vat + 5000) / 10000
		quotedCost += l.Cost * l.Quantity
		currentCost += l.CurrentCost * l.Quantity
		reserved += l.Reserved
		short += l.Availability.Short
	}
	chain := Object{"quotation": 0, "purchases": 0, "shipments": 0, "invoices": 0}
	if r.Parent != "" {
		chain["quotation"] = 1
	}
	kinds, e := db.Query(`SELECT kind, count(*) FROM records WHERE org=? AND parent=? AND kind IN ('purchases','shipments','invoices') GROUP BY kind`, org, r.ID)
	if e != nil {
		return nil, e
	}
	for kinds.Next() {
		var k string
		var n int
		if e = kinds.Scan(&k, &n); e != nil {
			kinds.Close()
			return nil, e
		}
		chain[k] = n
	}
	kinds.Close()
	documents, e := recordsWhere(db, `org=? AND (parent=? OR id=?) AND kind IN ('quotations','purchases','shipments','invoices') ORDER BY kind, id`, org, r.ID, r.Parent)
	if e != nil {
		return nil, e
	}
	edit, e := orderEdit(db, org, r, avail, today)
	if e != nil {
		return nil, e
	}
	docs := []Object{}
	for _, d := range documents {
		docs = append(docs, Object{"id": d.ID, "kind": d.Kind, "title": d.Title, "status": d.Status})
	}
	return Object{
		"lines": lines, "chain": chain, "documents": docs, "reserved": reserved, "short": short,
		"fulfilment": r.Status, "financial": str(r.Data, "financial"), "exception": exceptionOf(r.Status, str(r.Data, "exception")),
		"warehouse": warehouse, "currency": firstNonEmpty(str(r.Data, "currency"), "NOK"),
		"net": net, "vat": vat, "gross": net + vat, "quotedCost": quotedCost, "currentCost": currentCost, "edit": edit,
	}, nil
}

// shortageWarehouse is where the goods an order is short of are to arrive: the order's own warehouse,
// else the one that holds the most for it, else the home warehouse. Without one the purchase never
// reaches a receiving desk.
func (o Operation) shortageWarehouse(order Record) (string, error) {
	if w := str(order.Data, "warehouse"); w != "" {
		return w, nil
	}
	var id string
	e := o.db.QueryRow(`SELECT b.warehouse FROM reservations r JOIN records b ON b.id=r.batch WHERE r.org=? AND r.order_id=? AND b.warehouse!='' GROUP BY b.warehouse ORDER BY sum(r.quantity) DESC, b.warehouse LIMIT 1`, order.Org, order.ID).Scan(&id)
	if errors.Is(e, sql.ErrNoRows) {
		return o.homeWarehouse(order, nil)
	}
	return id, e
}

func firstNonEmpty(values ...string) string {
	for _, v := range values {
		if v != "" {
			return v
		}
	}
	return ""
}

// exceptionOf is what stands in the way of an order, on its page and in the list; nothing does once it is
// cancelled.
func exceptionOf(status, stored string) string {
	if status == "cancelled" {
		return "none"
	}
	return firstNonEmpty(stored, "none")
}

// orderRow is an Orders list row with what puts the order at risk (screen 2): the units no
// reservation or delivery covers within riskHorizon days, the first day they are due, and whether
// the promised day has passed.
type orderRow struct {
	Row
	Short   int64  `json:"short"`
	ShortBy string `json:"shortBy"`
	Late    bool   `json:"late"`
	// Financial is the order's own word: not invoiced, invoiced, partially settled, settled or credited.
	Financial string `json:"financial"`
	Exception string `json:"exception"`
}

func orderRows(db DB, page any) (any, error) {
	items, ok := page.([]any)
	if !ok {
		return page, nil
	}
	out := make([]any, 0, len(items))
	for _, item := range items {
		row := orderRow{Row: item.(Row)}
		if e := db.QueryRow(`SELECT coalesce(json_extract(data,'$.financial'),''),coalesce(json_extract(data,'$.exception'),'') FROM records WHERE id=?`, row.ID).Scan(&row.Financial, &row.Exception); e != nil {
			return nil, e
		}
		row.Financial = firstNonEmpty(row.Financial, "not invoiced")
		row.Exception = exceptionOf(row.Status, row.Exception)
		if contains([]string{"confirmed", "fulfilling", "on hold"}, row.Status) {
			row.Late = row.Date != "" && row.Date < todayString()
			if e := db.QueryRow(`SELECT coalesce(sum(quantity-delivered-reserved),0), coalesce(min(due),'') FROM order_lines WHERE order_id=? AND reserved+delivered<quantity AND due<=?`, row.ID, dayFrom(riskHorizon)).Scan(&row.Short, &row.ShortBy); e != nil {
				return nil, e
			}
		}
		out = append(out, row)
	}
	return out, nil
}

// availabilityRoute answers `GET P/availability?product=&warehouse=&quantity=&date=&document=`:
// rule A for one more line of a document (the add-product row).
func availabilityRoute(db DB, v url.Values, org string) (any, error) {
	quantity, e := strconv.ParseInt(v.Get("quantity"), 10, 64)
	if e != nil || quantity <= 0 {
		return nil, invalid("quantity", say("Use a whole number above zero.", "Bruk et helt tall over null."))
	}
	if v.Get("product") == "" || v.Get("warehouse") == "" {
		return nil, invalid("product", say("Name a product and a warehouse.", "Oppgi et produkt og et lager."))
	}
	if _, e = time.Parse("2006-01-02", v.Get("date")); e != nil {
		return nil, invalid("date", say("Use a date as YYYY-MM-DD.", "Bruk en dato på formen ÅÅÅÅ-MM-DD."))
	}
	line := demandLine{ID: "new", Product: v.Get("product"), Warehouse: v.Get("warehouse"), Due: v.Get("date"), Quantity: quantity, Own: true}
	out, e := availabilityOf(db, org, v.Get("document"), []demandLine{line}, clock())
	if e != nil {
		return nil, e
	}
	return out["new"], nil
}
