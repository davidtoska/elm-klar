package main

import (
	"encoding/csv"
	"strings"
	"testing"
)

func serviceBodyFor(key, team string, deps ...depBody) map[string]any {
	d := make([]any, 0, len(deps))
	for _, x := range deps {
		d = append(d, map[string]any{"key": x.Key, "mode": x.Mode, "critical": x.Critical})
	}
	return map[string]any{"key": key, "name": "Service " + key, "kind": "service", "tier": 2, "teamKey": team, "description": "", "runbookUrl": "", "repo": "", "language": "go", "tags": []string{"new"}, "dependsOn": d}
}

func TestServiceSeed(t *testing.T) {
	x := newTestServer(t)
	if n := x.count("services"); n != 15 {
		t.Fatalf("%d services", n)
	}
	if n := x.count("deploys"); n != smallSeed.deploys {
		t.Fatalf("%d deploys", n)
	}
	var host int
	_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM hosts WHERE name='payments-1'`).Scan(&host)
	if host != 1 {
		t.Fatal("no host payments-1")
	}
	if n := x.count("hosts"); n != 58 {
		t.Fatalf("%d hosts in the small seed", n)
	}
	total := 0
	for _, n := range hostCounts(seedServices, fullSeed.hosts) {
		total += n
	}
	if total != 140 || len(seedServices) != 32 {
		t.Fatalf("full seed: %d hosts, %d services", total, len(seedServices))
	}
	for _, kind := range serviceKinds {
		var n int
		_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM services WHERE kind=?`, kind).Scan(&n)
		if n < 2 {
			t.Errorf("kind %s has %d", kind, n)
		}
	}
	for _, st := range serviceStatuses {
		var n int
		_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM service_status WHERE status=?`, st).Scan(&n)
		// S11: statuses are derived from the firing alerts and the silences on the status page, so
		// outage and degraded come from the scripted faults (one each); the rest are operational or
		// in maintenance (two services under the "Legacy batch window" silence).
		want := 2
		if st == "outage" || st == "degraded" {
			want = 1
		}
		if n < want {
			t.Errorf("status %s has %d", st, n)
		}
	}
	var empty int
	_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM services s WHERE description='' AND runbook_url='' AND repo='' AND language='' AND NOT EXISTS(SELECT 1 FROM service_tags WHERE service_id=s.id)`).Scan(&empty)
	if empty != 1 {
		t.Fatalf("%d services with every optional field empty", empty)
	}
	// The graph has no cycle: every edge passes the same test an edit does.
	rows, _ := x.store.db.Query(`SELECT service_id,depends_on_id FROM service_dependencies`)
	type edge struct{ a, b int64 }
	var edges []edge
	for rows.Next() {
		var e edge
		_ = rows.Scan(&e.a, &e.b)
		edges = append(edges, e)
	}
	rows.Close()
	if len(edges) < 10 {
		t.Fatalf("%d edges", len(edges))
	}
	for _, e := range edges {
		if _, err := x.store.db.Exec(`DELETE FROM service_dependencies WHERE service_id=? AND depends_on_id=?`, e.a, e.b); err != nil {
			t.Fatal(err)
		}
		if bad, _ := wouldCycle(x.store.db, e.a, e.b); bad {
			t.Fatalf("edge %d -> %d closes a loop", e.a, e.b)
		}
	}
	// Deploys: ids follow time, none in the future, the four scripted ones exist.
	var out int
	_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM deploys a JOIN deploys b ON b.id=a.id+1 WHERE b.at < a.at`).Scan(&out)
	var future, rolled int
	_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM deploys WHERE at > ?`, stamp(testNow)).Scan(&future)
	_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM deploys WHERE status='rolled_back' AND rolled_back_at IS NOT NULL AND rolled_back_by IS NOT NULL`).Scan(&rolled)
	if out != 0 || future != 0 || rolled < 2 {
		t.Fatalf("deploys out of order %d, in the future %d, rolled back %d", out, future, rolled)
	}
	// The same seed twice gives the same rows.
	sum := func() string {
		var s string
		_ = newTestServer(t).store.db.QueryRow(`SELECT (SELECT group_concat(key||tier||team_id||status,'|') FROM services s JOIN service_status ON service_id=s.id)||(SELECT group_concat(commit_sha||at||version_tag,'|') FROM deploys)||(SELECT group_concat(name,'|') FROM hosts)`).Scan(&s)
		return s
	}
	if sum() != sum() {
		t.Fatal("the catalogue seed is not deterministic")
	}
}

func TestServiceList(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	w := x.get("viewer", "/api/services?pageSize=5&page=2&sort=tier&dir=desc")
	expect(t, w, 200)
	m := asMap(t, w)
	if m["total"].(float64) != 15 || len(m["items"].([]any)) != 5 || m["page"].(float64) != 2 {
		t.Fatalf("%s", w.Body.String())
	}
	row := m["items"].([]any)[0].(map[string]any)
	for _, k := range []string{"key", "name", "kind", "tier", "team", "status", "statusSince", "errorRate", "p95", "spark", "openIncidents", "tags", "version"} {
		if _, ok := row[k]; !ok {
			t.Errorf("row has no %s", k)
		}
	}
	if len(row["spark"].([]any)) != 24 {
		t.Fatal("spark is not 24 values")
	}
	// team is payments
	p := x.services(listPath(ruleJSON("all", condJSON("team", "is", "payments"))))
	if p.Total != 3 {
		t.Fatalf("payments owns %d", p.Total)
	}
	for _, it := range p.Items {
		if it.Team.Key != "payments" {
			t.Errorf("%s belongs to %s", it.Key, it.Team.Key)
		}
	}
	// q, sort by status puts outages first, and the search is escaped.
	if x.services("/api/services?q=pay").Total < 1 || x.services("/api/services?q=%25").Total != 0 {
		t.Fatal("q is not a plain substring search")
	}
	first := x.services("/api/services?sort=status&pageSize=1")
	var st string
	_ = x.store.db.QueryRow(`SELECT status FROM service_status WHERE service_id=(SELECT id FROM services WHERE key=?)`, first.Items[0].Key).Scan(&st)
	if st != "outage" {
		t.Fatalf("first by status is %s", st)
	}
	// Detail.
	w = x.get("viewer", "/api/services/orders")
	expect(t, w, 200)
	d := asMap(t, w)
	if len(d["dependsOn"].([]any)) < 2 || len(d["dependents"].([]any)) < 1 || d["counts"].(map[string]any)["deploys"].(float64) < 0 {
		t.Fatalf("%s", w.Body.String())
	}
	expect(t, x.get("viewer", "/api/services/nope"), 404)
	// Deploys of one service.
	w = x.get("viewer", "/api/services/search/deploys?pageSize=3")
	expect(t, w, 200)
	dp := asMap(t, w)
	items := dp["items"].([]any)
	if dp["total"].(float64) < 3 || len(items) != 3 || items[0].(map[string]any)["at"].(float64) < items[1].(map[string]any)["at"].(float64) {
		t.Fatalf("%s", w.Body.String())
	}
	expect(t, x.get("viewer", "/api/services/search/deploys?sort=nope"), 422)
	rb := x.get("viewer", "/api/services/search/deploys?rule="+urlEscape(ruleJSON("all", condJSON("status", "is", "rolled_back"))))
	expect(t, rb, 200)
}

func TestUnknownSortIs422(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	for _, k := range []string{"name", "key", "tier", "team", "status", "errorRate", "p95", "kind"} {
		expect(t, x.get("viewer", "/api/services?sort="+k), 200)
	}
	w := x.get("viewer", "/api/services?sort=nope")
	expect(t, w, 422)
	if asMap(t, w)["fields"].(map[string]any)["sort"] == nil {
		t.Fatal("no problem on sort")
	}
	expect(t, x.get("viewer", "/api/services?dir=sideways"), 422)
	expect(t, x.get("viewer", "/api/services?pageSize=0"), 422)
	expect(t, x.get("viewer", "/api/services/export.csv?sort=nope"), 422)
}

func TestListInjection(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	before := x.count("services")
	// %3B: a bare ";" makes Go drop the whole parameter, so the hostile key would never arrive.
	for _, q := range []string{"sort=id%3BDROP%20TABLE%20services", "sort=s.id", "dir=asc%3BDROP%20TABLE%20users"} {
		expect(t, x.get("viewer", "/api/services?"+q), 422)
	}
	for _, q := range []string{"q=%25%27%20OR%201%3D1%20--", "q=%27%29%3B%20DROP%20TABLE%20services%3B--", "q=%5C"} {
		w := x.get("viewer", "/api/services?"+q)
		expect(t, w, 200)
		if asMap(t, w)["total"].(float64) != 0 {
			t.Errorf("%s matched rows", q)
		}
	}
	for _, v := range []string{"a' OR '1'='1", "x') OR 1=1 --", "%"} {
		for _, f := range []string{"service", "team", "tag"} {
			if p := x.services(listPath(ruleJSON("all", condJSON(f, "is", v)))); p.Total != 0 {
				t.Errorf("%s is %q matched %d", f, v, p.Total)
			}
		}
	}
	if x.count("services") != before || x.count("users") != smallSeed.users {
		t.Fatal("a table changed")
	}
}

func TestOwnsTeam(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	get := func(key string) map[string]any { return asMap(t, x.get("admin", "/api/services/"+key)) }
	body := func(d map[string]any, name string) map[string]any {
		out := serviceBodyFor(d["key"].(string), d["team"].(map[string]any)["key"].(string))
		out["name"], out["version"] = name, d["version"]
		out["dependsOn"] = []any{}
		return out
	}
	// Aisha (engineer, Payments) edits a Payments service but not a Checkout one.
	pay := get("payments")
	b := body(pay, "Payments edited")
	delete(b, "key")
	expect(t, x.send("engineer", "PUT", "/api/services/payments", b), 200)
	chk := get("checkout")
	b = body(chk, "Checkout edited")
	delete(b, "key")
	w := x.send("engineer", "PUT", "/api/services/checkout", b)
	expect(t, w, 403)
	if m := asMap(t, w); m["code"] != "notYourTeam" || !strings.Contains(m["message"].(string), "Checkout") {
		t.Fatalf("%s", w.Body.String())
	}
	// She cannot create into another team, nor move a service there.
	expect(t, x.send("engineer", "POST", "/api/services", serviceBodyFor("new-thing", "checkout")), 403)
	pay = get("payments")
	b = body(pay, "Payments")
	b["teamKey"] = "checkout"
	delete(b, "key")
	expect(t, x.send("engineer", "PUT", "/api/services/payments", b), 403)
	// Admin passes; comms and viewer lack the permission; archive is admin only.
	expect(t, x.send("admin", "POST", "/api/services", serviceBodyFor("new-thing", "checkout")), 201)
	expect(t, x.send("comms", "POST", "/api/services", serviceBodyFor("other-thing", "checkout")), 403)
	expect(t, x.send("lead", "DELETE", "/api/services/new-thing", nil), 403)
}

func TestWouldCycle(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	orders := asMap(t, x.get("admin", "/api/services/orders-db"))
	b := serviceBodyFor("x", "checkout", depBody{"orders", "sync", true})
	delete(b, "key")
	b["version"] = orders["version"]
	// orders-db depending on orders: orders depends on orders-db.
	w := x.send("admin", "PUT", "/api/services/orders-db", b)
	expect(t, w, 422)
	m := asMap(t, w)
	if m["code"] != "wouldCycle" || m["fields"].(map[string]any)["dependsOn"] == nil {
		t.Fatalf("%s", w.Body.String())
	}
	// Two hops: checkout depends on orders depends on orders-db.
	b["dependsOn"] = []any{map[string]any{"key": "checkout", "mode": "sync", "critical": false}}
	expect(t, x.send("admin", "PUT", "/api/services/orders-db", b), 422)
	// Itself, an unknown key and a duplicate are field problems on their row.
	b["dependsOn"] = []any{map[string]any{"key": "orders-db", "mode": "sync"}, map[string]any{"key": "nope", "mode": "sync"}, map[string]any{"key": "event-bus", "mode": "x"}}
	w = x.send("admin", "PUT", "/api/services/orders-db", b)
	expect(t, w, 422)
	f := asMap(t, w)["fields"].(map[string]any)
	if f["dependsOn.0.key"] == nil || f["dependsOn.1.key"] == nil || f["dependsOn.2.mode"] == nil {
		t.Fatalf("%v", f)
	}
	// A harmless edge is fine, and nothing was written by the refusals.
	b["dependsOn"] = []any{map[string]any{"key": "event-bus", "mode": "async", "critical": false}}
	expect(t, x.send("admin", "PUT", "/api/services/orders-db", b), 200)
	if bad, _ := wouldCycle(x.store.db, 1, 1); !bad {
		t.Fatal("a service depending on itself is a loop")
	}
}

func TestServiceConflict409(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	d := asMap(t, x.get("admin", "/api/services/search"))
	edit := func(name string) map[string]any {
		b := serviceBodyFor("search", "storefront")
		delete(b, "key")
		b["name"], b["version"], b["dependsOn"] = name, d["version"], []any{}
		return b
	}
	expect(t, x.send("admin", "PUT", "/api/services/search", edit("Search one")), 200)
	w := x.send("admin", "PUT", "/api/services/search", edit("Search two"))
	expect(t, w, 409)
	m := asMap(t, w)
	cur, _ := m["current"].(map[string]any)
	if m["code"] != "conflict" || cur["name"] != "Search one" || cur["version"].(float64) != d["version"].(float64)+1 {
		t.Fatalf("%s", w.Body.String())
	}
	// The audit trail names the change.
	trail := asMap(t, x.get("admin", "/api/services/search"))["trail"].([]any)
	if len(trail) != 1 || !strings.Contains(trail[0].(map[string]any)["detail"].(map[string]any)["changes"].([]any)[0].(map[string]any)["field"].(string), "name") {
		t.Fatalf("%v", trail)
	}
}

func TestServiceImpactHops(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	w := x.get("viewer", "/api/services/orders-db/impact")
	expect(t, w, 200)
	hops, critical, order := map[string]float64{}, map[string]bool{}, []bool{}
	for _, it := range asMap(t, w)["items"].([]any) {
		m := it.(map[string]any)
		hops[m["key"].(string)] = m["hops"].(float64)
		critical[m["key"].(string)] = m["critical"].(bool)
		order = append(order, m["critical"].(bool))
	}
	// A chain of critical dependencies: orders, invoicing, then checkout, then the gateway. Shipping reaches it through a
	// critical dependency, but its own on orders is not one; the batch job depends on the database directly, not critically.
	for key, want := range map[string]bool{"orders": true, "invoicing": true, "checkout": true, "api-gateway": true, "shipping": false, "legacy-batch": false} {
		if got, listed := critical[key]; !listed || got != want {
			t.Errorf("%s: critical %v (listed %v), want %v", key, got, listed, want)
		}
	}
	for i := 1; i < len(order); i++ {
		if order[i] && !order[i-1] {
			t.Error("a critical dependent stands after one that is not")
		}
	}
	if hops["orders"] != 1 || hops["checkout"] != 2 || hops["api-gateway"] != 3 {
		t.Fatalf("hops %v", hops)
	}
	if _, self := hops["orders-db"]; self {
		t.Fatal("a service is not its own dependent")
	}
	// Dependencies: one level by default, deeper on request, up and down.
	w = x.get("viewer", "/api/services/checkout/dependencies")
	expect(t, w, 200)
	kids := asMap(t, w)["children"].([]any)
	if len(kids) != 2 || kids[0].(map[string]any)["hasMore"] != true || len(kids[0].(map[string]any)["children"].([]any)) != 0 {
		t.Fatalf("%s", w.Body.String())
	}
	w = x.get("viewer", "/api/services/checkout/dependencies?depth=2")
	if deeper := asMap(t, w)["children"].([]any); len(deeper[0].(map[string]any)["children"].([]any)) == 0 && len(deeper[1].(map[string]any)["children"].([]any)) == 0 {
		t.Fatalf("depth 2 shows no grandchildren: %s", w.Body.String())
	}
	up := asMap(t, x.get("viewer", "/api/services/orders/dependencies?direction=up"))["children"].([]any)
	if len(up) < 2 {
		t.Fatalf("dependents of orders: %v", up)
	}
	expect(t, x.get("viewer", "/api/services/orders/dependencies?direction=sideways"), 422)
	expect(t, x.get("viewer", "/api/services/orders/dependencies?depth=9"), 422)
	expect(t, x.get("viewer", "/api/services/nope/impact"), 404)
}

func TestServicesExportGuardsFormulas(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	b := serviceBodyFor("formula-svc", "platform")
	b["name"] = "=SUM(A1:A9)"
	expect(t, x.send("admin", "POST", "/api/services", b), 201)
	read := func(path string) [][]string {
		w := x.get("viewer", path)
		expect(t, w, 200)
		if ct := w.Header().Get("Content-Type"); !strings.HasPrefix(ct, "text/csv") || !strings.Contains(w.Header().Get("Content-Disposition"), "pulse-services-2026-12-13.csv") {
			t.Fatalf("headers %v", w.Header())
		}
		body := w.Body.String()
		if !strings.HasPrefix(body, "\xEF\xBB\xBF") {
			t.Fatal("no byte order mark")
		}
		recs, err := csv.NewReader(strings.NewReader(strings.TrimPrefix(body, "\xEF\xBB\xBF"))).ReadAll()
		if err != nil {
			t.Fatal(err)
		}
		return recs
	}
	all := read("/api/services/export.csv")
	total := int(asMap(t, x.get("viewer", "/api/services?pageSize=1"))["total"].(float64))
	if len(all) != total+1 || total != 16 {
		t.Fatalf("%d lines for %d services", len(all), total)
	}
	guarded := false
	for _, rec := range all[1:] {
		if rec[1] == "'=SUM(A1:A9)" {
			guarded = true
		}
		for _, cell := range rec {
			if cell != "" && strings.ContainsRune("=+-@", rune(cell[0])) {
				t.Errorf("unguarded cell %q", cell)
			}
		}
	}
	if !guarded {
		t.Fatal("the formula name is not guarded")
	}
	rule := ruleJSON("all", condJSON("team", "is", "payments"))
	filtered := read("/api/services/export.csv?rule=" + urlEscape(rule))
	if len(filtered) != 3+1 {
		t.Fatalf("%d lines for the payments filter", len(filtered))
	}
	nb := x.do(req{as: "viewer", method: "GET", path: "/api/services/export.csv", lang: "nb"})
	if !strings.Contains(nb.Body.String(), "Nøkkel") {
		t.Fatal("header not in Norwegian")
	}
	var audited int
	_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM klar_audit WHERE action='export.csv'`).Scan(&audited)
	if audited != 3 {
		t.Fatalf("%d export audit rows", audited)
	}
}

