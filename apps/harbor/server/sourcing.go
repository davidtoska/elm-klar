package main

import (
	"strings"
)

// Requests for offers (H30). One request asks two to five suppliers for a price on one product; each
// answers with an offer (an `offers` record, its child), and one offer is awarded into a draft
// purchase. The older request an order makes (`orders/rfq`) has one supplier and no `invited` list;
// both kinds are read here. `due` is the day to answer by, `needBy` the day the goods are needed.

const (
	minInvited = 2
	maxInvited = 5
)

func rfqActions() []Action {
	const buyer = "procurement"
	return []Action{
		entry("offer", text("Give an offer", "Gi et tilbud"), text("Price, shipping, the least you sell and the day you deliver. A new offer replaces the one before it.", "Pris, frakt, det minste dere selger og dagen dere leverer. Et nytt tilbud erstatter det forrige."), "supplier procurement", "open|answered",
			optional("supplier", say("Supplier", "Leverandør"), say("Whose offer this is, when a buyer enters it.", "Hvem tilbudet er fra, når en innkjøper legger det inn.")).is("choice"), field("price", say("Unit price", "Enhetspris"), "").money(""), field("currency", say("Currency", "Valuta"), say("NOK or EUR", "NOK eller EUR")).is("choice"), optional("shipping", say("Shipping charge", "Frakttillegg"), say("A missing optional charge is explicitly zero.", "Et tillegg som ikke er oppgitt, regnes som null.")).money(""),
			field("minimum", say("Minimum order quantity", "Minste bestillingsantall"), say("Whole units.", "Hele enheter.")).is("quantity"), quantityField, dateField, optional("validUntil", say("Valid until", "Gyldig til"), say("Empty: no limit.", "Tomt: ingen grense.")).is("date"), reasonField),
		entry("invite", text("Invite a supplier", "Inviter en leverandør"), text("Ask one more supplier for an offer, at most five in all.", "Spør én leverandør til om tilbud, høyst fem til sammen."), buyer, "open|answered", field("supplier", say("Supplier", "Leverandør"), "").lookup("suppliers")),
		entry("award", text("Award", "Tildel"), text("Put the offer into a draft purchase for its supplier; the other offers are declined.", "Legg tilbudet i et innkjøpsutkast til leverandøren; de andre tilbudene avslås."), buyer, "open|answered",
			field("offer", say("Supplier offer", "Leverandørtilbud"), say("An offer that is in time, valid and at or above its minimum.", "Et tilbud som er i tide, gyldig og på minst minstekjøpet.")).is("choice"), optional("quantity", say("Quantity", "Antall"), say("Empty: what was asked for.", "Tomt: det som ble spurt om.")).is("quantity"), reasonField),
		entry("close", text("Close without award", "Lukk uten tildeling"), text("No offer is taken. The offers are declined and the request can no longer be answered.", "Ingen tilbud tas. Tilbudene avslås, og forespørselen kan ikke lenger besvares."), buyer, "open|answered", reasonField),
	}
}

func createRfqAction() Action {
	return entry("create", text("New request for offers", "Ny tilbudsforespørsel"), text("Ask two to five suppliers for a price on one product.", "Spør to til fem leverandører om pris på ett produkt."), "procurement", "",
		field("product", say("Product", "Produkt"), "").lookup("products"), quantityField, field("needBy", say("Needed by", "Trengs innen"), say("The day the goods must be in the warehouse.", "Dagen varene må være på lageret.")).is("date"), field("due", say("Answer by", "Svarfrist"), say("The last day to answer.", "Den siste dagen å svare.")).is("date"),
		field("warehouse", say("Deliver to", "Leveres til"), "").lookup("warehouses"), field("suppliers", say("Suppliers", "Leverandører"), say("Two to five supplier ids, separated by commas.", "To til fem leverandør-id-er, atskilt med komma.")).is("text"),
		optional("order", say("For order", "Til ordre"), say("The order whose shortage this covers.", "Ordren dette dekker mangelen på.")).lookup("orders"), optional("notes", say("Notes to the suppliers", "Merknader til leverandørene"), "").is("multiline"))
}

