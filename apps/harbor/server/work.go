package main

import (
	"time"
	_ "time/tzdata"
)

func (o Operation) work(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "assign":
		if e := o.owner(f["owner"]); e != nil {
			return r, e
		}
		r.Data["owner"] = f["owner"]
	case "dependency":
		dep, e := o.sameKind(f["dependency"], "work-items")
		if e != nil {
			return r, e
		}
		seen := map[string]bool{}
		var visit func(string) error
		visit = func(id string) error {
			if id == r.ID {
				return invalid("dependency", "This dependency would create a cycle.")
			}
			if seen[id] {
				return nil
			}
			seen[id] = true
			t, e := getRecord(o.db, r.Org, id)
			if e != nil {
				return e
			}
			for _, p := range stringsIn(t.Data, "dependencies") {
				if e = visit(p); e != nil {
					return e
				}
			}
			return nil
		}
		if e = visit(dep.ID); e != nil {
			return r, e
		}
		deps := stringsIn(r.Data, "dependencies")
		if !contains(deps, dep.ID) {
			deps = append(deps, dep.ID)
		}
		r.Data["dependencies"] = deps
		if dep.Status != "done" {
			r.Status = "blocked"
		}
	case "start", "complete":
		if str(r.Data, "owner") != o.actor.ID && o.actor.Role != "manager" {
			return r, fail(403, "assignment", "Only the assigned operator or manager may perform this task.")
		}
		for _, id := range stringsIn(r.Data, "dependencies") {
			dep, e := getRecord(o.db, r.Org, id)
			if e != nil {
				return r, e
			}
			if dep.Status != "done" {
				return r, fail(409, "blocked", "A mandatory predecessor is not complete: "+dep.Title)
			}
		}
		r.Status = "in progress"
		if o.command.Action == "complete" {
			r.Status = "done"
			r.Data["completionEvidence"] = f["reason"]
		}
	case "book":
		start, e := time.Parse(time.RFC3339, f["start"])
		if e != nil {
			return r, invalid("start", "Use an ISO timestamp with an explicit UTC offset.")
		}
		end, e := time.Parse(time.RFC3339, f["end"])
		if e != nil || !end.After(start) || end.Sub(start) > 24*time.Hour {
			return r, invalid("end", "End must be after start, within 24 hours.")
		}
		zone, e := time.LoadLocation(f["zone"])
		if e != nil {
			return r, invalid("zone", "Choose an IANA time zone.")
		}
		_, offset := start.Zone()
		_, actual := start.In(zone).Zone()
		if offset != actual {
			return r, invalid("start", "The explicit UTC offset does not match this zone at that instant.")
		}
		_, offset = end.Zone()
		_, actual = end.In(zone).Zone()
		if offset != actual {
			return r, invalid("end", "The end offset does not match this zone at that instant.")
		}
		if !contains([]string{"installation-a", "installation-b"}, f["resource"]) {
			return r, invalid("resource", "Choose installation-a or installation-b.")
		}
		bookings, e := recordsWhere(o.db, `org=? AND kind='bookings' AND status='scheduled' AND id IN (SELECT booking FROM booking_slots WHERE org=? AND resource=? AND active=1)`, r.Org, r.Org, f["resource"])
		if e != nil {
			return r, e
		}
		for _, b := range bookings {
			bs, _ := time.Parse(time.RFC3339, str(b.Data, "start"))
			be, _ := time.Parse(time.RFC3339, str(b.Data, "end"))
			if b.Parent != r.ID && start.Before(be) && end.After(bs) {
				return r, fail(409, "capacity", "This team is already booked in that interval.")
			}
		}
		// Superseding retains the old appointment in history instead of deleting it.
		old, e := recordsWhere(o.db, `org=? AND kind='bookings' AND status='scheduled' AND parent=?`, r.Org, r.ID)
		if e != nil {
			return r, e
		}
		for _, b := range old {
			b.Status = "superseded"
			if e = o.save(&b); e != nil {
				return r, e
			}
		}
		booking, e := o.add("bookings", "Appointment · "+r.Title, "scheduled", r.ID, r.Customer, "", Object{"resource": f["resource"], "start": start.UTC().Format(time.RFC3339), "end": end.UTC().Format(time.RFC3339), "zone": f["zone"], "owner": str(r.Data, "owner")})
		if e != nil {
			return r, e
		}
		r.Data["booking"] = booking.ID
	}
	return r, o.save(&r)
}
