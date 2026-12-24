package main

import (
	"strings"
	"testing"
)

// The status page editor on the server (X8): who may save, the order, the version, the field errors.

func (x *testServer) statusPageBody(role string) map[string]any {
	x.t.Helper()
	w := x.get(role, "/api/status-page")
	expect(x.t, w, 200)
	page := asMap(x.t, w)
	components := []any{}
	for _, raw := range page["components"].([]any) {
		c := raw.(map[string]any)
		keys := []any{}
		if services, ok := c["services"].([]any); ok {
			for _, s := range services {
				keys = append(keys, s.(map[string]any)["key"])
			}
		}
		components = append(components, map[string]any{"id": c["id"], "group": c["group"], "name": c["name"], "description": c["description"], "services": keys})
	}
	return map[string]any{"version": page["version"], "title": page["title"], "intro": page["intro"], "components": components}
}

func (x *testServer) publicNames() []string {
	x.t.Helper()
	w := x.do(req{method: "GET", path: "/api/public/status"})
	expect(x.t, w, 200)
	if strings.Contains(w.Body.String(), `"services"`) {
		x.t.Fatal("the public answer names services")
	}
	var names []string
	for _, c := range asMap(x.t, w)["components"].([]any) {
		names = append(names, c.(map[string]any)["name"].(string))
	}
	return names
}

func TestStatusPageEdit(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	x.clearPosts()
	body := x.statusPageBody("comms")
	for _, role := range []string{"engineer", "viewer"} {
		expect(t, x.send(role, "PUT", "/api/status-page", body), 403)
	}
	list := body["components"].([]any)
	list[0], list[1] = list[1], list[0]
	renamed := list[2].(map[string]any)
	renamed["name"] = "  Login  "
	list[len(list)-1] = map[string]any{"group": "Delivery", "name": "Returns", "description": "Sending things back.", "services": []any{"shipping", "shipping"}}
	body["title"] = "Brygga status"
	w := x.send("comms", "PUT", "/api/status-page", body)
	expect(t, w, 200)
	if got := strings.Join(x.publicNames(), ","); !strings.HasPrefix(got, "Cart and checkout,Web shop,Login,") || !strings.HasSuffix(got, ",Returns") {
		t.Fatalf("public order: %s", got)
	}
	if asMap(t, w)["version"].(float64) != body["version"].(float64)+1 {
		t.Fatal("the version did not move")
	}
	if n := x.scalar(`SELECT COUNT(*) FROM status_component_services l JOIN services s ON s.id=l.service_id WHERE s.key='webhooks'`); n != 0 {
		t.Fatalf("%d links of a removed component are left", n)
	}
	if n := x.scalar(`SELECT COUNT(*) FROM klar_audit WHERE action='statusPage.update'`); n != 1 {
		t.Fatalf("%d audit rows", n)
	}
	// The same version again: someone was first, and the answer holds the page as it is now.
	w = x.send("lead", "PUT", "/api/status-page", body)
	expect(t, w, 409)
	m := asMap(t, w)
	if m["code"] != "conflict" || m["current"].(map[string]any)["title"] != "Brygga status" {
		t.Fatalf("conflict: %v", m)
	}
	// The lead and the admin may save too.
	expect(t, x.send("lead", "PUT", "/api/status-page", x.statusPageBody("lead")), 200)
	expect(t, x.send("admin", "PUT", "/api/status-page", x.statusPageBody("admin")), 200)
}

func TestStatusPageEditRefusals(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	x.clearPosts()
	before := strings.Join(x.publicNames(), ",")
	refuse := func(field string, change func(map[string]any, []any)) {
		t.Helper()
		body := x.statusPageBody("comms")
		change(body, body["components"].([]any))
		w := x.send("comms", "PUT", "/api/status-page", body)
		expect(t, w, 422)
		if _, ok := asMap(t, w)["fields"].(map[string]any)[field]; !ok {
			t.Fatalf("no message on %s: %s", field, w.Body.String())
		}
	}
	at := func(list []any, i int) map[string]any { return list[i].(map[string]any) }
	refuse("title", func(b map[string]any, _ []any) { b["title"] = " " })
	refuse("components", func(b map[string]any, _ []any) { b["components"] = []any{} })
	refuse("components.3.name", func(_ map[string]any, l []any) { at(l, 3)["name"] = "WEB SHOP" })
	refuse("components.0.group", func(_ map[string]any, l []any) { at(l, 0)["group"] = "" })
	refuse("components.1.id", func(_ map[string]any, l []any) { at(l, 1)["id"] = 99999 })
	refuse("components.1.id", func(_ map[string]any, l []any) { at(l, 1)["id"] = at(l, 0)["id"] })
	refuse("components.2.services", func(_ map[string]any, l []any) { at(l, 2)["services"] = []any{"no-such-service"} })
	// A component with an open post stays.
	n := x.declare("engineer", "payments", "sev2")
	expect(t, x.send("comms", "POST", "/api/incidents/"+itoa(int(n))+"/updates", map[string]any{"state": "identified", "body": "Known."}), 201)
	refuse("components", func(b map[string]any, l []any) {
		kept := []any{}
		for _, c := range l {
			if c.(map[string]any)["name"] != "Card payments" {
				kept = append(kept, c)
			}
		}
		b["components"] = kept
	})
	if after := strings.Join(x.publicNames(), ","); after != before {
		t.Fatalf("a refused save changed the page: %s", after)
	}
}

func TestMaintenancePostTakesItsStateFromItsTimes(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	x.clearPosts()
	shipping := x.componentID("Shipping")
	for _, one := range []struct {
		from, to int64
		state    string
	}{{1, 2, "scheduled"}, {-1, 1, "in_progress"}, {-3, -1, "completed"}} {
		hour := int64(3600000)
		body := map[string]any{"kind": "maintenance", "title": "New label printer", "body": "Labels are late.", "componentIds": []any{shipping},
			"startsAt": testNow.UnixMilli() + one.from*hour, "endsAt": testNow.UnixMilli() + one.to*hour}
		expect(t, x.send("engineer", "POST", "/api/status-posts", body), 403)
		w := x.send("comms", "POST", "/api/status-posts", body)
		expect(t, w, 201)
		if got := asMap(t, w)["state"]; got != one.state {
			t.Fatalf("from %d h to %d h: %v, want %s", one.from, one.to, got, one.state)
		}
	}
	expect(t, x.send("comms", "POST", "/api/status-posts", map[string]any{"kind": "maintenance", "title": "Backwards", "body": "No.",
		"componentIds": []any{shipping}, "startsAt": testNow.UnixMilli(), "endsAt": testNow.UnixMilli() - 1}), 422)
}
