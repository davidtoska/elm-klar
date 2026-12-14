package main

import (
	"fmt"
	"testing"
)

func TestSprintLifecycle(t *testing.T) {
	a := newApp(t, 600)
	admin := a.admin()
	var active, planned, second int64
	_ = a.store.db.QueryRow(`SELECT id FROM sprints WHERE project=1 AND state='active'`).Scan(&active)
	_ = a.store.db.QueryRow(`SELECT id FROM sprints WHERE project=1 AND state='planned' ORDER BY id LIMIT 1`).Scan(&planned)
	_ = a.store.db.QueryRow(`SELECT id FROM sprints WHERE project=1 AND state='planned' ORDER BY id DESC LIMIT 1`).Scan(&second)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/v1/sprints/%d/start", planned), nil), 409) // one is active
	r := a.send(admin, "POST", "/api/v1/sprints", map[string]any{"projectId": 1, "name": "", "startDate": "2027-02-10", "endDate": "2027-02-01", "capacity": -4})
	expect(t, r, 422)
	var p Problem
	r.into(t, &p)
	if p.Fields["name"] == "" || p.Fields["endDate"] == "" || p.Fields["capacity"] == "" {
		t.Fatalf("sprint messages: %v", p.Fields)
	}
	open := a.count(`SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.sprint=? AND w.category<>'done'`, active)
	r = a.send(admin, "POST", fmt.Sprintf("/api/v1/sprints/%d/close", active), map[string]any{"moveOpenTo": planned})
	expect(t, r, 200)
	if a.count(`SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.sprint=? AND w.category<>'done'`, active) != 0 {
		t.Fatal("open issues must leave a closed sprint")
	}
	if open > 0 && a.count(`SELECT count(*) FROM issues WHERE sprint=?`, planned) < open {
		t.Fatal("open issues should have moved to the planned sprint")
	}
	expect(t, a.send(admin, "PUT", fmt.Sprintf("/api/v1/sprints/%d", active), map[string]any{"name": "Late"}), 409)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/v1/sprints/%d/start", planned), nil), 200)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/v1/sprints/%d/start", second), nil), 409)
	var list struct{ Items []SprintRow }
	a.get(admin, "/api/v1/sprints?project=WEB&state=active").into(t, &list)
	if len(list.Items) != 1 || list.Items[0].ID != planned {
		t.Fatalf("active sprints: %+v", list.Items)
	}
}
