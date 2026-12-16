package main

import (
	"sort"
	"strconv"
	"time"
)

// The dashboard (screen 2, plan 6.1): one endpoint per group of tiles or charts, so each part of
// the page fails and retries alone. All take ?depot=<id> and need report.read. The on-time rate
// is by stops that have a time window (stops.on_time is not null), not by orders.

// dashDepot reads the depot filter: 0 means every depot.
func (c *Ctx) dashDepot() (int64, error) {
	raw := c.r.URL.Query().Get("depot")
	if raw == "" {
		return 0, nil
	}
	n, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || n < 1 {
		return 0, fieldProblem("depot", "Must be a record id.", "Må være en post-id.")
	}
	return n, nil
}

// and appends " AND <column>=?" for a depot, and its argument.
func depotAnd(column string, depot int64, args []any) (string, []any) {
	if depot == 0 {
		return "", args
	}
	return " AND " + column + "=?", append(args, depot)
}

func (c *Ctx) scalar(query string, args ...any) (int, error) {
	var n int
	err := c.db.QueryRow(query, args...).Scan(&n)
	return n, err
}

func rateOf(good, total int) *float64 {
	if total == 0 {
		return nil
	}
	r := float64(good) / float64(total)
	return &r
}

func (s *Server) onTimeTarget(q *Ctx) (int, error) {
	return q.scalar("SELECT on_time_target_percent FROM planning_rules WHERE id=1")
}

func (s *Server) dashTiles(q *Ctx) (any, error) {
	depot, err := q.dashDepot()
	if err != nil {
		return nil, err
	}
	today := s.today()
	var scoped func(col string, args ...any) (string, []any)
	scoped = func(col string, args ...any) (string, []any) { return depotAnd(col, depot, args) }
	one := func(query, col string, args ...any) (int, error) {
		clause, a := scoped(col, args...)
		return q.scalar(query+clause, a...)
	}
	out := map[string]any{"depot": depot, "today": today}
	var due, routes, routesOut, past, unplanned, workshop, windowed, onTime, lwWindowed, lwOnTime int
	if due, err = one("SELECT COUNT(*) FROM orders WHERE due_on=? AND status<>'cancelled'", "depot_id", today); err != nil {
		return nil, err
	}
	if routes, err = one("SELECT COUNT(*) FROM routes WHERE planned_on=? AND status<>'cancelled'", "depot_id", today); err != nil {
		return nil, err
	}
	if routesOut, err = one("SELECT COUNT(*) FROM routes WHERE planned_on=? AND status IN ('out','completed')", "depot_id", today); err != nil {
		return nil, err
	}
	if past, err = one("SELECT COUNT(*) FROM exceptions WHERE status<>'resolved' AND due_at<?", "depot_id", stamp(s.now())); err != nil {
		return nil, err
	}
	if unplanned, err = one("SELECT COUNT(*) FROM orders WHERE due_on=? AND status='new'", "depot_id", addDays(today, 1)); err != nil {
		return nil, err
	}
	if workshop, err = one("SELECT COUNT(*) FROM vehicles WHERE status='workshop'", "depot_id"); err != nil {
		return nil, err
	}
	if windowed, err = one("SELECT COUNT(*) FROM stops WHERE on_time IS NOT NULL AND day=?", "depot_id", today); err != nil {
		return nil, err
	}
	if onTime, err = one("SELECT COUNT(*) FROM stops WHERE on_time=1 AND day=?", "depot_id", today); err != nil {
		return nil, err
	}
	if lwWindowed, err = one("SELECT COALESCE(SUM(windowed),0) FROM daily_stats WHERE day=?", "depot_id", addDays(today, -7)); err != nil {
		return nil, err
	}
	if lwOnTime, err = one("SELECT COALESCE(SUM(on_time),0) FROM daily_stats WHERE day=?", "depot_id", addDays(today, -7)); err != nil {
		return nil, err
	}
	target, err := s.onTimeTarget(q)
	if err != nil {
		return nil, err
	}
	out["ordersDue"], out["routes"], out["routesOut"], out["exceptionsPastDue"] = due, routes, routesOut, past
	out["unplannedTomorrow"], out["vehiclesInWorkshop"] = unplanned, workshop
	out["stopsWindowed"], out["stopsOnTime"], out["onTimeRate"] = windowed, onTime, rateOf(onTime, windowed)
	out["lastWeekRate"] = rateOf(lwOnTime, lwWindowed)
	out["targetPercent"] = target
	return out, nil
}

