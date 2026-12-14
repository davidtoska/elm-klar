package main

// daily_stats (plan section 3): one row per day and depot, written by the seed in bulk and
// recomputed for one row by recomputeStats after a stop changes. The definitions:
//
//	stops            every stop of the day
//	windowed         stops with an on-time result (a delivery with a window)
//	on_time          of those, the ones inside the window
//	late_min_sum     minutes after the window, summed
//	failed           stops with status failed
//	delivered        stops delivered or partly delivered
//	first_attempt_ok delivered stops that were the order's first attempt
//	routes, km_x10   routes of the day that are not cancelled, and their kilometres
const statsSelect = `SELECT s.day, s.depot_id, COUNT(*),
  COALESCE(SUM(s.on_time IS NOT NULL),0), COALESCE(SUM(s.on_time=1),0), COALESCE(SUM(s.late_min),0),
  COALESCE(SUM(s.status='failed'),0), COALESCE(SUM(s.status IN ('delivered','partial')),0),
  COALESCE(SUM(s.status IN ('delivered','partial') AND s.attempt=1),0),
  (SELECT COUNT(*) FROM routes r WHERE r.planned_on=s.day AND r.depot_id=s.depot_id AND r.status<>'cancelled'),
  (SELECT COALESCE(SUM(COALESCE(r.actual_km_x10,r.planned_km_x10)),0) FROM routes r WHERE r.planned_on=s.day AND r.depot_id=s.depot_id AND r.status<>'cancelled')
  FROM stops s`

func statsInsertSQL(where string) string {
	return "INSERT OR REPLACE INTO daily_stats(day,depot_id,stops,windowed,on_time,late_min_sum,failed,delivered,first_attempt_ok,routes,km_x10) " +
		statsSelect + where + " GROUP BY s.day, s.depot_id"
}

// recomputeStats rewrites the daily_stats row of one day and depot from the stops.
func recomputeStats(db querier, day string, depot int64) error {
	if _, err := db.Exec("DELETE FROM daily_stats WHERE day=? AND depot_id=?", day, depot); err != nil {
		return err
	}
	_, err := db.Exec(statsInsertSQL(" WHERE s.day=? AND s.depot_id=?"), day, depot)
	return err
}
