package main

import (
	"fmt"
)

// The open pipeline (SPEC section 3, "Open pipeline written in mid-states"): quotations in review
// and sent, open orders with reservations and exceptions, purchases awaiting approval or placed,
// supplier invoices to match, open returns and unscheduled installations. Nothing here moves stock:
// a reservation only claims what the ledger already holds. The counts are the full-size numbers of
// the plan; the small seed uses a twelfth of them (at least one of each, so every queue has work).

// scaled turns a full-size count into the count of this seed's size.
func (g *gen) scaled(n int) int {
	if g.size.Name == "full" {
		return n
	}
	return max(1, n/12)
}

// freeOf is what the available batches of a product hold on a day, beyond what is reserved.
func (g *gen) freeOf(reserved map[string]int64, product string) int64 {
	var total int64
	for _, b := range g.batches[product] {
		if b.date <= g.date(0) {
			total += b.remaining - reserved[b.id]
		}
	}
	return total
}

// reserveFor claims up to quantity units for an order, oldest batch first, and returns the claims.
func (g *gen) reserveFor(reserved map[string]int64, product string, quantity int64) []Object {
	var out []Object
	for _, b := range g.batches[product] {
		if quantity == 0 {
			break
		}
		free := b.remaining - reserved[b.id]
		if b.date > g.date(0) || free <= 0 {
			continue
		}
		take := min(free, quantity)
		reserved[b.id] += take
		quantity -= take
		out = append(out, Object{"batch": b.id, "quantity": take})
	}
	return out
}

// pipeline writes the open pipeline after the history (it reads the batches the history left).
func (g *gen) pipeline() {
	g.flagshipRequests()
	g.edgeCases()
	g.openQuotations()
	g.openOrders()
	g.openPurchases()
	g.supplierInvoicesToMatch()
	g.openReturns()
	g.unscheduledInstallations()
}

// flagshipRequests adds the two flagship-shaped requests next to Beacon Offices' own: Fjordbyen
// kommune (60 sit-stand desks, six schools) and Nordlys Eiendom AS (90 task chairs, nine sites).
func (g *gen) flagshipRequests() {
	find := func(word string) gProduct {
		for i, p := range g.products {
			if i > 0 && p.sellable && !p.discontinued && containsFold(p.title, word) {
				return p
			}
		}
		return g.products[1]
	}
	specs := []struct {
		local, name, word, kind string
		sites                   int
		quantity                int64
		manager                 string
		public                  bool
	}{
		{"fjordbyen", "Fjordbyen kommune", "sit-stand desk", "schools", 6, 60, "noor", true},
		{"nordlys", "Nordlys Eiendom AS", "task chair", "locations", 9, 90, "morgan", false},
	}
	for i, s := range specs {
		p := find(s.word)
		id := g.id("customer-" + s.local)
		list, segment := "pricelist-standard", "private"
		if s.public {
			list, segment = "pricelist-public", "public"
		}
		sites := []Object{}
		for k := 1; k <= s.sites; k++ {
			sites = append(sites, Object{"id": fmt.Sprintf("site-%02d", k), "name": fmt.Sprintf("%s %d", s.kind, k), "contact": contactNames[(i+k)%len(contactNames)], "access": "Weekdays 09:00–16:00", "accessDays": []int{1, 2, 3, 4, 5}, "accessFrom": 540, "accessTo": 960, "quantity": s.quantity / int64(s.sites)})
		}
		c := gCustomer{id: id, name: s.name, list: list, sites: s.sites, terms: 30, manager: s.manager}
		g.customers = append(g.customers, c)
		g.put("customer-"+s.local, "customers", s.name, "active", "", id, "", Object{"number": fmt.Sprintf("C-%d", 10401+len(g.customers)), "email": s.local + "@example.invalid", "sites": sites, "creditLimit": int64(150_000_000), "segment": segment, "currency": "NOK", "accountManager": s.manager,
			"paymentTerms": 30, "priceList": g.id(list), "orgNumber": orgNumberFor(7000 + i + g.oi*5000), "warehouse": g.whs[p.home],
			"address": Object{"street": streetNames[i] + " 1", "postcode": "0150", "city": cityNames[i]}, "notes": "Flagship customer of the demo."})
		price, _ := g.customerPrice(c, p)
		number := fmt.Sprintf("REQ-%d", 1043+i)
		g.put("request-"+s.local, "requests", number+" · "+s.name, "received", "", id, "", Object{"customer": id, "number": number, "product": p.id, "quantity": s.quantity, "price": price, "discount": int64(0), "currency": "NOK", "due": g.wd(15 + i), "pinned": true, "owner": s.manager,
			"notes": fmt.Sprintf("Please supply %d units to our %d %s. Installation is required.", s.quantity, s.sites, s.kind)})
	}
}

