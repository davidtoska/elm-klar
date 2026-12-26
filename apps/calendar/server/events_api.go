package main

// GET api/events and GET api/events/export.csv (N8b): the list of every occurrence the
// person may read, in the list contract of COMMON 1.12. The rows are the occurrences of
// occurrencesFor, so the inclusion rule and the masking (R10) are the calendar's own; the
// search, the filters, the sort and the page are applied to the masked rows, so a private
// title can never be found by searching for it.

import (
	"encoding/csv"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"time"
)

func init() {
	routes := []route{
		{kindRead, "GET", "/api/events", "calendar.read", eventsRoute},
		{kindRead, "GET", "/api/events/export.csv", "export.csv", eventsCSVRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

// eventSorts are the sort keys the list accepts.
var eventSorts = []string{"start", "title", "calendar", "organizer"}

var eventPeriods = []string{"upcoming", "today", "week", "month", "past"}

var eventReplies = []string{"accepted", "tentative", "declined", "needsAction"}

type eventList struct {
	occ       *occurrenceQuery
	zone      string
	page      int
	pageSize  int
	sortKey   string
	desc      bool
	search    string
	replies   []string
	hasRoom   string // "", "yes", "no", "needed" (see needingRoom)
	repeats   string
	conflict  string
	organizer string
}

// parseEventList reads and validates the whole query; every bad parameter is named in the
// 422 `fields`.
func parseEventList(c *Ctx) (*eventList, error) {
	bad := newProblem(422, "validation", c.say("validation"))
	query, err := url.ParseQuery(c.r.URL.RawQuery)
	if err != nil {
		bad.Fields["query"] = c.say("listSyntax")
		return nil, bad
	}
	l := &eventList{sortKey: "start", search: strings.TrimSpace(query.Get("q"))}
	whole := func(name string, fallback, min, max int, key string) int {
		raw := query.Get(name)
		if raw == "" {
			return fallback
		}
		n, err := strconv.Atoi(raw)
		if err != nil || n < min || n > max {
			arg := min
			if key == "listPageSize" {
				arg = max
			}
			bad.Fields[name] = c.say(key, arg)
			return fallback
		}
		return n
	}
	l.page = whole("page", 1, 1, 1<<30, "listNumber")
	l.pageSize = whole("pageSize", 25, 1, 200, "listPageSize")
	if v := query.Get("sort"); v != "" {
		if oneOf(v, eventSorts) {
			l.sortKey = v
		} else {
			bad.Fields["sort"] = c.say("listSort")
		}
	}
	switch strings.ToLower(query.Get("dir")) {
	case "", "asc":
	case "desc":
		l.desc = true
	default:
		bad.Fields["dir"] = c.say("listDir")
	}
	choice := func(name string, allowed []string) string {
		v := query.Get(name)
		if v != "" && !oneOf(v, allowed) {
			bad.Fields[name] = c.say("listFilter")
			return ""
		}
		return v
	}
	l.hasRoom = choice("hasRoom", []string{"yes", "no", "needed"})
	l.repeats = choice("repeats", []string{"yes", "no"})
	l.conflict = choice("conflict", []string{"yes", "no"})
	period := choice("period", eventPeriods)
	for _, v := range strings.Split(query.Get("response"), ",") {
		if v == "" {
			continue
		}
		if !oneOf(v, eventReplies) {
			bad.Fields["response"] = c.say("listFilter")
			break
		}
		l.replies = append(l.replies, v)
	}
	l.organizer = strings.ToLower(strings.TrimSpace(query.Get("organizer")))
	if l.organizer == "me" {
		l.organizer = strings.ToLower(c.user.Email)
	}
	zone := query.Get("zone")
	if zone == "" {
		zone = first(zoneOrEmpty(accountZone(c)), "UTC")
	} else if !knownZone(zone) {
		bad.Fields["zone"] = c.say("unknownZone")
	}
	l.zone = zone
	if len(bad.Fields) > 0 {
		return nil, bad
	}
	if query.Get("from") != "" || query.Get("to") != "" {
		if l.occ, err = parseOccurrenceQuery(c); err != nil {
			return nil, err
		}
	} else {
		if l.occ, err = periodQuery(c, zone, period); err != nil {
			return nil, err
		}
	}
	for _, id := range strings.Split(query.Get("calendar"), ",") {
		id = strings.TrimSpace(id)
		if id == "primary" {
			id = c.user.Email
		}
		if id != "" {
			l.occ.calendars = append(l.occ.calendars, id)
		}
	}
	l.occ.allCalendars = len(l.occ.calendars) == 0
	return l, nil
}

// periodQuery is the range of a named period in the caller's zone and week.
func periodQuery(c *Ctx, zone, period string) (*occurrenceQuery, error) {
	settings, _, err := loadSettings(c)
	if err != nil {
		return nil, err
	}
	fromDay, toDay := eventPeriodDays(period, localToday(c, zone), settings.WeekStart)
	loc := location(zone)
	return &occurrenceQuery{fromDay: fromDay, toDay: toDay, lo: wallInstant(loc, fromDay, 0), hi: wallInstant(loc, toDay+1, 0)}, nil
}

func localToday(c *Ctx, zone string) int {
	day, _ := localDay(location(zone), c.now().Unix())
	return day
}

// eventPeriodDays is the first and the last local day of a named period. The default,
// "upcoming", is today and the 61 days after it (the most the occurrences read takes).
func eventPeriodDays(period string, today, weekStart int) (int, int) {
	switch period {
	case "today":
		return today, today
	case "week":
		weekday := ((today % 7) + 7 + 4) % 7 // 0 is Sunday; day 0 is a Thursday
		start := today - ((weekday-weekStart)%7+7)%7
		return start, start + 6
	case "month":
		y, m, _ := civilFromDays(today)
		return daysFromCivil(y, m, 1), daysFromCivil(y, m, daysInMonth(y, m))
	case "past":
		return today - 30, today - 1
	}
	return today, today + maxRangeDays - 1
}

// eventRows are the masked, filtered and sorted rows of a query, all of them.
func eventRows(c *Ctx, l *eventList) (rows []object, truncated bool, err error) {
	items, truncated, _, err := occurrencesFor(c, l.occ)
	if err != nil {
		return nil, false, err
	}
	cals, err := readCalendars(c.tx, c.user.Email, l.occ.calendars...)
	if err != nil {
		return nil, false, err
	}
	conflicts, err := conflictKeys(c, l.occ)
	if err != nil {
		return nil, false, err
	}
	needed := map[string]bool{}
	if l.hasRoom == "needed" {
		meetings, err := needingRoom(c, l.zone, location(l.zone))
		if err != nil {
			return nil, false, err
		}
		for _, item := range meetings {
			needed[occurrenceKey(item)] = true
		}
	}
	needle := strings.ToLower(l.search)
	for _, item := range items {
		if cal := cals[str(item["calendarId"])]; cal != nil {
			item["calendar"] = cal.Summary
		} else {
			item["calendar"] = ""
		}
		_, inConflict := conflicts[occurrenceKey(item)]
		item["conflict"] = inConflict
		if needle != "" && !strings.Contains(strings.ToLower(str(item["title"])+"\n"+str(item["location"])), needle) {
			continue
		}
		if len(l.replies) > 0 && !oneOf(first(str(item["response"]), "needsAction"), l.replies) {
			continue
		}
		if l.hasRoom == "needed" && !needed[occurrenceKey(item)] {
			continue
		}
		if l.hasRoom != "needed" && !yesNo(l.hasRoom, item["hasRoom"] == true) || !yesNo(l.repeats, item["recurring"] == true) || !yesNo(l.conflict, inConflict) {
			continue
		}
		if l.organizer != "" && str(item["organizer"]) != l.organizer {
			continue
		}
		rows = append(rows, item)
	}
	less := func(a, b object) int {
		switch l.sortKey {
		case "title", "calendar", "organizer":
			key := l.sortKey
			if key == "organizer" {
				key = "organizerName" // the list shows the name
			}
			if x, y := strings.ToLower(str(a[key])), strings.ToLower(str(b[key])); x != y {
				if x < y {
					return -1
				}
				return 1
			}
		}
		if x, y := a["startMs"].(int64), b["startMs"].(int64); x != y {
			if x < y {
				return -1
			}
			return 1
		}
		return strings.Compare(str(a["calendarId"])+"\x00"+str(a["eventId"]), str(b["calendarId"])+"\x00"+str(b["eventId"]))
	}
	sort.SliceStable(rows, func(i, j int) bool {
		if l.desc {
			return less(rows[i], rows[j]) > 0
		}
		return less(rows[i], rows[j]) < 0
	})
	return rows, truncated, nil
}

func yesNo(want string, is bool) bool {
	return want == "" || (want == "yes") == is
}

func occurrenceKey(item object) string {
	return str(item["calendarId"]) + "\x00" + str(item["eventId"]) + "\x00" + strconv.FormatInt(item["startMs"].(int64)/1000, 10)
}

// conflictKeys marks the occurrences of the user that overlap another busy occurrence of
// the user (plan section 6: a conflict is two busy occurrences of the user that overlap).
// All-day blocks never conflict.
func conflictKeys(c *Ctx, q *occurrenceQuery) (map[string]bool, error) {
	blocks, err := busyOf(c.tx, []string{c.user.Email}, q.lo-zoneSlack, q.hi+zoneSlack)
	if err != nil {
		return nil, err
	}
	timed := blocks[:0:0]
	for _, b := range blocks {
		if !b.AllDay {
			timed = append(timed, b)
		}
	}
	sort.SliceStable(timed, func(i, j int) bool { return timed[i].StartUTC < timed[j].StartUTC })
	keys := map[string]bool{}
	key := func(b busyBlock) string {
		return b.CalendarID + "\x00" + b.EventID + "\x00" + strconv.FormatInt(b.StartUTC, 10)
	}
	for i, a := range timed {
		for _, b := range timed[i+1:] {
			if b.StartUTC >= a.EndUTC {
				break
			}
			if key(a) != key(b) {
				keys[key(a)], keys[key(b)] = true, true
			}
		}
	}
	return keys, nil
}

func eventsRoute(c *Ctx) (any, error) {
	l, err := parseEventList(c)
	if err != nil {
		return nil, err
	}
	rows, truncated, err := eventRows(c, l)
	if err != nil {
		return nil, err
	}
	from := (l.page - 1) * l.pageSize
	if from > len(rows) {
		from = len(rows)
	}
	to := from + l.pageSize
	if to > len(rows) {
		to = len(rows)
	}
	items := make([]any, 0, to-from)
	for _, row := range rows[from:to] {
		items = append(items, row)
	}
	return object{"items": items, "total": len(rows), "page": l.page, "pageSize": l.pageSize, "truncated": truncated}, nil
}

// rawBody is a handler's answer that is not JSON: the handler has set the headers.
type rawBody struct{ data []byte }

// csvGuard stops a spreadsheet from running a cell as a formula (COMMON 1.10).
func csvGuard(text string) string {
	if text != "" && strings.ContainsRune("=+-@\t\r", rune(text[0])) {
		return "'" + text
	}
	return text
}

func eventsCSVRoute(c *Ctx) (any, error) {
	l, err := parseEventList(c)
	if err != nil {
		return nil, err
	}
	rows, _, err := eventRows(c, l)
	if err != nil {
		return nil, err
	}
	loc := location(l.zone)
	yes := func(is bool) string {
		if is {
			return c.say("csvYes")
		}
		return c.say("csvNo")
	}
	var out strings.Builder
	out.WriteString("\xef\xbb\xbf")
	w := csv.NewWriter(&out)
	_ = w.Write([]string{c.say("csvStart"), c.say("csvEnd"), c.say("csvTitle"), c.say("csvCalendar"), c.say("csvOrganizer"),
		c.say("csvRoom"), c.say("csvAttendees"), c.say("csvReply"), c.say("csvRepeats")})
	for _, row := range rows {
		start, end := time.UnixMilli(row["startMs"].(int64)).In(loc), time.UnixMilli(row["endMs"].(int64)).In(loc)
		from, to := start.Format("2006-01-02 15:04"), end.Format("2006-01-02 15:04")
		if row["allDay"] == true {
			from, to = str(row["from"]), str(row["to"])
		}
		_ = w.Write([]string{from, to, csvGuard(str(row["title"])), csvGuard(str(row["calendar"])), csvGuard(str(row["organizerName"])),
			yes(row["hasRoom"] == true), strconv.Itoa(row["attendeeCount"].(int)), csvGuard(c.word(replyWords, str(row["response"]))), yes(row["recurring"] == true)})
	}
	w.Flush()
	c.w.Header().Set("Content-Type", "text/csv; charset=utf-8")
	c.w.Header().Set("Content-Disposition", `attachment; filename="events.csv"`)
	return &rawBody{data: []byte(out.String())}, nil
}
