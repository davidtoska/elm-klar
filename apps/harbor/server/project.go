package main

import (
	"database/sql"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strings"
	"time"
)

// project writes the typed columns of one record and rebuilds its line tables. It is the ONE
// place that knows how the document in `data` becomes the columns that lists, tiles and reports
// read (SPEC "Projection per kind"). insertRecord and saveRecord call it; nothing else writes
// those columns.

// numberPrefix lists the kinds that have a human number and its prefix. A record whose title
// starts with a number (the fixture's "ORD-1100 · ...") keeps that number; the others get the next
// number of the organisation's counter for the kind.
var numberPrefix = map[string]string{
	"customers": "C-", "suppliers": "S-", "price-lists": "PL-", "requests": "REQ-", "quotations": "QUO-",
	"orders": "ORD-", "purchases": "PO-", "rfqs": "RFQ-", "offers": "OFF-", "stock": "LOT-",
	"transfers": "TRF-", "shipments": "SHP-", "invoices": "INV-", "credits": "CN-", "returns": "RMA-",
	"incidents": "INC-", "work-items": "TASK-", "projects": "PRJ-", "counts": "CNT-", "bookings": "BKG-",
	"documents": "DOC-", "deliveries": "DEL-",
}

const counterStart = 100001

// nextNumber gives the next number of a kind in an organisation: ORD-100001, ORD-100002, ... It
// runs in the caller's transaction, so a rolled back command gives its number back.
func nextNumber(db DB, org, kind string) (string, error) {
	prefix, ok := numberPrefix[kind]
	if !ok {
		return "", nil
	}
	var n int64
	e := db.QueryRow(`INSERT INTO counters(org,kind,next) VALUES(?,?,?) ON CONFLICT(org,kind) DO UPDATE SET next=next+1 RETURNING next-1`, org, kind, counterStart+1).Scan(&n)
	if e != nil {
		return "", e
	}
	return fmt.Sprintf("%s%d", prefix, n), nil
}

var titleNumber = regexp.MustCompile(`^([A-Z]{2,5}-\d{2,})\b`)

// fallbackRates are the illustrative NOK rates (parts per million) used when the rates table has no
// row for the currency; H5 seeds the table itself.
var fallbackRates = map[string]int64{"EUR": 11_500_000, "USD": 10_500_000, "SEK": 1_050_000, "DKK": 1_540_000, "GBP": 13_600_000}

func toNOK(db DB, org, currency, month string, amount int64) int64 {
	if currency == "" || currency == "NOK" {
		return amount
	}
	return convertPPM(amount, rateOf(db, org, currency, month))
}

// rateOf is the NOK rate (parts per million) of a currency in a month: the month's row, else the
// latest earlier one, else the fallback.
func rateOf(db DB, org, currency, month string) int64 {
	var ppm int64
	if e := db.QueryRow(`SELECT rate_ppm FROM rates WHERE org=? AND currency=? AND month<=? ORDER BY month DESC LIMIT 1`, org, currency, month).Scan(&ppm); e != nil {
		ppm = fallbackRates[currency]
	}
	return ppm
}

func convertPPM(amount, ppm int64) int64 {
	if ppm == 0 {
		return amount
	}
	return (amount*ppm + 500_000) / 1_000_000
}

func truthy(o Object, k string) bool { b, _ := o[k].(bool); return b }

func firstString(o Object, keys ...string) string {
	for _, k := range keys {
		if s := str(o, k); s != "" {
			return s
		}
	}
	return ""
}

func day(s string) string {
	if len(s) >= 10 {
		return s[:10]
	}
	return s
}

// commonProduct is the product of a record's lines when all lines are one product, else "".
func commonProduct(r Record) string {
	product := ""
	for _, l := range objects(r.Data, "lines") {
		p := str(l, "product")
		if product != "" && p != product {
			return ""
		}
		product = p
	}
	return product
}

