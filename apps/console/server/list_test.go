package main

import (
	"fmt"
	"net/url"
	"strings"
	"testing"
)

func fields(t testing.TB, r *result) map[string]any {
	f, _ := r.obj(t)["fields"].(map[string]any)
	return f
}

func TestListInjectionAndUnknownSort(t *testing.T) {
	ts := newTestServer(t)
	c := ts.as("astrid@fjordbase.example")
	before := ts.snapshot()
	bad := map[string]string{
		"sort=nope": "sort",
		"sort=" + url.QueryEscape("id;DROP TABLE users"): "sort",
		"dir=sideways": "dir",
		"status=" + url.QueryEscape("a' OR '1'='1"): "status",
		"plan=nope":                              "plan",
		"country=XX":                             "country",
		"tag=" + url.QueryEscape("a' OR 1=1 --"): "tag",
		"page=0":                                 "page",
		"page=abc":                               "page",
		"pageSize=-3":                            "pageSize",
		"from=2026-13-40":                        "from",
		"to=yesterday":                           "to",
		"mrrMin=lots":                            "mrrMin",
		"region=moon":                            "region",
	}
	for q, field := range bad {
		r := c.get("/api/tenants?" + q)
		if r.code != 422 || fields(t, r)[field] == nil {
			t.Errorf("%s: %d %s", q, r.code, r.body)
		}
	}
	total := func(q string) float64 { return c.get("/api/tenants?" + q).obj(t)["total"].(float64) }
	if total("") != 80 {
		t.Errorf("the whole list has %v tenants", total(""))
	}
	for _, q := range []string{"q=" + url.QueryEscape("%' OR 1=1 --"), "q=%25", "q=_", "industry=" + url.QueryEscape("x' OR '1'='1")} {
		if n := total(q); n != 0 {
			t.Errorf("%s matched %v tenants", q, n)
		}
	}
	if n := total("q=" + url.QueryEscape("O'Neill")); n != 1 {
		t.Errorf("an apostrophe in q found %v", n)
	}
	if n := total("q=" + url.QueryEscape("=SUM")); n != 1 {
		t.Errorf("q=SUM found %v", n)
	}
	if n := total("q=" + url.QueryEscape("blåbær")); n != 1 {
		t.Errorf("q with a Norwegian letter found %v", n)
	}
	sameSnapshot(t, before, ts.snapshot(), "list requests")
	if ts.count("tenants") != 80 || ts.count("users") != 512 {
		t.Error("a table lost rows")
	}
	m := ts.as("kari@nordlys.example")
	path := fmt.Sprintf("/api/tenants/%d/members", ts.tenantID("nordlys"))
	for _, q := range []string{"sort=x", "role=a", "status=gone", "mfa=maybe", "dir=up"} {
		if r := m.get(path + "?" + q); r.code != 422 {
			t.Errorf("members %s: %d", q, r.code)
		}
	}
	if r := c.get("/api/plans?sort=nope"); r.code != 422 {
		t.Errorf("plans sort: %d", r.code)
	}
}

