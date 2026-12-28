package main

import (
	"fmt"
	"testing"
	"time"
)

func tag(day string) string { return day[2:4] + day[5:7] + day[8:10] }

// checkFixtures asserts every fixture of plan section 3 that needs no planning engine, for the
// database seeded with `today`. It reports the identities that are missing.
func checkFixtures(t *testing.T, s *Store, today string, small bool) {
	t.Helper()
	db := s.db
	tomorrow := addDays(today, 1)
	routeStatus := func(code string) string {
		var st string
		if err := db.QueryRow("SELECT status FROM routes WHERE code=?", code).Scan(&st); err != nil {
			return "missing"
		}
		return st
	}
	want := map[string]string{
		"OSL-" + tag(today) + "-01": "out", "OSL-" + tag(today) + "-02": "out", "OSL-" + tag(today) + "-06": "loading",
		"OSL-" + tag(today) + "-07": "loading", "OSL-" + tag(today) + "-08": "published", "OSL-" + tag(today) + "-11": "published",
		"OSL-" + tag(today) + "-12": "draft", "OSL-" + tag(tomorrow) + "-01": "published", "OSL-" + tag(tomorrow) + "-02": "published",
		"OSL-" + tag(tomorrow) + "-03": "draft", "OSL-" + tag(tomorrow) + "-04": "draft", "OSL-" + tag(tomorrow) + "-09": "draft",
		"BGO-" + tag(today) + "-01": "out", "BGO-" + tag(today) + "-02": "out", "BGO-" + tag(today) + "-03": "published", "BGO-" + tag(today) + "-04": "completed",
	}
	if !small {
		for k, v := range map[string]string{"OSL-" + tag(today) + "-03": "out", "OSL-" + tag(today) + "-04": "out", "OSL-" + tag(today) + "-05": "completed",
			"OSL-" + tag(today) + "-09": "published", "OSL-" + tag(today) + "-10": "published", "BGO-" + tag(today) + "-05": "loading"} {
			want[k] = v
		}
	}
	for code, st := range want {
		if got := routeStatus(code); got != st {
			t.Errorf("route %s is %s, want %s", code, got, st)
		}
	}
	// -01: Ola, a cooled van, 9 stops, 3 delivered, the next two as the demo needs them.
	r1 := "OSL-" + tag(today) + "-01"
	if n := scalar(t, db, "SELECT COUNT(*) FROM routes r JOIN vehicles v ON v.id=r.vehicle_id WHERE r.code=? AND r.driver_id=1 AND v.cooled=1 AND r.stops_total=9 AND r.stops_done=3", r1); n != 1 {
		t.Errorf("%s is not Ola's cooled van with 9 stops and 3 done", r1)
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM stops s JOIN routes r ON r.id=s.route_id WHERE r.code=? AND s.status='delivered'", r1); n != 3 {
		t.Errorf("%s has %d delivered stops", r1, n)
	}
	if n := scalar(t, db, `SELECT COUNT(*) FROM stops s JOIN routes r ON r.id=s.route_id JOIN orders o ON o.id=s.order_id
		WHERE r.code=? AND s.seq=4 AND s.status='pending' AND o.pod_required=1 AND o.cod_minor=125000 AND o.delivery_code='4821' AND o.status='out'`, r1); n != 1 {
		t.Errorf("%s stop 4 is not the pending cash-on-delivery stop with code 4821", r1)
	}
	if n := scalar(t, db, `SELECT COUNT(*) FROM stops s JOIN routes r ON r.id=s.route_id JOIN orders o ON o.id=s.order_id
		WHERE r.code=? AND s.seq=5 AND s.status='pending' AND o.delivery_code IS NULL AND o.cod_minor=0 AND o.service='delivery'`, r1); n != 1 {
		t.Errorf("%s stop 5 is not a plain delivery", r1)
	}
	// -02: Jonas, a late stop 25 minutes past its window, a failed NF-100003 that is overdue is checked with the exceptions.
	if n := scalar(t, db, "SELECT COUNT(*) FROM routes WHERE code=? AND driver_id=3 AND late_stops=1", "OSL-"+tag(today)+"-02"); n != 1 {
		t.Error("OSL today -02 is not Jonas's with a late stop")
	}
	// -11: the driver's shift today is only planned; -08 is Kari's with a confirmed shift.
	if n := scalar(t, db, "SELECT COUNT(*) FROM routes r JOIN shifts s ON s.id=r.shift_id WHERE r.code=? AND s.status='planned'", "OSL-"+tag(today)+"-11"); n != 1 {
		t.Error("OSL today -11 has no planned shift")
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM routes r JOIN shifts s ON s.id=r.shift_id WHERE r.code=? AND r.driver_id=2 AND s.status='confirmed'", "OSL-"+tag(today)+"-08"); n != 1 {
		t.Error("OSL today -08 is not Kari's with a confirmed shift")
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM routes WHERE code=? AND driver_id IS NULL", "OSL-"+tag(today)+"-12"); n != 1 {
		t.Error("OSL today -12 has a driver")
	}
	// tomorrow: -03 has 2+ late stops, -04 drives 9 h 40, -09 has 38 stops in order-number order on TR 20001.
	if n := scalar(t, db, "SELECT COUNT(*) FROM routes WHERE code=? AND late_stops>=2", "OSL-"+tag(tomorrow)+"-03"); n != 1 {
		t.Error("OSL tomorrow -03 has fewer than 2 late stops")
	}
	checkPlannedFixtures(t, db, tomorrow)
	r9 := "OSL-" + tag(tomorrow) + "-09"
	if n := scalar(t, db, "SELECT COUNT(*) FROM routes r JOIN vehicles v ON v.id=r.vehicle_id WHERE r.code=? AND v.plate='TR 20001' AND r.stops_total=38", r9); n != 1 {
		t.Errorf("%s is not 38 stops on TR 20001", r9)
	}
	if n := scalar(t, db, `SELECT COUNT(*) FROM stops a JOIN stops b ON b.route_id=a.route_id AND b.seq=a.seq+1 JOIN orders x ON x.id=a.order_id JOIN orders y ON y.id=b.order_id
		JOIN routes r ON r.id=a.route_id WHERE r.code=? AND x.id>y.id`, r9); n != 0 {
		t.Errorf("%s is not in order-number order", r9)
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM orders WHERE depot_id=1 AND due_on=? AND status='new'", tomorrow); n < 45 {
		t.Errorf("OSL tomorrow has %d unplanned orders", n)
	}
	for _, c := range []struct{ number, where string }{
		{"NF-100004", "weight_g=900000 AND needs_tail_lift=1 AND status='new' AND due_on='" + tomorrow + "'"},
		{"NF-100005", "weight_g=40000 AND cooled=1 AND status='new' AND due_on='" + tomorrow + "'"},
		{"NF-100003", "status='failed' AND due_on='" + today + "'"},
		{"NF-100006", "status='failed' AND attempts=3"},
		{"NF-100007", "status='delivered' AND pod_required=1"},
	} {
		if n := scalar(t, db, "SELECT COUNT(*) FROM orders WHERE number=? AND "+c.where, c.number); n != 1 {
			t.Errorf("%s is not as the fixtures table says (%s)", c.number, c.where)
		}
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM stops s JOIN orders o ON o.id=s.order_id WHERE o.number='NF-100006' AND s.status='failed'"); n != 3 {
		t.Errorf("NF-100006 has %d failed stops", n)
	}
	// vehicles and drivers
	if n := scalar(t, db, "SELECT COUNT(*) FROM vehicles WHERE plate='EL 10002' AND kind='electric_van' AND capacity_g=800000 AND cooled=0 AND range_km=200 AND depot_id=1"); n != 1 {
		t.Error("EL 10002 is not as the fixtures table says")
	}
	for _, plate := range []string{"EL 10001", "EL 10002"} {
		if n := scalar(t, db, "SELECT COUNT(*) FROM routes r JOIN vehicles v ON v.id=r.vehicle_id WHERE v.plate=? AND r.planned_on=?", plate, tomorrow); n != 0 {
			t.Errorf("%s has a route tomorrow", plate)
		}
	}
	if n := scalar(t, db, `SELECT COUNT(*) FROM maintenance_plans p JOIN vehicles v ON v.id=p.vehicle_id WHERE v.plate='EL 10001' AND p.basis='interval' AND p.active=1 AND p.next_due_on=?`, addDays(today, -12)); n != 1 {
		t.Error("EL 10001 has no interval plan overdue by 12 days")
	}
	if n := scalar(t, db, `SELECT COUNT(*) FROM drivers WHERE employee_no='9001' AND name='Fredrik Ledig' AND depot_id=1 AND licence='C' AND cold_chain=1`); n != 1 {
		t.Error("driver 9001 is missing")
	}
	if n := scalar(t, db, `SELECT COUNT(*) FROM shifts s JOIN drivers d ON d.id=s.driver_id WHERE d.employee_no='9001' AND s.starts_at>=?`, stamp(localInstant(today, 0))); n != 0 {
		t.Errorf("Fredrik has %d shifts", n)
	}
	if n := scalar(t, db, `SELECT COUNT(*) FROM routes r JOIN drivers d ON d.id=r.driver_id WHERE d.employee_no='9001' AND r.planned_on>=?`, today); n != 0 {
		t.Error("Fredrik has a route")
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM shifts WHERE driver_id=3 AND status='confirmed' AND ends_at=? AND starts_at<?", stamp(localInstant(today, 1320)), stamp(localInstant(today, 1320))); n != 1 {
		t.Errorf("Jonas's shift today ending 22:00: %d", n)
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM shifts WHERE driver_id=3 AND starts_at>=? AND starts_at<?", stamp(localInstant(tomorrow, 0)), stamp(localInstant(addDays(tomorrow, 1), 0))); n != 0 {
		t.Error("Jonas has a shift tomorrow")
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM shifts WHERE driver_id=4 AND status='planned' AND starts_at=? AND ends_at=?", stamp(localInstant(tomorrow, 360)), stamp(localInstant(tomorrow, 840))); n != 1 {
		t.Error("driver 4 has no planned 06:00-14:00 shift tomorrow")
	}
	// Ola and Kari have a route on both days.
	for _, d := range []string{today, tomorrow} {
		for _, id := range []int{1, 2} {
			if scalar(t, db, "SELECT COUNT(*) FROM routes WHERE driver_id=? AND planned_on=?", id, d) == 0 {
				t.Errorf("driver %d has no route on %s", id, d)
			}
		}
	}
	// No driver and no vehicle on two live routes of a day.
	for _, col := range []string{"driver_id", "vehicle_id"} {
		if n := scalar(t, db, "SELECT COUNT(*) FROM (SELECT "+col+" FROM routes WHERE status<>'cancelled' AND "+col+" IS NOT NULL GROUP BY "+col+",planned_on HAVING COUNT(*)>1)"); n != 0 {
			t.Errorf("%d %ss are on two routes of a day", n, col)
		}
	}
	// Orders follow their route: loading routes hold dispatched orders, published and draft routes planned ones.
	for st, os := range map[string]string{"loading": "dispatched", "published": "planned", "draft": "planned"} {
		if n := scalar(t, db, "SELECT COUNT(*) FROM orders o JOIN routes r ON r.id=o.route_id WHERE r.status=? AND o.status<>? AND r.planned_on>=?", st, os, today); n != 0 {
			t.Errorf("%d orders of %s routes are not %s", n, st, os)
		}
	}
}

