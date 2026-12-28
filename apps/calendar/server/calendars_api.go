package main

// N19b: GET api/calendars, every calendar a person has a role on (their own, those shared with them,
// and those they took off their list), and putting one on the list or taking it off. The list
// itself lives in the per-calendar preferences the Google-shaped routes use.

import (
	"sort"
	"strings"
)

func init() {
	routes := []route{
		{kindRead, "GET", "/api/calendars", "calendar.read", calendarsRoute},
		{kindWrite, "POST", "/api/calendars/{id}/subscribe", "calendar.write", subscribeRoute(true)},
		{kindWrite, "DELETE", "/api/calendars/{id}/subscribe", "calendar.write", subscribeRoute(false)},
	}
	for _, r := range routes {
		if err := validateRoute(r); err != nil {
			panic(err)
		}
	}
	baseRoutes = append(baseRoutes, routes...)
}

func calendarItem(c *Ctx, d *state, cal *calendar, me *user) object {
	entry := d.listEntry(cal, me)
	owner := calendarOwner(cal)
	ownerName := owner
	if u := d.findUser(owner); u != nil {
		ownerName = u.Name
	}
	people := 0
	for _, rule := range cal.ACL {
		if str(obj(rule["scope"])["type"]) == "user" {
			people++
		}
	}
	role := roleOf(cal, me)
	item := object{"id": cal.ID, "name": first(str(entry["summaryOverride"]), cal.Summary), "description": cal.Description, "zone": cal.TimeZone,
		"kind": calendarKind(d, cal), "role": role, "color": entry["backgroundColor"], "primary": cal.ID == me.Email,
		"listed": d.prefsOf(me)[cal.ID]["hidden"] != true, "owner": object{"email": owner, "name": ownerName}}
	if role == "owner" {
		item["people"] = people // who else has access is the owner's to know
	}
	return item
}

func calendarsRoute(c *Ctx) (any, error) {
	d, err := c.a.store.cachedState(c.tx)
	if err != nil {
		return nil, err
	}
	me := &user{Email: c.user.Email}
	items := []object{}
	for _, cal := range sortedCalendars(d) {
		if roleRank[roleOf(cal, me)] >= 1 && !strings.HasPrefix(cal.ID, holidayCalendarPrefix) {
			items = append(items, calendarItem(c, d, cal, me))
		}
	}
	sort.SliceStable(items, func(i, j int) bool {
		if (items[i]["primary"] == true) != (items[j]["primary"] == true) {
			return items[i]["primary"] == true
		}
		return strings.ToLower(str(items[i]["name"])) < strings.ToLower(str(items[j]["name"]))
	})
	return object{"items": items, "total": len(items)}, nil
}

func subscribeRoute(listed bool) handler {
	return func(c *Ctx) (any, error) {
		d, err := c.a.store.cachedState(c.tx)
		if err != nil {
			return nil, err
		}
		me := &user{Email: c.user.Email}
		cal := d.Calendars[resolveID(me, c.params["id"])]
		if cal == nil || roleRank[roleOf(cal, me)] < 1 || strings.HasPrefix(cal.ID, holidayCalendarPrefix) {
			return nil, newProblem(404, "notFound", c.say("notFound"))
		}
		if !listed && cal.ID == me.Email {
			return nil, newProblem(409, "ownCalendar", c.say("ownCalendarStays"))
		}
		if entry := d.prefsOf(me)[cal.ID]; entry != nil && (entry["hidden"] == true) != listed {
			c.unchanged()
			return object{"item": calendarItem(c, d, cal, me)}, nil
		}
		d.listEntry(cal, me)
		d.prefsOf(me)[cal.ID]["hidden"] = !listed
		if err = saveState(c.tx, d); err != nil {
			return nil, err
		}
		action, summary := "calendar.subscribe", "Added a calendar to the own list"
		if !listed {
			action, summary = "calendar.unsubscribe", "Took a calendar off the own list"
		}
		if err = c.audit(action, "calendar", cal.ID, summary, object{"changes": []object{{"field": "listed", "from": !listed, "to": listed}}}); err != nil {
			return nil, err
		}
		return object{"item": calendarItem(c, d, cal, me)}, nil
	}
}