func (s *Server) dashOnTime(q *Ctx) (any, error) {
	depot, err := q.dashDepot()
	if err != nil {
		return nil, err
	}
	today := s.today()
	from := addDays(today, -29)
	clause, args := depotAnd("depot_id", depot, []any{from, today})
	rows, err := q.db.Query("SELECT day,SUM(windowed),SUM(on_time) FROM daily_stats WHERE day>=? AND day<=?"+clause+" GROUP BY day ORDER BY day", args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	type dayRate struct {
		Day      string   `json:"day"`
		Windowed int      `json:"windowed"`
		OnTime   int      `json:"onTime"`
		Rate     *float64 `json:"rate"`
	}
	have := map[string]dayRate{}
	for rows.Next() {
		var d dayRate
		if err := rows.Scan(&d.Day, &d.Windowed, &d.OnTime); err != nil {
			return nil, err
		}
		d.Rate = rateOf(d.OnTime, d.Windowed)
		have[d.Day] = d
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	days := make([]dayRate, 0, 30)
	for i := 0; i < 30; i++ {
		day := addDays(from, i)
		d, ok := have[day]
		if !ok {
			d = dayRate{Day: day}
		}
		days = append(days, d)
	}
	target, err := s.onTimeTarget(q)
	if err != nil {
		return nil, err
	}
	return map[string]any{"days": days, "targetPercent": target}, nil
}

func (s *Server) dashStatus(q *Ctx) (any, error) {
	depot, err := q.dashDepot()
	if err != nil {
		return nil, err
	}
	today := s.today()
	clause, args := depotAnd("depot_id", depot, []any{today})
	items, err := q.counts("SELECT status,COUNT(*) FROM orders WHERE due_on=?"+clause+" GROUP BY status ORDER BY COUNT(*) DESC,status", args...)
	if err != nil {
		return nil, err
	}
	return map[string]any{"date": today, "items": items}, nil
}

func (s *Server) dashHourly(q *Ctx) (any, error) {
	depot, err := q.dashDepot()
	if err != nil {
		return nil, err
	}
	clause, args := depotAnd("depot_id", depot, []any{s.today()})
	rows, err := q.db.Query("SELECT planned_arrival_at,COALESCE(completed_at,'') FROM stops WHERE day=?"+clause, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	const first, last = 5, 22
	planned, done := make([]int, last-first+1), make([]int, last-first+1)
	bucket := func(text string, into []int) {
		t, err := time.Parse(time.RFC3339, text)
		if err != nil {
			return
		}
		if h := t.In(osloZone()).Hour(); h >= first && h <= last {
			into[h-first]++
		}
	}
	for rows.Next() {
		var plannedAt, completedAt string
		if err := rows.Scan(&plannedAt, &completedAt); err != nil {
			return nil, err
		}
		bucket(plannedAt, planned)
		bucket(completedAt, done)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	type hour struct {
		Hour    int `json:"hour"`
		Planned int `json:"planned"`
		Done    int `json:"done"`
	}
	hours := make([]hour, len(planned))
	for i := range planned {
		hours[i] = hour{first + i, planned[i], done[i]}
	}
	return map[string]any{"hours": hours}, nil
}

type atRisk struct {
	RouteID     int64  `json:"routeId"`
	Code        string `json:"code"`
	Depot       string `json:"depot"`
	Driver      string `json:"driver"`
	Status      string `json:"status"`
	RiskStops   int    `json:"riskStops"`
	MinutesLate int    `json:"minutesBehind"`
}

// dashAtRisk lists the five routes of today with the most stops whose estimate falls after the
// end of the window (plus the tolerance), and by how many minutes the worst one does.
func (s *Server) dashAtRisk(q *Ctx) (any, error) {
	depot, err := q.dashDepot()
	if err != nil {
		return nil, err
	}
	tolerance, err := q.scalar("SELECT on_time_tolerance_min FROM planning_rules WHERE id=1")
	if err != nil {
		return nil, err
	}
	clause, args := depotAnd("r.depot_id", depot, []any{s.today()})
	rows, err := q.db.Query(`SELECT r.id,r.code,d.name,COALESCE(dr.name,''),r.status,COALESCE(NULLIF(s.eta_at,''),s.planned_arrival_at),o.window_to_min
		FROM stops s JOIN routes r ON r.id=s.route_id JOIN orders o ON o.id=s.order_id JOIN depots d ON d.id=r.depot_id
		LEFT JOIN drivers dr ON dr.id=r.driver_id
		WHERE r.planned_on=? AND r.status IN ('published','loading','out') AND s.status IN ('pending','arrived')`+clause, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	byRoute := map[int64]*atRisk{}
	for rows.Next() {
		var r atRisk
		var eta string
		var windowEnd int
		if err := rows.Scan(&r.RouteID, &r.Code, &r.Depot, &r.Driver, &r.Status, &eta, &windowEnd); err != nil {
			return nil, err
		}
		t, err := time.Parse(time.RFC3339, eta)
		if err != nil || windowEnd <= 0 {
			continue
		}
		local := t.In(osloZone())
		behind := local.Hour()*60 + local.Minute() - windowEnd - tolerance
		if behind <= 0 {
			continue
		}
		got := byRoute[r.RouteID]
		if got == nil {
			got = &r
			byRoute[r.RouteID] = got
		}
		got.RiskStops++
		if behind > got.MinutesLate {
			got.MinutesLate = behind
		}
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	items := make([]atRisk, 0, len(byRoute))
	for _, r := range byRoute {
		items = append(items, *r)
	}
	sort.Slice(items, func(i, j int) bool {
		if items[i].MinutesLate != items[j].MinutesLate {
			return items[i].MinutesLate > items[j].MinutesLate
		}
		if items[i].RiskStops != items[j].RiskStops {
			return items[i].RiskStops > items[j].RiskStops
		}
		return items[i].RouteID < items[j].RouteID
	})
	if len(items) > 5 {
		items = items[:5]
	}
	return map[string]any{"items": items}, nil
}

// dashManager is the second tile row: the week against the target, first-attempt rate over 30
// days and the cost per stop this month. Cost per stop is the vehicles' day and kilometre
// cost plus the driver's hourly cost over the route's planned minutes, for routes that are out
// or completed this month, divided by their stops.
func (s *Server) dashManager(q *Ctx) (any, error) {
	depot, err := q.dashDepot()
	if err != nil {
		return nil, err
	}
	today := s.today()
	day, _ := time.Parse("2006-01-02", today)
	monday := addDays(today, -((int(day.Weekday()) + 6) % 7))
	sum := func(column, from string) (int, error) {
		clause, args := depotAnd("depot_id", depot, []any{from, today})
		return q.scalar("SELECT COALESCE(SUM("+column+"),0) FROM daily_stats WHERE day>=? AND day<=?"+clause, args...)
	}
	var weekWindowed, weekOnTime, firstOK, delivered, failed int
	for _, x := range []struct {
		into         *int
		column, from string
	}{
		{&weekWindowed, "windowed", monday}, {&weekOnTime, "on_time", monday},
		{&firstOK, "first_attempt_ok", addDays(today, -29)}, {&delivered, "delivered", addDays(today, -29)}, {&failed, "failed", addDays(today, -29)},
	} {
		if *x.into, err = sum(x.column, x.from); err != nil {
			return nil, err
		}
	}
	monthStart := today[:8] + "01"
	clause, args := depotAnd("r.depot_id", depot, []any{monthStart, today})
	var cost float64
	if err := q.db.QueryRow(`SELECT COALESCE(SUM(COALESCE(v.day_minor,0)+COALESCE(v.km_minor,0)*COALESCE(r.actual_km_x10,r.planned_km_x10)/10.0
		+COALESCE(d.hourly_minor,0)*(r.planned_drive_min+r.planned_service_min+r.planned_wait_min+r.planned_break_min)/60.0),0)
		FROM routes r LEFT JOIN vehicles v ON v.id=r.vehicle_id LEFT JOIN drivers d ON d.id=r.driver_id
		WHERE r.planned_on>=? AND r.planned_on<=? AND r.status IN ('out','completed')`+clause, args...).Scan(&cost); err != nil {
		return nil, err
	}
	stops, err := q.scalar(`SELECT COUNT(*) FROM stops s JOIN routes r ON r.id=s.route_id
		WHERE r.planned_on>=? AND r.planned_on<=? AND r.status IN ('out','completed')`+clause, args...)
	if err != nil {
		return nil, err
	}
	var perStop *int64
	if stops > 0 {
		v := int64(cost/float64(stops) + 0.5)
		perStop = &v
	}
	target, err := s.onTimeTarget(q)
	if err != nil {
		return nil, err
	}
	return map[string]any{
		"targetPercent": target, "weekWindowed": weekWindowed, "weekOnTime": weekOnTime, "weekRate": rateOf(weekOnTime, weekWindowed),
		"firstAttemptRate": rateOf(firstOK, delivered+failed), "firstAttemptStops": delivered + failed,
		"costPerStopMinor": perStop, "costStops": stops, "currency": "NOK",
	}, nil
}
