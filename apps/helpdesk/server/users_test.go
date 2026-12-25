package main

import (
	"fmt"
	"strings"
	"testing"
)

// newStaff creates an agent through the API and gives them two open tickets.
func newStaff(t *testing.T, e *env, admin *client, email string) (int64, []int64) {
	t.Helper()
	status, body := admin.write("POST", "/api/users", map[string]any{"email": email, "name": "Test Person", "role": "agent", "password": "a-long-password-1", "queues": []int64{1}, "capacity": 7})
	if status != 201 {
		t.Fatalf("create: %d %s", status, body)
	}
	id := e.userID(email)
	rows, err := e.store.db.Query(`SELECT id FROM tickets WHERE status='open' ORDER BY id LIMIT 2`)
	if err != nil {
		t.Fatal(err)
	}
	var tickets []int64
	for rows.Next() {
		var tid int64
		if err = rows.Scan(&tid); err != nil {
			t.Fatal(err)
		}
		tickets = append(tickets, tid)
	}
	rows.Close()
	if len(tickets) != 2 {
		t.Fatalf("tickets to give: %v", tickets)
	}
	for _, tid := range tickets {
		if _, err = e.store.db.Exec(`UPDATE tickets SET assignee_id=? WHERE id=?`, id, tid); err != nil {
			t.Fatal(err)
		}
	}
	return id, tickets
}

func TestUsersListAndDetail(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin := e.admin()
	id, _ := newStaff(t, e, admin, "new.person@helpdesk.test")
	var page struct {
		Items []UserRow
		Total int
	}
	if status := admin.get("/api/users?page=1&pageSize=5&q=new.person", &page); status != 200 || page.Total != 1 || len(page.Items) != 1 {
		t.Fatalf("paged list: %d %+v", status, page)
	}
	u := page.Items[0]
	if u.ActiveTickets != 2 || u.Capacity != 7 || len(u.Queues) != 1 || u.Queues[0].ID != 1 || u.Email == "" {
		t.Fatalf("row: %+v", u)
	}
	var one UserRow
	if status := admin.get(fmt.Sprintf("/api/users/%d", id), &one); status != 200 || one.ActiveTickets != 2 {
		t.Fatalf("detail: %d %+v", status, one)
	}
	if status := e.lead().get(fmt.Sprintf("/api/users/%d", id), nil); status != 403 {
		t.Fatalf("a lead reads a user: %d", status)
	}
	var flat struct{ Items []User }
	if status := e.agent().get("/api/users?page=1", &flat); status != 200 || len(flat.Items) == 0 {
		t.Fatalf("the agent's list: %d", status)
	}
}

func TestDeactivateUnassigns(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin := e.admin()
	id, tickets := newStaff(t, e, admin, "leaving@helpdesk.test")
	var one UserRow
	admin.get(fmt.Sprintf("/api/users/%d", id), &one)
	status, body := admin.write("PUT", fmt.Sprintf("/api/users/%d", id), map[string]any{"name": one.Name, "role": one.Role, "active": false, "version": one.Version})
	if status != 200 {
		t.Fatalf("deactivate: %d %s", status, body)
	}
	var out struct {
		Unassigned int
		Active     bool
	}
	decodeInto(t, body, &out)
	if out.Unassigned != 2 || out.Active {
		t.Fatalf("answer: %s", body)
	}
	for _, tid := range tickets {
		if count(t, e, `SELECT COUNT(*) FROM tickets WHERE id=? AND assignee_id IS NULL`, tid) != 1 {
			t.Fatalf("ticket %d is still assigned", tid)
		}
		if count(t, e, `SELECT COUNT(*) FROM ticket_events WHERE ticket_id=? AND kind='assignee' AND from_value=? AND to_value='none'`, tid, fmt.Sprint(id)) != 1 {
			t.Fatalf("ticket %d has no event", tid)
		}
		var d Detail
		admin.get(fmt.Sprintf("/api/tickets/%d", tid), &d)
		if len(d.History) == 0 || d.History[0].User != "Alma Strand" || !strings.Contains(d.History[0].Detail, fmt.Sprintf(`{"field":"assigneeId","from":%q,"to":""}`, one.Name)) {
			t.Fatalf("the history of ticket %d does not say who took it from %s: %+v", tid, one.Name, d.History)
		}
	}
	if count(t, e, `SELECT COUNT(*) FROM notifications WHERE kind='unassigned'`) == 0 {
		t.Fatal("no lead was told")
	}
	if status, _ := e.anon().do("POST", "/api/session", map[string]string{"email": "leaving@helpdesk.test", "password": "a-long-password-1"}, ""); status != 401 {
		t.Fatalf("a deactivated user signs in: %d", status)
	}
}

func TestSelfDemotionRefused(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin := e.admin()
	me := e.userID("admin@helpdesk.test")
	var one UserRow
	admin.get(fmt.Sprintf("/api/users/%d", me), &one)
	for name, in := range map[string]map[string]any{
		"role":       {"name": one.Name, "role": "lead", "version": one.Version},
		"deactivate": {"name": one.Name, "role": "admin", "active": false, "version": one.Version},
	} {
		if status, body := admin.write("PUT", fmt.Sprintf("/api/users/%d", me), in); status != 422 {
			t.Fatalf("%s: %d %s", name, status, body)
		}
	}
	if count(t, e, `SELECT COUNT(*) FROM users WHERE id=? AND role_name='admin' AND active=1`, me) != 1 {
		t.Fatal("the admin changed")
	}
}
