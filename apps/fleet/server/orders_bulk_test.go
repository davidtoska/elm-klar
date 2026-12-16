package main

import (
	"fmt"
	"testing"
)

func TestOrderBulkAllMatching(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	// Orders due in the future, so the date rule of setDueOn can be met: the filter is on
	// customer 1 (new and planned orders both exist among all customers; the test picks its own).
	tomorrow := addDays(app.srv.today(), 5)
	var planned, fresh int64
	_ = app.store.db.QueryRow("SELECT id FROM orders WHERE status='planned' ORDER BY id LIMIT 1").Scan(&planned)
	_ = app.store.db.QueryRow("SELECT id FROM orders WHERE status='new' ORDER BY id LIMIT 1").Scan(&fresh)
	if planned == 0 || fresh == 0 {
		t.Fatal("seed has no planned or new order")
	}
	// All matching: the whole list narrowed to status new,planned in one depot, minus one exception.
	var depot int64
	_ = app.store.db.QueryRow("SELECT depot_id FROM orders WHERE id=?", planned).Scan(&depot)
	filter := map[string]string{"status": "new,planned", "depot": fmt.Sprint(depot), "window": "all"}
	want := ordersWhere(t, app, "status IN ('new','planned') AND depot_id=?", depot)
	if want < 2 {
		t.Fatalf("only %d orders match", want)
	}
	inList := int(app.one("SELECT depot_id=? FROM orders WHERE id=?", depot, fresh))
	want -= inList
	r := c.write("POST", "/api/orders/bulk", map[string]any{
		"target": map[string]any{"filter": filter, "except": []int64{fresh}},
		"action": "setDueOn", "value": tomorrow,
	})
	expect(t, r, 200)
	skipped, _ := r.body["skipped"].([]any)
	plannedCount := ordersWhere(t, app, "status='planned' AND depot_id=?", depot)
	if int(num(r.body["changed"]))+len(skipped) != want {
		t.Errorf("changed %v + skipped %d, want %d: %s", r.body["changed"], len(skipped), want, r.raw)
	}
	if len(skipped) != plannedCount {
		t.Errorf("skipped %d, planned orders %d", len(skipped), plannedCount)
	}
	found := false
	for _, s := range skipped {
		m := s.(map[string]any)
		if num(m["id"]) == planned && m["reason"] == "plannedOnRoute" {
			found = true
		}
	}
	if !found {
		t.Errorf("planned order %d is not skipped as plannedOnRoute: %s", planned, r.raw)
	}
	if got := app.one("SELECT COUNT(*) FROM orders WHERE id=? AND due_on=?", fresh, tomorrow); got != 0 {
		t.Error("the excepted order changed")
	}
	if got := ordersWhere(t, app, "status='new' AND depot_id=? AND due_on=?", depot, tomorrow); got == 0 {
		t.Error("no new order took the date")
	}

	// Picked ids: hold moves a planned order off its route; a bad action and both targets are 422.
	r = c.write("POST", "/api/orders/bulk", map[string]any{"target": map[string]any{"ids": []int64{planned, fresh}}, "action": "hold"})
	expect(t, r, 200)
	if num(r.body["changed"]) != 2 {
		t.Errorf("hold: %s", r.raw)
	}
	if st := app.one("SELECT status='on_hold' AND route_id IS NULL FROM orders WHERE id=?", planned); st != 1 {
		t.Error("the planned order is not on hold and off its route")
	}
	r = c.write("POST", "/api/orders/bulk", map[string]any{"target": map[string]any{"ids": []int64{planned}}, "action": "cancel"})
	expect(t, r, 200)
	r = c.write("POST", "/api/orders/bulk", map[string]any{"target": map[string]any{"ids": []int64{planned}}, "action": "hold"})
	expect(t, r, 200)
	if sk := r.body["skipped"].([]any); len(sk) != 1 || sk[0].(map[string]any)["reason"] != "wrongState" {
		t.Errorf("a cancelled order is skipped as wrongState: %s", r.raw)
	}
	expect(t, c.write("POST", "/api/orders/bulk", map[string]any{"target": map[string]any{}, "action": "hold"}), 422)
	expect(t, c.write("POST", "/api/orders/bulk", map[string]any{"target": map[string]any{"ids": []int64{1}}, "action": "explode"}), 422)
	expect(t, c.write("POST", "/api/orders/bulk", map[string]any{"target": map[string]any{"ids": []int64{1}}, "action": "setPriority", "value": "urgent"}), 422)
	expect(t, app.driver().write("POST", "/api/orders/bulk", map[string]any{"target": map[string]any{"ids": []int64{1}}, "action": "hold"}), 403)
}

func TestSavedViewsPerUser(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	expect(t, c.get("/api/views/nothing"), 404)
	views := []map[string]any{{"v": 1, "name": "Mine", "rule": map[string]any{}}}
	expect(t, c.write("PUT", "/api/views/orders", views), 200)
	r := c.get("/api/views/orders")
	expect(t, r, 200)
	if len(r.raw) < 10 {
		t.Errorf("views: %s", r.raw)
	}
	other := app.dispatcher()
	r = other.get("/api/views/orders")
	expect(t, r, 200)
	if string(r.raw) == string(c.get("/api/views/orders").raw) {
		t.Error("another user sees the manager's views")
	}
	expect(t, c.write("PUT", "/api/views/orders", []map[string]any{{"name": "A"}, {"name": "A"}}), 422)
	expect(t, c.write("PUT", "/api/views/orders", []map[string]any{{"note": "no name"}}), 422)
}
