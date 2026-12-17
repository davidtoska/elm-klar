package main

import (
	"database/sql"
	"fmt"
	"strconv"
	"strings"
)

// Absences (plan 5.3, F23): the list for a range, what an absence would hit, entering one
// (cancels the driver's shifts, takes the driver off draft routes, opens driverAbsent for a
// published or loading route) and removing one.

var absenceKinds = []string{"vacation", "sick", "training"}

const maxAbsenceDays = 120

// absenceList is GET /api/absences?from=&to=&depot=&driver=: a range of at most 45 days, not paged.
func (s *Server) absenceList(c *Ctx) (any, error) {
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
	where, args := "a.to_on>=? AND a.from_on<=?", []any{from, to}
	if raw := q.Get("depot"); raw != "" {
		n, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || n < 1 {
			return nil, fieldProblem("depot", "Must be a record id.", "Må være en post-id.")
		}
		where, args = where+" AND d.depot_id=?", append(args, n)
	}
	if raw := q.Get("driver"); raw != "" {
		n, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || n < 1 {
			return nil, fieldProblem("driver", "Must be a record id.", "Må være en post-id.")
		}
		where, args = where+" AND a.driver_id=?", append(args, n)
	}
	items, err := c.absencesOf(where, args...)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": items, "total": len(items)}, nil
}

type impactShift struct {
	ID       int64  `json:"id"`
	StartsAt int64  `json:"startsAt"`
	EndsAt   int64  `json:"endsAt"`
	Status   string `json:"status"`
}

type impactRoute struct {
	ID        int64  `json:"id"`
	Code      string `json:"code"`
	PlannedOn string `json:"plannedOn"`
	Status    string `json:"status"`
	Stops     int    `json:"stops"`
	Effect    string `json:"effect"` // unassign (draft), exception (published, loading), none (out)
}

type absenceImpact struct {
	Shifts []impactShift `json:"shifts"`
	Routes []impactRoute `json:"routes"`
}

// impactOf lists what an absence of the driver over the days would hit.
func (c *Ctx) impactOf(driver int64, from, to string) (*absenceImpact, error) {
	out := &absenceImpact{Shifts: []impactShift{}, Routes: []impactRoute{}}
	lo, hi := stamp(localInstant(from, 0)), stamp(localInstant(nextDay(to), 0))
	rows, err := c.db.Query("SELECT id,starts_at,ends_at,status FROM shifts WHERE driver_id=? AND status IN ('planned','confirmed') AND starts_at>=? AND starts_at<? ORDER BY starts_at", driver, lo, hi)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var s impactShift
		var a, b string
		if err := rows.Scan(&s.ID, &a, &b, &s.Status); err != nil {
			rows.Close()
			return nil, err
		}
		s.StartsAt, s.EndsAt = millis(a), millis(b)
		out.Shifts = append(out.Shifts, s)
	}
	rows.Close()
	rows, err = c.db.Query("SELECT id,code,planned_on,status,stops_total FROM routes WHERE driver_id=? AND status IN ('draft','published','loading','out') AND planned_on>=? AND planned_on<=? ORDER BY planned_on,id", driver, from, to)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var r impactRoute
		if err := rows.Scan(&r.ID, &r.Code, &r.PlannedOn, &r.Status, &r.Stops); err != nil {
			rows.Close()
			return nil, err
		}
		switch r.Status {
		case "draft":
			r.Effect = "unassign"
		case "published", "loading":
			r.Effect = "exception"
		default:
			r.Effect = "none"
		}
		out.Routes = append(out.Routes, r)
	}
	rows.Close()
	return out, nil
}

// checkAbsenceRange validates a driver and a range; it returns the driver's depot.
func (c *Ctx) checkAbsenceRange(driver int64, from, to string) (int64, error) {
	var p problems
	var depot int64
	var active bool
	switch err := c.db.QueryRow("SELECT depot_id,active FROM drivers WHERE id=?", driver).Scan(&depot, &active); {
	case err == sql.ErrNoRows:
		p.add("driverId", "There is no such driver.", "Det finnes ingen slik sjåfør.")
	case err != nil:
		return 0, err
	}
	if !isDate(from) {
		p.add("fromOn", "Enter the first day.", "Skriv inn første dag.")
	}
	if !isDate(to) {
		p.add("toOn", "Enter the last day.", "Skriv inn siste dag.")
	}
	if isDate(from) && isDate(to) {
		if to < from {
			p.add("toOn", "The last day is before the first.", "Siste dag er før første.")
		} else if mustDate(to).Sub(mustDate(from)).Hours()/24 > maxAbsenceDays {
			p.add("toOn", fmt.Sprintf("An absence is at most %d days.", maxAbsenceDays), fmt.Sprintf("Et fravær er høyst %d dager.", maxAbsenceDays))
		}
	}
	if len(p) > 0 {
		return 0, validation(p...)
	}
	return depot, nil
}

