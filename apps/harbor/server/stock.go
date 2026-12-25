package main

import (
	"fmt"
	"strconv"
)

// movement appends one ledger line. kind is one of opening, receipt, shipment, transfer-out,
// transfer-in, adjustment, count, return, split. The product and warehouse come from the batch;
// the unit cost is the product's standard cost.
func (o Operation) movement(kind, batch, record string, q int64, reason string) error {
	var product, warehouse string
	var cost int64
	if e := o.db.QueryRow(`SELECT b.product,b.warehouse,COALESCE((SELECT json_extract(p.data,'$.cost') FROM records p WHERE p.id=b.product),0) FROM records b WHERE b.org=? AND b.id=?`, o.actor.Org, batch).Scan(&product, &warehouse, &cost); e != nil {
		return e
	}
	_, e := o.db.Exec(`INSERT INTO movements(org,batch,product,warehouse,record,kind,quantity,unit_cost,reason,actor,at) VALUES(?,?,?,?,?,?,?,?,?,?,?)`, o.actor.Org, batch, product, warehouse, record, kind, q, cost, reason, o.actor.ID, now())
	o.touch(product, warehouse)
	return e
}

func stockBalance(db DB, org, batch string) (onHand, reserved int64, err error) {
	err = db.QueryRow(`SELECT COALESCE(sum(quantity),0) FROM movements WHERE org=? AND batch=?`, org, batch).Scan(&onHand)
	if err != nil {
		return
	}
	err = db.QueryRow(`SELECT COALESCE(sum(quantity),0) FROM reservations WHERE +org=? AND batch=?`, org, batch).Scan(&reserved)
	return
}

func (o Operation) shortage(r Record) (int64, error) {
	var reserved, transit, pending int64
	if e := o.db.QueryRow(`SELECT COALESCE(sum(quantity),0) FROM reservations WHERE org=? AND order_id=?`, r.Org, r.ID).Scan(&reserved); e != nil {
		return 0, e
	}
	if e := o.db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.quantity')),0) FROM records WHERE org=? AND kind='shipments' AND parent=? AND status IN ('dispatched','delivery failed')`, r.Org, r.ID).Scan(&transit); e != nil {
		return 0, e
	}
	if e := o.db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.quantity')-json_extract(data,'$.received')),0) FROM records WHERE org=? AND kind='purchases' AND parent=? AND status NOT IN ('cancelled','cancelled remainder','received')`, r.Org, r.ID).Scan(&pending); e != nil {
		return 0, e
	}
	return max(0, orderedQuantity(r)-deliveredQuantity(r)-reserved-transit-pending), nil
}

// reserveMore is the allocation a person asks for; it says whether it changed anything.
func (o Operation) reserveMore(r *Record) (changed bool, e error) {
	reserved := func() (list string, e error) {
		e = o.db.QueryRow(`SELECT coalesce(group_concat(batch||':'||q),'') FROM (SELECT batch,sum(quantity) q FROM reservations WHERE org=? AND order_id=? AND quantity>0 GROUP BY batch ORDER BY batch)`, r.Org, r.ID).Scan(&list)
		return list, e
	}
	before, e := reserved()
	if e != nil {
		return false, e
	}
	if e = o.allocate(r); e != nil {
		return false, e
	}
	after, e := reserved()
	return after != before, e
}

func (o Operation) allocate(r *Record) error {
	if _, e := o.db.Exec(`UPDATE reservations SET quantity=0 WHERE org=? AND order_id=? AND batch IN (SELECT id FROM records WHERE org=? AND kind='stock' AND status!='available')`, r.Org, r.ID, r.Org); e != nil {
		return e
	}
	needed := map[string]int64{}
	for _, l := range objects(r.Data, "lines") {
		needed[str(l, "product")] += num(l, "quantity") - num(l, "delivered")
	}
	shipments, e := recordsWhere(o.db, `org=? AND kind='shipments' AND parent=? AND status IN ('dispatched','delivery failed')`, r.Org, r.ID)
	if e != nil {
		return e
	}
	for _, s := range shipments {
		needed[str(s.Data, "product")] -= num(s.Data, "quantity")
	}
	rows, e := o.db.Query(`SELECT b.product,x.quantity FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=?`, r.Org, r.ID)
	if e != nil {
		return e
	}
	for rows.Next() {
		var product string
		var q int64
		if e = rows.Scan(&product, &q); e != nil {
			rows.Close()
			return e
		}
		needed[product] -= q
	}
	e = rows.Err()
	rows.Close()
	if e != nil {
		return e
	}
	// The batches of the products still needed, with what is free in each.
	products := []string{}
	for product, q := range needed {
		if q > 0 {
			products = append(products, product)
		}
	}
	type supply struct {
		id, product string
		free        int64
	}
	batches := []supply{}
	rows, e = o.db.Query(`SELECT b.id,b.product,
  (SELECT COALESCE(sum(m.quantity),0) FROM movements m WHERE m.org=b.org AND m.batch=b.id)-(SELECT COALESCE(sum(x.quantity),0) FROM reservations x WHERE x.batch=b.id)
FROM records b WHERE b.org=? AND b.kind='stock' AND b.status='available' AND b.product IN (SELECT value FROM json_each(?)) ORDER BY b.id`, r.Org, encoded(products))
	if e != nil {
		return e
	}
	for rows.Next() {
		var b supply
		if e = rows.Scan(&b.id, &b.product, &b.free); e != nil {
			rows.Close()
			return e
		}
		batches = append(batches, b)
	}
	e = rows.Err()
	rows.Close()
	if e != nil {
		return e
	}
	for _, batch := range batches {
		product := batch.product
		if needed[product] <= 0 {
			continue
		}
		q := min(needed[product], batch.free)
		if q <= 0 {
			continue
		}
		_, e = o.db.Exec(`INSERT INTO reservations(id,org,batch,order_id,quantity) VALUES(?,?,?,?,?) ON CONFLICT(batch,order_id) DO UPDATE SET quantity=quantity+excluded.quantity`, newID("reservation"), r.Org, batch.id, r.ID, q)
		if e != nil {
			return e
		}
		needed[product] -= q
	}
	var missing int64
	for _, n := range needed {
		missing += max(0, n)
	}
	r.Data["unallocated"] = missing
	markShortage(r, missing)
	return o.touchOrder(r.ID)
}

