package main

// Public holidays of the four countries the sites use: Norway, Sweden, the United Kingdom
// (England and Wales) and the United States (federal). Fixed dates, Easter-relative days and
// the "nth weekday" days, each with a code the client turns into a name in the user's language
// (COMMON 1.13: the server sends codes, not text). No substitute day is added when a fixed
// holiday falls on a weekend. Pure: a year in, the days out.

import "sort"

type holiday struct {
	Date string // YYYY-MM-DD
	Code string
}

// easterDay is the day number of Easter Sunday (Gregorian, anonymous algorithm).
func easterDay(year int) int {
	a := year % 19
	b, c := year/100, year%100
	d, e := b/4, b%4
	f := (b + 8) / 25
	g := (b - f + 1) / 3
	h := (19*a + b - d - g + 15) % 30
	i, k := c/4, c%4
	l := (32 + 2*e + 2*i - h - k) % 7
	m := (a + 11*h + 22*l) / 451
	month := (h + l - 7*m + 114) / 31
	day := (h+l-7*m+114)%31 + 1
	return daysFromCivil(year, month, day)
}

// nthWeekdayDay is the day number of the nth (1-4) or last (-1) ISO weekday of a month.
func nthWeekdayDay(year, month, weekday, nth int) int { return nthWeekday(nth, weekday, year, month) }

// weekdayOnOrAfter is the first day on or after year-month-day that falls on an ISO weekday.
func weekdayOnOrAfter(year, month, day, weekday int) int {
	start := daysFromCivil(year, month, day)
	return start + ((weekday-weekdayOfDay(start))%7+7)%7
}

// holidaysOf lists the public holidays of a country (NO, SE, GB, US) in a year, by date.
// An unknown country has none.
func holidaysOf(country string, year int) []holiday {
	var days []holiday
	fixed := func(month, day int, code string) {
		days = append(days, holiday{isoOfDay(daysFromCivil(year, month, day)), code})
	}
	on := func(day int, code string) { days = append(days, holiday{isoOfDay(day), code}) }
	easter := easterDay(year)
	switch country {
	case "NO":
		fixed(1, 1, "newYear")
		on(easter-3, "maundyThursday")
		on(easter-2, "goodFriday")
		on(easter, "easterSunday")
		on(easter+1, "easterMonday")
		fixed(5, 1, "labourDay")
		fixed(5, 17, "constitutionDay")
		on(easter+39, "ascensionDay")
		on(easter+49, "whitSunday")
		on(easter+50, "whitMonday")
		fixed(12, 25, "christmasDay")
		fixed(12, 26, "boxingDay")
	case "SE":
		fixed(1, 1, "newYear")
		fixed(1, 6, "epiphany")
		on(easter-2, "goodFriday")
		on(easter, "easterSunday")
		on(easter+1, "easterMonday")
		fixed(5, 1, "labourDay")
		on(easter+39, "ascensionDay")
		on(easter+49, "whitSunday")
		fixed(6, 6, "nationalDay")
		on(weekdayOnOrAfter(year, 6, 19, 5), "midsummerEve")
		on(weekdayOnOrAfter(year, 6, 20, 6), "midsummerDay")
		on(weekdayOnOrAfter(year, 10, 31, 6), "allSaintsDay")
		fixed(12, 24, "christmasEve")
		fixed(12, 25, "christmasDay")
		fixed(12, 26, "boxingDay")
		fixed(12, 31, "newYearsEve")
	case "GB":
		fixed(1, 1, "newYear")
		on(easter-2, "goodFriday")
		on(easter+1, "easterMonday")
		on(nthWeekdayDay(year, 5, 1, 1), "earlyMayBankHoliday")
		on(nthWeekdayDay(year, 5, 1, -1), "springBankHoliday")
		on(nthWeekdayDay(year, 8, 1, -1), "summerBankHoliday")
		fixed(12, 25, "christmasDay")
		fixed(12, 26, "boxingDay")
	case "US":
		fixed(1, 1, "newYear")
		on(nthWeekdayDay(year, 1, 1, 3), "martinLutherKingDay")
		on(nthWeekdayDay(year, 2, 1, 3), "presidentsDay")
		on(nthWeekdayDay(year, 5, 1, -1), "memorialDay")
		fixed(6, 19, "juneteenth")
		fixed(7, 4, "independenceDay")
		on(nthWeekdayDay(year, 9, 1, 1), "laborDay")
		on(nthWeekdayDay(year, 10, 1, 2), "columbusDay")
		fixed(11, 11, "veteransDay")
		on(nthWeekdayDay(year, 11, 4, 4), "thanksgiving")
		fixed(12, 25, "christmasDay")
	}
	sort.SliceStable(days, func(i, j int) bool { return days[i].Date < days[j].Date })
	return days
}

// holidayCode is the code of the holiday on a date, or "".
func holidayCode(country, date string) string {
	day, ok := dayOfISO(date)
	if !ok {
		return ""
	}
	year, _, _ := civilFromDays(day)
	for _, h := range holidaysOf(country, year) {
		if h.Date == date {
			return h.Code
		}
	}
	return ""
}
