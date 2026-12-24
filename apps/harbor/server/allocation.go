package main

import (
	"database/sql"
	"fmt"
	"strings"
)

// Transfers and allocation (H39). `products.transfer` sends goods from one warehouse to another,
// oldest batch first; `orders.release-reservation` and `orders.move-reservation` take reserved goods
// of one product from an order, and give them to nobody or to another order. Goods that a planned
// delivery counts on stay where they are.

const allocators = "planner manager"

func productTransferAction() Action {
	return entry("transfer", text("Transfer", "Overfør"), text("Send free goods to another warehouse, the oldest batch first. They are on hand nowhere until they are received.", "Send ledige varer til et annet lager, eldste parti først. De er ikke på lager noe sted før de er mottatt."), "warehouse", "active|discontinued",
		field("from", say("From", "Fra"), "").lookup("warehouses"), field("warehouse", say("To", "Til"), "").lookup("warehouses"), quantityField, reasonField)
}

func allocationActions() []Action {
	return []Action{
		entry("release-reservation", text("Release a reservation", "Frigi en reservasjon"), text("Give reserved goods back to free stock.", "Gi reserverte varer tilbake til ledig lager."), allocators, "confirmed|fulfilling",
			field("product", say("Product", "Produkt"), "").lookup("products"), quantityField, reasonField),
		entry("move-reservation", text("Move a reservation", "Flytt en reservasjon"), text("Give reserved goods to another order that waits for the same product.", "Gi reserverte varer til en annen ordre som venter på samme produkt."), allocators, "confirmed|fulfilling",
			field("product", say("Product", "Produkt"), "").lookup("products"), field("order", say("To order", "Til ordre"), "").lookup("orders"), quantityField, reasonField),
	}
}

// laneDays is how many working days a transfer takes; ok is false when no lane joins the two.
func laneDays(db DB, org, from, to string) (days int, ok bool, e error) {
	e = db.QueryRow(`SELECT transit_days FROM lanes WHERE org=? AND from_warehouse=? AND to_warehouse=?`, org, from, to).Scan(&days)
	if e == sql.ErrNoRows {
		return 0, false, nil
	}
	return days, e == nil, e
}

func (o Operation) transferProduct(p Record) (Record, error) {
	f := o.command.Fields
	from, e := o.sameKind(f["from"], "warehouses")
	if e != nil {
		return p, invalid("from", say("Choose a warehouse.", "Velg et lager."))
	}
	to, e := o.sameKind(f["warehouse"], "warehouses")
	if e != nil {
		return p, invalid("warehouse", say("Choose a warehouse.", "Velg et lager."))
	}
	if to.ID == from.ID {
		return p, invalid("warehouse", say("Choose another warehouse.", "Velg et annet lager."))
	}
	days, ok, e := laneDays(o.db, p.Org, from.ID, to.ID)
	if e != nil {
		return p, e
	}
	if !ok {
		return p, invalid("warehouse", say("Nothing drives between these two warehouses.", "Det går ingen transport mellom disse to lagrene."))
	}
	batches, free, e := freeBatches(o.db, p.Org, p.ID, from.ID)
	if e != nil {
		return p, e
	}
	if free == 0 {
		return p, invalid("quantity", say("Nothing of this product is free in ", "Ingenting av dette produktet er ledig på ")+from.Title+".")
	}
	q, e := positive(f, "quantity", free)
	if e != nil {
		return p, e
	}
	taken := []Object{}
	for left, i := q, 0; left > 0; i++ {
		take := min(left, num(batches[i], "quantity"))
		taken = append(taken, Object{"batch": str(batches[i], "batch"), "quantity": take})
		left -= take
	}
	transfer, e := o.add("transfers", "Transfer · "+p.Title, "in transit", "", "", "", Object{"product": p.ID, "source": from.ID, "warehouse": to.ID, "quantity": q, "batches": taken,
		"shipped": todayString(), "expected": workday(clock(), days).Format("2006-01-02"), "evidence": f["reason"]})
	if e != nil {
		return p, e
	}
	for _, t := range taken {
		if e = o.movement("transfer-out", str(t, "batch"), transfer.ID, -num(t, "quantity"), "Transfer dispatched"); e != nil {
			return p, e
		}
	}
	return transfer, nil
}

// freeBatches lists what is available and not reserved of a product in a warehouse, the batch that
// was received first at the top, and the sum.
func freeBatches(db DB, org, product, warehouse string) ([]Object, int64, error) {
	rows, e := db.Query(`SELECT id,free FROM (SELECT b.id,b.date,
		(SELECT coalesce(sum(m.quantity),0) FROM movements m WHERE m.org=b.org AND m.batch=b.id)-(SELECT coalesce(sum(x.quantity),0) FROM reservations x WHERE x.org=b.org AND x.batch=b.id) free
		FROM records b WHERE b.org=? AND b.kind='stock' AND b.status='available' AND b.product=? AND b.warehouse=?) WHERE free>0 ORDER BY date,id`, org, product, warehouse)
	if e != nil {
		return nil, 0, e
	}
	defer rows.Close()
	out := []Object{}
	var total int64
	for rows.Next() {
		var id string
		var q int64
		if e = rows.Scan(&id, &q); e != nil {
			return nil, 0, e
		}
		out = append(out, Object{"batch": id, "quantity": q})
		total += q
	}
	return out, total, rows.Err()
}

