package main

import (
	"testing"
	"time"
)

// TestSeedOnAnyDay: a demo may start on any day of the year, at any hour. The small seed goes in on
// the last days of a month, over the holidays and in a leap year; what the tour and the desks open
// is there, and nothing was changed later than the clock.
func TestSeedOnAnyDay(t *testing.T) {
	for _, day := range []string{"2026-12-21", "2026-12-25", "2026-12-29", "2026-12-31", "2027-01-01", "2027-03-24", "2027-03-31", "2027-05-13", "2027-07-15", "2027-10-31", "2028-02-29"} {
		today := mustDay(day)
		s := seededStore(t, today, smallSeed)
		count := func(query string, args ...any) (n int) {
			t.Helper()
			if e := s.db.QueryRow(query, args...).Scan(&n); e != nil {
				t.Fatal(day, e)
			}
			return n
		}
		if count(`SELECT count(*) FROM records WHERE org='harbor' AND kind='invoices' AND status='partially settled' AND customer!=''`) == 0 {
			t.Errorf("%s: no customer invoice is partially settled", day)
		}
		twoWeeks := today.AddDate(0, 0, 14).Format("2006-01-02")
		if n := count(`SELECT count(*) FROM records WHERE org='harbor' AND kind='purchases' AND status='placed' AND warehouse='harbor-warehouse-0' AND date<=?`, twoWeeks); n < 2 {
			t.Errorf("%s: %d purchases to receive in Oslo within two weeks", day, n)
		}
		if n := count(`SELECT (SELECT count(*) FROM records WHERE updated>?1) + (SELECT count(*) FROM klar_audit WHERE at>?1)`, today.Format(time.RFC3339)); n > 0 {
			t.Errorf("%s: %d rows are later than the start of the day", day, n)
		}
		s.db.Close()
	}
}
