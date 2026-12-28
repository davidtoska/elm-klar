package main

import (
	"errors"
	"fmt"
	"time"
)

// The planner's week (D4): how each day is covered, and "Copy last week". checkShift in
// shifts.go still decides about every shift; a copied one that breaks a rule is skipped with
// that rule as the reason.

// coverRow is one day of the week view: the shifts that start that day, the routes planned and
// how many of them have a driver with a shift that day.
type coverRow struct {
	Day     string `json:"day"`
	Shifts  int    `json:"shifts"`
	Routes  int    `json:"routes"`
	Covered int    `json:"covered"`
}

func (c *Ctx) coverOf(from, to string, depot int64) ([]coverRow, error) {
	out := []coverRow{}
	index := map[string]int{}
	for day := from; day <= to; day = nextDay(day) {
		index[day] = len(out)
		out = append(out, coverRow{Day: day})
	}
	shifts, err := c.shiftsOf("s.depot_id=? AND s.status<>'cancelled' AND s.starts_at>=? AND s.starts_at<?", depot, stamp(localInstant(from, 0)), stamp(localInstant(nextDay(to), 0)))
	if err != nil {
		return nil, err
	}
	onDuty := map[string]bool{}
	for _, s := range shifts {
		day := localDay(time.UnixMilli(s.StartsAt))
		if i, ok := index[day]; ok {
			out[i].Shifts++
			onDuty[fmt.Sprint(day, "/", s.DriverID)] = true
		}
	}
	rows, err := c.db.Query("SELECT planned_on,COALESCE(driver_id,0) FROM routes WHERE depot_id=? AND status<>'cancelled' AND planned_on>=? AND planned_on<=?", depot, from, to)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var day string
		var driver int64
		if err := rows.Scan(&day, &driver); err != nil {
			return nil, err
		}
		i := index[day]
		out[i].Routes++
		if onDuty[fmt.Sprint(day, "/", driver)] {
			out[i].Covered++
		}
	}
	return out, rows.Err()
}

type skippedCopy struct {
	DriverID   int64  `json:"driverId"`
	DriverName string `json:"driverName"`
	Day        string `json:"day"`
	Reason     string `json:"reason"` // the rule in the language of the request
}

// copyWeek is POST /api/shifts/copy-week { depotId, fromWeek, toWeek }, both Mondays: every shift
// of the first week that is not cancelled is planned again at the same local time in the second.
func (s *Server) copyWeek(c *Ctx) (any, error) {
	var in struct {
		DepotID  int64  `json:"depotId"`
		FromWeek string `json:"fromWeek"`
		ToWeek   string `json:"toWeek"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var p problems
	if in.DepotID < 1 {
		p.add("depotId", "Choose a depot.", "Velg et depot.")
	}
	monday := func(field, day string) {
		if !isDate(day) || mondayOf(day) != day {
			p.add(field, "Give the Monday of the week as YYYY-MM-DD.", "Oppgi mandagen i uken som ÅÅÅÅ-MM-DD.")
		}
	}
	monday("fromWeek", in.FromWeek)
	monday("toWeek", in.ToWeek)
	if len(p) == 0 && (in.ToWeek == in.FromWeek || in.ToWeek < mondayOf(c.s.today())) {
		p.add("toWeek", "Copy to this week or a later one.", "Kopier til denne uken eller en senere.")
	}
	if len(p) > 0 {
		return nil, validation(p...)
	}
	if err := c.requireDepot(in.DepotID); err != nil {
		return nil, err
	}
	shifts, err := c.shiftsOf("s.depot_id=? AND s.status<>'cancelled' AND s.starts_at>=? AND s.starts_at<?", in.DepotID, stamp(localInstant(in.FromWeek, 0)), stamp(localInstant(addDays(in.FromWeek, 7), 0)))
	if err != nil {
		return nil, err
	}
	distance := int(mustDate(in.ToWeek).Sub(mustDate(in.FromWeek)).Hours()/24 + 0.5)
	if in.ToWeek < in.FromWeek {
		distance = -int(mustDate(in.FromWeek).Sub(mustDate(in.ToWeek)).Hours()/24 + 0.5)
	}
	// the same wall clock on the later day, also over a change to summer time
	later := func(ms int64) time.Time {
		at := time.UnixMilli(ms).In(osloZone())
		return time.Date(at.Year(), at.Month(), at.Day()+distance, at.Hour(), at.Minute(), 0, 0, osloZone()).UTC()
	}
	now := c.now()
	created, skipped := 0, []skippedCopy{}
	for _, old := range shifts {
		start, end := later(old.StartsAt), later(old.EndsAt)
		skip := func(reason string) {
			skipped = append(skipped, skippedCopy{old.DriverID, old.DriverName, localDay(start), reason})
		}
		if !start.After(now) {
			skip(c.Say("The time has passed.", "Tidspunktet er passert."))
			continue
		}
		copied := shiftIn{DriverID: old.DriverID, VehicleID: old.VehicleID, StartsAt: start.UnixMilli(), EndsAt: end.UnixMilli(), Kind: old.Kind, BreakMin: old.BreakMin}
		depot, err := c.checkShift(copied, 0)
		var refused *apiErr
		if errors.As(err, &refused) {
			skip(firstReason(refused, c.Say))
			continue
		}
		if err != nil {
			return nil, err
		}
		if depot != in.DepotID {
			skip(c.Say("The driver has moved to another depot.", "Sjåføren har byttet depot."))
			continue
		}
		if _, err := c.db.Exec(`INSERT INTO shifts(driver_id,depot_id,vehicle_id,starts_at,ends_at,kind,status,break_min,note,created_at,updated_at) VALUES(?,?,?,?,?,?,'planned',?,'',?,?)`,
			old.DriverID, depot, old.VehicleID, stamp(start), stamp(end), old.Kind, old.BreakMin, stamp(now), stamp(now)); err != nil {
			return nil, err
		}
		created++
	}
	if created == 0 {
		return c.asItIs(map[string]any{"created": 0, "skipped": skipped}, nil)
	}
	c.audit("shift.copyWeek", "depot", in.DepotID, fmt.Sprintf("Copied %d shifts from the week of %s to the week of %s", created, in.FromWeek, in.ToWeek), map[string]any{"skipped": len(skipped)})
	return map[string]any{"created": created, "skipped": skipped}, nil
}

// firstReason is the message of the first field a shift was refused on, in a fixed order.
func firstReason(e *apiErr, say func(en, nb string) string) string {
	for _, field := range []string{"startsAt", "endsAt", "driverId", "vehicleId", "breakMin", "kind", "note"} {
		if text, ok := e.Fields[field]; ok {
			return say(text, e.FieldsNB[field])
		}
	}
	return say(e.Message, e.MessageNB)
}