// transferOptions answers GET P/products/{id}/transfer-options: the warehouses the actor may send
// from with what is free there, every warehouse to send to, and the lanes with the day of arrival.
func (c *Ctx) transferOptions() (any, error) {
	if !can(c.a, "products.transfer") {
		return nil, fail(403, "forbidden", say("Your role does not hold the permission products.transfer.", "Rollen din har ikke rettigheten products.transfer."))
	}
	p, e := authorized(c.db, c.a, c.params["id"])
	if e != nil {
		return nil, e
	}
	if p.Kind != "products" {
		return nil, fail(404, "notFound", say("Record unavailable.", "Posten er ikke tilgjengelig."))
	}
	warehouses, e := recordsWhere(c.db, `org=? AND kind='warehouses' ORDER BY title,id`, c.a.Org)
	if e != nil {
		return nil, e
	}
	own := memberWarehouses(c.db, c.a)
	from, to := []Object{}, []Object{}
	for _, w := range warehouses {
		to = append(to, Object{"id": w.ID, "title": w.Title})
		if len(own) > 0 && !contains(own, w.ID) {
			continue
		}
		_, free, e := freeBatches(c.db, c.a.Org, p.ID, w.ID)
		if e != nil {
			return nil, e
		}
		if free > 0 {
			from = append(from, Object{"id": w.ID, "title": w.Title, "free": free})
		}
	}
	rows, e := c.db.Query(`SELECT from_warehouse,to_warehouse,transit_days FROM lanes WHERE org=? ORDER BY 1,2`, c.a.Org)
	if e != nil {
		return nil, e
	}
	today := clock()
	lanes, e := scanAll(rows, func(rows *sql.Rows) (any, error) {
		var a, b string
		var days int
		e := rows.Scan(&a, &b, &days)
		return Object{"from": a, "to": b, "days": days, "arrives": workday(today, days).Format("2006-01-02")}, e
	})
	return Object{"id": p.ID, "title": p.Title, "revision": p.Revision, "from": from, "to": to, "lanes": lanes}, e
}

// claim is what one open order wants of a product and what it holds.
type claim struct {
	ID       string `json:"id"`
	Number   string `json:"number"`
	Party    string `json:"party"`
	Status   string `json:"status"`
	Revision int    `json:"revision"`
	Due      string `json:"due"`
	Ordered  string `json:"ordered"` // the day the order was made
	Open     int64  `json:"open"`    // not delivered yet
	Reserved int64  `json:"reserved"`
	Movable  int64  `json:"movable"` // reserved and not behind a planned delivery
	Missing  int64  `json:"missing"` // neither reserved nor on its way
	Next     int64  `json:"next"`    // what the free stock would give it now
}

// productClaims lists the open orders of a product in the order the free stock is handed out: the
// earliest promised day first, then the order that was made first. An order on hold waits.
func productClaims(db DB, org, product string) (out []claim, free int64, e error) {
	rows, e := db.Query(`SELECT r.id,r.number,coalesce(c.title,''),r.status,r.revision,min(l.due) due,substr(r.created,1,10),sum(l.quantity-l.delivered),
		coalesce((SELECT sum(x.quantity) FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=l.org AND x.order_id=r.id AND b.product=l.product AND b.status='available'),0),
		coalesce((SELECT sum(json_extract(s.data,'$.quantity')) FROM records s WHERE s.org=l.org AND s.kind='shipments' AND s.parent=r.id AND s.product=l.product AND s.status IN ('planned','picking','packed')),0),
		coalesce((SELECT sum(json_extract(s.data,'$.quantity')) FROM records s WHERE s.org=l.org AND s.kind='shipments' AND s.parent=r.id AND s.product=l.product AND s.status IN ('dispatched','delivery failed')),0)
		FROM order_lines l JOIN records r ON r.id=l.order_id LEFT JOIN records c ON c.id=r.customer
		WHERE l.org=? AND l.product=? AND l.quantity>l.delivered AND r.status IN (`+openOrderStates+`) GROUP BY r.id ORDER BY due,r.created,r.id`, org, product)
	if e != nil {
		return nil, 0, e
	}
	defer rows.Close()
	out = []claim{}
	for rows.Next() {
		var c claim
		var planned, transit int64
		if e = rows.Scan(&c.ID, &c.Number, &c.Party, &c.Status, &c.Revision, &c.Due, &c.Ordered, &c.Open, &c.Reserved, &planned, &transit); e != nil {
			return nil, 0, e
		}
		c.Movable = max(0, c.Reserved-planned)
		c.Missing = max(0, c.Open-c.Reserved-transit)
		out = append(out, c)
	}
	if e = rows.Err(); e != nil {
		return nil, 0, e
	}
	if e = db.QueryRow(`SELECT coalesce(sum(max(on_hand-held-reserved,0)),0) FROM stock_levels WHERE org=? AND product=?`, org, product).Scan(&free); e != nil {
		return nil, 0, e
	}
	left := free
	for i := range out {
		if out[i].Status != "on hold" {
			out[i].Next = min(out[i].Missing, left)
			left -= out[i].Next
		}
	}
	return out, free, nil
}

