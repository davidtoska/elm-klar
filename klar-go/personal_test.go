package klar

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"
)

// personalHarness is the test application with all three parts on, signed in as Ada (1).
func personalHarness(t *testing.T) *harness {
	t.Helper()
	h := newHarness(t)
	h.app.ServePreferences(map[string][]string{"zone": {"browser", "utc"}})
	h.app.ServeViews("orders", "absence-log")
	h.app.ServeNotifications()
	h.signIn("ada@example.com")
	return h
}

var keys int

// change is call with an Idempotency-Key no other call has.
func (h *harness) change(method, path, body string, headers ...string) answer {
	h.t.Helper()
	keys++
	return h.call(method, path, body, append([]string{"Idempotency-Key", "p-" + strconv.Itoa(keys)}, headers...)...)
}

func (h *harness) exec(query string, args ...any) {
	h.t.Helper()
	db := h.app.DB
	if h.other != nil {
		db = h.other.DB
	}
	if _, err := db().Exec(query, args...); err != nil {
		h.t.Fatal(err)
	}
}

func (a answer) field(name string) string {
	fields, _ := a.json["fields"].(map[string]any)
	text, _ := fields[name].(string)
	return text
}

func (a answer) isBody(t *testing.T, want string) {
	t.Helper()
	if a.status != 200 || strings.TrimSpace(a.body) != want {
		t.Fatalf("got %d %s\nwant 200 %s", a.status, a.body, want)
	}
}

func mustPanic(t *testing.T, name string, f func()) {
	t.Helper()
	defer func() {
		if recover() == nil {
			t.Errorf("%s did not panic", name)
		}
	}()
	f()
}

func TestPreferences(t *testing.T) {
	h := personalHarness(t)
	const path = "/api/preferences"
	rows := func() int { return h.count(`SELECT count(*) FROM klar_preferences`) }
	audits := func() int { return h.count(`SELECT count(*) FROM klar_audit WHERE action<>'auth.login'`) }

	// Nothing sent and nothing stored: nothing happens.
	h.change("PUT", path, `{}`).isBody(t, `{}`)
	if rows() != 0 || audits() != 0 {
		t.Fatalf("an empty PUT left %d rows and %d audit rows", rows(), audits())
	}
	h.change("PUT", path, `{"mode":"dark"}`).isBody(t, `{"mode":"dark"}`)
	h.change("PUT", path, `{"zone":"utc","mode":"light"}`).isBody(t, `{"mode":"light","zone":"utc"}`)
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='preferences.update' AND entity='preferences' AND entity_id=1 AND user_id=1
		AND summary='Preferences changed' AND detail='{"changes":[{"field":"mode","from":"dark","to":"light"},{"field":"zone","from":"","to":"utc"}]}'`); n != 1 {
		t.Fatal("no audit row of the second PUT")
	}
	// The same again, under a new key, changes nothing.
	before := audits()
	h.change("PUT", path, `{"mode":"light"}`).isBody(t, `{"mode":"light","zone":"utc"}`)
	if audits() != before {
		t.Fatal("a PUT that changes nothing wrote an audit row")
	}

	for _, body := range []string{``, `null`, `[]`, `"dark"`, `{"mode":"dark","theme":"x"}`, `{"":"x"}`, `{"Mode":"dark"}`} {
		h.change("PUT", path, body).expect(t, 400, "badRequest")
	}
	a := h.change("PUT", path, `{"mode":"sepia","density":7,"locale":null,"zone":"utc"}`)
	a.expect(t, 422, "validation")
	if a.field("mode") != "Choose one of: light, dark, system." || a.field("density") != "Choose one of: compact, normal, comfortable." ||
		a.field("locale") != "Choose one of: en, nb." || a.field("zone") != "" {
		t.Fatalf("fields %s", a.body)
	}
	if a = h.change("PUT", path, `{"locale":"de"}`, "Accept-Language", "nb"); a.field("locale") != "Velg en av: en, nb." {
		t.Fatalf("Norwegian: %s", a.body)
	}
	// An unknown key wins over a wrong value, and neither stores the good part.
	h.change("PUT", path, `{"mode":"sepia","x":"y"}`).expect(t, 400, "badRequest")
	h.change("PUT", path, `{"zone":"browser","mode":"sepia"}`).expect(t, 422, "validation")
	h.change("PUT", path, `{}`).isBody(t, `{"mode":"light","zone":"utc"}`)

	// An ordinary change: key, origin, session.
	h.call("PUT", path, `{"mode":"dark"}`).expect(t, 400, "idempotencyKeyRequired")
	h.change("PUT", path, `{"mode":"dark"}`, "Origin", "https://evil.test").expect(t, 403, "forbidden")
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='request.write'`); n != 0 {
		t.Fatalf("%d rows request.write", n)
	}
	h.cookie = nil
	h.change("PUT", path, `{"mode":"dark"}`).expect(t, 401, "unauthenticated")
}

