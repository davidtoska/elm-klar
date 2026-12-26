package main

import (
	"fmt"
	"strconv"
	"strings"
	"time"
)

// Shifts (plan 5.3, F24): the list for a range, create, change, delete, status and "confirm
// shifts". checkShift is the one function that holds every working-time rule; the grid only
// reports a gesture.

var (
	shiftKinds    = []string{"regular", "standby", "overtime"}
	shiftStatuses = []string{"planned", "confirmed", "worked", "cancelled"}
	// shiftNext is what a status may change to.
	shiftNext = map[string][]string{
		"planned":   {"confirmed", "cancelled"},
		"confirmed": {"planned", "worked", "cancelled"},
	}
)

type shiftRow struct {
	ID         int64  `json:"id"`
	DriverID   int64  `json:"driverId"`
	DriverName string `json:"driverName"`
	DepotID    int64  `json:"depotId"`
	VehicleID  *int64 `json:"vehicleId"`
	Plate      string `json:"plate"`
	StartsAt   int64  `json:"startsAt"`
	EndsAt     int64  `json:"endsAt"`
	Kind       string `json:"kind"`
	Status     string `json:"status"`
	BreakMin   int    `json:"breakMin"`
	Note       string `json:"note"`
	RouteCode  string `json:"routeCode"`
	Version    int    `json:"version"`
}

const shiftSelect = `SELECT s.id,s.driver_id,d.name,s.depot_id,s.vehicle_id,COALESCE(v.plate,''),s.starts_at,s.ends_at,s.kind,s.status,s.break_min,s.note,
	COALESCE((SELECT r.code FROM routes r WHERE r.shift_id=s.id AND r.status<>'cancelled' ORDER BY r.id LIMIT 1),''),s.version
	FROM shifts s JOIN drivers d ON d.id=s.driver_id LEFT JOIN vehicles v ON v.id=s.vehicle_id`

