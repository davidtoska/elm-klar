package main

import (
	"bufio"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"
)

// TestMain lets the contract tests start this very binary as the server: with
// CALENDAR_TEST_MAIN=1 the process runs main() instead of the tests.
func TestMain(m *testing.M) {
	if os.Getenv("CALENDAR_TEST_MAIN") == "1" {
		main()
		return
	}
	os.Exit(m.Run())
}

// runServer starts the server process with the given flags and returns its command and a
// channel of stdout lines. The caller stops it with stop.
func runServer(t *testing.T, args ...string) (*exec.Cmd, <-chan string) {
	t.Helper()
	cmd := exec.Command(os.Args[0], args...)
	cmd.Env = append(os.Environ(), "CALENDAR_TEST_MAIN=1")
	out, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err = cmd.Start(); err != nil {
		t.Fatal(err)
	}
	lines := make(chan string, 64)
	go func() {
		scanner := bufio.NewScanner(out)
		for scanner.Scan() {
			lines <- scanner.Text()
		}
		close(lines)
	}()
	return cmd, lines
}

func stop(cmd *exec.Cmd) {
	if cmd.Process != nil {
		cmd.Process.Kill()
	}
	cmd.Wait()
}

func TestFrozenLaunchContract(t *testing.T) {
	// Flags and both ready lines, through a real process: the launcher scripts read them.
	dir := t.TempDir()
	cmd, lines := runServer(t, "--addr", "127.0.0.1:0", "--assets", dir, "--db", filepath.Join(dir, "c.sqlite"),
		"--prefix", "/calendar-app", "--import-json", "", "--google-client-id", "")
	defer stop(cmd)
	var first, second string
	timeout := time.After(120 * time.Second)
	for second == "" {
		select {
		case line, ok := <-lines:
			if !ok {
				t.Fatalf("server exited before both ready lines; got %q", first)
			}
			if strings.HasPrefix(line, "Calendar on ") {
				first = line
			}
			if strings.HasPrefix(line, "Northstar ready at ") {
				second = line
			}
		case <-timeout:
			t.Fatal("no ready lines within 120 s")
		}
	}
	check(t, regexp.MustCompile(`^Calendar on http://127\.0\.0\.1:\d+/calendar-app/$`).MatchString(first), "first ready line: "+first)
	check(t, regexp.MustCompile(`^Northstar ready at http://127\.0\.0\.1:\d+$`).MatchString(second), "second ready line: "+second)
	stop(cmd)

	// HTTP items, mounted and standalone, on one database (seeded once).
	file := filepath.Join(t.TempDir(), "contract.sqlite")
	for _, prefix := range []string{"/calendar-app", ""} {
		h := host(t, file, prefix, true, "")
		for name, content := range map[string]string{"index.html": "<!DOCTYPE html>", "main.js": "// elm"} {
			if err := os.WriteFile(filepath.Join(h.app.assets, name), []byte(content), 0o644); err != nil {
				t.Fatal(err)
			}
		}
		for _, file := range []string{"/", "/main.js"} {
			response, err := http.Get(h.server.URL + prefix + file)
			if err != nil {
				t.Fatal(err)
			}
			response.Body.Close()
			check(t, response.StatusCode == 200, "asset served from the assets directory: "+file)
		}

		config, _ := h.call("GET", "/config.json", "", nil, 200)
		people := objects(config["demo"])
		check(t, len(people) == 6, "config.json lists exactly six demo identities")
		for _, p := range people {
			check(t, strings.HasSuffix(str(p["email"]), "@example.com"), "demo identity address: "+str(p["email"]))
		}
		h.call("POST", "/auth/demo", "", object{"email": "employee0001@example.test"}, 404)
		h.call("POST", "/auth/register", "", object{"name": "Directory Person", "email": "employee0001@example.test", "password": "long enough password"}, 400)

		_, signIn := h.call("POST", "/auth/demo", "", object{"email": "ada@example.com"}, 200)
		setCookie := signIn.Header.Get("Set-Cookie")
		wantPath := "Path=" + prefix + "/"
		if prefix == "" {
			wantPath = "Path=/;"
		}
		check(t, strings.Contains(setCookie, wantPath), "cookie "+wantPath+": "+setCookie)
		check(t, strings.Contains(setCookie, "HttpOnly"), "cookie is HttpOnly")
		cookie := strings.Split(setCookie, ";")[0]
		h.call("GET", "/auth/me", cookie, nil, 200)

		_, signOut := h.call("POST", "/auth/logout", cookie, object{}, 200)
		check(t, strings.Contains(signOut.Header.Get("Set-Cookie"), "Path="+prefix+"/; Max-Age=0"), "sign-out cookie: "+signOut.Header.Get("Set-Cookie"))

		// A session made before a restart is valid after it, on the same database.
		_, again := h.call("POST", "/auth/demo", "", object{"email": "bob@example.com"}, 200)
		cookie = strings.Split(again.Header.Get("Set-Cookie"), ";")[0]
		h.app.store.db.Close()
		restarted := host(t, file, prefix, true, "")
		restarted.call("GET", "/auth/me", cookie, nil, 200)

		// The workplace numbers the frozen browser files assert.
		data, _ := restarted.call("GET", "/api/workplace", restarted.login("ada@example.com"), nil, 200)
		check(t, number(obj(data["stats"])["employees"]) == 5006, "stats.employees is 5006")
		check(t, number(obj(data["stats"])["tasks"]) == 30000, "stats.tasks is 30000")
		check(t, len(objects(data["tasks"])) == 25, "25 tasks per page")
		var engineering int
		if err := restarted.app.store.db.QueryRow("SELECT COUNT(*) FROM work_employees WHERE department='Engineering'").Scan(&engineering); err != nil {
			t.Fatal(err)
		}
		check(t, engineering > 500, "Engineering has more than 500 employees")
	}
}

