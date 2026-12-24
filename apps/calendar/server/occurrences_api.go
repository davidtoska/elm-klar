package main

// GET api/occurrences and GET api/occurrences/days (N6b): the read model of the calendar
// grid. Dates and a zone come in, occurrences with Unix milliseconds go out, every event
// through viewOccurrence.

import (
	"database/sql"
	"encoding/json"
	"sort"
	"strings"
	"time"
)

const (
	maxRangeDays = 62
	maxRows      = 5000
	// zoneSlack widens the SQL bounds: no zone is more than 14 hours from UTC, Go filters
	// to the exact local range afterwards.
	zoneSlack int64 = 14 * 3600
)

type occurrenceQuery struct {
	fromDay, toDay int
	lo, hi         int64
	calendars      []string
	allCalendars   bool
	holidays       bool
	match          string // only events with this text in the title or the place (the search)
}

func parseOccurrenceQuery(c *Ctx) (*occurrenceQuery, error) {
	values := c.r.URL.Query()
	fields := map[string]string{}
	fromDay, okFrom := dayOfISO(values.Get("from"))
	toDay, okTo := dayOfISO(values.Get("to"))
	if !okFrom {
		fields["from"] = c.say("dateRequired")
	}
	if !okTo {
		fields["to"] = c.say("dateRequired")
	}
	zone := values.Get("zone")
	if zone == "" {
		zone = first(zoneOrEmpty(accountZone(c)), "UTC")
	} else if !knownZone(zone) {
		fields["zone"] = c.say("unknownZone")
	}
	if len(fields) == 0 && toDay < fromDay {
		fields["to"] = c.say("rangeOrder")
	}
	if len(fields) > 0 {
		p := newProblem(422, "validation", c.say("validation"))
		p.Fields = fields
		return nil, p
	}
	if toDay-fromDay+1 > maxRangeDays {
		p := newProblem(422, "rangeTooLarge", c.say("rangeTooLarge", maxRangeDays))
		p.Fields["to"] = p.Message
		return nil, p
	}
	loc := location(zone)
	q := &occurrenceQuery{fromDay: fromDay, toDay: toDay,
		lo: wallInstant(loc, fromDay, 0), hi: wallInstant(loc, toDay+1, 0)}
	for _, id := range strings.Split(values.Get("calendars"), ",") {
		id = strings.TrimSpace(id)
		if id == "primary" {
			id = c.user.Email
		}
		if id != "" {
			q.calendars = append(q.calendars, id)
		}
	}
	q.allCalendars = len(q.calendars) == 0
	q.holidays = values.Get("holidays") == "1"
	return q, nil
}

func decodeCalendar(raw string) (*calendar, error) {
	var cal calendar
	err := json.Unmarshal([]byte(raw), &cal)
	return &cal, err
}

func decodeObject(raw string) (object, error) {
	var ev object
	err := json.Unmarshal([]byte(raw), &ev)
	return ev, err
}

func readCalendars(tx *sql.Tx) (map[string]*calendar, error) {
	rows, err := tx.Query("SELECT record FROM calendars")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	result := map[string]*calendar{}
	for rows.Next() {
		var raw string
		if err = rows.Scan(&raw); err != nil {
			return nil, err
		}
		cal, err := decodeCalendar(raw)
		if err != nil {
			return nil, err
		}
		result[cal.ID] = cal
	}
	return result, rows.Err()
}

type occurrenceRecord struct {
	calendarID, eventID string
	start, end          int64
	allDay              bool
	record              object
	response            string
	invited             bool
}

const occurrenceSelect = `SELECT o.calendar_id,o.event_id,o.start_utc,o.end_utc,o.all_day,e.record,COALESCE(r.response,a.response,'')
FROM occurrences o JOIN events e ON e.calendar_id=o.calendar_id AND e.id=o.event_id
LEFT JOIN event_attendees a ON a.calendar_id=o.calendar_id AND a.event_id=o.event_id AND a.email=?
LEFT JOIN occurrence_responses r ON r.calendar_id=o.calendar_id AND r.event_id=o.event_id AND r.original_start_utc=o.start_utc AND r.email=?
WHERE o.start_utc < ? AND o.end_utc >= ? AND e.status <> 'cancelled' AND `

