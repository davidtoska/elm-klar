package main

import (
	"fmt"
	"strings"
	"testing"
)

func TestMigrateFreshAndTwice(t *testing.T) {
	t.Parallel()
	app := newEmptyServer(t)
	want := migrations[len(migrations)-1].Version
	var got, rows int
	if err := app.store.db.QueryRow("SELECT MAX(version),COUNT(*) FROM schema_migrations").Scan(&got, &rows); err != nil {
		t.Fatal(err)
	}
	if got != want || rows != len(migrations) {
		t.Fatalf("schema at %d with %d rows, want %d with %d", got, rows, want, len(migrations))
	}
	second, err := openServer(app.file, "", testClock, true) // opening again migrates nothing
	if err != nil {
		t.Fatal(err)
	}
	second.app.Close()
	var again int
	_ = app.store.db.QueryRow("SELECT COUNT(*) FROM schema_migrations").Scan(&again)
	if again != rows {
		t.Fatalf("migrating twice changed the history: %d then %d rows", rows, again)
	}
	if app.count("planning_rules") != 1 {
		t.Fatal("the planning rules row is missing")
	}
	for _, table := range []string{"klar_idempotency", "klar_audit", "klar_sessions", "user_depots", "user_ui", "klar_preferences", "klar_saved_views", "klar_notifications", "meta"} {
		if _, err := app.store.db.Exec("SELECT 1 FROM " + table + " LIMIT 1"); err != nil {
			t.Fatalf("table %s: %v", table, err)
		}
	}
}

func TestPermissionMapHas28AndKnownRoles(t *testing.T) {
	t.Parallel()
	if len(permissions) != 28 {
		t.Fatalf("%d permissions, want 28", len(permissions))
	}
	roles := []string{"admin", "manager", "dispatcher", "mechanic", "driver", "viewer"}
	for permission, holders := range permissions {
		for _, role := range holders {
			if !contains(roles, role) {
				t.Fatalf("%s names unknown role %s", permission, role)
			}
		}
	}
}

func TestEveryWriteNeedsItsPermission(t *testing.T) {
	app := newServer(t)
	registerTestRoutes(app.srv)
	roles := []string{"admin", "manager", "dispatcher", "mechanic", "driver", "viewer"}
	checked := 0
	for _, rt := range app.routes() {
		for _, role := range roles {
			if rt.permission == anySignedIn || contains(permissions[rt.permission], role) {
				continue
			}
			c := app.withRole(role)
			memory, audits := app.count("meta"), app.count("klar_audit")
			path := strings.Replace(strings.SplitN(rt.pattern, " ", 2)[1], "{id}", "1", 1)
			var r reply
			switch {
			case rt.kind == kindUpload:
				r = c.upload(path, "perm-"+role+path, "a.txt", []byte("hello"))
			case rt.kind == kindRead:
				r = c.get(path)
			default:
				r = c.send(rt.method(), path, map[string]any{"text": "x", "depotId": 1}, "perm-"+role+path)
			}
			expect(t, r, 403)
			if r.body["code"] != "forbidden" {
				t.Fatalf("%s as %s: code %v", rt.pattern, role, r.body["code"])
			}
			if app.count("meta") != memory || app.count("klar_audit") != audits {
				t.Fatalf("%s as %s wrote something", rt.pattern, role)
			}
			checked++
		}
	}
	if checked < 20 {
		t.Fatalf("only %d role/route pairs checked", checked)
	}
	var writes int
	for _, rt := range app.routes() {
		if rt.kind != kindRead {
			writes++
		}
	}
	if writes < 4 {
		t.Fatalf("the table has %d non-read routes", writes)
	}
}

func TestRegisteringWithoutPermissionPanics(t *testing.T) {
	t.Parallel()
	app := newEmptyServer(t)
	defer func() {
		if recover() == nil {
			t.Fatal("a route without a known permission was registered")
		}
	}()
	app.srv.read("GET /api/_test/none", "", func(c *Ctx) (any, error) { return nil, nil })
}

