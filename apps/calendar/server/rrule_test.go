package main

import (
	"reflect"
	"strings"
	"testing"
	"time"
)

type parityCase struct {
	name, rrule, start, from, to string
	exdates                      []string
	count, sum                   int
	head, tail                   []string
}

// The 24 parity cases of the plan, identical to tests/RecurrenceParityTest.elm (Klar.Recurrence
// is the authority). Change a value only together with that file.
var parityCases = []parityCase{
	{"1 daily", "FREQ=DAILY", "2027-01-01", "2027-01-01", "2027-12-31", nil, 365, 7665365, []string{"2027-01-01", "2027-01-02", "2027-01-03"}, []string{"2027-12-29", "2027-12-30", "2027-12-31"}},
	{"2 every third day", "FREQ=DAILY;INTERVAL=3", "2027-01-01", "2027-01-01", "2027-12-31", nil, 122, 2562061, []string{"2027-01-01", "2027-01-04", "2027-01-07"}, []string{"2027-12-24", "2027-12-27", "2027-12-30"}},
	{"3 weekly Wednesday", "FREQ=WEEKLY;BYDAY=WE", "2027-01-06", "2027-01-06", "2028-01-05", nil, 53, 1113318, []string{"2027-01-06", "2027-01-13", "2027-01-20"}, []string{"2027-12-22", "2027-12-29", "2028-01-05"}},
	{"4 weekdays", "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR", "2027-01-04", "2027-01-04", "2028-01-03", nil, 261, 5481836, []string{"2027-01-04", "2027-01-05", "2027-01-06"}, []string{"2027-12-30", "2027-12-31", "2028-01-03"}},
	{"5 every second Monday across the year end", "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO", "2026-12-07", "2026-12-07", "2027-12-06", nil, 27, 566352, []string{"2026-12-07", "2026-12-21", "2027-01-04"}, []string{"2027-11-08", "2027-11-22", "2027-12-06"}},
	{"6 Monday rule started on a Tuesday", "FREQ=WEEKLY;BYDAY=MO", "2027-01-05", "2027-01-05", "2028-01-04", nil, 52, 1092390, []string{"2027-01-11", "2027-01-18", "2027-01-25"}, []string{"2027-12-20", "2027-12-27", "2028-01-03"}},
	{"7 monthly on the 15th", "FREQ=MONTHLY;BYMONTHDAY=15", "2027-01-15", "2027-01-15", "2028-01-14", nil, 12, 251994, []string{"2027-01-15", "2027-02-15", "2027-03-15"}, []string{"2027-10-15", "2027-11-15", "2027-12-15"}},
	{"8 monthly on the last day", "FREQ=MONTHLY;BYMONTHDAY=-1", "2027-01-31", "2027-01-31", "2028-01-30", nil, 12, 252179, []string{"2027-01-31", "2027-02-28", "2027-03-31"}, []string{"2027-10-31", "2027-11-30", "2027-12-31"}},
	{"9 monthly on the 30th or the last day", "FREQ=MONTHLY;BYMONTHDAY=28,29,30;BYSETPOS=-1", "2027-01-30", "2027-01-30", "2028-01-29", nil, 12, 252172, []string{"2027-01-30", "2027-02-28", "2027-03-30"}, []string{"2027-10-30", "2027-11-30", "2027-12-30"}},
	{"10 monthly on the 31st skips short months", "FREQ=MONTHLY;BYMONTHDAY=31", "2027-01-31", "2027-01-31", "2028-01-30", nil, 7, 147122, []string{"2027-01-31", "2027-03-31", "2027-05-31"}, []string{"2027-08-31", "2027-10-31", "2027-12-31"}},
	{"11 first Monday of the month", "FREQ=MONTHLY;BYDAY=1MO", "2027-01-04", "2027-01-04", "2028-01-03", nil, 13, 273045, []string{"2027-01-04", "2027-02-01", "2027-03-01"}, []string{"2027-11-01", "2027-12-06", "2028-01-03"}},
	{"12 last Friday of the month", "FREQ=MONTHLY;BYDAY=-1FR", "2027-01-29", "2027-01-29", "2028-01-28", nil, 13, 273356, []string{"2027-01-29", "2027-02-26", "2027-03-26"}, []string{"2027-11-26", "2027-12-31", "2028-01-28"}},
	{"13 every third month on the 10th", "FREQ=MONTHLY;INTERVAL=3;BYMONTHDAY=10", "2027-01-10", "2027-01-10", "2028-01-09", nil, 4, 83856, []string{"2027-01-10", "2027-04-10", "2027-07-10"}, []string{"2027-04-10", "2027-07-10", "2027-10-10"}},
	{"14 yearly on 20 October", "FREQ=YEARLY", "2026-10-20", "2026-10-20", "2030-10-20", nil, 5, 107383, []string{"2026-10-20", "2027-10-20", "2028-10-20"}, []string{"2028-10-20", "2029-10-20", "2030-10-20"}},
	{"15 yearly on 29 February, 28 February otherwise", "FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=28,29;BYSETPOS=-1", "2028-02-29", "2028-02-29", "2036-02-29", nil, 9, 204333, []string{"2028-02-29", "2029-02-28", "2030-02-28"}, []string{"2034-02-28", "2035-02-28", "2036-02-29"}},
	{"16 yearly on 29 February, skipping", "FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=29", "2028-02-29", "2028-02-29", "2036-02-29", nil, 3, 68112, []string{"2028-02-29", "2032-02-29", "2036-02-29"}, nil},
	{"17 last Sunday of October", "FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU", "2026-10-25", "2026-10-25", "2030-10-25", nil, 4, 85209, []string{"2026-10-25", "2027-10-31", "2028-10-29"}, []string{"2027-10-31", "2028-10-29", "2029-10-28"}},
	{"18 ten days", "FREQ=DAILY;COUNT=10", "2027-03-01", "2027-03-01", "2028-02-29", nil, 10, 208825, []string{"2027-03-01", "2027-03-02", "2027-03-03"}, []string{"2027-03-08", "2027-03-09", "2027-03-10"}},
	{"19 ten days with two skipped", "FREQ=DAILY;COUNT=10", "2027-03-01", "2027-03-01", "2028-02-29", []string{"2027-03-03", "2027-03-07"}, 8, 167061, []string{"2027-03-01", "2027-03-02", "2027-03-04"}, []string{"2027-03-08", "2027-03-09", "2027-03-10"}},
	{"20 Thursdays until a Thursday", "FREQ=WEEKLY;BYDAY=TH;UNTIL=20270128", "2027-01-07", "2027-01-07", "2028-01-06", nil, 4, 83342, []string{"2027-01-07", "2027-01-14", "2027-01-21"}, []string{"2027-01-14", "2027-01-21", "2027-01-28"}},
	{"21 until before the start", "FREQ=DAILY;UNTIL=20261231", "2027-01-01", "2027-01-01", "2027-12-31", nil, 0, 0, nil, nil},
	{"22 daily on Monday and Tuesday", "FREQ=DAILY;BYDAY=MO,TU", "2027-01-04", "2027-01-04", "2028-01-03", nil, 105, 2205290, []string{"2027-01-04", "2027-01-05", "2027-01-11"}, []string{"2027-12-27", "2027-12-28", "2028-01-03"}},
	{"23 last day of March", "FREQ=YEARLY;BYMONTH=3;BYMONTHDAY=-1", "2027-03-31", "2027-03-31", "2031-03-31", nil, 5, 108194, []string{"2027-03-31", "2028-03-31", "2029-03-31"}, []string{"2029-03-31", "2030-03-31", "2031-03-31"}},
	{"24 62 days from the middle of the series", "FREQ=DAILY", "2027-01-01", "2027-03-15", "2027-05-15", nil, 62, 1297195, []string{"2027-03-15", "2027-03-16", "2027-03-17"}, []string{"2027-05-13", "2027-05-14", "2027-05-15"}},
}

