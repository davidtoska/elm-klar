package main

// Reading an RRULE: a Go port of Klar.Recurrence.RRule.fromTextFrom. The rule and the engine
// are in rrule.go.

import (
	"sort"
	"strconv"
	"strings"
)

// ---- reading an RRULE (Klar.Recurrence.RRule.fromTextFrom)

var rrWeekdayCodes = map[string]int{"MO": 1, "TU": 2, "WE": 3, "TH": 4, "FR": 5, "SA": 6, "SU": 7}
var rrWeekdayNames = []string{"", "MO", "TU", "WE", "TH", "FR", "SA", "SU"}

// parseRRule reads the value of an RRULE of a series that starts on day `start`. A rule it
// does not read is an *unsupportedError and nothing is guessed.
func parseRRule(start int, text string) (*rrSpec, error) {
	return rrFromText(rrWithStart(start, text))
}

func rrGivenParts(text string) []string {
	body := strings.TrimSpace(text)
	if len(body) >= 6 && strings.EqualFold(body[:6], "RRULE:") {
		body = body[6:]
	}
	var parts []string
	for _, part := range strings.Split(body, ";") {
		if part = strings.TrimSpace(part); part != "" {
			parts = append(parts, part)
		}
	}
	return parts
}

func rrKey(part string) string {
	return strings.ToUpper(strings.TrimSpace(strings.SplitN(part, "=", 2)[0]))
}

// rrWithStart fills in what RFC 5545 takes from DTSTART when a rule leaves it out: the weekday
// of a weekly rule, the day of the month of a monthly rule, and month and day of a yearly rule.
func rrWithStart(start int, text string) string {
	given := rrGivenParts(text)
	has := func(name string) bool {
		for _, part := range given {
			if rrKey(part) == name {
				return true
			}
		}
		return false
	}
	freq := ""
	for _, part := range given {
		if rrKey(part) == "FREQ" {
			freq = strings.ToUpper(strings.TrimSpace(strings.Join(strings.SplitN(part, "=", 2)[1:], "=")))
		}
	}
	_, m, d := civilFromDays(start)
	day := "BYMONTHDAY=" + strconv.Itoa(d)
	hasDay := has("BYDAY") || has("BYMONTHDAY")
	var extra []string
	switch freq {
	case "WEEKLY":
		if !has("BYDAY") {
			extra = []string{"BYDAY=" + rrWeekdayNames[weekdayOfDay(start)]}
		}
	case "MONTHLY":
		if !hasDay {
			extra = []string{day}
		}
	case "YEARLY":
		if !hasDay {
			if has("BYMONTH") {
				extra = []string{day}
			} else {
				extra = []string{"BYMONTH=" + strconv.Itoa(m), day}
			}
		}
	}
	if len(extra) == 0 || strings.Contains(strings.TrimSpace(text), "\n") || has("BYSETPOS") {
		return text
	}
	return strings.Join(append(given, extra...), ";")
}

func rrFromText(text string) (*rrSpec, error) {
	value, err := rrOneLine(text)
	if err != nil {
		return nil, err
	}
	found := map[string]string{}
	for _, part := range strings.Split(value, ";") {
		part = strings.TrimSpace(part)
		if part == "" {
			continue
		}
		pair := strings.Split(part, "=")
		if len(pair) != 2 {
			return nil, unsupported("cannot read %q", part)
		}
		key, content := strings.ToUpper(strings.TrimSpace(pair[0])), strings.TrimSpace(pair[1])
		if key == "" || content == "" {
			return nil, unsupported("cannot read %q", part)
		}
		switch key {
		case "FREQ", "INTERVAL", "COUNT", "UNTIL", "BYDAY", "BYMONTHDAY", "BYMONTH", "BYSETPOS", "WKST":
		default:
			return nil, unsupported("not supported in a recurrence rule: %s", key)
		}
		if _, dup := found[key]; dup {
			return nil, unsupported("%s is given twice", key)
		}
		found[key] = content
	}
	return rrBuild(found)
}

