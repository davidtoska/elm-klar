package main

// N11b: the rooms as records. Everybody who reads rooms has the list, its file and the page of a
// room; `room.manage` adds, changes and takes rooms out of use. A room out of use disappears from
// the picker, the board and the suggestions, and keeps the bookings it has.

import (
	"crypto/rand"
	"database/sql"
	"encoding/csv"
	"encoding/hex"
	"fmt"
	"net/url"
	"strconv"
	"strings"
)

func init() {
	routes := []route{
		{kindRead, "GET", "/api/rooms", "room.read", roomsListRoute},
		{kindRead, "GET", "/api/rooms/export.csv", "room.read", roomsListCSVRoute},
		{kindRead, "GET", "/api/rooms/{id}", "room.read", roomDetailRoute},
		{kindWrite, "POST", "/api/rooms", "room.manage", createRoomRoute},
		{kindWrite, "PATCH", "/api/rooms/{id}", "room.manage", patchRoomRoute},
		{kindWrite, "POST", "/api/rooms/deactivate", "room.manage", deactivateRoomsRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

const (
	maxSeats       = 500
	lowestFloor    = -5
	highestFloor   = 200
	longestBooking = 24 * 60
	longestNotice  = 60 * 24 * 60
	comingDays     = 7
	historyRows    = 50
)

var (
	roomPolicies = []string{"open", "approval", "restricted"}
	roomFeatures = []string{"video", "screen", "whiteboard", "phone", "accessible"}
)

// roomRecord is a room as it is administered.
type roomRecord struct {
	roomRow
	Active  bool
	Version int
	Coming  int // booked dates in the next seven days
}

func csvList(text string) []string {
	out := []string{}
	for _, part := range strings.Split(text, ",") {
		if part != "" {
			out = append(out, part)
		}
	}
	return out
}

func (r roomRecord) detail() object {
	view := r.view()
	view["departments"], view["maxMinutes"], view["minNoticeMinutes"] = csvList(r.Departments), r.MaxMinutes, r.MinNotice
	view["active"], view["version"], view["bookingsNextDays"] = r.Active, r.Version, r.Coming
	return view
}

// roomRecordColumns counts the coming bookings of the page's rooms only: it is no sort.
func roomRecordColumns(c *Ctx) string {
	now := c.now().Unix()
	return fmt.Sprintf(`r.id,r.name,r.site_id,s.name,r.floor,r.capacity,r.features,r.policy,r.departments,r.max_minutes,r.min_notice_minutes,r.active,r.version,
(SELECT COUNT(*) FROM event_attendees a JOIN occurrences o ON o.calendar_id=a.calendar_id AND o.event_id=a.event_id
 WHERE a.email=r.id AND a.response='accepted' AND o.busy=1 AND o.start_utc>=%d AND o.start_utc<%d
 AND NOT EXISTS (SELECT 1 FROM occurrence_responses d WHERE d.calendar_id=o.calendar_id AND d.event_id=o.event_id AND d.original_start_utc=o.start_utc AND d.email=r.id AND d.response='declined'))`,
		now, now+comingDays*86400)
}

const roomRecordTables = "resources r JOIN sites s ON s.id=r.site_id"

func scanRoomRecord(row interface{ Scan(...any) error }) (roomRecord, error) {
	var r roomRecord
	err := row.Scan(&r.ID, &r.Name, &r.SiteID, &r.Site, &r.Floor, &r.Capacity, &r.Features, &r.Policy, &r.Departments, &r.MaxMinutes, &r.MinNotice, &r.Active, &r.Version, &r.Coming)
	return r, err
}

// roomsSpec: `minSeats` and `features` (every one of them) are rooms.go's own words, taken out of the
// query before the list contract reads it.
func roomsSpec(c *Ctx) (*listSpec, error) {
	l := &listSpec{columns: roomRecordColumns(c), from: roomRecordTables, defaultSort: "name", defaultDir: "asc", pk: "r.id",
		sorts:   map[string]string{"name": "fold(r.name)", "site": "s.name", "floor": "r.floor", "capacity": "r.capacity", "policy": "r.policy"},
		filters: map[string]filterSpec{"site": {column: "r.site_id"}, "policy": {column: "r.policy", allowed: roomPolicies}, "active": yesNoColumn("r.active=1")}}
	query := c.r.URL.Query()
	if q := strings.TrimSpace(query.Get("q")); q != "" {
		l.and(`fold(r.name) LIKE ? ESCAPE '\'`, likePattern(q))
	}
	if text := query.Get("minSeats"); text != "" {
		seats, err := strconv.Atoi(text)
		if err != nil || seats < 0 {
			return nil, fieldProblem(c, map[string]string{"minSeats": c.say("fieldInvalid")})
		}
		l.and("r.capacity>=?", seats)
	}
	for _, feature := range csvList(query.Get("features")) {
		if !oneOf(feature, roomFeatures) {
			return nil, fieldProblem(c, map[string]string{"features": c.say("fieldInvalid")})
		}
		l.and("(','||r.features||',') LIKE ?", "%,"+feature+",%")
	}
	for _, own := range []string{"q", "minSeats", "features"} {
		query.Del(own)
	}
	c.setQuery(query)
	return l, nil
}

func roomsPage(c *Ctx) (*Page, error) {
	spec, err := roomsSpec(c)
	if err != nil {
		return nil, err
	}
	return c.paged(spec, func(rows *sql.Rows) (any, error) { return scanRoomRecord(rows) })
}

func roomsListRoute(c *Ctx) (any, error) {
	page, err := roomsPage(c)
	if err != nil {
		return nil, err
	}
	for i, item := range page.Items {
		page.Items[i] = item.(roomRecord).detail()
	}
	return page, nil
}

// matchingRooms are all rooms of a list query, page by page.
func matchingRooms(c *Ctx, asked url.Values) ([]roomRecord, error) {
	out := []roomRecord{}
	for page := 1; ; page++ {
		query, _ := url.ParseQuery(asked.Encode())
		query.Set("pageSize", "200")
		query.Set("page", strconv.Itoa(page))
		c.setQuery(query)
		list, err := roomsPage(c)
		if err != nil {
			return nil, err
		}
		for _, item := range list.Items {
			out = append(out, item.(roomRecord))
		}
		if len(list.Items) == 0 || len(out) >= list.Total {
			return out, nil
		}
	}
}

func roomsListCSVRoute(c *Ctx) (any, error) {
	if err := c.require("export.csv"); err != nil {
		return nil, err
	}
	rooms, err := matchingRooms(c, c.r.URL.Query())
	if err != nil {
		return nil, err
	}
	var out strings.Builder
	out.WriteString("\xef\xbb\xbf")
	w := csv.NewWriter(&out)
	_ = w.Write([]string{c.say("csvName"), c.say("csvSite"), c.say("csvFloor"), c.say("csvSeats"), c.say("csvFeatures"), c.say("csvPolicy"), c.say("csvComing"), c.say("csvActive")})
	for _, r := range rooms {
		active := c.say("csvNo")
		if r.Active {
			active = c.say("csvYes")
		}
		_ = w.Write([]string{csvGuard(r.Name), csvGuard(r.Site), strconv.Itoa(r.Floor), strconv.Itoa(r.Capacity), c.wordsOf(featureWords, csvList(r.Features)), c.word(policyWords, r.Policy), strconv.Itoa(r.Coming), active})
	}
	w.Flush()
	c.w.Header().Set("Content-Type", "text/csv; charset=utf-8")
	c.w.Header().Set("Content-Disposition", `attachment; filename="rooms.csv"`)
	return &rawBody{data: []byte(out.String())}, nil
}

func roomRecordByID(c *Ctx, id string) (*roomRecord, error) {
	r, err := scanRoomRecord(c.tx.QueryRow("SELECT "+roomRecordColumns(c)+" FROM "+roomRecordTables+" WHERE r.id=?", id))
	if err == sql.ErrNoRows {
		return nil, newProblem(404, "notFound", c.say("notFound"))
	}
	return &r, err
}

// roomDetailRoute: the room, its bookings on `date` (today at its site without one) as the caller may
// see them, and for those who run the rooms or read the log what has been changed.
func roomDetailRoute(c *Ctx) (any, error) {
	r, err := roomRecordByID(c, c.params["id"])
	if err != nil {
		return nil, err
	}
	var zone string
	if err = c.tx.QueryRow("SELECT zone FROM sites WHERE id=?", r.SiteID).Scan(&zone); err != nil {
		return nil, err
	}
	loc := location(zone)
	day, _ := localDay(loc, c.now().Unix())
	if text := c.r.URL.Query().Get("date"); text != "" {
		var ok bool
		if day, ok = dayOfISO(text); !ok {
			return nil, fieldProblem(c, map[string]string{"date": c.say("fieldInvalid")})
		}
	}
	bookings, err := bookingsIn(c.tx, []string{r.ID}, wallInstant(loc, day, 0), wallInstant(loc, day+1, 0))
	if err != nil {
		return nil, err
	}
	accepted := bookings[:0] // a request that waits is on the board, not on the door
	for _, b := range bookings {
		if b.response == "accepted" {
			accepted = append(accepted, b)
		}
	}
	bookings = accepted
	items, err := viewBookings(c, bookings)
	if err != nil {
		return nil, err
	}
	for i, item := range items { // the clock on the wall of the room, for its page and its door sign
		for name, key := range map[string]string{"localStart": "startMs", "localEnd": "endMs"} {
			if at, ok := item[key].(int64); ok {
				_, second := localDay(loc, at/1000)
				item[name] = minuteText(second / 60)
			}
		}
		item["private"] = bookings[i].record["visibility"] == "private" || bookings[i].record["visibility"] == "confidential"
	}
	answer := object{"item": r.detail(), "date": isoOfDay(day), "zone": zone, "bookings": items, "history": []object{}}
	if c.require("room.manage") == nil || c.require("audit.read") == nil {
		if answer["history"], err = roomHistory(c, r.ID); err != nil {
			return nil, err
		}
	}
	return answer, nil
}

func roomHistory(c *Ctx, id string) ([]object, error) {
	rows, err := c.tx.Query("SELECT id,at,user_name,action,detail FROM audit_log WHERE entity='room' AND entity_id=? ORDER BY id DESC LIMIT ?", id, historyRows)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []object{}
	for rows.Next() {
		var row, at int64
		var name, action, detail string
		if err = rows.Scan(&row, &at, &name, &action, &detail); err != nil {
			return nil, err
		}
		out = append(out, object{"id": row, "atMs": at, "userName": name, "action": action, "changes": changesOf(detail)})
	}
	return out, rows.Err()
}

// roomInput is the whole record on POST, and what is changed on PATCH.
type roomInput struct {
	Name        *string   `json:"name"`
	SiteID      *string   `json:"siteId"`
	Floor       *int      `json:"floor"`
	Capacity    *int      `json:"capacity"`
	Features    *[]string `json:"features"`
	Policy      *string   `json:"policy"`
	Departments *[]string `json:"departments"`
	MaxMinutes  *int      `json:"maxMinutes"`
	MinNotice   *int      `json:"minNoticeMinutes"`
	Active      *bool     `json:"active"`
	Version     *int      `json:"version"`
}

// onto lays the input over a record and names every field that is wrong.
func (in roomInput) onto(c *Ctx, r roomRecord) (roomRecord, map[string]string, error) {
	fields := map[string]string{}
	if in.Name != nil {
		r.Name = strings.TrimSpace(*in.Name)
	}
	if in.SiteID != nil {
		r.SiteID = *in.SiteID
	}
	number := func(value *int, low, high int, name string, target *int) {
		if value != nil {
			*target = *value
		}
		if *target < low || *target > high {
			fields[name] = c.say("fieldRange", low, high)
		}
	}
	number(in.Floor, lowestFloor, highestFloor, "floor", &r.Floor)
	number(in.Capacity, 1, maxSeats, "capacity", &r.Capacity)
	number(in.MaxMinutes, 0, longestBooking, "maxMinutes", &r.MaxMinutes)
	number(in.MinNotice, 0, longestNotice, "minNoticeMinutes", &r.MinNotice)
	if in.Policy != nil {
		r.Policy = *in.Policy
	}
	if !oneOf(r.Policy, roomPolicies) {
		fields["policy"] = c.say("fieldInvalid")
	}
	if in.Features != nil {
		chosen := []string{}
		for _, feature := range roomFeatures { // in one order, each once
			if contains(*in.Features, feature) {
				chosen = append(chosen, feature)
			}
		}
		for _, feature := range *in.Features {
			if !oneOf(feature, roomFeatures) {
				fields["features"] = c.say("fieldInvalid")
			}
		}
		r.Features = strings.Join(chosen, ",")
	}
	if in.Departments != nil {
		r.Departments = strings.Join(*in.Departments, ",")
	}
	if r.Policy != "restricted" {
		r.Departments = ""
	} else if r.Departments == "" {
		fields["departments"] = c.say("roomDepartments")
	} else if in.Departments != nil {
		for _, department := range *in.Departments {
			var known int
			if err := c.tx.QueryRow("SELECT COUNT(*) FROM work_employees WHERE department=?", department).Scan(&known); err != nil {
				return r, nil, err
			}
			if known == 0 || strings.Contains(department, ",") {
				fields["departments"] = c.say("fieldInvalid")
			}
		}
	}
	if err := c.tx.QueryRow("SELECT name FROM sites WHERE id=?", r.SiteID).Scan(&r.Site); err == sql.ErrNoRows {
		fields["siteId"] = c.say("fieldInvalid")
	} else if err != nil {
		return r, nil, err
	}
	if !validName(r.Name) {
		fields["name"] = c.say("nameLength", nameLimit)
	} else {
		var taken int
		if err := c.tx.QueryRow("SELECT COUNT(*) FROM resources WHERE site_id=? AND fold(name)=fold(?) AND id<>?", r.SiteID, r.Name, r.ID).Scan(&taken); err != nil {
			return r, nil, err
		}
		if taken > 0 {
			fields["name"] = c.say("roomExists", r.Site)
		}
	}
	if in.Active != nil {
		r.Active = *in.Active
	}
	return r, fields, nil
}

// roomChanges are the fields in which two records differ, for the audit log.
func roomChanges(before, after roomRecord) []object {
	changes := []object{}
	add := func(field string, from, to any) {
		if from != to {
			changes = append(changes, object{"field": field, "from": from, "to": to})
		}
	}
	add("name", before.Name, after.Name)
	add("site", before.Site, after.Site)
	add("floor", before.Floor, after.Floor)
	add("capacity", before.Capacity, after.Capacity)
	add("features", before.Features, after.Features)
	add("policy", before.Policy, after.Policy)
	add("departments", before.Departments, after.Departments)
	add("maxMinutes", before.MaxMinutes, after.MaxMinutes)
	add("minNoticeMinutes", before.MinNotice, after.MinNotice)
	add("active", before.Active, after.Active)
	return changes
}

func createRoomRoute(c *Ctx) (any, error) {
	var in roomInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	r, fields, err := in.onto(c, roomRecord{roomRow: roomRow{Policy: "open"}, Active: true, Version: 1})
	if err != nil {
		return nil, err
	}
	if in.Floor == nil {
		fields["floor"] = c.say("fieldRequired")
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	raw := make([]byte, 6)
	if _, err = rand.Read(raw); err != nil {
		return nil, err
	}
	r.ID = "room-" + r.SiteID + "-" + hex.EncodeToString(raw) + "@rooms.example.test"
	if _, err = c.tx.Exec("INSERT INTO resources(id,name,site_id,floor,capacity,features,policy,departments,max_minutes,min_notice_minutes,active) VALUES(?,?,?,?,?,?,?,?,?,?,?)",
		r.ID, r.Name, r.SiteID, r.Floor, r.Capacity, r.Features, r.Policy, r.Departments, r.MaxMinutes, r.MinNotice, boolInt(r.Active)); err != nil {
		return nil, err
	}
	if err = c.audit("room.create", "room", r.ID, "Added "+r.Name, object{"changes": roomChanges(roomRecord{}, r)}); err != nil {
		return nil, err
	}
	c.status = 201
	return object{"item": r.detail()}, nil
}

func patchRoomRoute(c *Ctx) (any, error) {
	var in roomInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	before, err := roomRecordByID(c, c.params["id"])
	if err != nil {
		return nil, err
	}
	if in.Version == nil {
		return nil, fieldProblem(c, map[string]string{"version": c.say("versionRequired")})
	}
	if *in.Version != before.Version {
		conflict := newProblem(409, "conflict", c.say("conflict"))
		conflict.Current = before.detail()
		return nil, conflict
	}
	after, fields, err := in.onto(c, *before)
	if err != nil {
		return nil, err
	}
	if len(fields) > 0 {
		return nil, fieldProblem(c, fields)
	}
	changes := roomChanges(*before, after)
	if len(changes) == 0 {
		return object{"item": before.detail()}, nil
	}
	if _, err = c.tx.Exec("UPDATE resources SET name=?,site_id=?,floor=?,capacity=?,features=?,policy=?,departments=?,max_minutes=?,min_notice_minutes=?,active=?,version=version+1 WHERE id=?",
		after.Name, after.SiteID, after.Floor, after.Capacity, after.Features, after.Policy, after.Departments, after.MaxMinutes, after.MinNotice, boolInt(after.Active), after.ID); err != nil {
		return nil, err
	}
	if err = c.audit("room.update", "room", after.ID, "Changed "+after.Name, object{"changes": changes}); err != nil {
		return nil, err
	}
	if before, err = roomRecordByID(c, after.ID); err != nil {
		return nil, err
	}
	return object{"item": before.detail()}, nil
}

// deactivateRoomsRoute takes rooms out of use: those named, or all that match the list's query but
// `except`. Rooms that are out of use already are passed over.
func deactivateRoomsRoute(c *Ctx) (any, error) {
	var in struct {
		IDs    []string `json:"ids"`
		Query  *string  `json:"query"`
		Except []string `json:"except"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	rooms := []roomRecord{}
	switch {
	case in.Query != nil:
		asked, err := url.ParseQuery(strings.TrimPrefix(*in.Query, "?"))
		if err != nil {
			return nil, fieldProblem(c, map[string]string{"query": c.say("fieldInvalid")})
		}
		all, err := matchingRooms(c, asked)
		if err != nil {
			return nil, err
		}
		for _, r := range all {
			if !contains(in.Except, r.ID) {
				rooms = append(rooms, r)
			}
		}
	case len(in.IDs) == 0 || len(in.IDs) > 500:
		return nil, fieldProblem(c, map[string]string{"ids": c.say("fieldRequired")})
	default:
		seen := map[string]bool{}
		for _, id := range in.IDs {
			if seen[id] {
				continue
			}
			seen[id] = true
			r, err := roomRecordByID(c, id)
			if err != nil {
				return nil, err
			}
			rooms = append(rooms, *r)
		}
	}
	count := 0
	for _, r := range rooms {
		if !r.Active {
			continue
		}
		if _, err := c.tx.Exec("UPDATE resources SET active=0,version=version+1 WHERE id=?", r.ID); err != nil {
			return nil, err
		}
		if err := c.audit("room.update", "room", r.ID, "Took "+r.Name+" out of use", object{"changes": []object{{"field": "active", "from": true, "to": false}}}); err != nil {
			return nil, err
		}
		count++
	}
	return object{"count": count}, nil
}