// shiftsOf reads shift rows by a where clause on the alias s.
func (c *Ctx) shiftsOf(where string, args ...any) ([]shiftRow, error) {
	rows, err := c.db.Query(shiftSelect+" WHERE "+where+" ORDER BY s.starts_at,s.id LIMIT 2000", args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []shiftRow{}
	for rows.Next() {
		var r shiftRow
		var a, b string
		if err := rows.Scan(&r.ID, &r.DriverID, &r.DriverName, &r.DepotID, &r.VehicleID, &r.Plate, &a, &b, &r.Kind, &r.Status, &r.BreakMin, &r.Note, &r.RouteCode, &r.Version); err != nil {
			return nil, err
		}
		r.StartsAt, r.EndsAt = millis(a), millis(b)
		out = append(out, r)
	}
	return out, rows.Err()
}

func (c *Ctx) shiftByID(id int64) (*shiftRow, error) {
	rows, err := c.shiftsOf("s.id=?", id)
	if err != nil {
		return nil, err
	}
	if len(rows) == 0 {
		return nil, notFound()
	}
	return &rows[0], nil
}

// shiftList is GET /api/shifts?from=&to=&depot=&driver=: shifts that touch the days.
func (s *Server) shiftList(c *Ctx) (any, error) {
	q := c.r.URL.Query()
	from, to := q.Get("from"), q.Get("to")
	if !isDate(from) {
		return nil, fieldProblem("from", "Give the first day as YYYY-MM-DD.", "Oppgi første dag som ÅÅÅÅ-MM-DD.")
	}
	if !isDate(to) {
		return nil, fieldProblem("to", "Give the last day as YYYY-MM-DD.", "Oppgi siste dag som ÅÅÅÅ-MM-DD.")
	}
	if to < from || mustDate(to).Sub(mustDate(from)).Hours()/24 > 45 {
		return nil, fieldProblem("to", "The range is at most 45 days.", "Perioden er høyst 45 dager.")
	}
	where, args := "s.ends_at>? AND s.starts_at<?", []any{stamp(localInstant(from, 0)), stamp(localInstant(nextDay(to), 0))}
	for _, f := range [][2]string{{"depot", "s.depot_id"}, {"driver", "s.driver_id"}} {
		if raw := q.Get(f[0]); raw != "" {
			n, err := strconv.ParseInt(raw, 10, 64)
			if err != nil || n < 1 {
				return nil, fieldProblem(f[0], "Must be a record id.", "Må være en post-id.")
			}
			where, args = where+" AND "+f[1]+"=?", append(args, n)
		}
	}
	items, err := c.shiftsOf(where, args...)
	if err != nil {
		return nil, err
	}
	out := map[string]any{"items": items, "total": len(items)}
	if depot, ok := positive(q.Get("depot")); ok { // how the days are covered (D4)
		if out["cover"], err = c.coverOf(from, to, depot); err != nil {
			return nil, err
		}
	}
	return out, nil
}

type shiftIn struct {
	Version   int    `json:"version"`
	DriverID  int64  `json:"driverId"`
	VehicleID *int64 `json:"vehicleId"`
	StartsAt  int64  `json:"startsAt"`
	EndsAt    int64  `json:"endsAt"`
	Kind      string `json:"kind"`
	BreakMin  int    `json:"breakMin"`
	Note      string `json:"note"`
}

func localDay(t time.Time) string { return t.In(osloZone()).Format("2006-01-02") }

// checkShift holds every rule of a shift; it writes nothing. id is 0 for a new shift. It
// answers the driver's depot.
func (c *Ctx) checkShift(in shiftIn, id int64) (int64, error) {
	var p problems
	var depot int64
	var licence string
	var active bool
	var expires string
	err := c.db.QueryRow("SELECT depot_id,licence,active,licence_expires_on FROM drivers WHERE id=?", in.DriverID).Scan(&depot, &licence, &active, &expires)
	switch {
	case err != nil && strings.Contains(err.Error(), "no rows"):
		return 0, validation(fieldError{"driverId", "Choose a driver.", "Velg en sjåfør."})
	case err != nil:
		return 0, err
	}
	if !active {
		p.add("driverId", "This driver is not active.", "Denne sjåføren er ikke aktiv.")
	}
	if !contains(shiftKinds, in.Kind) {
		p.add("kind", "Choose a kind.", "Velg type vakt.")
	}
	if in.BreakMin < 0 || in.BreakMin > 240 {
		p.add("breakMin", "Use 0 to 240 minutes of break.", "Bruk 0 til 240 minutter pause.")
	}
	in.Note = strings.TrimSpace(in.Note)
	tooLong(&p, "note", in.Note, 200)
	if in.StartsAt < 1 {
		p.add("startsAt", "Enter when the shift starts.", "Skriv inn når vakten starter.")
	}
	if in.EndsAt < 1 {
		p.add("endsAt", "Enter when the shift ends.", "Skriv inn når vakten slutter.")
	}
	if len(p) > 0 {
		return 0, validation(p...)
	}
	start := time.UnixMilli(in.StartsAt).UTC().Truncate(time.Minute)
	end := time.UnixMilli(in.EndsAt).UTC().Truncate(time.Minute)
	var maxShift, minRest, maxWeek int
	if err := c.db.QueryRow("SELECT max_shift_min,min_rest_min,max_week_work_min FROM planning_rules WHERE id=1").Scan(&maxShift, &minRest, &maxWeek); err != nil {
		return 0, err
	}
	length := int(end.Sub(start).Minutes())
	switch {
	case length <= 0:
		p.add("endsAt", "The shift must end after it starts.", "Vakten må slutte etter at den starter.")
	case length > maxShift:
		p.add("endsAt", fmt.Sprintf("A shift is at most %d hours %d minutes.", maxShift/60, maxShift%60), fmt.Sprintf("En vakt er høyst %d timer %d minutter.", maxShift/60, maxShift%60))
	case in.BreakMin >= length:
		p.add("breakMin", "The break is as long as the shift.", "Pausen er like lang som vakten.")
	}
	if len(p) > 0 {
		return 0, validation(p...)
	}
	startText, endText := stamp(start), stamp(end)
	var n int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM shifts WHERE driver_id=? AND id<>? AND status<>'cancelled' AND starts_at<? AND ends_at>?", in.DriverID, id, endText, startText).Scan(&n); err != nil {
		return 0, err
	}
	if n > 0 {
		p.add("startsAt", "The driver already has a shift at this time.", "Sjåføren har allerede en vakt på dette tidspunktet.")
	} else {
		rest := time.Duration(minRest) * time.Minute
		if err := c.db.QueryRow("SELECT COUNT(*) FROM shifts WHERE driver_id=? AND id<>? AND status<>'cancelled' AND starts_at<? AND ends_at>?",
			in.DriverID, id, stamp(end.Add(rest)), stamp(start.Add(-rest))).Scan(&n); err != nil {
			return 0, err
		}
		if n > 0 {
			p.add("startsAt", fmt.Sprintf("Less than %d hours of rest between two shifts.", minRest/60), fmt.Sprintf("Mindre enn %d timer hvile mellom to vakter.", minRest/60))
		}
	}
	if err := c.db.QueryRow("SELECT COUNT(*) FROM driver_absences WHERE driver_id=? AND from_on<=? AND to_on>=?", in.DriverID, localDay(end.Add(-time.Minute)), localDay(start)).Scan(&n); err != nil {
		return 0, err
	}
	if n > 0 {
		p.add("driverId", "The driver is absent at this time.", "Sjåføren har fravær på dette tidspunktet.")
	}
	monday := mondayOf(localDay(start))
	var week int
	if err := c.db.QueryRow("SELECT COALESCE(SUM("+shiftMinutes+"),0) FROM shifts WHERE driver_id=? AND id<>? AND status<>'cancelled' AND starts_at>=? AND starts_at<?",
		in.DriverID, id, stamp(localInstant(monday, 0)), stamp(localInstant(addDays(monday, 7), 0))).Scan(&week); err != nil {
		return 0, err
	}
	if week+length-in.BreakMin > maxWeek {
		p.add("endsAt", fmt.Sprintf("The week would have more than %d hours of work.", maxWeek/60), fmt.Sprintf("Uken ville få mer enn %d timer arbeid.", maxWeek/60))
	}
	if in.VehicleID != nil {
		var plate, status, minLicence string
		switch err := c.db.QueryRow("SELECT plate,status,min_licence FROM vehicles WHERE id=?", *in.VehicleID).Scan(&plate, &status, &minLicence); {
		case err != nil && strings.Contains(err.Error(), "no rows"):
			p.add("vehicleId", "There is no such vehicle.", "Det finnes ingen slik bil.")
		case err != nil:
			return 0, err
		default:
			if status != "in_service" {
				p.add("vehicleId", plate+" is not in service.", plate+" er ikke i drift.")
			}
			if licenceRank(licence) < licenceRank(minLicence) {
				p.add("vehicleId", "The driver's licence does not cover "+plate+".", "Sjåførens førerkort dekker ikke "+plate+".")
			}
			if err := c.db.QueryRow("SELECT COUNT(*) FROM shifts WHERE vehicle_id=? AND id<>? AND status<>'cancelled' AND starts_at<? AND ends_at>?", *in.VehicleID, id, endText, startText).Scan(&n); err != nil {
				return 0, err
			}
			if n > 0 {
				p.add("vehicleId", plate+" is on another shift at this time.", plate+" er på en annen vakt på dette tidspunktet.")
			}
			if err := c.db.QueryRow("SELECT COUNT(*) FROM work_orders WHERE vehicle_id=? AND status<>'cancelled' AND from_on<=? AND to_on>=?", *in.VehicleID, localDay(end.Add(-time.Minute)), localDay(start)).Scan(&n); err != nil {
				return 0, err
			}
			if n > 0 {
				p.add("vehicleId", plate+" is in the workshop that day.", plate+" er på verksted den dagen.")
			}
		}
	}
	if len(p) > 0 {
		return 0, validation(p...)
	}
	return depot, nil
}

