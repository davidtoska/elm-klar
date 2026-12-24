package main

// N11a: the rooms of a meeting. GET api/rooms/free, GET api/rooms/tree, and the room
// part of POST and PATCH api/events (R3 policy, R4 capacity; R2 lives in rooms_rule.go).

import (
	"database/sql"
	"encoding/json"
	"sort"
	"strconv"
	"strings"
)

func init() {
	baseRoutes = append(baseRoutes,
		route{kindRead, "GET", "/api/rooms/free", "room.read", roomsFreeRoute},
		route{kindRead, "GET", "/api/rooms/tree", "room.read", roomsTreeRoute})
}

type roomRow struct {
	ID, Name, SiteID, Site, Features, Policy, Departments string
	Floor, Capacity, MaxMinutes, MinNotice                int
}

func (r roomRow) view() object {
	features := []string{}
	for _, f := range strings.Split(r.Features, ",") {
		if f != "" {
			features = append(features, f)
		}
	}
	return object{"id": r.ID, "name": r.Name, "siteId": r.SiteID, "site": r.Site, "floor": r.Floor, "capacity": r.Capacity,
		"features": features, "policy": r.Policy}
}

// loadRooms reads the active rooms, optionally of one site, with at least `seats` seats and
// every feature listed.
func loadRooms(tx *sql.Tx, site string, seats int, features []string) ([]roomRow, error) {
	query := `SELECT r.id,r.name,r.site_id,s.name,r.floor,r.capacity,r.features,r.policy,r.departments,r.max_minutes,r.min_notice_minutes
FROM resources r JOIN sites s ON s.id=r.site_id WHERE r.active=1 AND r.capacity>=?`
	args := []any{seats}
	if site != "" {
		query += " AND r.site_id=?"
		args = append(args, site)
	}
	rows, err := tx.Query(query+" ORDER BY s.name,r.floor,r.name", args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []roomRow{}
	for rows.Next() {
		var r roomRow
		if err = rows.Scan(&r.ID, &r.Name, &r.SiteID, &r.Site, &r.Floor, &r.Capacity, &r.Features, &r.Policy, &r.Departments, &r.MaxMinutes, &r.MinNotice); err != nil {
			return nil, err
		}
		has := map[string]bool{}
		for _, f := range strings.Split(r.Features, ",") {
			has[f] = true
		}
		ok := true
		for _, f := range features {
			ok = ok && has[f]
		}
		if ok {
			out = append(out, r)
		}
	}
	return out, rows.Err()
}

func roomByID(tx *sql.Tx, id string) (*roomRow, error) { return oneRoom(tx, id, " AND r.active=1") }

// anyRoomByID finds a room that has been taken out of use too.
func anyRoomByID(tx *sql.Tx, id string) (*roomRow, error) { return oneRoom(tx, id, "") }

func oneRoom(tx *sql.Tx, id, only string) (*roomRow, error) {
	var r roomRow
	err := tx.QueryRow(`SELECT r.id,r.name,r.site_id,s.name,r.floor,r.capacity,r.features,r.policy,r.departments,r.max_minutes,r.min_notice_minutes
FROM resources r JOIN sites s ON s.id=r.site_id WHERE r.id=?`+only, id).
		Scan(&r.ID, &r.Name, &r.SiteID, &r.Site, &r.Floor, &r.Capacity, &r.Features, &r.Policy, &r.Departments, &r.MaxMinutes, &r.MinNotice)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	return &r, err
}

// roomBlocks are the bookings of the rooms inside [from, to), without the event given.
func roomBlocks(tx *sql.Tx, rooms []roomRow, from, to int64, exclCal, exclEvent string) (map[string][]busyBlock, error) {
	ids := make([]string, 0, len(rooms))
	for _, r := range rooms {
		ids = append(ids, r.ID)
	}
	blocks, err := busyOf(tx, ids, from, to)
	if err != nil {
		return nil, err
	}
	out := map[string][]busyBlock{}
	for _, b := range blocks {
		if b.CalendarID == exclCal && b.EventID == exclEvent && exclEvent != "" {
			continue
		}
		out[b.Principal] = append(out[b.Principal], b)
	}
	return out, nil
}

// freeRooms keeps the rooms that are free on every interval.
func freeRooms(tx *sql.Tx, rooms []roomRow, intervals [][2]int64, exclCal, exclEvent string) ([]roomRow, error) {
	if len(intervals) == 0 {
		return rooms, nil
	}
	from, to := intervals[0][0], intervals[0][1]
	for _, iv := range intervals {
		from, to = min(from, iv[0]), max(to, iv[1])
	}
	blocks, err := roomBlocks(tx, rooms, from, to, exclCal, exclEvent)
	if err != nil {
		return nil, err
	}
	free := []roomRow{}
	for _, r := range rooms {
		taken := false
		for _, b := range blocks[r.ID] {
			for _, iv := range intervals {
				if b.StartUTC < iv[1] && b.EndUTC > iv[0] {
					taken = true
				}
			}
		}
		if !taken {
			free = append(free, r)
		}
	}
	return free, nil
}

// msParam reads a moment of the query: Unix milliseconds, or a wall clock
// ("2027-03-10T10:00") in the zone given as zone=.
func msParam(c *Ctx, name string) (int64, bool) {
	text := c.r.URL.Query().Get(name)
	if strings.Contains(text, "T") {
		t, ok := parseWall(text, first(c.r.URL.Query().Get("zone"), "UTC"))
		return t.Unix(), ok
	}
	n, err := strconv.ParseInt(text, 10, 64)
	return n / 1000, err == nil && n > 0
}

func roomFilters(c *Ctx) (site string, seats int, features []string) {
	q := c.r.URL.Query()
	site = q.Get("site")
	seats, _ = strconv.Atoi(q.Get("seats"))
	for _, f := range strings.Split(q.Get("features"), ",") {
		if f = strings.TrimSpace(f); f != "" {
			features = append(features, f)
		}
	}
	return
}

// roomsFreeRoute: the rooms free for a time (from and to are Unix milliseconds).
func roomsFreeRoute(c *Ctx) (any, error) {
	from, ok1 := msParam(c, "from")
	to, ok2 := msParam(c, "to")
	if !ok1 || !ok2 || to <= from {
		return nil, fieldProblem(c, map[string]string{"from": c.say("dateRequired")})
	}
	site, seats, features := roomFilters(c)
	rooms, err := loadRooms(c.tx, site, seats, features)
	if err != nil {
		return nil, err
	}
	free, err := freeRooms(c.tx, rooms, [][2]int64{{from, to}}, "", "")
	if err != nil {
		return nil, err
	}
	items := []object{}
	for _, r := range free {
		items = append(items, r.view())
	}
	return object{"items": items, "total": len(items)}, nil
}

// roomsTreeRoute: every active room as Site > Floor > Room with busyUntil (ms) for the time.
func roomsTreeRoute(c *Ctx) (any, error) {
	from, ok1 := msParam(c, "from")
	to, ok2 := msParam(c, "to")
	if !ok1 || !ok2 || to <= from {
		return nil, fieldProblem(c, map[string]string{"from": c.say("dateRequired")})
	}
	rooms, err := loadRooms(c.tx, "", 0, nil)
	if err != nil {
		return nil, err
	}
	blocks, err := roomBlocks(c.tx, rooms, from, to, "", "")
	if err != nil {
		return nil, err
	}
	home := ""
	_ = c.tx.QueryRow("SELECT site_id FROM work_employees WHERE email=?", c.user.Email).Scan(&home)
	type floor struct {
		Floor int
		Rooms []object
	}
	type site struct {
		id, name string
		floors   []*floor
	}
	var sites []*site
	byID := map[string]*site{}
	for _, r := range rooms {
		s := byID[r.SiteID]
		if s == nil {
			s = &site{id: r.SiteID, name: r.Site}
			byID[r.SiteID], sites = s, append(sites, s)
		}
		var f *floor
		for _, candidate := range s.floors {
			if candidate.Floor == r.Floor {
				f = candidate
			}
		}
		if f == nil {
			f = &floor{Floor: r.Floor}
			s.floors = append(s.floors, f)
		}
		view := r.view()
		view["busyUntilMs"] = nil
		var until int64
		for _, b := range blocks[r.ID] {
			until = max(until, b.EndUTC)
		}
		if until > 0 {
			view["busyUntilMs"] = until * 1000
		}
		f.Rooms = append(f.Rooms, view)
	}
	sort.SliceStable(sites, func(i, j int) bool {
		if (sites[i].id == home) != (sites[j].id == home) {
			return sites[i].id == home
		}
		return sites[i].name < sites[j].name
	})
	out := []object{}
	for _, s := range sites {
		floors := []object{}
		for _, f := range s.floors {
			floors = append(floors, object{"floor": f.Floor, "rooms": f.Rooms})
		}
		out = append(out, object{"id": s.id, "name": s.name, "home": s.id == home, "floors": floors})
	}
	return object{"sites": out}, nil
}

// roomAttendees checks R3 and R4 for the rooms of a write and returns the room attendees
// of the record, the field problems and the warnings. keep are the existing room attendees
// of an edit that names no rooms.
func roomAttendees(c *Ctx, in *eventInput, startUTC, endUTC int64, heads int) (rooms []object, fields map[string]string, warnings []object, err error) {
	fields = map[string]string{}
	warnings = []object{}
	department := ""
	_ = c.tx.QueryRow("SELECT department FROM work_employees WHERE email=?", c.user.Email).Scan(&department)
	for i, id := range in.Rooms {
		key := "rooms." + strconv.Itoa(i)
		r, err := roomByID(c.tx, id)
		if err != nil {
			return nil, nil, nil, err
		}
		if r == nil {
			fields[key] = c.say("roomUnknown")
			continue
		}
		if r.Policy == "restricted" {
			allowed := false
			for _, d := range strings.Split(r.Departments, ",") {
				allowed = allowed || (d != "" && strings.EqualFold(strings.TrimSpace(d), department))
			}
			if !allowed {
				p := newProblem(403, "roomRestricted", c.say("roomRestricted", r.Name, r.Departments))
				p.Fields[key] = p.Message
				return nil, nil, nil, p
			}
		}
		if !in.AllDay {
			if r.MaxMinutes > 0 && (endUTC-startUTC)/60 > int64(r.MaxMinutes) {
				fields[key] = c.say("roomTooLong", r.MaxMinutes)
			}
			if r.MinNotice > 0 && startUTC-c.now().Unix() < int64(r.MinNotice)*60 {
				fields[key] = c.say("roomNotice", r.MinNotice)
			}
		}
		response := "accepted"
		if r.Policy == "approval" {
			response = "needsAction"
		}
		rooms = append(rooms, object{"email": r.ID, "displayName": r.Name, "resource": true, "responseStatus": response})
		if r.Capacity < heads {
			warnings = append(warnings, object{"code": "roomTooSmall", "message": c.say("roomTooSmall", r.Name, r.Capacity, heads), "room": r.ID})
		}
	}
	return rooms, fields, warnings, nil
}

// existingRooms are the room attendees of a stored record.
func existingRooms(ev object) []object {
	out := []object{}
	for _, p := range objects(ev["attendees"]) {
		if p["resource"] == true {
			out = append(out, p)
		}
	}
	return out
}

// roomsOfView lists the rooms of a record for the editor: id, name, response.
func roomsOfView(ev object) []object {
	out := []object{}
	for _, p := range existingRooms(ev) {
		out = append(out, object{"id": str(p["email"]), "name": str(p["displayName"]), "response": first(str(p["responseStatus"]), "needsAction")})
	}
	return out
}

// keepDecisions: an edit that leaves the time and the rule alone does not ask again for a room
// that was approved or declined.
func keepDecisions(rooms []object, ev, existing object) {
	if existing == nil {
		return
	}
	for _, field := range []string{"start", "end", "recurrence"} {
		a, _ := json.Marshal(ev[field])
		b, _ := json.Marshal(existing[field])
		if string(a) != string(b) {
			return
		}
	}
	for _, room := range rooms {
		for _, old := range existingRooms(existing) {
			if room["email"] == old["email"] && room["responseStatus"] == "needsAction" {
				keepReply(room, old)
			}
		}
	}
}

// attachRooms writes the rooms of a POST or PATCH into the record, after R1 (too far ahead),
// R3 and R4, and registers the plan R2 reads (skipRoomOn). The returned function removes
// the plan and must be called after putEvent. A PATCH that names no rooms keeps the old ones.
func attachRooms(c *Ctx, in *eventInput, ev, existing object, startUTC, endUTC int64, heads int) (warnings []object, release func(), err error) {
	release = func() {}
	warnings = []object{}
	if in.Rooms == nil {
		if existing != nil {
			if keep := existingRooms(existing); len(keep) > 0 {
				ev["attendees"] = append(objects(ev["attendees"]), keep...)
			}
		}
		return warnings, release, nil
	}
	seen := map[string]bool{}
	unique := in.Rooms[:0:0]
	for _, id := range in.Rooms {
		if !seen[id] {
			seen[id] = true
			unique = append(unique, id)
		}
	}
	in.Rooms = unique
	if len(in.Rooms) == 0 {
		return warnings, release, nil
	}
	if _, end, herr := horizonOf(c.tx); herr == nil && startUTC > end {
		p := newProblem(422, "tooFarAhead", c.say("tooFarAhead"))
		p.Fields["start"] = p.Message
		return nil, release, p
	}
	rooms, fields, warnings, err := roomAttendees(c, in, startUTC, endUTC, heads)
	if err != nil {
		return nil, release, err
	}
	if len(fields) > 0 {
		return nil, release, fieldProblem(c, fields)
	}
	keepDecisions(rooms, ev, existing)
	attendees := objects(ev["attendees"])
	if len(attendees) == 0 {
		organizer := obj(ev["organizer"])
		attendees = []object{{"email": str(organizer["email"]), "displayName": str(organizer["displayName"]), "organizer": true, "responseStatus": "accepted"}}
	}
	ev["attendees"] = append(attendees, rooms...)
	plan := &roomPlan{skip: map[string]bool{}}
	for _, d := range in.SkipRoomOn {
		plan.skip[d] = true
	}
	return warnings, planRooms(c.tx, plan), nil
}
