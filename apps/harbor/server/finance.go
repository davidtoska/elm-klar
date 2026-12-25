package main

import (
	"encoding/json"
	"fmt"
	"strconv"
	"strings"
)

// supplierInvoice registers a supplier's invoice on a purchase (H20). `lines` is a JSON list of
// {purchaseLine, quantity, price}; without it `quantity` and `price` are one line of a one-line
// purchase, and without those the invoice covers everything received and not yet invoiced at the
// purchase's prices. `freight` is a charge beside the lines.
func (o Operation) supplierInvoice() (Record, error) {
	f := o.command.Fields
	p, e := o.sameKind(f["purchase"], "purchases")
	if e != nil {
		return Record{}, e
	}
	if !contains([]string{"NOK", "EUR"}, f["currency"]) {
		return Record{}, invalid("currency", say("Use NOK or EUR.", "Bruk NOK eller EUR."))
	}
	lines, e := invoiceLineInput(p, f)
	if e != nil {
		return Record{}, e
	}
	freight, e := chargeOf(f, "freight", 100000000, f["currency"])
	if e != nil {
		return Record{}, e
	}
	charges := []Object{}
	if freight > 0 {
		charges = append(charges, Object{"label": say("Freight", "Frakt"), "amount": freight})
	}
	total := freight
	for _, l := range lines {
		total += num(l, "quantity") * num(l, "price")
	}
	issued, due := todayString(), clock().UTC().AddDate(0, 0, 30).Format("2006-01-02")
	if f["due"] != "" {
		if due, e = dateValue(f, "due"); e != nil {
			return Record{}, e
		}
	}
	var duplicate int
	e = o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='invoices' AND supplier=? AND number=? AND status!='voided'`, o.actor.Org, p.Supplier, f["reference"]).Scan(&duplicate)
	if e != nil {
		return Record{}, e
	}
	status := "issued"
	data := Object{"purchase": p.ID, "direction": "supplier", "reference": f["reference"], "lines": lines, "charges": charges, "total": total, "currency": f["currency"], "issued": issued, "due": due, "paid": 0, "duplicate": duplicate > 0}
	if duplicate > 0 {
		status = "disputed"
		data["codes"] = []string{"duplicateReference"}
	}
	r := Record{Org: o.actor.Org, Parent: p.ID, Supplier: p.Supplier, Data: data}
	if m, e := matchInvoice(o.db, r, p); e != nil {
		return Record{}, e
	} else if m.Received > 0 {
		data["variance"] = m.kind()
	}
	return o.add("invoices", "Supplier invoice · "+f["reference"], status, p.ID, "", p.Supplier, data)
}

// amountOf reads an amount above zero in minor units; a refusal names the limit as money.
func amountOf(f map[string]string, key string, most int64, currency string) (int64, error) {
	n, e := strconv.ParseInt(strings.TrimSpace(f[key]), 10, 64)
	switch {
	case e != nil || n < 1:
		return 0, invalid(key, say("Enter an amount above zero.", "Skriv et beløp over null."))
	case n > most:
		return 0, invalid(key, say("At most ", "Høyst ")+humanAmount(most, firstNonEmpty(currency, "NOK"))+".")
	}
	return n, nil
}

// chargeOf reads an amount that may be nothing.
func chargeOf(f map[string]string, key string, most int64, currency string) (int64, error) {
	if v := strings.TrimSpace(f[key]); v == "" || v == "0" {
		return 0, nil
	}
	return amountOf(f, key, most, currency)
}

func invoiceLineInput(p Record, f map[string]string) ([]Object, error) {
	known := map[string]Object{}
	stored := purchaseLinesWithIDs(p)
	for _, l := range stored {
		known[str(l, "id")] = l
	}
	if strings.TrimSpace(f["lines"]) != "" {
		var in []struct {
			PurchaseLine string `json:"purchaseLine"`
			Quantity     int64  `json:"quantity"`
			Price        int64  `json:"price"`
		}
		if e := json.Unmarshal([]byte(f["lines"]), &in); e != nil || len(in) == 0 || len(in) > 500 {
			return nil, invalid("lines", say("Give 1 to 500 lines, each with purchaseLine, quantity and price.", "Oppgi 1 til 500 linjer, hver med purchaseLine, quantity og price."))
		}
		problems, seen, out := map[string]string{}, map[string]bool{}, []Object{}
		for i, l := range in {
			if known[l.PurchaseLine] == nil || seen[l.PurchaseLine] {
				problems[lineKey(i, "purchaseLine")] = say("Choose each line of the purchase at most once.", "Velg hver linje i innkjøpet høyst én gang.")
			}
			if l.Quantity < 0 || l.Quantity > 1000000 {
				problems[lineKey(i, "quantity")] = say("Enter a whole number from 0 to 1,000,000.", "Skriv et helt tall fra 0 til 1 000 000.")
			}
			if l.Price < 0 || l.Price > 100000000 {
				problems[lineKey(i, "price")] = say("Enter a price from 0.", "Skriv en pris fra 0.")
			}
			seen[l.PurchaseLine] = true
			if l.Quantity == 0 {
				continue // a line that is not on this invoice
			}
			out = append(out, Object{"purchaseLine": l.PurchaseLine, "quantity": l.Quantity, "price": l.Price})
		}
		if len(problems) > 0 {
			return nil, &Problem{Status: 422, Code: "validation", Message: say("Correct the invoice lines marked below.", "Rett fakturalinjene som er merket nedenfor."), Fields: problems}
		}
		if len(out) == 0 {
			return nil, invalid("lines.0.quantity", say("Enter the quantity of at least one line.", "Skriv antallet på minst én linje."))
		}
		return out, nil
	}
	if strings.TrimSpace(f["quantity"]) != "" || strings.TrimSpace(f["price"]) != "" {
		if len(stored) != 1 {
			return nil, invalid("quantity", say("This purchase has several lines: leave quantity and price empty to invoice everything received, or send the lines.", "Innkjøpet har flere linjer: la antall og pris stå tomt for å fakturere alt som er mottatt, eller send linjene."))
		}
		q, e := positive(f, "quantity", 1000000)
		if e != nil {
			return nil, e
		}
		price, e := amountOf(f, "price", 100000000, f["currency"])
		if e != nil {
			return nil, e
		}
		return []Object{{"purchaseLine": str(stored[0], "id"), "quantity": q, "price": price}}, nil
	}
	out := []Object{}
	for _, l := range stored {
		if open := num(l, "received") - num(l, "invoiced"); open > 0 {
			out = append(out, Object{"purchaseLine": str(l, "id"), "quantity": open, "price": num(l, "cost")})
		}
	}
	if len(out) == 0 {
		return nil, invalid("purchase", say("Nothing is received and still to be invoiced on this purchase.", "Ingenting på dette innkjøpet er mottatt og venter på faktura."))
	}
	return out, nil
}

func (o Operation) invoice(r Record) (Record, error) {
	switch o.command.Action {
	case "match":
		if str(r.Data, "direction") == "supplier" {
			return o.matchSupplierInvoice(r)
		}
		order := Record{}
		if r.Parent != "" {
			var e error
			if order, e = getRecord(o.db, r.Org, r.Parent); e != nil {
				return r, e
			}
		}
		if !contains([]string{"fulfilled", "closed"}, order.Status) || num(order.Data, "total") != num(r.Data, "total") {
			return r, fail(409, "evidenceMissing", say("The invoice does not reconcile with completed delivery and accepted terms.", "Fakturaen stemmer ikke med fullført levering og avtalte vilkår."))
		}
		r.Status = "matched"
		r.Data["matchEvidence"] = o.command.Fields["reason"]
	case "dispute":
		return o.disputeInvoice(r)
	case "accept-variance":
		return o.acceptVariance(r)
	case "void-duplicate":
		if !truthy(r.Data, "duplicate") {
			return r, fail(409, "notDuplicate", say("Only an invoice whose reference is already registered for this supplier can be voided.", "Bare en faktura med en referanse som alt er registrert på denne leverandøren, kan annulleres."))
		}
		r.Status = "voided"
		r.Data["voidReason"] = o.command.Fields["reason"]
	case "credit":
		return o.creditInvoice(r)
	case "pay":
		return o.settleInvoice(r)
	}
	return r, o.save(&r)
}

// settleInvoice appends one payment, never over the open amount: gross (net for a supplier
// invoice, which is registered net) less payments and credits.
func (o Operation) settleInvoice(r Record) (Record, error) {
	f := o.command.Fields
	if r.Status == "issued" && str(r.Data, "direction") == "supplier" {
		return r, fail(409, "notMatched", say("Match the invoice with the purchase before you pay it.", "Avstem fakturaen med innkjøpet før du betaler den."))
	}
	open, e := openAmount(o.db, r)
	if e != nil {
		return r, e
	}
	amount, e := amountOf(f, "amount", open, str(r.Data, "currency"))
	if e != nil {
		return r, e
	}
	if _, e = o.add("payments", joined(titleSettlement, r.Title), "posted", r.ID, r.Customer, r.Supplier, Object{"amount": amount, "currency": str(r.Data, "currency"), "reason": f["reason"], "paidAt": now()}); e != nil {
		return r, e
	}
	r.Data["paid"] = num(r.Data, "paid") + amount
	r.Status = "partially settled"
	if amount == open {
		r.Status = "settled"
	}
	if str(r.Data, "direction") == "customer" && r.Parent != "" {
		order, e := getRecord(o.db, r.Org, r.Parent)
		if e != nil {
			return r, e
		}
		order.Data["financial"] = r.Status
		if e = o.save(&order); e != nil {
			return r, e
		}
	}
	return r, o.save(&r)
}

// invoiceGross is what the invoice asks for: net and VAT, or the net total when no VAT is stored.
func invoiceGross(r Record) int64 {
	if g := num(r.Data, "gross"); g > 0 {
		return g
	}
	return num(r.Data, "total")
}

// creditedGross is what the credit notes of an invoice take off its gross amount: a credit is
// stored net, and carries the invoice's own share of VAT. One that waits for approval counts for nothing yet.
func creditedGross(db DB, r Record) (int64, error) {
	var net int64
	if e := db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.amount')),0) FROM records WHERE org=? AND kind='credits' AND parent=? AND status='posted'`, r.Org, r.ID).Scan(&net); e != nil {
		return 0, e
	}
	total := num(r.Data, "total")
	if net == 0 || total == 0 {
		return net, nil
	}
	return roundHalfAway(net*invoiceGross(r), total), nil
}

