package main

// Credit notes (H31): records of the kind `credits` under a customer invoice. The amount is net; the
// invoice's own share of VAT follows it (creditedGross). A credit never takes the invoice below
// nothing, counted with those that wait for approval. The credit policies (section 5 C, target
// `credit`) decide whether it is posted at once or waits for another person.

// creditable is the net amount of an invoice that is not credited yet, waiting credits included.
func creditable(db DB, invoice Record) (int64, error) {
	var net int64
	e := db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.amount')),0) FROM records WHERE org=? AND kind='credits' AND parent=? AND status!='rejected'`, invoice.Org, invoice.ID).Scan(&net)
	return max(0, num(invoice.Data, "total")-net), e
}

func creditInvoiceAction() Action {
	return entry("credit", text("Create credit note", "Lag kreditnota"), text("Take a net amount off the invoice; its VAT follows. Over the limit of the credit policy another person approves it.", "Trekk et nettobeløp fra fakturaen; momsen følger med. Over grensen i kredittregelen godkjenner en annen."), "finance", "issued|matched|partially settled|settled",
		field("credit", say("Net amount", "Nettobeløp"), say("At most what is not credited yet.", "Høyst det som ikke er kreditert ennå.")).money(""), reasonField)
}

func createCreditAction() Action {
	return entry("create", text("New credit note", "Ny kreditnota"), text("Take a net amount off a customer invoice.", "Trekk et nettobeløp fra en kundefaktura."), "finance", "",
		field("invoice", say("Invoice", "Faktura"), "").lookup("invoices"), field("amount", say("Net amount", "Nettobeløp"), say("At most what is not credited yet.", "Høyst det som ikke er kreditert ennå.")).money(""), optional("return", say("Return", "Retur"), say("The return it settles.", "Returen den gjør opp.")).lookup("returns"), reasonField)
}

func creditActions() []Action {
	return []Action{
		entry("approve", text("Approve credit", "Godkjenn kreditt"), text("Post the credit note on its invoice.", "Bokfør kreditnotaen på fakturaen."), "finance manager", "awaiting approval", reasonField),
		entry("reject", text("Refuse credit", "Avslå kreditt"), text("Nothing is credited. A return behind it goes back to finance.", "Ingenting krediteres. En retur bak den går tilbake til økonomi."), "finance manager", "awaiting approval", reasonField),
	}
}

func (o Operation) createCredit() (Record, error) {
	f := o.command.Fields
	invoice, e := o.sameKind(f["invoice"], "invoices")
	if e != nil {
		return Record{}, e
	}
	var from Record
	if f["return"] != "" {
		if from, e = o.sameKind(f["return"], "returns"); e != nil {
			return Record{}, e
		}
		if str(from.Data, "order") != invoice.Parent {
			return Record{}, invalid("return", say("The return belongs to another order than the invoice.", "Returen hører til en annen ordre enn fakturaen."))
		}
		if from.Status != "inspected" {
			return Record{}, invalid("return", say("Only an inspected return that is not credited yet can be settled.", "Bare en kontrollert retur som ikke er kreditert, kan gjøres opp."))
		}
	}
	amount, e := amountOf(f, "amount", 1_000_000_000_000, "")
	if e != nil {
		return Record{}, e
	}
	return o.issueCreditOn(invoice, amount, from, f["reason"], "amount")
}

// creditInvoice is the same from the invoice's own page.
func (o Operation) creditInvoice(r Record) (Record, error) {
	amount, e := amountOf(o.command.Fields, "credit", 1_000_000_000_000, str(r.Data, "currency"))
	if e != nil {
		return r, e
	}
	return o.issueCreditOn(r, amount, Record{}, o.command.Fields["reason"], "credit")
}

func (o Operation) issueCredit(invoice Record, amount int64, from Record, reason string) (Record, error) {
	return o.issueCreditOn(invoice, amount, from, reason, "amount")
}

// issueCreditOn makes the credit note; field is where a too large amount is reported.
func (o Operation) issueCreditOn(invoice Record, amount int64, from Record, reason, field string) (Record, error) {
	if str(invoice.Data, "direction") != "customer" {
		return Record{}, invalid("invoice", say("Only an invoice to a customer is credited here.", "Bare en faktura til en kunde krediteres her."))
	}
	if invoice.Status == "voided" {
		return Record{}, invalid("invoice", say("This invoice is annulled.", "Fakturaen er annullert."))
	}
	left, e := creditable(o.db, invoice)
	if e != nil {
		return Record{}, e
	}
	currency := firstNonEmpty(str(invoice.Data, "currency"), "NOK")
	if amount > left {
		return Record{}, invalid(field, say("At most ", "Høyst ")+humanAmount(left, currency)+say(" of this invoice is not credited yet.", " av denne fakturaen er ikke kreditert ennå."))
	}
	number, e := nextNumber(o.db, invoice.Org, "credits")
	if e != nil {
		return Record{}, e
	}
	credit := Record{Org: invoice.Org, Kind: "credits", Title: joined(titleCredit, number), Status: "posted", Parent: invoice.ID, Customer: invoice.Customer, CreatedBy: o.actor.ID,
		Data: Object{"number": number, "amount": amount, "currency": currency, "return": from.ID, "reason": reason, "issued": todayString(), "owner": o.actor.ID}}
	steps, e := approvalSteps(o.db, credit, clock())
	if e != nil {
		return Record{}, e
	}
	if len(steps) > 0 {
		if e = noSeat(steps); e != nil {
			return Record{}, e
		}
		credit.Status = "awaiting approval"
		credit.Data["approval"] = Object{"steps": steps}
	} else {
		credit.Data["approvedBy"] = o.actor.ID
	}
	if credit, e = o.add("credits", credit.Title, credit.Status, credit.Parent, credit.Customer, "", credit.Data); e != nil {
		return credit, e
	}
	if from.ID != "" {
		from.Data["credit"] = credit.ID
		from.Status = "resolved"
		if e = o.save(&from); e != nil {
			return credit, e
		}
	}
	if credit.Status == "posted" {
		return credit, o.postCredit(credit)
	}
	return credit, nil
}

