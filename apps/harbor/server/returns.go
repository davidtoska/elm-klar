package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Returns (H31). A return holds lines: {id, line (the order line), product, quantity, cause} and,
// once received, the quarantined batch its goods lie in. The inspection decides two things per
// line: where the goods go (restock + scrap = quantity) and what the customer gets (replace +
// credit, together at most the quantity). A return made on a delivery has one line; the older
// records keep it as quantity, product and line of the document itself.

var returnCauseCodes = []string{"damaged", "wrong-item", "defect", "not-needed", "other"}

// returnLines are the lines of a return, also of one that was stored without them.
func returnLines(r Record) []Object {
	if lines := objects(r.Data, "lines"); len(lines) > 0 {
		return lines
	}
	line := Object{"id": "1", "line": str(r.Data, "line"), "product": str(r.Data, "product"), "quantity": num(r.Data, "quantity"), "cause": firstNonEmpty(str(r.Data, "cause"), "other")}
	if b := str(r.Data, "batch"); b != "" {
		line["batch"] = b
	}
	if d := str(r.Data, "disposition"); d == "restock" {
		line["restock"], line["scrap"], line["replace"], line["credit"] = num(line, "quantity"), int64(0), int64(0), num(line, "quantity")
	}
	return []Object{line}
}

// returnedByLine sums what is already asked back per order line, over the returns that were not refused.
func returnedByLine(db DB, order Record) (map[string]int64, error) {
	found, e := recordsWhere(db, `org=? AND kind='returns' AND customer=? AND status!='rejected'`, order.Org, order.Customer)
	if e != nil {
		return nil, e
	}
	out := map[string]int64{}
	for _, r := range found {
		if str(r.Data, "order") != order.ID {
			continue
		}
		for _, l := range returnLines(r) {
			out[str(l, "line")] += num(l, "quantity")
		}
	}
	return out, nil
}

// siteNamesOf are the names of a customer's delivery sites by id.
func siteNamesOf(db DB, org, customer string) map[string]string {
	sites := map[string]string{}
	if c, e := recordByID(db, org, customer); e == nil {
		for _, s := range objects(c.Data, "sites") {
			sites[str(s, "id")] = str(s, "name")
		}
	}
	return sites
}

// returnableLines are the delivered lines of an order with what can still be sent back.
func returnableLines(db DB, order Record) ([]Object, error) {
	returned, e := returnedByLine(db, order)
	if e != nil {
		return nil, e
	}
	sites := siteNamesOf(db, order.Org, order.Customer)
	out := []Object{}
	for _, l := range objects(order.Data, "lines") {
		delivered := num(l, "delivered")
		if delivered == 0 {
			continue
		}
		title, sku := str(l, "product"), ""
		if p, e := recordByID(db, order.Org, title); e == nil {
			title, sku = p.Title, str(p.Data, "sku")
		}
		id := str(l, "id")
		out = append(out, Object{"line": id, "product": str(l, "product"), "title": title, "sku": sku, "site": firstNonEmpty(sites[str(l, "site")], str(l, "site")),
			"delivered": delivered, "returned": returned[id], "returnable": max(0, delivered-returned[id])})
	}
	return out, nil
}

// returnable answers GET P/orders/{id}/returnable for the form "New return".
func (c *Ctx) returnable() (any, error) {
	order, e := authorized(c.db, c.a, c.params["id"])
	if e != nil {
		return nil, e
	}
	if order.Kind != "orders" {
		return nil, fail(404, "notFound", say("Record unavailable.", "Posten er ikke tilgjengelig."))
	}
	lines, e := returnableLines(c.db, order)
	if e != nil {
		return nil, e
	}
	return Object{"order": order.ID, "title": order.Title, "lines": lines}, nil
}

func createReturnAction() Action {
	return entry("create", text("New return", "Ny retur"), text("Ask to send delivered goods back. Quality decides before anything is sent.", "Be om å sende leverte varer tilbake. Kvalitet avgjør før noe sendes."), "customer quality", "",
		field("order", say("Order", "Ordre"), "").lookup("orders"), field("lines", say("Lines (JSON)", "Linjer (JSON)"), "[{line,quantity,cause}]").is("json"), optional("notes", say("Notes", "Merknader"), "").is("multiline"))
}

