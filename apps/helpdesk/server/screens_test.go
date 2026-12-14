package main

import (
	"strconv"
	"testing"
)

func itoa(n int64) string { return strconv.FormatInt(n, 10) }

// The detail screens read a customer with its tickets and an organisation with its
// customers through the list endpoints' filters.
func TestCustomerAndOrganisationScreens(t *testing.T) {
	e := newEnv(t)
	c := e.agent()

	var customers Page[Customer]
	if c.get("/api/customers?size=5&sort=tickets&dir=desc", &customers) != 200 || len(customers.Items) == 0 {
		t.Fatal("customer list")
	}
	cu := customers.Items[0]
	var tickets Page[Ticket]
	if c.get("/api/tickets?size=100&customer="+itoa(cu.ID), &tickets) != 200 {
		t.Fatal("tickets of a customer")
	}
	if tickets.Total != cu.Tickets {
		t.Fatalf("customer says %d tickets, filter finds %d", cu.Tickets, tickets.Total)
	}
	for _, tk := range tickets.Items {
		if tk.CustomerID != cu.ID {
			t.Fatalf("ticket %d belongs to customer %d, not %d", tk.ID, tk.CustomerID, cu.ID)
		}
	}

	var org Organisation
	if c.get("/api/organisations/"+itoa(cu.OrgID), &org) != 200 {
		t.Fatal("organisation detail")
	}
	var members Page[Customer]
	if c.get("/api/customers?size=100&org="+itoa(org.ID), &members) != 200 || members.Total != org.Customers {
		t.Fatalf("organisation says %d customers, filter finds %d", org.Customers, members.Total)
	}
	var plan Page[Organisation]
	if c.get("/api/organisations?plan="+org.Plan, &plan) != 200 || plan.Total == 0 {
		t.Fatal("plan filter")
	}
	for _, o := range plan.Items {
		if o.Plan != org.Plan {
			t.Fatalf("plan filter returned %s, want %s", o.Plan, org.Plan)
		}
	}
	if status := c.get("/api/customers/999999", nil); status != 404 {
		t.Fatalf("unknown customer: %d", status)
	}
	if status := c.get("/api/organisations/999999", nil); status != 404 {
		t.Fatalf("unknown organisation: %d", status)
	}
}

// The edit form: a 422 names the fields, tags are replaced, a stale revision is a 409
// that carries the current ticket, and a repeated key writes nothing twice.
func TestTicketEditFormAndCsat(t *testing.T) {
	e := newEnv(t)
	c := e.lead()
	_, body := c.write("POST", "/api/tickets", map[string]any{"subject": "Edit me", "body": "Hello", "priority": "normal", "channel": "web", "customerId": 1, "queueId": 1})
	var made Detail
	decodeInto(t, body, &made)
	path := "/api/tickets/" + itoa(made.Ticket.ID)

	edit := map[string]any{"subject": "Edited", "status": "open", "priority": "high", "queueId": 2, "assigneeId": nil, "tags": []int{1, 2}, "revision": made.Ticket.Revision}
	bad := map[string]any{"subject": "x", "status": "nope", "priority": "high", "queueId": 0, "tags": []int{}, "revision": made.Ticket.Revision}
	status, out := c.write("PUT", path, bad)
	f := fieldsOf(t, out)
	if status != 422 || f["subject"] == "" || f["status"] == "" || f["queueId"] == "" {
		t.Fatalf("edit validation: %d %s", status, out)
	}

	status, out = c.do("PUT", path, edit, "edit-key-1")
	if status != 200 {
		t.Fatalf("edit: %d %s", status, out)
	}
	var saved Detail
	decodeInto(t, out, &saved)
	if saved.Ticket.Subject != "Edited" || saved.Ticket.Priority != "high" || len(saved.Ticket.Tags) != 2 || saved.Ticket.Revision != made.Ticket.Revision+1 {
		t.Fatalf("saved ticket: %+v", saved.Ticket)
	}
	rows := count(t, e, `SELECT COUNT(*) FROM audit WHERE action='ticket.update' AND entity_id=?`, made.Ticket.ID)
	if status, _ = c.do("PUT", path, edit, "edit-key-1"); status != 200 {
		t.Fatalf("replay: %d", status)
	}
	if count(t, e, `SELECT COUNT(*) FROM audit WHERE action='ticket.update' AND entity_id=?`, made.Ticket.ID) != rows {
		t.Fatal("a repeated key wrote again")
	}

	// The revision in `edit` is now stale.
	status, out = c.write("PUT", path, edit)
	if status != 409 {
		t.Fatalf("stale revision: %d %s", status, out)
	}

	// CSAT: not before the ticket is solved, 1 to 5, once.
	if status, _ = c.write("POST", path+"/csat", map[string]any{"score": 4}); status != 409 {
		t.Fatalf("rating an open ticket: %d", status)
	}
	solve := map[string]any{"subject": "Edited", "status": "solved", "priority": "high", "queueId": 2, "tags": []int{1, 2}, "revision": saved.Ticket.Revision}
	if status, out = c.write("PUT", path, solve); status != 200 {
		t.Fatalf("solve: %d %s", status, out)
	}
	if status, out = c.write("POST", path+"/csat", map[string]any{"score": 9}); status != 422 || fieldsOf(t, out)["score"] == "" {
		t.Fatalf("score 9: %d %s", status, out)
	}
	status, out = c.write("POST", path+"/csat", map[string]any{"score": 5, "comment": "Quick"})
	var rated Detail
	decodeInto(t, out, &rated)
	if status != 200 || rated.Ticket.Csat == nil || *rated.Ticket.Csat != 5 {
		t.Fatalf("rate: %d %s", status, out)
	}
	if status, _ = c.write("POST", path+"/csat", map[string]any{"score": 3}); status != 409 {
		t.Fatalf("second rating: %d", status)
	}
}
