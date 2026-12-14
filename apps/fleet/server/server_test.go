package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/cookiejar"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

var anchor = time.Date(2026, 12, 10, 0, 0, 0, 0, time.UTC)

var (
	testServer *Server
	testURL    string
	keyCounter int
)

func TestMain(m *testing.M) {
	dir, err := os.MkdirTemp("", "fleet-test")
	if err != nil {
		panic(err)
	}
	store, err := openStore(filepath.Join(dir, "fleet.sqlite"))
	if err != nil {
		panic(err)
	}
	if err := store.seed(anchor); err != nil {
		panic(err)
	}
	testServer = newServer(store, dir, dir, true)
	testServer.now = func() time.Time { return anchor.Add(10 * time.Hour) }
	ts := httptest.NewServer(testServer)
	testURL = ts.URL
	code := m.Run()
	ts.Close()
	store.db.Close()
	os.RemoveAll(dir)
	os.Exit(code)
}

type client struct {
	t   *testing.T
	jar *cookiejar.Jar
}

type reply struct {
	status int
	header http.Header
	body   map[string]any
	raw    []byte
}

func newClient(t *testing.T) *client {
	jar, _ := cookiejar.New(nil)
	return &client{t: t, jar: jar}
}

func (c *client) send(method, path string, body any, key string, headers ...string) reply {
	c.t.Helper()
	var reader *bytes.Reader
	if raw, ok := body.([]byte); ok {
		reader = bytes.NewReader(raw)
	} else {
		data, _ := json.Marshal(body)
		reader = bytes.NewReader(data)
	}
	req, _ := http.NewRequest(method, testURL+path, reader)
	if key != "" {
		req.Header.Set(idempotencyHeader, key)
	}
	for i := 0; i+1 < len(headers); i += 2 {
		req.Header.Set(headers[i], headers[i+1])
	}
	res, err := (&http.Client{Jar: c.jar}).Do(req)
	if err != nil {
		c.t.Fatal(err)
	}
	defer res.Body.Close()
	var buf bytes.Buffer
	_, _ = buf.ReadFrom(res.Body)
	out := reply{status: res.StatusCode, header: res.Header, raw: buf.Bytes()}
	_ = json.Unmarshal(buf.Bytes(), &out.body)
	return out
}

func (c *client) get(path string) reply { return c.send("GET", path, nil, "") }

func (c *client) write(method, path string, body any) reply {
	keyCounter++
	return c.send(method, path, body, fmt.Sprintf("test-%d", keyCounter))
}

func (c *client) login(email, password string) {
	c.t.Helper()
	r := c.send("POST", "/api/session", map[string]string{"email": email, "password": password}, "")
	if r.status != 200 {
		c.t.Fatalf("sign-in %s: %d %s", email, r.status, r.raw)
	}
}

func as(t *testing.T, email, password string) *client {
	c := newClient(t)
	c.login(email, password)
	return c
}

func dispatcher(t *testing.T) *client { return as(t, "dispatch@fleet.test", "dispatch-2026") }
func manager(t *testing.T) *client    { return as(t, "manager@fleet.test", "manager-2026") }

func expect(t *testing.T, r reply, status int) {
	t.Helper()
	if r.status != status {
		t.Fatalf("want status %d, got %d: %s", status, r.status, r.raw)
	}
}

func fieldsOf(r reply) map[string]string {
	out := map[string]string{}
	if e, ok := r.body["error"].(map[string]any); ok {
		if list, ok := e["fields"].([]any); ok {
			for _, f := range list {
				m := f.(map[string]any)
				out[m["field"].(string)] = m["message"].(string)
			}
		}
	}
	return out
}

func num(v any) int64 { return int64(v.(float64)) }

