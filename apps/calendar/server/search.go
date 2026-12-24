package main

// GET api/search?q= (N19a): what the command palette and the search page show, at most ten
// of each group. Events come through occurrencesFor and viewOccurrence, so the inclusion rule
// and the masking (R10) are the calendar's own: a private title is never found by its words,
// because the words are looked for again in the masked row.

import (
	"database/sql/driver"
	"strings"
	"unicode/utf8"

	"modernc.org/sqlite"
)

const (
	searchMinimum = 2
	searchLimit   = 10
	// How far the search looks for an event: a month back and a year ahead.
	searchDaysBack  = 31
	searchDaysAhead = 366
)

func init() {
	// SQLite's lower() and LIKE know only the letters of ASCII: "Østre" would not be found by
	// "østre". fold lowers every letter; the pattern is lowered by likePattern.
	sqlite.MustRegisterDeterministicScalarFunction("fold", 1, func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
		if text, ok := args[0].(string); ok {
			return strings.ToLower(text), nil
		}
		return args[0], nil
	})
	baseRoutes = append(baseRoutes, route{kindRead, "GET", "/api/search", permSignedIn, searchRoute})
}

func searchRoute(c *Ctx) (any, error) {
	q := strings.TrimSpace(c.r.URL.Query().Get("q"))
	if n := utf8.RuneCountInString(q); n < searchMinimum || n > 100 {
		return nil, invalid(c, map[string]string{"q": c.say("searchLength", searchMinimum)})
	}
	answer := object{"events": []object{}, "people": []object{}, "rooms": []object{}}
	if c.user.can("calendar.read") {
		events, err := searchEvents(c, q)
		if err != nil {
			return nil, err
		}
		answer["events"] = events
	}
	if c.user.can("directory.read") {
		people, err := findPeople(c.tx, q, searchLimit)
		if err != nil {
			return nil, err
		}
		answer["people"] = people
	}
	if c.user.can("room.read") {
		rooms, err := searchRooms(c, q)
		if err != nil {
			return nil, err
		}
		answer["rooms"] = rooms
	}
	return answer, nil
}

// searchEvents finds the words in the title or the place. A series is one row, with its next
// occurrence; what is ahead comes first, then the latest of what has been.
func searchEvents(c *Ctx, q string) ([]object, error) {
	zone := first(zoneOrEmpty(accountZone(c)), "UTC")
	today := localToday(c, zone)
	loc := location(zone)
	query := &occurrenceQuery{fromDay: today - searchDaysBack, toDay: today + searchDaysAhead, allCalendars: true, match: q}
	query.lo, query.hi = wallInstant(loc, query.fromDay, 0), wallInstant(loc, query.toDay+1, 0)
	items, _, _, err := occurrencesFor(c, query)
	if err != nil {
		return nil, err
	}
	now, needle := c.now().UnixMilli(), strings.ToLower(q)
	ahead, past := []object{}, []object{}
	seen := map[string]bool{}
	take := func(list []object, item object) []object {
		key := str(item["calendarId"]) + "\x00" + str(item["eventId"])
		if seen[key] || !strings.Contains(strings.ToLower(str(item["title"])+"\n"+str(item["location"])), needle) {
			return list
		}
		seen[key] = true
		return append(list, item)
	}
	for _, item := range items {
		if item["endMs"].(int64) > now {
			ahead = take(ahead, item)
		}
	}
	for i := len(items) - 1; i >= 0; i-- {
		past = take(past, items[i])
	}
	all := append(ahead, past...)
	return all[:min(len(all), searchLimit)], nil
}

func searchRooms(c *Ctx, q string) ([]object, error) {
	rooms, err := loadRooms(c.tx, "", 0, nil)
	if err != nil {
		return nil, err
	}
	needle := strings.ToLower(q)
	found := []object{}
	for _, r := range rooms {
		if len(found) < searchLimit && strings.Contains(strings.ToLower(r.Name+"\n"+r.Site), needle) {
			found = append(found, r.view())
		}
	}
	return found, nil
}
