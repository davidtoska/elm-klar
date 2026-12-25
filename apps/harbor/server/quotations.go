package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"sort"
	"strings"
	"time"
)

// Quotation workspace (screen 7, signature A, slice H13): price resolution by list and date, line
// arithmetic with half-away rounding, VAT per rate group, `create`, `edit-header`, `set-lines`,
// `new-revision` and the typed `view`.

// floorBp is the margin over cost under which a line is accepted but flagged (fact underFloor).
const floorBp = 800

// roundHalfAway divides n by d (d > 0) and rounds half away from zero.
func roundHalfAway(n, d int64) int64 {
	if n < 0 {
		return -((-n + d/2) / d)
	}
	return (n + d/2) / d
}

type vatGroup struct {
	Rate int64 `json:"rate"`
	Net  int64 `json:"net"`
	Vat  int64 `json:"vat"`
}

// vatByRate groups net per rate and rounds each group's VAT once (plan section 3).
func vatByRate(lines []Object) []vatGroup {
	byRate := map[int64]int64{}
	for _, l := range lines {
		byRate[num(l, "vatBp")] += num(l, "net")
	}
	out := []vatGroup{}
	for rate, net := range byRate {
		out = append(out, vatGroup{Rate: rate, Net: net, Vat: roundHalfAway(net*rate, 10000)})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Rate > out[j].Rate })
	return out
}

type resolvedPrice struct {
	Price     int64
	List      string
	ValidFrom string
}

// resolvePrice is the customer's list at the date, else the organisation's standard list.
func resolvePrice(db DB, org, list, product, date string) (resolvedPrice, bool, error) {
	for _, l := range []string{list, org + "-pricelist-standard"} {
		if l == "" {
			continue
		}
		var p resolvedPrice
		e := db.QueryRow(`SELECT p.price, COALESCE(r.title,''), p.valid_from FROM prices p LEFT JOIN records r ON r.id=p.list
			WHERE p.org=? AND p.list=? AND p.product=? AND p.valid_from<=? ORDER BY p.valid_from DESC LIMIT 1`, org, l, product, date).Scan(&p.Price, &p.List, &p.ValidFrom)
		if e == sql.ErrNoRows {
			continue
		}
		if e != nil {
			return p, false, e
		}
		if i := strings.Index(p.List, " · "); i >= 0 {
			p.List = p.List[i+len(" · "):]
		}
		return p, true, nil
	}
	return resolvedPrice{}, false, nil
}

// lineInput is one row of the `set-lines` field as the client sends it.
type lineInput struct {
	ID       string `json:"id"`
	Product  string `json:"product"`
	Site     string `json:"site"`
	Quantity int64  `json:"quantity"`
	Price    int64  `json:"price"`
	Discount int64  `json:"discount"`
	Due      string `json:"due"`
}

func lineKey(n int, field string) string { return fmt.Sprintf("lines.%d.%s", n, field) }

// setLines validates every line and reports every problem at once as lines.<n>.<field> (n from 1).
func (o Operation) setLines(r Record) (Record, error) {
	var input []lineInput
	if e := json.Unmarshal([]byte(o.command.Fields["lines"]), &input); e != nil {
		return r, invalid("lines", say("Send the lines as a JSON list.", "Send linjene som en JSON-liste."))
	}
	if len(input) == 0 {
		return r, invalid("lines", say("Add at least one line.", "Legg til minst én linje."))
	}
	if len(input) > 500 {
		return r, invalid("lines", say("A quotation holds at most 500 lines.", "Et tilbud har høyst 500 linjer."))
	}
	customer, e := o.sameKind(r.Customer, "customers")
	if e != nil {
		return r, e
	}
	old := map[string]Object{}
	for _, l := range objects(r.Data, "lines") {
		old[str(l, "id")] = l
	}
	resolved, problems, e := o.resolveLines(customer, old, input, nil)
	if e != nil {
		return r, e
	}
	if len(problems) > 0 {
		return r, &Problem{Status: 422, Code: "validation", Message: say("Correct the marked lines; nothing was saved.", "Rett linjene som er merket; ingenting er lagret."), Fields: problems}
	}
	r.Data["lines"] = resolved.lines
	r.Data["total"] = lineTotal(resolved.lines)
	r.Data["quantity"] = orderedQuantity(r)
	r.Data["underFloor"] = len(resolved.under) > 0
	r.Data["underFloorLines"] = resolved.under
	backToDraft(&r)
	return r, o.save(&r)
}

// resolvedLines are the lines to store, and those under the margin floor.
type resolvedLines struct{ lines, under []Object }

