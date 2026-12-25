package main

import "fmt"

// invariantChecks are the invariants of plan section 3, each a query that counts the rows that
// break it, with the message reported when the count is not zero.
var invariantChecks = []struct{ name, query string }{
	{"stop seq of a route is 1..n without gaps",
		`SELECT COUNT(*) FROM (SELECT route_id FROM stops GROUP BY route_id HAVING MIN(seq)<>1 OR MAX(seq)<>COUNT(*) OR COUNT(DISTINCT seq)<>COUNT(*))`},
	{"an order's stops have attempts 1..n without repeats",
		`SELECT COUNT(*) FROM (SELECT order_id FROM stops GROUP BY order_id HAVING MIN(attempt)<>1 OR MAX(attempt)<>COUNT(*) OR COUNT(DISTINCT attempt)<>COUNT(*))`},
	{"an order has at most one pending or arrived stop",
		`SELECT COUNT(*) FROM (SELECT order_id FROM stops WHERE status IN ('pending','arrived') GROUP BY order_id HAVING COUNT(*)>1)`},
	{"orders.route_id names the route of the open stop",
		`SELECT COUNT(*) FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.status IN ('pending','arrived') AND (o.route_id IS NULL OR o.route_id<>s.route_id)`},
	{"no driver on two live routes of a day",
		`SELECT COUNT(*) FROM (SELECT driver_id FROM routes WHERE status<>'cancelled' AND driver_id IS NOT NULL GROUP BY driver_id,planned_on HAVING COUNT(*)>1)`},
	{"no vehicle on two live routes of a day",
		`SELECT COUNT(*) FROM (SELECT vehicle_id FROM routes WHERE status<>'cancelled' AND vehicle_id IS NOT NULL GROUP BY vehicle_id,planned_on HAVING COUNT(*)>1)`},
	{"a route beyond draft has no hard violation",
		`SELECT COUNT(*) FROM routes WHERE status IN ('published','loading','out','completed') AND hard_violations>0`},
	{"a route beyond draft is within its vehicle's capacity",
		`SELECT COUNT(*) FROM routes r JOIN vehicles v ON v.id=r.vehicle_id WHERE r.status IN ('published','loading','out','completed') AND (r.peak_g>v.capacity_g OR r.peak_l>v.capacity_l)`},
	{"a delivered order has delivered_at and a delivered stop",
		`SELECT COUNT(*) FROM orders o WHERE o.status='delivered' AND (o.delivered_at IS NULL OR NOT EXISTS(SELECT 1 FROM stops s WHERE s.order_id=o.id AND s.status='delivered'))`},
	{"cash on delivery is collected in full on a delivered stop",
		`SELECT COUNT(*) FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.status='delivered' AND o.cod_minor>0 AND s.cod_collected_minor<>` + restCash},
	{"every open exception points at a record that exists",
		`SELECT COUNT(*) FROM exceptions e WHERE e.status<>'resolved' AND (
			(e.order_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM orders WHERE id=e.order_id)) OR
			(e.stop_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM stops WHERE id=e.stop_id)) OR
			(e.route_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM routes WHERE id=e.route_id)) OR
			(e.vehicle_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM vehicles WHERE id=e.vehicle_id)) OR
			(e.driver_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM drivers WHERE id=e.driver_id)))`},
	{"an open late risk is about a stop that is still pending",
		`SELECT COUNT(*) FROM exceptions e JOIN stops s ON s.id=e.stop_id WHERE e.kind='lateRisk' AND e.status<>'resolved' AND s.status<>'pending'`},
	{"routes.stops_total and stops_done equal the counts",
		`SELECT COUNT(*) FROM routes r WHERE r.stops_total<>(SELECT COUNT(*) FROM stops s WHERE s.route_id=r.id)
			OR r.stops_done<>(SELECT COUNT(*) FROM stops s WHERE s.route_id=r.id AND s.status NOT IN ('pending','arrived'))`},
	{"a daily_stats row equals the count over that day's stops",
		`SELECT COUNT(*) FROM daily_stats d WHERE d.stops<>(SELECT COUNT(*) FROM stops s WHERE s.day=d.day AND s.depot_id=d.depot_id)`},
}

// checkInvariants returns one line per broken invariant (empty when all hold). Run on the small
// seed, on the full seed and after ticker steps.
func checkInvariants(db querier) []string {
	var out []string
	for _, c := range invariantChecks {
		var n int
		if err := db.QueryRow(c.query).Scan(&n); err != nil {
			out = append(out, fmt.Sprintf("%s: %v", c.name, err))
			continue
		}
		if n > 0 {
			out = append(out, fmt.Sprintf("%s: %d rows break it", c.name, n))
		}
	}
	return out
}