func TestCtxPreferences(t *testing.T) {
	h := personalHarness(t)
	read := func(c *Ctx[*user]) (any, error) { return c.Preferences() }
	h.app.Route("GET /api/mine", SignedIn, read)
	h.app.Route("GET /api/open", Anyone, read)
	h.app.Route("GET /api/changed", SignedIn, func(c *Ctx[*user]) (any, error) {
		p, err := c.Preferences()
		if p != nil {
			p["mode"] = "mine"
		}
		return p, err
	})
	h.app.Query("POST /api/become", SignedIn, func(c *Ctx[*user]) (any, error) {
		if err := c.SignIn(2); err != nil {
			return nil, err
		}
		return c.Preferences()
	})
	h.call("GET", "/api/mine", "").isBody(t, `null`)
	for stored, want := range map[string]string{
		`{"mode":"dark","zone":"utc"}`:                            `{"mode":"dark","zone":"utc"}`,
		`{"mode":"sepia","zone":"utc","old":"x","density":["a"]}`: `{"zone":"utc"}`,
		`{}`:             `{}`,
		`{"mode":"dark"`: `null`,
		`null`:           `null`,
		`["dark"]`:       `null`,
	} {
		h.exec(`INSERT OR REPLACE INTO klar_preferences(user_id,json) VALUES(1,?)`, stored)
		h.call("GET", "/api/mine", "").isBody(t, want)
	}
	h.exec(`UPDATE klar_preferences SET json='{"mode":"dark"}'`)
	h.call("GET", "/api/changed", "").isBody(t, `{"mode":"mine"}`)
	h.call("GET", "/api/mine", "").isBody(t, `{"mode":"dark"}`)
	h.exec(`INSERT INTO klar_preferences(user_id,json) VALUES(2,'{"mode":"light"}')`)
	h.call("POST", "/api/become", `{}`).isBody(t, `{"mode":"light"}`)
	h.cookie = nil
	h.call("GET", "/api/open", "").isBody(t, `null`)

	// A stored text that is no object is replaced by the next PUT.
	h.exec(`UPDATE klar_preferences SET json='broken'`)
	h.signIn("ada@example.com")
	h.change("PUT", "/api/preferences", `{"mode":"dark"}`).isBody(t, `{"mode":"dark"}`)
	h.call("GET", "/api/mine", "").isBody(t, `{"mode":"dark"}`)

	plain := newHarness(t)
	plain.app.Route("GET /api/mine", Public, func(c *Ctx[*user]) (any, error) {
		_, err := c.Preferences()
		return fmt.Sprint(err), nil
	})
	if a := plain.call("GET", "/api/mine", ""); !strings.Contains(a.body, "ServePreferences") {
		t.Fatalf("without ServePreferences: %s", a.body)
	}
}

func TestStoredLanguage(t *testing.T) {
	h := personalHarness(t)
	routes := func() {
		h.app.Route("GET /api/hello", SignedIn, func(c *Ctx[*user]) (any, error) { return c.Say("Hello", "Hei"), nil })
		h.app.Route("GET /api/open", Anyone, func(c *Ctx[*user]) (any, error) { return c.Say("Hello", "Hei"), nil })
		h.app.Route("GET /api/hello.txt", SignedIn, func(c *Ctx[*user]) (any, error) {
			return File{Name: "x.txt", Type: "text/plain", Body: []byte(c.Say("Hello", "Hei"))}, nil
		})
		h.app.Route("GET /api/refused", SignedIn, func(c *Ctx[*user]) (any, error) { return nil, c.NotFound() })
		h.app.Query("POST /api/become/{id}", SignedIn, func(c *Ctx[*user]) (any, error) {
			id, err := c.PathID("id")
			if err != nil {
				return nil, err
			}
			err = c.SignIn(id)
			var p *Problem
			if err != nil && !errors.As(err, &p) {
				return nil, err
			}
			return c.Say("Hello", "Hei"), nil
		})
	}
	routes()
	check := func(a answer, status int, lang, text string) {
		t.Helper()
		if a.status != status || a.header.Get("Content-Language") != lang || !strings.Contains(a.body, text) {
			t.Fatalf("got %d %q %s, want %d %q %s", a.status, a.header.Get("Content-Language"), a.body, status, lang, text)
		}
	}
	check(h.call("GET", "/api/hello", "", "Accept-Language", "nb"), 200, "nb", "Hei") // nothing stored
	h.change("PUT", "/api/preferences", `{"mode":"dark"}`)
	check(h.call("GET", "/api/hello", "", "Accept-Language", "nb"), 200, "nb", "Hei") // a row without a locale
	check(h.change("PUT", "/api/preferences", `{"locale":"nb"}`, "Accept-Language", "en"), 200, "nb", `"nb"`)
	check(h.call("GET", "/api/hello", "", "Accept-Language", "en"), 200, "nb", "Hei")
	check(h.call("GET", "/api/open", "", "Accept-Language", "en"), 200, "nb", "Hei")
	check(h.call("GET", "/api/hello.txt", "", "Accept-Language", "en"), 200, "nb", "Hei")
	check(h.call("GET", "/api/refused", "", "Accept-Language", "en"), 404, "nb", "Posten finnes ikke")
	check(h.call("GET", "/api/health", "", "Accept-Language", "en"), 200, "en", "orders") // Public reads no session

	// SignIn takes the new user's, and the sign-in route answers in it.
	h.exec(`INSERT INTO klar_preferences(user_id,json) VALUES(2,'{"locale":"en"}')`)
	check(h.call("POST", "/api/become/2", `{}`, "Accept-Language", "nb"), 200, "en", "Hello")
	h.cookie = nil
	check(h.call("POST", "/api/session", `{"email":"ada@example.com","password":"secret"}`, "Accept-Language", "en"), 200, "nb", "Ada")

	// An ended session on an Anyone route leaves the header.
	good := *h.cookie
	h.exec(`UPDATE users SET active=0 WHERE id=1`)
	check(h.call("GET", "/api/open", "", "Accept-Language", "en"), 200, "en", "Hello")
	h.exec(`UPDATE users SET active=1 WHERE id=1`)
	h.cookie = &good

	// A SignIn that is refused gives the first user's language back.
	h.reopen(func(cfg *Config[*user]) {
		cfg.SessionPolicy = func(c *Ctx[*user]) error {
			if c.User.ID == 2 {
				return c.Fail(403, "no", "No.", "Nei.")
			}
			return nil
		}
	})
	h.app.ServePreferences(nil)
	routes()
	check(h.call("POST", "/api/become/2", `{}`, "Accept-Language", "en"), 200, "nb", "Hei")
}

