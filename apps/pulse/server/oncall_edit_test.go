package main

import "testing"

// Screen 24: what the rotation editor and the policy editor save, who may, and what a second editor meets.

func TestScheduleEditByRole(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	body := scheduleBodyFor(dailyLayer("Base", []int64{4, 5}, nil, nil))
	expect(t, x.send("admin", "POST", "/api/schedules", body), 201)
	w := x.send("lead", "POST", "/api/schedules", body)
	expect(t, w, 201)
	made := asMap(t, w)
	path := "/api/schedules/" + fmtID(int64(made["id"].(float64)))
	for _, role := range []string{"engineer", "comms", "viewer"} {
		expect(t, x.send(role, "POST", "/api/schedules", body), 403)
		expect(t, x.send(role, "PUT", path, body), 403)
	}
	// The order of the people is the order of the shifts, and it comes back as it was sent.
	body["layers"].([]map[string]any)[0]["members"] = []int64{5, 4}
	body["version"] = 1
	w = x.send("lead", "PUT", path, body)
	expect(t, w, 200)
	members := asMap(t, w)["layers"].([]any)[0].(map[string]any)["members"].([]any)
	if members[0].(map[string]any)["id"].(float64) != 5 {
		t.Fatalf("members = %v", members)
	}
	// The same version again is a conflict that carries the schedule as it is now.
	w = x.send("lead", "PUT", path, body)
	expect(t, w, 409)
	if cur, ok := asMap(t, w)["current"].(map[string]any); !ok || cur["version"].(float64) != 2 {
		t.Fatalf("conflict = %s", w.Body.String())
	}
	// A schedule of another team is not the lead's to change.
	expect(t, x.send("lead", "PUT", "/api/schedules/3", body), 403)
}

func TestPolicyEditByRole(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	var team int64
	if err := x.store.db.QueryRow(`SELECT id FROM teams WHERE key='payments'`).Scan(&team); err != nil {
		t.Fatal(err)
	}
	body := map[string]any{"name": "Payments nights", "teamId": team, "repeat": 1, "version": 0, "levels": []any{
		map[string]any{"delayMinutes": 5, "targetKind": "schedule", "scheduleId": 1, "userId": nil},
		map[string]any{"delayMinutes": 15, "targetKind": "user", "scheduleId": nil, "userId": 5}}}
	w := x.send("lead", "POST", "/api/policies", body)
	expect(t, w, 201)
	path := "/api/policies/" + fmtID(int64(asMap(t, w)["id"].(float64)))
	for _, role := range []string{"engineer", "comms", "viewer"} {
		expect(t, x.send(role, "POST", "/api/policies", body), 403)
		expect(t, x.send(role, "PUT", path, body), 403)
	}
	body["version"], body["repeat"] = 1, 0
	expect(t, x.send("lead", "PUT", path, body), 200)
	w = x.send("lead", "PUT", path, body)
	expect(t, w, 409)
	if cur, ok := asMap(t, w)["current"].(map[string]any); !ok || cur["repeat"].(float64) != 0 {
		t.Fatalf("conflict = %s", w.Body.String())
	}
	body["version"] = 2
	body["levels"].([]any)[1].(map[string]any)["delayMinutes"] = 121
	w = x.send("admin", "PUT", path, body)
	expect(t, w, 422)
	if f := asMap(t, w)["fields"].(map[string]any); f["levels.1.delayMinutes"] == nil {
		t.Fatalf("fields = %v", f)
	}
}
