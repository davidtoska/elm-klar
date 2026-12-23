package main

import (
	"fmt"
	"strings"
	"testing"
)

func (a *testApp) userByEmail(c *client, email string) map[string]any {
	a.t.Helper()
	r := c.get("/api/users")
	expect(a.t, r, 200)
	for _, item := range r.body["items"].([]any) {
		if u := item.(map[string]any); u["email"] == email {
			return u
		}
	}
	a.t.Fatalf("no user %s in the list", email)
	return nil
}

func userPath(u map[string]any, rest string) string {
	return fmt.Sprintf("/api/users/%d%s", num(u["id"]), rest)
}

func TestUserAdministration(t *testing.T) {
	app := newServer(t)
	c := app.withRole("admin")
	list := c.get("/api/users")
	expect(t, list, 200)
	if strings.Contains(string(list.raw), systemEmail) || strings.Contains(string(list.raw), "pbkdf2") {
		t.Fatalf("the list shows the System user or a hash: %s", list.raw)
	}
	bad := c.write("POST", "/api/users", map[string]any{"name": " ", "email": "nope", "role": "boss", "password": "short", "depotIds": []int{}})
	expect(t, bad, 422)
	for _, field := range []string{"name", "email", "role", "password"} {
		if fieldsOf(bad)[field] == "" {
			t.Errorf("no message on %s: %s", field, bad.raw)
		}
	}
	taken := c.write("POST", "/api/users", map[string]any{"name": "Dana Two", "email": "DANA@fleet.test", "role": "viewer", "password": "long-enough-1"})
	expect(t, taken, 422)
	if fieldsOf(taken)["email"] == "" {
		t.Fatalf("a taken email: %s", taken.raw)
	}
	noDriver := c.write("POST", "/api/users", map[string]any{"name": "Per", "email": "per@fleet.test", "role": "driver", "password": "long-enough-1"})
	expect(t, noDriver, 422)
	olas := c.write("POST", "/api/users", map[string]any{"name": "Per", "email": "per@fleet.test", "role": "driver", "driverId": 1, "password": "long-enough-1"})
	expect(t, olas, 422)
	if !strings.Contains(fieldsOf(olas)["driverId"], "ola@fleet.test") {
		t.Fatalf("a driver with an account: %s", olas.raw)
	}
	noDepot := c.write("POST", "/api/users", map[string]any{"name": "Per", "email": "per@fleet.test", "role": "dispatcher", "depotIds": []int{999}, "password": "long-enough-1"})
	expect(t, noDepot, 422)

	// A dispatcher of depot 1 is made, signs in and may change depot 1 only; the driver link is dropped.
	made := c.write("POST", "/api/users", map[string]any{"name": "Per Ny", "email": "Per@Fleet.test", "role": "dispatcher", "driverId": 1, "depotIds": []int{1, 1}, "password": "long-enough-1"})
	expect(t, made, 201)
	if made.body["email"] != "per@fleet.test" || made.body["driverId"] != nil || len(made.body["depotIds"].([]any)) != 1 {
		t.Fatalf("made: %s", made.raw)
	}
	per := app.as("per@fleet.test", "long-enough-1")
	expect(t, per.get("/api/orders"), 200)

	// The role changes from the next request on; the audit row names the change.
	put := map[string]any{"version": made.body["version"], "name": "Per Ny", "email": "per@fleet.test", "role": "mechanic", "depotIds": []int{1}}
	changed := c.write("PUT", userPath(made.body, ""), put)
	expect(t, changed, 200)
	if len(changed.body["depotIds"].([]any)) != 0 {
		t.Fatalf("a mechanic keeps depots: %s", changed.raw)
	}
	expect(t, per.get("/api/orders"), 403)
	stale := c.write("PUT", userPath(made.body, ""), put)
	expect(t, stale, 409)
	if stale.body["current"].(map[string]any)["role"] != "mechanic" {
		t.Fatalf("stale: %s", stale.raw)
	}
	trail := c.get("/api/audit?action=user.update")
	expect(t, trail, 200)
	if raw := string(trail.raw); !strings.Contains(raw, `"field":"role"`) || !strings.Contains(raw, `"to":"mechanic"`) {
		t.Fatalf("audit: %s", raw)
	}

	// A new password signs the person out; the old one no longer works.
	short := c.write("POST", userPath(made.body, "/password"), map[string]any{"version": changed.body["version"], "password": "short"})
	expect(t, short, 422)
	set := c.write("POST", userPath(made.body, "/password"), map[string]any{"version": changed.body["version"], "password": "another-long-1"})
	expect(t, set, 200)
	expect(t, per.get("/api/vehicles"), 401)
	per = app.as("per@fleet.test", "another-long-1")

	// Deactivated: the session ends, no sign-in; reactivated: it works again.
	off := c.write("POST", userPath(made.body, "/deactivate"), map[string]any{"version": set.body["version"]})
	expect(t, off, 200)
	expect(t, per.get("/api/vehicles"), 401)
	expect(t, app.client().send("POST", "/api/session", map[string]string{"email": "per@fleet.test", "password": "another-long-1"}, ""), 401)
	expect(t, c.write("POST", userPath(made.body, "/deactivate"), map[string]any{"version": off.body["version"]}), 409)
	on := c.write("POST", userPath(made.body, "/reactivate"), map[string]any{"version": off.body["version"]})
	expect(t, on, 200)
	app.as("per@fleet.test", "another-long-1")
}

