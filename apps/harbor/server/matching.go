package main

// The three-way match (H20, plan section 5 E): a supplier invoice against its purchase and what was
// received, per line, inside the organisation's tolerances.

// matchTolerances are the limits of `settings/matching`: a price difference in basis points, the
// whole invoice's price variance and the freight nobody ordered, both in NOK minor units.
type matchTolerances struct {
	PricePercentBp int64 `json:"pricePercentBp"`
	AmountMinor    int64 `json:"amountMinor"`
	FreightMinor   int64 `json:"freightMinor"`
}

var defaultTolerances = matchTolerances{PricePercentBp: 200, AmountMinor: 50_000, FreightMinor: 150_000}

// tolerances reads the organisation's `settings` record (the defaults until someone changes them).
func tolerances(db DB, org string) matchTolerances {
	r, e := getRecord(db, org, org+"-settings-matching")
	if e != nil {
		return defaultTolerances
	}
	return matchTolerances{PricePercentBp: num(r.Data, "pricePercentBp"), AmountMinor: num(r.Data, "amountMinor"), FreightMinor: num(r.Data, "freightMinor")}
}

type matchLine struct {
	ID         string   `json:"id"`
	Product    string   `json:"product"`
	Title      string   `json:"title"`
	Sku        string   `json:"sku"`
	Ordered    int64    `json:"ordered"`
	Received   int64    `json:"received"`
	Before     int64    `json:"before"`
	Quantity   int64    `json:"quantity"`
	OrderPrice int64    `json:"orderPrice"`
	Price      int64    `json:"price"`
	Amount     int64    `json:"amount"`
	Variance   int64    `json:"variance"`
	VarianceBp int64    `json:"varianceBp"`
	Codes      []string `json:"codes"`
}

type matchCharge struct {
	Label  string `json:"label"`
	Amount int64  `json:"amount"`
}

type matchResult struct {
	Lines   []matchLine   `json:"lines"`
	Charges []matchCharge `json:"charges"`
	// OrderedFreight is the shipping the purchase still expects to pay.
	OrderedFreight int64    `json:"orderedFreight"`
	Codes          []string `json:"codes"`
	Variance       int64    `json:"variance"`
	Large          bool     `json:"large"`
	Received       int64    `json:"received"`
}

// kind is the flag the list shows: the first of currency, price, quantity and charge.
func (m matchResult) kind() string {
	for _, k := range [][2]string{{"currencyMismatch", "currency"}, {"priceVariance", "price"}, {"quantityOverReceived", "quantity"}, {"missingReceipt", "quantity"}, {"unorderedCharge", "charge"}} {
		if contains(m.Codes, k[0]) {
			return k[1]
		}
	}
	return ""
}

// purchaseLinesWithIDs gives every line of a purchase, a one-line purchase of the first build included.
func purchaseLinesWithIDs(p Record) []Object {
	if lines := objects(p.Data, "lines"); len(lines) > 0 {
		return lines
	}
	return []Object{{"id": "line-1", "product": str(p.Data, "product"), "quantity": num(p.Data, "quantity"), "received": num(p.Data, "received"), "invoiced": num(p.Data, "invoiced"), "cost": num(p.Data, "cost")}}
}

func posted(status string) bool {
	return contains([]string{"matched", "partially settled", "settled", "credited"}, status)
}

// invoiceLinesOf reads the invoice's lines and charges. An invoice of the seed's history keeps none:
// it covered what the purchase has as invoiced, and the rest of its total is freight.
func invoiceLinesOf(r, p Record) ([]Object, []matchCharge) {
	charges := []matchCharge{}
	lines := objects(r.Data, "lines")
	if len(lines) > 0 {
		for _, c := range objects(r.Data, "charges") {
			charges = append(charges, matchCharge{str(c, "label"), num(c, "amount")})
		}
		return lines, charges
	}
	var sum int64
	for _, l := range purchaseLinesWithIDs(p) {
		q := num(l, "invoiced")
		if !posted(r.Status) {
			q = num(l, "received") - q
		}
		if q > 0 {
			lines = append(lines, Object{"purchaseLine": str(l, "id"), "quantity": q, "price": num(l, "cost")})
			sum += q * num(l, "cost")
		}
	}
	if rest := num(r.Data, "total") - sum; rest != 0 {
		charges = append(charges, matchCharge{say("Freight", "Frakt"), rest})
	}
	return lines, charges
}

