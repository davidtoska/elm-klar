package main

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

// testWrites counts how often the test-only write handlers ran.
var testWrites atomic.Int32

// apiHost starts a demo host with the test-only routes of this file and the table they use.
func apiHost(t *testing.T) *testHost {
	t.Helper()
	h := host(t, filepath.Join(t.TempDir(), "api.sqlite"), "", true, "")
	if _, err := h.app.store.db.Exec(`CREATE TABLE test_things(id INTEGER PRIMARY KEY, name TEXT NOT NULL, status TEXT NOT NULL, day TEXT NOT NULL)`); err != nil {
		t.Fatal(err)
	}
	testWrites.Store(0)
	err := h.app.addRoutes(
		route{kindWrite, "POST", "/api/test/things", "room.manage", func(c *Ctx) (any, error) {
			var in struct {
				Name string `json:"name"`
			}
			if err := c.decode(&in); err != nil {
				return nil, err
			}
			if in.Name == "" {
				p := newProblem(422, "validation", c.say("validation"))
				p.Fields["name"] = "Name is required."
				return nil, p
			}
			testWrites.Add(1)
			res, err := c.tx.Exec("INSERT INTO test_things(name,status,day) VALUES(?,?,?)", in.Name, "open", "2026-12-14")
			if err != nil {
				return nil, err
			}
			id, _ := res.LastInsertId()
			c.status = 201
			return object{"id": id, "name": in.Name}, nil
		}},
		route{kindWrite, "POST", "/api/test/slow", "calendar.write", func(c *Ctx) (any, error) {
			testStarted <- true
			time.Sleep(300 * time.Millisecond)
			var n int
			if err := c.tx.QueryRow("SELECT COUNT(*) FROM test_things").Scan(&n); err != nil {
				return nil, err
			}
			_, err := c.tx.Exec("INSERT INTO test_things(name,status,day) VALUES('slow','open','2026-12-14')")
			return object{"before": n}, err
		}},
		route{kindRead, "GET", "/api/test/things", "calendar.read", func(c *Ctx) (any, error) {
			l := &listSpec{
				columns: "id,name,status,day", from: "test_things", pk: "id",
				sorts:       map[string]string{"name": "name", "day": "day", "id": "id"},
				defaultSort: "id", defaultDir: "asc",
				searchColumns: []string{"name"}, dateColumn: "day",
				filters: map[string]filterSpec{"status": {"status", []string{"open", "done"}}},
			}
			return c.paged(l, func(rows *sql.Rows) (any, error) {
				var id int
				var name, status, day string
				err := rows.Scan(&id, &name, &status, &day)
				return object{"id": id, "name": name, "status": status, "day": day}, err
			})
		}},
	)
	if err != nil {
		t.Fatal(err)
	}
	return h
}

var testStarted = make(chan bool, 4)

// send makes one request with explicit headers and returns the status, JSON body and response.
func (h *testHost) send(method, path, cookie string, headers map[string]string, body string) (int, object, *http.Response) {
	h.t.Helper()
	var reader io.Reader
	if body != "" {
		reader = bytes.NewReader([]byte(body))
	}
	req, err := http.NewRequest(method, h.server.URL+h.prefix+path, reader)
	if err != nil {
		h.t.Fatal(err)
	}
	if cookie != "" {
		req.Header.Set("Cookie", cookie)
	}
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	response, err := http.DefaultClient.Do(req)
	if err != nil {
		h.t.Fatal(err)
	}
	defer response.Body.Close()
	raw, _ := io.ReadAll(response.Body)
	result := object{}
	if strings.HasPrefix(response.Header.Get("Content-Type"), "text/csv") {
		result["csv"] = string(raw)
	} else if len(raw) > 0 {
		if err = json.Unmarshal(raw, &result); err != nil {
			h.t.Fatalf("invalid JSON %s: %v", raw, err)
		}
	}
	return response.StatusCode, result, response
}

func jsonKey(key string) map[string]string {
	return map[string]string{"Content-Type": "application/json", "Idempotency-Key": key}
}

