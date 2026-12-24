package main

// N15c, COMMON 1.17: simulated activity. With --simulate one thing happens every interval that a
// real company would do: a colleague answers, invites, moves a meeting, books a room, asks for an
// approval room or sets days away. Every step goes through the handler a person would use, so every
// rule holds, in one transaction, with "System" as the actor in the audit log. The fixtures of the
// demo script and anything changed in the last ten minutes are left alone.

import (
	"cmp"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"log"
	"math/rand/v2"
	"net/http"
	"net/url"
	"strings"
	"time"
)

const (
	systemActor    = "system"
	restMillis     = 600_000   // a changed record rests this long before the ticker touches it
	fartherDays    = 14        // new meetings stay clear of the demo week
	waitingLimit   = 25        // unanswered invitations a persona may have before no more arrive
	requestLimit   = 30        // waiting room requests
	absenceLimit   = 40        // days away the ticker has set ahead
	maintainEvery  = time.Hour // horizon and old idempotency rows
	visitLimit     = 12        // bookings ahead on a page before no more visitors come
	awayNote       = "Back soon."
	untouchedRows  = "json_extract(e.record,'$.extendedProperties.private.seedTag') IS NULL AND NOT EXISTS (SELECT 1 FROM audit_log l WHERE l.at>? AND l.user_id<>'system' AND (l.entity_id=e.id OR (l.entity='calendar' AND l.user_id=e.calendar_id)))"
	simulatedZone  = "Europe/Oslo"
	idempotencyAge = 24 * time.Hour
)

var simulatedTitles = []string{"Budget check", "Supplier call", "Design review", "Handover", "Interview", "Contract review", "Safety walk", "Sprint demo", "Customer visit", "Hiring plan"}
var simulatedNotes = []string{"", "", "", "I will be a few minutes late.", "Please send the agenda first."}

// simulated tells a step from a person: it has the colleague as the user and System as the actor.
type simulated struct {
	a   *application
	tx  *sql.Tx
	now time.Time
	rng *rand.Rand
}

// errNothing is a step that found nothing to do.
var errNothing = errors.New("nothing to do")

func (a *application) runTicker(ctx context.Context, every time.Duration) {
	seed := uint64(a.clock().UnixNano())
	rng := rand.New(rand.NewPCG(seed, 17))
	ticker := time.NewTicker(every)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if _, err := a.watchDoors(a.clock()); err != nil && ctx.Err() == nil {
				log.Print("doors: ", err)
			}
			if _, err := a.simulateStep(ctx, a.clock(), rng); err != nil && ctx.Err() == nil {
				log.Print("ticker: ", err)
			}
		}
	}
}

// simulateStep does one thing and answers its name; "" when the thing chosen was not possible (a
// room is taken, nobody is left to ask), which changes nothing.
func (a *application) simulateStep(ctx context.Context, now time.Time, rng *rand.Rand) (string, error) {
	tx, err := a.store.db.BeginTx(ctx, nil)
	if err != nil {
		return "", err
	}
	defer tx.Rollback()
	s := &simulated{a: a, tx: tx, now: now, rng: rng}
	name, step := s.pick()
	newcomer, err := s.newcomer()
	if err != nil {
		return "", err
	}
	if newcomer != "" {
		name, step = "invite", func() error { return s.invite(newcomer) }
	}
	if err = step(); err != nil {
		var refused *Problem
		_, busy := asRoomBusy(err)
		if errors.Is(err, errNothing) || errors.As(err, &refused) || busy {
			return "", nil
		}
		return "", err
	}
	return name, tx.Commit()
}

func (s *simulated) pick() (string, func() error) {
	switch n := s.rng.IntN(100); {
	case n < 35:
		return "reply", s.reply
	case n < 55:
		return "invite", func() error { return s.invite(s.persona()) }
	case n < 70:
		return "move", s.move
	case n < 85:
		return "book", s.book
	case n < 93:
		return "request", s.request
	case n < 96:
		return "visit", s.visit
	default:
		return "away", s.away
	}
}

// as runs a handler the way the route table would for this person: with the person's role, and the
// permission checked.
func (s *simulated) as(who principal, permission string, params map[string]string, body object, h handler) error {
	if !who.can(permission) {
		return errNothing
	}
	raw, err := json.Marshal(body)
	if err != nil {
		return err
	}
	c := &Ctx{a: s.a, tx: s.tx, user: &who, actor: &principal{Email: systemActor, Name: "System"}, params: params, lang: "en", body: raw, key: newID(),
		r: &http.Request{Method: http.MethodPost, URL: &url.URL{Path: "/"}, Header: http.Header{}}}
	_, err = h(c)
	return err
}

