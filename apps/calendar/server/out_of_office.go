package main

// N15b: out of office. GET, POST and DELETE api/out-of-office[/<id>] keep a person's days away as
// all-day events of the kind outOfOffice in the own calendar; rule R8 answers the invitations they
// cover, those already there when the days are set and those that come later.

import "strings"

const (
	maxAwayDays = 366
	awayListed  = 50
)

func init() {
	routes := []route{
		{kindRead, "GET", "/api/out-of-office", "calendar.read", awayRoute},
		{kindWrite, "POST", "/api/out-of-office", "calendar.write", setAwayRoute},
		{kindWrite, "DELETE", "/api/out-of-office/{id}", "calendar.write", endAwayRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

// absence is one stretch of days away. Days are the person's own dates; to is the day after.
type absence struct {
	Email, ID, Note string
	From, To        int
}

// absencesOf reads the days away of people that touch [fromDay, toDay). A stretch started in an
// ordinary calendar counts only for the person whose calendar it is.
func absencesOf(c *Ctx, emails []string, fromDay, toDay int) ([]absence, error) {
	found := []absence{}
	for len(emails) > 0 {
		part := emails[:min(len(emails), 200)]
		emails = emails[len(part):]
		args := []any{int64(toDay) * 86400, int64(fromDay) * 86400}
		for _, email := range part {
			args = append(args, email)
		}
		rows, err := c.tx.Query(`SELECT o.calendar_id,o.event_id,o.start_utc,o.end_utc,COALESCE(json_extract(e.record,'$.description'),'')
FROM events e JOIN occurrences o ON o.calendar_id=e.calendar_id AND o.event_id=e.id
WHERE e.event_type='outOfOffice' AND o.all_day=1 AND o.busy=1 AND o.start_utc<? AND o.end_utc>? AND e.calendar_id IN (`+placeholders(len(part))+`)
ORDER BY o.start_utc,o.event_id`, args...)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var a absence
			var start, end int64
			if err = rows.Scan(&a.Email, &a.ID, &start, &end, &a.Note); err != nil {
				rows.Close()
				return nil, err
			}
			a.From, a.To = int(start/86400), int(end/86400)
			found = append(found, a)
		}
		rows.Close()
		if err = rows.Err(); err != nil {
			return nil, err
		}
	}
	return found, nil
}

// covers says whether the whole of a meeting lies inside the days away, on the person's clock.
func (a absence) covers(p schedulePerson, from, to int64) bool {
	return from >= wallInstant(p.Loc, a.From, 0) && to <= wallInstant(p.Loc, a.To, 0)
}

// awayOf is the first stretch that covers the meeting.
func awayOf(p schedulePerson, list []absence, b busyBlock) *absence {
	iv := b.inZone(p.Loc)
	for i := range list {
		if list[i].Email == p.Email && list[i].covers(p, iv.from, iv.to) {
			return &list[i]
		}
	}
	return nil
}

func (a absence) view(own bool) object {
	view := object{"id": a.ID, "from": isoOfDay(a.From), "to": isoOfDay(a.To - 1)}
	if own {
		view["note"] = a.Note
	}
	return view
}

// awayRoute lists the days away from today on, of the caller or of one colleague. The days are for
// everybody who may read calendars, as in free/busy; the note is the person's own.
func awayRoute(c *Ctx) (any, error) {
	email := first(strings.TrimSpace(c.r.URL.Query().Get("person")), c.user.Email)
	p, err := loadPerson(c, email)
	if err != nil {
		return nil, err
	}
	if !p.HasCalendar {
		return nil, newProblem(404, "notFound", c.say("notFound"))
	}
	today, _ := localDay(p.Loc, c.now().Unix())
	list, err := absencesOf(c, []string{p.Email}, today, today+3*maxAwayDays)
	if err != nil {
		return nil, err
	}
	items := []object{}
	for _, a := range list[:min(len(list), awayListed)] {
		items = append(items, a.view(strings.EqualFold(p.Email, c.user.Email)))
	}
	return object{"person": p.Email, "name": p.Name, "items": items}, nil
}

func setAwayRoute(c *Ctx) (any, error) {
	var in struct {
		From string `json:"from"`
		To   string `json:"to"`
		Note string `json:"note"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	in.Note = strings.TrimSpace(in.Note)
	me, err := loadPerson(c, c.user.Email)
	if err != nil {
		return nil, err
	}
	cal, _, err := writeTarget(c, "primary")
	if err != nil {
		return nil, err
	}
	if cal == nil {
		return nil, newProblem(404, "notFound", c.say("notFound"))
	}
	today, _ := localDay(me.Loc, c.now().Unix())
	from, okFrom := dayOfISO(in.From)
	to, okTo := dayOfISO(in.To)
	fields := map[string]string{}
	switch {
	case !okFrom:
		fields["from"] = c.say("dateRequired")
	case from < today:
		fields["from"] = c.say("awayPast")
	}
	switch {
	case !okTo:
		fields["to"] = c.say("dateRequired")
	case okFrom && to < from:
		fields["to"] = c.say("rangeOrder")
	case okFrom && to-from >= maxAwayDays:
		fields["to"] = c.say("awayTooLong", maxAwayDays)
	}
	if len([]rune(in.Note)) > commentLimit {
		fields["note"] = c.say("fieldTooLong", commentLimit)
	}
	if len(fields) == 0 {
		there, err := absencesOf(c, []string{me.Email}, from, to+1)
		if err != nil {
			return nil, err
		}
		if len(there) > 0 {
			fields["from"] = c.say("awayOverlaps", isoOfDay(there[0].From), isoOfDay(there[0].To-1))
		}
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	id := newID()
	stamp := c.now().UTC().Format("2006-01-02T15:04:05.000Z")
	who := object{"email": c.user.Email, "displayName": c.user.Name}
	ev := object{"kind": "calendar#event", "id": id, "etag": etag(), "created": stamp, "updated": stamp, "creator": who, "organizer": who,
		"iCalUID": id + "@calendar.local", "sequence": 0, "status": "confirmed", "summary": c.say("awayTitle"), "eventType": "outOfOffice",
		"start": object{"date": in.From}, "end": object{"date": isoOfDay(to + 1)}, "description": in.Note, "reminders": object{"useDefault": true}}
	if err = putEvent(c.tx, cal, ev); err != nil {
		return nil, err
	}
	away := absence{Email: me.Email, ID: id, Note: in.Note, From: from, To: to + 1}
	declined, err := declineCovered(c, me, away)
	if err != nil {
		return nil, err
	}
	if err = c.audit("event.create", "event", id, "Set out of office "+in.From+" to "+in.To, object{"calendarId": cal.ID, "declined": declined}); err != nil {
		return nil, err
	}
	c.status = 201
	return object{"item": away.view(true), "declined": declined}, nil
}

// declineCovered answers the invitations already there: a single meeting as a whole, a series on
// the dates it covers. It answers how many meetings were declined.
func declineCovered(c *Ctx, me schedulePerson, away absence) (int, error) {
	blocks, err := busyOf(c.tx, []string{me.Email}, max(int64(away.From-1)*86400, c.now().Unix()), int64(away.To+1)*86400)
	if err != nil {
		return 0, err
	}
	n := 0
	for _, b := range blocks {
		iv := b.inZone(me.Loc)
		if b.EventType == "outOfOffice" || b.StartUTC < c.now().Unix() || !away.covers(me, iv.from, iv.to) {
			continue
		}
		cal, err := calendarByID(c.tx, b.CalendarID)
		if err != nil {
			return 0, err
		}
		ev, err := eventByID(c.tx, b.CalendarID, b.EventID)
		if err != nil {
			return 0, err
		}
		if cal == nil || ev == nil || cal.External || myAttendee(ev, me.Email) == nil || organizes(ev, me.Email) {
			continue
		}
		start := b.StartUTC
		if columnsOf(cal, ev).rrule == "" {
			start = 0
		}
		if err = reply(c, cal, ev, "declined", away.Note, start); err != nil {
			return 0, err
		}
		n++
	}
	return n, nil
}

// endAwayRoute takes days away out of the calendar. Replies already sent stay: the person knows
// best which of the meetings to say yes to after all.
func endAwayRoute(c *Ctx) (any, error) {
	cal, _, err := writeTarget(c, "primary")
	if err != nil {
		return nil, err
	}
	missing := newProblem(404, "notFound", c.say("notFound"))
	if cal == nil {
		return nil, missing
	}
	ev, err := eventByID(c.tx, cal.ID, c.params["id"])
	if err != nil {
		return nil, err
	}
	if ev == nil || str(ev["status"]) == "cancelled" || columnsOf(cal, ev).eventType != "outOfOffice" {
		return nil, missing
	}
	gone := copyObject(ev)
	gone["status"] = "cancelled"
	bump(c, gone)
	if err = putEvent(c.tx, cal, gone); err != nil {
		return nil, err
	}
	if err = c.audit("event.cancel", "event", str(ev["id"]), "Removed days out of office", object{"before": ev}); err != nil {
		return nil, err
	}
	return object{"id": str(ev["id"])}, nil
}

// guestWarnings answers R5 for the guests of an event just written, after R8 has answered for those
// who are out of office the whole time.
func guestWarnings(c *Ctx, cal *calendar, ev object, people []object, startUTC, endUTC int64) ([]object, error) {
	away, err := declineAway(c, cal, ev)
	if err != nil {
		return nil, err
	}
	here := []object{}
	names, addresses := []string{}, []string{}
	for _, p := range people {
		email := str(p["email"])
		if name, ok := away[email]; ok {
			names, addresses = append(names, name), append(addresses, email)
		} else {
			here = append(here, p)
		}
	}
	warnings, err := busyWarning(c, here, str(ev["id"]), startUTC, endUTC)
	if err != nil {
		return nil, err
	}
	if len(names) > 0 {
		shown := strings.Join(names[:min(len(names), 3)], ", ")
		message := c.say("attendeeAway", shown)
		if more := len(names) - 3; more > 0 {
			message = c.say("attendeeAwayMore", shown, more)
		}
		warnings = append(warnings, object{"code": "attendeeAway", "message": message, "addresses": addresses})
	}
	return warnings, nil
}

// declineAway is R8 for an event just written: every guest who has not answered and is out of
// office during the whole meeting declines with the note, once for a single meeting and date by
// date in a series. It answers the names of those who declined, by address. Who said yes in spite
// of the days away is left alone.
func declineAway(c *Ctx, cal *calendar, ev object) (map[string]string, error) {
	declined := map[string]string{}
	waiting := []string{}
	for _, p := range objects(ev["attendees"]) {
		if p["resource"] != true && p["organizer"] != true && first(str(p["responseStatus"]), "needsAction") == "needsAction" {
			waiting = append(waiting, str(p["email"]))
		}
	}
	if len(waiting) == 0 || str(ev["status"]) == "cancelled" || columnsOf(cal, ev).eventType == "outOfOffice" {
		return declined, nil
	}
	rows, err := c.tx.Query("SELECT start_utc,end_utc,all_day FROM occurrences WHERE calendar_id=? AND event_id=? AND busy=1 AND start_utc>=? ORDER BY start_utc",
		cal.ID, str(ev["id"]), c.now().Unix())
	if err != nil {
		return nil, err
	}
	meetings := []busyBlock{}
	for rows.Next() {
		var b busyBlock
		var allDay int
		if err = rows.Scan(&b.StartUTC, &b.EndUTC, &allDay); err != nil {
			rows.Close()
			return nil, err
		}
		b.AllDay = allDay == 1
		meetings = append(meetings, b)
	}
	rows.Close()
	if err = rows.Err(); err != nil || len(meetings) == 0 {
		return declined, err
	}
	list, err := absencesOf(c, waiting, int(meetings[0].StartUTC/86400)-1, int(meetings[len(meetings)-1].EndUTC/86400)+2)
	if err != nil || len(list) == 0 {
		return declined, err
	}
	series := columnsOf(cal, ev).rrule != ""
	for _, email := range waiting {
		if !hasAbsence(list, email) {
			continue
		}
		p, err := loadPerson(c, email)
		if err != nil {
			return nil, err
		}
		as := *c // the reply is the person's own, and Undo of the write takes its notification back
		as.user = &principal{Email: p.Email, Name: p.Name}
		for _, b := range meetings {
			away := awayOf(p, list, b)
			if away == nil {
				continue
			}
			start := b.StartUTC
			if !series {
				start = 0
			}
			if err = reply(&as, cal, ev, "declined", away.Note, start); err != nil {
				return nil, err
			}
			declined[email] = p.Name
		}
	}
	return declined, nil
}

// answerForAway is R8 for the Google-shaped routes, which the quick dialog writes through.
func (a *application) answerForAway(q *request, cal *calendar, ev object) error {
	if q.u == nil {
		return nil
	}
	c := &Ctx{a: a, r: q.r, tx: q.tx, user: &principal{Email: q.u.Email, Name: q.u.Name}, lang: langOf(q.r), key: q.r.Header.Get("Idempotency-Key")}
	_, err := declineAway(c, cal, ev)
	return err
}

func hasAbsence(list []absence, email string) bool {
	for _, a := range list {
		if a.Email == email {
			return true
		}
	}
	return false
}