func openAmount(db DB, r Record) (int64, error) {
	if contains([]string{"voided", "settled", "credited"}, r.Status) {
		return 0, nil
	}
	credited, e := creditedGross(db, r)
	if e != nil {
		return 0, e
	}
	return max(0, invoiceGross(r)-num(r.Data, "paid")-credited), nil
}

// issueInvoice invoices a fulfilled order: the lines, the VAT per rate and the due date of the
// customer's payment terms are kept on the invoice.
func (o Operation) issueInvoice(r *Record) (Record, error) {
	source, e := orderInvoiceLines(o.db, *r)
	if e != nil {
		return Record{}, e
	}
	var vat int64
	for _, g := range vatByRate(source) {
		vat += g.Vat
	}
	terms := num(r.Data, "paymentTerms")
	if _, agreed := r.Data["paymentTerms"]; !agreed { // 0 days that were agreed are due at once
		c, e := getRecord(o.db, r.Org, r.Customer)
		if e != nil {
			return Record{}, e
		}
		terms = termsOf(c.Data)
	}
	net := num(r.Data, "total")
	number, e := nextNumber(o.db, r.Org, "invoices")
	if e != nil {
		return Record{}, e
	}
	return o.add("invoices", joined(titleInvoice, number), "issued", r.ID, r.Customer, "", Object{"reference": number, "direction": "customer", "lines": source, "total": net, "vat": vat, "gross": net + vat, "currency": str(r.Data, "currency"), "paid": 0, "order": r.ID,
		"issued": todayString(), "due": clock().UTC().AddDate(0, 0, int(terms)).Format("2006-01-02"), "quotation": str(r.Data, "quotation"), "quotationRevision": num(r.Data, "quotationRevision")})
}

