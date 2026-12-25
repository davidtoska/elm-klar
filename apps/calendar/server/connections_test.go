package main

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func TestCalendarSharingNotificationsAndConsent(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "sharing.sqlite"), "/calendar-app", true, "")
	ada := h.login("ada@example.com")
	bob := h.login("bob@example.com")
	cleo := h.login("cleo@example.com")
	cal, _ := h.call("POST", "/calendar/v3/calendars", ada, object{"summary": "Consent calendar"}, 200)
	id := str(cal["id"])
	share, _ := h.call("POST", "/api/collaboration/share", ada, object{"calendarId": id, "email": "bob@example.com", "role": "writer"}, 200)
	sid := str(share["id"])
	retry, _ := h.call("POST", "/api/collaboration/share", ada, object{"calendarId": id, "email": "bob@example.com", "role": "writer"}, 200)
	check(t, str(retry["id"]) == sid, "duplicate share idempotent")
	h.call("GET", "/calendar/v3/calendars/"+id+"/events", bob, nil, 404)
	inbox, _ := h.call("GET", "/api/collaboration", bob, nil, 200)
	check(t, len(objects(inbox["items"])) == 1 && inbox["unread"].(float64) == 1, "one unread notification")
	h.call("POST", "/api/collaboration/shares/"+sid, cleo, object{"action": "accept"}, 403)
	h.call("POST", "/api/collaboration/shares/"+sid, bob, object{"action": "accept"}, 200)
	h.call("POST", "/api/collaboration/shares/"+sid, bob, object{"action": "accept"}, 200)
	h.call("GET", "/calendar/v3/calendars/"+id+"/events", bob, nil, 200)
	h.call("POST", "/calendar/v3/calendars/"+id+"/events", bob, eventBody("Accepted shared work"), 200)
	sent, _ := h.call("GET", "/api/collaboration", ada, nil, 200)
	check(t, len(objects(sent["items"])) == 1 && str(objects(sent["items"])[0]["kind"]) == "share_accepted", "sender notified once")
	h.call("POST", "/api/collaboration/read", ada, object{}, 200)
	sent, _ = h.call("GET", "/api/collaboration", ada, nil, 200)
	check(t, sent["unread"].(float64) == 0, "mark read scoped to current user")
	for _, action := range []string{"decline", "cancel"} {
		target := "cleo@example.com"
		s, _ := h.call("POST", "/api/collaboration/share", ada, object{"calendarId": id, "email": target, "role": "reader"}, 200)
		cookie := cleo
		if action == "cancel" {
			cookie = ada
		}
		h.call("POST", "/api/collaboration/shares/"+str(s["id"]), cookie, object{"action": action}, 200)
		h.call("GET", "/calendar/v3/calendars/"+id+"/events", cleo, nil, 404)
	}
	share, _ = h.call("POST", "/api/collaboration/share", ada, object{"calendarId": id, "email": "cleo@example.com", "role": "reader"}, 200)
	h.call("DELETE", "/calendar/v3/calendars/"+id, ada, nil, 204)
	h.call("POST", "/api/collaboration/shares/"+str(share["id"]), cleo, object{"action": "accept"}, 409)
	h.call("POST", "/api/collaboration/share", ada, object{"calendarId": "bob@example.com", "email": "cleo@example.com", "role": "owner"}, 403)
}

func googleStreamState(t *testing.T, h *testHost, email string) (string, string, int, string) {
	t.Helper()
	var local, cursor, msg string
	var failures int
	err := h.app.store.db.QueryRow("SELECT local_id,cursor,failures,error FROM google_streams WHERE email=?", email).Scan(&local, &cursor, &failures, &msg)
	if err != nil {
		t.Fatal(err)
	}
	return local, cursor, failures, msg
}
func forceGoogle(t *testing.T, h *testHost, cookie string) {
	t.Helper()
	if _, err := h.app.store.db.Exec("UPDATE google_streams SET next_sync=0"); err != nil {
		t.Fatal(err)
	}
	h.call("POST", "/api/connections/google/sync", cookie, object{}, 200)
}
func countMirror(t *testing.T, h *testHost, id string) int {
	t.Helper()
	var n int
	if err := h.app.store.db.QueryRow("SELECT count(*) FROM events WHERE calendar_id=?", id).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}
