package main

import (
	"strings"
)

func lineTotal(lines []Object) int64 {
	var total int64
	for _, l := range lines {
		total += (num(l, "quantity")*num(l, "price")*(10000-num(l, "discount")) + 5000) / 10000
	}
	return total
}

func orderedQuantity(r Record) int64 {
	var n int64
	for _, l := range objects(r.Data, "lines") {
		n += num(l, "quantity")
	}
	return n
}

func deliveredQuantity(r Record) int64 {
	var n int64
	for _, l := range objects(r.Data, "lines") {
		n += num(l, "delivered")
	}
	return n
}

func (o Operation) validateQuote(r Record) error {
	c, e := o.sameKind(r.Customer, "customers")
	if e != nil {
		return e
	}
	sites := objects(c.Data, "sites")
	lines := objects(r.Data, "lines")
	if len(lines) == 0 {
		return invalid("lines", say("Add at least one line.", "Legg til minst én linje."))
	}
	problems := map[string]string{}
	for _, l := range lines {
		key := "line:" + str(l, "id")
		p, e := o.sameKind(str(l, "product"), "products")
		if e != nil || p.Status != "active" {
			problems[key] = say("The product must be active.", "Produktet må være aktivt.")
		}
		if num(l, "quantity") < 1 || num(l, "price") < 1 {
			problems[key] = say("Quantity and price must be positive.", "Antall og pris må være over null.")
		}
		found := false
		for _, site := range sites {
			if str(site, "id") == str(l, "site") {
				found = true
				if strings.TrimSpace(str(site, "contact")) == "" {
					problems[key] = say("Add a site contact for ", "Legg til en stedskontakt for ") + str(site, "name") + say(" on the customer record.", " på kundekortet.")
				}
			}
		}
		if !found {
			problems[key] = say("Unknown delivery site.", "Ukjent leveringssted.")
		}
	}
	if len(problems) > 0 {
		return &Problem{Status: 422, Code: "validation", Message: say("Correct the quotation lines and missing site contacts before review.", "Rett tilbudslinjene og legg til stedskontaktene som mangler, før kontrollen."), Fields: problems}
	}
	return nil
}

// noValidity refuses an offer without a last day: the customer must know how long it stands.
func noValidity() error {
	return fail(422, "validUntil", say("Set how long the offer is valid (Edit terms) before it goes on.", "Oppgi hvor lenge tilbudet gjelder (Endre vilkår) før det går videre."))
}

