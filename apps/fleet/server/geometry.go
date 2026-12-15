package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/binary"
	"math"
	"strings"
	"time"
)

// rules is the part of the planning rules row that geometry and the planning engine need.
type rules struct {
	DetourPercent, SpeedNear, SpeedMid, SpeedFar int
	LoadingMin, ServiceBase, ServicePer50kg      int
	LateReasonMin, OnTimeTolerance, MaxAttempts  int
	// the planning engine (plan.go)
	MaxContinuousDrive, BreakMin, MaxDailyDrive    int
	MaxWeeklyDrive, MaxFortnightDrive, MaxShiftMin int
	LongWaitMin, RangePercent                      int
}

// defaultRules are the values the migration inserts; the seed and unit tests use them.
func defaultRules() rules {
	return rules{DetourPercent: 130, SpeedNear: 22, SpeedMid: 35, SpeedFar: 60, LoadingMin: 30,
		ServiceBase: 6, ServicePer50kg: 1, LateReasonMin: 15, OnTimeTolerance: 0, MaxAttempts: 3,
		MaxContinuousDrive: 270, BreakMin: 45, MaxDailyDrive: 540, MaxWeeklyDrive: 3360, MaxFortnightDrive: 5400,
		MaxShiftMin: 780, LongWaitMin: 30, RangePercent: 85}
}

func loadRules(db querier) (rules, error) {
	var r rules
	err := db.QueryRow(`SELECT detour_percent,speed_near_kmh,speed_mid_kmh,speed_far_kmh,loading_min,service_base_min,
		service_per_50kg_min,late_reason_min,on_time_tolerance_min,max_attempts,max_continuous_drive_min,break_min,max_daily_drive_min,
		max_weekly_drive_min,max_fortnight_drive_min,max_shift_min,long_wait_min,range_percent FROM planning_rules WHERE id=1`).
		Scan(&r.DetourPercent, &r.SpeedNear, &r.SpeedMid, &r.SpeedFar, &r.LoadingMin, &r.ServiceBase, &r.ServicePer50kg,
			&r.LateReasonMin, &r.OnTimeTolerance, &r.MaxAttempts, &r.MaxContinuousDrive, &r.BreakMin, &r.MaxDailyDrive,
			&r.MaxWeeklyDrive, &r.MaxFortnightDrive, &r.MaxShiftMin, &r.LongWaitMin, &r.RangePercent)
	return r, err
}

// point is a place in metres relative to its depot at (0, 0).
type point struct{ X, Y int }

// leg is the one function for distance and driving time between two points (plan section 3):
// metres are the straight line times the detour percentage, rounded; the speed depends on the
// length of the leg; minutes are rounded up and at least 1.
func leg(a, b point, r rules) (metres, minutes int) {
	dx, dy := float64(a.X-b.X), float64(a.Y-b.Y)
	metres = int(math.Round(float64(r.DetourPercent) * math.Sqrt(dx*dx+dy*dy) / 100))
	speed := r.SpeedFar
	switch {
	case metres < 2000:
		speed = r.SpeedNear
	case metres < 10000:
		speed = r.SpeedMid
	}
	minutes = (metres*60 + speed*1000 - 1) / (speed * 1000)
	if minutes < 1 {
		minutes = 1
	}
	return metres, minutes
}

// localInstant turns a local date and minutes of the day into an instant. It is the only place
// that does so (plan section 3). The zone is Europe/Oslo.
func localInstant(day string, min int) time.Time {
	d, err := time.ParseInLocation("2006-01-02", day, osloZone())
	if err != nil {
		return time.Time{}
	}
	return time.Date(d.Year(), d.Month(), d.Day(), min/60, min%60, 0, 0, osloZone()).UTC()
}

func stamp(t time.Time) string { return t.UTC().Format(time.RFC3339) }

// placeAddress finds the depot's area for a postal code and a position inside it. The same
// street always lands on the same spot (the offset comes from a SHA-256 of the lower-cased
// street text). No address is stored without an area and a position.
func placeAddress(db querier, depotID int64, postalCode, street string) (areaID int64, x, y int, err error) {
	var cx, cy, radius int
	var name, city string
	err = db.QueryRow(`SELECT a.id,a.cx_m,a.cy_m,a.radius_m,d.city FROM areas a JOIN depots d ON d.id=a.depot_id
		WHERE a.depot_id=? AND ?>=a.postal_from AND ?<=a.postal_to ORDER BY a.id LIMIT 1`, depotID, postalCode, postalCode).
		Scan(&areaID, &cx, &cy, &radius, &city)
	if err == sql.ErrNoRows {
		_ = db.QueryRow("SELECT city FROM depots WHERE id=?", depotID).Scan(&city)
		_ = name
		return 0, 0, 0, fieldProblem("postalCode", "Nordfrakt does not deliver to "+postalCode+" from "+city+".",
			"Nordfrakt leverer ikke til "+postalCode+" fra "+city+".")
	}
	if err != nil {
		return 0, 0, 0, err
	}
	x, y = offsetIn(cx, cy, radius, street)
	return areaID, x, y, nil
}

// offsetIn is the deterministic position of a street inside a circle.
func offsetIn(cx, cy, radius int, street string) (int, int) {
	sum := sha256.Sum256([]byte(strings.ToLower(strings.TrimSpace(street))))
	angle := float64(binary.BigEndian.Uint32(sum[0:4])) / 4294967296 * 2 * math.Pi
	frac := float64(binary.BigEndian.Uint32(sum[4:8])) / 4294967296
	dist := float64(radius) * math.Sqrt(frac)
	return cx + int(math.Round(dist*math.Cos(angle))), cy + int(math.Round(dist*math.Sin(angle)))
}