// resolveLines checks the typed lines of a quotation or an order and fills in price, list, VAT and cost.
// `old` are the stored lines by id. A line that `keep` accepts stays as it is stored, unchecked.
func (o Operation) resolveLines(customer Record, old map[string]Object, input []lineInput, keep func(lineInput) bool) (resolvedLines, map[string]string, error) {
	sites := map[string]bool{}
	for _, s := range objects(customer.Data, "sites") {
		sites[str(s, "id")] = true
	}
	exempt := str(customer.Data, "vat") == "exempt"
	today := clock().Format("2006-01-02")
	problems := map[string]string{}
	lines := []Object{}
	under := []Object{}
	for i, in := range input {
		n := i + 1
		if keep != nil && keep(in) {
			line := clone(old[in.ID])
			line["position"] = n
			lines = append(lines, line)
			continue
		}
		p, e := o.sameKind(in.Product, "products")
		if e != nil {
			problems[lineKey(n, "product")] = say("Choose a product of this organisation.", "Velg et av organisasjonens produkter.")
			continue
		}
		if p.Status != "active" {
			problems[lineKey(n, "product")] = p.Title + say(" is discontinued.", " er utgått.") + o.insteadOf(p)
		}
		if !sites[in.Site] {
			problems[lineKey(n, "site")] = say("Choose one of the customer's sites.", "Velg et av kundens steder.")
		}
		if in.Quantity < 1 || in.Quantity > 100000 {
			problems[lineKey(n, "quantity")] = say("Enter a whole number from 1 to 100000.", "Skriv et helt tall fra 1 til 100000.")
		}
		if in.Discount < 0 || in.Discount > 10000 {
			problems[lineKey(n, "discount")] = say("Enter a discount from 0 to 100 %.", "Skriv en rabatt fra 0 til 100 %.")
		}
		if in.Due != "" {
			if _, e := time.Parse("2006-01-02", in.Due); e != nil {
				problems[lineKey(n, "due")] = say("Use a date as YYYY-MM-DD.", "Bruk en dato på formen ÅÅÅÅ-MM-DD.")
			} else if in.Due < today {
				problems[lineKey(n, "due")] = say("The wanted date is in the past.", "Den ønskede datoen har passert.")
			}
		}
		id := in.ID
		prev, known := old[id]
		if !known {
			id = newID("line")
		}
		listName, validFrom := str(prev, "priceList"), str(prev, "priceFrom")
		price := in.Price
		if !known || str(prev, "product") != in.Product || listName == "" {
			resolved, ok, e := resolvePrice(o.db, o.actor.Org, str(customer.Data, "priceList"), in.Product, today)
			if e != nil {
				return resolvedLines{}, nil, e
			}
			if ok {
				listName, validFrom = resolved.List, resolved.ValidFrom
				if price == 0 {
					price = resolved.Price
				}
			} else if price == 0 {
				price = num(p.Data, "price")
			}
		}
		cost := num(p.Data, "cost")
		net := lineNet(in.Quantity, price, in.Discount)
		unit := roundHalfAway(price*(10000-in.Discount), 10000)
		if price < 1 {
			problems[lineKey(n, "price")] = say("Enter a price above zero.", "Skriv en pris over null.")
		} else if unit < cost {
			problems[lineKey(n, "price")] = sayf("Below cost %d.%02d", "Under kostpris %d,%02d", cost/100, cost%100)
		} else if unit*10000 < cost*(10000+floorBp) {
			under = append(under, Object{"line": n, "id": id, "unit": unit, "cost": cost})
		}
		vat := num(p.Data, "vatBp")
		if exempt {
			vat = 0
		}
		lines = append(lines, Object{"id": id, "position": n, "product": in.Product, "site": in.Site, "quantity": in.Quantity, "price": price,
			"discount": in.Discount, "due": in.Due, "net": net, "vatBp": vat, "cost": cost, "priceList": listName, "priceFrom": validFrom, "delivered": num(prev, "delivered")})
	}
	return resolvedLines{lines, under}, problems, nil
}

// backToDraft: any change after review sets the quotation back to draft and drops the approval. What a
// reviewer sent it back for stays until it is submitted again: it is what the preparer is correcting.
func backToDraft(r *Record) {
	r.Status = "draft"
	delete(r.Data, "approvedBy")
	delete(r.Data, "approvedRevision")
	delete(r.Data, "approvedTotal")
	if stoppedBy(objects(objectOf(r.Data, "approval"), "steps")) == "" {
		delete(r.Data, "approval")
	}
}

