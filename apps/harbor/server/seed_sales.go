package main

import (
	"fmt"
	"sort"
	"strings"
	"time"
)

// lineNet is quantity x price less the discount (basis points), rounded half away from zero.
func lineNet(quantity, price, discount int64) int64 {
	return roundHalfAway(quantity*price*(10000-discount), 10000)
}

// seasonWeight is the relative order intake of a date: a peak in August to October, a dip in July
// and between Christmas and New Year.
func seasonWeight(t time.Time) int {
	switch {
	case t.Month() >= time.August && t.Month() <= time.October:
		return 14
	case t.Month() == time.July:
		return 4
	case t.Month() == time.December && t.Day() >= 20:
		return 5
	}
	return 10
}

// customerIndex draws a customer for a document. The first thirtieth of the customers (the top 40
// of 1 200 in the full seed, at least three) carry 55 % of the documents; the rest share the other
// 45 %. Index 0 is Beacon Offices, which has its own anchors and is never drawn.
func (g *gen) customerIndex() int {
	n := len(g.customers) - 1
	top := max(3, n/30)
	if top >= n {
		return 1 + g.intn(n)
	}
	if g.chance(55) {
		return 1 + g.intn(top)
	}
	return 1 + top + g.intn(n-top)
}

type orderSpec struct {
	date     time.Time
	customer int
	wh       int
	kind     string // delivered, cancelled, draft
}

type soldLine struct {
	p                         gProduct
	quantity, price, discount int64
	site                      string
	allocations               []Object
	pickedFrom                []Object
	vat                       int64
}

// customerPrice is a product's price for a customer in the currency of its price list.
func (g *gen) customerPrice(c gCustomer, p gProduct) (int64, string) {
	switch {
	case c.eur:
		return (p.price*1_000_000/eurRate(30) + 50) / 100 * 100, "EUR"
	case c.list == "pricelist-public":
		return p.price * 92 / 100 / 100 * 100, "NOK"
	}
	return p.price, "NOK"
}

