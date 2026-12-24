package main

import (
	"database/sql"
	"fmt"
	"hash/fnv"
	"math/rand/v2"
	"time"
)

// The day roll (plan section 6.3, F20). A database seeded days ago, or a server left running past
// midnight, gets the days it missed: for each day after meta.rolled_to it plans the day as a
// dispatcher would have, plays its runs and moves on, so that today is a believable working day.
// It runs at startup with --simulate and when the ticker sees the date change. Every request it
// makes goes through the handlers as System; the runs of a past day are written by dayroll_runs.go.

const (
	rollAhead      = 14 // shifts are kept this many days ahead
	rollConfirm    = 2  // shifts this close are confirmed
	rollOrdersDays = 7  // unplanned orders are kept this many days ahead
	rollKeepOpen   = 6  // open exceptions kept per depot
)

// rollForward brings the database to the local date of now. It does nothing when the database
// is already rolled to that date or has no `rolled_to` (it was not seeded).
func (s *Server) rollForward(now time.Time) error {
	db := s.store.db
	today := now.In(osloZone()).Format("2006-01-02")
	var rolled string
	if err := db.QueryRow("SELECT value FROM meta WHERE key='rolled_to'").Scan(&rolled); err != nil {
		if err == sql.ErrNoRows {
			return nil
		}
		return err
	}
	if rolled >= today {
		return nil
	}
	sim, err := s.newSimulator()
	if err != nil {
		return err
	}
	h := fnv.New64a()
	_, _ = h.Write([]byte(today))
	rng := rand.New(rand.NewPCG(h.Sum64(), 20))
	defer s.pinned.Store(nil)
	for day := rolled; day < today; day = nextDay(day) {
		// the day before has passed whatever its state; the day itself is rebuilt at its morning
		if day == rolled {
			pin := localInstant(day, 23*60)
			s.pinned.Store(&pin)
			if err := sim.session(pin); err != nil {
				return err
			}
			if err := sim.finishDay(day, nextDay(day), pin, rng); err != nil {
				return err
			}
		}
		d := nextDay(day)
		at := now
		if d < today {
			at = localInstant(d, 6*60+30)
			s.pinned.Store(&at)
		} else {
			s.pinned.Store(nil)
		}
		if err := sim.session(at); err != nil {
			return err
		}
		if err := sim.openDay(d, at, d == today, rng); err != nil {
			return fmt.Errorf("day roll %s: %w", d, err)
		}
		if d < today {
			if err := sim.finishDay(d, nextDay(d), localInstant(d, 23*60), rng); err != nil {
				return err
			}
		}
		if _, err := db.Exec("INSERT OR REPLACE INTO meta(key,value) VALUES('rolled_to',?)", d); err != nil {
			return err
		}
	}
	return sim.announceRoll(today, now)
}

// openDay sets up one day at its morning: shifts, orders, plans, and for today the runs that
// have started and the fixture conditions of the demo.
func (m *simulator) openDay(day string, now time.Time, last bool, rng *rand.Rand) error {
	db := m.s.store.db
	if _, err := db.Exec("UPDATE shifts SET status='worked',version=version+1,updated_at=? WHERE status IN ('planned','confirmed') AND ends_at<?", stamp(now), stamp(now)); err != nil {
		return err
	}
	if err := extendShifts(db, day, now); err != nil {
		return err
	}
	if err := m.rollStanding(day); err != nil {
		return err
	}
	if err := m.topUpOrders(day, now, rng); err != nil {
		return err
	}
	depots, err := idsOf(db, "SELECT id FROM depots ORDER BY id")
	if err != nil {
		return err
	}
	for _, depot := range depots {
		for _, d := range []string{day, nextDay(day)} {
			if err := m.planMissing(depot, d); err != nil {
				return err
			}
		}
	}
	if err := m.keepFixtures(day, last); err != nil {
		return err
	}
	if last {
		if err := m.stageToday(day, now, rng); err != nil {
			return err
		}
	}
	if err := resolveStale(db, now, m.userID); err != nil {
		return err
	}
	return notifyDue(db, day, now)
}

