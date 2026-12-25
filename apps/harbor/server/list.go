package main

import (
	"database/sql"
	"net/url"
	"strconv"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The list contract of COMMON 1.12, in the shape klar-go's List and Page have (klar-go/list.go): a
// List holds what one row selects, where it comes from, the sort keys the client may ask for, and
// the conditions; Page answers {items,total,page,pageSize}. Harbor is not on klar-go yet (its K1
// waits for a klar-go change), so the builder is written here with the same field and method names,
// and moving over is a swap of the type, not of the lists.
//
// Safe against injection by three rules, each with a test (TestListInjection): text from the
// request reaches SQL only as a `?` argument; `sort` is looked up in Sorts and the map's value is
// used, `dir` is one of two constants, LIMIT and OFFSET are integers the server made; every order
// ends with Key, so paging is stable.

// List is the server side of a table.
type List struct {
	Columns  string
	From     string
	FromArgs []any
	Counted  string                        // From without the joins that change no count, for a scrolling list
	Find     func(l *List, pattern string) // the search of a list whose columns stand in joined tables; nil: LIKE on each column
	Sorts    map[string]string             // sort key -> SQL expression, written by the programmer
	Sort     string                        // the key used when the request names none
	Desc     bool
	Key      string // the primary key; every order ends with it
	// Filters names the filter parameters this list takes; each adds its conditions to the list.
	Filters map[string]func(l *List, values []string) error
	// Dates is the SQL expression `from` and `to` compare with (a YYYY-MM-DD text); empty: none.
	Dates string

	where []string
	args  []any
}

// Page is one answer of a paged list.
type Page = klar.Page

// toKlar is the list as klar-go runs it (Ctx.Page, Ctx.All): Harbor's filters, dates and search
// are already conditions of the list (apply, Search).
func (l *List) toKlar() *klar.List {
	k := &klar.List{Columns: l.Columns, From: l.From, FromArgs: l.FromArgs, Sorts: l.Sorts, Sort: l.Sort, Desc: l.Desc, Key: l.Key, PageSize: 50, MaxPageSize: 100}
	if len(l.where) > 0 {
		k.Where(strings.Join(l.where, " AND "), l.args...)
	}
	return k
}

// Block is one answer of a scrolling list: the same shape with the block named instead of the page.
type Block struct {
	Items  any `json:"items"`
	Total  int `json:"total"`
	Offset int `json:"offset"`
	Limit  int `json:"limit"`
}

// scrollParams are the names of a scrolling list's block, written here and in `Api.scrollUrl`
// (src/Api.elm) only.
var scrollParams = struct{ Offset, Limit string }{"offset", "limit"}

// Where keeps the rows that meet a condition. Conditions add up with AND.
func (l *List) Where(condition string, args ...any) {
	l.where = append(l.where, condition)
	l.args = append(l.args, args...)
}

// WhereIn keeps the rows whose column is one of the values (none: no row).
func (l *List) WhereIn(column string, values []string) {
	marks := make([]string, len(values))
	args := make([]any, len(values))
	for i, v := range values {
		marks[i], args[i] = "?", v
	}
	if len(values) == 0 {
		l.Where("0")
		return
	}
	l.Where(column+" IN ("+strings.Join(marks, ",")+")", args...)
}

// scopeWarehouses limits a stock list to the warehouses of a warehouse member with a non-empty
// list (H2 rule 3); every other role and an empty list see all of them.
func (s *Server) scopeWarehouses(l *List, a Actor, column string) error {
	if a.Role != "warehouse" {
		return nil
	}
	var list string
	if e := s.store.db.QueryRow(`SELECT warehouses FROM memberships WHERE org=? AND actor=?`, a.Org, a.ID).Scan(&list); e != nil {
		return e
	}
	var ws []string
	for _, w := range strings.Split(list, ",") {
		if w = strings.TrimSpace(w); w != "" {
			ws = append(ws, w)
		}
	}
	if len(ws) > 0 {
		l.WhereIn(column, ws)
	}
	return nil
}

// Search keeps the rows where any of the columns contains the text; % _ and \ in the text are literal.
func (l *List) Search(text string, columns ...string) {
	if text == "" || len(columns) == 0 {
		return
	}
	pattern := "%" + strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(text) + "%"
	if l.Find != nil {
		l.Find(l, pattern)
		return
	}
	parts := make([]string, len(columns))
	args := make([]any, len(columns))
	for i, col := range columns {
		parts[i] = col + ` LIKE ? ESCAPE '\'`
		args[i] = pattern
	}
	l.Where("("+strings.Join(parts, " OR ")+")", args...)
}

// In keeps the rows whose column is one of the values.
func (l *List) In(column string, values []string) {
	if len(values) == 0 {
		return
	}
	marks := strings.TrimSuffix(strings.Repeat("?,", len(values)), ",")
	args := make([]any, len(values))
	for i, v := range values {
		args[i] = v
	}
	l.Where(column+" IN ("+marks+")", args...)
}

func splitValues(raw string) []string {
	var out []string
	for _, v := range strings.Split(raw, ",") {
		if v = strings.TrimSpace(v); v != "" {
			out = append(out, v)
		}
	}
	return out
}

// equalsFilter is the filter of a plain column: `column IN (values)`.
func equalsFilter(column string) func(*List, []string) error {
	return func(l *List, values []string) error { l.In(column, values); return nil }
}

// flagFilter keeps the rows that carry every state flag named (` exc:shortage ` in `flags`).
func flagFilter(column string) func(*List, []string) error {
	return func(l *List, values []string) error {
		for _, v := range values {
			l.Where(`instr(`+column+`, ?) > 0`, " "+v+" ")
		}
		return nil
	}
}

// switchFilter is a filter that is on or off: `true` or `false`; on adds the condition.
func switchFilter(condition func() (string, []any)) func(*List, []string) error {
	return func(l *List, values []string) error {
		if len(values) != 1 || (values[0] != "true" && values[0] != "false") {
			return fail(422, "validation", say("Use true or false.", "Bruk true eller false."))
		}
		if values[0] == "true" {
			c, args := condition()
			l.Where(c, args...)
		}
		return nil
	}
}

// reserved are the names every list reads itself.
var reserved = []string{"page", "pageSize", "offset", "limit", "sort", "dir", "q", "from", "to"}

// apply reads the request's filters, search and dates into the list. An unknown parameter, an
// unreadable value or a malformed date is a 422 that names the parameter.
func (l *List) apply(v url.Values, q string) error {
	for name, values := range v {
		if contains(reserved, name) {
			continue
		}
		f, ok := l.Filters[name]
		if !ok {
			return invalid(name, say("Unsupported query parameter.", "Parameteren i adressen støttes ikke."))
		}
		var list []string
		for _, one := range values {
			list = append(list, splitValues(one)...)
		}
		if e := f(l, list); e != nil {
			return invalid(name, say("Unsupported filter value.", "Filterverdien støttes ikke."))
		}
	}
	for _, name := range []string{"from", "to"} {
		if raw := v.Get(name); raw != "" {
			if _, e := time.Parse("2006-01-02", raw); e != nil {
				return invalid(name, say("Use a date as YYYY-MM-DD.", "Bruk en dato på formen ÅÅÅÅ-MM-DD."))
			}
			if l.Dates == "" {
				return invalid(name, say("This list has no date to filter on.", "Denne listen har ingen dato å filtrere på."))
			}
			op := ">="
			if name == "to" {
				op = "<="
			}
			l.Where(l.Dates+" "+op+" ?", raw)
		}
	}
	return nil
}

func (l *List) orderBy(v url.Values) (string, error) {
	key, desc := l.Sort, l.Desc
	if s := v.Get("sort"); s != "" {
		key = s
	}
	expression, ok := l.Sorts[key]
	if !ok {
		return "", invalid("sort", say("Unsupported sort field.", "Sorteringsfeltet støttes ikke."))
	}
	switch v.Get("dir") {
	case "":
		if v.Get("sort") != "" {
			desc = false
		}
	case "asc":
		desc = false
	case "desc":
		desc = true
	default:
		return "", invalid("dir", say("Use asc or desc.", "Bruk asc eller desc."))
	}
	direction := " ASC"
	if desc {
		direction = " DESC"
	}
	parts := append(strings.Split(expression, ","), strings.Split(l.Key, ",")...)
	for i := range parts {
		parts[i] = strings.TrimSpace(parts[i]) + direction
	}
	return strings.Join(parts, ", "), nil
}

func (l *List) whereSQL() string {
	if len(l.where) == 0 {
		return ""
	}
	return " WHERE " + strings.Join(l.where, " AND ")
}

func (l *List) query(db DB, order string, limit, offset int) (*sql.Rows, error) {
	text := `SELECT ` + l.Columns + ` FROM ` + l.From + l.whereSQL() + ` ORDER BY ` + order
	args := append(append([]any{}, l.FromArgs...), l.args...)
	if limit >= 0 {
		text += ` LIMIT ? OFFSET ?`
		args = append(args, limit, offset)
	}
	return db.Query(text, args...)
}

func scanAll(rows *sql.Rows, scan func(*sql.Rows) (any, error)) ([]any, error) {
	defer rows.Close()
	items := []any{}
	for rows.Next() {
		item, e := scan(rows)
		if e != nil {
			return nil, e
		}
		items = append(items, item)
	}
	return items, rows.Err()
}

func intParam(v url.Values, name string, def, min, max int) (int, error) {
	raw := v.Get(name)
	if raw == "" {
		return def, nil
	}
	n, e := strconv.Atoi(raw)
	if e != nil || n < min || n > max {
		return 0, invalid(name, say("Use a whole number from ", "Bruk et helt tall fra ")+strconv.Itoa(min)+say(" to ", " til ")+strconv.Itoa(max)+".")
	}
	return n, nil
}

// paged runs a list for the request through klar-go's Ctx.Page (page, pageSize from 1 to 100,
// 50 when absent, sort, dir), with Harbor's q, from, to and the list's own filters.
func (s *Server) paged(kc *klar.Ctx[*Member], l *List, search []string, scan func(*sql.Rows) (any, error)) (*Page, error) {
	v := kc.R.URL.Query()
	for _, name := range []string{"offset", "limit"} {
		if v.Get(name) != "" {
			return nil, invalid(name, say("This list pages with page and pageSize.", "Denne listen blar med page og pageSize."))
		}
	}
	if e := l.apply(v, v.Get("q")); e != nil {
		return nil, e
	}
	l.Search(v.Get("q"), search...)
	return kc.Page(l.toKlar(), scan)
}

// KLAR-GO GAP: Ctx.Page answers page and pageSize; it has no offset and limit, so the stock ledger's
// block is Harbor's own query. Its conditions are klar-go's (Ctx.Filter), and so could the sum be.
// scrolled runs a list as blocks: offset (from 0) and limit (1 to 200, 100 when absent).
func (s *Server) scrolled(kc *klar.Ctx[*Member], l *List, search []string, sumOf string, scan func(*sql.Rows) (any, error)) (Object, error) {
	v := kc.R.URL.Query()
	for _, name := range []string{"page", "pageSize"} {
		if v.Get(name) != "" {
			return nil, invalid(name, say("This list scrolls with ", "Denne listen ruller med ")+scrollParams.Offset+say(" and ", " og ")+scrollParams.Limit+".")
		}
	}
	offset, e := intParam(v, scrollParams.Offset, 0, 0, 100000000)
	if e != nil {
		return nil, e
	}
	limit, e := intParam(v, scrollParams.Limit, 100, 1, 200)
	if e != nil {
		return nil, e
	}
	if e = l.apply(v, v.Get("q")); e != nil {
		return nil, e
	}
	l.Search(v.Get("q"), search...)
	order, e := l.orderBy(v)
	if e != nil {
		return nil, e
	}
	// The conditions are klar-go's (Ctx.Filter); the block and the sum are Harbor's query.
	cond, args, e := kc.Filter(l.toKlar())
	if e != nil {
		return nil, e
	}
	if sumOf == "" {
		sumOf = "0"
	}
	tx, e := s.store.db.Begin()
	if e != nil {
		return nil, e
	}
	defer tx.Rollback()
	var total int
	var sum sql.NullInt64
	counted := l.From
	if l.Counted != "" {
		counted = l.Counted
	}
	if e = tx.QueryRow(`SELECT count(*), sum(`+sumOf+`) FROM `+counted+cond, args...).Scan(&total, &sum); e != nil {
		return nil, e
	}
	rows, e := tx.Query(`SELECT `+l.Columns+` FROM `+l.From+cond+` ORDER BY `+order+` LIMIT ? OFFSET ?`, append(args, limit, offset)...)
	if e != nil {
		return nil, e
	}
	items, e := scanAll(rows, scan)
	if e != nil {
		return nil, e
	}
	return Object{"items": items, "total": total, "offset": offset, "limit": limit, "sum": sum.Int64}, nil
}

// eachRow streams every row the list matches, in the request's order, at most max rows
// (klar-go's Ctx.All); it reports the total the list has (the rows are cut at max).
func (s *Server) eachRow(kc *klar.Ctx[*Member], l *List, search []string, max int, each func(*sql.Rows) error) (int, error) {
	v := kc.R.URL.Query()
	if e := l.apply(v, v.Get("q")); e != nil {
		return 0, e
	}
	l.Search(v.Get("q"), search...)
	return kc.All(l.toKlar(), max, each)
}

// ---- the typed lists -------------------------------------------------------------------------

// Row is one line of a record list: the projection columns of a record (migration 3), typed.
type Row struct {
	ID        string   `json:"id"`
	Kind      string   `json:"kind"`
	Number    string   `json:"number"`
	Title     string   `json:"title"`
	Status    string   `json:"status"`
	Revision  int      `json:"revision"`
	Date      string   `json:"date"`
	Amount    int64    `json:"amount"`
	Currency  string   `json:"currency"`
	Owner     string   `json:"owner"`
	Customer  string   `json:"customer"`
	Supplier  string   `json:"supplier"`
	Parent    string   `json:"parent"`
	Warehouse string   `json:"warehouse"`
	Product   string   `json:"product"`
	Category  string   `json:"category"`
	Flags     []string `json:"flags"`
	Updated   string   `json:"updated"`
}

const rowColumns = `id,kind,number,title,status,revision,date,amount,currency,coalesce((SELECT m.name FROM memberships m WHERE m.org=records.org AND m.actor=records.owner),records.owner),customer,supplier,parent,warehouse,product,category,flags,updated`

func scanRow(a Actor) func(*sql.Rows) (any, error) {
	return func(rows *sql.Rows) (any, error) {
		var r Row
		var flags string
		e := rows.Scan(&r.ID, &r.Kind, &r.Number, &r.Title, &r.Status, &r.Revision, &r.Date, &r.Amount, &r.Currency, &r.Owner, &r.Customer, &r.Supplier, &r.Parent, &r.Warehouse, &r.Product, &r.Category, &flags, &r.Updated)
		r.Flags = strings.Fields(flags)
		if r.Flags == nil {
			r.Flags = []string{}
		}
		if a.Role == "customer" {
			r.Supplier = "" // as `projected` does for a customer
		}
		r.Title = outsideTitle(a, r.Kind, r.Number, r.Title)
		return r, e
	}
}

// openStates are the kinds the `late` and `overdue` time filters know, with their SQL (section 3).
// A kind that is not here answers 422 for the filter.
func timeFilters(kind string) map[string]func(*List, []string) error {
	out := map[string]func(*List, []string) error{}
	switch kind {
	case "orders", "purchases", "shipments":
		out["late"] = switchFilter(lateSQL)
	case "invoices":
		out["overdue"] = switchFilter(overdueSQL)
	case "work-items", "returns":
		out["overdue"] = switchFilter(lateSQL)
	case "customers":
		out["overdue"] = switchFilter(overdueCustomer)
	case "quotations":
		out["expiring"] = switchFilter(func() (string, []any) { return expiringSQL(7) })
	}
	return out
}

var recordSorts = map[string]string{
	"number": "number", "title": "title", "date": "date", "amount": "amount_nok", "status": "status",
	"updated": "updated", "owner": "owner", "customer": "customer", "supplier": "supplier", "id": "id",
}

// recordList is the list of one kind: scope and organisation first, so neither can be forgotten.
func recordList(a Actor, kind string) *List {
	where, args := scopeSQL(a)
	l := &List{Columns: rowColumns, From: "records", Sorts: recordSorts, Sort: "title", Key: "id", Dates: "date",
		Filters: map[string]func(*List, []string) error{
			"status": equalsFilter("status"), "owner": equalsFilter("owner"), "customer": equalsFilter("customer"),
			"supplier": equalsFilter("supplier"), "warehouse": equalsFilter("warehouse"), "product": equalsFilter("product"),
			"category": equalsFilter("category"), "parent": equalsFilter("parent"), "currency": equalsFilter("currency"),
			"flag": flagFilter("flags"),
		}}
	if kind == "notifications" {
		l.Where("owner=?", a.ID)
	}
	if quickFilters[kind] != nil {
		l.Filters["quick"] = quickFilter(a, kind)
	}
	if kind == "orders" {
		l.Filters["reason"] = lateReasonFilter
		l.Filters["createdFrom"], l.Filters["createdTo"] = dayFilter(placedDay, ">="), dayFilter(placedDay, "<=")
	}
	if kind == "quotations" {
		l.Filters["lostReason"] = equalsFilter(lostReasonSQL)
		l.Filters["createdFrom"], l.Filters["createdTo"] = dayFilter("substr(created,1,10)", ">="), dayFilter("substr(created,1,10)", "<=")
	}
	if kind == "products" {
		l.Filters["branch"] = inBranch
		l.Filters["supplier"] = equalsFilter("json_extract(data,'$.preferredSupplier')")
	}
	if kind == "memberships" {
		l.Filters["role"] = equalsFilter("json_extract(data,'$.role')")
	}
	if kind == "incidents" {
		l.Filters["severity"] = equalsFilter("coalesce(json_extract(data,'$.severity'),'medium')")
	}
	if kind == "returns" {
		l.Filters["cause"] = equalsFilter("coalesce(json_extract(data,'$.cause'),'other')")
	}
	if kind == "invoices" {
		l.Filters["direction"] = directionFilter
		l.Filters["variance"] = switchFilter(func() (string, []any) { return "instr(flags,' var:')>0", nil })
	}
	for k, f := range timeFilters(kind) {
		l.Filters[k] = f
	}
	l.Where(where, args...)
	l.Where("kind=?", kind)
	return l
}

var recordSearch = []string{"title", "number", "id", "search"}

// listKinds is where a typed list route answers: a record kind with a read permission of its area.
func (s *Server) typedList(kc *klar.Ctx[*Member], a Actor, kind string) (any, error) {
	search := recordSearch
	if kind == "memberships" {
		search = append([]string{"json_extract(data,'$.email')"}, search...)
	}
	l := recordList(a, kind)
	if kind == "counts" {
		if e := s.scopeWarehouses(l, a, "warehouse"); e != nil {
			return nil, e
		}
	}
	page, e := s.paged(kc, l, search, scanRow(a))
	if e != nil {
		return nil, e
	}
	if kind == "customers" {
		if page.Items, e = customerRows(s.store.db, a.Org, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "memberships" {
		if page.Items, e = personRows(s.store.db, a.Org, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "orders" {
		if page.Items, e = orderRows(s.store.db, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "invoices" {
		if page.Items, e = invoiceRows(s.store.db, a, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "quotations" {
		if page.Items, e = quotationRows(s.store.db, a, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "products" && a.Role != "customer" && a.Role != "supplier" {
		if page.Items, e = productRows(s.store.db, a, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "suppliers" && a.Role != "supplier" {
		if page.Items, e = supplierRows(s.store.db, a, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "requests" {
		if page.Items, e = requestRows(s.store.db, a, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "returns" {
		if page.Items, e = returnRows(s.store.db, a, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "shipments" {
		if page.Items, e = shipmentRows(s.store.db, a, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "counts" {
		if page.Items, e = countRows(s.store.db, a, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "incidents" {
		if page.Items, e = incidentRows(s.store.db, a, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "rfqs" {
		if page.Items, e = rfqRows(s.store.db, a, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "purchases" {
		if page.Items, e = purchaseRows(s.store.db, a, page.Items); e != nil {
			return nil, e
		}
	}
	var create *Action
	if action, ok := createAction(kind); ok && contains(action.Roles, a.Role) {
		s.fillFields(a, Record{Org: a.Org, Kind: kind, Data: Object{}}, &action)
		action = toCustomer(a, kind, action).inLanguage(s.languageOf(kc.R, a))
		create = &action
	}
	return Object{"items": page.Items, "total": page.Total, "page": page.Page, "pageSize": page.PageSize, "snapshot": now(), "create": create}, nil
}
