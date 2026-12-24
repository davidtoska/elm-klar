package main

import (
	"fmt"
	"sort"
	"time"
)

// Business-hours arithmetic (plan section 3, "SLA rules"). A calendar is a zone, weekly
// opening spans in minutes after local midnight (several per weekday allowed) and a set of
// holiday dates. Everything steps by day segment, never by minute: the seed calls it for
// thousands of tickets. Spans are wall-clock, so a day that changes clock is 23 or 25
// hours long and the arithmetic counts the real time inside the span.

// span is one opening period of a weekday, in minutes after local midnight (0..1440).
type span struct{ Open, Close int }

// Calendar is a loaded business calendar.
type Calendar struct {
	ID       int
	Name     string
	Zone     string
	loc      *time.Location
	Hours    map[int][]span  // weekday 1 (Monday) to 7 (Sunday)
	Holidays map[string]bool // local dates, YYYY-MM-DD
	// The spans already worked out, by date. A calendar belongs to one request, never to two
	// goroutines, and does not change after it is built.
	days map[[3]int][][2]time.Time
}

// newCalendar builds a calendar in memory; it is how the tests and the loader make one.
func newCalendar(id int, name, zone string, hours map[int][]span, holidays []string) (*Calendar, error) {
	loc, err := time.LoadLocation(zone)
	if err != nil {
		return nil, fmt.Errorf("calendar %q: %w", name, err)
	}
	c := &Calendar{ID: id, Name: name, Zone: zone, loc: loc, Hours: hours, Holidays: map[string]bool{}}
	for _, h := range holidays {
		c.Holidays[h] = true
	}
	return c, nil
}

// isoWeekday is Monday 1 to Sunday 7.
func isoWeekday(t time.Time) int {
	if w := int(t.Weekday()); w != 0 {
		return w
	}
	return 7
}

// daySegments returns the opening periods of one local date as instants, in order; a
// holiday has none.
func (c *Calendar) daySegments(y int, m time.Month, d int) [][2]time.Time {
	key := [3]int{y, int(m), d}
	if known, ok := c.days[key]; ok {
		return known
	}
	if c.days == nil {
		c.days = map[[3]int][][2]time.Time{}
	}
	day := time.Date(y, m, d, 0, 0, 0, 0, c.loc)
	if c.Holidays[day.Format("2006-01-02")] {
		c.days[key] = nil
		return nil
	}
	spans := c.Hours[isoWeekday(day)]
	out := make([][2]time.Time, 0, len(spans))
	for _, sp := range spans {
		// time.Date normalises minute 1440 to the next midnight.
		start := time.Date(y, m, d, 0, sp.Open, 0, 0, c.loc)
		end := time.Date(y, m, d, 0, sp.Close, 0, 0, c.loc)
		if end.After(start) {
			out = append(out, [2]time.Time{start, end})
		}
	}
	c.days[key] = out
	return out
}

// maxDays bounds a search for the next open minute (a calendar with no hours at all).
const maxDays = 3660

// addMinutes returns the instant that is `minutes` business minutes after `from`.
func (c *Calendar) addMinutes(from time.Time, minutes int) time.Time {
	if minutes <= 0 {
		return from
	}
	remaining := time.Duration(minutes) * time.Minute
	cur := from
	local := from.In(c.loc)
	y, m, d := local.Date()
	for i := 0; i < maxDays; i++ {
		for _, seg := range c.daySegments(y, m, d+i) {
			if !seg[1].After(cur) {
				continue
			}
			start := seg[0]
			if cur.After(start) {
				start = cur
			}
			if avail := seg[1].Sub(start); remaining <= avail {
				return start.Add(remaining)
			} else {
				remaining -= avail
			}
		}
	}
	return from.Add(time.Duration(minutes) * time.Minute) // no open time anywhere: wall clock
}

// minutesBetween counts the whole business minutes from a to b (0 when b is not after a).
func (c *Calendar) minutesBetween(a, b time.Time) int {
	if !b.After(a) {
		return 0
	}
	var total time.Duration
	local := a.In(c.loc)
	y, m, d := local.Date()
	// The days are counted as dates in UTC: a date there costs no look at the time zone.
	ly, lm, ld := b.In(c.loc).Date()
	last := time.Date(ly, lm, ld, 0, 0, 0, 0, time.UTC)
	for i := 0; i < maxDays; i++ {
		day := time.Date(y, m, d+i, 0, 0, 0, 0, time.UTC)
		if day.After(last) {
			break
		}
		ny, nm, nd := day.Date()
		for _, seg := range c.daySegments(ny, nm, nd) {
			start, end := seg[0], seg[1]
			if a.After(start) {
				start = a
			}
			if b.Before(end) {
				end = b
			}
			if end.After(start) {
				total += end.Sub(start)
			}
		}
	}
	return int(total / time.Minute)
}

// atRiskMargin is the business minutes before a due time at which a clock is at risk.
func atRiskMargin(target int) int {
	return max(15, target/5)
}

// atRiskAt is when a clock that started at `start` becomes at risk: its target plus the
// paused minutes, less the margin, counted in business minutes.
func (c *Calendar) atRiskAt(start time.Time, target, paused int) time.Time {
	return c.addMinutes(start, max(0, target+paused-atRiskMargin(target)))
}

