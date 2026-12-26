package main

import (
	"encoding/json"
	"fmt"
	"hash/fnv"
	"sort"
	"strings"
)

// The receiving desk (H18, signature F): `receive-lines` on a purchase, the scan route and the
// list of what is expected.

// receiveInput is one row of the `lines` field of receive-lines.
type receiveInput struct {
	Line     string `json:"line"`
	Received int64  `json:"received"`
	Damaged  int64  `json:"damaged"`
	Bin      string `json:"bin"`
}

// overTolerance is how many units above the open quantity are accepted without a reason: 2 %, at
// least one unit (plan section 5 F).
func overTolerance(open int64) int64 { return max(1, open*2/100) }

// eanOf is the EAN-13 a product gets when it is given none (productEAN, products.go): the code is
// derived from the SKU (prefix 70, eight digits of a hash, the check digit).
func eanOf(sku string) string {
	h := fnv.New32a()
	_, _ = h.Write([]byte(sku))
	body := fmt.Sprintf("70%010d", uint64(h.Sum32())%10000000000)
	sum := 0
	for i, c := range body {
		d := int(c - '0')
		if i%2 == 1 {
			d *= 3
		}
		sum += d
	}
	return body + string(rune('0'+(10-sum%10)%10))
}

// receiveLines posts a receipt for several lines of a purchase in one transaction: per line a
// usable batch and, when damaged, a quarantined one, with their receipt movements.
func (o Operation) receiveLines(r Record) (Record, error) {
	f := o.command.Fields
	var input []receiveInput
	if e := json.Unmarshal([]byte(f["lines"]), &input); e != nil {
		return r, invalid("lines", say("Send the lines as a JSON list.", "Send linjene som en JSON-liste."))
	}
	if len(input) == 0 || len(input) > maxPurchaseLines {
		return r, invalid("lines", say("Receive at least one line.", "Motta minst én linje."))
	}
	warehouse := firstNonEmpty(str(r.Data, "warehouse"), f["warehouse"])
	if _, e := o.sameKind(warehouse, "warehouses"); e != nil {
		return r, invalid("warehouse", say("The purchase has no warehouse to receive into.", "Innkjøpet har ikke noe lager å motta varene på."))
	}
	var evidence []string
	if f["evidence"] != "" {
		if e := json.Unmarshal([]byte(f["evidence"]), &evidence); e != nil {
			return r, invalid("evidence", say("Send the evidence as a JSON list of staged file ids.", "Send dokumentasjonen som en JSON-liste med id-er for opplastede filer."))
		}
	}
	lines := objects(r.Data, "lines")
	legacy := len(lines) == 0
	if legacy {
		lines = []Object{{"id": "line-1", "product": str(r.Data, "product"), "quantity": num(r.Data, "quantity"), "received": num(r.Data, "received")}}
	}
	problems := map[string]string{}
	seen := map[string]bool{}
	var total, damagedTotal int64
	over := false
	for i, in := range input {
		n := i + 1
		at := -1
		for k, l := range lines {
			if str(l, "id") == in.Line {
				at = k
			}
		}
		switch {
		case at < 0:
			problems[lineKey(n, "line")] = say("This purchase has no such line.", "Innkjøpet har ingen slik linje.")
			continue
		case seen[in.Line]:
			problems[lineKey(n, "line")] = say("This line is already on another row.", "Linjen står alt på en annen rad.")
		}
		seen[in.Line] = true
		open := num(lines[at], "quantity") - num(lines[at], "received")
		switch {
		case in.Received < 0 || in.Received > 1_000_000:
			problems[lineKey(n, "received")] = say("Enter a whole number from 0 to 1000000.", "Skriv et helt tall fra 0 til 1000000.")
		case in.Damaged < 0 || in.Damaged > in.Received:
			problems[lineKey(n, "damaged")] = say("Damaged units are part of the received units.", "De skadde enhetene er en del av de mottatte.")
		case in.Received-open > overTolerance(open) && strings.TrimSpace(f["reason"]) == "":
			problems[lineKey(n, "received")] = sayf("%s above the open %d by more than the tolerance: a manager's reason is needed.", "%s over de åpne %d med mer enn toleransen: en leder må gi en begrunnelse.", oneOrMany(in.Received-open, say("1 unit is", "1 enhet er"), sayf("%d units are", "%d enheter er", in.Received-open)), open)
		}
		if in.Received > open {
			over = true
		}
		total += in.Received
		damagedTotal += in.Damaged
	}
	if len(problems) > 0 {
		return r, &Problem{Status: 422, Code: "validation", Message: say("Correct the marked lines; nothing was posted.", "Rett linjene som er merket; ingenting er bokført."), Fields: problems}
	}
	if total == 0 {
		return r, invalid("lines", say("Nothing was received: enter a quantity on at least one line.", "Ingenting er mottatt: skriv et antall på minst én linje."))
	}
	if damagedTotal > 0 && len(evidence) == 0 {
		return r, invalid("evidence", say("Damaged goods need evidence: attach a photo or a file.", "Skadde varer krever dokumentasjon: legg ved et bilde eller en fil."))
	}
	files := []Record{}
	for _, id := range evidence {
		a, e := o.sameKind(id, "attachments")
		if e != nil || str(a.Data, "target") != r.ID || (a.Status != "staged" && a.Status != "attached") {
			return r, invalid("evidence", say("Attach files staged on this purchase.", "Legg ved filer som er lastet opp på dette innkjøpet."))
		}
		files = append(files, a)
	}
	receipt, e := o.add("receipts", joined(titleReceipt, r.Title), "posted", r.ID, r.Customer, r.Supplier, Object{"purchase": r.ID, "quantity": total, "damaged": damagedTotal, "warehouse": warehouse, "evidence": f["reason"], "lines": input})
	if e != nil {
		return r, e
	}
	for _, in := range input {
		if in.Received == 0 {
			continue
		}
		at := 0
		for k, l := range lines {
			if str(l, "id") == in.Line {
				at = k
			}
		}
		bin := firstNonEmpty(strings.TrimSpace(in.Bin), strings.TrimSpace(f["bin"]), "Receiving")
		for _, part := range []struct {
			q      int64
			status string
		}{{in.Received - in.Damaged, "available"}, {in.Damaged, "quarantined"}} {
			if part.q == 0 {
				continue
			}
			batch, e := o.addNumbered("stock", o.nameOf(str(lines[at], "product")), part.status, receipt.ID, "", "", Object{"product": str(lines[at], "product"), "warehouse": warehouse, "bin": bin, "purchase": r.ID})
			if e != nil {
				return r, e
			}
			if e = o.movement("receipt", batch.ID, receipt.ID, part.q, "Purchase receipt"); e != nil {
				return r, e
			}
		}
		lines[at]["received"] = num(lines[at], "received") + in.Received
	}
	for _, a := range files {
		a.Status, a.Parent = "attached", r.ID
		a.Data["evidence"] = "Receipt " + receipt.ID
		if e = o.save(&a); e != nil {
			return r, e
		}
	}
	var received, ordered int64
	complete := true
	for _, l := range lines {
		received += num(l, "received")
		ordered += num(l, "quantity")
		if num(l, "received") < num(l, "quantity") {
			complete = false
		}
	}
	if !legacy {
		asObjects := make([]any, len(lines))
		for i, l := range lines {
			asObjects[i] = map[string]any(l)
		}
		r.Data["lines"] = asObjects
	}
	r.Data["received"] = received
	if over {
		r.Data["overReceipt"] = true
		r.Data["overReceiptReason"] = f["reason"]
	}
	r.Status = "partially received"
	if complete {
		r.Status = "received"
	}
	return r, o.save(&r)
}