func TestIdempotencyReplay(t *testing.T) {
	app := newServer(t)
	registerTestRoutes(app.srv)
	c := app.dispatcher()
	before, audits := app.count("meta"), app.count("klar_audit")
	body := map[string]any{"text": "first"}
	one := c.send("POST", "/api/_test/note", body, "replay-1")
	expect(t, one, 200)
	two := c.send("POST", "/api/_test/note", body, "replay-1")
	expect(t, two, 200)
	if two.header.Get("Idempotent-Replay") != "true" || string(one.raw) != string(two.raw) {
		t.Fatalf("not a replay: %q vs %q, header %q", one.raw, two.raw, two.header.Get("Idempotent-Replay"))
	}
	if app.count("meta") != before+1 || app.count("klar_audit") != audits+1 {
		t.Fatalf("replay wrote again: meta %d->%d, audit %d->%d", before, app.count("meta"), audits, app.count("klar_audit"))
	}
}

func TestIdempotencyReuseIs422(t *testing.T) {
	app := newServer(t)
	registerTestRoutes(app.srv)
	c := app.dispatcher()
	expect(t, c.send("POST", "/api/_test/note", map[string]any{"text": "a"}, "reuse-1"), 200)
	other := c.send("POST", "/api/_test/note", map[string]any{"text": "b"}, "reuse-1")
	expect(t, other, 422)
	if other.body["code"] != "idempotencyKeyReused" {
		t.Fatalf("code %v", other.body["code"])
	}
	elsewhere := c.send("POST", "/api/_test/quiet", map[string]any{}, "reuse-1")
	expect(t, elsewhere, 422)
	// The key is per user: another user may use the same text.
	expect(t, app.manager().send("POST", "/api/_test/note", map[string]any{"text": "a"}, "reuse-1"), 200)
}

func TestIdempotencyKeyRequired(t *testing.T) {
	app := newServer(t)
	registerTestRoutes(app.srv)
	c := app.dispatcher()
	r := c.send("POST", "/api/_test/note", map[string]any{"text": "a"}, "")
	expect(t, r, 400)
	if r.body["code"] != "idempotencyKeyRequired" {
		t.Fatalf("code %v", r.body["code"])
	}
	expect(t, c.send("POST", "/api/_test/note", map[string]any{"text": "a"}, strings.Repeat("k", 121)), 400)
	// A query route takes no key and writes nothing.
	expect(t, c.send("POST", "/api/_test/check", map[string]any{}, ""), 200)
	// A body that is not JSON is 415.
	expect(t, c.send("POST", "/api/_test/note", []byte("x"), "k-415", "Content-Type", "text/plain"), 415)
	// An unknown field is 400, not silence.
	expect(t, c.send("POST", "/api/_test/note", map[string]any{"text": "a", "typo": 1}, "k-typo"), 400)
}

func TestUploadReplayAndReuse(t *testing.T) {
	app := newServer(t)
	registerTestRoutes(app.srv)
	c := app.driver()
	before := app.count("meta")
	one := c.upload("/api/_test/file", "up-1", "proof.png", []byte("PNGDATA"))
	expect(t, one, 200)
	two := c.upload("/api/_test/file", "up-1", "proof.png", []byte("PNGDATA"))
	expect(t, two, 200)
	if two.header.Get("Idempotent-Replay") != "true" {
		t.Fatal("the same file with the same key was not replayed")
	}
	if app.count("meta") != before+1 {
		t.Fatalf("the file was stored %d times", app.count("meta")-before)
	}
	other := c.upload("/api/_test/file", "up-1", "proof.png", []byte("OTHER"))
	expect(t, other, 422)
	if other.body["code"] != "idempotencyKeyReused" {
		t.Fatalf("code %v", other.body["code"])
	}
	expect(t, c.upload("/api/_test/file", "up-2", "big.bin", make([]byte, 70<<10)), 413)
	expect(t, c.send("POST", "/api/_test/file", map[string]any{}, "up-3"), 415)
}

func TestFailedValidationStoresNothing(t *testing.T) {
	app := newServer(t)
	registerTestRoutes(app.srv)
	c := app.dispatcher()
	meta, audits, keys := app.count("meta"), app.count("klar_audit"), app.count("klar_idempotency")
	r := c.send("POST", "/api/_test/note", map[string]any{"text": "bad", "fail": true}, "fail-1")
	expect(t, r, 422)
	if r.body["code"] != "validation" || fieldsOf(r)["text"] == "" {
		t.Fatalf("not a flat Problem: %s", r.raw)
	}
	if app.count("meta") != meta || app.count("klar_audit") != audits || app.count("klar_idempotency") != keys {
		t.Fatal("a failed request left rows behind")
	}
	// The same key with a corrected body goes through.
	expect(t, c.send("POST", "/api/_test/note", map[string]any{"text": "good"}, "fail-1"), 200)
}

