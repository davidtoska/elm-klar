package main

// Recurrence rules on calendar dates: a Go port of Klar.Recurrence (Spec, Engine and
// RRule) that must give the same dates. tests/RecurrenceParityTest.elm is the authority and
// TestRRuleParityCases holds the same 24 cases. Nothing here reads the clock or a zone: a
// date is a day number (days since 1970-01-01), and occurrence.go attaches times and zones.
//
// Four meanings that differ from other calendars (plan section 3), all copied:
//  1. a start that does not fit the rule is not a date of the rule, and COUNT starts at the
//     first date that fits;
//  2. an EXDATE date still counts towards COUNT;
//  3. UNTIL is the last local date, inclusive (its time part is dropped by eventRule);
//  4. weeks count from Monday, and with INTERVAL above 1 from the week that holds the start.

import (
	"fmt"
	"sort"
	"strconv"
)

const (
	rrLargest    = 2147483647 // largest interval and count
	rrLastYear   = 9999
	rrMaxResults = 10000
)

// ---- day numbers

func floorDiv(a, b int) int {
	q := a / b
	if (a%b != 0) && ((a < 0) != (b < 0)) {
		q--
	}
	return q
}
func ceilDiv(a, b int) int { return -floorDiv(-a, b) }

// daysFromCivil is the day number of a date in the proleptic Gregorian calendar.
func daysFromCivil(y, m, d int) int {
	if m <= 2 {
		y--
	}
	era := floorDiv(y, 400)
	yoe := y - era*400
	mp := (m + 9) % 12
	doy := (153*mp+2)/5 + d - 1
	doe := yoe*365 + yoe/4 - yoe/100 + doy
	return era*146097 + doe - 719468
}

func civilFromDays(z int) (y, m, d int) {
	z += 719468
	era := floorDiv(z, 146097)
	doe := z - era*146097
	yoe := (doe - doe/1460 + doe/36524 - doe/146096) / 365
	y = yoe + era*400
	doy := doe - (365*yoe + yoe/4 - yoe/100)
	mp := (5*doy + 2) / 153
	d = doy - (153*mp+2)/5 + 1
	if mp < 10 {
		m = mp + 3
	} else {
		m = mp - 9
	}
	if m <= 2 {
		y++
	}
	return
}

func isLeap(y int) bool { return y%4 == 0 && (y%100 != 0 || y%400 == 0) }

func daysInMonth(y, m int) int {
	switch m {
	case 2:
		if isLeap(y) {
			return 29
		}
		return 28
	case 4, 6, 9, 11:
		return 30
	}
	return 31
}

// weekdayOfDay is the ISO weekday of a day number: 1 Monday ... 7 Sunday.
func weekdayOfDay(day int) int { return ((day+3)%7+7)%7 + 1 }
func weekIndexOf(day int) int  { return floorDiv(day+3, 7) }
func monthIndexOfDay(day int) int {
	y, m, _ := civilFromDays(day)
	return y*12 + m - 1
}
func yearOfDay(day int) int { y, _, _ := civilFromDays(day); return y }

var rrLastEpochDay = daysFromCivil(rrLastYear, 12, 31)

func isoOfDay(day int) string {
	y, m, d := civilFromDays(day)
	return fmt.Sprintf("%04d-%02d-%02d", y, m, d)
}

// dayOfISO reads YYYY-MM-DD.
func dayOfISO(text string) (int, bool) {
	if len(text) != 10 || text[4] != '-' || text[7] != '-' {
		return 0, false
	}
	y, e1 := strconv.Atoi(text[0:4])
	m, e2 := strconv.Atoi(text[5:7])
	d, e3 := strconv.Atoi(text[8:10])
	if e1 != nil || e2 != nil || e3 != nil || m < 1 || m > 12 || d < 1 || d > daysInMonth(y, m) {
		return 0, false
	}
	return daysFromCivil(y, m, d), true
}

// ---- the rule

type rrKind int

const (
	rrDaily rrKind = iota
	rrWeekly
	rrMonthlyDay
	rrMonthlyWeekday
	rrYearlyDate
	rrYearlyWeekday
)

type rrEnd int

const (
	rrNever rrEnd = iota
	rrAfter
	rrUntil
)

// rrSpec is a valid rule in canonical form. ordinal is 1..4 or -1 (last); weekdays are ISO
// numbers; skip is "skip a month (or year) that lacks the day" instead of "use its last day".
type rrSpec struct {
	every   int
	kind    rrKind
	days    []int // weekly
	day     int   // monthly day, yearly date
	month   int   // yearly
	ordinal int
	weekday int
	skip    bool
	end     rrEnd
	count   int
	until   int // day number
	except  []int
}

