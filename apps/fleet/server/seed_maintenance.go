package main

import (
	"fmt"
	"time"
)

// addMonths moves a date by n months; start days are 1-28, so the day never changes.
func addMonths(day string, n int) string {
	t, _ := time.Parse("2006-01-02", day)
	return t.AddDate(0, n, 0).Format("2006-01-02")
}

// occurrences lists start, start + step months, ... up to and including `until`.
func occurrences(start string, step int, until string) []string {
	var out []string
	for d, i := start, 0; d <= until; i++ {
		out = append(out, d)
		d = addMonths(start, step*(i+1))
	}
	return out
}

// seedMaintenance writes absences, maintenance plans (the calendar ones with the literal rule
// texts), their dates, and work orders with lines.
func (sd *seeder) seedMaintenance() {
	sd.seedAbsences()
	type veh struct {
		id            int64
		depot         int64
		kind          string
		odo           int
		cooled, regul bool
	}
	var vs []veh
	rows, err := sd.tx.Query("SELECT id,depot_id,kind,odometer_km,cooled,regulated FROM vehicles ORDER BY id")
	if err != nil {
		panic(err)
	}
	for rows.Next() {
		var v veh
		var c, r int
		_ = rows.Scan(&v.id, &v.depot, &v.kind, &v.odo, &c, &r)
		v.cooled, v.regul = c == 1, r == 1
		vs = append(vs, v)
	}
	rows.Close()
	full := sd.spec.name == "full"
	until := addDays(sd.today, 430)
	tyreDates := [2][2]int{{10, 15}, {5, 1}} // month, day
	tyreNorth := [2][2]int{{11, 1}, {5, 15}}
	servicePlan := map[int64]int64{}
	plan := func(v veh, title, kind, basis string, everyDays, everyKm int, rrule, start, lastOn string, lastKm int, dates []string, next string, nextKm any) int64 {
		var ed, ek, rr, st, lo, lk any
		if everyDays > 0 {
			ed = everyDays
		}
		if everyKm > 0 {
			ek = everyKm
		}
		if rrule != "" {
			rr = rrule
		}
		if start != "" {
			st = start
		}
		if lastOn != "" {
			lo, lk = lastOn, lastKm
		}
		id := sd.exec(`INSERT INTO maintenance_plans(vehicle_id,title,kind,basis,every_days,every_km,rrule,start_on,lead_days,last_done_on,last_done_km,next_due_on,next_due_km,active,created_at,updated_at)
			VALUES(?,?,?,?,?,?,?,?,14,?,?,?,?,1,?,?)`, v.id, title, kind, basis, ed, ek, rr, st, lo, lk, next, nextKm, sd.created, sd.created)
		for _, d := range dates {
			sd.exec("INSERT INTO maintenance_plan_dates(plan_id,due_on) VALUES(?,?)", id, d)
		}
		return id
	}
	interval := func(i int, v veh, title, kind string, days, km int) int64 {
		lastOn := addDays(sd.today, -(20 + sd.rng.IntN(days-60)))
		if i == 0 { // EL 10001: overdue by 12 days
			lastOn = addDays(sd.today, -days-12)
		}
		lastKm := v.odo - sd.rng.between(1000, km-2000)
		return plan(v, title, kind, "interval", days, km, "", "", lastOn, lastKm, nil, addDays(lastOn, days), lastKm+km)
	}
	for i, v := range vs {
		km := 30000
		if v.regul {
			km = 20000
		}
		servicePlan[v.id] = interval(i, v, "Service", "service", 365, km)
		if v.cooled {
			interval(i+1, v, "Cooling unit service", "cooling_unit", 365, 60000)
		}
		if v.regul {
			interval(i+1, v, "Tachograph calibration", "tachograph", 730, 200000)
		}
		north := v.depot > 4 && sd.spec.depots > 4 && sd.depots[4].id == v.depot || (sd.spec.depots > 5 && v.depot == sd.depots[5].id) || (sd.spec.depots > 2 && v.depot == sd.depots[2].id && false)
		if full || i < 2 {
			set := tyreDates
			if north && sd.spec.depots > 5 && v.depot == sd.depots[5].id {
				set = tyreNorth
			}
			for k, md := range set {
				if !full && k == 1 && i > 0 {
					continue
				}
				start := fmt.Sprintf("%04d-%02d-%02d", sd.todayYear()-1, md[0], md[1])
				if start > addDays(sd.today, -30) {
					start = addMonths(start, -12)
				}
				dates := occurrences(start, 12, until)
				next := ""
				for _, d := range dates {
					if d >= sd.today {
						next = d
						break
					}
				}
				plan(v, fmt.Sprintf("Tyre change %02d/%02d", md[1], md[0]), "tyres", "calendar", 0, 0, "FREQ=YEARLY", start, "", 0, dates, next, nil)
			}
		}
		if (full && (v.regul || i%3 == 0)) || (!full && i < 2) {
			start := fmt.Sprintf("%04d-%02d-%02d", sd.todayYear()-2, 1+i%12, 1+(i*5)%28)
			dates := occurrences(start, 24, until)
			next := ""
			for _, d := range dates {
				if d >= sd.today {
					next = d
					break
				}
			}
			plan(v, "Periodic inspection", "inspection", "calendar", 0, 0, "FREQ=YEARLY;INTERVAL=2", start, "", 0, dates, next, nil)
		}
	}
	// Work orders: a mix of every status and kind; the oldest are done.
	per := 2
	if full {
		per = 17
	}
	statuses := []string{"done", "done", "done", "open", "scheduled", "done", "in_progress", "cancelled", "done", "done"}
	kinds := []string{"planned", "repair", "inspection", "planned", "planned", "repair"}
	titles := map[string]string{"planned": "Scheduled service", "repair": "Repair", "inspection": "Inspection before registration"}
	parts := []string{"Oil filter", "Brake pads", "Wiper blades", "Tyre", "Coolant", "Air filter", "Battery", "Door seal"}
	w := 0
	span := 300
	if full {
		span = 730
	}
	for i, v := range vs {
		for k := 0; k < per; k++ {
			status := statuses[w%len(statuses)]
			kind := kinds[w%len(kinds)]
			if i == 0 && status != "done" {
				status = "done"
			}
			due := addDays(sd.today, -(span*(per-k))/(per+1)-sd.rng.IntN(10))
			var from, to, completed, odo, planID any
			switch status {
			case "done":
				from, to = due, addDays(due, 1+w%2)
				completed, odo = stamp(localInstant(addDays(due, 1+w%2), 960)), v.odo-sd.rng.between(500, 20000)
			case "open":
				due = addDays(sd.today, 10+w%30)
			case "scheduled":
				due = addDays(sd.today, 4+w%2)
				from, to = due, addDays(due, 1)
			case "in_progress":
				due = addDays(sd.today, 2)
				from, to = due, addDays(due, 1)
			}
			if kind == "planned" {
				planID = servicePlan[v.id]
			}
			var lines [][3]any // description, qty x100, unit
			labour, partsSum := 0, 0
			for l := 0; l < 2+w%3; l++ {
				if l == 0 {
					qty, unit := 100+50*(w%6), 95000
					lines = append(lines, [3]any{"Labour, workshop hours", qty, unit})
					labour += qty * unit / 100
				} else {
					qty, unit := 100*(1+w%3), 15000+sd.rng.IntN(60000)
					lines = append(lines, [3]any{parts[(w+l)%len(parts)], qty, unit})
					partsSum += qty * unit / 100
				}
			}
			id := sd.exec(`INSERT INTO work_orders(number,vehicle_id,plan_id,kind,title,status,due_on,from_on,to_on,odometer_km,workshop,labour_minor,parts_minor,currency,note,completed_at,created_at,updated_at)
				VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,'NOK','',?,?,?)`, fmt.Sprintf("WO-%05d", 2100+w), v.id, planID, kind, titles[kind], status, due, from, to, odo,
				[]string{"Nordfrakt Workshop", "Fjord Auto Service", "Truck Centre AS"}[w%3], labour, partsSum, completed, sd.created, sd.created)
			for p, l := range lines {
				sd.exec("INSERT INTO work_order_lines(work_order_id,pos,description,qty_x100,unit_minor) VALUES(?,?,?,?,?)", id, p+1, l[0], l[1], l[2])
			}
			w++
		}
	}
	if full { // vehicles that are away: three in the workshop, two retired (none has a route from today)
		free := "SELECT id FROM vehicles WHERE status='in_service' AND depot_id>2 AND id NOT IN (SELECT vehicle_id FROM routes WHERE vehicle_id IS NOT NULL AND planned_on>=?) ORDER BY id DESC"
		sd.exec("UPDATE vehicles SET status='workshop' WHERE id IN ("+free+" LIMIT 3)", sd.today)
		sd.exec("UPDATE vehicles SET status='retired' WHERE id IN ("+free+" LIMIT 2)", sd.today)
	}
}

