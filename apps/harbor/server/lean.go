package main

import (
	"encoding/json"
	"strings"
)

// The lean record row (plan section 12, cut 1). The full seed stores about fifty thousand records,
// and most of their documents repeat what the row already holds: the number, warehouse, product,
// currency, total, due date and owner columns, the parent, customer and supplier, and the lines of
// orders and purchases (order_lines, purchase_lines), of delivered shipments (their order's lines
// and their dispatch movements). The seed writes each record without those keys and lists them in
// the key "~" with one letter each; every reader of a record
// (getRecord, recordsWhere) puts them back from the columns and the line tables, so the API, the
// documents the app saves and the audit diffs see the same document as before. A record the app
// saves is written whole again. A key is only left out when the value it gets back equals it, and
// TestLeanSeedReadsAsWhole reads every record of a lean seed against a whole one. Default reasons
// of the seed's ledger rows are stored empty the same way (movementReason).

const leanMarker = "~"

// leanKeys are the keys a record may leave out, with their letter, in the order they are tried.
var leanKeys = []struct {
	code byte
	key  string
}{
	{'n', "number"}, {'r', "reference"}, {'k', "sku"}, {'g', "category"}, {'i', "price"}, {'w', "warehouse"}, {'p', "product"}, {'c', "currency"},
	{'t', "total"}, {'d', "due"}, {'m', "owner"}, {'o', "order"}, {'R', "receipt"}, {'P', "purchase"},
	{'u', "customer"}, {'s', "supplier"}, {'L', "lines"}, {'A', "allocations"}, {'E', "deliveryEvidence"},
}

// seedEvidence is the delivery evidence of every shipment the seed delivers.
const seedEvidence = "Signed delivery note."

// leanKept are keys a kind keeps in its document because SQL reads them with json_extract.
var leanKept = map[string]string{
	"purchases": "ct", // the supplier invoices of the pipeline sum currency and total in SQL
	"offers":    "o",  // offers are found by json_extract(data,'$.order')
	"shipments": "d",  // the tests compare shipment due dates in SQL
}

// leanColumns are the typed columns a lean document is put back from.
type leanColumns struct {
	number, date, currency, owner, warehouse, product, category string
	amount                                                      int64
}

const leanColumnNames = `number,date,currency,owner,warehouse,product,category,amount`

// leanLines gives the lines of a record from the line tables (code 'L': an order's or a
// purchase's own, a shipment's from its order) or a shipment's allocations from its dispatch
// movements (code 'A'). Nil when the record has none.
type leanLines func(r Record, code byte) []Object

// leanValue is what letter code puts back in the document of r.
func leanValue(r Record, c leanColumns, code byte, lines leanLines) (any, bool) {
	switch code {
	case 'n', 'r', 'k':
		return c.number, c.number != ""
	case 'g':
		return c.category, c.category != ""
	case 'i':
		return c.amount, c.amount != 0
	case 'w':
		return c.warehouse, c.warehouse != ""
	case 'p':
		return c.product, c.product != ""
	case 'c':
		return c.currency, c.currency != ""
	case 't':
		return c.amount, c.amount != 0
	case 'd':
		return c.date, c.date != ""
	case 'm':
		return c.owner, c.owner != ""
	case 'o', 'R', 'P':
		return r.Parent, r.Parent != ""
	case 'u':
		return r.Customer, r.Customer != ""
	case 's':
		return r.Supplier, r.Supplier != ""
	case 'E':
		return seedEvidence, r.Kind == "shipments"
	case 'L', 'A':
		if lines == nil {
			return nil, false
		}
		l := lines(r, code)
		return l, len(l) > 0
	}
	return nil, false
}

// hydrate puts the keys of a lean document back. A document without the marker is left alone.
func hydrate(r *Record, c leanColumns, lines leanLines) {
	codes := str(r.Data, leanMarker)
	if codes == "" {
		return
	}
	delete(r.Data, leanMarker)
	restored := Object{}
	for i := 0; i < len(codes); i++ {
		for _, k := range leanKeys {
			if k.code == codes[i] {
				if v, ok := leanValue(*r, c, k.code, lines); ok {
					restored[k.key] = v
				}
			}
		}
	}
	// Through JSON, so the values have the types of a decoded document (float64, []any).
	var decoded Object
	_ = json.Unmarshal([]byte(encoded(restored)), &decoded)
	for k, v := range decoded {
		r.Data[k] = v
	}
}

