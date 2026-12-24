package main

import (
	"database/sql"
	"net/http/httptest"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

// legacyStoreOf is the JSON file of the former Node store for a state and its sessions.
func legacyStoreOf(d *state, sessions map[string]string) legacyStore {
	return legacyStore{Users: d.Users, Sessions: sessions, Calendars: d.Calendars, Prefs: d.Prefs}
}

// countingHost is a host without the demo seed whose store records every statement.
func countingHost(t *testing.T) *testHost {
	t.Helper()
	registerCounting.Do(func() {
		probe, err := sql.Open("sqlite", ":memory:")
		if err != nil {
			t.Fatal(err)
		}
		counting.base = probe.Driver()
		probe.Close()
		sql.Register("sqlite-counting", counting)
	})
	s, err := openStoreWith("sqlite-counting", filepath.Join(t.TempDir(), "count.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.db.Close() })
	if err = s.initialize("", false); err != nil {
		t.Fatal(err)
	}
	h := &testHost{t: t, app: &application{store: s, assets: t.TempDir()}}
	h.server = httptest.NewServer(h.app)
	t.Cleanup(h.server.Close)
	return h
}

func matching(statements []string, pattern string) []string {
	re := regexp.MustCompile(pattern)
	var hits []string
	for _, q := range statements {
		if re.MatchString(q) {
			hits = append(hits, q)
		}
	}
	return hits
}

func TestLegacyWriteTouchesOnlyChangedRows(t *testing.T) {
	h := countingHost(t)
	ada := h.register("Ada Rows", "ada.rows@example.org")
	h.register("Bob Rows", "bob.rows@example.org")
	h.call("GET", "/calendar/v3/users/me/calendarList", ada, nil, 200)
	counting.reset()
	h.call("PATCH", "/calendar/v3/calendars/primary", ada, object{"summary": "Ada renamed"}, 200)
	statements := counting.reset()
	upserts := matching(statements, `(?i)\binto\s+calendars\b`)
	check(t, len(upserts) == 1, "one calendar upsert for one changed calendar")
	check(t, len(matching(statements, `(?i)\bdelete\s+from\s+(users|calendars|preferences|sessions)\b`)) == 0, "no DELETE FROM users, calendars, preferences or sessions")
	check(t, len(matching(statements, `(?i)\b(into|update)\s+(users|preferences|sessions)\b`)) == 0, "unchanged users, preferences and sessions are not written")
	check(t, h.count("SELECT COUNT(*) FROM calendars WHERE id='ada.rows@example.org' AND summary='Ada renamed' AND kind='personal' AND owner_email='ada.rows@example.org' AND zone='Europe/Oslo'") == 1, "the derived columns follow the record")
	check(t, h.count("SELECT COUNT(*) FROM calendar_acl WHERE calendar_id='ada.rows@example.org' AND scope_type='user' AND scope_value='ada.rows@example.org' AND role='owner'") == 1, "the ACL is a table")

	// A read with an unchanged state_version reads none of the aggregate's tables.
	h.call("GET", "/calendar/v3/users/me/calendarList", ada, nil, 200)
	h.call("GET", "/calendar/v3/users/me/calendarList", ada, nil, 200)
	counting.reset()
	h.call("GET", "/calendar/v3/users/me/calendarList", ada, nil, 200)
	statements = counting.reset()
	check(t, len(statements) > 0, "the request ran statements")
	check(t, len(matching(statements, `(?i)\bfrom\s+(users|calendars|preferences)\b`)) == 0, "the cached copy answers when the version is unchanged")
	check(t, len(matching(statements, `(?i)\b(into|update|delete\s+from)\s+(users|calendars|preferences)\b`)) == 0, "a read writes nothing of the aggregate")
}

func TestAddedColumnsSurviveLegacyWrite(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "columns.sqlite"), "", false, "")
	cleo := h.register("Cleo Columns", "cleo.columns@example.org")
	team, _ := h.call("POST", "/calendar/v3/calendars", cleo, object{"summary": "Holidays", "timeZone": "Europe/Oslo"}, 200)
	teamID := str(team["id"])
	h.call("GET", "/calendar/v3/users/me/calendarList", cleo, nil, 200) // makes the preference rows
	for _, statement := range []string{
		"ALTER TABLE users ADD COLUMN nickname TEXT NOT NULL DEFAULT ''",
		"ALTER TABLE preferences ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0",
		"UPDATE users SET nickname='Cle' WHERE email='cleo.columns@example.org'",
		"UPDATE preferences SET pinned=1 WHERE email='cleo.columns@example.org'",
		"UPDATE calendars SET country='NO', kind='holiday' WHERE id='" + teamID + "'",
		"UPDATE calendars SET country='SE' WHERE id='cleo.columns@example.org'",
	} {
		if _, err := h.app.store.db.Exec(statement); err != nil {
			t.Fatal(err)
		}
	}
	// legacy writes: a new user, a changed calendar of each kind, changed preferences
	h.register("Dan Columns", "dan.columns@example.org")
	h.call("PATCH", "/calendar/v3/calendars/primary", cleo, object{"summary": "Cleo renamed"}, 200)
	h.call("PATCH", "/calendar/v3/calendars/"+teamID, cleo, object{"summary": "Holidays (NO)"}, 200)
	h.call("PATCH", "/calendar/v3/users/me/calendarList/primary", cleo, object{"colorId": "4"}, 200)
	check(t, h.count("SELECT COUNT(*) FROM users WHERE email='cleo.columns@example.org' AND nickname='Cle'") == 1, "an added user column survives")
	check(t, h.count("SELECT COUNT(*) FROM preferences WHERE email='cleo.columns@example.org' AND pinned=1") >= 1, "an added preferences column survives")
	check(t, h.count("SELECT COUNT(*) FROM preferences WHERE email='cleo.columns@example.org' AND calendar_id='cleo.columns@example.org' AND pinned=1 AND json_extract(record,'$.colorId')='4'") == 1, "the changed preference row keeps its added column")
	check(t, h.count("SELECT COUNT(*) FROM calendars WHERE id='cleo.columns@example.org' AND country='SE' AND summary='Cleo renamed'") == 1, "country survives a write of the calendar")
	check(t, h.count("SELECT COUNT(*) FROM calendars WHERE id=? AND country='NO' AND kind='holiday' AND summary='Holidays (NO)'", teamID) == 1, "a holiday calendar keeps its kind")
	check(t, h.count("SELECT COUNT(*) FROM users") == 2, "both users are rows")
	list, _ := h.call("GET", "/calendar/v3/users/me/calendarList", cleo, nil, 200)
	check(t, len(objects(list["items"])) == 2, "the legacy list still answers")
	// deleting a calendar deletes its row and its ACL rows, nothing else
	h.call("DELETE", "/calendar/v3/calendars/"+teamID, cleo, nil, 204)
	check(t, h.count("SELECT COUNT(*) FROM calendars WHERE id=?", teamID) == 0 && h.count("SELECT COUNT(*) FROM calendar_acl WHERE calendar_id=?", teamID) == 0, "a deleted calendar leaves no row")
	check(t, h.count("SELECT COUNT(*) FROM users WHERE email='cleo.columns@example.org' AND nickname='Cle'") == 1, "users are untouched by a calendar delete")
}

func TestStateCacheSeesOtherProcessWrite(t *testing.T) {
	file := filepath.Join(t.TempDir(), "shared.sqlite")
	one := host(t, file, "", false, "")
	two := host(t, file, "", false, "")
	cookie := one.register("Eva Shared", "eva.shared@example.org")
	names := func(h *testHost) []string {
		list, _ := h.call("GET", "/calendar/v3/users/me/calendarList", cookie, nil, 200)
		result := []string{}
		for _, item := range objects(list["items"]) {
			result = append(result, str(item["summary"]))
		}
		return result
	}
	// both stores warm their copies
	names(one)
	names(one)
	check(t, strings.Join(names(two), ",") == "Eva Shared", "the second store sees the first one's user and session")
	two.call("POST", "/calendar/v3/calendars", cookie, object{"summary": "Made elsewhere", "timeZone": "Europe/Oslo"}, 200)
	check(t, strings.Join(names(one), ",") == "Eva Shared,Made elsewhere", "the first store sees the second store's calendar")
	// a write that bypasses the aggregate entirely (raw SQL) is seen as well
	if _, err := two.app.store.db.Exec("UPDATE calendars SET record=json_set(record,'$.summary','Renamed by SQL') WHERE id='eva.shared@example.org'"); err != nil {
		t.Fatal(err)
	}
	check(t, strings.Join(names(one), ",") == "Renamed by SQL,Made elsewhere", "a raw SQL write bumps the version too")
}

func TestSessionLookupBySql(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "sessions.sqlite"), "", false, "")
	cookie := h.register("Finn Session", "finn.session@example.org")
	token := strings.TrimPrefix(cookie, "calendar_session=")
	check(t, h.count("SELECT COUNT(*) FROM sessions WHERE token=? AND email='finn.session@example.org' AND created_utc > 0", sessionKey(token)) == 1, "a sign-in is one sessions row with its time")
	tx, err := h.app.store.db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	email, err := sessionUser(tx, token, 0)
	check(t, err == nil && email == "finn.session@example.org", "sessionUser finds the token")
	email, err = sessionUser(tx, "no-such-token", 0)
	check(t, err == nil && email == "", "an unknown token is no user")
	tx.Rollback()
	// a session written by SQL alone (as an older process would) signs in
	if _, err = h.app.store.db.Exec("INSERT INTO sessions(token,email,created_utc) VALUES(?,'finn.session@example.org',?)", sessionKey("written-by-sql"), h.app.clock().Unix()); err != nil {
		t.Fatal(err)
	}
	me, _ := h.call("GET", "/auth/me", "calendar_session=written-by-sql", nil, 200)
	check(t, str(me["email"]) == "finn.session@example.org", "a session row is all a sign-in needs")
	h.call("POST", "/auth/logout", cookie, nil, 200)
	check(t, h.count("SELECT COUNT(*) FROM sessions WHERE token=?", sessionKey(token)) == 0, "sign-out deletes the row")
	check(t, h.count("SELECT COUNT(*) FROM sessions WHERE token=?", sessionKey("written-by-sql")) == 1, "and only that row")
	h.call("GET", "/auth/me", cookie, nil, 401)
	check(t, h.count("SELECT COUNT(*) FROM users") == 1, "the user stays")
}