func rrOneLine(text string) (string, error) {
	var lines []string
	for _, line := range strings.Split(strings.ReplaceAll(text, "\r", ""), "\n") {
		if line = strings.TrimSpace(line); line != "" {
			lines = append(lines, line)
		}
	}
	switch len(lines) {
	case 0:
		return "", unsupported("the rule is empty")
	case 1:
	default:
		return "", unsupported("several lines")
	}
	value := lines[0]
	if len(value) >= 6 && strings.EqualFold(value[:6], "RRULE:") {
		value = strings.TrimSpace(value[6:])
	}
	upper := strings.ToUpper(value)
	for _, name := range []string{"DTSTART", "DTEND", "EXDATE", "RDATE", "EXRULE"} {
		if strings.HasPrefix(upper, name) {
			return "", unsupported("not supported in a recurrence rule: %s", name)
		}
	}
	if value == "" {
		return "", unsupported("the rule is empty")
	}
	return value, nil
}

// rrDigits reads a whole number written with digits only; a number of more than 12 digits is
// read as one that is certainly too large.
func rrDigits(raw string) (int, bool) {
	if raw == "" {
		return 0, false
	}
	for _, c := range raw {
		if c < '0' || c > '9' {
			return 0, false
		}
	}
	trimmed := strings.TrimLeft(raw, "0")
	if len(trimmed) > 12 {
		return 999999999999, true
	}
	if trimmed == "" {
		return 0, true
	}
	n, err := strconv.Atoi(trimmed)
	return n, err == nil
}

func rrSigned(raw string) (int, bool) {
	if strings.HasPrefix(raw, "-") {
		n, ok := rrDigits(raw[1:])
		return -n, ok
	}
	if strings.HasPrefix(raw, "+") {
		return rrDigits(raw[1:])
	}
	return rrDigits(raw)
}

func rrBuild(found map[string]string) (*rrSpec, error) {
	freq := strings.ToUpper(found["FREQ"])
	switch freq {
	case "":
		return nil, unsupported("FREQ is missing")
	case "DAILY", "WEEKLY", "MONTHLY", "YEARLY":
	case "SECONDLY", "MINUTELY", "HOURLY":
		return nil, unsupported("not supported in a recurrence rule: FREQ=%s", freq)
	default:
		return nil, unsupported("cannot read FREQ=%s", found["FREQ"])
	}
	every := 1
	if raw, ok := found["INTERVAL"]; ok {
		n, ok := rrDigits(raw)
		if !ok {
			return nil, unsupported("cannot read INTERVAL=%s", raw)
		}
		every = n
	}
	spec := rrSpec{every: every}
	countRaw, hasCount := found["COUNT"]
	untilRaw, hasUntil := found["UNTIL"]
	switch {
	case hasCount && hasUntil:
		return nil, unsupported("COUNT and UNTIL cannot be used together")
	case hasCount:
		n, ok := rrDigits(countRaw)
		if !ok {
			return nil, unsupported("cannot read COUNT=%s", countRaw)
		}
		spec.end, spec.count = rrAfter, n
	case hasUntil:
		day, err := rrUntilDay(untilRaw)
		if err != nil {
			return nil, err
		}
		spec.end, spec.until = rrUntil, day
	}
	if err := rrPattern(&spec, freq, found); err != nil {
		return nil, err
	}
	return spec.make()
}

func rrUntilDay(raw string) (int, error) {
	if len(raw) > 8 && strings.Trim(raw, "0123456789TZtz") == "" {
		return 0, unsupported("UNTIL=%s has a time; give the last day as a date", raw)
	}
	if len(raw) == 8 && strings.Trim(raw, "0123456789") == "" {
		y, _ := strconv.Atoi(raw[:4])
		m, _ := strconv.Atoi(raw[4:6])
		d, _ := strconv.Atoi(raw[6:])
		if m >= 1 && m <= 12 && d >= 1 && d <= daysInMonth(y, m) {
			return daysFromCivil(y, m, d), nil
		}
	}
	return 0, unsupported("cannot read UNTIL=%s", raw)
}