func containsFold(s, sub string) bool {
	return len(sub) > 0 && indexFold(s, sub) >= 0
}

func indexFold(s, sub string) int {
	lower := func(b byte) byte {
		if b >= 'A' && b <= 'Z' {
			return b + 32
		}
		return b
	}
	for i := 0; i+len(sub) <= len(s); i++ {
		ok := true
		for j := 0; j < len(sub); j++ {
			if lower(s[i+j]) != lower(sub[j]) {
				ok = false
				break
			}
		}
		if ok {
			return i
		}
	}
	return -1
}

// openQuotations writes the quotations in review (waiting for a commercial or manager seat) and
// the ones sent to the customer, some about to expire.
func (g *gen) openQuotations() {
	review, sent := g.scaled(40), g.scaled(30)
	for i := 0; i < review+sent && g.err == nil; i++ {
		c := g.customers[g.customerIndex()]
		pool := g.pool(g.intn(len(g.whs)))
		if len(pool) == 0 {
			continue
		}
		lines := []Object{}
		var total int64
		for k, p := range g.pickDistinct(pool, g.between(1, 3)) {
			price, _ := g.customerPrice(c, p)
			quantity := int64(g.between(5, 60))
			total += lineNet(quantity, price, 0)
			lines = append(lines, Object{"id": fmt.Sprintf("line-%d", k+1), "product": p.id, "site": "site-01", "quantity": quantity, "price": price, "discount": int64(0), "vat": p.vat, "cost": p.cost, "delivered": 0})
		}
		// An offer in review has somebody who can approve it, as submitting one demands: a salesperson
		// prepared it, and its total is within the limit of the commercial seat.
		preparer := c.manager
		if i < review {
			if preparer != "kai" {
				preparer = "morgan"
			}
			for total > 70_000_000 {
				total = 0
				for _, l := range lines {
					l["quantity"] = max(1, num(l, "quantity")/2)
					total += lineNet(num(l, "quantity"), num(l, "price"), 0)
				}
			}
		}
		number := g.number("QUO-", 20001)
		local := fmt.Sprintf("quotation-open-%03d", i)
		data := Object{"number": number, "lines": lines, "total": total, "currency": "NOK", "preparer": preparer, "submittedBy": preparer}
		status := "in review"
		if i < review {
			data["validUntil"] = g.wd(10 + g.intn(15))
			data["needs"] = []string{"commercial", "manager"}[i%2]
			if total > 60_000_000 {
				data["needs"] = "manager"
			}
		} else {
			status = "sent"
			data["approvedBy"], data["approvedRevision"], data["approvedTotal"] = "noor", 1, total
			data["sentAt"] = g.at(g.wd(-1-i%6), 14, 0)
			data["validUntil"] = g.date(1 + i%14) // a third of them expire within a week
		}
		g.put(local, "quotations", number+" · "+c.name, status, "", c.id, "", data)
		g.event(g.wd(-1-i%5), 11, preparer, "submit", g.id(local), "quotations", number, "Submitted "+number, "draft", status)
	}
}