// easterSunday is the Gregorian Easter Sunday of a year (the anonymous algorithm).
func easterSunday(year int) time.Time {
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
	mm := (a + 11*h + 22*l) / 451
	month := (h + l - 7*mm + 114) / 31
	day := (h+l-7*mm+114)%31 + 1
	return time.Date(year, time.Month(month), day, 0, 0, 0, 0, time.UTC)
}

// Holiday is one public holiday of the desk's country.
type Holiday struct {
	Date string `json:"date"`
	Name string `json:"name"`
}

// norwegianHolidays lists the public holidays of a year (the ten of the plan) in date order.
func norwegianHolidays(year int) []Holiday {
	easter := easterSunday(year)
	at := func(days int, name string) Holiday {
		return Holiday{easter.AddDate(0, 0, days).Format("2006-01-02"), name}
	}
	fixed := func(m time.Month, d int, name string) Holiday {
		return Holiday{time.Date(year, m, d, 0, 0, 0, 0, time.UTC).Format("2006-01-02"), name}
	}
	list := []Holiday{
		fixed(time.January, 1, "New Year's Day"),
		at(-3, "Maundy Thursday"),
		at(-2, "Good Friday"),
		at(1, "Easter Monday"),
		fixed(time.May, 1, "Labour Day"),
		fixed(time.May, 17, "Constitution Day"),
		at(39, "Ascension Day"),
		at(50, "Whit Monday"),
		fixed(time.December, 25, "Christmas Day"),
		fixed(time.December, 26, "Boxing Day"),
	}
	sort.SliceStable(list, func(i, j int) bool { return list[i].Date < list[j].Date })
	// Two holidays can share a date (17 May 2027 is also Whit Monday): one row, both names.
	out := list[:0]
	for _, h := range list {
		if n := len(out); n > 0 && out[n-1].Date == h.Date {
			out[n-1].Name += " / " + h.Name
			continue
		}
		out = append(out, h)
	}
	return out
}

// loadCalendar reads one calendar with its hours and holidays.
func loadCalendar(db DB, id int) (*Calendar, error) {
	var name, zone string
	if err := db.QueryRow(`SELECT name, zone FROM calendars WHERE id=?`, id).Scan(&name, &zone); err != nil {
		return nil, err
	}
	hours := map[int][]span{}
	rows, err := db.Query(`SELECT weekday, open_minute, close_minute FROM calendar_hours WHERE calendar_id=? ORDER BY weekday, open_minute`, id)
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var wd int
		var sp span
		if err = rows.Scan(&wd, &sp.Open, &sp.Close); err != nil {
			rows.Close()
			return nil, err
		}
		hours[wd] = append(hours[wd], sp)
	}
	if err = rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()
	var holidays []string
	hrows, err := db.Query(`SELECT date FROM holidays WHERE calendar_id=? ORDER BY date`, id)
	if err != nil {
		return nil, err
	}
	defer hrows.Close()
	for hrows.Next() {
		var d string
		if err = hrows.Scan(&d); err != nil {
			return nil, err
		}
		holidays = append(holidays, d)
	}
	if err = hrows.Err(); err != nil {
		return nil, err
	}
	return newCalendar(id, name, zone, hours, holidays)
}

// calendarJSON is a calendar as GET /api/calendars sends it.
type calendarJSON struct {
	ID       int         `json:"id"`
	Name     string      `json:"name"`
	Zone     string      `json:"zone"`
	Version  int         `json:"version"`
	Hours    []hoursJSON `json:"hours"`
	Holidays []Holiday   `json:"holidays"`
}

type hoursJSON struct {
	Weekday     int `json:"weekday"`
	OpenMinute  int `json:"openMinute"`
	CloseMinute int `json:"closeMinute"`
}

func listCalendars(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT id, name, zone, version FROM calendars ORDER BY id`)
	if err != nil {
		return nil, err
	}
	items := []calendarJSON{}
	for rows.Next() {
		var cal calendarJSON
		if err = rows.Scan(&cal.ID, &cal.Name, &cal.Zone, &cal.Version); err != nil {
			rows.Close()
			return nil, err
		}
		cal.Hours, cal.Holidays = []hoursJSON{}, []Holiday{}
		items = append(items, cal)
	}
	if err = rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()
	for i := range items {
		if err = fillCalendar(c.DB, &items[i]); err != nil {
			return nil, err
		}
	}
	return map[string]any{"items": items}, nil
}

func fillCalendar(db DB, cal *calendarJSON) error {
	hr, err := db.Query(`SELECT weekday, open_minute, close_minute FROM calendar_hours WHERE calendar_id=? ORDER BY weekday, open_minute`, cal.ID)
	if err != nil {
		return err
	}
	for hr.Next() {
		var h hoursJSON
		if err = hr.Scan(&h.Weekday, &h.OpenMinute, &h.CloseMinute); err != nil {
			hr.Close()
			return err
		}
		cal.Hours = append(cal.Hours, h)
	}
	if err = hr.Err(); err != nil {
		hr.Close()
		return err
	}
	hr.Close()
	ho, err := db.Query(`SELECT date, name FROM holidays WHERE calendar_id=? ORDER BY date`, cal.ID)
	if err != nil {
		return err
	}
	defer ho.Close()
	for ho.Next() {
		var h Holiday
		if err = ho.Scan(&h.Date, &h.Name); err != nil {
			return err
		}
		cal.Holidays = append(cal.Holidays, h)
	}
	return ho.Err()
}
