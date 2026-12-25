package main

import "fmt"

const seedEURRate = 11_300_000 // NOK per EUR in parts per million, used for supplier cost in EUR

// pool is the products that may be bought and sold from one warehouse: sellable, not Dock Pro kit.
// The products do not change after the catalog, so each warehouse's pool is built once.
func (g *gen) pool(warehouse int) []gProduct {
	if out, ok := g.pools[warehouse]; ok {
		return out
	}
	var out []gProduct
	for i, p := range g.products {
		if i > 0 && p.sellable && p.home == warehouse {
			out = append(out, p)
		}
	}
	g.pools[warehouse] = out
	return out
}

// pickDistinct draws n different products from a pool.
func (g *gen) pickDistinct(pool []gProduct, n int) []gProduct {
	n = min(n, len(pool))
	idx := g.rng.Perm(len(pool))[:n]
	out := make([]gProduct, n)
	for i, k := range idx {
		out[i] = pool[k]
	}
	return out
}

// supply writes the purchases with their lines, the receipts, the batches and ledger rows they
// cause, the supplier invoices, and a few requests for offers. Every purchase is in a final state
// (the open pipeline is H8).
func (g *gen) supply() {
	n := g.size.Purchases
	receipts, batchNo, invoices, unbilled := 0, 0, 0, 0
	for i := 0; i < n && g.err == nil; i++ {
		local := fmt.Sprintf("purchase-%03d", i)
		supplier := g.suppliers[g.intn(len(g.suppliers))]
		wh := g.intn(len(g.whs))
		pool := g.pool(wh)
		if len(pool) == 0 {
			continue
		}
		least := 1
		if g.size.PurchaseLines > 4 {
			least = 2 // the full seed: about four lines per purchase
		}
		lines := g.pickDistinct(pool, g.between(least, g.size.PurchaseLines))
		placed := g.today.AddDate(0, 0, -700+i*(680/n)+g.intn(8))
		due := workday(placed, supplier.lead)
		received := workday(placed, supplier.lead+g.between(0, 2))
		if limit := workday(g.today, -2); received.After(limit) {
			received = limit
			due = limit
		}
		cancelled := g.chance(8)
		split := !cancelled && g.chance(12)
		currency := "NOK"
		if supplier.eur {
			currency = "EUR"
		}
		type pline struct {
			p                  gProduct
			quantity, cost, in int64
		}
		var plines []pline
		var total, shipping int64
		for _, p := range lines {
			quantity := int64(g.between(2, 20) * 5)
			cost := p.cost
			if supplier.eur {
				cost = p.cost * 1_000_000 / seedEURRate
			}
			plines = append(plines, pline{p: p, quantity: quantity, cost: cost})
			total += quantity * cost
		}
		if g.chance(50) {
			shipping = int64(g.between(2, 12) * 5000)
		}
		total += shipping
		// Receipts: one or two parts of each line (a cancelled remainder gets 60 percent once).
		fractions := []int64{100}
		switch {
		case cancelled:
			fractions = []int64{60}
		case split:
			fractions = []int64{60, 40}
		}
		lineData := []Object{}
		var done int64
		for pi, f := range fractions {
			receipts++
			day := received.AddDate(0, 0, pi*4).Format("2006-01-02")
			if day > g.date(-1) {
				day = g.date(-1)
			}
			receiptLocal := fmt.Sprintf("receipt-%03d", receipts)
			var units, damagedUnits int64
			type part struct {
				pl                  *pline
				good, damaged, take int64
			}
			var parts []part
			for li := range plines {
				pl := &plines[li]
				take := pl.quantity * f / 100
				if pi == len(fractions)-1 && !cancelled {
					take = pl.quantity - pl.in
				}
				var damaged int64
				if take > 10 && g.chance(6) {
					damaged = int64(g.between(2, 5))
				}
				pl.in += take
				units += take
				damagedUnits += damaged
				parts = append(parts, part{pl, take - damaged, damaged, take})
			}
			g.put(receiptLocal, "receipts", joined(titleReceipt, g.number("PO-R", 1)), "posted", g.id(local), "", supplier.id, Object{"number": fmt.Sprintf("RC-%d", 30000+receipts), "purchase": g.id(local), "quantity": units, "damaged": damagedUnits, "warehouse": g.whs[wh], "evidence": "Counted against the delivery note.", "receivedAt": g.at(day, 8, 30)})
			for _, pt := range parts {
				batchNo++
				g.addBatch(fmt.Sprintf("batch-r%03d", batchNo), pt.pl.p.title, pt.pl.p, wh, pt.good, day, "available", g.id(receiptLocal), g.id(receiptLocal), "receipt", "Purchase receipt", "Receiving")
				if pt.damaged > 0 {
					batchNo++
					g.addBatch(fmt.Sprintf("batch-r%03d", batchNo), pt.pl.p.title+" · damaged", pt.pl.p, wh, pt.damaged, day, "quarantined", g.id(receiptLocal), g.id(receiptLocal), "receipt", "Purchase receipt, damaged", "Quarantine")
				}
			}
		}
		invoiceDay := received.AddDate(0, 0, 3+(len(fractions)-1)*4)
		invoiced := !invoiceDay.After(workday(g.today, -8))
		if g.size.Name != "full" && invoiced && len(plines) > 1 && unbilled < 5 && placed.After(g.today.AddDate(0, 0, -300)) {
			// The small set has a queue to match too.
			unbilled++
			invoiced = false
		}
		var billed int64
		for k, pl := range plines {
			done += pl.in
			var inv int64
			if invoiced {
				inv = pl.in
			}
			billed += pl.in * pl.cost
			lineData = append(lineData, Object{"id": fmt.Sprintf("line-%d", k+1), "product": pl.p.id, "quantity": pl.quantity, "received": pl.in, "invoiced": inv, "cost": pl.cost, "due": due.Format("2006-01-02")})
		}
		status := "received"
		if cancelled {
			status = "cancelled remainder"
		}
		approver := "taylor"
		if total*seedEURRateFor(supplier.eur)/1_000_000 > 25_000_000 {
			approver = "priya"
		}
		data := Object{"number": g.number("PO-", 20001), "lines": lineData, "supplier": supplier.id, "warehouse": g.whs[wh], "currency": currency, "shipping": shipping, "total": total, "due": due.Format("2006-01-02"),
			"received": done, "requestedBy": "lin", "approvedBy": approver, "placedAt": g.at(placed.Format("2006-01-02"), 10, 0)}
		if len(plines) == 1 {
			data["product"], data["quantity"], data["cost"] = plines[0].p.id, plines[0].quantity, plines[0].cost
		}
		if cancelled {
			var left int64
			for _, pl := range plines {
				left += pl.quantity - pl.in
			}
			data["cancelledQuantity"] = left
		}
		g.put(local, "purchases", data["number"].(string)+" · "+supplier.name, status, "", "", supplier.id, data)
		poNumber := data["number"].(string)
		g.event(placed.Format("2006-01-02"), 8, "lin", "submit", g.id(local), "purchases", poNumber, "Submitted "+poNumber, "draft", "awaiting approval")
		g.event(placed.Format("2006-01-02"), 9, approver, "approve", g.id(local), "purchases", poNumber, "Approved "+poNumber, "awaiting approval", "approved")
		g.event(placed.Format("2006-01-02"), 10, "lin", "place", g.id(local), "purchases", poNumber, "Placed "+poNumber, "approved", "placed")
		g.event(workday(placed, 1).Format("2006-01-02"), 10, "casey", "acknowledge", g.id(local), "purchases", poNumber, "Acknowledged "+poNumber, "placed", "acknowledged")
		g.event(received.Format("2006-01-02"), 9, "sam", "receive", g.id(local), "purchases", data["number"].(string), "Received "+data["number"].(string), "placed", status)
		if invoiced {
			invoices++
			issued := invoiceDay.Format("2006-01-02")
			invoiceStatus, paid := "matched", int64(0)
			if invoiceDay.Before(g.today.AddDate(0, 0, -60)) {
				invoiceStatus, paid = "settled", billed+shipping
			}
			g.put(fmt.Sprintf("invoice-s%03d", invoices), "invoices", fmt.Sprintf("Supplier invoice · SINV-%d", 5000+invoices), invoiceStatus, g.id(local), "", supplier.id, Object{"reference": fmt.Sprintf("SINV-%d", 5000+invoices), "direction": "supplier", "purchase": g.id(local),
				"total": billed + shipping, "currency": currency, "issued": issued, "due": invoiceDay.AddDate(0, 0, 30).Format("2006-01-02"), "paid": paid, "price": billed})
			ref := fmt.Sprintf("SINV-%d", 5000+invoices)
			g.event(issued, 14, "priya", "match", g.id(fmt.Sprintf("invoice-s%03d", invoices)), "invoices", ref, "Matched "+ref, "issued", "matched")
			if invoiceStatus == "settled" {
				g.event(invoiceDay.AddDate(0, 0, 30).Format("2006-01-02"), 12, "priya", "settle", g.id(fmt.Sprintf("invoice-s%03d", invoices)), "invoices", ref, "Settled "+ref, "matched", "settled")
				if paidOn := invoiceDay.AddDate(0, 0, 30); !paidOn.Before(g.today.AddDate(0, 0, -90)) {
					g.put(fmt.Sprintf("payment-s%03d", invoices), "payments", joined(titleSettlement, say("Supplier invoice", "Leverandørfaktura")+" "+ref), "posted", g.id(fmt.Sprintf("invoice-s%03d", invoices)), "", supplier.id, Object{"amount": paid, "currency": currency, "paidAt": g.at(invoiceDay.AddDate(0, 0, 30).Format("2006-01-02"), 12, 0), "reason": "Bank transfer"})
				}
			}
		}
	}
	g.transfers()
	g.sortBatches()
	g.requestsForOffers()
}