func (g *gen) sales() {
	g.beaconAnchors()
	size := g.size
	cancelled := size.Orders * 12 / 100
	drafts := size.Draftorder
	delivered := size.Orders - 2 - cancelled - drafts
	var specs []orderSpec
	for len(specs) < delivered+cancelled {
		offset := -(10 + g.intn(720))
		d := g.today.AddDate(0, 0, offset)
		if g.intn(14) >= seasonWeight(d) {
			continue
		}
		kind := "delivered"
		if len(specs) >= delivered {
			kind = "cancelled"
		}
		specs = append(specs, orderSpec{date: workday(d, 0), customer: g.customerIndex(), wh: g.intn(len(g.whs)), kind: kind})
	}
	// Cancelled orders are spread among the delivered ones by date.
	sort.SliceStable(specs, func(a, b int) bool { return specs[a].date.Before(specs[b].date) })
	for i := 0; i < drafts; i++ {
		specs = append(specs, orderSpec{date: workday(g.today, 1+i%20), customer: g.customerIndex(), wh: g.intn(len(g.whs)), kind: "draft"})
	}
	acceptedQuotes := size.Quotations - size.Quotations*22/100
	var quotes []string
	orders, shipments, invoices, payments, waiting, late, partly := 2, 0, 0, 0, 0, 0, 0
	var sold []soldOrder
	for _, spec := range specs {
		if g.err != nil {
			return
		}
		c := g.customers[spec.customer]
		pool := g.pool(spec.wh)
		if len(pool) == 0 {
			continue
		}
		orderDay := spec.date.Format("2006-01-02")
		shipDay := workday(spec.date, 2+g.intn(3)).Format("2006-01-02")
		var lines []soldLine
		currency := "NOK"
		for _, p := range g.pickDistinct(pool, g.between(1, g.size.SaleLines)) {
			quantity := int64(g.between(2, 40))
			if spec.kind == "delivered" {
				quantity = min(quantity, g.available(p.id, shipDay))
				if quantity <= 0 {
					continue
				}
			}
			price, cur := g.customerPrice(c, p)
			currency = cur
			discount := int64(0)
			if g.chance(40) {
				discount = []int64{250, 500, 750, 1000}[g.intn(4)]
			}
			vat := p.vat
			if c.exempt {
				vat = 0
			}
			lines = append(lines, soldLine{p: p, quantity: quantity, price: price, discount: discount, site: fmt.Sprintf("site-%02d", 1+len(lines)%c.sites), vat: vat})
		}
		if len(lines) == 0 {
			continue
		}
		local := fmt.Sprintf("order-%03d", orders)
		orders++
		number := g.number("ORD-", 10001)
		kind, due := spec.kind, workday(spec.date, 5).Format("2006-01-02")
		if kind == "draft" {
			due = workday(spec.date, 6).Format("2006-01-02")
		}
		// Shipments: one, or two for a third of the orders with two lines.
		groups := [][]int{{}}
		for i := range lines {
			groups[0] = append(groups[0], i)
		}
		if len(lines) > 1 && g.chance(30) {
			groups = [][]int{{0}, {}}
			for i := 1; i < len(lines); i++ {
				groups[1] = append(groups[1], i)
			}
		}
		lastDelivery := shipDay
		if kind == "delivered" {
			for gi, group := range groups {
				shipments++
				shipLocal := fmt.Sprintf("shipment-%03d", shipments)
				dispatch := workday(spec.date, 2+gi*3+g.intn(2)).Format("2006-01-02")
				if gi == 0 {
					dispatch = shipDay
				}
				arrive := workday(mustDay(dispatch), 1+g.intn(2)).Format("2006-01-02")
				if arrive > g.date(-1) {
					arrive = g.date(-1)
				}
				if g.chance(7) {
					arrive = workday(mustDay(due), 1+g.intn(3)).Format("2006-01-02")
				}
				arrive = min(arrive, g.date(-1))
				var items []Object
				var quantity int64
				shipLines := []Object{}
				for _, li := range group {
					allocations, taken := g.pick(lines[li].p.id, lines[li].quantity, dispatch, g.id(shipLocal), "sam")
					lines[li].quantity = taken
					lines[li].allocations = allocations
					items = append(items, allocations...)
					quantity += taken
					shipLines = append(shipLines, Object{"line": fmt.Sprintf("line-%d", li+1), "product": lines[li].p.id, "quantity": taken})
				}
				data := Object{"number": g.number("SHP-", 10001), "delivery": fmt.Sprintf("DEL-%d", 10000+shipments), "order": g.id(local), "quantity": quantity, "warehouse": g.whs[spec.wh], "due": due, "deliveredAt": g.at(arrive, 10, 0), "dispatchedAt": g.at(dispatch, 9, 30),
					"lines": shipLines, "allocations": items, "deliveryEvidence": seedEvidence}
				if len(group) == 1 {
					data["product"] = lines[group[0]].p.id
				}
				if len(groups) == 1 {
					// The shipment carries every line of the order, with the quantities the order keeps.
					g.shipLines[g.id(shipLocal)] = shipLines
				}
				g.put(shipLocal, "shipments", data["number"].(string)+" · "+c.name, "delivered", g.id(local), c.id, "", data)
				lastDelivery = max(lastDelivery, arrive)
				shipNumber := data["number"].(string)
				if gi == 0 {
					g.event(dispatch, 7, "alex", "start", g.id(local), "orders", number, "Fulfilment started "+number, "confirmed", "fulfilling")
				}
				g.event(orderDay, 12, "alex", "plan", g.id(shipLocal), "shipments", shipNumber, "Planned "+shipNumber, "", "planned")
				g.event(dispatch, 7, "sam", "pick", g.id(shipLocal), "shipments", shipNumber, "Picking "+shipNumber, "planned", "picking")
				g.event(dispatch, 8, "sam", "pack", g.id(shipLocal), "shipments", shipNumber, "Packed "+shipNumber, "picking", "packed")
				g.event(dispatch, 9, "sam", "dispatch", g.id(shipLocal), "shipments", shipNumber, "Dispatched "+shipNumber, "packed", "dispatched")
				g.event(arrive, 10, "sam", "deliver", g.id(shipLocal), "shipments", shipNumber, "Delivered "+shipNumber, "dispatched", "delivered")
			}
		}
		var total, vatTotal int64
		lineData := []Object{}
		for i, l := range lines {
			net := lineNet(l.quantity, l.price, l.discount)
			total += net
			vatTotal += (net*l.vat + 5000) / 10000
			delivered := int64(0)
			if kind == "delivered" {
				delivered = l.quantity
			}
			lineData = append(lineData, Object{"id": fmt.Sprintf("line-%d", i+1), "product": l.p.id, "site": l.site, "quantity": l.quantity, "price": l.price, "discount": l.discount, "vat": l.vat, "cost": l.p.cost, "delivered": delivered, "due": due})
		}
		status, financial, toInvoice := "draft", "not invoiced", false
		var invoiceID string
		if kind == "cancelled" {
			status = "cancelled"
		}
		if kind == "delivered" {
			status, financial = "fulfilled", "invoiced"
			invoices++
			invoiceID = fmt.Sprintf("invoice-%03d", invoices)
			issued := lastDelivery
			dueDay := workday(mustDay(issued), c.terms).Format("2006-01-02")
			age := int(g.today.Sub(mustDay(issued)).Hours() / 24)
			invoiceStatus, paid := "issued", int64(0)
			gross := total + vatTotal
			switch {
			case age > 60 || partly > 0 && g.chance(70):
				invoiceStatus, paid = "settled", gross
			case partly == 0 || g.chance(33): // every day's seed has one
				partly++
				invoiceStatus, paid = "partially settled", gross/2
			}
			if invoiceStatus == "settled" {
				status, financial = "closed", "settled"
			} else if invoiceStatus == "partially settled" {
				financial = "partially settled"
			}
			if invoiceStatus == "issued" && waiting < g.scaled(24) && dueDay >= g.date(0) {
				// Delivered and still to be invoiced: the work of "Create invoices".
				waiting++
				toInvoice, financial = true, "not invoiced"
			}
			ref := ""
			if !toInvoice {
				ref = g.number("INV-", 30001)
				g.put(invoiceID, "invoices", joined(titleInvoice, ref), invoiceStatus, g.id(local), c.id, "", Object{"reference": ref, "direction": "customer", "order": g.id(local), "total": total, "vat": vatTotal, "gross": gross, "currency": currency, "issued": issued, "due": dueDay, "paid": paid})
			}
			if invoiceStatus == "settled" {
				paidOn := workday(mustDay(dueDay), -g.intn(4)).Format("2006-01-02")
				if paidOn > g.date(-1) {
					paidOn = g.date(-1)
				}
				g.event(paidOn, 12, "priya", "settle", g.id(invoiceID), "invoices", ref, "Settled "+ref, "issued", "settled")
				g.event(paidOn, 13, "system", "close", g.id(local), "orders", number, "Closed "+number, "fulfilled", "closed")
				if paidOn >= g.date(-90) {
					payments++
					g.put(fmt.Sprintf("payment-%03d", payments), "payments", joined(titleSettlement, titleInvoice+" "+ref), "posted", g.id(invoiceID), c.id, "", Object{"amount": gross, "currency": currency, "paidAt": g.at(paidOn, 12, 0), "reason": "Bank transfer"})
				}
			}
			g.event(lastDelivery, 15, "alex", "fulfil", g.id(local), "orders", number, "Fulfilled "+number, "fulfilling", "fulfilled")
			if !toInvoice {
				g.event(issued, 11, "priya", "issue", g.id(invoiceID), "invoices", ref, "Issued "+ref, "draft", "issued")
			}
			if invoiceStatus == "partially settled" {
				paidOn := max(issued, g.date(-1-g.intn(10)))
				g.event(paidOn, 12, "priya", "settle", g.id(invoiceID), "invoices", ref, "Part payment on "+ref, "issued", "partially settled")
				payments++
				g.put(fmt.Sprintf("payment-%03d", payments), "payments", joined(titleSettlement, titleInvoice+" "+ref), "posted", g.id(invoiceID), c.id, "", Object{"amount": paid, "currency": currency, "paidAt": g.at(paidOn, 12, 0), "reason": "Bank transfer, first part"})
			}
		}
		data := Object{"number": number, "lines": lineData, "currency": currency, "total": total, "due": due, "warehouse": g.whs[spec.wh], "financial": financial, "exception": "none", "owner": c.manager, "placedAt": g.at(orderDay, 10, 0)}
		if kind == "delivered" && lastDelivery > due {
			late++
			data["lateReason"] = []string{"transport", "delay", "shortage", "transport", "failed", "delay"}[late%6]
		}
		if kind == "delivered" && !toInvoice && len(sold) < acceptedQuotes {
			quote := fmt.Sprintf("quotation-%03d", len(sold)+1)
			quotes = append(quotes, quote)
			data["quotation"], data["quotationRevision"] = g.id(quote), 1
		}
		g.put(local, "orders", number+" · "+c.name, status, "", c.id, "", data)
		g.event(orderDay, 10, c.manager, "confirm", g.id(local), "orders", number, "Confirmed "+number, "draft", "confirmed")
		if kind == "delivered" && !toInvoice {
			sold = append(sold, soldOrder{id: g.id(local), customer: c.id, lines: lineData, invoice: g.id(invoiceID), invoiceTotal: total, date: orderDay, currency: currency})
		}
	}
	// Accepted quotations behind the first orders, lost ones for the rest, requests behind both.
	requests := 0
	request := func(customer gCustomer, lines []Object, day string, quote string) string {
		if requests >= g.size.Requests-1 {
			return ""
		}
		requests++
		local := fmt.Sprintf("request-%03d", requests)
		number := fmt.Sprintf("REQ-%d", 2000+requests)
		first := lines[0]
		g.put(local, "requests", number+" · "+customer.name, "quoted", "", customer.id, "", Object{"number": number, "product": str(first, "product"), "quantity": num(first, "quantity"), "price": num(first, "price"), "discount": num(first, "discount"), "currency": "NOK", "due": g.at(day, 0, 0)[:10], "quotation": g.id(quote), "owner": customer.manager,
			"notes": "Quote for the delivery to our locations."})
		return g.id(local)
	}
	for i, quote := range quotes {
		o := sold[i]
		c := g.customerByID(o.customer)
		date := workday(mustDay(o.date), -6).Format("2006-01-02")
		linesCopy := []Object{}
		for _, l := range o.lines {
			cl := clone(l)
			cl["delivered"] = 0
			linesCopy = append(linesCopy, cl)
		}
		req := request(c, linesCopy, date, quote)
		number := g.number("QUO-", 20001)
		g.put(quote, "quotations", number+" · "+c.name, "accepted", req, c.id, "", Object{"number": number, "lines": linesCopy, "total": o.invoiceTotal, "currency": o.currency, "validUntil": workday(mustDay(date), 20).Format("2006-01-02"), "preparer": c.manager, "submittedBy": c.manager, "approvedBy": "noor", "approvedRevision": 1, "approvedTotal": o.invoiceTotal,
			"sentAt": g.at(date, 14, 0), "acceptedBy": "riley", "acceptedAt": g.at(o.date, 9, 0), "order": o.id, "request": req})
		g.quotationEvents(g.id(quote), number, c.manager, date, "accepted", o.date)
	}
	lostStatuses := []string{"rejected", "declined", "expired"}
	for i := 0; i < size.Quotations-len(quotes) && g.err == nil; i++ {
		c := g.customers[g.customerIndex()]
		pool := g.pool(g.intn(len(g.whs)))
		if len(pool) == 0 {
			continue
		}
		p := pool[g.intn(len(pool))]
		price, _ := g.customerPrice(c, p)
		quantity := int64(g.between(5, 60))
		line := Object{"id": "line-1", "product": p.id, "site": "site-01", "quantity": quantity, "price": price, "discount": int64(0), "vat": p.vat, "cost": p.cost, "delivered": 0}
		date := workday(g.today, -15-g.intn(300)).Format("2006-01-02")
		status := lostStatuses[i%3]
		quote := fmt.Sprintf("quotation-lost-%03d", i)
		req := request(c, []Object{line}, date, quote)
		number := g.number("QUO-", 20001)
		data := Object{"number": number, "lines": []Object{line}, "total": lineNet(quantity, price, 0), "currency": "NOK", "validUntil": workday(mustDay(date), 20).Format("2006-01-02"), "preparer": c.manager, "request": req, "lostReason": lostReasons[i%len(lostReasons)]}
		if status == "rejected" {
			data["reviewReason"] = "The price needs another review."
		}
		g.put(quote, "quotations", number+" · "+c.name, status, req, c.id, "", data)
		g.quotationEvents(g.id(quote), number, c.manager, date, status, workday(mustDay(date), 5+g.intn(10)).Format("2006-01-02"))
	}
	g.afterSales(sold)
}

