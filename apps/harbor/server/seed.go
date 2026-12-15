package main

import (
	"fmt"
	"math/rand/v2"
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
}

var smallSeed = seedSize{"small", 120, 40, 12, 150, 60, 40, 45, 60, 12, 40, 20, 10, 6, 12, 6, 18}
var fullSeed = seedSize{"full", 3000, 1200, 90, 10500, 2500, 1000, 2400, 1800, 350, 1200, 120, 250, 180, 120, 300, 400}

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
	tx        DB
	org       string
	oi        int
	size      seedSize
	today     time.Time
	stamp     string
	rng       *rand.Rand
	err       error
	counters  map[string]int
	products  []gProduct
	customers []gCustomer
	suppliers []gSupplier
	whs       []string
	batches   map[string][]*gBatch // product -> batches, oldest first
	events    []auditEvent
	invoiceOf map[string]string // order -> customer invoice id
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
	g.fail(seedRecord(g.tx, &r, g.stamp))
}

func (g *gen) exec(query string, args ...any) {
	if g.err != nil {
		return
	}
	_, e := g.tx.Exec(query, args...)
	g.fail(e)
}

// seedRecord inserts a record in revision 1 without a `versions` row (the seed writes none) and
// projects it like insertRecord.
func seedRecord(db DB, r *Record, at string) error {
	r.Revision = 1
	r.Updated = at
	if r.Data == nil {
		r.Data = Object{}
	}
	if _, e := db.Exec(`INSERT INTO records(`+recordColumns+`) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`, r.ID, r.Org, r.Kind, r.Title, r.Status, r.Revision, r.Customer, r.Supplier, r.Parent, r.CreatedBy, r.Updated, encoded(r.Data)); e != nil {
		return fmt.Errorf("%s: %w", r.ID, e)
	}
	return project(db, r)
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
	tx, e := s.db.Begin()
	if e != nil {
		return e
	}
	defer tx.Rollback()
	if _, e = tx.Exec(`INSERT OR REPLACE INTO meta VALUES('fixture','harbor-seed-v2'),('seed_size',?),('seed_date',?)`, size.Name, today.Format("2006-01-02")); e != nil {
		return e
	}
	hashes := map[string]string{} // one hash per distinct password, never one per person
	for oi, org := range []string{"harbor", "cove"} {
		g := &gen{tx: tx, org: org, oi: oi, size: size, today: today, stamp: today.Format("2006-01-02") + "T08:00:00Z",
			rng: rand.New(rand.NewPCG(20260101, 7+uint64(oi))), counters: map[string]int{}, batches: map[string][]*gBatch{}, invoiceOf: map[string]string{}}
		if org == "cove" {
			g.size = smallSeed
		}
		if e = g.run(hashes); e != nil {
			return e
		}
	}
	return tx.Commit()
}

func (g *gen) run(hashes map[string]string) error {
	name, number := "Harbor Supply AS", "923456781"
	if g.org == "cove" {
		name, number = "Cove Equipment AS", "923456782"
	}
	g.exec(`INSERT INTO organizations(id,name,org_number,base_currency,zone) VALUES(?,?,?,?,?)`, g.org, name, number, "NOK", "Europe/Oslo")
	g.people(hashes)
	g.warehouses()
	g.parties()
	g.catalog()
	g.openingStock()
	g.supply()
	g.sales()
	g.work()
	g.pipeline()
	g.history()
	g.finish()
	if g.err != nil {
		return g.err
	}
	return recomputeAllLevels(g.tx, g.org)
}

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
		g.put("membership-"+a.ID, "memberships", a.Name+" · "+a.Role, status, "", "", "", Object{"actor": a.ID, "role": a.Role, "scope": scope, "notes": "Named synthetic persona. Role changes apply to future requests and pending commands."})
	}
}
