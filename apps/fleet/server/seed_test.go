package main

import (
	"crypto/sha256"
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func scalar(t *testing.T, db querier, query string, args ...any) int {
	t.Helper()
	var n int
	if err := db.QueryRow(query, args...).Scan(&n); err != nil {
		t.Fatalf("%s: %v", query, err)
	}
	return n
}

func seedInto(t *testing.T, today time.Time, size string) (*Store, time.Duration) {
	t.Helper()
	store, err := openStore(filepath.Join(t.TempDir(), "fleet.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.db.Close() })
	began := time.Now()
	if err := seedDemo(store, today, size); err != nil {
		t.Fatal(err)
	}
	return store, time.Since(began)
}

func fingerprint(t *testing.T, s *Store) string {
	t.Helper()
	h := sha256.New()
	for _, q := range []string{
		"SELECT number||status||due_on||weight_g||COALESCE(delivery_code,'')||COALESCE(route_id,0)||attempts FROM orders ORDER BY id",
		"SELECT route_id||'/'||seq||status||planned_arrival_at||late_min||attempt FROM stops ORDER BY id",
		"SELECT code||status||planned_km_x10||stops_total FROM routes ORDER BY id",
		"SELECT name||street FROM customers c JOIN addresses a ON a.customer_id=c.id ORDER BY a.id",
	} {
		rows, err := s.db.Query(q)
		if err != nil {
			t.Fatal(err)
		}
		for rows.Next() {
			var v string
			_ = rows.Scan(&v)
			h.Write([]byte(v))
		}
		rows.Close()
	}
	return fmt.Sprintf("%x", h.Sum(nil))
}

func TestMigrateFromSeededOldVersion(t *testing.T) {
	path := filepath.Join(t.TempDir(), "old.sqlite")
	old := openUpTo(t, path, 4)
	for _, q := range []string{
		"INSERT INTO depots(code,name,city) VALUES('OSL','Oslo','Oslo')",
		"INSERT INTO users(id,email,name,role,password,created_at) VALUES(1,'a@fleet.test','A','admin','pbkdf2$1$00$00','2026-01-01T00:00:00Z')",
		"INSERT INTO sessions(token_hash,user_id,created_at,expires_at) VALUES('h',1,'2026-01-01T00:00:00Z','2026-01-02T00:00:00Z')",
		"INSERT INTO user_depots(user_id,depot_id) VALUES(1,1)",
		"INSERT INTO vehicles(plate,depot_id,kind,capacity_kg,status,odometer_km,next_service_on,created_at,updated_at) VALUES('AB 12345',1,'van',900,'available',1,'2026-12-01','x','x')",
		"INSERT INTO drivers(name,licence,phone,depot_id) VALUES('D','B','1',1)",
		"INSERT INTO routes(code,depot_id,driver_id,vehicle_id,planned_on,status,created_at) VALUES('R1',1,1,1,'2026-12-01','completed','x')",
		"INSERT INTO orders(number,customer,address,city,depot_id,status,window_start,window_end,weight_kg,priority,created_at,updated_at) VALUES('FL-1','C','A','Oslo',1,'planned','a','b',1,'normal','x','x')",
		"INSERT INTO stops(order_id,route_id,seq,status) VALUES(1,1,1,'pending')",
		"INSERT INTO audit_log(at,user_name,action,entity) VALUES('x','A','x','x')",
	} {
		if _, err := old.DB().Exec(q); err != nil {
			t.Fatalf("%s: %v", q, err)
		}
	}
	old.Close()
	s, err := openStore(path)
	if err != nil {
		t.Fatalf("migrating a seeded version 4: %v", err)
	}
	defer s.db.Close()
	for _, table := range []string{"users", "klar_sessions", "klar_audit", "user_depots", "depots", "orders", "stops", "routes", "vehicles", "drivers"} {
		if n := s.count(table); n != 0 {
			t.Fatalf("%s still has %d rows", table, n)
		}
	}
	if scalar(t, s.db, "SELECT COUNT(*) FROM areas")+scalar(t, s.db, "SELECT COUNT(*) FROM daily_stats") != 0 {
		t.Fatal("new tables are not empty")
	}
	if err := seedDemo(s, anchor, "small"); err != nil {
		t.Fatalf("seeding after the migration: %v", err)
	}
	if s.count("users") != 10 {
		t.Fatalf("users after seed: %d", s.count("users"))
	}
}

// Migration 6 moves the audit rows to klar_audit and loses none; the old tables go.
func TestKlarTablesMigrationKeepsTheAudit(t *testing.T) {
	path := filepath.Join(t.TempDir(), "old.sqlite")
	old := openUpTo(t, path, 5)
	for _, q := range []string{
		"INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES('2026-12-01T10:00:00Z',1,'A','order.create','order',7,'Created','{\"a\":1}','k-1')",
		"INSERT INTO audit_log(at,user_name,action,entity,summary) VALUES('2026-12-02T10:00:00Z','System','route.publish','route','Published')",
	} {
		if _, err := old.DB().Exec(q); err != nil {
			t.Fatalf("%s: %v", q, err)
		}
	}
	old.Close()
	s, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	if n := scalar(t, s.db, "SELECT COUNT(*) FROM klar_audit WHERE (entity_id=7 AND idempotency_key='k-1' AND detail='{\"a\":1}') OR (entity_id=0 AND user_id IS NULL AND action='route.publish')"); n != 2 {
		t.Fatalf("%d of the 2 audit rows arrived intact", n)
	}
	for _, gone := range []string{"audit_log", "sessions", "idempotency"} {
		if _, err := s.db.Exec("SELECT 1 FROM " + gone); err == nil {
			t.Fatalf("the old table %s is still there", gone)
		}
	}
}

func TestSeedSmallIsDeterministic(t *testing.T) {
	a, took := seedInto(t, anchor, "small")
	b, _ := seedInto(t, anchor, "small")
	t.Logf("small seed: %d orders, %d routes, %d stops, %d shifts in %s", a.count("orders"), a.count("routes"), a.count("stops"), a.count("shifts"), took)
	if fingerprint(t, a) != fingerprint(t, b) {
		t.Fatal("the same today and size gave different data")
	}
	if c, _ := seedInto(t, anchor.AddDate(0, 0, 1), "small"); fingerprint(t, a) == fingerprint(t, c) {
		t.Fatal("another day gave the same data")
	}
	if n := a.count("stops"); n > 900 || n < 200 {
		t.Fatalf("stops: %d", n)
	}
	if n := a.count("routes"); n > 95 || n < 40 {
		t.Fatalf("routes: %d", n)
	}
	if took > 5*time.Second {
		t.Fatalf("the small seed took %s (aim: under 1 s)", took)
	}
	// 7 areas of plan section 3 plus OSL's long-haul area of the fixture OSL-<tomorrow>-04 (seed_recent.go)
	for table, want := range map[string]int{"depots": 2, "areas": 8, "drivers": 12, "vehicles": 10, "customers": 40} {
		if a.count(table) != want {
			t.Fatalf("%s: %d, want %d", table, a.count(table), want)
		}
	}
	if n := a.count("orders"); n < 450 || n > 1000 {
		t.Fatalf("orders: %d", n)
	}
	if n := a.count("addresses"); n < 100 || n > 170 {
		t.Fatalf("addresses: %d", n)
	}
	if scalar(t, a.db, "SELECT COUNT(*) FROM areas WHERE kind='urban'") != 6 {
		t.Fatal("want 6 urban areas")
	}
	// Every address is placed, every stop belongs to a route and an order, daily_stats agrees with the stops.
	if scalar(t, a.db, "SELECT COUNT(*) FROM addresses WHERE area_id IS NULL OR (x_m=0 AND y_m=0)") != 0 {
		t.Fatal("an address has no position")
	}
	if got, want := scalar(t, a.db, "SELECT SUM(stops) FROM daily_stats"), a.count("stops"); got != want {
		t.Fatalf("daily_stats counts %d stops, the table has %d", got, want)
	}
	if scalar(t, a.db, "SELECT COUNT(*) FROM routes r WHERE stops_total<>(SELECT COUNT(*) FROM stops s WHERE s.route_id=r.id)") != 0 {
		t.Fatal("stops_total is not the count")
	}
	if scalar(t, a.db, "SELECT COUNT(*) FROM routes WHERE status<>'draft' AND (hard_violations<>0 OR peak_g>(SELECT capacity_g FROM vehicles v WHERE v.id=vehicle_id))") != 0 {
		t.Fatal("a seeded route breaks its vehicle's capacity")
	}
	for _, status := range []string{"new", "planned", "out", "delivered", "failed"} { // dispatched is F4's staging
		if scalar(t, a.db, "SELECT COUNT(*) FROM orders WHERE status=?", status) == 0 {
			t.Fatalf("no order is %s", status)
		}
	}
	// Valid organisation numbers (mod 11) on every customer that has one.
	rows, _ := a.db.Query("SELECT org_no FROM customers WHERE org_no<>''")
	defer rows.Close()
	for rows.Next() {
		var org string
		_ = rows.Scan(&org)
		sum := 0
		for i, w := range []int{3, 2, 7, 6, 5, 4, 3, 2} {
			sum += int(org[i]-'0') * w
		}
		check := (11 - sum%11) % 11
		if len(org) != 9 || check != int(org[8]-'0') {
			t.Fatalf("organisation number %s is not valid", org)
		}
	}
}

func TestSeedOnSundayHasRoutesToday(t *testing.T) {
	app := newEmptyServer(t)
	sunday := time.Date(2026, 12, 13, 0, 0, 0, 0, time.UTC)
	if sunday.Weekday() != time.Sunday {
		t.Fatal("the test date is not a Sunday")
	}
	if err := seedDemo(app.store, sunday, "small"); err != nil {
		t.Fatal(err)
	}
	for _, day := range []string{"2026-12-13", "2026-12-14"} {
		if n := scalar(t, app.store.db, "SELECT COUNT(*) FROM routes WHERE planned_on=? AND depot_id=1", day); n < 2 {
			t.Fatalf("%s has %d routes in OSL", day, n)
		}
	}
	// Ordinary Sundays before today - 2 have none.
	if n := scalar(t, app.store.db, "SELECT COUNT(*) FROM routes WHERE planned_on='2026-12-06'"); n != 0 {
		t.Fatalf("the Sunday a week ago has %d routes", n)
	}
	// Ola and Kari have a route every day that has routes at all.
	if n := scalar(t, app.store.db, "SELECT COUNT(DISTINCT planned_on) FROM routes WHERE driver_id=1"); n != scalar(t, app.store.db, "SELECT COUNT(DISTINCT planned_on) FROM routes WHERE depot_id=1") {
		t.Fatalf("Ola works %d of the OSL days", n)
	}
}

func TestLegIsSymmetricAndRounded(t *testing.T) {
	r := defaultRules()
	a, b := point{0, 0}, point{1000, 0}
	m1, t1 := leg(a, b, r)
	m2, t2 := leg(b, a, r)
	if m1 != m2 || t1 != t2 {
		t.Fatalf("not symmetric: %d/%d and %d/%d", m1, t1, m2, t2)
	}
	if m1 != 1300 || t1 != 4 { // 1000 m x 130 %, 22 km/h: 3.5 minutes rounded up
		t.Fatalf("1 km leg: %d m, %d min", m1, t1)
	}
	if m, min := leg(point{0, 0}, point{3000, 4000}, r); m != 6500 || min != 12 { // 5 km x 1.3, 35 km/h
		t.Fatalf("5 km leg: %d m, %d min", m, min)
	}
	if m, min := leg(point{0, 0}, point{20000, 0}, r); m != 26000 || min != 26 {
		t.Fatalf("20 km leg: %d m, %d min", m, min)
	}
	if m, min := leg(a, a, r); m != 0 || min != 1 {
		t.Fatalf("zero leg: %d m, %d min", m, min)
	}
	if m, _ := leg(point{0, 0}, point{1, 1}, r); m != 2 { // 1.414 x 1.3 = 1.84
		t.Fatalf("rounding: %d", m)
	}
}

func TestPlaceAddressIsDeterministic(t *testing.T) {
	app := newServer(t)
	db := app.store.db
	var depot int64
	_ = db.QueryRow("SELECT id FROM depots WHERE code='OSL'").Scan(&depot)
	a1, x1, y1, err := placeAddress(db, depot, "0350", "Storgata 5")
	if err != nil {
		t.Fatal(err)
	}
	a2, x2, y2, _ := placeAddress(db, depot, "0350", "  STORGATA 5 ")
	if a1 != a2 || x1 != x2 || y1 != y2 {
		t.Fatal("the same street landed on another spot")
	}
	if _, x3, y3, _ := placeAddress(db, depot, "0350", "Storgata 6"); x3 == x1 && y3 == y1 {
		t.Fatal("two streets share a spot")
	}
	var cx, cy, radius int
	_ = db.QueryRow("SELECT cx_m,cy_m,radius_m FROM areas WHERE id=?", a1).Scan(&cx, &cy, &radius)
	if dx, dy := x1-cx, y1-cy; dx*dx+dy*dy > (radius+1)*(radius+1) {
		t.Fatal("the spot is outside the area")
	}
	// The seed used the same function: every seeded address is where placeAddress puts it.
	rows, err := db.Query("SELECT street,postal_code,depot_id,area_id,x_m,y_m FROM addresses")
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	for rows.Next() {
		var street, postal string
		var d, area int64
		var x, y int
		_ = rows.Scan(&street, &postal, &d, &area, &x, &y)
		if ga, gx, gy, err := placeAddress(db, d, postal, street); err != nil || ga != area || gx != x || gy != y {
			t.Fatalf("%s %s is not where placeAddress puts it", street, postal)
		}
	}
}

func TestAddressOutsideAreasIs422(t *testing.T) {
	app := newServer(t)
	var depot int64
	_ = app.store.db.QueryRow("SELECT id FROM depots WHERE code='OSL'").Scan(&depot)
	_, _, _, err := placeAddress(app.store.db, depot, "9990", "Storgata 5")
	var problem *apiErr
	if !errors.As(err, &problem) || problem.Status != 422 || problem.Fields["postalCode"] == "" {
		t.Fatalf("want a 422 on postalCode, got %v", err)
	}
	if !strings.Contains(problem.Fields["postalCode"], "Nordfrakt does not deliver to 9990 from Oslo") {
		t.Fatalf("message: %s", problem.Fields["postalCode"])
	}
}