type returnInput struct {
	Line     string `json:"line"`
	Quantity int64  `json:"quantity"`
	Cause    string `json:"cause"`
}

func (o Operation) createReturn() (Record, error) {
	f := o.command.Fields
	order, e := o.sameKind(f["order"], "orders")
	if e != nil {
		return Record{}, e
	}
	var in []returnInput
	if e := json.Unmarshal([]byte(f["lines"]), &in); e != nil || len(in) == 0 || len(in) > 200 {
		return Record{}, invalid("lines", say("Choose 1 to 200 lines to send back.", "Velg 1 til 200 linjer som skal sendes tilbake."))
	}
	possible, e := returnableLines(o.db, order)
	if e != nil {
		return Record{}, e
	}
	known := map[string]Object{}
	for _, l := range possible {
		known[str(l, "line")] = l
	}
	problems, seen, lines, total := map[string]string{}, map[string]bool{}, []Object{}, int64(0)
	for i, l := range in {
		from := known[l.Line]
		if from == nil || seen[l.Line] {
			problems[lineKey(i, "line")] = say("Choose each delivered line of the order at most once.", "Velg hver leverte linje på ordren høyst én gang.")
			continue
		}
		seen[l.Line] = true
		if left := num(from, "returnable"); l.Quantity < 1 || l.Quantity > left {
			problems[lineKey(i, "quantity")] = sayf("Enter a whole number from 1 to %d: what is delivered and not already sent back.", "Skriv et helt tall fra 1 til %d: det som er levert og ikke alt sendt tilbake.", left)
			if left == 0 {
				problems[lineKey(i, "quantity")] = say("Everything on this line is already sent back.", "Alt på denne linjen er alt sendt tilbake.")
			}
		}
		if !contains(returnCauseCodes, l.Cause) {
			problems[lineKey(i, "cause")] = say("Choose why the goods come back.", "Velg hvorfor varene kommer tilbake.")
		}
		lines = append(lines, Object{"id": fmt.Sprint(i + 1), "line": l.Line, "product": str(from, "product"), "quantity": l.Quantity, "cause": l.Cause})
		total += l.Quantity
	}
	if len(problems) > 0 {
		return Record{}, &Problem{Status: 422, Code: "validation", Message: say("Correct the lines marked below.", "Rett linjene som er merket nedenfor."), Fields: problems}
	}
	data := Object{"order": order.ID, "lines": lines, "quantity": total, "cause": str(lines[0], "cause"), "evidence": f["notes"], "requestedAt": todayString()}
	title := str(known[str(lines[0], "line")], "title")
	if len(lines) == 1 {
		data["product"], data["line"] = str(lines[0], "product"), str(lines[0], "line")
	} else {
		title = fmt.Sprintf("%s +%d", title, len(lines)-1)
	}
	return o.addNumbered("returns", title, "requested", order.ID, order.Customer, "", data)
}

func (o Operation) returnGoods(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "authorize":
		r.Status = "authorized"
		r.Data["authorization"] = f["reason"]
	case "reject":
		r.Status = "rejected"
		r.Data["rejection"] = f["reason"]
	case "receive":
		return o.receiveReturn(r)
	case "set-dispositions":
		return o.setDispositions(r)
	case "inspect":
		return o.inspectReturn(r)
	case "credit":
		return o.creditReturn(r)
	}
	return r, o.save(&r)
}

// receiveReturn puts the goods of each line in a batch of its own that cannot be sold yet.
func (o Operation) receiveReturn(r Record) (Record, error) {
	warehouse, e := o.sameKind(o.command.Fields["warehouse"], "warehouses")
	if e != nil {
		return r, e
	}
	lines := returnLines(r)
	for _, l := range lines {
		batch, e := o.returnBatch(r, l, warehouse.ID, "quarantined", num(l, "quantity"), "Returned goods received")
		if e != nil {
			return r, e
		}
		l["batch"] = batch.ID
	}
	r.Data["lines"], r.Data["batch"], r.Data["warehouse"] = lines, str(lines[0], "batch"), warehouse.ID
	r.Data["received"] = o.command.Fields["reason"]
	r.Status = "received"
	return r, o.save(&r)
}

