package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"log"
	"strconv"
	"time"
)

// Price lists (H37, signature H). A price change is a record of the kind `price-changes`: new prices
// for one list from a coming day. Its lines lie in `price_change_lines`, only the products whose
// price changes. It is written by the catalogue's people, follows the approval policies of the
// target "price change", and when its day has come its prices are copied into `prices`, where
// quotations and orders look them up. A quotation keeps the price it was made with.

const maxPriceLines = 500 // cells one save may carry, and rows of one category in the grid

const priceWriters = "commercial procurement manager"

func createPriceChangeAction() Action {
	return entry("create", text("New price change", "Ny prisendring"), text("A draft with new prices for a list, from a coming day.", "Et utkast med nye priser for en liste, fra en kommende dag."), priceWriters, "",
		field("list", say("Price list", "Prisliste"), "").lookup("price-lists"), field("validFrom", say("Valid from", "Gyldig fra"), say("Tomorrow or later.", "I morgen eller senere.")).is("date"))
}

// The same from the page of a list, which gives the list.
func priceListActions() []Action {
	return []Action{entry("change-prices", text("New price change", "Ny prisendring"), text("A draft with new prices for this list, from a coming day.", "Et utkast med nye priser for denne listen, fra en kommende dag."), priceWriters, "active", field("validFrom", say("Valid from", "Gyldig fra"), say("Tomorrow or later.", "I morgen eller senere.")).is("date"))}
}

func priceChangeActions() []Action {
	return []Action{
		entry("set-prices", text("Save prices", "Lagre priser"), text("Write the changed prices into the draft.", "Skriv de endrede prisene i utkastet."), priceWriters, "draft", field("lines", say("Prices (JSON)", "Priser (JSON)"), say("[{product,price}] in minor units.", "[{product,price}] i øre eller cent.")).is("json")),
		entry("adjust", text("Adjust prices", "Juster priser"), text("Raise or lower every price of a category or of the whole list. A price that is already changed in the draft is adjusted from there.", "Hev eller senk hver pris i en kategori eller i hele listen. En pris som alt er endret i utkastet, justeres videre derfra."), priceWriters, "draft",
			optional("category", say("Category", "Kategori"), say("Empty: the whole list.", "Tomt: hele listen.")).is("text"), field("mode", say("Adjust by", "Juster med"), say("percent or amount", "percent eller amount")).is("choice"), field("value", say("Change", "Endring"), say("Basis points or minor units; negative lowers.", "Basispunkter eller øre/cent; et negativt tall senker prisen.")).is("integer"), field("rounding", say("Rounding", "Avrunding"), say("none, 1, 5 or 10", "none, 1, 5 eller 10")).is("choice")),
		entry("request-approval", text("Request approval", "Be om godkjenning"), text("The policies for price changes decide who approves. Without a match the change is approved at once.", "Reglene for prisendringer avgjør hvem som godkjenner. Uten treff er endringen godkjent med en gang."), priceWriters, "draft"),
		entry("approve", text("Approve prices", "Godkjenn priser"), text("The prices apply from their day.", "Prisene gjelder fra dagen sin."), "commercial finance manager", "in review", reasonField),
		entry("reject", text("Send back", "Send tilbake"), text("The change is a draft again, with your reason on it.", "Endringen er et utkast igjen, med begrunnelsen din."), "commercial finance manager", "in review", reasonField),
		entry("withdraw", text("Withdraw", "Trekk tilbake"), text("The prices are never published. This cannot be undone.", "Prisene blir aldri publisert. Dette kan ikke angres."), priceWriters, "draft|in review|approved", reasonField),
	}
}

func (o Operation) createPriceChange() (Record, error) {
	list, e := o.sameKind(o.command.Fields["list"], "price-lists")
	if e != nil {
		return Record{}, e
	}
	return o.newPriceChange(list)
}

func (o Operation) newPriceChange(list Record) (Record, error) {
	from, e := comingDay(o.command.Fields["validFrom"])
	if e != nil {
		return Record{}, e
	}
	return o.add("price-changes", lastPart(list.Title), "draft", list.ID, "", "", Object{"list": list.ID, "currency": firstNonEmpty(str(list.Data, "currency"), "NOK"), "validFrom": from, "changed": 0, "owner": o.actor.ID})
}

