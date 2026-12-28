package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

func workBody() object {
	return object{"title": "Launch verification", "description": "Verify the delivery", "project": "Warehouse launch", "assignee": "cleo@example.com", "due": "2026-11-04", "priority": "high", "checklist": "Inspect delivery\nVerify stock"}
}
func workRecord(t *testing.T, h *testHost, id string) workTask {
	t.Helper()
	var raw string
	var task workTask
	if err := h.app.store.db.QueryRow("SELECT record FROM work_tasks WHERE id=?", id).Scan(&raw); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal([]byte(raw), &task); err != nil {
		t.Fatal(err)
	}
	return task
}

// TestStandardSeedKeepsWorkplaceNumbers is the one test that seeds the standard size
// (5 006 people, 30 000 tasks); the numbers are the ones the frozen browser files assert.
func TestStandardSeedKeepsWorkplaceNumbers(t *testing.T) {
	if testing.Short() {
		t.Skip("standard seed size: run without -short")
	}
	file := filepath.Join(t.TempDir(), "enterprise.sqlite")
	began := time.Now()
	h := hostSized(t, file, "/calendar-app", true, "", "standard")
	t.Logf("standard seed, first start: %s", time.Since(began))
	config, _ := h.call("GET", "/config.json", "", nil, 200)
	check(t, len(objects(config["demo"])) == 6, "six entries in demo")
	more := objects(config["demoMore"])
	check(t, len(more) == 1 && str(more[0]["email"]) == "employee5000@example.test", "Gro Aasen in demoMore")
	ada := h.login("ada@example.com")
	h.call("GET", "/api/workplace", "", nil, 401)
	start := time.Now()
	data, _ := h.call("GET", "/api/workplace", ada, nil, 200)
	t.Logf("30k task SQL snapshot: %s", time.Since(start))
	check(t, number(obj(data["stats"])["employees"]) == 5006, "5006 employees")
	check(t, number(data["total"]) == 30000 && len(objects(data["tasks"])) == 25, "bounded 25-task page")
	check(t, len(objects(data["employees"])) == 25 && len(objects(data["projects"])) == 12, "bounded directory and project aggregates")
	var meetings int
	if err := h.app.store.db.QueryRow("SELECT COUNT(*) FROM events JOIN calendars ON calendars.id=events.calendar_id WHERE json_extract(calendars.record,'$.summary') LIKE '% planning'").Scan(&meetings); err != nil {
		t.Fatal(err)
	}
	check(t, meetings == 2400, "2400 department meetings")
	second, _ := h.call("GET", "/api/workplace?page=1", ada, nil, 200)
	check(t, str(objects(data["tasks"])[0]["id"]) != str(objects(second["tasks"])[0]["id"]), "stable different pages")
	filtered, _ := h.call("GET", "/api/workplace?q=TASK-000001", ada, nil, 200)
	check(t, number(filtered["total"]) == 1, "SQL title/id search")
	sorted, _ := h.call("GET", "/api/workplace?sort=title&direction=desc", ada, nil, 200)
	list := objects(sorted["tasks"])
	for i := 1; i < len(list); i++ {
		check(t, str(list[i-1]["title"]) >= str(list[i]["title"]), "server sorting before pagination")
	}
	literal, _ := h.call("GET", "/api/workplace?q=%25", ada, nil, 200)
	check(t, number(literal["total"]) == 0, "SQL wildcards treated literally")
	h.call("GET", "/api/workplace?page=-1", ada, nil, 400)
	people, _ := h.call("GET", "/api/workplace/people?q=Cleo", ada, nil, 200)
	check(t, number(people["total"]) == 1 && str(objects(people["items"])[0]["email"]) == "cleo@example.com", "server employee search")
	mine, _ := h.call("GET", "/api/workplace?mine=true&status=review", h.login("frida@example.com"), nil, 200)
	for _, item := range objects(mine["tasks"]) {
		check(t, str(item["assignee"]) == "frida@example.com" && str(item["status"]) == "review", "composed SQL filters")
	}
	var plan string
	var id, parent, unused int
	if err := h.app.store.db.QueryRow("EXPLAIN QUERY PLAN SELECT id FROM work_tasks WHERE assignee=? ORDER BY due,id LIMIT 25", "cleo@example.com").Scan(&id, &parent, &unused, &plan); err != nil {
		t.Fatal(err)
	}
	check(t, strings.Contains(plan, "work_task_assignee"), "assignee filter uses index")
	var engineering int
	if err := h.app.store.db.QueryRow("SELECT COUNT(*) FROM work_employees WHERE department='Engineering'").Scan(&engineering); err != nil {
		t.Fatal(err)
	}
	check(t, engineering > 500, "Engineering has more than 500 employees")
	reopened := hostSized(t, file, "/calendar-app", true, "", "standard")
	restored, _ := reopened.call("GET", "/api/workplace", ada, nil, 200)
	check(t, number(restored["total"]) == 30000, "restart does not reseed")
}

