package main

import (
	"sort"
	"strconv"
	"time"
)

// Utilisation and cost (plan screen 30, D5): how full the vehicles drive, how much a driving hour
// and a kilometre give, how many of the depot's days a vehicle is used, how much of a shift is work,
// and what a stop costs. The routes that went out in the period are the whole basis. Every amount
// is a whole number of øre, rounded once per route, so the rows add up to the headline in every
// grouping. The cost of a route is the one of the dashboard: the vehicle's day, its kilometres and
// the driver's paid minutes.

var utilisationGroups = []string{"kind", "vehicle", "driver", "depot"}

type utilisationRow struct {
	Key       string `json:"key"`
	Label     string `json:"label"`
	Routes    int    `json:"routes"`
	Stops     int    `json:"stops"`
	KmX10     int    `json:"kmX10"`
	LoadG     int    `json:"loadG"`     // the heaviest load of each route
	CapacityG int    `json:"capacityG"` // what the vehicle of each route takes
	DriveMin  int    `json:"driveMin"`
	WorkMin   int    `json:"workMin"`  // driving and service
	ShiftMin  int    `json:"shiftMin"` // the shifts of the drivers, without the break
	DaysUsed  int    `json:"daysUsed"`
	DaysOpen  int    `json:"daysOpen"` // days the depot drove and the vehicle was not in the workshop
	CostMinor int64  `json:"costMinor"`
	PerStop   *int64 `json:"costPerStopMinor"`
}

func (r *utilisationRow) add(o utilisationRow) {
	r.Routes += o.Routes
	r.Stops += o.Stops
	r.KmX10 += o.KmX10
	r.LoadG += o.LoadG
	r.CapacityG += o.CapacityG
	r.DriveMin += o.DriveMin
	r.WorkMin += o.WorkMin
	r.ShiftMin += o.ShiftMin
	r.DaysUsed += o.DaysUsed
	r.DaysOpen += o.DaysOpen
	r.CostMinor += o.CostMinor
}

// perStop rounds half up.
func (r *utilisationRow) perStop() {
	if r.Stops > 0 {
		v := (r.CostMinor + int64(r.Stops)/2) / int64(r.Stops)
		r.PerStop = &v
	}
}

type utilisationData struct {
	rows     map[string]*utilisationRow
	vehicles map[int64]string // the group of a vehicle
	depots   map[int64]int64  // the depot of a vehicle
	used     map[int64]map[string]bool
	open     map[int64]map[string]bool // the days a depot drove
	drivers  map[int64]string
}

func (u *utilisationData) row(key, label string) *utilisationRow {
	if u.rows[key] == nil {
		u.rows[key] = &utilisationRow{Key: key, Label: label}
	}
	return u.rows[key]
}

// utilisation answers the rows of the grouping and their sum.
func (c *Ctx) utilisation(f reportFrame) ([]utilisationRow, utilisationRow, error) {
	var total utilisationRow
	u := utilisationData{rows: map[string]*utilisationRow{}, vehicles: map[int64]string{}, depots: map[int64]int64{},
		used: map[int64]map[string]bool{}, open: map[int64]map[string]bool{}, drivers: map[int64]string{}}
	clause, args := depotAnd("r.depot_id", f.Depot, []any{f.From, f.To})
	rows, err := c.db.Query(`SELECT r.planned_on,r.depot_id,p.name,COALESCE(r.vehicle_id,0),COALESCE(v.plate,''),COALESCE(v.kind,''),COALESCE(v.capacity_g,0),COALESCE(v.day_minor,0),COALESCE(v.km_minor,0),
		COALESCE(r.driver_id,0),COALESCE(d.name,''),COALESCE(d.hourly_minor,0),COALESCE(r.actual_km_x10,r.planned_km_x10),r.peak_g,r.stops_total,
		r.planned_drive_min,r.planned_service_min,r.planned_wait_min,r.planned_break_min
		FROM routes r JOIN depots p ON p.id=r.depot_id LEFT JOIN vehicles v ON v.id=r.vehicle_id LEFT JOIN drivers d ON d.id=r.driver_id
		WHERE r.planned_on>=? AND r.planned_on<=? AND r.status IN ('out','completed')`+clause+" ORDER BY r.id", args...)
	if err != nil {
		return nil, total, err
	}
	for rows.Next() {
		var day, depotName, plate, kind, driverName string
		var depot, vehicle, driver int64
		var capacity, dayMinor, kmMinor, hourly, km, peak, stops, drive, service, wait, pause int
		if err := rows.Scan(&day, &depot, &depotName, &vehicle, &plate, &kind, &capacity, &dayMinor, &kmMinor, &driver, &driverName, &hourly, &km, &peak, &stops,
			&drive, &service, &wait, &pause); err != nil {
			rows.Close()
			return nil, total, err
		}
		var r *utilisationRow
		switch f.Group {
		case "vehicle":
			r = u.row(strconv.FormatInt(vehicle, 10), plate)
		case "driver":
			r = u.row(strconv.FormatInt(driver, 10), driverName)
		case "depot":
			r = u.row(strconv.FormatInt(depot, 10), depotName)
		default:
			r = u.row(kind, kind)
		}
		cost := int64(dayMinor) + int64(kmMinor*km+5)/10 + int64(hourly*(drive+service+wait+pause)+30)/60
		r.add(utilisationRow{Routes: 1, Stops: stops, KmX10: km, LoadG: peak, CapacityG: capacity, DriveMin: drive, WorkMin: drive + service, CostMinor: cost})
		if vehicle > 0 {
			u.vehicles[vehicle] = r.Key
			u.depots[vehicle] = depot
			mark(u.used, vehicle, day)
		}
		if driver > 0 {
			u.drivers[driver] = r.Key
		}
		mark(u.open, depot, day)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, total, err
	}
	if err := c.vehicleDays(f, &u); err != nil {
		return nil, total, err
	}
	if err := c.shiftMinutesOf(f, &u); err != nil {
		return nil, total, err
	}
	out := make([]utilisationRow, 0, len(u.rows))
	for _, r := range u.rows {
		total.add(*r)
		r.perStop()
		out = append(out, *r)
	}
	total.perStop()
	sort.Slice(out, func(i, j int) bool {
		if out[i].Label != out[j].Label {
			return out[i].Label < out[j].Label
		}
		return out[i].Key < out[j].Key
	})
	return out, total, nil
}