func rrPattern(spec *rrSpec, freq string, found map[string]string) error {
	byDay, hasByDay := found["BYDAY"]
	byMonthDay, hasByMonthDay := found["BYMONTHDAY"]
	byMonth, hasByMonth := found["BYMONTH"]
	bySetPos, hasBySetPos := found["BYSETPOS"]
	if wkst, ok := found["WKST"]; ok {
		day := strings.ToUpper(wkst)
		if _, known := rrWeekdayCodes[day]; !known {
			return unsupported("cannot read WKST=%s", wkst)
		}
		if day != "MO" && freq == "WEEKLY" && spec.every > 1 {
			return unsupported("WKST=%s with an interval above 1", day)
		}
	}
	noParts := func(context string, names ...string) error {
		for _, name := range names {
			if _, ok := found[name]; ok {
				return unsupported("%s with %s is not supported", name, context)
			}
		}
		return nil
	}
	switch freq {
	case "DAILY":
		if err := noParts("FREQ=DAILY", "BYMONTHDAY", "BYMONTH", "BYSETPOS"); err != nil {
			return err
		}
		if !hasByDay {
			spec.kind = rrDaily
			return nil
		}
		if spec.every > 1 {
			return unsupported("BYDAY with FREQ=DAILY and an interval above 1")
		}
		return rrReadWeekly(spec, "FREQ=DAILY", byDay)
	case "WEEKLY":
		if err := noParts("FREQ=WEEKLY", "BYMONTHDAY", "BYMONTH", "BYSETPOS"); err != nil {
			return err
		}
		if !hasByDay {
			return unsupported("BYDAY is missing")
		}
		return rrReadWeekly(spec, "FREQ=WEEKLY", byDay)
	case "MONTHLY":
		if err := noParts("FREQ=MONTHLY", "BYMONTH"); err != nil {
			return err
		}
		switch {
		case hasByDay && hasByMonthDay:
			return unsupported("BYMONTHDAY with BYDAY")
		case !hasByDay && !hasByMonthDay:
			return unsupported("BYMONTHDAY or BYDAY is missing")
		case hasByDay:
			ordinal, weekday, err := rrNthWeekday(hasBySetPos, bySetPos, byDay)
			spec.kind, spec.ordinal, spec.weekday = rrMonthlyWeekday, ordinal, weekday
			return err
		}
		day, skip, err := rrMonthDay(hasBySetPos, bySetPos, byMonthDay)
		spec.kind, spec.day, spec.skip = rrMonthlyDay, day, skip
		return err
	default: // YEARLY
		if !hasByMonth {
			return unsupported("BYMONTH is missing")
		}
		month, ok := rrSigned(byMonth)
		if !ok {
			return unsupported("cannot read BYMONTH=%s", byMonth)
		}
		if month < 1 || month > 12 {
			return unsupported("month %d does not exist", month)
		}
		switch {
		case hasByDay && hasByMonthDay:
			return unsupported("BYMONTHDAY with BYDAY")
		case !hasByDay && !hasByMonthDay:
			return unsupported("BYMONTHDAY or BYDAY is missing")
		case hasByDay:
			ordinal, weekday, err := rrNthWeekday(hasBySetPos, bySetPos, byDay)
			spec.kind, spec.ordinal, spec.weekday, spec.month = rrYearlyWeekday, ordinal, weekday, month
			return err
		}
		day, skip, err := rrMonthDay(hasBySetPos, bySetPos, byMonthDay)
		if err != nil {
			return err
		}
		spec.kind = rrYearlyDate
		spec.month, spec.day, spec.skip = month, day, skip
		if !skip { // the last day of the month, as a yearly date
			if month == 2 {
				spec.day = 29
			} else {
				spec.day = day
				if length := daysInMonth(2001, month); day > length {
					spec.day = length
				}
				spec.skip = true
			}
		}
		return nil
	}
}