// needDay is the day an rfq's goods are needed.
func needDay(rfq Record) string { return firstString(rfq.Data, "needBy", "due") }

// invitedTo are the suppliers a request asks.
func invitedTo(rfq Record) []string {
	if rfq.Supplier != "" {
		return []string{rfq.Supplier}
	}
	return stringsIn(rfq.Data, "invited")
}

// supplierIDs reads the ids of active suppliers, each once.
func (o Operation) supplierIDs(raw string, already []string) ([]string, string) {
	ids := append([]string{}, already...)
	for _, id := range splitValues(raw) {
		s, e := o.sameKind(id, "suppliers")
		if e != nil {
			return nil, say("Choose suppliers of this organisation.", "Velg blant organisasjonens leverandører.")
		}
		if s.Status != "active" {
			return nil, say("Only active suppliers can be invited.", "Bare aktive leverandører kan inviteres.")
		}
		if !contains(ids, id) {
			ids = append(ids, id)
		}
	}
	return ids, ""
}

func (o Operation) createRfq() (Record, error) {
	f := o.command.Fields
	problems := map[string]string{}
	product, e := o.sameKind(f["product"], "products")
	if e != nil {
		problems["product"] = say("Choose a product of this organisation.", "Velg et av organisasjonens produkter.")
	} else if product.Status != "active" {
		problems["product"] = product.Title + say(" is discontinued.", " er utgått.") + o.insteadOf(product)
	}
	quantity, e := positive(f, "quantity", 1_000_000)
	if e != nil {
		problems["quantity"] = say("Enter a whole number from 1 to 1 000 000.", "Skriv et helt tall fra 1 til 1 000 000.")
	}
	if f["due"] < todayString() {
		problems["due"] = say("The date is in the past.", "Datoen har passert.")
	}
	if f["needBy"] < f["due"] {
		problems["needBy"] = say("The goods cannot be needed before the answers are in.", "Varene kan ikke trengs før svarene er inne.")
	}
	if _, e = o.sameKind(f["warehouse"], "warehouses"); e != nil {
		problems["warehouse"] = say("Choose a warehouse.", "Velg et lager.")
	}
	invited, problem := o.supplierIDs(f["suppliers"], nil)
	if problem == "" && (len(invited) < minInvited || len(invited) > maxInvited) {
		problem = say("Invite two to five suppliers.", "Inviter to til fem leverandører.")
	}
	if problem != "" {
		problems["suppliers"] = problem
	}
	parent, customer := "", ""
	if id := f["order"]; id != "" {
		order, e := o.sameKind(id, "orders")
		covers := false
		for _, l := range objects(order.Data, "lines") {
			covers = covers || str(l, "product") == f["product"]
		}
		switch {
		case e != nil || !contains([]string{"confirmed", "fulfilling"}, order.Status):
			problems["order"] = say("Choose an open order.", "Velg en åpen ordre.")
		case !covers:
			problems["order"] = say("The order has no line with this product.", "Ordren har ingen linje med dette produktet.")
		default:
			parent, customer = order.ID, order.Customer
		}
	}
	if e := fieldProblems(problems); e != nil {
		return Record{}, e
	}
	data := Object{"product": product.ID, "quantity": quantity, "needBy": f["needBy"], "due": f["due"], "warehouse": f["warehouse"], "invited": invited, "buyer": o.actor.ID, "currency": "NOK"}
	if notes := strings.TrimSpace(f["notes"]); notes != "" {
		data["notes"] = notes
	}
	if parent != "" {
		data["order"] = parent
	}
	return o.addNumbered("rfqs", product.Title, "open", parent, customer, "", data)
}

