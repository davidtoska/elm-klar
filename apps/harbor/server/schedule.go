package main

import (
	"database/sql"
	"encoding/json"
	"fmt"
	"strings"
	"time"
	_ "time/tzdata"
)

// The schedule (H29): what may be booked when. A booking is a record of kind `bookings` with one row
// in booking_slots; a move keeps the old one as `superseded`, taking a job off the plan keeps it as
// `cancelled`. Every refusal of a time or a team is 422 `bookingConflict` and names what is in the way.

const minimumBooking = 30 * time.Minute

type workWindow struct {
	Weekday int `json:"weekday"` // 1 is Monday
	From    int `json:"from"`    // minutes from midnight
	To      int `json:"to"`
}

type resourceRow struct {
	ID        string       `json:"id"`
	Name      string       `json:"name"`
	Kind      string       `json:"kind"`
	Warehouse string       `json:"warehouse"`
	Hours     []workWindow `json:"hours"`
	// Minutes in the asked range: what is booked, and what the working hours give (holidays left out).
	Booked    int64 `json:"booked"`
	Available int64 `json:"available"`
}

func scanResource(rows *sql.Rows) (*resourceRow, error) {
	r := &resourceRow{}
	var hours string
	if e := rows.Scan(&r.ID, &r.Name, &r.Kind, &r.Warehouse, &hours); e != nil {
		return nil, e
	}
	return r, json.Unmarshal([]byte(hours), &r.Hours)
}

