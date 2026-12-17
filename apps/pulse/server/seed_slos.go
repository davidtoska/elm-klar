package main

import (
	"database/sql"
	"math/rand/v2"
	"strconv"
	"time"
)

type seedSlo struct {
	service string
	sli     string
	latency int
	ppm     int
	window  int
}

// seedSloRows are the 18 SLOs of the demo: twelve availability and six latency. The two 99.99 % goals on
// search and shipping cannot hold: the scripted error episodes of the last day cost more than their
// budget of a minute over 7 days, so those two are out of budget.
var seedSloRows = []seedSlo{
	{"storefront-web", sloAvailability, 0, 999000, 28},
	{"api-gateway", sloAvailability, 0, 999500, 28},
	{"checkout", sloAvailability, 0, 999000, 28},
	{"cart", sloAvailability, 0, 999000, 30},
	{"orders", sloAvailability, 0, 999000, 28},
	{"payments", sloAvailability, 0, 999500, 28},
	{"auth", sloAvailability, 0, 999500, 30},
	{"search", sloAvailability, 0, 999900, 7},
	{"shipping", sloAvailability, 0, 999900, 7},
	{"invoicing", sloAvailability, 0, 990000, 28},
	{"catalog", sloAvailability, 0, 999000, 28},
	{"accounts", sloAvailability, 0, 995000, 30},
	{"checkout", sloLatency, 1500, 990000, 28},
	{"catalog", sloLatency, 800, 990000, 28},
	{"storefront-web", sloLatency, 1200, 990000, 28},
	{"payments", sloLatency, 2000, 950000, 28},
	{"orders", sloLatency, 1000, 950000, 28},
	{"api-gateway", sloLatency, 500, 950000, 28},
}

func seedSlos(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error {
	for _, s := range seedSloRows {
		var id int64
		var name string
		if err := tx.QueryRow(`SELECT id,name FROM services WHERE key=?`, s.service).Scan(&id, &name); err == sql.ErrNoRows {
			continue // the small seed has 15 services
		} else if err != nil {
			return err
		}
		title, lat := name+" availability", any(nil)
		if s.sli == sloLatency {
			title, lat = name+" latency under "+strconv.Itoa(s.latency)+" ms", s.latency
		}
		if _, err := tx.Exec(`INSERT INTO slos(name,service_id,sli,latency_ms,target_ppm,window_days) VALUES(?,?,?,?,?,?)`, title, id, s.sli, lat, s.ppm, s.window); err != nil {
			return err
		}
	}
	return nil
}
