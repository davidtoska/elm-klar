package main

import (
	"fmt"
	"strings"
)

func (o Operation) requestOffers(order Record) (Record, error) {
	f := o.command.Fields
	q, e := positive(f, "quantity", 1000000)
	if e != nil {
		return order, e
	}
	due, e := dateValue(f, "due")
	if e != nil {
		return order, e
	}
	lines := objects(order.Data, "lines")
	if len(lines) == 0 {
		return order, invalid("order", "The order has no lines.")
	}
	seen := map[string]bool{}
	var first Record
	for _, id := range strings.Split(f["suppliers"], ",") {
		id = strings.TrimSpace(id)
		if seen[id] {
			continue
		}
		seen[id] = true
		supplier, e := o.sameKind(id, "suppliers")
		if e != nil {
			return order, e
		}
		if supplier.Status != "active" {
			return order, invalid("suppliers", "Only active suppliers can be invited.")
		}
		rfq, e := o.add("rfqs", "RFQ · "+supplier.Title+" · "+order.Title, "open", order.ID, "", supplier.ID, Object{"order": order.ID, "product": str(lines[0], "product"), "quantity": q, "due": due, "currency": str(order.Data, "currency")})
		if e != nil {
			return order, e
		}
		if first.ID == "" {
			first = rfq
		}
	}
	if first.ID == "" {
		return order, invalid("suppliers", "Invite at least one supplier.")
	}
	return order, nil
}
func (o Operation) supplierOffer(r Record) (Record, error) {
	f := o.command.Fields
	q, e := positive(f, "quantity", 1000000)
	if e != nil {
		return r, e
	}
	price, e := positive(f, "price", 100000000)
	if e != nil {
		return r, e
	}
	minimum, e := positive(f, "minimum", 1000000)
	if e != nil {
		return r, e
	}
	shipping, e := nonnegative(f, "shipping", 100000000)
	if e != nil {
		return r, e
	}
	due, e := dateValue(f, "due")
	if e != nil {
		return r, e
	}
	if !contains([]string{"NOK", "EUR"}, f["currency"]) {
		return r, invalid("currency", "Choose NOK or EUR.")
	}
	if until := f["validUntil"]; until != "" && until < todayString() {
		return r, invalid("validUntil", "The date is in the past.")
	}
	supplier := r.Supplier
	if supplier == "" {
		if supplier = o.actor.Scope; o.actor.Role != "supplier" {
			supplier = f["supplier"]
		}
		if !contains(invitedTo(r), supplier) {
			return r, invalid("supplier", "Choose one of the invited suppliers.")
		}
	}
	party, e := getRecord(o.db, r.Org, supplier)
	if e != nil {
		return r, e
	}
	if e = o.replaceOffer(r, supplier); e != nil {
		return r, e
	}
	title := "Offer · " + r.Title
	if r.Supplier == "" {
		title = party.Title + " · " + r.Title
	}
	offer, e := o.add("offers", title, "submitted", r.ID, "", supplier, Object{"order": str(r.Data, "order"), "rfq": r.ID, "product": str(r.Data, "product"), "quantity": q, "minimum": minimum, "price": price, "shipping": shipping, "total": q*price + shipping, "currency": f["currency"], "due": due, "validUntil": f["validUntil"], "evidence": f["reason"]})
	if e != nil {
		return r, e
	}
	answered, e := o.allAnswered(r)
	if e != nil {
		return r, e
	}
	r.Status = "open"
	if answered {
		r.Status = "answered"
	}
	if r.Supplier != "" {
		r.Data["offer"] = offer.ID
	}
	if e = o.save(&r); e != nil {
		return r, e
	}
	return offer, nil
}
func (o Operation) chooseOffer(order Record) (Record, error) {
	f := o.command.Fields
	offer, e := o.sameKind(f["offer"], "offers")
	if e != nil {
		return order, e
	}
	if str(offer.Data, "order") != order.ID || offer.Status != "submitted" {
		return order, invalid("offer", "Choose a current offer for this order.")
	}
	q, e := positive(f, "quantity", num(offer.Data, "quantity"))
	if e != nil {
		return order, e
	}
	if q < num(offer.Data, "minimum") {
		return order, invalid("quantity", "This quantity is below the supplier's minimum order.")
	}
	short, e := o.shortage(order)
	if e != nil {
		return order, e
	}
	if q > short {
		return order, invalid("quantity", "This exceeds the remaining shortage after existing purchases.")
	}
	p, e := o.sameKind(str(offer.Data, "product"), "products")
	if e != nil {
		return order, e
	}
	if p.Status != "active" {
		return order, invalid("offer", "Discontinued products cannot fulfill new purchases.")
	}
	if str(offer.Data, "due") > str(order.Data, "due") {
		if laterAccepted(order, "", str(offer.Data, "due")) < q {
			return order, invalid("offer", "This offer misses the original delivery date. Obtain a customer-accepted site-specific change first.")
		}
	}
	currency := str(offer.Data, "currency")
	total := q*num(offer.Data, "price") + num(offer.Data, "shipping")
	normalized := total
	if currency != str(order.Data, "currency") {
		if currency == "EUR" {
			normalized = (total*115 + 5) / 10
		} else {
			normalized = (total*10 + 57) / 115
		}
	}
	purchase, e := o.add("purchases", "Purchase · "+offer.Title, "draft", order.ID, order.Customer, offer.Supplier, Object{"product": p.ID, "quantity": q, "received": 0, "cost": num(offer.Data, "price"), "shipping": num(offer.Data, "shipping"), "total": total, "currency": currency, "comparisonTotal": normalized, "comparisonCurrency": str(order.Data, "currency"), "exchangeRate": "fixture-v1: EUR 1 = NOK 11.50", "due": str(offer.Data, "due"), "order": order.ID, "requestedBy": o.actor.ID, "offer": offer.ID, "offerRevision": offer.Revision, "selectionReason": f["reason"]})
	if e != nil {
		return order, e
	}
	offer.Status = "selected"
	if e = o.save(&offer); e != nil {
		return order, e
	}
	return purchase, nil
}