func TestLegacyRoutesStillAnswer(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "legacy.sqlite"), "/calendar-app", true, "")
	ada := h.login("ada@example.com")
	// One request per legacy route family: unsigned and signed-in status.
	families := []struct {
		method, path string
		body         any
		unsigned     int
		signed       int
	}{
		{"GET", "/healthz", nil, 200, 200},
		{"GET", "/config.json", nil, 200, 200},
		{"GET", "/auth/me", nil, 401, 200},
		{"GET", "/api/users", nil, 401, 200},
		{"GET", "/calendar/v3/users/me/calendarList", nil, 401, 200},
		{"GET", "/calendar/v3/calendars/primary", nil, 401, 200},
		{"GET", "/calendar/v3/calendars/primary/acl", nil, 401, 200},
		{"GET", "/calendar/v3/calendars/primary/events", nil, 401, 200},
		{"GET", "/calendar/v3/calendars/primary/events/nothing-here", nil, 401, 404},
		{"GET", "/api/workplace", nil, 401, 200},
		{"GET", "/api/workplace/people?q=Cleo", nil, 401, 200},
		{"GET", "/api/collaboration", nil, 401, 200},
		{"GET", "/api/connections/google", nil, 401, 200},
		{"POST", "/api/import/google", object{"calendarId": "primary", "items": []any{}}, 401, 200},
		{"GET", "/api/nothing-here", nil, 401, 404},
	}
	for _, f := range families {
		h.call(f.method, f.path, "", f.body, f.unsigned)
		h.call(f.method, f.path, ada, f.body, f.signed)
	}
	// The new routes must not shadow or change the legacy health route.
	body, _ := h.call("GET", "/healthz", "", nil, 200)
	check(t, body["ok"] == true, "legacy healthz still says ok")
}

func TestHealth(t *testing.T) {
	for _, prefix := range []string{"", "/calendar-app"} {
		h := host(t, filepath.Join(t.TempDir(), "health.sqlite"), prefix, false, "")
		body, response := h.call("GET", "/api/health", "", nil, 200)
		check(t, body["status"] == "ok" && body["app"] == "northstar", "health status and app name")
		check(t, number(body["schema"]) == schemaVersion && schemaVersion >= 1, "health schema is the last migration")
		check(t, strings.HasPrefix(response.Header.Get("Content-Type"), "application/json"), "health is JSON")
		check(t, response.Header.Get("Cache-Control") == "no-store", "health is not cached")
	}
}

func TestZoneList(t *testing.T) {
	now := time.Date(2026, 12, 14, 10, 0, 0, 0, time.UTC)
	h := host(t, filepath.Join(t.TempDir(), "zones.sqlite"), "", false, "")
	h.app.now = func() time.Time { return now }
	body, _ := h.call("GET", "/api/zones", "", nil, 200)
	items := objects(body["items"])
	check(t, len(items) >= 50, "at least 50 zones")
	seen := map[string]bool{}
	offsets := map[string]int{}
	for _, z := range items {
		name := str(z["name"])
		check(t, !seen[name], "zone listed once: "+name)
		seen[name] = true
		check(t, str(z["city"]) != "", "zone has a city: "+name)
		offsets[name] = int(number(z["offsetNowMinutes"]))
	}
	for _, name := range []string{"Europe/Oslo", "Europe/Stockholm", "Europe/London", "America/New_York", "UTC"} {
		check(t, seen[name], "site zone listed: "+name)
	}
	check(t, offsets["Europe/Oslo"] == 60 && offsets["America/New_York"] == -300 && offsets["Europe/London"] == 0, "offsets follow the server clock in December")
	h.call("GET", "/api/zones/Not/AZone", "", nil, 404)
}