func comingDay(value string) (string, error) {
	at, e := time.Parse("2006-01-02", value)
	if e != nil || value <= todayString() || at.After(clock().AddDate(2, 0, 0)) {
		return "", invalid("validFrom", say("Choose a day from tomorrow and at most two years ahead.", "Velg en dag fra i morgen og høyst to år fram."))
	}
	return value, nil
}

func (o Operation) changePrices(r Record) (Record, error) {
	switch o.command.Action {
	case "set-prices":
		return o.setPrices(r)
	case "adjust":
		return o.adjustPrices(r)
	case "request-approval":
		return o.requestPriceApproval(r)
	case "approve":
		if e := o.decide(&r, clock()); e != nil {
			return r, e
		}
		if e := o.save(&r); e != nil || r.Status != "approved" || str(r.Data, "validFrom") > todayString() {
			return r, e
		}
		return o.publishPrices(r)
	case "reject":
		seated, e := o.seated(r, clock())
		if e != nil {
			return r, e
		}
		if !seated {
			return r, fail(403, "notASeat", say("Only the named people of the current step can send this change back.", "Bare personene i det gjeldende trinnet kan sende endringen tilbake."))
		}
		r.Status = "draft"
		o.sendBack(&r, "returned")
		if e = o.notifyOf(r, "was sent back", "ble sendt tilbake"); e != nil {
			return r, e
		}
	case "withdraw":
		r.Status = "withdrawn"
	default:
		return r, fail(422, "action", say("Unsupported action.", "Handlingen støttes ikke."))
	}
	return r, o.save(&r)
}

// priceLine is a product with its price in a list today, and in a change.
type priceLine struct {
	Product    string `json:"product"`
	SKU        string `json:"sku"`
	Title      string `json:"title"`
	CategoryEN string `json:"categoryEn"`
	CategoryNB string `json:"categoryNb"`
	Cost       int64  `json:"cost"`  // in the list's currency
	Price      int64  `json:"price"` // today
	Next       int64  `json:"next"`  // in the change, 0 when it changes nothing
	Old        int64  `json:"old"`   // the price before, as the change last saw it
}

// priceLines reads the active products of a list, those of a category's branch ("" is all) and only
// the changed ones when asked for. change "" reads the list alone. A product without a price in the
// list is not in it.
func priceLines(db DB, org, list, currency, change, category string, changedOnly bool, limit int) ([]priceLine, error) {
	args := []any{list, list, todayString(), change, org}
	where := ` AND (r.status='active' OR l.price IS NOT NULL)`
	if changedOnly {
		where = ` AND l.price IS NOT NULL`
	}
	if category != "" {
		where += ` AND EXISTS (SELECT 1 FROM categories c WHERE c.org=r.org AND c.id=? AND (r.category=c.path OR substr(r.category,1,length(c.path)+3)=c.path||' / '))`
		args = append(args, category)
	}
	rows, e := db.Query(`SELECT r.id,r.number,r.title,coalesce(t.name_en,r.category),coalesce(t.name_nb,r.category),
		coalesce(json_extract(r.data,'$.cost'),0),coalesce(json_extract(r.data,'$.currency'),'NOK'),p.price,coalesce(l.price,0),coalesce(l.old,p.price)
		FROM records r
		JOIN prices p ON p.org=r.org AND p.list=? AND p.product=r.id AND p.valid_from=(SELECT max(q.valid_from) FROM prices q WHERE q.org=r.org AND q.list=? AND q.product=r.id AND q.valid_from<=?)
		LEFT JOIN price_change_lines l ON l.org=r.org AND l.change=? AND l.product=r.id
		LEFT JOIN categories t ON t.org=r.org AND t.path=CASE WHEN instr(r.category,' / ')>0 THEN substr(r.category,1,instr(r.category,' / ')-1) ELSE r.category END
		WHERE r.org=? AND r.kind='products'`+where+` ORDER BY r.category,r.title,r.id LIMIT `+strconv.Itoa(limit), args...)
	if e != nil {
		return nil, e
	}
	month := clock().Format("2006-01")
	out := []priceLine{}
	currencies := []string{}
	for rows.Next() {
		var l priceLine
		var of string
		if e = rows.Scan(&l.Product, &l.SKU, &l.Title, &l.CategoryEN, &l.CategoryNB, &l.Cost, &of, &l.Price, &l.Next, &l.Old); e != nil {
			rows.Close()
			return nil, e
		}
		out, currencies = append(out, l), append(currencies, of)
	}
	if e = rows.Close(); e != nil {
		return nil, e
	}
	for i, of := range currencies { // the rates are read after the cursor is closed
		if of != currency {
			out[i].Cost = convertCurrency(db, org, of, currency, month, out[i].Cost)
		}
	}
	return out, nil
}