func (c *Ctx) shiftWritable(cur *shiftRow, version int) error {
	if version < 1 {
		return fieldProblem("version", "Send the version you loaded.", "Send med versjonen du lastet.")
	}
	if version != cur.Version {
		return conflictWith("Someone else changed this shift. Load the latest and try again.", "Noen andre har endret denne vakten. Last inn siste versjon og prøv igjen.", cur)
	}
	if cur.Status == "worked" || cur.Status == "cancelled" {
		return apiError(409, "shiftLocked", "A "+cur.Status+" shift cannot be changed.", "En vakt som er "+map[string]string{"worked": "utført", "cancelled": "avlyst"}[cur.Status]+" kan ikke endres.")
	}
	return nil
}

// shiftCreate is POST /api/shifts.
func (s *Server) shiftCreate(c *Ctx) (any, error) {
	var in shiftIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if in.Kind == "" {
		in.Kind = "regular"
	}
	depot, err := c.checkShift(in, 0)
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(depot); err != nil {
		return nil, err
	}
	now := stamp(c.now())
	start, end := time.UnixMilli(in.StartsAt).UTC().Truncate(time.Minute), time.UnixMilli(in.EndsAt).UTC().Truncate(time.Minute)
	res, err := c.db.Exec(`INSERT INTO shifts(driver_id,depot_id,vehicle_id,starts_at,ends_at,kind,status,break_min,note,created_at,updated_at) VALUES(?,?,?,?,?,?,'planned',?,?,?,?)`,
		in.DriverID, depot, in.VehicleID, stamp(start), stamp(end), in.Kind, in.BreakMin, strings.TrimSpace(in.Note), now, now)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	row, err := c.shiftByID(id)
	if err != nil {
		return nil, err
	}
	c.audit("shift.create", "shift", id, fmt.Sprintf("Planned a shift for %s, %s", row.DriverName, localDay(start)), nil)
	c.Status = 201
	return row, nil
}

