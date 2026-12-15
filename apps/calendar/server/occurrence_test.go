package main

import (
	"reflect"
	"testing"
	"time"
)

func unix(y int, m time.Month, d, h, mi int) int64 {
	return time.Date(y, m, d, h, mi, 0, 0, time.UTC).Unix()
}

func TestExpandCutsAtHorizonAndCap(t *testing.T) {
	// a daily stand-up at 09:00 Oslo time from 1 January 2027 (08:00 UTC)
	ev := seriesEvent{ID: "s1", Zone: "Europe/Oslo", StartUTC: unix(2027, 1, 1, 8, 0), EndUTC: unix(2027, 1, 1, 8, 15),
		Recurrence: []string{"RRULE:FREQ=DAILY"}}
	rows, truncated := expandEvent(ev, unix(2027, 1, 1, 0, 0), unix(2027, 2, 1, 0, 0))
	if len(rows) != 31 || truncated {
		t.Fatalf("one month: %d rows, truncated %v", len(rows), truncated)
	}
	if rows[0].Key != "s1/2027-01-01" || rows[30].Key != "s1/2027-01-31" {
		t.Errorf("keys %s .. %s", rows[0].Key, rows[30].Key)
	}
	for _, r := range rows {
		if r.StartUTC >= unix(2027, 2, 1, 0, 0) || r.EndUTC <= unix(2027, 1, 1, 0, 0) {
			t.Errorf("%s lies outside the horizon", r.Key)
		}
	}
	// a window that starts in the middle: the series is counted from its start, not the window
	rows, _ = expandEvent(ev, unix(2027, 3, 10, 0, 0), unix(2027, 3, 13, 0, 0))
	if got := len(rows); got != 3 || rows[0].LocalDate != "2027-03-10" {
		t.Errorf("middle window: %d rows, first %v", got, rows)
	}
	// the cap: five years of a daily series is cut at 1 500 rows and says so
	rows, truncated = expandEvent(ev, unix(2027, 1, 1, 0, 0), unix(2032, 1, 1, 0, 0))
	if len(rows) != maxSeriesRows || !truncated {
		t.Fatalf("cap: %d rows, truncated %v", len(rows), truncated)
	}
	if rows[maxSeriesRows-1].LocalDate != "2031-02-08" { // 1 January 2027 plus 1 499 days
		t.Errorf("the 1 500th row is %s", rows[maxSeriesRows-1].LocalDate)
	}
	// a COUNT inside the horizon is never cut
	ev.Recurrence = []string{"RRULE:FREQ=DAILY;COUNT=10"}
	rows, truncated = expandEvent(ev, unix(2027, 1, 1, 0, 0), unix(2032, 1, 1, 0, 0))
	if len(rows) != 10 || truncated {
		t.Errorf("count: %d rows, truncated %v", len(rows), truncated)
	}
	// a single event outside the window has no row; an exdate on the start removes the start
	single := seriesEvent{ID: "x", Zone: "UTC", StartUTC: unix(2027, 5, 1, 9, 0), EndUTC: unix(2027, 5, 1, 10, 0)}
	if rows, _ = expandEvent(single, unix(2027, 1, 1, 0, 0), unix(2027, 2, 1, 0, 0)); len(rows) != 0 {
		t.Errorf("outside: %v", rows)
	}
	ev.Recurrence = []string{"RRULE:FREQ=DAILY;COUNT=3", "EXDATE;TZID=Europe/Oslo:20270101T090000"}
	rows, _ = expandEvent(ev, unix(2027, 1, 1, 0, 0), unix(2027, 2, 1, 0, 0))
	if got := []string{rows[0].LocalDate, rows[1].LocalDate}; len(rows) != 2 || !reflect.DeepEqual(got, []string{"2027-01-02", "2027-01-03"}) {
		t.Errorf("exdate on the start: %v", rows)
	}
}

func TestAllDayEndConversion(t *testing.T) {
	for _, c := range []struct{ exclusive, inclusive string }{
		{"2027-03-04", "2027-03-03"}, {"2027-03-01", "2027-02-28"}, {"2028-03-01", "2028-02-29"}, {"2027-01-01", "2026-12-31"},
	} {
		if got, ok := allDayEndInclusive(c.exclusive); !ok || got != c.inclusive {
			t.Errorf("inclusive(%s) = %s, want %s", c.exclusive, got, c.inclusive)
		}
		if got, ok := allDayEndExclusive(c.inclusive); !ok || got != c.exclusive {
			t.Errorf("exclusive(%s) = %s, want %s", c.inclusive, got, c.exclusive)
		}
	}
	if _, ok := allDayEndInclusive("2027-02-30"); ok {
		t.Error("an impossible date was accepted")
	}
	// a three-day all-day event repeating weekly: the same dates in every zone, midnight UTC rows
	ev := seriesEvent{ID: "a1", Zone: "America/New_York", AllDay: true, FromDate: "2027-03-01", ToDate: "2027-03-03",
		Recurrence: []string{"RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=3"}}
	rows, _ := expandEvent(ev, unix(2027, 2, 1, 0, 0), unix(2027, 5, 1, 0, 0))
	if len(rows) != 3 {
		t.Fatalf("%d rows", len(rows))
	}
	second := rows[1]
	if second.FromDate != "2027-03-08" || second.ToDate != "2027-03-10" || !second.AllDay {
		t.Errorf("second row %+v", second)
	}
	if second.StartUTC != unix(2027, 3, 8, 0, 0) || second.EndUTC != unix(2027, 3, 11, 0, 0) {
		t.Errorf("second row instants %d..%d", second.StartUTC, second.EndUTC)
	}
	// the exclusive end of the legacy API for that row
	if end, _ := allDayEndExclusive(second.ToDate); end != "2027-03-11" {
		t.Errorf("legacy end %s", end)
	}
	// an all-day event that began before the window and reaches into it still shows
	rows, _ = expandEvent(ev, unix(2027, 3, 3, 0, 0), unix(2027, 3, 4, 0, 0))
	if len(rows) != 1 || rows[0].FromDate != "2027-03-01" {
		t.Errorf("overlapping all-day row: %+v", rows)
	}
}