func (h *testHost) count(query string, args ...any) int {
	h.t.Helper()
	var n int
	if err := h.app.store.db.QueryRow(query, args...).Scan(&n); err != nil {
		h.t.Fatal(err)
	}
	return n
}

// legacyV1SQL is the schema of the database before N4a (store.go at c06d456).
const legacyV1SQL = `PRAGMA journal_mode=WAL;
CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE users (email TEXT PRIMARY KEY, record TEXT NOT NULL CHECK(json_valid(record)));
CREATE TABLE calendars (id TEXT PRIMARY KEY, record TEXT NOT NULL CHECK(json_valid(record)));
CREATE TABLE events (calendar_id TEXT NOT NULL, id TEXT NOT NULL, record TEXT NOT NULL CHECK(json_valid(record)), PRIMARY KEY(calendar_id,id));
CREATE TABLE preferences (email TEXT NOT NULL, calendar_id TEXT NOT NULL, record TEXT NOT NULL CHECK(json_valid(record)), PRIMARY KEY(email,calendar_id));
CREATE TABLE sessions (token TEXT PRIMARY KEY, email TEXT NOT NULL);
CREATE TABLE idempotency (key TEXT PRIMARY KEY, scope TEXT NOT NULL, status INTEGER NOT NULL, body TEXT NOT NULL, at TEXT NOT NULL);
INSERT INTO metadata VALUES('initialized','1');
INSERT INTO users VALUES('old@example.com','{"name":"Old","email":"old@example.com","salt":"","hash":"","timeZone":"UTC"}');
INSERT INTO calendars VALUES('old-cal','{"id":"old-cal","summary":"Old","acl":[],"timeZone":"UTC"}');
INSERT INTO events VALUES('old-cal','e1','{"id":"e1","summary":"Kept"}');
INSERT INTO idempotency VALUES('k','s',200,'{}','2026-01-01T00:00:00Z');`

func TestMigrationsFromLegacyDatabase(t *testing.T) {
	file := filepath.Join(t.TempDir(), "legacy.sqlite")
	raw, err := sql.Open("sqlite", file)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = raw.Exec(legacyV1SQL); err != nil {
		t.Fatal(err)
	}
	raw.Close()
	h := host(t, file, "", false, "")
	for _, table := range []string{"schema_migrations", "audit_log", "api_idempotency", "saved_views", "user_settings"} {
		check(t, h.count("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name=?", table) == 1, "table exists: "+table)
	}
	check(t, h.count("SELECT COUNT(*) FROM users WHERE email='old@example.com'") == 1, "legacy user kept")
	check(t, h.count("SELECT COUNT(*) FROM events WHERE id='e1'") == 1, "legacy event kept")
	check(t, h.count("SELECT COUNT(*) FROM idempotency") == 1, "legacy idempotency table kept")
	check(t, h.count("SELECT COUNT(*) FROM schema_migrations") == 17 && h.count("SELECT MAX(version) FROM schema_migrations") == 17, "versions 1 to 17 recorded")
	check(t, schemaVersion == 17, "schemaVersion is the length of the list plus the legacy version")
	body, _ := h.call("GET", "/api/health", "", nil, 200)
	check(t, number(body["schema"]) == 17, "health reports the last migration")
	h.call("GET", "/healthz", "", nil, 200)
}

func TestMigrationsAreIdempotent(t *testing.T) {
	file := filepath.Join(t.TempDir(), "twice.sqlite")
	var first string
	for i := 0; i < 2; i++ {
		s, err := openStore(file)
		if err != nil {
			t.Fatal(err)
		}
		s.seedSize = "small"
		if err = s.initialize("", true); err != nil {
			t.Fatal(err)
		}
		var rows int
		var stamps string
		if err = s.db.QueryRow("SELECT COUNT(*), group_concat(applied_at) FROM schema_migrations").Scan(&rows, &stamps); err != nil {
			t.Fatal(err)
		}
		check(t, rows == 17, "seventeen migration rows")
		if i == 0 {
			first = stamps
		} else {
			check(t, stamps == first, "a second open applies nothing and rewrites nothing")
		}
		s.db.Close()
	}
}