func TestListInjection(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	all := c.get("/api/orders?pageSize=1")
	expect(t, all, 200)
	total := num(all.body["total"])
	expect(t, c.get("/api/orders?sort=id%3BDROP%20TABLE%20users"), 422)
	expect(t, c.get("/api/orders?status=a%27%20OR%20%271%27%3D%271"), 422)
	r := c.get("/api/orders?q=%25%27%20OR%201%3D1%20--")
	expect(t, r, 200)
	if num(r.body["total"]) != 0 {
		t.Fatalf("the injection text matched %v of %d orders", r.body["total"], total)
	}
	// A bare percent sign is text, not a wildcard.
	pct := c.get("/api/orders?q=%25")
	expect(t, pct, 200)
	if num(pct.body["total"]) >= total {
		t.Fatalf("q=%% matched everything (%v of %d)", pct.body["total"], total)
	}
	if app.count("users") == 0 {
		t.Fatal("the users table was emptied")
	}
}

func TestUnknownSortIs422(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	for _, path := range []string{"/api/orders", "/api/vehicles", "/api/audit"} {
		r := c.get(path + "?sort=nope")
		expect(t, r, 422)
		if fieldsOf(r)["sort"] == "" {
			t.Fatalf("%s: the sort parameter is not named: %s", path, r.raw)
		}
		expect(t, c.get(path+"?dir=sideways"), 422)
		expect(t, c.get(path+"?pageSize=500"), 422)
		if path != "/api/vehicles" { // vehicles have no main date
			expect(t, c.get(path+"?from=yesterday"), 422)
		}
	}
	expect(t, c.get("/api/vehicles?status=flying"), 422)
	expect(t, c.get("/api/vehicles?kind=boat"), 422)
}

func TestListShapeAndPaging(t *testing.T) {
	app := newServer(t)
	c := app.dispatcher()
	r := c.get("/api/vehicles?pageSize=4&page=2&sort=plate&dir=desc")
	expect(t, r, 200)
	if num(r.body["page"]) != 2 || num(r.body["pageSize"]) != 4 || len(r.body["items"].([]any)) != 4 {
		t.Fatalf("bad shape: %s", r.raw)
	}
	if _, old := r.body["size"]; old {
		t.Fatal("the list still answers size")
	}
	// Two pages next to each other share no row.
	first := c.get("/api/vehicles?pageSize=4&page=1&sort=plate&dir=desc").body["items"].([]any)
	seen := map[int64]bool{}
	for _, item := range first {
		seen[num(item.(map[string]any)["id"])] = true
	}
	for _, item := range r.body["items"].([]any) {
		if seen[num(item.(map[string]any)["id"])] {
			t.Fatal("a vehicle is on both pages")
		}
	}
}

func TestProblemShapeAndUnknownApiPath(t *testing.T) {
	app := newServer(t)
	missing := app.client().get("/api/nothing-here")
	expect(t, missing, 404)
	if missing.body["code"] != "notFound" || missing.body["fields"] == nil {
		t.Fatalf("not a flat Problem: %s", missing.raw)
	}
	unauth := app.client().get("/api/orders")
	expect(t, unauth, 401)
	if unauth.body["code"] != "unauthenticated" {
		t.Fatalf("code %v", unauth.body["code"])
	}
	if _, wrapped := unauth.body["error"]; wrapped {
		t.Fatal("the Problem is still wrapped in an error object")
	}
}