// quotationEvents remembers the path of a quotation prepared on a day: submitted, then approved
// and sent the same day (or rejected in review), then the outcome on the day it was decided.
func (g *gen) quotationEvents(id, number, preparer, day, outcome, decided string) {
	g.event(day, 9, preparer, "submit", id, "quotations", number, "Submitted "+number, "draft", "in review")
	if outcome == "rejected" {
		g.event(day, 11, "noor", "reject", id, "quotations", number, "Rejected "+number, "in review", "rejected")
		return
	}
	g.event(day, 11, "noor", "approve", id, "quotations", number, "Approved "+number, "in review", "approved")
	g.event(day, 14, preparer, "send", id, "quotations", number, "Sent "+number, "approved", "sent")
	actor := map[string]string{"accepted": "riley", "declined": preparer, "expired": "system"}[outcome]
	action := map[string]string{"accepted": "accept", "declined": "decline", "expired": "expire"}[outcome]
	g.event(decided, 9, actor, action, id, "quotations", number, strings.ToUpper(outcome[:1])+outcome[1:]+" "+number, "sent", outcome)
}

func mustDay(s string) time.Time {
	t, _ := time.Parse("2006-01-02", s)
	return t
}

func (g *gen) customerByID(id string) gCustomer {
	for _, c := range g.customers {
		if c.id == id {
			return c
		}
	}
	return g.customers[0]
}

