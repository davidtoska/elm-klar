package main

import "net/http"

// The supplier's portal (H40): what waits for the supplier, one request for an offer and one purchase.
// Like the customer's portal these are projections written field by field: no name of another supplier,
// no note of the buyer's own, nothing about the order or the approval behind a purchase.
// TestSupplierPortalScope walks every route.

// supplierCards are the cards of the home: requests without an answer, purchases to confirm, and open
// purchases by the day they are promised.
func supplierCards(db DB, a Actor) ([]Object, error) {
	cards := []Object{}
	requests, e := recordsWhere(db, `org=? AND kind='rfqs' AND status IN ('open','answered') AND (supplier=? OR EXISTS (SELECT 1 FROM json_each(records.data,'$.invited') i WHERE i.value=?)) ORDER BY date,id LIMIT 100`, a.Org, a.Scope, a.Scope)
	if e != nil {
		return nil, e
	}
	for _, r := range requests {
		own, e := ownOffers(db, a, r)
		if e != nil {
			return nil, e
		}
		card := Object{"kind": "request", "id": r.ID, "number": r.numberIn(db), "title": titleOf(db, a.Org, str(r.Data, "product"), r.Title), "status": "open", "total": int64(0), "currency": "NOK",
			"date": firstNonEmpty(str(r.Data, "due"), needDay(r)), "ordered": num(r.Data, "quantity"), "delivered": 0}
		for _, offer := range own {
			if str(offer, "status") == "submitted" {
				card["kind"], card["status"], card["total"], card["currency"] = "answered", "submitted", num(offer, "total"), str(offer, "currency")
			}
		}
		cards = append(cards, card)
	}
	purchases, e := recordsWhere(db, `org=? AND kind='purchases' AND supplier=? AND status IN ('placed','acknowledged','delayed','partially received') ORDER BY date,id LIMIT 100`, a.Org, a.Scope)
	if e != nil {
		return nil, e
	}
	for _, r := range purchases {
		kind := "purchase"
		if r.Status == "placed" {
			kind = "confirm"
		}
		view, e := purchaseView(db, a.Org, r, clock())
		if e != nil {
			return nil, e
		}
		cards = append(cards, Object{"kind": kind, "id": r.ID, "number": view["number"], "title": deliverTo(db, r), "status": r.Status, "total": view["total"], "currency": view["currency"],
			"date": view["due"], "ordered": view["quantity"], "delivered": view["received"]})
	}
	return cards, nil
}

func titleOf(db DB, org, id, otherwise string) string {
	if r, e := recordByID(db, org, id); e == nil {
		return r.Title
	}
	return otherwise
}

// deliverTo is the warehouse a purchase goes to: its own, else the one the order it is for ships from.
func deliverTo(db DB, purchase Record) string {
	id := str(purchase.Data, "warehouse")
	if id == "" {
		if order, e := recordByID(db, purchase.Org, firstNonEmpty(purchase.Parent, str(purchase.Data, "order"))); e == nil {
			id = shipsFrom(db, order)
		}
	}
	return titleOf(db, purchase.Org, id, "")
}

// requestStatus is the state as this supplier may know it: whether the others have answered, and who
// won, is the buyer's.
func requestStatus(rfq Record, own []Object) string {
	if !contains([]string{"open", "answered"}, rfq.Status) {
		return "closed"
	}
	for _, offer := range own {
		if str(offer, "status") == "submitted" {
			return "answered"
		}
	}
	return "open"
}

// ownOffers are the supplier's own offers on a request, the newest first.
func ownOffers(db DB, a Actor, rfq Record) ([]Object, error) {
	all, e := offersOf(db, rfq)
	if e != nil {
		return nil, e
	}
	out := []Object{}
	for i := len(all) - 1; i >= 0; i-- {
		if o := all[i]; o.Supplier == a.Scope {
			out = append(out, Object{"id": o.ID, "status": o.Status, "price": num(o.Data, "price"), "currency": firstNonEmpty(str(o.Data, "currency"), "NOK"), "shipping": num(o.Data, "shipping"),
				"total": num(o.Data, "total"), "minimum": num(o.Data, "minimum"), "quantity": num(o.Data, "quantity"), "due": str(o.Data, "due"), "validUntil": str(o.Data, "validUntil"), "remark": str(o.Data, "evidence")})
		}
	}
	return out, nil
}

// supplierRecord is the record of a supplier's portal route.
func (s *Server) supplierRecord(a Actor, id, kind string) (Record, error) {
	if a.Role != "supplier" {
		return Record{}, fail(403, "forbidden", say("This page is for suppliers.", "Denne siden er for leverandører."))
	}
	return s.portalRecord(a, id, kind)
}

// portalRequest answers P/portal-request/{id}.
func (s *Server) portalRequest(r *http.Request, a Actor, id string) (any, error) {
	rfq, e := s.supplierRecord(a, id, "rfqs")
	if e != nil {
		return nil, e
	}
	offers, e := ownOffers(s.store.db, a, rfq)
	if e != nil {
		return nil, e
	}
	out := Object{"id": rfq.ID, "revision": rfq.Revision, "number": rfq.numberIn(s.store.db), "title": rfq.Title, "status": requestStatus(rfq, offers), "product": rfq.Title, "sku": "", "unit": "", "warehouse": "",
		"quantity": num(rfq.Data, "quantity"), "needBy": needDay(rfq), "answerBy": str(rfq.Data, "due"), "message": str(rfq.Data, "notes"), "currency": "NOK", "offers": offers, "actions": s.portalActions(r, a, rfq)}
	if p, e := recordByID(s.store.db, a.Org, str(rfq.Data, "product")); e == nil {
		out["product"], out["sku"], out["unit"] = p.Title, str(p.Data, "sku"), str(p.Data, "unit")
	}
	// What the supplier charges in is the currency its offer is written in.
	if own, e := recordByID(s.store.db, a.Org, a.Scope); e == nil {
		out["currency"] = firstNonEmpty(str(own.Data, "currency"), "NOK")
	}
	if w, e := recordByID(s.store.db, a.Org, str(rfq.Data, "warehouse")); e == nil {
		out["warehouse"] = w.Title
	}
	return out, nil
}