func TestViews(t *testing.T) {
	h := personalHarness(t)
	const path = "/api/saved-views/orders"
	h.call("GET", path, "").isBody(t, `{"views":null,"default":null}`)
	sent := `{"views":[{"v":1,"name":"Mine","n":12345678901234567890},{"name":"Mine"}],"default":"late"}`
	h.change("PUT", path, sent).isBody(t, sent)
	h.call("GET", path, "").isBody(t, sent)
	h.call("GET", "/api/saved-views/absence-log", "").isBody(t, `{"views":null,"default":null}`)
	h.change("PUT", path, `{"views":[]}`).isBody(t, `{"views":[],"default":null}`)
	h.call("GET", path, "").isBody(t, `{"views":[],"default":null}`)
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='savedViews.update' AND entity='savedViews' AND entity_id=0 AND user_id=1 AND summary='Saved views changed: orders' AND detail='{}'`); n != 2 {
		t.Fatalf("%d audit rows", n)
	}

	h.call("GET", "/api/saved-views/other", "").expect(t, 404, "notFound")
	h.change("PUT", "/api/saved-views/other", `{"views":[]}`).expect(t, 404, "notFound")

	views := func(n int, name string) string {
		return `{"views":[` + strings.TrimSuffix(strings.Repeat(`{"name":"`+name+`"},`, n), ",") + `]}`
	}
	for body, text := range map[string]string{
		`{}`:             "Send a list of views.",
		`{"views":null}`: "Send a list of views.",
		`{"views":{}}`:   "Send a list of views.",
		views(101, "x"):  "At most 100 views.",
		views(1, strings.Repeat("x", maxViewBytes)): "The views take too much space.",
		`{"views":[{"name":"a"},3]}`:                "A view needs a name.",
		`{"views":[null]}`:                          "A view needs a name.",
		`{"views":[{"name":" "}]}`:                  "A view needs a name.",
		`{"views":[{"name":7}]}`:                    "A view needs a name.",
		`{"views":[{"rule":"x"}]}`:                  "A view needs a name.",
	} {
		a := h.change("PUT", path, body)
		a.expect(t, 422, "validation")
		if a.field("views") != text {
			t.Errorf("%.60s: %q, want %q", body, a.field("views"), text)
		}
	}
	h.change("PUT", path, views(100, "x")).expect(t, 200, "")
	h.change("PUT", path, views(1, strings.Repeat("x", maxViewBytes-len(`[{"name":""}]`)))).expect(t, 200, "")
	for text, body := range map[string]string{
		"Høyst 100 visninger.":          views(101, "x"),
		"Visningene tar for mye plass.": views(1, strings.Repeat("x", maxViewBytes)),
		"En visning trenger et navn.":   `{"views":[{}]}`,
	} {
		if a := h.change("PUT", path, body, "Accept-Language", "nb"); a.field("views") != text {
			t.Errorf("got %s, want %s", a.body, text)
		}
	}
	h.change("PUT", path, `{"views":[],"default":"`+strings.Repeat("å", 200)+`"}`).expect(t, 200, "")
	if a := h.change("PUT", path, `{"views":[],"default":"`+strings.Repeat("å", 201)+`"}`); a.status != 422 || a.field("default") == "" {
		t.Fatalf("a long default: %d %s", a.status, a.body)
	}
	h.change("PUT", path, `{"views":[],"more":1}`).expect(t, 400, "badRequest")

	// Another person has their own.
	h.signIn("carl@example.com")
	h.call("GET", path, "").isBody(t, `{"views":null,"default":null}`)
	// A text that is no array (a migration's) reads as never saved.
	h.exec(`INSERT INTO klar_saved_views(user_id,list,views) VALUES(2,'orders','{"a"')`)
	h.call("GET", path, "").isBody(t, `{"views":null,"default":null}`)
	h.cookie = nil
	h.call("GET", path, "").expect(t, 401, "unauthenticated")
	h.change("PUT", path, `{"views":[]}`).expect(t, 401, "unauthenticated")
}

// The client sends each of these again with a new key when an answer was lost, and the first
// may have gone through: the repeat answers as the first and leaves no trace in the log.
func TestPressedTwice(t *testing.T) {
	h := personalHarness(t)
	h.exec(`INSERT INTO klar_notifications(id,user_id,at,kind) VALUES(1,1,'2026-12-01T00:00:00Z','a'),(2,1,'2026-12-01T00:00:00Z','b')`)
	audits := func() int { return h.count(`SELECT count(*) FROM klar_audit WHERE action<>'auth.login'`) }
	const views = "/api/saved-views/orders"
	for _, press := range []struct {
		method, path, body string
		rows               int // the audit rows of the first press
	}{
		{"PUT", "/api/preferences", `{"mode":"dark","locale":"nb"}`, 1},
		{"PUT", views, `{"views":[],"default":null}`, 1}, // never saved, then saved as empty
		{"PUT", views, `{"views":[{"name":"Mine"}],"default":null}`, 1},
		{"PUT", views, `{"views":[{"name":"Mine"}],"default":"late"}`, 1}, // the default alone
		{"PUT", views, `{"views":[{"name":"Mine"}],"default":"open"}`, 1},
		{"PUT", views, `{"views":[{"name":"Mine","note":"x"}],"default":"open"}`, 1},
		{"PUT", views, `{"views":[{"name":"Mine","note":"x"}],"default":null}`, 1},
		{"POST", "/api/notifications/read", `{"ids":[1]}`, 0},
		{"POST", "/api/notifications/dismiss", `{"ids":[2]}`, 0},
	} {
		before := audits()
		first := h.change(press.method, press.path, press.body)
		first.expect(t, 200, "")
		if n := audits() - before; n != press.rows {
			t.Errorf("%s %s: the first press wrote %d audit rows, want %d", press.path, press.body, n, press.rows)
		}
		before = audits()
		h.change(press.method, press.path, press.body).isBody(t, strings.TrimSpace(first.body))
		if n := audits() - before; n != 0 {
			t.Errorf("%s %s: the second press wrote %d audit rows", press.path, press.body, n)
		}
	}
	h.call("GET", views, "").isBody(t, `{"views":[{"name":"Mine","note":"x"}],"default":null}`)
}

func noticeIDs(t *testing.T, a answer) (ids []int64, unread int) {
	t.Helper()
	if a.status != 200 {
		t.Fatalf("got %d %s", a.status, a.body)
	}
	var in struct {
		Items  []struct{ ID int64 }
		Unread int
	}
	if err := json.Unmarshal([]byte(a.body), &in); err != nil {
		t.Fatal(err)
	}
	for _, item := range in.Items {
		ids = append(ids, item.ID)
	}
	return ids, in.Unread
}

func idsBody(ids []int64) string {
	raw, _ := json.Marshal(map[string][]int64{"ids": ids})
	return string(raw)
}

func TestInbox(t *testing.T) {
	h := personalHarness(t)
	h.app.Route("GET /api/changes", Anyone, func(c *Ctx[*user]) (any, error) {
		count, newest, err := c.Unread()
		return []int64{int64(count), newest}, err
	})
	const path = "/api/notifications"
	h.call("GET", path, "").isBody(t, `{"items":[],"unread":0}`)
	h.call("GET", "/api/changes", "").isBody(t, `[0,0]`)
	at := time.UnixMilli(1766818800000)
	send := func(n Notification, users ...int64) {
		t.Helper()
		if err := Notify(h.app.DB(), at, n, users...); err != nil {
			t.Fatal(err)
		}
	}
	send(Notification{Kind: "bill.rejected", Entity: "bill", EntityID: 12, Params: map[string]any{"number": "B-12", "sum": 12.5, "late": true, "none": nil}}, 1, 2)
	send(Notification{Kind: "plain"}, 1)
	h.call("GET", path, "").isBody(t, `{"items":[{"id":3,"at":1766818800000,"kind":"plain","params":{},"entity":"","entityId":0,"unread":true},`+
		`{"id":1,"at":1766818800000,"kind":"bill.rejected","params":{"late":true,"number":"B-12","sum":12.5},"entity":"bill","entityId":12,"unread":true}],"unread":2}`)
	h.call("GET", "/api/changes", "").isBody(t, `[2,3]`)

	// Another person's id, an unknown one and none at all change nothing.
	for _, body := range []string{`{"ids":[2,99,-1]}`, `{"ids":[]}`, `{}`} {
		for _, what := range []string{"/read", "/dismiss"} {
			if ids, unread := noticeIDs(t, h.change("POST", path+what, body)); !slices.Equal(ids, []int64{3, 1}) || unread != 2 {
				t.Fatalf("%s %s: %v %d", what, body, ids, unread)
			}
		}
	}
	if n := h.count(`SELECT count(*) FROM klar_notifications WHERE read_at IS NOT NULL OR dismissed_at IS NOT NULL`); n != 0 {
		t.Fatalf("%d rows touched", n)
	}

	// Reading keeps the first moment; dismissing reads too, and keeps it as well.
	first := stamp(h.now)
	if ids, unread := noticeIDs(t, h.change("POST", path+"/read", `{"ids":[1]}`)); len(ids) != 2 || unread != 1 {
		t.Fatalf("read: %v %d", ids, unread)
	}
	h.now = h.now.Add(time.Hour)
	h.change("POST", path+"/read", `{"ids":[1]}`)
	if ids, unread := noticeIDs(t, h.change("POST", path+"/dismiss", `{"ids":[1,3]}`)); len(ids) != 0 || unread != 0 {
		t.Fatalf("dismiss: %v %d", ids, unread)
	}
	if n := h.count(`SELECT count(*) FROM klar_notifications WHERE id=1 AND read_at=? AND dismissed_at=?`, first, stamp(h.now)); n != 1 {
		t.Fatal("dismissing changed read_at")
	}
	if n := h.count(`SELECT count(*) FROM klar_notifications WHERE id=3 AND read_at=dismissed_at`); n != 1 {
		t.Fatal("dismissing did not read")
	}
	h.call("GET", "/api/changes", "").isBody(t, `[0,0]`)

	h.change("POST", path+"/read", `{"ids":["1"]}`).expect(t, 400, "badRequest")
	h.change("POST", path+"/read", `{"all":true}`).expect(t, 400, "badRequest")
	for _, what := range []string{"/read", "/dismiss"} {
		h.change("POST", path+what, idsBody(make([]int64, 500))).expect(t, 200, "")
		a := h.change("POST", path+what, idsBody(make([]int64, 501)))
		if a.status != 422 || a.field("ids") == "" {
			t.Fatalf("501 ids: %d %s", a.status, a.body)
		}
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action<>'auth.login'`); n != 0 {
		t.Fatalf("%d audit rows", n)
	}

	// Params that are no JSON object.
	for _, params := range []string{``, `[1]`, `"x"`, `null`, `{"a":`} {
		h.exec(`INSERT INTO klar_notifications(user_id,at,kind,params) VALUES(1,?,'old',?)`, stamp(at), params)
	}
	if a := h.call("GET", path, ""); strings.Count(a.body, `"params":{}`) != 5 {
		t.Fatalf("broken params: %d %s", a.status, a.body)
	}
	h.cookie = nil
	h.call("GET", "/api/changes", "").isBody(t, `[0,0]`)
	for _, call := range []string{"GET ", "POST /read", "POST /dismiss"} {
		method, rest, _ := strings.Cut(call, " ")
		h.change(method, path+rest, map[string]string{"POST": `{"ids":[1]}`}[method]).expect(t, 401, "unauthenticated")
	}
}

