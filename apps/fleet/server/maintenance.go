package main

import (
	"database/sql"
	"fmt"
	"sort"
	"strings"
	"time"
)

// Maintenance plans (plan 5.6, screen 23): two kinds. An interval plan is due by time and/or
// distance since the last completed work; a calendar plan carries the rule text and its dates
// (the client computes them: Klar.Recurrence has no Go twin, so the server stores and validates).

var planKinds = []string{"service", "cooling_unit", "tachograph", "tyres", "inspection"}

// planSoonKm is the distance inside which an interval plan counts as due.
const planSoonKm = 1500

type planRow struct {
	ID         int64    `json:"id"`
	VehicleID  int64    `json:"vehicleId"`
	Plate      string   `json:"plate"`
	Title      string   `json:"title"`
	Kind       string   `json:"kind"`
	Basis      string   `json:"basis"`
	EveryDays  *int     `json:"everyDays"`
	EveryKm    *int     `json:"everyKm"`
	Rrule      *string  `json:"rrule"`
	StartOn    *string  `json:"startOn"`
	LeadDays   int      `json:"leadDays"`
	LastDoneOn *string  `json:"lastDoneOn"`
	LastDoneKm *int     `json:"lastDoneKm"`
	NextDueOn  *string  `json:"nextDueOn"`
	NextDueKm  *int     `json:"nextDueKm"`
	OdometerKm int      `json:"odometerKm"`
	Version    int      `json:"version"`
	Dates      []string `json:"dates"`
	DatesLeft  int      `json:"datesLeft"`
	DueInDays  *int     `json:"dueInDays"`
	KmLeft     *int     `json:"kmLeft"`
	Reason     string   `json:"reason"`
	Overdue    bool     `json:"overdue"`
}

type planIn struct {
	Version    int      `json:"version"`
	VehicleID  int64    `json:"vehicleId"`
	Title      string   `json:"title"`
	Kind       string   `json:"kind"`
	Basis      string   `json:"basis"`
	EveryDays  *int     `json:"everyDays"`
	EveryKm    *int     `json:"everyKm"`
	Rrule      string   `json:"rrule"`
	StartOn    string   `json:"startOn"`
	Dates      []string `json:"dates"`
	LeadDays   int      `json:"leadDays"`
	LastDoneOn string   `json:"lastDoneOn"`
	LastDoneKm *int     `json:"lastDoneKm"`
}

func parseDay(s string) (time.Time, bool) {
	t, err := time.Parse("2006-01-02", s)
	return t, err == nil
}

func daysBetween(from, to string) int {
	a, _ := parseDay(from)
	b, _ := parseDay(to)
	return int(b.Sub(a).Hours() / 24)
}

// nextDue is the arithmetic of plan 5.6, in one place: an interval plan is due `everyDays` after
// the last completed work and `everyKm` after its odometer (a service done late moves the next one
// later, one done early moves it earlier); a calendar plan is due on the first stored date after
// the last completed work (or today, when there is none).
func nextDue(basis string, everyDays, everyKm *int, lastOn string, lastKm *int, dates []string, today string) (on *string, km *int) {
	if basis == "interval" {
		if everyDays != nil && lastOn != "" {
			d := addDays(lastOn, *everyDays)
			on = &d
		}
		if everyKm != nil && lastKm != nil {
			k := *lastKm + *everyKm
			km = &k
		}
		return
	}
	after := today
	if lastOn != "" {
		after = lastOn
	}
	for _, d := range dates {
		if d > after || (lastOn == "" && d >= after) {
			dd := d
			on = &dd
			return
		}
	}
	return
}

const planColumns = `p.id,p.vehicle_id,v.plate,p.title,p.kind,p.basis,p.every_days,p.every_km,p.rrule,p.start_on,p.lead_days,p.last_done_on,p.last_done_km,
	p.next_due_on,p.next_due_km,v.odometer_km,p.version`

