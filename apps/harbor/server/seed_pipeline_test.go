package main

import (
	"fmt"
	"path/filepath"
	"testing"
	"time"
)

// queueCounts are the queues of the open pipeline, each as a count over the records of one org.
var queueCounts = []struct{ name, query string }{
	{"quotations in review", `SELECT count(*) FROM records WHERE org='harbor' AND kind='quotations' AND status='in review'`},
	{"quotations sent", `SELECT count(*) FROM records WHERE org='harbor' AND kind='quotations' AND status='sent'`},
	{"open orders", `SELECT count(*) FROM records WHERE org='harbor' AND kind='orders' AND status IN ('confirmed','fulfilling')`},
	{"orders short", `SELECT count(*) FROM records WHERE org='harbor' AND kind='orders' AND flags LIKE '% exc:shortage %'`},
	{"orders late", `SELECT count(*) FROM records WHERE org='harbor' AND kind='orders' AND status IN ('confirmed','fulfilling') AND date<?`},
	{"orders on quality hold", `SELECT count(*) FROM records WHERE org='harbor' AND kind='orders' AND flags LIKE '% exc:hold %'`},
	{"orders on credit hold", `SELECT count(*) FROM records WHERE org='harbor' AND kind='orders' AND flags LIKE '% exc:credit %'`},
	{"purchases awaiting approval", `SELECT count(*) FROM records WHERE org='harbor' AND kind='purchases' AND status='awaiting approval'`},
	{"purchases placed", `SELECT count(*) FROM records WHERE org='harbor' AND kind='purchases' AND status='placed'`},
	{"purchases due to receive", `SELECT count(*) FROM records WHERE org='harbor' AND kind='purchases' AND status='placed' AND date=?`},
	{"deliveries this week", `SELECT count(*) FROM records WHERE org='harbor' AND kind='shipments' AND status='planned' AND date>=?`},
	{"orders to invoice", `SELECT count(*) FROM records WHERE org='harbor' AND kind='orders' AND status='fulfilled' AND json_extract(data,'$.financial')='not invoiced'`},
	{"supplier invoices to match", `SELECT count(*) FROM records WHERE org='harbor' AND kind='invoices' AND status='issued' AND flags LIKE '% dir:supplier %'`},
	{"supplier invoices with a variance", `SELECT count(*) FROM records WHERE org='harbor' AND kind='invoices' AND flags LIKE '% var:%'`},
	{"duplicate invoices", `SELECT count(*) FROM records WHERE org='harbor' AND kind='invoices' AND flags LIKE '% dup %'`},
	{"open returns", `SELECT count(*) FROM records WHERE org='harbor' AND kind='returns' AND status IN ('requested','authorized','received')`},
	{"unscheduled installations", `SELECT count(*) FROM records WHERE org='harbor' AND kind='work-items' AND status='ready' AND json_extract(data,'$.installation')=1`},
	{"received requests", `SELECT count(*) FROM records WHERE org='harbor' AND kind='requests' AND status='received'`},
}

func TestSeedQueuesHaveWork(t *testing.T) {
	for _, today := range []time.Time{time.Date(2026, 12, 12, 9, 0, 0, 0, time.UTC), time.Date(2026, 12, 25, 9, 0, 0, 0, time.UTC)} {
		s := seededStore(t, today, smallSeed)
		day := today.Format("2006-01-02")
		first := workday(today, 0).Format("2006-01-02")
		for _, q := range queueCounts {
			var n int
			args := []any{}
			switch q.name {
			case "orders late":
				args = append(args, day)
			case "purchases due to receive", "deliveries this week":
				args = append(args, first)
			}
			if e := s.db.QueryRow(q.query, args...).Scan(&n); e != nil {
				t.Fatal(q.name, e)
			}
			if n == 0 {
				t.Errorf("%s: the queue is empty on %s", q.name, day)
			}
		}
		if broken := checkInvariants(s.db); len(broken) > 0 {
			t.Fatalf("%s: %v", day, broken)
		}
	}
}