func (o Operation) changeRfq(r Record) (Record, error) {
	switch o.command.Action {
	case "offer":
		return o.supplierOffer(r)
	case "invite":
		if r.Supplier != "" {
			return r, invalid("supplier", say("This request was made for one supplier. Make a new request to compare several.", "Denne forespørselen ble laget for én leverandør. Lag en ny for å sammenligne flere."))
		}
		before := invitedTo(r)
		invited, problem := o.supplierIDs(o.command.Fields["supplier"], before)
		switch {
		case problem != "":
			return r, invalid("supplier", problem)
		case len(invited) == len(before):
			return r, invalid("supplier", say("This supplier is already invited.", "Leverandøren er alt invitert."))
		case len(invited) > maxInvited:
			return r, invalid("supplier", say("Invite at most five suppliers.", "Inviter høyst fem leverandører."))
		}
		r.Data["invited"] = invited
		r.Status = "open"
	case "award":
		return o.award(r)
	case "close":
		if e := o.settleOffers(r, ""); e != nil {
			return r, e
		}
		r.Status = "closed"
		r.Data["closeReason"] = o.command.Fields["reason"]
	}
	return r, o.save(&r)
}

func offersOf(db DB, rfq Record) ([]Record, error) {
	return recordsWhere(db, `org=? AND kind='offers' AND parent=? ORDER BY created,id`, rfq.Org, rfq.ID)
}

// replaceOffer retires the supplier's earlier offer on the request: the newest one counts.
func (o Operation) replaceOffer(rfq Record, supplier string) error {
	offers, e := offersOf(o.db, rfq)
	for i := range offers {
		if e == nil && offers[i].Supplier == supplier && offers[i].Status == "submitted" {
			offers[i].Status = "replaced"
			e = o.save(&offers[i])
		}
	}
	return e
}

// answeredBy tells whether every invited supplier has an offer that counts.
func (o Operation) allAnswered(rfq Record) (bool, error) {
	offers, e := offersOf(o.db, rfq)
	have := map[string]bool{}
	for _, offer := range offers {
		if offer.Status == "submitted" {
			have[offer.Supplier] = true
		}
	}
	for _, id := range invitedTo(rfq) {
		if !have[id] {
			return false, e
		}
	}
	return true, e
}

// settleOffers awards one offer and declines the others that still count.
func (o Operation) settleOffers(rfq Record, awarded string) error {
	offers, e := offersOf(o.db, rfq)
	for i := range offers {
		if e != nil {
			return e
		}
		if offers[i].Status != "submitted" {
			continue
		}
		offers[i].Status = "declined"
		if offers[i].ID == awarded {
			offers[i].Status = "awarded"
		}
		e = o.save(&offers[i])
	}
	return e
}

// laterAccepted is how many units of a product the customer has accepted on a day or after it: the
// order-change path that lets a late offer through.
func laterAccepted(order Record, product, day string) int64 {
	var allowed int64
	for _, line := range objects(order.Data, "lines") {
		if (product == "" || str(line, "product") == product) && str(line, "revisedDue") >= day {
			allowed += num(line, "lateQuantity")
		}
	}
	return allowed
}

// offerRefusals are the reasons an offer cannot be awarded, by code (the client's words for them are in
// `Copy.Sourcing`).
var offerRefusals = map[string]string{
	"discontinued": say("Discontinued products cannot be bought.", "Utgåtte produkter kan ikke kjøpes."),
	"expired":      say("This offer is no longer valid. Ask the supplier for a new one.", "Tilbudet er ikke lenger gyldig. Be leverandøren om et nytt."),
	"late":         say("This offer comes after the goods are needed. Choose an offer in time, or have the customer accept a later delivery on the order first.", "Tilbudet kommer etter at varene trengs. Velg et tilbud som er i tide, eller få først kunden til å akseptere en senere levering på ordren."),
	"minimum":      say("The quantity is below the supplier's minimum order.", "Antallet er under leverandørens minstekjøp."),
}

// offerRefusal is the code of why quantity units of the offer cannot be awarded, "" when they can.
func offerRefusal(db DB, rfq, offer Record, quantity int64) string {
	product, e := recordByID(db, rfq.Org, str(rfq.Data, "product"))
	if e != nil || product.Status != "active" {
		return "discontinued"
	}
	if until := str(offer.Data, "validUntil"); until != "" && until < todayString() {
		return "expired"
	}
	if due := str(offer.Data, "due"); due > needDay(rfq) {
		order, e := recordByID(db, rfq.Org, rfq.Parent)
		if rfq.Parent == "" || e != nil || laterAccepted(order, product.ID, due) < quantity {
			return "late"
		}
	}
	if quantity < num(offer.Data, "minimum") {
		return "minimum"
	}
	return ""
}

