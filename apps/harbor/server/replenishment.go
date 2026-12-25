package main

import (
	"encoding/json"
	"fmt"
	"sort"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Replenishment (signature B, slice H17): the server computes the suggestions (plan section 5 B)
// and turns selected ones into draft purchases, one per supplier, warehouse and currency.

// maxSuggestions is the most rows `P/replenishment` answers.
const maxSuggestions = 2000

// maxPurchaseLines is the most lines one purchase holds.
const maxPurchaseLines = 500

// Suggestion is one (product, warehouse) below its reorder point.
type Suggestion struct {
	ID             string `json:"id"`
	Product        string `json:"product"`
	Number         string `json:"number"`
	Title          string `json:"title"`
	Warehouse      string `json:"warehouse"`
	WarehouseTitle string `json:"warehouseTitle"`
	Available      int64  `json:"available"`
	Demand         int64  `json:"demand"`
	Incoming       int64  `json:"incoming"`
	Drafted        int64  `json:"drafted"` // on purchases not placed yet
	Point          int64  `json:"point"`
	Projected      int64  `json:"projected"`
	Quantity       int64  `json:"quantity"`
	Supplier       string `json:"supplier"`
	SupplierTitle  string `json:"supplierTitle"`
	Cost           int64  `json:"cost"`
	Currency       string `json:"currency"`
	Amount         int64  `json:"amount"`    // quantity x cost, minor units of Currency
	AmountNOK      int64  `json:"amountNok"` // the same in NOK at the month's rate
	LeadDays       int64  `json:"leadDays"`
	Due            string `json:"due"`
}

// suggestionQuantity is the rule of plan 5 B: max(reorder quantity, point - projected), rounded up to
// the supplier's minimum.
func suggestionQuantity(reorder, point, projected, minimum int64) int64 {
	return max(reorder, point-projected, minimum)
}

// suggestions lists the pairs whose projected stock is below their point, most negative first.
// product, warehouse and supplier narrow the list; a warehouse member sees only their warehouses.
func suggestions(db DB, a Actor, product, warehouse, supplier string) ([]Suggestion, error) {
	today := clock().UTC()
	// Open demand not reserved yet, by pair and date. CROSS JOIN: the few open orders first, then
	// their lines (SQLite would read every line of the organisation).
	type demandRow struct {
		due string
		q   int64
	}
	demand := map[pair][]demandRow{}
	rows, e := db.Query(`SELECT ol.product, o.warehouse, ol.due, sum(ol.quantity-ol.delivered-ol.reserved) FROM records o CROSS JOIN order_lines ol ON ol.order_id=o.id
WHERE o.org=? AND o.kind='orders' AND o.status IN ('confirmed','fulfilling') AND ol.quantity-ol.delivered-ol.reserved>0 GROUP BY ol.product, o.warehouse, ol.due`, a.Org)
	if e != nil {
		return nil, e
	}
	for rows.Next() {
		var p, w, due string
		var q int64
		if e = rows.Scan(&p, &w, &due, &q); e != nil {
			rows.Close()
			return nil, e
		}
		demand[pair{p, w}] = append(demand[pair{p, w}], demandRow{due, q})
	}
	if e = rows.Close(); e != nil {
		return nil, e
	}
	// What is asked for on purchases that are not placed yet: the same need is not ordered twice.
	drafted := map[pair]int64{}
	rows, e = db.Query(`SELECT l.product, r.warehouse, sum(l.quantity-l.received) FROM records r CROSS JOIN purchase_lines l ON l.purchase_id=r.id
WHERE r.org=? AND r.kind='purchases' AND r.status IN ('draft','awaiting approval','approved') GROUP BY l.product, r.warehouse`, a.Org)
	if e != nil {
		return nil, e
	}
	for rows.Next() {
		var p, w string
		var q int64
		if e = rows.Scan(&p, &w, &q); e != nil {
			rows.Close()
			return nil, e
		}
		drafted[pair{p, w}] = q
	}
	if e = rows.Close(); e != nil {
		return nil, e
	}
	query := `SELECT o.product, p.number, p.title, o.warehouse, coalesce(w.title,o.warehouse), o.point, o.quantity, o.supplier, coalesce(sp.title,''),
  coalesce(s.on_hand-s.held-s.reserved,0), coalesce(s.incoming,0), coalesce(json_extract(p.data,'$.cost'),0), coalesce(json_extract(sp.data,'$.currency'),'NOK'),
  coalesce(json_extract(sp.data,'$.leadDays'),0), coalesce(json_extract(sp.data,'$.minOrder'),0)
FROM reorder o JOIN records p ON p.id=o.product LEFT JOIN records w ON w.id=o.warehouse LEFT JOIN records sp ON sp.id=o.supplier
LEFT JOIN stock_levels s ON s.org=o.org AND s.product=o.product AND s.warehouse=o.warehouse
WHERE o.org=? AND p.status!='discontinued'`
	args := []any{a.Org}
	for _, f := range []struct{ column, value string }{{"o.product", product}, {"o.warehouse", warehouse}, {"o.supplier", supplier}} {
		if f.value != "" {
			query += ` AND ` + f.column + `=?`
			args = append(args, f.value)
		}
	}
	rows, e = db.Query(query+` ORDER BY o.product, o.warehouse`, args...)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	own := memberWarehouses(db, a)
	month, rates := today.Format("2006-01"), map[string]int64{}
	out := []Suggestion{}
	for rows.Next() {
		var s Suggestion
		var reorder, minimum int64
		if e = rows.Scan(&s.Product, &s.Number, &s.Title, &s.Warehouse, &s.WarehouseTitle, &s.Point, &reorder, &s.Supplier, &s.SupplierTitle, &s.Available, &s.Incoming, &s.Cost, &s.Currency, &s.LeadDays, &minimum); e != nil {
			return nil, e
		}
		if len(own) > 0 && !contains(own, s.Warehouse) {
			continue
		}
		horizon := today.AddDate(0, 0, int(s.LeadDays)).Format("2006-01-02")
		for _, d := range demand[pair{s.Product, s.Warehouse}] {
			if d.due <= horizon {
				s.Demand += d.q
			}
		}
		s.Drafted = drafted[pair{s.Product, s.Warehouse}]
		s.Projected = s.Available + s.Incoming + s.Drafted - s.Demand
		if s.Projected >= s.Point {
			continue
		}
		s.Quantity = suggestionQuantity(reorder, s.Point, s.Projected, minimum)
		s.Due = today.AddDate(0, 0, int(s.LeadDays)).Format("2006-01-02")
		s.ID = s.Product + "|" + s.Warehouse
		s.Amount = s.Quantity * s.Cost
		if _, known := rates[s.Currency]; !known {
			rates[s.Currency] = toNOK(db, a.Org, s.Currency, month, 1_000_000)
		}
		s.AmountNOK = convertPPM(s.Amount, rates[s.Currency])
		out = append(out, s)
	}
	if e = rows.Err(); e != nil {
		return nil, e
	}
	sort.SliceStable(out, func(i, j int) bool {
		return out[i].Projected-out[i].Point < out[j].Projected-out[j].Point
	})
	if len(out) > maxSuggestions {
		out = out[:maxSuggestions]
	}
	return out, nil
}

// replenishmentList answers GET P/replenishment.
func (c *Ctx) replenishmentList() (any, error) {
	q := c.r.URL.Query()
	items, e := suggestions(c.s.store.db, c.a, q.Get("product"), q.Get("warehouse"), q.Get("supplier"))
	if e != nil {
		return nil, e
	}
	return Object{"items": items, "total": len(items), "snapshot": now()}, nil
}

type replenishInput struct {
	Product   string `json:"product"`
	Warehouse string `json:"warehouse"`
	Quantity  int64  `json:"quantity"`
}

// createPurchases is the command `create-purchases` of P/replenishment/commands: fields.lines is a
// JSON list of {product, warehouse, quantity}; the supplier, cost and currency come from the server's
// own suggestion rows. Every problem is reported together as lines.<n>.<field> and nothing is created.
func (o Operation) createPurchases() (Outcome, error) {
	if e := requireRole(o.actor, "procurement"); e != nil {
		return Outcome{}, e
	}
	var input []replenishInput
	if e := json.Unmarshal([]byte(o.command.Fields["lines"]), &input); e != nil {
		return Outcome{}, invalid("lines", say("Send the lines as a JSON list.", "Send linjene som en JSON-liste."))
	}
	if len(input) == 0 {
		return Outcome{}, invalid("lines", say("Select at least one suggestion.", "Velg minst ett forslag."))
	}
	if len(input) > maxSuggestions {
		return Outcome{}, invalid("lines", say("Too many suggestions in one command.", "For mange forslag i én kommando."))
	}
	type group struct {
		supplier  Record
		warehouse string
		currency  string
		lines     []Object
	}
	groups := map[string]*group{}
	order := []string{}
	problems := map[string]string{}
	seen := map[string]bool{}
	today := clock().UTC()
	for i, in := range input {
		n := i + 1
		if in.Quantity < 1 || in.Quantity > 1_000_000 {
			problems[lineKey(n, "quantity")] = say("Enter a whole number from 1 to 1000000.", "Skriv et helt tall fra 1 til 1000000.")
		}
		if seen[in.Product+"|"+in.Warehouse] {
			problems[lineKey(n, "product")] = say("This product is already on a line for this warehouse.", "Produktet står alt på en linje for dette lageret.")
			continue
		}
		seen[in.Product+"|"+in.Warehouse] = true
		var supplier string
		var cost, lead int64
		var currency string
		e := o.db.QueryRow(`SELECT o.supplier, coalesce(json_extract(p.data,'$.cost'),0), coalesce(json_extract(sp.data,'$.currency'),'NOK'), coalesce(json_extract(sp.data,'$.leadDays'),0)
FROM reorder o JOIN records p ON p.id=o.product LEFT JOIN records sp ON sp.id=o.supplier WHERE o.org=? AND o.product=? AND o.warehouse=?`, o.actor.Org, in.Product, in.Warehouse).Scan(&supplier, &cost, &currency, &lead)
		if e != nil || supplier == "" {
			problems[lineKey(n, "product")] = say("This product has no reorder rule with a supplier in this warehouse.", "Produktet har ingen bestillingsregel med leverandør på dette lageret.")
			continue
		}
		key := supplier + "|" + in.Warehouse + "|" + currency
		g := groups[key]
		if g == nil {
			sp, e := o.sameKind(supplier, "suppliers")
			if e != nil {
				return Outcome{}, e
			}
			g = &group{supplier: sp, warehouse: in.Warehouse, currency: currency}
			groups[key] = g
			order = append(order, key)
		}
		g.lines = append(g.lines, Object{"id": fmt.Sprintf("line-%d", len(g.lines)+1), "product": in.Product, "quantity": in.Quantity, "received": 0, "invoiced": 0, "cost": cost, "due": today.AddDate(0, 0, int(lead)).Format("2006-01-02")})
	}
	if len(problems) > 0 {
		return Outcome{}, &Problem{Status: 422, Code: "validation", Message: say("Correct the marked lines; nothing was created.", "Rett linjene som er merket; ingenting er opprettet."), Fields: problems}
	}
	ids := []string{}
	for _, key := range order {
		g := groups[key]
		r, e := o.addNumbered("purchases", g.supplier.Title, "draft", "", "", g.supplier.ID, purchaseData(g.lines, g.warehouse, g.currency, o.actor.ID))
		if e != nil {
			return Outcome{}, e
		}
		if e = o.setOverlimit(&r); e != nil {
			return Outcome{}, e
		}
		ids = append(ids, r.ID)
	}
	return Outcome{Record: ids[0], Kind: "purchases", Revision: 1, Records: &ids, Message: oneOrMany(len(ids), say("Created 1 draft purchase.", "Opprettet 1 innkjøpsutkast."), sayf("Created %d draft purchases.", "Opprettet %d innkjøpsutkast.", len(ids))), Command: o.command.ID}, nil
}

// purchaseData is the data of a draft purchase with these lines: totals, the latest line date and,
// for one line, the old top-level keys product, quantity, received and cost (plan 5 B).
func purchaseData(lines []Object, warehouse, currency, requester string) Object {
	var total, quantity int64
	due := ""
	for _, l := range lines {
		total += num(l, "quantity") * num(l, "cost")
		quantity += num(l, "quantity")
		if d := str(l, "due"); d > due {
			due = d
		}
	}
	data := Object{"lines": lines, "warehouse": warehouse, "currency": currency, "shipping": 0, "total": total, "quantity": quantity, "received": 0, "due": due, "requestedBy": requester}
	if len(lines) == 1 {
		data["product"], data["cost"] = str(lines[0], "product"), num(lines[0], "cost")
	}
	return data
}

// overFinanceLimit tells whether a purchase is over the limit from which finance decides too.
func overFinanceLimit(db DB, r Record) bool {
	return majorNOK(db, r.Org, firstNonEmpty(str(r.Data, "currency"), "NOK"), num(r.Data, "total")) > 250000
}

// setOverlimit marks a purchase whose total is over the finance limit (NOK 250 000), the `overlimit` flag.
func (o Operation) setOverlimit(r *Record) error {
	over := overFinanceLimit(o.db, *r)
	if truthy(r.Data, "overlimit") == over {
		return nil
	}
	r.Data["overlimit"] = over
	return o.save(r)
}

// parseDay reports whether s is a date as YYYY-MM-DD.
func parseDay(s string) bool {
	_, e := time.Parse("2006-01-02", s)
	return e == nil
}

// replenishmentCommand runs POST P/replenishment/commands as one klar-go change (the command's id is
// its Idempotency-Key, as for every command).
func (s *Store) replenishmentCommand(c *klar.Ctx[*Member]) (any, error) {
	var cmd Command
	if e := c.Decode(&cmd); e != nil {
		return nil, e
	}
	if cmd.ID != c.R.Header.Get("Idempotency-Key") {
		return nil, invalid("command", say("The command id must be the request's Idempotency-Key.", "Kommandoens id må være lik forespørselens Idempotency-Key."))
	}
	if c.Require("purchases.create") != nil {
		return nil, forbidden("purchases.create")
	}
	out, e := executeIn(c.DB, c.User.Actor, "replenishment", "", cmd)
	if e != nil {
		return nil, e
	}
	return out, c.Audit("purchases.create-purchases", "purchases", out.Record, c.User.Name+": created "+fmt.Sprint(len(*out.Records))+" purchases", nil)
}