func mark(days map[int64]map[string]bool, id int64, day string) {
	if days[id] == nil {
		days[id] = map[string]bool{}
	}
	days[id][day] = true
}

// vehicleDays counts, for each vehicle that drove, the days it was used and the days its depot
// drove without it standing in the workshop. By driver a vehicle belongs to no row.
func (c *Ctx) vehicleDays(f reportFrame, u *utilisationData) error {
	if f.Group == "driver" {
		return nil
	}
	shop := map[int64]map[string]bool{}
	rows, err := c.db.Query("SELECT vehicle_id,from_on,to_on FROM work_orders WHERE status<>'cancelled' AND from_on IS NOT NULL AND to_on IS NOT NULL AND from_on<=? AND to_on>=?", f.To, f.From)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var id int64
		var from, to string
		if err := rows.Scan(&id, &from, &to); err != nil {
			return err
		}
		if !isDate(from) || !isDate(to) {
			continue
		}
		for day := max(from, f.From); day <= min(to, f.To); day = nextDay(day) {
			mark(shop, id, day)
		}
	}
	for id, key := range u.vehicles {
		r := u.rows[key]
		r.DaysUsed += len(u.used[id])
		for day := range u.open[u.depots[id]] {
			if u.used[id][day] || !shop[id][day] {
				r.DaysOpen++
			}
		}
	}
	return rows.Err()
}

// shiftMinutesOf adds the shifts of the drivers that drove. Only the driver and depot groupings can
// say whose they are: a driver may take vehicles of several kinds.
func (c *Ctx) shiftMinutesOf(f reportFrame, u *utilisationData) error {
	if f.Group != "driver" && f.Group != "depot" {
		return nil
	}
	rows, err := c.db.Query("SELECT driver_id,starts_at,ends_at,break_min FROM shifts WHERE status<>'cancelled' AND starts_at>=? AND starts_at<?", stamp(localInstant(f.From, 0)), stamp(localInstant(nextDay(f.To), 0)))
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var driver int64
		var from, to string
		var pause int
		if err := rows.Scan(&driver, &from, &to, &pause); err != nil {
			return err
		}
		if key, ok := u.drivers[driver]; ok {
			u.rows[key].ShiftMin += int(time.Duration(millis(to)-millis(from))*time.Millisecond/time.Minute) - pause
		}
	}
	return rows.Err()
}

// reportUtilisation is GET /api/reports/utilisation.
func (s *Server) reportUtilisation(c *Ctx) (any, error) {
	f, err := c.reportFrame(utilisationGroups, "kind")
	if err != nil {
		return nil, err
	}
	rows, total, err := c.utilisation(f)
	if err != nil {
		return nil, err
	}
	total.Key, total.Label = f.Group, ""
	return map[string]any{"summary": total, "rows": rows, "currency": "NOK", "from": f.From, "to": f.To}, nil
}

// reportUtilisationExport is GET /api/reports/utilisation/export.csv.
func (s *Server) reportUtilisationExport(c *Ctx) (any, error) {
	f, err := c.reportFrame(utilisationGroups, "kind")
	if err != nil {
		return nil, err
	}
	rows, _, err := c.utilisation(f)
	if err != nil {
		return nil, err
	}
	lang := c.Say(langEN, langNB)
	out := s.csvStart("utilisation-"+f.Group, lang, []string{pick(lang, "Group", "Gruppe"), pick(lang, "Routes", "Ruter"), pick(lang, "Stops", "Stopp"), pick(lang, "Kilometres", "Kilometer"),
		pick(lang, "Load (kg)", "Last (kg)"), pick(lang, "Capacity (kg)", "Kapasitet (kg)"), pick(lang, "Driving minutes", "Kjøreminutter"), pick(lang, "Driving and service minutes", "Kjøre- og serviceminutter"),
		pick(lang, "Shift minutes", "Vaktminutter"), pick(lang, "Days used", "Dager brukt"), pick(lang, "Days available", "Dager tilgjengelig"), pick(lang, "Cost (NOK)", "Kostnad (NOK)"), pick(lang, "Cost per stop (NOK)", "Kostnad per stopp (NOK)")})
	kroner := func(minor int64) string {
		return strconv.FormatInt(minor/100, 10) + "." + string(rune('0'+minor/10%10)) + string(rune('0'+minor%10))
	}
	for _, r := range rows {
		per := ""
		if r.PerStop != nil {
			per = kroner(*r.PerStop)
		}
		if !out.row(r.Label, strconv.Itoa(r.Routes), strconv.Itoa(r.Stops), strconv.FormatFloat(float64(r.KmX10)/10, 'f', 1, 64), strconv.Itoa(r.LoadG/1000), strconv.Itoa(r.CapacityG/1000),
			strconv.Itoa(r.DriveMin), strconv.Itoa(r.WorkMin), strconv.Itoa(r.ShiftMin), strconv.Itoa(r.DaysUsed), strconv.Itoa(r.DaysOpen), kroner(r.CostMinor), per) {
			break
		}
	}
	return out.finish(), nil
}