// unsupportedError is a rule this subset does not read (BYWEEKNO, FREQ=HOURLY, BYSETPOS=2 ...)
// or text that is not a rule; expansion then falls back to one flagged occurrence.
type unsupportedError struct{ what string }

func (e *unsupportedError) Error() string { return e.what }

func unsupported(format string, args ...any) error {
	return &unsupportedError{fmt.Sprintf(format, args...)}
}

// make checks a spec as Spec.make does and puts it in canonical form.
func (s rrSpec) make() (*rrSpec, error) {
	if s.every < 1 {
		return nil, unsupported("INTERVAL must be 1 or more")
	}
	if s.every > rrLargest {
		return nil, unsupported("INTERVAL is too large")
	}
	switch s.end {
	case rrAfter:
		if s.count < 1 {
			return nil, unsupported("COUNT must be 1 or more")
		}
		if s.count > rrLargest {
			return nil, unsupported("COUNT is too large")
		}
	case rrUntil:
		if yearOfDay(s.until) > rrLastYear {
			return nil, unsupported("UNTIL is after the year %d", rrLastYear)
		}
	}
	switch s.kind {
	case rrWeekly:
		if len(s.days) == 0 {
			return nil, unsupported("no weekdays")
		}
		days := append([]int(nil), s.days...)
		sort.Ints(days)
		unique := days[:0]
		for i, d := range days {
			if i == 0 || d != days[i-1] {
				unique = append(unique, d)
			}
		}
		s.days = unique
	case rrMonthlyDay:
		if s.day < 1 || s.day > 31 {
			return nil, unsupported("day %d is not a day of the month", s.day)
		}
		if s.day <= 28 {
			s.skip = true
		}
	case rrYearlyDate:
		if s.month < 1 || s.month > 12 {
			return nil, unsupported("month %d does not exist", s.month)
		}
		if s.day < 1 || s.day > daysInMonth(2024, s.month) {
			return nil, unsupported("no such date: month %d day %d", s.month, s.day)
		}
		if !(s.month == 2 && s.day == 29) {
			s.skip = true
		}
	case rrYearlyWeekday:
		if s.month < 1 || s.month > 12 {
			return nil, unsupported("month %d does not exist", s.month)
		}
	}
	s.except = uniqueSorted(s.except)
	return &s, nil
}

func uniqueSorted(days []int) []int {
	out := append([]int(nil), days...)
	sort.Ints(out)
	kept := out[:0]
	for i, d := range out {
		if i == 0 || d != out[i-1] {
			kept = append(kept, d)
		}
	}
	return kept
}

// withExceptions is the same rule with these skipped dates (EXDATE).
func (s *rrSpec) withExceptions(days []int) *rrSpec {
	copy := *s
	copy.except = uniqueSorted(days)
	return &copy
}

// ---- the engine

type rrPeriod struct {
	begin int
	dates []int
}

type rrPeriods struct {
	first  func(from int) int
	at     func(k int) rrPeriod
	before func(k int) int // nil when the rule cannot count the dates before a period
}

