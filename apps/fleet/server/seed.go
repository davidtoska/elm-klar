package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"time"
)

// seedSize holds every number that differs between the full and the small seed (plan section 3).
type seedSize struct {
	name                 string
	depots               int
	drivers, vehicles    []int // per depot, in depotSeeds order
	routesBase           []int // routes on a factor-1.0 day, per depot
	customers            int
	sitesMax             int // site addresses per customer: 1..sitesMax
	recipientsPerWebshop int
	backDays, aheadDays  int
	townStops, regStops  [2]int // min, max stops of a town and of a regional route
	regionalEvery        int    // a regional route on every n-th day (1 = every day)
	shiftBackDays        int
	looseNew             int // unplanned orders for the days after tomorrow
	tomorrowNew          int // unplanned orders of the first depot for tomorrow
	cancelled            int
	growthFrom           float64
}

var seedSizes = map[string]seedSize{
	"small": {name: "small", depots: 2, drivers: []int{7, 5}, vehicles: []int{6, 4}, routesBase: []int{3, 1},
		customers: 40, sitesMax: 3, recipientsPerWebshop: 6, backDays: 21, aheadDays: 7,
		townStops: [2]int{4, 6}, regStops: [2]int{3, 4}, regionalEvery: 4, shiftBackDays: 14,
		looseNew: 100, tomorrowNew: 46, cancelled: 6, growthFrom: 0.8},
	"full": {name: "full", depots: 6, drivers: []int{26, 16, 13, 12, 9, 8}, vehicles: []int{20, 12, 10, 9, 7, 6},
		routesBase: []int{7, 4, 3, 3, 2, 2}, customers: 2400, sitesMax: 5, recipientsPerWebshop: 22,
		backDays: 730, aheadDays: 14, townStops: [2]int{14, 19}, regStops: [2]int{5, 8}, regionalEvery: 1,
		shiftBackDays: 182, looseNew: 1200, tomorrowNew: 60, cancelled: 900, growthFrom: 0.4},
}

type seedRand struct{ *rand.Rand }

func (r seedRand) pick(list []string) string { return list[r.IntN(len(list))] }
func (r seedRand) between(lo, hi int) int    { return lo + r.IntN(hi-lo+1) }
func (r seedRand) chance(percent float64) bool {
	return r.Float64()*100 < percent
}

// addDays moves a YYYY-MM-DD date by n days.
func addDays(day string, n int) string {
	t, err := time.Parse("2006-01-02", day)
	if err != nil {
		panic(err)
	}
	return t.AddDate(0, 0, n).Format("2006-01-02")
}

// seedDemo fills an empty database with a deterministic company around the local date
// `today`. The same today and size give the same data (generator PCG(20260101, 7)). On a
// database that already has users it only adds the seeded users that are missing.
func seedDemo(s *Store, today time.Time, size string) (result error) {
	spec, ok := seedSizes[size]
	if !ok {
		return fmt.Errorf("seed: unknown size %q", size)
	}
	if s.count("users") > 0 {
		return s.seedExistingUsers(today)
	}
	defer func() {
		if r := recover(); r != nil {
			result = fmt.Errorf("seed: %v", r)
		}
	}()
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	sd := &seeder{tx: tx, spec: spec, rng: seedRand{rand.New(rand.NewPCG(20260101, 7))},
		today: time.Date(today.Year(), today.Month(), today.Day(), 0, 0, 0, 0, time.UTC).Format("2006-01-02"), rules: defaultRules()}
	sd.created = stamp(localInstant(addDays(sd.today, -spec.backDays), 0))
	sd.seedFleet()
	if err := ensureUsers(tx, sd.created); err != nil {
		return err
	}
	sd.seedCustomers()
	sd.seedHistory()
	sd.seedLoose()
	sd.seedFixtures()
	sd.seedEvents()
	sd.seedExceptions()
	sd.seedMaintenance()
	sd.seedRecent()
	sd.seedCloseouts()
	sd.seedStanding()
	sd.seedAudit()
	sd.seedStats()
	for k, v := range map[string]string{"seed_version": "1", "seed_today": sd.today, "rolled_to": sd.today, "demo": "1"} {
		sd.exec("INSERT INTO meta(key,value) VALUES(?,?)", k, v)
	}
	return tx.Commit()
}

// seeder is the state of one seed run. Everything it writes goes through one transaction.
type seeder struct {
	tx      *sql.Tx
	spec    seedSize
	rng     seedRand
	today   string
	created string
	rules   rules

	depots    []*sDepot
	drivers   []*sDriver
	vehicles  []*sVehicle
	customers []*sCustomer
	addrs     []*sAddr
	deck      map[[2]int]*deck // (depot index, area index) -> addresses by weight
	depotDeck []*deck
	orderNo   int
	routeNo   map[string]int
	queue     map[int][]*sOrder // reattempts waiting, by depot index
	insOrder  *sql.Stmt
	insStop   *sql.Stmt
	fx        *fixInfo

	// Overrides read by seedRoute only when set; the fixtures use them (seed_fixtures.go).
	stopsWant int  // number of stops instead of a draw
	departAt  int  // departure in minutes instead of the default
	keepOrder bool // keep the stops in the order they were drawn (not nearest-first)
}

func (sd *seeder) exec(query string, args ...any) int64 {
	res, err := sd.tx.Exec(query, args...)
	if err != nil {
		panic(fmt.Errorf("%w in %.60s", err, query))
	}
	id, _ := res.LastInsertId()
	return id
}

func (sd *seeder) prepare(query string) *sql.Stmt {
	st, err := sd.tx.Prepare(query)
	if err != nil {
		panic(err)
	}
	return st
}

// seedStats fills daily_stats for every seeded day and depot from the stops.
func (sd *seeder) seedStats() {
	if _, err := sd.tx.Exec(statsInsertSQL("")); err != nil {
		panic(err)
	}
}