func TestTenantsListPaging(t *testing.T) {
	ts := newTestServer(t)
	c := ts.as("sindre@fjordbase.example")
	trials := ts.one(`SELECT COUNT(*) FROM tenants WHERE status='trial'`)
	if trials < 5 {
		t.Fatalf("only %d trial tenants", trials)
	}
	r2 := c.get("/api/tenants?status=trial&sort=mrr&dir=desc&page=2&pageSize=2")
	body := r2.obj(t)
	if r2.code != 200 || body["page"] != float64(2) || body["pageSize"] != float64(2) || body["total"] != float64(trials) {
		t.Fatalf("%d %s", r2.code, r2.body)
	}
	p1 := c.get("/api/tenants?status=trial&sort=mrr&dir=desc&page=1&pageSize=2").items(t)
	p2 := r2.items(t)
	if len(p1) != 2 || len(p2) != 2 {
		t.Fatalf("pages of %d and %d", len(p1), len(p2))
	}
	seen := map[float64]bool{}
	for _, it := range append(p1, p2...) {
		if it["status"] != "trial" {
			t.Errorf("a %v tenant in a trial filter", it["status"])
		}
		if seen[it["id"].(float64)] {
			t.Errorf("tenant %v on two pages", it["id"])
		}
		seen[it["id"].(float64)] = true
	}
	last := 1e18
	for _, it := range append(p1, p2...) {
		if m := it["mrrNokMinor"].(float64); m > last {
			t.Errorf("mrr not descending: %v after %v", m, last)
		} else {
			last = m
		}
	}
	// A sort by a paid column: the best tenant first, ties by id.
	top := c.get("/api/tenants?sort=mrr&dir=desc&pageSize=3").items(t)
	if top[0]["mrrNokMinor"].(float64) < top[1]["mrrNokMinor"].(float64) || top[0]["status"] != "active" {
		t.Errorf("top by mrr: %v", top)
	}
	if byPlan := c.get("/api/tenants?sort=plan&dir=desc&pageSize=3").items(t); byPlan[0]["planKey"] != "enterprise" {
		t.Errorf("sort=plan desc starts with %v", byPlan[0]["planKey"])
	}
	if n := c.get("/api/tenants?plan=scale,enterprise&country=NO").obj(t)["total"].(float64); n < 2 {
		t.Errorf("plan and country filters: %v", n)
	}
	if n := c.get("/api/tenants?mrrMin=1&mrrMax=100000000").obj(t)["total"].(float64); n < 5 {
		t.Errorf("mrr filters: %v", n)
	}
	if n := c.get("/api/tenants?from=2026-01-01&to=2026-12-31").obj(t)["total"].(float64); n < 5 || n > 80 {
		t.Errorf("date filters: %v", n)
	}
	if n := c.get("/api/tenants?tag=partner").obj(t)["total"].(float64); n < 1 {
		t.Errorf("tag filter: %v", n)
	}
	if r := c.get("/api/tenants?pageSize=500"); r.code != 422 || r.obj(t)["fields"].(map[string]any)["pageSize"] == nil {
		t.Errorf("pageSize is not refused: %d %s", r.code, r.body)
	}
	empty := c.get("/api/tenants?page=99").obj(t)
	if len(empty["items"].([]any)) != 0 || empty["total"] != float64(80) {
		t.Errorf("a page past the end: %v", empty)
	}
	it := c.get("/api/tenants?q=nordlys").items(t)[0]
	if it["slug"] != "nordlys" || it["tags"].([]any)[0] != "partner" || it["createdAt"] == nil {
		t.Errorf("a tenant row: %v", it)
	}
}

func TestKariTenantScope(t *testing.T) {
	ts := newTestServer(t)
	kari := ts.as("kari@nordlys.example")
	own := ts.tenantID("nordlys")
	if r := kari.get("/api/tenants/2"); r.code != 404 || r.obj(t)["code"] != "notFound" {
		t.Errorf("another tenant: %d %s", r.code, r.body)
	}
	r := kari.get(fmt.Sprintf("/api/tenants/%d", own))
	body := r.obj(t)
	if r.code != 200 || body["slug"] != "nordlys" || body["version"] != float64(1) || len(body["permissions"].([]any)) != 31 {
		t.Fatalf("own tenant: %d %s", r.code, r.body)
	}
	counts := body["counts"].(map[string]any)
	if counts["members"] != float64(86) || counts["pendingInvitations"] != float64(9) || counts["activeMembers"].(float64) >= 86 {
		t.Errorf("counts: %v", counts)
	}
	if body["supportAccessUntilAt"] == nil || body["trialEndsAt"] != nil || body["deleteAfter"] != nil {
		t.Errorf("moments: %v %v", body["supportAccessUntilAt"], body["trialEndsAt"])
	}
	if r := kari.get("/api/tenants"); r.code != 403 {
		t.Errorf("platform list as a member: %d", r.code)
	}
	list := kari.get(fmt.Sprintf("/api/tenants/%d/members?pageSize=100", own))
	if list.code != 200 || list.obj(t)["total"] != float64(86) {
		t.Fatalf("members: %d %s", list.code, list.body)
	}
	for _, m := range list.items(t) {
		if m["roleName"] == "" || m["email"] == "" {
			t.Errorf("a member row: %v", m)
		}
	}
	if inactive := kari.get(fmt.Sprintf("/api/tenants/%d/members?status=inactive", own)).obj(t)["total"].(float64); inactive < 1 {
		t.Errorf("inactive filter: %v", inactive)
	}
	ola := kari.get(fmt.Sprintf("/api/tenants/%d/members?q=ola.hansen&role=%d", own, ts.one(`SELECT id FROM roles WHERE tenant_id=? AND key='integrations'`, own)))
	if ola.code != 200 {
		t.Fatalf("%d %s", ola.code, ola.body)
	}
	id := ts.one(`SELECT id FROM users WHERE email='ola@nordlys.example'`)
	detail := kari.get(fmt.Sprintf("/api/tenants/%d/members/%d", own, id))
	d := detail.obj(t)
	if detail.code != 200 || d["member"].(map[string]any)["roleName"] != "Integrations" || len(d["sessions"].([]any)) < 3 {
		t.Fatalf("member detail: %d %s", detail.code, detail.body)
	}
	if _, ok := d["trail"].([]any); !ok {
		t.Error("the member has no trail")
	}
	if r := kari.get(fmt.Sprintf("/api/tenants/%d/members/1", own)); r.code != 404 {
		t.Errorf("a staff user as a member: %d", r.code)
	}
	if r := kari.get(fmt.Sprintf("/api/tenants/%d/members/x", own)); r.code != 404 {
		t.Errorf("a malformed id: %d", r.code)
	}
	emma := ts.as("emma@nordlys.example")
	if r := emma.get(fmt.Sprintf("/api/tenants/%d/members", own)); r.code != 200 {
		t.Errorf("Emma may read members: %d", r.code)
	}
	staff := ts.as("sindre@fjordbase.example").get(fmt.Sprintf("/api/tenants/%d", own))
	if staff.code != 200 || len(staff.obj(t)["permissions"].([]any)) != 9 {
		t.Errorf("a viewer on a tenant: %d %s", staff.code, staff.body)
	}
}