// orderInvoiceLines are the order's lines as an invoice shows them, from `order_lines`.
func orderInvoiceLines(db DB, order Record) ([]Object, error) {
	rows, e := db.Query(`SELECT l.line,l.product,COALESCE(p.title,l.product),COALESCE(p.number,''),l.site,l.quantity,l.price,l.discount_bp,l.net,l.vat_bp FROM order_lines l LEFT JOIN records p ON p.id=l.product WHERE +l.org=? AND l.order_id=? ORDER BY l.position`, order.Org, order.ID)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := []Object{}
	for rows.Next() {
		var line, product, title, sku, site string
		var quantity, price, discount, net, vat int64
		if e = rows.Scan(&line, &product, &title, &sku, &site, &quantity, &price, &discount, &net, &vat); e != nil {
			return nil, e
		}
		out = append(out, Object{"id": line, "product": product, "title": title, "sku": sku, "site": site, "quantity": quantity, "price": price, "discount": discount, "net": net, "vatBp": vat})
	}
	return out, rows.Err()
}

// humanAmount is an amount in a sentence: "NOK 1,400.00", in Norwegian "1 400,00 kr".
func humanAmount(n int64, currency string) string {
	unit := strings.Replace(currency, "NOK", "kr", 1)
	whole := strconv.FormatInt(n/100, 10)
	for i := len(whole) - 3; i > 0 && whole[i-1] != '-'; i -= 3 {
		whole = whole[:i] + "\u00a0" + whole[i:]
	}
	return say(currency+" "+strings.ReplaceAll(whole, "\u00a0", ",")+fmt.Sprintf(".%02d", max(n%100, -(n%100))), fmt.Sprintf("%s,%02d\u00a0%s", whole, max(n%100, -(n%100)), unit))
}

// plainAmount is an amount as the history stores it, the same for every reader.
func plainAmount(n int64, currency string) string {
	return fmt.Sprintf("%s %d.%02d", currency, n/100, n%100)
}

// invoiceRow is a list row with what is left to pay.
type invoiceRow struct {
	Row
	Open  int64  `json:"open"`
	Party string `json:"party"`
}

func invoiceRows(db DB, a Actor, page any) (any, error) {
	items, ok := page.([]any)
	if !ok {
		return page, nil
	}
	out := make([]any, 0, len(items))
	for _, item := range items {
		row := invoiceRow{Row: item.(Row)}
		r, e := getRecord(db, a.Org, row.ID)
		if e != nil {
			return nil, e
		}
		if row.Open, e = openAmount(db, r); e != nil {
			return nil, e
		}
		if p, e := recordByID(db, a.Org, firstNonEmpty(r.Customer, r.Supplier)); e == nil {
			row.Party = p.Title
		}
		out = append(out, row)
	}
	return out, nil
}
