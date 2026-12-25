package main

import "strings"

// Requests (screen 25): what a customer asks for, received by a person or by the portal, and the
// quotation that is prepared from it.

// openingDays is how long a new quotation is valid when nobody says otherwise.
const openingDays = 30

func defaultValidity() string { return clock().AddDate(0, 0, openingDays).Format("2006-01-02") }

// comingDate is a date that has not passed.
func comingDate(f map[string]string, key string) (string, error) {
	v, e := dateValue(f, key)
	if e == nil && v < todayString() {
		e = invalid(key, say("The date has passed. Choose today or later.", "Datoen har passert. Velg i dag eller senere."))
	}
	return v, e
}

func (o Operation) createRequest() (Record, error) {
	f := o.command.Fields
	c, e := o.sameKind(f["customer"], "customers")
	if e != nil {
		return Record{}, invalid("customer", say("Choose a customer.", "Velg en kunde."))
	}
	p, e := o.requestedProduct(f["product"])
	if e != nil {
		return Record{}, e
	}
	q, e := positive(f, "quantity", 1000000)
	if e != nil {
		return Record{}, e
	}
	due, e := comingDate(f, "due")
	if e != nil {
		return Record{}, e
	}
	// A request is the work of the one who wrote it down; one from the customer goes to the account manager.
	owner := o.actor.ID
	if external(o.actor) {
		owner = str(c.Data, "accountManager")
	}
	data := Object{"customer": c.ID, "product": p.ID, "price": num(p.Data, "price"), "quantity": q, "currency": str(p.Data, "currency"), "due": due, "notes": f["notes"], "owner": owner}
	if external(o.actor) {
		data["portal"] = true
	}
	return o.addNumbered("requests", strings.TrimSpace(f["title"]), "received", "", c.ID, "", data)
}

// requestRow is a row of the requests list with the name of the customer who asks.
type requestRow struct {
	Row
	Party string `json:"party"`
}

func requestRows(db DB, a Actor, page any) (any, error) {
	items, ok := page.([]any)
	if !ok {
		return page, nil
	}
	out := make([]any, 0, len(items))
	for _, item := range items {
		row := requestRow{Row: item.(Row)}
		row.Party = titleOf(db, a.Org, row.Customer, "")
		out = append(out, row)
	}
	return out, nil
}

func (o Operation) requestedProduct(id string) (Record, error) {
	p, e := getRecord(o.db, o.actor.Org, id)
	if e != nil || p.Kind != "products" {
		return p, invalid("product", say("Choose a product from the list.", "Velg et produkt fra listen."))
	}
	if p.Status != "active" {
		return p, invalid("product", say("This product is discontinued.", "Produktet er utgått."))
	}
	return p, nil
}

func (o Operation) changeRequest(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "edit":
		q, e := positive(f, "quantity", 1000000)
		if e != nil {
			return r, e
		}
		due, e := dateValue(f, "due")
		if e == nil && due != str(r.Data, "due") {
			due, e = comingDate(f, "due")
		}
		if e != nil {
			return r, e
		}
		// The number stays first, also when the person typed over it.
		number := titleNumber.FindString(r.Title)
		r.Title = joined(number, aboutOf(Record{Title: strings.TrimSpace(f["title"])}))
		if number == "" {
			r.Title = f["title"]
		}
		r.Data["quantity"] = q
		r.Data["due"] = due
		r.Data["notes"] = f["notes"]
	case "qualify":
		r.Status = "qualified"
	case "quote":
		return o.quoteRequest(r)
	}
	return r, o.save(&r)
}

// shareOut divides whole units over `among` sites as evenly as they go: the first ones get one more when
// something is left over, and with fewer units than sites the last ones get none.
func shareOut(units int64, among int) []int64 {
	out := make([]int64, among)
	for i := range out {
		out[i] = units / int64(among)
		if int64(i) < units%int64(among) {
			out[i]++
		}
	}
	return out
}

// quoteRequest prepares the quotation of a request: the quantity shared out over the customer's
// sites, which nobody was asked about and the draft's line editor can change, with the price, the list, the VAT and the cost of today on every line, as in the line editor.
func (o Operation) quoteRequest(r Record) (Record, error) {
	f := o.command.Fields
	customer, e := o.sameKind(r.Customer, "customers")
	if e != nil {
		return r, e
	}
	sites := objects(customer.Data, "sites")
	if len(sites) == 0 {
		return r, invalid("customer", say("Add at least one delivery site.", "Legg til minst ett leveringssted."))
	}
	q := num(r.Data, "quantity")
	discount, e := discountValue(f, "discount")
	if e != nil {
		return r, e
	}
	input := []lineInput{}
	for i, units := range shareOut(q, len(sites)) {
		if units > 0 {
			input = append(input, lineInput{Product: str(r.Data, "product"), Site: str(sites[i], "id"), Quantity: units, Price: num(r.Data, "price"), Discount: discount})
		}
	}
	resolved, problems, e := o.resolveLines(customer, map[string]Object{}, input, nil)
	if e != nil {
		return r, e
	}
	for _, key := range []string{"product", "price", "quantity", "site"} {
		// Every line is the same but for its site, so the first problem says it all.
		if p := problems[lineKey(1, key)]; p != "" {
			return r, invalid("discount", p)
		}
	}
	data := Object{"customer": customer.ID, "lines": resolved.lines, "total": lineTotal(resolved.lines), "quantity": q, "currency": firstNonEmpty(str(r.Data, "currency"), "NOK"), "due": str(r.Data, "due"),
		"validUntil": defaultValidity(), "paymentTerms": num(customer.Data, "paymentTerms"), "owner": o.actor.ID, "revisionNumber": 1, "underFloor": len(resolved.under) > 0, "underFloorLines": resolved.under,
		"request": r.ID, "requestRevision": r.Revision, "customerRevision": customer.Revision}
	quote, e := o.addNumbered("quotations", customer.Title, "draft", r.ID, r.Customer, "", data)
	if e != nil {
		return r, e
	}
	r.Status = "quoted"
	r.Data["quotation"] = quote.ID
	return quote, o.save(&r)
}

// discountValue is a discount in basis points; the person who typed it wrote percent.
func discountValue(f map[string]string, key string) (int64, error) {
	v, e := nonnegative(f, key, 10000)
	if e != nil {
		return 0, invalid(key, say("Enter a discount from 0 to 100 %.", "Skriv en rabatt fra 0 til 100 %."))
	}
	return v, nil
}