func TestInboxOfManyNotices(t *testing.T) {
	h := personalHarness(t)
	// Oldest first: 250 unread, then 150 read; every notice of Carl's in between.
	h.exec(`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<400)
		INSERT INTO klar_notifications(id,user_id,at,kind,read_at) SELECT i*2,1,'2026-12-01T00:00:00Z','k',CASE WHEN i>250 THEN '2026-12-02T00:00:00Z' END FROM n`)
	h.exec(`INSERT INTO klar_notifications(id,user_id,at,kind) SELECT id+1,2,at,kind FROM klar_notifications`)
	ids, unread := noticeIDs(t, h.call("GET", "/api/notifications", ""))
	if len(ids) != 200 || unread != 250 || ids[0] != 800 || ids[99] != 602 || ids[100] != 500 || ids[199] != 302 {
		t.Fatalf("%d items, %d unread: %v", len(ids), unread, ids)
	}
	if !slices.IsSortedFunc(ids, func(a, b int64) int { return int(b - a) }) {
		t.Fatal("not the newest first")
	}
	// Mark what is shown as read until nothing is unread; a notice that comes meanwhile stays.
	var left []int
	for i := 0; unread > 0 && i < 10; i++ {
		ids, unread = noticeIDs(t, h.change("POST", "/api/notifications/read", idsBody(ids)))
		left = append(left, unread)
	}
	if !slices.Equal(left, []int{150, 50, 0}) {
		t.Fatalf("unread after each round: %v", left)
	}
	if err := Notify(h.app.DB(), h.now, Notification{Kind: "new"}, 1); err != nil {
		t.Fatal(err)
	}
	if ids, unread = noticeIDs(t, h.change("POST", "/api/notifications/read", idsBody(ids))); unread != 1 || len(ids) != 100 {
		t.Fatalf("a new notice: %d items, %d unread", len(ids), unread)
	}
	for i := 0; len(ids) > 0 && i < 10; i++ {
		ids, _ = noticeIDs(t, h.change("POST", "/api/notifications/dismiss", idsBody(ids)))
	}
	if n := h.count(`SELECT count(*) FROM klar_notifications WHERE user_id=1 AND dismissed_at IS NULL`); n != 0 {
		t.Fatalf("%d left", n)
	}
	if n := h.count(`SELECT count(*) FROM klar_notifications WHERE user_id=2 AND read_at IS NULL AND dismissed_at IS NULL`); n != 400 {
		t.Fatalf("Carl has %d", n)
	}
}

