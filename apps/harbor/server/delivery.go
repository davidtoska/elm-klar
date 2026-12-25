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
				return r, fail(409, "heldBatch", say("A reserved batch is on hold. Resolve the hold before this delivery moves.", "Et reservert parti er sperret. Avklar sperren før leveringen går videre."))
			}
			return r, fail(409, "stockUnavailable", say("Not enough eligible reserved goods. Allocate stock or resolve the quality hold first.", "Det er ikke nok reserverte varer som kan leveres. Reserver mer, eller avklar kvalitetssperren først."))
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
					return r, fail(409, "stockUnavailable", say("Physical stock does not cover the shipment.", "Det er ikke nok varer på lageret til forsendelsen."))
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
			r.Data["dispatchEvidence"], r.Data["dispatchedAt"] = f["reason"], now()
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
					return r, fail(409, "overdelivery", say("The shipment exceeds this order line.", "Forsendelsen er større enn ordrelinjen."))
				}
				found = true
			}
		}
		if !found {
			return r, fail(409, "lineMissing", say("The order line no longer exists.", "Ordrelinjen finnes ikke lenger."))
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
		due, e := comingDate(f, "due")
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
		// A return made on the order counts too.
		returned, e := returnedByLine(o.db, order)
		if e != nil {
			return r, e
		}
		left := q - previous
		for _, l := range objects(order.Data, "lines") {
			if str(l, "id") == str(r.Data, "line") {
				left = min(left, num(l, "delivered")-returned[str(l, "id")])
			}
		}
		count, e := positive(f, "quantity", left)
		if e != nil {
			return r, e
		}
		return o.addNumbered("returns", o.nameOf(str(r.Data, "product")), "requested", r.ID, r.Customer, "", Object{"quantity": count, "product": str(r.Data, "product"), "order": order.ID, "line": str(r.Data, "line"), "evidence": f["reason"], "requestedAt": todayString()})
	}
	return r, o.save(&r)
}

// shipmentRow is a shipment in the list, with the name of its warehouse.
type shipmentRow struct {
	Row
	WarehouseTitle string `json:"warehouseTitle"`
}

func shipmentRows(db DB, a Actor, page any) (any, error) {
	items, ok := page.([]any)
	if !ok {
		return page, nil
	}
	names := map[string]string{}
	rows, e := db.Query(`SELECT id,title FROM records WHERE org=? AND kind='warehouses'`, a.Org)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	for rows.Next() {
		var id, title string
		if e = rows.Scan(&id, &title); e != nil {
			return nil, e
		}
		names[id] = lastPart(title)
	}
	out := make([]any, 0, len(items))
	for _, item := range items {
		row := item.(Row)
		out = append(out, shipmentRow{Row: row, WarehouseTitle: firstNonEmpty(names[row.Warehouse], row.Warehouse)})
	}
	return out, rows.Err()
}
