package main

import (
	"context"
	"database/sql"
	"fmt"
	"math/rand/v2"
	"sort"
	"time"
)

// The seed (SPEC section 3, "Seed"). seedDemo writes a company with a history directly in its
// final states, in one transaction: no command goes through `execute`, no `versions` row is
// written, and one password hash serves every person with the same password. Everything is a
// function of (today, size, organisation): the generator draws from one PCG stream per organisation.

var personas = []Actor{
	{ID: "morgan", Name: "Morgan", Role: "sales"}, {ID: "noor", Name: "Noor", Role: "commercial"},
	{ID: "lin", Name: "Lin", Role: "procurement"}, {ID: "sam", Name: "Sam", Role: "warehouse"},
	{ID: "ingrid", Name: "Ingrid", Role: "warehouse"},
	{ID: "alex", Name: "Alex", Role: "planner"}, {ID: "jamie", Name: "Jamie", Role: "quality"},
	{ID: "priya", Name: "Priya", Role: "finance"}, {ID: "taylor", Name: "Taylor", Role: "manager"},
	{ID: "riley", Name: "Riley", Role: "customer", Scope: "customer-beacon"},
	{ID: "casey", Name: "Casey", Role: "supplier", Scope: "supplier-north"},
	{ID: "ellis", Name: "Ellis", Role: "auditor"}, {ID: "drew", Name: "Drew", Role: "admin"},
}

var personaTitles = map[string]string{"morgan": "Sales coordinator", "noor": "Account manager", "lin": "Procurement specialist", "sam": "Warehouse operator", "ingrid": "Warehouse operator, Bergen", "alex": "Operations planner", "jamie": "Quality reviewer", "priya": "Finance reviewer", "taylor": "Team manager", "riley": "Customer contact", "casey": "Supplier contact", "ellis": "Auditor", "drew": "Organization administrator", "kai": "Sales coordinator"}

// personaWarehouses is the warehouse scope of a person (local ids; empty means all).
var personaWarehouses = map[string][]string{"sam": {"warehouse-0", "warehouse-3"}, "ingrid": {"warehouse-1"}}

// demoEmail is the sign-in address of a seeded person. Cove Equipment's people use cove.example.
func demoEmail(org string, a Actor) string {
	if org == "cove" {
		return a.ID + "@cove.example"
	}
	switch a.ID {
	case "riley":
		return "riley@beaconoffices.example"
	case "casey":
		return "casey@suppliernorth.example"
	}
	return a.ID + "@harborsupply.example"
}

// demoPassword follows COMMON 1.5: harbor-<role>-1 (Ingrid: harbor-warehouse-2). Cove Equipment has
// one demo user, its administrator; the other Cove members cannot sign in (empty hash).
func demoPassword(org string, a Actor) string {
	if org == "cove" {
		if a.Role == "admin" {
			return "harbor-admin-2"
		}
		return ""
	}
	if a.ID == "ingrid" {
		return "harbor-warehouse-2"
	}
	return "harbor-" + a.Role + "-1"
}

// seedSize holds the row counts of one size (SPEC section 3, "Seed"). Cove Equipment always uses
// the small one.
type seedSize struct {
	Name                                                     string
	Products, Customers, Suppliers, Orders, Quotations       int
	Requests, Purchases, WorkItems, Projects, Bookings       int
	Documents, Returns, Credits, Incidents, Rfqs, Draftorder int
	// Transfers between warehouses, count adjustments over the 24 months, every how many products
	// also has opening stock in a second warehouse, the most lines of a sold order and of a purchase,
	// and the most audit rows of the last 90 days.
	Transfers, Adjustments, SpareEvery, SaleLines, PurchaseLines, AuditCap int
}

