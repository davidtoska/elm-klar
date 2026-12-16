package main

import (
	"database/sql"
	"math/rand/v2"
	"time"
)

// Area 6 of the seed (plan 3.4): schedules with layers, overrides around today and escalation
// policies. The weekly rotation of Payments is aligned to the seed moment, so Aisha Rahman is on call
// now and Marcus Lindqvist is next, whatever the date of the clock.

type seedLayer struct {
	name, rrule          string
	handoff              int
	weeksBack            int // starts_on is the handoff weekday this many weeks before the current shift; 0 with daysBack
	daysBack             int
	restrictA, restrictB int // minutes after midnight; both 0 means no restriction
	members              []string
}

type seedSchedule struct {
	name, team, desc string
	layers           []seedLayer
	small            bool
}

var seedSchedules = []seedSchedule{
	{"Payments primary", "payments", "First responder for payments, card and invoice services.", []seedLayer{
		{name: "Weekly rotation", rrule: "FREQ=WEEKLY;INTERVAL=1;BYDAY=MO", handoff: 9 * 60, weeksBack: 54, members: []string{"Aisha Rahman", "Marcus Lindqvist", "Jonas Økland"}}}, true},
	{"Platform primary", "platform", "Daily rotation for the shared platform.", []seedLayer{
		{name: "Daily rotation", rrule: "FREQ=DAILY;INTERVAL=1", handoff: 9 * 60, daysBack: 400, members: []string{"Jonas Økland", "Ingrid Solberg", "Kristin Aas"}}}, true},
	{"Fulfilment business hours", "fulfilment", "Office-hours cover only; nobody is on call at night.", []seedLayer{
		{name: "Office hours", rrule: "FREQ=DAILY;INTERVAL=1", handoff: 8 * 60, daysBack: 400, restrictA: 8 * 60, restrictB: 16 * 60, members: []string{"Mari Eide", "Pernille Vik"}}}, true},
	{"Payments secondary", "payments", "Second line for payments.", []seedLayer{
		{name: "Weekly rotation", rrule: "FREQ=WEEKLY;INTERVAL=1;BYDAY=MO", handoff: 9 * 60, weeksBack: 54, members: []string{"Jonas Økland", "Aisha Rahman", "Marcus Lindqvist"}}}, false},
	{"Storefront primary", "storefront", "Storefront and search.", []seedLayer{
		{name: "Weekly rotation", rrule: "FREQ=WEEKLY;INTERVAL=1;BYDAY=MO", handoff: 9 * 60, weeksBack: 54, members: []string{"Lars Haugen", "Jonas Økland"}}}, false},
	{"Checkout primary", "checkout", "Checkout, cart and orders.", []seedLayer{
		{name: "Weekly rotation", rrule: "FREQ=WEEKLY;INTERVAL=1;BYDAY=MO", handoff: 9 * 60, weeksBack: 54, members: []string{"Siobhán O'Neill", "Nina Bakken"}}}, false},
	{"Data primary", "data", "Data pipelines and recommendations.", []seedLayer{
		{name: "Weekly rotation", rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO", handoff: 9 * 60, weeksBack: 54, members: []string{"Yusuf Demir", "Sander Moe"}}}, false},
	{"Platform escalation", "platform", "Second line for the platform.", []seedLayer{
		{name: "Weekly rotation", rrule: "FREQ=WEEKLY;INTERVAL=1;BYDAY=MO", handoff: 9 * 60, weeksBack: 54, members: []string{"Ingrid Solberg", "Kristin Aas"}}}, false},
}

type seedLevel struct {
	delay    int
	schedule string // a schedule name, or ""
	user     string // a person, or ""
}

type seedPolicy struct {
	name, team string
	repeat     int
	levels     []seedLevel
	small      bool
	smallLevel []seedLevel // the levels in the small seed, when they differ
}

var seedPolicies = []seedPolicy{
	{"Payments escalation", "payments", 2, []seedLevel{{5, "Payments primary", ""}, {10, "Payments secondary", ""}, {15, "", "Marcus Lindqvist"}, {20, "", "Ingrid Solberg"}}, true,
		[]seedLevel{{5, "Payments primary", ""}, {10, "Platform primary", ""}, {15, "", "Marcus Lindqvist"}, {20, "", "Ingrid Solberg"}}},
	{"Platform escalation", "platform", 1, []seedLevel{{5, "Platform primary", ""}, {10, "Platform escalation", ""}, {15, "", "Ingrid Solberg"}}, true,
		[]seedLevel{{5, "Platform primary", ""}, {15, "", "Ingrid Solberg"}}},
	{"Fulfilment escalation", "fulfilment", 1, []seedLevel{{10, "Fulfilment business hours", ""}, {15, "", "Pernille Vik"}}, false, nil},
	{"Storefront escalation", "storefront", 1, []seedLevel{{5, "Storefront primary", ""}, {10, "", "Lars Haugen"}}, false, nil},
	{"Checkout escalation", "checkout", 1, []seedLevel{{5, "Checkout primary", ""}, {10, "", "Nina Bakken"}}, false, nil},
	{"Data escalation", "data", 0, []seedLevel{{10, "Data primary", ""}, {20, "", "Yusuf Demir"}}, false, nil},
}

// handoffAnchor is the Monday (local, as a date) of the shift that is current at now.
func handoffAnchor(now time.Time, loc *time.Location, handoff int) time.Time {
	t := now.In(loc).Add(-time.Duration(handoff) * time.Minute)
	t = time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, loc)
	for t.Weekday() != time.Monday {
		t = t.AddDate(0, 0, -1)
	}
	return t
}

func seedOncall(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error {
	loc, _ := time.LoadLocation("Europe/Oslo")
	small := size.name == "small"
	userID := func(name string) (int64, error) {
		var id int64
		err := tx.QueryRow(`SELECT id FROM users WHERE name=?`, name).Scan(&id)
		return id, err
	}
	teamID := func(key string) (int64, error) {
		var id int64
		err := tx.QueryRow(`SELECT id FROM teams WHERE key=?`, key).Scan(&id)
		return id, err
	}
	scheduleIDs := map[string]int64{}
	for _, sc := range seedSchedules {
		if small && !sc.small {
			continue
		}
		team, err := teamID(sc.team)
		if err != nil {
			return err
		}
		res, err := tx.Exec(`INSERT INTO schedules(name,team_id,time_zone,description) VALUES(?,?,?,?)`, sc.name, team, "Europe/Oslo", sc.desc)
		if err != nil {
			return err
		}
		sid, _ := res.LastInsertId()
		scheduleIDs[sc.name] = sid
		for i, l := range sc.layers {
			period, _, _, err := parseRRule(l.rrule)
			if err != nil {
				return err
			}
			var start time.Time
			if l.weeksBack > 0 {
				start = handoffAnchor(now, loc, l.handoff).AddDate(0, 0, -7*l.weeksBack)
			} else {
				d := now.In(loc)
				start = time.Date(d.Year(), d.Month(), d.Day()-l.daysBack, 0, 0, 0, 0, loc)
			}
			var rf, rt any
			if l.restrictA != 0 || l.restrictB != 0 {
				rf, rt = l.restrictA, l.restrictB
			}
			lr, err := tx.Exec(`INSERT INTO schedule_layers(schedule_id,position,name,rrule,period_days,handoff_minute,starts_on,restrict_from,restrict_to) VALUES(?,?,?,?,?,?,?,?,?)`,
				sid, i, l.name, l.rrule, period, l.handoff, start.Format("2006-01-02"), rf, rt)
			if err != nil {
				return err
			}
			lid, _ := lr.LastInsertId()
			for j, m := range l.members {
				uid, err := userID(m)
				if err != nil {
					return err
				}
				if _, err = tx.Exec(`INSERT INTO layer_members(layer_id,position,user_id) VALUES(?,?,?)`, lid, j, uid); err != nil {
					return err
				}
			}
		}
	}
	// Overrides around today (the first one is the one the tests and the route walk rely on).
	day := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, time.UTC)
	type ov struct {
		schedule, user, by, reason string
		from, to                   time.Time
	}
	overs := []ov{
		{"Platform primary", "Kristin Aas", "Ingrid Solberg", "Conference day", day.AddDate(0, 0, 3).Add(8 * time.Hour), day.AddDate(0, 0, 3).Add(16 * time.Hour)},
		{"Payments primary", "Jonas Økland", "Marcus Lindqvist", "Marcus is at the dentist", day.AddDate(0, 0, 3).Add(8 * time.Hour), day.AddDate(0, 0, 3).Add(16 * time.Hour)},
		{"Payments primary", "Jonas Økland", "Aisha Rahman", "School play", day.AddDate(0, 0, -2).Add(16 * time.Hour), day.AddDate(0, 0, -2).Add(22 * time.Hour)},
	}
	for _, o := range overs {
		uid, err := userID(o.user)
		if err != nil {
			return err
		}
		by, err := userID(o.by)
		if err != nil {
			return err
		}
		if _, err = tx.Exec(`INSERT INTO overrides(schedule_id,user_id,starts_at,ends_at,reason,created_by) VALUES(?,?,?,?,?,?)`,
			scheduleIDs[o.schedule], uid, stamp(o.from), stamp(o.to), o.reason, by); err != nil {
			return err
		}
	}
	policyOf := map[string]int64{} // team key -> policy id
	for _, p := range seedPolicies {
		if small && !p.small {
			continue
		}
		team, err := teamID(p.team)
		if err != nil {
			return err
		}
		res, err := tx.Exec(`INSERT INTO escalation_policies(name,team_id,"repeat") VALUES(?,?,?)`, p.name, team, p.repeat)
		if err != nil {
			return err
		}
		pid, _ := res.LastInsertId()
		policyOf[p.team] = pid
		levels := p.levels
		if small && p.smallLevel != nil {
			levels = p.smallLevel
		}
		for i, l := range levels {
			var sid, uid any
			kind := "schedule"
			if l.schedule != "" {
				sid = scheduleIDs[l.schedule]
			} else {
				kind = "user"
				u, err := userID(l.user)
				if err != nil {
					return err
				}
				uid = u
			}
			if _, err = tx.Exec(`INSERT INTO escalation_levels(policy_id,position,delay_minutes,target_kind,schedule_id,user_id) VALUES(?,?,?,?,?,?)`,
				pid, i+1, l.delay, kind, sid, uid); err != nil {
				return err
			}
		}
	}
	// A service is paged through its team's policy, else the platform's.
	rows, err := tx.Query(`SELECT s.id,t.key FROM services s JOIN teams t ON t.id=s.team_id WHERE s.policy_id IS NULL`)
	if err != nil {
		return err
	}
	type assign struct {
		id     int64
		policy int64
	}
	var todo []assign
	for rows.Next() {
		var id int64
		var key string
		if err = rows.Scan(&id, &key); err != nil {
			rows.Close()
			return err
		}
		p, ok := policyOf[key]
		if !ok {
			p = policyOf["platform"]
		}
		todo = append(todo, assign{id, p})
	}
	rows.Close()
	for _, a := range todo {
		if _, err = tx.Exec(`UPDATE services SET policy_id=? WHERE id=?`, a.policy, a.id); err != nil {
			return err
		}
	}
	return nil
}
