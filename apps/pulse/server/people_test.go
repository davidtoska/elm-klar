package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestNorwegianMessages(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	message := func(w interface{ Bytes() []byte }) string {
		var p Problem
		_ = json.Unmarshal(w.Bytes(), &p)
		return p.Message
	}
	pairs := []struct{ en, nb string }{}
	for _, lang := range []string{"", "nb"} {
		var got [4]string
		w := x.do(req{method: "GET", path: "/api/session", lang: lang})
		got[0] = message(w.Body)
		w = x.do(req{as: "viewer", method: "GET", path: "/api/audit", lang: lang})
		got[1] = message(w.Body)
		w = x.do(req{method: "POST", path: "/api/session", body: map[string]string{"email": "", "password": ""}, key: "-", lang: lang})
		got[2] = message(w.Body)
		w = x.do(req{as: "engineer", method: "PUT", path: "/api/preferences", body: map[string]string{"locale": "x", "mode": "x", "density": "x"}, lang: lang})
		got[3] = message(w.Body)
		for i, g := range got {
			if lang == "" {
				pairs = append(pairs, struct{ en, nb string }{en: g})
			} else {
				pairs[i].nb = g
			}
		}
	}
	for i, p := range pairs {
		if p.en == "" || p.nb == "" || p.en == p.nb {
			t.Errorf("message %d: %q and %q", i, p.en, p.nb)
		}
	}
	w := x.do(req{method: "POST", path: "/api/session", body: map[string]string{"email": "", "password": ""}, key: "-", lang: "nb"})
	if f := asMap(t, w)["fields"].(map[string]any)["email"]; f != "Skriv inn en e-postadresse." {
		t.Errorf("field message %v", f)
	}
}

// The language a person chose in the app wins over the browser's, in messages and in files the browser fetches itself.
func TestChosenLanguageWins(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	get := func(path, header string) *httptest.ResponseRecorder {
		r := httptest.NewRequest("GET", path, nil)
		r.Header.Set("Accept-Language", header)
		r.AddCookie(&http.Cookie{Name: sessionCookie, Value: x.login("engineer")})
		w := httptest.NewRecorder()
		x.s.ServeHTTP(w, r)
		return w
	}
	for _, c := range []struct{ chosen, browser, column string }{{"nb", "en-US,en;q=0.9", "Nøkkel"}, {"en", "nb-NO,nb;q=0.9", "Key"}} {
		expect(t, x.send("engineer", "PUT", "/api/preferences", map[string]string{"locale": c.chosen, "mode": "light", "density": "normal"}), 200)
		w := get("/api/services/export.csv", c.browser)
		if line, _, _ := strings.Cut(w.Body.String(), "\n"); !strings.Contains(line, c.column) || w.Header().Get("Content-Language") != c.chosen {
			t.Errorf("chosen %s, browser %s: %q (%s)", c.chosen, c.browser, line, w.Header().Get("Content-Language"))
		}
	}
}

func TestSavedViewsPerUser(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	mine := []any{map[string]any{"v": 1, "name": "My errors", "rule": map[string]any{"type": "group"}}}
	expect(t, x.send("engineer", "PUT", "/api/saved-views/logs", mine), 200)
	var views []map[string]any
	decodeBody(t, x.get("engineer", "/api/saved-views/logs"), &views)
	if len(views) != 3 || views[0]["isLocked"] != true || views[1]["isLocked"] != true || views[2]["name"] != "My errors" {
		t.Fatalf("engineer sees %v", views)
	}
	decodeBody(t, x.get("admin", "/api/saved-views/logs"), &views)
	if len(views) != 2 {
		t.Fatalf("admin sees %d views", len(views))
	}
	expect(t, x.get("admin", "/api/saved-views/nope"), 404)
	w := x.send("admin", "PUT", "/api/saved-views/logs", []any{map[string]any{"name": " "}})
	expect(t, w, 422)
	if asMap(t, w)["fields"].(map[string]any)["views.0.name"] == nil {
		t.Fatal(w.Body.String())
	}
}

func TestSavedViewsLockedSurvivePut(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	var views []map[string]any
	decodeBody(t, x.get("lead", "/api/saved-views/incidents"), &views)
	views[0]["name"] = "Renamed by a client"
	views = append(views, map[string]any{"name": "Mine", "rule": map[string]any{}})
	expect(t, x.send("lead", "PUT", "/api/saved-views/incidents", views), 200)
	var after []map[string]any
	decodeBody(t, x.get("lead", "/api/saved-views/incidents"), &after)
	if len(after) != 3 || after[0]["name"] != "Open incidents" || after[2]["name"] != "Mine" {
		t.Fatalf("after put: %v", after)
	}
	if x.count("saved_views") != 4 {
		t.Fatalf("%d view rows", x.count("saved_views"))
	}
}

// The client's SavedViews.encode does not write isLocked: a shared view that comes back by its key is not copied.
func TestSavedViewsSharedKeyComesBackUnlocked(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	var views []map[string]any
	decodeBody(t, x.get("lead", "/api/saved-views/incidents"), &views)
	for _, v := range views {
		delete(v, "isLocked")
	}
	expect(t, x.send("lead", "PUT", "/api/saved-views/incidents", views), 200)
	var after []map[string]any
	decodeBody(t, x.get("lead", "/api/saved-views/incidents"), &after)
	if len(after) != 2 || after[0]["isLocked"] != true || after[1]["isLocked"] != true {
		t.Fatalf("the shared views were copied: %v", after)
	}
}