func TestEveryWriteNeedsItsPermission(t *testing.T) {
	h := apiHost(t)
	// frida becomes the facilities role: the workplace accepts it as a role value.
	if _, err := h.app.store.db.Exec("UPDATE work_employees SET role='facilities' WHERE email='frida@example.com'"); err != nil {
		t.Fatal(err)
	}
	people := map[string]string{"admin": "ada@example.com", "manager": "bob@example.com", "employee": "cleo@example.com", "auditor": "evan@example.com", "facilities": "frida@example.com"}
	cookies := map[string]string{}
	for role, email := range people {
		cookies[role] = h.login(email)
	}
	walked := 0
	for _, rt := range h.app.routes() {
		if rt.kind == kindRead || rt.permission == permNone || rt.permission == permSignedIn {
			continue
		}
		walked++
		path := strings.NewReplacer("{name...}", "x", "{id}", "x").Replace(rt.pattern)
		before := fmt.Sprint(h.count("SELECT COUNT(*) FROM test_things"), h.count("SELECT COUNT(*) FROM audit_log"), h.count("SELECT COUNT(*) FROM api_idempotency"), testWrites.Load())
		status, body, _ := h.send(rt.method, path, "", jsonKey("anon"), `{"name":"n"}`)
		check(t, status == 401 && body["code"] == "unauthenticated", "no session is 401 on "+rt.pattern)
		denied := 0
		for _, role := range organisationRoles {
			if roleHolds(role, rt.permission) {
				continue
			}
			denied++
			status, body, _ = h.send(rt.method, path, cookies[role], jsonKey("deny-"+role), `{"name":"n"}`)
			check(t, status == 403 && body["code"] == "forbidden", fmt.Sprintf("%s without %s is 403 on %s (got %d)", role, rt.permission, rt.pattern, status))
		}
		check(t, denied > 0, "every test route has a role without its permission: "+rt.pattern)
		after := fmt.Sprint(h.count("SELECT COUNT(*) FROM test_things"), h.count("SELECT COUNT(*) FROM audit_log"), h.count("SELECT COUNT(*) FROM api_idempotency"), testWrites.Load())
		check(t, before == after, "a refused write changes nothing: "+rt.pattern)
	}
	check(t, walked >= 2, "the walk met the test-only write routes")
	// A role that holds the permission succeeds (facilities hold room.manage).
	status, _, _ := h.send("POST", "/api/test/things", cookies["facilities"], jsonKey("ok-1"), `{"name":"n"}`)
	check(t, status == 201, "facilities may manage rooms")
	check(t, len(permissionRoles) == 17, "section 2 names 17 permissions")
	for name, roles := range permissionRoles {
		check(t, contains(roles, "admin"), "admin holds "+name)
	}
}