func TestWorkplacePermissionsApprovalsCalendarAndConflicts(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "flow.sqlite"), "", true, "")
	ada, bob, cleo, dana, evan := h.login("ada@example.com"), h.login("bob@example.com"), h.login("cleo@example.com"), h.login("dana@example.com"), h.login("evan@example.com")
	h.call("POST", "/api/workplace/tasks", cleo, workBody(), 403)
	h.call("POST", "/api/workplace/tasks", evan, workBody(), 403)
	created, _ := h.call("POST", "/api/workplace/tasks", bob, workBody(), 200)
	id := str(created["id"])
	path := "/api/workplace/tasks/" + id
	act := func(cookie, action string, extra object, status int) {
		t.Helper()
		body := object{"action": action, "version": workRecord(t, h, id).Version}
		for k, v := range extra {
			body[k] = v
		}
		h.call("POST", path, cookie, body, status)
	}
	act(evan, "comment", object{"comment": "No writes"}, 403)
	act(h.login("frida@example.com"), "start", nil, 403)
	act(cleo, "submit", nil, 400)
	check(t, workRecord(t, h, id).Status == "todo", "failed mutation rolled back")
	act(cleo, "start", nil, 200)
	started := workRecord(t, h, id).Version
	act(cleo, "start", nil, 200)
	check(t, workRecord(t, h, id).Version == started && h.count("SELECT COUNT(*) FROM work_audit WHERE action LIKE 'start:%' AND task_id='"+id+"'") == 1, "work is started once, whatever is pressed")
	act(bob, "reassign", object{"assignee": "cleo@example.com"}, 200)
	check(t, workRecord(t, h, id).Version == started, "given to the one who has it already changes nothing")
	act(cleo, "check", object{"index": 0.5, "done": true}, 400)
	act(cleo, "check", object{"index": 0, "done": true}, 200)
	act(cleo, "check", object{"index": 1, "done": true}, 200)
	act(cleo, "comment", object{"comment": "Verified all stock."}, 200)
	act(cleo, "submit", nil, 200)
	act(cleo, "check", object{"index": 0}, 409)
	act(cleo, "approve", nil, 403)
	act(ada, "approve", nil, 403)
	act(bob, "reject", nil, 400)
	act(bob, "reject", object{"comment": "Include delivery evidence."}, 200)
	act(cleo, "reopen", nil, 200)
	check(t, len(workRecord(t, h, id).Decisions) == 0, "reopen resets decisions")
	kept := workRecord(t, h, id).Rejection
	check(t, kept != nil && kept.Comment == "Include delivery evidence." && kept.Approver == "bob@example.com", "the assignee still reads what to correct")
	act(cleo, "submit", nil, 200)
	act(dana, "approve", nil, 200)
	act(bob, "approve", nil, 403)
	act(ada, "approve", nil, 200)
	check(t, workRecord(t, h, id).Status == "done", "two independent approvals finish work")
	check(t, workRecord(t, h, id).Rejection == nil, "approved work has nothing left to correct")
	act(bob, "schedule", object{"calendarId": "ada@example.com"}, 404)
	act(ada, "schedule", object{"calendarId": "ada@example.com"}, 200)
	task := workRecord(t, h, id)
	check(t, task.EventID != "", "task linked to event")
	act(ada, "schedule", object{"calendarId": "ada@example.com"}, 409)
	events, _ := h.call("GET", primaryEvents()+"?q=Launch", cleo, nil, 200)
	check(t, len(objects(events["items"])) == 1, "assignee receives invitation on own primary calendar")
	invitePath := primaryEvents() + "/" + task.EventID
	h.call("PATCH", invitePath, cleo, object{"attendees": []object{{"email": "cleo@example.com", "responseStatus": "accepted"}}}, 200)
	var count int
	if err := h.app.store.db.QueryRow("SELECT COUNT(*) FROM work_audit WHERE task_id=?", id).Scan(&count); err != nil {
		t.Fatal(err)
	}
	check(t, count >= 10, "successful actions audited")
	stale := object{"action": "comment", "comment": "Outdated", "version": 1}
	h.call("POST", path, bob, stale, 409)
	// Two sessions race with exactly the same version; one commits, one conflicts.
	version := task.Version
	var wg sync.WaitGroup
	for i := 0; i < 2; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			raw := fmt.Sprintf(`{"action":"comment","comment":"Race %d","version":%d}`, i, version)
			// Use the server's transaction path without a helper that asserts an order.
			req, err := http.NewRequest("POST", h.server.URL+path, strings.NewReader(raw))
			if err != nil {
				t.Error(err)
				return
			}
			req.Header.Set("Cookie", bob)
			response, err := http.DefaultClient.Do(req)
			if err != nil {
				t.Error(err)
				return
			}
			defer response.Body.Close()
			if response.StatusCode != 200 && response.StatusCode != 409 {
				t.Errorf("race status %d", response.StatusCode)
			}
		}(i)
	}
	wg.Wait()
	check(t, workRecord(t, h, id).Version == version+1, "only one concurrent change commits")
	created, _ = h.call("POST", "/api/workplace/tasks", ada, workBody(), 200)
	id = str(created["id"])
	path = "/api/workplace/tasks/" + id
	act(ada, "schedule", object{"calendarId": "ada@example.com"}, 200)
	act(bob, "reassign", object{"assignee": "frida@example.com"}, 404)
	check(t, workRecord(t, h, id).Assignee == "cleo@example.com", "calendar ACL failure leaves task assignment intact")
	act(ada, "reassign", object{"assignee": "frida@example.com"}, 200)
	linked := workRecord(t, h, id)
	h.call("GET", primaryEvents()+"/"+linked.EventID, cleo, nil, 404)
	h.call("GET", primaryEvents()+"/"+linked.EventID, h.login("frida@example.com"), nil, 200)
	if _, err := h.app.store.db.Exec("CREATE TRIGGER fail_work_audit BEFORE INSERT ON work_audit BEGIN SELECT RAISE(ABORT,'injected audit failure'); END"); err != nil {
		t.Fatal(err)
	}
	act(ada, "start", nil, 500)
	check(t, workRecord(t, h, id).Version == linked.Version && workRecord(t, h, id).Status == "todo", "audit failure rolls back work mutation")
}