func convertCurrency(db DB, org, from, to, month string, amount int64) int64 {
	nok := toNOK(db, org, from, month, amount)
	if rate := rateOf(db, org, to, month); to != "" && to != "NOK" && rate > 0 {
		return roundHalfAway(nok*1_000_000, rate)
	}
	return nok
}

func (o Operation) priceLines(r Record, category string, changedOnly bool) ([]priceLine, error) {
	return priceLines(o.db, r.Org, str(r.Data, "list"), str(r.Data, "currency"), r.ID, category, changedOnly, 100_000)
}

func belowCost(price, cost int64, currency string) string {
	if price < cost {
		return say("Below cost ", "Under kostpris ") + humanAmount(cost, currency) + "."
	}
	return ""
}

// setPrices writes the changed cells of the grid: every problem at once, as lines.<n>.price. A price
// equal to today's is no change.
func (o Operation) setPrices(r Record) (Record, error) {
	var in []struct {
		Product string `json:"product"`
		Price   int64  `json:"price"`
	}
	if e := json.Unmarshal([]byte(o.command.Fields["lines"]), &in); e != nil || len(in) == 0 || len(in) > maxPriceLines {
		return r, invalid("lines", sayf("Send 1 to %d prices.", "Send 1 til %d priser.", maxPriceLines))
	}
	all, e := o.priceLines(r, "", false)
	if e != nil {
		return r, e
	}
	known := map[string]priceLine{}
	for _, l := range all {
		known[l.Product] = l
	}
	currency := str(r.Data, "currency")
	problems, changes := map[string]string{}, []Object{}
	for i, x := range in {
		l, ok := known[x.Product]
		switch {
		case !ok:
			problems[lineKey(i+1, "product")] = say("This product has no price in the list.", "Produktet har ingen pris i listen.")
			continue
		case x.Price < 1 || x.Price > 100_000_000:
			problems[lineKey(i+1, "price")] = say("Enter a price above zero, at most 1 000 000.", "Skriv en pris over null, høyst 1 000 000.")
			continue
		}
		if p := belowCost(x.Price, l.Cost, currency); p != "" {
			problems[lineKey(i+1, "price")] = p
			continue
		}
		delete(known, x.Product) // the same product twice is refused
		if e = o.writePrice(r, l, x.Price); e != nil {
			return r, e
		}
		before := l.Next
		if before == 0 {
			before = l.Price
		}
		changes = append(changes, Object{"field": "price." + l.SKU, "from": plainAmount(before, currency), "to": plainAmount(x.Price, currency)})
	}
	if len(problems) > 0 {
		return r, &Problem{Status: 422, Code: "validation", Message: say("Correct the prices marked below.", "Rett prisene som er merket nedenfor."), Fields: problems}
	}
	return o.savePrices(r, fmt.Sprintf("%d prices", len(in)), changes)
}

func (o Operation) writePrice(r Record, l priceLine, price int64) error {
	if price == l.Price {
		_, e := o.db.Exec(`DELETE FROM price_change_lines WHERE org=? AND change=? AND product=?`, r.Org, r.ID, l.Product)
		return e
	}
	_, e := o.db.Exec(`INSERT INTO price_change_lines(org,change,product,price,old) VALUES(?,?,?,?,?) ON CONFLICT(org,change,product) DO UPDATE SET price=excluded.price,old=excluded.old`, r.Org, r.ID, l.Product, price, l.Price)
	return e
}

// savePrices brings the sums on the record up to date and writes one audit entry; of more than
// twenty prices it names the first twenty.
func (o Operation) savePrices(r Record, summary string, changes []Object) (Record, error) {
	lines, e := o.priceLines(r, "", true)
	if e != nil {
		return r, e
	}
	before := num(r.Data, "changed")
	sumPrices(lines).into(r.Data)
	if e = saveRecord(o.db, &r); e != nil {
		return r, e
	}
	if len(changes) > 20 {
		changes = changes[:20]
	}
	changes = append(changes, Object{"field": "changed", "from": before, "to": num(r.Data, "changed")})
	return r, appendAuditDetail(o.db, o.actor, o.command.ID, o.command.Action, r, summary, changes)
}

// priceSums are the facts of a change: how many prices, how many up and down, the largest decrease
// and the lowest margin, both in basis points.
type priceSums struct{ changed, up, down, decrease, margin, total int64 }

