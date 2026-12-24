package main

// The burn-rate condition fields of alert rules (X12).

// burnLookback is how many minutes a run reads: the 6 hours of the slow burn rate (X12).
const burnLookback = 360

// sloAllowedMetric is where the cache keeps the error ratio an availability SLO of a service allows, 1 - target
// (the smallest one when it has several), under minute 0, which no real point uses.
const sloAllowedMetric = "slo_allowed"

// loadPointCache reads the minutes of every series, or only of the metrics named.
func loadPointCache(db DB, fromMin, toMin int64, metrics ...string) (pointCache, error) {
	pc, err := loadMinutePoints(db, fromMin, toMin, metrics)
	if err != nil {
		return nil, err
	}
	rows, err := db.Query(`SELECT service_id,MIN(1-target_ppm/1000000.0) FROM slos WHERE sli='availability' GROUP BY service_id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var sid int64
		var allowed float64
		if err = rows.Scan(&sid, &allowed); err != nil {
			return nil, err
		}
		pc[pointKey{sid, sloAllowedMetric}] = map[int64]float64{0: allowed}
	}
	return pc, rows.Err()
}

// burnRate is the value of burn_rate_1h / burn_rate_6h for a service: the error ratio over the span divided by
// what its availability SLO allows. burnField says whether field is one of the two; ok is false without data.
func (pc pointCache) burnRate(service int64, field string, nowMin int64) (v float64, ok, burnField bool) {
	span := int64(60)
	switch field {
	case "burn_rate_1h":
	case "burn_rate_6h":
		span = 360
	default:
		return 0, false, false
	}
	allowed, has := pc[pointKey{service, sloAllowedMetric}][0]
	errs, ok1 := pc.sum(service, "errors", nowMin-span+1, nowMin)
	reqs, ok2 := pc.sum(service, "requests", nowMin-span+1, nowMin)
	if !has || allowed <= 0 || !ok1 || !ok2 || reqs == 0 {
		return 0, false, true
	}
	return errs / reqs / allowed, true, true
}
