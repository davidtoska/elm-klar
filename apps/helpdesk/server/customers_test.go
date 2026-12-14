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
	if c.get("/api/customers?pageSize=5&sort=tickets&dir=desc", &customers) != 200 || len(customers.Items) == 0 {
		t.Fatal("customer list")
	}
	cu := customers.Items[0]
	var tickets Page[Ticket]
	if c.get("/api/tickets?pageSize=100&customer="+itoa(cu.ID), &tickets) != 200 {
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
	if c.get("/api/customers?pageSize=100&org="+itoa(org.ID), &members) != 200 || members.Total != org.Customers {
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
