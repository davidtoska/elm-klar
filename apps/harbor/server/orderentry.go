package main

import (
	"encoding/json"
	"strconv"
	"strings"
	"time"
)

// Order entry, amendment and the credit limit (H27, signature G). An order can start without a
// quotation (`create`, or `copy` of another order): a draft whose lines are entered with
// `amend-lines` and which `confirm` turns into a promise. Only a confirmed order reserves stock.

// An order without a quotation has no approval behind it, so its new prices stay inside what a
// quotation needs no manager for: a discount of 15 % at most, and the margin floor of the lines.
const directDiscountBp = 1500

func orderActions() []Action {
	return []Action{
		entry("confirm", text("Confirm order", "Bekreft ordre"), text("Promise the lines to the customer and reserve what is in stock. An order over the customer's credit limit waits for finance.", "Lov linjene til kunden og reserver det som er på lager. En ordre over kundens kredittgrense venter på økonomi."), "sales", "draft"),
		entry("amend-lines", text("Amend lines", "Endre linjer"), text("Replace the lines of the order. A line with a planned delivery stays as it is.", "Erstatt linjene i ordren. En linje med planlagt leveranse blir som den er."), "sales", "draft|confirmed", field("lines", say("Lines (JSON)", "Linjer (JSON)"), "[{id,product,site,quantity,price,discount,due}]").is("json")),
		entry("copy", text("Copy to new order", "Kopier til ny ordre"), text("A new draft with the same lines and the prices of today.", "Et nytt utkast med de samme linjene og dagens priser."), "sales", "draft|confirmed|fulfilling|on hold|fulfilled|completed|cancelled"),
		entry("release-credit", text("Release from credit hold", "Frigi fra kredittstopp"), text("Confirm the order although it is over the credit limit, and reserve the stock. The reason stays in the history.", "Bekreft ordren selv om den er over kredittgrensen, og reserver varene. Begrunnelsen blir i historikken."), "finance manager", "on hold", reasonField),
	}
}

func createOrderAction() Action {
	return entry("create", text("New order", "Ny ordre"), text("An empty draft for a customer who orders without a quotation; add lines on the order.", "Et tomt utkast for en kunde som bestiller uten tilbud; legg til linjer på ordren."), "sales", "",
		field("customer", say("Customer", "Kunde"), "").lookup("customers"), dateField, optional("title", say("Title", "Tittel"), say("The customer's name when it is empty.", "Kundens navn når feltet er tomt.")).is("text"))
}

func (o Operation) createOrder() (Record, error) {
	f := o.command.Fields
	c, e := o.sameKind(f["customer"], "customers")
	if e != nil {
		return Record{}, invalid("customer", say("Choose a customer.", "Velg en kunde."))
	}
	due, e := dateValue(f, "due")
	if e != nil {
		return Record{}, e
	}
	if due < clock().Format("2006-01-02") {
		return Record{}, invalid("due", say("The delivery date is in the past.", "Leveringsdatoen har passert."))
	}
	return o.newOrder(c, firstNonEmpty(strings.TrimSpace(f["title"]), "Order · "+c.Title), due, []Object{})
}

func (o Operation) newOrder(c Record, title, due string, lines []Object) (Record, error) {
	data := Object{"lines": lines, "total": lineTotal(lines), "currency": firstNonEmpty(str(c.Data, "currency"), "NOK"), "due": due, "warehouse": str(c.Data, "warehouse"),
		"paymentTerms": num(c.Data, "paymentTerms"), "financial": "not invoiced", "exception": "none", "owner": o.actor.ID, "direct": true}
	r := Record{Data: data}
	data["quantity"] = orderedQuantity(r)
	return o.add("orders", title, "draft", "", c.ID, "", data)
}

