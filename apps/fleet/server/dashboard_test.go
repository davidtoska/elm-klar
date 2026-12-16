package main

import (
	"fmt"
	"testing"
)

func TestDashboardTiles(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	today := app.srv.today()
	r := c.get("/api/dashboard/tiles")
	expect(t, r, 200)
	var windowed, onTime, due, routes, workshop int
	q := app.store.db
	_ = q.QueryRow("SELECT COUNT(*) FROM stops WHERE day=? AND on_time IS NOT NULL", today).Scan(&windowed)
	_ = q.QueryRow("SELECT COUNT(*) FROM stops WHERE day=? AND on_time=1", today).Scan(&onTime)
	_ = q.QueryRow("SELECT COUNT(*) FROM orders WHERE due_on=? AND status<>'cancelled'", today).Scan(&due)
	_ = q.QueryRow("SELECT COUNT(*) FROM routes WHERE planned_on=? AND status<>'cancelled'", today).Scan(&routes)
	_ = q.QueryRow("SELECT COUNT(*) FROM vehicles WHERE status='workshop'").Scan(&workshop)
	if num(r.body["stopsWindowed"]) != int64(windowed) || num(r.body["stopsOnTime"]) != int64(onTime) {
		t.Fatalf("tile says %v of %v on time, stops say %d of %d", r.body["stopsOnTime"], r.body["stopsWindowed"], onTime, windowed)
	}
	if windowed > 0 {
		if got, want := r.body["onTimeRate"].(float64), float64(onTime)/float64(windowed); got != want {
			t.Fatalf("rate %v, want %v", got, want)
		}
	}
	if num(r.body["ordersDue"]) != int64(due) || num(r.body["routes"]) != int64(routes) || num(r.body["vehiclesInWorkshop"]) != int64(workshop) {
		t.Fatalf("tiles %v", r.body)
	}
	if num(r.body["targetPercent"]) != 95 {
		t.Fatalf("target %v", r.body["targetPercent"])
	}
	// One depot narrows every count; the parts add up to the whole.
	var sum int64
	rows, err := q.Query("SELECT id FROM depots")
	if err != nil {
		t.Fatal(err)
	}
	var ids []int64
	for rows.Next() {
		var id int64
		_ = rows.Scan(&id)
		ids = append(ids, id)
	}
	rows.Close()
	for _, id := range ids {
		d := c.get(fmt.Sprintf("/api/dashboard/tiles?depot=%d", id))
		expect(t, d, 200)
		sum += num(d.body["stopsWindowed"])
	}
	if sum != int64(windowed) {
		t.Fatalf("depots add up to %d windowed stops, the whole is %d", sum, windowed)
	}
}

func TestDashboardPartsAnswerAndAreScoped(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	for _, part := range []string{"tiles", "on-time", "status", "hourly", "at-risk", "manager"} {
		expect(t, c.get("/api/dashboard/"+part), 200)
		expect(t, c.get("/api/dashboard/"+part+"?depot=abc"), 422)
		expect(t, app.withRole("mechanic").get("/api/dashboard/"+part), 403)
		expect(t, app.driver().get("/api/dashboard/"+part), 403)
	}
	days := c.get("/api/dashboard/on-time").body["days"].([]any)
	if len(days) != 30 {
		t.Fatalf("%d days", len(days))
	}
	var total int64
	for _, item := range c.get("/api/dashboard/status").body["items"].([]any) {
		total += num(item.(map[string]any)["count"])
	}
	var due int64
	_ = app.store.db.QueryRow("SELECT COUNT(*) FROM orders WHERE due_on=?", app.srv.today()).Scan(&due)
	if total != due {
		t.Fatalf("status donut counts %d orders, %d are due today", total, due)
	}
	hours := c.get("/api/dashboard/hourly").body["hours"].([]any)
	if len(hours) != 18 {
		t.Fatalf("%d hours", len(hours))
	}
	if risk := c.get("/api/dashboard/at-risk").body["items"].([]any); len(risk) > 5 {
		t.Fatalf("%d at-risk routes", len(risk))
	}
	m := c.get("/api/dashboard/manager").body
	if num(m["targetPercent"]) != 95 || m["currency"] != "NOK" {
		t.Fatalf("manager row %v", m)
	}
}