// awardable is the quantity an offer gives of what was asked for.
func awardable(rfq, offer Record) int64 {
	return min(num(rfq.Data, "quantity"), num(offer.Data, "quantity"))
}

func (o Operation) award(r Record) (Record, error) {
	f := o.command.Fields
	offer, e := o.sameKind(f["offer"], "offers")
	if e != nil || offer.Parent != r.ID || offer.Status != "submitted" {
		return r, invalid("offer", say("Choose a current offer on this request.", "Velg et gjeldende tilbud på denne forespørselen."))
	}
	quantity := awardable(r, offer)
	if f["quantity"] != "" {
		if quantity, e = positive(f, "quantity", num(offer.Data, "quantity")); e != nil {
			return r, e
		}
	}
	if code := offerRefusal(o.db, r, offer, quantity); code != "" {
		key := "offer"
		if code == "minimum" {
			key = "quantity"
		}
		return r, invalid(key, offerRefusals[code])
	}
	purchase, e := o.awardedPurchase(r, offer, quantity)
	if e != nil {
		return r, e
	}
	if e = o.settleOffers(r, offer.ID); e != nil {
		return r, e
	}
	r.Status = "awarded"
	r.Data["offer"], r.Data["awardedTo"], r.Data["purchase"], r.Data["selectionReason"] = offer.ID, offer.Supplier, purchase.ID, f["reason"]
	if e = o.save(&r); e != nil {
		return r, e
	}
	return purchase, nil
}

// awardedPurchase puts the offer on the newest draft purchase of its supplier for the same warehouse,
// currency and order that does not have the product yet, or makes a new draft.
func (o Operation) awardedPurchase(rfq, offer Record, quantity int64) (Record, error) {
	product := str(rfq.Data, "product")
	currency := firstNonEmpty(str(offer.Data, "currency"), "NOK")
	warehouse := str(rfq.Data, "warehouse")
	line := Object{"id": newID("line"), "product": product, "quantity": quantity, "received": 0, "invoiced": 0, "cost": num(offer.Data, "price"), "due": str(offer.Data, "due"), "offer": offer.ID}
	drafts, e := recordsWhere(o.db, `org=? AND kind='purchases' AND status='draft' AND supplier=? AND parent=? ORDER BY updated DESC,id`, rfq.Org, offer.Supplier, rfq.Parent)
	if e != nil {
		return Record{}, e
	}
	for _, p := range drafts {
		lines := purchaseLinesWithIDs(p)
		usable := str(p.Data, "warehouse") == warehouse && firstNonEmpty(str(p.Data, "currency"), "NOK") == currency && len(lines) < maxPurchaseLines
		for _, l := range lines {
			usable = usable && str(l, "product") != product
		}
		if !usable {
			continue
		}
		shipping := num(p.Data, "shipping") + num(offer.Data, "shipping")
		data := purchaseData(append(lines, line), warehouse, currency, firstNonEmpty(str(p.Data, "requestedBy"), o.actor.ID))
		for k, v := range data {
			p.Data[k] = v
		}
		// Several lines keep no top-level product or cost (setPurchaseLines).
		delete(p.Data, "product")
		delete(p.Data, "cost")
		p.Data["shipping"], p.Data["total"] = shipping, num(data, "total")+shipping
		if e = o.save(&p); e != nil {
			return p, e
		}
		return p, o.setOverlimit(&p)
	}
	supplier, e := o.sameKind(offer.Supplier, "suppliers")
	if e != nil {
		return Record{}, e
	}
	data := purchaseData([]Object{line}, warehouse, currency, o.actor.ID)
	shipping := num(offer.Data, "shipping")
	data["shipping"], data["total"] = shipping, num(data, "total")+shipping
	if rfq.Parent != "" {
		data["order"] = rfq.Parent
	}
	p, e := o.addNumbered("purchases", supplier.Title, "draft", rfq.Parent, rfq.Customer, supplier.ID, data)
	if e != nil {
		return p, e
	}
	return p, o.setOverlimit(&p)
}