// copyOrder makes a draft of the same products, places and quantities. The prices are resolved
// again; a wanted date that has passed is left out. A discontinued product stays in the draft, where
// `confirm` names it.
func (o Operation) copyOrder(r Record) (Record, error) {
	c, e := o.sameKind(r.Customer, "customers")
	if e != nil {
		return r, e
	}
	today := clock().Format("2006-01-02")
	lines := []Object{}
	for i, l := range objects(r.Data, "lines") {
		p, e := o.sameKind(str(l, "product"), "products")
		if e != nil {
			return r, e
		}
		price, list, from := num(p.Data, "price"), "", ""
		if resolved, ok, e := resolvePrice(o.db, r.Org, str(c.Data, "priceList"), p.ID, today); e != nil {
			return r, e
		} else if ok {
			price, list, from = resolved.Price, resolved.List, resolved.ValidFrom
		}
		vat := num(p.Data, "vatBp")
		if str(c.Data, "vat") == "exempt" {
			vat = 0
		}
		lines = append(lines, Object{"id": newID("line"), "position": i + 1, "product": p.ID, "site": str(l, "site"), "quantity": num(l, "quantity"), "price": price, "discount": int64(0), "due": "",
			"net": lineNet(num(l, "quantity"), price, 0), "vatBp": vat, "cost": num(p.Data, "cost"), "priceList": list, "priceFrom": from, "delivered": 0})
	}
	if len(lines) == 0 {
		return r, fail(409, "empty", say("This order has no lines to copy.", "Ordren har ingen linjer å kopiere."))
	}
	return o.newOrder(c, "Order · "+c.Title, workday(clock(), 10).Format("2006-01-02"), lines)
}

// confirmOrder promises a draft: every line must be deliverable, then the credit rule decides.
func (o Operation) confirmOrder(r Record) (Record, error) {
	if e := o.validateQuote(r); e != nil {
		if p, ok := e.(*Problem); ok && p.Code == "validation" && len(p.Fields) > 0 && p.Fields["lines"] == "" {
			// Said in one message: the confirm form has no field for a line.
			reasons := []string{}
			for i, l := range objects(r.Data, "lines") {
				if reason := p.Fields["line:"+str(l, "id")]; reason != "" {
					reasons = append(reasons, say("Line ", "Linje ")+strconv.Itoa(i+1)+": "+reason)
				}
			}
			return r, fail(422, "lines", strings.Join(reasons, " "))
		} else if ok && p.Fields["lines"] != "" {
			return r, fail(422, "lines", p.Fields["lines"])
		}
		return r, e
	}
	if str(r.Data, "due") < clock().Format("2006-01-02") {
		return r, fail(422, "due", say("The delivery date has passed. Copy the order to get a new date.", "Leveringsdatoen har passert. Kopier ordren for å få en ny dato."))
	}
	r.Data["placedAt"] = now()
	return r, o.promise(&r, true)
}

// promise is the step every new or grown order takes: over the credit limit it waits on hold and
// nothing more is reserved; else it is confirmed and reserves.
func (o Operation) promise(r *Record, check bool) error {
	r.Status = "confirmed"
	if check {
		over, e := o.overCredit(*r)
		if e != nil {
			return e
		}
		if over {
			r.Status = "on hold"
			r.Data["exception"] = "credit"
			return o.save(r)
		}
	}
	if str(r.Data, "exception") == "credit" {
		r.Data["exception"] = "none"
	}
	if e := o.allocate(r); e != nil {
		return e
	}
	return o.save(r)
}

// overCredit is the credit rule: what the customer owes and has ordered, with this order as it is
// now, against the limit (0 is no limit). A customer on hold is over it whatever the sum.
func (o Operation) overCredit(r Record) (bool, error) {
	customer, e := o.sameKind(r.Customer, "customers")
	if e != nil {
		return false, e
	}
	if customer.Status == "on hold" {
		return true, nil
	}
	limit := num(customer.Data, "creditLimit")
	if limit == 0 {
		return false, nil
	}
	exposure, e := customerExposure(o.db, r.Org, customer)
	if e != nil {
		return false, e
	}
	gross := func(amount int64) int64 {
		if str(customer.Data, "vat") == "exempt" {
			return amount
		}
		return amount + amount/4
	}
	// The order as it is stored is part of the exposure already when it was confirmed before.
	var stored int64
	if r.ID != "" {
		if e = o.db.QueryRow(`SELECT COALESCE(SUM(amount_nok),0) FROM records WHERE org=? AND id=? AND status IN (`+openOrderStates+`) AND flags NOT LIKE '%fin:invoiced%'`, r.Org, r.ID).Scan(&stored); e != nil {
			return false, e
		}
	}
	own := toNOK(o.db, r.Org, firstNonEmpty(str(r.Data, "currency"), "NOK"), clock().Format("2006-01"), num(r.Data, "total"))
	return exposure-gross(stored)+gross(own) > limit, nil
}

