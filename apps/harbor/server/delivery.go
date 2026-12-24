package main

func (o Operation) eligibleReservations(order, product string) ([]Object, int64, error) {
	rows, e := o.db.Query(`SELECT x.id,x.batch,x.quantity FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=? AND x.quantity>0 AND b.status='available' AND b.product=? ORDER BY x.id`, o.actor.Org, order, product)
	if e != nil {
		return nil, 0, e
	}
	defer rows.Close()
	items := []Object{}
	var total int64
	for rows.Next() {
		var id, batch string
		var q int64
		if e = rows.Scan(&id, &batch, &q); e != nil {
			return nil, 0, e
		}
		items = append(items, Object{"id": id, "batch": batch, "quantity": q})
		total += q
	}
	return items, total, rows.Err()
}

func (o Operation) shipment(r Record) (Record, error) {
	f := o.command.Fields
	q := num(r.Data, "quantity")
	order, e := getRecord(o.db, r.Org, r.Parent)
	if e != nil {
		return r, e
	}
	switch o.command.Action {
	case "start-pick":
		return o.startPick(r)
	case "pack", "dispatch":
		if o.command.Action == "pack" && f["picks"] != "" {
			return o.packPicks(r, order)
		}
		items, total, e := o.shipmentPicks(r, order)
		if e != nil {
			return r, e
		}
		if total < q {
			if o.heldReserved(r) {
				return r, fail(409, "heldBatch", "A reserved batch is on hold. Resolve the hold before this delivery moves.")
			}
			return r, fail(409, "stockUnavailable", "Not enough eligible reserved goods. Allocate stock or resolve the quality hold first.")
		}
		if o.command.Action == "pack" {
			r.Status = "packed"
			r.Data["pickEvidence"] = f["reason"]
		} else {
			remaining := q
			allocations := []Object{}
			for _, item := range items {
				take := min(remaining, num(item, "quantity"))
				if take <= 0 {
					break
				}
				balance, _, e := stockBalance(o.db, r.Org, str(item, "batch"))
				if e != nil {
					return r, e
				}
				if balance < take {
					return r, fail(409, "stockUnavailable", "Physical stock does not cover the shipment.")
				}
				if _, e = o.db.Exec(`UPDATE reservations SET quantity=quantity-? WHERE id=? AND quantity>=?`, take, str(item, "id"), take); e != nil {
					return r, e
				}
				if e = o.movement("shipment", str(item, "batch"), r.ID, -take, "Shipment dispatched"); e != nil {
					return r, e
				}
				if e = o.touchOrder(r.Parent); e != nil {
					return r, e
				}
				allocations = append(allocations, Object{"batch": str(item, "batch"), "quantity": take})
				remaining -= take
			}
			r.Data["allocations"] = allocations
			r.Status = "dispatched"
			r.Data["dispatchEvidence"] = f["reason"]
			order.Status = "fulfilling"
			if e = o.save(&order); e != nil {
				return r, e
			}
		}
	case "deliver":
		r.Status = "delivered"
		r.Data["deliveryEvidence"] = f["reason"]
		r.Data["deliveredAt"] = now()
		lines := objects(order.Data, "lines")
		found := false
		for _, l := range lines {
			if str(l, "id") == str(r.Data, "line") {
				l["delivered"] = num(l, "delivered") + q
				if num(l, "delivered") > num(l, "quantity") {
					return r, fail(409, "overdelivery", "The shipment exceeds this order line.")
				}
				found = true
			}
		}
		if !found {
			return r, fail(409, "lineMissing", "The order line no longer exists.")
		}
		order.Data["lines"] = lines
		if deliveredQuantity(order) == orderedQuantity(order) {
			order.Status = "fulfilled"
			reason, e := o.lateReasonOf(order)
			if e != nil {
				return r, e
			}
			if reason != "" {
				order.Data["lateReason"] = reason
			}
		}
		if e = o.save(&order); e != nil {
			return r, e
		}
	case "fail-delivery":
		r.Status = "delivery failed"
		r.Data["failureEvidence"] = f["reason"]
	case "retry-delivery":
		due, e := dateValue(f, "due")
		if e != nil {
			return r, e
		}
		r.Data["revisedDue"] = due
		r.Status = "dispatched"
		r.Data["rescheduleReason"] = f["reason"]
	case "return":
		var previous int64
		if e = o.db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.quantity')),0) FROM records WHERE org=? AND kind='returns' AND parent=? AND status!='rejected'`, r.Org, r.ID).Scan(&previous); e != nil {
			return r, e
		}
		count, e := positive(f, "quantity", q-previous)
		if e != nil {
			return r, e
		}
		return o.add("returns", "Return · "+r.Title, "requested", r.ID, r.Customer, "", Object{"quantity": count, "product": str(r.Data, "product"), "order": order.ID, "line": str(r.Data, "line"), "evidence": f["reason"], "requestedAt": todayString()})
	}
	return r, o.save(&r)
}

func (o Operation) returnGoods(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "authorize":
		r.Status = "authorized"
		r.Data["authorization"] = f["reason"]
	case "receive":
		warehouse, e := o.sameKind(f["warehouse"], "warehouses")
		if e != nil {
			return r, e
		}
		batch, e := o.add("stock", "Returned · "+r.Title, "quarantined", r.ID, "", "", Object{"product": str(r.Data, "product"), "warehouse": warehouse.ID, "bin": "Returns"})
		if e != nil {
			return r, e
		}
		if e = o.movement("return", batch.ID, r.ID, num(r.Data, "quantity"), "Returned goods received"); e != nil {
			return r, e
		}
		r.Data["batch"] = batch.ID
		r.Status = "received"
	case "inspect":
		if !contains([]string{"restock", "repair", "replace", "reject"}, f["disposition"]) {
			return r, invalid("disposition", "Choose restock, repair, replace or reject.")
		}
		r.Status = "inspected"
		r.Data["disposition"] = f["disposition"]
		r.Data["inspection"] = f["reason"]
		if f["disposition"] == "restock" {
			batch, e := getRecord(o.db, r.Org, str(r.Data, "batch"))
			if e != nil {
				return r, e
			}
			batch.Status = "available"
			batch.Data["releaseEvidence"] = f["reason"]
			if e = o.save(&batch); e != nil {
				return r, e
			}
		}
		if f["disposition"] == "reject" {
			r.Status = "rejected"
		}
	case "credit":
		order, e := getRecord(o.db, r.Org, str(r.Data, "order"))
		if e != nil {
			return r, e
		}
		var amount int64
		for _, l := range objects(order.Data, "lines") {
			if str(l, "id") == str(r.Data, "line") {
				amount = (num(r.Data, "quantity")*num(l, "price")*(10000-num(l, "discount")) + 5000) / 10000
			}
		}
		if amount <= 0 {
			return r, fail(409, "evidenceMissing", "A delivered priced line is required for credit.")
		}
		var invoiceID string
		if e = o.db.QueryRow(`SELECT id FROM records WHERE org=? AND kind='invoices' AND parent=? AND json_extract(data,'$.direction')='customer'`, r.Org, order.ID).Scan(&invoiceID); e != nil {
			return r, fail(409, "invoiceMissing", "Issue the original invoice before posting a credit.")
		}
		credit, e := o.add("credits", "Credit · "+r.Title, "posted", invoiceID, r.Customer, "", Object{"amount": amount, "currency": str(order.Data, "currency"), "return": r.ID, "reason": f["reason"], "approvedBy": o.actor.ID})
		if e != nil {
			return r, e
		}
		r.Status = "resolved"
		r.Data["credit"] = credit.ID
	}
	return r, o.save(&r)
}