func rrReadWeekly(spec *rrSpec, context, byDay string) error {
	tokens, err := rrDayTokens(byDay)
	if err != nil {
		return err
	}
	spec.kind = rrWeekly
	spec.days = nil
	for _, t := range tokens {
		if t.ordinal != 0 {
			return unsupported("BYDAY=%s with %s", t.text, context)
		}
		spec.days = append(spec.days, t.weekday)
	}
	return nil
}

type rrDayToken struct {
	ordinal int // 0 none, 1..4, -1
	weekday int
	text    string
}

func rrDayTokens(raw string) ([]rrDayToken, error) {
	var out []rrDayToken
	for _, token := range strings.Split(raw, ",") {
		token = strings.TrimSpace(token)
		upper := strings.ToUpper(token)
		if len(upper) < 2 {
			return nil, unsupported("cannot read BYDAY=%s", token)
		}
		weekday, ok := rrWeekdayCodes[upper[len(upper)-2:]]
		if !ok {
			return nil, unsupported("cannot read BYDAY=%s", token)
		}
		prefix := upper[:len(upper)-2]
		t := rrDayToken{weekday: weekday, text: upper}
		if prefix != "" {
			n, ok := rrSigned(prefix)
			switch {
			case !ok || n == 0 || n > 53 || n < -53:
				return nil, unsupported("cannot read BYDAY=%s", token)
			case n == -1 || (n >= 1 && n <= 4):
				t.ordinal = n
			default:
				return nil, unsupported("BYDAY=%s: only the first to the fourth and the last weekday", upper)
			}
		}
		out = append(out, t)
	}
	return out, nil
}

func rrNthWeekday(hasPos bool, pos, raw string) (ordinal, weekday int, err error) {
	if hasPos {
		return 0, 0, unsupported("BYSETPOS=%s with BYDAY", pos)
	}
	tokens, err := rrDayTokens(raw)
	if err != nil {
		return 0, 0, err
	}
	if len(tokens) != 1 {
		return 0, 0, unsupported("BYDAY: several weekdays in a monthly or yearly rule")
	}
	if tokens[0].ordinal == 0 {
		return 0, 0, unsupported("BYDAY=%s without a number in a monthly or yearly rule", tokens[0].text)
	}
	return tokens[0].ordinal, tokens[0].weekday, nil
}

// rrMonthDay reads BYMONTHDAY: the day and whether a month without it is skipped.
func rrMonthDay(hasPos bool, pos, raw string) (day int, skip bool, err error) {
	var numbers []int
	tokens := strings.Split(raw, ",")
	for _, token := range tokens {
		n, ok := rrSigned(strings.TrimSpace(token))
		if !ok {
			return 0, false, unsupported("cannot read BYMONTHDAY=%s", raw)
		}
		numbers = append(numbers, n)
	}
	if !hasPos {
		if len(numbers) != 1 {
			return 0, false, unsupported("BYMONTHDAY: several days of the month")
		}
		switch n := numbers[0]; {
		case n == -1:
			return 31, false, nil
		case n < 0:
			return 0, false, unsupported("BYMONTHDAY=%d is not supported", n)
		case n < 1 || n > 31:
			return 0, false, unsupported("day %d is not a day of the month", n)
		default:
			return n, true, nil
		}
	}
	sort.Ints(numbers)
	last := numbers[len(numbers)-1]
	if strings.TrimSpace(pos) != "-1" {
		return 0, false, unsupported("BYSETPOS=%s is not supported", pos)
	}
	if last >= 29 && last <= 31 && len(numbers) == last-27 {
		for i, n := range numbers {
			if n != 28+i {
				return 0, false, unsupported("BYMONTHDAY=%s with BYSETPOS=-1 must run from 28", raw)
			}
		}
		return last, false, nil
	}
	return 0, false, unsupported("BYMONTHDAY=%s with BYSETPOS=-1 must run from 28", raw)
}
