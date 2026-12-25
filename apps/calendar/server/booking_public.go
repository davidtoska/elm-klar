package main

// E2: the visitor's side of a booking page. Nobody signs in: a page is found by its slug, a booking
// by the secret token its visitor was given once. A write runs under the owner's rules (their role,
// their rooms) and is written down as done by "Visitor".

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"net/mail"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

func init() {
	routes := []route{
		{kindRead, "GET", "/api/public/booking/{slug}", permNone, publicPageRoute},
		{kindRead, "GET", "/api/public/booking/{slug}/slots", permNone, publicSlotsRoute},
		{kindPublic, "POST", "/api/public/booking/{slug}/book", permNone, bookRoute},
		{kindRead, "GET", "/api/public/bookings/{token}", permNone, publicBookingRoute},
		{kindRead, "GET", "/api/public/bookings/{token}/slots", permNone, publicMoveSlotsRoute},
		{kindPublic, "POST", "/api/public/bookings/{token}/cancel", permNone, cancelBookingRoute},
		{kindPublic, "POST", "/api/public/bookings/{token}/move", permNone, moveBookingRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

// visitorActor is the user of a visitor's rows in the audit log. The address they typed proves nothing.
const (
	visitorActor    = "visitor"
	publicBodyLimit = 16 << 10
	visitsPerCaller = 10 // writes a minute to one page from one address
	visitsPerPage   = 60 // and from everywhere
	guestNoteLimit  = 500
	slotDays        = 62
)

// visitorThrottle counts the public writes of the last minute, in memory, as the sign-in throttle.
type visitorThrottle struct {
	mu   sync.Mutex
	hits map[string][]time.Time
}

// take counts one write, or answers how many seconds to wait.
func (t *visitorThrottle) take(slug, ip string, now time.Time) int {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.hits == nil {
		t.hits = map[string][]time.Time{}
	}
	for key, list := range t.hits {
		list = slices.DeleteFunc(list, func(at time.Time) bool { return now.Sub(at) >= throttleWindow })
		if t.hits[key] = list; len(list) == 0 {
			delete(t.hits, key)
		}
	}
	limits := map[string]int{"p:" + slug: visitsPerPage, "c:" + slug + " " + ip: visitsPerCaller}
	for key, limit := range limits {
		if list := t.hits[key]; len(list) >= limit {
			return int((throttleWindow-now.Sub(list[0]))/time.Second) + 1
		}
	}
	for key := range limits {
		t.hits[key] = append(t.hits[key], now)
	}
	return 0
}

func (c *Ctx) throttleVisitor(slug string) error {
	if seconds := c.a.visitors.take(slug, clientIP(c.r), c.now()); seconds > 0 {
		c.w.Header().Set("Retry-After", strconv.Itoa(seconds))
		return newProblem(429, "rateLimited", c.sayCount("visitorsWait", seconds, seconds))
	}
	return nil
}

func publicPage(c *Ctx) (*bookingPage, error) {
	p, err := bookingPageWhere(c, "p.slug=?", c.params["slug"])
	if err != nil {
		return nil, err
	}
	if !p.open() {
		return nil, newProblem(404, "notFound", c.say("notFound"))
	}
	return p, nil
}

func place(p *bookingPage) string {
	if p.RoomName == "" || p.Location == "" {
		return p.RoomName + p.Location
	}
	return p.RoomName + ", " + p.Location
}

// publicView is what the whole world may know of a page.
func (p *bookingPage) publicView(c *Ctx) object {
	today, _ := localDay(location(p.Zone), c.now().Unix())
	return object{"slug": p.Slug, "title": p.Title, "description": p.Description, "ownerName": p.OwnerName, "minutes": p.Minutes,
		"place": place(p), "zone": p.Zone, "firstDate": isoOfDay(today), "lastDate": isoOfDay(today + p.DaysAhead)}
}

func publicPageRoute(c *Ctx) (any, error) {
	p, err := publicPage(c)
	if err != nil {
		return nil, err
	}
	return object{"item": p.publicView(c)}, nil
}

func publicSlotsRoute(c *Ctx) (any, error) {
	p, err := publicPage(c)
	if err != nil {
		return nil, err
	}
	return slotsAnswer(c, p, nil)
}

// slotsAnswer: the free starts of the days from..to on the visitor's own calendar.
func slotsAnswer(c *Ctx, p *bookingPage, skip *booking) (any, error) {
	query, fields := c.r.URL.Query(), map[string]string{}
	zone := first(query.Get("zone"), p.Zone)
	loc, known := loadZone(zone)
	if !known {
		fields["zone"] = c.say("unknownZone")
	}
	from, okFrom := dayOfISO(query.Get("from"))
	to, okTo := dayOfISO(query.Get("to"))
	if !okFrom {
		fields["from"] = c.say("dateRequired")
	}
	if !okTo {
		fields["to"] = c.say("dateRequired")
	}
	if okFrom && okTo && to < from {
		fields["to"] = c.say("rangeOrder")
	}
	if okFrom && okTo && to-from >= slotDays {
		fields["to"] = c.say("rangeTooLarge", slotDays)
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	starts, err := pageSlots(c.tx, p, c.now(), wallInstant(loc, from, 0), wallInstant(loc, to+1, 0), skip)
	if err != nil {
		return nil, err
	}
	items := []int64{}
	for _, s := range starts {
		items = append(items, s*1000)
	}
	return object{"zone": zone, "minutes": p.Minutes, "items": items}, nil
}

// asOwner lets the rules of a write ask about the owner, and names the visitor in the log. The key is
// marked, so that it is never taken for a key of the owner's own.
func asOwner(c *Ctx, p *bookingPage) {
	c.user = p.ownerPrincipal()
	if c.actor == nil { // the ticker is the system
		c.actor = &principal{Email: visitorActor, Name: "Visitor"}
	}
	if !strings.HasPrefix(c.key, "public:") {
		c.key = "public:" + c.key
	}
}

func slotTaken(c *Ctx) error {
	p := newProblem(409, "slotTaken", c.say("slotTaken"))
	p.Fields["startMs"] = p.Message
	return p
}

// placeEvent stores the event at its new time. A room that says no is a time that is gone: what the
// room is used for is nobody's business out here.
func placeEvent(c *Ctx, p *bookingPage, cal *calendar, ev object) error {
	err := putEvent(c.tx, cal, ev)
	if _, busy := asRoomBusy(err); busy {
		return slotTaken(c)
	}
	return err
}

func setEventTime(ev object, zone string, start int64, minutes int) {
	at := time.Unix(start, 0)
	ev["start"] = object{"dateTime": formatInZone(at, zone), "timeZone": zone}
	ev["end"] = object{"dateTime": formatInZone(at.Add(time.Duration(minutes)*time.Minute), zone), "timeZone": zone}
}

func stillFree(c *Ctx, p *bookingPage, startMs int64, skip *booking) error {
	start := startMs / 1000
	free, err := pageSlots(c.tx, p, c.now(), start, start+1, skip)
	if err != nil {
		return err
	}
	if startMs%1000 != 0 || len(free) != 1 || free[0] != start {
		return slotTaken(c)
	}
	return nil
}

type bookInput struct {
	StartMs int64  `json:"startMs"`
	Name    string `json:"name"`
	Email   string `json:"email"`
	Note    string `json:"note"`
	Zone    string `json:"zone"`
}

func (in *bookInput) check(c *Ctx, p *bookingPage) map[string]string {
	fields := map[string]string{}
	in.Name, in.Email, in.Note = strings.TrimSpace(in.Name), strings.ToLower(strings.TrimSpace(in.Email)), strings.TrimSpace(in.Note)
	if !validName(in.Name) {
		fields["name"] = c.say("nameLength", nameLimit)
	}
	address, err := mail.ParseAddress(in.Email)
	if err != nil || address.Address != in.Email || len(in.Email) > 254 || !emailPattern.MatchString(in.Email) {
		fields["email"] = c.say("emailInvalid")
	} else if in.Email == p.Owner {
		fields["email"] = c.say("ownBooking")
	}
	if utf8.RuneCountInString(in.Note) > guestNoteLimit {
		fields["note"] = c.say("fieldTooLong", guestNoteLimit)
	}
	in.Zone = first(in.Zone, p.Zone)
	if _, known := loadZone(in.Zone); !known {
		fields["zone"] = c.say("unknownZone")
	}
	if in.StartMs <= 0 {
		fields["startMs"] = c.say("fieldRequired")
	}
	return fields
}

func bookRoute(c *Ctx) (any, error) {
	p, err := publicPage(c)
	if err != nil {
		return nil, err
	}
	if c.w != nil { // the ticker does not wait in line
		if err = c.throttleVisitor(p.Slug); err != nil {
			return nil, err
		}
	}
	var in bookInput
	if err = c.decode(&in); err != nil {
		return nil, err
	}
	sum := sha256.Sum256(c.body)
	hash := hex.EncodeToString(sum[:])
	var before, beforeHash string
	err = c.tx.QueryRow("SELECT booking_id,body_hash FROM booking_replay WHERE slug=? AND key=?", p.Slug, c.key).Scan(&before, &beforeHash)
	if err == nil {
		if beforeHash != hash {
			return nil, newProblem(422, "idempotencyKeyReused", c.say("idempotencyReused"))
		}
		b, err := bookingWhere(c, "b.id=?", before)
		if err != nil {
			return nil, err
		}
		// The secret was given once: a key that somebody has seen does not open the booking.
		c.w.Header().Set("Idempotent-Replay", "true")
		c.status = 201
		return object{"item": b.publicView(c, p)}, nil
	}
	if err != sql.ErrNoRows {
		return nil, err
	}
	if fields := in.check(c, p); len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	if err = stillFree(c, p, in.StartMs, nil); err != nil {
		return nil, err
	}
	key := c.key
	asOwner(c, p)
	b, token, err := makeBooking(c, p, in)
	if err != nil {
		return nil, err
	}
	if _, err = c.tx.Exec("INSERT INTO booking_replay(slug,key,booking_id,body_hash,at) VALUES(?,?,?,?,?)", p.Slug, key, b.ID, hash, c.now().UnixMilli()); err != nil {
		return nil, err
	}
	view := b.publicView(c, p)
	view["token"] = token
	c.status = 201
	return object{"item": view}, nil
}

func makeBooking(c *Ctx, p *bookingPage, in bookInput) (*booking, string, error) {
	cal, err := calendarByID(c.tx, p.Owner)
	if err != nil {
		return nil, "", err
	}
	id, stamp := newID(), c.now().UTC().Format("2006-01-02T15:04:05.000Z")
	ev := object{"kind": "calendar#event", "id": id, "etag": etag(), "created": stamp, "updated": stamp, "iCalUID": id + "@calendar.local", "sequence": 0, "status": "confirmed",
		"creator": object{"email": p.Owner, "displayName": p.OwnerName}, "organizer": object{"email": p.Owner, "displayName": p.OwnerName}}
	// Somebody from outside has said yes by booking. An address of the company is only claimed here:
	// that person is asked, as with any invitation.
	reply := "accepted"
	var inside int
	if err = c.tx.QueryRow("SELECT (SELECT COUNT(*) FROM users WHERE email=?)+(SELECT COUNT(*) FROM work_employees WHERE email=?)", in.Email, in.Email).Scan(&inside); err != nil {
		return nil, "", err
	}
	if inside > 0 {
		reply = "needsAction"
	}
	event := eventInput{Title: p.Title + ": " + in.Name, EventType: "default", Visibility: "default", Location: p.Location, Description: in.Note}
	applyInput(ev, &event, nil, nil, []object{{"email": in.Email, "displayName": in.Name, "responseStatus": reply}}, p.Owner, p.OwnerName)
	setEventTime(ev, p.Zone, in.StartMs/1000, p.Minutes)
	start := in.StartMs / 1000
	if p.RoomID != "" {
		event.Rooms = []string{p.RoomID}
		_, release, err := attachRooms(c, &event, ev, nil, start, start+int64(p.Minutes)*60, 2)
		defer release()
		if err != nil {
			return nil, "", slotTaken(c)
		}
	}
	if err = placeEvent(c, p, cal, ev); err != nil {
		return nil, "", err
	}
	token := newID() + newID()
	b := &booking{ID: newID(), PageID: p.ID, CalendarID: cal.ID, EventID: id, Guest: in.Name, Email: in.Email, Note: in.Note, Zone: in.Zone,
		Start: start, End: start + int64(p.Minutes)*60, Created: c.now().Unix()}
	if err = insertBooking(c.tx, b, sessionKey(token)); err != nil {
		return nil, "", err
	}
	if err = c.audit("event.create", "event", id, "Created "+event.Title, object{"calendarId": cal.ID}); err != nil {
		return nil, "", err
	}
	if inside > 0 {
		if err = notifyCode(c, in.Email, "event.invited", id, start, object{"title": event.Title, "calendarId": cal.ID, "by": p.OwnerName}); err != nil {
			return nil, "", err
		}
	}
	return b, token, tellOwner(c, p, b, p.Owner, "booking.create", "booking.created")
}

func insertBooking(tx *sql.Tx, b *booking, tokenHash string) error {
	_, err := tx.Exec("INSERT INTO bookings(id,page_id,calendar_id,event_id,guest_name,guest_email,guest_note,guest_zone,token_hash,created_utc) VALUES(?,?,?,?,?,?,?,?,?,?)",
		b.ID, b.PageID, b.CalendarID, b.EventID, b.Guest, b.Email, b.Note, b.Zone, tokenHash, b.Created)
	return err
}

// tellOwner writes the page's history and tells who holds the meeting (after an offboarding that is
// the manager).
func tellOwner(c *Ctx, p *bookingPage, b *booking, holder, action, code string) error {
	if err := c.audit(action, "booking", p.ID, b.Guest+": "+p.Title, object{"guest": b.Guest, "startMs": b.Start * 1000}); err != nil {
		return err
	}
	return notifyCode(c, holder, code, b.EventID, b.Start, object{"title": p.Title, "calendarId": b.CalendarID, "by": b.Guest, "startMs": b.Start * 1000})
}

func bookingWhere(c *Ctx, where, value string) (*booking, error) {
	b, err := scanBooking(c.tx.QueryRow("SELECT "+bookingColumns+" FROM "+bookingTables+" WHERE "+where, value))
	if err == sql.ErrNoRows {
		return nil, newProblem(404, "notFound", c.say("notFound"))
	}
	return b, err
}

// bookingOfToken is the visitor's booking and its page. The page may be closed: who has booked can
// still see and cancel the time.
func bookingOfToken(c *Ctx) (*booking, *bookingPage, error) {
	b, err := bookingWhere(c, "b.token_hash=?", sessionKey(c.params["token"]))
	if err != nil {
		return nil, nil, err
	}
	p, err := bookingPageWhere(c, "p.id=?", b.PageID)
	return b, p, err
}

func (b *booking) publicView(c *Ctx, p *bookingPage) object {
	status := b.status(c.now().Unix())
	return object{"title": p.Title, "ownerName": p.OwnerName, "place": place(p), "slug": p.Slug, "minutes": p.Minutes, "startMs": b.Start * 1000, "endMs": b.End * 1000,
		"zone": b.Zone, "name": b.Guest, "email": b.Email, "note": b.Note, "status": status,
		"canCancel": status == "booked" && b.Rrule == "", "canMove": status == "booked" && b.Rrule == "" && p.open(),
		"firstDate": p.publicView(c)["firstDate"], "lastDate": p.publicView(c)["lastDate"]}
}

func publicBookingRoute(c *Ctx) (any, error) {
	b, p, err := bookingOfToken(c)
	if err != nil {
		return nil, err
	}
	return object{"item": b.publicView(c, p)}, nil
}

func publicMoveSlotsRoute(c *Ctx) (any, error) {
	b, p, err := bookingOfToken(c)
	if err != nil {
		return nil, err
	}
	return slotsAnswer(c, p, b)
}

// changeable: a booking that is over, or that the owner has made something else of, is the owner's.
func changeable(c *Ctx) (*booking, *bookingPage, *calendar, object, error) {
	b, p, err := bookingOfToken(c)
	if err != nil {
		return nil, nil, nil, nil, err
	}
	if err = c.throttleVisitor(p.Slug); err != nil {
		return nil, nil, nil, nil, err
	}
	if !b.Cancelled && (b.Start <= c.now().Unix() || b.Rrule != "") {
		return nil, nil, nil, nil, newProblem(409, "bookingClosed", c.say("bookingClosed", p.OwnerName))
	}
	cal, err := calendarByID(c.tx, b.CalendarID)
	if err != nil {
		return nil, nil, nil, nil, err
	}
	ev, err := eventByID(c.tx, b.CalendarID, b.EventID)
	return b, p, cal, ev, err
}

func cancelBookingRoute(c *Ctx) (any, error) {
	var in struct{}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	b, p, cal, ev, err := changeable(c)
	if err != nil {
		return nil, err
	}
	if !b.Cancelled { // twice is once
		asOwner(c, p)
		c.user.Name = b.Guest // who the other guests hear it from
		if ev, err = cancelWhole(c, cal, ev); err != nil {
			return nil, err
		}
		b.Cancelled = true
		if err = tellOwner(c, p, b, columnsOf(cal, ev).organizer, "booking.cancel", "booking.cancelled"); err != nil {
			return nil, err
		}
	}
	return object{"item": b.publicView(c, p)}, nil
}

func moveBookingRoute(c *Ctx) (any, error) {
	var in struct {
		StartMs int64  `json:"startMs"`
		Zone    string `json:"zone"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	b, p, cal, ev, err := changeable(c)
	if err != nil {
		return nil, err
	}
	if b.Cancelled {
		return nil, newProblem(409, "bookingCancelled", c.say("eventCancelled"))
	}
	in.Zone = first(in.Zone, b.Zone)
	if _, known := loadZone(in.Zone); !known {
		return nil, fieldProblem(c, map[string]string{"zone": c.say("unknownZone")})
	}
	if in.StartMs == b.Start*1000 { // there already: the same answer to a repeated request
		return object{"item": b.publicView(c, p)}, nil
	}
	if err = stillFree(c, p, in.StartMs, b); err != nil {
		return nil, err
	}
	asOwner(c, p)
	c.user.Name = b.Guest
	moved := copyObject(ev)
	bump(c, moved)
	setEventTime(moved, p.Zone, in.StartMs/1000, p.Minutes)
	people, others := []object{}, []string{}
	for _, a := range objects(ev["attendees"]) {
		person := copyObject(a)
		if a["organizer"] != true && a["resource"] != true && str(a["email"]) != b.Email {
			person["responseStatus"] = "needsAction"
			others = append(others, str(a["email"]))
		}
		people = append(people, person)
	}
	moved["attendees"] = people
	if err = placeEvent(c, p, cal, moved); err != nil {
		return nil, err
	}
	if _, err = c.tx.Exec("UPDATE bookings SET guest_zone=? WHERE id=?", in.Zone, b.ID); err != nil {
		return nil, err
	}
	before := editorView(c, cal, ev)["start"]
	b.Start, b.End, b.Zone = in.StartMs/1000, in.StartMs/1000+int64(p.Minutes)*60, in.Zone
	title := columnsOf(cal, moved).summary
	if err = c.audit("event.update", "event", b.EventID, "Moved "+title, object{"changes": []object{{"field": "start", "from": before, "to": editorView(c, cal, moved)["start"]}}}); err != nil {
		return nil, err
	}
	for _, email := range others {
		if err = notifyCode(c, email, "event.timeChanged", b.EventID, b.Start, object{"title": title, "calendarId": cal.ID, "by": b.Guest}); err != nil {
			return nil, err
		}
	}
	if err = tellOwner(c, p, b, columnsOf(cal, moved).organizer, "booking.move", "booking.moved"); err != nil {
		return nil, err
	}
	return object{"item": b.publicView(c, p)}, nil
}