func sumPrices(lines []priceLine) priceSums {
	s := priceSums{margin: 10_000}
	for _, l := range lines {
		s.changed++
		s.total += l.Next
		if l.Next > l.Price {
			s.up++
		}
		if l.Next < l.Price {
			s.down++
			s.decrease = max(s.decrease, (l.Price-l.Next)*10_000/l.Price)
		}
		if l.Next > 0 {
			s.margin = min(s.margin, (l.Next-l.Cost)*10_000/l.Next)
		}
	}
	return s
}

func (s priceSums) into(d Object) {
	d["changed"], d["up"], d["down"], d["decreaseBp"], d["marginBp"], d["sum"] = s.changed, s.up, s.down, s.decrease, s.margin, s.total
}

// priceFacts are what a policy for a price change may ask about.
func priceFacts(db DB, r Record) map[string]any {
	facts := map[string]any{"total": majorNOK(db, r.Org, firstNonEmpty(str(r.Data, "currency"), "NOK"), num(r.Data, "sum")), "decrease": float64(num(r.Data, "decreaseBp")) / 100}
	if num(r.Data, "changed") > 0 {
		facts["margin"] = float64(num(r.Data, "marginBp")) / 100
	}
	return facts
}

var priceRoundings = map[string]int64{"none": 1, "1": 100, "5": 500, "10": 1000}

// adjustPrices raises or lowers a branch of the catalogue or the whole list. It is all or nothing:
// one price below cost refuses the adjustment and names the product.
func (o Operation) adjustPrices(r Record) (Record, error) {
	f := o.command.Fields
	step, known := priceRoundings[f["rounding"]]
	value, _ := strconv.ParseInt(f["value"], 10, 64)
	problems := map[string]string{}
	if !known {
		problems["rounding"] = say("Choose none, 1, 5 or 10.", "Velg none, 1, 5 eller 10.")
	}
	switch f["mode"] {
	case "percent":
		if value == 0 || value < -9000 || value > 10_000 {
			problems["value"] = say("Enter a change from -90 to 100 %, not zero.", "Skriv en endring fra -90 til 100 %, ikke null.")
		}
	case "amount":
		if value == 0 || value < -100_000_000 || value > 100_000_000 {
			problems["value"] = say("Enter an amount other than zero, at most 1 000 000.", "Skriv et beløp som ikke er null, høyst 1 000 000.")
		}
	default:
		problems["mode"] = say("Choose percent or amount.", "Velg percent eller amount.")
	}
	if len(problems) > 0 {
		return r, &Problem{Status: 422, Code: "validation", Message: say("Correct the fields marked below.", "Rett feltene som er merket nedenfor."), Fields: problems}
	}
	lines, e := o.priceLines(r, f["category"], false)
	if e != nil {
		return r, e
	}
	if len(lines) == 0 {
		return r, invalid("category", say("No product of the list is in this category.", "Ingen produkter i listen er i denne kategorien."))
	}
	below, first := 0, ""
	for i, l := range lines {
		from := l.Price
		if l.Next > 0 {
			from = l.Next
		}
		next := from + value
		if f["mode"] == "percent" {
			next = roundHalfAway(from*(10_000+value), 10_000)
		}
		next = roundHalfAway(next, step) * step
		if next < l.Cost || next < 1 {
			if below++; below == 1 {
				first = l.SKU + " " + l.Title
			}
		}
		lines[i].Next = next
	}
	if below > 0 {
		return r, invalid("value", oneOrMany(below, sayf("1 product would be priced below cost: %s. Adjust it by itself, or by less.", "1 produkt ville fått en pris under kostpris: %s. Juster det for seg, eller juster mindre.", first), sayf("%d products would be priced below cost, the first is %s. Adjust them by themselves, or by less.", "%d produkter ville fått en pris under kostpris, det første er %s. Juster dem for seg, eller juster mindre.", below, first)))
	}
	for _, l := range lines {
		if e = o.writePrice(r, l, l.Next); e != nil {
			return r, e
		}
	}
	return o.savePrices(r, fmt.Sprintf("%d prices adjusted", len(lines)), []Object{{"field": "adjusted", "from": nil, "to": f["mode"] + " " + f["value"]}})
}