func (o Operation) returnBatch(r Record, line Object, warehouse, status string, q int64, reason string) (Record, error) {
	batch, e := o.addNumbered("stock", joined(o.nameOf(str(line, "product")), "returned"), status, r.ID, "", "", Object{"product": str(line, "product"), "warehouse": warehouse, "bin": "Returns"})
	if e == nil {
		e = o.movement("return", batch.ID, r.ID, q, reason)
	}
	return batch, e
}

type dispositionInput struct {
	ID      string `json:"id"`
	Restock int64  `json:"restock"`
	Scrap   int64  `json:"scrap"`
	Replace int64  `json:"replace"`
	Credit  int64  `json:"credit"`
}

// setDispositions is the inspection: what is fit for sale leaves quarantine, what is scrapped
// leaves the ledger, a replacement becomes a line of the order without a price, and the units to
// credit wait for finance. Nothing to credit ends the return.
func (o Operation) setDispositions(r Record) (Record, error) {
	f := o.command.Fields
	var in []dispositionInput
	lines := returnLines(r)
	if e := json.Unmarshal([]byte(f["lines"]), &in); e != nil || len(in) != len(lines) {
		return r, invalid("lines", say("Decide every line of the return.", "Avgjør hver linje i returen."))
	}
	byID := map[string]dispositionInput{}
	problems := map[string]string{}
	for i, d := range in {
		byID[d.ID] = d
		if i >= len(lines) || d.ID != str(lines[i], "id") {
			return r, invalid("lines", say("Decide every line of the return, in its order.", "Avgjør hver linje i returen, i samme rekkefølge."))
		}
		q := num(lines[i], "quantity")
		if d.Restock < 0 || d.Scrap < 0 || d.Restock+d.Scrap != q {
			problems[lineKey(i, "restock")] = sayf("Restock and scrap must add up to %d.", "Tilbake på lager og kassert må til sammen bli %d.", q)
		}
		if d.Replace < 0 || d.Credit < 0 || d.Replace+d.Credit > q {
			problems[lineKey(i, "replace")] = sayf("Replace and credit are together at most %d.", "Erstattet og kreditert kan til sammen være høyst %d.", q)
		}
	}
	if len(problems) > 0 {
		return r, &Problem{Status: 422, Code: "validation", Message: say("Correct the lines marked below.", "Rett linjene som er merket nedenfor."), Fields: problems}
	}
	var credit int64
	replaced := []Object{}
	for _, l := range lines {
		d := byID[str(l, "id")]
		l["restock"], l["scrap"], l["replace"], l["credit"] = d.Restock, d.Scrap, d.Replace, d.Credit
		if e := o.placeGoods(r, l, f["reason"]); e != nil {
			return r, e
		}
		credit += d.Credit
		if d.Replace > 0 {
			replaced = append(replaced, l)
		}
	}
	if len(replaced) > 0 {
		if e := o.addReplacements(r, replaced); e != nil {
			return r, e
		}
	}
	r.Data["lines"], r.Data["inspection"], r.Data["creditUnits"] = lines, f["reason"], credit
	r.Status = "inspected"
	if credit == 0 {
		r.Status = "resolved"
	}
	return r, o.save(&r)
}

// placeGoods moves the inspected goods of one line. A return received before H31 may have no
// batch: then only what is kept enters the stock.
func (o Operation) placeGoods(r Record, l Object, reason string) error {
	restock, scrap := num(l, "restock"), num(l, "scrap")
	if str(l, "batch") == "" {
		if restock == 0 {
			return nil
		}
		warehouse, e := o.homeWarehouse(r, l)
		if e != nil {
			return e
		}
		batch, e := o.returnBatch(r, l, warehouse, "available", restock, "Returned goods restocked")
		l["batch"] = batch.ID
		return e
	}
	batch, e := getRecord(o.db, r.Org, str(l, "batch"))
	if e != nil {
		return e
	}
	if scrap > 0 {
		onHand, _, e := stockBalance(o.db, r.Org, batch.ID)
		if e != nil {
			return e
		}
		if onHand < scrap {
			return fail(409, "stockUnavailable", say("The batch of this return no longer holds the goods to scrap.", "Partiet fra denne returen har ikke lenger varene som skal kasseres."))
		}
		if e = o.movement("adjustment", batch.ID, r.ID, -scrap, "Scrapped after inspection of "+firstNonEmpty(r.numberIn(o.db), r.Title)); e != nil {
			return e
		}
	}
	batch.Status = "available"
	if restock == 0 {
		batch.Status = "exhausted"
	}
	batch.Data["releaseEvidence"] = reason
	return o.save(&batch)
}

