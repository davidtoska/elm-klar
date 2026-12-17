package main

// POST api/events, PATCH api/events/<cal>/<id> (scope all), DELETE api/events/<cal>/<id> and
// GET api/events/<cal>/<id>/edit (N9): the event editor's API. The body is the editor's
// shape (wall clock plus zone, guests with groups), never Google's; the stored record stays
// Google-shaped so the legacy routes keep reading it. Rules R1, R5, R6, R7 and R11 of the
// plan's section 6 run inside the write transaction.

import (
	"net/mail"
	"strconv"
	"strings"
	"time"
)

func init() {
	routes := []route{
		{kindWrite, "POST", "/api/events", "calendar.write", createEventRoute},
		{kindWrite, "PATCH", "/api/events/{cal}/{id}", "calendar.write", patchEventRoute},
		{kindWrite, "DELETE", "/api/events/{cal}/{id}", "calendar.write", deleteEventRoute},
		{kindRead, "GET", "/api/events/{cal}/{id}/edit", "calendar.read", editEventRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

// Limits of section 3.
const (
	titleLimit     = 300
	guestLimit     = 500
	countLimit     = 730
	shortestMinute = 5
	longestDays    = 31
)

type guestInput struct {
	Email    string `json:"email,omitempty"`
	Group    string `json:"group,omitempty"`
	Optional bool   `json:"optional,omitempty"`
}

// eventInput is the body of POST and PATCH. start/end are wall clock ("2027-03-10T10:00")
// in zone; from/to are inclusive dates of an all-day event.
type eventInput struct {
	CalendarID      string       `json:"calendarId"`
	Title           string       `json:"title"`
	EventType       string       `json:"eventType"`
	AllDay          bool         `json:"allDay"`
	Start           string       `json:"start"`
	End             string       `json:"end"`
	From            string       `json:"from"`
	To              string       `json:"to"`
	Zone            string       `json:"zone"`
	Rrule           string       `json:"rrule"`
	Guests          []guestInput `json:"guests"`
	Rooms           []string     `json:"rooms"`
	SkipRoomOn      []string     `json:"skipRoomOn"`
	Location        string       `json:"location"`
	Visibility      string       `json:"visibility"`
	ReminderMinutes *int         `json:"reminderMinutes"`
	Description     string       `json:"description"`
	Version         *int         `json:"version"`
	Scope           string       `json:"scope"`
	OriginalStartMs int64        `json:"originalStartMs"`
	UndoOf          string       `json:"undoOf"`
}

// writeTarget is the calendar of a write and the caller's role in it.
func writeTarget(c *Ctx, calID string) (*calendar, string, error) {
	if calID == "" || calID == "primary" {
		calID = c.user.Email
	}
	cals, err := readCalendars(c.tx)
	if err != nil {
		return nil, "", err
	}
	cal := cals[calID]
	if cal == nil {
		return nil, "", nil
	}
	return cal, roleOf(cal, &user{Email: c.user.Email}), nil
}

func fieldProblem(c *Ctx, fields map[string]string) *Problem {
	p := newProblem(422, "validation", c.say("validation"))
	for k, v := range fields {
		p.Fields[k] = v
	}
	return p
}

// shapeInput checks R1 and turns the body into the stored record's time and rule fields.
// It answers the field errors by the body's keys (the form's serverKeys).
func shapeInput(c *Ctx, in *eventInput, fallbackZone string) (start, end object, startUTC, endUTC int64, fields map[string]string) {
	fields = map[string]string{}
	in.Title = strings.TrimSpace(in.Title)
	if in.Title == "" {
		fields["title"] = c.say("fieldRequired")
	} else if len([]rune(in.Title)) > titleLimit {
		fields["title"] = c.say("fieldTooLong", titleLimit)
	}
	in.EventType = first(in.EventType, "default")
	if in.EventType != "default" && in.EventType != "outOfOffice" && in.EventType != "focus" {
		fields["eventType"] = c.say("fieldInvalid")
	}
	in.Visibility = first(in.Visibility, "default")
	if in.Visibility != "default" && in.Visibility != "public" && in.Visibility != "private" {
		fields["visibility"] = c.say("fieldInvalid")
	}
	if in.ReminderMinutes != nil && (*in.ReminderMinutes < 0 || *in.ReminderMinutes > 40320) {
		fields["reminderMinutes"] = c.say("fieldRange", 0, 40320)
	}
	in.Zone = first(in.Zone, fallbackZone, "UTC")
	if zoneOrEmpty(in.Zone) == "" {
		fields["zone"] = c.say("unknownZone")
		return
	}
	if in.AllDay {
		fromDay, ok1 := dayOfISO(in.From)
		toDay, ok2 := dayOfISO(in.To)
		if !ok1 {
			fields["from"] = c.say("dateRequired")
		}
		if !ok2 {
			fields["to"] = c.say("dateRequired")
		}
		if ok1 && ok2 {
			if toDay < fromDay {
				fields["to"] = c.say("rangeOrder")
			} else if toDay-fromDay+1 > longestDays {
				fields["to"] = c.say("tooLong", longestDays)
			}
		}
		start = object{"date": in.From}
		end = object{"date": isoOfDay(toDay + 1)}
		startUTC, endUTC = int64(fromDay)*86400, int64(toDay+1)*86400
	} else {
		s, ok1 := parseWall(in.Start, in.Zone)
		e, ok2 := parseWall(in.End, in.Zone)
		if !ok1 {
			fields["start"] = c.say("fieldInvalid")
		}
		if !ok2 {
			fields["end"] = c.say("fieldInvalid")
		}
		if ok1 && ok2 {
			length := e.Sub(s)
			if length < shortestMinute*time.Minute {
				fields["end"] = c.say("tooShort", shortestMinute)
			} else if length > longestDays*24*time.Hour {
				fields["end"] = c.say("tooLong", longestDays)
			}
		}
		start = object{"dateTime": formatInZone(s, in.Zone), "timeZone": in.Zone}
		end = object{"dateTime": formatInZone(e, in.Zone), "timeZone": in.Zone}
		startUTC, endUTC = s.Unix(), e.Unix()
	}
	in.Rrule = strings.TrimPrefix(strings.TrimSpace(in.Rrule), "RRULE:")
	if in.Rrule != "" {
		day, _ := localDay(location(in.Zone), startUTC)
		if in.AllDay {
			day = int(startUTC / 86400)
		}
		spec, err := parseRRule(day, in.Rrule)
		if err != nil {
			fields["rrule"] = c.say("ruleUnreadable")
		} else if spec.count > countLimit {
			fields["rrule"] = c.say("countTooHigh", countLimit)
		}
	}
	return
}

// parseWall reads "YYYY-MM-DDTHH:MM" (seconds optional, no offset) in zone.
func parseWall(text, zone string) (time.Time, bool) {
	if text == "" || strings.HasSuffix(text, "Z") || strings.ContainsAny(text[min(len(text), 16):], "+-") {
		return time.Time{}, false
	}
	return parseDateTime(text, zone)
}

// expandGuests resolves the guest list: an address stays itself, a group "team:<name>" or
// "department:<name>" becomes its active members. Fields name the bad entries.
func expandGuests(c *Ctx, guests []guestInput, organizer string) ([]object, map[string]string, error) {
	fields := map[string]string{}
	seen := map[string]bool{organizer: true}
	people := []object{}
	add := func(email, name string, optional bool) {
		email = strings.ToLower(strings.TrimSpace(email))
		if seen[email] {
			return
		}
		seen[email] = true
		p := object{"email": email, "responseStatus": "needsAction"}
		if name != "" {
			p["displayName"] = name
		}
		if optional {
			p["optional"] = true
		}
		people = append(people, p)
	}
	for i, g := range guests {
		key := "guests." + strconv.Itoa(i)
		if g.Group != "" {
			kind, name, ok := strings.Cut(g.Group, ":")
			column := map[string]string{"team": "team", "department": "department"}[kind]
			if !ok || column == "" {
				fields[key] = c.say("fieldInvalid")
				continue
			}
			rows, err := c.tx.Query("SELECT email,name FROM work_employees WHERE "+column+"=? AND active=1 ORDER BY name,email LIMIT ?", name, guestLimit+1)
			if err != nil {
				return nil, nil, err
			}
			found := 0
			for rows.Next() {
				var email, person string
				if err = rows.Scan(&email, &person); err != nil {
					rows.Close()
					return nil, nil, err
				}
				found++
				add(email, person, g.Optional)
			}
			rows.Close()
			if found == 0 {
				fields[key] = c.say("groupEmpty")
			}
			continue
		}
		address, err := mail.ParseAddress(g.Email)
		if err != nil || address.Address != strings.TrimSpace(g.Email) {
			fields[key] = c.say("emailInvalid")
			continue
		}
		add(address.Address, "", g.Optional)
	}
	if len(people) > guestLimit {
		fields["guests"] = c.say("tooManyGuests", guestLimit)
	}
	return people, fields, nil
}

// busyWarning is R5: the guests who are busy at the first occurrence, as a warning.
func busyWarning(c *Ctx, people []object, eventID string, startUTC, endUTC int64) ([]object, error) {
	emails := make([]string, 0, len(people))
	for _, p := range people {
		emails = append(emails, str(p["email"]))
	}
	blocks, err := busyOf(c.tx, emails, startUTC, endUTC)
	if err != nil {
		return nil, err
	}
	busy, seen := []string{}, map[string]bool{}
	for _, b := range blocks {
		if b.EventID != eventID && !seen[b.Principal] {
			seen[b.Principal] = true
			busy = append(busy, b.Principal)
		}
	}
	if len(busy) == 0 {
		return []object{}, nil
	}
	return []object{{"code": "attendeeBusy", "message": c.say("attendeeBusy", len(busy)), "addresses": busy}}, nil
}

func createEventRoute(c *Ctx) (any, error) {
	var in eventInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cal, role, err := writeTarget(c, in.CalendarID)
	if err != nil {
		return nil, err
	}
	if cal == nil || roleRank[role] < roleRank["writer"] {
		return nil, fieldProblem(c, map[string]string{"calendarId": c.say("calendarNotWritable")})
	}
	if len(in.Rooms) > 0 {
		if err = c.require("room.book"); err != nil {
			return nil, err
		}
	}
	start, end, startUTC, endUTC, fields := shapeInput(c, &in, cal.TimeZone)
	organizer := c.user.Email
	if !personalCalendar(cal.ID) {
		organizer = cal.ID
	}
	people, guestFields, err := expandGuests(c, in.Guests, organizer)
	if err != nil {
		return nil, err
	}
	for k, v := range guestFields {
		fields[k] = v
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	id := newID()
	stamp := c.now().UTC().Format("2006-01-02T15:04:05.000Z")
	ev := object{"kind": "calendar#event", "id": id, "etag": etag(), "created": stamp, "updated": stamp,
		"creator": object{"email": c.user.Email, "displayName": c.user.Name}, "iCalUID": id + "@calendar.local", "sequence": 0, "status": "confirmed"}
	if organizer == c.user.Email {
		ev["organizer"] = object{"email": organizer, "displayName": c.user.Name}
	} else {
		ev["organizer"] = object{"email": organizer, "displayName": cal.Summary}
	}
	applyInput(ev, &in, start, end, people, organizer, c.user.Name)
	roomWarnings, release, err := attachRooms(c, &in, ev, nil, startUTC, endUTC, len(people)+1)
	defer release()
	if err != nil {
		return nil, err
	}
	if err = putEvent(c.tx, cal, ev); err != nil {
		return nil, err
	}
	warnings, err := busyWarning(c, people, id, startUTC, endUTC)
	if err != nil {
		return nil, err
	}
	warnings = append(warnings, roomWarnings...)
	if err = c.audit("event.create", "event", id, "Created "+in.Title, object{"calendarId": cal.ID}); err != nil {
		return nil, err
	}
	for _, p := range people {
		if err = notifyCode(c, str(p["email"]), "event.invited", id, startUTC, object{"title": in.Title, "calendarId": cal.ID, "by": c.user.Name}); err != nil {
			return nil, err
		}
	}
	c.status = 201
	return object{"event": editorView(c, cal, ev), "warnings": warnings}, nil
}

// applyInput writes the editor's fields into a Google-shaped record.
func applyInput(ev object, in *eventInput, start, end object, people []object, organizer, organizerName string) {
	ev["summary"], ev["start"], ev["end"] = in.Title, start, end
	ev["eventType"], ev["visibility"], ev["location"], ev["description"] = in.EventType, in.Visibility, strings.TrimSpace(in.Location), in.Description
	if in.Rrule != "" {
		ev["recurrence"] = []string{"RRULE:" + in.Rrule}
	} else {
		delete(ev, "recurrence")
	}
	if in.ReminderMinutes != nil {
		ev["reminders"] = object{"useDefault": false, "overrides": []object{{"method": "popup", "minutes": *in.ReminderMinutes}}}
	} else {
		ev["reminders"] = object{"useDefault": true}
	}
	if len(people) > 0 {
		ev["attendees"] = append([]object{{"email": organizer, "displayName": organizerName, "organizer": true, "responseStatus": "accepted"}}, people...)
	} else {
		delete(ev, "attendees")
	}
}

// editorView is a stored event in the editor's shape: what GET .../edit, the answers of the
// writes and a 409's current carry.
func editorView(c *Ctx, cal *calendar, ev object) object {
	col := columnsOf(cal, ev)
	view := object{"calendarId": cal.ID, "id": str(ev["id"]), "version": col.version, "title": col.summary, "eventType": col.eventType,
		"allDay": col.allDay, "start": "", "end": "", "from": "", "to": "", "zone": col.zone, "rrule": col.rrule, "location": col.location,
		"visibility": col.visibility, "description": str(ev["description"]), "status": col.status, "reminderMinutes": nil}
	if col.allDay {
		view["from"], view["to"] = isoOfDay(int(col.start/86400)), isoOfDay(int(col.end/86400)-1)
	} else {
		loc := location(col.zone)
		view["start"] = time.Unix(col.start, 0).In(loc).Format("2006-01-02T15:04")
		view["end"] = time.Unix(col.end, 0).In(loc).Format("2006-01-02T15:04")
	}
	if overrides := objects(obj(ev["reminders"])["overrides"]); len(overrides) > 0 {
		view["reminderMinutes"] = number(overrides[0]["minutes"])
	}
	guests := []object{}
	for _, p := range objects(ev["attendees"]) {
		if p["organizer"] == true || p["resource"] == true || strings.EqualFold(str(p["email"]), col.organizer) {
			continue
		}
		guests = append(guests, object{"email": str(p["email"]), "name": str(p["displayName"]), "optional": p["optional"] == true,
			"response": first(str(p["responseStatus"]), "needsAction")})
	}
	view["guests"] = guests
	view["rooms"] = roomsOfView(ev)
	return view
}

// loadForWrite finds the event of a PATCH or DELETE and applies R6: a writer changes it, an
// attendee only replies (403 attendeeOnly), anyone else gets 404.
func loadForWrite(c *Ctx) (*calendar, object, error) {
	cal, role, err := writeTarget(c, c.params["cal"])
	if err != nil {
		return nil, nil, err
	}
	missing := newProblem(404, "notFound", c.say("notFound"))
	if cal == nil {
		return nil, nil, missing
	}
	ev, err := eventByID(c.tx, cal.ID, c.params["id"])
	if err != nil {
		return nil, nil, err
	}
	if ev == nil {
		return nil, nil, missing
	}
	if roleRank[role] >= roleRank["writer"] {
		return cal, ev, nil
	}
	var n int
	err = c.tx.QueryRow("SELECT COUNT(*) FROM event_attendees WHERE calendar_id=? AND event_id=? AND email=?", cal.ID, c.params["id"], c.user.Email).Scan(&n)
	if err != nil {
		return nil, nil, err
	}
	if n > 0 {
		return nil, nil, newProblem(403, "attendeeOnly", c.say("attendeeOnly"))
	}
	return nil, nil, missing
}

// checkVersion is R11: a version that is not the stored one is 409 with the current event.
func checkVersion(c *Ctx, cal *calendar, ev object, version *int) error {
	if version == nil {
		p := fieldProblem(c, map[string]string{"version": c.say("versionRequired")})
		return p
	}
	if *version != number(ev["sequence"]) {
		p := newProblem(409, "conflict", c.say("conflict"))
		p.Current = editorView(c, cal, ev)
		return p
	}
	return nil
}

func editEventRoute(c *Ctx) (any, error) {
	cal, ev, err := loadForWrite(c)
	if err != nil {
		return nil, err
	}
	return editorView(c, cal, ev), nil
}

func patchEventRoute(c *Ctx) (any, error) {
	var in eventInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cal, existing, err := loadForWrite(c)
	if err != nil {
		return nil, err
	}
	if in.UndoOf != "" {
		return undoWrite(c, cal, existing, in.UndoOf)
	}
	if answer, err := patchScoped(c, cal, existing, &in); answer != nil || err != nil {
		return answer, err
	}
	before := columnsOf(cal, existing)
	start, end, startUTC, endUTC, fields := shapeInput(c, &in, cal.TimeZone)
	organizer := first(before.organizer, c.user.Email)
	people, guestFields, err := expandGuests(c, in.Guests, organizer)
	if err != nil {
		return nil, err
	}
	for k, v := range guestFields {
		fields[k] = v
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	if len(in.Rooms) > 0 {
		if err = c.require("room.book"); err != nil {
			return nil, err
		}
	}
	ev := copyObject(existing)
	organizerName := str(obj(ev["organizer"])["displayName"])
	applyInput(ev, &in, start, end, people, organizer, organizerName)
	ev["sequence"] = before.version + 1
	ev["updated"] = c.now().UTC().Format("2006-01-02T15:04:05.000Z")
	ev["etag"] = etag()
	after := columnsOf(cal, ev)
	timeChanged := after.start != before.start || after.end != before.end || after.rrule != before.rrule || after.allDay != before.allDay
	// R7: keep the replies of people who stay, unless the time or the rule moved.
	replies := map[string]string{}
	for _, p := range objects(existing["attendees"]) {
		replies[str(p["email"])] = str(p["responseStatus"])
	}
	snapshot := object{}
	for _, p := range objects(ev["attendees"]) {
		email := str(p["email"])
		if p["organizer"] == true {
			continue
		}
		if old, ok := replies[email]; ok {
			snapshot[email] = old
			if !timeChanged {
				p["responseStatus"] = first(old, "needsAction")
			}
		}
	}
	roomWarnings, release, err := attachRooms(c, &in, ev, existing, startUTC, endUTC, len(people)+1)
	defer release()
	if err != nil {
		return nil, err
	}
	if err = putEvent(c.tx, cal, ev); err != nil {
		return nil, err
	}
	if timeChanged {
		if _, err = c.tx.Exec("DELETE FROM occurrence_responses WHERE calendar_id=? AND event_id=? AND email<>? AND email NOT IN (SELECT email FROM event_attendees WHERE calendar_id=? AND event_id=? AND is_resource=1)", cal.ID, str(ev["id"]), organizer, cal.ID, str(ev["id"])); err != nil {
			return nil, err
		}
	}
	changes := []object{}
	add := func(field string, from, to any) {
		if from != to {
			changes = append(changes, object{"field": field, "from": from, "to": to})
		}
	}
	bv, av := editorView(c, cal, existing), editorView(c, cal, ev)
	for _, field := range []string{"title", "start", "end", "from", "to", "zone", "rrule", "location", "visibility", "eventType"} {
		add(field, bv[field], av[field])
	}
	if err = c.audit("event.update", "event", str(ev["id"]), "Changed "+in.Title, object{"changes": changes, "replies": snapshot, "timeChanged": timeChanged, "before": existing}); err != nil {
		return nil, err
	}
	if before.rrule != "" {
		if err = dropOrphans(c, cal, ev); err != nil {
			return nil, err
		}
	}
	for _, p := range people {
		email := str(p["email"])
		code := "event.invited"
		if _, was := replies[email]; was {
			if !timeChanged {
				continue
			}
			code = "event.timeChanged"
		}
		if err = notifyCode(c, email, code, str(ev["id"]), startUTC, object{"title": in.Title, "calendarId": cal.ID, "by": c.user.Name}); err != nil {
			return nil, err
		}
	}
	warnings, err := busyWarning(c, people, str(ev["id"]), startUTC, endUTC)
	if err != nil {
		return nil, err
	}
	warnings = append(warnings, roomWarnings...)
	return object{"event": av, "warnings": warnings}, nil
}

// deleteEventRoute cancels the event (status cancelled, occurrences not busy) and tells the
// guests. version in the query is optional; a wrong one is 409.
func deleteEventRoute(c *Ctx) (any, error) {
	cal, existing, err := loadForWrite(c)
	if err != nil {
		return nil, err
	}
	if raw := c.r.URL.Query().Get("version"); raw != "" {
		v, perr := strconv.Atoi(raw)
		if perr != nil {
			return nil, fieldProblem(c, map[string]string{"version": c.say("fieldInvalid")})
		}
		if err = checkVersion(c, cal, existing, &v); err != nil {
			return nil, err
		}
	}
	query := c.r.URL.Query()
	originalStartMs, _ := strconv.ParseInt(query.Get("originalStartMs"), 10, 64)
	if scope := query.Get("scope"); scope != "" && scope != "all" && scope != "this" && scope != "following" {
		return nil, fieldProblem(c, map[string]string{"scope": c.say("fieldInvalid")})
	} else if originalStartMs != 0 {
		if answer, err := deleteScoped(c, cal, existing, scope, originalStartMs); answer != nil || err != nil {
			return answer, err
		}
	}
	ev := copyObject(existing)
	ev["status"] = "cancelled"
	ev["sequence"] = number(existing["sequence"]) + 1
	ev["updated"] = c.now().UTC().Format("2006-01-02T15:04:05.000Z")
	if err = putEvent(c.tx, cal, ev); err != nil {
		return nil, err
	}
	col := columnsOf(cal, ev)
	if err = c.audit("event.cancel", "event", str(ev["id"]), "Cancelled "+col.summary, object{"before": existing}); err != nil {
		return nil, err
	}
	for _, p := range objects(ev["attendees"]) {
		if p["organizer"] == true || p["resource"] == true {
			continue
		}
		if err = notifyCode(c, str(p["email"]), "event.cancelled", str(ev["id"]), col.start, object{"title": col.summary, "calendarId": cal.ID, "by": c.user.Name}); err != nil {
			return nil, err
		}
	}
	return object{"event": editorView(c, cal, ev), "warnings": []object{}}, nil
}