// openOrders writes the confirmed and fulfilling orders with their reservations: shortages (the
// reservation is smaller than the line), late ones, quality holds and credit holds.
func (g *gen) openOrders() {
	total := g.scaled(180)
	shortage, late, quality, credit := g.scaled(25), g.scaled(9), g.scaled(6), g.scaled(4)
	reserved := map[string]int64{}
	made, planned, weekTarget, desk := 0, 0, 5*g.scaled(35), 0
	for i := 0; made < total && i < total*3 && g.err == nil; i++ {
		kind := "normal"
		switch {
		case made < shortage:
			kind = "shortage"
		case made < shortage+late:
			kind = "late"
		case made < shortage+late+quality:
			kind = "quality"
		case made < shortage+late+quality+credit:
			kind = "credit"
		}
		wh := g.intn(len(g.whs))
		if delivers := kind == "late" || kind == "normal"; delivers && desk < 6 {
			// The first six with deliveries leave from Oslo, Drammen (Sam's) and Bergen (Ingrid's): on some
			// days the few orders of the small seed all came from others, and their boards were empty.
			wh = []int{0, 3, 1}[desk%3]
		}
		pool := g.pool(wh)
		c := g.customers[g.customerIndex()]
		if len(pool) == 0 {
			continue
		}
		local := fmt.Sprintf("order-open-%03d", made)
		due := g.wd(g.intn(5))
		if kind == "late" {
			due = g.wd(-1 - g.intn(5))
		}
		type claim struct {
			p              gProduct
			quantity, give int64
			price          int64
		}
		var claims []claim
		products := g.between(1, 3)
		if kind == "shortage" && made < 2 {
			products = 1 // what is missing can be bought for an order of one product; two of them on any day
		}
		for _, p := range g.pickDistinct(pool, products) {
			free := g.freeOf(reserved, p.id)
			quantity := int64(g.between(2, 12))
			give := min(quantity, free)
			if kind == "shortage" && len(claims) == 0 {
				quantity, give = free+int64(g.between(3, 10)), free
			} else if give <= 0 {
				continue
			}
			price, _ := g.customerPrice(c, p)
			claims = append(claims, claim{p, quantity, give, price})
		}
		if len(claims) == 0 {
			continue
		}
		made++
		lines := []Object{}
		var sum int64
		var reservations []Object
		for k, cl := range claims {
			for _, r := range g.reserveFor(reserved, cl.p.id, cl.give) {
				r["line"] = fmt.Sprintf("line-%d", k+1)
				reservations = append(reservations, r)
			}
			net := lineNet(cl.quantity, cl.price, 0)
			sum += net
			lines = append(lines, Object{"id": fmt.Sprintf("line-%d", k+1), "product": cl.p.id, "site": fmt.Sprintf("site-%02d", 1+k%c.sites), "quantity": cl.quantity, "price": cl.price, "discount": int64(0), "vat": cl.p.vat, "cost": cl.p.cost, "delivered": 0, "due": due})
		}
		number := g.number("ORD-", 10001)
		status, exception := "confirmed", "none"
		switch kind {
		case "shortage":
			exception = "shortage"
		case "quality":
			status, exception = "on hold", "hold"
		case "credit":
			status, exception = "on hold", "credit"
		}
		data := Object{"number": number, "lines": lines, "currency": "NOK", "total": sum, "due": due, "warehouse": g.whs[wh], "financial": "not invoiced", "exception": exception, "owner": c.manager, "placedAt": g.at(g.wd(-1-g.intn(6)), 10, 0)}
		if g.chance(8) {
			data["rush"] = true
		}
		g.put(local, "orders", number+" · "+c.name, status, "", c.id, "", data)
		for k, r := range reservations {
			g.exec(`INSERT INTO reservations(id,org,batch,order_id,quantity,line) VALUES(?,?,?,?,?,?)`, fmt.Sprintf("%s-reservation-%03d-%d", g.org, made, k), g.org, str(r, "batch"), g.id(local), num(r, "quantity"), str(r, "line"))
		}
		g.fail(projectOrderLines(g.tx, Record{ID: g.id(local), Org: g.org, Kind: "orders", Status: status, Data: data}))
		g.event(g.wd(-1-g.intn(5)), 10, c.manager, "confirm", g.id(local), "orders", number, "Confirmed "+number, "draft", "confirmed")
		if status == "confirmed" && kind != "shortage" {
			desk++
			// Planned deliveries, one or two parts per line, spread evenly over the working days of
			// this week: 35 a day in the full seed.
			for k, cl := range claims {
				parts := []int64{cl.quantity}
				if cl.quantity >= 2 && g.chance(40) {
					parts = []int64{cl.quantity / 2, cl.quantity - cl.quantity/2}
				}
				for part, quantity := range parts {
					if planned >= weekTarget {
						break
					}
					day := workday(workday(g.today, 0), planned%5).Format("2006-01-02")
					planned++
					site := str(lines[k], "site")
					g.put(fmt.Sprintf("shipment-open-%03d-%d-%d", made, k, part), "shipments", joined(titleDelivery, siteName(g.tx, g.org, c.id, site), number), "planned", g.id(local), c.id, "", Object{"order": g.id(local), "line": str(lines[k], "id"), "product": cl.p.id, "site": site, "quantity": quantity, "due": day, "number": g.number("SHP-", 10001), "warehouse": g.whs[wh]})
				}
			}
		}
	}
}

