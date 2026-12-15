package main

import (
	"fmt"
	"sort"
)

// movement writes one ledger row. Every unit of stock in the seed comes from a movement, and
// `stock_levels` is rebuilt from the ledger at the end (no number is invented to reach a total).
func (g *gen) movement(b *gBatch, record, kind string, quantity int64, reason, actor, at string) {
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