func TestNotify(t *testing.T) {
	h := personalHarness(t)
	count := func() int { return h.count(`SELECT count(*) FROM klar_notifications`) }
	h.app.Route("POST /api/notify", SignedIn, func(c *Ctx[*user]) (any, error) {
		if err := Notify(c.DB, c.Now(), Notification{Kind: "k"}, 2); err != nil {
			return nil, err
		}
		if c.Param("bad") != "" {
			return nil, c.Invalid("x", "No.", "Nei.")
		}
		return nil, nil
	})
	h.change("POST", "/api/notify?bad=1", ``).expect(t, 422, "validation")
	if count() != 0 {
		t.Fatal("a refused change sent a notice")
	}
	h.change("POST", "/api/notify", ``).expect(t, 200, "")
	if count() != 1 || h.count(`SELECT count(*) FROM klar_audit WHERE action='request.write'`) != 1 {
		t.Fatal("a change that only notifies has the row request.write")
	}
	// In a Run, which rolls back with its error.
	fault := errors.New("x")
	for _, want := range []error{fault, nil} {
		if err := h.app.Run(Job{}, func(c *Ctx[*user]) (any, error) {
			c.NoAudit()
			if err := Notify(c.DB, c.Now(), Notification{Kind: "k"}, 1, 2, 1); err != nil {
				t.Error(err)
			}
			return nil, want
		}); err != want {
			t.Fatal(err)
		}
	}
	if count() != 3 {
		t.Fatalf("%d notices after the runs", count())
	}
	// On a plain transaction, at a moment in another zone.
	tx, err := h.app.DB().Begin()
	if err != nil {
		t.Fatal(err)
	}
	if err = Notify(tx, time.Date(2026, 12, 1, 12, 0, 0, 0, time.FixedZone("", 3600)), Notification{Kind: "tx"}, 3); err != nil {
		t.Fatal(err)
	}
	if err = tx.Commit(); err != nil {
		t.Fatal(err)
	}
	if h.count(`SELECT count(*) FROM klar_notifications WHERE kind='tx' AND user_id=3 AND at='2026-12-01T11:00:00Z' AND params='{}'`) != 1 {
		t.Fatal("no notice from the plain transaction")
	}

	before := count()
	if err = Notify(h.app.DB(), h.now, Notification{Kind: "k"}); err != nil {
		t.Fatal(err)
	}
	for says, n := range map[string]Notification{
		"Kind":     {},
		"the para": {Kind: "k", Params: map[string]any{"a": []int{1}}},
		"object":   {Kind: "k", Params: map[string]any{"a": struct{ X int }{1}}},
		"param f":  {Kind: "k", Params: map[string]any{"f": func() {}}},
	} {
		if err = Notify(h.app.DB(), h.now, n, 1); err == nil || !strings.Contains(err.Error(), says) {
			t.Errorf("%s: %v", says, err)
		}
	}
	for _, id := range []int64{0, -1} {
		if err = Notify(h.app.DB(), h.now, Notification{Kind: "k"}, 1, id); err == nil {
			t.Errorf("the user %d passed", id)
		}
	}
	if count() != before {
		t.Fatal("a refused Notify wrote a row")
	}
}