// one reads a random row of a query. The query ends in a stable ORDER BY.
func (s *simulated) one(query string, args []any, into ...any) error {
	var n int
	if err := s.tx.QueryRow("SELECT COUNT(*) FROM ("+query+")", args...).Scan(&n); err != nil {
		return err
	}
	if n == 0 {
		return errNothing
	}
	return s.tx.QueryRow(query+" LIMIT 1 OFFSET ?", append(append([]any{}, args...), s.rng.IntN(n))...).Scan(into...)
}

func personaArgs() []any {
	args := []any{employeeEmail(4999)}
	for _, email := range personaEmails {
		args = append(args, email)
	}
	return args
}

var personaMarks = strings.TrimSuffix(strings.Repeat("?,", len(personaEmails)+1), ",")

// colleague is somebody with a calendar who is not one of the demo sign-ins.
func (s *simulated) colleague() (principal, error) {
	var p principal
	err := s.one(`SELECT w.email,w.name,w.role FROM work_employees w JOIN users u ON u.email=w.email JOIN calendars c ON c.id=w.email
WHERE w.active=1 AND w.role IN ('employee','manager') AND w.email NOT IN (`+personaMarks+`) ORDER BY w.email`, personaArgs(), &p.Email, &p.Name, &p.Role)
	return p, err
}

func (s *simulated) persona() string { return personaEmails[s.rng.IntN(len(personaEmails))] }

// slot is a working hour some weeks ahead, as a wall clock in Oslo.
func (s *simulated) slot() (start, end string) {
	day := s.now.In(location(simulatedZone)).AddDate(0, 0, fartherDays+s.rng.IntN(14))
	for day.Weekday() == time.Saturday || day.Weekday() == time.Sunday {
		day = day.AddDate(0, 0, 1)
	}
	at := time.Date(day.Year(), day.Month(), day.Day(), 9+s.rng.IntN(7), 30*s.rng.IntN(2), 0, 0, day.Location())
	return at.Format("2006-01-02T15:04"), at.Add(time.Duration(30+30*s.rng.IntN(2)) * time.Minute).Format("2006-01-02T15:04")
}

func (s *simulated) title() string { return simulatedTitles[s.rng.IntN(len(simulatedTitles))] }

// reply: a guest answers a coming meeting of a demo persona, or of a colleague when none waits.
func (s *simulated) reply() error {
	var cal, id string
	var guest principal
	args := append([]any{s.now.Unix(), s.now.UnixMilli() - restMillis}, personaArgs()...)
	waiting := `SELECT e.calendar_id,e.id,w.email,w.name,w.role FROM event_attendees a JOIN events e ON e.calendar_id=a.calendar_id AND e.id=a.event_id
JOIN work_employees w ON w.email=a.email
WHERE a.response='needsAction' AND a.is_resource=0 AND e.status<>'cancelled' AND e.rrule='' AND e.start_utc>? AND ` + untouchedRows + `
 AND a.email NOT IN (` + personaMarks + `)`
	order := " ORDER BY e.calendar_id,e.id,a.email"
	err := s.one(waiting+" AND e.organizer IN ("+personaMarks+")"+order, append(args[:len(args):len(args)], personaArgs()...), &cal, &id, &guest.Email, &guest.Name, &guest.Role)
	if errors.Is(err, errNothing) {
		err = s.one(waiting+order, args, &cal, &id, &guest.Email, &guest.Name, &guest.Role)
	}
	if err != nil {
		return err
	}
	answer := "accepted"
	if n := s.rng.IntN(10); n > 7 {
		answer = "declined"
	} else if n > 5 {
		answer = "tentative"
	}
	return s.as(guest, "calendar.write", map[string]string{"cal": cal, "id": id}, object{"response": answer, "comment": simulatedNotes[s.rng.IntN(len(simulatedNotes))], "scope": "all"}, respondRoute)
}

// newcomer is the demo persona who signed in last, while nobody has invited them since: the bell of
// a presenter moves within a minute, whoever they are. "" when there is no such persona.
func (s *simulated) newcomer() (string, error) {
	var email string
	var since int64
	err := s.tx.QueryRow("SELECT email,created_utc FROM sessions WHERE email IN ("+personaMarks+") ORDER BY created_utc DESC,rowid DESC LIMIT 1", personaArgs()...).Scan(&email, &since)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	if err != nil {
		return "", err
	}
	var invited, waiting int
	err = s.tx.QueryRow("SELECT COUNT(*) FROM notifications WHERE recipient=? AND code='event.invited' AND created>=?", email, time.Unix(since, 0).UTC().Format("2006-01-02T15:04:05.000Z")).Scan(&invited)
	if err == nil {
		waiting, err = s.waiting(email)
	}
	if err != nil || invited > 0 || waiting >= waitingLimit {
		return "", err
	}
	return email, nil
}