func projectedDate(r Record, created string) string {
	d := r.Data
	switch r.Kind {
	case "bookings":
		if s := str(d, "start"); s != "" {
			return day(s)
		}
	case "orders":
		first := ""
		for _, l := range objects(d, "lines") {
			if due := str(l, "due"); due != "" && (first == "" || due < first) {
				first = due
			}
		}
		if first != "" {
			return day(first)
		}
	case "purchases":
		if s := firstString(d, "revisedDue", "acknowledgedDue", "due"); s != "" {
			return day(s)
		}
	}
	if s := firstString(d, "due", "validUntil", "validFrom", "expected", "dueDate", "start", "issued"); s != "" {
		return day(s)
	}
	return day(created)
}

func projectedAmount(r Record) int64 {
	d := r.Data
	switch r.Kind {
	case "customers":
		return num(d, "creditLimit")
	case "products":
		return num(d, "price")
	case "requests":
		if t := num(d, "total"); t != 0 {
			return t
		}
		return num(d, "price") * num(d, "quantity")
	case "credits":
		return num(d, "amount")
	}
	if t := num(d, "total"); t != 0 {
		return t
	}
	return num(d, "amount")
}

func flagsFor(r Record) string {
	d := r.Data
	var t []string
	add := func(s string) { t = append(t, s) }
	switch r.Kind {
	case "products":
		if r.Status == "discontinued" {
			add("discontinued")
		}
	case "customers":
		if s := str(d, "segment"); s != "" {
			add("segment:" + s)
		}
		if r.Status == "on hold" || truthy(d, "hold") {
			add("hold")
		}
		if str(d, "vat") == "exempt" {
			add("vat:exempt")
		}
	case "suppliers":
		if s := str(d, "currency"); s != "" && s != "NOK" {
			add("currency:" + s)
		}
	case "price-lists":
		if truthy(d, "default") {
			add("default")
		}
	case "requests":
		if truthy(d, "portal") {
			add("portal")
		}
	case "quotations":
		if s := str(d, "needs"); s != "" {
			add("needs:" + s)
		}
	case "orders":
		if str(d, "financial") == "invoiced" {
			add("fin:invoiced")
		}
		switch str(d, "exception") {
		case "supplier delay":
			add("exc:delay")
		case "shortage":
			add("exc:shortage")
		case "hold":
			add("exc:hold")
		case "credit":
			add("exc:credit")
		case "delivery failed":
			add("exc:failed")
		}
		if truthy(d, "rush") {
			add("rush")
		}
	case "purchases":
		if truthy(d, "overlimit") {
			add("overlimit")
		}
	case "rfqs", "offers":
		if r.Status == "awarded" {
			add("awarded")
		}
	case "stock":
		if truthy(d, "damaged") {
			add("damaged")
		}
	case "shipments":
		if r.Status == "delivery failed" {
			add("failed")
		}
		if truthy(d, "short") {
			add("short")
		}
	case "invoices":
		if s := str(d, "direction"); s != "" {
			add("dir:" + s)
		}
		if s := str(d, "variance"); s != "" {
			add("var:" + s)
		}
		if truthy(d, "duplicate") {
			add("dup")
		}
	}
	if truthy(d, "pinned") {
		add("pinned")
	}
	if r.Status == "blocked" {
		add("blocked")
	}
	if len(t) == 0 {
		return ""
	}
	return " " + strings.Join(t, " ") + " "
}

// recordNumber is the number a record keeps, or the one it is given: the SKU, the invoice
// reference, `data.number`, a number at the start of the title, else the kind's next number.
func recordNumber(db DB, r *Record, number string) (string, error) {
	if number != "" {
		return number, nil
	}
	d := r.Data
	switch {
	case r.Kind == "products" && str(d, "sku") != "":
		return str(d, "sku"), nil
	case r.Kind == "invoices" && str(d, "reference") != "":
		return str(d, "reference"), nil
	case str(d, "number") != "":
		return str(d, "number"), nil
	}
	if m := titleNumber.FindStringSubmatch(r.Title); m != nil && numberPrefix[r.Kind] != "" {
		return m[1], nil
	}
	return nextNumber(db, r.Org, r.Kind)
}

// projectedColumns are the typed columns of a record, in the order of projectedColumnNames.
const projectedColumnNames = `number,date,amount,amount_nok,currency,owner,warehouse,product,category,flags,search,created`

