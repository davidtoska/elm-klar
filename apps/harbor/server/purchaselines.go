package main

import (
	"encoding/json"
	"time"
)

// Purchases with lines (H17): `set-lines` on a draft, the approval facts, the typed `view` block and
// the list rows.

type purchaseLineInput struct {
	ID       string `json:"id"`
	Product  string `json:"product"`
	Quantity int64  `json:"quantity"`
	Cost     int64  `json:"cost"`
	Due      string `json:"due"`
}

// setPurchaseLines replaces the lines of a draft purchase. Every line is checked at once and reported
// as lines.<n>.<field>; one line keeps the old top-level keys, several drop them.
func (o Operation) setPurchaseLines(r Record) (Record, error) {
	var input []purchaseLineInput
	if e := json.Unmarshal([]byte(o.command.Fields["lines"]), &input); e != nil {
		return r, invalid("lines", "Send the lines as a JSON list.")
	}
	if len(input) == 0 {
		return r, invalid("lines", "Add at least one line.")
	}
	if len(input) > maxPurchaseLines {
		return r, invalid("lines", "A purchase holds at most 500 lines.")
	}
	today := clock().UTC().Format("2006-01-02")
	problems := map[string]string{}
	lines := []Object{}
	seen := map[string]bool{}
	for i, in := range input {
		n := i + 1
		p, e := o.sameKind(in.Product, "products")
		switch {
		case e != nil:
			problems[lineKey(n, "product")] = "Choose a product of this organisation."
		case p.Status == "discontinued":
			problems[lineKey(n, "product")] = p.Title + " is discontinued."
		case seen[in.Product]:
			problems[lineKey(n, "product")] = "This product is already on another line."
		}
		seen[in.Product] = true
		if in.Quantity < 1 || in.Quantity > 1_000_000 {
			problems[lineKey(n, "quantity")] = "Enter a whole number from 1 to 1000000."
		}
		cost := in.Cost
		if cost == 0 && e == nil {
			cost = num(p.Data, "cost")
		}
		if cost < 1 {
			problems[lineKey(n, "cost")] = "Enter a cost above zero."
		}
		if in.Due != "" {
			if _, e := time.Parse("2006-01-02", in.Due); e != nil {
				problems[lineKey(n, "due")] = "Use a date as YYYY-MM-DD."
			} else if in.Due < today {
				problems[lineKey(n, "due")] = "The date is in the past."
			}
		}
		id := in.ID
		if id == "" {
			id = newID("line")
		}
		lines = append(lines, Object{"id": id, "product": in.Product, "quantity": in.Quantity, "received": 0, "invoiced": 0, "cost": cost, "due": in.Due})
	}
	if len(problems) > 0 {
		return r, &Problem{Status: 422, Code: "validation", Message: "Correct the marked lines; nothing was saved.", Fields: problems}
	}
	data := purchaseData(lines, str(r.Data, "warehouse"), firstNonEmpty(str(r.Data, "currency"), "NOK"), str(r.Data, "requestedBy"))
	total := num(data, "total") + num(r.Data, "shipping")
	for _, k := range []string{"lines", "total", "quantity", "received", "due"} {
		r.Data[k] = data[k]
	}
	r.Data["total"] = total
	if len(lines) == 1 {
		r.Data["product"], r.Data["cost"] = data["product"], data["cost"]
	} else {
		delete(r.Data, "product")
		delete(r.Data, "cost")
	}
	delete(r.Data, "approval")
	delete(r.Data, "approvedBy")
	delete(r.Data, "approvedRevision")
	if e := o.save(&r); e != nil {
		return r, e
	}
	return r, o.setOverlimit(&r)
}

// purchaseFacts derives the facts a purchase policy talks about: total in NOK, the supplier, and late
// (a line is due after the need date of the order it serves).
func purchaseFacts(db DB, r Record) map[string]any {
	late := false
	if order, e := recordByID(db, r.Org, r.Parent); e == nil {
		need := str(order.Data, "due")
		for _, l := range objects(r.Data, "lines") {
			if d := str(l, "due"); need != "" && d != "" && d > need {
				late = true
			}
		}
	}
	return map[string]any{"total": majorNOK(db, r.Org, firstNonEmpty(str(r.Data, "currency"), "NOK"), num(r.Data, "total")), "supplier": r.Supplier, "late": late}
}

// purchaseView is the typed block of the purchase page: lines with their product, the supplier and
// warehouse names, the totals and the approval.
func purchaseView(db DB, org string, r Record, today time.Time) (Object, error) {
	lines := []Object{}
	var quantity, received, invoiced, sum int64
	for _, l := range purchaseLinesOf(r) {
		line := clone(l)
		if p, e := recordByID(db, org, str(l, "product")); e == nil {
			line["title"], line["sku"] = p.Title, str(p.Data, "sku")
		}
		if len(objects(r.Data, "lines")) == 0 {
			line["id"], line["quantity"], line["received"], line["cost"] = "line-1", num(r.Data, "quantity"), num(r.Data, "received"), num(r.Data, "cost")
			line["due"] = firstString(r.Data, "revisedDue", "acknowledgedDue", "due")
		}
		line["amount"] = num(line, "quantity") * num(line, "cost")
		quantity += num(line, "quantity")
		received += num(line, "received")
		invoiced += num(line, "invoiced")
		sum += num(line, "amount")
		lines = append(lines, line)
	}
	approval, e := approvalView(db, r, today)
	if e != nil {
		return nil, e
	}
	supplier, warehouse := "", ""
	if s, e := recordByID(db, org, r.Supplier); e == nil {
		supplier = s.Title
	}
	if w, e := recordByID(db, org, str(r.Data, "warehouse")); e == nil {
		warehouse = w.Title
	}
	var number string
	if e = db.QueryRow(`SELECT number FROM records WHERE org=? AND id=?`, org, r.ID).Scan(&number); e != nil {
		return nil, e
	}
	return Object{"number": number, "lines": lines, "quantity": quantity, "received": received, "invoiced": invoiced, "sum": sum, "shipping": num(r.Data, "shipping"), "total": num(r.Data, "total"),
		"currency": firstNonEmpty(str(r.Data, "currency"), "NOK"), "supplier": r.Supplier, "supplierTitle": supplier, "warehouse": str(r.Data, "warehouse"), "warehouseTitle": warehouse,
		"approval": approval, "due": firstString(r.Data, "revisedDue", "acknowledgedDue", "due"), "overlimit": truthy(r.Data, "overlimit"), "order": str(r.Data, "order"), "requestedBy": str(r.Data, "requestedBy")}, nil
}

// purchaseRow is a list row with the number of lines.
type purchaseRow struct {
	Row
	Lines int  `json:"lines"`
	Late  bool `json:"late"`
}

func purchaseRows(db DB, a Actor, page any) (any, error) {
	items, ok := page.([]any)
	if !ok {
		return page, nil
	}
	today := todayString()
	out := make([]any, 0, len(items))
	for _, item := range items {
		row := purchaseRow{Row: item.(Row)}
		if e := db.QueryRow(`SELECT count(*) FROM purchase_lines WHERE org=? AND purchase_id=?`, a.Org, row.ID).Scan(&row.Lines); e != nil {
			return nil, e
		}
		row.Late = row.Date != "" && row.Date < today && contains([]string{"placed", "acknowledged", "delayed", "partially received"}, row.Status)
		out = append(out, row)
	}
	return out, nil
}