func TestWorkplaceRolesAndBootstrap(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "roles.sqlite"), "", true, "")
	ada := h.login("ada@example.com")
	cleo := h.login("cleo@example.com")
	body := object{"email": "cleo@example.com", "role": "manager", "department": "Engineering", "previousRole": "employee", "previousDepartment": "Finance"}
	h.call("POST", "/api/workplace/employees", cleo, body, 403)
	h.call("POST", "/api/workplace/employees", ada, body, 200)
	// The same save again, which the page sends when the first answer was lost: it is so already, and the trail has one
	// row. A save of something else that was made from the old role is refused.
	trail := h.count("SELECT COUNT(*) FROM work_audit")
	h.call("POST", "/api/workplace/employees", ada, body, 200)
	check(t, h.count("SELECT COUNT(*) FROM work_audit") == trail, "a role that is so already is not logged again")
	h.call("POST", "/api/workplace/employees", ada, object{"email": "cleo@example.com", "role": "auditor", "department": "Engineering", "previousRole": "employee", "previousDepartment": "Finance"}, 409)
	h.call("POST", "/api/workplace/tasks", cleo, workBody(), 200)
	body["email"] = "ada@example.com"
	h.call("POST", "/api/workplace/employees", ada, body, 400)
	h.call("POST", "/auth/demo", "", object{"email": "employee0001@example.test"}, 404)
	h.call("POST", "/auth/register", "", object{"email": "employee0001@example.test", "name": "Claimed manager", "password": "calendar123"}, 400)
	config, _ := h.call("GET", "/config.json", "", nil, 200)
	check(t, len(objects(config["demo"])) == 6, "only six demo sign-ins")
	empty := host(t, filepath.Join(t.TempDir(), "empty.sqlite"), "", false, "")
	_, r := empty.call("POST", "/auth/register", "", object{"name": "Owner", "email": "owner@example.org", "password": "calendar123"}, 200)
	cookie := strings.Split(r.Header.Get("Set-Cookie"), ";")[0]
	_, secondResponse := empty.call("POST", "/auth/register", "", object{"name": "Second employee", "email": "second@example.org", "password": "calendar123"}, 200)
	secondCookie := strings.Split(secondResponse.Header.Get("Set-Cookie"), ";")[0]
	// The client reads the session first, and shows its menu by it: the role is there already.
	first, _ := empty.call("GET", "/api/session", cookie, nil, 200)
	check(t, str(first["role"]) == "admin" && contains(stringsOf(first["permissions"]), "org.manage"), "the first account is administrator before the workplace is opened")
	second, _ := empty.call("GET", "/api/session", secondCookie, nil, 200)
	check(t, str(second["role"]) == "employee" && !contains(stringsOf(second["permissions"]), "org.manage"), "the second is not")
	secondSnapshot, _ := empty.call("GET", "/api/workplace", secondCookie, nil, 200)
	check(t, str(secondSnapshot["role"]) == "employee", "opening workspace first does not elevate the second registered account")
	snapshot, _ := empty.call("GET", "/api/workplace", cookie, nil, 200)
	check(t, str(snapshot["role"]) == "admin" && number(snapshot["total"]) == 0, "empty real organization bootstraps without dummy data")
}