func TestServiceWrites(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	// Validation names its fields.
	bad := map[string]any{"key": "A", "name": "", "kind": "robot", "tier": 7, "teamKey": "nope", "runbookUrl": "javascript:alert(1)", "tags": []string{"Bad Tag"}, "dependsOn": []any{}}
	w := x.send("admin", "POST", "/api/services", bad)
	expect(t, w, 422)
	f := asMap(t, w)["fields"].(map[string]any)
	for _, k := range []string{"key", "name", "kind", "tier", "teamKey", "runbookUrl", "tags.0"} {
		if f[k] == nil {
			t.Errorf("no problem on %s: %v", k, f)
		}
	}
	expect(t, x.send("admin", "POST", "/api/services", serviceBodyFor("payments", "payments")), 422)
	expect(t, x.send("admin", "POST", "/api/services", `{"key":"zzz","surprise":1}`), 400)
	// Create with a dependency, then read it back.
	w = x.send("admin", "POST", "/api/services", serviceBodyFor("ledger-view", "payments", depBody{"payments", "sync", true}))
	expect(t, w, 201)
	if d := asMap(t, w); d["version"].(float64) != 1 || len(d["dependsOn"].([]any)) != 1 || d["status"] != "operational" {
		t.Fatalf("%s", w.Body.String())
	}
	if n := x.services("/api/services?q=ledger-view").Total; n != 1 {
		t.Fatalf("%d", n)
	}
	// The same Idempotency-Key replays; a key change is refused.
	r := req{as: "admin", method: "POST", path: "/api/services", body: serviceBodyFor("replayed", "platform"), key: "same"}
	expect(t, x.do(r), 201)
	again := x.do(r)
	expect(t, again, 201)
	if again.Header().Get("Idempotent-Replay") != "true" || x.count("services") != 17 {
		t.Fatal("not replayed")
	}
	// Archive: gone from the list, still readable, 409 the second time.
	expect(t, x.send("admin", "DELETE", "/api/services/replayed", nil), 204)
	if x.services("/api/services?q=replayed").Total != 0 {
		t.Fatal("archived service in the list")
	}
	d := asMap(t, x.get("viewer", "/api/services/replayed"))
	if d["archivedAt"] == nil {
		t.Fatal("no archivedAt")
	}
	expect(t, x.send("admin", "DELETE", "/api/services/replayed", nil), 409)
	b := serviceBodyFor("replayed", "platform")
	delete(b, "key")
	b["version"] = d["version"]
	expect(t, x.send("admin", "PUT", "/api/services/replayed", b), 409)
	// An open incident blocks the archive.
	if _, err := x.store.db.Exec(`INSERT INTO incidents(number,title,severity,status,service_id,source,opened_at) VALUES(4000,'Archive blocker','sev3','acknowledged',(SELECT id FROM services WHERE key='search'),'manual','2026-12-13T11:00:00Z')`); err != nil {
		t.Fatal(err)
	}
	w = x.send("admin", "DELETE", "/api/services/search", nil)
	expect(t, w, 409)
	if asMap(t, w)["code"] != "hasOpenIncident" {
		t.Fatal(w.Body.String())
	}
	if _, err := x.store.db.Exec(`UPDATE incidents SET status='resolved' WHERE number=4000`); err != nil {
		t.Fatal(err)
	}
	expect(t, x.send("admin", "DELETE", "/api/services/search", nil), 204)
}