func TestGoogleSimulatorIncrementalRecoveryAndIsolation(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "sync.sqlite"), "", true, "")
	ada := h.login("ada@example.com")
	bob := h.login("bob@example.com")
	h.call("POST", "/api/connections/google/dummy", ada, object{}, 200)
	h.call("GET", "/api/connections/google/calendars", ada, nil, 200)
	h.call("POST", "/api/connections/google/select", ada, object{"id": "demo-primary"}, 200)
	h.call("POST", "/api/connections/google/select", ada, object{"id": "demo-primary"}, 200)
	forceGoogle(t, h, ada)
	local, cursor, failures, _ := googleStreamState(t, h, "ada@example.com")
	check(t, cursor == "revision-1" && failures == 0 && countMirror(t, h, local) == 2, "two pages and final cursor committed")
	h.call("GET", "/calendar/v3/calendars/"+local+"/events", bob, nil, 404)
	h.call("POST", "/calendar/v3/calendars/"+local+"/events", ada, eventBody("Must not write"), 403)
	ev := eventBody("Private external invitation")
	ev["id"] = "private-guest"
	ev["attendees"] = []object{{"email": "bob@example.com"}, {"email": "ada@example.com", "self": true}}
	raw, _ := json.Marshal(ev)
	// N6a: events has more columns now, so the insert names its three (no positional inserts).
	if _, err := h.app.store.db.Exec("INSERT INTO events(calendar_id,id,record) VALUES(?,?,?)", local, "private-guest", string(raw)); err != nil {
		t.Fatal(err)
	}
	h.call("GET", "/calendar/v3/calendars/primary/events/private-guest", bob, nil, 404)
	events, _ := h.call("GET", "/calendar/v3/calendars/primary/events?q=Private%20external", bob, nil, 200)
	check(t, len(objects(events["items"])) == 0, "remote attendees are not local invitations")
	h.call("PATCH", "/calendar/v3/calendars/"+local+"/events/private-guest", ada, object{"attendees": []object{{"email": "ada@example.com", "responseStatus": "accepted"}}}, 403)
	h.call("POST", "/api/connections/google/simulate", ada, object{"change": "change"}, 200)
	forceGoogle(t, h, ada)
	_, cursor, _, _ = googleStreamState(t, h, "ada@example.com")
	check(t, cursor == "revision-2", "incremental token advanced")
	h.call("POST", "/api/connections/google/simulate", ada, object{"change": "delete"}, 200)
	forceGoogle(t, h, ada)
	check(t, countMirror(t, h, local) == 2, "remote deletion applied without removing unrelated retained records")
	h.call("POST", "/api/connections/google/simulate", ada, object{"change": "expired"}, 200)
	forceGoogle(t, h, ada)
	check(t, countMirror(t, h, local) == 2, "410 triggers atomic full replacement, clears obsolete records")
	for _, fault := range []string{"rate", "offline", "denied"} {
		h.call("POST", "/api/connections/google/simulate", ada, object{"change": fault}, 200)
		forceGoogle(t, h, ada)
		_, _, failures, msg := googleStreamState(t, h, "ada@example.com")
		check(t, failures > 0 && msg != "" && countMirror(t, h, local) == 2, "failed poll retains calendar and exposes error")
		var before int64
		h.app.store.db.QueryRow("SELECT next_sync FROM google_streams WHERE email='ada@example.com'").Scan(&before)
		check(t, before > unixNow(), "backoff scheduled")
		h.call("POST", "/api/connections/google/sync", ada, object{}, 200)
		_, _, after, _ := googleStreamState(t, h, "ada@example.com")
		check(t, after == failures, "manual retry respects backoff")
	}
	h.call("POST", "/api/connections/google/simulate", ada, object{"change": ""}, 200)
	forceGoogle(t, h, ada)
	_, _, failures, _ = googleStreamState(t, h, "ada@example.com")
	check(t, failures == 0, "recovery clears failure state")
	h.app.store.db.Exec("UPDATE google_streams SET next_sync=0,lease=?", unixNow()+60)
	h.call("POST", "/api/connections/google/sync", ada, object{}, 200)
	var lease int64
	h.app.store.db.QueryRow("SELECT lease FROM google_streams").Scan(&lease)
	check(t, lease > unixNow(), "concurrent poll cannot steal lease")

	// Exercise the actual timer, with no browser or manual synchronization call.
	h.call("POST", "/api/connections/google/simulate", ada, object{"change": "change"}, 200)
	h.app.store.db.Exec("UPDATE google_streams SET next_sync=0,lease=0")
	workerContext, stopWorker := context.WithCancel(context.Background())
	workerDone := make(chan struct{})
	go func() { defer close(workerDone); h.app.pollGoogle(workerContext) }()
	deadline := time.Now().Add(8 * time.Second)
	for time.Now().Before(deadline) {
		_, cursor, _, _ = googleStreamState(t, h, "ada@example.com")
		if cursor == "revision-4" {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	stopWorker()
	<-workerDone
	check(t, cursor == "revision-4", "background timer synchronizes without a browser")
	h.call("POST", "/api/connections/google/disconnect", bob, object{}, 200)
	check(t, countMirror(t, h, local) == 2, "disconnect isolated by account")
	h.call("POST", "/api/connections/google/disconnect", ada, object{}, 200)
	check(t, countMirror(t, h, local) == 0, "disconnect removes data")
	h.call("POST", "/api/connections/google/dummy", ada, object{"calendars": []string{"demo-primary"}}, 200)
	again, _, _, _ := googleStreamState(t, h, "ada@example.com")
	check(t, again != local && countMirror(t, h, again) > 0, "undo connects the same calendars and reads them")
}

func TestGoogleRealHTTPAdapterOAuthAndAtomicPagination(t *testing.T) {
	databaseFile := filepath.Join(t.TempDir(), "google.sqlite")
	h := host(t, databaseFile, "/mounted", true, "")
	ada := h.login("ada@example.com")
	bob := h.login("bob@example.com")
	var badPage atomic.Bool
	var rejectOnce, blockNext atomic.Bool
	started, resume := make(chan struct{}), make(chan struct{})
	var tokenCalls atomic.Int32
	var calls atomic.Int32
	provider := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/token" {
			r.ParseForm()
			check(t, r.Form.Get("client_secret") == "test-secret", "secret passed only server to server")
			tokenCalls.Add(1)
			jsonReply(w, object{"access_token": "fresh-token", "refresh_token": "refresh-secret", "expires_in": 3600})
			return
		}
		check(t, r.Header.Get("Authorization") == "Bearer fresh-token", "bearer token sent server-side")
		switch r.URL.Path {
		case "/calendars/remote":
			jsonReply(w, object{"summary": "HTTP Google calendar", "timeZone": "Europe/Oslo"})
		case "/calendars/remote/events":
			if rejectOnce.Swap(false) {
				w.WriteHeader(401)
				return
			}
			if blockNext.Swap(false) {
				close(started)
				<-resume
			}
			calls.Add(1)
			if r.URL.Query().Get("pageToken") == "two" {
				if badPage.Load() {
					w.Header().Set("Retry-After", "90")
					w.WriteHeader(429)
					return
				}
				jsonReply(w, object{"items": []object{{"id": "cancelled-instance", "status": "cancelled", "recurringEventId": "one", "originalStartTime": object{"date": "2026-10-27"}}}, "nextSyncToken": "cursor-final"})
				return
			}
			event := eventBody("Fetched from HTTP provider")
			event["id"] = "one"
			event["recurrence"] = []string{"RRULE:FREQ=DAILY;COUNT=3"}
			jsonReply(w, object{"items": []object{event}, "nextPageToken": "two"})
		default:
			w.WriteHeader(404)
		}
	}))
	defer provider.Close()
	a := h.app
	a.demo = false
	a.googleAPI = provider.URL
	a.googleTokenURL = provider.URL + "/token"
	a.googleClientID = "client-id"
	a.googleSecret = "test-secret"
	a.googleRedirect = h.server.URL + "/mounted/api/connections/google/callback"
	a.googleKey = base64.StdEncoding.EncodeToString(make([]byte, 32))
	recorder := httptest.NewRecorder()
	req := httptest.NewRequest("GET", h.prefix+"/api/connections/google/authorize", nil)
	req.Header.Set("Cookie", ada)
	a.ServeHTTP(recorder, req)
	check(t, recorder.Code == 302, "OAuth redirects to consent")
	target, _ := url.Parse(recorder.Header().Get("Location"))
	state := target.Query().Get("state")
	check(t, state != "" && target.Query().Get("access_type") == "offline" && target.Query().Get("scope") == "https://www.googleapis.com/auth/calendar.readonly", "offline scoped stateful consent")
	h.call("GET", "/api/connections/google/callback?state="+state+"&code=test", bob, nil, 400)
	recorder = httptest.NewRecorder()
	req = httptest.NewRequest("GET", h.prefix+"/api/connections/google/callback?state="+state+"&code=test", nil)
	req.Header.Set("Cookie", ada)
	a.ServeHTTP(recorder, req)
	check(t, recorder.Code == 302, "valid callback connects account")
	h.call("GET", "/api/connections/google/callback?state="+state+"&code=test", ada, nil, 400)
	var sealed string
	a.store.db.QueryRow("SELECT credentials FROM google_accounts WHERE email='ada@example.com'").Scan(&sealed)
	check(t, !strings.Contains(sealed, "refresh-secret"), "tokens encrypted at rest")
	_, err := a.unseal("bob@example.com", sealed)
	check(t, err != nil, "ciphertext bound to local account")
	c, _ := a.unseal("ada@example.com", sealed)
	c.Expires = 0
	sealed, _ = a.seal("ada@example.com", c)
	a.store.db.Exec("UPDATE google_accounts SET credentials=? WHERE email='ada@example.com'", sealed)
	h.call("POST", "/api/connections/google/select", ada, object{"id": "remote"}, 200)
	check(t, tokenCalls.Load() == 2, "expired token refreshed with offline token")
	badPage.Store(true)
	forceGoogle(t, h, ada)
	local, cursor, failures, _ := googleStreamState(t, h, "ada@example.com")
	check(t, cursor == "" && failures == 1 && countMirror(t, h, local) == 0, "failed second page commits neither first page nor cursor")
	badPage.Store(false)
	forceGoogle(t, h, ada)
	_, cursor, failures, _ = googleStreamState(t, h, "ada@example.com")
	check(t, cursor == "cursor-final" && failures == 0 && countMirror(t, h, local) == 2, "recovery commits events including recurring cancellation tombstone")
	projected, _ := h.call("GET", "/calendar/v3/calendars/"+local+"/events", ada, nil, 200)
	check(t, len(objects(projected["items"])) == 1, "cancelled exception is hidden")
	rules := stringsOf(objects(projected["items"])[0]["recurrence"])
	check(t, len(rules) == 2 && rules[1] == "EXDATE;VALUE=DATE:20261027", "cancelled occurrence excludes its date from the recurring master")
	var rawMaster string
	a.store.db.QueryRow("SELECT record FROM events WHERE calendar_id=? AND id='one'", local).Scan(&rawMaster)
	check(t, !strings.Contains(rawMaster, "EXDATE"), "projection never contaminates the incremental source record")
	// Persistence includes the cursor and encrypted offline grant.
	again, err := openStore(databaseFile)
	if err != nil {
		t.Fatal(err)
	}
	var persisted string
	if err = again.db.QueryRow("SELECT cursor FROM google_streams WHERE email='ada@example.com'").Scan(&persisted); err != nil {
		t.Fatal(err)
	}
	again.db.Close()
	check(t, persisted == "cursor-final", "cursor survives reopening the SQL database")
	check(t, calls.Load() == 4, "both pages requested on each attempt")
	rejectOnce.Store(true)
	a.store.db.Exec("UPDATE google_streams SET next_sync=0")
	if err = a.syncGoogleDue(context.Background(), "ada@example.com"); err != nil {
		t.Fatal(err)
	}
	check(t, tokenCalls.Load() == 3, "unexpected API 401 refreshes and retries once")
	blockNext.Store(true)
	a.store.db.Exec("UPDATE google_streams SET next_sync=0")
	finished := make(chan error, 1)
	go func() { finished <- a.syncGoogleDue(context.Background(), "ada@example.com") }()
	select {
	case <-started:
	case <-time.After(3 * time.Second):
		t.Fatal("poll did not start")
	}
	h.call("POST", "/api/connections/google/disconnect", ada, object{}, 200)
	close(resume)
	if err = <-finished; err != nil {
		t.Fatal(err)
	}
	check(t, countMirror(t, h, local) == 0, "an in-flight response cannot resurrect disconnected data")
}