func matchInvoice(db DB, r, p Record) (matchResult, error) {
	limits := tolerances(db, r.Org)
	lines, charges := invoiceLinesOf(r, p)
	m := matchResult{Lines: []matchLine{}, Charges: charges, Codes: []string{}}
	add := func(code string) {
		if !contains(m.Codes, code) {
			m.Codes = append(m.Codes, code)
		}
	}
	currency := firstNonEmpty(str(p.Data, "currency"), "NOK")
	month := todayString()[:7]
	nok := func(amount int64) int64 { return toNOK(db, r.Org, currency, month, amount) }
	if firstNonEmpty(str(r.Data, "currency"), "NOK") != currency {
		add("currencyMismatch")
	}
	stored := map[string]Object{}
	var before int64
	for _, l := range purchaseLinesWithIDs(p) {
		stored[str(l, "id")] = l
		before += num(l, "invoiced")
	}
	var priceVariance, quantityVariance int64
	for _, l := range lines {
		order := stored[str(l, "purchaseLine")]
		x := matchLine{ID: str(l, "purchaseLine"), Product: str(order, "product"), Ordered: num(order, "quantity"), Received: num(order, "received"), Before: num(order, "invoiced"),
			Quantity: num(l, "quantity"), OrderPrice: num(order, "cost"), Price: num(l, "price"), Codes: []string{}}
		if posted(r.Status) {
			x.Before = max(0, x.Before-x.Quantity)
			before -= x.Quantity
		}
		if product, e := recordByID(db, r.Org, x.Product); e == nil {
			x.Title, x.Sku = product.Title, str(product.Data, "sku")
		}
		m.Received += x.Received
		x.Amount = x.Quantity * x.Price
		x.Variance = (x.Price - x.OrderPrice) * x.Quantity
		if x.OrderPrice != 0 {
			x.VarianceBp = roundHalfAway((x.Price-x.OrderPrice)*10000, x.OrderPrice)
		}
		priceVariance += abs64(x.Variance)
		if over := x.Before + x.Quantity - x.Received; over > 0 {
			quantityVariance += min(over, x.Quantity) * x.OrderPrice
			x.Codes = append(x.Codes, map[bool]string{true: "missingReceipt", false: "quantityOverReceived"}[x.Received == 0])
			add(x.Codes[0])
		}
		if abs64(x.Price-x.OrderPrice)*10000 > x.OrderPrice*limits.PricePercentBp {
			x.Codes = append(x.Codes, "priceVariance")
			add("priceVariance")
		}
		m.Lines = append(m.Lines, x)
	}
	if nok(priceVariance) > limits.AmountMinor {
		for i := range m.Lines {
			if m.Lines[i].Variance != 0 && !contains(m.Lines[i].Codes, "priceVariance") {
				m.Lines[i].Codes = append(m.Lines[i].Codes, "priceVariance")
			}
		}
		add("priceVariance")
	}
	// The purchase's own shipping is expected on its first invoice only.
	if before <= 0 {
		m.OrderedFreight = num(p.Data, "shipping")
	}
	var charged int64
	for _, c := range charges {
		charged += c.Amount
	}
	extra := max(0, charged-m.OrderedFreight)
	if nok(extra) > limits.FreightMinor {
		add("unorderedCharge")
	}
	if truthy(r.Data, "duplicate") {
		add("duplicateReference")
	}
	m.Variance = priceVariance + quantityVariance
	if contains(m.Codes, "unorderedCharge") {
		m.Variance += extra
	}
	m.Large = nok(priceVariance) > 5*limits.AmountMinor || nok(extra) > 5*limits.FreightMinor
	return m, nil
}

func abs64(n int64) int64 {
	if n < 0 {
		return -n
	}
	return n
}

// matchSupplierInvoice is the action `match`: inside the tolerances the invoice is matched and its
// quantities are posted on the purchase; outside, it is disputed with a reason code per line.
func (o Operation) matchSupplierInvoice(r Record) (Record, error) {
	if e := o.refuseDuplicate(r); e != nil {
		return r, e
	}
	p, e := getRecord(o.db, r.Org, r.Parent)
	if e != nil {
		return r, e
	}
	m, e := matchInvoice(o.db, r, p)
	if e != nil {
		return r, e
	}
	if m.Received == 0 {
		return r, invalid("quantity", say("Nothing on this invoice is received yet. Match it when the receipt is posted.", "Ingenting på fakturaen er mottatt ennå. Avstem den når mottaket er bokført."))
	}
	r.Data["variance"], r.Data["codes"] = m.kind(), m.Codes
	if len(m.Codes) > 0 {
		r.Status = "disputed"
		r.Data["disputeReason"] = o.command.Fields["reason"]
		return r, o.save(&r)
	}
	return o.postMatch(r, p, m)
}