// leanData is the document of r without the keys the columns and line tables give back, and
// whether anything was left out. Each key is compared with the value its letter puts back.
func leanData(r Record, c leanColumns, lines leanLines) (string, bool) {
	if _, taken := r.Data[leanMarker]; taken {
		return encoded(r.Data), false
	}
	kept := leanKept[r.Kind]
	lean := Object{}
	for k, v := range r.Data {
		lean[k] = v
	}
	codes := ""
	for _, k := range leanKeys {
		v, ok := r.Data[k.key]
		if !ok || strings.IndexByte(kept, k.code) >= 0 {
			continue
		}
		want, ok := leanValue(r, c, k.code, lines)
		if !ok || !sameValue(v, want) {
			continue
		}
		delete(lean, k.key)
		codes += string(k.code)
	}
	if codes == "" {
		return encoded(r.Data), false
	}
	lean[leanMarker] = codes
	return encoded(lean), true
}

// sameValue compares a document value with the one a column gives back: strings and whole numbers
// directly, lines and allocations as JSON.
func sameValue(v, want any) bool {
	switch w := want.(type) {
	case string:
		s, ok := v.(string)
		return ok && s == w
	case int64:
		switch n := v.(type) {
		case int64:
			return n == w
		case int:
			return int64(n) == w
		case float64:
			return n == float64(w)
		}
		return false
	}
	return encoded(v) == encoded(want)
}

// movementReasons are the usual reasons of the seed's movements by kind. The seed stores such a
// reason empty (about a megabyte of the full ledger); movementReason reads it back in SQL.
var movementReasons = map[string]string{
	"opening": "Opening balance", "receipt": "Purchase receipt", "shipment": "Shipment dispatched",
	"return": "Returned goods received", "count": "Cycle count difference",
}

// movementReason is the SQL expression of a movement's reason, its kind's usual one when empty.
const movementReason = `CASE WHEN reason!='' THEN reason WHEN kind='opening' THEN 'Opening balance' WHEN kind='receipt' THEN 'Purchase receipt' WHEN kind='shipment' THEN 'Shipment dispatched' WHEN kind='return' THEN 'Returned goods received' WHEN kind='count' THEN 'Cycle count difference' ELSE '' END`

// lineQueries are the reads of the line tables, in line order. Each gives one record's lines.
const (
	orderLinesQuery    = `SELECT order_id,line,product,site,quantity,price,discount_bp,vat_bp,cost,delivered,due FROM order_lines WHERE order_id IN (SELECT value FROM json_each(?)) ORDER BY order_id,position`
	purchaseLinesQuery = `SELECT purchase_id,line,product,quantity,received,invoiced,cost,due FROM purchase_lines WHERE purchase_id IN (SELECT value FROM json_each(?)) ORDER BY purchase_id,length(line),line`
)

// lineTable holds the lines of the orders and purchases a set of records needs, and the
// allocations of its shipments.
type lineTable struct {
	orders, purchases, allocations map[string][]Object
}

func (t lineTable) of(r Record, code byte) []Object {
	if code == 'A' {
		return t.allocations[r.ID]
	}
	switch r.Kind {
	case "orders":
		return t.orders[r.ID]
	case "purchases":
		return t.purchases[r.ID]
	case "shipments":
		var out []Object
		for _, l := range t.orders[r.Parent] {
			out = append(out, Object{"line": l["id"], "product": l["product"], "quantity": l["quantity"]})
		}
		return out
	}
	return nil
}

// loadLines reads the lines of the given orders and purchases in two queries.
func loadLines(db DB, orders, purchases []string) (lineTable, error) {
	t := lineTable{orders: map[string][]Object{}, purchases: map[string][]Object{}, allocations: map[string][]Object{}}
	if len(orders) > 0 {
		rows, e := db.Query(orderLinesQuery, encoded(orders))
		if e != nil {
			return t, e
		}
		for rows.Next() {
			var id, line, product, site, due string
			var quantity, price, discount, vat, cost, delivered int64
			if e = rows.Scan(&id, &line, &product, &site, &quantity, &price, &discount, &vat, &cost, &delivered, &due); e != nil {
				rows.Close()
				return t, e
			}
			t.orders[id] = append(t.orders[id], Object{"id": line, "product": product, "site": site, "quantity": quantity, "price": price, "discount": discount, "vat": vat, "cost": cost, "delivered": delivered, "due": due})
		}
		e = rows.Err()
		rows.Close()
		if e != nil {
			return t, e
		}
	}
	if len(purchases) > 0 {
		rows, e := db.Query(purchaseLinesQuery, encoded(purchases))
		if e != nil {
			return t, e
		}
		for rows.Next() {
			var id, line, product, due string
			var quantity, received, invoiced, cost int64
			if e = rows.Scan(&id, &line, &product, &quantity, &received, &invoiced, &cost, &due); e != nil {
				rows.Close()
				return t, e
			}
			t.purchases[id] = append(t.purchases[id], Object{"id": line, "product": product, "quantity": quantity, "received": received, "invoiced": invoiced, "cost": cost, "due": due})
		}
		e = rows.Err()
		rows.Close()
		if e != nil {
			return t, e
		}
	}
	return t, nil
}