// shiftUpdate is PUT /api/shifts/{id}.
func (s *Server) shiftUpdate(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in shiftIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.shiftByID(id)
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(cur.DepotID); err != nil {
		return nil, err
	}
	if err := c.shiftWritable(cur, in.Version); err != nil {
		return nil, err
	}
	if in.Kind == "" {
		in.Kind = cur.Kind
	}
	depot, err := c.checkShift(in, id)
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(depot); err != nil {
		return nil, err
	}
	if err := c.keepsRoutes(cur, in); err != nil {
		return nil, err
	}
	start, end := time.UnixMilli(in.StartsAt).UTC().Truncate(time.Minute), time.UnixMilli(in.EndsAt).UTC().Truncate(time.Minute)
	if _, err := c.db.Exec(`UPDATE shifts SET driver_id=?,depot_id=?,vehicle_id=?,starts_at=?,ends_at=?,kind=?,break_min=?,note=?,version=version+1,updated_at=? WHERE id=?`,
		in.DriverID, depot, in.VehicleID, stamp(start), stamp(end), in.Kind, in.BreakMin, strings.TrimSpace(in.Note), stamp(c.now()), id); err != nil {
		return nil, err
	}
	row, err := c.shiftByID(id)
	if err != nil {
		return nil, err
	}
	c.audit("shift.update", "shift", id, fmt.Sprintf("Changed the shift of %s, %s", row.DriverName, localDay(start)), nil)
	return row, nil
}

// keepsRoutes refuses a change that takes a shift away from an open route on it: another driver, or
// hours the route no longer fits in (the quarter of an hour of the rule `shiftLength` is allowed).
// A change that brings a shift nearer to its route is never stopped, also when it is not enough.
func (c *Ctx) keepsRoutes(cur *shiftRow, in shiftIn) error {
	rows, err := c.db.Query("SELECT code,COALESCE(driver_id,0),departs_at,planned_end_at FROM routes WHERE shift_id=? AND status NOT IN ('cancelled','completed') ORDER BY departs_at,id", cur.ID)
	if err != nil {
		return err
	}
	defer rows.Close()
	const slack = 15 * 60000
	var p problems
	for rows.Next() {
		var code, departs, ends string
		var driver int64
		if err := rows.Scan(&code, &driver, &departs, &ends); err != nil {
			return err
		}
		if in.DriverID != cur.DriverID && in.DriverID != driver {
			p.add("driverId", "Route "+code+" runs on this shift. Give the route another driver first.", "Rute "+code+" kjører på denne vakten. Gi ruten en annen sjåfør først.")
		}
		if departs == "" || ends == "" {
			continue
		}
		clock := func(ms int64) string { return time.UnixMilli(ms).In(osloZone()).Format("15:04") }
		from, to := millis(departs), millis(ends)
		if from < in.StartsAt-slack && in.StartsAt > cur.StartsAt {
			p.add("startsAt", "Route "+code+" leaves at "+clock(from)+" on this shift. Move the route first.", "Rute "+code+" kjører ut "+clock(from)+" på denne vakten. Flytt ruten først.")
		}
		if to > in.EndsAt+slack && in.EndsAt < cur.EndsAt {
			p.add("endsAt", "Route "+code+" is back at "+clock(to)+" on this shift. Move the route first.", "Rute "+code+" er tilbake "+clock(to)+" på denne vakten. Flytt ruten først.")
		}
	}
	if err := rows.Err(); err != nil {
		return err
	}
	if len(p) > 0 {
		return validation(p...)
	}
	return nil
}

// routesUsing counts the routes still open that run on the shift.
func (c *Ctx) routesUsing(shift int64) (int, error) {
	var n int
	err := c.db.QueryRow("SELECT COUNT(*) FROM routes WHERE shift_id=? AND status NOT IN ('cancelled','completed')", shift).Scan(&n)
	return n, err
}

// shiftDelete is DELETE /api/shifts/{id}; the version comes as ?version=.
func (s *Server) shiftDelete(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	cur, err := c.shiftByID(id)
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(cur.DepotID); err != nil {
		return nil, err
	}
	version, _ := strconv.Atoi(c.r.URL.Query().Get("version"))
	if err := c.shiftWritable(cur, version); err != nil {
		return nil, err
	}
	if n, err := c.routesUsing(id); err != nil {
		return nil, err
	} else if n > 0 {
		return nil, apiError(409, "shiftInUse", "A route runs on this shift. Move the route first.", "En rute kjører på denne vakten. Flytt ruten først.")
	}
	if _, err := c.db.Exec("UPDATE routes SET shift_id=NULL WHERE shift_id=?", id); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec("DELETE FROM shifts WHERE id=?", id); err != nil {
		return nil, err
	}
	c.audit("shift.delete", "shift", id, "Deleted the shift of "+cur.DriverName, nil)
	return map[string]any{"deleted": id}, nil
}

