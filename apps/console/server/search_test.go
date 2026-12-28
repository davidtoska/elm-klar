package main

import (
	"net/url"
	"slices"
	"strings"
	"testing"
)

func (ts *testServer) searchItems(t *testing.T, c *client, q string) []map[string]any {
	t.Helper()
	r := c.get("/api/search?q=" + url.QueryEscape(q))
	if r.code != 200 {
		t.Fatalf("search %q: %d %s", q, r.code, r.body)
	}
	return r.items(t)
}

func TestNotificationsOwnRows(t *testing.T) {
	ts := newTestServer(t)
	k, o, in := ts.as(kari), ts.as(ola), ts.as(ingrid)
	if n := ts.count("klar_notifications"); n != 12*len(demoAccounts) {
		t.Errorf("%d seeded notifications", n)
	}
	list := k.get("/api/notifications").obj(t)
	if got := len(list["items"].([]any)); got != 12 {
		t.Errorf("Kari has %d notifications", got)
	}
	if list["unread"].(float64) != 4 {
		t.Errorf("Kari has %v unread", list["unread"])
	}
	if !strings.Contains(string(k.get("/api/notifications").body), "impersonationStarted") {
		t.Error("Kari has no support-access notification")
	}
	// another person's id changes nothing
	someone := ts.one(`SELECT id FROM klar_notifications WHERE user_id=? AND read_at IS NULL LIMIT 1`, ts.userID(ola))
	for _, mark := range []string{"read", "dismiss"} {
		r := k.send("POST", "/api/notifications/"+mark, map[string]any{"ids": []int64{someone}})
		if r.code != 200 || len(r.items(t)) != 12 || r.obj(t)["unread"].(float64) != 4 {
			t.Errorf("%s of Ola's row as Kari: %d %s", mark, r.code, r.body)
		}
	}
	if o.get("/api/notifications").obj(t)["unread"].(float64) != 4 {
		t.Error("Ola's unread count changed")
	}
	// own ids: one, then every one on the screen. The answer is the inbox, and none of it is audited.
	audited := ts.count("klar_audit")
	mine := ts.one(`SELECT id FROM klar_notifications WHERE user_id=? AND read_at IS NULL LIMIT 1`, ts.userID(kari))
	if r := k.send("POST", "/api/notifications/read", map[string]any{"ids": []int64{mine}}); r.obj(t)["unread"].(float64) != 3 {
		t.Errorf("one read: %s", r.body)
	}
	shown := []int64{}
	for i, it := range k.get("/api/notifications").items(t) {
		shown = append(shown, int64(it["id"].(float64)))
		if i > 0 && shown[i] >= shown[i-1] {
			t.Errorf("row %d is not older than the one above it: %v", i, shown)
		}
	}
	if r := k.send("POST", "/api/notifications/read", map[string]any{"ids": shown}); r.obj(t)["unread"].(float64) != 0 || len(r.items(t)) != 12 {
		t.Errorf("read all: %s", r.body)
	}
	if r := k.send("POST", "/api/notifications/read", map[string]any{"all": true}); r.code != 400 {
		t.Errorf("the client names the rows it shows: %d", r.code)
	}
	if r := k.send("POST", "/api/notifications/dismiss", map[string]any{"ids": []int64{mine}}); r.code != 200 || len(r.items(t)) != 11 {
		t.Errorf("dismissed: %d %s", r.code, r.body)
	}
	if n := ts.count("klar_audit"); n != audited {
		t.Errorf("%d audit rows of a person's own bookkeeping", n-audited)
	}
	if r := ts.anon().get("/api/notifications"); r.code != 401 {
		t.Errorf("signed out: %d", r.code)
	}
	// starting an impersonation tells the Owners of the tenant
	before := k.get("/api/notifications").obj(t)["unread"].(float64)
	if r := ts.startAs(in, ola, nil); r.code != 201 {
		t.Fatalf("start: %d %s", r.code, r.body)
	}
	after := k.get("/api/notifications").obj(t)
	if after["unread"].(float64) != before+1 {
		t.Errorf("Kari's unread went %v to %v", before, after["unread"])
	}
	first := after["items"].([]any)[0].(map[string]any)
	if first["kind"] != "impersonationStarted" || first["params"].(map[string]any)["staff"] != "Ingrid Solberg" || first["params"].(map[string]any)["tenantId"] != float64(ts.tenantID("nordlys")) {
		t.Errorf("newest notification: %v", first)
	}
	if o.get("/api/notifications").obj(t)["unread"].(float64) != 4 {
		t.Error("Ola, not an Owner, was notified")
	}
}