// markShortage says on the order that goods are missing, or no longer are. Another exception (a hold, a
// delay) is not touched.
func markShortage(r *Record, missing int64) {
	was := firstNonEmpty(str(r.Data, "exception"), "none")
	switch {
	case missing > 0 && was == "none":
		r.Data["exception"] = "shortage"
	case missing == 0 && was == "shortage":
		r.Data["exception"] = "none"
	}
}

func (o Operation) stock(r Record) (Record, error) {
	f := o.command.Fields
	balance, reserved, e := stockBalance(o.db, r.Org, r.ID)
	if e != nil {
		return r, e
	}
	switch o.command.Action {
	case "split-hold":
		return o.splitHold(r)
	case "hold":
		r.Status = "quarantined"
		r.Data["holdReason"] = f["reason"]
	case "release":
		r.Status = "available"
		r.Data["releaseEvidence"] = f["reason"]
	case "adjust":
		difference, e := strconv.ParseInt(f["difference"], 10, 64)
		if e != nil || difference == 0 || difference < -1000000 || difference > 1000000 {
			return r, invalid("difference", say("Enter a nonzero whole adjustment up to one million units.", "Skriv et helt avvik som ikke er null, høyst én million enheter."))
		}
		if balance+difference < reserved || balance+difference < 0 {
			return r, invalid("difference", say("This would remove reserved goods or make stock negative.", "Dette ville fjernet reserverte varer eller gjort beholdningen negativ."))
		}
		if e = o.movement("adjustment", r.ID, r.ID, difference, f["reason"]); e != nil {
			return r, e
		}
	case "transfer":
		q, e := positive(f, "quantity", balance-reserved)
		if e != nil {
			return r, e
		}
		warehouse, e := o.sameKind(f["warehouse"], "warehouses")
		if e != nil {
			return r, e
		}
		if warehouse.ID == str(r.Data, "warehouse") {
			return r, invalid("warehouse", say("Choose another warehouse.", "Velg et annet lager."))
		}
		days, _, e := laneDays(o.db, r.Org, str(r.Data, "warehouse"), warehouse.ID)
		if e != nil {
			return r, e
		}
		arrival := workday(clock(), days).Format("2006-01-02")
		transfer, e := o.addNumbered("transfers", o.nameOf(str(r.Data, "product")), "in transit", r.ID, "", "", Object{"product": str(r.Data, "product"), "source": str(r.Data, "warehouse"), "warehouse": warehouse.ID, "quantity": q, "evidence": f["reason"], "shipped": todayString(), "expected": arrival})
		if e != nil {
			return r, e
		}
		if e = o.movement("transfer-out", r.ID, transfer.ID, -q, "Transfer dispatched"); e != nil {
			return r, e
		}
		if e = o.save(&r); e != nil {
			return r, e
		}
		return transfer, nil
	}
	return r, o.save(&r)
}

func (o Operation) receiveTransfer(r Record) (Record, error) {
	batch, e := o.addNumbered("stock", o.nameOf(str(r.Data, "product")), "available", r.ID, "", "", Object{"product": str(r.Data, "product"), "warehouse": str(r.Data, "warehouse"), "bin": "Receiving"})
	if e != nil {
		return r, e
	}
	if e = o.movement("transfer-in", batch.ID, r.ID, num(r.Data, "quantity"), "Transfer received"); e != nil {
		return r, e
	}
	r.Status = "received"
	r.Data["received"], r.Data["destinationBatch"] = todayString(), batch.ID
	r.Data["evidence"] = o.command.Fields["reason"]
	return r, o.save(&r)
}

func describeInt(n int64) string { return fmt.Sprintf("%d", n) }