// homeWarehouse is where the goods of a return without a batch belong: the return's warehouse, the
// order's, else the first of the organisation.
func (o Operation) homeWarehouse(r Record, l Object) (string, error) {
	if w := str(r.Data, "warehouse"); w != "" {
		return w, nil
	}
	if order, e := getRecord(o.db, r.Org, str(r.Data, "order")); e == nil && str(order.Data, "warehouse") != "" {
		return str(order.Data, "warehouse"), nil
	}
	var id string
	e := o.db.QueryRow(`SELECT id FROM records WHERE org=? AND kind='warehouses' ORDER BY id LIMIT 1`, r.Org).Scan(&id)
	return id, e
}

// numberIn is the number column of a record.
func (r Record) numberIn(db DB) string {
	var n string
	_ = db.QueryRow(`SELECT number FROM records WHERE org=? AND id=?`, r.Org, r.ID).Scan(&n)
	return n
}

// addReplacements puts the goods to replace on the order as lines with a full discount, promised in
// five working days: the order is delivered again, and its total and its invoice do not change.
func (o Operation) addReplacements(r Record, replaced []Object) error {
	order, e := getRecord(o.db, r.Org, str(r.Data, "order"))
	if e != nil {
		return e
	}
	if order.Status == "cancelled" {
		return invalid("lines", say("The order is cancelled, so nothing can be replaced on it.", "Ordren er avbestilt, så ingenting kan erstattes på den."))
	}
	lines := objects(order.Data, "lines")
	due := workday(clock().UTC(), 5).Format("2006-01-02")
	for _, l := range replaced {
		var from Object
		for _, x := range lines {
			if str(x, "id") == str(l, "line") {
				from = x
			}
		}
		if from == nil {
			return fail(409, "lineMissing", say("The order line no longer exists.", "Ordrelinjen finnes ikke lenger."))
		}
		added := clone(from)
		delete(added, "originalDue")
		added["id"], added["quantity"], added["delivered"], added["discount"] = newID("line"), num(l, "replace"), int64(0), int64(10000)
		added["due"], added["revisedDue"], added["lateQuantity"], added["replacementFor"] = due, due, num(l, "replace"), r.ID
		l["replacement"] = str(added, "id")
		lines = append(lines, added)
	}
	order.Data["lines"] = lines
	if contains([]string{"fulfilled", "closed"}, order.Status) {
		order.Status = "fulfilling"
	}
	return o.save(&order)
}

// inspectReturn is the inspection in one word, the action of before H31: it stays for callers of the API.
func (o Operation) inspectReturn(r Record) (Record, error) {
	f := o.command.Fields
	if !contains([]string{"restock", "repair", "replace", "reject"}, f["disposition"]) {
		return r, invalid("disposition", say("Choose restock, repair, replace or reject.", "Velg restock, repair, replace eller reject."))
	}
	r.Status = "inspected"
	r.Data["disposition"], r.Data["inspection"] = f["disposition"], f["reason"]
	switch f["disposition"] {
	case "restock":
		lines := returnLines(r)
		for _, l := range lines {
			l["restock"], l["scrap"], l["replace"], l["credit"] = num(l, "quantity"), int64(0), int64(0), num(l, "quantity")
			if e := o.placeGoods(r, l, f["reason"]); e != nil {
				return r, e
			}
		}
		r.Data["lines"] = lines
	case "reject":
		r.Status = "rejected"
	}
	return r, o.save(&r)
}

// creditUnitsOf is how many units of a line are to be credited; without an inspection per line, all of them.
func creditUnitsOf(l Object) int64 {
	if _, decided := l["credit"]; decided {
		return num(l, "credit")
	}
	return num(l, "quantity")
}

// returnCreditAmount is the net value of the units to credit, at the price and discount of the order.
func returnCreditAmount(db DB, r Record) (int64, string, error) {
	order, e := recordByID(db, r.Org, str(r.Data, "order"))
	if e != nil {
		return 0, "", e
	}
	var amount int64
	for _, l := range returnLines(r) {
		for _, x := range objects(order.Data, "lines") {
			if str(x, "id") == str(l, "line") {
				amount += lineNet(creditUnitsOf(l), num(x, "price"), num(x, "discount"))
			}
		}
	}
	return amount, firstNonEmpty(str(order.Data, "currency"), "NOK"), nil
}

