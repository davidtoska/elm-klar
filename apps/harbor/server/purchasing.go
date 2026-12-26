package main

// purchaseSums is what the lines of a purchase order, and what they still lack. The purchase itself has a
// quantity only when it was made with one.
func purchaseSums(r Record) (ordered, missing int64) {
	for _, l := range purchaseLinesWithIDs(r) {
		ordered += num(l, "quantity")
		missing += max(0, num(l, "quantity")-num(l, "received"))
	}
	return ordered, missing
}

func (o Operation) purchase(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "cancel-remainder":
		r.Status = "cancelled remainder"
		_, r.Data["cancelledQuantity"] = purchaseSums(r)
		if _, e := o.add("outbox", joined(say("Cancel remaining", "Avbestill resten"), r.Title), "queued", r.ID, "", r.Supplier, Object{"purchase": r.ID, "quantity": num(r.Data, "cancelledQuantity"), "reason": f["reason"], "operation": o.command.ID, "configuration": 1}); e != nil {
			return r, e
		}
	case "set-lines":
		return o.setPurchaseLines(r)
	case "receive-lines":
		return o.receiveLines(r)
	case "submit":
		r.Data["submittedBy"] = o.actor.ID
		steps, e := approvalSteps(o.db, r, clock())
		if e != nil {
			return r, e
		}
		if e = noSeat(steps); e != nil {
			return r, e
		}
		r.Status = "awaiting approval"
		clearReturn(&r)
		r.Data["approval"] = Object{"steps": steps}
	case "approve":
		if r.CreatedBy == o.actor.ID || str(r.Data, "requestedBy") == o.actor.ID {
			return r, fail(403, "independentReview", say("The purchase requester cannot approve it.", "Den som ba om innkjøpet, kan ikke godkjenne det."))
		}
		if e := o.decide(&r, clock()); e != nil {
			return r, e
		}
	case "reject":
		seated, e := o.seated(r, clock())
		if e != nil {
			return r, e
		}
		if !seated {
			return r, fail(403, "notASeat", say("Only the named people of the current step can return this purchase.", "Bare personene i det gjeldende trinnet kan returnere dette innkjøpet."))
		}
		r.Status = "draft"
		o.sendBack(&r, "returned")
		if e = o.notifyOf(r, "was returned for correction", "ble returnert for retting"); e != nil {
			return r, e
		}
	case "place":
		if str(r.Data, "approvedBy") == "" {
			return r, fail(409, "reviewRequired", say("Purchase approval is required.", "Innkjøpet må godkjennes først."))
		}
		r.Status = "placed"
		r.Data["placedAt"] = now()
		connector, e := getRecord(o.db, r.Org, r.Org+"-connector-supplier")
		if e != nil {
			return r, e
		}
		ordered, _ := purchaseSums(r)
		_, e = o.add("outbox", joined(say("Purchase placement", "Bestilling"), r.Title), "queued", r.ID, "", r.Supplier, Object{"purchase": r.ID, "operation": o.command.ID, "configuration": num(connector.Data, "configuration"), "quantity": ordered, "total": num(r.Data, "total"), "currency": str(r.Data, "currency"), "attempts": 0})
		if e != nil {
			return r, e
		}
	case "acknowledge":
		due, e := comingDate(f, "due")
		if e != nil {
			return r, e
		}
		r.Status = "acknowledged"
		r.Data["acknowledgedDue"] = due
	case "delay":
		_, due, e := o.laterDay(r)
		if e != nil {
			return r, e
		}
		if e = o.delayed(&r, due, f["reason"]); e != nil {
			return r, e
		}
	case "report-delay":
		var e error
		if r, e = o.reportDelay(r); e != nil {
			return r, e
		}
	case "receive":
		lines := purchaseLinesWithIDs(r)
		if len(lines) > 1 {
			return r, invalid("line", say("This purchase has several lines: receive it at the receiving desk.", "Innkjøpet har flere linjer: ta det imot i varemottaket."))
		}
		line := lines[0]
		q, e := positive(f, "quantity", num(line, "quantity")-num(line, "received"))
		if e != nil {
			return r, e
		}
		damaged, e := nonnegative(f, "damaged", q)
		if e != nil {
			return r, e
		}
		warehouse, e := o.sameKind(f["warehouse"], "warehouses")
		if e != nil {
			return r, e
		}
		receipt, e := o.add("receipts", joined(titleReceipt, r.Title), "posted", r.ID, r.Customer, r.Supplier, Object{"purchase": r.ID, "quantity": q, "damaged": damaged, "warehouse": warehouse.ID, "evidence": f["reason"]})
		if e != nil {
			return r, e
		}
		for _, part := range []struct {
			q      int64
			status string
		}{{q - damaged, "available"}, {damaged, "quarantined"}} {
			if part.q == 0 {
				continue
			}
			batch, e := o.addNumbered("stock", o.nameOf(str(line, "product")), part.status, receipt.ID, "", "", Object{"product": str(line, "product"), "warehouse": warehouse.ID, "bin": "Receiving", "purchase": r.ID})
			if e != nil {
				return r, e
			}
			if e = o.movement("receipt", batch.ID, receipt.ID, part.q, "Purchase receipt"); e != nil {
				return r, e
			}
		}
		line["received"] = num(line, "received") + q
		if len(objects(r.Data, "lines")) > 0 {
			r.Data["lines"] = []any{map[string]any(line)}
		}
		r.Data["received"] = num(line, "received")
		r.Status = "partially received"
		if num(line, "received") >= num(line, "quantity") {
			r.Status = "received"
		}
	}
	return r, o.save(&r)
}
