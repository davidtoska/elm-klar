package main

import (
	"fmt"
	"math/rand/v2"
	"sort"
	"time"
)

// The distributions of plan section 3, "Seed": arrivals follow a weekday-by-hour intensity
// (peak Monday 09-11 Oslo time, 6 % at weekends, almost none 23-06), grow 2 % a month over 24
// months, peak in December (+35 %) and dip in July (-40 %).

// hourIntensity is the relative number of arrivals in each Oslo hour of a weekday.
var hourIntensity = [24]float64{0.02, 0.02, 0.02, 0.02, 0.02, 0.03, 0.10, 0.40, 0.80, 1.50, 1.60, 1.30, 0.80, 1.00, 1.10, 1.00, 0.80, 0.40, 0.20, 0.10, 0.10, 0.10, 0.06, 0.02}

// weekdayFactor is indexed Monday=0 to Sunday=6; the weekend is 6 % of a weekday.
var weekdayFactor = [7]float64{1.60, 1.15, 1.10, 1.05, 0.90, 0.06, 0.06}

// arrivalSampler draws a creation moment from the cumulative intensity of every hour of the
// last 24 months.
type arrivalSampler struct {
	start time.Time
	cum   []float64
}

func newArrivalSampler(now time.Time) *arrivalSampler {
	const months = 24
	start := now.AddDate(0, -months, 0).Truncate(time.Hour)
	hours := int(now.Sub(start).Hours())
	s := &arrivalSampler{start: start, cum: make([]float64, 0, hours)}
	total := 0.0
	for i := 0; i < hours; i++ {
		t := start.Add(time.Duration(i) * time.Hour)
		offset := 1
		if m := t.Month(); m >= 4 && m <= 9 {
			offset = 2 // Oslo summer time, close enough for a weight
		}
		local := t.Add(time.Duration(offset) * time.Hour)
		wd := (int(local.Weekday()) + 6) % 7
		w := weekdayFactor[wd] * hourIntensity[local.Hour()]
		age := now.Sub(t).Hours() / (24 * 30)
		w *= 1 + 0.02*(float64(months)-age)
		switch t.Month() {
		case time.December:
			w *= 1.35
		case time.July:
			w *= 0.60
		}
		total += w
		s.cum = append(s.cum, total)
	}
	return s
}

// sample returns a moment strictly before the seed instant.
func (s *arrivalSampler) sample(rng *rand.Rand) time.Time {
	x := rng.Float64() * s.cum[len(s.cum)-1]
	i := sort.SearchFloat64s(s.cum, x)
	if i >= len(s.cum) {
		i = len(s.cum) - 1
	}
	return s.start.Add(time.Duration(i) * time.Hour).Add(time.Duration(rng.IntN(3600)) * time.Second)
}

