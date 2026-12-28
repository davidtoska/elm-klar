package main

import (
	"fmt"
	"strings"
	"testing"
)

// The client gives every press that turns something off or on a key of its own (Context.writeAnew), so
// that "off" whose answer was lost, "on" and "off" again is carried out. A press that finds things as it
// wants them is answered as the first one, and does nothing more.
func TestSwitchesMayBePressedTwice(t *testing.T) {
	ts := newTestServer(t)
	staff := ts.as(astrid)
	nordlys := ts.tenantID("nordlys")
	for _, c := range []struct {
		name, path, off, on string
		version, active     string
		id                  int64
	}{
		{"staff", "/api/staff/%d", "deactivate", "reactivate", `SELECT version FROM users WHERE id=?`, `SELECT active FROM users WHERE id=?`,
			ts.userID("ingrid@fjordbase.example")},
		{"member", fmt.Sprintf("/api/tenants/%d/members/", nordlys) + "%d", "deactivate", "reactivate", `SELECT version FROM users WHERE id=?`, `SELECT active FROM users WHERE id=?`,
			ts.userID("ola@nordlys.example")},
		{"endpoint", fmt.Sprintf("/api/tenants/%d/webhooks/", nordlys) + "%d", "disable", "enable", `SELECT version FROM webhook_endpoints WHERE id=?`,
			`SELECT status='enabled' FROM webhook_endpoints WHERE id=?`, ts.one(`SELECT id FROM webhook_endpoints WHERE tenant_id=? AND status='enabled' ORDER BY id LIMIT 1`, nordlys)},
	} {
		press := func(verb, key string) {
			t.Helper()
			version, logged := int64(0), 0
			for i := range 2 {
				if r := staff.send("POST", fmt.Sprintf(c.path, c.id)+"/"+verb, map[string]any{}, "Idempotency-Key", c.name+key+strings.Repeat("-again", i)); r.code != 200 {
					t.Fatalf("%s %s: %d %s", c.name, verb, r.code, r.body)
				}
				if i == 0 {
					version, logged = int64(ts.one(c.version, c.id)), ts.count("klar_audit")
				}
			}
			if int64(ts.one(c.version, c.id)) != version || ts.count("klar_audit") != logged {
				t.Errorf("%s %s: the second press did something", c.name, verb)
			}
		}
		press(c.off, "-1")
		press(c.on, "-2")
		press(c.off, "-3")
		if ts.one(c.active, c.id) != 0 {
			t.Errorf("%s: off, on and off left it on", c.name)
		}
		if v := ts.one(c.version, c.id); v < 4 {
			t.Errorf("%s: version %d after three changes", c.name, v)
		}
	}
}
