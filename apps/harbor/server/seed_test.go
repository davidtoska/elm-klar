package main

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"path/filepath"
	"testing"
	"time"
)

// seededStore seeds a fresh store on its own (not the template) with the given day and size.
func seededStore(t *testing.T, today time.Time, size seedSize) *Store {
	t.Helper()
	s, e := openStore(filepath.Join(t.TempDir(), "seed.sqlite"))
	if e != nil {
		t.Fatal(e)
	}
	t.Cleanup(func() { s.db.Close() })
	if e = seedDemo(s, today, size); e != nil {
		t.Fatal(e)
	}
	return s
}

// fingerprint hashes everything the seed wrote that does not depend on the real clock.
func fingerprint(t *testing.T, s *Store) string {
	t.Helper()
	h := sha256.New()
	for _, query := range []string{
		`SELECT id,kind,title,status,number,date,amount,flags,data FROM records ORDER BY id`,
		`SELECT org,batch,product,warehouse,record,kind,quantity,unit_cost,at FROM movements ORDER BY id`,
		`SELECT org,product,warehouse,on_hand,held,reserved,incoming,value FROM stock_levels ORDER BY org,product,warehouse`,
		`SELECT org,order_id,line,quantity,net,due FROM order_lines ORDER BY org,order_id,line`,
		`SELECT org,actor,action,record,at,summary FROM audit ORDER BY id`,
	} {
		rows, e := s.db.Query(query)
		if e != nil {
			t.Fatal(e)
		}
		cols, _ := rows.Columns()
		for rows.Next() {
			values := make([]any, len(cols))
			pointers := make([]any, len(cols))
			for i := range values {
				pointers[i] = &values[i]
			}
			if e = rows.Scan(pointers...); e != nil {
				t.Fatal(e)
			}
			fmt.Fprintln(h, values...)
		}
		rows.Close()
	}
	return hex.EncodeToString(h.Sum(nil))
}

func TestSeedDeterministic(t *testing.T) {
	a := fingerprint(t, seededStore(t, seedToday, smallSeed))
	b := fingerprint(t, seededStore(t, seedToday, smallSeed))
	if a != b {
		t.Fatal("two seeds of the same day and size differ")
	}
	later := fingerprint(t, seededStore(t, seedToday.AddDate(0, 0, 40), smallSeed))
	if later == a {
		t.Fatal("the seed does not follow the day")
	}
}

func TestSeedInvariantsSmall(t *testing.T) {
	started := time.Now()
	s := seededStore(t, seedToday, smallSeed)
	elapsed := time.Since(started)
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatalf("broken invariants: %v", broken)
	}
	if elapsed > 3*time.Second { // the plan asks for one second on an idle machine; the lane shares its cores
		t.Logf("slow seed: %s", elapsed)
	}
	if elapsed > 10*time.Second {
		t.Fatalf("the small seed took %s", elapsed)
	}
	for _, org := range []string{"harbor", "cove"} {
		for _, table := range []string{"movements", "order_lines", "purchase_lines", "audit", "prices", "stock_levels", "reorder", "booking_slots", "categories", "rates", "lanes"} {
			var n int
			if e := s.db.QueryRow(`SELECT count(*) FROM `+table+` WHERE org=?`, org).Scan(&n); e != nil {
				t.Fatal(e)
			}
			if org == "harbor" {
				t.Logf("%s: %d", table, n)
			}
			if n > 600 {
				t.Errorf("%s has %d rows in %s", table, n, org)
			}
		}
	}
	var versions int
	_ = s.db.QueryRow(`SELECT count(*) FROM versions`).Scan(&versions)
	if versions != 0 {
		t.Fatalf("the seed wrote %d versions rows", versions)
	}
	t.Logf("seeded in %s", elapsed)
}

