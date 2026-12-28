package main

import (
	"testing"
	"time"
)

// rollBy moves the clock of a fresh server by days and rolls the database forward.
func rollBy(t *testing.T, app *testApp, days int) string {
	t.Helper()
	now := testNow.AddDate(0, 0, days)
	app.srv.clock = func() time.Time { return now }
	if err := app.srv.rollForward(now); err != nil {
		t.Fatalf("roll forward %d days: %v", days, err)
	}
	return now.In(osloZone()).Format("2006-01-02")
}

func rowTotal(app *testApp) int64 {
	var n int64
	for _, table := range []string{"orders", "stops", "routes", "shifts", "klar_audit", "order_events", "order_messages", "exceptions", "klar_notifications"} {
		n += app.one("SELECT COUNT(*) FROM " + table)
	}
	return n
}

// TestRollForwardThirtyDays: a database seeded thirty days ago gets the thirty days: no broken
// invariant, a bounded exception queue, routes on the working days, no route that needs a shift
// it does not have, and growth of rows per day well under 600.
func TestRollForwardThirtyDays(t *testing.T) {
	app := newServer(t)
	before := rowTotal(app)
	today := rollBy(t, app, 30)
	if bad := checkInvariants(app.store.db); len(bad) > 0 {
		t.Fatalf("invariants broken: %v", bad)
	}
	var rolled string
	if err := app.store.db.QueryRow("SELECT value FROM meta WHERE key='rolled_to'").Scan(&rolled); err != nil || rolled != today {
		t.Fatalf("rolled_to is %q, want %s (%v)", rolled, today, err)
	}
	if n := app.one("SELECT COUNT(*) FROM exceptions WHERE status<>'resolved'"); n > 36 {
		t.Errorf("%d open exceptions", n)
	}
	for i := 1; i <= 30; i++ {
		day := addDays("2026-12-13", i)
		if mustDate(day).Weekday() == time.Sunday {
			continue
		}
		if n := app.one("SELECT COUNT(*) FROM routes WHERE planned_on=? AND status<>'cancelled'", day); n == 0 {
			t.Errorf("no route on %s", day)
		}
		if n := app.one("SELECT COUNT(*) FROM routes WHERE planned_on=? AND status IN ('completed','out') AND stops_total>0", day); n == 0 && day < today {
			t.Errorf("no completed route on %s", day)
		}
	}
	if n := app.one("SELECT COUNT(*) FROM routes WHERE status IN ('published','loading','out','completed') AND driver_id IS NOT NULL AND shift_id IS NULL AND planned_on>?", "2026-12-13"); n != 0 {
		t.Errorf("%d routes have a driver and no shift", n)
	}
	if n := app.one("SELECT COUNT(*) FROM routes WHERE planned_on<? AND status IN ('draft','published','loading','out')", today); n != 0 {
		t.Errorf("%d routes of past days are not finished", n)
	}
	if n := app.one("SELECT COUNT(*) FROM shifts WHERE driver_id=1 AND starts_at>=?", stamp(localInstant(today, 0))); n == 0 {
		t.Error("the shifts were not extended")
	}
	if growth := (rowTotal(app) - before) / 30; growth >= 600 {
		t.Errorf("%d rows per day", growth)
	}
	// rolling again on the same day changes nothing
	again := rowTotal(app)
	now := testNow.AddDate(0, 0, 30)
	if err := app.srv.rollForward(now); err != nil || rowTotal(app) != again {
		t.Errorf("second roll: %v, rows %d -> %d", err, again, rowTotal(app))
	}
}

// TestRollForwardKeepsDemoPreconditions: on each of the next seven days the Oslo depot has a free
// bay, a published route with a shift that is only planned, and a draft tomorrow (with late stops when the plan has any);
// Dana has unread notifications.
func TestRollForwardKeepsDemoPreconditions(t *testing.T) {
	for n := 1; n <= 7; n++ {
		app := newServer(t)
		today := rollBy(t, app, n)
		tomorrow := nextDay(today)
		name := today + " " + mustDate(today).Weekday().String()
		if bad := checkInvariants(app.store.db); len(bad) > 0 {
			t.Fatalf("%s: invariants broken: %v", name, bad)
		}
		if free := app.one("SELECT d.loading_bays-(SELECT COUNT(*) FROM routes r WHERE r.depot_id=d.id AND r.planned_on=? AND r.status='loading') FROM depots d WHERE d.code='OSL'", today); free < 1 {
			t.Errorf("%s: no free bay at OSL", name)
		}
		// a Sunday has no shifts to plan on, so it has no routes either
		sunday := mustDate(today).Weekday() == time.Sunday
		if c := app.one(`SELECT COUNT(*) FROM routes r JOIN depots d ON d.id=r.depot_id JOIN shifts s ON s.id=r.shift_id
			WHERE d.code='OSL' AND r.planned_on=? AND r.status='published' AND s.status='planned'`, today); c < 1 && !sunday {
			t.Errorf("%s: no published route with a planned shift at OSL", name)
		}
		if c := app.one(`SELECT COUNT(*) FROM routes r JOIN depots d ON d.id=r.depot_id WHERE d.code='OSL' AND r.planned_on=? AND r.status='draft' AND r.stops_total>0`, tomorrow); c < 1 {
			t.Errorf("%s: no draft tomorrow at OSL", name)
		}
		if c := app.one("SELECT COUNT(*) FROM klar_notifications n JOIN users u ON u.id=n.user_id WHERE u.email='dana@fleet.test' AND n.read_at IS NULL"); c < 3 {
			t.Errorf("%s: Dana has %d unread notifications", name, c)
		}
	}
}