func (o Operation) releaseCredit(r Record) (Record, error) {
	if str(r.Data, "exception") != "credit" {
		return r, fail(409, "notOnCreditHold", say("This order is on hold for another reason than credit.", "Ordren står på vent av en annen grunn enn kreditt."))
	}
	r.Data["creditRelease"] = Object{"by": o.actor.ID, "byName": o.actor.Name, "at": now(), "reason": o.command.Fields["reason"]}
	number := firstNonEmpty(str(r.Data, "number"), r.Title)
	if e := notifyOwner(o.db, o.command.ID, r, text(number+" was released from credit hold", number+" ble frigitt fra kredittstopp")); e != nil {
		return r, e
	}
	return r, o.promise(&r, false)
}

// amendLines replaces the lines of a draft or a confirmed order. A line that is not changed is kept
// as it stands, whatever has happened to its price or product since.
func (o Operation) amendLines(r Record) (Record, error) {
	var input []lineInput
	if e := json.Unmarshal([]byte(o.command.Fields["lines"]), &input); e != nil {
		return r, invalid("lines", say("Send the lines as a JSON list.", "Send linjene som en JSON-liste."))
	}
	if len(input) == 0 {
		return r, invalid("lines", say("An order keeps at least one line. Cancel the remainder to end it.", "En ordre beholder minst én linje. Avbestill det som gjenstår for å avslutte den."))
	}
	if len(input) > 500 {
		return r, invalid("lines", say("An order holds at most 500 lines.", "En ordre har høyst 500 linjer."))
	}
	customer, e := o.sameKind(r.Customer, "customers")
	if e != nil {
		return r, e
	}
	old := map[string]Object{}
	for _, l := range objects(r.Data, "lines") {
		old[str(l, "id")] = l
	}
	fixed, e := shippedLines(o.db, r)
	if e != nil {
		return r, e
	}
	unchanged := func(in lineInput) bool {
		l, known := old[in.ID]
		return known && str(l, "product") == in.Product && str(l, "site") == in.Site && num(l, "quantity") == in.Quantity && num(l, "price") == in.Price && num(l, "discount") == in.Discount && day(str(l, "due")) == in.Due
	}
	resolved, problems, e := o.resolveLines(customer, old, input, unchanged)
	if e != nil {
		return r, e
	}
	seen := map[string]bool{}
	today := clock().Format("2006-01-02")
	for i, in := range input {
		n := i + 1
		seen[in.ID] = true
		if unchanged(in) {
			continue
		}
		if fixed[in.ID] {
			problems[lineKey(n, "quantity")] = say("This line has a planned or finished delivery and cannot be changed.", "Linjen har en planlagt eller fullført levering og kan ikke endres.")
		}
		l, known := old[in.ID]
		if known && num(l, "price") == in.Price && num(l, "discount") == in.Discount && str(l, "product") == in.Product {
			continue // the price was agreed before; only the quantity, place or date is new
		}
		if in.Discount > directDiscountBp {
			problems[lineKey(n, "discount")] = say("A discount above 15 % needs a quotation, which is approved.", "En rabatt over 15 % krever et tilbud, som godkjennes.")
		}
		list, ok, e := resolvePrice(o.db, r.Org, str(customer.Data, "priceList"), in.Product, today)
		if e != nil {
			return r, e
		}
		if ok && in.Price > 0 && in.Price*10000 < list.Price*(10000-directDiscountBp) {
			problems[lineKey(n, "price")] = say("More than 15 % under the list price needs a quotation, which is approved.", "Mer enn 15 % under listepris krever et tilbud, som godkjennes.")
		}
	}
	for id := range fixed {
		if !seen[id] && old[id] != nil {
			return r, invalid("lines", say("A line with a planned or finished delivery cannot be removed.", "En linje med planlagt eller fullført levering kan ikke fjernes."))
		}
	}
	if len(problems) == 0 {
		for _, u := range resolved.under {
			problems[lineKey(int(num(u, "line")), "price")] = say("Under the margin floor: this price needs a quotation, which is approved.", "Under marginkravet: denne prisen krever et tilbud, som godkjennes.")
		}
	}
	if len(problems) > 0 {
		return r, &Problem{Status: 422, Code: "validation", Message: say("Correct the marked lines; nothing was saved.", "Rett linjene som er merket; ingenting er lagret."), Fields: problems}
	}
	before := num(r.Data, "total")
	r.Data["lines"] = resolved.lines
	r.Data["total"] = lineTotal(resolved.lines)
	r.Data["quantity"] = orderedQuantity(r)
	if r.Status == "draft" {
		return r, o.save(&r)
	}
	if e = o.trimReservations(r); e != nil {
		return r, e
	}
	return r, o.promise(&r, num(r.Data, "total") > before)
}

