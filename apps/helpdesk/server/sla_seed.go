package main

import "time"

// seedSla writes the three calendars, the Norwegian public holidays for the years today-2
// to today+1 on the two calendars that observe them, and the three plans with their
// twelve targets each (plan section 3, "SLA rules").
func seedSla(db DB, now time.Time) error {
	type cal struct {
		name     string
		hours    map[int][]span
		holidays bool
	}
	weekdays := func(open, close int) map[int][]span {
		m := map[int][]span{}
		for d := 1; d <= 5; d++ {
			m[d] = []span{{open, close}}
		}
		return m
	}
	always := map[int][]span{}
	for d := 1; d <= 7; d++ {
		always[d] = []span{{0, 1440}}
	}
	extended := weekdays(7*60, 20*60)
	extended[6] = []span{{10 * 60, 15 * 60}}
	cals := []cal{
		{"Always", always, false},
		{"Extended", extended, true},
		{"Oslo office", weekdays(8*60, 17*60), true},
	}
	for i, c := range cals {
		id := i + 1
		if _, err := db.Exec(`INSERT INTO calendars(id,name,zone) VALUES(?,?,?)`, id, c.name, "Europe/Oslo"); err != nil {
			return err
		}
		for wd := 1; wd <= 7; wd++ {
			for _, sp := range c.hours[wd] {
				if _, err := db.Exec(`INSERT INTO calendar_hours(calendar_id,weekday,open_minute,close_minute) VALUES(?,?,?,?)`, id, wd, sp.Open, sp.Close); err != nil {
					return err
				}
			}
		}
		if !c.holidays {
			continue
		}
		for y := now.Year() - 2; y <= now.Year()+1; y++ {
			for _, h := range norwegianHolidays(y) {
				if _, err := db.Exec(`INSERT INTO holidays(calendar_id,date,name) VALUES(?,?,?)`, id, h.Date, h.Name); err != nil {
					return err
				}
			}
		}
	}
	// first, next, resolution minutes in the order urgent, high, normal, low
	plans := []struct {
		name, match string
		calendar    int
		targets     [4][3]int
	}{
		{"Enterprise 24/7", "enterprise", 1, [4][3]int{{15, 30, 240}, {30, 60, 480}, {120, 240, 1440}, {240, 480, 2880}}},
		{"Business", "business", 2, [4][3]int{{30, 60, 240}, {60, 120, 480}, {240, 480, 1440}, {480, 960, 2880}}},
		{"Standard", "", 3, [4][3]int{{60, 120, 480}, {120, 240, 960}, {480, 960, 2700}, {960, 1620, 5400}}},
	}
	for i, p := range plans {
		id := i + 1
		if _, err := db.Exec(`INSERT INTO sla_plans(id,name,position,calendar_id,match_plan,match_queue_id,active) VALUES(?,?,?,?,?,NULL,1)`, id, p.name, id, p.calendar, p.match); err != nil {
			return err
		}
		for j, prio := range slaPriorityOrder {
			t := p.targets[j]
			if _, err := db.Exec(`INSERT INTO sla_targets(plan_id,priority,first_response_minutes,next_response_minutes,resolution_minutes) VALUES(?,?,?,?,?)`, id, prio, t[0], t[1], t[2]); err != nil {
				return err
			}
		}
	}
	return nil
}