func (o Operation) requestPriceApproval(r Record) (Record, error) {
	if num(r.Data, "changed") == 0 {
		return r, invalid("lines", say("Change at least one price first.", "Endre minst én pris først."))
	}
	if str(r.Data, "validFrom") <= todayString() {
		return r, invalid("validFrom", say("The day of this change has passed. Withdraw it and make a new one.", "Dagen for denne endringen har passert. Trekk den tilbake og lag en ny."))
	}
	// The costs may have moved since the prices were typed.
	lines, e := o.priceLines(r, "", true)
	if e != nil {
		return r, e
	}
	for _, l := range lines {
		if p := belowCost(l.Next, l.Cost, str(r.Data, "currency")); p != "" {
			return r, invalid("lines", l.SKU+" "+l.Title+": "+p)
		}
	}
	sumPrices(lines).into(r.Data)
	r.Data["submittedBy"] = o.actor.ID
	clearReturn(&r)
	steps, e := approvalSteps(o.db, r, clock())
	if e != nil {
		return r, e
	}
	r.Status = "approved"
	if len(steps) > 0 {
		if e = noSeat(steps); e != nil {
			return r, e
		}
		r.Status = "in review"
		r.Data["approval"] = Object{"steps": steps}
	}
	return r, o.save(&r)
}

// publishPrices copies the prices into the list. On the standard list the price on the product
// follows, as it does when the product is edited.
func (o Operation) publishPrices(r Record) (Record, error) {
	list, currency := str(r.Data, "list"), str(r.Data, "currency")
	from := str(r.Data, "validFrom")
	if today := todayString(); from < today {
		from = today // approved after its day: a price is never changed backwards
	}
	lines, e := o.priceLines(r, "", true)
	if e != nil {
		return r, e
	}
	for _, l := range lines {
		if _, e = o.db.Exec(`UPDATE price_change_lines SET old=? WHERE org=? AND change=? AND product=?`, l.Price, r.Org, r.ID, l.Product); e != nil {
			return r, e
		}
		if _, e = o.db.Exec(`INSERT INTO prices(org,list,product,price,currency,valid_from) VALUES(?,?,?,?,?,?)
ON CONFLICT(org,list,product,valid_from) DO UPDATE SET price=excluded.price,currency=excluded.currency`, r.Org, list, l.Product, l.Next, currency, from); e != nil {
			return r, e
		}
		if list != r.Org+"-pricelist-standard" {
			continue
		}
		p, e := getRecord(o.db, r.Org, l.Product)
		if e != nil {
			return r, e
		}
		if str(p.Data, "currency") == currency && num(p.Data, "price") != l.Next {
			p.Data["price"] = l.Next
			if e = saveRecord(o.db, &p); e != nil {
				return r, e
			}
		}
	}
	r.Status = "published"
	r.Data["publishedFrom"] = from
	return r, o.save(&r)
}

// publishDuePrices publishes every approved change whose day has come, and says how many. The
// server runs it when it starts and once a minute.
func (s *Store) publishDuePrices() (int, error) {
	due, e := recordsWhere(s.db, `kind='price-changes' AND status='approved' AND date<=? ORDER BY date,id`, todayString())
	if e != nil {
		return 0, e
	}
	for n, r := range due {
		tx, e := s.db.Begin()
		if e != nil {
			return n, e
		}
		o := Operation{tx, Actor{ID: systemActor, Name: "System", Role: systemActor, Org: r.Org}, Command{ID: "publish-" + r.ID, Action: "publish", Fields: map[string]string{}}, map[pair]bool{}}
		if fresh, e := getRecord(tx, r.Org, r.ID); e == nil && fresh.Status == "approved" {
			if fresh, e = o.publishPrices(fresh); e == nil {
				e = notifyOwner(tx, o.command.ID, fresh, text("New prices apply: "+fresh.Title, "Nye priser gjelder: "+fresh.Title))
			}
			if e == nil {
				e = tx.Commit()
			}
			if e != nil {
				tx.Rollback()
				return n, e
			}
			continue
		}
		tx.Rollback()
	}
	return len(due), nil
}

func (s *Store) keepPublishing(ctx context.Context) {
	clock := time.NewTicker(time.Minute)
	defer clock.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-clock.C:
			if _, e := s.publishDuePrices(); e != nil {
				log.Printf("price lists: %v", e)
			}
		}
	}
}