func TestIdempotentReplayAndReuse(t *testing.T) {
	h := apiHost(t)
	ada, bob := h.login("ada@example.com"), h.login("bob@example.com")
	// no key, wrong media type
	status, body, _ := h.send("POST", "/api/test/things", ada, map[string]string{"Content-Type": "application/json"}, `{"name":"a"}`)
	check(t, status == 400 && body["code"] == "idempotencyKeyRequired", "a missing key is 400")
	status, body, _ = h.send("POST", "/api/test/things", ada, map[string]string{"Idempotency-Key": "k0"}, `{"name":"a"}`)
	check(t, status == 415 && body["code"] == "unsupportedMedia", "a write that is not JSON is 415")
	check(t, h.count("SELECT COUNT(*) FROM test_things") == 0, "nothing stored yet")
	// a failed validation stores nothing, the key can be used again
	auditBefore := h.count("SELECT COUNT(*) FROM audit_log")
	status, body, _ = h.send("POST", "/api/test/things", ada, jsonKey("k1"), `{"name":""}`)
	fields, _ := body["fields"].(map[string]any)
	check(t, status == 422 && fields["name"] != nil, "validation lists the field")
	check(t, h.count("SELECT COUNT(*) FROM api_idempotency") == 0 && h.count("SELECT COUNT(*) FROM audit_log") == auditBefore, "a failed request stores nothing")
	status, body, _ = h.send("POST", "/api/test/things", ada, jsonKey("k1"), `{"name":"a"}`)
	check(t, status == 201 && body["name"] == "a", "same key after a failure runs")
	// replay
	status, again, response := h.send("POST", "/api/test/things", ada, jsonKey("k1"), `{"name":"a"}`)
	check(t, status == 201 && response.Header.Get("Idempotent-Replay") == "true", "replay answers the stored status with the header")
	check(t, fmt.Sprint(again) == fmt.Sprint(body), "replay returns the same body")
	check(t, h.count("SELECT COUNT(*) FROM test_things") == 1 && testWrites.Load() == 1, "replay writes nothing")
	check(t, h.count("SELECT COUNT(*) FROM audit_log") == auditBefore+1, "one audit row for the change (the wrapper wrote the generic one)")
	// reuse with another body
	status, body, _ = h.send("POST", "/api/test/things", ada, jsonKey("k1"), `{"name":"b"}`)
	check(t, status == 422 && body["code"] == "idempotencyKeyReused", "same key, other body is 422")
	// the key is per user
	status, _, response = h.send("POST", "/api/test/things", bob, jsonKey("k1"), `{"name":"a"}`)
	check(t, status == 403, "bob has no room.manage")
	if _, err := h.app.store.db.Exec("UPDATE work_employees SET role='facilities' WHERE email='bob@example.com'"); err != nil {
		t.Fatal(err)
	}
	status, _, response = h.send("POST", "/api/test/things", bob, jsonKey("k1"), `{"name":"a"}`)
	check(t, status == 201 && response.Header.Get("Idempotent-Replay") == "", "another user's key is independent")
	// an unknown field is a 400
	status, body, _ = h.send("POST", "/api/test/things", ada, jsonKey("k2"), `{"name":"a","surprise":1}`)
	check(t, status == 400 && body["code"] == "badRequest", "unknown fields are refused")
	// Norwegian message through c.say
	status, body, _ = h.send("POST", "/api/test/things", ada, map[string]string{"Content-Type": "application/json", "Accept-Language": "nb"}, `{}`)
	check(t, status == 400 && strings.Contains(fmt.Sprint(body["message"]), "Idempotency-Key-header"), "the message is Norwegian for nb")
}

func TestReadDuringOpenWriteDoesNotHang(t *testing.T) {
	h := apiHost(t)
	ada := h.login("ada@example.com")
	done := make(chan int, 1)
	go func() {
		status, _, _ := h.send("POST", "/api/test/slow", ada, jsonKey("slow-1"), `{}`)
		done <- status
	}()
	select {
	case <-testStarted:
	case <-time.After(2 * time.Second):
		t.Fatal("the slow write never started")
	}
	began := time.Now()
	client := &http.Client{Timeout: 2 * time.Second}
	response, err := client.Get(h.server.URL + "/api/health")
	if err != nil {
		t.Fatalf("a read during an open write did not answer within 2 s: %v", err)
	}
	response.Body.Close()
	check(t, response.StatusCode == 200, "the read answers 200")
	check(t, time.Since(began) < 2*time.Second, "the read finished inside the deadline")
	select {
	case status := <-done:
		check(t, status == 200, "the write finished")
	case <-time.After(2 * time.Second):
		t.Fatal("the write never finished")
	}
}

func seedThings(t *testing.T, h *testHost) {
	t.Helper()
	for i := 1; i <= 60; i++ {
		status := "open"
		if i%3 == 0 {
			status = "done"
		}
		name := fmt.Sprintf("thing %02d", i)
		if i == 7 {
			name = "100% done"
		}
		if i == 8 {
			name = "a_b"
		}
		day := fmt.Sprintf("2026-12-%02d", 1+i%28)
		if _, err := h.app.store.db.Exec("INSERT INTO test_things(name,status,day) VALUES(?,?,?)", name, status, day); err != nil {
			t.Fatal(err)
		}
	}
}

