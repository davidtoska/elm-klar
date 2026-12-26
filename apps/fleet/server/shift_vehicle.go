package main

import (
	"database/sql"
	"strings"
	"time"
)

// The vehicle of a shift and of the route on it. The route decides: its shift shows the same
// vehicle, and a shift without that route gives the vehicle up when the route needs it at the same
// hours. A change of the shift alone is refused with the route's code (vehicleOfRoute, checkShiftVehicle).

// shiftRouteOrder puts the route a shift is shown with first: a draft after the others, then the oldest.
const shiftRouteOrder = " ORDER BY r.status='draft',r.id LIMIT 1"

// linkShift links the route to the driver's shift that starts on its day (none when the driver
// has no shift or the route has no driver).
func linkShift(db querier, routeID int64, driver *int64, day string) error {
	var shift any
	if driver != nil {
		var id int64
		err := db.QueryRow(`SELECT id FROM shifts WHERE driver_id=? AND status<>'cancelled' AND starts_at>=? AND starts_at<? ORDER BY starts_at LIMIT 1`,
			*driver, stamp(localInstant(day, 0)), stamp(localInstant(nextDay(day), 0))).Scan(&id)
		if err == nil {
			shift = id
		} else if err != sql.ErrNoRows {
			return err
		}
	}
	_, err := db.Exec("UPDATE routes SET shift_id=? WHERE id=?", shift, routeID)
	return err
}

// leadRoute is the route a shift is shown with, when that route is still open. found is false for
// a shift without a route, and for one whose route is completed: that shift is history.
func leadRoute(db querier, shift int64) (code string, vehicle sql.NullInt64, plate string, found bool, err error) {
	var status string
	err = db.QueryRow(`SELECT r.code,r.status,r.vehicle_id,COALESCE(v.plate,'') FROM routes r LEFT JOIN vehicles v ON v.id=r.vehicle_id
		WHERE r.shift_id=? AND r.status<>'cancelled'`+shiftRouteOrder, shift).Scan(&code, &status, &vehicle, &plate)
	if err == sql.ErrNoRows {
		return "", vehicle, "", false, nil
	}
	return code, vehicle, plate, err == nil && status != "completed", err
}

// shiftOfRoute is the shift a route is linked to, 0 for none.
func (c *Ctx) shiftOfRoute(route int64) (int64, error) {
	var shift int64
	err := c.db.QueryRow("SELECT COALESCE(shift_id,0) FROM routes WHERE id=?", route).Scan(&shift)
	return shift, err
}

// followRoute brings the shifts in line after a route is written: its own shift takes its vehicle,
// and any other shift at the same hours gives that vehicle up. It writes only what differs.
func (c *Ctx) followRoute(route int64) error {
	shift, err := c.shiftOfRoute(route)
	if err != nil {
		return err
	}
	if err := c.shiftFollows(shift); err != nil {
		return err
	}
	var code, plate, from, to string
	var vehicle int64
	err = c.db.QueryRow(`SELECT r.code,v.id,v.plate,MIN(r.departs_at,COALESCE(s.starts_at,r.departs_at)),MAX(r.planned_end_at,COALESCE(s.ends_at,r.planned_end_at))
		FROM routes r JOIN vehicles v ON v.id=r.vehicle_id LEFT JOIN shifts s ON s.id=r.shift_id AND s.status<>'cancelled'
		WHERE r.id=? AND r.status NOT IN ('cancelled','completed')`, route).Scan(&code, &vehicle, &plate, &from, &to)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	others, err := c.shiftsOf(`s.vehicle_id=? AND s.status IN ('planned','confirmed') AND s.starts_at>=? AND s.starts_at<? AND s.ends_at>?
		AND NOT EXISTS(SELECT 1 FROM routes r WHERE r.shift_id=s.id AND r.vehicle_id=s.vehicle_id AND r.status<>'cancelled')`,
		vehicle, stamp(time.UnixMilli(millis(from)).Add(-24*time.Hour)), to, from)
	if err != nil {
		return err
	}
	for _, sh := range others {
		if err := c.setShiftVehicle(sh.ID, nil, "Took "+plate+" off the shift of "+sh.DriverName+": route "+code+" uses it"); err != nil {
			return err
		}
	}
	return nil
}

// shiftFollows gives a shift the vehicle of its open route. A route without a vehicle takes
// nothing from the shift: the plate is then what the planner has in mind.
func (c *Ctx) shiftFollows(shift int64) error {
	if shift == 0 {
		return nil
	}
	code, vehicle, plate, open, err := leadRoute(c.db, shift)
	if err != nil || !open || !vehicle.Valid {
		return err
	}
	cur, err := c.shiftByID(shift)
	if err != nil || cur.Status == "cancelled" || cur.VehicleID != nil && *cur.VehicleID == vehicle.Int64 {
		return err
	}
	return c.setShiftVehicle(shift, vehicle.Int64, "The shift of "+cur.DriverName+" has "+plate+", as route "+code)
}

// dropVehicle takes the vehicle a route gave up off its shift too.
func (c *Ctx) dropVehicle(route, vehicle int64, code string) error {
	shift, err := c.shiftOfRoute(route)
	if err != nil || shift == 0 {
		return err
	}
	cur, err := c.shiftByID(shift)
	if err != nil || cur.VehicleID == nil || *cur.VehicleID != vehicle {
		return err
	}
	return c.setShiftVehicle(shift, nil, "The shift of "+cur.DriverName+" has no vehicle, as route "+code)
}

