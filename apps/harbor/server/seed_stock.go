package main

import (
	"fmt"
	"sort"
	"time"
)

// movement writes one ledger row. Every unit of stock in the seed comes from a movement, and
// `stock_levels` is rebuilt from the ledger at the end (no number is invented to reach a total).
// A reason that is its kind's usual one is stored empty (movementReason gives it back).
func (g *gen) movement(b *gBatch, record, kind string, quantity int64, reason, actor, at string) {
	if seedLean && movementReasons[kind] == reason {
		reason = ""
	}
	if kind == "shipment" {
		g.shipMoves[record] = append(g.shipMoves[record], Object{"batch": b.id, "quantity": -quantity})
		if g.shipAt[record] == "" || g.shipAt[record] == at {
			g.shipAt[record] = at
		} else {
			g.shipAt[record] = "mixed"
		}
	}
	g.exec(`INSERT INTO movements(org,batch,product,warehouse,record,kind,quantity,unit_cost,reason,actor,at) VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
		g.org, b.id, b.product, b.warehouse, record, kind, quantity, b.unitCost, reason, actor, at)
}

// addBatch writes a batch record and its first movement. Only available batches can be picked.
func (g *gen) addBatch(local, title string, p gProduct, warehouse int, quantity int64, date, status, parent, source, kind, reason, bin string) *gBatch {
	b := &gBatch{id: g.id(local), product: p.id, warehouse: g.whs[warehouse], remaining: quantity, unitCost: p.cost, date: date}
	number := g.number("LOT-", 30001)
	data := Object{"number": number, "product": p.id, "warehouse": b.warehouse, "bin": bin, "received": date, "unitCost": p.cost}
	if parent != "" {
		data["receipt"] = parent
	}
	if status == "quarantined" {
		data["damaged"] = true
	}
	g.put(local, "stock", number+" · "+title, status, parent, "", "", data)
	g.movement(b, source, kind, quantity, reason, "seed", g.at(date, 8, 0))
	if status == "available" {
		g.batches[p.id] = append(g.batches[p.id], b)
	}
	return b
}

// openingStock gives every product one opening batch in its home warehouse. Dock Pro kit has
// exactly 80 units, in harbor-batch-000, and no stock anywhere else.
func (g *gen) openingStock() {
	date := g.date(-760)
	for i, p := range g.products {
		quantity := int64(30 + (i*29)%70)
		bin := fmt.Sprintf("%c-%02d", 'A'+i%6, 1+i%12)
		if i == 0 {
			quantity, bin = 80, "A-01"
		}
		if p.discontinued {
			quantity = 20
		}
		local := fmt.Sprintf("batch-%03d", i)
		g.addBatch(local, p.title, p, p.home, quantity, date, "available", "", g.id(local), "opening", "Opening balance", bin)
	}
	// Buffer stock in other warehouses: every SpareEvery-th product (never Dock Pro kit or a
	// discontinued one) in the next warehouse, a third of those also in a farther one. Orders ship
	// from a product's home warehouse, so these batches are moved by transfers, not picked.
	g.spare = map[string][]*gBatch{}
	for i, p := range g.products {
		if i == 0 || p.discontinued || i%g.size.SpareEvery != 0 {
			continue
		}
		others := []int{(p.home + 1) % len(g.whs)}
		if i%3 == 0 {
			others = append(others, (p.home+4)%len(g.whs))
		}
		for k, w := range others {
			local := fmt.Sprintf("batch-%03d-s%d", i, k+1)
			b := g.addBatch(local, p.title, p, w, int64(40+(i*17+k*7)%60), date, "available", "", g.id(local), "opening", "Opening balance", fmt.Sprintf("R-%02d", 1+(i+k)%20))
			list := g.batches[p.id]
			g.batches[p.id] = list[:len(list)-1]
			g.spare[p.id] = append(g.spare[p.id], b)
		}
	}
}

// transfers moves part of the buffer stock to the home warehouse over the history: a
// `transfer-out` on the buffer batch and, on arrival, a new batch at home with its `transfer-in`.
// The last few are still in transit (on hand nowhere, incoming at home).
func (g *gen) transfers() {
	var products []gProduct
	for _, p := range g.products {
		if len(g.spare[p.id]) > 0 {
			products = append(products, p)
		}
	}
	if len(products) == 0 {
		return
	}
	inTransit := max(1, g.size.Transfers/150)
	for i := 0; i < g.size.Transfers && g.err == nil; i++ {
		p := products[g.intn(len(products))]
		var from *gBatch
		for _, b := range g.spare[p.id] {
			if b.remaining > 15 {
				from = b
				break
			}
		}
		if from == nil {
			continue
		}
		quantity := int64(g.between(5, 15))
		last := i >= g.size.Transfers-inTransit
		shipped := workday(g.today, -10-g.intn(480))
		if last {
			shipped = workday(g.today, -1)
		}
		source := 0
		for k, w := range g.whs {
			if w == from.warehouse {
				source = k
			}
		}
		arrive := workday(shipped, 1+(source+p.home)%3)
		number := g.number("TRF-", 5001)
		local := fmt.Sprintf("transfer-%04d", i+1)
		status := "received"
		data := Object{"number": number, "product": p.id, "quantity": quantity, "source": from.warehouse, "warehouse": g.whs[p.home], "batch": from.id,
			"shipped": shipped.Format("2006-01-02"), "expected": arrive.Format("2006-01-02"), "reason": "Replenish the home warehouse from buffer stock"}
		if last {
			status = "in transit"
		} else {
			data["received"] = arrive.Format("2006-01-02")
			data["destinationBatch"] = g.id(local + "-in")
		}
		g.put(local, "transfers", number+" · "+p.title, status, "", "", "", data)
		from.remaining -= quantity
		g.movement(from, g.id(local), "transfer-out", -quantity, "Transfer "+number, "sam", g.at(shipped.Format("2006-01-02"), 13, 0))
		g.event(shipped.Format("2006-01-02"), 13, "sam", "dispatch", g.id(local), "transfers", number, "Dispatched "+number, "draft", "in transit")
		if last {
			continue
		}
		g.addBatch(local+"-in", p.title+" · transfer", p, p.home, quantity, arrive.Format("2006-01-02"), "available", g.id(local), g.id(local), "transfer-in", "Transfer "+number, "Receiving")
		g.event(arrive.Format("2006-01-02"), 9, "sam", "receive", g.id(local), "transfers", number, "Received "+number, "in transit", "received")
	}
}

// counts writes the monthly cycle counts of the 24 months: one approved count per warehouse and
// month, with `count` movements for the differences found (mostly shrinkage, some found units).
// It runs after the sales, so an adjustment never takes a batch below what was shipped from it.
func (g *gen) counts() {
	pools := map[string][]*gBatch{} // warehouse -> its pickable batches
	for i, p := range g.products {
		if i == 0 {
			continue // Dock Pro kit keeps exactly its 80 opening units
		}
		for _, b := range g.batches[p.id] {
			pools[b.warehouse] = append(pools[b.warehouse], b)
		}
	}
	if g.size.Adjustments == 0 {
		return
	}
	months := 24
	per := max(1, g.size.Adjustments/(months*len(g.whs)))
	made := 0
	for m := months; m >= 1 && g.err == nil; m-- {
		day := workday(time.Date(g.today.Year(), g.today.Month(), 1, 0, 0, 0, 0, time.UTC).AddDate(0, -m+1, 0), -1).Format("2006-01-02")
		for w := range g.whs {
			if made >= g.size.Adjustments {
				return
			}
			number := g.number("CNT-", 2001)
			local := fmt.Sprintf("count-%02d-%d", m, w)
			var found []*gBatch
			pool := pools[g.whs[w]]
			chosen := map[*gBatch]bool{}
			for tries := 0; tries < per*4 && len(found) < per && len(pool) > 0; tries++ {
				b := pool[g.intn(len(pool))]
				if !chosen[b] && b.date < day && b.remaining >= 3 {
					chosen[b] = true
					found = append(found, b)
				}
			}
			g.put(local, "counts", number+" · "+warehouseNames[w%len(warehouseNames)].Name, "approved", "", "", "", Object{"number": number, "warehouse": g.whs[w], "due": day, "counted": len(found) + per*3, "differences": len(found), "approvedBy": "taylor", "owner": "sam"})
			for _, b := range found {
				delta := -int64(1 + g.intn(2))
				if g.chance(30) {
					delta = 1
				}
				b.remaining += delta
				g.movement(b, g.id(local), "count", delta, "Cycle count difference", "sam", g.at(day, 15, 0))
				made++
			}
			g.event(day, 16, "taylor", "approve", g.id(local), "counts", number, "Approved "+number, "counted", "approved")
		}
	}
}

// sortBatches puts every product's batches in first-in, first-out order.
func (g *gen) sortBatches() {
	for _, list := range g.batches {
		sort.SliceStable(list, func(a, b int) bool {
			if list[a].date != list[b].date {
				return list[a].date < list[b].date
			}
			return list[a].id < list[b].id
		})
	}
}

// pick takes up to quantity units of a product from the oldest batches received on or before the
// day, writes one shipment movement per batch touched and returns the allocations and the total.
func (g *gen) pick(product string, quantity int64, day, shipment, actor string) ([]Object, int64) {
	var taken int64
	allocations := []Object{}
	for _, b := range g.batches[product] {
		if taken == quantity {
			break
		}
		if b.remaining <= 0 || b.date > day {
			continue
		}
		take := min(b.remaining, quantity-taken)
		b.remaining -= take
		taken += take
		allocations = append(allocations, Object{"batch": b.id, "quantity": take})
		g.movement(b, shipment, "shipment", -take, "Shipment dispatched", actor, g.at(day, 9, 30))
	}
	return allocations, taken
}

// available is what the batches of a product hold on a day.
func (g *gen) available(product, day string) int64 {
	var total int64
	for _, b := range g.batches[product] {
		if b.date <= day {
			total += b.remaining
		}
	}
	return total
}

// finish closes the generator: exhausted batches, ABC classes, reorder rows.
func (g *gen) finish() {
	g.exec(`UPDATE records SET status='exhausted' WHERE org=? AND kind='stock' AND status='available' AND id IN (SELECT batch FROM movements WHERE org=? GROUP BY batch HAVING sum(quantity)=0)`, g.org, g.org)
	// ABC class from the value of the shipments of the last 12 months: A the top fifth, B the next three tenths.
	rows, e := g.tx.Query(`SELECT product, -sum(quantity*unit_cost) FROM movements WHERE org=? AND kind='shipment' AND at>=? GROUP BY product ORDER BY 2 DESC, product`, g.org, g.date(-365))
	if e != nil {
		g.fail(e)
		return
	}
	var ranked []string
	for rows.Next() {
		var p string
		var v int64
		if e = rows.Scan(&p, &v); e != nil {
			rows.Close()
			g.fail(e)
			return
		}
		ranked = append(ranked, p)
	}
	rows.Close()
	class := map[string]string{}
	for i, p := range ranked {
		switch {
		case i < len(ranked)/5:
			class[p] = "A"
		case i < len(ranked)/2:
			class[p] = "B"
		default:
			class[p] = "C"
		}
	}
	for _, p := range g.products {
		c := class[p.id]
		if c == "" {
			c = "C"
		}
		g.exec(`UPDATE records SET data=json_set(data,'$.abc',?) WHERE org=? AND id=?`, c, g.org, p.id)
	}
	g.reorderRows()
}
