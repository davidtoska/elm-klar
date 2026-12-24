package main

import (
	"sort"
	"strconv"
)

// The Calendar tab of the maintenance screen (D6): what falls due and which vehicles are in the
// workshop on each day of a period.

const calendarMaxDays = 100

type calendarItem struct {
	Key     string `json:"key"`
	Kind    string `json:"kind"` // plan or order
	Plate   string `json:"plate"`
	Vehicle int64  `json:"vehicleId"`
	Title   string `json:"title"`
	FromOn  string `json:"fromOn"`
	ToOn    string `json:"toOn"` // the same day for a plan
	OrderID *int64 `json:"orderId"`
	Number  string `json:"number"`
	Status  string `json:"status"` // of the work order; due or overdue for a plan
}

type calendarDay struct {
	Day      string `json:"day"`
	Due      int    `json:"due"`      // plans whose next service falls on the day
	Workshop int    `json:"workshop"` // vehicles in the workshop on the day
}

// maintenanceCalendar is GET /api/maintenance/calendar?from=&to=: the items that touch the period
// and the count of each day that has any. The days are the period's own: a stay in the workshop
// that starts before it is counted from its first day.
func (s *Server) maintenanceCalendar(c *Ctx) (any, error) {
	from, to := c.r.URL.Query().Get("from"), c.r.URL.Query().Get("to")
	for name, day := range map[string]string{"from": from, "to": to} {
		if !isDate(day) {
			return nil, fieldProblem(name, "Use a date like 2026-12-01.", "Bruk en dato som 2026-12-01.")
		}
	}
	if to < from || daysBetween(from, to) > calendarMaxDays {
		return nil, fieldProblem("to", "The period is at most 100 days and ends after it starts.", "Perioden er høyst 100 dager og slutter etter at den starter.")
	}
	today := s.today()
	items := []calendarItem{}
	plans, err := c.scanPlans("WHERE p.active=1 AND v.status<>'retired' AND p.next_due_on>=? AND p.next_due_on<=? ORDER BY p.next_due_on,v.plate,p.id", from, to)
	if err != nil {
		return nil, err
	}
	due := map[string]int{}
	for _, p := range plans {
		status := "due"
		if *p.NextDueOn < today {
			status = "overdue"
		}
		due[*p.NextDueOn]++
		items = append(items, calendarItem{Key: "p" + strconv.FormatInt(p.ID, 10), Kind: "plan", Plate: p.Plate, Vehicle: p.VehicleID, Title: p.Title, FromOn: *p.NextDueOn, ToOn: *p.NextDueOn, Status: status})
	}
	rows, err := c.db.Query(`SELECT w.id,w.number,w.vehicle_id,v.plate,w.title,w.status,COALESCE(w.from_on,w.due_on),COALESCE(w.to_on,w.due_on) FROM work_orders w JOIN vehicles v ON v.id=w.vehicle_id
		WHERE (w.status IN ('scheduled','in_progress') OR (w.status='done' AND w.from_on IS NOT NULL)) AND COALESCE(w.from_on,w.due_on)<=? AND COALESCE(w.to_on,w.due_on)>=? ORDER BY 7,v.plate,w.id`, to, from)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	shop := map[string]map[int64]bool{}
	for rows.Next() {
		var id int64
		x := calendarItem{Kind: "order"}
		if err := rows.Scan(&id, &x.Number, &x.Vehicle, &x.Plate, &x.Title, &x.Status, &x.FromOn, &x.ToOn); err != nil {
			return nil, err
		}
		x.Key, x.OrderID = "w"+strconv.FormatInt(id, 10), &id
		items = append(items, x)
		for day := max(x.FromOn, from); isDate(day) && day <= min(x.ToOn, to); day = nextDay(day) {
			if shop[day] == nil {
				shop[day] = map[int64]bool{}
			}
			shop[day][x.Vehicle] = true
		}
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	days := []calendarDay{}
	for day := from; day <= to; day = nextDay(day) {
		if d := (calendarDay{day, due[day], len(shop[day])}); d.Due+d.Workshop > 0 {
			days = append(days, d)
		}
	}
	sort.SliceStable(items, func(i, j int) bool { return items[i].FromOn < items[j].FromOn })
	return map[string]any{"from": from, "to": to, "days": days, "items": items}, nil
}