// offerView is one offer as it is compared: the landed cost is price times quantity plus shipping, in
// the offer's currency and in NOK at this month's rate, for the quantity that would be awarded.
func offerView(db DB, rfq, offer Record) Object {
	quantity := awardable(rfq, offer)
	currency := firstNonEmpty(str(offer.Data, "currency"), "NOK")
	landed := quantity*num(offer.Data, "price") + num(offer.Data, "shipping")
	landedNOK := toNOK(db, rfq.Org, currency, todayString()[:7], landed)
	title, number := offer.Supplier, str(offer.Data, "number")
	if s, e := recordByID(db, rfq.Org, offer.Supplier); e == nil {
		title = s.Title
	}
	_ = db.QueryRow(`SELECT number FROM records WHERE org=? AND id=?`, offer.Org, offer.ID).Scan(&number)
	refusal := ""
	if offer.Status == "submitted" {
		refusal = offerRefusal(db, rfq, offer, quantity)
	}
	unit := int64(0)
	if quantity > 0 {
		unit = (landedNOK + quantity/2) / quantity
	}
	return Object{"id": offer.ID, "number": number, "status": offer.Status, "supplier": offer.Supplier, "supplierTitle": title, "price": num(offer.Data, "price"), "currency": currency,
		"shipping": num(offer.Data, "shipping"), "minimum": num(offer.Data, "minimum"), "quantity": num(offer.Data, "quantity"), "awardable": quantity, "due": str(offer.Data, "due"), "validUntil": str(offer.Data, "validUntil"),
		"late": str(offer.Data, "due") > needDay(rfq), "refusal": refusal, "landed": landed, "landedNok": landedNOK, "unitNok": unit, "evidence": str(offer.Data, "evidence")}
}

// rfqView is the typed block of the request's page. A supplier gets its own offers and nothing about
// who else was asked.
func rfqView(db DB, a Actor, r Record) (Object, error) {
	outside := a.Role == "supplier"
	out := Object{"product": str(r.Data, "product"), "productTitle": "", "sku": "", "unit": "", "quantity": num(r.Data, "quantity"), "needBy": needDay(r), "answerBy": str(r.Data, "due"),
		"warehouseTitle": "", "notes": str(r.Data, "notes"), "order": "", "orderNumber": "", "purchase": "", "purchaseNumber": "", "invited": []Object{}}
	if p, e := recordByID(db, r.Org, str(r.Data, "product")); e == nil {
		out["productTitle"], out["sku"], out["unit"] = p.Title, str(p.Data, "sku"), str(p.Data, "unit")
	}
	if w, e := recordByID(db, r.Org, str(r.Data, "warehouse")); e == nil {
		out["warehouseTitle"] = w.Title
	}
	list, e := offersOf(db, r)
	if e != nil {
		return nil, e
	}
	offers := []Object{}
	have := map[string]bool{}
	for _, offer := range list {
		if outside && offer.Supplier != a.Scope {
			continue
		}
		have[offer.Supplier] = true
		offers = append(offers, offerView(db, r, offer))
	}
	out["offers"] = offers
	if outside {
		return out, nil
	}
	number := func(id string) string {
		var n string
		_ = db.QueryRow(`SELECT number FROM records WHERE org=? AND id=?`, r.Org, id).Scan(&n)
		return n
	}
	if id := str(r.Data, "order"); id != "" {
		out["order"], out["orderNumber"] = id, number(id)
	}
	if id := str(r.Data, "purchase"); id != "" {
		out["purchase"], out["purchaseNumber"] = id, number(id)
	}
	invited := []Object{}
	for _, id := range invitedTo(r) {
		if s, e := recordByID(db, r.Org, id); e == nil {
			invited = append(invited, Object{"id": id, "title": s.Title, "answered": have[id]})
		}
	}
	out["invited"] = invited
	return out, nil
}

type rfqRow struct {
	Row
	Quantity int64  `json:"quantity"`
	NeedBy   string `json:"needBy"`
	Invited  int    `json:"invited"`
	Offers   int    `json:"offers"`
}