// projectedValues computes the typed columns of a record from its document. The caller supplies
// the number, the creation moment, the title of its party and the NOK conversion.
func projectedValues(r *Record, number, created, party string, nok func(currency, month string, amount int64) int64) []any {
	d := r.Data
	date := projectedDate(*r, created)
	amount := projectedAmount(*r)
	currency := str(d, "currency")
	if currency == "" && amount != 0 {
		currency = "NOK"
	}
	month := ""
	if len(date) >= 7 {
		month = date[:7]
	}
	product := str(d, "product")
	switch r.Kind {
	case "products":
		product = r.ID
	case "orders", "quotations", "purchases":
		if p := commonProduct(*r); p != "" {
			product = p
		}
	}
	category := ""
	if r.Kind == "products" {
		category = str(d, "category")
	}
	owner := firstString(d, "owner", "requestedBy", "preparer", "salesOwner", "buyer", "accountManager", "preferredSupplier")
	search := searchText(r.Title, number, party, str(d, "sku"))
	return []any{number, date, amount, nok(currency, month, amount), currency, owner, str(d, "warehouse"), product, category, flagsFor(*r), search, created}
}

// searchText is the lower-cased text a free-text search matches: the parts that are not already
// inside an earlier part (a title usually carries its number and its party), joined by spaces.
// A substring search finds the same records as with the repeated parts.
func searchText(parts ...string) string {
	text := ""
	for _, p := range parts {
		p = strings.ToLower(p)
		if p == "" || strings.Contains(text, p) {
			continue
		}
		if text != "" {
			text += " "
		}
		text += p
	}
	return text
}

// partyID is the customer or supplier whose name a record's search text carries.
func partyID(r *Record) string {
	if id := firstString2(r.Customer, r.Supplier); id != "" && id != r.ID {
		return id
	}
	return ""
}

func project(db DB, r *Record) error {
	var number, created string
	e := db.QueryRow(`SELECT number,created FROM records WHERE id=? AND org=?`, r.ID, r.Org).Scan(&number, &created)
	if e != nil && !errors.Is(e, sql.ErrNoRows) {
		return e
	}
	if created == "" {
		created = r.Updated
	}
	if number, e = recordNumber(db, r, number); e != nil {
		return e
	}
	party := ""
	if id := partyID(r); id != "" {
		_ = db.QueryRow(`SELECT title FROM records WHERE id=? AND org=?`, id, r.Org).Scan(&party)
	}
	values := projectedValues(r, number, created, party, func(currency, month string, amount int64) int64 { return toNOK(db, r.Org, currency, month, amount) })
	_, e = db.Exec(`UPDATE records SET number=?,date=?,amount=?,amount_nok=?,currency=?,owner=?,warehouse=?,product=?,category=?,flags=?,search=?,created=? WHERE id=? AND org=?`, append(values, r.ID, r.Org)...)
	if e != nil {
		return e
	}
	switch r.Kind {
	case "orders":
		return projectOrderLines(db, *r)
	case "purchases":
		return projectPurchaseLines(db, *r)
	case "bookings":
		return projectBooking(db, *r)
	}
	return nil
}

const orderLineInsert = `INSERT OR REPLACE INTO order_lines(org,order_id,line,position,product,site,quantity,reserved,delivered,price,discount_bp,net,vat_bp,cost,due,status) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`
const purchaseLineInsert = `INSERT OR REPLACE INTO purchase_lines(org,purchase_id,line,product,quantity,received,invoiced,cost,due) VALUES(?,?,?,?,?,?,?,?,?)`
const bookingSlotInsert = `INSERT OR REPLACE INTO booking_slots(org,booking,work_item,resource,start_ms,end_ms,active) VALUES(?,?,?,?,?,?,?)`