func queryOccurrences(tx *sql.Tx, email, condition string, args []any, q *occurrenceQuery, invited bool) ([]occurrenceRecord, error) {
	full := append([]any{email, email, q.hi + zoneSlack, q.lo - zoneSlack}, args...)
	if q.match != "" {
		condition += ` AND (fold(e.summary) LIKE ? ESCAPE '\' OR fold(e.location) LIKE ? ESCAPE '\')`
		full = append(full, likePattern(q.match), likePattern(q.match))
	}
	rows, err := tx.Query(occurrenceSelect+condition+" ORDER BY o.start_utc,o.calendar_id,o.event_id LIMIT ?", append(full, maxRows+1)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []occurrenceRecord
	for rows.Next() {
		var r occurrenceRecord
		var raw string
		var allDay int
		if err = rows.Scan(&r.calendarID, &r.eventID, &r.start, &r.end, &allDay, &raw, &r.response); err != nil {
			return nil, err
		}
		r.allDay, r.invited = allDay == 1, invited
		if r.record, err = decodeObject(raw); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (q *occurrenceQuery) touches(r occurrenceRecord) bool {
	if r.allDay {
		return int(r.start/86400) <= q.toDay && int(r.end/86400)-1 >= q.fromDay
	}
	return r.start < q.hi && (r.end > q.lo || (r.end == r.start && r.start >= q.lo))
}

func placeholders(n int) string { return strings.TrimSuffix(strings.Repeat("?,", n), ",") }

// occurrencesFor answers both routes: the masked occurrences inside the range, sorted by
// start, at most maxRows of them.
func occurrencesFor(c *Ctx, q *occurrenceQuery) (items []object, truncated bool, stale []object, err error) {
	me := &user{Email: c.user.Email}
	cals, err := readCalendars(c.tx)
	if err != nil {
		return nil, false, nil, err
	}
	wanted := map[string]bool{}
	if q.allCalendars {
		for id, cal := range cals {
			if roleRank[roleOf(cal, me)] >= 1 && !strings.HasPrefix(id, holidayCalendarPrefix) {
				wanted[id] = true
			}
		}
		wanted[me.Email] = cals[me.Email] != nil
	} else {
		for _, id := range q.calendars {
			if cal := cals[id]; cal != nil && roleRank[roleOf(cal, me)] >= 1 {
				wanted[id] = true
			}
		}
	}
	if q.holidays {
		// The public holidays of the person's country come with any list of calendars.
		country := siteCountryOf(c.tx, me.Email)
		if country == "" {
			country = countryOfZone(first(zoneOrEmpty(accountZone(c)), "Europe/Oslo"))
		}
		if id := holidayCalendarPrefix + strings.ToLower(country); cals[id] != nil {
			wanted[id] = true
		}
	}
	ids := make([]string, 0, len(wanted))
	for id, ok := range wanted {
		if ok {
			ids = append(ids, id)
		}
	}
	sort.Strings(ids)
	var found []occurrenceRecord
	if len(ids) > 0 {
		args := make([]any, len(ids))
		for i, id := range ids {
			args[i] = id
		}
		if found, err = queryOccurrences(c.tx, me.Email, "o.calendar_id IN ("+placeholders(len(ids))+")", args, q, false); err != nil {
			return nil, false, nil, err
		}
	}
	if wanted[me.Email] {
		invited, err := queryOccurrences(c.tx, me.Email, "a.email IS NOT NULL AND o.calendar_id <> ?", []any{me.Email}, q, true)
		if err != nil {
			return nil, false, nil, err
		}
		found = append(found, invited...)
	}
	say := func(key string) string { return c.say(key) }
	seen := map[string]bool{}
	sort.SliceStable(found, func(i, j int) bool { return found[i].start < found[j].start })
	for _, r := range found {
		cal := cals[r.calendarID]
		if cal == nil || !q.touches(r) {
			continue
		}
		key := r.calendarID + "\x00" + r.eventID + "\x00" + time.Unix(r.start, 0).UTC().String()
		if seen[key] {
			continue
		}
		seen[key] = true
		role := roleOf(cal, me)
		if r.invited {
			if cal.External {
				continue
			}
			if roleRank[role] < roleRank["writer"] {
				role = "attendee"
			}
		}
		if len(items) >= maxRows {
			truncated = true
			break
		}
		items = append(items, viewOccurrence(cal, r.record, occurrenceFacts{
			calendarID: r.calendarID, eventID: r.eventID, startUTC: r.start, endUTC: r.end,
			allDay: r.allDay, invited: r.invited, ownResponse: r.response}, role, say))
	}
	stale, err = staleStreams(c.tx, c.lang, me.Email, wanted, cals)
	return items, truncated, stale, err
}

// staleStreams lists the Google mirror calendars in the answer whose last syncs failed.
func staleStreams(tx *sql.Tx, lang, email string, wanted map[string]bool, cals map[string]*calendar) ([]object, error) {
	rows, err := tx.Query("SELECT local_id,last_sync,error FROM google_streams WHERE email=? AND failures>0 ORDER BY local_id", email)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	stale := []object{}
	for rows.Next() {
		var id, failure string
		var last int64
		if err = rows.Scan(&id, &last, &failure); err != nil {
			return nil, err
		}
		if wanted[id] && cals[id] != nil {
			stale = append(stale, object{"calendarId": id, "summary": cals[id].Summary, "lastSyncMs": last * 1000, "failure": legacyText(lang, failure)})
		}
	}
	return stale, rows.Err()
}

func occurrencesRoute(c *Ctx) (any, error) {
	q, err := parseOccurrenceQuery(c)
	if err != nil {
		return nil, err
	}
	items, truncated, stale, err := occurrencesFor(c, q)
	if err != nil {
		return nil, err
	}
	if items == nil {
		items = []object{}
	}
	return object{"items": items, "truncated": truncated, "stale": stale}, nil
}

// occurrenceDaysRoute counts the occurrences per local date of the viewer's zone; a
// multi-day occurrence counts on each date it touches.
func occurrenceDaysRoute(c *Ctx) (any, error) {
	q, err := parseOccurrenceQuery(c)
	if err != nil {
		return nil, err
	}
	zone := c.r.URL.Query().Get("zone")
	if zone == "" {
		zone = first(zoneOrEmpty(accountZone(c)), "UTC")
	}
	loc := location(zone)
	items, truncated, _, err := occurrencesFor(c, q)
	if err != nil {
		return nil, err
	}
	days := map[string]int{}
	for _, item := range items {
		start, end := item["startMs"].(int64)/1000, item["endMs"].(int64)/1000
		var first, last int
		if item["allDay"] == true {
			first, last = int(start/86400), int(end/86400)-1
		} else {
			first, _ = localDay(loc, start)
			last = first
			if end > start {
				last, _ = localDay(loc, end-1)
			}
		}
		for d := first; d <= last; d++ {
			if d >= q.fromDay && d <= q.toDay {
				days[isoOfDay(d)]++
			}
		}
	}
	return object{"days": days, "truncated": truncated}, nil
}