func TestSeedIsLargeAndHashed(t *testing.T) {
	s := testServer.store
	if n := s.count("orders"); n < 10000 {
		t.Fatalf("orders: %d", n)
	}
	if n := s.count("stops"); n < 10000 {
		t.Fatalf("stops: %d", n)
	}
	for _, table := range []string{"depots", "vehicles", "drivers", "routes", "shifts", "exceptions", "maintenance", "users"} {
		if s.count(table) == 0 {
			t.Fatalf("%s is empty", table)
		}
	}
	var hash []byte
	_ = s.db.QueryRow("SELECT hash FROM users WHERE email='dispatch@fleet.test'").Scan(&hash)
	if len(hash) != 32 || strings.Contains(string(hash), "dispatch-2026") {
		t.Fatal("password is not stored as a hash")
	}
	if err := s.seed(anchor); err != nil || s.count("users") != len(demoUsers) {
		t.Fatal("seeding twice must change nothing")
	}
}

func TestSeedIsDeterministic(t *testing.T) {
	dir := t.TempDir()
	a, _ := openStore(filepath.Join(dir, "a.sqlite"))
	defer a.db.Close()
	if err := a.seed(anchor); err != nil {
		t.Fatal(err)
	}
	var x, y string
	_ = a.db.QueryRow("SELECT group_concat(number||customer||weight_kg) FROM (SELECT * FROM orders WHERE id%997=0 ORDER BY id)").Scan(&x)
	_ = testServer.store.db.QueryRow("SELECT group_concat(number||customer||weight_kg) FROM (SELECT * FROM orders WHERE id%997=0 ORDER BY id)").Scan(&y)
	if x == "" || x != y {
		t.Fatal("the same anchor must give the same data")
	}
}

func TestAuthentication(t *testing.T) {
	anon := newClient(t)
	expect(t, anon.get("/api/orders"), 401)
	bad := anon.send("POST", "/api/session", map[string]string{"email": "dispatch@fleet.test", "password": "wrong"}, "")
	expect(t, bad, 401)
	missing := anon.send("POST", "/api/session", map[string]string{"email": "", "password": ""}, "")
	expect(t, missing, 422)
	if len(fieldsOf(missing)) != 2 {
		t.Fatalf("fields: %v", fieldsOf(missing))
	}
	d := dispatcher(t)
	me := d.get("/api/session")
	expect(t, me, 200)
	if me.body["role"] != "dispatcher" {
		t.Fatal(me.body)
	}
	expect(t, d.get("/api/audit"), 403)
	drv := as(t, "driver@fleet.test", "driver-2026")
	expect(t, drv.get("/api/vehicles"), 403)
	expect(t, drv.write("POST", "/api/orders", map[string]any{}), 403)
	expect(t, d.send("DELETE", "/api/session", nil, ""), 204)
	expect(t, d.get("/api/session"), 401)
	demo := newClient(t).get("/api/demo-users")
	expect(t, demo, 200)
	if strings.Contains(string(demo.raw), "2026") {
		t.Fatal("demo user list must not reveal passwords")
	}
}

func TestOrderListPagingSortingFiltering(t *testing.T) {
	d := dispatcher(t)
	r := d.get("/api/orders?size=10&page=2&sort=weight&dir=desc")
	expect(t, r, 200)
	items := r.body["items"].([]any)
	if len(items) != 10 || num(r.body["page"]) != 2 || num(r.body["total"]) < 10000 {
		t.Fatalf("paging: %d items, total %v", len(items), r.body["total"])
	}
	for i := 1; i < len(items); i++ {
		if num(items[i-1].(map[string]any)["weightKg"]) < num(items[i].(map[string]any)["weightKg"]) {
			t.Fatal("not sorted by weight descending")
		}
	}
	all := num(r.body["total"])
	f := d.get("/api/orders?status=new&size=200")
	expect(t, f, 200)
	if num(f.body["total"]) == 0 || num(f.body["total"]) >= all {
		t.Fatalf("status filter: %v of %d", f.body["total"], all)
	}
	for _, it := range f.body["items"].([]any) {
		if it.(map[string]any)["status"] != "new" {
			t.Fatal("filter leaked another status")
		}
	}
	one := d.get("/api/orders?q=FL-000001")
	if num(one.body["total"]) != 1 {
		t.Fatalf("search: %v", one.body["total"])
	}
	day := d.get("/api/orders?from=2026-12-10&to=2026-12-10&size=200")
	for _, it := range day.body["items"].([]any) {
		if !strings.HasPrefix(it.(map[string]any)["windowStart"].(string), "2026-12-10") {
			t.Fatal("date filter leaked")
		}
	}
	expect(t, d.get("/api/orders?sort=password"), 422)
	expect(t, d.get("/api/orders?size=500"), 422)
	expect(t, d.get("/api/orders?status=nope"), 422)
	expect(t, d.get("/api/orders?q=%25"), 200)
}

