package main

import (
	"net/url"
	"strconv"
	"testing"
)

func panelBody(title, kind string) map[string]any {
	return map[string]any{"title": title, "kind": kind, "metric": "latency_p95", "agg": "avg", "scope": nil, "groupBy": "service", "span": 1}
}

// Every seeded panel is a query the metric route answers, and the first dashboard draws every kind.
func TestDashboardSeed(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	items := asMap(t, x.get("viewer", "/api/dashboards"))["items"].([]any)
	if len(items) != 7 {
		t.Fatalf("%d dashboards, want 7", len(items))
	}
	for _, it := range items {
		row := it.(map[string]any)
		d := asMap(t, x.get("viewer", "/api/dashboards/"+fmtID(int64(row["id"].(float64)))))
		panels := d["panels"].([]any)
		if len(panels) != int(row["panelCount"].(float64)) {
			t.Fatalf("%v: %d panels, the list says %v", row["title"], len(panels), row["panelCount"])
		}
		kinds := map[string]bool{}
		for _, p := range panels {
			m := p.(map[string]any)
			kinds[m["kind"].(string)] = true
			q := url.Values{"metric": {m["metric"].(string)}, "agg": {m["agg"].(string)}, "groupBy": {m["groupBy"].(string)}}
			if m["scope"] != nil {
				var raw string
				if err := x.store.db.QueryRow(`SELECT scope_json FROM panels WHERE id=?`, int64(m["id"].(float64))).Scan(&raw); err != nil {
					t.Fatal(err)
				}
				q.Set("rule", raw)
			}
			a := x.get("viewer", "/api/metrics/query?"+q.Encode())
			expect(t, a, 200)
			if len(asMap(t, a)["series"].([]any)) == 0 {
				t.Fatalf("%v, %v: no series", row["title"], m["title"])
			}
		}
		if row["title"] == "Platform overview" && len(kinds) != len(panelKinds) {
			t.Fatalf("kinds on Platform overview: %v", kinds)
		}
	}
}

func TestDashboardByRole(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	payments, platform := x.scalar(`SELECT id FROM teams WHERE key='payments'`), x.scalar(`SELECT id FROM teams WHERE key='data'`)
	body := map[string]any{"title": " Release ", "description": "", "teamId": payments, "panels": []any{panelBody("P95", "line")}, "version": 0}
	for _, role := range []string{"admin", "engineer", "lead"} {
		expect(t, x.send(role, "POST", "/api/dashboards", body), 201)
	}
	w := x.send("lead", "POST", "/api/dashboards", body)
	made := asMap(t, w)
	if made["title"] != "Release" {
		t.Fatalf("title %q", made["title"])
	}
	path := "/api/dashboards/" + fmtID(int64(made["id"].(float64)))
	for _, role := range []string{"comms", "viewer"} {
		expect(t, x.get(role, path), 200)
		expect(t, x.send(role, "POST", "/api/dashboards", body), 403)
		expect(t, x.send(role, "PUT", path, body), 403)
		expect(t, x.send(role, "POST", path+"/panels", panelBody("More", "bar")), 403)
		expect(t, x.send(role, "DELETE", path, nil), 403)
		expect(t, x.send(role, "PUT", path+"/star", map[string]any{"starred": true}), 200)
	}
	// Another team's dashboard: the permission is there, the team is not.
	x.mustExec(`UPDATE dashboards SET team_id=? WHERE id=?`, platform, int64(made["id"].(float64)))
	body["version"] = 1
	expect(t, x.send("lead", "PUT", path, body), 403)
	expect(t, x.send("lead", "POST", path+"/panels", panelBody("More", "bar")), 403)
	expect(t, x.send("lead", "DELETE", path, nil), 403)
	body["teamId"] = platform
	expect(t, x.send("lead", "POST", "/api/dashboards", body), 403)
	expect(t, x.send("admin", "DELETE", path, nil), 204)
	expect(t, x.get("viewer", path), 404)
	expect(t, x.do(req{method: "GET", path: "/api/dashboards"}), 401)
}