func seedEURRateFor(eur bool) int64 {
	if eur {
		return seedEURRate
	}
	return 1_000_000
}

// requestsForOffers writes the competing offers: three per request, one is cheapest but late.
func (g *gen) requestsForOffers() {
	for i := 0; i < g.size.Rfqs && g.err == nil; i++ {
		wh := i % len(g.whs)
		pool := g.pool(wh)
		if len(pool) == 0 {
			continue
		}
		p := pool[i%len(pool)]
		answerBy := workday(g.today, -10-i*14)
		local := fmt.Sprintf("rfq-%03d", i)
		number := g.number("RFQ-", 1001)
		g.put(local, "rfqs", number+" · "+p.title, "awarded", "", "", "", Object{"number": number, "product": p.id, "quantity": 50 + i*10, "due": answerBy.Format("2006-01-02"), "needBy": workday(answerBy, 14).Format("2006-01-02"), "warehouse": g.whs[wh], "invited": g.supplierIDs(i, i+1, i+2), "buyer": "lin", "currency": "NOK"})
		cheapestLate := g.chance(30)
		for k := 0; k < 3; k++ {
			s := g.suppliers[(i+k)%len(g.suppliers)]
			price := p.cost * int64(96+k*4+g.intn(3)) / 100
			delay := 7 + k*3
			if cheapestLate && k == 0 {
				price, delay = p.cost*90/100, 30
			}
			status := "declined"
			if k == 1 {
				status = "awarded"
			}
			g.put(fmt.Sprintf("offer-%03d-%d", i, k), "offers", g.number("OFF-", 1001)+" · "+s.name, status, g.id(local), "", s.id, Object{"product": p.id, "quantity": 50 + i*10, "price": price, "minimum": 10, "total": price * int64(50+i*10), "currency": "NOK", "due": workday(answerBy, delay).Format("2006-01-02"), "buyer": "lin", "rfq": g.id(local)})
		}
	}
	g.openRequestsForOffers()
}