// postCredit gives the invoice its new state: with nothing left to pay it is settled when the
// customer has paid the rest, and credited when nothing was paid.
func (o Operation) postCredit(credit Record) error {
	invoice, e := getRecord(o.db, credit.Org, credit.Parent)
	if e != nil {
		return e
	}
	open, e := openAmount(o.db, invoice)
	if e != nil || open > 0 || contains([]string{"settled", "credited"}, invoice.Status) {
		return e
	}
	invoice.Status = "credited"
	if num(invoice.Data, "paid") > 0 {
		invoice.Status = "settled"
	}
	if order, e := getRecord(o.db, invoice.Org, invoice.Parent); e == nil {
		order.Data["financial"] = invoice.Status
		if e = o.save(&order); e != nil {
			return e
		}
	}
	return o.save(&invoice)
}

func (o Operation) changeCredit(r Record) (Record, error) {
	switch o.command.Action {
	case "approve":
		if r.CreatedBy == o.actor.ID {
			return r, fail(403, "independentReview", say("The person who prepared the credit cannot approve it.", "Den som laget kreditten, kan ikke godkjenne den."))
		}
		if e := o.decide(&r, clock()); e != nil {
			return r, e
		}
		if r.Status != "approved" {
			return r, o.save(&r)
		}
		r.Status = "posted"
		if e := o.save(&r); e != nil {
			return r, e
		}
		return r, o.postCredit(r)
	case "reject":
		seated, e := o.seated(r, clock())
		if e != nil {
			return r, e
		}
		if !seated {
			return r, fail(403, "notASeat", say("Only the named people of the current step can refuse this credit.", "Bare personene i det gjeldende trinnet kan avslå denne kreditten."))
		}
		r.Status = "rejected"
		o.sendBack(&r, "rejected")
		if e = o.notifyOf(r, "was refused", "ble avslått"); e != nil {
			return r, e
		}
		if from := str(r.Data, "return"); from != "" {
			back, e := getRecord(o.db, r.Org, from)
			if e != nil {
				return r, e
			}
			back.Status = "inspected"
			delete(back.Data, "credit")
			if e = o.save(&back); e != nil {
				return r, e
			}
		}
	}
	return r, o.save(&r)
}

// creditView is the typed block of a credit note, for its page and for the printed document.
func creditView(db DB, a Actor, r Record) (Object, error) {
	invoice, e := recordByID(db, r.Org, r.Parent)
	if e != nil {
		return nil, e
	}
	net := num(r.Data, "amount")
	gross := net
	if total := num(invoice.Data, "total"); total > 0 {
		gross = roundHalfAway(net*invoiceGross(invoice), total)
	}
	out := Object{"number": r.numberIn(db), "language": "en", "invoice": invoice.ID, "invoiceNumber": invoice.numberIn(db), "party": "", "currency": firstNonEmpty(str(r.Data, "currency"), "NOK"), "issued": firstNonEmpty(str(r.Data, "issued"), day(r.Updated)),
		"net": net, "vatTotal": gross - net, "gross": gross, "reason": str(r.Data, "reason"), "refusal": str(r.Data, "reviewReason"), "return": str(r.Data, "return"), "returnNumber": "", "lines": []Object{}, "approval": nil}
	if c, e := recordByID(db, r.Org, r.Customer); e == nil {
		out["party"], out["language"] = c.Title, firstNonEmpty(str(c.Data, "language"), "en")
	}
	if from, e := recordByID(db, r.Org, str(r.Data, "return")); e == nil {
		out["returnNumber"] = from.numberIn(db)
		lines := []Object{}
		for _, l := range returnLines(from) {
			if q := creditUnitsOf(l); q > 0 {
				title := str(l, "product")
				if p, e := recordByID(db, r.Org, title); e == nil {
					title = p.Title
				}
				lines = append(lines, Object{"title": title, "quantity": q})
			}
		}
		out["lines"] = lines
	}
	if external(a) {
		return out, nil
	}
	if r.Status == "awaiting approval" || len(objects(objectOf(r.Data, "approval"), "steps")) > 0 {
		if out["approval"], e = approvalView(db, r, clock()); e != nil {
			return nil, e
		}
	}
	return out, nil
}