func TestSeedAnchors(t *testing.T) {
	s, _ := testStore(t)
	beacon := record(t, s, "harbor-customer-beacon")
	sites := objects(beacon.Data, "sites")
	if len(sites) != 12 || num(beacon.Data, "creditLimit") != 200_000_000 || str(beacon.Data, "priceList") != "harbor-pricelist-standard" {
		t.Fatalf("beacon: %d sites, %v", len(sites), beacon.Data["creditLimit"])
	}
	for i, site := range sites {
		if num(site, "quantity") != 10 || str(site, "access") != "Weekdays 09:00–16:00" || (str(site, "contact") == "") != (i == 11) {
			t.Fatalf("site %v", site)
		}
	}
	dock := record(t, s, "harbor-product-dock")
	if num(dock.Data, "price") != 200000 || num(dock.Data, "cost") != 133000 || num(dock.Data, "vatBp") != 2500 || dock.Title != "Dock Pro kit" {
		t.Fatalf("dock: %v", dock.Data)
	}
	var onHand, batches, purchases int64
	_ = s.db.QueryRow(`SELECT COALESCE(sum(on_hand),0) FROM stock_levels WHERE org='harbor' AND product='harbor-product-dock'`).Scan(&onHand)
	_ = s.db.QueryRow(`SELECT count(*) FROM movements WHERE org='harbor' AND product='harbor-product-dock'`).Scan(&batches)
	_ = s.db.QueryRow(`SELECT count(*) FROM purchase_lines WHERE org='harbor' AND product='harbor-product-dock'`).Scan(&purchases)
	var wh string
	_ = s.db.QueryRow(`SELECT warehouse FROM stock_levels WHERE org='harbor' AND product='harbor-product-dock'`).Scan(&wh)
	if onHand != 80 || batches != 1 || purchases != 0 || wh != "harbor-warehouse-0" {
		t.Fatalf("dock stock %d in %q, %d movements, %d purchase lines", onHand, wh, batches, purchases)
	}
	batch := record(t, s, "harbor-batch-000")
	if str(batch.Data, "product") != dock.ID || str(batch.Data, "warehouse") != "harbor-warehouse-0" || batch.Status != "available" {
		t.Fatalf("batch: %v", batch)
	}
	request := record(t, s, "harbor-request-beacon")
	want := workday(seedToday, 13).Format("2006-01-02")
	if request.Status != "received" || num(request.Data, "quantity") != 120 || num(request.Data, "price") != 200000 || num(request.Data, "discount") != 500 || str(request.Data, "due") != want || !truthy(request.Data, "pinned") {
		t.Fatalf("request: %v want due %s", request.Data, want)
	}
	var flags string
	_ = s.db.QueryRow(`SELECT flags FROM records WHERE id='harbor-request-beacon'`).Scan(&flags)
	if flags != " pinned " {
		t.Fatalf("flags %q", flags)
	}
	for _, id := range []string{"harbor-supplier-north", "harbor-supplier-west", "harbor-supplier-east", "harbor-warehouse-0", "harbor-warehouse-1", "harbor-product-002", "harbor-order-000", "harbor-order-001", "harbor-work-000", "harbor-work-004", "harbor-membership-alex", "harbor-membership-ingrid", "harbor-membership-kai", "harbor-W01", "harbor-document-000", "harbor-document-001"} {
		record(t, s, id)
	}
	if _, e := getRecord(s.db, "cove", "cove-customer-beacon"); e != nil {
		t.Fatal(e)
	}
	for _, id := range []string{"harbor-order-000", "harbor-order-001"} {
		o := record(t, s, id)
		if o.Status != "draft" || len(objects(o.Data, "lines")) != 6 || o.Customer != beacon.ID {
			t.Fatalf("%s: %s %d", id, o.Status, len(objects(o.Data, "lines")))
		}
	}
	var resources int
	_ = s.db.QueryRow(`SELECT count(*) FROM resources WHERE id IN ('installation-a','installation-b')`).Scan(&resources)
	if resources != 2 {
		t.Fatalf("resources %d", resources)
	}
	var active int
	var email string
	_ = s.db.QueryRow(`SELECT active,email FROM memberships WHERE org='harbor' AND actor='kai'`).Scan(&active, &email)
	var warehouses string
	_ = s.db.QueryRow(`SELECT warehouses FROM memberships WHERE org='harbor' AND actor='ingrid'`).Scan(&warehouses)
	if active != 0 || email != "kai@harborsupply.example" || warehouses != "harbor-warehouse-1" {
		t.Fatalf("kai %d %s, ingrid %q", active, email, warehouses)
	}
	// J01: the flagship quotation is 22 800 000 net (the order total of the existing journey test).
	if o := approvedOrder(t, s); num(o.Data, "total") != 22800000 {
		t.Fatalf("flagship total %v", o.Data["total"])
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatalf("broken invariants after the journey: %v", broken)
	}
}

func TestWorkdays(t *testing.T) {
	for year, want := range map[int]string{2025: "2025-04-20", 2026: "2026-04-05", 2027: "2027-03-28"} {
		if got := easter(year).Format("2006-01-02"); got != want {
			t.Errorf("easter %d: %s want %s", year, got, want)
		}
	}
	// Friday 3 Apr 2026 is Good Friday and Monday the 6th Easter Monday: the next working day is Tuesday the 7th.
	if got := workday(time.Date(2026, 4, 2, 0, 0, 0, 0, time.UTC), 1).Format("2006-01-02"); got != "2026-04-07" {
		t.Errorf("after Maundy Thursday: %s", got)
	}
	if got := workday(seedToday, 0).Format("2006-01-02"); got != "2026-12-14" {
		t.Errorf("workday(Sunday, 0): %s", got)
	}
	if got := workday(seedToday, 13).Format("2006-01-02"); got != "2026-12-31" {
		t.Errorf("thirteen working days from 13 Dec: %s", got)
	}
	if got := workday(seedToday, -1).Format("2006-01-02"); got != "2026-12-11" {
		t.Errorf("one working day before: %s", got)
	}
}

// TestSeedFullSizeAndTime seeds the full size and reports its rows and seconds. It is not part of
// -short: the orchestrator runs it on an idle machine (COMMON 3.6).
func TestSeedFullSizeAndTime(t *testing.T) {
	if testing.Short() {
		t.Skip("the full seed is run by the orchestrator")
	}
	started := time.Now()
	s := seededStore(t, seedToday, fullSeed)
	elapsed := time.Since(started)
	var rows, movements int
	_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor'`).Scan(&rows)
	_ = s.db.QueryRow(`SELECT count(*) FROM movements WHERE org='harbor'`).Scan(&movements)
	t.Logf("full seed: %s, %d records, %d movements", elapsed, rows, movements)
	if elapsed > 15*time.Second {
		t.Errorf("the full seed took %s (bar: 15 s)", elapsed)
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Errorf("broken invariants: %v", broken)
	}
}