// portalPurchase answers P/portal-purchase/{id}.
func (s *Server) portalPurchase(r *http.Request, a Actor, id string) (any, error) {
	purchase, e := s.supplierRecord(a, id, "purchases")
	if e != nil {
		return nil, e
	}
	view, e := purchaseView(s.store.db, a.Org, purchase, clock())
	if e != nil {
		return nil, e
	}
	lines := []Object{}
	for _, l := range objectsOf(view, "lines") {
		lines = append(lines, Object{"id": str(l, "id"), "sku": str(l, "sku"), "product": str(l, "title"), "quantity": num(l, "quantity"), "received": num(l, "received"), "price": num(l, "cost"), "amount": num(l, "amount")})
	}
	delays := []Object{}
	for _, d := range objects(purchase.Data, "delays") {
		delays = append(delays, Object{"from": str(d, "from"), "to": str(d, "to"), "reason": str(d, "reason"), "at": str(d, "at")})
	}
	return Object{"id": purchase.ID, "revision": purchase.Revision, "number": view["number"], "status": purchase.Status, "currency": view["currency"], "warehouse": deliverTo(s.store.db, purchase),
		"lines": lines, "sum": view["sum"], "shipping": view["shipping"], "total": view["total"], "ordered": view["quantity"], "received": view["received"],
		"due": view["due"], "asked": str(purchase.Data, "due"), "delays": delays, "actions": s.portalActions(r, a, purchase)}, nil
}

// promisedDay is the day the goods of a purchase are promised for now.
func promisedDay(r Record) string {
	return firstString(r.Data, "revisedDue", "acknowledgedDue", "due")
}

// laterDay reads the new day of a delay, whoever registers it: after the promised one, and not passed.
func (o Operation) laterDay(r Record) (promised, due string, e error) {
	promised = promisedDay(r)
	if due, e = dateValue(o.command.Fields, "due"); e == nil && (due <= promised || due < todayString()) {
		e = invalid("due", say("Give a day after the promised one (", "Oppgi en dag etter den som ble lovet (")+promised+say(") that has not passed.", "), og som ikke har passert."))
	}
	return promised, due, e
}

// reportDelay moves the promised day of a purchase, flags the order it serves and gives the buyer a task.
func (o Operation) reportDelay(r Record) (Record, error) {
	promised, due, e := o.laterDay(r)
	if e != nil {
		return r, e
	}
	reason := o.command.Fields["reason"]
	r.Data["delays"] = append(objects(r.Data, "delays"), Object{"from": promised, "to": due, "reason": reason, "at": now(), "by": o.actor.ID})
	if e = o.delayed(&r, due, reason); e != nil {
		return r, e
	}
	return r, o.delayTask(r, promised, due, reason)
}

// delayed is the consequence of any later date: the purchase and the order it serves say so. An order on
// hold keeps the reason it is held for.
func (o Operation) delayed(r *Record, due, reason string) error {
	r.Status = "delayed"
	r.Data["revisedDue"], r.Data["delayReason"] = due, reason
	id := firstNonEmpty(r.Parent, str(r.Data, "order"))
	if id == "" {
		return nil
	}
	order, e := getRecord(o.db, r.Org, id)
	if e != nil {
		return e
	}
	if order.Kind != "orders" || !contains([]string{"confirmed", "fulfilling"}, order.Status) {
		return nil
	}
	order.Data["exception"] = "supplier delay"
	return o.save(&order)
}

// delayTask gives the buyer one task per purchase: a second report changes the open one.
func (o Operation) delayTask(r Record, promised, due, reason string) error {
	var buyer string
	if e := o.db.QueryRow(`SELECT coalesce((SELECT actor FROM memberships WHERE org=?1 AND actor=?2 AND active=1),(SELECT actor FROM memberships WHERE org=?1 AND role='procurement' AND active=1 ORDER BY actor LIMIT 1),'')`, r.Org, ownerOf(o.db, r)).Scan(&buyer); e != nil || buyer == "" {
		return e
	}
	number := r.numberIn(o.db)
	notes := promised + " → " + due + ". " + reason
	open, e := recordsWhere(o.db, `org=? AND kind='work-items' AND parent=? AND json_extract(data,'$.delay')=1 AND status NOT IN ('done','cancelled') ORDER BY id LIMIT 1`, r.Org, r.ID)
	if e != nil {
		return e
	}
	if len(open) > 0 {
		open[0].Data["due"], open[0].Data["notes"] = todayString(), notes
		e = o.save(&open[0])
	} else {
		_, e = o.add("work-items", joined(titleLate, number), "ready", r.ID, "", r.Supplier, Object{"owner": buyer, "due": todayString(), "notes": notes, "delay": true, "purchase": r.ID, "dependencies": []string{}})
	}
	if e != nil {
		return e
	}
	return notifyOwner(o.db, o.command.ID, r, text(number+": the supplier delivers later, "+due, number+": leverandøren leverer senere, "+due))
}
