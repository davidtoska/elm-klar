package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"sort"
	"time"
)

// Demo users. The passwords are synthetic and documented in README.md.
var demoUsers = []struct {
	email, name, role, password string
	driver                      int64
}{
	{"dispatch@fleet.test", "Dana Dispatcher", "dispatcher", "dispatch-2026", 0},
	{"manager@fleet.test", "Mats Manager", "manager", "manager-2026", 0},
	{"driver@fleet.test", "Ola Driver", "driver", "driver-2026", 1},
	{"driver2@fleet.test", "Kari Driver", "driver", "driver2-2026", 2},
}

type depotSeed struct {
	code, name, city string
	areas            []string
}

var depotSeeds = []depotSeed{
	{"OSL", "Oslo Central", "Oslo", []string{"Oslo", "Lillestrom", "Drammen", "Asker"}},
	{"BGO", "Bergen Harbour", "Bergen", []string{"Bergen", "Askoy", "Os", "Voss"}},
	{"TRD", "Trondheim North", "Trondheim", []string{"Trondheim", "Malvik", "Orkanger", "Stjordal"}},
	{"SVG", "Stavanger West", "Stavanger", []string{"Stavanger", "Sandnes", "Sola", "Randaberg"}},
	{"TOS", "Tromso Arctic", "Tromso", []string{"Tromso", "Balsfjord", "Karlsoy", "Storfjord"}},
	{"KRS", "Kristiansand South", "Kristiansand", []string{"Kristiansand", "Vennesla", "Songdalen", "Mandal"}},
}

var firstNames = []string{"Ola", "Kari", "Nils", "Ingrid", "Lars", "Mona", "Erik", "Silje", "Per", "Anne", "Jonas", "Hanne", "Tor", "Maja", "Even", "Ida", "Bjorn", "Sara", "Knut", "Lise", "Anders", "Tuva", "Ruben", "Elin"}
var lastNames = []string{"Hansen", "Johansen", "Olsen", "Larsen", "Andersen", "Pedersen", "Nilsen", "Kristiansen", "Jensen", "Karlsen", "Johnsen", "Pettersen", "Eriksen", "Berg", "Haugen", "Hagen", "Moen", "Lund", "Solberg", "Dahl"}
var companyHeads = []string{"Nordic", "Fjord", "Polar", "Viking", "Aurora", "Granit", "Skog", "Kyst", "Fjell", "Blaa", "Norsk", "Alfa", "Delta", "Sol", "Havn"}
var companyTails = []string{"Parts", "Foods", "Medical", "Office", "Build", "Garden", "Tech", "Pharma", "Books", "Wear", "Tools", "Energy", "Print", "Fresh", "Home"}
var streets = []string{"Storgata", "Kirkeveien", "Havnegata", "Skolegata", "Industriveien", "Parkveien", "Strandveien", "Fabrikkveien", "Torggata", "Bakkegata", "Elvegata", "Mollegata"}

type seedRand struct{ *rand.Rand }

func (r seedRand) pick(list []string) string { return list[r.IntN(len(list))] }