// seedFinish writes what needs the tickets: organisation revenue, who holds the active
// work (Ada 18, Jonas 14), the former colleague with history and the named edge cases.
func seedFinish(db DB, rng *rand.Rand, now time.Time, cfg seedSize, forced int) error {
	ts := func(t time.Time) string { return t.UTC().Format(timeLayout) }
	run := func(q string, args ...any) error {
		_, err := db.Exec(q, args...)
		return err
	}
	// Monthly revenue by plan, in minor units of NOK; organisation 2 has none (edge case).
	if err := run(`UPDATE organisations SET mrr_minor = CASE plan WHEN 'enterprise' THEN 4500000 WHEN 'business' THEN 1200000 ELSE 190000 END + (id % 7) * 10000`); err != nil {
		return err
	}
	if err := run(`UPDATE organisations SET mrr_minor = 0 WHERE id = 2`); err != nil {
		return err
	}
	if err := run(`UPDATE organisations SET account_manager_id = 2 WHERE plan = 'enterprise'`); err != nil {
		return err
	}
	// Active work of Ada (user 1, 18 tickets) and Jonas (user 4, 14): the rest goes to others.
	others := []int64{}
	for id := int64(len(demoUsers) + 2); id <= int64(cfg.Staff); id++ {
		others = append(others, id)
	}
	for _, want := range []struct{ user, count int }{{1, 18}, {4, 14}} {
		ids, err := queryIDs(db, `SELECT id FROM tickets WHERE assignee_id=? AND status IN ('new','open','pending') ORDER BY id`, want.user)
		if err != nil {
			return err
		}
		for i := want.count; i < len(ids); i++ {
			if err = run(`UPDATE tickets SET assignee_id=? WHERE id=?`, others[rng.IntN(len(others))], ids[i]); err != nil {
				return err
			}
		}
		if missing := want.count - len(ids); missing > 0 {
			from, err := queryIDs(db, fmt.Sprintf(`SELECT id FROM tickets WHERE assignee_id>=? AND status IN ('open','pending') AND queue_id<>6 ORDER BY id DESC LIMIT %d`, missing), len(demoUsers)+2)
			if err != nil {
				return err
			}
			for _, id := range from {
				if err = run(`UPDATE tickets SET assignee_id=? WHERE id=?`, want.user, id); err != nil {
					return err
				}
			}
		}
	}
	// Vidar Wold (deactivated, user 5) keeps the history of 30 closed tickets.
	if err := run(`UPDATE tickets SET assignee_id=5 WHERE id IN (SELECT id FROM tickets WHERE status='closed' AND queue_id<>6 ORDER BY id DESC LIMIT 30)`); err != nil {
		return err
	}
	// A ticket that arrived half an hour ago, answered and on track, so "open and on track"
	// always exists whatever the random draw gave.
	fresh := int64(forced + 4)
	if err := run(`UPDATE tickets SET status='open', priority='normal', queue_id=1, assignee_id=NULL, resolved_at=NULL, csat=NULL, csat_comment='', created_at=?, updated_at=?, first_response_due=?, resolution_due=?, first_responded_at=? WHERE id=?`,
		ts(now.Add(-30*time.Minute)), ts(now.Add(-20*time.Minute)), ts(now.Add(7*time.Hour)), ts(now.Add(3*24*time.Hour)), ts(now.Add(-20*time.Minute)), fresh); err != nil {
		return err
	}
	if err := run(`UPDATE messages SET created_at=? WHERE ticket_id=?`, ts(now.Add(-25*time.Minute)), fresh); err != nil {
		return err
	}
	// Edge cases, on the tickets just after the breached and unassigned ones.
	empty, formula, long := int64(forced+1), int64(forced+2), int64(forced+3)
	if err := run(`UPDATE tickets SET subject='No details', status='new', assignee_id=NULL, topic_id=NULL, csat=NULL, csat_comment='', first_responded_at=NULL, resolved_at=NULL, queue_id=1 WHERE id=?`, empty); err != nil {
		return err
	}
	if err := run(`DELETE FROM ticket_tags WHERE ticket_id=?`, empty); err != nil {
		return err
	}
	if err := run(`DELETE FROM messages WHERE ticket_id=? AND id NOT IN (SELECT MIN(id) FROM messages WHERE ticket_id=? GROUP BY ticket_id)`, empty, empty); err != nil {
		return err
	}
	if err := run(`UPDATE tickets SET subject='=SUM(1+1)' WHERE id=?`, formula); err != nil {
		return err
	}
	if err := run(`UPDATE tickets SET subject='Kassesystem: recurring sync failure' WHERE id=?`, long); err != nil {
		return err
	}
	var created string
	var customerID int64
	var customerName string
	if err := db.QueryRow(`SELECT t.created_at,t.customer_id,c.name FROM tickets t JOIN customers c ON c.id=t.customer_id WHERE t.id=?`, long).Scan(&created, &customerID, &customerName); err != nil {
		return err
	}
	if err := run(`DELETE FROM messages WHERE ticket_id=?`, long); err != nil {
		return err
	}
	at := parseStamp(created)
	tc := newThreadCtx(int(long), &topicDefs[topicIndex("Scheduled export missing")], false, customerName) // "Scheduled export missing"
	tc.agent = firstWord(demoUsers[0].name)
	for i := 0; i < 210; i++ {
		isCustomer, body := longThreadLine(tc, i)
		kind, author, name := "customer", any(customerID), customerName
		if !isCustomer {
			kind, author, name = "agent", any(1), demoUsers[0].name
		}
		if err := run(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at) VALUES(?,?,?,?,0,?,?)`,
			long, kind, author, name, body, ts(at.Add(time.Duration(i)*time.Minute))); err != nil {
			return err
		}
	}
	if err := run(`UPDATE tickets SET updated_at=MAX(updated_at,?) WHERE id=?`, ts(at.Add(210*time.Minute)), long); err != nil {
		return err
	}
	return nil
}

func queryIDs(db DB, q string, args ...any) ([]int64, error) {
	rows, err := db.Query(q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var ids []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}

// seedArea is one independently seeded part of the demo data. Every area missing from
// seed_areas is seeded at start-up, so a slice that adds an area also fills an existing demo
// database (plan section 3, "Seed").
type seedArea struct {
	name    string
	version int
	run     func(db DB, now time.Time, cfg seedSize) error
}

// extraSeedAreas lists the areas added after the core seed; later slices append to it.
var extraSeedAreas []seedArea

// seedMissingAreas runs every extra area that has no row in seed_areas yet.
func seedMissingAreas(store *Store, now time.Time, cfg seedSize) error {
	for _, a := range extraSeedAreas {
		var n int
		if err := store.db.QueryRow(`SELECT COUNT(*) FROM seed_areas WHERE name=?`, a.name).Scan(&n); err != nil {
			return err
		}
		if n > 0 {
			continue
		}
		tx, err := store.db.Begin()
		if err != nil {
			return err
		}
		if err = a.run(tx, now, cfg); err == nil {
			_, err = tx.Exec(`INSERT INTO seed_areas(name,version,at) VALUES(?,?,?)`, a.name, a.version, now.UTC().Format(timeLayout))
		}
		if err != nil {
			tx.Rollback()
			return err
		}
		if err = tx.Commit(); err != nil {
			return err
		}
	}
	return nil
}

// ticketsSeedVersion is raised when the ticket generator changes.
const ticketsSeedVersion = 3

// olderSeedNotice answers the line printed at start-up when the database holds an older
// ticket seed than the code, or "".
func olderSeedNotice(store *Store) string {
	var v int
	if err := store.db.QueryRow(`SELECT COALESCE(MAX(version),0) FROM seed_areas WHERE name='tickets'`).Scan(&v); err != nil || v == 0 || v >= ticketsSeedVersion {
		return ""
	}
	return "Demo data is from an older seed: delete data/helpdesk.sqlite to get the current company"
}