func TestSeedFixtures(t *testing.T) {
	s, _ := seedInto(t, anchor, "small")
	checkFixtures(t, s, "2026-12-13", true)
}

func TestSeedEdgeCases(t *testing.T) {
	s, _ := seedInto(t, anchor, "small")
	db := s.db
	if n := scalar(t, db, "SELECT COUNT(*) FROM customers WHERE number='C-00001' AND LENGTH(name)=120"); n != 1 {
		t.Error("C-00001 has no 120-character name")
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM customers WHERE number='C-00002' AND name='Åse''s Blomster & Hagesenter'"); n != 1 {
		t.Error("C-00002 is missing")
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM customers WHERE number='C-00003' AND org_no='' AND contact='' AND phone='' AND email='' AND invoice_ref='' AND note=''"); n != 1 {
		t.Error("C-00003 has optional fields")
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM addresses a JOIN customers c ON c.id=a.customer_id WHERE c.number='C-00004'"); n < 12 {
		t.Errorf("C-00004 has %d addresses", n)
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM orders o JOIN customers c ON c.id=o.customer_id WHERE c.number='C-00004'"); n < 220 {
		t.Errorf("C-00004 has %d orders", n)
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM orders WHERE number='NF-100001' AND price_minor=0"); n != 1 {
		t.Error("NF-100001 has a price")
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM orders WHERE number='NF-100002' AND reference='=SUM(A1:A9)'"); n != 1 {
		t.Error("NF-100002 has no formula reference")
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM exceptions e JOIN orders o ON o.id=e.order_id WHERE o.number='NF-100003' AND e.kind='failedDelivery' AND e.status='open' AND e.due_at<?", stamp(localInstant("2026-12-13", 630))); n != 1 {
		t.Error("NF-100003 has no overdue failedDelivery exception")
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM drivers WHERE id=9 AND licence_expires_on=?", addDays("2026-12-13", 5)); n != 1 {
		t.Error("driver 9's licence does not expire in 5 days")
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM users WHERE email='former@fleet.test' AND active=0"); n != 1 {
		t.Error("former@fleet.test is active")
	}
	// NF-100007: oldest day, proof, recipient, 4+ tracking entries.
	if n := scalar(t, db, `SELECT COUNT(*) FROM orders o JOIN stops s ON s.order_id=o.id JOIN pod_files f ON f.stop_id=s.id
		WHERE o.number='NF-100007' AND s.recipient<>'' AND o.due_on=(SELECT MIN(due_on) FROM orders WHERE status='delivered')`); n < 1 {
		t.Error("NF-100007 has no proof or no recipient name on the oldest day")
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM order_events e JOIN orders o ON o.id=e.order_id WHERE o.number='NF-100007'"); n < 4 {
		t.Errorf("NF-100007 has %d tracking entries", n)
	}
}