// waiting counts the coming invitations a persona has not answered.
func (s *simulated) waiting(email string) (int, error) {
	var n int
	err := s.tx.QueryRow(`SELECT COUNT(*) FROM event_attendees a JOIN events e ON e.calendar_id=a.calendar_id AND e.id=a.event_id
WHERE a.email=? AND a.response='needsAction' AND e.status<>'cancelled' AND e.start_utc>?`, email, s.now.Unix()).Scan(&n)
	return n, err
}

// invite: a colleague invites a demo persona.
func (s *simulated) invite(persona string) error {
	who, err := s.colleague()
	if err != nil {
		return err
	}
	waiting, err := s.waiting(persona)
	if err != nil {
		return err
	}
	if waiting >= waitingLimit {
		return errNothing
	}
	start, end := s.slot()
	return s.as(who, "calendar.write", nil, object{"title": s.title(), "start": start, "end": end, "zone": simulatedZone, "guests": []object{{"email": persona}}}, createEventRoute)
}

// move: a meeting of a colleague starts half an hour earlier or later; the guests are asked again.
func (s *simulated) move() error {
	args := append([]any{s.now.Unix() + 86400, s.now.Unix() + 28*86400, s.now.UnixMilli() - restMillis}, personaArgs()...)
	var cal, id string
	var who principal
	if err := s.one(`SELECT e.calendar_id,e.id,w.email,w.name,w.role FROM events e JOIN work_employees w ON w.email=e.calendar_id
WHERE e.status='confirmed' AND e.rrule='' AND e.series_id='' AND e.all_day=0 AND e.event_type='default' AND e.organizer=e.calendar_id
 AND e.start_utc>? AND e.start_utc<? AND `+untouchedRows+` AND e.calendar_id NOT IN (`+personaMarks+`) ORDER BY e.calendar_id,e.id`, args, &cal, &id, &who.Email, &who.Name, &who.Role); err != nil {
		return err
	}
	c := &Ctx{a: s.a, tx: s.tx, user: &who, lang: "en"}
	calendar, err := calendarByID(s.tx, cal)
	if err != nil {
		return err
	}
	ev, err := eventByID(s.tx, cal, id)
	if err != nil || ev == nil || calendar == nil {
		return cmp.Or(err, errNothing)
	}
	view := editorView(c, calendar, ev)
	zone := str(view["zone"])
	from, ok1 := parseWall(str(view["start"]), zone)
	to, ok2 := parseWall(str(view["end"]), zone)
	if !ok1 || !ok2 {
		return errNothing
	}
	by := 30 * time.Minute
	if s.rng.IntN(2) == 0 {
		by = -by
	}
	if from.Add(by).Hour() < 8 || to.Add(by).Hour() >= 18 {
		by = -by
	}
	body := object{"start": from.Add(by).Format("2006-01-02T15:04"), "end": to.Add(by).Format("2006-01-02T15:04"), "scope": "all"}
	for _, key := range []string{"title", "zone", "location", "description", "visibility", "eventType", "version", "reminderMinutes"} {
		body[key] = view[key]
	}
	guests := []object{}
	for _, g := range objects(view["guests"]) {
		guests = append(guests, object{"email": g["email"], "optional": g["optional"]})
	}
	body["guests"] = guests
	return s.as(who, "calendar.write", map[string]string{"cal": cal, "id": id}, body, patchEventRoute)
}

// book: somebody takes a free room today or tomorrow. The room of the demo script is not taken.
func (s *simulated) book() error {
	var room, zone string
	if err := s.one(`SELECT r.id,s.zone FROM resources r JOIN sites s ON s.id=r.site_id WHERE r.active=1 AND r.policy='open'
 AND r.id NOT IN (SELECT a.email FROM events e JOIN event_attendees a ON a.calendar_id=e.calendar_id AND a.event_id=e.id
   WHERE a.is_resource=1 AND json_extract(e.record,'$.extendedProperties.private.seedTag')='demo:galdhopiggen') ORDER BY r.id`, nil, &room, &zone); err != nil {
		return err
	}
	who, err := s.colleague()
	if err != nil {
		return err
	}
	loc := location(zone)
	day := s.now.In(loc).AddDate(0, 0, s.rng.IntN(2))
	at := time.Date(day.Year(), day.Month(), day.Day(), 8+s.rng.IntN(9), 30*s.rng.IntN(2), 0, 0, loc)
	if at.Before(s.now.Add(10*time.Minute)) || day.Weekday() == time.Saturday || day.Weekday() == time.Sunday {
		return errNothing
	}
	return s.as(who, "calendar.write", nil, object{"title": s.title(), "start": at.Format("2006-01-02T15:04"), "end": at.Add(30 * time.Minute).Format("2006-01-02T15:04"),
		"zone": zone, "rooms": []string{room}}, createEventRoute)
}