// scanRoute answers GET P/scan?code=: the product of an EAN-13 or a SKU, or 404 notFound.
func (c *Ctx) scanRoute() (any, error) {
	code := strings.TrimSpace(c.r.URL.Query().Get("code"))
	if code != "" {
		products, e := recordsWhere(c.s.store.db, `org=? AND kind='products'`, c.a.Org)
		if e != nil {
			return nil, e
		}
		for _, p := range products {
			if sku := str(p.Data, "sku"); sku != "" && (strings.EqualFold(sku, code) || productEAN(p.Data) == code) {
				return Object{"product": p.ID, "sku": sku, "title": p.Title, "ean": productEAN(p.Data)}, nil
			}
		}
	}
	return nil, fail(404, "notFound", say("No product has this code.", "Ingen produkter har denne koden."))
}

type expectedLine struct {
	ID       string `json:"id"`
	Product  string `json:"product"`
	Title    string `json:"title"`
	SKU      string `json:"sku"`
	EAN      string `json:"ean"`
	Expected int64  `json:"expected"`
	Due      string `json:"due"`
}

type expectedItem struct {
	ID             string         `json:"id"`
	Kind           string         `json:"kind"`
	Title          string         `json:"title"`
	Status         string         `json:"status"`
	Revision       int            `json:"revision"`
	Supplier       string         `json:"supplierTitle"`
	Warehouse      string         `json:"warehouse"`
	WarehouseTitle string         `json:"warehouseTitle"`
	Due            string         `json:"due"`
	Bucket         string         `json:"bucket"`
	Open           int64          `json:"open"`
	Lines          []expectedLine `json:"lines"`
}