// orderLineValues gives the order_lines rows of an order; pool is the reserved quantity per
// product, handed out to the lines in their order (it is consumed).
func orderLineValues(r Record, pool map[string]int64) [][]any {
	var out [][]any
	for i, l := range objects(r.Data, "lines") {
		quantity, delivered := num(l, "quantity"), num(l, "delivered")
		product := str(l, "product")
		reserved := min(pool[product], max(0, quantity-delivered))
		pool[product] -= reserved
		discount := num(l, "discount")
		net := (quantity*num(l, "price")*(10000-discount) + 5000) / 10000
		vat := int64(2500)
		if _, ok := l["vat"]; ok {
			vat = num(l, "vat")
		}
		due := firstString(l, "due")
		if due == "" {
			due = str(r.Data, "due")
		}
		id := str(l, "id")
		if id == "" {
			id = fmt.Sprintf("line-%d", i+1)
		}
		out = append(out, []any{r.Org, r.ID, id, i + 1, product, str(l, "site"), quantity, reserved, delivered, num(l, "price"), discount, net, vat, num(l, "cost"), day(due), r.Status})
	}
	return out
}

// purchaseLineValues gives the purchase_lines rows of a purchase.
func purchaseLineValues(r Record) [][]any {
	lines := objects(r.Data, "lines")
	if len(lines) == 0 {
		lines = []Object{{"id": "line-1", "product": str(r.Data, "product"), "quantity": num(r.Data, "quantity"), "received": num(r.Data, "received"), "cost": num(r.Data, "cost")}}
	}
	var out [][]any
	for i, l := range lines {
		id := str(l, "id")
		if id == "" {
			id = fmt.Sprintf("line-%d", i+1)
		}
		due := firstString(l, "due")
		if due == "" {
			due = firstString(r.Data, "revisedDue", "acknowledgedDue", "due")
		}
		out = append(out, []any{r.Org, r.ID, id, str(l, "product"), num(l, "quantity"), num(l, "received"), num(l, "invoiced"), num(l, "cost"), day(due)})
	}
	return out
}

// bookingSlotValues gives the booking_slots row of a booking, nil when it has no valid times.
func bookingSlotValues(r Record) []any {
	start, e1 := time.Parse(time.RFC3339, str(r.Data, "start"))
	end, e2 := time.Parse(time.RFC3339, str(r.Data, "end"))
	if e1 != nil || e2 != nil {
		return nil
	}
	active := 0
	if r.Status == "scheduled" {
		active = 1
	}
	return []any{r.Org, r.ID, r.Parent, str(r.Data, "resource"), start.UnixMilli(), end.UnixMilli(), active}
}

func firstString2(a, b string) string {
	if a != "" {
		return a
	}
	return b
}

// projectOrderLines rebuilds the lines of one order. `reserved` is the order's reservations per
// product handed out to the lines in their order (reservations carry no line before H12).
func projectOrderLines(db DB, r Record) error {
	if _, e := db.Exec(`DELETE FROM order_lines WHERE org=? AND order_id=?`, r.Org, r.ID); e != nil {
		return e
	}
	pool := map[string]int64{}
	rows, e := db.Query(`SELECT b.product, COALESCE(sum(x.quantity),0) FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=? AND b.status='available' GROUP BY b.product`, r.Org, r.ID)
	if e != nil {
		return e
	}
	for rows.Next() {
		var p string
		var q int64
		if e = rows.Scan(&p, &q); e != nil {
			rows.Close()
			return e
		}
		pool[p] = q
	}
	rows.Close()
	for _, values := range orderLineValues(r, pool) {
		if _, e = db.Exec(orderLineInsert, values...); e != nil {
			return e
		}
	}
	return nil
}

// refreshOrderReserved rebuilds the lines of an order after its reservations changed.
func refreshOrderReserved(db DB, org, orderID string) error {
	r, e := getRecord(db, org, orderID)
	if e != nil || r.Kind != "orders" {
		return nil
	}
	return projectOrderLines(db, r)
}

func projectPurchaseLines(db DB, r Record) error {
	if _, e := db.Exec(`DELETE FROM purchase_lines WHERE org=? AND purchase_id=?`, r.Org, r.ID); e != nil {
		return e
	}
	for _, values := range purchaseLineValues(r) {
		if _, e := db.Exec(purchaseLineInsert, values...); e != nil {
			return e
		}
	}
	return nil
}