func (o Operation) editHeader(r Record) (Record, error) {
	f := o.command.Fields
	until, e := dateValue(f, "validUntil")
	if e == nil && until != str(r.Data, "validUntil") {
		until, e = comingDate(f, "validUntil")
	}
	if e != nil {
		return r, e
	}
	terms, e := positive(f, "paymentTerms", 120)
	if e != nil {
		return r, e
	}
	r.Data["validUntil"] = until
	r.Data["paymentTerms"] = terms
	r.Data["note"] = strings.TrimSpace(f["note"])
	backToDraft(&r)
	return r, o.save(&r)
}

// newRevision supersedes a sent or returned quotation with a draft copy; the old one never changes again.
func (o Operation) newRevision(r Record) (Record, error) {
	data := clone(r.Data)
	for _, k := range []string{"approvedBy", "approvedRevision", "approvedTotal", "sentAt", "submittedBy", "reviewReason", "returnedBy", "returnedAt", "lostReason", "approval"} {
		delete(data, k)
	}
	data["previous"] = r.ID
	data["revisionNumber"] = num(r.Data, "revisionNumber") + 1
	next, e := o.add("quotations", r.Title, "draft", r.Parent, r.Customer, "", data)
	if e != nil {
		return r, e
	}
	r.Status = "superseded"
	r.Data["supersededBy"] = next.ID
	if e = o.save(&r); e != nil {
		return r, e
	}
	return next, nil
}

// createQuotation is an empty draft for a customer; lines come with set-lines.
func (o Operation) createQuotation() (Record, error) {
	f := o.command.Fields
	c, e := o.sameKind(f["customer"], "customers")
	if e != nil {
		return Record{}, invalid("customer", say("Choose a customer.", "Velg en kunde."))
	}
	until := defaultValidity()
	title := firstNonEmpty(strings.TrimSpace(f["title"]), c.Title)
	return o.addNumbered("quotations", title, "draft", "", c.ID, "", Object{"customer": c.ID, "lines": []Object{}, "total": 0, "quantity": 0,
		"currency": firstNonEmpty(str(c.Data, "currency"), "NOK"), "validUntil": until, "date": until, "paymentTerms": num(c.Data, "paymentTerms"), "owner": o.actor.ID, "revisionNumber": 1})
}

func recordByID(db DB, org, id string) (Record, error) {
	rs, e := recordsWhere(db, `org=? AND id=?`, org, id)
	if e != nil {
		return Record{}, e
	}
	if len(rs) == 0 {
		return Record{}, fail(404, "notFound", say("Record unavailable.", "Posten er ikke tilgjengelig."))
	}
	return rs[0], nil
}