func (o Operation) prepareChange(order Record) (Record, error) {
	f := o.command.Fields
	var line Object
	for _, l := range objects(order.Data, "lines") {
		if str(l, "id") == f["line"] {
			line = l
		}
	}
	if line == nil {
		return order, invalid("line", "Choose an existing delivery line.")
	}
	q, e := positive(f, "quantity", num(line, "quantity")-num(line, "delivered"))
	if e != nil {
		return order, e
	}
	due, e := dateValue(f, "due")
	if e != nil {
		return order, e
	}
	if due <= str(order.Data, "due") {
		return order, invalid("due", "A later delivery change must name a date after the original promise.")
	}
	return o.add("order-changes", "Change · "+str(line, "site")+" · "+order.Title, "commercial review", order.ID, order.Customer, "", Object{"order": order.ID, "targetRevision": order.Revision, "line": f["line"], "site": str(line, "site"), "quantity": q, "before": str(order.Data, "due"), "due": due, "reason": f["reason"], "proposer": o.actor.ID})
}
func (o Operation) orderChange(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "reject":
		r.Status = "rejected"
		r.Data["decision"] = f["reason"]
	case "commercial-review":
		if r.CreatedBy == o.actor.ID {
			return r, fail(403, "independentReview", "The proposer cannot approve this change.")
		}
		r.Status = "planning review"
		r.Data["commercialReviewer"] = o.actor.ID
		r.Data["commercialReason"] = f["reason"]
	case "planning-review":
		if r.CreatedBy == o.actor.ID {
			return r, fail(403, "independentReview", "The proposer cannot approve their own plan.")
		}
		r.Status = "awaiting customer"
		r.Data["planningReviewer"] = o.actor.ID
		r.Data["planningReason"] = f["reason"]
	case "accept":
		order, e := getRecord(o.db, r.Org, r.Parent)
		if e != nil {
			return r, e
		}
		if int64(order.Revision) != num(r.Data, "targetRevision") {
			return r, conflictWith(o.actor, order, "The order changed after this proposal. Prepare a fresh change for review.")
		}
		if order.Customer != o.actor.Scope {
			return r, fail(403, "scope", "Only the customer's contact may accept this change.")
		}
		lines := objects(order.Data, "lines")
		found := false
		for _, line := range lines {
			if str(line, "id") == str(r.Data, "line") {
				line["revisedDue"] = str(r.Data, "due")
				line["lateQuantity"] = num(r.Data, "quantity")
				found = true
			}
		}
		if !found {
			return r, invalid("line", "The reviewed line is no longer present.")
		}
		order.Data["lines"] = lines
		order.Data["exception"] = "customer-approved schedule change"
		if e = o.save(&order); e != nil {
			return r, e
		}
		r.Status = "accepted"
		r.Data["acceptedBy"] = o.actor.ID
		r.Data["appliedRevision"] = order.Revision
	}
	return r, o.save(&r)
}