func mustDay(t *testing.T, iso string) int {
	t.Helper()
	day, ok := dayOfISO(iso)
	if !ok {
		t.Fatalf("bad date %q", iso)
	}
	return day
}

func isoList(days []int) []string {
	out := make([]string, len(days))
	for i, d := range days {
		out[i] = isoOfDay(d)
	}
	return out
}

func TestRRuleParityCases(t *testing.T) {
	if len(parityCases) != 24 {
		t.Fatalf("the parity table has %d cases, want 24", len(parityCases))
	}
	for _, c := range parityCases {
		t.Run(c.name, func(t *testing.T) {
			start := mustDay(t, c.start)
			rule, err := parseRRule(start, c.rrule)
			if err != nil {
				t.Fatalf("parse %q: %v", c.rrule, err)
			}
			var skipped []int
			for _, e := range c.exdates {
				skipped = append(skipped, mustDay(t, e))
			}
			dates, truncated := rule.withExceptions(skipped).between(start, mustDay(t, c.from), mustDay(t, c.to))
			if truncated {
				t.Fatal("truncated")
			}
			sum := 0
			for _, d := range dates {
				sum += d
			}
			var tail []string
			iso := isoList(dates)
			if len(iso) > 3 {
				tail = iso[len(iso)-3:]
			}
			head := iso
			if len(head) > 3 {
				head = head[:3]
			}
			if len(dates) != c.count || sum != c.sum {
				t.Errorf("count %d sum %d, want count %d sum %d", len(dates), sum, c.count, c.sum)
			}
			if !reflect.DeepEqual(append([]string{}, head...), append([]string{}, c.head...)) {
				t.Errorf("head %v, want %v", head, c.head)
			}
			if !reflect.DeepEqual(append([]string{}, tail...), append([]string{}, c.tail...)) {
				t.Errorf("tail %v, want %v", tail, c.tail)
			}
		})
	}
}

