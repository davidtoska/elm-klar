package main

// N18b: the two reports and the use of one room, by the definitions of plan section 6. A meeting
// is a timed, busy occurrence with at least one guest who is no room; focus blocks and days away
// are none. It counts for the department of its organiser, in the week of its own local date, and
// "people" are the organiser and the guests. Bookable time of a room is the company's working
// hours on the working days of its site, without that site's holidays; booked time is the busy time
// of the room inside those hours, overlaps once.

import (
	"encoding/csv"
	"fmt"
	"math"
	"strconv"
	"strings"
)

func init() {
	routes := []route{
		{kindRead, "GET", "/api/reports/meetings", "report.read", meetingsReportRoute},
		{kindRead, "GET", "/api/reports/meetings.csv", "report.read", meetingsCSVRoute},
		{kindRead, "GET", "/api/reports/rooms", "report.read", roomsReportRoute},
		{kindRead, "GET", "/api/reports/rooms.csv", "report.read", roomsCSVRoute},
		{kindRead, "GET", "/api/rooms/{id}/utilisation", "room.read", roomUtilisationRoute},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

const (
	maxReportDays = 366
	maxHeatWeeks  = 53
)

// reportDays are the first and the last day asked for, both counted.
func reportDays(c *Ctx) (int, int, error) {
	query, fields := c.r.URL.Query(), map[string]string{}
	from, okFrom := dayOfISO(query.Get("from"))
	to, okTo := dayOfISO(query.Get("to"))
	switch {
	case !okFrom:
		fields["from"] = c.say("reportDate")
	case !okTo:
		fields["to"] = c.say("reportDate")
	case to < from:
		fields["to"] = c.say("rangeOrder")
	case to-from+1 > maxReportDays:
		fields["to"] = c.say("reportTooLong", maxReportDays)
	default:
		return from, to, nil
	}
	return 0, 0, fieldProblem(c, fields)
}

// isoWeekStart is the first day of the ISO week of a day; day 0 is a Thursday.
func isoWeekStart(day int) int { return day - weekdayOfDay(day) + 1 }

func oneDecimal(value float64) float64 { return math.Round(value*10) / 10 }

type departmentLoad struct {
	Name                                         string
	People, Meetings, Repeating, Attendees, Mins int64
	WeekMins                                     []int64
}

type meetingsReport struct {
	from, to    int
	weeks       []string
	departments []string
	items       []*departmentLoad
}

func (r meetingsReport) weeksLong() float64 { return float64(r.to-r.from+1) / 7 }

func (r meetingsReport) hoursPerPersonWeek(d *departmentLoad) float64 {
	if d.People == 0 {
		return 0
	}
	return math.Round(float64(d.Mins)/60/float64(d.People)/r.weeksLong()*100) / 100
}

func share(part, whole int64) float64 {
	if whole == 0 {
		return 0
	}
	return math.Round(float64(part)/float64(whole)*1000) / 1000
}

func average(sum, count int64) float64 {
	if count == 0 {
		return 0
	}
	return oneDecimal(float64(sum) / float64(count))
}

// The parameters are the widened range (?1, ?2) and the first and last local date (?3, ?4). Only
// events that reach into the range are counted for guests: until_utc is the end of the last date
// of a single event, and has no end for a series.
const meetingLoadSQL = `WITH m AS MATERIALIZED (
 SELECT e.calendar_id,e.id,COALESCE(w.department,'') AS department,(e.rrule<>'' OR e.series_id<>'') AS repeating,
  (SELECT COUNT(*) FROM event_attendees a WHERE a.calendar_id=e.calendar_id AND a.event_id=e.id AND a.is_resource=0 AND a.email<>e.organizer) AS guests
 FROM events e LEFT JOIN work_employees w ON w.email=e.organizer
 WHERE e.start_utc<?2 AND e.until_utc>=?1 AND e.all_day=0 AND e.event_type NOT IN ('focus','outOfOffice') AND e.attendee_count>0)
SELECT m.department,o.local_date,COUNT(*),SUM(o.end_utc-o.start_utc),SUM(m.repeating),SUM(m.guests+1)
FROM occurrences o CROSS JOIN m ON m.calendar_id=o.calendar_id AND m.id=o.event_id
WHERE o.start_utc>=?1 AND o.start_utc<?2 AND o.local_date BETWEEN ?3 AND ?4 AND o.busy=1 AND o.all_day=0 AND m.guests>0
GROUP BY 1,2`

func meetingsReportOf(c *Ctx) (*meetingsReport, error) {
	from, to, err := reportDays(c)
	if err != nil {
		return nil, err
	}
	r := &meetingsReport{from: from, to: to, weeks: []string{}, departments: []string{}}
	firstWeek := isoWeekStart(from)
	for day := firstWeek; day <= to; day += 7 {
		r.weeks = append(r.weeks, isoOfDay(day))
	}
	byName, wanted := map[string]*departmentLoad{}, c.r.URL.Query().Get("department")
	add := func(name string, people int64) *departmentLoad {
		d := &departmentLoad{Name: name, People: people, WeekMins: make([]int64, len(r.weeks))}
		byName[name], r.items = d, append(r.items, d)
		return d
	}
	people, err := c.tx.Query("SELECT department,SUM(active=1 AND has_calendar=1) FROM work_employees GROUP BY department ORDER BY department")
	if err != nil {
		return nil, err
	}
	defer people.Close()
	for people.Next() {
		var name string
		var count int64
		if err = people.Scan(&name, &count); err != nil {
			return nil, err
		}
		if name != "" {
			r.departments = append(r.departments, name)
			if wanted == "" || wanted == name {
				add(name, count)
			}
		}
	}
	if err = people.Err(); err != nil {
		return nil, err
	}
	// local_date has no index: a day on either side covers every zone, and the date decides.
	rows, err := c.tx.Query(meetingLoadSQL, int64(from-1)*86400, int64(to+2)*86400, isoOfDay(from), isoOfDay(to))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var name, date string
		var meetings, seconds, repeating, attendees int64
		if err = rows.Scan(&name, &date, &meetings, &seconds, &repeating, &attendees); err != nil {
			return nil, err
		}
		if wanted != "" && name != wanted {
			continue
		}
		d := byName[name]
		if d == nil {
			d = add(name, 0) // an organiser who is not in the directory
		}
		day, _ := dayOfISO(date)
		d.Meetings, d.Repeating, d.Attendees, d.Mins = d.Meetings+meetings, d.Repeating+repeating, d.Attendees+attendees, d.Mins+seconds/60
		d.WeekMins[(day-firstWeek)/7] += seconds / 60
	}
	return r, rows.Err()
}

func meetingsReportRoute(c *Ctx) (any, error) {
	r, err := meetingsReportOf(c)
	if err != nil {
		return nil, err
	}
	items := []object{}
	var meetings, minutes int64
	for _, d := range r.items {
		meetings, minutes = meetings+d.Meetings, minutes+d.Mins
		items = append(items, object{"department": d.Name, "people": d.People, "meetings": d.Meetings, "minutes": d.Mins, "hoursPerPersonWeek": r.hoursPerPersonWeek(d),
			"repeating": share(d.Repeating, d.Meetings), "averageAttendees": average(d.Attendees, d.Meetings), "weekMinutes": d.WeekMins})
	}
	return object{"from": isoOfDay(r.from), "to": isoOfDay(r.to), "weeks": r.weeks, "departments": r.departments, "items": items, "total": object{"meetings": meetings, "minutes": minutes}}, nil
}

// reportCSV answers with a file; every text cell has passed csvGuard.
func reportCSV(c *Ctx, name string, rows [][]string) (any, error) {
	if err := c.require("export.csv"); err != nil {
		return nil, err
	}
	var out strings.Builder
	out.WriteString("\xef\xbb\xbf")
	if err := csv.NewWriter(&out).WriteAll(rows); err != nil {
		return nil, err
	}
	c.w.Header().Set("Content-Type", "text/csv; charset=utf-8")
	c.w.Header().Set("Content-Disposition", `attachment; filename="`+name+`"`)
	return &rawBody{data: []byte(out.String())}, nil
}

func decimals(value float64, digits int) string {
	return strconv.FormatFloat(value, 'f', digits, 64)
}

func meetingsCSVRoute(c *Ctx) (any, error) {
	r, err := meetingsReportOf(c)
	if err != nil {
		return nil, err
	}
	rows := [][]string{{c.say("csvDepartment"), c.say("csvPeople"), c.say("csvMeetings"), c.say("csvHours"), c.say("csvHoursPerson"), c.say("csvRepeating"), c.say("csvAverage")}}
	for _, d := range r.items {
		name := d.Name
		if name == "" {
			name = c.say("noDepartment")
		}
		rows = append(rows, []string{csvGuard(name), fmt.Sprint(d.People), fmt.Sprint(d.Meetings), decimals(float64(d.Mins)/60, 2), decimals(r.hoursPerPersonWeek(d), 2),
			decimals(100*share(d.Repeating, d.Meetings), 1), decimals(average(d.Attendees, d.Meetings), 1)})
	}
	return reportCSV(c, "meetings.csv", rows)
}

// hourSlot is one bookable hour (or the part of one the working hours hold) of a site.
type hourSlot struct {
	interval
	weekday, hour int
}

// siteSlots are the bookable hours of a site from the start of one day to the end of another.
func siteSlots(c *Ctx, s siteRow, from, to int) ([]hourSlot, error) {
	week, err := c.companyWeek()
	if err != nil {
		return nil, err
	}
	loc, slots := location(s.Zone), []hourSlot{}
	open := schedulePerson{Loc: loc, Country: s.Country, Hours: week}
	for _, iv := range open.workingIn(wallInstant(loc, from, 0), wallInstant(loc, to+1, 0)) {
		day, second := localDay(loc, iv.from)
		for at := iv.from; at < iv.to; {
			end := min(iv.to, at+int64(3600-second%3600))
			slots = append(slots, hourSlot{interval{at, end}, weekdayOfDay(day), second / 3600})
			second, at = second+int(end-at), end
		}
	}
	return slots, nil
}

// heat is the booked and bookable seconds of each weekday (1 is Monday) and hour.
type heat struct{ booked, bookable [8][24]int64 }

func (h *heat) view() object {
	hours, first, last := []int{}, 24, -1
	for weekday := 1; weekday <= 7; weekday++ {
		for hour, open := range h.bookable[weekday] {
			if open > 0 {
				first, last = min(first, hour), max(last, hour)
			}
		}
	}
	for hour := first; hour <= last; hour++ {
		hours = append(hours, hour)
	}
	days := []object{}
	for weekday := 1; weekday <= 7; weekday++ {
		cells, any := []any{}, false
		for _, hour := range hours {
			if open := h.bookable[weekday][hour]; open > 0 {
				cells, any = append(cells, share(h.booked[weekday][hour], open)), true
			} else {
				cells = append(cells, nil)
			}
		}
		if any {
			days = append(days, object{"weekday": weekday, "cells": cells})
		}
	}
	return object{"hours": hours, "days": days}
}

type roomUse struct {
	Room                                                   roomRow
	Booked, Bookable, Bookings, People, Declined, Released int64
	ByWeek                                                 map[int]int64 // booked seconds by the Monday of the week
}

func (u roomUse) view() object {
	return object{"id": u.Room.ID, "name": u.Room.Name, "siteId": u.Room.SiteID, "site": u.Room.Site, "capacity": u.Room.Capacity,
		"bookedMinutes": u.Booked / 60, "bookableMinutes": u.Bookable / 60, "utilisation": share(u.Booked, u.Bookable),
		"bookings": u.Bookings, "averageAttendees": average(u.People, u.Bookings), "declined": u.Declined, "released": u.Released}
}

const (
	roomBookingsSQL = `WITH b AS MATERIALIZED (SELECT a.email,a.calendar_id,a.event_id,
 (SELECT COUNT(*) FROM event_attendees p WHERE p.calendar_id=a.calendar_id AND p.event_id=a.event_id AND p.is_resource=0 AND p.response<>'declined') AS people
 FROM event_attendees a WHERE a.is_resource=1 AND a.response='accepted' AND a.email IN (%s))
SELECT b.email,COUNT(*),SUM(b.people) FROM b JOIN occurrences o ON o.calendar_id=b.calendar_id AND o.event_id=b.event_id
WHERE o.busy=1 AND o.start_utc>=? AND o.start_utc<?
 AND NOT EXISTS (SELECT 1 FROM occurrence_responses d WHERE d.calendar_id=o.calendar_id AND d.event_id=o.event_id AND d.original_start_utc=o.start_utc AND d.email=b.email AND d.response='declined')
GROUP BY b.email`
	roomReleasedSQL = `SELECT r.email,COUNT(*),0 FROM occurrence_responses r JOIN occurrences o ON o.calendar_id=r.calendar_id AND o.event_id=r.event_id AND o.start_utc=r.original_start_utc
WHERE o.released=1 AND r.response='declined' AND r.comment='noShow' AND r.email IN (%s) AND o.start_utc>=? AND o.start_utc<? GROUP BY r.email`
	roomDeclinedSQL = `SELECT a.email,COUNT(*),0 FROM event_attendees a WHERE a.is_resource=1 AND a.response='declined' AND a.email IN (%s)
 AND EXISTS (SELECT 1 FROM occurrences o WHERE o.calendar_id=a.calendar_id AND o.event_id=a.event_id AND o.start_utc>=? AND o.start_utc<?) GROUP BY a.email`
)

// useOfRooms measures rooms of one site over whole local days, and adds them to the heat map.
func useOfRooms(c *Ctx, s siteRow, rooms []roomRow, from, to int, h *heat) ([]*roomUse, error) {
	if len(rooms) == 0 {
		return nil, nil
	}
	slots, err := siteSlots(c, s, from, to)
	if err != nil {
		return nil, err
	}
	loc := location(s.Zone)
	lo, hi := wallInstant(loc, from, 0), wallInstant(loc, to+1, 0)
	blocks, err := roomBlocks(c.tx, rooms, lo, hi, "", "")
	if err != nil {
		return nil, err
	}
	uses, byID, args := []*roomUse{}, map[string]*roomUse{}, []any{}
	for _, room := range rooms {
		u := &roomUse{Room: room, ByWeek: map[int]int64{}}
		uses, byID[room.ID], args = append(uses, u), u, append(args, room.ID)
		taken := []interval{}
		for _, b := range blocks[room.ID] {
			taken = append(taken, b.inZone(loc))
		}
		union, next := unionOf(taken), 0
		for _, slot := range slots {
			for next < len(union) && union[next].to <= slot.from {
				next++
			}
			booked := int64(0)
			for i := next; i < len(union) && union[i].from < slot.to; i++ {
				booked += min(union[i].to, slot.to) - max(union[i].from, slot.from)
			}
			day, _ := localDay(loc, slot.from)
			u.Booked, u.Bookable = u.Booked+booked, u.Bookable+slot.to-slot.from
			u.ByWeek[isoWeekStart(day)] += booked
			h.booked[slot.weekday][slot.hour] += booked
			h.bookable[slot.weekday][slot.hour] += slot.to - slot.from
		}
	}
	args = append(args, lo, hi)
	count := func(query string, set func(u *roomUse, count, people int64)) error {
		rows, err := c.tx.Query(fmt.Sprintf(query, placeholders(len(rooms))), args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var id string
			var n, people int64
			if err = rows.Scan(&id, &n, &people); err != nil {
				return err
			}
			set(byID[id], n, people)
		}
		return rows.Err()
	}
	if err = count(roomBookingsSQL, func(u *roomUse, n, people int64) { u.Bookings, u.People = n, people }); err != nil {
		return nil, err
	}
	if err = count(roomReleasedSQL, func(u *roomUse, n, _ int64) { u.Released = n }); err != nil {
		return nil, err
	}
	return uses, count(roomDeclinedSQL, func(u *roomUse, n, _ int64) { u.Declined = n })
}

type roomsReport struct {
	from, to int
	sites    []siteRow
	uses     []*roomUse
	heat     heat
}

func roomsReportOf(c *Ctx) (*roomsReport, error) {
	from, to, err := reportDays(c)
	if err != nil {
		return nil, err
	}
	r := &roomsReport{from: from, to: to}
	if r.sites, err = readSites(c.tx); err != nil {
		return nil, err
	}
	wanted := c.r.URL.Query().Get("site")
	for _, s := range r.sites {
		if wanted != "" && s.ID != wanted {
			continue
		}
		rooms, err := loadRooms(c.tx, s.ID, 0, nil)
		if err != nil {
			return nil, err
		}
		uses, err := useOfRooms(c, s, rooms, from, to, &r.heat)
		if err != nil {
			return nil, err
		}
		r.uses = append(r.uses, uses...)
	}
	return r, nil
}

func roomsReportRoute(c *Ctx) (any, error) {
	r, err := roomsReportOf(c)
	if err != nil {
		return nil, err
	}
	items, choices, sites := []object{}, []object{}, []object{}
	bySite := map[string][2]int64{}
	var booked, bookable int64
	for _, u := range r.uses {
		items = append(items, u.view())
		sum := bySite[u.Room.SiteID]
		bySite[u.Room.SiteID] = [2]int64{sum[0] + u.Booked, sum[1] + u.Bookable}
		booked, bookable = booked+u.Booked, bookable+u.Bookable
	}
	for _, s := range r.sites {
		choices = append(choices, object{"id": s.ID, "name": s.Name})
		if sum, ok := bySite[s.ID]; ok {
			sites = append(sites, object{"id": s.ID, "name": s.Name, "bookedMinutes": sum[0] / 60, "bookableMinutes": sum[1] / 60, "utilisation": share(sum[0], sum[1])})
		}
	}
	return object{"from": isoOfDay(r.from), "to": isoOfDay(r.to), "choices": choices, "sites": sites, "items": items, "heat": r.heat.view(),
		"total": object{"bookedMinutes": booked / 60, "bookableMinutes": bookable / 60, "utilisation": share(booked, bookable)}}, nil
}

func roomsCSVRoute(c *Ctx) (any, error) {
	r, err := roomsReportOf(c)
	if err != nil {
		return nil, err
	}
	rows := [][]string{{c.say("csvRoomName"), c.say("csvSite"), c.say("csvSeats"), c.say("csvBooked"), c.say("csvBookable"), c.say("csvUtilisation"), c.say("csvBookings"), c.say("csvAverage"), c.say("csvDeclined"), c.say("csvReleased")}}
	for _, u := range r.uses {
		rows = append(rows, []string{csvGuard(u.Room.Name), csvGuard(u.Room.Site), fmt.Sprint(u.Room.Capacity), decimals(float64(u.Booked)/3600, 2), decimals(float64(u.Bookable)/3600, 2),
			decimals(100*share(u.Booked, u.Bookable), 1), fmt.Sprint(u.Bookings), decimals(average(u.People, u.Bookings), 1), fmt.Sprint(u.Declined), fmt.Sprint(u.Released)})
	}
	return reportCSV(c, "rooms.csv", rows)
}

// roomUtilisationRoute: the last weeks of one room, this week included; its own site's days.
func roomUtilisationRoute(c *Ctx) (any, error) {
	weeks := 12
	if text := c.r.URL.Query().Get("weeks"); text != "" {
		n, err := strconv.Atoi(text)
		if err != nil || n < 1 || n > maxHeatWeeks {
			return nil, fieldProblem(c, map[string]string{"weeks": c.say("fieldRange", 1, maxHeatWeeks)})
		}
		weeks = n
	}
	room, err := anyRoomByID(c.tx, c.params["id"])
	if err != nil {
		return nil, err
	}
	if room == nil {
		return nil, newProblem(404, "notFound", c.say("notFound"))
	}
	sites, err := readSites(c.tx)
	if err != nil {
		return nil, err
	}
	for _, s := range sites {
		if s.ID != room.SiteID {
			continue
		}
		today, _ := localDay(location(s.Zone), c.now().Unix())
		week, h := isoWeekStart(today), heat{}
		uses, err := useOfRooms(c, s, []roomRow{*room}, week-7*(weeks-1), week+6, &h)
		if err != nil {
			return nil, err
		}
		view := uses[0].view()
		view["weeks"], view["from"], view["to"] = weeks, isoOfDay(week-7*(weeks-1)), isoOfDay(week+6)
		view["thisWeekMinutes"], view["heat"] = uses[0].ByWeek[week]/60, h.view()
		return view, nil
	}
	return nil, newProblem(404, "notFound", c.say("notFound"))
}