// While Config.Tenant swaps the user, all three stay those of the user of the session.
func TestPersonalWhileActingForSomeone(t *testing.T) {
	h := newHarness(t)
	acting := false
	h.reopen(func(cfg *Config[*user]) {
		cfg.Tenant = func(c *Ctx[*user], _ int64) (int64, *user, error) {
			if !acting {
				return 0, c.User, nil
			}
			u, err := cfg.LoadUser(c.DB, 2)
			return 7, u, err
		}
	})
	h.app.ServePreferences(nil)
	h.app.ServeViews("orders")
	h.app.ServeNotifications()
	h.app.Route("GET /api/me", SignedIn, func(c *Ctx[*user]) (any, error) {
		p, err := c.Preferences()
		if err != nil {
			return nil, err
		}
		count, newest, err := c.Unread()
		return []any{c.User.Name, p, count, newest, c.Say("en", "nb")}, err
	})
	h.signIn("ada@example.com")
	h.exec(`INSERT INTO klar_preferences(user_id,json) VALUES(2,'{"locale":"en"}')`)
	h.exec(`INSERT INTO klar_saved_views(user_id,list,views) VALUES(2,'orders','[{"name":"Carl"}]')`)
	h.exec(`INSERT INTO klar_notifications(id,user_id,at,kind) VALUES(1,1,'2026-12-01T00:00:00Z','a'),(2,2,'2026-12-01T00:00:00Z','c')`)
	acting = true
	h.change("PUT", "/api/preferences", `{"locale":"nb"}`).isBody(t, `{"locale":"nb"}`)
	h.call("GET", "/api/me", "").isBody(t, `["Carl",{"locale":"nb"},1,1,"nb"]`)
	h.call("GET", "/api/saved-views/orders", "").isBody(t, `{"views":null,"default":null}`)
	h.change("PUT", "/api/saved-views/orders", `{"views":[{"name":"Ada"}]}`).expect(t, 200, "")
	if ids, _ := noticeIDs(t, h.change("POST", "/api/notifications/read", `{"ids":[1,2]}`)); !slices.Equal(ids, []int64{1}) {
		t.Fatalf("inbox %v", ids)
	}
	if h.count(`SELECT count(*) FROM klar_preferences WHERE user_id=2 AND json='{"locale":"en"}'`) != 1 ||
		h.count(`SELECT count(*) FROM klar_saved_views WHERE user_id=2 AND views='[{"name":"Carl"}]'`) != 1 ||
		h.count(`SELECT count(*) FROM klar_notifications WHERE user_id=2 AND read_at IS NULL`) != 1 {
		t.Fatal("something of Carl's was changed")
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action IN ('preferences.update','savedViews.update') AND user_id=1 AND tenant_id=7`); n != 2 {
		t.Fatalf("%d audit rows of Ada's in the tenant", n)
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='preferences.update' AND entity_id=1`); n != 1 {
		t.Fatal("the audit row names another user")
	}
}