func (o Operation) quotation(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "set-lines":
		return o.setLines(r)
	case "edit-header":
		return o.editHeader(r)
	case "new-revision":
		return o.newRevision(r)
	case "edit-line":
		q, e := positive(f, "quantity", 1000000)
		if e != nil {
			return r, e
		}
		price, e := amountOf(f, "price", 100000000, str(r.Data, "currency"))
		if e != nil {
			return r, e
		}
		discount, e := discountValue(f, "discount")
		if e != nil {
			return r, e
		}
		lines := objects(r.Data, "lines")
		found := false
		for _, l := range lines {
			if str(l, "id") == f["line"] {
				l["quantity"] = q
				l["price"] = price
				l["discount"] = discount
				found = true
			}
		}
		if !found {
			return r, invalid("line", say("Choose an existing line.", "Velg en linje som finnes."))
		}
		r.Data["lines"] = lines
		r.Data["total"] = lineTotal(lines)
		r.Data["quantity"] = orderedQuantity(r)
		r.Status = "draft"
		delete(r.Data, "approvedBy")
		delete(r.Data, "approvedRevision")
	case "submit":
		if e := o.validateQuote(r); e != nil {
			return r, e
		}
		if str(r.Data, "validUntil") == "" {
			return r, noValidity()
		}
		r.Data["submittedBy"] = o.actor.ID
		steps, e := approvalSteps(o.db, r, clock())
		if e != nil {
			return r, e
		}
		if e = noSeat(steps); e != nil {
			return r, e
		}
		r.Status = "in review"
		clearReturn(&r)
		delete(r.Data, "lostReason")
		r.Data["approval"] = Object{"steps": steps}
	case "approve":
		if r.CreatedBy == o.actor.ID || str(r.Data, "submittedBy") == o.actor.ID {
			return r, fail(403, "independentReview", say("The preparer cannot approve their own offer.", "Den som laget tilbudet, kan ikke godkjenne det selv."))
		}
		if e := o.validateQuote(r); e != nil {
			return r, e
		}
		if e := o.decide(&r, clock()); e != nil {
			return r, e
		}
	case "reject", "decline":
		if !contains(lostReasonCodes, f["reasonCode"]) {
			return r, invalid("reasonCode", say("Choose a reason code.", "Velg en årsakskode."))
		}
		if f["reasonCode"] == "other" && strings.TrimSpace(f["reason"]) == "" {
			return r, invalid("reason", say("Describe the reason when the code is Other.", "Beskriv årsaken når koden er Annet."))
		}
		if o.command.Action == "decline" && o.actor.Role == "customer" && r.Customer != o.actor.Scope {
			return r, fail(403, "scope", say("Only the customer's authorized contact may decline.", "Bare kundens kontakt kan takke nei."))
		}
		r.Status = map[string]string{"reject": "rejected", "decline": "declined"}[o.command.Action]
		r.Data["lostReason"] = f["reasonCode"]
		if o.command.Action == "decline" {
			r.Data["reviewReason"], r.Data["declinedBy"] = strings.TrimSpace(f["reason"]), o.actor.ID
			delete(r.Data, "approval")
			if e := o.tellPreparer(r, "was declined", "ble avslått", firstNonEmpty(strings.TrimSpace(f["reason"]), codeName(f["reasonCode"]))); e != nil {
				return r, e
			}
			break
		}
		o.sendBack(&r, "returned")
		if e := o.notifyOf(r, "was returned for correction", "ble returnert for retting"); e != nil {
			return r, e
		}
	case "ask-change":
		if r.Customer != o.actor.Scope {
			return r, fail(403, "scope", say("Only the customer's authorized contact may ask for a change.", "Bare kundens kontakt kan be om en endring."))
		}
		message := strings.TrimSpace(f["message"])
		if message == "" {
			return r, invalid("message", say("Say what should change.", "Si hva som bør endres."))
		}
		backToDraft(&r)
		delete(r.Data, "sentAt")
		r.Data["changeRequest"] = Object{"text": message, "by": o.actor.ID, "byName": o.actor.Name, "at": now(), "revision": r.Revision}
		if e := o.tellPreparer(r, "came back: the customer asks for a change", "kom tilbake: kunden ber om en endring", message); e != nil {
			return r, e
		}
	case "send":
		if str(r.Data, "validUntil") == "" {
			return r, noValidity()
		}
		delete(r.Data, "changeRequest")
		if str(r.Data, "approvedBy") == "" || num(r.Data, "approvedTotal") != num(r.Data, "total") {
			return r, fail(409, "reviewRequired", say("The exact quotation needs independent approval.", "Akkurat dette tilbudet må godkjennes av en annen først."))
		}
		r.Status = "sent"
		r.Data["sentAt"] = now()
	case "accept":
		if o.actor.Role != systemActor && r.Customer != o.actor.Scope {
			return r, fail(403, "scope", say("Only the customer's authorized contact may accept.", "Bare kundens kontakt kan akseptere."))
		}
		r.Status = "accepted"
		r.Data["acceptedBy"] = o.actor.ID
		r.Data["acceptedAt"] = now()
		if e := o.save(&r); e != nil {
			return r, e
		}
		data := clone(r.Data)
		data["quotation"] = r.ID
		data["quotationRevision"] = r.Revision
		data["financial"] = "not invoiced"
		data["exception"] = "none"
		for _, k := range []string{"number", "previous", "revisionNumber", "validUntil", "approval", "changeRequest", "sentAt", "supersededBy", "underFloor", "underFloorLines", "reviewReason"} {
			delete(data, k)
		}
		order, e := o.addNumbered("orders", o.nameOf(r.Customer), "confirmed", r.ID, r.Customer, "", data)
		if e != nil {
			return r, e
		}
		if e = o.promise(&order, true); e != nil {
			return r, e
		}
		return order, nil
	}
	return r, o.save(&r)
}