// shiftStatus is POST /api/shifts/{id}/status.
func (s *Server) shiftStatus(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in struct {
		Version int    `json:"version"`
		Status  string `json:"status"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.shiftByID(id)
	if err != nil {
		return nil, err
	}
	if err := c.requireDepot(cur.DepotID); err != nil {
		return nil, err
	}
	if err := c.shiftWritable(cur, in.Version); err != nil {
		return nil, err
	}
	if !contains(shiftStatuses, in.Status) || !contains(shiftNext[cur.Status], in.Status) {
		return nil, fieldProblem("status", "A "+cur.Status+" shift cannot become "+in.Status+".", "En vakt som er "+cur.Status+" kan ikke bli "+in.Status+".")
	}
	if in.Status == "cancelled" {
		if n, err := c.routesUsing(id); err != nil {
			return nil, err
		} else if n > 0 {
			return nil, apiError(409, "shiftInUse", "A route runs on this shift. Move the route first.", "En rute kjører på denne vakten. Flytt ruten først.")
		}
	}
	if _, err := c.db.Exec("UPDATE shifts SET status=?,version=version+1,updated_at=? WHERE id=?", in.Status, stamp(c.now()), id); err != nil {
		return nil, err
	}
	c.audit("shift.status", "shift", id, fmt.Sprintf("Shift of %s is now %s", cur.DriverName, in.Status), nil)
	return c.shiftByID(id)
}

type skippedShift struct {
	ID     int64  `json:"id"`
	Reason string `json:"reason"`
}

// shiftConfirm is POST /api/shifts/confirm { depotId, from, to }: every planned shift of the
// depot that starts in the days is confirmed, except one that has started already or whose
// driver is not active.
func (s *Server) shiftConfirm(c *Ctx) (any, error) {
	var in struct {
		DepotID int64  `json:"depotId"`
		From    string `json:"from"`
		To      string `json:"to"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var p problems
	if in.DepotID < 1 {
		p.add("depotId", "Choose a depot.", "Velg et depot.")
	}
	if !isDate(in.From) {
		p.add("from", "Give the first day as YYYY-MM-DD.", "Oppgi første dag som ÅÅÅÅ-MM-DD.")
	}
	if !isDate(in.To) {
		p.add("to", "Give the last day as YYYY-MM-DD.", "Oppgi siste dag som ÅÅÅÅ-MM-DD.")
	}
	if len(p) == 0 && (in.To < in.From || mustDate(in.To).Sub(mustDate(in.From)).Hours()/24 > 45) {
		p.add("to", "The range is at most 45 days.", "Perioden er høyst 45 dager.")
	}
	if len(p) > 0 {
		return nil, validation(p...)
	}
	if err := c.requireDepot(in.DepotID); err != nil {
		return nil, err
	}
	rows, err := c.shiftsOf("s.depot_id=? AND s.status='planned' AND s.starts_at>=? AND s.starts_at<?", in.DepotID, stamp(localInstant(in.From, 0)), stamp(localInstant(nextDay(in.To), 0)))
	if err != nil {
		return nil, err
	}
	now := c.now()
	confirmed, skipped := 0, []skippedShift{}
	for _, sh := range rows {
		var active bool
		if err := c.db.QueryRow("SELECT active FROM drivers WHERE id=?", sh.DriverID).Scan(&active); err != nil {
			return nil, err
		}
		switch {
		case sh.StartsAt < now.UnixMilli():
			skipped = append(skipped, skippedShift{sh.ID, "started"})
		case !active:
			skipped = append(skipped, skippedShift{sh.ID, "driverInactive"})
		default:
			if _, err := c.db.Exec("UPDATE shifts SET status='confirmed',version=version+1,updated_at=? WHERE id=?", stamp(now), sh.ID); err != nil {
				return nil, err
			}
			confirmed++
		}
	}
	c.audit("shift.confirm", "depot", in.DepotID, fmt.Sprintf("Confirmed %d shifts, %s to %s", confirmed, in.From, in.To), map[string]any{"skipped": len(skipped)})
	return map[string]any{"confirmed": confirmed, "skipped": skipped}, nil
}