func rfqRows(db DB, a Actor, page any) (any, error) {
	items, ok := page.([]any)
	if !ok {
		return page, nil
	}
	out := make([]any, 0, len(items))
	for _, item := range items {
		row := rfqRow{Row: item.(Row)}
		r, e := recordByID(db, a.Org, row.ID)
		if e != nil {
			return nil, e
		}
		row.Quantity, row.NeedBy = num(r.Data, "quantity"), needDay(r)
		if a.Role != "supplier" {
			row.Invited = len(invitedTo(r))
			if e = db.QueryRow(`SELECT count(DISTINCT supplier) FROM records WHERE org=? AND kind='offers' AND parent=? AND status!='replaced'`, a.Org, row.ID).Scan(&row.Offers); e != nil {
				return nil, e
			}
		}
		out = append(out, row)
	}
	return out, nil
}

// productOffers answers GET P/products/{id}/offers: the suppliers' last offers and purchase prices for a
// product, the newest of each supplier, with its lead time.
func (c *Ctx) productOffers() (any, error) {
	if c.a.Role == "supplier" {
		return nil, fail(403, "forbidden", say("The offers are for the people of the organisation.", "Tilbudene er for organisasjonens egne folk."))
	}
	db := c.s.store.db
	product, e := authorized(db, c.a, c.kc.R.PathValue("id"))
	if e != nil || product.Kind != "products" {
		return nil, fail(404, "notFound", say("Record unavailable.", "Posten er ikke tilgjengelig."))
	}
	offers, e := recordsWhere(db, `org=? AND kind='offers' AND product=? AND supplier!='' ORDER BY date DESC,id`, c.a.Org, product.ID)
	if e != nil {
		return nil, e
	}
	items := []Object{}
	seen := map[string]bool{}
	for _, offer := range offers {
		if seen[offer.Supplier] {
			continue
		}
		seen[offer.Supplier] = true
		s, e := recordByID(db, c.a.Org, offer.Supplier)
		if e != nil {
			continue
		}
		items = append(items, Object{"supplier": s.ID, "supplierTitle": s.Title, "leadDays": num(s.Data, "leadDays"), "minimum": max(num(offer.Data, "minimum"), num(s.Data, "minOrder")),
			"offer": offer.ID, "rfq": offer.Parent, "status": offer.Status, "price": num(offer.Data, "price"), "currency": firstNonEmpty(str(offer.Data, "currency"), "NOK"), "due": str(offer.Data, "due"), "validUntil": str(offer.Data, "validUntil")})
	}
	return Object{"items": items, "total": len(items), "preferred": str(product.Data, "preferredSupplier")}, nil
}

// fillRfqFields completes the forms of a request for offers: the invited suppliers (a supplier answers
// for itself and is not asked), the day the goods are needed as the promised day, and what was asked for.
func (s *Server) fillRfqFields(a Actor, r Record, action *Action) {
	if r.Kind != "rfqs" || r.ID == "" {
		return
	}
	fields := []Field{}
	for _, f := range action.Fields {
		switch f.Key {
		case "supplier":
			if action.ID == "invite" {
				break
			}
			if a.Role == "supplier" || r.Supplier != "" {
				continue
			}
			f.Options, f.Hint = []Option{}, ""
			for _, id := range invitedTo(r) {
				if sp, e := recordByID(s.store.db, r.Org, id); e == nil {
					f.Options = append(f.Options, Option{id, sp.Title})
				}
			}
		case "due":
			f.Value = needDay(r)
		case "offer":
			// Only what can be awarded; a quantity below the minimum can be corrected in the form.
			options := []Option{}
			for _, option := range f.Options {
				offer, e := recordByID(s.store.db, r.Org, option.Value)
				if e == nil && contains([]string{"", "minimum"}, offerRefusal(s.store.db, r, offer, awardable(r, offer))) {
					if sp, e := recordByID(s.store.db, r.Org, offer.Supplier); e == nil {
						option.Label = sp.Title + " · " + option.Label
					}
					options = append(options, option)
				}
			}
			f.Options, f.Value = options, ""
		}
		fields = append(fields, f)
	}
	action.Fields = fields
}
