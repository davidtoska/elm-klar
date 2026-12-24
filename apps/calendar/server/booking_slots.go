package main

// E1, plan section 5 F: the free times of a booking page. openSlots is the one pure function: the
// public list of times and the write that takes one both stand on it.

import (
	"database/sql"
	"time"
)

type slotInput struct {
	Loc            *time.Location // the wall clock of the page
	Country        string         // public holidays there have no times
	Windows        map[string][][2]int
	Minutes, Step  int
	Before, After  int // minutes the owner keeps free on each side
	DailyCap       int // 0: no limit
	Busy, RoomBusy []interval
	Booked         map[int]int // bookings by day in Loc
	Earliest       int64       // now and the notice
	LastDay        int         // the last day in Loc that may be booked
	From, To       int64       // starts in [From, To)
}

// openSlots are the starts a visitor may choose, in order.
func openSlots(in slotInput) []int64 {
	out := []int64{}
	if in.To <= in.From {
		return out
	}
	busy, room := unionOf(in.Busy), unionOf(in.RoomBusy)
	first, _ := localDay(in.Loc, in.From)
	last, _ := localDay(in.Loc, in.To-1)
	length, before, after := int64(in.Minutes)*60, int64(in.Before)*60, int64(in.After)*60
	for day := first; day <= min(last, in.LastDay); day++ {
		if (in.DailyCap > 0 && in.Booked[day] >= in.DailyCap) || holidayCode(in.Country, isoOfDay(day)) != "" {
			continue
		}
		previous := int64(-1)
		for _, w := range in.Windows[weekdayKeys[weekdayOfDay(day)-1]] {
			closes := wallInstant(in.Loc, day, w[1]*60)
			for at := w[0]; at < w[1]; at += in.Step {
				start := wallInstant(in.Loc, day, at*60)
				end := start + length
				// An hour that the clock skips gives the same moment twice.
				if end > closes || start < in.Earliest || start < in.From || start >= in.To || start <= previous {
					continue
				}
				if takenIn(busy, start-before, end+after) || takenIn(room, start, end) {
					continue
				}
				previous = start
				out = append(out, start)
			}
		}
	}
	return out
}

// pageSlots are the free starts of a page in [from, to). skip is a booking that is being moved: its
// own time does not stand in its way.
func pageSlots(tx *sql.Tx, p *bookingPage, now time.Time, from, to int64, skip *booking) ([]int64, error) {
	if to <= from || !p.open() {
		return []int64{}, nil
	}
	in := slotInput{Loc: location(p.Zone), Country: p.Country, Windows: p.Windows, Minutes: p.Minutes, Step: p.Step, Before: p.Before, After: p.After,
		DailyCap: p.DailyCap, From: from, To: to, Booked: map[int]int{}}
	notice := p.Notice
	today, _ := localDay(in.Loc, now.Unix())
	in.LastDay = today + p.DaysAhead
	principals := []string{p.Owner}
	if p.RoomID != "" {
		room, err := roomByID(tx, p.RoomID)
		if err != nil {
			return nil, err
		}
		if room == nil || !roomFits(room, p.Department, p.Minutes) {
			return []int64{}, nil // the page says what is wrong to its owner
		}
		notice = max(notice, room.MinNotice)
		principals = append(principals, p.RoomID)
	}
	in.Earliest = now.Unix() + int64(notice)*60
	const around = 2 * 86400
	blocks, err := busyOf(tx, principals, from-around, to+around)
	if err != nil {
		return nil, err
	}
	for _, b := range blocks {
		if skip != nil && b.CalendarID == skip.CalendarID && b.EventID == skip.EventID {
			continue
		}
		if b.Principal == p.RoomID {
			in.RoomBusy = append(in.RoomBusy, b.inZone(in.Loc))
		} else {
			in.Busy = append(in.Busy, b.inZone(in.Loc))
		}
	}
	if p.DailyCap > 0 {
		rows, err := tx.Query(`SELECT b.event_id,e.start_utc FROM bookings b JOIN events e ON e.calendar_id=b.calendar_id AND e.id=b.event_id
WHERE b.page_id=? AND e.status<>'cancelled' AND e.start_utc>=? AND e.start_utc<?`, p.ID, from-around, to+around)
		if err != nil {
			return nil, err
		}
		defer rows.Close()
		for rows.Next() {
			var id string
			var start int64
			if err = rows.Scan(&id, &start); err != nil {
				return nil, err
			}
			if skip == nil || id != skip.EventID {
				day, _ := localDay(in.Loc, start)
				in.Booked[day]++
			}
		}
		if err = rows.Err(); err != nil {
			return nil, err
		}
	}
	return openSlots(in), nil
}