var smallSeed = seedSize{"small", 120, 40, 12, 150, 60, 40, 45, 60, 12, 40, 20, 10, 6, 12, 6, 18, 6, 12, 20, 3, 4, 600}
var fullSeed = seedSize{"full", 3000, 1200, 90, 10500, 1500, 1000, 2400, 1800, 350, 1200, 120, 250, 180, 120, 300, 400, 1200, 10000, 1, 6, 6, 30000}

// scaledDeliveries is the planned deliveries per working day of this week: 35 in the full seed, a
// twelfth of that (at least one) in the small one.
func (z seedSize) scaledDeliveries() int {
	if z.Name == "full" {
		return 35
	}
	return max(1, 35/12)
}

func parseSeedSize(name string) (seedSize, error) {
	switch name {
	case "", "small":
		return smallSeed, nil
	case "full":
		return fullSeed, nil
	}
	return smallSeed, fmt.Errorf("--seed-size %q is not small or full", name)
}

// seed is the wrapper the tests and an ordinary start call: the small seed dated by the clock.
func (s *Store) seed() error { return seedDemo(s, clock(), smallSeed) }

type gProduct struct {
	id, title, sku, supplier string
	home                     int
	price, cost, vat         int64
	discontinued, sellable   bool
	leaf                     categoryLeaf
}

type gCustomer struct {
	id, name, list string
	sites, terms   int
	eur, exempt    bool
	manager        string
}

type gSupplier struct {
	id, name string
	eur      bool
	lead     int
}

type gBatch struct {
	id, product, warehouse string
	remaining, unitCost    int64
	date                   string
}

type gen struct {
	tx           DB
	sqlTx        *sql.Tx
	stmts        map[string]*sql.Stmt
	titles       map[string]string // record id -> title, for the search text of the records naming it
	rates        map[string]int64  // "EUR 2026-03" -> rate, once the rates are written
	ratesWritten bool
	pools        map[int][]gProduct
	org          string
	oi           int
	size         seedSize
	today        time.Time
	stamp        string
	rng          *rand.Rand
	err          error
	counters     map[string]int
	products     []gProduct
	customers    []gCustomer
	suppliers    []gSupplier
	whs          []string
	batches      map[string][]*gBatch // product -> batches, oldest first
	spare        map[string][]*gBatch // product -> buffer batches outside its home warehouse
	events       []auditEvent
	// The lean documents of shipments (lean.go): the dispatch movements of each shipment with
	// their moment, and the lines of a shipment that carries every line of its order.
	shipMoves map[string][]Object
	shipAt    map[string]string
	shipLines map[string][]Object
	sold      []soldOrder
}

type auditEvent struct {
	at, actor, action, record, kind, number, summary, from, to string
	revision                                                   int
}

func (g *gen) id(local string) string { return g.org + "-" + local }

func (g *gen) fail(e error) {
	if g.err == nil && e != nil {
		g.err = e
	}
}

func (g *gen) intn(n int) int {
	if n <= 1 {
		return 0
	}
	return g.rng.IntN(n)
}

func (g *gen) between(lo, hi int) int  { return lo + g.intn(hi-lo+1) }
func (g *gen) chance(percent int) bool { return g.intn(100) < percent }

// number gives the next display number of a kind: prefix and a counter that starts at start.
func (g *gen) number(prefix string, start int) string {
	g.counters[prefix]++
	return fmt.Sprintf("%s%d", prefix, start+g.counters[prefix]-1)
}

// date is today plus n calendar days; wd is today plus n working days.
func (g *gen) date(n int) string { return g.today.AddDate(0, 0, n).Format("2006-01-02") }
func (g *gen) wd(n int) string   { return workday(g.today, n).Format("2006-01-02") }

func (g *gen) at(day string, hour, minute int) string {
	t, _ := time.Parse("2006-01-02", day)
	return t.Add(time.Duration(hour)*time.Hour + time.Duration(minute)*time.Minute).Format(time.RFC3339)
}