func TestSearchRespectsScope(t *testing.T) {
	ts := newTestServer(t)
	a, k := ts.as(astrid), ts.as(kari)
	if n := len(ts.searchItems(t, a, "nord")); n < 1 {
		t.Errorf("staff found %d for nord", n)
	}
	if n := len(ts.searchItems(t, a, "kari")); n < 1 {
		t.Errorf("staff found %d for kari", n)
	}
	if n := len(ts.searchItems(t, a, "n")); n != 0 {
		t.Errorf("one character found %d", n)
	}
	// a member never sees another organisation or its people
	for _, q := range []string{"vestkyst", "Vestkyst Logistikk", "ve", "no", "a"} {
		for _, h := range ts.searchItems(t, k, q) {
			if int64(h["tenantId"].(float64)) != ts.tenantID("nordlys") {
				t.Errorf("Kari searching %q got %v", q, h)
			}
		}
	}
	if n := len(ts.searchItems(t, k, "vestkyst")); n != 0 {
		t.Errorf("Kari found %d for vestkyst", n)
	}
	if n := len(ts.searchItems(t, k, "nordlys")); n == 0 {
		t.Error("Kari does not find her own organisation")
	}
	// a role without member.read finds no people
	for _, h := range ts.searchItems(t, ts.as("sindre@fjordbase.example"), "kari") {
		if h["kind"] == "tenant" {
			t.Errorf("a tenant for kari: %v", h)
		}
	}
	// the LIKE characters are text
	if n := len(ts.searchItems(t, a, "%%")); n != 0 {
		t.Errorf("%%%% found %d", n)
	}
	if n := len(ts.searchItems(t, a, "no")); n > 2*searchPerKind {
		t.Errorf("more than %d hits: %d", 2*searchPerKind, n)
	}
}

// console-g1-5: the answer says of which kinds there are more hits than it holds.
func TestSearchSaysWhenThereAreMore(t *testing.T) {
	ts := newTestServer(t)
	k := ts.as(kari)
	more := func(q string) (int, []any) {
		t.Helper()
		o := k.get("/api/search?q=" + url.QueryEscape(q)).obj(t)
		return len(o["items"].([]any)), o["more"].([]any)
	}
	nordlys := ts.tenantID("nordlys")
	rename := func(n int) {
		t.Helper()
		if _, err := ts.store.db.Exec(`UPDATE users SET name=CASE WHEN id IN (SELECT id FROM users WHERE tenant_id=? AND kind='member' ORDER BY id LIMIT ?) THEN 'Zz '||id ELSE 'Qq '||id END WHERE tenant_id=?`, nordlys, n, nordlys); err != nil {
			t.Fatal(err)
		}
	}
	rename(searchPerKind)
	if n, m := more("zz"); n != searchPerKind || len(m) != 0 {
		t.Errorf("as many as it holds: %d %v", n, m)
	}
	rename(searchPerKind + 1)
	if n, m := more("zz"); n != searchPerKind || len(m) != 1 || m[0] != "member" {
		t.Errorf("one more: %d %v", n, m)
	}
	if n, m := more("z"); n != 0 || len(m) != 0 {
		t.Errorf("too short: %d %v", n, m)
	}
	var keys int
	if err := ts.store.db.QueryRow(`SELECT COUNT(*) FROM api_keys WHERE tenant_id=? AND prefix LIKE 'ck\_live\_%' ESCAPE '\'`, nordlys).Scan(&keys); err != nil || keys <= 3 {
		t.Fatalf("Nordlys has more than three live keys in the seed: %d %v", keys, err)
	}
	if n, m := more("ck_live_"); n != 3 || len(m) != 1 || m[0] != "apiKey" {
		t.Errorf("keys: %d %v of %d", n, m, keys)
	}
}