// absenceImpact is GET /api/absences/impact?driver=&from=&to=.
func (s *Server) absenceImpact(c *Ctx) (any, error) {
	q := c.r.URL.Query()
	driver, err := strconv.ParseInt(q.Get("driver"), 10, 64)
	if err != nil || driver < 1 {
		return nil, fieldProblem("driver", "Must be a record id.", "Må være en post-id.")
	}
	from, to := q.Get("from"), q.Get("to")
	if _, err := c.checkAbsenceRange(driver, from, to); err != nil {
		return nil, err
	}
	return c.impactOf(driver, from, to)
}

type absenceIn struct {
	DriverID int64  `json:"driverId"`
	FromOn   string `json:"fromOn"`
	ToOn     string `json:"toOn"`
	Kind     string `json:"kind"`
	Note     string `json:"note"`
}

// absenceCreate is POST /api/absences.
func (s *Server) absenceCreate(c *Ctx) (any, error) {
	var in absenceIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	in.Note = strings.TrimSpace(in.Note)
	depot, err := c.checkAbsenceRange(in.DriverID, in.FromOn, in.ToOn)
	if err != nil {
		return nil, err
	}
	var p problems
	if !contains(absenceKinds, in.Kind) {
		p.add("kind", "Choose a kind.", "Velg type fravær.")
	}
	tooLong(&p, "note", in.Note, 200)
	var clash int
	if err := c.db.QueryRow("SELECT COUNT(*) FROM driver_absences WHERE driver_id=? AND from_on<=? AND to_on>=?", in.DriverID, in.ToOn, in.FromOn).Scan(&clash); err != nil {
		return nil, err
	}
	if clash > 0 {
		p.add("fromOn", "The driver already has an absence in these days.", "Sjåføren har allerede fravær disse dagene.")
	}
	if len(p) > 0 {
		return nil, validation(p...)
	}
	if err := c.requireDepot(depot); err != nil {
		return nil, err
	}
	impact, err := c.impactOf(in.DriverID, in.FromOn, in.ToOn)
	if err != nil {
		return nil, err
	}
	now := c.now()
	stampNow := stamp(now)
	res, err := c.db.Exec("INSERT INTO driver_absences(driver_id,from_on,to_on,kind,note,created_at,updated_at) VALUES(?,?,?,?,?,?,?)",
		in.DriverID, in.FromOn, in.ToOn, in.Kind, in.Note, stampNow, stampNow)
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	for _, sh := range impact.Shifts {
		if _, err := c.db.Exec("UPDATE shifts SET status='cancelled',version=version+1,updated_at=? WHERE id=?", stampNow, sh.ID); err != nil {
			return nil, err
		}
	}
	unassigned, opened := []string{}, []string{}
	for _, r := range impact.Routes {
		switch r.Effect {
		case "unassign":
			if _, err := c.db.Exec("UPDATE routes SET driver_id=NULL,shift_id=NULL,version=version+1,updated_at=? WHERE id=?", stampNow, r.ID); err != nil {
				return nil, err
			}
			if _, err := c.db.Exec("UPDATE stops SET driver_id=NULL WHERE route_id=? AND status='pending'", r.ID); err != nil {
				return nil, err
			}
			unassigned = append(unassigned, r.Code)
		case "exception":
			exID, _, err := openException(c.db, "driverAbsent", excRefs{RouteID: r.ID, DriverID: in.DriverID}, now)
			if err != nil {
				return nil, err
			}
			var number string
			if err := c.db.QueryRow("SELECT number FROM exceptions WHERE id=?", exID).Scan(&number); err != nil {
				return nil, err
			}
			opened = append(opened, number)
		}
	}
	var name string
	if err := c.db.QueryRow("SELECT name FROM drivers WHERE id=?", in.DriverID).Scan(&name); err != nil {
		return nil, err
	}
	c.audit("absence.create", "driver", in.DriverID, fmt.Sprintf("Absence (%s) for %s, %s to %s", in.Kind, name, in.FromOn, in.ToOn),
		map[string]any{"absenceId": id, "cancelledShifts": len(impact.Shifts), "unassignedRoutes": unassigned, "exceptions": opened})
	rows, err := c.absencesOf("a.id=?", id)
	if err != nil || len(rows) != 1 {
		return nil, fmt.Errorf("absence %d not read back: %v", id, err)
	}
	c.Status = 201
	return map[string]any{"absence": rows[0], "cancelledShifts": len(impact.Shifts), "unassignedRoutes": unassigned, "exceptions": opened}, nil
}

// absenceDelete is DELETE /api/absences/{id}. The shifts it cancelled stay cancelled: the
// dispatcher plans them again.
func (s *Server) absenceDelete(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	rows, err := c.absencesOf("a.id=?", id)
	if err != nil {
		return nil, err
	}
	if len(rows) == 0 {
		return nil, notFound()
	}
	a := rows[0]
	var depot int64
	if err := c.db.QueryRow("SELECT depot_id FROM drivers WHERE id=?", a.DriverID).Scan(&depot); err != nil {
		return nil, err
	}
	if err := c.requireDepot(depot); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec("DELETE FROM driver_absences WHERE id=?", id); err != nil {
		return nil, err
	}
	c.audit("absence.delete", "driver", a.DriverID, fmt.Sprintf("Removed absence (%s) for %s, %s to %s", a.Kind, a.DriverName, a.FromOn, a.ToOn), map[string]any{"absenceId": id})
	return map[string]any{"deleted": id}, nil
}