// request: somebody asks for a room that facilities has to approve.
func (s *simulated) request() error {
	var waiting int
	if err := s.tx.QueryRow(`SELECT COUNT(*) FROM event_attendees a JOIN events e ON e.calendar_id=a.calendar_id AND e.id=a.event_id
WHERE a.is_resource=1 AND a.response='needsAction' AND e.status<>'cancelled' AND e.start_utc>?`, s.now.Unix()).Scan(&waiting); err != nil {
		return err
	}
	if waiting >= requestLimit {
		return errNothing
	}
	var room string
	if err := s.one("SELECT id FROM resources WHERE active=1 AND policy='approval' ORDER BY id", nil, &room); err != nil {
		return err
	}
	who, err := s.colleague()
	if err != nil {
		return err
	}
	start, end := s.slot()
	return s.as(who, "calendar.write", nil, object{"title": s.title(), "start": start, "end": end, "zone": simulatedZone, "rooms": []string{room}}, createEventRoute)
}

// away: a colleague sets one to three days out of office, some weeks ahead.
func (s *simulated) away() error {
	var set int
	if err := s.tx.QueryRow("SELECT COUNT(*) FROM events WHERE event_type='outOfOffice' AND status<>'cancelled' AND start_utc>? AND json_extract(record,'$.description')=?", s.now.Unix(), awayNote).Scan(&set); err != nil {
		return err
	}
	if set >= absenceLimit {
		return errNothing
	}
	who, err := s.colleague()
	if err != nil {
		return err
	}
	from := s.now.AddDate(0, 0, fartherDays+7+s.rng.IntN(40))
	to := from.AddDate(0, 0, s.rng.IntN(3))
	// Days away answer invitations: not those of the demo script, nor of a meeting just changed.
	var all, free int
	if err = s.tx.QueryRow(`SELECT COUNT(*),COALESCE(SUM(`+untouchedRows+`),0) FROM event_attendees a JOIN events e ON e.calendar_id=a.calendar_id AND e.id=a.event_id
JOIN occurrences o ON o.calendar_id=e.calendar_id AND o.event_id=e.id
WHERE a.email=? AND e.organizer<>a.email AND o.start_utc>? AND o.start_utc<?`, s.now.UnixMilli()-restMillis, who.Email, from.Unix()-86400, to.Unix()+2*86400).Scan(&all, &free); err != nil {
		return err
	}
	if all != free {
		return errNothing
	}
	return s.as(who, "calendar.write", nil, object{"from": from.Format("2006-01-02"), "to": to.Format("2006-01-02"), "note": awayNote}, setAwayRoute)
}

// visit: somebody from outside books a time on an open page, through the public route.
func (s *simulated) visit() error {
	var slug string
	if err := s.one(`SELECT p.slug FROM booking_pages p JOIN work_employees w ON w.email=p.owner_email WHERE p.active=1 AND w.active=1
 AND (SELECT COUNT(*) FROM bookings b JOIN events e ON e.calendar_id=b.calendar_id AND e.id=b.event_id WHERE b.page_id=p.id AND e.status<>'cancelled' AND e.start_utc>?)<? ORDER BY p.id`,
		[]any{s.now.Unix(), visitLimit}, &slug); err != nil {
		return err
	}
	page, err := publicPage(&Ctx{a: s.a, tx: s.tx, lang: "en", params: map[string]string{"slug": slug}})
	if err != nil {
		return err
	}
	from := s.now.AddDate(0, 0, fartherDays) // clear of the demo week, as the other steps
	free, err := pageSlots(s.tx, page, s.now, from.Unix(), from.AddDate(0, 0, fartherDays).Unix(), nil)
	if err != nil {
		return err
	}
	if len(free) == 0 {
		return errNothing
	}
	guest := seedGuests[s.rng.IntN(len(seedGuests))]
	return s.as(principal{Email: systemActor, Name: "System", Role: rAdmin}, "booking.manage", map[string]string{"slug": slug},
		object{"startMs": free[s.rng.IntN(len(free))] * 1000, "name": guest.name, "email": guest.email, "zone": guest.zone}, bookRoute)
}

// maintain keeps a server that runs for months sound: the horizon follows the clock and answers
// kept for a repeated write go after a day.
func (a *application) maintain() error {
	if _, err := a.store.extendHorizon(a.clock()); err != nil {
		return err
	}
	if _, err := a.store.db.Exec("DELETE FROM sessions WHERE created_utc<=?", a.sessionSince()); err != nil {
		return err
	}
	old := a.clock().Add(-idempotencyAge).UnixMilli()
	if _, err := a.store.db.Exec("DELETE FROM booking_replay WHERE at<?", old); err != nil {
		return err
	}
	_, err := a.store.db.Exec("DELETE FROM api_idempotency WHERE at<?", old)
	return err
}