func validOrder() map[string]any {
	return map[string]any{"customer": "Test Parts AS", "address": "Storgata 1", "city": "Oslo", "depotId": 1,
		"windowStart": "2026-12-17T09:00:00Z", "windowEnd": "2026-12-17T11:00:00Z", "weightKg": 40, "priority": "high"}
}

func TestOrderValidationAndIdempotency(t *testing.T) {
	d := dispatcher(t)
	bad := d.write("POST", "/api/orders", map[string]any{"customer": "", "depotId": 99, "windowStart": "x", "windowEnd": "y", "weightKg": 0})
	expect(t, bad, 422)
	fields := fieldsOf(bad)
	for _, f := range []string{"customer", "address", "city", "depotId", "windowStart", "windowEnd", "weightKg"} {
		if fields[f] == "" {
			t.Fatalf("no message for %s: %v", f, fields)
		}
	}
	expect(t, d.send("POST", "/api/orders", validOrder(), ""), 400) // no Idempotency-Key
	expect(t, d.write("POST", "/api/orders", map[string]any{"nonsense": 1}), 400)
	before := testServer.store.count("orders")
	first := d.send("POST", "/api/orders", validOrder(), "same-key")
	expect(t, first, 201)
	second := d.send("POST", "/api/orders", validOrder(), "same-key")
	expect(t, second, 201)
	if second.header.Get("Idempotent-Replay") != "true" || num(first.body["id"]) != num(second.body["id"]) {
		t.Fatal("a repeat must replay the stored response")
	}
	if testServer.store.count("orders") != before+1 {
		t.Fatal("a repeat must not write again")
	}
	other := d.send("POST", "/api/vehicles", validOrder(), "same-key")
	if other.status == 201 || other.status == 200 {
		t.Fatal("a key reused on another path must fail")
	}
	// a failed request stores nothing: the same key may be retried
	expect(t, d.send("POST", "/api/orders", map[string]any{}, "retry-key"), 422)
	expect(t, d.send("POST", "/api/orders", validOrder(), "retry-key"), 201)
}

func TestOrderUpdateConflictAndAudit(t *testing.T) {
	d := dispatcher(t)
	created := d.write("POST", "/api/orders", validOrder())
	expect(t, created, 201)
	id := num(created.body["id"])
	edit := validOrder()
	edit["customer"] = "Renamed AS"
	edit["version"] = 1
	updated := d.write("PUT", fmt.Sprintf("/api/orders/%d", id), edit)
	expect(t, updated, 200)
	if updated.body["customer"] != "Renamed AS" || num(updated.body["version"]) != 2 {
		t.Fatal(updated.body)
	}
	expect(t, d.write("PUT", fmt.Sprintf("/api/orders/%d", id), edit), 409) // stale version
	expect(t, d.write("DELETE", fmt.Sprintf("/api/orders/%d", id), nil), 403)
	m := manager(t)
	expect(t, m.write("DELETE", fmt.Sprintf("/api/orders/%d", id), nil), 204)
	expect(t, m.get(fmt.Sprintf("/api/orders/%d", id)), 404)
	log := m.get("/api/audit?entity=order&size=200")
	expect(t, log, 200)
	actions := map[string]bool{}
	for _, it := range log.body["items"].([]any) {
		e := it.(map[string]any)
		if e["entityId"] != nil && num(e["entityId"]) == id {
			actions[e["action"].(string)] = true
		}
	}
	if !actions["create"] || !actions["update"] || !actions["delete"] {
		t.Fatalf("audit log lacks entries: %v", actions)
	}
}

