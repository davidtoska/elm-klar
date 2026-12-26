package main

import (
	"fmt"
	"testing"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

func slaPlansOf(t *testing.T, c *client) []SlaPlan {
	t.Helper()
	var out struct{ Items []SlaPlan }
	if st := c.get("/api/sla/plans", &out); st != 200 {
		t.Fatalf("plans: %d", st)
	}
	return out.Items
}

func calendarOf(t *testing.T, c *client, name string) calendarJSON {
	t.Helper()
	var out struct{ Items []calendarJSON }
	c.get("/api/calendars", &out)
	for _, cal := range out.Items {
		if cal.Name == name {
			return cal
		}
	}
	t.Fatalf("no calendar %s", name)
	return calendarJSON{}
}

func (p SlaPlan) input() slaPlanInput {
	return slaPlanInput{p.Name, p.CalendarID, p.MatchPlan, p.MatchQueueID, p.Active, p.Version, append([]Target{}, p.Targets...)}
}

func TestSlaAdminNeedsPermission(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	plan := slaPlansOf(t, e.observer())[0]
	cal := calendarOf(t, e.observer(), "Oslo office")
	writes := []struct {
		method, path string
		body         any
	}{
		{"PUT", fmt.Sprintf("/api/sla/plans/%d", plan.ID), plan.input()},
		{"PUT", "/api/sla/plans/order", map[string]any{"ids": []int{2, 1, 3}}},
		{"PUT", fmt.Sprintf("/api/calendars/%d", cal.ID), calendarInput{cal.Hours, cal.Holidays, cal.Version}},
		{"POST", "/api/sla/recalculate", map[string]any{}},
	}
	for name, who := range map[string]*client{"observer": e.observer(), "agent": e.agent(), "editor": e.editor()} {
		for _, w := range writes {
			if st, body := who.write(w.method, w.path, w.body); st != 403 {
				t.Fatalf("%s %s as %s: %d %s", w.method, w.path, name, st, body)
			}
		}
		if st := who.get("/api/sla/recalculate", nil); st != 403 {
			t.Fatalf("the count as %s: %d", name, st)
		}
	}
	for name, who := range map[string]*client{"lead": e.lead(), "admin": e.admin()} {
		plan = slaPlansOf(t, who)[0]
		writes[0].path = fmt.Sprintf("/api/sla/plans/%d", plan.ID)
		cal = calendarOf(t, who, "Oslo office")
		writes[0].body, writes[2].body = plan.input(), calendarInput{cal.Hours, cal.Holidays, cal.Version}
		for _, w := range writes {
			if st, body := who.write(w.method, w.path, w.body); st != 200 {
				t.Fatalf("%s %s as %s: %d %s", w.method, w.path, name, st, body)
			}
		}
	}
}

func TestSlaPlanUpdate(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	plans := slaPlansOf(t, lead)
	business, standard := plans[1], plans[2]
	path := fmt.Sprintf("/api/sla/plans/%d", standard.ID)
	bad := []struct {
		field string
		edit  func(*slaPlanInput)
	}{
		{"name", func(in *slaPlanInput) { in.Name = " " }},
		{"name", func(in *slaPlanInput) { in.Name = "business" }},
		{"calendarId", func(in *slaPlanInput) { in.CalendarID = 99 }},
		{"matchPlan", func(in *slaPlanInput) { in.MatchPlan = "gold" }},
		{"matchQueueId", func(in *slaPlanInput) { q := 99; in.MatchQueueID = &q }},
		{"active", func(in *slaPlanInput) { in.Active = false }},
		{"active", func(in *slaPlanInput) { in.MatchPlan = "standard" }},
		{"targets.urgent.nextResponseMinutes", func(in *slaPlanInput) { in.Targets[0].NextResponseMinutes = 0 }},
		{"targets.low.resolutionMinutes", func(in *slaPlanInput) { in.Targets[3].ResolutionMinutes = 100_001 }},
		{"targets.high.firstResponseMinutes", func(in *slaPlanInput) { in.Targets[1].FirstResponseMinutes = in.Targets[1].ResolutionMinutes + 1 }},
		{"targets", func(in *slaPlanInput) { in.Targets = in.Targets[:3] }},
	}
	for i, b := range bad {
		in := standard.input()
		b.edit(&in)
		if st, body := lead.write("PUT", path, in); st != 422 || fieldsOf(t, body)[b.field] == "" {
			t.Fatalf("case %d (%s): %d %s", i, b.field, st, body)
		}
	}
	in := standard.input()
	in.Targets[2].FirstResponseMinutes = 45
	in.Name = "Standard hours"
	st, body := lead.write("PUT", path, in)
	var saved SlaPlan
	decodeInto(t, body, &saved)
	if st != 200 || saved.Version != standard.Version+1 || saved.Name != "Standard hours" || saved.Targets[2].FirstResponseMinutes != 45 {
		t.Fatalf("save: %d %s", st, body)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='sla.plan' AND detail LIKE '%normal.firstResponse%'`) != 1 {
		t.Fatal("the audit row does not name the changed target")
	}
	st, body = lead.write("PUT", path, in)
	var p struct {
		klar.Problem
		Current SlaPlan `json:"current"`
	}
	decodeInto(t, body, &p)
	if st != 409 || p.Current.Version != saved.Version {
		t.Fatalf("stale version: %d %s", st, body)
	}
	if st, _ = lead.write("PUT", "/api/sla/plans/99", in); st != 404 {
		t.Fatalf("missing plan: %d", st)
	}
	// Order: the last plan has to catch every ticket.
	for _, ids := range [][]int{{1, 3, 2}, {1, 2}, {1, 1, 3}, {1, 9, 3}} {
		if st, body = lead.write("PUT", "/api/sla/plans/order", map[string]any{"ids": ids}); st != 422 || fieldsOf(t, body)["ids"] == "" {
			t.Fatalf("order %v: %d %s", ids, st, body)
		}
	}
	if st, body = lead.write("PUT", "/api/sla/plans/order", map[string]any{"ids": []int{business.ID, plans[0].ID, standard.ID}}); st != 200 {
		t.Fatalf("order: %d %s", st, body)
	}
	if after := slaPlansOf(t, lead); after[0].ID != business.ID || after[2].ID != standard.ID {
		t.Fatalf("order after: %+v", after)
	}
}

func TestCalendarUpdate(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	cal := calendarOf(t, lead, "Oslo office")
	path := fmt.Sprintf("/api/calendars/%d", cal.ID)
	bad := []struct {
		field string
		in    calendarInput
	}{
		{"hours", calendarInput{Holidays: cal.Holidays}},
		{"hours", calendarInput{Hours: []hoursJSON{{8, 60, 120}}}},
		{"hours.2", calendarInput{Hours: []hoursJSON{{2, 600, 600}}}},
		{"hours.2", calendarInput{Hours: []hoursJSON{{2, 720, 900}, {2, 480, 721}}}},
		{"holidays", calendarInput{Hours: cal.Hours, Holidays: []Holiday{{"2026-02-30", "x"}}}},
		{"holidays.2026-12-24", calendarInput{Hours: cal.Hours, Holidays: []Holiday{{"2026-12-24", "a"}, {"2026-12-24", "b"}}}},
		{"holidays.2026-12-24", calendarInput{Hours: cal.Hours, Holidays: []Holiday{{"2026-12-24", " "}}}},
	}
	for i, b := range bad {
		b.in.Version = cal.Version
		if st, body := lead.write("PUT", path, b.in); st != 422 || fieldsOf(t, body)[b.field] == "" {
			t.Fatalf("case %d (%s): %d %s", i, b.field, st, body)
		}
	}
	// Two periods that touch are fine: 08:00-12:00 and 12:00-16:00.
	in := calendarInput{Hours: []hoursJSON{{1, 480, 720}, {1, 720, 960}}, Holidays: []Holiday{{"2026-12-24", "Christmas Eve"}}, Version: cal.Version}
	st, body := lead.write("PUT", path, in)
	var saved calendarJSON
	decodeInto(t, body, &saved)
	if st != 200 || len(saved.Hours) != 2 || len(saved.Holidays) != 1 || saved.Version != cal.Version+1 {
		t.Fatalf("save: %d %s", st, body)
	}
	if st, _ = lead.write("PUT", path, in); st != 409 {
		t.Fatalf("stale version: %d", st)
	}
}

// slaTicket makes a ticket for a customer of a standard organisation and answers it.
func slaTicket(t *testing.T, e *env, c *client) Ticket {
	t.Helper()
	var customer int64
	if err := e.store.db.QueryRow(`SELECT cu.id FROM customers cu JOIN organisations o ON o.id=cu.org_id WHERE o.plan='standard' AND cu.blocked=0 ORDER BY cu.id LIMIT 1`).Scan(&customer); err != nil {
		t.Fatal(err)
	}
	st, body := c.write("POST", "/api/tickets", map[string]any{"subject": "Clock", "body": "x", "priority": "normal", "channel": "email", "customerId": customer, "queueId": 1})
	var d struct{ Ticket Ticket }
	decodeInto(t, body, &d)
	if st != 201 {
		t.Fatalf("create: %d %s", st, body)
	}
	return d.Ticket
}

func dueOf(t *testing.T, c *client, id int64) (time.Time, SlaInfo) {
	t.Helper()
	var d struct{ Ticket Ticket }
	c.get(fmt.Sprintf("/api/tickets/%d", id), &d)
	return time.UnixMilli(*d.Ticket.Sla.DueAt).In(osloZone), d.Ticket.Sla
}

func TestRecalculateActive(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	ticket := slaTicket(t, e, lead)
	before, _ := dueOf(t, lead, ticket.ID)
	plan := slaPlansOf(t, lead)[2]
	in := plan.input()
	in.Targets[2].FirstResponseMinutes = 60 // was 480
	if st, body := lead.write("PUT", fmt.Sprintf("/api/sla/plans/%d", plan.ID), in); st != 200 {
		t.Fatalf("save: %d %s", st, body)
	}
	if same, _ := dueOf(t, lead, ticket.ID); !same.Equal(before) {
		t.Fatalf("a saved plan moved an existing ticket from %s to %s", before, same)
	}
	solved := count(t, e, `SELECT COUNT(*) FROM tickets WHERE status IN ('solved','closed')`)
	stamps := func() string {
		return fmt.Sprint(rowsText(t, e, `SELECT id||':'||resolution_due FROM tickets WHERE status IN ('solved','closed') ORDER BY id`))
	}
	closedBefore := stamps()
	var n struct{ Active, Changed int }
	lead.get("/api/sla/recalculate", &n)
	if want := count(t, e, `SELECT COUNT(*) FROM tickets WHERE status IN ('new','open','pending')`); n.Active != want || solved == 0 {
		t.Fatalf("the count says %d, the table %d", n.Active, want)
	}
	st, body := lead.write("POST", "/api/sla/recalculate", map[string]any{})
	active := n.Active
	decodeInto(t, body, &n)
	if st != 200 || n.Active != active || n.Changed == 0 || n.Changed > n.Active {
		t.Fatalf("recalculate: %d %s", st, body)
	}
	// Tuesday 1 December 13:00 in Oslo plus 60 business minutes.
	if after, _ := dueOf(t, lead, ticket.ID); after.Format("2006-01-02 15:04") != "2026-12-01 14:00" {
		t.Fatalf("due after recalculation: %s", after)
	}
	if stamps() != closedBefore {
		t.Fatal("a solved or closed ticket got new due times")
	}
	if st, body = lead.write("POST", "/api/sla/recalculate", map[string]any{}); st != 200 {
		t.Fatalf("again: %d", st)
	}
	if decodeInto(t, body, &n); n.Changed != 0 {
		t.Fatalf("a second recalculation moved %d tickets", n.Changed)
	}
}

func TestHolidayMovesDueAfterRecalculate(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	ticket := slaTicket(t, e, lead)
	// 480 business minutes from Tuesday 13:00: Wednesday 12:00.
	if due, _ := dueOf(t, lead, ticket.ID); due.Format("2006-01-02 15:04") != "2026-12-02 12:00" {
		t.Fatalf("due before: %s", due)
	}
	cal := calendarOf(t, lead, "Oslo office")
	in := calendarInput{cal.Hours, append(cal.Holidays, Holiday{"2026-12-02", "Company day"}), cal.Version}
	if st, body := lead.write("PUT", fmt.Sprintf("/api/calendars/%d", cal.ID), in); st != 200 {
		t.Fatalf("holiday: %d %s", st, body)
	}
	if st, _ := lead.write("POST", "/api/sla/recalculate", map[string]any{}); st != 200 {
		t.Fatal("recalculate")
	}
	if due, _ := dueOf(t, lead, ticket.ID); due.Format("2006-01-02 15:04") != "2026-12-03 12:00" {
		t.Fatalf("due after the holiday: %s", due)
	}
}

func TestNextOpen(t *testing.T) {
	office, err := newCalendar(1, "Office", "Europe/Oslo", map[int][]span{1: {{480, 1020}}, 5: {{480, 720}, {780, 1020}}}, []string{"2026-12-14"})
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct{ now, want string }{
		{"2026-12-11 09:00", ""},                 // Friday, open
		{"2026-12-11 12:30", "2026-12-11 13:00"}, // the lunch break
		{"2026-12-11 17:00", "2026-12-18 08:00"}, // over a holiday Monday
	} {
		now, _ := time.ParseInLocation("2006-01-02 15:04", c.now, osloZone)
		at, ok := office.nextOpen(now)
		if got := at.In(osloZone).Format("2006-01-02 15:04"); ok != (c.want != "") || ok && got != c.want {
			t.Fatalf("%s: %v %s, want %q", c.now, ok, got, c.want)
		}
	}
}

func rowsText(t *testing.T, e *env, query string) []string {
	t.Helper()
	rows, err := e.store.db.Query(query)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var s string
		if err = rows.Scan(&s); err != nil {
			t.Fatal(err)
		}
		out = append(out, s)
	}
	return out
}

// A plan keeps the restricted queue somebody else gave it, but a lead cannot put one on it: the
// answer would tell that the queue exists (helpdesk-g2-2).
func TestSlaPlanWithHiddenQueue(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin, lead := e.admin(), e.lead()
	six := 6
	plan := slaPlansOf(t, lead)[0]
	path := fmt.Sprintf("/api/sla/plans/%d", plan.ID)
	in := plan.input()
	in.MatchQueueID = &six
	if st, body := lead.write("PUT", path, in); st != 422 {
		t.Fatalf("the lead chooses the queue: %d %s", st, body)
	}
	if st, body := admin.write("PUT", path, in); st != 200 {
		t.Fatalf("the administrator chooses it: %d %s", st, body)
	}
	in = slaPlansOf(t, lead)[0].input()
	in.Name = "Renamed"
	if st, body := lead.write("PUT", path, in); st != 200 {
		t.Fatalf("the lead renames the plan: %d %s", st, body)
	}
	if got := slaPlansOf(t, admin)[0]; got.MatchQueueID == nil || *got.MatchQueueID != 6 || got.Name != "Renamed" {
		t.Fatalf("the plan lost its queue: %+v", got)
	}
}