func TestPlansAndPermissions(t *testing.T) {
	ts := newTestServer(t)
	c := ts.as("emma@nordlys.example")
	plans := c.get("/api/plans").items(t)
	if len(plans) != 5 || plans[0]["key"] != "free" || plans[4]["key"] != "enterprise" {
		t.Fatalf("plans: %v", plans)
	}
	starter := plans[1]
	prices := starter["prices"].([]any)
	if len(prices) != 6 || len(starter["limits"].([]any)) != 3 {
		t.Fatalf("starter: %v", starter)
	}
	for _, p := range prices {
		if p.(map[string]any)["version"] != float64(2) {
			t.Errorf("Starter's current price is not version 2: %v", p)
		}
	}
	free := plans[0]["limits"].([]any)[0].(map[string]any)
	if free["metric"] != "api_calls" || free["hardCap"] != true {
		t.Errorf("free limits: %v", free)
	}
	one := c.get(fmt.Sprintf("/api/plans/%v", starter["id"]))
	if one.code != 200 || one.obj(t)["key"] != "starter" {
		t.Errorf("plan: %d", one.code)
	}
	if r := c.get("/api/plans/99"); r.code != 404 {
		t.Errorf("a missing plan: %d", r.code)
	}
	if r := ts.anon().get("/api/plans"); r.code != 401 {
		t.Errorf("signed out: %d", r.code)
	}
	cat := c.get("/api/permissions").obj(t)
	groups := cat["groups"].([]any)
	total := 0
	for _, g := range groups {
		total += len(g.(map[string]any)["permissions"].([]any))
	}
	roles := cat["roles"].([]any)
	if total != 31 || len(roles) != 5 || len(roles[0].(map[string]any)["permissions"].([]any)) != 31 || roles[4].(map[string]any)["key"] != "member" {
		t.Errorf("catalogue: %d permissions, %d roles", total, len(roles))
	}
}

// momentKeys walks a decoded JSON value and reports every field named `at` or ending in
// `At` whose value is neither a number nor null.
func momentKeys(path string, v any, bad *[]string) {
	switch x := v.(type) {
	case map[string]any:
		for k, val := range x {
			if k == "at" || strings.HasSuffix(k, "At") {
				if _, isNum := val.(float64); !isNum && val != nil {
					*bad = append(*bad, path+"."+k)
				}
			}
			momentKeys(path+"."+k, val, bad)
		}
	case []any:
		for _, e := range x {
			momentKeys(path+"[]", e, bad)
		}
	}
}

func TestMomentsAreMillis(t *testing.T) {
	ts := newTestServer(t)
	own := ts.tenantID("nordlys")
	staff, kari := ts.as("astrid@fjordbase.example"), ts.as("kari@nordlys.example")
	member := ts.one(`SELECT id FROM users WHERE email='ola@nordlys.example'`)
	var bad []string
	for _, path := range []string{"/api/session", "/api/tenants", fmt.Sprintf("/api/tenants/%d", own), fmt.Sprintf("/api/tenants/%d/members", own),
		fmt.Sprintf("/api/tenants/%d/members/%d", own, member), "/api/plans", "/api/permissions"} {
		r := kari.get(path)
		if strings.HasPrefix(path, "/api/tenants") && path == "/api/tenants" {
			r = staff.get(path)
		}
		if r.code != 200 {
			t.Fatalf("%s: %d", path, r.code)
		}
		momentKeys(path, r.obj(t), &bad)
	}
	if len(bad) > 0 {
		t.Errorf("moments that are not milliseconds: %v", bad)
	}
}
