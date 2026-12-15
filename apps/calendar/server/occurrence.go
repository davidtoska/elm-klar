package main

// Occurrences: an event record becomes the rows the read model holds, inside a horizon.
// Pure functions, not wired to any handler yet (N6a does that). Nothing here reads the clock.
//
// A timed series repeats on the wall clock of the event's zone: 09:00 in Oslo stays 09:00
// across a clock change, so the instant moves by an hour. A wall time inside a spring-forward
// gap moves forward by the gap (02:30 becomes 03:30), a wall time that happens twice takes the
// first one. An all-day event is a date range with the same dates everywhere; its row holds
// midnight UTC of the first date.
//
// Like the client's Occurrence.expand, the first date of the series is an occurrence even when
// the rule would not give it (RFC 5545 DTSTART), unless an EXDATE removes it.

import (
	"sort"
	"strings"
	"time"
)

// maxSeriesRows is the most rows one series keeps in the occurrence table. Cutting is silent
// and correct because the horizon moves.
const maxSeriesRows = 1500

// seriesEvent is the part of an event record that expansion needs. Times are Unix seconds
// UTC. An all-day event has FromDate and ToDate (YYYY-MM-DD, ToDate inclusive) and no times.
type seriesEvent struct {
	ID         string
	Zone       string
	AllDay     bool
	StartUTC   int64
	EndUTC     int64
	FromDate   string
	ToDate     string
	Recurrence []string // RRULE:... and EXDATE... lines as stored
}

// occurrenceRow is one occurrence of an event. Key is "<event id>/<local date>".
type occurrenceRow struct {
	EventID     string
	Key         string
	StartUTC    int64
	EndUTC      int64
	LocalDate   string
	AllDay      bool
	FromDate    string // all-day only
	ToDate      string // all-day only, inclusive
	Unsupported bool   // the rule is not read: this is the only row, shown read-only
}

// allDayEndInclusive turns the exclusive end date of the Google-shaped API into the inclusive
// end of the new API: 2027-03-04 becomes 2027-03-03. allDayEndExclusive is the way back.
func allDayEndInclusive(exclusive string) (string, bool) { return shiftDate(exclusive, -1) }
func allDayEndExclusive(inclusive string) (string, bool) { return shiftDate(inclusive, 1) }

func shiftDate(date string, days int) (string, bool) {
	day, ok := dayOfISO(date)
	if !ok {
		return "", false
	}
	return isoOfDay(day + days), true
}

// eventExdates reads the dates of EXDATE lines (EXDATE;TZID=Europe/Oslo:20261103T090000,
// EXDATE;VALUE=DATE:20261103,20261110).
func eventExdates(lines []string) []int {
	var days []int
	for _, line := range lines {
		if !strings.HasPrefix(line, "EXDATE") {
			continue
		}
		values := line[strings.LastIndex(line, ":")+1:]
		for _, value := range strings.Split(values, ",") {
			value = strings.TrimSpace(value)
			if len(value) < 8 {
				continue
			}
			if day, ok := dayOfISO(value[:4] + "-" + value[4:6] + "-" + value[6:8]); ok {
				days = append(days, day)
			}
		}
	}
	return days
}

// eventRule is the rule of a recurring event. has is false when the event has no RRULE line.
// Parts the library does not read (WKST, the time of an UNTIL) are dropped first, as the
// client does; err is set when the rule is unsupported.
func eventRule(lines []string, startDay int) (rule *rrSpec, has bool, err error) {
	for _, line := range lines {
		if !strings.HasPrefix(line, "RRULE:") {
			continue
		}
		var kept []string
		for _, part := range strings.Split(line[6:], ";") {
			switch {
			case strings.HasPrefix(part, "WKST="):
				continue
			case strings.HasPrefix(part, "UNTIL=") && len(part) > 14:
				part = part[:14]
			}
			kept = append(kept, part)
		}
		rule, err = parseRRule(startDay, strings.Join(kept, ";"))
		if err != nil {
			return nil, true, err
		}
		return rule.withExceptions(eventExdates(lines)), true, nil
	}
	return nil, false, nil
}