func TestGoogleExceptionProjection(t *testing.T) {
	c := &calendar{TimeZone: "Europe/Oslo", Events: map[string]object{
		"series": {"id": "series", "start": object{"dateTime": "2026-10-25T09:00:00+01:00", "timeZone": "Europe/Oslo"}, "recurrence": []string{"RRULE:FREQ=DAILY;COUNT=4"}},
		"moved":  {"id": "moved", "recurringEventId": "series", "originalStartTime": object{"dateTime": "2026-10-26T09:00:00+01:00"}, "start": object{"dateTime": "2026-10-26T11:00:00+01:00"}},
	}}
	projected := googleProjection(c)
	rules := stringsOf(projected["series"]["recurrence"])
	check(t, len(rules) == 2 && rules[1] == "EXDATE;TZID=Europe/Oslo:20261026T090000", "moved timed instance excludes original wall time after DST")
	check(t, str(obj(projected["moved"]["start"])["dateTime"]) == "2026-10-26T11:00:00+01:00", "moved occurrence retains new time and stable source id")
	check(t, len(stringsOf(c.Events["series"]["recurrence"])) == 1, "projection does not mutate the stored recurrence")
	delete(c.Events, "moved")
	check(t, len(stringsOf(googleProjection(c)["series"]["recurrence"])) == 1, "removed exception leaves no permanent exclusion")
}

// The notification of a shared calendar says which share it is about, so the bell can lead to it.
func TestShareNotificationNamesTheShare(t *testing.T) {
	p := viewHost(t)
	share, _ := p.h.call("POST", "/api/collaboration/share", p.olga, object{"calendarId": "olga@example.org", "email": "gus@example.org", "role": "reader"}, 200)
	list, _ := p.h.call("GET", "/api/notifications", p.gus, nil, 200)
	rows := objects(list["items"])
	check(t, len(rows) == 1 && rows[0]["shareId"] == share["id"], "the notification names the share")
}