// extendShifts gives every driver the shifts of the weekdays the driver worked in at least two
// of the last four weeks, up to 14 days ahead; the ones within two days are confirmed.
func extendShifts(db querier, today string, now time.Time) error {
	drivers, err := idsOf(db, "SELECT id FROM drivers WHERE active=1 ORDER BY id")
	if err != nil {
		return err
	}
	from := stamp(localInstant(addDays(today, -28), 0))
	until := stamp(localInstant(today, 0))
	type pattern struct{ start, end, brk, count int }
	for _, dr := range drivers {
		rows, err := db.Query(`SELECT depot_id,starts_at,ends_at,break_min FROM shifts WHERE driver_id=? AND status<>'cancelled' AND kind<>'overtime' AND starts_at>=? AND starts_at<? ORDER BY starts_at`, dr, from, until)
		if err != nil {
			return err
		}
		byDay := map[time.Weekday]*pattern{}
		var depot int64
		for rows.Next() {
			var starts, ends string
			var brk int
			if err := rows.Scan(&depot, &starts, &ends, &brk); err != nil {
				rows.Close()
				return err
			}
			st, _ := time.Parse(time.RFC3339, starts)
			day := st.In(osloZone()).Format("2006-01-02")
			wd := mustDate(day).Weekday()
			p := byDay[wd]
			if p == nil {
				p = &pattern{}
				byDay[wd] = p
			}
			p.start, p.end, p.brk, p.count = localMinOn(day, starts), localMinOn(day, ends), brk, p.count+1
		}
		rows.Close()
		if len(byDay) == 0 {
			continue
		}
		for n := 0; n <= rollAhead; n++ {
			day := addDays(today, n)
			p := byDay[mustDate(day).Weekday()]
			if p == nil || p.count < 2 {
				continue
			}
			var have int
			if err := db.QueryRow(`SELECT (SELECT COUNT(*) FROM shifts WHERE driver_id=? AND status<>'cancelled' AND starts_at>=? AND starts_at<?)
				+(SELECT COUNT(*) FROM driver_absences WHERE driver_id=? AND from_on<=? AND to_on>=?)`,
				dr, stamp(localInstant(day, 0)), stamp(localInstant(nextDay(day), 0)), dr, day, day).Scan(&have); err != nil {
				return err
			}
			if have > 0 {
				continue
			}
			status := "planned"
			if n <= rollConfirm {
				status = "confirmed"
			}
			if _, err := db.Exec(`INSERT INTO shifts(driver_id,depot_id,vehicle_id,starts_at,ends_at,kind,status,break_min,created_at,updated_at) VALUES(?,?,NULL,?,?,'regular',?,?,?,?)`,
				dr, depot, stamp(localInstant(day, p.start)), stamp(localInstant(day, p.end)), status, p.brk, stamp(now), stamp(now)); err != nil {
				return err
			}
		}
	}
	return nil
}

// topUpOrders keeps each depot's unplanned orders for the next seven days at about four fifths of
// what the depot has had per working day lately (a fifth on Sundays, a third on Saturdays).
func (m *simulator) topUpOrders(today string, now time.Time, rng *rand.Rand) error {
	db := m.s.store.db
	depots, err := idsOf(db, "SELECT id FROM depots ORDER BY id")
	if err != nil {
		return err
	}
	for _, depot := range depots {
		var avg float64
		if err := db.QueryRow(`SELECT COALESCE(COUNT(*)*1.0/NULLIF(COUNT(DISTINCT due_on),0),8) FROM orders WHERE depot_id=? AND due_on>=? AND due_on<? AND status<>'cancelled'`,
			depot, addDays(today, -14), today).Scan(&avg); err != nil {
			return err
		}
		sites, err := idsOf(db, "SELECT id FROM addresses WHERE kind='site' AND active=1 AND depot_id=? ORDER BY id", depot)
		if err != nil || len(sites) == 0 {
			if err != nil {
				return err
			}
			continue
		}
		for n := 0; n <= rollOrdersDays; n++ {
			day := addDays(today, n)
			target := int(avg * 0.8)
			switch mustDate(day).Weekday() {
			case time.Sunday:
				target /= 5
			case time.Saturday:
				target /= 3
			}
			var have int
			if err := db.QueryRow("SELECT COUNT(*) FROM orders WHERE depot_id=? AND due_on=? AND status<>'cancelled'", depot, day).Scan(&have); err != nil {
				return err
			}
			for i := 0; have+i < target && i < 150; i++ {
				if err := m.dayOrder(sites[rng.IntN(len(sites))], depot, day, rng); err != nil {
					return err
				}
			}
		}
	}
	return nil
}

