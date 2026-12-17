package main

import (
	"fmt"
	"testing"
)

func TestProjectsAndLabels(t *testing.T) {
	a := newApp(t, 100)
	admin := a.admin()
	r := a.send(admin, "POST", "/api/projects", map[string]any{"key": "web", "name": "Duplicate"})
	expect(t, r, 422)
	r = a.send(admin, "POST", "/api/projects", map[string]any{"key": "OPS", "name": "Operations"})
	expect(t, r, 201)
	var pd ProjectDetail
	r.into(t, &pd)
	if len(pd.Workflow) != 3 { // the Simple template, the default since S22
		t.Fatalf("default workflow has %d statuses", len(pd.Workflow))
	}
	flow := map[string]any{"statuses": []map[string]string{{"key": "open", "name": "Open", "category": "todo"}, {"key": "closed", "name": "Closed", "category": "done"}}}
	expect(t, a.send(admin, "PUT", fmt.Sprintf("/api/projects/%d/workflow", pd.ID), flow), 200)
	// A status that issues use cannot be dropped.
	r = a.send(admin, "PUT", "/api/projects/1/workflow", flow)
	expect(t, r, 422)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/projects/%d/labels", pd.ID), map[string]any{"name": "urgent-fix", "color": "#ff0000"}), 201)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/projects/%d/labels", pd.ID), map[string]any{"name": "urgent-fix", "color": "red"}), 422)
}
