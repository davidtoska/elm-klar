package main

import (
	"testing"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// A move to pending must say whom the desk waits on: there is no server default any more.
func TestPendingNeedsWaitingOn(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	id := c.newTicket(e.standardCustomer(), "email", "normal").Ticket.ID
	c.reply(id, false)
	status, body := c.move(id, func(m map[string]any) { m["status"] = "pending"; m["assigneeId"] = 2 })
	var p klar.Problem
	decodeInto(t, body, &p)
	if status != 422 || p.Fields["waitingOn"] == "" {
		t.Fatalf("pending without waitingOn: %d %s", status, body)
	}
	status, body = c.move(id, func(m map[string]any) { m["status"] = "pending"; m["waitingOn"] = "vendor"; m["assigneeId"] = 2 })
	mustMove(t, status, body)
	// A later save that leaves the ticket pending keeps whom it waits on.
	status, body = c.move(id, func(m map[string]any) { m["subject"] = "Renamed while pending" })
	mustMove(t, status, body)
	if d := c.detail(id); d.Ticket.WaitingOn != "vendor" || d.Ticket.Sla.CalendarName == "" || d.Ticket.Sla.AsOf == 0 {
		t.Fatalf("pending ticket after rename: waitingOn %q, sla %+v", d.Ticket.WaitingOn, d.Ticket.Sla)
	}
}

// A macro that sets pending answers the customer, so it waits on the customer.
func TestMacroPendingWaitsOnCustomer(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	e.at(oslo(t, 2026, 12, 14, 9, 0))
	id := c.newTicket(e.standardCustomer(), "email", "normal").Ticket.ID
	var macroID int64
	if err := e.store.db.QueryRow(`SELECT id FROM macros WHERE set_status='pending' AND internal=0 LIMIT 1`).Scan(&macroID); err != nil {
		t.Fatal(err)
	}
	status, body := c.write("POST", "/api/tickets/"+itoa(id)+"/macros/"+itoa(macroID), map[string]any{})
	if status != 200 {
		t.Fatalf("apply macro: %d %s", status, body)
	}
	if d := c.detail(id); d.Ticket.Status != "pending" || d.Ticket.WaitingOn != "customer" {
		t.Fatalf("after macro: %s waiting on %q", d.Ticket.Status, d.Ticket.WaitingOn)
	}
}