func oslo(t *testing.T) *time.Location {
	t.Helper()
	loc, err := time.LoadLocation("Europe/Oslo")
	if err != nil {
		t.Fatal(err)
	}
	return loc
}

func localTimes(rows []occurrenceRow, loc *time.Location) []string {
	out := make([]string, len(rows))
	for i, r := range rows {
		out[i] = time.Unix(r.StartUTC, 0).In(loc).Format("2006-01-02T15:04")
	}
	return out
}

func utcTimes(rows []occurrenceRow) []string {
	out := make([]string, len(rows))
	for i, r := range rows {
		out[i] = time.Unix(r.StartUTC, 0).UTC().Format("2006-01-02T15:04")
	}
	return out
}

func TestRRuleKeepsWallClockAcrossDST(t *testing.T) {
	loc := oslo(t)
	// Sundays at 09:00 in Oslo: the clocks change on 28 March and 31 October 2027
	ev := seriesEvent{ID: "e1", Zone: "Europe/Oslo", StartUTC: time.Date(2027, 3, 21, 8, 0, 0, 0, time.UTC).Unix(),
		EndUTC: time.Date(2027, 3, 21, 9, 0, 0, 0, time.UTC).Unix(), Recurrence: []string{"RRULE:FREQ=WEEKLY;BYDAY=SU"}}
	rows, _ := expandEvent(ev, time.Date(2027, 3, 1, 0, 0, 0, 0, time.UTC).Unix(), time.Date(2027, 11, 15, 0, 0, 0, 0, time.UTC).Unix())
	for _, r := range rows {
		if got := time.Unix(r.StartUTC, 0).In(loc).Format("15:04"); got != "09:00" {
			t.Errorf("%s starts %s local, want 09:00", r.Key, got)
		}
		if r.EndUTC-r.StartUTC != 3600 {
			t.Errorf("%s lasts %d s", r.Key, r.EndUTC-r.StartUTC)
		}
	}
	utc := utcTimes(rows)
	has := func(want string) {
		t.Helper()
		for _, u := range utc {
			if u == want {
				return
			}
		}
		t.Errorf("%s missing from %v", want, utc)
	}
	has("2027-03-21T08:00") // CET
	has("2027-03-28T07:00") // CEST: the same wall clock, an hour earlier in UTC
	has("2027-10-24T07:00")
	has("2027-10-31T08:00") // CET again
}

func TestRRuleGapAndOverlap(t *testing.T) {
	loc := oslo(t)
	daily := func(first time.Time) seriesEvent {
		return seriesEvent{ID: "g", Zone: "Europe/Oslo", StartUTC: first.Unix(), EndUTC: first.Add(30 * time.Minute).Unix(),
			Recurrence: []string{"RRULE:FREQ=DAILY"}}
	}
	// 02:30 does not exist on 28 March 2027: it moves forward by the gap to 03:30 (01:30 UTC)
	rows, _ := expandEvent(daily(time.Date(2027, 3, 27, 1, 30, 0, 0, time.UTC)),
		time.Date(2027, 3, 26, 0, 0, 0, 0, time.UTC).Unix(), time.Date(2027, 3, 31, 0, 0, 0, 0, time.UTC).Unix())
	wantUTC := []string{"2027-03-27T01:30", "2027-03-28T01:30", "2027-03-29T00:30", "2027-03-30T00:30"}
	if got := utcTimes(rows); !reflect.DeepEqual(got, wantUTC) {
		t.Errorf("gap: %v, want %v", got, wantUTC)
	}
	if got := localTimes(rows, loc)[1]; got != "2027-03-28T03:30" {
		t.Errorf("the gap day reads %s local, want 03:30", got)
	}
	// 02:30 happens twice on 25 October 2026: the first one (00:30 UTC) is taken
	rows, _ = expandEvent(daily(time.Date(2026, 10, 24, 0, 30, 0, 0, time.UTC)),
		time.Date(2026, 10, 23, 0, 0, 0, 0, time.UTC).Unix(), time.Date(2026, 10, 28, 0, 0, 0, 0, time.UTC).Unix())
	wantUTC = []string{"2026-10-24T00:30", "2026-10-25T00:30", "2026-10-26T01:30", "2026-10-27T01:30"}
	if got := utcTimes(rows); !reflect.DeepEqual(got, wantUTC) {
		t.Errorf("overlap: %v, want %v", got, wantUTC)
	}
	for _, r := range rows {
		if got := time.Unix(r.StartUTC, 0).In(loc).Format("15:04"); got != "02:30" {
			t.Errorf("%s reads %s local, want 02:30", r.Key, got)
		}
	}
}