func (g *gen) put(local, kind, title, status, parent, customer, supplier string, data Object) {
	if g.err != nil {
		return
	}
	r := Record{ID: g.id(local), Org: g.org, Kind: kind, Title: title, Status: status, Parent: parent, Customer: customer, Supplier: supplier, CreatedBy: "seed", Data: data}
	g.fail(g.seedRecord(&r))
}

// prepared gives the transaction's prepared statement of a query, preparing it once.
func (g *gen) prepared(query string) (*sql.Stmt, error) {
	if s, ok := g.stmts[query]; ok {
		return s, nil
	}
	s, e := g.sqlTx.Prepare(query)
	if e != nil {
		return nil, e
	}
	g.stmts[query] = s
	return s, nil
}

func (g *gen) exec(query string, args ...any) {
	if g.err != nil {
		return
	}
	s, e := g.prepared(query)
	if e == nil {
		_, e = s.Exec(args...)
	}
	g.fail(e)
}

const seedRecordInsert = `INSERT INTO records(` + recordColumns + `,` + projectedColumnNames + `) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`

// seedRecord inserts a record in revision 1 without a `versions` row (the seed writes none),
// projected like insertRecord in the same statement: projectedValues with the party titles and
// rates the generator already knows, and the line tables through prepared statements.
func (g *gen) seedRecord(r *Record) error {
	r.Revision = 1
	r.Updated = g.stamp
	if r.Data == nil {
		r.Data = Object{}
	}
	number, e := recordNumber(g.tx, r, "")
	if e != nil {
		return e
	}
	party := g.titles[partyID(r)]
	projection := projectedValues(r, number, r.Updated, party, g.nok)
	var orderRows, purchaseRows [][]any
	switch r.Kind {
	case "orders":
		orderRows = orderLineValues(*r, map[string]int64{})
	case "purchases":
		purchaseRows = purchaseLineValues(*r)
	}
	data := g.leanDocument(*r, projection, orderRows, purchaseRows)
	values := append([]any{r.ID, r.Org, r.Kind, r.Title, r.Status, r.Revision, r.Customer, r.Supplier, r.Parent, r.CreatedBy, r.Updated, data}, projection...)
	g.exec(seedRecordInsert, values...)
	if g.err != nil {
		return fmt.Errorf("%s: %w", r.ID, g.err)
	}
	g.titles[r.ID] = r.Title
	switch r.Kind {
	case "orders":
		for _, v := range orderRows {
			g.exec(orderLineInsert, v...)
		}
	case "purchases":
		for _, v := range purchaseRows {
			g.exec(purchaseLineInsert, v...)
		}
	case "bookings":
		if v := bookingSlotValues(*r); v != nil {
			g.exec(bookingSlotInsert, v...)
		}
	}
	return g.err
}

// nok converts an amount like toNOK, remembering each month's rate once the rates are written.
func (g *gen) nok(currency, month string, amount int64) int64 {
	if currency == "" || currency == "NOK" {
		return amount
	}
	key := currency + " " + month
	ppm, ok := g.rates[key]
	if !ok {
		ppm = rateOf(g.tx, g.org, currency, month)
		if g.ratesWritten {
			g.rates[key] = ppm
		}
	}
	return convertPPM(amount, ppm)
}