// customerInvoiceOf is the invoice of an order, or an empty record.
func customerInvoiceOf(db DB, org, order string) (Record, error) {
	found, e := recordsWhere(db, `org=? AND kind='invoices' AND parent=? AND status!='voided' ORDER BY updated DESC,id LIMIT 5`, org, order)
	for _, r := range found {
		if str(r.Data, "direction") == "customer" {
			return r, e
		}
	}
	return Record{}, e
}

// creditReturn makes the credit note the inspection asks for, on the order's invoice.
func (o Operation) creditReturn(r Record) (Record, error) {
	amount, _, e := returnCreditAmount(o.db, r)
	if e != nil {
		return r, e
	}
	if amount <= 0 {
		return r, fail(409, "evidenceMissing", say("A delivered priced line is required for credit.", "Kreditt krever en levert linje med pris."))
	}
	invoice, e := customerInvoiceOf(o.db, r.Org, str(r.Data, "order"))
	if e != nil {
		return r, e
	}
	if invoice.ID == "" {
		return r, fail(409, "invoiceMissing", say("Issue the original invoice before posting a credit.", "Send den opprinnelige fakturaen før en kreditt bokføres."))
	}
	if _, e = o.issueCredit(invoice, amount, r, o.command.Fields["reason"]); e != nil {
		return r, e
	}
	return getRecord(o.db, r.Org, r.ID)
}

// returnRow is a list row with the names the list shows.
type returnRow struct {
	Row
	Party       string `json:"party"`
	Order       string `json:"order"`
	OrderNumber string `json:"orderNumber"`
	Quantity    int64  `json:"quantity"`
	Cause       string `json:"cause"`
	Age         int    `json:"age"` // whole days since it was requested, 0 when it is settled
}

func returnRows(db DB, a Actor, page any) (any, error) {
	items, ok := page.([]any)
	if !ok {
		return page, nil
	}
	out := make([]any, 0, len(items))
	for _, item := range items {
		row := returnRow{Row: item.(Row)}
		r, e := getRecord(db, a.Org, row.ID)
		if e != nil {
			return nil, e
		}
		for _, l := range returnLines(r) {
			row.Quantity += num(l, "quantity")
		}
		row.Cause, row.Order = firstNonEmpty(str(r.Data, "cause"), "other"), str(r.Data, "order")
		if e = db.QueryRow(`SELECT o.number,coalesce(c.title,'') FROM records o LEFT JOIN records c ON c.id=o.customer WHERE o.org=? AND o.id=?`, a.Org, row.Order).Scan(&row.OrderNumber, &row.Party); e != nil && !errors.Is(e, sql.ErrNoRows) {
			return nil, e
		}
		if !contains([]string{"resolved", "rejected"}, r.Status) {
			row.Age = daysSince(str(r.Data, "requestedAt"))
		}
		out = append(out, row)
	}
	return out, nil
}

