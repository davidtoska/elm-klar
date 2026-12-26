package main

import "time"

// Which actions a page offers beyond role and state: one that is certain to be refused is left out.

// canStillDecide tells whether an action can succeed for the person on this record.
func (s *Server) canStillDecide(a Actor, r Record, action string) bool {
	// Goods are handled by the people of the warehouse they are in, or go to. A return is taken in where
	// the person says, so the warehouse is asked for in its form. The page of a batch shows its actions
	// off, with the reason (J6).
	if own := memberWarehouses(s.store.db, a); len(own) > 0 && r.Kind != "returns" && r.Kind != "stock" {
		if w := commandWarehouse(s.store.db, r, nil); w != "" && !contains(own, w) {
			return false
		}
	}
	switch r.Kind {
	case "purchases":
		// The form takes in one line and cannot say which. Several are taken in at the receiving desk, which
		// puts them in the purchase's own warehouse.
		switch action {
		case "receive":
			return len(objects(r.Data, "lines")) < 2
		case "receive-lines":
			return str(r.Data, "warehouse") != ""
		}
	case "orders":
		// A delivery is planned for what no delivery is planned for yet.
		if action != "shipment" {
			return true
		}
		for _, l := range objects(r.Data, "lines") {
			if s.leftToShip(r, l) > 0 {
				return true
			}
		}
		return false
	case "order-changes":
		// The one who proposed a change does not review it.
		return r.CreatedBy != a.ID || action != "commercial-review" && action != "planning-review"
	case "credits":
		if action != "approve" && action != "reject" {
			return true
		}
		view, e := approvalView(s.store.db, r, clock())
		return e == nil && hasSeat(view, a.ID)
	case "work-items":
		_, booked := bookingOf(s.store.db, r)
		switch action {
		case "book":
			return !booked
		case "rebook", "unbook":
			return booked
		}
	case "invoices":
		if str(r.Data, "direction") == "customer" {
			// What we ask for ourselves is paid or credited; there is no purchase to match it with.
			return !contains([]string{"match", "dispute", "accept-variance", "void-duplicate"}, action)
		}
		switch action {
		case "pay":
			return r.Status != "issued"
		case "void-duplicate":
			return truthy(r.Data, "duplicate")
		}
	}
	return true
}

// bookingOf is the appointment a work item stands on the plan with.
func bookingOf(db DB, r Record) (Record, bool) {
	list, e := recordsWhere(db, `org=? AND kind='bookings' AND status='scheduled' AND parent=? ORDER BY created DESC,id LIMIT 1`, r.Org, r.ID)
	if e != nil || len(list) == 0 {
		return Record{}, false
	}
	return list[0], true
}

// bookedFacts say when and with whom a work item is booked, in the time of the appointment.
func (s *Server) bookedFacts(r Record) []Fact {
	b, booked := bookingOf(s.store.db, r)
	if !booked {
		return []Fact{{say("Booked", "Bestilt"), say("Not booked", "Ikke bestilt")}}
	}
	return []Fact{{say("Booked", "Bestilt"), bookedTime(b)}, {say("Installation team", "Monteringslag"), s.resourceName(r.Org, str(b.Data, "resource"))}}
}

// bookedTime is "2026-12-28 09:00–12:00" in the zone of the appointment.
func bookedTime(b Record) string {
	zone, e := time.LoadLocation(firstNonEmpty(str(b.Data, "zone"), "Europe/Oslo"))
	if e != nil {
		zone = time.UTC
	}
	from, e1 := time.Parse(time.RFC3339, str(b.Data, "start"))
	to, e2 := time.Parse(time.RFC3339, str(b.Data, "end"))
	if e1 != nil || e2 != nil {
		return str(b.Data, "start")
	}
	from, to = from.In(zone), to.In(zone)
	return sayf("%s %s–%s", "%s %s–%s", say(from.Format("2006-01-02"), from.Format("02.01.2006")), from.Format("15:04"), to.Format("15:04"))
}