func (o Operation) refuseDuplicate(r Record) error {
	var n int
	if e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='invoices' AND supplier=? AND id!=? AND number=? AND status IN ('matched','partially settled','settled')`, r.Org, r.Supplier, r.ID, str(r.Data, "reference")).Scan(&n); e != nil {
		return e
	}
	if n > 0 || truthy(r.Data, "duplicate") {
		return fail(409, "duplicateInvoice", say("Duplicate supplier invoice reference. No payment is allowed; void the duplicate or resolve it with the supplier.", "Leverandørens fakturareferanse er brukt før. Den kan ikke betales; annuller duplikatet eller avklar det med leverandøren."))
	}
	return nil
}

// postMatch marks the invoice matched and adds its quantities to the purchase lines' `invoiced`.
func (o Operation) postMatch(r, p Record, m matchResult) (Record, error) {
	quantities, kept := map[string]int64{}, []Object{}
	for _, l := range m.Lines {
		quantities[l.ID] = l.Quantity
		kept = append(kept, Object{"purchaseLine": l.ID, "quantity": l.Quantity, "price": l.Price})
	}
	charges := []Object{}
	for _, c := range m.Charges {
		charges = append(charges, Object{"label": c.Label, "amount": c.Amount})
	}
	if lines := objects(p.Data, "lines"); len(lines) > 0 {
		for i := range lines {
			lines[i]["invoiced"] = num(lines[i], "invoiced") + quantities[str(lines[i], "id")]
		}
		p.Data["lines"] = lines
	} else {
		p.Data["invoiced"] = num(p.Data, "invoiced") + quantities["line-1"]
	}
	if e := o.save(&p); e != nil {
		return r, e
	}
	r.Status = "matched"
	r.Data["lines"], r.Data["charges"] = kept, charges
	r.Data["matchEvidence"] = o.command.Fields["reason"]
	return r, o.save(&r)
}

// disputeReasonCodes are what a person may dispute an invoice for.
var disputeReasonCodes = []string{"priceVariance", "quantityOverReceived", "missingReceipt", "unorderedCharge", "currencyMismatch", "other"}

func (o Operation) disputeInvoice(r Record) (Record, error) {
	code := o.command.Fields["reasonCode"]
	if !contains(disputeReasonCodes, code) {
		return r, invalid("reasonCode", say("Choose one of the listed reasons.", "Velg en av årsakene i listen."))
	}
	if str(r.Data, "direction") != "supplier" {
		return r, fail(409, "transition", say("Only a supplier invoice is disputed here.", "Bare en leverandørfaktura kan bestrides her."))
	}
	r.Status = "disputed"
	r.Data["codes"] = []string{code}
	r.Data["disputeReason"] = o.command.Fields["reason"]
	return r, o.save(&r)
}

// acceptVariance accepts a price difference or a freight charge outside the tolerance. Over five
// times the tolerance finance asks and a manager, another person, accepts.
func (o Operation) acceptVariance(r Record) (Record, error) {
	if str(r.Data, "direction") != "supplier" {
		return r, fail(409, "transition", say("Only a supplier invoice has a variance to accept.", "Bare en leverandørfaktura har et avvik å godta."))
	}
	if e := o.refuseDuplicate(r); e != nil {
		return r, e
	}
	p, e := getRecord(o.db, r.Org, r.Parent)
	if e != nil {
		return r, e
	}
	m, e := matchInvoice(o.db, r, p)
	if e != nil {
		return r, e
	}
	for _, code := range []string{"currencyMismatch", "missingReceipt", "quantityOverReceived"} {
		if contains(m.Codes, code) {
			return r, fail(409, "evidenceMissing", say("Only a price or freight difference can be accepted. Goods that are not received and another currency have to be corrected by the supplier.", "Bare et pris- eller fraktavvik kan godtas. Varer som ikke er mottatt, og en annen valuta må rettes av leverandøren."))
		}
	}
	asked := str(r.Data, "varianceRequestedBy")
	switch {
	case o.actor.Role == "manager":
		if !m.Large || asked == "" {
			return r, fail(409, "reviewRequired", say("Finance accepts this variance; a manager decides only what finance has sent on.", "Økonomi godtar dette avviket; en leder avgjør bare det økonomi har sendt videre."))
		}
		if asked == o.actor.ID {
			return r, fail(403, "independentReview", say("The person who asked cannot accept the variance.", "Den som ba om det, kan ikke godta avviket."))
		}
	case m.Large && asked != "":
		return r, fail(409, "reviewRequired", say("This variance is over five times the tolerance and waits for a manager.", "Avviket er over fem ganger toleransen og venter på en leder."))
	case m.Large:
		r.Data["varianceRequestedBy"], r.Data["varianceReason"] = o.actor.ID, o.command.Fields["reason"]
		return r, o.save(&r)
	}
	r.Data["acceptedVariance"], r.Data["varianceAcceptedBy"] = m.Variance, o.actor.ID
	r.Data["varianceReason"] = o.command.Fields["reason"]
	return o.postMatch(r, p, m)
}

// invoiceView is the typed block of the invoice page and of the matching queue's detail pane.
func invoiceView(db DB, a Actor, r Record) (Object, error) {
	supplier := str(r.Data, "direction") == "supplier"
	credited, e := creditedGross(db, r)
	if e != nil {
		return nil, e
	}
	open, e := openAmount(db, r)
	if e != nil {
		return nil, e
	}
	net, gross := num(r.Data, "total"), invoiceGross(r)
	party, language := "", "en"
	if p, e := recordByID(db, r.Org, firstNonEmpty(r.Customer, r.Supplier)); e == nil {
		party, language = p.Title, firstNonEmpty(str(p.Data, "language"), "en")
	}
	documents := func(kind string) ([]Object, error) {
		found, e := recordsWhere(db, `org=? AND kind=? AND parent=? ORDER BY updated DESC, id LIMIT 100`, r.Org, kind, r.ID)
		out := []Object{}
		for _, d := range found {
			if external(a) && kind == "credits" && d.Status != "posted" {
				continue
			}
			amount := num(d.Data, "amount")
			if total := num(r.Data, "total"); kind == "credits" && total > 0 {
				amount = roundHalfAway(amount*invoiceGross(r), total) // a credit is kept net; what it settles has its VAT
			}
			out = append(out, Object{"id": d.ID, "title": d.Title, "status": d.Status, "amount": amount, "at": firstNonEmpty(str(d.Data, "paidAt"), str(d.Data, "issued"), d.Updated), "reason": str(d.Data, "reason")})
		}
		return out, e
	}
	payments, e := documents("payments")
	if e != nil {
		return nil, e
	}
	credits, e := documents("credits")
	if e != nil {
		return nil, e
	}
	due := str(r.Data, "due")
	left, e := creditable(db, r)
	if e != nil {
		return nil, e
	}
	out := Object{"number": r.numberIn(db), "language": language, "creditable": left, "supplier": supplier, "party": firstNonEmpty(r.Customer, r.Supplier), "partyTitle": party, "currency": firstNonEmpty(str(r.Data, "currency"), "NOK"),
		"issued": str(r.Data, "issued"), "due": due, "overdue": due != "" && due < todayString() && open > 0, "net": net, "vatTotal": gross - net, "gross": gross, "paid": num(r.Data, "paid"), "credited": credited, "open": open,
		"payments": payments, "credits": credits, "vat": []vatGroup{}, "lines": []Object{}, "source": r.Parent, "sourceTitle": ""}
	source, e := recordByID(db, r.Org, r.Parent)
	if e != nil {
		return out, nil
	}
	out["sourceTitle"] = source.Title
	if !supplier {
		lines := objects(r.Data, "lines")
		if len(lines) == 0 {
			if lines, e = orderInvoiceLines(db, source); e != nil {
				return nil, e
			}
		}
		// The lines hold the id of the site; a person reads its name.
		sites := siteNamesOf(db, r.Org, source.Customer)
		for _, l := range lines {
			l["site"] = firstNonEmpty(sites[str(l, "site")], str(l, "site"))
		}
		out["lines"], out["vat"] = lines, vatByRate(lines)
		return out, nil
	}
	m, e := matchInvoice(db, r, source)
	if e != nil {
		return nil, e
	}
	var receipts int
	if e = db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='receipts' AND parent=?`, r.Org, source.ID).Scan(&receipts); e != nil {
		return nil, e
	}
	codes := m.Codes
	if manual, ok := r.Data["codes"].([]any); ok && r.Status == "disputed" {
		for _, c := range manual {
			if s, _ := c.(string); s != "" && !contains(codes, s) {
				codes = append(codes, s)
			}
		}
	}
	if posted(r.Status) || r.Status == "voided" {
		codes = []string{}
	}
	var ordered, received int64
	for _, l := range purchaseLinesWithIDs(source) {
		ordered += num(l, "quantity") * num(l, "cost")
		received += num(l, "received") * num(l, "cost")
	}
	out["match"] = Object{"lines": m.Lines, "charges": m.Charges, "codes": codes, "variance": m.Variance, "large": m.Large, "tolerances": tolerances(db, r.Org), "orderedFreight": num(source.Data, "shipping"),
		"purchaseCurrency": firstNonEmpty(str(source.Data, "currency"), "NOK"), "purchaseNet": ordered, "receivedNet": received, "receipts": receipts, "purchaseStatus": source.Status, "reference": str(r.Data, "reference"),
		"waitsForManager": r.Status == "disputed" && str(r.Data, "varianceRequestedBy") != "", "requestedBy": str(r.Data, "varianceRequestedBy"), "disputeReason": str(r.Data, "disputeReason"), "acceptedVariance": num(r.Data, "acceptedVariance")}
	return out, nil
}
