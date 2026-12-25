package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"log"
	"math/rand/v2"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"time"
)

// The ticker (COMMON 1.17, plan section 6.3): with --simulate one goroutine makes the company
// move. Each tick is one event a real company would have. The step does not write the tables
// itself: it sends the request a person would send, in process, as the seeded System user, so
// every rule of the handlers holds for it (the delivery code, cash on delivery, the bay, the
// confirmed shift, the audit row and the change feed).

const (
	touchGuard   = 10 * time.Minute // a record a person changed this recently is left alone
	etaLookahead = 20 * time.Minute
	systemEmail  = "system@fleet.test"
)

var simKey atomic.Int64

// simulator sends requests to the server's own handlers as System.
type simulator struct {
	s      *Server
	userID int64
	token  string
	// reserved is the route the day roll keeps published for the demo (dayroll_keep.go).
	reserved int64
}

func (s *Server) newSimulator() (*simulator, error) {
	sim := &simulator{s: s, token: fmt.Sprintf("sim-%d-%d", time.Now().UnixNano(), simKey.Add(1))}
	if err := s.store.db.QueryRow("SELECT id FROM users WHERE email=?", systemEmail).Scan(&sim.userID); err != nil {
		return nil, fmt.Errorf("the System user is missing: %w", err)
	}
	return sim, nil
}

// session makes sure System has a live session (other sign-ins sweep expired ones).
func (m *simulator) session(now time.Time) error {
	sum := sha256.Sum256([]byte(m.token))
	_, err := m.s.store.db.Exec(`INSERT OR REPLACE INTO klar_sessions(token_hash,user_id,created_at,expires_at) VALUES(?,?,?,?)`,
		hex.EncodeToString(sum[:]), m.userID, stamp(now), stamp(now.Add(48*time.Hour)))
	return err
}

// call sends one request. ok is false for a refusal (4xx: the rule said no, nothing changed);
// an error is a fault (5xx) or a broken request.
func (m *simulator) call(method, path string, body any) (ok bool, out map[string]any, err error) {
	var data []byte
	if body != nil {
		data, _ = json.Marshal(body)
	}
	req := httptest.NewRequest(method, path, bytes.NewReader(data))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Idempotency-Key", fmt.Sprintf("sim-%d", simKey.Add(1)))
	req.AddCookie(&http.Cookie{Name: "fleet_session", Value: m.token})
	rec := httptest.NewRecorder()
	m.s.app.ServeHTTP(rec, req)
	if rec.Code >= 500 {
		return false, nil, fmt.Errorf("%s %s: %d %s", method, path, rec.Code, rec.Body.String())
	}
	if rec.Code >= 400 {
		return false, nil, nil
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &out)
	return true, out, nil
}

// runTicker is the goroutine behind --simulate; it stops with the context.
func (s *Server) runTicker(ctx context.Context, every time.Duration) {
	sim, err := s.newSimulator()
	if err != nil {
		return
	}
	rng := rand.New(rand.NewPCG(uint64(s.now().Unix()), 19))
	tick := time.NewTicker(every)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
			if err := s.rollForward(s.now()); err != nil {
				log.Printf("day roll: %v", err)
			}
			_ = sim.step(s.now(), rng)
		}
	}
}

// simulateStep is one event at now, with its own System session. Tests call it in a loop.
func (s *Server) simulateStep(now time.Time, rng *rand.Rand) error {
	sim, err := s.newSimulator()
	if err != nil {
		return err
	}
	return sim.step(now, rng)
}

type simAction struct {
	weight int
	run    func(m *simulator, now time.Time, rng *rand.Rand) (bool, error)
}

var simActions = []simAction{{60, (*simulator).recordNext}, {10, (*simulator).sendOff}, {8, (*simulator).completeRoute}, {22, (*simulator).newOrder}}

// step does one of the actions by weight; one that finds nothing due gives way to the next, and
// a new order is last, so a step changes something whenever the rules allow it.
func (m *simulator) step(now time.Time, rng *rand.Rand) error {
	if err := m.session(now); err != nil {
		return err
	}
	total := 0
	for _, a := range simActions {
		total += a.weight
	}
	pick := rng.IntN(total)
	first := 0
	for i, a := range simActions {
		if pick < a.weight {
			first = i
			break
		}
		pick -= a.weight
	}
	for i := 0; i < len(simActions); i++ {
		done, err := simActions[(first+i)%len(simActions)].run(m, now, rng)
		if err != nil || done {
			return err
		}
	}
	return nil
}

