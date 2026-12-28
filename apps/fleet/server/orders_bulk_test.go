package main

import (
	"fmt"
	"strings"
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
	expect(t, c.get("/api/saved-views/nothing"), 404)
	r := c.get("/api/saved-views/orders")
	expect(t, r, 200)
	if v, ok := r.body["views"]; !ok || v != nil {
		t.Errorf("never saved is null: %s", r.raw)
	}
	names := func(r reply) string {
		t.Helper()
		expect(t, r, 200)
		var out []string
		for _, v := range r.body["views"].([]any) {
			out = append(out, v.(map[string]any)["name"].(string))
		}
		return strings.Join(out, ",")
	}
	save := func(views ...map[string]any) reply {
		t.Helper()
		return c.write("PUT", "/api/saved-views/orders", map[string]any{"views": views, "default": nil})
	}
	expect(t, save(map[string]any{"v": 1, "name": "Mine", "rule": map[string]any{}}), 200)
	if got := names(c.get("/api/saved-views/orders")); got != "Mine" {
		t.Errorf("views: %s", got)
	}
	if got := names(app.dispatcher().get("/api/saved-views/orders")); got != "Unplanned orders" {
		t.Errorf("another user sees %s", got)
	}
	expect(t, save(map[string]any{"note": "no name"}), 422)
	if got := names(c.get("/api/saved-views/orders")); got != "Mine" {
		t.Errorf("a refused save stored %s", got)
	}
}
