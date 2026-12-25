package main

import (
	"encoding/json"
	"time"
)

// The checks and close-outs nobody types: those of the simulated drivers and of the seed.

// ensureCheck writes the clean check of a simulated driver when the route's vehicle has none of
// that day; the ticker and the day roll call it before a route leaves. A check a person made stays.
func ensureCheck(db querier, route int64, at string) error {
	_, day, ok, err := lastCheck(db, route)
	if err != nil || (ok && day == storedDay(at)) {
		return err
	}
	items, _ := json.Marshal(checkItems)
	_, err = db.Exec(`INSERT INTO vehicle_checks(route_id,vehicle_id,driver_id,at,odometer_km,items)
		SELECT r.id,r.vehicle_id,r.driver_id,?,v.odometer_km,? FROM routes r JOIN vehicles v ON v.id=r.vehicle_id WHERE r.id=?`, at, string(items), route)
	return err
}

// ensureCloseout writes the close-out of a simulated driver: the planned kilometres, all the cash
// and every parcel back.
func ensureCloseout(db querier, route int64, at string) error {
	var n int
	if err := db.QueryRow("SELECT COUNT(*) FROM route_closeouts WHERE route_id=?", route).Scan(&n); err != nil || n > 0 {
		return err
	}
	var km, start, cash, back int
	if err := db.QueryRow(`SELECT (COALESCE(r.actual_km_x10,r.planned_km_x10)+5)/10,COALESCE(v.odometer_km,0),
		(SELECT COALESCE(SUM(cod_collected_minor),0) FROM stops WHERE route_id=r.id),
		(SELECT COALESCE(SUM(`+restParcels+`-s.parcels_done),0) FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.route_id=r.id AND s.status IN ('failed','partial') AND o.service='delivery')
		FROM routes r LEFT JOIN vehicles v ON v.id=r.vehicle_id WHERE r.id=?`, route).Scan(&km, &start, &cash, &back); err != nil {
		return err
	}
	if v, _, ok, err := lastCheck(db, route); err != nil {
		return err
	} else if ok {
		start = v.OdometerKm
	}
	return writeCloseout(db, route, at, start+km, km, cash, cash, back, 0, "", "System")
}

// seedCloseouts gives every seeded route that is out or completed its check, and every completed
// one its close-out. It writes only the two tables: readings count back from the vehicle's odometer.
func (sd *seeder) seedCloseouts() {
	type past struct {
		id, vehicle, driver int64
		km                  int
		started, completed  string
	}
	rows, err := sd.tx.Query(`SELECT id,vehicle_id,COALESCE(driver_id,0),CASE status WHEN 'completed' THEN (COALESCE(actual_km_x10,planned_km_x10)+5)/10 ELSE 0 END,
		COALESCE(started_at,departs_at),COALESCE(completed_at,'') FROM routes WHERE status IN ('out','completed') AND vehicle_id IS NOT NULL ORDER BY planned_on DESC,id DESC`)
	if err != nil {
		panic(err)
	}
	var list []past
	for rows.Next() {
		var r past
		if err := rows.Scan(&r.id, &r.vehicle, &r.driver, &r.km, &r.started, &r.completed); err != nil {
			panic(err)
		}
		list = append(list, r)
	}
	rows.Close()
	odometer := map[int64]int{}
	vehicles, err := sd.tx.Query("SELECT id,odometer_km FROM vehicles")
	if err != nil {
		panic(err)
	}
	for vehicles.Next() {
		var id int64
		var km int
		if err := vehicles.Scan(&id, &km); err != nil {
			panic(err)
		}
		odometer[id] = km
	}
	vehicles.Close()
	items, _ := json.Marshal(checkItems)
	check := sd.prepare("INSERT INTO vehicle_checks(route_id,vehicle_id,driver_id,at,odometer_km,items) VALUES(?,?,?,?,?,?)")
	defer check.Close()
	for i := len(list) - 1; i >= 0; i-- { // the oldest reading needs the sum of the later routes
		odometer[list[i].vehicle] -= list[i].km
	}
	for i := len(list) - 1; i >= 0; i-- {
		r := list[i]
		start := odometer[r.vehicle]
		if start < 0 {
			start = 0
		}
		at := r.started
		if t, err := time.Parse(time.RFC3339Nano, r.started); err == nil {
			at = stamp(t.Add(-20 * time.Minute))
		}
		if _, err := check.Exec(r.id, r.vehicle, nullable(r.driver), at, start, string(items)); err != nil {
			panic(err)
		}
		if r.completed != "" {
			sd.exec(`INSERT INTO route_closeouts(route_id,at,odometer_km,cod_expected_minor,cod_handed_minor,returned_parcels,closed_by)
				SELECT ?,?,?,COALESCE(SUM(s.cod_collected_minor),0),COALESCE(SUM(s.cod_collected_minor),0),
				COALESCE(SUM(CASE WHEN s.status IN ('failed','partial') AND o.service='delivery' THEN o.parcels-s.parcels_done ELSE 0 END),0),COALESCE((SELECT name FROM drivers WHERE id=?),'')
				FROM stops s JOIN orders o ON o.id=s.order_id WHERE s.route_id=?`, r.id, r.completed, start+r.km, r.driver, r.id)
		}
		odometer[r.vehicle] += r.km
	}
}