// priceTabs are the top categories with the active products of the list, and how many a change touches.
func priceTabs(db DB, org, list, change string) ([]any, error) {
	rows, e := db.Query(`SELECT c.id,c.name_en,c.name_nb,count(*),count(l.price) FROM categories c
		JOIN records r ON r.org=c.org AND r.kind='products' AND (r.category=c.path OR substr(r.category,1,length(c.path)+3)=c.path||' / ')
		LEFT JOIN price_change_lines l ON l.org=r.org AND l.change=? AND l.product=r.id
		WHERE c.org=? AND c.parent='' AND (r.status='active' OR l.price IS NOT NULL) AND EXISTS (SELECT 1 FROM prices p WHERE p.org=r.org AND p.list=? AND p.product=r.id AND p.valid_from<=?)
		GROUP BY c.id ORDER BY c.position,c.id`, change, org, list, todayString())
	if e != nil {
		return nil, e
	}
	return scanAll(rows, func(rows *sql.Rows) (any, error) {
		var id, en, nb string
		var products, changed int
		e := rows.Scan(&id, &en, &nb, &products, &changed)
		return Object{"id": id, "nameEn": en, "nameNb": nb, "products": products, "changed": changed}, e
	})
}

// priceListView is the page of a list: its categories and the changes made for it, the newest first.
func priceListView(db DB, a Actor, r Record) (Object, error) {
	tabs, e := priceTabs(db, r.Org, r.ID, "")
	if e != nil {
		return nil, e
	}
	found, e := recordsWhere(db, `org=? AND kind='price-changes' AND parent=? ORDER BY date DESC,id DESC LIMIT 50`, r.Org, r.ID)
	if e != nil {
		return nil, e
	}
	changes := []Object{}
	for _, c := range found {
		changes = append(changes, Object{"id": c.ID, "number": c.numberIn(db), "status": c.Status, "validFrom": str(c.Data, "validFrom"), "changed": num(c.Data, "changed"), "by": memberName(db, r.Org, c.CreatedBy)})
	}
	return Object{"currency": firstNonEmpty(str(r.Data, "currency"), "NOK"), "default": truthy(r.Data, "default"), "categories": tabs, "changes": changes}, nil
}

func priceChangeView(db DB, a Actor, r Record) (Object, error) {
	tabs, e := priceTabs(db, r.Org, str(r.Data, "list"), r.ID)
	if e != nil {
		return nil, e
	}
	list, e := recordByID(db, r.Org, str(r.Data, "list"))
	if e != nil {
		return nil, e
	}
	out := Object{"number": r.numberIn(db), "list": list.ID, "listTitle": list.Title, "currency": str(r.Data, "currency"), "validFrom": str(r.Data, "validFrom"), "publishedFrom": str(r.Data, "publishedFrom"), "by": memberName(db, r.Org, r.CreatedBy), "reviewReason": str(r.Data, "reviewReason"),
		"changed": num(r.Data, "changed"), "up": num(r.Data, "up"), "down": num(r.Data, "down"), "decreaseBp": num(r.Data, "decreaseBp"), "marginBp": num(r.Data, "marginBp"), "categories": tabs, "approval": nil}
	if num(r.Data, "changed") > 0 && r.Status != "withdrawn" {
		if out["approval"], e = approvalView(db, r, clock()); e != nil {
			return nil, e
		}
	}
	return out, nil
}

func memberName(db DB, org, id string) string {
	var name string
	_ = db.QueryRow(`SELECT name FROM memberships WHERE org=? AND actor=?`, org, id).Scan(&name)
	return firstNonEmpty(name, id)
}

// prices answers GET P/price-lists/{id}/prices and P/price-changes/{id}/prices: one category's rows
// for the grid, or with changed=true all changed prices for the review.
func pricesOf(kind string) func(*Ctx) (any, error) {
	return func(c *Ctx) (any, error) {
		r, e := authorized(c.db, c.a, c.params["id"])
		if e != nil {
			return nil, e
		}
		if r.Kind != kind {
			return nil, fail(404, "notFound", say("Record unavailable.", "Posten er ikke tilgjengelig."))
		}
		list, change, currency := r.ID, "", firstNonEmpty(str(r.Data, "currency"), "NOK")
		if kind == "price-changes" {
			list, change = str(r.Data, "list"), r.ID
		}
		q := c.r.URL.Query()
		changed := change != "" && q.Get("changed") == "true"
		if !changed && q.Get("category") == "" {
			return nil, invalid("category", say("Choose a category.", "Velg en kategori."))
		}
		limit := maxPriceLines
		if changed {
			limit = 2000
		}
		items, e := priceLines(c.db, r.Org, list, currency, change, q.Get("category"), changed, limit)
		return Object{"items": items, "currency": currency, "limit": limit}, e
	}
}