func (c *Ctx) scanPlans(q string, args ...any) ([]planRow, error) {
	rows, err := c.db.Query("SELECT "+planColumns+" FROM maintenance_plans p JOIN vehicles v ON v.id=p.vehicle_id "+q, args...)
	if err != nil {
		return nil, err
	}
	out := []planRow{}
	for rows.Next() {
		var p planRow
		var ed, ek, lk, nk sql.NullInt64
		var rr, st, lo, no sql.NullString
		if err := rows.Scan(&p.ID, &p.VehicleID, &p.Plate, &p.Title, &p.Kind, &p.Basis, &ed, &ek, &rr, &st, &p.LeadDays, &lo, &lk, &no, &nk, &p.OdometerKm, &p.Version); err != nil {
			rows.Close()
			return nil, err
		}
		p.EveryDays, p.EveryKm, p.LastDoneKm, p.NextDueKm = optInt(ed), optInt(ek), optInt(lk), optInt(nk)
		p.Rrule, p.StartOn, p.LastDoneOn, p.NextDueOn = optText(rr), optText(st), optText(lo), optText(no)
		out = append(out, p)
	}
	rows.Close()
	today := c.s.today()
	for i := range out {
		p := &out[i]
		p.Dates = []string{}
		if p.Basis == "calendar" {
			dr, err := c.db.Query("SELECT due_on FROM maintenance_plan_dates WHERE plan_id=? ORDER BY due_on", p.ID)
			if err != nil {
				return nil, err
			}
			for dr.Next() {
				var d string
				_ = dr.Scan(&d)
				p.Dates = append(p.Dates, d)
				if d > today {
					p.DatesLeft++
				}
			}
			dr.Close()
		}
		describePlan(p, today)
	}
	return out, nil
}

// describePlan fills the "which comes first and how far" fields.
func describePlan(p *planRow, today string) {
	if p.NextDueOn != nil {
		d := daysBetween(today, *p.NextDueOn)
		p.DueInDays = &d
	}
	if p.NextDueKm != nil {
		k := *p.NextDueKm - p.OdometerKm
		p.KmLeft = &k
	}
	byDate := p.DueInDays != nil
	byKm := p.KmLeft != nil
	switch {
	case byDate && byKm:
		// whichever comes first: compare the date with the distance at an even 100 km a day
		if *p.KmLeft <= 0 || (*p.DueInDays > 0 && *p.KmLeft/100 < *p.DueInDays) {
			p.Reason = "distance"
		} else {
			p.Reason = "date"
		}
	case byKm:
		p.Reason = "distance"
	case byDate:
		p.Reason = "date"
	}
	p.Overdue = (byDate && *p.DueInDays < 0) || (byKm && *p.KmLeft < 0)
}

func (p planRow) soon() bool {
	if p.Overdue {
		return true
	}
	return (p.DueInDays != nil && *p.DueInDays <= p.LeadDays) || (p.KmLeft != nil && *p.KmLeft <= planSoonKm)
}

// planList is GET /api/maintenance/plans?vehicle=.
func (s *Server) planList(c *Ctx) (any, error) {
	where, args := "WHERE p.active=1", []any{}
	if v := c.r.URL.Query().Get("vehicle"); v != "" {
		where += " AND p.vehicle_id=?"
		args = append(args, v)
	}
	return c.scanPlans(where+" ORDER BY v.plate,p.next_due_on,p.id", args...)
}

// planDue is GET /api/maintenance/due: the plans inside their lead days or 1 500 km, and the
// overdue ones, the most overdue first. filter=overdue keeps only the overdue ones.
func (s *Server) planDue(c *Ctx) (any, error) {
	all, err := c.scanPlans(`WHERE p.active=1 AND v.status<>'retired'`)
	if err != nil {
		return nil, err
	}
	out := []planRow{}
	for _, p := range all {
		if p.soon() && (c.r.URL.Query().Get("filter") != "overdue" || p.Overdue) {
			out = append(out, p)
		}
	}
	key := func(p planRow) int {
		k := 1 << 30
		if p.DueInDays != nil {
			k = *p.DueInDays
		}
		if p.KmLeft != nil && *p.KmLeft/100 < k {
			k = *p.KmLeft / 100
		}
		return k
	}
	sort.SliceStable(out, func(i, j int) bool {
		if ki, kj := key(out[i]), key(out[j]); ki != kj {
			return ki < kj
		}
		return out[i].Plate < out[j].Plate
	})
	return out, nil
}

// planTiles is GET /api/maintenance/tiles.
func (s *Server) planTiles(c *Ctx) (any, error) {
	all, err := c.scanPlans(`WHERE p.active=1 AND v.status<>'retired'`)
	if err != nil {
		return nil, err
	}
	t := map[string]int{"overdue": 0, "dueSoon": 0, "inWorkshop": 0, "inProgress": 0}
	for _, p := range all {
		if p.Overdue {
			t["overdue"]++
		} else if p.soon() {
			t["dueSoon"]++
		}
	}
	today := c.s.today()
	var ws, ip int
	if err := c.db.QueryRow(`SELECT COUNT(DISTINCT vehicle_id) FROM work_orders WHERE status IN ('scheduled','in_progress') AND COALESCE(from_on,due_on)<=? AND COALESCE(to_on,due_on)>=?`,
		today, today).Scan(&ws); err != nil {
		return nil, err
	}
	if err := c.db.QueryRow(`SELECT COUNT(*) FROM work_orders WHERE status='in_progress'`).Scan(&ip); err != nil {
		return nil, err
	}
	t["inWorkshop"], t["inProgress"] = ws, ip
	return t, nil
}