func (s *rrSpec) periods(startE int) rrPeriods {
	every := s.every
	sy, sm, _ := civilFromDays(startE)
	startMonth := sy*12 + sm - 1
	startYear := sy
	weekOfStart := weekIndexOf(startE)
	monthPeriod := func(k int) (int, int) {
		index := startMonth + k*every
		return floorDiv(index, 12), ((index%12)+12)%12 + 1
	}
	maxZero := func(v int) int {
		if v < 0 {
			return 0
		}
		return v
	}
	switch s.kind {
	case rrDaily:
		return rrPeriods{
			first:  func(from int) int { return maxZero(ceilDiv(from-startE, every)) },
			before: func(k int) int { return k },
			at: func(k int) rrPeriod {
				day := startE + k*every
				return rrPeriod{day, []int{day}}
			},
		}
	case rrWeekly:
		days := s.days
		inFirstWeek := 0
		for _, d := range days {
			if d >= weekdayOfDay(startE) {
				inFirstWeek++
			}
		}
		return rrPeriods{
			first: func(from int) int { return maxZero(ceilDiv(weekIndexOf(from)-weekOfStart, every)) },
			before: func(k int) int {
				if k == 0 {
					return 0
				}
				return inFirstWeek + (k-1)*len(days)
			},
			at: func(k int) rrPeriod {
				monday := (weekOfStart+k*every)*7 - 3
				dates := make([]int, len(days))
				for i, wd := range days {
					dates[i] = monday + wd - 1
				}
				return rrPeriod{monday, dates}
			},
		}
	case rrMonthlyDay:
		return rrPeriods{
			first: func(from int) int { return maxZero(ceilDiv(monthIndexOfDay(from)-startMonth, every)) },
			at: func(k int) rrPeriod {
				y, m := monthPeriod(k)
				return rrPeriod{daysFromCivil(y, m, 1), dayOrMissing(y, m, s.day, s.skip)}
			},
		}
	case rrMonthlyWeekday:
		return rrPeriods{
			first: func(from int) int { return maxZero(ceilDiv(monthIndexOfDay(from)-startMonth, every)) },
			at: func(k int) rrPeriod {
				y, m := monthPeriod(k)
				return rrPeriod{daysFromCivil(y, m, 1), []int{nthWeekday(s.ordinal, s.weekday, y, m)}}
			},
		}
	case rrYearlyDate:
		return rrPeriods{
			first: func(from int) int { return maxZero(ceilDiv(yearOfDay(from)-startYear, every)) },
			at: func(k int) rrPeriod {
				y := startYear + k*every
				return rrPeriod{daysFromCivil(y, 1, 1), dayOrMissing(y, s.month, s.day, s.skip)}
			},
		}
	default: // rrYearlyWeekday
		return rrPeriods{
			first: func(from int) int { return maxZero(ceilDiv(yearOfDay(from)-startYear, every)) },
			at: func(k int) rrPeriod {
				y := startYear + k*every
				return rrPeriod{daysFromCivil(y, 1, 1), []int{nthWeekday(s.ordinal, s.weekday, y, s.month)}}
			},
		}
	}
}

func dayOrMissing(y, m, day int, skip bool) []int {
	length := daysInMonth(y, m)
	if day <= length {
		return []int{daysFromCivil(y, m, day)}
	}
	if skip {
		return nil
	}
	return []int{daysFromCivil(y, m, length)}
}

func nthWeekday(ordinal, weekday, y, m int) int {
	if ordinal == -1 {
		lastDay := daysFromCivil(y, m, daysInMonth(y, m))
		return lastDay - (((weekdayOfDay(lastDay)-weekday)%7)+7)%7
	}
	firstDay := daysFromCivil(y, m, 1)
	return firstDay + (((weekday-weekdayOfDay(firstDay))%7)+7)%7 + 7*(ordinal-1)
}

// collect returns the day numbers of the rule between from and to (inclusive), counted from
// start, at most limit (clamped to rrMaxResults+1), ascending. Skipped dates are left out but
// count towards COUNT.
func (s *rrSpec) collect(start, from, to, limit int) []int {
	if limit < 0 {
		limit = 0
	}
	if limit > rrMaxResults+1 {
		limit = rrMaxResults + 1
	}
	fromE := from
	if start > fromE {
		fromE = start
	}
	ruleEnd := rrLastEpochDay
	if s.end == rrUntil && s.until < ruleEnd {
		ruleEnd = s.until
	}
	endE := to
	if ruleEnd < endE {
		endE = ruleEnd
	}
	maxCount := -1
	if s.end == rrAfter {
		maxCount = s.count
	}
	skipped := map[int]bool{}
	for _, d := range s.except {
		skipped[d] = true
	}
	if limit == 0 || fromE > endE {
		return nil
	}
	stepper := s.periods(start)
	firstPeriod, seen := 0, 0
	switch {
	case s.end == rrAfter && stepper.before != nil:
		firstPeriod = stepper.first(fromE)
		seen = stepper.before(firstPeriod)
	case s.end == rrAfter:
	default:
		firstPeriod = stepper.first(fromE)
	}
	found := []int{}
	emitted := 0
	for k := firstPeriod; ; k++ {
		period := stepper.at(k)
		if period.begin > endE {
			return found
		}
		for _, day := range period.dates {
			if day < start {
				continue
			}
			if day > endE || (maxCount >= 0 && seen >= maxCount) {
				return found
			}
			if day >= fromE && !skipped[day] {
				found = append(found, day)
				if emitted+1 >= limit {
					return found
				}
				seen++
				emitted++
			} else {
				seen++
			}
		}
	}
}

// between is Recurrence.between: all dates from..to inclusive, the first rrMaxResults at most.
func (s *rrSpec) between(start, from, to int) (dates []int, truncated bool) {
	found := s.collect(start, from, to, rrMaxResults+1)
	if len(found) > rrMaxResults {
		return found[:rrMaxResults], true
	}
	return found, false
}