func TestListContractRejectsUnknownSort(t *testing.T) {
	h := apiHost(t)
	seedThings(t, h)
	ada := h.login("ada@example.com")
	body, _ := h.call("GET", "/api/test/things", ada, nil, 200)
	check(t, number(body["total"]) == 60 && number(body["page"]) == 1 && number(body["pageSize"]) == 25 && len(body["items"].([]any)) == 25, "defaults: page 1, 25 of 60")
	second, _ := h.call("GET", "/api/test/things?page=2&sort=name&dir=desc", ada, nil, 200)
	first, _ := h.call("GET", "/api/test/things?page=1&sort=name&dir=desc", ada, nil, 200)
	seen := map[any]bool{}
	for _, it := range first["items"].([]any) {
		seen[it.(object)["id"]] = true
	}
	for _, it := range second["items"].([]any) {
		check(t, !seen[it.(object)["id"]], "pages share no row")
	}
	check(t, first["items"].([]any)[0].(object)["name"] == "thing 60", "descending by name")
	filtered, _ := h.call("GET", "/api/test/things?status=done&from=2026-12-01&to=2026-12-31&pageSize=200", ada, nil, 200)
	check(t, number(filtered["total"]) == 20, "status filter over 60 rows with every third done")
	for _, query := range []string{"sort=nope", "sort=password", "dir=sideways", "page=0", "page=x", "pageSize=201", "pageSize=0", "from=2026-13-40", "to=yesterday", "status=archived"} {
		status, problem, _ := h.send("GET", "/api/test/things?"+query, ada, nil, "")
		check(t, status == 422 && problem["code"] == "validation", "422 for "+query)
		fields, _ := problem["fields"].(map[string]any)
		name := strings.SplitN(query, "=", 2)[0]
		check(t, fields[name] != nil, "the parameter name is in fields: "+name)
	}
	status, problem, _ := h.send("GET", "/api/test/things", "", nil, "")
	check(t, status == 401 && problem["code"] == "unauthenticated", "lists need a session")
}

func TestListInjectionAttempts(t *testing.T) {
	h := apiHost(t)
	seedThings(t, h)
	ada := h.login("ada@example.com")
	users := h.count("SELECT COUNT(*) FROM users")
	attempts := []struct {
		query string
		want  int // expected status
		total int // expected total when 200
	}{
		{"sort=id;DROP%20TABLE%20users", 422, 0},
		{"sort=id%20DESC;DROP%20TABLE%20users--", 422, 0},
		{"q=%25'%20OR%201%3D1%20--", 200, 0},
		{"q='%20OR%20'1'%3D'1", 200, 0},
		{"status=a'%20OR%20'1'%3D'1", 422, 0},
		{"dir=asc;DROP%20TABLE%20users", 422, 0},
		{"from=2026-12-01'%20OR%20'1'='1", 422, 0},
		{"pageSize=1;DROP%20TABLE%20users", 422, 0},
		{"q=%25", 200, 1}, // a literal percent sign: only "100% done"
		{"q=_", 200, 1},   // a literal underscore: only "a_b"
		{"q=thing%2005", 200, 1},
	}
	for _, a := range attempts {
		status, body, _ := h.send("GET", "/api/test/things?"+a.query, ada, nil, "")
		check(t, status == a.want, fmt.Sprintf("%s: status %d, want %d", a.query, status, a.want))
		if status == 200 {
			check(t, number(body["total"]) == a.total, fmt.Sprintf("%s: total %v, want %d", a.query, body["total"], a.total))
		}
	}
	check(t, h.count("SELECT COUNT(*) FROM users") == users, "the users table is still there")
	check(t, h.count("SELECT COUNT(*) FROM test_things") == 60, "the list table is still there")
}