// untouched is the SQL that keeps a step off a record a person changed in the last ten minutes.
func (m *simulator) untouched(now time.Time, entity, idColumn string) (string, []any) {
	return `NOT EXISTS(SELECT 1 FROM klar_audit a WHERE a.entity='` + entity + `' AND a.entity_id=` + idColumn + ` AND a.user_id IS NOT NULL AND a.user_id<>? AND a.at>?)`,
		[]any{m.userID, stamp(now.Add(-touchGuard))}
}

// pickID answers one id of the query's rows, chosen at random among the first few.
func pickID(db DB, rng *rand.Rand, query string, args ...any) (int64, bool, error) {
	rows, err := db.Query(query, args...)
	if err != nil {
		return 0, false, err
	}
	defer rows.Close()
	var ids []int64
	for rows.Next() && len(ids) < 8 {
		var id int64
		if err := rows.Scan(&id); err != nil {
			return 0, false, err
		}
		ids = append(ids, id)
	}
	if len(ids) == 0 {
		return 0, false, rows.Err()
	}
	return ids[rng.IntN(len(ids))], true, rows.Err()
}

// recordNext records the next open stop of a route that is out, when its estimate is not more
// than 20 minutes ahead: 94 % delivered, 4 % failed with a reason, 2 % only arrived.
func (m *simulator) recordNext(now time.Time, rng *rand.Rand) (bool, error) {
	db := m.s.store.db
	guard, gargs := m.untouched(now, "stop", "s.id")
	rguard, rargs := m.untouched(now, "route", "s.route_id")
	args := append([]any{stamp(now.Add(etaLookahead))}, gargs...)
	args = append(args, rargs...)
	id, ok, err := pickID(db, rng, `SELECT s.id FROM stops s JOIN routes r ON r.id=s.route_id WHERE r.status='out' AND s.status IN ('pending','arrived')
		AND s.seq=(SELECT MIN(x.seq) FROM stops x WHERE x.route_id=s.route_id AND x.status IN ('pending','arrived'))
		AND s.eta_at<=? AND `+guard+` AND `+rguard+` ORDER BY s.eta_at,s.id`, args...)
	if err != nil || !ok {
		return false, err
	}
	var status, code, service string
	var version, cod, parcels int
	var pod bool
	if err = db.QueryRow(`SELECT s.status,s.version,`+restCash+`,COALESCE(o.delivery_code,''),o.pod_required,o.service,`+restParcels+` FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.id=?`, id).
		Scan(&status, &version, &cod, &code, &pod, &service, &parcels); err != nil {
		return false, err
	}
	roll := rng.IntN(100)
	if status == "pending" {
		done, _, err := m.call("POST", fmt.Sprintf("/api/stops/%d/arrive", id), map[string]any{"version": version})
		if err != nil || !done || roll < 2 {
			return done, err
		}
		version++
	}
	in := map[string]any{"version": version, "outcome": "delivered", "deliveryCode": code, "codCollectedMinor": cod}
	// An order that needs a photo cannot be proved by a simulated driver: that stop fails.
	if roll >= 96 || pod {
		in = map[string]any{"version": version, "outcome": "failed", "reason": []string{"nobodyHome", "noAccess", "refused"}[rng.IntN(3)]}
	}
	if service == "pickup" && in["outcome"] == "delivered" { // the count is asked for at a pickup
		in["parcelsDone"] = parcels
	}
	done, _, err := m.call("POST", fmt.Sprintf("/api/stops/%d/complete", id), in)
	return done || status == "pending", err
}

