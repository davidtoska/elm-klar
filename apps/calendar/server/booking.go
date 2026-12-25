package main

// E1: booking pages, the owner's side. A page offers times in its owner's calendar to people without
// an account; `booking.manage` keeps the own pages, `booking.manageAny` everybody's. The visitor's
// side is in booking_public.go, the free times in booking_slots.go.

import (
	"database/sql"
	"encoding/json"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf8"
)

func init() {
	routes := []route{
		{kindRead, "GET", "/api/booking-pages", "booking.manage", bookingPagesRoute},
		{kindWrite, "POST", "/api/booking-pages", "booking.manage", createBookingPageRoute},
		{kindRead, "GET", "/api/booking-pages/{id}", "booking.manage", bookingPageRoute},
		{kindWrite, "PATCH", "/api/booking-pages/{id}", "booking.manage", patchBookingPageRoute},
		{kindWrite, "DELETE", "/api/booking-pages/{id}", "booking.manage", deleteBookingPageRoute},
		{kindRead, "GET", "/api/booking-pages/{id}/bookings", "booking.manage", bookingsRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

const (
	longestSlot       = 480
	longestBuffer     = 240
	longestPageNotice = 30 * 24 * 60
	farthestDays      = 180
	highestCap        = 50
	textLimit         = 2000
	bookingHistory    = 20
)

var slugShape = regexp.MustCompile(`^[a-z0-9-]{3,40}$`)

// reservedSlugs are words of the public addresses.
var reservedSlugs = []string{"manage"}

type bookingPage struct {
	ID, Owner, OwnerName, OwnerRole, Department, Country string
	Slug, Title, Description, Location, Zone             string
	RoomID, RoomName                                     string
	Minutes, Step, Before, After                         int
	Notice, DaysAhead, DailyCap                          int
	Windows                                              map[string][][2]int
	Active, OwnerActive                                  bool
	Version, Upcoming                                    int
}

// open: visitors see the page. A page of somebody who has left, or may no longer have one, is closed.
func (p *bookingPage) open() bool {
	return p.Active && p.OwnerActive && roleHolds(p.OwnerRole, "booking.manage")
}

// owner is the person the rules are asked about when a visitor books.
func (p *bookingPage) ownerPrincipal() *principal {
	return &principal{Email: p.Owner, Name: p.OwnerName, Role: p.OwnerRole}
}

const (
	bookingPageColumns = `p.id,p.owner_email,COALESCE(w.name,json_extract(u.record,'$.name'),p.owner_email),COALESCE(w.role,'employee'),COALESCE(w.department,''),COALESCE(s.country,''),COALESCE(w.active,1),
p.slug,p.title,p.description,p.location,p.zone,p.room_id,COALESCE(r.name,''),p.minutes,p.step_minutes,p.buffer_before,p.buffer_after,p.notice_minutes,p.days_ahead,p.daily_cap,p.windows,p.active,p.version,
(SELECT COUNT(*) FROM bookings b JOIN events e ON e.calendar_id=b.calendar_id AND e.id=b.event_id WHERE b.page_id=p.id AND e.status<>'cancelled' AND e.start_utc>=?)`
	bookingPageTables = `booking_pages p LEFT JOIN work_employees w ON w.email=p.owner_email LEFT JOIN users u ON u.email=p.owner_email
LEFT JOIN sites s ON s.id=w.site_id LEFT JOIN resources r ON r.id=p.room_id`
)

func scanBookingPage(row interface{ Scan(...any) error }) (*bookingPage, error) {
	var p bookingPage
	var windows string
	err := row.Scan(&p.ID, &p.Owner, &p.OwnerName, &p.OwnerRole, &p.Department, &p.Country, &p.OwnerActive, &p.Slug, &p.Title, &p.Description, &p.Location, &p.Zone,
		&p.RoomID, &p.RoomName, &p.Minutes, &p.Step, &p.Before, &p.After, &p.Notice, &p.DaysAhead, &p.DailyCap, &windows, &p.Active, &p.Version, &p.Upcoming)
	if err != nil {
		return nil, err
	}
	return &p, json.Unmarshal([]byte(windows), &p.Windows)
}

// roomFits: a visitor's booking is settled at once, so the room is one that the owner books without
// asking anybody.
func roomFits(r *roomRow, department string, minutes int) bool {
	if r.MaxMinutes > 0 && minutes > r.MaxMinutes {
		return false
	}
	if r.Policy == "restricted" {
		for _, d := range csvList(r.Departments) {
			if strings.EqualFold(strings.TrimSpace(d), department) {
				return true
			}
		}
	}
	return r.Policy == "open"
}

func windowRows(week map[string][][2]int) []object {
	out := []object{}
	for i, key := range weekdayKeys {
		for _, w := range week[key] {
			out = append(out, object{"weekday": i + 1, "from": minuteText(w[0]), "to": minuteText(w[1])})
		}
	}
	return out
}

func (p *bookingPage) view(c *Ctx) (object, error) {
	problem := ""
	if p.RoomID != "" {
		room, err := roomByID(c.tx, p.RoomID)
		if err != nil {
			return nil, err
		}
		if room == nil || !roomFits(room, p.Department, p.Minutes) {
			problem = "room"
		}
	}
	return object{"id": p.ID, "ownerEmail": p.Owner, "ownerName": p.OwnerName, "mine": p.Owner == c.user.Email, "slug": p.Slug, "title": p.Title,
		"description": p.Description, "location": p.Location, "zone": p.Zone, "roomId": p.RoomID, "roomName": p.RoomName, "minutes": p.Minutes,
		"stepMinutes": p.Step, "bufferBefore": p.Before, "bufferAfter": p.After, "noticeMinutes": p.Notice, "daysAhead": p.DaysAhead, "dailyCap": p.DailyCap,
		"windows": windowRows(p.Windows), "active": p.Active, "ownerActive": p.OwnerActive && roleHolds(p.OwnerRole, "booking.manage"), "version": p.Version, "upcoming": p.Upcoming, "problem": problem}, nil
}

func bookingPagesRoute(c *Ctx) (any, error) {
	l := &listSpec{columns: bookingPageColumns, from: bookingPageTables, args: []any{}, defaultSort: "title", defaultDir: "asc", pk: "p.id",
		sorts:   map[string]string{"title": "fold(p.title)", "owner": "fold(COALESCE(w.name,p.owner_email))", "minutes": "p.minutes"},
		filters: map[string]filterSpec{"active": yesNoColumn("(p.active=1 AND COALESCE(w.active,1)=1)"), "minutes": {column: "p.minutes"}}}
	query := c.r.URL.Query()
	if whose := query.Get("owner"); !c.user.can("booking.manageAny") || whose == "me" {
		l.and("p.owner_email=?", c.user.Email)
	} else if whose != "" && whose != "all" {
		return nil, fieldProblem(c, map[string]string{"owner": c.say("listFilter")})
	}
	if q := strings.TrimSpace(query.Get("q")); q != "" {
		like := likePattern(q)
		l.and(`(fold(p.title) LIKE ? ESCAPE '\' OR p.slug LIKE ? ESCAPE '\' OR fold(COALESCE(w.name,'')) LIKE ? ESCAPE '\')`, like, like, like)
	}
	query.Del("q")
	query.Del("owner")
	c.setQuery(query)
	// The moment that "coming" counts from is written into the columns: the count of the rows has no
	// such argument.
	l.columns = strings.Replace(l.columns, "e.start_utc>=?", "e.start_utc>="+strconv.FormatInt(c.now().Unix(), 10), 1)
	pages := []*bookingPage{}
	page, err := c.paged(l, func(rows *sql.Rows) (any, error) {
		p, err := scanBookingPage(rows)
		pages = append(pages, p)
		return p, err
	})
	if err != nil {
		return nil, err
	}
	for i, p := range pages {
		if page.Items[i], err = p.view(c); err != nil {
			return nil, err
		}
	}
	return page, nil
}

func bookingPageWhere(c *Ctx, where string, value string) (*bookingPage, error) {
	p, err := scanBookingPage(c.tx.QueryRow("SELECT "+bookingPageColumns+" FROM "+bookingPageTables+" WHERE "+where, c.now().Unix(), value))
	if err == sql.ErrNoRows {
		return nil, newProblem(404, "notFound", c.say("notFound"))
	}
	return p, err
}

// ownBookingPage: somebody else's page does not exist for those who may not manage it.
func ownBookingPage(c *Ctx) (*bookingPage, error) {
	p, err := bookingPageWhere(c, "p.id=?", c.params["id"])
	if err != nil {
		return nil, err
	}
	if p.Owner != c.user.Email && !c.user.can("booking.manageAny") {
		return nil, newProblem(404, "notFound", c.say("notFound"))
	}
	return p, nil
}

func bookingPageRoute(c *Ctx) (any, error) {
	p, err := ownBookingPage(c)
	if err != nil {
		return nil, err
	}
	item, err := p.view(c)
	if err != nil {
		return nil, err
	}
	now := c.now().Unix()
	numbers := object{}
	for name, where := range map[string]string{
		"held":      "e.status<>'cancelled' AND e.start_utc<?",
		"cancelled": "e.status='cancelled' AND ?>0",
		"recent":    "b.created_utc>=?-30*86400",
	} {
		var n int
		if err = c.tx.QueryRow("SELECT COUNT(*) FROM bookings b JOIN events e ON e.calendar_id=b.calendar_id AND e.id=b.event_id WHERE b.page_id=? AND "+where, p.ID, now).Scan(&n); err != nil {
			return nil, err
		}
		numbers[name] = n
	}
	numbers["upcoming"] = p.Upcoming
	history, err := bookingPageHistory(c, p.ID)
	return object{"item": item, "numbers": numbers, "history": history}, err
}

func bookingPageHistory(c *Ctx, id string) ([]object, error) {
	rows, err := c.tx.Query("SELECT id,at,user_name,action,detail FROM audit_log WHERE entity='booking' AND entity_id=? ORDER BY id DESC LIMIT ?", id, bookingHistory)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []object{}
	for rows.Next() {
		var row, at int64
		var name, action, raw string
		if err = rows.Scan(&row, &at, &name, &action, &raw); err != nil {
			return nil, err
		}
		detail := object{}
		_ = json.Unmarshal([]byte(raw), &detail)
		out = append(out, object{"id": row, "atMs": at, "userName": name, "action": action, "guest": str(detail["guest"]), "startMs": detail["startMs"]})
	}
	return out, rows.Err()
}

// bookingPageInput is the whole page on POST, and what is changed on PATCH.
type bookingPageInput struct {
	Slug        *string    `json:"slug"`
	Title       *string    `json:"title"`
	Description *string    `json:"description"`
	Location    *string    `json:"location"`
	Zone        *string    `json:"zone"`
	RoomID      *string    `json:"roomId"`
	Minutes     *int       `json:"minutes"`
	Step        *int       `json:"stepMinutes"`
	Before      *int       `json:"bufferBefore"`
	After       *int       `json:"bufferAfter"`
	Notice      *int       `json:"noticeMinutes"`
	DaysAhead   *int       `json:"daysAhead"`
	DailyCap    *int       `json:"dailyCap"`
	Windows     *[]hourRow `json:"windows"`
	Active      *bool      `json:"active"`
	Version     *int       `json:"version"`
}

// onto lays the input over a page and names every field that is wrong.
func (in bookingPageInput) onto(c *Ctx, p *bookingPage) (map[string]string, error) {
	fields := map[string]string{}
	text := func(value *string, limit int, name string, target *string) {
		if value != nil {
			*target = strings.TrimSpace(*value)
		}
		if utf8.RuneCountInString(*target) > limit {
			fields[name] = c.say("fieldTooLong", limit)
		}
	}
	text(in.Title, titleLimit, "title", &p.Title)
	text(in.Description, textLimit, "description", &p.Description)
	text(in.Location, titleLimit, "location", &p.Location)
	if p.Title == "" {
		fields["title"] = c.say("fieldRequired")
	}
	number := func(value *int, low, high int, name string, target *int) {
		if value != nil {
			*target = *value
		}
		if *target < low || *target > high {
			fields[name] = c.say("fieldRange", low, high)
		}
	}
	number(in.Minutes, shortestMinute, longestSlot, "minutes", &p.Minutes)
	if in.Step == nil && p.Step == 0 {
		p.Step = p.Minutes
	}
	number(in.Step, shortestMinute, longestSlot, "stepMinutes", &p.Step)
	number(in.Before, 0, longestBuffer, "bufferBefore", &p.Before)
	number(in.After, 0, longestBuffer, "bufferAfter", &p.After)
	number(in.Notice, 0, longestPageNotice, "noticeMinutes", &p.Notice)
	number(in.DaysAhead, 1, farthestDays, "daysAhead", &p.DaysAhead)
	number(in.DailyCap, 0, highestCap, "dailyCap", &p.DailyCap)
	if in.Zone != nil {
		p.Zone = *in.Zone
	}
	if _, known := loadZone(p.Zone); !known || p.Zone == "" {
		fields["zone"] = c.say("unknownZone")
	}
	if in.Windows != nil {
		week, wrong := readHours(c, *in.Windows)
		for key, message := range wrong {
			fields["windows"+strings.TrimPrefix(key, "hours")] = message
		}
		p.Windows = week
		longest := 0
		for _, list := range week {
			for _, w := range list {
				longest = max(longest, w[1]-w[0])
			}
		}
		if len(wrong) == 0 && len(*in.Windows) == 0 {
			fields["windows"] = c.say("windowsRequired")
		} else if len(wrong) == 0 && longest < p.Minutes {
			fields["windows"] = c.say("windowsTooShort", p.Minutes)
		}
	} else if p.Windows == nil {
		fields["windows"] = c.say("windowsRequired")
	}
	if in.Slug != nil {
		p.Slug = strings.ToLower(strings.TrimSpace(*in.Slug))
	}
	if !slugShape.MatchString(p.Slug) {
		fields["slug"] = c.say("slugShape")
	} else {
		var taken int
		if err := c.tx.QueryRow("SELECT COUNT(*) FROM booking_pages WHERE slug=? AND id<>?", p.Slug, p.ID).Scan(&taken); err != nil {
			return nil, err
		}
		if taken > 0 || contains(reservedSlugs, p.Slug) {
			fields["slug"] = c.say("slugTaken")
		}
	}
	if in.RoomID != nil {
		p.RoomID, p.RoomName = *in.RoomID, ""
	}
	if p.RoomID != "" && (in.RoomID != nil || in.Minutes != nil) {
		room, err := roomByID(c.tx, p.RoomID)
		if err != nil {
			return nil, err
		}
		switch {
		case room == nil:
			fields["roomId"] = c.say("roomUnknown")
		case room.Policy == "approval":
			fields["roomId"] = c.say("roomNeedsApproval", room.Name)
		case room.MaxMinutes > 0 && p.Minutes > room.MaxMinutes:
			fields["roomId"] = c.say("roomTooLong", room.MaxMinutes)
		case !roomFits(room, p.Department, p.Minutes):
			fields["roomId"] = c.say("roomRestricted", room.Name, room.Departments)
		}
	}
	if in.Active != nil {
		p.Active = *in.Active
	}
	return fields, nil
}

func bookingPageChanges(before, after object) []object {
	changes := []object{}
	for _, field := range []string{"title", "slug", "description", "location", "zone", "roomId", "minutes", "stepMinutes", "bufferBefore", "bufferAfter", "noticeMinutes", "daysAhead", "dailyCap", "windows", "active"} {
		from, to := jsonOf(before[field]), jsonOf(after[field])
		if from != to {
			changes = append(changes, object{"field": field, "from": before[field], "to": after[field]})
		}
	}
	return changes
}

func jsonOf(value any) string {
	raw, _ := json.Marshal(value)
	return string(raw)
}

func createBookingPageRoute(c *Ctx) (any, error) {
	var in bookingPageInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	p := &bookingPage{ID: newID(), Owner: c.user.Email, Zone: accountZone(c), DaysAhead: 30, Active: true, Version: 1}
	if err := c.tx.QueryRow("SELECT COALESCE((SELECT department FROM work_employees WHERE email=?),'')", c.user.Email).Scan(&p.Department); err != nil {
		return nil, err
	}
	fields, err := in.onto(c, p)
	if err != nil {
		return nil, err
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	if err = insertBookingPage(c.tx, p, c.now().Unix()); err != nil {
		return nil, err
	}
	if err = c.audit("booking.page.create", "booking", p.ID, "Added the booking page "+p.Title, object{"slug": p.Slug}); err != nil {
		return nil, err
	}
	c.status = 201
	return bookingPageAnswer(c, p.ID)
}

func insertBookingPage(tx *sql.Tx, p *bookingPage, now int64) error {
	_, err := tx.Exec(`INSERT INTO booking_pages(id,owner_email,slug,title,description,location,zone,room_id,minutes,step_minutes,buffer_before,buffer_after,notice_minutes,days_ahead,daily_cap,windows,active,created_utc)
VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`, p.ID, p.Owner, p.Slug, p.Title, p.Description, p.Location, p.Zone, p.RoomID, p.Minutes, p.Step, p.Before, p.After,
		p.Notice, p.DaysAhead, p.DailyCap, jsonOf(p.Windows), boolInt(p.Active), now)
	return err
}

func bookingPageAnswer(c *Ctx, id string) (any, error) {
	p, err := bookingPageWhere(c, "p.id=?", id)
	if err != nil {
		return nil, err
	}
	item, err := p.view(c)
	return object{"item": item}, err
}

func patchBookingPageRoute(c *Ctx) (any, error) {
	var in bookingPageInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	p, err := ownBookingPage(c)
	if err != nil {
		return nil, err
	}
	before, err := p.view(c)
	if err != nil {
		return nil, err
	}
	if in.Version == nil {
		return nil, fieldProblem(c, map[string]string{"version": c.say("versionRequired")})
	}
	if *in.Version != p.Version {
		conflict := newProblem(409, "conflict", c.say("conflict"))
		conflict.Current = before
		return nil, conflict
	}
	fields, err := in.onto(c, p)
	if err != nil {
		return nil, err
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	after, err := p.view(c)
	if err != nil {
		return nil, err
	}
	changes := bookingPageChanges(before, after)
	if len(changes) == 0 {
		return object{"item": before}, nil
	}
	if _, err = c.tx.Exec(`UPDATE booking_pages SET slug=?,title=?,description=?,location=?,zone=?,room_id=?,minutes=?,step_minutes=?,buffer_before=?,buffer_after=?,
notice_minutes=?,days_ahead=?,daily_cap=?,windows=?,active=?,version=version+1 WHERE id=?`, p.Slug, p.Title, p.Description, p.Location, p.Zone, p.RoomID, p.Minutes, p.Step,
		p.Before, p.After, p.Notice, p.DaysAhead, p.DailyCap, jsonOf(p.Windows), boolInt(p.Active), p.ID); err != nil {
		return nil, err
	}
	action := "booking.page.update"
	if len(changes) == 1 && str(changes[0]["field"]) == "active" {
		action = map[bool]string{true: "booking.page.open", false: "booking.page.close"}[p.Active]
	}
	if err = c.audit(action, "booking", p.ID, "Changed the booking page "+p.Title, object{"changes": changes}); err != nil {
		return nil, err
	}
	return bookingPageAnswer(c, p.ID)
}

// deleteBookingPageRoute refuses while people have booked times ahead: their links stand on the page.
// Closing it keeps the bookings.
func deleteBookingPageRoute(c *Ctx) (any, error) {
	p, err := ownBookingPage(c)
	if err != nil {
		return nil, err
	}
	if p.Upcoming > 0 {
		return nil, newProblem(409, "hasBookings", c.sayCount("hasBookings", p.Upcoming, p.Upcoming))
	}
	for _, query := range []string{"DELETE FROM booking_replay WHERE booking_id IN (SELECT id FROM bookings WHERE page_id=?)", "DELETE FROM bookings WHERE page_id=?", "DELETE FROM booking_pages WHERE id=?"} {
		if _, err = c.tx.Exec(query, p.ID); err != nil {
			return nil, err
		}
	}
	return nil, c.audit("booking.page.delete", "booking", p.ID, "Deleted the booking page "+p.Title, object{"slug": p.Slug})
}

// booking is one time a visitor has taken. Its time and whether it still stands are the event's, so
// what the owner does in the calendar holds here too.
type booking struct {
	ID, PageID, CalendarID, EventID string
	Guest, Email, Note, Zone        string
	Start, End, Created             int64
	Cancelled                       bool
	Rrule, Room                     string
}

const (
	bookingColumns = `b.id,b.page_id,b.calendar_id,b.event_id,b.guest_name,b.guest_email,b.guest_note,b.guest_zone,e.start_utc,e.end_utc,b.created_utc,e.status='cancelled',e.rrule`
	bookingTables  = "bookings b JOIN events e ON e.calendar_id=b.calendar_id AND e.id=b.event_id"
)

func scanBooking(row interface{ Scan(...any) error }) (*booking, error) {
	var b booking
	err := row.Scan(&b.ID, &b.PageID, &b.CalendarID, &b.EventID, &b.Guest, &b.Email, &b.Note, &b.Zone, &b.Start, &b.End, &b.Created, &b.Cancelled, &b.Rrule)
	return &b, err
}

func (b *booking) status(now int64) string {
	switch {
	case b.Cancelled:
		return "cancelled"
	case b.Start <= now:
		return "past"
	}
	return "booked"
}

func bookingsRoute(c *Ctx) (any, error) {
	p, err := ownBookingPage(c)
	if err != nil {
		return nil, err
	}
	now := strconv.FormatInt(c.now().Unix(), 10)
	l := &listSpec{columns: bookingColumns, from: bookingTables, defaultSort: "start", defaultDir: "asc", pk: "b.id",
		sorts: map[string]string{"start": "e.start_utc", "guest": "fold(b.guest_name)", "created": "b.created_utc"},
		filters: map[string]filterSpec{"status": {column: "CASE WHEN e.status='cancelled' THEN 'cancelled' WHEN e.start_utc<=" + now + " THEN 'past' ELSE 'booked' END",
			allowed: []string{"booked", "past", "cancelled"}}}}
	l.and("b.page_id=?", p.ID)
	return c.paged(l, func(rows *sql.Rows) (any, error) {
		b, err := scanBooking(rows)
		return object{"id": b.ID, "calendarId": b.CalendarID, "eventId": b.EventID, "guest": b.Guest, "email": b.Email, "note": b.Note, "zone": b.Zone,
			"startMs": b.Start * 1000, "endMs": b.End * 1000, "createdMs": b.Created * 1000, "status": b.status(c.now().Unix())}, err
	})
}