func TestZoneEras(t *testing.T) {
	h := host(t, filepath.Join(t.TempDir(), "eras.sqlite"), "/calendar-app", false, "")
	body, _ := h.call("GET", "/api/zones/Europe/Oslo", "", nil, 200)
	check(t, body["name"] == "Europe/Oslo" && number(body["default"]) == 60, "Oslo is UTC+1 before the first change")
	eras := objects(body["eras"])
	// 2015-2040: two changes a year for 26 years, give or take the window's edges.
	check(t, len(eras) >= 50 && len(eras) <= 53, "Oslo has about 52 eras")
	for i := 1; i < len(eras); i++ {
		check(t, number(eras[i-1]["start"]) > number(eras[i]["start"]), "eras are newest first")
	}
	want := map[int64]int{
		time.Date(2027, 3, 28, 1, 0, 0, 0, time.UTC).Unix() / 60:  120,
		time.Date(2027, 10, 31, 1, 0, 0, 0, time.UTC).Unix() / 60: 60,
	}
	for _, era := range eras {
		start := int64(number(era["start"]))
		if offset, ok := want[start]; ok {
			check(t, int(number(era["offset"])) == offset, "2027 era has the right offset")
			delete(want, start)
		}
	}
	check(t, len(want) == 0, "Oslo has both 2027 clock changes (28 March and 31 October)")
	// A zone without daylight saving has no eras, a half-hour zone keeps its offset.
	utc, _ := h.call("GET", "/api/zones/UTC", "", nil, 200)
	check(t, len(objects(utc["eras"])) == 0 && number(utc["default"]) == 0, "UTC has no eras")
	kolkata, _ := h.call("GET", "/api/zones/Asia/Kolkata", "", nil, 200)
	check(t, number(kolkata["default"]) == 330, "Kolkata is UTC+5:30")
}

func TestClockFlag(t *testing.T) {
	started := time.Now()
	// A date is 00:00 in Europe/Oslo: winter time, so one hour before UTC midnight.
	now, err := resolveClock("2026-12-14", true, started)
	if err != nil {
		t.Fatal(err)
	}
	got := now().UTC()
	check(t, got.Sub(time.Date(2026, 12, 13, 23, 0, 0, 0, time.UTC)) < time.Minute && !got.Before(time.Date(2026, 12, 13, 23, 0, 0, 0, time.UTC)), "date 2026-12-14 gives 2026-12-13T23:00:00Z, got "+got.Format(time.RFC3339))
	// An RFC 3339 instant is taken as given.
	now, err = resolveClock("2026-12-14T10:00:00+01:00", true, started)
	if err != nil {
		t.Fatal(err)
	}
	got = now().UTC()
	check(t, got.Sub(time.Date(2026, 12, 14, 9, 0, 0, 0, time.UTC)) < time.Minute && !got.Before(time.Date(2026, 12, 14, 9, 0, 0, 0, time.UTC)), "RFC 3339 instant taken as given")
	// The clock advances with real time.
	now, _ = resolveClock("2026-12-14", true, started.Add(-time.Hour))
	check(t, now().UTC().Sub(time.Date(2026, 12, 13, 23, 0, 0, 0, time.UTC)) >= time.Hour, "clock advances from its start")
	// No flag, no change; without --demo the flag is ignored; a bad value is refused.
	if now, err = resolveClock("", false, started); now != nil || err != nil {
		t.Fatal("an empty flag must leave the real clock")
	}
	if now, err = resolveClock("2026-12-14", false, started); now != nil || err != nil {
		t.Fatal("--clock without --demo must change nothing")
	}
	if _, err = resolveClock("tomorrow", true, started); err == nil {
		t.Fatal("a bad --clock value must be refused")
	}
	// And through the real process: one line on stderr, a non-zero exit, nothing started.
	for _, args := range [][]string{{"--demo", "--clock", "not-a-date"}} {
		cmd := exec.Command(os.Args[0], append(args, "--addr", "127.0.0.1:0", "--assets", t.TempDir(), "--db", filepath.Join(t.TempDir(), "x.sqlite"))...)
		cmd.Env = append(os.Environ(), "CALENDAR_TEST_MAIN=1")
		out, err := cmd.CombinedOutput()
		check(t, err != nil && strings.Contains(string(out), "--clock") && !strings.Contains(string(out), "ready"), "refused with a line that names the flag: "+string(out))
	}
	// The clock reaches the zone list.
	h := host(t, filepath.Join(t.TempDir(), "clock.sqlite"), "", false, "")
	h.app.now = func() time.Time { return time.Date(2026, 7, 1, 12, 0, 0, 0, time.UTC) }
	body, _ := h.call("GET", "/api/zones", "", nil, 200)
	for _, z := range objects(body["items"]) {
		if z["name"] == "Europe/Oslo" {
			check(t, number(z["offsetNowMinutes"]) == 120, "Oslo is UTC+2 on the clock's 1 July")
		}
	}
}