// openPurchases writes the purchases awaiting approval and the placed ones, some due today.
func (g *gen) openPurchases() {
	total := g.scaled(60)
	awaiting, dueToday := total/3, g.scaled(12)
	for i := 0; i < total && g.err == nil; i++ {
		supplier := g.suppliers[g.intn(len(g.suppliers))]
		wh := g.intn(len(g.whs))
		if i >= awaiting {
			// The placed ones are what the receiving desk shows: spread them over Oslo, Drammen and Bergen (H18).
			wh = []int{0, 3, 1}[(i-awaiting)%3]
		}
		pool := g.pool(wh)
		if len(pool) == 0 {
			continue
		}
		currency := "NOK"
		if supplier.eur {
			currency = "EUR"
		}
		var sum int64
		lines := []Object{}
		due := g.wd(1 + g.intn(15))
		status := "awaiting approval"
		if i >= awaiting {
			status = "placed"
			due = g.wd(1 + g.intn(15))
			if i-awaiting < dueToday {
				due = g.wd(0)
			} else if end := g.date(14); i-awaiting < 6 && due > end {
				// Each warehouse has two inside the two weeks the receiving desk shows, also over the holidays.
				due = workday(mustDay(end).AddDate(0, 0, 1), -1).Format("2006-01-02")
			}
		}
		for k, p := range g.pickDistinct(pool, g.between(1, 4)) {
			quantity := int64(g.between(2, 20) * 5)
			cost := p.cost
			if supplier.eur {
				cost = p.cost * 1_000_000 / seedEURRate
			}
			sum += quantity * cost
			lines = append(lines, Object{"id": fmt.Sprintf("line-%d", k+1), "product": p.id, "quantity": quantity, "received": 0, "invoiced": 0, "cost": cost, "due": due})
		}
		number := g.number("PO-", 20001)
		data := Object{"number": number, "lines": lines, "supplier": supplier.id, "warehouse": g.whs[wh], "currency": currency, "shipping": int64(0), "total": sum, "due": due, "received": 0, "requestedBy": "lin"}
		if status == "placed" {
			data["approvedBy"], data["placedAt"] = "taylor", g.at(g.wd(-1-g.intn(8)), 10, 0)
		}
		if over := sum > 25_000_000; over && !supplier.eur || supplier.eur && sum*seedEURRate/1_000_000 > 25_000_000 {
			data["overlimit"] = true
		}
		g.put(fmt.Sprintf("purchase-open-%03d", i), "purchases", number+" · "+supplier.name, status, "", "", supplier.id, data)
	}
}

// supplierInvoicesToMatch writes invoices in `issued` against received purchases that have no
// invoice yet: some with a price or quantity variance, some with an unordered freight line, and
// two duplicates of an earlier reference (a duplicate is never matched).
func (g *gen) supplierInvoicesToMatch() {
	type candidate struct {
		id, supplier, currency string
		total                  int64
	}
	// The invoiced purchases are read first: a correlated NOT EXISTS here made SQLite scan every
	// invoice for every purchase.
	invoiced := map[string]bool{}
	parents, e := g.tx.Query(`SELECT parent FROM records WHERE org=? AND kind='invoices' AND parent!=''`, g.org)
	if e != nil {
		g.fail(e)
		return
	}
	for parents.Next() {
		var id string
		if e = parents.Scan(&id); e != nil {
			parents.Close()
			g.fail(e)
			return
		}
		invoiced[id] = true
	}
	parents.Close()
	rows, e := g.tx.Query(`SELECT p.id, p.supplier, COALESCE(json_extract(p.data,'$.currency'),'NOK'), COALESCE(json_extract(p.data,'$.total'),0) FROM records p WHERE p.org=? AND p.kind='purchases' AND p.status='received' ORDER BY p.id`, g.org)
	if e != nil {
		g.fail(e)
		return
	}
	var found []candidate
	for rows.Next() {
		var c candidate
		if e = rows.Scan(&c.id, &c.supplier, &c.currency, &c.total); e != nil {
			rows.Close()
			g.fail(e)
			return
		}
		if !invoiced[c.id] {
			found = append(found, c)
		}
	}
	rows.Close()
	wanted, variances, freight, duplicates := g.scaled(45), g.scaled(12), g.scaled(3), g.scaled(2)
	var first string
	if len(found) == 0 {
		return
	}
	variances = max(variances, freight+2) // at least one of price and one of quantity
	wanted = min(max(wanted, variances+duplicates+1), len(found)+duplicates)
	for i := 0; i < wanted && g.err == nil; i++ {
		c, duplicate := found[i%len(found)], i > 0 && i >= wanted-duplicates
		if duplicate {
			c = found[0] // the reference of the first invoice again, from the same supplier
		}
		ref := fmt.Sprintf("SINV-%d", 8000+i)
		lines, shipping := g.purchaseInvoiceLines(c.id)
		data := Object{"direction": "supplier", "purchase": c.id, "currency": c.currency, "issued": g.wd(-(i % 8))}
		data["due"] = mustDay(str(data, "issued")).AddDate(0, 0, 30).Format("2006-01-02")
		data["paid"] = int64(0)
		switch {
		case duplicate:
			ref, data["duplicate"] = first, true
		case i < 2*freight && i%2 == 1:
			// An unordered freight line, on the first one over the tolerance.
			data["variance"], shipping = "charge", shipping+int64(4-i/2)*50000+50000
		case i < variances:
			// One line differs: 3.1 percent over the agreed price, or two units over what arrived.
			line := lines[i%len(lines)]
			if i%2 == 0 {
				data["variance"], line["price"] = "price", num(line, "price")+roundHalfAway(num(line, "price")*310, 10000)
			} else {
				data["variance"], line["quantity"] = "quantity", num(line, "quantity")+2
			}
		}
		if i == 0 {
			first = ref
		}
		data["reference"], data["lines"], data["charges"] = ref, lines, []Object{}
		total := shipping
		if shipping > 0 {
			data["charges"] = []Object{{"label": "Freight", "amount": shipping}}
		}
		for _, l := range lines {
			total += num(l, "quantity") * num(l, "price")
		}
		data["total"] = total
		g.put(fmt.Sprintf("invoice-open-s%03d", i), "invoices", joined(titleBill, ref), "issued", c.id, "", c.supplier, data)
	}
}