func projectBooking(db DB, r Record) error {
	values := bookingSlotValues(r)
	if values == nil {
		_, e := db.Exec(`DELETE FROM booking_slots WHERE org=? AND booking=?`, r.Org, r.ID)
		return e
	}
	_, e := db.Exec(bookingSlotInsert, values...)
	return e
}

// backfillProjection projects the rows of a database that has the columns but not their values (a
// v2 file created by H3). It does nothing on a database that is up to date.
func backfillProjection(db *sql.DB) error {
	var missing int
	if e := db.QueryRow(`SELECT count(*) FROM records WHERE created=''`).Scan(&missing); e != nil || missing == 0 {
		return e
	}
	tx, e := db.Begin()
	if e != nil {
		return e
	}
	defer tx.Rollback()
	// Batches first: the order lines read the product column of the batch behind a reservation.
	list, e := recordsWhere(tx, `created='' ORDER BY CASE kind WHEN 'stock' THEN 0 ELSE 1 END, id`)
	if e != nil {
		return e
	}
	for i := range list {
		if list[i].Updated == "" {
			list[i].Updated = now()
		}
		if e = project(tx, &list[i]); e != nil {
			return e
		}
	}
	orgs, e := tx.Query(`SELECT id FROM organizations`)
	if e != nil {
		return e
	}
	var ids []string
	for orgs.Next() {
		var id string
		if e = orgs.Scan(&id); e != nil {
			orgs.Close()
			return e
		}
		ids = append(ids, id)
	}
	orgs.Close()
	for _, org := range ids {
		if e = recomputeAllLevels(tx, org); e != nil {
			return e
		}
	}
	return tx.Commit()
}

// Time-dependent facts are never stored (SPEC section 3): lists and tiles compute them in SQL from
// `date`, `status` and today. Each helper returns a predicate over the records table and the
// arguments it binds.

const closedStates = `'delivered','closed','cancelled','cancelled remainder','invoiced','settled','received','completed','done','rejected','resolved','paid','accepted','fulfilled'`

func todayString() string { return clock().UTC().Format("2006-01-02") }

// lateSQL: a document whose date has passed and that is not closed.
func lateSQL() (string, []any) {
	return `(date!='' AND date<? AND status NOT IN (` + closedStates + `))`, []any{todayString()}
}

// overdueSQL: an invoice past its due date that is not settled.
func overdueSQL() (string, []any) {
	return `(kind='invoices' AND date!='' AND date<? AND status NOT IN ('settled','cancelled','draft','rejected'))`, []any{todayString()}
}

// expiringSQL: an open quotation that ends within `days` days (today included).
func expiringSQL(days int) (string, []any) {
	today := clock().UTC()
	return `(kind='quotations' AND status IN ('draft','sent') AND date>=? AND date<=?)`, []any{today.Format("2006-01-02"), today.AddDate(0, 0, days).Format("2006-01-02")}
}

// countWhere counts the records of a kind that match a time predicate.
func countWhere(db DB, org, kind string, predicate func() (string, []any)) (int, error) {
	where, args := predicate()
	var n int
	e := db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind=? AND `+where, append([]any{org, kind}, args...)...).Scan(&n)
	return n, e
}

// changesOf lists the fields of a record that differ, in field order, for the audit detail.
func changesOf(before, after Object) []Object {
	keys := map[string]bool{}
	for k := range before {
		keys[k] = true
	}
	for k := range after {
		keys[k] = true
	}
	names := make([]string, 0, len(keys))
	for k := range keys {
		names = append(names, k)
	}
	sort.Strings(names)
	out := []Object{}
	for _, k := range names {
		b, a := before[k], after[k]
		if encoded(b) == encoded(a) {
			continue
		}
		out = append(out, Object{"field": k, "from": shorten(b), "to": shorten(a)})
	}
	return out
}

// shorten keeps the audit detail small: a long value is replaced by a note.
func shorten(v any) any {
	if v == nil {
		return nil
	}
	if s := encoded(v); len(s) > 400 {
		return fmt.Sprintf("(%d characters)", len(s))
	}
	return v
}