// checkPlan holds every rule of the plan form; it writes nothing.
func (c *Ctx) checkPlan(in planIn, current *planRow) (planIn, error) {
	var p problems
	in.Title, in.Rrule = strings.TrimSpace(in.Title), strings.TrimSpace(in.Rrule)
	if in.Title == "" {
		p.add("title", "Enter a name for the plan.", "Skriv inn et navn på planen.")
	}
	tooLong(&p, "title", in.Title, 80)
	if !contains(planKinds, in.Kind) {
		p.add("kind", "Choose what kind of work it is.", "Velg hva slags arbeid det er.")
	}
	if in.LeadDays < 0 || in.LeadDays > 120 {
		p.add("leadDays", "Enter the warning time in days (0 to 120).", "Skriv inn varselstiden i dager (0 til 120).")
	}
	switch in.Basis {
	case "interval":
		if in.EveryDays == nil && in.EveryKm == nil {
			p.add("everyDays", "Enter a number of days, a distance, or both.", "Skriv inn antall dager, en distanse, eller begge deler.")
		}
		if in.EveryDays != nil && (*in.EveryDays < 1 || *in.EveryDays > 3650) {
			p.add("everyDays", "Enter days between 1 and 3 650.", "Skriv inn dager mellom 1 og 3 650.")
		}
		if in.EveryKm != nil && (*in.EveryKm < 1 || *in.EveryKm > 1000000) {
			p.add("everyKm", "Enter a distance between 1 and 1 000 000 km.", "Skriv inn en distanse mellom 1 og 1 000 000 km.")
		}
		in.Rrule, in.StartOn, in.Dates = "", "", nil
	case "calendar":
		in.EveryDays, in.EveryKm = nil, nil
		if in.Rrule == "" {
			p.add("rrule", "Choose how the plan repeats.", "Velg hvordan planen gjentas.")
		}
		tooLong(&p, "rrule", in.Rrule, 200)
		if _, ok := parseDay(in.StartOn); !ok {
			p.add("startOn", "Enter the day the plan starts.", "Skriv inn dagen planen starter.")
		}
		switch n := len(in.Dates); {
		case n < 1 || n > 60:
			p.add("dates", "A calendar plan needs 1 to 60 dates.", "En kalenderplan trenger 1 til 60 datoer.")
		default:
			for i, d := range in.Dates {
				if _, ok := parseDay(d); !ok {
					p.add("dates", fmt.Sprintf("Date %d is not a date.", i+1), fmt.Sprintf("Dato %d er ikke en dato.", i+1))
					break
				}
				if i > 0 && d <= in.Dates[i-1] {
					p.add("dates", "The dates must come in ascending order.", "Datoene må komme i stigende rekkefølge.")
					break
				}
				if in.StartOn != "" && d < in.StartOn {
					p.add("dates", "A date is before the start day.", "En dato er før startdagen.")
					break
				}
			}
		}
	default:
		p.add("basis", "Choose interval or calendar.", "Velg intervall eller kalender.")
	}
	if in.LastDoneOn != "" {
		if _, ok := parseDay(in.LastDoneOn); !ok {
			p.add("lastDoneOn", "Enter the day the work was done.", "Skriv inn dagen arbeidet ble gjort.")
		} else if in.LastDoneOn > c.s.today() {
			p.add("lastDoneOn", "The work cannot be done in the future.", "Arbeidet kan ikke være gjort i fremtiden.")
		}
	}
	if in.LastDoneKm != nil && (*in.LastDoneKm < 0 || *in.LastDoneKm > 5000000) {
		p.add("lastDoneKm", "Enter the odometer in kilometres.", "Skriv inn kilometerstanden.")
	}
	if len(p) > 0 {
		return in, validation(p...)
	}
	return in, nil
}

