package main

// N15a: the reply half of the invitation life cycle. POST api/events/<cal>/<id>/respond answers
// one invitation (the whole series, or one occurrence of it) with a note, GET api/invitations is
// the inbox (one row per event, with its next occurrence), POST api/invitations/respond answers
// up to a hundred at once, all or nothing.

import (
	"database/sql"
	"encoding/json"
	"strconv"
	"strings"
)

func init() {
	routes := []route{
		{kindWrite, "POST", "/api/events/{cal}/{id}/respond", "calendar.write", respondRoute},
		{kindRead, "GET", "/api/invitations", "calendar.read", invitationsRoute},
		{kindWrite, "POST", "/api/invitations/respond", "calendar.write", respondManyRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

const (
	commentLimit = 500
	bulkLimit    = 100
)

var replyAnswers = []string{"accepted", "tentative", "declined"}

// myAttendee is the caller's own entry in a record's guest list, nil when there is none.
func myAttendee(ev object, email string) object {
	for _, p := range objects(ev["attendees"]) {
		if p["resource"] != true && strings.EqualFold(str(p["email"]), email) {
			return p
		}
	}
	return nil
}

func organizes(ev object, email string) bool {
	p := myAttendee(ev, email)
	return strings.EqualFold(str(obj(ev["organizer"])["email"]), email) || (p != nil && p["organizer"] == true)
}

// loadInvitation finds the event the caller was invited to. Who is no guest and may not read the
// calendar gets 404; a reader who is no guest, and the organiser, get 403 notInvited.
func loadInvitation(c *Ctx, calID, id string) (*calendar, object, error) {
	cal, role, err := writeTarget(c, calID)
	if err != nil {
		return nil, nil, err
	}
	missing := newProblem(404, "notFound", c.say("notFound"))
	if cal == nil {
		return nil, nil, missing
	}
	ev, err := eventByID(c.tx, cal.ID, id)
	if err != nil {
		return nil, nil, err
	}
	if ev == nil {
		return nil, nil, missing
	}
	if cal.External || myAttendee(ev, c.person().Email) == nil || organizes(ev, c.person().Email) {
		if roleRank[role] < 1 && myAttendee(ev, c.person().Email) == nil {
			return nil, nil, missing
		}
		return nil, nil, newProblem(403, "notInvited", c.say("notInvited"))
	}
	if str(ev["status"]) == "cancelled" {
		return nil, nil, newProblem(409, "eventCancelled", c.say("eventCancelled"))
	}
	return cal, ev, nil
}

// setReply stores a guest's reply to the whole event: in the record (the legacy routes read it
// there) and in the guest's row. The version stays, so an open editor does not conflict.
func setReply(tx *sql.Tx, cal *calendar, ev object, email, response, comment string) error {
	people := []object{}
	for _, p := range objects(ev["attendees"]) {
		q := copyObject(p)
		if q["resource"] != true && strings.EqualFold(str(q["email"]), email) {
			q["responseStatus"] = response
			if comment == "" {
				delete(q, "comment")
			} else {
				q["comment"] = comment
			}
		}
		people = append(people, q)
	}
	ev["attendees"] = people
	raw, err := json.Marshal(ev)
	if err != nil {
		return err
	}
	id := str(ev["id"])
	if _, err = tx.Exec("UPDATE events SET record=? WHERE calendar_id=? AND id=?", string(raw), cal.ID, id); err != nil {
		return err
	}
	_, err = tx.Exec("UPDATE event_attendees SET response=?,comment=? WHERE calendar_id=? AND event_id=? AND email=? AND is_resource=0", response, comment, cal.ID, id, email)
	return err
}

// repliedSo is whether the person has given exactly this answer already: to the whole event, with no other answer
// for a single date of it, or to the date that starts at start.
func repliedSo(c *Ctx, cal *calendar, ev object, response, comment string, start int64) (bool, error) {
	id, me := str(ev["id"]), c.person().Email
	if start == 0 {
		mine, dates := myAttendee(ev, me), 0
		if str(mine["responseStatus"]) != response || str(mine["comment"]) != comment {
			return false, nil
		}
		err := c.tx.QueryRow("SELECT COUNT(*) FROM occurrence_responses WHERE calendar_id=? AND event_id=? AND email=?", cal.ID, id, me).Scan(&dates)
		return dates == 0, err
	}
	var hadResponse, hadComment string
	err := c.tx.QueryRow("SELECT response,comment FROM occurrence_responses WHERE calendar_id=? AND event_id=? AND original_start_utc=? AND email=?", cal.ID, id, start, me).Scan(&hadResponse, &hadComment)
	if err == sql.ErrNoRows {
		return false, nil
	}
	return hadResponse == response && hadComment == comment, err
}

// reply writes one answer, its audit row and the organiser's notification. start 0 answers the
// whole event, and replaces what the person had answered for single dates of a series.
func reply(c *Ctx, cal *calendar, ev object, response, comment string, start int64) error {
	id, me := str(ev["id"]), c.person().Email
	col := columnsOf(cal, ev)
	before := first(str(myAttendee(ev, me)["responseStatus"]), "needsAction")
	if same, err := repliedSo(c, cal, ev, response, comment, start); err != nil {
		return err
	} else if same {
		c.unchanged() // pressed again: nothing to log, and the organiser has heard it
		return nil
	}
	at := start
	var err error
	if start == 0 {
		at = col.start
		if err = setReply(c.tx, cal, ev, me, response, comment); err != nil {
			return err
		}
		_, err = c.tx.Exec("DELETE FROM occurrence_responses WHERE calendar_id=? AND event_id=? AND email=?", cal.ID, id, me)
	} else {
		_, err = c.tx.Exec("INSERT OR REPLACE INTO occurrence_responses(calendar_id,event_id,original_start_utc,email,response,comment) VALUES(?,?,?,?,?,?)",
			cal.ID, id, start, me, response, comment)
	}
	if err != nil {
		return err
	}
	detail := object{"calendarId": cal.ID, "comment": comment, "changes": []object{{"field": "reply", "from": before, "to": response}}}
	if start != 0 {
		detail["originalStartMs"] = start * 1000
	}
	if err = c.audit("event.respond", "event", id, "Replied to "+col.summary, detail); err != nil {
		return err
	}
	to := col.organizer
	if !personalCalendar(to) {
		to = str(obj(ev["creator"])["email"])
	}
	if to == "" || strings.EqualFold(to, me) {
		return nil
	}
	return notifyCode(c, to, "event.replied", id, at, object{"title": col.summary, "calendarId": cal.ID, "by": c.by(), "response": response, "comment": comment})
}

// keepReply carries a guest's answer and note over to the changed record.
func keepReply(p, old object) {
	p["responseStatus"] = first(str(old["responseStatus"]), "needsAction")
	if note := str(old["comment"]); note != "" {
		p["comment"] = note
	}
}

func checkReply(c *Ctx, response, comment string) map[string]string {
	fields := map[string]string{}
	if !oneOf(response, replyAnswers) {
		fields["response"] = c.say("fieldInvalid")
	}
	if len([]rune(comment)) > commentLimit {
		fields["comment"] = c.say("fieldTooLong", commentLimit)
	}
	return fields
}

func respondRoute(c *Ctx) (any, error) {
	var in struct {
		Response        string `json:"response"`
		Comment         string `json:"comment"`
		Scope           string `json:"scope"`
		OriginalStartMs int64  `json:"originalStartMs"`
		For             string `json:"for"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	in.Comment = strings.TrimSpace(in.Comment)
	fields := checkReply(c, in.Response, in.Comment)
	in.Scope = first(in.Scope, "all")
	if in.Scope != "all" && in.Scope != "this" {
		fields["scope"] = c.say("fieldInvalid")
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	if err := c.actFor(in.For); err != nil {
		return nil, err
	}
	cal, ev, err := loadInvitation(c, c.params["cal"], c.params["id"])
	if err != nil {
		return nil, err
	}
	var start int64
	if in.Scope == "this" && columnsOf(cal, ev).rrule != "" {
		start = in.OriginalStartMs / 1000
		var n int
		if err = c.tx.QueryRow("SELECT COUNT(*) FROM occurrences WHERE calendar_id=? AND event_id=? AND start_utc=?", cal.ID, str(ev["id"]), start).Scan(&n); err != nil {
			return nil, err
		}
		if start == 0 || n == 0 {
			return nil, fieldProblem(c, map[string]string{"originalStartMs": c.say("occurrenceUnknown")})
		}
	}
	if err = reply(c, cal, ev, in.Response, in.Comment, start); err != nil {
		return nil, err
	}
	return object{"calendarId": cal.ID, "eventId": str(ev["id"]), "response": in.Response, "comment": in.Comment, "scope": in.Scope}, nil
}

func respondManyRoute(c *Ctx) (any, error) {
	var in struct {
		Items []struct {
			CalendarID string `json:"calendarId"`
			EventID    string `json:"eventId"`
			Response   string `json:"response"`
		} `json:"items"`
		Comment string `json:"comment"`
		For     string `json:"for"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if err := c.actFor(in.For); err != nil {
		return nil, err
	}
	in.Comment = strings.TrimSpace(in.Comment)
	if len(in.Items) == 0 || len(in.Items) > bulkLimit {
		return nil, fieldProblem(c, map[string]string{"items": c.say("fieldRange", 1, bulkLimit)})
	}
	for i, item := range in.Items {
		if fields := checkReply(c, item.Response, in.Comment); len(fields) > 0 {
			return nil, fieldProblem(c, map[string]string{"items." + strconv.Itoa(i): c.say("fieldInvalid")})
		}
		cal, ev, err := loadInvitation(c, item.CalendarID, item.EventID)
		if err != nil {
			return nil, err // nothing is committed: all or nothing
		}
		if err = reply(c, cal, ev, item.Response, in.Comment, 0); err != nil {
			return nil, err
		}
	}
	return object{"answered": len(in.Items)}, nil
}

type invitationRow struct {
	calendarID, calendar, eventID, response, comment, organizerName string
	start, end                                                      int64
	allDay                                                          bool
	record                                                          object
}

// invitationSpec is the list of what the caller is invited to and has a date ahead, one row an event.
func invitationSpec(c *Ctx) *listSpec {
	now := strconv.FormatInt(c.now().Unix(), 10)
	next := "(SELECT MIN(o.start_utc) FROM occurrences o WHERE o.calendar_id=a.calendar_id AND o.event_id=a.event_id AND o.end_utc>" + now + ")"
	l := &listSpec{
		columns: `i.calendar_id,COALESCE(k.summary,''),i.event_id,i.response,i.comment,
COALESCE((SELECT name FROM work_employees WHERE email=e.organizer),json_extract(e.record,'$.organizer.displayName'),e.organizer),
i.next_start,(SELECT o.end_utc FROM occurrences o WHERE o.calendar_id=i.calendar_id AND o.event_id=i.event_id AND o.start_utc=i.next_start),e.all_day,e.record`,
		from: `(SELECT a.calendar_id,a.event_id,a.email,a.response,a.comment,` + next + ` AS next_start FROM event_attendees a
WHERE a.is_resource=0 AND a.is_organizer=0) i
JOIN events e ON e.calendar_id=i.calendar_id AND e.id=i.event_id JOIN calendars k ON k.id=i.calendar_id`,
		sorts:         map[string]string{"waiting": "(i.response<>'needsAction')*100000000000+i.next_start", "start": "i.next_start", "title": "e.summary COLLATE NOCASE"},
		defaultSort:   "waiting",
		pk:            "i.calendar_id||'/'||i.event_id",
		searchColumns: []string{"e.summary", "e.location"},
		filters:       map[string]filterSpec{"response": {column: "i.response", allowed: eventReplies}},
	}
	l.and("i.email=?", c.person().Email)
	// the owner of a calendar has a row for every event in it: only a named guest is invited
	l.and("i.next_start IS NOT NULL AND e.status<>'cancelled' AND k.kind<>'external' AND (i.calendar_id<>i.email OR EXISTS(SELECT 1 FROM json_each(e.record,'$.attendees') j WHERE json_extract(j.value,'$.email')=i.email))")
	return l
}

func unansweredCount(c *Ctx) (int, error) {
	l := invitationSpec(c)
	l.and("i.response='needsAction'")
	return c.countOf(l)
}

// invitationsRoute lists what the caller is invited to: one row per event with its next
// occurrence, unanswered first and then by start. The rows carry what the inbox pane shows; the
// person's own day is a separate GET api/occurrences. A delegate reads those of the owner with for=.
func invitationsRoute(c *Ctx) (any, error) {
	if err := c.actFor(c.r.URL.Query().Get("for")); err != nil {
		return nil, err
	}
	var found []invitationRow
	page, err := c.paged(invitationSpec(c), func(rows *sql.Rows) (any, error) {
		var r invitationRow
		var raw string
		if err := rows.Scan(&r.calendarID, &r.calendar, &r.eventID, &r.response, &r.comment, &r.organizerName, &r.start, &r.end, &r.allDay, &raw); err != nil {
			return nil, err
		}
		var err error
		r.record, err = decodeObject(raw)
		found = append(found, r)
		return nil, err
	})
	if err != nil {
		return nil, err
	}
	lo, hi := int64(1<<62), int64(0)
	for _, r := range found {
		lo, hi = min(lo, r.start), max(hi, r.end)
	}
	var blocks []busyBlock
	if len(found) > 0 {
		if blocks, err = busyOf(c.tx, []string{c.person().Email}, lo, hi); err != nil {
			return nil, err
		}
	}
	page.Items = []any{}
	for _, r := range found {
		cal, err := calendarByID(c.tx, r.calendarID)
		if err != nil {
			return nil, err
		}
		role := roleOf(cal, &user{Email: c.person().Email})
		if roleRank[role] < roleRank["writer"] {
			role = "attendee"
		}
		item := viewOccurrence(cal, r.record, occurrenceFacts{calendarID: r.calendarID, eventID: r.eventID, startUTC: r.start, endUTC: r.end,
			allDay: r.allDay, invited: true, ownResponse: r.response}, role, func(key string) string { return c.say(key) })
		item["calendar"], item["organizerName"], item["comment"] = r.calendar, r.organizerName, r.comment
		item["description"] = str(r.record["description"])
		rooms := []string{}
		for _, room := range existingRooms(r.record) {
			rooms = append(rooms, first(str(room["displayName"]), str(room["email"])))
		}
		item["rooms"] = rooms
		clashes := 0
		for _, b := range blocks {
			if !b.AllDay && !r.allDay && b.StartUTC < r.end && b.EndUTC > r.start && (b.CalendarID != r.calendarID || b.EventID != r.eventID) {
				clashes++
			}
		}
		item["clashes"] = clashes
		page.Items = append(page.Items, item)
	}
	n, err := unansweredCount(c)
	if err != nil {
		return nil, err
	}
	acts, err := delegateRows(c.tx, c.user.Email, true)
	return object{"items": page.Items, "total": page.Total, "page": page.Page, "pageSize": page.PageSize, "waiting": n, "actsFor": acts}, err
}