func TestRouteJourney(t *testing.T) {
	d := dispatcher(t)
	vehicles := d.get("/api/vehicles?status=available&depot=1&sort=capacity&dir=desc&size=1")
	expect(t, vehicles, 200)
	v := vehicles.body["items"].([]any)[0].(map[string]any)
	day := "2026-12-17"
	badRoute := d.write("POST", "/api/routes", map[string]any{"depotId": 1, "driverId": 20, "vehicleId": num(v["id"]), "plannedOn": "2020-01-01"})
	expect(t, badRoute, 422)
	if fieldsOf(badRoute)["plannedOn"] == "" || fieldsOf(badRoute)["driverId"] == "" {
		t.Fatalf("fields: %v", fieldsOf(badRoute))
	}
	route := d.write("POST", "/api/routes", map[string]any{"depotId": 1, "driverId": 1, "vehicleId": num(v["id"]), "plannedOn": day})
	expect(t, route, 201)
	routeID := num(route.body["id"])
	expect(t, d.write("POST", "/api/routes", map[string]any{"depotId": 1, "driverId": 1, "vehicleId": num(v["id"]), "plannedOn": day}), 422) // already booked

	o := d.write("POST", "/api/orders", validOrder())
	orderID := num(o.body["id"])
	heavy := validOrder()
	heavy["weightKg"] = 20000
	h := d.write("POST", "/api/orders", heavy)
	expect(t, d.write("POST", fmt.Sprintf("/api/orders/%d/assign", num(h.body["id"])), map[string]any{"routeId": routeID}), 422) // over capacity
	wrongDay := validOrder()
	wrongDay["windowStart"], wrongDay["windowEnd"] = "2026-12-18T09:00:00Z", "2026-12-18T10:00:00Z"
	w := d.write("POST", "/api/orders", wrongDay)
	expect(t, d.write("POST", fmt.Sprintf("/api/orders/%d/assign", num(w.body["id"])), map[string]any{"routeId": routeID}), 422)

	expect(t, d.write("PUT", fmt.Sprintf("/api/routes/%d/status", routeID), map[string]string{"status": "dispatched"}), 409) // skips planned
	assigned := d.write("POST", fmt.Sprintf("/api/orders/%d/assign", orderID), map[string]any{"routeId": routeID})
	expect(t, assigned, 200)
	if assigned.body["status"] != "planned" {
		t.Fatal(assigned.body)
	}
	expect(t, d.write("PUT", fmt.Sprintf("/api/routes/%d/status", routeID), map[string]string{"status": "planned"}), 200)
	expect(t, d.write("PUT", fmt.Sprintf("/api/routes/%d/status", routeID), map[string]string{"status": "dispatched"}), 200)
	detail := d.get(fmt.Sprintf("/api/routes/%d", routeID))
	if len(detail.body["stops"].([]any)) != 1 {
		t.Fatal(detail.body)
	}
	stopID := num(detail.body["stops"].([]any)[0].(map[string]any)["stopId"])

	driver := as(t, "driver@fleet.test", "driver-2026")
	own := driver.get("/api/orders?size=200&route=" + fmt.Sprint(routeID))
	if num(own.body["total"]) != 1 {
		t.Fatalf("driver sees %v orders of the route", own.body["total"])
	}
	allOrders := driver.get("/api/orders?size=1")
	if num(allOrders.body["total"]) >= 10000 {
		t.Fatal("a driver must see only their own orders")
	}
	other := as(t, "driver2@fleet.test", "driver2-2026")
	expect(t, other.get(fmt.Sprintf("/api/orders/%d", orderID)), 404)
	expect(t, other.write("POST", fmt.Sprintf("/api/stops/%d/result", stopID), map[string]any{"outcome": "delivered"}), 404)
	expect(t, driver.write("POST", fmt.Sprintf("/api/stops/%d/result", stopID), map[string]any{"outcome": "failed"}), 422) // needs a reason
	done := driver.write("POST", fmt.Sprintf("/api/stops/%d/result", stopID), map[string]any{"outcome": "delivered", "damaged": true, "note": "Box crushed"})
	expect(t, done, 200)
	if done.body["status"] != "delivered" || len(done.body["exceptions"].([]any)) != 1 {
		t.Fatal(done.body)
	}
	expect(t, driver.write("POST", fmt.Sprintf("/api/stops/%d/result", stopID), map[string]any{"outcome": "delivered"}), 409)
	expect(t, driver.write("PUT", fmt.Sprintf("/api/routes/%d/status", routeID), map[string]string{"status": "completed"}), 200)

	exceptions := d.get("/api/exceptions?status=open&kind=damaged&q=" + done.body["number"].(string))
	if num(exceptions.body["total"]) != 1 {
		t.Fatal(exceptions.body)
	}
	exID := num(exceptions.body["items"].([]any)[0].(map[string]any)["id"])
	expect(t, d.write("POST", fmt.Sprintf("/api/exceptions/%d/resolve", exID), map[string]string{"resolution": ""}), 422)
	expect(t, d.write("POST", fmt.Sprintf("/api/exceptions/%d/resolve", exID), map[string]string{"resolution": "Credit note"}), 200)
	expect(t, d.write("POST", fmt.Sprintf("/api/exceptions/%d/resolve", exID), map[string]string{"resolution": "Again"}), 409)
}