// The language is that of the user of the session: storing preferences while Config.Tenant has
// swapped the user does not take it from the one they act for.
func TestPreferencesKeepTheLanguageWhileActing(t *testing.T) {
	h := newHarness(t)
	h.exec(`INSERT INTO klar_preferences(user_id,json) VALUES(1,'{"locale":"en"}'),(2,'{"locale":"nb"}')`)
	h.reopen(func(cfg *Config[*user]) {
		cfg.Tenant = func(c *Ctx[*user], _ int64) (int64, *user, error) {
			u, err := cfg.LoadUser(c.DB, 2)
			return 7, u, err
		}
	})
	h.app.ServePreferences(nil)
	h.signIn("ada@example.com")
	for _, c := range []struct{ body, lang string }{{`{"mode":"dark"}`, "en"}, {`{"mode":"dark"}`, "en"}, {`{"locale":"nb"}`, "nb"}, {`{"locale":"en"}`, "en"}} {
		a := h.change("PUT", "/api/preferences", c.body, "Accept-Language", "nb")
		if a.status != 200 || a.header.Get("Content-Language") != c.lang {
			t.Errorf("%s: %d in %q, want 200 in %s: %s", c.body, a.status, a.header.Get("Content-Language"), c.lang, a.body)
		}
	}
}

func TestClosedTenantRefusesPersonalRoutes(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	app.ServePreferences(nil)
	app.ServeViews("things")
	app.ServeNotifications()
	h.signIn("kari@example.com")
	h.exec(`UPDATE tenants SET status='closed' WHERE id=1`)
	h.change("PUT", "/api/preferences", `{"mode":"dark"}`).expect(t, 409, "tenantClosed")
	h.call("GET", "/api/saved-views/things", "").expect(t, 409, "tenantClosed")
	h.call("GET", "/api/notifications", "").expect(t, 409, "tenantClosed")
}

func TestMigrationFillsThePersonalTables(t *testing.T) {
	old := []Migration{{Version: 1, Name: "old", SQL: `
CREATE TABLE preferences(user_id INTEGER PRIMARY KEY, json TEXT NOT NULL);
CREATE TABLE saved_views(user_id INTEGER, list TEXT, json TEXT NOT NULL);
CREATE TABLE notifications(id INTEGER PRIMARY KEY, user_id INTEGER, at TEXT, kind TEXT, params_json TEXT);
INSERT INTO preferences VALUES(1,'{"mode":"dark"}'),(2,'{"mode"'),(3,'{}');
INSERT INTO saved_views VALUES(1,'orders','[{"name":"Mine"}]'),(2,'orders','{}');
INSERT INTO notifications VALUES(5,1,'2026-12-01T00:00:00Z','k','{"a":"b"}');`}}
	move := Migration{Version: 2, Name: "move", SQL: `
INSERT INTO klar_preferences(user_id,json) SELECT user_id,json FROM preferences
  WHERE CASE WHEN json_valid(json) THEN json_type(json)='object' AND json<>'{}' ELSE 0 END;
DROP TABLE preferences;
INSERT INTO klar_saved_views(user_id,list,views) SELECT user_id,list,json FROM saved_views
  WHERE CASE WHEN json_valid(json) THEN json_type(json)='array' ELSE 0 END;
DROP TABLE saved_views;
INSERT INTO klar_notifications(id,user_id,at,kind,params) SELECT id,user_id,at,kind,params_json FROM notifications;
DROP TABLE notifications;`}
	for _, existing := range []bool{false, true} {
		path := filepath.Join(t.TempDir(), "m.sqlite")
		open := func(migrations []Migration) *App[*user] {
			t.Helper()
			app, err := Open(Config[*user]{
				Name: "orders", Database: path, Migrations: migrations,
				LoadUser:    func(DB, int64) (*user, error) { return nil, sql.ErrNoRows },
				Credentials: func(DB, string) (int64, string, error) { return 0, "", sql.ErrNoRows },
				Session:     func(*Ctx[*user]) (any, error) { return nil, nil },
			})
			if err != nil {
				t.Fatal(err)
			}
			return app
		}
		if existing { // made by the version of the package before the three tables
			app := open(old)
			if _, err := app.DB().Exec(`DROP TABLE klar_preferences; DROP TABLE klar_saved_views; DROP TABLE klar_notifications`); err != nil {
				t.Fatal(err)
			}
			app.Close()
		}
		app := open(append(slices.Clone(old), move))
		var got string
		if err := app.DB().QueryRow(`SELECT (SELECT group_concat(user_id||json) FROM klar_preferences)||' '||(SELECT group_concat(user_id||list||views) FROM klar_saved_views)||' '||(SELECT group_concat(id||kind||params) FROM klar_notifications)`).Scan(&got); err != nil {
			t.Fatal(err)
		}
		if want := `1{"mode":"dark"} 1orders[{"name":"Mine"}] 5k{"a":"b"}`; got != want {
			t.Errorf("existing %v: got %s, want %s", existing, got, want)
		}
		app.Close()
	}
}