func resourcesOf(db DB, org string) ([]*resourceRow, error) {
	rows, e := db.Query(`SELECT id,name,kind,warehouse,hours FROM resources WHERE org=? ORDER BY CASE kind WHEN 'team' THEN 0 ELSE 1 END,name`, org)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := []*resourceRow{}
	for rows.Next() {
		r, e := scanResource(rows)
		if e != nil {
			return nil, e
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (r *resourceRow) covers(start, end time.Time) bool {
	from, to := minuteOf(start), minuteOf(start)+int(end.Sub(start)/time.Minute)
	for _, h := range r.Hours {
		if h.Weekday == isoWeekday(start) && from >= h.From && to <= h.To {
			return true
		}
	}
	return false
}

func isoWeekday(t time.Time) int { return (int(t.Weekday())+6)%7 + 1 }
func minuteOf(t time.Time) int   { return t.Hour()*60 + t.Minute() }
func clockText(minutes int) string {
	return fmt.Sprintf("%02d:%02d", minutes/60, minutes%60)
}

func bookingConflict(field, message string) error {
	return &Problem{Status: 422, Code: "bookingConflict", Message: message, Fields: map[string]string{field: message}}
}

// jobPlace is where and for which order a work item is done: the order it names, or the order of its
// project, with the site of the item or else of the order's first line.
type jobPlace struct {
	order  Record
	city   string
	site   Object
	siteID string
}

func placeOf(db DB, r Record) (jobPlace, error) {
	var p jobPlace
	id := str(r.Data, "order")
	if id == "" && r.Parent != "" {
		parent, e := getRecord(db, r.Org, r.Parent)
		if e != nil {
			return p, e
		}
		if parent.Kind == "projects" {
			id = firstString2(str(parent.Data, "order"), parent.Parent)
		}
	}
	if id == "" {
		return p, nil
	}
	order, e := getRecord(db, r.Org, id)
	if e != nil || order.Kind != "orders" {
		return p, e
	}
	p.order, p.siteID = order, str(r.Data, "site")
	if lines := objects(order.Data, "lines"); p.siteID == "" && len(lines) > 0 {
		p.siteID = str(lines[0], "site")
	}
	customer, e := getRecord(db, r.Org, order.Customer)
	if e != nil {
		return p, e
	}
	address, _ := customer.Data["address"].(map[string]any)
	p.city = str(address, "city")
	for _, site := range objects(customer.Data, "sites") {
		if str(site, "id") == p.siteID {
			p.site = site
		}
	}
	return p, nil
}

// earliest is the day the last planned delivery to the site is due, "" when none is under way.
func (p jobPlace) earliest(db DB) (string, error) {
	if p.order.ID == "" {
		return "", nil
	}
	var day sql.NullString
	e := db.QueryRow(`SELECT max(date) FROM records WHERE org=? AND kind='shipments' AND parent=? AND json_extract(data,'$.site')=? AND status NOT IN ('delivered','cancelled')`, p.order.Org, p.order.ID, p.siteID).Scan(&day)
	return day.String, e
}

// access checks the site's days and hours. A site from before H5 has only the text.
func (p jobPlace) access(start, end time.Time) error {
	if p.site == nil || str(p.site, "access") == "" {
		return nil
	}
	days, from, to, ok := parseAccess(str(p.site, "access"))
	if !ok {
		return nil
	}
	inside := false
	for _, d := range days {
		inside = inside || d == isoWeekday(start)
	}
	last := minuteOf(start) + int(end.Sub(start)/time.Minute)
	if inside && minuteOf(start) >= from && last <= to {
		return nil
	}
	return bookingConflict("start", sayf("%s can only be visited %s.", "%s kan bare besøkes %s.", str(p.site, "name"), str(p.site, "access")))
}

// bookingTimes reads the two moments of a command in the zone it names.
func bookingTimes(f map[string]string) (start, end time.Time, zone *time.Location, e error) {
	if zone, e = time.LoadLocation(firstString2(f["zone"], "Europe/Oslo")); e != nil {
		return start, end, nil, invalid("zone", say("Choose an IANA time zone.", "Velg en IANA-tidssone."))
	}
	moment := func(key, wrong string) (time.Time, error) {
		t, e := time.Parse(time.RFC3339, f[key])
		if e != nil {
			return t, invalid(key, wrong)
		}
		// A time in UTC names one moment; any other offset must be the zone's own there.
		_, offset := t.Zone()
		_, actual := t.In(zone).Zone()
		if offset != actual && !strings.HasSuffix(f[key], "Z") {
			return t, invalid(key, say("The explicit UTC offset does not match this zone at that instant.", "Avviket fra UTC stemmer ikke med denne tidssonen på det tidspunktet."))
		}
		return t.In(zone), nil
	}
	if start, e = moment("start", say("Use an ISO timestamp with an explicit UTC offset.", "Bruk et ISO-tidspunkt med avvik fra UTC.")); e != nil {
		return
	}
	if end, e = moment("end", say("Use an ISO timestamp with an explicit UTC offset.", "Bruk et ISO-tidspunkt med avvik fra UTC.")); e != nil {
		return
	}
	if end.Sub(start) < minimumBooking || end.Sub(start) > 24*time.Hour {
		e = invalid("end", say("End must be at least 30 minutes after start, within 24 hours.", "Slutten må være minst 30 minutter etter starten og innen 24 timer."))
	}
	return
}

// book places a work item (`book`), or moves its booking (`rebook`). The team's hours and the public
// holidays can be set aside by a manager who gives a reason; the site, the goods and the team's other
// work cannot.
func (o Operation) book(r Record) (Record, error) {
	f := o.command.Fields
	start, end, zone, e := bookingTimes(f)
	if e != nil {
		return r, e
	}
	old, e := recordsWhere(o.db, `org=? AND kind='bookings' AND status='scheduled' AND parent=?`, r.Org, r.ID)
	if e != nil {
		return r, e
	}
	if o.command.Action == "rebook" && len(old) == 0 {
		return r, fail(409, "transition", say("This work item has no booking to move. Book it first.", "Oppgaven har ingen bestilling å flytte. Bestill den først."))
	}
	resources, e := resourcesOf(o.db, r.Org)
	if e != nil {
		return r, e
	}
	var resource *resourceRow
	for _, x := range resources {
		if x.ID == f["resource"] {
			resource = x
		}
	}
	if resource == nil {
		return r, invalid("resource", say("Choose one of the organisation's teams or vans.", "Velg et av organisasjonens lag eller en varebil."))
	}
	if start.Before(clock()) {
		return r, invalid("start", say("This time has passed. Choose a time from now on.", "Tidspunktet har passert. Velg et tidspunkt fra nå av."))
	}
	reason := strings.TrimSpace(f["reason"])
	override := o.actor.Role == "manager" && reason != ""
	day := start.Format("2006-01-02")
	outside := ""
	if name := holidays(start.Year())[day]; name != "" {
		outside = sayf("%s is a public holiday (%s).", "%s er en helligdag (%s).", day, say(name, holidayNamesNb[name]))
	} else if !resource.covers(start, end) {
		outside = sayf("%s does not work then: %s.", "%s arbeider ikke da: %s.", resource.Name, resource.hoursOn(isoWeekday(start)))
	}
	if outside != "" && !override {
		return r, bookingConflict("start", outside+say(" A manager can book it with a reason.", " En leder kan bestille det med en begrunnelse."))
	}
	place, e := placeOf(o.db, r)
	if e != nil {
		return r, e
	}
	if e = place.access(start, end); e != nil {
		return r, e
	}
	earliest, e := place.earliest(o.db)
	if e != nil {
		return r, e
	}
	if earliest != "" && day < earliest {
		return r, bookingConflict("start", sayf("The goods are planned for delivery on %s. Book the work for that day or later.", "Varene er planlagt levert %s. Bestill arbeidet den dagen eller senere.", earliest))
	}
	var other string
	var from, to int64
	e = o.db.QueryRow(`SELECT w.title,b.start_ms,b.end_ms FROM booking_slots b JOIN records w ON w.id=b.work_item WHERE b.org=? AND b.resource=? AND b.active=1 AND b.work_item<>? AND b.start_ms<? AND b.end_ms>? ORDER BY b.start_ms LIMIT 1`,
		r.Org, resource.ID, r.ID, end.UnixMilli(), start.UnixMilli()).Scan(&other, &from, &to)
	if e == nil {
		return r, bookingConflict("start", sayf("%s is already booked %s-%s for %s.", "%s er alt bestilt %s-%s til %s.", resource.Name, time.UnixMilli(from).In(zone).Format("2006-01-02 15:04"), time.UnixMilli(to).In(zone).Format("15:04"), other))
	} else if e != sql.ErrNoRows {
		return r, e
	}
	// Superseding retains the old appointment in history instead of deleting it.
	for _, b := range old {
		b.Status = "superseded"
		if e = o.save(&b); e != nil {
			return r, e
		}
	}
	data := Object{"resource": resource.ID, "start": start.UTC().Format(time.RFC3339), "end": end.UTC().Format(time.RFC3339), "zone": zone.String(), "owner": str(r.Data, "owner")}
	if reason != "" {
		data["reason"] = reason
	}
	if outside != "" {
		data["override"] = outside
	}
	booking, e := o.add("bookings", joined(titleAppointment, r.Title), "scheduled", r.ID, r.Customer, "", data)
	if e != nil {
		return r, e
	}
	r.Data["booking"] = booking.ID
	delete(r.Data, "unbooked")
	return r, o.save(&r)
}

// unbook takes a work item off the plan: it goes back to the backlog.
func (o Operation) unbook(r Record) (Record, error) {
	old, e := recordsWhere(o.db, `org=? AND kind='bookings' AND status='scheduled' AND parent=?`, r.Org, r.ID)
	if e != nil {
		return r, e
	}
	if len(old) == 0 {
		return r, fail(409, "transition", say("This work item has no booking to cancel.", "Oppgaven har ingen bestilling å avbestille."))
	}
	for _, b := range old {
		b.Status = "cancelled"
		b.Data["reason"] = o.command.Fields["reason"]
		if e = o.save(&b); e != nil {
			return r, e
		}
	}
	delete(r.Data, "booking")
	r.Data["unbooked"] = 1
	return r, o.save(&r)
}

func (r *resourceRow) hoursOn(weekday int) string {
	for _, h := range r.Hours {
		if h.Weekday == weekday {
			return say("the hours that day are ", "arbeidstiden den dagen er ") + clockText(h.From) + "-" + clockText(h.To)
		}
	}
	return say("it is a day off", "det er en fridag")
}

// backlogSQL is the work the schedule still has to place: installations, and what was taken off the
// plan, without an active booking.
const backlogSQL = `((json_extract(data,'$.installation')=1 OR json_extract(data,'$.unbooked')=1) AND status NOT IN ('done','cancelled') AND NOT EXISTS (SELECT 1 FROM booking_slots b WHERE b.org=records.org AND b.work_item=records.id AND b.active=1))`

func (c *Ctx) scheduleReader() error {
	if external(c.a) {
		return fail(403, "forbidden", say("The schedule is for the people of the organisation.", "Timeplanen er for organisasjonens egne folk."))
	}
	return nil
}

// schedule answers GET P/schedule: the slots of a range of days with the teams and vans,
// their hours, and what of them is booked.
func (c *Ctx) schedule() (any, error) {
	if e := c.scheduleReader(); e != nil {
		return nil, e
	}
	zone, e := time.LoadLocation("Europe/Oslo")
	if e != nil {
		return nil, e
	}
	q := c.r.URL.Query()
	first, e := time.ParseInLocation("2006-01-02", q.Get("from"), zone)
	if e != nil {
		return nil, invalid("from", say("Use a date as YYYY-MM-DD.", "Bruk en dato på formen ÅÅÅÅ-MM-DD."))
	}
	last, e := time.ParseInLocation("2006-01-02", q.Get("to"), zone)
	if e != nil || last.Before(first) || last.After(first.AddDate(0, 0, 41)) {
		return nil, invalid("to", say("Use a date as YYYY-MM-DD, at most 42 days from the first.", "Bruk en dato på formen ÅÅÅÅ-MM-DD, høyst 42 dager fra den første."))
	}
	until := last.AddDate(0, 0, 1)
	resources, e := resourcesOf(c.db, c.a.Org)
	if e != nil {
		return nil, e
	}
	wanted := map[string]bool{}
	for _, id := range strings.Split(q.Get("resources"), ",") {
		if id != "" {
			wanted[id] = true
		}
	}
	byID := map[string]*resourceRow{}
	for _, r := range resources {
		byID[r.ID] = r
		for d := first; d.Before(until); d = d.AddDate(0, 0, 1) {
			if holidays(d.Year())[d.Format("2006-01-02")] != "" {
				continue
			}
			for _, h := range r.Hours {
				if h.Weekday == isoWeekday(d) {
					r.Available += int64(h.To - h.From)
				}
			}
		}
	}
	free := []Object{}
	for d := first; d.Before(until); d = d.AddDate(0, 0, 1) {
		if name := holidays(d.Year())[d.Format("2006-01-02")]; name != "" {
			free = append(free, Object{"date": d.Format("2006-01-02"), "name": name, "nameNb": holidayNamesNb[name]})
		}
	}
	rows, e := c.db.Query(`SELECT b.booking,b.resource,b.start_ms,b.end_ms,r.status,w.id,w.title,w.revision,w.status,coalesce(k.title,'')
FROM booking_slots b JOIN records r ON r.id=b.booking JOIN records w ON w.id=b.work_item LEFT JOIN records k ON k.id=w.customer
WHERE b.org=? AND b.start_ms<? AND b.end_ms>? AND r.status IN ('scheduled','done') ORDER BY b.start_ms,b.booking`, c.a.Org, until.UnixMilli(), first.UnixMilli())
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	items := []Object{}
	for rows.Next() {
		var id, resource, status, work, title, workStatus, customer string
		var from, to int64
		var revision int
		if e = rows.Scan(&id, &resource, &from, &to, &status, &work, &title, &revision, &workStatus, &customer); e != nil {
			return nil, e
		}
		if r := byID[resource]; r != nil {
			r.Booked += (min(to, until.UnixMilli()) - max(from, first.UnixMilli())) / 60000
		}
		if len(wanted) > 0 && !wanted[resource] {
			continue
		}
		items = append(items, Object{"id": id, "resource": resource, "start": from, "end": to, "status": status, "workItem": work, "title": title, "revision": revision, "workStatus": workStatus, "customerTitle": customer})
	}
	return Object{"items": items, "resources": resources, "holidays": free, "snapshot": now()}, rows.Err()
}

// backlog answers GET P/schedule/backlog, the job due first at the top.
func (c *Ctx) backlog() (any, error) {
	if e := c.scheduleReader(); e != nil {
		return nil, e
	}
	records, e := recordsWhere(c.db, `org=? AND kind='work-items' AND `+backlogSQL+` ORDER BY date,id LIMIT 200`, c.a.Org)
	if e != nil {
		return nil, e
	}
	items := []Object{}
	for _, r := range records {
		place, e := placeOf(c.db, r)
		if e != nil {
			return nil, e
		}
		earliest, e := place.earliest(c.db)
		if e != nil {
			return nil, e
		}
		title := ""
		if r.Customer != "" {
			customer, e := getRecord(c.db, r.Org, r.Customer)
			if e != nil {
				return nil, e
			}
			title = customer.Title
		}
		hours := num(r.Data, "hours")
		if hours == 0 {
			hours = 2
		}
		items = append(items, Object{"id": r.ID, "title": r.Title, "revision": r.Revision, "status": r.Status, "due": str(r.Data, "due"), "hours": hours,
			"order": place.order.ID, "orderNumber": place.order.numberIn(c.db), "customerTitle": title,
			"site": str(place.site, "name"), "city": place.city, "access": str(place.site, "access"), "earliest": earliest})
	}
	return Object{"items": items, "total": len(items), "snapshot": now()}, nil
}