// changeReservation runs release-reservation and move-reservation on the order that gives.
func (o Operation) changeReservation(r Record) (Record, error) {
	f := o.command.Fields
	product, e := o.sameKind(f["product"], "products")
	if e != nil {
		return r, invalid("product", say("Choose a product.", "Velg et produkt."))
	}
	claims, _, e := productClaims(o.db, r.Org, product.ID)
	if e != nil {
		return r, e
	}
	find := func(id string) claim {
		for _, c := range claims {
			if c.ID == id {
				return c
			}
		}
		return claim{}
	}
	giver, limit := find(r.ID), int64(0)
	if limit = giver.Movable; limit == 0 {
		return r, fail(409, "nothingToMove", say("Nothing of ", "Ingenting av ")+product.Title+say(" can be moved from this order: it holds none, or planned deliveries count on it.", " kan flyttes fra denne ordren: den har ingen reservert, eller planlagte leveringer regner med dem."))
	}
	move := o.command.Action == "move-reservation"
	var taker Record
	var needs claim
	if move {
		if f["order"] == r.ID {
			return r, invalid("order", say("Choose another order.", "Velg en annen ordre."))
		}
		needs = find(f["order"])
		if needs.ID == "" || needs.Missing == 0 || needs.Status == "on hold" {
			return r, invalid("order", say("Choose a confirmed order that waits for this product.", "Velg en bekreftet ordre som venter på dette produktet."))
		}
		if taker, e = o.sameKind(needs.ID, "orders"); e != nil {
			return r, e
		}
		limit = min(limit, needs.Missing)
	}
	q, e := positive(f, "quantity", limit)
	if e != nil {
		return r, e
	}
	items, _, e := o.eligibleReservations(r.ID, product.ID)
	if e != nil {
		return r, e
	}
	left := q
	for i := len(items) - 1; i >= 0 && left > 0; i-- {
		take := min(left, num(items[i], "quantity"))
		if _, e = o.db.Exec(`UPDATE reservations SET quantity=quantity-? WHERE org=? AND id=?`, take, r.Org, str(items[i], "id")); e != nil {
			return r, e
		}
		if move {
			if _, e = o.db.Exec(`INSERT INTO reservations(id,org,batch,order_id,quantity) VALUES(?,?,?,?,?) ON CONFLICT(batch,order_id) DO UPDATE SET quantity=quantity+excluded.quantity`, newID("reservation"), r.Org, str(items[i], "batch"), taker.ID, take); e != nil {
				return r, e
			}
		}
		left -= take
	}
	goods := fmt.Sprintf("%d × %s", q, product.Title)
	reason := ": " + strings.TrimSpace(f["reason"])
	if !move {
		return r, o.saveReservation(&r, giver.Reserved, giver.Reserved-q, goods+" released"+reason)
	}
	if e = o.saveReservation(&taker, needs.Reserved, needs.Reserved+q, goods+" moved here from "+giver.Number+reason); e != nil {
		return r, e
	}
	return r, o.saveReservation(&r, giver.Reserved, giver.Reserved-q, goods+" moved to "+needs.Number+reason)
}

// saveReservation saves an order whose reservations changed: its lines, its shortage exception and
// one audit row that says what moved.
func (o Operation) saveReservation(r *Record, before, after int64, summary string) error {
	if e := o.touchOrder(r.ID); e != nil {
		return e
	}
	short, e := o.shortage(*r)
	if e != nil {
		return e
	}
	was := firstNonEmpty(str(r.Data, "exception"), "none")
	switch {
	case short > 0 && was == "none":
		r.Data["exception"] = "shortage"
	case short == 0 && was == "shortage":
		r.Data["exception"] = "none"
	}
	r.Data["unallocated"] = max(0, num(r.Data, "unallocated")+before-after)
	changes := []Object{{"field": "reserved", "from": before, "to": after}}
	if is := firstNonEmpty(str(r.Data, "exception"), "none"); is != was {
		changes = append(changes, Object{"field": "exception", "from": was, "to": is})
	}
	if e = saveRecord(o.db, r); e != nil {
		return e
	}
	return appendAuditDetail(o.db, o.actor, o.command.ID, o.command.Action, *r, summary, changes)
}
