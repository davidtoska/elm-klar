package main

// The booking pages of the demo (E1, gate booking-v1): Bob's "30 min intro" with eight coming bookings
// and two cancelled ones, his closed page with a room, and Dana's office hours. The bookings start the
// week after the demo week, so that no persona's count of that week changes. Nobody holds the secret
// of a seeded booking: its hash is of nothing.

import (
	"fmt"
	"time"
)

var seedGuests = []struct{ name, email, zone, note string }{
	{"Ingrid Aas", "ingrid.aas@example.net", "Europe/Oslo", "We would like to talk about the spring deliveries."},
	{"Tom Baker", "tom.baker@example.net", "Europe/London", ""},
	{"Lena Lindqvist", "lena@example.net", "Europe/Stockholm", "New supplier of packaging."},
	{"Rosa Martinez", "rosa.martinez@example.net", "America/New_York", ""},
	{"Jonas Weber", "jonas.weber@example.net", "Europe/Berlin", "Second talk about the pallet pool."},
	{"Aino Virtanen", "aino@example.net", "Europe/Helsinki", ""},
	{"Per-Olav Nygård", "per.olav@example.net", "Europe/Oslo", "Please call me five minutes before."},
	{"Claire Dubois", "claire.dubois@example.net", "Europe/Paris", ""},
	{"Niamh O'Brien", "niamh@example.net", "Europe/Dublin", ""},
	{"Marek Nowak", "marek@example.net", "Europe/Warsaw", "Found another time."},
}

func (m *meetingSeeder) bookings(seedSpec) error {
	bob, found, err := m.personaOf("bob@example.com")
	if err != nil || !found {
		return err
	}
	days := func(from, to int, hours ...[2]int) map[string][][2]int {
		week := map[string][][2]int{}
		for i, key := range weekdayKeys {
			week[key] = [][2]int{}
			if i+1 >= from && i+1 <= to {
				week[key] = hours
			}
		}
		return week
	}
	created := m.now.AddDate(0, -2, 0).Unix()
	intro := &bookingPage{ID: m.rng.id(), Owner: bob.email, Slug: "bob-intro", Title: "30 min intro", Description: "A first talk about what you need and how we work. We meet on video.",
		Location: "Video call", Zone: bob.zone, Minutes: 30, Step: 30, Before: 0, After: 10, Notice: 240, DaysAhead: 60, DailyCap: 4,
		Windows: days(1, 4, [2]int{540, 690}, [2]int{780, 900}), Active: true}
	pages := []*bookingPage{intro}
	var room string
	if err = m.tx.QueryRow("SELECT COALESCE((SELECT id FROM resources WHERE policy='open' AND active=1 AND capacity BETWEEN 4 AND 10 ORDER BY id DESC LIMIT 1),'')").Scan(&room); err != nil {
		return err
	}
	pages = append(pages, &bookingPage{ID: m.rng.id(), Owner: bob.email, Slug: "supplier-review", Title: "Supplier review", Description: "For suppliers with a contract. Bring the numbers of the last quarter.",
		Zone: bob.zone, RoomID: room, Minutes: 60, Step: 30, Before: 10, After: 10, Notice: 2 * 24 * 60, DaysAhead: 90, DailyCap: 2, Windows: days(2, 3, [2]int{600, 840})})
	dana, found, err := m.personaOf("dana@example.com")
	if err != nil {
		return err
	}
	if found {
		pages = append(pages, &bookingPage{ID: m.rng.id(), Owner: dana.email, Slug: "dana-office-hours", Title: "Office hours", Description: "Ask about anything. Fifteen minutes each.",
			Location: "Phone", Zone: dana.zone, Minutes: 15, Step: 15, Notice: 60, DaysAhead: 30, Windows: days(5, 5, [2]int{540, 660}), Active: true})
	}
	for _, p := range pages {
		if err = insertBookingPage(m.tx, p, created); err != nil {
			return err
		}
	}
	intro.OwnerActive, intro.OwnerRole, intro.Country = true, rManager, bob.country
	loc := m.loc(bob.zone)
	day, _ := localDay(loc, demoWeekStart(m.now).AddDate(0, 0, 7).Unix())
	for i := 0; i < len(seedGuests); day++ {
		from := wallInstant(loc, day, 0)
		if from > m.now.AddDate(0, 0, intro.DaysAhead).Unix() {
			return nil // a calendar with no room for more of them
		}
		free, err := pageSlots(m.tx, intro, m.now, from, wallInstant(loc, day+1, 0), nil)
		if err != nil {
			return err
		}
		if len(free) == 0 {
			continue
		}
		start, guest := free[m.rng.intn(len(free))], seedGuests[i]
		local, second := localDay(loc, start)
		status := "confirmed"
		if i >= 8 {
			status = "cancelled"
		}
		id, err := m.putSingle(singleSpec{title: intro.Title + ": " + guest.name, day: time.Unix(wallInstant(loc, local, 0), 0).In(loc), clock: second / 60, minutes: intro.Minutes,
			organizer: bob, guests: []seedMember{{email: guest.email, name: guest.name}}, forced: map[string]string{guest.email: "accepted"}, tag: "booking:demo",
			extra: object{"status": status, "description": guest.note, "location": intro.Location}})
		if err != nil {
			return err
		}
		if err = insertBooking(m.tx, &booking{ID: m.rng.id(), PageID: intro.ID, CalendarID: bob.email, EventID: id, Guest: guest.name, Email: guest.email, Note: guest.note, Zone: guest.zone,
			Created: m.now.AddDate(0, 0, -1-i).Unix()}, fmt.Sprintf("seed:%d", i)); err != nil {
			return err
		}
		i++
	}
	return nil
}