func TestProofOfDeliveryUpload(t *testing.T) {
	driver := as(t, "driver@fleet.test", "driver-2026")
	var stopID int64
	_ = testServer.store.db.QueryRow("SELECT s.id FROM stops s JOIN routes r ON r.id=s.route_id WHERE r.driver_id=1 ORDER BY s.id LIMIT 1").Scan(&stopID)
	png := []byte("\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89")
	path := fmt.Sprintf("/api/stops/%d/files?filename=proof.png", stopID)
	r := driver.send("POST", path, png, "upload-1")
	expect(t, r, 201)
	id := num(r.body["uploadedId"])
	got := driver.get(fmt.Sprintf("/api/files/%d", id))
	expect(t, got, 200)
	if !bytes.Equal(got.raw, png) || got.header.Get("Content-Type") != "image/png" {
		t.Fatal("the stored file differs")
	}
	expect(t, driver.send("POST", path, []byte("plain text"), "upload-2"), 422)
	other := as(t, "driver2@fleet.test", "driver2-2026")
	expect(t, other.get(fmt.Sprintf("/api/files/%d", id)), 404)
}

func TestVehicles(t *testing.T) {
	m := manager(t)
	d := dispatcher(t)
	v := map[string]any{"plate": "ab 12345", "depotId": 2, "kind": "van", "capacityKg": 1200, "odometerKm": 10, "nextServiceOn": "2027-01-01"}
	bad := m.write("POST", "/api/vehicles", map[string]any{"plate": "nope", "depotId": 2, "kind": "boat", "capacityKg": 1, "nextServiceOn": "soon"})
	expect(t, bad, 422)
	if len(fieldsOf(bad)) < 4 {
		t.Fatalf("fields: %v", fieldsOf(bad))
	}
	expect(t, d.write("POST", "/api/vehicles", v), 403)
	created := m.write("POST", "/api/vehicles", v)
	expect(t, created, 201)
	if created.body["plate"] != "AB 12345" {
		t.Fatal(created.body)
	}
	expect(t, m.write("POST", "/api/vehicles", v), 422) // duplicate plate
	id := num(created.body["id"])
	v["version"] = 1
	v["capacityKg"] = 1300
	expect(t, m.write("PUT", fmt.Sprintf("/api/vehicles/%d", id), v), 200)
	expect(t, m.write("PUT", fmt.Sprintf("/api/vehicles/%d", id), v), 409)
	sched := m.write("POST", fmt.Sprintf("/api/vehicles/%d/maintenance", id), map[string]any{"kind": "repair", "dueOn": "2026-12-12", "note": "Clutch"})
	expect(t, sched, 201)
	after := m.get(fmt.Sprintf("/api/vehicles/%d", id))
	if after.body["status"] != "maintenance" {
		t.Fatal("a repair must take the vehicle out of service")
	}
	mid := num(sched.body["items"].([]any)[0].(map[string]any)["id"])
	_ = mid
	list := d.get("/api/vehicles?serviceDue=1&size=50")
	expect(t, list, 200)
	expect(t, m.write("DELETE", fmt.Sprintf("/api/vehicles/%d", id), nil), 204)
	var used int64
	_ = testServer.store.db.QueryRow("SELECT vehicle_id FROM routes LIMIT 1").Scan(&used)
	expect(t, m.write("DELETE", fmt.Sprintf("/api/vehicles/%d", used), nil), 409)
}