func TestSeedSkewsAndDeliveryWeek(t *testing.T) {
	s := seededStore(t, seedToday, smallSeed)
	one := func(query string, args ...any) int {
		var n int
		if e := s.db.QueryRow(query, args...).Scan(&n); e != nil {
			t.Fatal(query, e)
		}
		return n
	}
	// The planned deliveries are even over the five working days from today.
	rows, e := s.db.Query(`SELECT date,count(*) FROM records WHERE org='harbor' AND kind='shipments' AND status='planned' GROUP BY date ORDER BY date`)
	if e != nil {
		t.Fatal(e)
	}
	days, per := 0, 0
	for rows.Next() {
		var date string
		var n int
		if e = rows.Scan(&date, &n); e != nil {
			t.Fatal(e)
		}
		days++
		if per == 0 {
			per = n
		}
		if n != per {
			t.Errorf("%s has %d planned deliveries, the first day has %d", date, n, per)
		}
	}
	rows.Close()
	if days != 5 || per != smallSeed.scaledDeliveries() {
		t.Errorf("%d days with %d planned deliveries each", days, per)
	}
	// Reservations name their order line.
	if n := one(`SELECT count(*) FROM reservations WHERE org='harbor' AND line=''`); n != 0 {
		t.Errorf("%d reservations without a line", n)
	}
	// The first thirtieth of the customers (three here) carry most of the confirmed history.
	total := one(`SELECT count(*) FROM records WHERE org='harbor' AND kind='orders' AND status IN ('closed','fulfilled') AND customer!=''`)
	top := one(`SELECT count(*) FROM records WHERE org='harbor' AND kind='orders' AND status IN ('closed','fulfilled') AND customer IN ('harbor-customer-001','harbor-customer-002','harbor-customer-003')`)
	if total == 0 || top*100/total < 40 {
		t.Errorf("the top customers hold %d of %d orders", top, total)
	}
	// Some customers sit over a low credit limit.
	if one(`SELECT count(*) FROM records WHERE org='harbor' AND kind='customers' AND json_extract(data,'$.creditLimit')=2000000`) < 1 {
		t.Error("no customer over a credit limit")
	}
}

func TestSeedFlagshipRequests(t *testing.T) {
	s := seededStore(t, seedToday, smallSeed)
	for _, c := range []struct {
		customer string
		quantity int
		sites    int
	}{{"harbor-customer-beacon", 120, 12}, {"harbor-customer-fjordbyen", 60, 6}, {"harbor-customer-nordlys", 90, 9}} {
		var status, flags string
		var quantity, sites int
		if e := s.db.QueryRow(`SELECT r.status,r.flags,json_extract(r.data,'$.quantity'),json_array_length(json_extract(c.data,'$.sites')) FROM records r JOIN records c ON c.id=r.customer WHERE r.kind='requests' AND r.customer=?`, c.customer).Scan(&status, &flags, &quantity, &sites); e != nil {
			t.Fatal(c.customer, e)
		}
		if status != "received" || flags != " pinned " || quantity != c.quantity || sites != c.sites {
			t.Errorf("%s: %s %q %d %d", c.customer, status, flags, quantity, sites)
		}
	}
}

func TestSeedEdgeCases(t *testing.T) {
	s := seededStore(t, seedToday, smallSeed)
	one := func(query string, args ...any) int {
		var n int
		if e := s.db.QueryRow(query, args...).Scan(&n); e != nil {
			t.Fatal(query, e)
		}
		return n
	}
	for _, name := range []string{"Ålesund Sjømat & Utstyr AS", "O'Neill & Sønner AS"} {
		if one(`SELECT count(*) FROM records WHERE org='harbor' AND kind='customers' AND title=?`, name) != 1 {
			t.Errorf("customer %q", name)
		}
	}
	if one(`SELECT count(*) FROM records WHERE kind='products' AND length(title)=120`) < 1 {
		t.Error("no product name of 120 characters")
	}
	if one(`SELECT count(*) FROM records WHERE kind='requests' AND title='=SUM(A1) please quote'`) != 2 { // one per organisation
		t.Error("formula request")
	}
	if one(`SELECT count(*) FROM records WHERE org='harbor' AND kind='orders' AND amount=0 AND status='closed'`) < 1 {
		t.Error("zero-amount order")
	}
	if one(`SELECT count(*) FROM records WHERE org='harbor' AND kind='invoices' AND status='issued' AND date<? AND json_extract(data,'$.direction')='customer'`, seedDay(0)) < 1 {
		t.Error("no invoice overdue today")
	}
	if one(`SELECT count(*) FROM order_lines WHERE org='harbor' AND order_id='harbor-order-long'`) != 60 {
		t.Error("long order")
	}
	if one(`SELECT count(*) FROM memberships WHERE org='harbor' AND actor='kai' AND active=0`) != 1 {
		t.Error("Kai")
	}
	if one(`SELECT count(*) FROM records WHERE org='harbor' AND id='harbor-customer-empty' AND data='{}'`) != 1 {
		t.Error("empty customer")
	}
}

