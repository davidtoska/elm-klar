package main

import (
	"fmt"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"slices"
	"strings"
	"testing"
	"time"
)

func TestTicketListPagingSortingFiltering(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	var all Page[Ticket]
	if c.get("/api/tickets?pageSize=25", &all) != 200 || all.Total != e.visibleTickets() || len(all.Items) != 25 || all.Page != 1 {
		t.Fatalf("first page: total %d items %d", all.Total, len(all.Items))
	}
	var p2 Page[Ticket]
	c.get("/api/tickets?pageSize=25&page=2", &p2)
	if p2.Items[0].ID == all.Items[0].ID {
		t.Fatal("page 2 repeats page 1")
	}
	// Sorting: ascending and descending by created agree with each other.
	var asc, desc Page[Ticket]
	c.get("/api/tickets?sort=created&dir=asc&pageSize=50", &asc)
	c.get("/api/tickets?sort=created&dir=desc&pageSize=50", &desc)
	for i := 1; i < len(asc.Items); i++ {
		if asc.Items[i-1].CreatedAt > asc.Items[i].CreatedAt {
			t.Fatal("ascending order broken")
		}
	}
	if asc.Items[0].ID == desc.Items[0].ID {
		t.Fatal("directions give the same first ticket")
	}
	var byPriority Page[Ticket]
	c.get("/api/tickets?sort=priority&dir=desc&pageSize=10", &byPriority)
	if byPriority.Items[0].Priority != "urgent" {
		t.Fatalf("priority sort starts with %s", byPriority.Items[0].Priority)
	}
	// Filtering agrees with the database.
	var open Page[Ticket]
	c.get("/api/tickets?status=new,open&pageSize=100", &open)
	if want := count(t, e, `SELECT COUNT(*) FROM tickets WHERE status IN ('new','open')`); open.Total != want {
		t.Fatalf("status filter: %d, want %d", open.Total, want)
	}
	for _, tk := range open.Items {
		if tk.Status != "new" && tk.Status != "open" {
			t.Fatalf("status filter leaked %s", tk.Status)
		}
	}
	var breached Page[Ticket]
	c.get("/api/tickets?sla=breached&pageSize=200", &breached)
	now := testNow.Format(timeLayout)
	want := count(t, e, `SELECT COUNT(*) FROM tickets WHERE status IN ('new','open','pending') AND (next_due_at<=? OR resolution_breached_at<>'')`, now)
	if breached.Total != want || want == 0 {
		t.Fatalf("breached: %d, want %d", breached.Total, want)
	}
	for _, tk := range breached.Items {
		if tk.Sla.State != "breached" {
			t.Fatalf("ticket %d is %s", tk.ID, tk.Sla.State)
		}
	}
	var risk, ok Page[Ticket]
	c.get("/api/tickets?sla=atRisk&pageSize=200", &risk)
	c.get("/api/tickets?sla=ok&pageSize=200", &ok)
	var paused Page[Ticket]
	c.get("/api/tickets?sla=paused&pageSize=200", &paused)
	if breached.Total+risk.Total+ok.Total+paused.Total != count(t, e, `SELECT COUNT(*) FROM tickets WHERE status IN ('new','open','pending')`) {
		t.Fatalf("sla buckets %d+%d+%d+%d do not add up to the active tickets", breached.Total, risk.Total, ok.Total, paused.Total)
	}
	var mine Page[Ticket]
	c.get("/api/tickets?assignee=me&pageSize=200", &mine)
	for _, tk := range mine.Items {
		if tk.AssigneeID == nil || *tk.AssigneeID != 1 {
			t.Fatal("assignee=me leaked another agent's ticket")
		}
	}
	var none Page[Ticket]
	c.get("/api/tickets?assignee=none&pageSize=200", &none)
	for _, tk := range none.Items {
		if tk.AssigneeID != nil {
			t.Fatal("assignee=none returned an assigned ticket")
		}
	}
	var search Page[Ticket]
	c.get("/api/tickets?q=refund&pageSize=200", &search)
	for _, tk := range search.Items {
		if !strings.Contains(strings.ToLower(tk.Subject+tk.Customer+tk.Org), "refund") {
			t.Fatalf("search returned %q", tk.Subject)
		}
	}
	var byID Page[Ticket]
	c.get("/api/tickets?q=%237", &byID)
	if byID.Total != 1 || byID.Items[0].ID != 7 {
		t.Fatalf("#7 search: %+v", byID.Total)
	}
	// Bad parameters are field errors, not 500s.
	for _, q := range []string{"sort=nope", "dir=up", "status=weird", "pageSize=0", "pageSize=9999", "page=x", "sla=late", "queue=a"} {
		if status := c.get("/api/tickets?"+q, nil); status != 422 {
			t.Fatalf("%s: %d", q, status)
		}
	}
	// LIKE wildcards in the query are literal.
	var wild Page[Ticket]
	c.get("/api/tickets?q=%25", &wild)
	if wild.Total != 0 {
		t.Fatalf("a literal %% matched %d tickets", wild.Total)
	}
}