// quotationView is the typed block of the quotation workspace.
func quotationView(db DB, org string, r Record, today time.Time) (Object, error) {
	customer, e := recordByID(db, org, r.Customer)
	if e != nil {
		return nil, e
	}
	warehouse := firstNonEmpty(str(customer.Data, "warehouse"), str(r.Data, "warehouse"))
	raw := objects(r.Data, "lines")
	products := map[string]Object{}
	for _, l := range raw {
		products[str(l, "product")] = nil
	}
	for id := range products {
		if p, e := recordByID(db, org, id); e == nil {
			products[id] = Object{"title": p.Title, "sku": str(p.Data, "sku"), "status": p.Status, "cost": num(p.Data, "cost"), "vatBp": num(p.Data, "vatBp")}
		}
	}
	exempt := str(customer.Data, "vat") == "exempt"
	lines := []Object{}
	own := []demandLine{}
	var net, cost int64
	for i, l := range raw {
		p := products[str(l, "product")]
		line := clone(l)
		if _, ok := l["net"]; !ok {
			line["net"] = lineNet(num(l, "quantity"), num(l, "price"), num(l, "discount"))
		}
		if _, ok := l["cost"]; !ok {
			line["cost"] = num(p, "cost")
		}
		if _, ok := l["vatBp"]; !ok {
			line["vatBp"] = num(p, "vatBp")
			if exempt {
				line["vatBp"] = int64(0)
			}
		}
		line["position"] = i + 1
		line["productTitle"] = firstNonEmpty(str(p, "title"), str(l, "product"))
		line["sku"] = str(p, "sku")
		line["productStatus"] = str(p, "status")
		due := firstNonEmpty(str(l, "due"), str(r.Data, "due"), today.Format("2006-01-02"))
		own = append(own, demandLine{ID: str(l, "id"), Product: str(l, "product"), Warehouse: warehouse, Due: due, Position: i + 1, Quantity: num(l, "quantity"), Own: true})
		net += num(line, "net")
		cost += num(line, "cost") * num(l, "quantity")
		lines = append(lines, line)
	}
	if !contains([]string{"draft", "rejected", "in review", "approved", "sent", "confirmed"}, r.Status) {
		own = nil // a decided offer asks for nothing any more
	}
	avail, e := availabilityOf(db, org, r.ID, own, today)
	if e != nil {
		return nil, e
	}
	var inStock, short, shortUnits int
	earliest := ""
	for _, l := range lines {
		a := avail[str(l, "id")]
		if a.Incoming == nil {
			a.Incoming = []incomingPart{}
		}
		l["availability"] = a
		if a.Short > 0 {
			short++
			shortUnits += int(a.Short)
			if a.Earliest != "" && (earliest == "" || a.Earliest > earliest) {
				earliest = a.Earliest
			}
		} else {
			inStock++
		}
	}
	groups := vatByRate(lines)
	var vat int64
	for _, g := range groups {
		vat += g.Vat
	}
	sites := []Object{}
	for _, s := range objects(customer.Data, "sites") {
		sites = append(sites, Object{"id": str(s, "id"), "name": str(s, "name")})
	}
	approval, e := approvalView(db, r, today)
	if e != nil {
		return nil, e
	}
	editable := contains([]string{"draft", "rejected", "in review", "approved"}, r.Status)
	return Object{
		"lines": lines, "net": net, "vat": groups, "vatTotal": vat, "gross": net + vat, "cost": cost, "margin": net - cost,
		"currency": firstNonEmpty(str(r.Data, "currency"), "NOK"), "warehouse": warehouse, "sites": sites,
		"customerTitle": customer.Title, "language": firstNonEmpty(str(customer.Data, "language"), "en"), "priceList": str(customer.Data, "priceList"),
		"validUntil": firstNonEmpty(str(r.Data, "validUntil"), str(r.Data, "date")), "paymentTerms": num(r.Data, "paymentTerms"), "note": str(r.Data, "note"),
		"availability": Object{"inStock": inStock, "short": short, "shortUnits": shortUnits, "earliest": earliest},
		"approval":     approval, "returned": returnedView(db, r), "changeRequest": objectOf(r.Data, "changeRequest"), "declined": declinedView(db, r), "underFloor": objects(r.Data, "underFloorLines"), "editable": editable, "status": r.Status,
	}, nil
}

// declinedView is why the customer said no: the code, the words that came with it and who wrote them. Nil for
// every other quotation.
func declinedView(db DB, r Record) any {
	if r.Status != "declined" {
		return nil
	}
	by := ""
	if id := str(r.Data, "declinedBy"); id != "" {
		by = memberName(db, r.Org, id)
	}
	return Object{"code": str(r.Data, "lostReason"), "reason": str(r.Data, "reviewReason"), "byName": by}
}

// quotationRow is a Quotations list row with the margin in basis points of the net (screen 6);
// MarginBp is null for a role without margin.read and for a quotation without lines; LostReason is
// the reason code of a rejected, declined or expired quotation (H14).
type quotationRow struct {
	Row
	MarginBp   *int64 `json:"marginBp"`
	LostReason string `json:"lostReason"`
}

func quotationRows(db DB, a Actor, page any) (any, error) {
	items, ok := page.([]any)
	if !ok {
		return page, nil
	}
	out := make([]any, 0, len(items))
	costs := map[string]int64{}
	for _, item := range items {
		row := quotationRow{Row: item.(Row)}
		r, e := recordByID(db, a.Org, row.ID)
		if e != nil {
			return nil, e
		}
		if contains([]string{"rejected", "declined", "expired"}, r.Status) {
			row.LostReason = str(r.Data, "lostReason")
		}
		if can(a, "margin.read") {
			var net, cost int64
			for _, l := range objects(r.Data, "lines") {
				// As quotationView: lines of the request's `quote` carry neither net nor cost.
				if _, ok := l["net"]; ok {
					net += num(l, "net")
				} else {
					net += lineNet(num(l, "quantity"), num(l, "price"), num(l, "discount"))
				}
				unit, ok := l["cost"]
				if !ok {
					product := str(l, "product")
					if _, known := costs[product]; !known {
						if p, e := recordByID(db, a.Org, product); e == nil {
							costs[product] = num(p.Data, "cost")
						}
					}
					unit = costs[product]
				}
				cost += num(Object{"c": unit}, "c") * num(l, "quantity")
			}
			if net > 0 {
				bp := roundHalfAway((net-cost)*10000, net)
				row.MarginBp = &bp
			}
		}
		out = append(out, row)
	}
	return out, nil
}
