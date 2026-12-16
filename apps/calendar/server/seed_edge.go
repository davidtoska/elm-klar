package main

// The edge cases of the plan (N7b), each tagged seedTag "edge:<name>" in the event's
// private extended properties so a test, the README and the screens' checks can find
// them. Four more come from N7a's series: the stand-up across both clock changes
// (any "stand-up"), the monthly series on the 31st ("Month-end close"), the yearly
// 29 February ("Leap-day review") and the room "Blåmann".

import (
	"fmt"
	"strings"
	"time"
)

func (m *meetingSeeder) edgeCases(spec seedSpec) error {
	lead := m.teams[0].members[0]
	loc := m.loc(lead.zone)
	week := demoWeekStart(m.now).AddDate(0, 0, 14) // two weeks after the demo week: outside every persona's count
	day := func(offset int) time.Time {
		d := week.AddDate(0, 0, offset)
		return time.Date(d.Year(), d.Month(), d.Day(), 0, 0, 0, 0, loc)
	}
	guests := m.teams[0].members[1:]
	if len(guests) > 4 {
		guests = guests[:4]
	}
	put := func(name string, sp singleSpec) error {
		sp.tag = "edge:" + name
		if sp.organizer.email == "" {
			sp.organizer = lead
		}
		_, err := m.putSingle(sp)
		return err
	}
	if err := put("longTitle", singleSpec{title: strings.Repeat("Quarterly alignment of the regional plans ", 3)[:120], day: day(0), clock: 600, minutes: 60, guests: guests}); err != nil {
		return err
	}
	// Blåmann (capacity 4) booked on the Wednesday
	blaamann := roomID("oslo", 2)
	if err := put("blaamann", singleSpec{title: "Blåmann planning", day: day(2), clock: 840, minutes: 30, guests: guests[:min(2, len(guests))], room: blaamann, roomName: "Blåmann"}); err != nil {
		return err
	}
	if err := put("apostrophe", singleSpec{title: "O'Brien's onboarding", day: day(1), clock: 540, minutes: 60, guests: guests[:min(1, len(guests))]}); err != nil {
		return err
	}
	if err := put("formula", singleSpec{title: "=SUM(A1:A9) review", day: day(3), clock: 600, minutes: 30, guests: guests[:min(1, len(guests))]}); err != nil {
		return err
	}
	if err := put("bare", singleSpec{title: "", day: day(1), clock: 780, minutes: 30}); err != nil {
		return err
	}
	if err := put("offsite", singleSpec{title: "Company offsite", day: day(7), days: 3}); err != nil {
		return err
	}
	if err := put("midnight", singleSpec{title: "Night release window", day: day(8), clock: 23*60 + 30, minutes: 60, guests: guests[:min(1, len(guests))]}); err != nil {
		return err
	}
	// an all-hands with 240 attendees (employee0001 .. employee0240; most are not calendar people)
	var all []seedMember
	for i := 0; i < 240; i++ {
		all = append(all, seedMember{email: employeeEmail(i), name: fmt.Sprintf("Employee %04d", i+1)})
	}
	if err := put("allHands", singleSpec{title: "All-hands", day: day(9), clock: 600, minutes: 60, guests: all,
		reply: func(int64) string { return "needsAction" }}); err != nil {
		return err
	}
	// an imported series with a rule the app does not read (BYWEEKNO)
	if err := put("byweekno", singleSpec{title: "Imported: week-number review", day: day(2), clock: 900, minutes: 30,
		extra: object{"recurrence": []string{"RRULE:FREQ=YEARLY;BYWEEKNO=20;BYDAY=MO"}, "source": object{"title": "Imported from an .ics file", "url": "https://calendar.example.test/import.ics"}}}); err != nil {
		return err
	}
	// a deactivated employee who still organises a future meeting (blocked until transferred, N13b)
	team := m.teams[0].members
	gone := team[len(team)-1]
	if _, err := m.tx.Exec("UPDATE work_employees SET active=0 WHERE email=?", gone.email); err != nil {
		return err
	}
	return put("deactivated", singleSpec{title: "Handover of the dock schedule", day: day(4), clock: 780, minutes: 30, organizer: gone, guests: team[:min(3, len(team)-1)]})
}