func TestAuditIsWrittenWithTheChange(t *testing.T) {
	app := newServer(t)
	registerTestRoutes(app.srv)
	c := app.dispatcher()
	expect(t, c.send("POST", "/api/_test/note", map[string]any{"text": "hello"}, "audit-1"), 200)
	expect(t, c.send("POST", "/api/_test/quiet", map[string]any{}, "audit-2"), 200)
	var action, key, detail string
	if err := app.store.db.QueryRow("SELECT action,idempotency_key,detail FROM klar_audit WHERE idempotency_key='audit-1'").Scan(&action, &key, &detail); err != nil {
		t.Fatal(err)
	}
	if action != "note.create" || !strings.Contains(detail, `"changes"`) {
		t.Fatalf("audit row: %s %s", action, detail)
	}
	var generic string
	if err := app.store.db.QueryRow("SELECT action FROM klar_audit WHERE idempotency_key='audit-2'").Scan(&generic); err != nil {
		t.Fatalf("a write without audit() has no generic row: %v", err)
	}
	// The audit list needs audit.read, answers moments as numbers and is newest first.
	expect(t, c.get("/api/audit"), 403)
	m := app.manager()
	list := m.get("/api/audit?entity=note")
	expect(t, list, 200)
	items := list.body["items"].([]any)
	if len(items) != 1 {
		t.Fatalf("%d note rows", len(items))
	}
	first := items[0].(map[string]any)
	if _, ok := first["at"].(float64); !ok {
		t.Fatalf("at is not a number: %v", first["at"])
	}
	if first["userName"] != "Dana Dispatcher" {
		t.Fatalf("user %v", first["userName"])
	}
	r := m.get("/api/audit?q=hello&from=2026-12-01&to=2026-12-31")
	expect(t, r, 200)
}

func TestQueryRoutesWriteNothing(t *testing.T) {
	app := newServer(t)
	registerTestRoutes(app.srv)
	c := app.dispatcher()
	tables := []string{"meta", "klar_audit", "klar_idempotency", "orders", "klar_sessions"}
	before := map[string]int{}
	for _, name := range tables {
		before[name] = app.count(name)
	}
	for _, rt := range app.routes() {
		if rt.kind != kindQuery {
			continue
		}
		path := strings.SplitN(rt.pattern, " ", 2)[1]
		expect(t, c.send("POST", path, map[string]any{}, ""), 200)
	}
	for _, name := range tables {
		if app.count(name) != before[name] {
			t.Fatalf("a query route changed %s: %d to %d", name, before[name], app.count(name))
		}
	}
}

func TestDriverSeesOnlyOwn(t *testing.T) {
	app := newServer(t)
	d := app.driver()
	all := app.manager().get("/api/orders?pageSize=1")
	mine := d.get("/api/orders?pageSize=200")
	expect(t, mine, 200)
	if num(mine.body["total"]) >= num(all.body["total"]) {
		t.Fatalf("the driver sees %v of %v orders", mine.body["total"], all.body["total"])
	}
	for _, item := range mine.body["items"].([]any) {
		if item.(map[string]any)["routeId"] == nil {
			t.Fatal("the driver sees an order without a route")
		}
	}
	// An order of another driver is 404, not 403.
	var other int64
	if err := app.store.db.QueryRow(`SELECT o.id FROM orders o JOIN stops s ON s.order_id=o.id JOIN routes r ON r.id=s.route_id
		WHERE r.driver_id<>1 LIMIT 1`).Scan(&other); err != nil {
		t.Fatal(err)
	}
	expect(t, d.get(fmt.Sprintf("/api/orders/%d", other)), 404)
	// A driver holds no vehicle or report permission.
	expect(t, d.get("/api/vehicles"), 403)
	expect(t, d.get("/api/dashboard/tiles"), 403)
}

func TestDepotScopeRefusesOtherDepot(t *testing.T) {
	app := newServer(t)
	registerTestRoutes(app.srv)
	var userID int64
	if err := app.store.db.QueryRow("SELECT id FROM users WHERE email='dana@fleet.test'").Scan(&userID); err != nil {
		t.Fatal(err)
	}
	addKristiansand(t, app)
	var osl, krs, bgo int64
	for code, dst := range map[string]*int64{"OSL": &osl, "KRS": &krs, "BGO": &bgo} {
		if err := app.store.db.QueryRow("SELECT id FROM depots WHERE code=?", code).Scan(dst); err != nil {
			t.Fatal(err)
		}
	}
	// Dana dispatches for Oslo and Kristiansand (seeded rows); a user without rows dispatches for all.
	var rows int
	_ = app.store.db.QueryRow("SELECT COUNT(*) FROM user_depots WHERE user_id=? AND depot_id IN (?,?)", userID, osl, krs).Scan(&rows)
	if rows != 2 {
		t.Fatalf("Dana has %d of her 2 depot rows", rows)
	}
	if _, err := app.store.db.Exec("DELETE FROM user_depots WHERE user_id=?", userID); err != nil {
		t.Fatal(err)
	}
	expect(t, app.dispatcher().write("POST", "/api/_test/depot", map[string]any{"depotId": bgo}), 200) // no rows: all depots
	for _, id := range []int64{osl, krs} {
		if _, err := app.store.db.Exec("INSERT INTO user_depots(user_id,depot_id) VALUES(?,?)", userID, id); err != nil {
			t.Fatal(err)
		}
	}
	c := app.dispatcher()
	expect(t, c.write("POST", "/api/_test/depot", map[string]any{"depotId": osl}), 200)
	r := c.write("POST", "/api/_test/depot", map[string]any{"depotId": bgo})
	expect(t, r, 403)
	want := "This record belongs to depot Bergen. You dispatch for Oslo, Kristiansand."
	if r.body["message"] != want {
		t.Fatalf("message %q, want %q", r.body["message"], want)
	}
	// A manager is not bound to depots.
	expect(t, app.manager().write("POST", "/api/_test/depot", map[string]any{"depotId": bgo}), 200)
}