// shippedLines are the lines of an order with a delivery that is not cancelled, or with goods
// delivered.
func shippedLines(db DB, r Record) (map[string]bool, error) {
	list, e := recordsWhere(db, `org=? AND kind='shipments' AND parent=? AND status!='cancelled'`, r.Org, r.ID)
	if e != nil {
		return nil, e
	}
	out := map[string]bool{}
	for _, s := range list {
		out[str(s.Data, "line")] = true
	}
	for _, l := range objects(r.Data, "lines") {
		if num(l, "delivered") > 0 {
			out[str(l, "id")] = true
		}
	}
	return out, nil
}

// trimReservations gives back what the order holds beyond its lines, the last reservation first.
func (o Operation) trimReservations(r Record) error {
	needed := map[string]int64{}
	for _, l := range objects(r.Data, "lines") {
		needed[str(l, "product")] += num(l, "quantity") - num(l, "delivered")
	}
	rows, e := o.db.Query(`SELECT x.id,b.product,x.quantity FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=? AND x.quantity>0 ORDER BY x.rowid`, r.Org, r.ID)
	if e != nil {
		return e
	}
	type held struct {
		id, product string
		quantity    int64
	}
	var list []held
	for rows.Next() {
		var h held
		if e = rows.Scan(&h.id, &h.product, &h.quantity); e != nil {
			break
		}
		list = append(list, h)
	}
	if e == nil {
		e = rows.Err()
	}
	rows.Close()
	if e != nil {
		return e
	}
	for _, h := range list {
		keep := min(h.quantity, max(0, needed[h.product]))
		needed[h.product] -= keep
		if keep != h.quantity {
			if _, e = o.db.Exec(`UPDATE reservations SET quantity=? WHERE org=? AND id=?`, keep, r.Org, h.id); e != nil {
				return e
			}
		}
	}
	return o.touchOrder(r.ID)
}

// orderEdit is what the line editor of an order needs; nil when nobody can edit the lines now.
func orderEdit(db DB, org string, r Record, available map[string]lineAvailability, today time.Time) (any, error) {
	if r.Status != "draft" && r.Status != "confirmed" {
		return nil, nil
	}
	view, e := quotationView(db, org, r, today)
	if e != nil {
		return nil, e
	}
	lines, _ := view["lines"].([]Object)
	for _, l := range lines {
		l["availability"] = available[str(l, "id")]
		l["due"] = day(str(l, "due"))
	}
	return Object{"lines": lines, "sites": view["sites"], "currency": view["currency"]}, nil
}
