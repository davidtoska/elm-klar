package main

import (
	"database/sql"
	"fmt"
	"math/rand/v2"
	"time"
)

// seedSize holds the row counts of one seed. smallSeed is for Go and browser tests, fullSeed for the demo.
type seedSize struct {
	name    string
	users   int
	deploys int // rows of deploys
	hosts   int // total hosts; 0 keeps the per-service base counts

	minutePoints int // stored one-minute points per series (the newest ones)
	hourPoints   int // stored one-hour points per series
	episodes     int // fault episodes including the five of the script
	episodeDays  int // how far back the random episodes reach

	logs       int    // log lines written, spread over logMinutes
	logMinutes int    // how far back they reach
	logPin     string // a host that gets every second line (the small seed's payments-1)

	incidentHistory bool // incidents for the paging episodes of the last 30 days (S17)
	pastFaults      int  // older incidents (X2): 0 derives them from the fault episodes, n makes n up
}

var (
	smallSeed = seedSize{name: "small", users: 16, deploys: 80, minutePoints: 60, hourPoints: 48, episodes: 14, episodeDays: 30, logs: 600, logMinutes: 60, logPin: "payments-1", pastFaults: 40}
	fullSeed  = seedSize{name: "full", users: 64, deploys: 9000, hosts: 140, minutePoints: 1440, hourPoints: 2160, episodes: 1830, episodeDays: 730, logs: 1_000_000, logMinutes: 7 * 1440, incidentHistory: true}
)

func seedSizeNamed(name string) (seedSize, bool) {
	switch name {
	case "small":
		return smallSeed, true
	case "full":
		return fullSeed, true
	}
	return seedSize{}, false
}

// seedArea is one part of the seed (plan 3.4). It runs only when its main table is empty and has
// its own random source, so a database made before a slice gets that slice's rows at the next
// start, and adding an area never changes the rows of another.
type seedArea struct {
	number int
	name   string
	guard  string // the table that must be empty, with a condition when the area shares its table
	run    func(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error
}

// seedAreas grows by one entry per slice: catalogue, telemetry, logs, alerts, oncall, incidents, ...
var seedAreas = []seedArea{
	{1, "foundation", "users", seedFoundation},
	{2, "catalogue", "services", seedCatalogue},
	{3, "telemetry", "metric_series", seedTelemetry},
	{4, "logs", "logs", seedLogs},
	{5, "alerts", "alert_rules", seedAlerts},
	{6, "oncall", "schedules", seedOncall},
	{7, "incidents", "incidents", seedIncidents},
	{8, "statuspage", "status_page", seedStatusPage},
	{9, "slos", "slos", seedSlos},
	{10, "history", "incidents WHERE number<1000", seedHistory},
	{11, "postmortems", "postmortems", seedPostmortems},
	{12, "dashboards", "dashboards", seedDashboards},
	{13, "errors", "error_templates", seedErrors},
}

// seedProgress receives one line per area; main prints them.
var seedProgress = func(string) {}

// seedDemo fills the areas that are empty. now is truncated to the minute (deviation D2).
func seedDemo(store *Store, now time.Time, size seedSize) error {
	now = now.UTC().Truncate(time.Minute)
	for _, area := range seedAreas {
		var n int
		if err := store.db.QueryRow(`SELECT COUNT(*) FROM ` + area.guard).Scan(&n); err != nil {
			return fmt.Errorf("seed %s: %w", area.name, err)
		}
		if n > 0 {
			continue
		}
		seedProgress("Seeding " + area.name)
		tx, err := store.db.Begin()
		if err != nil {
			return err
		}
		rng := rand.New(rand.NewPCG(20260101, uint64(area.number)))
		if err = area.run(tx, rng, now, size); err != nil {
			tx.Rollback()
			return fmt.Errorf("seed %s: %w", area.name, err)
		}
		if err = tx.Commit(); err != nil {
			return err
		}
	}
	return nil
}