// receivingList answers GET P/receiving?warehouse=&from=&to=&chosen=: purchases with open lines and
// transfers in transit that arrive in the range, late ones first. A warehouse member sees their
// warehouses only. The default range ends two weeks from today and has no start, so late ones show.
// What `chosen` names is in the list also when it comes at another time: its page leads here.
func (c *Ctx) receivingList() (any, error) {
	q := c.r.URL.Query()
	db, today := c.s.store.db, clock().UTC()
	to := q.Get("to")
	if to == "" {
		to = today.AddDate(0, 0, 14).Format("2006-01-02")
	}
	from, day := q.Get("from"), today.Format("2006-01-02")
	own := memberWarehouses(db, c.a)
	items := []expectedItem{}
	raw, e := recordsWhere(db, `org=? AND ((kind='purchases' AND status IN (`+openPurchaseStates+`)) OR (kind='transfers' AND status='in transit'))`, c.a.Org)
	if e != nil {
		return nil, e
	}
	for _, r := range raw {
		warehouse := str(r.Data, "warehouse")
		if (len(own) > 0 && !contains(own, warehouse)) || (q.Get("warehouse") != "" && q.Get("warehouse") != warehouse) {
			continue
		}
		item := expectedItem{ID: r.ID, Kind: r.Kind, Title: r.Title, Status: r.Status, Revision: r.Revision, Warehouse: warehouse, Lines: []expectedLine{}}
		if r.Supplier != "" {
			if s, e := recordByID(db, c.a.Org, r.Supplier); e == nil {
				item.Supplier = s.Title
			}
		}
		if w, e := recordByID(db, c.a.Org, warehouse); e == nil {
			item.WarehouseTitle = w.Title
		}
		if r.Kind == "purchases" {
			for _, l := range purchaseLinesOf(r) {
				line := clone(l)
				if len(objects(r.Data, "lines")) == 0 {
					line["id"], line["quantity"], line["received"] = "line-1", num(r.Data, "quantity"), num(r.Data, "received")
					line["due"] = firstString(r.Data, "revisedDue", "acknowledgedDue", "due")
				}
				open := num(line, "quantity") - num(line, "received")
				if open <= 0 {
					continue
				}
				el := expectedLine{ID: str(line, "id"), Product: str(line, "product"), Expected: open, Due: str(line, "due")}
				if p, e := recordByID(db, c.a.Org, el.Product); e == nil {
					el.Title, el.SKU = p.Title, str(p.Data, "sku")
					el.EAN = productEAN(p.Data)
				}
				item.Open += open
				item.Lines = append(item.Lines, el)
				if item.Due == "" || (el.Due != "" && el.Due < item.Due) {
					item.Due = el.Due
				}
			}
			if item.Due == "" {
				item.Due = firstString(r.Data, "revisedDue", "acknowledgedDue", "due")
			}
		} else {
			item.Open = num(r.Data, "quantity")
			item.Due = firstString(r.Data, "due", "expected")
			if p, e := recordByID(db, c.a.Org, str(r.Data, "product")); e == nil {
				item.Lines = append(item.Lines, expectedLine{ID: "line-1", Product: p.ID, Title: p.Title, SKU: str(p.Data, "sku"), EAN: productEAN(p.Data), Expected: item.Open})
			}
		}
		if item.Open <= 0 || r.ID != q.Get("chosen") && item.Due != "" && (item.Due > to || item.Due < from) {
			continue
		}
		switch {
		case item.Due != "" && item.Due < day:
			item.Bucket = "late"
		case item.Due == day:
			item.Bucket = "today"
		default:
			item.Bucket = "week"
		}
		items = append(items, item)
	}
	sort.SliceStable(items, func(i, j int) bool {
		if items[i].Due != items[j].Due {
			return items[i].Due < items[j].Due
		}
		return items[i].ID < items[j].ID
	})
	return Object{"items": items, "total": len(items), "today": day, "snapshot": now(), "range": Object{"from": from, "to": to}}, nil
}
