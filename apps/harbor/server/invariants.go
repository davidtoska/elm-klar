package main

import "fmt"

// checkInvariants returns one line per broken invariant of SPEC section 3 (L1-L9); nothing means
// the database is consistent. The seed test and the ticker test both call it. Rules that need the
// document store (invoices, purchases) are read in Go, not with json_extract.
func checkInvariants(db DB) []string {
	var broken []string
	count := func(query string, args ...any) int {
		var n int
		if e := db.QueryRow(query, args...).Scan(&n); e != nil {
			broken = append(broken, "query failed: "+e.Error())
		}
		return n
	}
	report := func(rule string, n int) {
		if n > 0 {
			broken = append(broken, fmt.Sprintf("%s: %d rows", rule, n))
		}
	}
	// L1 stock levels agree with the ledger and the reservations.
	report("L1 on_hand differs from the ledger", count(`SELECT count(*) FROM (
SELECT org,product,warehouse,sum(quantity) q FROM movements GROUP BY org,product,warehouse) m
LEFT JOIN stock_levels l ON l.org=m.org AND l.product=m.product AND l.warehouse=m.warehouse WHERE COALESCE(l.on_hand,0)!=m.q`))
	report("L1 stock level without a ledger", count(`SELECT count(*) FROM stock_levels l WHERE on_hand!=COALESCE((SELECT sum(quantity) FROM movements m WHERE m.org=l.org AND m.product=l.product AND m.warehouse=l.warehouse),0)`))
	report("L1 held differs from the ledger", count(`SELECT count(*) FROM stock_levels l WHERE held!=COALESCE((SELECT sum(m.quantity) FROM movements m JOIN records b ON b.id=m.batch WHERE m.org=l.org AND m.product=l.product AND m.warehouse=l.warehouse AND b.status!='available'),0)`))
	report("L1 reserved differs from the reservations", count(`SELECT count(*) FROM stock_levels l WHERE reserved!=COALESCE((SELECT sum(x.quantity) FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=l.org AND b.product=l.product AND b.warehouse=l.warehouse AND b.status='available'),0)`))
	// L2 no negative batch, no reservation above the balance, none on a batch that is not available.
	report("L2 negative batch balance", count(`SELECT count(*) FROM (SELECT batch FROM movements GROUP BY batch HAVING sum(quantity)<0)`))
	report("L2 reservation above the balance", count(`SELECT count(*) FROM (SELECT x.batch FROM reservations x GROUP BY x.batch HAVING sum(x.quantity)>COALESCE((SELECT sum(quantity) FROM movements m WHERE m.batch=x.batch),0))`))
	report("L2 reservation on a batch that is not available", count(`SELECT count(*) FROM reservations x JOIN records b ON b.id=x.batch WHERE b.status NOT IN ('available','exhausted') AND x.quantity>0`))
	// L3 order lines.
	report("L3 delivered outside 0..quantity", count(`SELECT count(*) FROM order_lines WHERE delivered<0 OR delivered>quantity`))
	report("L3 reserved above what is left", count(`SELECT count(*) FROM order_lines WHERE reserved>quantity-delivered`))
	report("L3 line net is not the rounded product", count(`SELECT count(*) FROM order_lines WHERE net!=(quantity*price*(10000-discount_bp)+5000)/10000`))
	report("L3 order amount differs from its lines", count(`SELECT count(*) FROM records r JOIN (SELECT order_id,sum(net) n FROM order_lines GROUP BY order_id) l ON l.order_id=r.id WHERE r.kind='orders' AND r.amount!=l.n`))
	// L6 bookings.
	report("L6 booking ends before it starts", count(`SELECT count(*) FROM booking_slots WHERE end_ms<=start_ms`))
	report("L6 overlapping bookings", count(`SELECT count(*) FROM booking_slots a JOIN booking_slots b ON a.org=b.org AND a.resource=b.resource AND a.booking<b.booking AND a.active=1 AND b.active=1 AND a.start_ms<b.end_ms AND b.start_ms<a.end_ms`))
	// L9 purchase lines.
	report("L9 received below 0 or invoiced above received", count(`SELECT count(*) FROM purchase_lines WHERE received<0 OR invoiced>received`))
	report("L9 received above ordered", count(`SELECT count(*) FROM purchase_lines l WHERE received>quantity AND NOT EXISTS (SELECT 1 FROM records r WHERE r.id=l.purchase_id AND json_extract(r.data,'$.overReceipt')=1)`))
	purchases, e := recordsWhere(db, `kind='purchases' AND status!='draft'`)
	if e != nil {
		return append(broken, "purchases: "+e.Error())
	}
	wrong := 0
	for _, p := range purchases {
		var sum int64
		for _, l := range objects(p.Data, "lines") {
			sum += num(l, "quantity") * num(l, "cost")
		}
		if len(objects(p.Data, "lines")) > 0 && sum+num(p.Data, "shipping") != p.Amount() {
			wrong++
		}
	}
	report("L9 purchase total differs from its lines", wrong)
	// L7 settled amounts and credits.
	invoices, e := recordsWhere(db, `kind='invoices'`)
	if e != nil {
		return append(broken, "invoices: "+e.Error())
	}
	credits, e := recordsWhere(db, `kind='credits'`)
	if e != nil {
		return append(broken, "credits: "+e.Error())
	}
	credited := map[string]int64{}
	for _, c := range credits {
		if c.Status == "rejected" {
			continue
		}
		credited[c.Parent+"|"+c.Org] += num(c.Data, "amount")
	}
	over, duplicates := 0, 0
	for _, in := range invoices {
		limit := num(in.Data, "gross")
		if limit == 0 {
			limit = num(in.Data, "total")
		}
		if num(in.Data, "paid") > limit || credited[in.ID+"|"+in.Org] > num(in.Data, "total") {
			over++
		}
		if truthy(in.Data, "duplicate") && (in.Status == "matched" || in.Status == "settled") {
			duplicates++
		}
	}
	report("L7 settled or credited above the invoice", over)
	report("L7 duplicate invoice matched or settled", duplicates)
	return broken
}

// Amount is the record's projected net amount.
func (r Record) Amount() int64 { return num(r.Data, "total") }