func TestSeedEveryStatusAndKind(t *testing.T) {
	s, _ := seedInto(t, anchor, "small")
	for table, cols := range map[string]map[string][]string{
		"orders":            {"status": {"new", "planned", "dispatched", "out", "delivered", "failed", "returned", "on_hold", "cancelled"}, "service": {"delivery", "pickup"}, "priority": {"normal", "express", "critical"}},
		"routes":            {"status": {"draft", "published", "loading", "out", "completed", "cancelled"}},
		"stops":             {"status": {"pending", "delivered", "partial", "failed", "skipped"}},
		"shifts":            {"kind": {"regular", "standby"}, "status": {"planned", "confirmed", "worked", "cancelled"}},
		"driver_absences":   {"kind": {"vacation", "sick", "training"}},
		"exceptions":        {"status": {"open", "acknowledged", "resolved"}, "severity": {"low", "medium", "high"}},
		"maintenance_plans": {"kind": {"service", "cooling_unit", "tachograph", "tyres", "inspection"}, "basis": {"interval", "calendar"}},
		"work_orders":       {"kind": {"planned", "repair", "inspection"}, "status": {"open", "scheduled", "in_progress", "done", "cancelled"}},
		"order_messages":    {"channel": {"sms", "email"}, "template": {"planned", "outForDelivery", "delayed", "failed", "delivered"}},
		"pod_files":         {"kind": {"photo", "document"}},
	} {
		for col, values := range cols {
			for _, v := range values {
				if n := scalar(t, s.db, fmt.Sprintf("SELECT COUNT(*) FROM %s WHERE %s=?", table, col), v); n < 2 {
					t.Errorf("%s.%s = %s has %d rows, want 2+", table, col, v, n)
				}
			}
		}
	}
	for _, kind := range []string{"failedDelivery", "addressProblem", "refused", "damaged", "lateRisk", "vehicleBreakdown", "driverAbsent", "vehicleUnavailable", "missingProof"} {
		if n := scalar(t, s.db, "SELECT COUNT(*) FROM exceptions WHERE kind=?", kind); n < 1 {
			t.Errorf("no %s exception", kind)
		}
	}
}

