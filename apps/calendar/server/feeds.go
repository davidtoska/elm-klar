package main

// E6: a calendar as an address other programs subscribe to. The owner of a calendar makes an address
// for each program; whoever has the address reads the calendar until the owner takes it away. The token
// is shown once and stored as a hash. A private event is "Private" in every feed, because an address
// is passed on more easily than a password; a feed of kind "busy" says only when.

import (
	"database/sql"
	"fmt"
	"sort"
	"strings"
	"time"
	"unicode/utf8"
)

func init() {
	routes := []route{
		{kindRead, "GET", "/api/calendars/{id}/feeds", "calendar.read", feedsRoute},
		{kindWrite, "POST", "/api/calendars/{id}/feeds", "calendar.write", addFeedRoute},
		{kindWrite, "DELETE", "/api/calendars/{id}/feeds/{feed}", "calendar.write", removeFeedRoute},
		{kindRead, "GET", "/api/feed/{file}", permNone, feedRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

const (
	feedLimit     = 10
	feedNameLimit = 60
	feedDaysBack  = 31
	feedDaysAhead = 366
	feedReadStep  = 3600 // the time of the last reading is written at most once an hour
)

// ownedCalendar is the calendar of the path when the caller owns it: 404 without a role, 403 for others.
func ownedCalendar(c *Ctx) (*calendar, error) {
	cal, role, err := writeTarget(c, c.params["id"])
	if err != nil {
		return nil, err
	}
	if cal == nil || roleRank[role] < 1 || cal.External {
		return nil, newProblem(404, "notFound", c.say("notFound"))
	}
	if role != "owner" {
		return nil, newProblem(403, "ownerOnly", c.say("feedOwnerOnly"))
	}
	return cal, nil
}

// feedItems are the addresses the caller has made for a calendar. A second owner has their own.
func feedItems(c *Ctx, calID string) ([]object, error) {
	rows, err := c.tx.Query("SELECT id,name,detail,created_utc,read_utc FROM calendar_feeds WHERE calendar_id=? AND owner_email=? ORDER BY created_utc,id", calID, c.user.Email)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []object{}
	for rows.Next() {
		var id, name, detail string
		var created, read int64
		if err = rows.Scan(&id, &name, &detail, &created, &read); err != nil {
			return nil, err
		}
		items = append(items, object{"id": id, "name": name, "detail": detail, "createdMs": created * 1000, "readMs": read * 1000})
	}
	return items, rows.Err()
}

func feedsRoute(c *Ctx) (any, error) {
	cal, err := ownedCalendar(c)
	if err != nil {
		return nil, err
	}
	items, err := feedItems(c, cal.ID)
	return object{"items": items}, err
}

func addFeedRoute(c *Ctx) (any, error) {
	var in struct {
		Name   string `json:"name"`
		Detail string `json:"detail"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cal, err := ownedCalendar(c)
	if err != nil {
		return nil, err
	}
	in.Name = strings.TrimSpace(in.Name)
	fields := map[string]string{}
	if in.Name == "" {
		fields["name"] = c.say("fieldRequired")
	} else if utf8.RuneCountInString(in.Name) > feedNameLimit {
		fields["name"] = c.say("fieldTooLong", feedNameLimit)
	}
	if in.Detail != "full" && in.Detail != "busy" {
		fields["detail"] = c.say("fieldInvalid")
	}
	items, err := feedItems(c, cal.ID)
	if err != nil {
		return nil, err
	}
	if len(items) >= feedLimit && len(fields) == 0 {
		fields["name"] = c.say("feedLimit", feedLimit)
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	id, token := newID(), newID()+newID()
	if _, err = c.tx.Exec("INSERT INTO calendar_feeds(id,calendar_id,owner_email,name,detail,token_hash,created_utc) VALUES(?,?,?,?,?,?,?)",
		id, cal.ID, c.user.Email, in.Name, in.Detail, sessionKey(token), c.now().Unix()); err != nil {
		return nil, err
	}
	if err = c.audit("feed.create", "calendar", cal.ID, "Made the feed "+in.Name, object{"changes": []object{{"field": "feed", "from": "", "to": in.Name + " (" + in.Detail + ")"}}}); err != nil {
		return nil, err
	}
	if items, err = feedItems(c, cal.ID); err != nil {
		return nil, err
	}
	c.status = 201
	c.replay = object{"items": items, "path": ""} // the secret is not kept with the stored answers
	return object{"items": items, "path": "api/feed/" + token + ".ics"}, nil
}

func removeFeedRoute(c *Ctx) (any, error) {
	cal, err := ownedCalendar(c)
	if err != nil {
		return nil, err
	}
	var name string
	err = c.tx.QueryRow("SELECT name FROM calendar_feeds WHERE id=? AND calendar_id=? AND owner_email=?", c.params["feed"], cal.ID, c.user.Email).Scan(&name)
	if err == sql.ErrNoRows {
		return nil, newProblem(404, "notFound", c.say("notFound"))
	}
	if err != nil {
		return nil, err
	}
	if _, err = c.tx.Exec("DELETE FROM calendar_feeds WHERE id=?", c.params["feed"]); err != nil {
		return nil, err
	}
	if err = c.audit("feed.remove", "calendar", cal.ID, "Took away the feed "+name, object{"changes": []object{{"field": "feed", "from": name, "to": ""}}}); err != nil {
		return nil, err
	}
	return feedsRoute(c)
}

// feedRoute answers a calendar program, which has no session: the token in the address is the key. It
// opens nothing when its maker no longer owns the calendar or has been deactivated.
func feedRoute(c *Ctx) (any, error) {
	missing := newProblem(404, "notFound", c.say("notFound"))
	token, isFile := strings.CutSuffix(c.params["file"], ".ics")
	if !isFile {
		return nil, missing
	}
	var id, calID, owner, detail, language string
	var read int64
	err := c.tx.QueryRow(`SELECT f.id,f.calendar_id,f.owner_email,f.detail,f.read_utc,COALESCE((SELECT json_extract(u.preferences,'$.locale') FROM user_settings u WHERE u.email=f.owner_email),'')
FROM calendar_feeds f JOIN calendar_acl a ON a.calendar_id=f.calendar_id AND a.scope_type='user' AND a.scope_value=f.owner_email AND a.role='owner'
LEFT JOIN work_employees e ON e.email=f.owner_email WHERE f.token_hash=? AND COALESCE(e.active,1)=1`, sessionKey(token)).Scan(&id, &calID, &owner, &detail, &read, &language)
	if err == sql.ErrNoRows {
		return nil, missing
	}
	if err != nil {
		return nil, err
	}
	if language != "" {
		c.lang = language // the words "Busy" and "Private" are the owner's, whatever the program asks for
	}
	text, err := feedText(c, calID, owner, detail)
	if err != nil {
		return nil, err
	}
	if now := c.now().Unix(); now-read >= feedReadStep {
		if _, err = c.tx.Exec("UPDATE calendar_feeds SET read_utc=? WHERE id=?", now, id); err != nil {
			return nil, err
		}
	}
	c.w.Header().Set("Content-Type", "text/calendar; charset=utf-8")
	c.w.Header().Set("Content-Disposition", `inline; filename="northstar.ics"`)
	return &rawBody{data: []byte(text)}, nil
}

// feedText writes each date as an event of its own, in UTC: the server has already worked out rules,
// exceptions and clock changes, so a program cannot get them wrong. A personal calendar has the
// meetings its owner is invited to and has not declined.
func feedText(c *Ctx, calID, owner, detail string) (string, error) {
	cals, err := readCalendars(c.tx, owner, calID)
	if err != nil {
		return "", err
	}
	cal := cals[calID]
	if cal == nil {
		return "", newProblem(404, "notFound", c.say("notFound"))
	}
	now := c.now()
	today := int(now.Unix() / 86400)
	q := &occurrenceQuery{fromDay: today - feedDaysBack, toDay: today + feedDaysAhead}
	q.lo, q.hi = int64(q.fromDay)*86400, int64(q.toDay+1)*86400
	found, err := queryOccurrences(c.tx, owner, []any{calID}, q)
	if err != nil {
		return "", err
	}
	if calID == owner {
		invited, err := queryOccurrences(c.tx, owner, nil, q)
		if err != nil {
			return "", err
		}
		found = append(found, invited...)
		sort.SliceStable(found, func(i, j int) bool { return found[i].start < found[j].start })
	}
	role := "reader" // so that a private event is masked, the owner's own as well
	if detail == "busy" {
		role = "freeBusyReader"
	}
	out := &icsWriter{}
	out.line("BEGIN:VCALENDAR")
	out.line("VERSION:2.0")
	out.line("PRODID:-//Northstar//Calendar feed//EN")
	out.line("METHOD:PUBLISH")
	out.line("X-WR-CALNAME:" + icsText(cal.Summary))
	out.line("REFRESH-INTERVAL;VALUE=DURATION:PT1H")
	stamp := now.UTC().Format("20060102T150405Z")
	written := 0
	for _, r := range found {
		from := cals[r.calendarID]
		if from == nil || (r.invited && from.External) || r.response == "declined" || !q.touches(r) {
			continue
		}
		if written++; written > maxRows {
			break
		}
		item := viewOccurrence(from, r.record, occurrenceFacts{calendarID: r.calendarID, eventID: r.eventID, startUTC: r.start, endUTC: r.end, allDay: r.allDay, invited: r.invited}, role,
			func(key string) string { return c.say(key) })
		if detail == "busy" && item["transparent"] == true {
			continue // an event that leaves its owner free says nothing to somebody who asks when they are busy
		}
		out.event(r, item, stamp)
	}
	out.line("END:VCALENDAR")
	return out.String(), nil
}

// icsWriter writes RFC 5545 lines: CRLF, folded at 75 octets and never inside a letter.
type icsWriter struct{ strings.Builder }

func (w *icsWriter) line(text string) {
	room := 75
	for len(text) > room {
		cut := room
		for !utf8.RuneStart(text[cut]) {
			cut--
		}
		w.WriteString(text[:cut] + "\r\n ")
		text, room = text[cut:], 74
	}
	w.WriteString(text + "\r\n")
}

// event writes one date. Its UID stays when the date is moved, so a program moves it too.
func (w *icsWriter) event(r occurrenceRecord, item object, stamp string) {
	series, original := r.eventID, r.start
	if id, _ := item["seriesId"].(string); id != "" {
		series = id
		if ms, ok := item["originalStartMs"].(int64); ok {
			original = ms / 1000
		}
	}
	w.line("BEGIN:VEVENT")
	w.line(fmt.Sprintf("UID:%s-%d@northstar", icsText(series), original))
	w.line("DTSTAMP:" + stamp)
	if r.allDay {
		w.line("DTSTART;VALUE=DATE:" + compactDay(int(r.start/86400)))
		w.line("DTEND;VALUE=DATE:" + compactDay(int(r.end/86400)))
	} else {
		w.line("DTSTART:" + time.Unix(r.start, 0).UTC().Format("20060102T150405Z"))
		w.line("DTEND:" + time.Unix(r.end, 0).UTC().Format("20060102T150405Z"))
	}
	w.line("SUMMARY:" + icsText(str(item["title"])))
	if item["masked"] == maskNone {
		if place := str(item["location"]); place != "" {
			w.line("LOCATION:" + icsText(place))
		}
		if text := str(r.record["description"]); text != "" {
			w.line("DESCRIPTION:" + icsText(text))
		}
	} else {
		w.line("CLASS:PRIVATE")
	}
	if item["tentative"] == true {
		w.line("STATUS:TENTATIVE")
	} else {
		w.line("STATUS:CONFIRMED")
	}
	if item["transparent"] == true {
		w.line("TRANSP:TRANSPARENT")
	}
	w.line("END:VEVENT")
}

// icsText escapes a text value, so that nothing written in a title can start a line of its own.
func icsText(text string) string {
	return strings.NewReplacer("\\", "\\\\", ";", "\\;", ",", "\\,", "\r\n", "\\n", "\n", "\\n", "\r", "\\n").Replace(text)
}
