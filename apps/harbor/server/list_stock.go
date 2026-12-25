package main

import (
	"database/sql"
	"net/http"
	"net/url"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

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
	Value          int64  `json:"value"` // 0 for a role without margin.read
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
			"held": switchFilter(func() (string, []any) { return "s.held>0", nil }),
			"below": switchFilter(func() (string, []any) {
				return `(o.point IS NOT NULL AND s.on_hand-s.held-s.reserved < o.point)`, nil
			}),
		}}
	l.Where("s.org=?", a.Org)
	return l
}

func scanLevel(a Actor) func(*sql.Rows) (any, error) {
	return func(rows *sql.Rows) (any, error) { return readLevel(rows, can(a, "margin.read")) }
}

func readLevel(rows *sql.Rows, priced bool) (any, error) {
	var r stockLevelRow
	var below int
	e := rows.Scan(&r.Product, &r.Number, &r.Title, &r.Category, &r.Warehouse, &r.OnHand, &r.Held, &r.Reserved, &r.Incoming, &r.Available, &r.Value, &r.Point, &below, &r.WarehouseTitle)
	r.Below = below != 0
	if !priced {
		r.Value = 0
	}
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
	UnitCost       int64  `json:"unitCost"` // 0 for a role without margin.read
	Reason         string `json:"reason"`
	Actor          string `json:"actor"`
	ActorName      string `json:"actorName"`
	WarehouseTitle string `json:"warehouseTitle"`
	BatchNumber    string `json:"batchNumber"`
}

func movementsList(a Actor) *List {
	l := &List{
		Columns: `m.id,m.at,m.batch,m.product,coalesce(p.number,''),coalesce(p.title,''),m.warehouse,m.record,m.kind,m.quantity,m.unit_cost,m.reason,m.actor,coalesce(a.name,m.actor),coalesce(w.title,m.warehouse),coalesce(nullif(b.number,''),m.batch)`,
		From:    `movements m LEFT JOIN records b ON b.id=m.batch LEFT JOIN records p ON p.id=m.product LEFT JOIN records w ON w.id=m.warehouse LEFT JOIN memberships a ON a.org=m.org AND a.actor=m.actor`,
		Counted: `movements m`,
		Find: func(l *List, pattern string) {
			// The products first, so the ledger is read without its joins.
			l.Counted = `movements m NOT INDEXED` // every row is read: in order, not one by one through an index
			l.Where(`(m.product IN (SELECT f.id FROM records f WHERE f.org=? AND f.kind='products' AND (f.title LIKE ? ESCAPE '\' OR f.number LIKE ? ESCAPE '\')) OR m.reason LIKE ? ESCAPE '\' OR m.record LIKE ? ESCAPE '\' OR m.batch LIKE ? ESCAPE '\')`, a.Org, pattern, pattern, pattern, pattern, pattern)
		},
		Sorts: map[string]string{"at": "m.at", "quantity": "m.quantity", "kind": "m.kind", "title": "p.title", "warehouse": "m.warehouse", "id": "m.id"},
		Sort:  "at", Desc: true, Key: "m.id", Dates: "substr(m.at,1,10)",
		Filters: map[string]func(*List, []string) error{
			"product": equalsFilter("m.product"), "warehouse": equalsFilter("m.warehouse"), "kind": equalsFilter("m.kind"),
			"batch": equalsFilter("m.batch"), "record": equalsFilter("m.record"),
		}}
	l.Where("m.org=?", a.Org)
	return l
}

func scanMovement(a Actor) func(*sql.Rows) (any, error) {
	return func(rows *sql.Rows) (any, error) { return ledgerRow(rows, can(a, "margin.read")) }
}

func ledgerRow(rows *sql.Rows, priced bool) (any, error) {
	var r movementRow
	e := rows.Scan(&r.ID, &r.At, &r.Batch, &r.Product, &r.Number, &r.Title, &r.Warehouse, &r.Record, &r.Kind, &r.Quantity, &r.UnitCost, &r.Reason, &r.Actor, &r.ActorName, &r.WarehouseTitle, &r.BatchNumber)
	r.Reason, r.ActorName = movementText(r.Reason), movedBy(r.ActorName)
	if !priced {
		r.UnitCost = 0
	}
	return r, e
}

// movedBy is who made a movement: a person, or the system for the opening stock and the timed work.
func movedBy(name string) string {
	if name == "seed" || name == "system" {
		return say("The system", "Systemet")
	}
	return name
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
	// ActionLabel is the action as the catalogue names it for the reader; an action that is not in
	// the catalogue (an import, a step of the seed) keeps its own word.
	ActionLabel string `json:"actionLabel"`
}

func scanAuditRow(rows *sql.Rows) (any, error) {
	var r auditRow
	e := rows.Scan(&r.ID, &r.At, &r.Actor, &r.ActorName, &r.Action, &r.Kind, &r.Number, &r.Record, &r.Revision, &r.Summary, &r.Origin)
	r.Summary = summaryText(r.Action, r.Summary)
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
	page, e := s.paged(kc, l, levelSearch, scanLevel(a))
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
	if e != nil {
		return nil, e
	}
	page.Items = labelled(page.Items, s.languageOf(kc.R, a))
	return answer(page, e)
}

// movements is the scrolling list (the stock ledger): blocks as offset and limit, and the sum of
// the quantities it matches.
func (s *Server) movements(kc *klar.Ctx[*Member], a Actor) (any, error) {
	l := movementsList(a)
	e := s.scopeWarehouses(l, a, "m.warehouse")
	var block Object
	if e == nil {
		block, e = s.scrolled(kc, l, movementSearch, "m.quantity", scanMovement(a))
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
// `delivered=true` keeps the orders with something delivered, the only ones goods can come back from.
func (s *Server) lookup(r *http.Request, a Actor, kind string) (any, error) {
	v := r.URL.Query()
	for name := range v {
		if name != "q" && name != "ids" && !(name == "delivered" && kind == "orders" && v.Get(name) == "true") {
			return nil, invalid(name, say("Unsupported query parameter.", "Parameteren i adressen støttes ikke."))
		}
	}
	if kind == colleagues {
		people, e := colleagueOptions(s.store.db, a, v.Get("q"))
		return Object{"items": people}, e
	}
	l := &List{Columns: `id,number,title,status`, From: "records", Sorts: map[string]string{"title": "title"}, Sort: "title", Key: "id"}
	where, args, e := lookupScope(s.store.db, a, kind)
	if e != nil {
		return nil, e
	}
	l.Where(where, args...)
	if v.Has("delivered") {
		l.Where("(status='fulfilled' OR EXISTS (SELECT 1 FROM records AS s WHERE s.org=records.org AND s.kind='shipments' AND s.parent=records.id AND s.status='delivered'))")
	}
	limit := 25
	if raw := v.Get("ids"); raw != "" {
		ids := splitValues(raw)
		if len(ids) > 200 {
			return nil, invalid("ids", say("At most 200 ids.", "Høyst 200 id-er."))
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
	items, e := scanAll(rows, lookupLabel)
	if e != nil {
		return nil, e
	}
	return Object{"items": items}, nil
}