func (o Operation) splitHold(r Record) (Record, error) {
	f := o.command.Fields
	balance, _, e := stockBalance(o.db, r.Org, r.ID)
	if e != nil {
		return r, e
	}
	q, e := positive(f, "quantity", balance)
	if e != nil {
		return r, e
	}
	held, e := o.add("stock", "Held portion · "+r.Title, "quarantined", r.ID, "", "", Object{"product": str(r.Data, "product"), "warehouse": str(r.Data, "warehouse"), "bin": str(r.Data, "bin"), "holdReason": f["reason"]})
	if e != nil {
		return r, e
	}
	if e = o.movement("split", r.ID, held.ID, -q, "Split quality hold"); e != nil {
		return r, e
	}
	if e = o.movement("split", held.ID, held.ID, q, "Split quality hold"); e != nil {
		return r, e
	}
	rows, e := o.db.Query(`SELECT id,order_id,quantity FROM reservations WHERE org=? AND batch=? AND quantity>0 ORDER BY id`, r.Org, r.ID)
	if e != nil {
		return r, e
	}
	items := []Object{}
	for rows.Next() {
		var id, order string
		var quantity int64
		if e = rows.Scan(&id, &order, &quantity); e != nil {
			rows.Close()
			return r, e
		}
		items = append(items, Object{"id": id, "order": order, "quantity": quantity})
	}
	e = rows.Err()
	rows.Close()
	if e != nil {
		return r, e
	}
	var total int64
	for _, item := range items {
		total += num(item, "quantity")
	}
	move := max(0, total-(balance-q))
	for _, item := range items {
		count := min(move, num(item, "quantity"))
		if count <= 0 {
			break
		}
		if _, e = o.db.Exec(`UPDATE reservations SET quantity=quantity-? WHERE id=?`, count, str(item, "id")); e != nil {
			return r, e
		}
		if _, e = o.db.Exec(`INSERT INTO reservations(id,org,batch,order_id,quantity) VALUES(?,?,?,?,?)`, newID("reservation"), r.Org, held.ID, str(item, "order"), count); e != nil {
			return r, e
		}
		move -= count
		if e = o.touchOrder(str(item, "order")); e != nil {
			return r, e
		}
	}
	o.touchBatch(r.ID)
	o.touchBatch(held.ID)
	if e = o.save(&r); e != nil {
		return r, e
	}
	return held, nil
}

func offerSummary(r Record) string {
	return fmt.Sprintf("%d units · %s · due %s", num(r.Data, "quantity"), humanAmount(num(r.Data, "total"), str(r.Data, "currency")), str(r.Data, "due"))
}