func TestCreateTicketValidation(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	status, body := c.write("POST", "/api/tickets", map[string]any{"subject": "x", "priority": "wow"})
	f := fieldsOf(t, body)
	if status != 422 || f["subject"] == "" || f["body"] == "" || f["priority"] == "" || f["customerId"] == "" || f["queueId"] == "" || f["channel"] == "" {
		t.Fatalf("validation: %d %s", status, body)
	}
	before := count(t, e, `SELECT COUNT(*) FROM tickets`)
	status, body = c.write("POST", "/api/tickets", map[string]any{"subject": "Printer on fire", "body": "It is **smoking**.", "priority": "urgent", "channel": "web", "customerId": 1, "queueId": 2, "tags": []int{1, 5}})
	if status != 201 {
		t.Fatalf("create: %d %s", status, body)
	}
	var d Detail
	decodeInto(t, body, &d)
	if d.Ticket.Status != "new" || len(d.Messages) != 1 || len(d.Ticket.Tags) != 2 || d.Ticket.Sla.State != "ok" && d.Ticket.Sla.State != "atRisk" {
		t.Fatalf("created ticket: %+v", d.Ticket)
	}
	// The urgent first-response target is 15, 30 or 60 business minutes, by the plan of the
	// customer's organisation; Tuesday 13:00 Oslo is inside every calendar's hours.
	due := parseStamp(string(d.Ticket.FirstResponseDueAt)).Sub(testNow)
	if due != 15*time.Minute && due != 30*time.Minute && due != 60*time.Minute {
		t.Fatalf("urgent first-response due in %v", due)
	}
	if count(t, e, `SELECT COUNT(*) FROM tickets`) != before+1 {
		t.Fatal("one ticket added")
	}
	// An agent may not hand a new ticket to another agent.
	status, body = c.write("POST", "/api/tickets", map[string]any{"subject": "For someone else", "body": "x", "priority": "low", "channel": "web", "customerId": 1, "queueId": 1, "assigneeId": 2})
	if status != 422 || fieldsOf(t, body)["assigneeId"] == "" {
		t.Fatalf("agent assigning another: %d %s", status, body)
	}
}

func TestVersionConflictAndPermissions(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent, lead := e.agent(), e.lead()
	var d Detail
	var list Page[Ticket]
	agent.get("/api/tickets?assignee=none&status=new,open&pageSize=1", &list)
	if len(list.Items) == 0 {
		t.Skip("no unassigned ticket in the seed")
	}
	id := list.Items[0].ID
	agent.get(fmt.Sprintf("/api/tickets/%d", id), &d)
	tk := d.Ticket
	put := func(c *client, rev int, mutate func(m map[string]any)) (int, []byte) {
		m := map[string]any{"subject": tk.Subject, "status": tk.Status, "priority": tk.Priority, "queueId": tk.QueueID, "assigneeId": nil, "tags": []int{}, "version": rev}
		mutate(m)
		return c.write("PUT", fmt.Sprintf("/api/tickets/%d", id), m)
	}
	// An agent takes it.
	status, body := put(agent, tk.Version, func(m map[string]any) { m["assigneeId"] = 1; m["status"] = "open" })
	if status != 200 {
		t.Fatalf("take: %d %s", status, body)
	}
	// The old revision now conflicts and returns the current ticket.
	status, body = put(agent, tk.Version, func(m map[string]any) { m["subject"] = "Stale edit" })
	var p klar.Problem
	decodeInto(t, body, &p)
	if status != 409 || p.Code != "conflict" || p.Current == nil {
		t.Fatalf("stale revision: %d %s", status, body)
	}
	// A lead edits with the current revision and succeeds.
	agent.get(fmt.Sprintf("/api/tickets/%d", id), &d)
	if status, body = put(lead, d.Ticket.Version, func(m map[string]any) { m["assigneeId"] = 1; m["status"] = "open"; m["subject"] = "Renamed by lead" }); status != 200 {
		t.Fatalf("current revision: %d %s", status, body)
	}
}