func TestEveryRouteIsHit(t *testing.T) {
	app := newServer(t)
	c := app.withRole("admin")
	hit := map[string]bool{}
	// the seed has no import: the routes with an import's id need one
	shipper, _, _ := osloShipper(t, app)
	expect(t, c.importFile(shipper, "hit.csv", enHeader+"A,,Kirkeveien 1,0366,2026-12-14,08:00,12:00,1,1,no,\n"), 201)
	for _, rt := range app.routes() {
		if rt.kind != kindRead {
			if !f2WriteRoutes[rt.pattern] {
				t.Fatalf("%s: a write route needs its own test", rt.pattern)
			}
			hit[rt.pattern] = true // hit by TestPreferences and TestOwnPasswordChange
			continue
		}
		path := strings.Replace(strings.SplitN(rt.pattern, " ", 2)[1], "{id}", "1", 1)
		path = strings.Replace(path, "{date}", "2026-12-14", 1)
		path = strings.Replace(path, "{list}", "orders", 1)
		if strings.HasSuffix(path, "/search") {
			path += "?q=NF"
		}
		if strings.HasSuffix(path, "/absences/impact") {
			path += "?driver=1&from=2026-12-14&to=2026-12-18"
		}
		if strings.HasSuffix(path, "/api/absences") || strings.HasSuffix(path, "/api/shifts") {
			path += "?from=2026-12-14&to=2026-12-18"
		}
		if strings.HasSuffix(path, "/standing-orders") {
			path += "?customer=1"
		}
		if strings.HasSuffix(path, "/api/notes") {
			path += "?entity=order&id=1"
		}
		if strings.HasSuffix(path, "/maintenance/calendar") {
			path += "?from=2026-12-01&to=2026-12-31"
		}
		who := c
		if strings.Contains(path, "/my/route") {
			who = app.driver() // the run sheet is the driver's own
		}
		r := who.get(path)
		if r.status != 200 {
			t.Fatalf("%s answered %d: %s", rt.pattern, r.status, r.raw)
		}
		hit[rt.pattern] = true
	}
	for _, rt := range app.routes() {
		if !hit[rt.pattern] {
			t.Fatalf("route %s was never hit", rt.pattern)
		}
	}
}

func TestSessionAndDashboardStillWork(t *testing.T) {
	app := newServer(t)
	c := app.manager()
	expect(t, c.get("/api/session"), 200)
	tiles := c.get("/api/dashboard/tiles")
	expect(t, tiles, 200)
	if tiles.body["targetPercent"] == nil {
		t.Fatal("no tiles")
	}
	bad := app.client().send("POST", "/api/session", map[string]string{"email": "manager@fleet.test", "password": "wrong"}, "")
	expect(t, bad, 401)
	if bad.body["code"] != "badCredentials" {
		t.Fatalf("code %v", bad.body["code"])
	}
}

func TestSeedHashedAndDeterministicEnough(t *testing.T) {
	t.Parallel()
	app := newServer(t)
	if app.count("orders") < 450 || app.count("vehicles") != 10 || app.count("drivers") != 12 {
		t.Fatalf("seed numbers: %d orders, %d vehicles, %d drivers", app.count("orders"), app.count("vehicles"), app.count("drivers"))
	}
	var hash string
	if err := app.store.db.QueryRow("SELECT password FROM users WHERE email='manager@fleet.test'").Scan(&hash); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(hash, "fleet-manager-1") || !strings.HasPrefix(hash, "pbkdf2$") {
		t.Fatal("the password is stored in clear")
	}
}
