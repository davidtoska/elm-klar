package main

import (
	"sync"
	"time"
)

// Norwegian public holidays and working days. The seed puts promised dates, due dates and bookings
// on working days; the organisation's zone is Europe/Oslo, so a day here is a calendar date.

// easter gives Easter Sunday of a year (the anonymous Gregorian algorithm).
func easter(year int) time.Time {
	a := year % 19
	b := year / 100
	c := year % 100
	d := b / 4
	e := b % 4
	f := (b + 8) / 25
	g := (b - f + 1) / 3
	h := (19*a + b - d - g + 15) % 30
	i := c / 4
	k := c % 4
	l := (32 + 2*e + 2*i - h - k) % 7
	m := (a + 11*h + 22*l) / 451
	month := (h + l - 7*m + 114) / 31
	dayOfMonth := (h+l-7*m+114)%31 + 1
	return time.Date(year, time.Month(month), dayOfMonth, 0, 0, 0, 0, time.UTC)
}

var holidayCache sync.Map // year -> map[string]string; a year's list never changes

// holidays lists the public holidays of a year as YYYY-MM-DD. The map is shared: callers only read.
func holidays(year int) map[string]string {
	if list, ok := holidayCache.Load(year); ok {
		return list.(map[string]string)
	}
	list := holidaysOf(year)
	holidayCache.Store(year, list)
	return list
}

func holidaysOf(year int) map[string]string {
	at := func(m time.Month, d int) time.Time { return time.Date(year, m, d, 0, 0, 0, 0, time.UTC) }
	e := easter(year)
	list := map[string]string{
		at(time.January, 1).Format("2006-01-02"):   "New Year's Day",
		at(time.May, 1).Format("2006-01-02"):       "Labour Day",
		at(time.May, 17).Format("2006-01-02"):      "Constitution Day",
		at(time.December, 25).Format("2006-01-02"): "Christmas Day",
		at(time.December, 26).Format("2006-01-02"): "Boxing Day",
	}
	for offset, name := range map[int]string{-3: "Maundy Thursday", -2: "Good Friday", 0: "Easter Sunday", 1: "Easter Monday", 39: "Ascension Day", 49: "Whit Sunday", 50: "Whit Monday"} {
		list[e.AddDate(0, 0, offset).Format("2006-01-02")] = name
	}
	return list
}

// holidayNamesNb are the names of `holidaysOf` in Norwegian.
var holidayNamesNb = map[string]string{
	"New Year's Day": "Første nyttårsdag", "Labour Day": "Arbeidernes dag", "Constitution Day": "Grunnlovsdagen", "Christmas Day": "Første juledag", "Boxing Day": "Andre juledag",
	"Maundy Thursday": "Skjærtorsdag", "Good Friday": "Langfredag", "Easter Sunday": "Første påskedag", "Easter Monday": "Andre påskedag", "Ascension Day": "Kristi himmelfartsdag", "Whit Sunday": "Første pinsedag", "Whit Monday": "Andre pinsedag",
}

// isWorkday is true on a weekday that is not a public holiday.
func isWorkday(t time.Time) bool {
	if t.Weekday() == time.Saturday || t.Weekday() == time.Sunday {
		return false
	}
	_, holiday := holidays(t.Year())[t.Format("2006-01-02")]
	return !holiday
}

// workday moves n working days from d (n may be negative). Day zero of a non-working day is the
// next working day, so workday(d, 0) is always a working day.
func workday(d time.Time, n int) time.Time {
	d = time.Date(d.Year(), d.Month(), d.Day(), 0, 0, 0, 0, time.UTC)
	step := 1
	if n < 0 {
		step, n = -1, -n
	}
	for n > 0 {
		d = d.AddDate(0, 0, step)
		if isWorkday(d) {
			n--
		}
	}
	for !isWorkday(d) {
		d = d.AddDate(0, 0, 1)
	}
	return d
}
