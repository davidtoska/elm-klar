package main

import (
	"errors"
	"sync"
	"time"
	_ "time/tzdata" // Windows has no zone database; the binary carries one.
)

var (
	zoneOnce sync.Once
	zoneOslo *time.Location
)

// osloZone is the one zone of the application (plan section 3). If the database is somehow
// missing, UTC+1 is used rather than crashing a handler.
func osloZone() *time.Location {
	zoneOnce.Do(func() {
		loc, err := time.LoadLocation("Europe/Oslo")
		if err != nil {
			loc = time.FixedZone("CET", 3600)
		}
		zoneOslo = loc
	})
	return zoneOslo
}

// startClock builds the server's clock (COMMON 1.2). --clock is honoured only with --demo.
// Under --demo without --clock the clock starts at 10:30 Europe/Oslo of the real date, so the
// demo always opens on a working morning. From its start the clock runs at real speed.
func startClock(demo bool, clock string, real func() time.Time) (func() time.Time, error) {
	if clock != "" {
		if !demo {
			return nil, errors.New("--clock needs --demo: the clock is for demos and tests, not for operation")
		}
		start, err := time.Parse(time.RFC3339, clock)
		if err != nil {
			return nil, errors.New("--clock must be an RFC 3339 time such as 2026-12-14T10:30:00+01:00")
		}
		return runningFrom(start), nil
	}
	if demo {
		day := real().In(osloZone())
		return runningFrom(time.Date(day.Year(), day.Month(), day.Day(), 10, 30, 0, 0, osloZone())), nil
	}
	return real, nil
}

// runningFrom answers start plus the time since the process began.
func runningFrom(start time.Time) func() time.Time {
	began := time.Now()
	return func() time.Time { return start.Add(time.Since(began)) }
}

type zoneEra struct {
	Start  int `json:"start"`  // minutes since the Unix epoch
	Offset int `json:"offset"` // minutes east of UTC
}

type zoneAnswer struct {
	Offset int       `json:"offset"`
	Eras   []zoneEra `json:"eras"`
}

// zoneFor is the argument list of Elm's Time.customZone for Europe/Oslo: the offset before
// the first era and the eras latest first, for the years from three before to two after the
// clock's year. The client never asks the browser for its zone.
func zoneFor(now time.Time) zoneAnswer {
	loc := osloZone()
	year := now.In(loc).Year()
	from := time.Date(year-3, 1, 1, 0, 0, 0, 0, time.UTC)
	to := time.Date(year+3, 1, 1, 0, 0, 0, 0, time.UTC)
	offsetAt := func(t time.Time) int { _, o := t.In(loc).Zone(); return o / 60 }
	out := zoneAnswer{Offset: offsetAt(from)}
	var eras []zoneEra
	for day := from; day.Before(to); day = day.AddDate(0, 0, 1) {
		next := day.AddDate(0, 0, 1)
		if offsetAt(day) == offsetAt(next) {
			continue
		}
		lo, hi := int(day.Unix()/60), int(next.Unix()/60) // the change is in (lo, hi]; find the minute
		for hi-lo > 1 {
			mid := (lo + hi) / 2
			if offsetAt(time.Unix(int64(mid)*60, 0)) == offsetAt(day) {
				lo = mid
			} else {
				hi = mid
			}
		}
		eras = append(eras, zoneEra{Start: hi, Offset: offsetAt(next)})
	}
	for i := len(eras) - 1; i >= 0; i-- {
		out.Eras = append(out.Eras, eras[i])
	}
	if out.Eras == nil {
		out.Eras = []zoneEra{}
	}
	return out
}