func TestTicketUpdate(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	_, body := c.write("POST", "/api/tickets", map[string]any{"subject": "Edit me", "body": "Hello", "priority": "normal", "channel": "web", "customerId": 1, "queueId": 1})
	var made Detail
	decodeInto(t, body, &made)
	path := "/api/tickets/" + itoa(made.Ticket.ID)

	edit := map[string]any{"subject": "Edited", "status": "open", "priority": "high", "queueId": 2, "assigneeId": nil, "tags": []int{1, 2}, "version": made.Ticket.Version}
	bad := map[string]any{"subject": "x", "status": "nope", "priority": "high", "queueId": 0, "tags": []int{}, "version": made.Ticket.Version}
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
	if saved.Ticket.Subject != "Edited" || saved.Ticket.Priority != "high" || len(saved.Ticket.Tags) != 2 || saved.Ticket.Version != made.Ticket.Version+1 {
		t.Fatalf("saved ticket: %+v", saved.Ticket)
	}
	rows := count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='ticket.update' AND entity_id=?`, made.Ticket.ID)
	if status, _ = c.do("PUT", path, edit, "edit-key-1"); status != 200 {
		t.Fatalf("replay: %d", status)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='ticket.update' AND entity_id=?`, made.Ticket.ID) != rows {
		t.Fatal("a repeated key wrote again")
	}

	// The revision in `edit` is now stale.
	status, out = c.write("PUT", path, edit)
	if status != 409 {
		t.Fatalf("stale revision: %d %s", status, out)
	}

	// A solved ticket needs an assignee (slice S8), so the solving save names one.
	solve := map[string]any{"subject": "Edited", "status": "solved", "priority": "high", "queueId": 2, "assigneeId": 2, "tags": []int{1, 2}, "version": saved.Ticket.Version, "topicId": 7}
	if status, out = c.write("PUT", path, solve); status != 200 {
		t.Fatalf("solve: %d %s", status, out)
	}
}

func TestTicketVersionConflict(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	_, body := c.write("POST", "/api/tickets", map[string]any{"subject": "Race me", "body": "Hello", "priority": "normal", "channel": "web", "customerId": 1, "queueId": 1})
	var made Detail
	decodeInto(t, body, &made)
	path := "/api/tickets/" + itoa(made.Ticket.ID)
	change := func(priority string, version int) (int, []byte) {
		return c.write("PUT", path, map[string]any{"subject": "Race me", "status": "open", "priority": priority, "queueId": 1, "assigneeId": nil, "tags": []int{}, "version": version})
	}
	if status, out := change("high", made.Ticket.Version); status != 200 {
		t.Fatalf("first change: %d %s", status, out)
	}
	status, out := change("urgent", made.Ticket.Version)
	var p klar.Problem
	decodeInto(t, out, &p)
	if status != 409 || p.Code != "conflict" || p.Current == nil {
		t.Fatalf("stale change: %d %s", status, out)
	}
	if !strings.Contains(string(out), "\"priority\":\"high\"") || !strings.Contains(string(out), "\"version\":"+itoa(int64(made.Ticket.Version+1))) {
		t.Fatalf("the 409 must carry the current ticket: %s", out)
	}
}

func TestFollowers(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.agent()
	_, body := c.write("POST", "/api/tickets", map[string]any{"subject": "Follow me", "body": "Hello", "priority": "normal", "channel": "web", "customerId": 1, "queueId": 1})
	var made Detail
	decodeInto(t, body, &made)
	path := "/api/tickets/" + itoa(made.Ticket.ID) + "/followers"
	status, out := c.write("POST", path, map[string]any{"userIds": []int{2, 3}})
	var d Detail
	decodeInto(t, out, &d)
	if status != 200 || len(d.Followers) != 2 || d.Ticket.Version != made.Ticket.Version {
		t.Fatalf("follow: %d %s", status, out)
	}
	if status, out = c.write("POST", path, map[string]any{"userIds": []int{3}}); status != 200 {
		t.Fatalf("shrink: %d %s", status, out)
	}
	decodeInto(t, out, &d)
	if len(d.Followers) != 1 || d.Followers[0].ID != 3 {
		t.Fatalf("the set is replaced: %+v", d.Followers)
	}
	if status, _ = c.write("POST", path, map[string]any{"userIds": []int{99999}}); status != 422 {
		t.Fatalf("unknown user: %d", status)
	}
	if _, err := e.store.db.Exec(`UPDATE users SET active=0 WHERE id=4`); err != nil {
		t.Fatal(err)
	}
	if status, _ = c.write("POST", path, map[string]any{"userIds": []int{4}}); status != 422 {
		t.Fatalf("inactive user: %d", status)
	}
	// A change of an older list leaves a follower that a colleague added meanwhile: I saw two,
	// took one away and put another in; the colleague had put in a fourth.
	set := func(body map[string]any) []int64 {
		status, body2 := e.lead().write("POST", path, body)
		if status != 200 {
			t.Fatalf("followers %v: %d %s", body, status, body2)
		}
		var d Detail
		decodeInto(t, body2, &d)
		ids := []int64{}
		for _, f := range d.Followers {
			ids = append(ids, f.ID)
		}
		slices.Sort(ids)
		return ids
	}
	set(map[string]any{"userIds": []int64{1, 2, 6}})
	got := set(map[string]any{"from": []int64{1, 2}, "userIds": []int64{2, 3}})
	if want := []int64{2, 3, 6}; !slices.Equal(got, want) {
		t.Errorf("followers on top of a colleague's: %v, want %v", got, want)
	}
	if status, _ = c.write("POST", "/api/tickets/9999999/followers", map[string]any{"userIds": []int{}}); status != 404 {
		t.Fatalf("unknown ticket: %d", status)
	}
}