// A task that is started under the filter "To do" leaves the list, and is still sent as the one that is open.
func TestWorkplaceSendsTheOpenTask(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "open.sqlite"), "", true, "")
	cleo := h.login("cleo@example.com")
	data, _ := h.call("GET", "/api/workplace?mine=true&status=todo", cleo, nil, 200)
	check(t, data["opened"] == nil, "no task is open")
	task := objects(data["tasks"])[0]
	path := "/api/workplace?mine=true&status=todo&open=" + str(task["id"])
	h.call("POST", "/api/workplace/tasks/"+str(task["id"]), cleo, object{"version": task["version"], "action": "start"}, 200)
	data, _ = h.call("GET", path, cleo, nil, 200)
	for _, item := range objects(data["tasks"]) {
		check(t, item["id"] != task["id"], "the started task has left the list")
	}
	opened := obj(data["opened"])
	check(t, opened["id"] == task["id"] && opened["status"] == "in-progress", "the open task is sent beside the list")
	data, _ = h.call("GET", "/api/workplace?open=TASK-none", cleo, nil, 200)
	check(t, data["opened"] == nil, "an unknown id is no task")
}

// f3-8: the event of a task is told by the name of its calendar and its date, to those who may open it.
func TestWorkplaceTellsTheEventOfATask(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "event.sqlite"), "", true, "")
	ada, bob, cleo := h.login("ada@example.com"), h.login("bob@example.com"), h.login("cleo@example.com")
	created, _ := h.call("POST", "/api/workplace/tasks", ada, workBody(), 200)
	id := str(created["id"])
	act := func(action string, extra object, status int) {
		t.Helper()
		extra["action"], extra["version"] = action, workRecord(t, h, id).Version
		h.call("POST", "/api/workplace/tasks/"+id, ada, extra, status)
	}
	event := func(cookie string) object {
		t.Helper()
		data, _ := h.call("GET", "/api/workplace?open="+id, cookie, nil, 200)
		opened := obj(data["opened"])
		check(t, opened["id"] == id, "the task is open")
		return obj(opened["event"])
	}
	check(t, len(event(ada)) == 0, "no event yet")
	act("schedule", object{"calendarId": "ada@example.com"}, 200)
	task := workRecord(t, h, id)
	for name, cookie := range map[string]string{"the owner of the calendar": ada, "the one who is invited": cleo} {
		got := event(cookie)
		check(t, got["open"] == true && got["calendar"] == "Ada Lovelace" && got["date"] == task.Due && got["gone"] == false, name+" reads which calendar and when")
	}
	hidden := event(bob)
	check(t, hidden["open"] == false && hidden["calendar"] == "" && hidden["date"] == "" && hidden["gone"] == false, "somebody without access is only told that there is one")
	h.call("DELETE", primaryEvents()+"/"+task.EventID, ada, nil, 204)
	check(t, event(ada)["gone"] == true, "an event that was removed is told as removed")
	act("schedule", object{"calendarId": "ada@example.com"}, 200)
	check(t, workRecord(t, h, id).EventID != task.EventID && event(ada)["open"] == true, "and the deadline can be put in a calendar again")
}