func TestPersonalPanics(t *testing.T) {
	h := newHarness(t)
	for name, more := range map[string]map[string][]string{
		"locale": {"locale": {"en"}}, "mode": {"mode": {"x"}}, "density": {"density": {"x"}}, "an empty key": {"": {"x"}}, "no values": {"zone": nil},
	} {
		mustPanic(t, name, func() { h.app.ServePreferences(more) })
	}
	for _, lists := range [][]string{{}, {""}, {"Orders"}, {"1st"}, {"a/b"}, {"a\n"}, {strings.Repeat("a", 42)}, {"a", "b", "a"}} {
		mustPanic(t, fmt.Sprint("the lists ", lists), func() { h.app.ServeViews(lists...) })
	}
	// None of those added a route, so each part can still be turned on, once.
	h.app.ServePreferences(nil)
	h.app.ServeViews(strings.Repeat("a", 41))
	h.app.ServeNotifications()
	var got []string
	for _, r := range h.app.Routes() {
		if r.Permission == SignedIn && !strings.HasSuffix(r.Pattern, "session") {
			got = append(got, r.Method+" "+r.Pattern+" "+r.Kind)
		}
	}
	for _, want := range []string{"PUT /api/preferences write", "GET /api/saved-views/{list} read", "PUT /api/saved-views/{list} write",
		"GET /api/notifications read", "POST /api/notifications/read write", "POST /api/notifications/dismiss write"} {
		if !slices.Contains(got, want) {
			t.Errorf("no route %s in %v", want, got)
		}
	}
	mustPanic(t, "ServePreferences twice", func() { h.app.ServePreferences(nil) })
	mustPanic(t, "ServeViews twice", func() { h.app.ServeViews("b") })
	mustPanic(t, "ServeNotifications twice", func() { h.app.ServeNotifications() })
}

func TestPersonalPartsAreOptIn(t *testing.T) {
	h := newHarness(t)
	h.signIn("ada@example.com")
	h.call("GET", "/api/notifications", "").expect(t, 404, "notFound")
	h.change("PUT", "/api/preferences", `{}`).expect(t, 404, "notFound")
	h.app.Route("GET /api/notifications", SignedIn, func(*Ctx[*user]) (any, error) { return "my own", nil })
	h.call("GET", "/api/notifications", "").isBody(t, `"my own"`)
	// A stored locale means nothing here.
	h.exec(`INSERT INTO klar_preferences(user_id,json) VALUES(1,'{"locale":"nb"}')`)
	if a := h.call("GET", "/api/notifications", ""); a.header.Get("Content-Language") != "en" || a.status != http.StatusOK {
		t.Fatalf("language %q", a.header.Get("Content-Language"))
	}
}

// No query of the package's reads one of the three tables from end to end. klartest.Scans
// sees only a List, so this asks SQLite about the constants themselves.
func TestPersonalQueriesUseIndexes(t *testing.T) {
	h := newHarness(t)
	for name, q := range map[string]struct {
		query string
		args  []any
		want  string // a line the plan must have
	}{
		"preferences": {preferencesQuery, []any{1}, "SEARCH klar_preferences USING INTEGER PRIMARY KEY"},
		"views":       {viewsQuery, []any{1, "orders"}, "SEARCH klar_saved_views USING PRIMARY KEY"},
		"inbox":       {inboxQuery, []any{1}, "SEARCH klar_notifications USING INTEGER PRIMARY KEY"},
		"unread":      {unreadQuery, []any{1}, "SEARCH klar_notifications USING COVERING INDEX klar_notifications_unread"},
		"newest":      {newestQuery, []any{1}, "SEARCH klar_notifications USING COVERING INDEX klar_notifications_user"},
		"read":        {readUpdate, []any{"x", 1, "[1]"}, "SEARCH klar_notifications USING INTEGER PRIMARY KEY"},
		"dismiss":     {dismissUpdate, []any{"x", 1, "[1]"}, "SEARCH klar_notifications USING INTEGER PRIMARY KEY"},
	} {
		rows, err := h.app.DB().Query("EXPLAIN QUERY PLAN "+q.query, q.args...)
		if err != nil {
			t.Fatal(name, err)
		}
		var plan []string
		for rows.Next() {
			var id, parent, unused int
			var line string
			if err = rows.Scan(&id, &parent, &unused, &line); err != nil {
				t.Fatal(err)
			}
			plan = append(plan, line)
			if strings.HasPrefix(line, "SCAN klar_") {
				t.Errorf("%s: %s", name, line)
			}
		}
		if err = rows.Close(); err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(strings.Join(plan, "\n"), q.want) {
			t.Errorf("%s: no %q in\n%s", name, q.want, strings.Join(plan, "\n"))
		}
		t.Logf("%s:\n%s", name, strings.Join(plan, "\n"))
	}
}