// leanRecord is a record as read, with the columns its lean document needs.
type leanRecord struct {
	Record
	columns leanColumns
}

// shipmentAllocations is the allocations of one shipment: its dispatch movements, found through
// movements_at by the dispatch moment the document keeps.
const shipmentAllocations = `SELECT batch,-quantity FROM movements WHERE org=? AND at=? AND record=? AND kind='shipment' ORDER BY id`

func addAllocations(db DB, t lineTable, r Record) error {
	rows, e := db.Query(shipmentAllocations, r.Org, str(r.Data, "dispatchedAt"), r.ID)
	if e != nil {
		return e
	}
	defer rows.Close()
	for rows.Next() {
		var batch string
		var quantity int64
		if e = rows.Scan(&batch, &quantity); e != nil {
			return e
		}
		t.allocations[r.ID] = append(t.allocations[r.ID], Object{"batch": batch, "quantity": quantity})
	}
	return rows.Err()
}

// hydrateAll puts back the left-out keys of a set of records, reading the lines they need once.
func hydrateAll(db DB, list []leanRecord) error {
	var orders, purchases []string
	var shipments []Record
	for _, x := range list {
		codes := str(x.Data, leanMarker)
		if strings.Contains(codes, "A") {
			shipments = append(shipments, x.Record)
		}
		if !strings.Contains(codes, "L") {
			continue
		}
		switch x.Kind {
		case "orders":
			orders = append(orders, x.ID)
		case "purchases":
			purchases = append(purchases, x.ID)
		case "shipments":
			orders = append(orders, x.Parent)
		}
	}
	var lines leanLines
	if len(orders)+len(purchases)+len(shipments) > 0 {
		t, e := loadLines(db, orders, purchases)
		if e != nil {
			return e
		}
		for _, r := range shipments {
			if e = addAllocations(db, t, r); e != nil {
				return e
			}
		}
		lines = t.of
	}
	for i := range list {
		hydrate(&list[i].Record, list[i].columns, lines)
	}
	return nil
}

// seedLean is switched off by the test that compares a lean seed with a whole one.
var seedLean = true

// leanDocument is the document the seed stores for r: lean, put back from the projected columns
// (in the order of projectedColumnNames), the line rows the seed writes with it, and for a
// delivered shipment its dispatch movements and, when it carries every line of its order, the
// order's lines. TestLeanSeedReadsAsWhole checks that every record of a lean seed reads as the
// whole one.
func (g *gen) leanDocument(r Record, projection []any, orderRows, purchaseRows [][]any) string {
	if !seedLean {
		return encoded(r.Data)
	}
	c := leanColumns{number: projection[0].(string), date: projection[1].(string), amount: projection[2].(int64), currency: projection[4].(string),
		owner: projection[5].(string), warehouse: projection[6].(string), product: projection[7].(string), category: projection[8].(string)}
	lines := func(r Record, code byte) []Object {
		var out []Object
		switch {
		case code == 'A':
			if r.Kind == "shipments" && g.shipAt[r.ID] == str(r.Data, "dispatchedAt") {
				return g.shipMoves[r.ID]
			}
		case r.Kind == "orders":
			for _, v := range orderRows {
				out = append(out, Object{"id": v[2], "product": v[4], "site": v[5], "quantity": v[6], "price": v[9], "discount": v[10], "vat": v[12], "cost": v[13], "delivered": v[8], "due": v[14]})
			}
		case r.Kind == "purchases":
			for _, v := range purchaseRows {
				out = append(out, Object{"id": v[2], "product": v[3], "quantity": v[4], "received": v[5], "invoiced": v[6], "cost": v[7], "due": v[8]})
			}
		case r.Kind == "shipments":
			return g.shipLines[r.ID]
		}
		return out
	}
	data, _ := leanData(r, c, lines)
	return data
}