// checkPlannedFixtures asserts the fixtures computeSchedule makes: a draft tomorrow in OSL with
// 2+ late stops (-03) and a draft with dailyDriving and a planned break (-04), from the plan
// computed now and from the stored totals.
func checkPlannedFixtures(t *testing.T, db querier, tomorrow string) {
	t.Helper()
	plan := func(code string) Plan {
		var id int64
		if err := db.QueryRow("SELECT id FROM routes WHERE code=? AND status='draft' AND depot_id=1", code).Scan(&id); err != nil {
			t.Fatalf("draft %s: %v", code, err)
		}
		in, err := loadPlanInput(db, id)
		if err != nil {
			t.Fatal(err)
		}
		return computeSchedule(in)
	}
	r3, r4 := "OSL-"+tag(tomorrow)+"-03", "OSL-"+tag(tomorrow)+"-04"
	if p := plan(r3); p.LateStops < 2 || codes(p)["late"] < 2 {
		t.Errorf("%s has %d late stops", r3, p.LateStops)
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM routes WHERE code=? AND late_stops>=2", r3); n != 1 {
		t.Errorf("%s does not store 2+ late stops", r3)
	}
	p := plan(r4)
	if codes(p)["dailyDriving"] != 1 || p.BreakMin == 0 || p.DriveMin <= 540 {
		t.Errorf("%s drives %d min with %d min of break: %v", r4, p.DriveMin, p.BreakMin, p.Violations)
	}
	if n := scalar(t, db, "SELECT COUNT(*) FROM routes WHERE code=? AND planned_drive_min=? AND planned_break_min>0 AND hard_violations>0", r4, p.DriveMin); n != 1 {
		t.Errorf("%s does not store its driving, break and hard violation", r4)
	}
}