// wallInstant is the Unix second of a wall-clock time (a day number and a second of the day)
// in a zone: a time in a gap moves forward by the gap, a time that happens twice is the first.
func wallInstant(loc *time.Location, day int, secondOfDay int) int64 {
	guess := int64(day)*86400 + int64(secondOfDay)
	offset := func(at int64) int64 {
		_, o := time.Unix(at, 0).In(loc).Zone()
		return int64(o)
	}
	before, after := offset(guess-86400), offset(guess+86400)
	best, found := int64(0), false
	for _, o := range []int64{before, after} {
		at := guess - o
		if offset(at) == o && (!found || at < best) {
			best, found = at, true
		}
	}
	if !found {
		return guess - before
	}
	return best
}

// localDay is the day number and second of the day of an instant on the wall clock of a zone.
func localDay(loc *time.Location, unix int64) (day int, second int) {
	t := time.Unix(unix, 0).In(loc)
	return daysFromCivil(t.Year(), int(t.Month()), t.Day()), t.Hour()*3600 + t.Minute()*60 + t.Second()
}

// expandEvent returns the occurrences of an event that touch [from, to) (Unix seconds, as an
// event touches when it starts before `to` and ends after `from`, or is empty and starts at
// or after `from`), at most maxSeriesRows. truncated says the cap or the rule's own limit cut
// the list. A recurring event whose rule is not read has one row, flagged Unsupported.
func expandEvent(ev seriesEvent, from, to int64) (rows []occurrenceRow, truncated bool) {
	loc := location(ev.Zone)
	var firstDay, spanDays, startSecond int
	var duration int64
	if ev.AllDay {
		first, ok := dayOfISO(ev.FromDate)
		last, ok2 := dayOfISO(ev.ToDate)
		if !ok || !ok2 || last < first {
			return nil, false
		}
		firstDay, spanDays = first, last-first
		duration = int64(spanDays+1) * 86400
	} else {
		firstDay, startSecond = localDay(loc, ev.StartUTC)
		duration = ev.EndUTC - ev.StartUTC
	}
	rule, hasRule, err := eventRule(ev.Recurrence, firstDay)
	unsupportedRule := hasRule && err != nil

	var dates []int
	switch {
	case rule == nil:
		dates = []int{firstDay}
	default:
		// widen the window by the length of the event and by a day each way, so that a date
		// whose instants touch the window is never missed in another zone
		fromLoc, toLoc := loc, loc
		if ev.AllDay {
			fromLoc, toLoc = time.UTC, time.UTC
		}
		fromDay, _ := localDay(fromLoc, from)
		toDay, _ := localDay(toLoc, to)
		fromDay -= int(duration/86400) + 2
		toDay += 2
		found, cut := rule.between(firstDay, fromDay, toDay)
		truncated = cut
		excluded := false
		for _, d := range rule.except {
			if d == firstDay {
				excluded = true
			}
		}
		if !excluded {
			found = append(found, firstDay)
		}
		sort.Ints(found)
		for i, d := range found {
			if i == 0 || d != found[i-1] {
				dates = append(dates, d)
			}
		}
	}

	for _, day := range dates {
		var start, end int64
		if ev.AllDay {
			start = int64(day) * 86400
			end = start + duration
		} else {
			start = wallInstant(loc, day, startSecond)
			end = start + duration
		}
		if !(start < to && (end > from || (end == start && start >= from))) {
			continue
		}
		date := isoOfDay(day)
		row := occurrenceRow{EventID: ev.ID, Key: ev.ID + "/" + date, StartUTC: start, EndUTC: end, LocalDate: date,
			AllDay: ev.AllDay, Unsupported: unsupportedRule}
		if ev.AllDay {
			row.FromDate, row.ToDate = date, isoOfDay(day+spanDays)
		}
		rows = append(rows, row)
		if len(rows) >= maxSeriesRows {
			if len(dates) > 0 && day != dates[len(dates)-1] {
				truncated = true
			}
			break
		}
	}
	return rows, truncated
}