func TestRRuleCountCountsSkippedDates(t *testing.T) {
	start := mustDay(t, "2027-03-01")
	rule, err := parseRRule(start, "FREQ=DAILY;COUNT=5")
	if err != nil {
		t.Fatal(err)
	}
	dates, _ := rule.withExceptions([]int{mustDay(t, "2027-03-02")}).between(start, start, start+30)
	if got, want := isoList(dates), []string{"2027-03-01", "2027-03-03", "2027-03-04", "2027-03-05"}; !reflect.DeepEqual(got, want) {
		t.Errorf("skipped date still counts: %v, want %v", got, want)
	}
	// the count starts at the first date that fits: a Tuesday start of a Monday rule
	tuesday := mustDay(t, "2027-01-05")
	monday, _ := parseRRule(tuesday, "FREQ=WEEKLY;BYDAY=MO;COUNT=2")
	dates, _ = monday.between(tuesday, tuesday, tuesday+60)
	if got, want := isoList(dates), []string{"2027-01-11", "2027-01-18"}; !reflect.DeepEqual(got, want) {
		t.Errorf("count from the first fitting date: %v, want %v", got, want)
	}
	// the time part of an imported UNTIL is dropped and the day itself is included; WKST is ignored
	rule, _, err = eventRule([]string{"RRULE:FREQ=DAILY;UNTIL=20270305T235959Z;WKST=SU"}, start)
	if err != nil {
		t.Fatal(err)
	}
	dates, _ = rule.between(start, start, start+30)
	if len(dates) != 5 || isoOfDay(dates[4]) != "2027-03-05" {
		t.Errorf("until: %v", isoList(dates))
	}
}

func TestRRuleUnsupportedPartIsFlagged(t *testing.T) {
	start := mustDay(t, "2027-01-04")
	for _, text := range []string{"FREQ=YEARLY;BYWEEKNO=20", "FREQ=HOURLY", "FREQ=MONTHLY;BYDAY=MO;BYSETPOS=2",
		"FREQ=MONTHLY;BYDAY=5MO", "FREQ=MONTHLY;BYMONTHDAY=1,15", "FREQ=DAILY;INTERVAL=2;BYDAY=MO"} {
		_, err := parseRRule(start, text)
		var flagged *unsupportedError
		if err == nil || !errorAs(err, &flagged) {
			t.Errorf("%s: want an unsupported error, got %v", text, err)
		}
	}
	first := time.Date(2027, 1, 4, 8, 0, 0, 0, time.UTC).Unix()
	ev := seriesEvent{ID: "u", Zone: "Europe/Oslo", StartUTC: first, EndUTC: first + 3600, Recurrence: []string{"RRULE:FREQ=YEARLY;BYWEEKNO=20"}}
	rows, _ := expandEvent(ev, first-86400, first+400*86400)
	if len(rows) != 1 || !rows[0].Unsupported || rows[0].StartUTC != first {
		t.Errorf("an unsupported series is one flagged row at its start: %+v", rows)
	}
	ev.Recurrence = []string{"RRULE:FREQ=WEEKLY;BYDAY=MO"}
	rows, _ = expandEvent(ev, first-86400, first+20*86400)
	if len(rows) != 3 || rows[0].Unsupported {
		t.Errorf("a supported series is not flagged: %+v", rows)
	}
}

func errorAs(err error, target **unsupportedError) bool {
	if e, ok := err.(*unsupportedError); ok {
		*target = e
		return true
	}
	return false
}

func TestRRuleMonthlyOn31UsesLastDayUnlessSkipping(t *testing.T) {
	start := mustDay(t, "2027-01-31")
	last, _ := parseRRule(start, "FREQ=MONTHLY;BYMONTHDAY=-1")
	skipping, _ := parseRRule(start, "FREQ=MONTHLY;BYMONTHDAY=31")
	end := mustDay(t, "2028-03-31")
	lastDates, _ := last.between(start, start, end)
	skipDates, _ := skipping.between(start, start, end)
	if len(lastDates) != 15 || len(skipDates) != 9 {
		t.Fatalf("last-day form %d dates, skipping form %d, want 15 and 9", len(lastDates), len(skipDates))
	}
	wantLast := map[string]bool{"2027-02-28": true, "2027-04-30": true, "2027-11-30": true, "2028-02-29": true}
	for _, d := range isoList(lastDates) {
		delete(wantLast, d)
	}
	if len(wantLast) != 0 {
		t.Errorf("the last-day form misses %v", wantLast)
	}
	for _, d := range isoList(skipDates) {
		if !strings.HasSuffix(d, "-31") {
			t.Errorf("the skipping form gave %s", d)
		}
	}
}