// savePlan writes a checked plan and its dates, and returns the stored row.
func (c *Ctx) savePlan(id int64, in planIn) (int64, error) {
	var odo int
	if err := c.db.QueryRow("SELECT odometer_km FROM vehicles WHERE id=?", in.VehicleID).Scan(&odo); err != nil {
		return 0, err
	}
	today := c.s.today()
	if in.Basis == "interval" && in.LastDoneOn == "" {
		// a new plan counts from today and the odometer now
		in.LastDoneOn = today
		if in.LastDoneKm == nil {
			in.LastDoneKm = &odo
		}
	}
	if in.LastDoneOn != "" && in.LastDoneKm == nil {
		in.LastDoneKm = &odo
	}
	on, km := nextDue(in.Basis, in.EveryDays, in.EveryKm, in.LastDoneOn, in.LastDoneKm, in.Dates, today)
	var lastOn, rr, st any
	var lastKm any
	if in.LastDoneOn != "" {
		lastOn, lastKm = in.LastDoneOn, in.LastDoneKm
	}
	if in.Rrule != "" {
		rr, st = in.Rrule, in.StartOn
	}
	now := stamp(c.now())
	if id == 0 {
		r, err := c.db.Exec(`INSERT INTO maintenance_plans(vehicle_id,title,kind,basis,every_days,every_km,rrule,start_on,lead_days,last_done_on,last_done_km,next_due_on,next_due_km,active,created_at,updated_at)
			VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,1,?,?)`, in.VehicleID, in.Title, in.Kind, in.Basis, in.EveryDays, in.EveryKm, rr, st, in.LeadDays, lastOn, lastKm, on, km, now, now)
		if err != nil {
			return 0, err
		}
		id, _ = r.LastInsertId()
	} else {
		if _, err := c.db.Exec(`UPDATE maintenance_plans SET title=?,kind=?,basis=?,every_days=?,every_km=?,rrule=?,start_on=?,lead_days=?,last_done_on=?,last_done_km=?,
			next_due_on=?,next_due_km=?,version=version+1,updated_at=? WHERE id=?`, in.Title, in.Kind, in.Basis, in.EveryDays, in.EveryKm, rr, st, in.LeadDays, lastOn, lastKm, on, km, now, id); err != nil {
			return 0, err
		}
		if _, err := c.db.Exec("DELETE FROM maintenance_plan_dates WHERE plan_id=?", id); err != nil {
			return 0, err
		}
	}
	for _, d := range in.Dates {
		if _, err := c.db.Exec("INSERT INTO maintenance_plan_dates(plan_id,due_on) VALUES(?,?)", id, d); err != nil {
			return 0, err
		}
	}
	return id, nil
}

func (c *Ctx) onePlan(id int64) (*planRow, error) {
	l, err := c.scanPlans("WHERE p.id=?", id)
	if err != nil {
		return nil, err
	}
	if len(l) == 0 {
		return nil, notFound()
	}
	return &l[0], nil
}

// planCreate is POST /api/maintenance/plans.
func (s *Server) planCreate(c *Ctx) (any, error) {
	var in planIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	var depot int64
	switch err := c.db.QueryRow("SELECT depot_id FROM vehicles WHERE id=? AND status<>'retired'", in.VehicleID).Scan(&depot); {
	case err == sql.ErrNoRows:
		return nil, fieldProblem("vehicleId", "Choose a vehicle.", "Velg et kjøretøy.")
	case err != nil:
		return nil, err
	}
	if err := c.requireDepot(depot); err != nil {
		return nil, err
	}
	in, err := c.checkPlan(in, nil)
	if err != nil {
		return nil, err
	}
	id, err := c.savePlan(0, in)
	if err != nil {
		return nil, err
	}
	c.audit("plan.create", "plan", id, "Created maintenance plan "+in.Title, nil)
	c.Status = 201
	return c.onePlan(id)
}

// planUpdate is PUT /api/maintenance/plans/{id}. Sending lastDoneOn and lastDoneKm records work
// done: the next due date and distance move with it.
func (s *Server) planUpdate(c *Ctx) (any, error) {
	id, err := c.pathID("id")
	if err != nil {
		return nil, err
	}
	var in planIn
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := c.onePlan(id)
	if err != nil {
		return nil, err
	}
	var depot int64
	if err := c.db.QueryRow("SELECT depot_id FROM vehicles WHERE id=?", cur.VehicleID).Scan(&depot); err != nil {
		return nil, err
	}
	if err := c.requireDepot(depot); err != nil {
		return nil, err
	}
	if in.Version != cur.Version {
		return nil, conflictWith("Someone else changed plan "+cur.Title+". Load the latest and try again.",
			"Noen andre har endret planen "+cur.Title+". Last inn siste versjon og prøv igjen.", cur)
	}
	in.VehicleID = cur.VehicleID
	in, err = c.checkPlan(in, cur)
	if err != nil {
		return nil, err
	}
	if _, err := c.savePlan(id, in); err != nil {
		return nil, err
	}
	c.audit("plan.update", "plan", id, "Edited maintenance plan "+in.Title, nil)
	return c.onePlan(id)
}