// seedDemo fills an empty database. A database that already has an organisation is left alone.
func seedDemo(s *Store, today time.Time, size seedSize) error {
	var count int
	if err := s.db.QueryRow(`SELECT count(*) FROM organizations`).Scan(&count); err != nil {
		return err
	}
	if count != 0 {
		return nil
	}
	today = time.Date(today.Year(), today.Month(), today.Day(), 0, 0, 0, 0, time.UTC)
	ctx := context.Background()
	conn, e := s.db.Conn(ctx)
	if e != nil {
		return e
	}
	defer conn.Close()
	// The seed is one large transaction: a page cache that holds the whole file keeps SQLite from
	// spilling dirty pages to the log while the indexes grow. The connection gets the default back.
	// Helper threads let SQLite sort the index builds in parallel.
	if _, e = conn.ExecContext(ctx, `PRAGMA cache_size=-200000`); e != nil {
		return e
	}
	if _, e = conn.ExecContext(ctx, `PRAGMA threads=4`); e != nil {
		return e
	}
	defer conn.ExecContext(ctx, `PRAGMA threads=0`)
	defer conn.ExecContext(ctx, `PRAGMA cache_size=-2000`)
	// The full seed is written into 16 KB pages (rows of 600-900 bytes leave a third of a row free at
	// the end of every 4 KB page) and without the log, which would write each of its 80 MB twice. Both
	// are set on the still empty file: VACUUM applies the page size, and only outside WAL.
	if size.Name == "full" {
		for _, statement := range []string{`PRAGMA journal_mode=DELETE`, `PRAGMA page_size=16384`, `VACUUM`} {
			if _, e = conn.ExecContext(ctx, statement); e != nil {
				return e
			}
		}
		defer conn.ExecContext(ctx, `PRAGMA journal_mode=WAL`)
	}
	tx, e := conn.BeginTx(ctx, nil)
	if e != nil {
		return e
	}
	defer tx.Rollback()
	if _, e = tx.Exec(`INSERT OR REPLACE INTO meta VALUES('fixture','harbor-seed-v2'),('seed_size',?),('seed_date',?)`, size.Name, today.Format("2006-01-02")); e != nil {
		return e
	}
	// The database is empty, so the secondary (non-unique) indexes are dropped inside the
	// transaction and built again from their own definitions before it commits: one sorted build
	// per index is several times faster than maintaining eleven indexes on every insert, and its
	// pages are full. Nothing outside the transaction ever sees the database without them.
	indexes, e := secondaryIndexes(tx)
	if e != nil {
		return e
	}
	for name := range indexes {
		if _, e = tx.Exec(`DROP INDEX ` + name); e != nil {
			return e
		}
	}
	hashes := map[string]string{} // one hash per distinct password, never one per person
	seedPhases = nil
	stmts := map[string]*sql.Stmt{}
	defer func() {
		for _, s := range stmts {
			s.Close()
		}
	}()
	for oi, org := range []string{"harbor", "cove"} {
		g := &gen{tx: tx, sqlTx: tx, stmts: stmts, titles: map[string]string{}, rates: map[string]int64{}, pools: map[int][]gProduct{},
			org: org, oi: oi, size: size, today: today, stamp: today.AddDate(0, 0, -1).Format("2006-01-02") + "T16:00:00Z", // never later than the clock
			rng: rand.New(rand.NewPCG(20260101, 7+uint64(oi))), counters: map[string]int{}, batches: map[string][]*gBatch{},
			shipMoves: map[string][]Object{}, shipAt: map[string]string{}, shipLines: map[string][]Object{}}
		if org == "cove" {
			g.size = smallSeed
		}
		if e = g.run(hashes); e != nil {
			return e
		}
	}
	started := time.Now()
	// The keys of these tables arrive out of order and leave their unique index half empty. Packed
	// first, the pages they give back are used by the index builds below.
	if size.Name == "full" {
		for _, table := range []string{"records", "order_lines", "prices", "purchase_lines"} {
			if _, e = tx.Exec(`REINDEX ` + table); e != nil {
				return e
			}
		}
	}
	names := make([]string, 0, len(indexes))
	for name := range indexes {
		names = append(names, name)
	}
	sort.Strings(names)
	for _, name := range names {
		if _, e = tx.Exec(indexes[name]); e != nil {
			return fmt.Errorf("index %s: %w", name, e)
		}
	}
	seedPhases = append(seedPhases, "indexes "+time.Since(started).Round(time.Millisecond).String())
	started = time.Now()
	e = tx.Commit()
	seedPhases = append(seedPhases, "commit "+time.Since(started).Round(time.Millisecond).String())
	return e
}

