package main

import (
	"fmt"
	"strings"
	"testing"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// personalRoutes are the routes klar adds for what each person keeps (Server.servePersonal).
var personalRoutes = []string{
	"PUT /api/preferences", "GET /api/saved-views/{list}", "PUT /api/saved-views/{list}",
	"GET /api/notifications", "POST /api/notifications/read", "POST /api/notifications/dismiss",
}

// Everything a person keeps is the staff user's own, also while they view the product as a member:
// nothing of it may be changed there, and the inbox is not shown. The gate reads byRoute, so a route
// klar adds must stand in it.
func TestPersonalRoutesInASupportView(t *testing.T) {
	ts := newTestServer(t)
	for _, pattern := range personalRoutes {
		if rt, ok := ts.srv.byRoute[pattern]; !ok || rt.scope != "signedIn" || (rt.kind == "read") != strings.HasPrefix(pattern, "GET ") {
			t.Errorf("%s in the gate: %v %+v", pattern, ok, rt)
		}
	}
	for _, rt := range ts.srv.app.Routes() {
		if _, ok := ts.srv.byRoute[rt.Method+" "+rt.Pattern]; !ok && rt.Pattern != "/api/session" && rt.Pattern != "/api/health" {
			t.Errorf("%s %s is not in the gate", rt.Method, rt.Pattern)
		}
	}
	views := map[string]any{"views": []any{map[string]any{"name": "Astrid's own"}}, "default": nil}
	staff := ts.as(astrid)
	for _, mode := range []string{"read", "write"} {
		if r := staff.send("PUT", "/api/saved-views/tenants", views); r.code != 200 {
			t.Fatalf("%s: before: %d %s", mode, r.code, r.body)
		}
		if r := ts.startAs(staff, kari, map[string]any{"mode": mode}); r.code != 201 {
			t.Fatalf("%s: start: %d %s", mode, r.code, r.body)
		}
		for _, c := range []struct {
			method, path string
			body         any
		}{
			{"PUT", "/api/preferences", map[string]any{"mode": "dark"}},
			{"PUT", "/api/saved-views/tenants", views},
			{"GET", "/api/notifications", nil},
			{"POST", "/api/notifications/read", map[string]any{"ids": []int64{1}}},
			{"POST", "/api/notifications/dismiss", map[string]any{"ids": []int64{1}}},
		} {
			if r := staff.send(c.method, c.path, c.body); r.code != 403 || r.obj(t)["code"] != "blockedWhileImpersonating" {
				t.Errorf("%s: %s %s: %d %s", mode, c.method, c.path, r.code, r.body)
			}
		}
		if r := staff.get("/api/saved-views/tenants"); r.code != 200 || !strings.Contains(string(r.body), "Astrid's own") {
			t.Errorf("%s: the staff user's own views: %d %s", mode, r.code, r.body)
		}
		if r := staff.get("/api/changes?since=0"); r.code != 200 {
			t.Errorf("%s: the poll: %d %s", mode, r.code, r.body)
		}
		if r := staff.send("DELETE", "/api/impersonations/current", nil); r.code != 200 {
			t.Fatalf("%s: stop: %d %s", mode, r.code, r.body)
		}
	}
	if n := ts.count("klar_preferences"); n != 0 {
		t.Errorf("%d rows of preferences were written", n)
	}
}

// The theme of the organisation lies over the staff user's own while they view it, whether or not
// they ever chose anything; the rest is theirs, and the stored choices are untouched.
func TestSupportViewShowsTheThemeOfTheOrganisation(t *testing.T) {
	ts := newTestServer(t)
	ts.exec(`UPDATE tenants SET theme='plum' WHERE id=?`, ts.tenantID("nordlys"))
	prefs := func(c *client) any { return c.get("/api/session").obj(t)["preferences"] }
	staff := ts.as(astrid)
	if r := ts.startAs(staff, kari, nil); r.code != 201 {
		t.Fatalf("start: %d %s", r.code, r.body)
	}
	if got, _ := prefs(staff).(map[string]any); len(got) != 1 || got["theme"] != "plum" {
		t.Errorf("nothing chosen: %v", prefs(staff))
	}
	if r := staff.send("DELETE", "/api/impersonations/current", nil); r.code != 200 {
		t.Fatalf("stop: %d", r.code)
	}
	if got := prefs(staff); got != nil {
		t.Errorf("after: %v", got)
	}
	if r := staff.send("PUT", "/api/preferences", map[string]any{"locale": "nb", "theme": "sand"}); r.code != 200 {
		t.Fatalf("choose: %d %s", r.code, r.body)
	}
	if r := ts.startAs(staff, kari, nil); r.code != 201 {
		t.Fatalf("start again: %d", r.code)
	}
	if got, _ := prefs(staff).(map[string]any); len(got) != 2 || got["theme"] != "plum" || got["locale"] != "nb" {
		t.Errorf("own language, their theme: %v", got)
	}
	staff.send("DELETE", "/api/impersonations/current", nil)
	if got, _ := prefs(staff).(map[string]any); got["theme"] != "sand" {
		t.Errorf("their own again: %v", got)
	}
}

// The language a person has stored wins over the header of the browser, in the application's own
// refusals too.
func TestStoredLanguageWinsOverTheHeader(t *testing.T) {
	ts := newTestServer(t)
	k := ts.as(kari)
	k.lang = "en"
	if r := k.send("PUT", "/api/preferences", map[string]any{"locale": "nb"}); r.code != 200 {
		t.Fatalf("choose: %d %s", r.code, r.body)
	}
	if r := k.send("PUT", "/api/profile", map[string]any{"name": ""}); !strings.Contains(string(r.body), "Skriv inn et navn") {
		t.Errorf("a refusal: %s", r.body)
	}
	id := ts.tenantID("nordlys")
	ts.exec(`UPDATE tenants SET status='cancelled' WHERE id=?`, id)
	if r := k.get(fmt.Sprintf("/api/tenants/%d/members", id)); r.code != 409 || r.obj(t)["message"] != "Organisasjonen er stengt." {
		t.Errorf("a closed organisation: %d %s", r.code, r.body)
	}
}

// The poll tells how the inbox stands also when nothing else has changed, so that a notice read in
// another tab leaves this one's bell.
func TestChangesFollowTheInbox(t *testing.T) {
	ts := newTestServer(t)
	k, other := ts.as(kari), ts.as(kari)
	poll := func() (int, int64) {
		t.Helper()
		r := k.get(fmt.Sprintf("/api/changes?since=%d", ts.one(`SELECT MAX(id) FROM klar_audit`)))
		out := r.obj(t)
		unread, ok := out["unread"].(float64)
		newest, too := out["newestNotification"].(float64)
		if r.code != 200 || !ok || !too || len(out["entities"].([]any)) != 0 {
			t.Fatalf("changes: %d %s", r.code, r.body)
		}
		return int(unread), int64(newest)
	}
	top := func() int64 {
		return ts.one(`SELECT MAX(id) FROM klar_notifications WHERE user_id=? AND dismissed_at IS NULL`, ts.userID(kari))
	}
	if unread, newest := poll(); unread != 4 || newest != top() {
		t.Fatalf("the seeded inbox: %d %d", unread, newest)
	}
	if err := klar.Notify(ts.store.db, testNow, klar.Notification{Kind: kindInvitationAccepted}, ts.userID(kari)); err != nil {
		t.Fatal(err)
	}
	unread, newest := poll()
	if unread != 5 || newest != top() {
		t.Fatalf("one more: %d %d", unread, newest)
	}
	if r := other.send("POST", "/api/notifications/read", map[string]any{"ids": []int64{newest}}); r.code != 200 {
		t.Fatalf("read in another session: %d", r.code)
	}
	if unread, same := poll(); unread != 4 || same != newest {
		t.Errorf("after the mark: %d %d", unread, same)
	}
	if r := other.send("POST", "/api/notifications/dismiss", map[string]any{"ids": []int64{newest}}); r.code != 200 {
		t.Fatalf("dismiss: %d", r.code)
	}
	if unread, older := poll(); unread != 4 || older >= newest || older != top() {
		t.Errorf("after the dismissal: %d %d", unread, older)
	}
}