// beaconAnchors writes what the tests and the demo start from: the twelve-location request and the
// two draft orders of Beacon Offices.
func (g *gen) beaconAnchors() {
	beacon := g.id("customer-beacon")
	g.put("request-beacon", "requests", "REQ-1042 · Twelve locations", "received", "", beacon, "", Object{"customer": beacon, "product": g.id("product-dock"), "quantity": 120, "price": 200000, "discount": 500, "currency": "NOK", "due": g.wd(13), "pinned": true, "owner": "morgan",
		"notes": "Please supply 120 Dock Pro kits to our twelve locations, ten per location. Installation is required. The location 12 contact needs clarification. Substitutes require explicit customer acceptance."})
	for i := 0; i < 2; i++ {
		lines := []Object{}
		for j := 0; j < 6; j++ {
			lines = append(lines, Object{"id": fmt.Sprintf("line-%d", j), "product": g.id("product-dock"), "site": fmt.Sprintf("site-%02d", j+1), "quantity": 2, "price": 200000, "discount": 0, "delivered": 0, "due": g.wd(10)})
		}
		number := g.number("ORD-", 10001)
		g.put(fmt.Sprintf("order-%03d", i), "orders", number+" · Regional equipment", "draft", "", beacon, "", Object{"number": number, "lines": lines, "currency": "NOK", "total": 2400000, "due": g.wd(10), "warehouse": g.whs[0], "financial": "not invoiced", "exception": "none", "owner": "morgan"})
	}
}

// soldOrder is a delivered order as the later steps (quotations, returns, credits) need it.
type soldOrder struct {
	id, customer, currency string
	lines                  []Object
	invoice                string
	invoiceTotal           int64
	date                   string
}