// secondaryIndexes are the non-unique indexes of the schema by name, with their definitions.
func secondaryIndexes(tx *sql.Tx) (map[string]string, error) {
	rows, e := tx.Query(`SELECT name, sql FROM sqlite_master WHERE type='index' AND sql IS NOT NULL AND sql NOT LIKE 'CREATE UNIQUE%'`)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := map[string]string{}
	for rows.Next() {
		var name, definition string
		if e = rows.Scan(&name, &definition); e != nil {
			return nil, e
		}
		out[name] = definition
	}
	return out, rows.Err()
}

func (g *gen) run(hashes map[string]string) error {
	name, number := "Harbor Supply AS", "923456781"
	if g.org == "cove" {
		name, number = "Cove Equipment AS", "923456782"
	}
	g.exec(`INSERT INTO organizations(id,name,org_number,base_currency,zone) VALUES(?,?,?,?,?)`, g.org, name, number, "NOK", "Europe/Oslo")
	for _, phase := range []struct {
		name string
		run  func()
	}{
		{"people", func() { g.people(hashes) }}, {"views", g.views}, {"warehouses", g.warehouses}, {"parties", g.parties},
		{"catalog", g.catalog}, {"opening", g.openingStock}, {"supply", g.supply}, {"sales", g.sales}, {"counts", g.counts},
		{"work", g.work}, {"policies", g.seedPolicies}, {"pipeline", g.pipeline}, {"discussions", g.discussions}, {"history", g.history}, {"finish", g.finish},
		{"levels", func() {
			if g.err == nil {
				g.fail(recomputeAllLevels(g.tx, g.org))
			}
		}},
	} {
		started := time.Now()
		phase.run()
		seedPhases = append(seedPhases, fmt.Sprintf("%s/%s %s", g.org, phase.name, time.Since(started).Round(time.Millisecond)))
	}
	return g.err
}

// seedPhases holds the duration of each phase of the last seed, for TestSeedFullSizeAndTime.
var seedPhases []string

// people writes the memberships and their membership records.
func (g *gen) people(hashes map[string]string) {
	all := append([]Actor{}, personas...)
	all = append(all, Actor{ID: "kai", Name: "Kai", Role: "sales"})
	for _, a := range all {
		scope := ""
		if a.Scope != "" {
			scope = g.id(a.Scope)
		}
		var limit any
		switch a.Role {
		case "commercial":
			limit = int64(75_000_000)
		case "manager":
			limit = int64(500_000_000)
		}
		hash, active, warehouses := "", 1, ""
		if password := demoPassword(g.org, a); password != "" && a.ID != "kai" {
			if hashes[password] == "" {
				hashes[password] = hashPassword(password)
			}
			hash = hashes[password]
		}
		if a.ID == "kai" {
			active = 0
		}
		for i, w := range personaWarehouses[a.ID] {
			if i > 0 {
				warehouses += ","
			}
			warehouses += g.id(w)
		}
		g.exec(`INSERT INTO memberships(org,actor,name,role,scope,email,title,warehouses,approval_limit,password_hash,active) VALUES(?,?,?,?,?,?,?,?,?,?,?)`, g.org, a.ID, a.Name, a.Role, scope, demoEmail(g.org, a), personaTitles[a.ID], warehouses, limit, hash, active)
		status := "active"
		if active == 0 {
			status = "revoked"
		}
		stored := sql.NullInt64{}
		if n, ok := limit.(int64); ok {
			stored = sql.NullInt64{Int64: n, Valid: true}
		}
		data := memberData(a.ID, demoEmail(g.org, a), a.Role, scope, stored, splitValues(warehouses))
		data["notes"] = "Named synthetic persona. Role changes apply to future requests and pending commands."
		g.put("membership-"+a.ID, "memberships", a.Name+" · "+a.Role, status, "", "", "", data)
	}
}