// TestSeedInvariants runs checkInvariants on the small seed and shows that each check finds a
// break made on purpose.
func TestSeedInvariants(t *testing.T) {
	app := newServer(t)
	db := app.store.db
	if broken := checkInvariants(db); len(broken) > 0 {
		t.Fatalf("invariants: %v", broken)
	}
	breaks := []string{
		"UPDATE stops SET seq=seq+5 WHERE id=(SELECT MIN(id) FROM stops)",
		"UPDATE stops SET attempt=0 WHERE id=(SELECT MIN(id) FROM stops WHERE attempt=1)",
		"UPDATE routes SET driver_id=(SELECT driver_id FROM routes r2 WHERE r2.planned_on=routes.planned_on AND r2.id<>routes.id AND r2.driver_id IS NOT NULL AND r2.status<>'cancelled' LIMIT 1) WHERE id=(SELECT MIN(id) FROM routes WHERE status='completed')",
		"UPDATE routes SET hard_violations=1 WHERE id=(SELECT MIN(id) FROM routes WHERE status='published')",
		"UPDATE routes SET peak_g=100000000 WHERE id=(SELECT MIN(id) FROM routes WHERE status='out')",
		"UPDATE orders SET delivered_at=NULL WHERE id=(SELECT MIN(id) FROM orders WHERE status='delivered')",
		"UPDATE routes SET stops_total=stops_total+1 WHERE id=(SELECT MIN(id) FROM routes)",
		"UPDATE daily_stats SET stops=stops+1 WHERE rowid=(SELECT MIN(rowid) FROM daily_stats)",
		"UPDATE orders SET route_id=NULL WHERE id=(SELECT order_id FROM stops WHERE status='pending' LIMIT 1)",
	}
	for _, q := range breaks {
		tx, err := db.Begin()
		if err != nil {
			t.Fatal(err)
		}
		if _, err := tx.Exec(q); err != nil {
			_ = tx.Rollback()
			t.Fatalf("%s: %v", q, err)
		}
		if len(checkInvariants(tx)) == 0 {
			t.Errorf("no invariant broken by %s", q)
		}
		_ = tx.Rollback()
	}
}

// TestDemoPreconditions seeds seven consecutive days and asserts every precondition of the
// demo, the planned ones (late stops, daily driving) included.
func TestDemoPreconditions(t *testing.T) {
	for i := 0; i < 7; i++ {
		today := anchor.AddDate(0, 0, i)
		day := today.Format("2006-01-02")
		s, _ := seedInto(t, today, "small")
		t.Run(day+" "+today.Weekday().String(), func(t *testing.T) {
			checkFixtures(t, s, day, true)
			for _, email := range []string{"dana@fleet.test", "ola@fleet.test", "kari@fleet.test", "mona@fleet.test"} {
				if scalar(t, s.db, "SELECT COUNT(*) FROM users WHERE email=? AND active=1", email) != 1 {
					t.Errorf("user %s", email)
				}
			}
			if n := scalar(t, s.db, "SELECT COUNT(*) FROM klar_saved_views v JOIN users u ON u.id=v.user_id WHERE u.email='dana@fleet.test'"); n != 3 {
				t.Errorf("Dana has %d saved views", n)
			}
			if n := scalar(t, s.db, "SELECT COUNT(*) FROM exceptions WHERE status='open'"); n < 5 {
				t.Errorf("%d open exceptions", n)
			}
			if n := scalar(t, s.db, "SELECT COUNT(*) FROM klar_notifications n JOIN users u ON u.id=n.user_id WHERE u.email='dana@fleet.test' AND n.read_at IS NULL"); n < 3 {
				t.Errorf("Dana has %d unread notifications", n)
			}
		})
	}
}

// TestSeedFullNumbers seeds the full size once and prints seconds and megabytes.
func TestSeedFullNumbers(t *testing.T) {
	if testing.Short() {
		t.Skip("the full seed takes minutes under load")
	}
	today := time.Date(2026, 12, 14, 0, 0, 0, 0, time.UTC)
	s, took := seedInto(t, today, "full")
	var pages, size int
	_ = s.db.QueryRow("PRAGMA page_count").Scan(&pages)
	_ = s.db.QueryRow("PRAGMA page_size").Scan(&size)
	t.Logf("full seed: %s, %.1f MB, %d stops, %d orders, %d routes, %d events, %d messages, %d exceptions, %d audit rows",
		took, float64(pages)*float64(size)/1e6, s.count("stops"), s.count("orders"), s.count("routes"), s.count("order_events"), s.count("order_messages"), s.count("exceptions"), s.count("klar_audit"))
	if n := s.count("stops"); n < 100000 {
		t.Fatalf("%d stops, want 100 000+", n)
	}
	checkFixtures(t, s, "2026-12-14", false)
}