func (sd *seeder) todayYear() int {
	t, _ := time.Parse("2006-01-02", sd.today)
	return t.Year()
}

// seedAbsences gives drivers (not Ola, Kari, Jonas, driver 4 or Fredrik) vacation, sickness and
// training, away from the staged days around today.
func (sd *seeder) seedAbsences() {
	count := 10
	if sd.spec.name == "full" {
		count = 1100
	}
	var pool []*sDriver
	for _, d := range sd.drivers {
		if d.id > 4 && d.id != sd.fx.fredrik {
			pool = append(pool, d)
		}
	}
	span := sd.spec.backDays + 60
	if sd.spec.name == "small" {
		span = 35
	}
	for i := 0; i < count; i++ {
		offset := -sd.spec.backDays + (i*span)/count
		if sd.spec.name == "small" {
			offset = -14 + (i*span)/count
		}
		length := 1 + (i*7)%9
		if offset > -4 && offset < 5 {
			offset += 8
		}
		kind := []string{"vacation", "sick", "training"}[i%3]
		note := map[string]string{"vacation": "Holiday", "sick": "Sick leave", "training": "Safety course"}[kind]
		from := addDays(sd.today, offset)
		sd.exec("INSERT INTO driver_absences(driver_id,from_on,to_on,kind,note,created_at,updated_at) VALUES(?,?,?,?,?,?,?)",
			pool[(i*7)%len(pool)].id, from, addDays(from, length-1), kind, note, sd.created, sd.created)
	}
}