func (c *Ctx) setShiftVehicle(shift int64, vehicle any, summary string) error {
	if _, err := c.db.Exec("UPDATE shifts SET vehicle_id=?,version=version+1,updated_at=? WHERE id=?", vehicle, stamp(c.now()), shift); err != nil {
		return err
	}
	c.audit("shift.update", "shift", shift, summary, nil)
	return nil
}

// vehicleOfRoute refuses another vehicle, or none, on a shift whose open route has one. The
// vehicle the shift has already, or the route's own, is never stopped.
func (c *Ctx) vehicleOfRoute(cur *shiftRow, in shiftIn, p *problems) error {
	same := func(a *int64, b int64) bool { return a != nil && *a == b }
	if in.VehicleID == nil && cur.VehicleID == nil || cur.VehicleID != nil && same(in.VehicleID, *cur.VehicleID) {
		return nil
	}
	code, vehicle, plate, open, err := leadRoute(c.db, cur.ID)
	if err != nil || !open || !vehicle.Valid || same(in.VehicleID, vehicle.Int64) {
		return err
	}
	p.add("vehicleId", "Route "+code+" runs with "+plate+" on this shift. Give the route another vehicle, and the shift follows.",
		"Rute "+code+" kjører med "+plate+" på denne vakten. Gi ruten en annen bil, så følger vakten med.")
	return nil
}

// checkShiftVehicle holds the rules of the vehicle of a shift (part of checkShift): in service, within
// the licence, and free of other shifts, other drivers' open routes and the workshop.
func (c *Ctx) checkShiftVehicle(in shiftIn, id int64, licence string, start, end time.Time, p *problems) error {
	if in.VehicleID == nil {
		return nil
	}
	startText, endText := stamp(start), stamp(end)
	var n int
	// what the route on the shift has chosen is judged with the route, not once more for each change of the shift
	if err := c.db.QueryRow(`SELECT COUNT(*) FROM shifts s JOIN routes r ON r.shift_id=s.id AND r.vehicle_id=s.vehicle_id AND r.status NOT IN ('cancelled','completed')
		WHERE s.id=? AND s.vehicle_id=? AND s.driver_id=? AND s.starts_at<=? AND s.ends_at>=?`, id, *in.VehicleID, in.DriverID, startText, endText).Scan(&n); err != nil || n > 0 {
		return err
	}
	var plate, status, minLicence string
	err := c.db.QueryRow("SELECT plate,status,min_licence FROM vehicles WHERE id=?", *in.VehicleID).Scan(&plate, &status, &minLicence)
	if err != nil && strings.Contains(err.Error(), "no rows") {
		p.add("vehicleId", "There is no such vehicle.", "Det finnes ingen slik bil.")
		return nil
	}
	if err != nil {
		return err
	}
	if status != "in_service" {
		p.add("vehicleId", plate+" is not in service.", plate+" er ikke i drift.")
	}
	if licenceRank(licence) < licenceRank(minLicence) {
		p.add("vehicleId", "The driver's licence does not cover "+plate+".", "Sjåførens førerkort dekker ikke "+plate+".")
	}
	var code, departs, back string
	first, last := localDay(start), localDay(end.Add(-time.Minute))
	err = c.db.QueryRow(`SELECT code,departs_at,planned_end_at FROM routes WHERE vehicle_id=? AND planned_on>=? AND planned_on<=? AND status NOT IN ('cancelled','completed')
		AND departs_at<? AND planned_end_at>? AND COALESCE(shift_id,0)<>? AND COALESCE(driver_id,0)<>? ORDER BY departs_at,id LIMIT 1`,
		*in.VehicleID, addDays(first, -1), last, endText, startText, id, in.DriverID).Scan(&code, &departs, &back)
	switch {
	case err == nil:
		hours := clockOf(millis(departs)) + "-" + clockOf(millis(back))
		p.add("vehicleId", plate+" drives route "+code+" "+hours+".", plate+" kjører rute "+code+" "+hours+".")
	case err != sql.ErrNoRows:
		return err
	default:
		if err := c.db.QueryRow("SELECT COUNT(*) FROM shifts WHERE vehicle_id=? AND id<>? AND status<>'cancelled' AND starts_at<? AND ends_at>?", *in.VehicleID, id, endText, startText).Scan(&n); err != nil {
			return err
		}
		if n > 0 {
			p.add("vehicleId", plate+" is on another shift at this time.", plate+" er på en annen vakt på dette tidspunktet.")
		}
	}
	if err := c.db.QueryRow("SELECT COUNT(*) FROM work_orders WHERE vehicle_id=? AND status<>'cancelled' AND from_on<=? AND to_on>=?", *in.VehicleID, last, first).Scan(&n); err != nil {
		return err
	}
	if n > 0 {
		p.add("vehicleId", plate+" is in the workshop that day.", plate+" er på verksted den dagen.")
	}
	return nil
}

func clockOf(ms int64) string { return time.UnixMilli(ms).In(osloZone()).Format("15:04") }
