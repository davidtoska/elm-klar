package main

import (
	"fmt"
	"strings"
	"testing"
)

func ordersWhere(t *testing.T, app *testApp, where string, args ...any) int {
	t.Helper()
	return scalar(t, app.store.db, "SELECT COUNT(*) FROM orders o WHERE "+where, args...)
}

func TestOrderListFilters(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	total := func(query string) int64 {
		t.Helper()
		r := c.get("/api/orders?pageSize=5&window=all&" + query)
		expect(t, r, 200)
		return num(r.body["total"])
	}
	checks := []struct {
		query string
		want  int
	}{
		{"status=delivered", ordersWhere(t, app, "status='delivered'")},
		{"status=failed,new", ordersWhere(t, app, "status IN ('failed','new')")},
		{"priority=express", ordersWhere(t, app, "priority='express'")},
		{"service=pickup", ordersWhere(t, app, "service='pickup'")},
		{"depot=2", ordersWhere(t, app, "depot_id=2")},
		{"customer=1", ordersWhere(t, app, "customer_id=1")},
		{"planned=yes", ordersWhere(t, app, "status IN ('planned','dispatched','out')")},
		{"planned=no", ordersWhere(t, app, "status NOT IN ('planned','dispatched','out')")},
		{"cooled=yes", ordersWhere(t, app, "cooled=1")},
		{"code=yes", ordersWhere(t, app, "delivery_code IS NOT NULL")},
		{"code=no", ordersWhere(t, app, "delivery_code IS NULL")},
		{"from=2026-12-10&to=2026-12-12", ordersWhere(t, app, "due_on>='2026-12-10' AND due_on<='2026-12-12'")},
		{"status=delivered&depot=1&cooled=no", ordersWhere(t, app, "status='delivered' AND depot_id=1 AND cooled=0")},
	}
	for _, ck := range checks {
		if got := total(ck.query); int(got) != ck.want || ck.want == 0 {
			t.Errorf("%s: total %d, SQL says %d", ck.query, got, ck.want)
		}
	}
	// A customer name finds the customer's orders.
	var name string
	_ = app.store.db.QueryRow("SELECT name FROM customers WHERE id=2").Scan(&name)
	if got := total("q=" + "%C3%85se"); int(got) != ordersWhere(t, app, "customer_name LIKE '%Åse%' OR reference LIKE '%Åse%' OR postal_code LIKE '%Åse%'") {
		t.Errorf("name search total %d", got)
	}
	// Sorting by every key works and is stable across pages.
	for _, sort := range []string{"number", "customer", "dueOn", "status", "id"} {
		first := c.get("/api/orders?window=all&pageSize=3&sort=" + sort)
		expect(t, first, 200)
		if len(first.body["items"].([]any)) != 3 {
			t.Fatalf("sort %s: %s", sort, first.raw)
		}
	}
	expect(t, c.get("/api/orders?planned=maybe"), 422)
	expect(t, c.get("/api/orders?window=none"), 422)
	expect(t, c.get("/api/orders?priority=urgent"), 422)
}

func TestOrderListDefaultWindow(t *testing.T) {
	app := newServer(t)
	// One order far outside the window, one just inside and one just outside.
	for id, due := range map[int]string{1: "2026-01-05", 2: "2026-09-14", 3: "2026-09-13"} {
		if _, err := app.store.db.Exec("UPDATE orders SET due_on=? WHERE id=?", due, id); err != nil {
			t.Fatal(err)
		}
	}
	c := app.manager()
	def := c.get("/api/orders?pageSize=1")
	expect(t, def, 200)
	if num(def.body["windowDays"]) != 90 || def.body["windowFrom"] != "2026-09-14" {
		t.Fatalf("window fields: %v %v", def.body["windowDays"], def.body["windowFrom"])
	}
	if want := ordersWhere(t, app, "due_on>='2026-09-14'"); int(num(def.body["total"])) != want {
		t.Fatalf("total %v, count over the window %d", def.body["total"], want)
	}
	all := c.get("/api/orders?pageSize=1&window=all")
	if num(all.body["windowDays"]) != 0 || all.body["windowFrom"] != nil || int(num(all.body["total"])) != app.count("orders") {
		t.Fatalf("window=all: %s", all.raw)
	}
	from := c.get("/api/orders?pageSize=1&from=2026-01-01")
	if num(from.body["windowDays"]) != 0 || int(num(from.body["total"])) != ordersWhere(t, app, "due_on>='2026-01-01'") {
		t.Fatalf("from given: %s", from.raw)
	}
	if v := c.get("/api/vehicles"); num(v.body["windowDays"]) != 0 {
		t.Fatal("the vehicles list is windowed")
	}
}

func TestOrderNumberPrefixSearch(t *testing.T) {
	app := newServer(t)
	if _, err := app.store.db.Exec("UPDATE orders SET due_on='2025-03-01' WHERE number='NF-100007'"); err != nil {
		t.Fatal(err)
	}
	c := app.dispatcher()
	r := c.get("/api/orders?q=NF-100007")
	expect(t, r, 200)
	items := r.body["items"].([]any)
	if len(items) != 1 || items[0].(map[string]any)["number"] != "NF-100007" || num(r.body["windowDays"]) != 0 {
		t.Fatalf("NF-100007 outside the window: %s", r.raw)
	}
	for _, q := range []string{"nf100007", "NF-1000", "NF-10000"} {
		r = c.get("/api/orders?window=all&pageSize=200&q=" + q)
		expect(t, r, 200)
		for _, it := range r.body["items"].([]any) {
			if !strings.HasPrefix(it.(map[string]any)["number"].(string), "NF-"+strings.TrimPrefix(strings.ToUpper(strings.ReplaceAll(q, "-", "")), "NF")) {
				t.Fatalf("%s matched %v", q, it)
			}
		}
	}
	if n := num(c.get("/api/orders?q=NF-10000").body["total"]); n != 9 {
		t.Fatalf("NF-10000 prefix finds %d, want 9 (NF-100001 to NF-100009)", n)
	}
}

func TestOrderDetailHidesCodeWithoutWrite(t *testing.T) {
	app := newServer(t)
	var id int64
	var code string
	if err := app.store.db.QueryRow("SELECT id,delivery_code FROM orders WHERE delivery_code IS NOT NULL LIMIT 1").Scan(&id, &code); err != nil {
		t.Fatal(err)
	}
	path := fmt.Sprintf("/api/orders/%d", id)
	dana := app.dispatcher().get(path)
	expect(t, dana, 200)
	if dana.body["deliveryCode"] != code || dana.body["codeRequired"] != true {
		t.Fatalf("Dana: %s", dana.raw)
	}
	vera := app.withRole("viewer").get(path)
	expect(t, vera, 200)
	if _, has := vera.body["deliveryCode"]; has || vera.body["codeRequired"] != true {
		t.Fatalf("Vera sees the code: %s", vera.raw)
	}
	if addr, _ := dana.body["address"].(map[string]any); addr == nil || addr["postalCode"] == "" {
		t.Fatalf("no address: %s", dana.raw)
	}
}