// A star is the person's own and puts the dashboard first in that person's list only.
func TestDashboardStar(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	id := x.scalar(`SELECT id FROM dashboards WHERE title='Queues'`)
	first := func(role string) string {
		return asMap(t, x.get(role, "/api/dashboards"))["items"].([]any)[0].(map[string]any)["title"].(string)
	}
	before := first("lead")
	expect(t, x.send("viewer", "PUT", "/api/dashboards/"+fmtID(id)+"/star", map[string]any{"starred": true}), 200)
	if first("viewer") != "Queues" || first("lead") != before {
		t.Fatalf("viewer %s, lead %s", first("viewer"), first("lead"))
	}
	expect(t, x.send("viewer", "PUT", "/api/dashboards/"+fmtID(id)+"/star", map[string]any{"starred": false}), 200)
	if first("viewer") == "Queues" {
		t.Fatal("the star is still there")
	}
}

func TestDashboardPanelLimit(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	team := x.scalar(`SELECT id FROM teams WHERE key='payments'`)
	many := []any{}
	for i := 0; i < maxPanels; i++ {
		many = append(many, panelBody("Panel "+strconv.Itoa(i), "line"))
	}
	body := map[string]any{"title": "Full", "description": "", "teamId": team, "panels": append(many[:len(many):len(many)], panelBody("One too many", "line")), "version": 0}
	expect(t, x.send("lead", "POST", "/api/dashboards", body), 422)
	body["panels"] = many
	w := x.send("lead", "POST", "/api/dashboards", body)
	expect(t, w, 201)
	made := asMap(t, w)
	path := "/api/dashboards/" + fmtID(int64(made["id"].(float64)))
	expect(t, x.send("lead", "POST", path+"/panels", panelBody("25", "line")), 422)
	if n := x.scalar(`SELECT COUNT(*) FROM panels WHERE dashboard_id=?`, int64(made["id"].(float64))); n != maxPanels {
		t.Fatalf("%d panels", n)
	}
	for field, bad := range map[string]any{"kind": "pie", "metric": "disk", "agg": "median", "groupBy": "host", "span": 4, "title": " ", "scope": map[string]any{"type": "group", "id": 1, "combinator": "all", "negated": false, "children": []any{map[string]any{"type": "condition", "id": 2, "field": "colour", "operator": "is", "values": []string{"red"}}}}} {
		p := panelBody("P", "line")
		p[field] = bad
		body["panels"] = []any{p}
		body["version"] = 1
		w := x.send("lead", "PUT", path, body)
		expect(t, w, 422)
		if f := asMap(t, w)["fields"].(map[string]any); f["panels.0."+field] == nil {
			t.Fatalf("%s: %v", field, f)
		}
	}
}

// A save keeps the ids of the panels it names, in the new order, drops the others and refuses an old version.
func TestDashboardSave(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	team := x.scalar(`SELECT id FROM teams WHERE key='payments'`)
	body := map[string]any{"title": "Order", "description": "", "teamId": team, "panels": []any{panelBody("A", "line"), panelBody("B", "bar"), panelBody("C", "top")}, "version": 0}
	made := asMap(t, x.send("lead", "POST", "/api/dashboards", body))
	path := "/api/dashboards/" + fmtID(int64(made["id"].(float64)))
	p := made["panels"].([]any)
	c, a := p[2].(map[string]any), p[0].(map[string]any)
	a["title"] = "A2"
	body["panels"], body["version"] = []any{c, a, panelBody("D", "stat")}, 1
	w := x.send("lead", "PUT", path, body)
	expect(t, w, 200)
	got := asMap(t, w)["panels"].([]any)
	if len(got) != 3 || got[0].(map[string]any)["id"] != c["id"] || got[1].(map[string]any)["title"] != "A2" || got[1].(map[string]any)["id"] != a["id"] || got[2].(map[string]any)["title"] != "D" {
		t.Fatalf("saved %v", got)
	}
	w = x.send("lead", "PUT", path, body)
	expect(t, w, 409)
	if asMap(t, w)["current"].(map[string]any)["version"].(float64) != 2 {
		t.Fatalf("conflict %s", w.Body.String())
	}
	// The explorer adds without a version, and the version moves on.
	w = x.send("lead", "POST", path+"/panels", panelBody("E", "gauge"))
	expect(t, w, 201)
	d := asMap(t, w)
	if d["version"].(float64) != 3 || len(d["panels"].([]any)) != 4 {
		t.Fatalf("after adding: %v", d)
	}
}