func TestLastAdminCannotBeDemoted(t *testing.T) {
	app := newServer(t)
	c := app.withRole("admin")
	ada := app.userByEmail(c, "admin@fleet.test")
	demote := map[string]any{"version": ada["version"], "name": "Ada Admin", "email": "admin@fleet.test", "role": "manager"}
	for _, r := range []reply{c.write("PUT", userPath(ada, ""), demote), c.write("POST", userPath(ada, "/deactivate"), map[string]any{"version": ada["version"]})} {
		expect(t, r, 409)
		if r.body["code"] != "lastAdmin" {
			t.Fatalf("code: %s", r.raw)
		}
	}
	// With a second administrator the first may be demoted, but nobody deactivates themselves.
	expect(t, c.write("POST", "/api/users", map[string]any{"name": "Eva", "email": "eva@fleet.test", "role": "admin", "password": "long-enough-1"}), 201)
	own := c.write("POST", userPath(ada, "/deactivate"), map[string]any{"version": ada["version"]})
	expect(t, own, 409)
	if own.body["code"] != "ownAccount" {
		t.Fatalf("own account: %s", own.raw)
	}
	expect(t, c.write("POST", userPath(ada, "/password"), map[string]any{"version": ada["version"], "password": "long-enough-1"}), 409)
	expect(t, c.write("PUT", userPath(ada, ""), demote), 200)
	expect(t, c.get("/api/users"), 403)
}

func TestReactivateRefusesTakenDriver(t *testing.T) {
	app := newServer(t)
	c := app.withRole("admin")
	kari := app.userByEmail(c, "kari@fleet.test")
	off := c.write("POST", userPath(kari, "/deactivate"), map[string]any{"version": kari["version"]})
	expect(t, off, 200)
	expect(t, c.write("POST", "/api/users", map[string]any{"name": "Kari Two", "email": "kari2@fleet.test", "role": "driver", "driverId": kari["driverId"], "password": "long-enough-1"}), 201)
	back := c.write("POST", userPath(kari, "/reactivate"), map[string]any{"version": off.body["version"]})
	expect(t, back, 409)
	if back.body["code"] != "driverTaken" {
		t.Fatalf("code: %s", back.raw)
	}
}

func TestRolesMatchThePermissionTable(t *testing.T) {
	app := newServer(t)
	r := app.withRole("admin").get("/api/roles")
	expect(t, r, 200)
	if n := len(r.body["permissions"].([]any)); n != len(permissions) {
		t.Fatalf("%d permissions, want %d", n, len(permissions))
	}
	grants := 0
	for _, item := range r.body["roles"].([]any) {
		role := item.(map[string]any)
		for _, p := range role["permissions"].([]any) {
			if !contains(permissions[p.(string)], role["role"].(string)) {
				t.Errorf("%v does not hold %v", role["role"], p)
			}
			grants++
		}
	}
	want := 0
	for _, roles := range permissions {
		want += len(roles)
	}
	if grants != want {
		t.Fatalf("%d grants, want %d", grants, want)
	}
}

func TestAuditFilters(t *testing.T) {
	app := newServer(t)
	m := app.manager()
	total := func(query string) int {
		t.Helper()
		r := m.get("/api/audit?pageSize=1&" + query)
		expect(t, r, 200)
		return int(num(r.body["total"]))
	}
	count := func(where string, args ...any) int {
		t.Helper()
		var n int
		if err := app.store.db.QueryRow("SELECT COUNT(*) FROM klar_audit WHERE "+where, args...).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}
	var dana int64
	if err := app.store.db.QueryRow("SELECT id FROM users WHERE email='dana@fleet.test'").Scan(&dana); err != nil {
		t.Fatal(err)
	}
	for query, want := range map[string]int{
		"":                              count("1=1"),
		"entity=order":                  count("entity='order'"),
		"action=route.publish":          count("action='route.publish'"),
		fmt.Sprintf("user=%d", dana):    count("user_id=?", dana),
		"from=2026-12-12&to=2026-12-12": count("at>='2026-12-12' AND at<'2026-12-13'"),
		"entity=order&q=NF-100003":      count("entity='order' AND summary LIKE '%NF-100003%'"),
	} {
		if got := total(query); got != want || (query != "entity=order&q=NF-100003" && want == 0) {
			t.Errorf("%q: %d rows, want %d", query, got, want)
		}
	}
	expect(t, m.get("/api/audit?user=x"), 422)
	expect(t, m.get("/api/audit?from=soon"), 422)
	options := m.get("/api/audit/options")
	expect(t, options, 200)
	if raw := string(options.raw); !strings.Contains(raw, `"route.publish"`) || !strings.Contains(raw, `"Dana Dispatcher"`) {
		t.Fatalf("options: %s", raw)
	}
	file := m.get("/api/audit/export.csv?entity=exception")
	expect(t, file, 200)
	if lines, want := len(csvLines(file.raw)), total("entity=exception")+1; lines != want {
		t.Errorf("export: %d lines, want %d", lines, want)
	}
	for _, role := range []string{"dispatcher", "viewer", "mechanic", "driver"} {
		expect(t, app.withRole(role).get("/api/audit/export.csv"), 403)
		expect(t, app.withRole(role).get("/api/audit/options"), 403)
	}
}

// The seeded history ends at the clock: an audit log with events of next week cannot be trusted.
func TestSeededAuditIsNotInTheFuture(t *testing.T) {
	app := newServer(t)
	now := stamp(testNow)
	if n := scalar(t, app.store.db, "SELECT COUNT(*) FROM klar_audit WHERE at>'"+now+"'"); n != 0 {
		t.Errorf("%d audit rows after %s", n, now)
	}
	if n := scalar(t, app.store.db, "SELECT COUNT(*) FROM routes WHERE published_at>'"+now+"'"); n != 0 {
		t.Errorf("%d routes published after %s", n, now)
	}
	if n := scalar(t, app.store.db, "SELECT COUNT(*) FROM orders WHERE created_at>'"+now+"'"); n != 0 {
		t.Errorf("%d orders created after %s", n, now)
	}
}
