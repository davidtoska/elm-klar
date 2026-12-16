package main

import (
	"database/sql"
	"fmt"
	"time"
)

// Exceptions are opened by openException in the transaction of their cause (plan section 5.4).
// It gives the number, the severity and due_at by the table of that section and keeps at most
// one open exception per kind and record. F7 builds only this function; the queue, the
// resolutions and the screens are F14.

// excRefs are the records an exception points at; 0 means none.
type excRefs struct {
	OrderID, StopID, RouteID, VehicleID, DriverID int64
}

var exceptionKinds = []string{"failedDelivery", "addressProblem", "damaged", "refused", "lateRisk", "vehicleBreakdown",
	"driverAbsent", "vehicleUnavailable", "missingProof", "cashDifference"}

func nullable(id int64) any {
	if id == 0 {
		return nil
	}
	return id
}

// openException opens an exception unless the same kind is already open (not resolved) for the
// same records; then it answers that one with opened false.
func openException(db querier, kind string, refs excRefs, now time.Time) (id int64, opened bool, err error) {
	if !contains(exceptionKinds, kind) {
		return 0, false, fmt.Errorf("unknown exception kind %q", kind)
	}
	err = db.QueryRow(`SELECT id FROM exceptions WHERE kind=? AND status<>'resolved' AND COALESCE(order_id,0)=? AND COALESCE(stop_id,0)=?
		AND COALESCE(route_id,0)=? AND COALESCE(vehicle_id,0)=? AND COALESCE(driver_id,0)=? ORDER BY id LIMIT 1`,
		kind, refs.OrderID, refs.StopID, refs.RouteID, refs.VehicleID, refs.DriverID).Scan(&id)
	if err == nil {
		return id, false, nil
	}
	if err != sql.ErrNoRows {
		return 0, false, err
	}
	// the depot and the facts the table of 5.4 needs
	var depot int64
	var priority, routeDay string
	var cooled bool
	var windowTo int
	switch {
	case refs.OrderID > 0:
		var due string
		if err = db.QueryRow("SELECT depot_id,priority,cooled,due_on,window_to_min FROM orders WHERE id=?", refs.OrderID).
			Scan(&depot, &priority, &cooled, &due, &windowTo); err != nil {
			return 0, false, err
		}
		routeDay = due
	case refs.RouteID > 0:
		err = db.QueryRow("SELECT depot_id FROM routes WHERE id=?", refs.RouteID).Scan(&depot)
	case refs.VehicleID > 0:
		err = db.QueryRow("SELECT depot_id FROM vehicles WHERE id=?", refs.VehicleID).Scan(&depot)
	case refs.DriverID > 0:
		err = db.QueryRow("SELECT depot_id FROM drivers WHERE id=?", refs.DriverID).Scan(&depot)
	default:
		err = fmt.Errorf("an exception needs a record to point at")
	}
	if err != nil {
		return 0, false, err
	}
	if refs.StopID > 0 {
		if err = db.QueryRow("SELECT day FROM stops WHERE id=?", refs.StopID).Scan(&routeDay); err != nil {
			return 0, false, err
		}
	}
	var cutoff, closes int
	if err = db.QueryRow("SELECT cutoff_min,closes_min FROM depots WHERE id=?", depot).Scan(&cutoff, &closes); err != nil {
		return 0, false, err
	}
	var urgent, failed int
	if err = db.QueryRow("SELECT exception_urgent_min,exception_failed_min FROM planning_rules WHERE id=1").Scan(&urgent, &failed); err != nil {
		return 0, false, err
	}
	today := now.In(osloZone()).Format("2006-01-02")
	cutoffToday := localInstant(today, cutoff)
	severity, due := "medium", cutoffToday
	switch kind {
	case "failedDelivery", "addressProblem", "damaged", "refused":
		if kind == "failedDelivery" && (priority == "critical" || priority == "express" || cooled) {
			severity = "high"
		}
		if cooled || priority == "critical" || !cutoffToday.After(now) {
			due = now.Add(time.Duration(failed) * time.Minute)
		}
	case "lateRisk":
		if refs.OrderID == 0 || refs.StopID == 0 {
			return 0, false, fmt.Errorf("lateRisk needs an order and a stop")
		}
		due = localInstant(routeDay, windowTo)
	case "vehicleBreakdown":
		severity, due = "high", now.Add(time.Duration(urgent)*time.Minute)
	case "driverAbsent":
		severity = "high"
		if refs.RouteID > 0 {
			var day string
			if err = db.QueryRow("SELECT planned_on FROM routes WHERE id=?", refs.RouteID).Scan(&day); err != nil {
				return 0, false, err
			}
			if day == today {
				due = now.Add(time.Duration(urgent) * time.Minute)
			}
		}
	case "vehicleUnavailable":
	case "missingProof":
		severity = "low"
		day := nextDay(today)
		for wd := mustDate(day).Weekday(); wd == time.Saturday || wd == time.Sunday; wd = mustDate(day).Weekday() {
			day = nextDay(day)
		}
		due = localInstant(day, closes)
	case "cashDifference":
		due = localInstant(nextDay(today), cutoff)
	}
	var n int
	if err = db.QueryRow("SELECT COALESCE(MAX(CAST(SUBSTR(number,4) AS INTEGER)),7300)+1 FROM exceptions").Scan(&n); err != nil {
		return 0, false, err
	}
	res, err := db.Exec(`INSERT INTO exceptions(number,kind,severity,status,order_id,stop_id,route_id,vehicle_id,driver_id,depot_id,opened_at,due_at,created_at,updated_at)
		VALUES(?,?,?,'open',?,?,?,?,?,?,?,?,?,?)`, fmt.Sprintf("EX-%06d", n), kind, severity, nullable(refs.OrderID), nullable(refs.StopID),
		nullable(refs.RouteID), nullable(refs.VehicleID), nullable(refs.DriverID), depot, stamp(now), stamp(due), stamp(now), stamp(now))
	if err != nil {
		return 0, false, err
	}
	if id, err = res.LastInsertId(); err != nil {
		return 0, false, err
	}
	return id, true, notifyExceptionOpened(db, id, now)
}

func mustDate(day string) time.Time {
	t, _ := time.Parse("2006-01-02", day)
	return t
}