func (g *gen) supplierIDs(places ...int) []string {
	ids := []string{}
	for _, i := range places {
		ids = append(ids, g.suppliers[i%len(g.suppliers)].id)
	}
	return ids
}

// openRequestsForOffers writes three requests to work with: one with every answer in, whose cheapest
// offer comes too late and whose second is in EUR; one that waits for two answers; one nobody has answered.
// It draws nothing from the generator, so the records after it are what they were.
func (g *gen) openRequestsForOffers() {
	pool := g.pool(0)
	if len(pool) < 3 || g.err != nil {
		return
	}
	answerBy, needBy := g.wd(5), g.wd(15)
	for i, open := range []struct {
		status  string
		invited []int
		answers []int
	}{{"answered", []int{1, 3, 0}, []int{1, 3, 0}}, {"open", []int{0, 1, 2}, []int{1}}, {"open", []int{2, 4, 5}, nil}} {
		p := pool[i]
		quantity := int64(40 + i*20)
		local := fmt.Sprintf("rfq-open-%d", i)
		number := g.number("RFQ-", 1001)
		g.put(local, "rfqs", number+" · "+p.title, open.status, "", "", "", Object{"number": number, "product": p.id, "quantity": quantity, "due": answerBy, "needBy": needBy, "warehouse": g.whs[0], "invited": g.supplierIDs(open.invited...), "buyer": "lin", "currency": "NOK",
			"notes": "Deliver on pallets, one product per pallet."})
		for k, at := range open.answers {
			s := g.suppliers[at%len(g.suppliers)]
			// The first answer is the cheapest and nine working days late.
			price, shipping, currency, due := p.cost*[]int64{90, 97, 102}[k]/100, []int64{150_000, 0, 95_000}[k], "NOK", g.wd([]int{24, 12, 14}[k])
			if s.eur {
				price, currency = price*1_000_000/seedEURRate, "EUR"
			}
			g.put(fmt.Sprintf("offer-open-%d-%d", i, k), "offers", g.number("OFF-", 1001)+" · "+s.name, "submitted", g.id(local), "", s.id, Object{"rfq": g.id(local), "product": p.id, "quantity": quantity, "minimum": 10, "price": price, "shipping": shipping, "total": price*quantity + shipping, "currency": currency, "due": due, "validUntil": g.wd(20), "evidence": "Written offer from " + s.name + ".", "buyer": "lin"})
		}
	}
}