// dayOrder creates one ordinary order through the handler.
func (m *simulator) dayOrder(address, depot int64, day string, rng *rand.Rand) error {
	var customer int64
	if err := m.s.store.db.QueryRow("SELECT customer_id FROM addresses WHERE id=?", address).Scan(&customer); err != nil {
		return err
	}
	from := []int{8 * 60, 10 * 60, 12 * 60, 13 * 60}[rng.IntN(4)]
	priority := "normal"
	if rng.IntN(10) == 0 {
		priority = "express"
	}
	_, _, err := m.call("POST", "/api/orders", map[string]any{
		"customerId": customer, "addressId": address, "depotId": depot, "recipientName": fmt.Sprintf("Mottaker %d", rng.IntN(900)+100), "recipientPhone": "+47 900 00 000",
		"language": "nb", "service": "delivery", "dueOn": day, "windowFromMin": from, "windowToMin": from + 240, "priority": priority,
		"weightG": 2000 + rng.IntN(20)*1000, "volumeL": 10 + rng.IntN(40), "parcels": 1 + rng.IntN(3), "cooled": false, "needsTailLift": false,
		"podRequired": false, "codeRequired": false, "codMinor": 0, "priceMinor": 9900 + rng.IntN(20)*500,
		"reference": simReferences[rng.IntN(len(simReferences))], "instructions": "",
	})
	return err
}

// planMissing plans a day for a depot that has no route on it: suggest, then publish what is feasible.
func (m *simulator) planMissing(depot int64, day string) error {
	db := m.s.store.db
	var routes, orders int
	if err := db.QueryRow("SELECT COUNT(*) FROM routes WHERE depot_id=? AND planned_on=? AND status<>'cancelled'", depot, day).Scan(&routes); err != nil {
		return err
	}
	if routes > 0 {
		return nil
	}
	if err := db.QueryRow("SELECT COUNT(*) FROM orders WHERE depot_id=? AND due_on=? AND status='new'", depot, day).Scan(&orders); err != nil || orders == 0 {
		return err
	}
	if _, _, err := m.call("POST", "/api/plan/"+day+"/suggest", map[string]any{"depotId": depot}); err != nil {
		return err
	}
	_, _, err := m.call("POST", "/api/plan/"+day+"/publish", map[string]any{"depotId": depot})
	return err
}

// stageToday sends out the published routes of today whose departure has passed and records the
// stops that were due before now.
func (m *simulator) stageToday(day string, now time.Time, rng *rand.Rand) error {
	db := m.s.store.db
	rows, err := db.Query(`SELECT id,depot_id,departs_at FROM routes WHERE planned_on=? AND status='published' AND departs_at<>'' AND departs_at<=? AND id<>?
		ORDER BY departs_at,id`, day, stamp(now), m.reserved)
	if err != nil {
		return err
	}
	type due struct {
		id, depot int64
		at        string
	}
	var list []due
	for rows.Next() {
		var d due
		if err := rows.Scan(&d.id, &d.depot, &d.at); err != nil {
			rows.Close()
			return err
		}
		list = append(list, d)
	}
	rows.Close()
	for _, r := range list {
		if err := sendOutSQL(db, r.id, r.at); err != nil {
			return err
		}
		if _, err := recordStops(db, r.id, stamp(now), rng); err != nil {
			return err
		}
		if err := recomputeStats(db, day, r.depot); err != nil {
			return err
		}
	}
	return nil
}