// sendOff takes a published route whose departure has passed to loading, and a loading one out.
// The handlers refuse when there is no free bay or the shift is not confirmed.
func (m *simulator) sendOff(now time.Time, rng *rand.Rand) (bool, error) {
	db := m.s.store.db
	for _, step := range []struct{ from, to string }{{"loading", "out"}, {"published", "loading"}} {
		guard, gargs := m.untouched(now, "route", "r.id")
		id, ok, err := pickID(db, rng, `SELECT r.id FROM routes r WHERE r.status=? AND r.departs_at<>'' AND r.departs_at<=? AND `+guard+` ORDER BY r.departs_at,r.id`,
			append([]any{step.from, stamp(now)}, gargs...)...)
		if err != nil || !ok {
			if err != nil {
				return false, err
			}
			continue
		}
		if step.to == "out" {
			if err = ensureCheck(db, id, stamp(now)); err != nil {
				return false, err
			}
		}
		var version int
		if err = db.QueryRow("SELECT version FROM routes WHERE id=?", id).Scan(&version); err != nil {
			return false, err
		}
		if done, _, err := m.call("POST", fmt.Sprintf("/api/routes/%d/status", id), map[string]any{"to": step.to, "version": version}); err != nil || done {
			return done, err
		}
	}
	return false, nil
}

// completeRoute completes a route that is out when all its stops are recorded.
func (m *simulator) completeRoute(now time.Time, rng *rand.Rand) (bool, error) {
	db := m.s.store.db
	guard, gargs := m.untouched(now, "route", "r.id")
	id, ok, err := pickID(db, rng, `SELECT r.id FROM routes r WHERE r.status='out' AND r.stops_total>0
		AND NOT EXISTS(SELECT 1 FROM stops s WHERE s.route_id=r.id AND s.status IN ('pending','arrived')) AND `+guard+` ORDER BY r.id`, gargs...)
	if err != nil || !ok {
		return false, err
	}
	if err = ensureCloseout(db, id, stamp(now)); err != nil {
		return false, err
	}
	var version int
	if err = db.QueryRow("SELECT version FROM routes WHERE id=?", id).Scan(&version); err != nil {
		return false, err
	}
	done, _, err := m.call("POST", fmt.Sprintf("/api/routes/%d/status", id), map[string]any{"to": "completed", "version": version})
	return done, err
}

var simReferences = []string{"PO-4471", "PO-5120", "WEB-8812", "WEB-9034", "KUNDE-221", "RET-1180"}

// newOrder creates an order for today (a third of them express, half of those pickups) or one
// of the next three days, for a customer's site address.
func (m *simulator) newOrder(now time.Time, rng *rand.Rand) (bool, error) {
	db := m.s.store.db
	var customer, address, depot int64
	if err := db.QueryRow(`SELECT customer_id,id,depot_id FROM addresses WHERE kind='site' AND active=1 ORDER BY id LIMIT 1 OFFSET
		? % (SELECT COUNT(*) FROM addresses WHERE kind='site' AND active=1)`, rng.Int64N(1<<40)).Scan(&customer, &address, &depot); err != nil {
		if err == sql.ErrNoRows {
			return false, nil
		}
		return false, err
	}
	local := now.In(osloZone())
	today := local.Format("2006-01-02")
	due, priority, service := today, "normal", "delivery"
	from, to := 13*60, 17*60
	switch {
	case rng.IntN(3) == 0:
		priority = "express"
		if rng.IntN(2) == 0 {
			service = "pickup"
		}
		start := (local.Hour()*60 + local.Minute() + 90) / 30 * 30
		from, to = start, start+180
	case rng.IntN(4) != 0:
		due = nextDayN(today, 1+rng.IntN(3))
		from = []int{8 * 60, 10 * 60, 12 * 60}[rng.IntN(3)]
		to = from + 240
	}
	if to > 22*60 {
		due, from, to, priority = nextDayN(today, 1), 9*60, 13*60, "normal"
	}
	body := map[string]any{
		"customerId": customer, "addressId": address, "depotId": depot, "recipientName": "Mottaker " + fmt.Sprint(rng.IntN(900)+100), "recipientPhone": "+47 900 00 000",
		"language": "nb", "service": service, "dueOn": due, "windowFromMin": from, "windowToMin": to, "priority": priority,
		"weightG": 2000 + rng.IntN(20)*1000, "volumeL": 10 + rng.IntN(40), "parcels": 1 + rng.IntN(3), "cooled": false, "needsTailLift": false,
		"podRequired": false, "codeRequired": false, "codMinor": 0, "priceMinor": 9900 + rng.IntN(20)*500,
		"reference": simReferences[rng.IntN(len(simReferences))], "instructions": "",
	}
	done, _, err := m.call("POST", "/api/orders", body)
	return done, err
}

// nextDayN is the date n days after a date.
func nextDayN(d string, n int) string {
	for ; n > 0; n-- {
		d = nextDay(d)
	}
	return d
}
