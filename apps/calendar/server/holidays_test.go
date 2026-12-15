package main

import "testing"

func TestHolidayNamedDays(t *testing.T) {
	for _, c := range []struct{ country, date, code string }{
		{"NO", "2027-05-17", "constitutionDay"},
		{"NO", "2026-05-17", "constitutionDay"},
		{"SE", "2027-06-25", "midsummerEve"},
		{"SE", "2026-06-19", "midsummerEve"},
		{"SE", "2027-06-26", "midsummerDay"},
		{"NO", "2027-03-29", "easterMonday"}, // Easter Sunday 2027 is 28 March
		{"SE", "2027-03-29", "easterMonday"},
		{"GB", "2027-03-29", "easterMonday"},
		{"GB", "2027-03-26", "goodFriday"},
		{"US", "2026-11-26", "thanksgiving"},
		{"US", "2027-11-25", "thanksgiving"},
		{"US", "2027-07-04", "independenceDay"},
		{"GB", "2027-08-30", "summerBankHoliday"},
		{"SE", "2026-10-31", "allSaintsDay"},
		{"NO", "2027-01-01", "newYear"},
		{"NO", "2027-12-25", "christmasDay"},
	} {
		if got := holidayCode(c.country, c.date); got != c.code {
			t.Errorf("%s %s: %q, want %q", c.country, c.date, got, c.code)
		}
	}
	for _, c := range []struct{ country, date string }{{"NO", "2027-05-18"}, {"SE", "2027-05-17"}, {"US", "2027-05-17"}, {"XX", "2027-01-01"}} {
		if got := holidayCode(c.country, c.date); got != "" {
			t.Errorf("%s %s is not a holiday, got %q", c.country, c.date, got)
		}
	}
}

func TestHolidayEasterAndOrder(t *testing.T) {
	for year, want := range map[int]string{2024: "2024-03-31", 2025: "2025-04-20", 2026: "2026-04-05", 2027: "2027-03-28", 2028: "2028-04-16"} {
		if got := isoOfDay(easterDay(year)); got != want {
			t.Errorf("Easter %d is %s, want %s", year, got, want)
		}
	}
	for _, country := range []string{"NO", "SE", "GB", "US"} {
		days := holidaysOf(country, 2027)
		if len(days) < 8 {
			t.Errorf("%s has %d holidays", country, len(days))
		}
		for i := 1; i < len(days); i++ {
			if days[i-1].Date > days[i].Date {
				t.Errorf("%s: %s is before %s", country, days[i].Date, days[i-1].Date)
			}
		}
	}
}