func TestSeedDatesAreWorkingDays(t *testing.T) {
	s := seededStore(t, seedToday, smallSeed)
	rows, e := s.db.Query(`SELECT id,kind,date FROM records WHERE org='harbor' AND ((kind IN ('orders','shipments') AND status IN ('confirmed','planned','on hold')) OR (kind='purchases' AND status IN ('placed','awaiting approval')) OR kind='bookings')`)
	if e != nil {
		t.Fatal(e)
	}
	defer rows.Close()
	n := 0
	for rows.Next() {
		var id, kind, date string
		if e = rows.Scan(&id, &kind, &date); e != nil {
			t.Fatal(e)
		}
		n++
		if d := mustDay(date); !isWorkday(d) {
			t.Errorf("%s (%s) is dated %s, not a working day", id, kind, date)
		}
	}
	if n == 0 {
		t.Fatal("no dated records")
	}
}

func TestSeedSecondOrganisationIsolated(t *testing.T) {
	s := seededStore(t, seedToday, smallSeed)
	for _, q := range []string{
		`SELECT count(*) FROM records a JOIN records b ON b.id=a.parent WHERE a.org!=b.org AND a.parent!=''`,
		`SELECT count(*) FROM records a JOIN records b ON b.id=a.customer WHERE a.org!=b.org AND a.customer!=''`,
		`SELECT count(*) FROM records a JOIN records b ON b.id=a.supplier WHERE a.org!=b.org AND a.supplier!=''`,
		`SELECT count(*) FROM reservations x JOIN records r ON r.id=x.order_id WHERE r.org!=x.org`,
		`SELECT count(*) FROM movements m JOIN records b ON b.id=m.batch WHERE b.org!=m.org`,
		`SELECT count(*) FROM order_lines l JOIN records r ON r.id=l.order_id WHERE r.org!=l.org`,
	} {
		var n int
		if e := s.db.QueryRow(q).Scan(&n); e != nil || n != 0 {
			t.Errorf("%s: %d %v", q, n, e)
		}
	}
	var harbor, cove int
	_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE org='harbor' AND kind='orders'`).Scan(&harbor)
	_ = s.db.QueryRow(`SELECT count(*) FROM records WHERE org='cove' AND kind='orders'`).Scan(&cove)
	if cove == 0 || harbor == cove {
		t.Errorf("orders harbor %d cove %d", harbor, cove)
	}
	var overlap int
	_ = s.db.QueryRow(`SELECT count(*) FROM records a JOIN records b ON a.number=b.number AND a.kind=b.kind AND a.org='harbor' AND b.org='cove' AND a.number!=''`).Scan(&overlap)
	if overlap == 0 {
		t.Error("display numbers do not overlap between the organisations")
	}
}

// TestSeedKeepsIndexes: the seed drops the secondary indexes while it writes and builds every one
// of them again, with the same definition, before it commits.
func TestSeedKeepsIndexes(t *testing.T) {
	definitions := func(s *Store) string {
		var all string
		if e := s.db.QueryRow(`SELECT group_concat(sql, ';') FROM (SELECT sql FROM sqlite_master WHERE type='index' AND sql IS NOT NULL ORDER BY name)`).Scan(&all); e != nil {
			t.Fatal(e)
		}
		return all
	}
	empty, e := openStore(filepath.Join(t.TempDir(), "empty.sqlite"))
	if e != nil {
		t.Fatal(e)
	}
	defer empty.db.Close()
	want := definitions(empty)
	if got := definitions(seededStore(t, seedToday, smallSeed)); got != want || len(want) < 500 {
		t.Fatalf("indexes after the seed differ:\n%s\nwant\n%s", got, want)
	}
}

// TestLevelsRebuildAllMatchesPairs: the set-based rebuild of every pair gives the rows the
// pair-by-pair rebuild of a command gives.
func TestLevelsRebuildAllMatchesPairs(t *testing.T) {
	s := seededStore(t, seedToday, smallSeed)
	read := func() map[string]string {
		out := map[string]string{}
		rows, e := s.db.Query(`SELECT org,product,warehouse,on_hand,held,reserved,incoming,value FROM stock_levels`)
		if e != nil {
			t.Fatal(e)
		}
		defer rows.Close()
		for rows.Next() {
			var org, product, warehouse string
			var a, b, c, d, v int64
			if e = rows.Scan(&org, &product, &warehouse, &a, &b, &c, &d, &v); e != nil {
				t.Fatal(e)
			}
			out[org+" "+product+" "+warehouse] = fmt.Sprint(a, b, c, d, v)
		}
		return out
	}
	all := read()
	if len(all) < 100 {
		t.Fatalf("only %d stock level rows", len(all))
	}
	if _, e := s.db.Exec(`DELETE FROM stock_levels`); e != nil {
		t.Fatal(e)
	}
	for key := range all {
		var org, product, warehouse string
		fmt.Sscan(key, &org, &product, &warehouse)
		if e := recomputeLevels(s.db, org, []pair{{product, warehouse}}); e != nil {
			t.Fatal(e)
		}
	}
	pairs := read()
	for key, v := range all {
		if pairs[key] != v {
			t.Errorf("%s: all %s, pair %s", key, v, pairs[key])
		}
	}
	if len(pairs) != len(all) {
		t.Errorf("rows: all %d, pair %d", len(all), len(pairs))
	}
}

// TestSeedFullSizeAndTime is written for the orchestrator's idle machine and skipped by -short:
// the row floors of SPEC section 3, 15 s, 80 MB and an empty checkInvariants.
func TestSeedFullSizeAndTime(t *testing.T) {
	if testing.Short() {
		t.Skip("the full seed runs on an idle machine, not in a lane")
	}
	started := time.Now()
	s := seededStore(t, seedToday, fullSeed)
	elapsed := time.Since(started)
	t.Logf("seeded in %s; phases: %v", elapsed, seedPhases)
	if rows, e := s.db.Query(`SELECT name, sum(pgsize)>>10, sum(unused)>>10 FROM dbstat GROUP BY name ORDER BY 2 DESC LIMIT 30`); e == nil {
		for rows.Next() {
			var name string
			var kb, unused int64
			if rows.Scan(&name, &kb, &unused) == nil {
				t.Logf("size %s: %d KB (%d KB unused)", name, kb, unused)
			}
		}
		rows.Close()
	}
	if elapsed > 15*time.Second {
		t.Errorf("the full seed took %s (bar 15 s)", elapsed)
	}
	var bytes int64
	if e := s.db.QueryRow(`SELECT page_count*page_size FROM pragma_page_count, pragma_page_size`).Scan(&bytes); e != nil {
		t.Fatal(e)
	}
	if bytes > 80<<20 {
		t.Errorf("the database is %d MB (bar 80 MB)", bytes>>20)
	}
	for table, floor := range map[string]int{"movements": 60000, "order_lines": 30000, "purchase_lines": 8000, "(SELECT json_extract(detail,'$.org') AS org FROM klar_audit)": 15000, "stock_levels": 5000} {
		var n int
		if e := s.db.QueryRow(`SELECT count(*) FROM ` + table + ` WHERE org='harbor'`).Scan(&n); e != nil {
			t.Fatal(e)
		}
		t.Logf("%s: %d rows", table, n)
		if n < floor {
			t.Errorf("%s has %d rows, floor %d", table, n, floor)
		}
	}
	if kinds, e := s.db.Query(`SELECT kind,count(*) FROM records WHERE org='harbor' GROUP BY kind ORDER BY kind`); e == nil {
		for kinds.Next() {
			var kind string
			var n int
			if kinds.Scan(&kind, &n) == nil {
				t.Logf("records %s: %d", kind, n)
			}
		}
		kinds.Close()
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatalf("broken invariants: %v", broken)
	}
}