func (o Operation) order(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "confirm":
		return o.confirmOrder(r)
	case "amend-lines":
		return o.amendLines(r)
	case "copy":
		return o.copyOrder(r)
	case "release-credit":
		return o.releaseCredit(r)
	case "release-reservation", "move-reservation":
		return o.changeReservation(r)
	case "rfq":
		return o.requestOffers(r)
	case "choose-offer":
		return o.chooseOffer(r)
	case "change":
		return o.prepareChange(r)
	case "review-recovery":
		return o.reviewRecovery(r)
	case "release":
		if e := o.releaseOrder(r); e != nil {
			return r, e
		}
	case "reserve":
		if changed, e := o.reserveMore(&r); e != nil || !changed {
			return r, e // nothing is free for the order: it stays as it is
		}
	case "purchase":
		short, e := o.shortage(r)
		if e != nil {
			return r, e
		}
		q, e := positive(f, "quantity", short)
		if e != nil {
			return r, e
		}
		supplier, e := o.sameKind(f["supplier"], "suppliers")
		if e != nil {
			return r, e
		}
		cost, e := amountOf(f, "cost", 100000000, str(r.Data, "currency"))
		if e != nil {
			return r, e
		}
		due, e := comingDate(f, "due")
		if e != nil {
			return r, e
		}
		lines := objects(r.Data, "lines")
		if len(lines) == 0 {
			return r, invalid("order", say("No order lines.", "Ingen ordrelinjer."))
		}
		product := str(lines[0], "product")
		for _, l := range lines {
			if str(l, "product") != product {
				return r, invalid("order", say("This purchase action currently supports a single product per order. Split the purchase explicitly.", "Denne innkjøpshandlingen støtter ett produkt per ordre. Del opp innkjøpet selv."))
			}
		}
		warehouse, e := o.shortageWarehouse(r)
		if e != nil {
			return r, e
		}
		return o.addNumbered("purchases", supplier.Title, "draft", r.ID, r.Customer, supplier.ID, Object{"warehouse": warehouse, "product": product, "quantity": q, "received": 0, "cost": cost, "total": q * cost, "currency": str(r.Data, "currency"), "due": due, "order": r.ID, "requestedBy": o.actor.ID})
	case "shipment":
		var line Object
		for _, l := range objects(r.Data, "lines") {
			if str(l, "id") == f["line"] {
				line = l
			}
		}
		if line == nil {
			return r, invalid("line", say("Choose an order line.", "Velg en ordrelinje."))
		}
		planned, e := plannedShipments(o.db, r.Org, r.ID, f["line"], "", "")
		if e != nil {
			return r, e
		}
		q, e := positive(f, "quantity", num(line, "quantity")-planned)
		if e != nil {
			return r, e
		}
		due := f["due"]
		if due == "" {
			due = str(r.Data, "due")
		}
		if _, e := dateValue(map[string]string{"due": due}, "due"); e != nil {
			return r, e
		}
		late := due > str(r.Data, "due")
		limit := num(line, "quantity") - num(line, "lateQuantity")
		condition := "<="
		if late {
			if due != str(line, "revisedDue") {
				return r, invalid("due", say("This site has not accepted that later delivery date.", "Stedet har ikke akseptert den senere leveringsdatoen."))
			}
			limit = num(line, "lateQuantity")
			condition = ">"
		}
		scheduled, e := plannedShipments(o.db, r.Org, r.ID, f["line"], condition, str(r.Data, "due"))
		if e != nil {
			return r, e
		}
		if q+scheduled > limit {
			return r, invalid("quantity", say("This exceeds the accepted quantity for this site's selected delivery date.", "Dette er mer enn det avtalte antallet for stedet på den valgte leveringsdatoen."))
		}
		return o.addNumbered("shipments", joined(o.nameOf(r.Customer), o.siteName(r, str(line, "site"))), "planned", r.ID, r.Customer, "", Object{"order": r.ID, "line": f["line"], "product": str(line, "product"), "site": str(line, "site"), "quantity": q, "due": due})
	case "project":
		var n int
		if e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='projects' AND parent=?`, r.Org, r.ID).Scan(&n); e != nil {
			return r, e
		}
		if n > 0 {
			return r, fail(409, "exists", say("This order already has an installation project.", "Ordren har alt et monteringsprosjekt."))
		}
		project, e := o.addNumbered("projects", joined(titleProject, o.nameOf(r.Customer)), "planned", r.ID, r.Customer, "", Object{"due": str(r.Data, "due"), "owner": "alex"})
		if e != nil {
			return r, e
		}
		for _, l := range objects(r.Data, "lines") {
			if _, e = o.addNumbered("work-items", joined(titleInstall, o.siteName(r, str(l, "site"))), "ready", project.ID, r.Customer, "", Object{"owner": "alex", "due": str(r.Data, "due"), "site": str(l, "site"), "installation": 1, "order": r.ID, "dependencies": []string{}}); e != nil {
				return r, e
			}
		}
		return project, nil
	case "invoice":
		var n int
		if e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='invoices' AND parent=? AND json_extract(data,'$.direction')='customer'`, r.Org, r.ID).Scan(&n); e != nil {
			return r, e
		}
		if n > 0 {
			return r, fail(409, "exists", say("This order has already been invoiced.", "Ordren er alt fakturert."))
		}
		invoice, e := o.issueInvoice(&r)
		if e != nil {
			return r, e
		}
		r.Data["financial"] = "invoiced"
		if e = o.save(&r); e != nil {
			return r, e
		}
		return invoice, o.tellCustomer(invoice, r)
	case "cancel-remainder":
		var active int
		if e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='shipments' AND parent=? AND status NOT IN ('delivered','cancelled')`, r.Org, r.ID).Scan(&active); e != nil {
			return r, e
		}
		if active > 0 {
			return r, fail(409, "shipmentsActive", say("Resolve active shipments before cancelling the remainder.", "Avslutt aktive forsendelser før resten avbestilles."))
		}
		if _, e := o.db.Exec(`UPDATE reservations SET quantity=0 WHERE org=? AND order_id=?`, r.Org, r.ID); e != nil {
			return r, e
		}
		if e := o.touchOrder(r.ID); e != nil {
			return r, e
		}
		r.Status = "cancelled"
		r.Data["cancelReason"] = f["reason"]
		r.Data["exception"], r.Data["unallocated"] = "none", 0 // nothing is waited for any more
	}
	return r, o.save(&r)
}

// plannedShipments sums the quantity of the live shipments of one order line, optionally only
// those whose due date is "<=" or ">" the given date. Shipments per order are few, so the
// sum runs in Go over the child records (parent is a column) instead of reading data in SQL.
func plannedShipments(db DB, org, order, line, condition, due string) (int64, error) {
	list, e := recordsWhere(db, "org=? AND kind='shipments' AND parent=? AND status!='cancelled'", org, order)
	if e != nil {
		return 0, e
	}
	var total int64
	for _, sh := range list {
		if str(sh.Data, "line") != line {
			continue
		}
		if condition == "<=" && !(str(sh.Data, "due") <= due) || condition == ">" && !(str(sh.Data, "due") > due) {
			continue
		}
		total += num(sh.Data, "quantity")
	}
	return total, nil
}