func TestDemoSwitch(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	old := x.login("engineer")
	w := x.do(req{token: old, method: "POST", path: "/api/demo-session", body: map[string]string{"email": "ingrid.solberg@brygga.example"}, key: "-"})
	expect(t, w, 200)
	var s struct {
		User        User     `json:"user"`
		Permissions []string `json:"permissions"`
	}
	decodeBody(t, w, &s)
	if s.User.Role != roleAdmin || len(s.Permissions) != 36 {
		t.Fatalf("after switch: %+v", s.User)
	}
	var fresh string
	for _, c := range w.Result().Cookies() {
		if c.Name == sessionCookie {
			fresh = c.Value
		}
	}
	expect(t, x.do(req{token: old, method: "GET", path: "/api/session"}), 401)
	expect(t, x.do(req{token: fresh, method: "GET", path: "/api/audit"}), 200)
	var n int
	_ = x.store.db.QueryRow(`SELECT COUNT(*) FROM klar_audit WHERE action='auth.switch'`).Scan(&n)
	if n != 1 {
		t.Fatalf("%d auth.switch rows", n)
	}
	// Not a demo user (no password), unknown, or not signed in: the old session stays.
	for _, email := range []string{"siobhan.oneill@brygga.example", "nobody@brygga.example"} {
		expect(t, x.do(req{token: fresh, method: "POST", path: "/api/demo-session", body: map[string]string{"email": email}, key: "-"}), 404)
		expect(t, x.do(req{token: fresh, method: "GET", path: "/api/session"}), 200)
	}
	expect(t, x.do(req{method: "POST", path: "/api/demo-session", body: map[string]string{"email": "ingrid.solberg@brygga.example"}, key: "-"}), 401)
	// Without --demo the routes do not exist.
	plain := newTestServerWith(t, false)
	expect(t, plain.do(req{method: "GET", path: "/api/demo-users"}), 404)
	expect(t, plain.do(req{method: "POST", path: "/api/demo-session", body: map[string]string{"email": "ingrid.solberg@brygga.example"}, key: "-"}), 404)
	expect(t, x.do(req{method: "GET", path: "/api/demo-users"}), 200)
}

func TestProfile(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	body := map[string]any{"name": "Aisha K. Rahman", "timeZone": "Europe/London", "version": 1}
	w := x.send("engineer", "PUT", "/api/profile", body)
	expect(t, w, 200)
	if m := asMap(t, w); m["version"].(float64) != 2 || m["timeZone"] != "Europe/London" {
		t.Fatal(w.Body.String())
	}
	w = x.send("engineer", "PUT", "/api/profile", body) // the second save from version 1
	expect(t, w, 409)
	if m := asMap(t, w); m["code"] != "conflict" || m["current"] == nil {
		t.Fatal(w.Body.String())
	}
	body["timeZone"], body["version"] = "Mars/Olympus", 2
	expect(t, x.send("engineer", "PUT", "/api/profile", body), 422)
}

func TestListsAndInjection(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	w := x.get("admin", "/api/audit?pageSize=5")
	expect(t, w, 200)
	var page struct {
		Items []auditNote `json:"items"`
		Total int         `json:"total"`
	}
	decodeBody(t, w, &page)
	if page.Total < 1 || len(page.Items) < 1 || page.Items[0].At == 0 {
		t.Fatalf("audit page: %s", w.Body.String())
	}
	users := x.count("users")
	// %3B: a bare ";" makes Go drop the whole parameter, so the hostile key would never arrive.
	for _, q := range []string{"sort=id%3BDROP%20TABLE%20users", "sort=nope", "dir=sideways", "from=yesterday", "pageSize=900", "entity=a%27%20OR%20%271%27%3D%271"} {
		w = x.get("admin", "/api/audit?"+q)
		if w.Code != 422 && !strings.Contains(q, "entity") {
			t.Errorf("%s: %d", q, w.Code)
		}
	}
	for _, q := range []string{"q=%25%27%20OR%201%3D1%20--", "user=a%27%20OR%20%271%27%3D%271", "entity=a%27%20OR%20%271%27%3D%271"} {
		w = x.get("admin", "/api/audit?"+q)
		decodeBody(t, w, &page)
		if page.Total != 0 {
			t.Errorf("%s matched %d rows", q, page.Total)
		}
	}
	if x.count("users") != users {
		t.Fatal("users changed")
	}
	expect(t, x.get("engineer", "/api/audit"), 403)
	// users: the picker has no email; the full list is for user.admin.
	w = x.get("viewer", "/api/users?active=1&pageSize=200")
	expect(t, w, 200)
	if strings.Contains(w.Body.String(), "@brygga") || strings.Contains(w.Body.String(), "Henrik Dahl") {
		t.Fatal("the picker leaks emails or lists a deactivated person")
	}
	expect(t, x.get("engineer", "/api/users"), 403)
	w = x.get("admin", "/api/users?pageSize=200&role=lead")
	expect(t, w, 200)
	if !strings.Contains(w.Body.String(), "@brygga") || asMap(t, w)["total"].(float64) != 4 {
		t.Fatal(w.Body.String())
	}
	w = x.get("viewer", "/api/teams")
	expect(t, w, 200)
	if n := len(asMap(t, w)["items"].([]any)); n != 6 {
		t.Fatalf("%d teams", n)
	}
}