// returnView is the typed block of the page of a return. The warehouse sees no amounts, and a
// customer neither batches nor the other side's documents.
func returnView(db DB, a Actor, r Record) (Object, error) {
	order, missing := recordByID(db, r.Org, str(r.Data, "order"))
	prices := a.Role != "warehouse"
	lines := []Object{}
	for _, l := range returnLines(r) {
		out := Object{"id": str(l, "id"), "product": str(l, "product"), "title": str(l, "product"), "sku": "", "quantity": num(l, "quantity"), "cause": firstNonEmpty(str(l, "cause"), "other"),
			"decided": false, "restock": int64(0), "scrap": int64(0), "replace": int64(0), "credit": int64(0), "batch": "", "batchTitle": ""}
		if p, e := recordByID(db, r.Org, str(l, "product")); e == nil {
			out["title"], out["sku"] = p.Title, str(p.Data, "sku")
		}
		if _, decided := l["credit"]; decided {
			out["decided"] = true
			for _, k := range []string{"restock", "scrap", "replace", "credit"} {
				out[k] = num(l, k)
			}
		}
		if b := str(l, "batch"); b != "" && !external(a) {
			out["batch"] = b
			if batch, e := recordByID(db, r.Org, b); e == nil {
				out["batchTitle"] = firstNonEmpty(batch.numberIn(db), batch.Title)
			}
		}
		lines = append(lines, out)
	}
	view := Object{"number": r.numberIn(db), "order": order.ID, "orderNumber": order.numberIn(db), "party": "", "requestedAt": str(r.Data, "requestedAt"), "lines": lines, "prices": prices, "amount": int64(0), "currency": firstNonEmpty(str(order.Data, "currency"), "NOK"),
		"notes": str(r.Data, "evidence"), "authorization": str(r.Data, "authorization"), "received": str(r.Data, "received"), "inspection": str(r.Data, "inspection"), "rejection": str(r.Data, "rejection"),
		"warehouse": "", "invoice": "", "invoiceNumber": "", "credit": nil}
	if c, e := recordByID(db, r.Org, r.Customer); e == nil {
		view["party"] = c.Title
	}
	if w, e := recordByID(db, r.Org, str(r.Data, "warehouse")); e == nil {
		view["warehouse"] = w.Title
	}
	if missing != nil {
		return view, nil
	}
	if prices {
		var e error
		if view["amount"], _, e = returnCreditAmount(db, r); e != nil {
			return nil, e
		}
	}
	if can(a, "finance.read") {
		if in, e := customerInvoiceOf(db, r.Org, order.ID); e == nil && in.ID != "" {
			view["invoice"], view["invoiceNumber"] = in.ID, in.numberIn(db)
		}
		credits, e := recordsWhere(db, `org=? AND kind='credits' AND customer=? AND status!='rejected' ORDER BY updated DESC,id`, r.Org, r.Customer)
		if e != nil {
			return nil, e
		}
		for _, c := range credits {
			if str(c.Data, "return") == r.ID && (a.Role != "customer" || c.Status == "posted") {
				view["credit"] = Object{"id": c.ID, "number": c.numberIn(db), "status": c.Status, "amount": num(c.Data, "amount")}
				break
			}
		}
	}
	return view, nil
}

// returnActions are the entries of the catalogue for a return.
func returnActions() []Action {
	return []Action{
		entry("authorize", text("Authorise return", "Godkjenn retur"), text("Tell the customer to send the goods.", "Be kunden sende varene."), "quality", "requested", reasonField),
		entry("reject", text("Refuse return", "Avslå retur"), text("Close the return without taking the goods back. The customer sees the reason.", "Lukk returen uten å ta varene tilbake. Kunden ser begrunnelsen."), "quality", "requested|authorized", reasonField),
		entry("receive", text("Receive goods", "Motta varer"), text("Put the goods in quarantine until they are inspected.", "Legg varene i karantene til de er kontrollert."), "warehouse", "authorized", field("warehouse", say("Return warehouse", "Lager for returen"), "").lookup("warehouses"), reasonField),
		entry("set-dispositions", text("Inspect", "Kontroller"), text("Decide per line: restock or scrap the goods, replace or credit the customer.", "Avgjør per linje: til lager eller vrak, ny vare eller kreditt til kunden."), "quality", "received", field("lines", say("Lines (JSON)", "Linjer (JSON)"), "[{id,restock,scrap,replace,credit}]").is("json"), reasonField),
		entry("inspect", text("Inspect in one word", "Kontroller samlet"), text("One decision for the whole return.", "Én avgjørelse for hele returen."), "quality", "received", field("disposition", say("Disposition", "Avgjørelse"), say("Put back in stock, repair, replace or refuse.", "Tilbake på lager, reparer, erstatt eller avslå.")).is("choice"), reasonField),
		entry("credit", text("Create credit note", "Lag kreditnota"), text("Credit the inspected units at the price of the order. Over the limit of the credit policy another person approves it.", "Krediter de kontrollerte enhetene til prisen på ordren. Over grensen i kredittregelen godkjenner en annen."), "finance", "inspected", reasonField),
	}
}

// daysSince is the whole days from a day to today, never below 0.
func daysSince(d string) int {
	from, e := time.Parse("2006-01-02", day(strings.TrimSpace(d)))
	if e != nil {
		return 0
	}
	today, _ := time.Parse("2006-01-02", todayString())
	return max(0, int(today.Sub(from).Hours()/24))
}