func TestDashboardSearchAndShifts(t *testing.T) {
	d := dispatcher(t)
	dash := d.get("/api/dashboard?days=30")
	expect(t, dash, 200)
	tiles := dash.body["tiles"].(map[string]any)
	rate := tiles["onTimeRate"].(float64)
	if rate < 0.7 || rate > 1 || len(dash.body["performance"].([]any)) < 20 {
		t.Fatalf("dashboard: rate %v", rate)
	}
	expect(t, d.get("/api/dashboard?days=0"), 422)
	s := d.get("/api/search?q=FL-00001")
	expect(t, s, 200)
	if len(s.body["items"].([]any)) == 0 {
		t.Fatal("search found nothing")
	}
	sh := d.get("/api/shifts?from=2026-12-10&to=2026-12-11")
	expect(t, sh, 200)
	if len(sh.body["items"].([]any)) == 0 {
		t.Fatal("no shifts")
	}
	expect(t, d.get("/api/shifts?from=2026-01-01&to=2026-12-11"), 422)
	expect(t, d.get("/api/depots"), 200)
	expect(t, d.get("/api/drivers?active=1&size=5"), 200)
	expect(t, d.get("/api/routes?day=2026-12-10&size=50"), 200)
	// unknown paths under /api answer with an error, never the HTML shell
	if r := d.get("/api/nothing"); r.status != 404 {
		t.Fatalf("status %d", r.status)
	}
}

// The detail screens of the client decode exactly these fields.
func TestDetailShapesForScreens(t *testing.T) {
	d := dispatcher(t)
	has := func(where string, m map[string]any, keys ...string) {
		t.Helper()
		for _, k := range keys {
			if _, ok := m[k]; !ok {
				t.Fatalf("%s lacks %q: %v", where, k, m)
			}
		}
	}
	order := d.get("/api/orders/1")
	expect(t, order, 200)
	has("order", order.body, "id", "number", "address", "depotId", "version", "createdAt", "updatedAt", "routeId", "routeCode", "stop", "exceptions", "files")
	var routeID int64
	_ = testServer.store.db.QueryRow("SELECT id FROM routes LIMIT 1").Scan(&routeID)
	route := d.get(fmt.Sprintf("/api/routes/%d", routeID))
	expect(t, route, 200)
	has("route", route.body, "route", "stops")
	has("route summary", route.body["route"].(map[string]any), "code", "driverId", "vehicleId", "capacityKg", "loadKg", "stops", "doneStops")
	driver := d.get("/api/drivers/1")
	expect(t, driver, 200)
	has("driver", driver.body, "driver", "routes")
	vehicle := d.get("/api/vehicles/1")
	expect(t, vehicle, 200)
	has("vehicle", vehicle.body, "depotId", "version", "maintenance", "routes")
	depots := d.get("/api/depots")
	expect(t, depots, 200)
	has("depots", depots.body, "items")
	// the order form's 422 names every field of the form
	bad := d.write("POST", "/api/orders", map[string]any{"depotId": 0, "weightKg": 0, "windowStart": "x", "windowEnd": "y"})
	expect(t, bad, 422)
	for _, k := range []string{"customer", "address", "city", "depotId", "windowStart", "windowEnd", "weightKg"} {
		if fieldsOf(bad)[k] == "" {
			t.Fatalf("no message for %s: %v", k, fieldsOf(bad))
		}
	}
}