// console-f3-5: a last name, or a later word in the name of an organisation, is found; names that start with the text come first.
func TestSearchFindsAWordInsideTheName(t *testing.T) {
	ts := newTestServer(t)
	a, k := ts.as(astrid), ts.as(kari)
	labels := func(c *client, q, kind string) []string {
		out := []string{}
		for _, h := range ts.searchItems(t, c, q) {
			if h["kind"] == kind {
				out = append(out, h["label"].(string))
			}
		}
		return out
	}
	nordlys := ts.tenantID("nordlys")
	if _, err := ts.store.db.Exec(`UPDATE users SET name='Hansen Berg' WHERE id=(SELECT id FROM users WHERE tenant_id=? AND name NOT LIKE '%Hansen%' AND email NOT IN (?,?) ORDER BY id LIMIT 1)`, nordlys, kari, ola); err != nil {
		t.Fatal(err)
	}
	got := labels(k, "hansen", "member")
	if len(got) < 2 || got[0] != "Hansen Berg" || !slices.Contains(got, "Ola Hansen") {
		t.Errorf("Kari searching hansen: %v", got)
	}
	if got := labels(k, "ansen", "member"); len(got) != 0 {
		t.Errorf("the middle of a word matched: %v", got)
	}
	if _, err := ts.store.db.Exec(`UPDATE tenants SET name='Nordlys Østre Energi AS' WHERE id=?`, nordlys); err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{"energi", "østre", "Østre en"} {
		if got := labels(a, q, "tenant"); !slices.Contains(got, "Nordlys Østre Energi AS") {
			t.Errorf("staff searching %q: %v", q, got)
		}
	}
	for _, h := range ts.searchItems(t, k, "logistikk") {
		t.Errorf("Kari finds another organisation by a later word: %v", h)
	}
}

func TestSearchExactIdentifiers(t *testing.T) {
	ts := newTestServer(t)
	a, k := ts.as(astrid), ts.as(kari)
	nordlys := ts.tenantID("nordlys")
	var org string
	if err := ts.store.db.QueryRow(`SELECT org_number FROM tenants WHERE id=?`, nordlys).Scan(&org); err != nil || org == "" {
		t.Fatalf("org number: %q %v", org, err)
	}
	first := func(c *client, q string) map[string]any {
		items := ts.searchItems(t, c, q)
		if len(items) == 0 {
			t.Fatalf("%q: nothing", q)
		}
		return items[0]
	}
	for _, q := range []string{"nordlys", org, org[:3] + " " + org[3:6] + " " + org[6:]} {
		h := first(a, q)
		if h["exact"] != true || h["kind"] != "tenant" || int64(h["id"].(float64)) != nordlys {
			t.Errorf("%q: %v", q, h)
		}
	}
	h := first(a, "ola@nordlys.example")
	if h["exact"] != true || h["kind"] != "member" || int64(h["id"].(float64)) != ts.userID(ola) {
		t.Errorf("email: %v", h)
	}
	// Kari resolves her own people, not another organisation's number or slug
	if h := first(k, "ola@nordlys.example"); h["exact"] != true {
		t.Errorf("Kari's email: %v", h)
	}
	var other string
	if err := ts.store.db.QueryRow(`SELECT org_number FROM tenants WHERE slug='vestkyst'`).Scan(&other); err != nil {
		t.Fatal(err)
	}
	if n := len(ts.searchItems(t, k, other)); n != 0 {
		t.Errorf("Kari resolved another organisation number: %d", n)
	}
	vestkyst := ts.one(`SELECT id FROM users WHERE tenant_id=? AND kind='member' LIMIT 1`, ts.tenantID("vestkyst"))
	var email string
	if err := ts.store.db.QueryRow(`SELECT email FROM users WHERE id=?`, vestkyst).Scan(&email); err != nil {
		t.Fatal(err)
	}
	if n := len(ts.searchItems(t, k, email)); n != 0 {
		t.Errorf("Kari resolved another organisation's email: %d", n)
	}
}