// purchaseInvoiceLines are a received purchase's lines as its supplier invoices them, and its shipping.
func (g *gen) purchaseInvoiceLines(purchase string) ([]Object, int64) {
	var shipping int64
	if e := g.tx.QueryRow(`SELECT COALESCE(json_extract(data,'$.shipping'),0) FROM records WHERE id=?`, purchase).Scan(&shipping); e != nil {
		g.fail(e)
	}
	rows, e := g.tx.Query(`SELECT line,received,cost FROM purchase_lines WHERE +org=? AND purchase_id=? AND received>0 ORDER BY length(line),line`, g.org, purchase)
	if e != nil {
		g.fail(e)
		return nil, 0
	}
	defer rows.Close()
	out := []Object{}
	for rows.Next() {
		var line string
		var received, cost int64
		if e = rows.Scan(&line, &received, &cost); e != nil {
			g.fail(e)
			return nil, 0
		}
		out = append(out, Object{"purchaseLine": line, "quantity": received, "price": cost})
	}
	return out, shipping
}

// openReturns writes returns that are requested, authorized or received but not yet resolved.
func (g *gen) openReturns() {
	n := g.scaled(15)
	statuses := []string{"requested", "authorized", "received"}
	for i := 0; i < n && len(g.sold) > 0 && g.err == nil; i++ {
		o := g.sold[(i*11+5)%len(g.sold)]
		line := o.lines[0]
		product := g.productByID(str(line, "product"))
		number := g.number("RMA-", 1001)
		status := statuses[i%3]
		data := Object{"number": number, "order": o.id, "product": product.id, "quantity": min(2, num(line, "quantity")), "line": str(line, "id"), "evidence": "The customer reported damage in transit.", "requestedAt": g.date(-1 - i), "cause": returnCauses[i%len(returnCauses)]}
		if status != "requested" {
			data["authorization"] = "Authorized after photo evidence."
		}
		g.put(fmt.Sprintf("return-open-%03d", i), "returns", number+" · "+product.title, status, o.id, o.customer, "", data)
	}
}

// unscheduledInstallations writes installation tasks with no booking yet.
func (g *gen) unscheduledInstallations() {
	n := g.scaled(25)
	for i := 0; i < n && len(g.sold) > 0 && g.err == nil; i++ {
		o := g.sold[(i*13+2)%len(g.sold)]
		g.put(fmt.Sprintf("work-install-%03d", i), "work-items", fmt.Sprintf("TASK-I%03d · Installation to schedule", i+1), "ready", o.id, o.customer, "", Object{"owner": "alex", "due": g.wd(3 + i%15), "installation": true, "hours": 2 + i%3, "order": o.id, "dependencies": []string{}, "notes": "Book a team and a van with the site contact."})
	}
}
