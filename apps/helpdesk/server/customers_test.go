package main

import (
	"strconv"
	"testing"
)

func itoa(n int64) string { return strconv.FormatInt(n, 10) }

// The detail screens read a customer with its tickets and an organisation with its
// customers through the list endpoints' filters.
func TestCustomerAndOrganisationScreens(t *testing.T) {
	t.Parallel()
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

func customerBody(name, email string, org int64) map[string]any {
	return map[string]any{"name": name, "email": email, "phone": "", "orgId": org, "language": "en", "notes": "", "blocked": false}
}

// The email rule is the server-only rule of the customer form (C5): unique without case.
func TestCustomerDuplicateEmail(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	status, body := c.write("POST", "/api/customers", map[string]any{"name": "", "email": "nope", "orgId": 0, "language": "xx"})
	f := fieldsOf(t, body)
	if status != 422 || f["name"] == "" || f["email"] == "" || f["orgId"] == "" || f["language"] == "" {
		t.Fatalf("validation: %d %s", status, body)
	}
	status, body = c.write("POST", "/api/customers", customerBody("Dup One", "dup.one@example.test", 1))
	if status != 201 {
		t.Fatalf("create: %d %s", status, body)
	}
	var made Customer
	decodeInto(t, body, &made)
	if made.Version != 1 || made.Blocked {
		t.Fatalf("created: %+v", made)
	}
	status, body = c.write("POST", "/api/customers", customerBody("Dup Two", "DUP.One@example.test", 1))
	if status != 422 || fieldsOf(t, body)["email"] == "" {
		t.Fatalf("duplicate: %d %s", status, body)
	}
	// Editing a customer keeps its own address, and taking another one is refused.
	b := customerBody("Dup One Renamed", "dup.one@example.test", 1)
	b["version"] = made.Version
	if status, body = c.write("PUT", "/api/customers/"+itoa(made.ID), b); status != 200 {
		t.Fatalf("own email: %d %s", status, body)
	}
	if count(t, e, `SELECT COUNT(*) FROM customers WHERE LOWER(email)='dup.one@example.test'`) != 1 {
		t.Fatal("one row")
	}
	if status, _ = e.observer().write("POST", "/api/customers", customerBody("Obs", "obs@example.test", 1)); status != 403 {
		t.Fatalf("observer: %d", status)
	}
}

func TestCustomerVersionConflict(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent, lead := e.agent(), e.lead()
	_, body := agent.write("POST", "/api/customers", customerBody("Conflict Co", "conflict@example.test", 1))
	var cu Customer
	decodeInto(t, body, &cu)
	save := func(c *client, name string, version int) (int, []byte) {
		b := customerBody(name, "conflict@example.test", 1)
		b["version"] = version
		return c.write("PUT", "/api/customers/"+itoa(cu.ID), b)
	}
	if status, out := save(lead, "Theirs", cu.Version); status != 200 {
		t.Fatalf("first: %d %s", status, out)
	}
	status, out := save(agent, "Mine", cu.Version)
	var p struct {
		Code    string   `json:"code"`
		Current Customer `json:"current"`
	}
	decodeInto(t, out, &p)
	if status != 409 || p.Code != "conflict" || p.Current.Name != "Theirs" || p.Current.Version != cu.Version+1 {
		t.Fatalf("second: %d %s", status, out)
	}
	if status, out = save(agent, "Mine", p.Current.Version); status != 200 {
		t.Fatalf("retry: %d %s", status, out)
	}
}

func TestBlockNeedsPermission(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent, lead := e.agent(), e.lead()
	b := customerBody("Blockable", "blockable@example.test", 1)
	b["blocked"] = true
	if status, out := agent.write("POST", "/api/customers", b); status != 403 {
		t.Fatalf("agent creates blocked: %d %s", status, out)
	}
	_, out := agent.write("POST", "/api/customers", customerBody("Blockable", "blockable@example.test", 1))
	var cu Customer
	decodeInto(t, out, &cu)
	b["version"] = cu.Version
	if status, out := agent.write("PUT", "/api/customers/"+itoa(cu.ID), b); status != 403 {
		t.Fatalf("agent blocks: %d %s", status, out)
	}
	// An agent may still edit other fields of the customer.
	ok := customerBody("Blockable Renamed", "blockable@example.test", 1)
	ok["version"] = cu.Version
	if status, out := agent.write("PUT", "/api/customers/"+itoa(cu.ID), ok); status != 200 {
		t.Fatalf("agent edit: %d %s", status, out)
	}
	b["version"] = cu.Version + 1
	if status, out := lead.write("PUT", "/api/customers/"+itoa(cu.ID), b); status != 200 {
		t.Fatalf("lead blocks: %d %s", status, out)
	}
	status, out := agent.write("POST", "/api/tickets", map[string]any{"subject": "For a blocked one", "body": "x", "priority": "low", "channel": "web", "customerId": cu.ID, "queueId": 1})
	if status != 422 || fieldsOf(t, out)["customerId"] == "" {
		t.Fatalf("ticket for blocked: %d %s", status, out)
	}
}
