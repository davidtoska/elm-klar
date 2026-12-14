package main

import (
	"fmt"
)

func (o Operation) supplierInvoice() (Record, error) {
	f := o.command.Fields
	p, e := o.sameKind(f["purchase"], "purchases")
	if e != nil {
		return Record{}, e
	}
	q, e := positive(f, "quantity", 1000000)
	if e != nil {
		return Record{}, e
	}
	price, e := positive(f, "price", 100000000)
	if e != nil {
		return Record{}, e
	}
	if !contains([]string{"NOK", "EUR"}, f["currency"]) {
		return Record{}, invalid("currency", "Use NOK or EUR.")
	}
	var duplicate int
	e = o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='invoices' AND supplier=? AND json_extract(data,'$.reference')=?`, o.actor.Org, p.Supplier, f["reference"]).Scan(&duplicate)
	if e != nil {
		return Record{}, e
	}
	status := "issued"
	if duplicate > 0 {
		status = "disputed"
	}
	return o.add("invoices", "Supplier invoice · "+f["reference"], status, p.ID, "", p.Supplier, Object{"purchase": p.ID, "direction": "supplier", "reference": f["reference"], "quantity": q, "price": price, "total": q * price, "currency": f["currency"], "paid": 0, "duplicate": duplicate > 0})
}

func (o Operation) invoice(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "match":
		if str(r.Data, "direction") == "supplier" {
			var duplicate int
			e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='invoices' AND supplier=? AND id!=? AND json_extract(data,'$.reference')=?`, r.Org, r.Supplier, r.ID, str(r.Data, "reference")).Scan(&duplicate)
			if e != nil {
				return r, e
			}
			if duplicate > 0 {
				return r, fail(409, "duplicate_invoice", "Duplicate supplier invoice reference. No payment is allowed; resolve the duplicate with the supplier.")
			}
			p, e := getRecord(o.db, r.Org, r.Parent)
			if e != nil {
				return r, e
			}
			if str(p.Data, "currency") != str(r.Data, "currency") {
				return r, invalid("currency", "Invoice and purchase currencies differ.")
			}
			if num(p.Data, "cost") != num(r.Data, "price") {
				return r, invalid("price", "The invoiced price differs from the approved purchase.")
			}
			var matched int64
			e = o.db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.quantity')),0) FROM records WHERE org=? AND kind='invoices' AND parent=? AND id!=? AND status IN ('matched','partially settled','settled')`, r.Org, p.ID, r.ID).Scan(&matched)
			if e != nil {
				return r, e
			}
			if matched+num(r.Data, "quantity") > num(p.Data, "received") {
				return r, invalid("quantity", "The invoiced quantity exceeds unbilled receipt evidence.")
			}
		} else {
			order, e := getRecord(o.db, r.Org, r.Parent)
			if e != nil {
				return r, e
			}
			if order.Status != "fulfilled" || num(order.Data, "total") != num(r.Data, "total") {
				return r, fail(409, "evidence_missing", "The invoice does not reconcile with completed delivery and accepted terms.")
			}
		}
		r.Status = "matched"
		r.Data["matchEvidence"] = f["reason"]
	case "pay":
		var credits int64
		if e := o.db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.amount')),0) FROM records WHERE org=? AND kind='credits' AND parent=?`, r.Org, r.ID).Scan(&credits); e != nil {
			return r, e
		}
		amount, e := positive(f, "amount", num(r.Data, "total")-num(r.Data, "paid")-credits)
		if e != nil {
			return r, e
		}
		if _, e = o.add("payments", "Settlement · "+r.Title, "posted", r.ID, r.Customer, r.Supplier, Object{"amount": amount, "currency": str(r.Data, "currency"), "reason": f["reason"]}); e != nil {
			return r, e
		}
		r.Data["paid"] = num(r.Data, "paid") + amount
		r.Status = "partially settled"
		if num(r.Data, "paid")+credits == num(r.Data, "total") {
			r.Status = "settled"
		}
		if str(r.Data, "direction") == "customer" {
			order, e := getRecord(o.db, r.Org, r.Parent)
			if e != nil {
				return r, e
			}
			order.Data["financial"] = r.Status
			if e = o.save(&order); e != nil {
				return r, e
			}
		}
	}
	return r, o.save(&r)
}

func humanAmount(n int64, currency string) string {
	return fmt.Sprintf("%s %d.%02d", currency, n/100, n%100)
}