// seed fills an empty database with a deterministic company. The anchor is "today":
// data runs from 45 days before it to 6 days after it. The same anchor gives the same data.
func (s *Store) seed(anchor time.Time) (result error) {
	if s.count("users") > 0 {
		return nil
	}
	defer func() {
		if r := recover(); r != nil {
			result = fmt.Errorf("seed: %v", r)
		}
	}()
	rng := seedRand{rand.New(rand.NewPCG(20260101, 7))}
	anchor = time.Date(anchor.Year(), anchor.Month(), anchor.Day(), 0, 0, 0, 0, time.UTC)
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	stamp := func(t time.Time) string { return t.UTC().Format(time.RFC3339) }
	created := stamp(anchor.AddDate(0, 0, -60))
	must := func(res sql.Result, err error) int64 {
		if err != nil {
			panic(err)
		}
		id, _ := res.LastInsertId()
		return id
	}
	for _, d := range depotSeeds {
		must(tx.Exec("INSERT INTO depots(code,name,city) VALUES(?,?,?)", d.code, d.name, d.city))
	}
	type vehicleRow struct {
		id, depot int64
		capacity  int
	}
	vehiclesByDepot := map[int64][]vehicleRow{}
	plates := map[string]bool{}
	letters := "ABCDEFHJKLNPRSTUVXZ"
	for depot := int64(1); depot <= int64(len(depotSeeds)); depot++ {
		for i := 0; i < 12; i++ {
			plate := ""
			for plate == "" || plates[plate] {
				plate = fmt.Sprintf("%c%c %05d", letters[rng.IntN(len(letters))], letters[rng.IntN(len(letters))], 10000+rng.IntN(89999))
			}
			plates[plate] = true
			kind, capacity := "van", 900+rng.IntN(700)
			switch roll := rng.IntN(100); {
			case roll < 22:
				kind, capacity = "truck", 6000+rng.IntN(6000)
			case roll < 38:
				kind, capacity = "refrigerated", 2500+rng.IntN(2500)
			case roll < 46:
				kind, capacity = "cargo-bike", 80+rng.IntN(70)
			}
			status := "available"
			if roll := rng.IntN(100); roll < 6 {
				status = "maintenance"
			} else if roll < 10 {
				status = "retired"
			}
			next := anchor.AddDate(0, 0, rng.IntN(200)-20).Format("2006-01-02")
			id := must(tx.Exec(`INSERT INTO vehicles(plate,depot_id,kind,capacity_kg,status,odometer_km,next_service_on,version,created_at,updated_at) VALUES(?,?,?,?,?,?,?,1,?,?)`,
				plate, depot, kind, capacity, status, 5000+rng.IntN(240000), next, created, created))
			if status == "available" {
				vehiclesByDepot[depot] = append(vehiclesByDepot[depot], vehicleRow{id, depot, capacity})
			}
			for m := 0; m < 1+rng.IntN(3); m++ {
				done := anchor.AddDate(0, 0, -rng.IntN(300)-10).Format("2006-01-02")
				must(tx.Exec("INSERT INTO maintenance(vehicle_id,kind,due_on,done_on,note) VALUES(?,?,?,?,?)", id, rng.pick(maintenanceKinds), done, done, ""))
			}
			if status == "maintenance" {
				must(tx.Exec("INSERT INTO maintenance(vehicle_id,kind,due_on,note) VALUES(?,'repair',?,?)", id, anchor.AddDate(0, 0, -2).Format("2006-01-02"), "Brake system"))
			}
		}
	}
	driversByDepot := map[int64][]int64{}
	for depot := int64(1); depot <= int64(len(depotSeeds)); depot++ {
		for i := 0; i < 16; i++ {
			active := 1
			if rng.IntN(100) < 6 && !(depot == 1 && i < 4) {
				active = 0
			}
			name := rng.pick(firstNames) + " " + rng.pick(lastNames)
			id := must(tx.Exec("INSERT INTO drivers(name,licence,phone,depot_id,active) VALUES(?,?,?,?,?)", name, rng.pick([]string{"B", "C1", "C", "CE"}), fmt.Sprintf("+47 9%07d", rng.IntN(10000000)), depot, active))
			if active == 1 {
				driversByDepot[depot] = append(driversByDepot[depot], id)
			}
		}
	}
	for _, u := range demoUsers {
		salt := newSalt()
		var driver any
		if u.driver > 0 {
			driver = u.driver
		}
		must(tx.Exec("INSERT INTO users(email,name,role,salt,hash,driver_id,created_at) VALUES(?,?,?,?,?,?,?)", u.email, u.name, u.role, salt, hashPassword(u.password, salt), driver, created))
	}

	orderStmt, err := tx.Prepare(`INSERT INTO orders(number,customer,address,city,depot_id,status,window_start,window_end,weight_kg,priority,version,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,1,?,?)`)
	if err != nil {
		return err
	}
	stopStmt, err := tx.Prepare("INSERT INTO stops(order_id,route_id,seq,status,completed_at,on_time,note) VALUES(?,?,?,?,?,?,?)")
	if err != nil {
		return err
	}
	exceptionStmt, err := tx.Prepare("INSERT INTO exceptions(order_id,stop_id,kind,status,note,resolution,reported_by,created_at,resolved_at) VALUES(?,?,?,?,?,?,?,?,?)")
	if err != nil {
		return err
	}
	var orderNo int64
	newOrder := func(depot int64, day time.Time, weight int, status string, priority string) (int64, time.Time, time.Time) {
		orderNo++
		d := depotSeeds[depot-1]
		start := day.Add(time.Duration(7+rng.IntN(9)) * time.Hour)
		end := start.Add(time.Duration(2+rng.IntN(2)) * time.Hour)
		customer := rng.pick(companyHeads) + " " + rng.pick(companyTails) + " AS"
		address := fmt.Sprintf("%s %d", rng.pick(streets), 1+rng.IntN(120))
		id := must(orderStmt.Exec(fmt.Sprintf("FL-%06d", orderNo), customer, address, rng.pick(d.areas), depot, status, stamp(start), stamp(end), weight, priority,
			stamp(day.AddDate(0, 0, -1-rng.IntN(2)).Add(9*time.Hour)), stamp(day.Add(7*time.Hour))))
		return id, start, end
	}
	priorityOf := func() string {
		switch roll := rng.IntN(100); {
		case roll < 6:
			return "urgent"
		case roll < 22:
			return "high"
		case roll < 90:
			return "normal"
		}
		return "low"
	}

	routeSeq := map[string]int{}
	for offset := -45; offset <= 6; offset++ {
		day := anchor.AddDate(0, 0, offset)
		date := day.Format("2006-01-02")
		perDepot := 4
		if wd := day.Weekday(); wd == time.Saturday || wd == time.Sunday {
			perDepot = 2
		}
		for depot := int64(1); depot <= int64(len(depotSeeds)); depot++ {
			vs := append([]vehicleRow{}, vehiclesByDepot[depot]...)
			ds := append([]int64{}, driversByDepot[depot]...)
			rng.Shuffle(len(vs), func(i, j int) { vs[i], vs[j] = vs[j], vs[i] })
			rng.Shuffle(len(ds), func(i, j int) { ds[i], ds[j] = ds[j], ds[i] })
			if depot == 1 { // the two demo drivers work every day
				ds = append([]int64{1, 2}, filterOut(ds, 1, 2)...)
			}
			for r := 0; r < perDepot && r < len(vs) && r < len(ds); r++ {
				v, driverID := vs[r], ds[r]
				routeSeq[date+depotSeeds[depot-1].code]++
				code := fmt.Sprintf("R%s-%s-%02d", day.Format("060102"), depotSeeds[depot-1].code, routeSeq[date+depotSeeds[depot-1].code])
				status := "completed"
				switch {
				case offset > 1:
					status = "draft"
					if rng.IntN(2) == 0 {
						status = "planned"
					}
				case offset == 1:
					status = "planned"
				case offset == 0:
					status = []string{"in_progress", "dispatched", "planned"}[r%3]
					if depot == 1 && r < 2 {
						status = "in_progress"
					}
				}
				routeID := must(tx.Exec("INSERT INTO routes(code,depot_id,driver_id,vehicle_id,planned_on,status,created_at) VALUES(?,?,?,?,?,?,?)", code, depot, driverID, v.id, date, status, stamp(day.AddDate(0, 0, -2))))
				startHour := 6 + rng.IntN(3)
				must(tx.Exec("INSERT INTO shifts(driver_id,vehicle_id,route_id,starts_at,ends_at) VALUES(?,?,?,?,?)", driverID, v.id, routeID, stamp(day.Add(time.Duration(startHour)*time.Hour)), stamp(day.Add(time.Duration(startHour+8+rng.IntN(2))*time.Hour))))

				n := 9 + rng.IntN(7)
				maxWeight := v.capacity / n
				if maxWeight > 400 {
					maxWeight = 400
				}
				if maxWeight < 1 {
					maxWeight = 1
				}
				type pending struct {
					id         int64
					start, end time.Time
					weight     int
				}
				var list []pending
				for i := 0; i < n; i++ {
					list = append(list, pending{})
					w := 1 + rng.IntN(maxWeight)
					list[i].weight = w
				}
				// create the orders first with a provisional status, then order the stops by window
				for i := range list {
					list[i].id, list[i].start, list[i].end = newOrder(depot, day, list[i].weight, "planned", priorityOf())
				}
				sort.SliceStable(list, func(a, b int) bool { return list[a].start.Before(list[b].start) })
				doneUpTo := n // stops before this index are recorded
				switch status {
				case "in_progress":
					doneUpTo = n * 2 / 5
				case "dispatched", "planned", "draft":
					doneUpTo = 0
				}
				for i, p := range list {
					orderStatus, stopStatus := "planned", "pending"
					if status == "dispatched" || status == "in_progress" {
						orderStatus = "dispatched"
					}
					var completed, onTime any
					note := ""
					raiseKind, raiseNote := "", ""
					if i < doneUpTo {
						roll := rng.IntN(100)
						switch {
						case roll < 4:
							orderStatus, stopStatus = "failed", "failed"
							at := p.start.Add(time.Duration(rng.IntN(60)) * time.Minute)
							completed, note = stamp(at), rng.pick([]string{"Customer not at home", "Wrong address", "Refused delivery", "Gate locked"})
							raiseKind, raiseNote = "failed", note
						case roll < 12:
							orderStatus, stopStatus, onTime = "delivered", "delivered", 0
							completed = stamp(p.end.Add(time.Duration(5+rng.IntN(55)) * time.Minute))
							raiseKind, raiseNote = "late", "Delivered after the time window."
						default:
							orderStatus, stopStatus, onTime = "delivered", "delivered", 1
							completed = stamp(p.start.Add(time.Duration(rng.IntN(int(p.end.Sub(p.start).Minutes()))) * time.Minute))
						}
					}
					if _, err := tx.Exec("UPDATE orders SET status=?,updated_at=? WHERE id=?", orderStatus, stamp(day.Add(18*time.Hour)), p.id); err != nil {
						return err
					}
					stopID := must(stopStmt.Exec(p.id, routeID, i+1, stopStatus, completed, onTime, note))
					raise := func(kind, text string, damaged bool) error {
						at := completed.(string)
						state, resolution, resolvedAt := "open", "", any(nil)
						if offset < -3 || (offset < 0 && rng.IntN(100) < 70) {
							state, resolution, resolvedAt = "resolved", rng.pick([]string{"Redelivered next day", "Customer informed", "Credit note issued", "Driver coached"}), at
						}
						_, err := exceptionStmt.Exec(p.id, stopID, kind, state, text, resolution, "Driver", at, resolvedAt)
						return err
					}
					if raiseKind != "" {
						if err := raise(raiseKind, raiseNote, false); err != nil {
							return err
						}
					}
					if stopStatus == "delivered" && rng.IntN(100) < 2 {
						if err := raise("damaged", "Package damaged on arrival.", true); err != nil {
							return err
						}
					}
				}
			}
		}
	}
	// orders that wait for a route
	for i := 0; i < 320; i++ {
		depot := int64(1 + rng.IntN(len(depotSeeds)))
		day := anchor.AddDate(0, 0, rng.IntN(7))
		newOrder(depot, day, 1+rng.IntN(300), "new", priorityOf())
	}
	if _, err := tx.Exec("INSERT INTO meta(key,value) VALUES('anchor',?)", anchor.Format("2006-01-02")); err != nil {
		return err
	}
	return tx.Commit()
}

func filterOut(list []int64, drop ...int64) []int64 {
	out := []int64{}
	for _, v := range list {
		keep := true
		for _, d := range drop {
			if v == d {
				keep = false
			}
		}
		if keep {
			out = append(out, v)
		}
	}
	return out
}
