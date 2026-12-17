package main

import (
	"database/sql"
	"net/http"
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
	Sorts    map[string]string // sort key -> SQL expression, written by the programmer
	Sort     string            // the key used when the request names none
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
			return fail(422, "validation", "Use true or false.")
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
			return invalid(name, "Unsupported query parameter.")
		}
		var list []string
		for _, one := range values {
			list = append(list, splitValues(one)...)
		}
		if e := f(l, list); e != nil {
			return invalid(name, "Unsupported filter value.")
		}
	}
	for _, name := range []string{"from", "to"} {
		if raw := v.Get(name); raw != "" {
			if _, e := time.Parse("2006-01-02", raw); e != nil {
				return invalid(name, "Use a date as YYYY-MM-DD.")
			}
			if l.Dates == "" {
				return invalid(name, "This list has no date to filter on.")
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
		return "", invalid("sort", "Unsupported sort field.")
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
		return "", invalid("dir", "Use asc or desc.")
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
		return 0, invalid(name, "Use a whole number from "+strconv.Itoa(min)+" to "+strconv.Itoa(max)+".")
	}
	return n, nil
}

// paged runs a list for the request through klar-go's Ctx.Page (page, pageSize from 1 to 100,
// 50 when absent, sort, dir), with Harbor's q, from, to and the list's own filters.
func (s *Server) paged(kc *klar.Ctx[*Member], l *List, search []string, scan func(*sql.Rows) (any, error)) (*Page, error) {
	v := kc.R.URL.Query()
	for _, name := range []string{"offset", "limit"} {
		if v.Get(name) != "" {
			return nil, invalid(name, "This list pages with page and pageSize.")
		}
	}
	if e := l.apply(v, v.Get("q")); e != nil {
		return nil, e
	}
	l.Search(v.Get("q"), search...)
	return kc.Page(l.toKlar(), scan)
}

// KLAR-GO GAP: klar.List pages only; a scrolling block (offset, limit) with the sum of a column
// over the rows it matches is Harbor's own query below.
// scrolled runs a list as blocks: offset (from 0) and limit (1 to 200, 100 when absent).
func (s *Server) scrolled(kc *klar.Ctx[*Member], l *List, search []string, sumOf string, scan func(*sql.Rows) (any, error)) (Object, error) {
	v := kc.R.URL.Query()
	for _, name := range []string{"page", "pageSize"} {
		if v.Get(name) != "" {
			return nil, invalid(name, "This list scrolls with "+scrollParams.Offset+" and "+scrollParams.Limit+".")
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
	if e = tx.QueryRow(`SELECT count(*), sum(`+sumOf+`) FROM `+l.From+cond, args...).Scan(&total, &sum); e != nil {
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

const rowColumns = `id,kind,number,title,status,revision,date,amount,currency,owner,customer,supplier,parent,warehouse,product,category,flags,updated`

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
	if kind == "orders" {
		l.Filters["quick"] = orderQuick
	}
	if kind == "quotations" {
		l.Filters["quick"] = quotationQuick(a)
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
	page, e := s.paged(kc, recordList(a, kind), recordSearch, scanRow(a))
	if e != nil {
		return nil, e
	}
	if kind == "customers" {
		if page.Items, e = customerRows(s.store.db, a.Org, page.Items); e != nil {
			return nil, e
		}
	}
	if kind == "quotations" {
		if page.Items, e = quotationRows(s.store.db, a, page.Items); e != nil {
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
		create = &action
	}
	return Object{"items": page.Items, "total": page.Total, "page": page.Page, "pageSize": page.PageSize, "snapshot": now(), "create": create}, nil
}

// ---- stock levels, batches, movements, audit --------------------------------------------------

type stockLevelRow struct {
	Product        string `json:"product"`
	Number         string `json:"number"`
	Title          string `json:"title"`
	Category       string `json:"category"`
	Warehouse      string `json:"warehouse"`
	OnHand         int64  `json:"onHand"`
	Held           int64  `json:"held"`
	Reserved       int64  `json:"reserved"`
	Incoming       int64  `json:"incoming"`
	Available      int64  `json:"available"`
	Value          int64  `json:"value"`
	Point          int64  `json:"reorderPoint"`
	Below          bool   `json:"belowReorder"`
	WarehouseTitle string `json:"warehouseTitle"`
}

func levelsList(a Actor) *List {
	l := &List{
		Columns: `s.product,p.number,p.title,p.category,s.warehouse,s.on_hand,s.held,s.reserved,s.incoming,s.on_hand-s.held-s.reserved,s.value,coalesce(o.point,0),coalesce(o.point IS NOT NULL AND s.on_hand-s.held-s.reserved < o.point,0),coalesce(w.title,s.warehouse)`,
		From:    `stock_levels s JOIN records p ON p.id=s.product LEFT JOIN reorder o ON o.org=s.org AND o.product=s.product AND o.warehouse=s.warehouse LEFT JOIN records w ON w.id=s.warehouse`,
		Sorts: map[string]string{"title": "p.title", "number": "p.number", "warehouse": "s.warehouse", "onHand": "s.on_hand", "available": "s.on_hand-s.held-s.reserved",
			"incoming": "s.incoming", "value": "s.value", "category": "p.category"},
		Sort: "title", Key: "s.product, s.warehouse",
		Filters: map[string]func(*List, []string) error{
			"warehouse": equalsFilter("s.warehouse"), "product": equalsFilter("s.product"), "category": equalsFilter("p.category"),
			"below": switchFilter(func() (string, []any) {
				return `(o.point IS NOT NULL AND s.on_hand-s.held-s.reserved < o.point)`, nil
			}),
		}}
	l.Where("s.org=?", a.Org)
	return l
}

func scanLevel(rows *sql.Rows) (any, error) {
	var r stockLevelRow
	var below int
	e := rows.Scan(&r.Product, &r.Number, &r.Title, &r.Category, &r.Warehouse, &r.OnHand, &r.Held, &r.Reserved, &r.Incoming, &r.Available, &r.Value, &r.Point, &below, &r.WarehouseTitle)
	r.Below = below != 0
	return r, e
}

type batchRow struct {
	Row
	OnHand int64 `json:"onHand"`
}

func batchesList(a Actor) *List {
	l := recordList(a, "stock")
	l.Columns = rowColumns + `,(SELECT coalesce(sum(m.quantity),0) FROM movements m WHERE m.org=records.org AND m.batch=records.id)`
	return l
}

func scanBatch(a Actor) func(*sql.Rows) (any, error) {
	return func(rows *sql.Rows) (any, error) {
		var r batchRow
		var flags string
		e := rows.Scan(&r.ID, &r.Kind, &r.Number, &r.Title, &r.Status, &r.Revision, &r.Date, &r.Amount, &r.Currency, &r.Owner, &r.Customer, &r.Supplier, &r.Parent, &r.Warehouse, &r.Product, &r.Category, &flags, &r.Updated, &r.OnHand)
		r.Flags = strings.Fields(flags)
		if r.Flags == nil {
			r.Flags = []string{}
		}
		return r, e
	}
}

type movementRow struct {
	ID             int64  `json:"id"`
	At             string `json:"at"`
	Batch          string `json:"batch"`
	Product        string `json:"product"`
	Number         string `json:"number"`
	Title          string `json:"title"`
	Warehouse      string `json:"warehouse"`
	Record         string `json:"record"`
	Kind           string `json:"kind"`
	Quantity       int64  `json:"quantity"`
	UnitCost       int64  `json:"unitCost"`
	Reason         string `json:"reason"`
	Actor          string `json:"actor"`
	WarehouseTitle string `json:"warehouseTitle"`
}

func movementsList(a Actor) *List {
	l := &List{
		Columns: `m.id,m.at,m.batch,m.product,coalesce(p.number,''),coalesce(p.title,''),m.warehouse,m.record,m.kind,m.quantity,m.unit_cost,m.reason,m.actor,coalesce(w.title,m.warehouse)`,
		From:    `movements m LEFT JOIN records p ON p.id=m.product LEFT JOIN records w ON w.id=m.warehouse`,
		Sorts:   map[string]string{"at": "m.at", "quantity": "m.quantity", "kind": "m.kind", "title": "p.title", "warehouse": "m.warehouse", "id": "m.id"},
		Sort:    "at", Desc: true, Key: "m.id", Dates: "substr(m.at,1,10)",
		Filters: map[string]func(*List, []string) error{
			"product": equalsFilter("m.product"), "warehouse": equalsFilter("m.warehouse"), "kind": equalsFilter("m.kind"),
			"batch": equalsFilter("m.batch"), "record": equalsFilter("m.record"),
		}}
	l.Where("m.org=?", a.Org)
	return l
}

func scanMovement(rows *sql.Rows) (any, error) {
	var r movementRow
	e := rows.Scan(&r.ID, &r.At, &r.Batch, &r.Product, &r.Number, &r.Title, &r.Warehouse, &r.Record, &r.Kind, &r.Quantity, &r.UnitCost, &r.Reason, &r.Actor, &r.WarehouseTitle)
	return r, e
}

func auditList(a Actor) *List {
	number, origin := `json_extract(k.detail,'$.number')`, `json_extract(k.detail,'$.origin')`
	l := &List{
		Columns: `k.id,k.at,` + auditActor + `,k.user_name,k.action,k.entity,` + number + `,k.entity_id,json_extract(k.detail,'$.revision'),k.summary,` + origin,
		From:    auditFrom,
		Sorts:   map[string]string{"at": "k.at", "actor": "k.user_name", "action": "k.action", "kind": "k.entity", "number": number, "id": "k.id"},
		Sort:    "at", Desc: true, Key: "k.id", Dates: "substr(k.at,1,10)",
		Filters: map[string]func(*List, []string) error{
			"actor": equalsFilter(auditActor), "action": equalsFilter("k.action"), "kind": equalsFilter("k.entity"), "record": equalsFilter("k.entity_id"), "origin": equalsFilter(origin),
		}}
	l.Where(auditOwn)
	l.Where(auditOrg+"=?", a.Org)
	return l
}

// auditRow is one row of the audit list, and what writeAudit stores.
type auditRow struct {
	Org       string `json:"-"`
	Command   string `json:"-"`
	ID        int64  `json:"id"`
	At        string `json:"at"`
	Actor     string `json:"actor"`
	ActorName string `json:"actorName"`
	Action    string `json:"action"`
	Kind      string `json:"kind"`
	Number    string `json:"number"`
	Record    string `json:"record"`
	Revision  int    `json:"revision"`
	Summary   string `json:"summary"`
	Origin    string `json:"origin"`
}

func scanAuditRow(rows *sql.Rows) (any, error) {
	var r auditRow
	e := rows.Scan(&r.ID, &r.At, &r.Actor, &r.ActorName, &r.Action, &r.Kind, &r.Number, &r.Record, &r.Revision, &r.Summary, &r.Origin)
	return r, e
}

var (
	levelSearch    = []string{"p.title", "p.number", "s.warehouse"}
	movementSearch = []string{"p.title", "p.number", "m.reason", "m.record", "m.batch"}
	auditSearch    = []string{"k.summary", "json_extract(k.detail,'$.number')", "k.user_name", "k.entity_id"}
)

func (s *Server) levels(kc *klar.Ctx[*Member], a Actor) (any, error) {
	l := levelsList(a)
	if e := s.scopeWarehouses(l, a, "s.warehouse"); e != nil {
		return nil, e
	}
	page, e := s.paged(kc, l, levelSearch, scanLevel)
	return answer(page, e)
}

func (s *Server) batches(kc *klar.Ctx[*Member], a Actor) (any, error) {
	l := batchesList(a)
	if e := s.scopeWarehouses(l, a, "warehouse"); e != nil {
		return nil, e
	}
	page, e := s.paged(kc, l, recordSearch, scanBatch(a))
	return answer(page, e)
}

func (s *Server) auditPage(kc *klar.Ctx[*Member], a Actor) (any, error) {
	page, e := s.paged(kc, auditList(a), auditSearch, scanAuditRow)
	return answer(page, e)
}

// movements is the scrolling list (the stock ledger): blocks as offset and limit, and the sum of
// the quantities it matches.
func (s *Server) movements(kc *klar.Ctx[*Member], a Actor) (any, error) {
	l := movementsList(a)
	e := s.scopeWarehouses(l, a, "m.warehouse")
	var block Object
	if e == nil {
		block, e = s.scrolled(kc, l, movementSearch, "m.quantity", scanMovement)
	}
	if e != nil {
		return nil, e
	}
	return block, nil
}

func answer(page *Page, e error) (any, error) {
	if e != nil {
		return nil, e
	}
	return page, nil
}

// ---- lookup -----------------------------------------------------------------------------------

// LookupOption is one choice of a lookup control.
type LookupOption struct {
	ID          string `json:"id"`
	Label       string `json:"label"`
	Description string `json:"description"`
}

// lookup answers `P/lookup/{kind}?q=&ids=`: up to 25 options, or the labels of the ids named.
func (s *Server) lookup(r *http.Request, a Actor, kind string) (any, error) {
	v := r.URL.Query()
	for name := range v {
		if name != "q" && name != "ids" {
			return nil, invalid(name, "Unsupported query parameter.")
		}
	}
	l := &List{Columns: `id,number,title,status`, From: "records", Sorts: map[string]string{"title": "title"}, Sort: "title", Key: "id"}
	where, args := scopeSQL(a)
	l.Where(where, args...)
	l.Where("kind=?", kind)
	limit := 25
	if raw := v.Get("ids"); raw != "" {
		ids := splitValues(raw)
		if len(ids) > 200 {
			return nil, invalid("ids", "At most 200 ids.")
		}
		l.In("id", ids)
		limit = 200
	} else {
		l.Search(v.Get("q"), recordSearch...)
	}
	order, _ := l.orderBy(url.Values{})
	rows, e := l.query(s.store.db, order, limit, 0)
	if e != nil {
		return nil, e
	}
	items, e := scanAll(rows, func(rows *sql.Rows) (any, error) {
		var o LookupOption
		var number, title, status string
		e := rows.Scan(&o.ID, &number, &title, &status)
		o.Label = title
		if number != "" && !strings.Contains(title, number) {
			o.Label = number + " " + title
		}
		o.Description = status
		return o, e
	})
	if e != nil {
		return nil, e
	}
	return Object{"items": items}, nil
}
