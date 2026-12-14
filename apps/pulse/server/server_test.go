package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"testing"
	"time"
)

type app struct {
	t     *testing.T
	store *Store
	h     http.Handler
	n     int
}

type reply struct {
	Status int
	Header http.Header
	Raw    []byte
}

func (r reply) into(t *testing.T, v any) {
	t.Helper()
	if err := json.Unmarshal(r.Raw, v); err != nil {
		t.Fatalf("not JSON (%d): %s", r.Status, r.Raw)
	}
}

func (r reply) obj(t *testing.T) map[string]any {
	t.Helper()
	var m map[string]any
	r.into(t, &m)
	return m
}

func init() { pbkdf2Rounds = 1000 }

var testAnchor = time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)

func newApp(t *testing.T, logs int) *app {
	t.Helper()
	store, err := openStore(filepath.Join(t.TempDir(), "test.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.db.Close() })
	if err = store.seed(seedConfig{Logs: logs, Days: 2, Anchor: testAnchor}); err != nil {
		t.Fatal(err)
	}
	return &app{t: t, store: store, h: newServer(store, t.TempDir(), true)}
}

func (a *app) login(email, password string) string {
	a.t.Helper()
	body, _ := json.Marshal(map[string]string{"email": email, "password": password})
	r := httptest.NewRequest("POST", "/api/v1/session", bytes.NewReader(body))
	r.Header.Set(requestHeader, "1")
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	for _, c := range w.Result().Cookies() {
		if c.Name == sessionCookie {
			return c.Value
		}
	}
	a.t.Fatalf("sign-in of %s failed: %d %s", email, w.Code, w.Body.String())
	return ""
}

func (a *app) admin() string     { return a.login("ada@northwind.test", "admin-demo-pass") }
func (a *app) responder() string { return a.login("rita@northwind.test", "responder-demo-pass") }
func (a *app) viewer() string    { return a.login("vera@northwind.test", "viewer-demo-pass") }

func (a *app) get(token, path string) reply {
	r := httptest.NewRequest("GET", path, nil)
	if token != "" {
		r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	}
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	return reply{w.Code, w.Header(), w.Body.Bytes()}
}

func (a *app) send(token, method, path string, body any) reply {
	a.n++
	return a.sendKey(token, method, path, fmt.Sprintf("test-key-%d", a.n), body)
}

func (a *app) sendKey(token, method, path, key string, body any) reply {
	b, _ := json.Marshal(body)
	r := httptest.NewRequest(method, path, bytes.NewReader(b))
	r.Header.Set(requestHeader, "1")
	if key != "" {
		r.Header.Set(idempotencyKey, key)
	}
	if token != "" {
		r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	}
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	return reply{w.Code, w.Header(), w.Body.Bytes()}
}

func (a *app) count(query string, args ...any) int {
	a.t.Helper()
	var n int
	if err := a.store.db.QueryRow(query, args...).Scan(&n); err != nil {
		a.t.Fatal(err)
	}
	return n
}

func expect(t *testing.T, r reply, status int) {
	t.Helper()
	if r.Status != status {
		t.Fatalf("status %d, want %d: %s", r.Status, status, r.Raw)
	}
}

func (a *app) logs(token, query string) logList {
	a.t.Helper()
	r := a.get(token, "/api/v1/logs?"+query)
	expect(a.t, r, 200)
	var out logList
	r.into(a.t, &out)
	return out
}

func TestMigrationsAreRecordedAndRepeatable(t *testing.T) {
	path := filepath.Join(t.TempDir(), "m.sqlite")
	s, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	v := s.schemaVersion()
	s.db.Close()
	s, err = openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	if v != len(migrations) || s.schemaVersion() != v {
		t.Fatalf("schema version %d then %d, want %d", v, s.schemaVersion(), len(migrations))
	}
}

func TestSeedSizesAndDeterminism(t *testing.T) {
	a := newApp(t, 2500)
	if n := a.count(`SELECT count(*) FROM log_lines`); n != 2500 {
		t.Fatalf("log lines %d", n)
	}
	if n := a.count(`SELECT count(*) FROM metric_samples`); n != 40*576 {
		t.Fatalf("samples %d", n)
	}
	b := newApp(t, 2500)
	var m1, m2 string
	a.store.db.QueryRow(`SELECT message||trace_id FROM log_lines WHERE id=1777`).Scan(&m1)
	b.store.db.QueryRow(`SELECT message||trace_id FROM log_lines WHERE id=1777`).Scan(&m2)
	if m1 == "" || m1 != m2 {
		t.Fatalf("seed differs: %q %q", m1, m2)
	}
}

func TestSignInAndRoles(t *testing.T) {
	a := newApp(t, 200)
	expect(t, a.get("", "/api/v1/logs"), 401)
	expect(t, a.get("", "/api/v1/public/status"), 200)
	viewer, responder, admin := a.viewer(), a.responder(), a.admin()
	incident := map[string]any{"title": "Test", "severity": "sev3"}
	expect(t, a.send(viewer, "POST", "/api/v1/incidents", incident), 403)
	expect(t, a.send(responder, "POST", "/api/v1/incidents", incident), 201)
	rule := map[string]any{"name": "x"}
	expect(t, a.send(responder, "POST", "/api/v1/alert-rules", rule), 403)
	expect(t, a.get(responder, "/api/v1/audit"), 403)
	expect(t, a.get(admin, "/api/v1/audit"), 200)
	body, _ := json.Marshal(map[string]string{"email": "ada@northwind.test", "password": "wrong"})
	r := httptest.NewRequest("POST", "/api/v1/session", bytes.NewReader(body))
	r.Header.Set(requestHeader, "1")
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	if w.Code != 401 {
		t.Fatalf("bad password gave %d", w.Code)
	}
}

func TestWritesNeedIdempotencyKeyAndReplay(t *testing.T) {
	a := newApp(t, 100)
	tok := a.responder()
	body := map[string]any{"title": "Replay", "severity": "sev2"}
	expect(t, a.sendKey(tok, "POST", "/api/v1/incidents", "", body), 400)
	before := a.count(`SELECT count(*) FROM incidents`)
	first := a.sendKey(tok, "POST", "/api/v1/incidents", "k-1", body)
	second := a.sendKey(tok, "POST", "/api/v1/incidents", "k-1", body)
	expect(t, first, 201)
	expect(t, second, 201)
	if second.Header.Get("Idempotent-Replay") != "true" || string(first.Raw) != string(second.Raw) {
		t.Fatal("replay did not return the stored reply")
	}
	if a.count(`SELECT count(*) FROM incidents`) != before+1 {
		t.Fatal("replay created a second incident")
	}
	expect(t, a.sendKey(tok, "POST", "/api/v1/incidents", "k-1", map[string]any{"title": "Other", "severity": "sev1"}), 422)
	if a.count(`SELECT count(*) FROM audit WHERE entity='incident' AND idempotency_key='k-1'`) != 1 {
		t.Fatal("audit row missing")
	}
	// missing request header
	r := httptest.NewRequest("POST", "/api/v1/incidents", bytes.NewReader([]byte(`{}`)))
	r.AddCookie(&http.Cookie{Name: sessionCookie, Value: tok})
	r.Header.Set(idempotencyKey, "k-2")
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	if w.Code != 403 {
		t.Fatalf("missing header gave %d", w.Code)
	}
}

func TestLogPagingSortingAndTotals(t *testing.T) {
	a := newApp(t, 3000)
	tok := a.viewer()
	first := a.logs(tok, "limit=50")
	if first.Total != 3000 || len(first.Rows) != 50 || first.Limit != 50 {
		t.Fatalf("first page: total %d rows %d", first.Total, len(first.Rows))
	}
	if first.Rows[0].ID != 3000 || first.Rows[1].ID != 2999 {
		t.Fatalf("newest first expected, got %d %d", first.Rows[0].ID, first.Rows[1].ID)
	}
	deep := a.logs(tok, "limit=50&offset=2950")
	if len(deep.Rows) != 50 || deep.Rows[49].ID != 1 {
		t.Fatalf("last page wrong: %d rows, last id %d", len(deep.Rows), deep.Rows[len(deep.Rows)-1].ID)
	}
	if past := a.logs(tok, "limit=50&offset=5000"); len(past.Rows) != 0 || past.Total != 3000 {
		t.Fatalf("past the end: %d rows", len(past.Rows))
	}
	asc := a.logs(tok, "limit=3&dir=asc")
	if asc.Rows[0].ID != 1 {
		t.Fatalf("ascending starts at %d", asc.Rows[0].ID)
	}
	// keyset cursor continues where the page ended
	next := a.logs(tok, "limit=50&cursor="+first.NextCursor)
	if next.Rows[0].ID != first.Rows[49].ID-1 || next.Total != 3000 {
		t.Fatalf("cursor page starts at %d", next.Rows[0].ID)
	}
	expect(t, a.get(tok, "/api/v1/logs?cursor=5&sort=level"), 422)
	// only the indexed columns sort: an unindexed sort is a field error, not a 5 s scan
	for _, col := range []string{"duration", "status", "host", "message"} {
		r := a.get(tok, "/api/v1/logs?limit=20&sort="+col)
		expect(t, r, 422)
		if r.obj(t)["fields"].(map[string]any)["sort"] == nil {
			t.Fatalf("sort=%s: no sort field error: %s", col, r.Raw)
		}
	}
	byService := a.logs(tok, "limit=200&sort=service&dir=desc")
	if len(byService.Rows) != 200 {
		t.Fatalf("service sort: %d rows", len(byService.Rows))
	}
	byLevel := a.logs(tok, "limit=200&sort=level&dir=asc")
	for i := 1; i < len(byLevel.Rows); i++ {
		if byLevel.Rows[i].Level < byLevel.Rows[i-1].Level {
			t.Fatal("level not ascending")
		}
	}
	// the pages cover every row once
	seen := map[int64]bool{}
	for off := 0; off < 3000; off += 200 {
		for _, r := range a.logs(tok, fmt.Sprintf("limit=200&offset=%d&sort=service&dir=desc", off)).Rows {
			if seen[r.ID] {
				t.Fatalf("row %d on two pages", r.ID)
			}
			seen[r.ID] = true
		}
	}
	if len(seen) != 3000 {
		t.Fatalf("pages covered %d rows", len(seen))
	}
}

func TestLogFiltersAndRules(t *testing.T) {
	a := newApp(t, 4000)
	tok := a.viewer()
	errs := a.logs(tok, "level=error,fatal&limit=200")
	if errs.Total == 0 || errs.Total != a.count(`SELECT count(*) FROM log_lines WHERE level IN('error','fatal')`) {
		t.Fatalf("level filter total %d", errs.Total)
	}
	for _, r := range errs.Rows {
		if r.Level != "error" && r.Level != "fatal" {
			t.Fatalf("level %s leaked", r.Level)
		}
	}
	co := a.logs(tok, "service=checkout&limit=200")
	for _, r := range co.Rows {
		if r.Service != "checkout" {
			t.Fatalf("service %s leaked", r.Service)
		}
	}
	rule := ruleJSON("all", cond("service", "is", "checkout"), cond("level", "anyOf", "error", "fatal"), cond("duration", "gte", "800"))
	got := a.logs(tok, "limit=200&rule="+url.QueryEscape(rule))
	want := a.count(`SELECT count(*) FROM log_lines l JOIN services s ON s.id=l.service WHERE s.key='checkout' AND l.level IN('error','fatal') AND l.duration_ms>=800`)
	if got.Total != want || want == 0 {
		t.Fatalf("rule total %d, want %d", got.Total, want)
	}
	// negation, nesting, text operators, dates
	nested := `{"type":"group","combinator":"any","not":true,"children":[` + cond("level", "is", "info") + `,{"type":"group","combinator":"all","not":false,"children":[` + cond("message", "contains", "timeout") + `]}]}`
	n := a.logs(tok, "rule="+url.QueryEscape(nested))
	if n.Total != a.count(`SELECT count(*) FROM log_lines WHERE NOT (level='info' OR message LIKE '%timeout%')`) {
		t.Fatalf("nested rule total %d", n.Total)
	}
	day := testAnchor.AddDate(0, 0, -3).Format("2006-01-02")
	d := a.logs(tok, "rule="+url.QueryEscape(ruleJSON("all", cond("time", "onOrAfter", day))))
	if d.Total == 0 || d.Total >= 4000 {
		t.Fatalf("date rule total %d", d.Total)
	}
	starts := a.logs(tok, "rule="+url.QueryEscape(ruleJSON("all", cond("host", "startsWith", "gateway"))))
	if starts.Total == 0 {
		t.Fatal("startsWith found nothing")
	}
	// an incomplete condition is left out, like Rule.settled does
	incomplete := a.logs(tok, "rule="+url.QueryEscape(ruleJSON("all", cond("level", "is"))))
	if incomplete.Total != 4000 {
		t.Fatalf("incomplete condition filtered: %d", incomplete.Total)
	}
	for _, bad := range []string{
		ruleJSON("all", cond("nope", "is", "x")),
		ruleJSON("all", cond("level", "gt", "3")),
		ruleJSON("all", cond("status", "is", "abc")),
		ruleJSON("all", cond("service", "is", "missing")),
		`{"type":"condition"}`, `not json`,
	} {
		r := a.get(tok, "/api/v1/logs?rule="+url.QueryEscape(bad))
		expect(t, r, 422)
		if r.obj(t)["fields"].(map[string]any)["rule"] == nil {
			t.Fatalf("no rule error for %s", bad)
		}
	}
	// the search box, with characters that are special to LIKE
	if s := a.logs(tok, "q="+url.QueryEscape("100%")); s.Total != 0 {
		t.Fatalf("percent matched %d rows", s.Total)
	}
	q := a.logs(tok, "q=timeout")
	if q.Total == 0 {
		t.Fatal("search found nothing")
	}
	one := a.logs(tok, "limit=1").Rows[0]
	if byTrace := a.logs(tok, "q="+one.TraceID); byTrace.Total < 1 {
		t.Fatal("trace id search found nothing")
	}
	expect(t, a.get(tok, "/api/v1/logs?level=loud"), 422)
	expect(t, a.get(tok, "/api/v1/logs?service=nope"), 422)
}

func TestLogDetailHistogramAndFacets(t *testing.T) {
	a := newApp(t, 3000)
	tok := a.viewer()
	r := a.get(tok, "/api/v1/logs/1500")
	expect(t, r, 200)
	d := r.obj(t)
	if len(d["before"].([]any)) == 0 || len(d["after"].([]any)) == 0 || d["line"].(map[string]any)["id"].(float64) != 1500 {
		t.Fatalf("detail: %s", r.Raw)
	}
	expect(t, a.get(tok, "/api/v1/logs/99999"), 404)
	h := a.get(tok, "/api/v1/logs/histogram?buckets=24&from="+fmt.Sprint(testAnchor.Unix()-7*86400)+"&to="+fmt.Sprint(testAnchor.Unix()))
	expect(t, h, 200)
	total := 0
	for _, b := range h.obj(t)["buckets"].([]any) {
		total += int(b.(map[string]any)["total"].(float64))
	}
	if total != 3000 {
		t.Fatalf("histogram counts %d rows", total)
	}
	f := a.get(tok, "/api/v1/logs/facets?from=0")
	expect(t, f, 200)
	if len(f.obj(t)["levels"].([]any)) < 3 {
		t.Fatalf("facets: %s", f.Raw)
	}
}

func TestMetricSeries(t *testing.T) {
	a := newApp(t, 100)
	tok := a.viewer()
	from, to := testAnchor.Unix()-6*3600, testAnchor.Unix()
	r := a.get(tok, fmt.Sprintf("/api/v1/metrics/series?metric=cpu_percent&service=gateway&from=%d&to=%d&step=900", from, to))
	expect(t, r, 200)
	series := r.obj(t)["series"].([]any)
	if len(series) != 1 {
		t.Fatalf("series %d", len(series))
	}
	pts := series[0].(map[string]any)["points"].([]any)
	if len(pts) < 24 || len(pts) > 26 {
		t.Fatalf("points %d", len(pts))
	}
	all := a.get(tok, fmt.Sprintf("/api/v1/metrics/series?metric=latency_p95_ms&from=%d&to=%d&agg=max", from, to))
	expect(t, all, 200)
	if len(all.obj(t)["series"].([]any)) != len(serviceSeeds) {
		t.Fatal("every service expected")
	}
	expect(t, a.get(tok, "/api/v1/metrics/series"), 422)
	expect(t, a.get(tok, "/api/v1/metrics/series?metric=cpu_percent&step=300&from=0&to=99999999"), 422)
	expect(t, a.get(tok, "/api/v1/metrics/series?metric=cpu_percent&service=ghost"), 404)
	expect(t, a.get(tok, "/api/v1/metrics/catalog"), 200)
}

func TestAlertRulesCRUD(t *testing.T) {
	a := newApp(t, 100)
	admin := a.admin()
	l := a.get(admin, "/api/v1/alert-rules?pageSize=3&sort=name")
	expect(t, l, 200)
	if l.obj(t)["total"].(float64) != 8 || len(l.obj(t)["items"].([]any)) != 3 {
		t.Fatalf("list: %s", l.Raw)
	}
	good := map[string]any{"name": "Gateway CPU", "severity": "warning", "windowMinutes": 10,
		"rule": json.RawMessage(ruleJSON("all", cond("service", "is", "gateway"), cond("metric", "is", "cpu_percent"), cond("value", "gt", "1")))}
	c := a.send(admin, "POST", "/api/v1/alert-rules", good)
	expect(t, c, 201)
	id := int64(c.obj(t)["id"].(float64))
	path := fmt.Sprintf("/api/v1/alert-rules/%d", id)
	// 1 percent is always exceeded: it fires for the gateway
	ev := a.get(a.viewer(), path+"/evaluate")
	expect(t, ev, 200)
	if len(ev.obj(t)["firing"].([]any)) != 1 {
		t.Fatalf("evaluate: %s", ev.Raw)
	}
	expect(t, a.send(admin, "POST", "/api/v1/alert-rules", good), 422) // same name
	bad := map[string]any{"name": "Bad", "severity": "loud", "windowMinutes": 0, "rule": json.RawMessage(ruleJSON("all", cond("value", "gt", "x")))}
	r := a.send(admin, "POST", "/api/v1/alert-rules", bad)
	expect(t, r, 422)
	fields := r.obj(t)["fields"].(map[string]any)
	if fields["severity"] == nil || fields["windowMinutes"] == nil || fields["rule"] == nil {
		t.Fatalf("fields: %s", r.Raw)
	}
	empty := map[string]any{"name": "Empty", "severity": "info", "windowMinutes": 5, "rule": json.RawMessage(ruleJSON("all"))}
	expect(t, a.send(admin, "POST", "/api/v1/alert-rules", empty), 422)
	good["version"] = 1
	good["enabled"] = false
	good["windowMinutes"] = 15
	expect(t, a.send(admin, "PUT", path, good), 200)
	r = a.send(admin, "PUT", path, good) // stale version
	expect(t, r, 409)
	if r.obj(t)["current"] == nil {
		t.Fatal("conflict should carry the current rule")
	}
	if a.count(`SELECT enabled FROM alert_rules WHERE id=?`, id) != 0 {
		t.Fatal("rule still enabled")
	}
	expect(t, a.send(admin, "DELETE", path, nil), 204)
	expect(t, a.get(admin, path), 404)
	if a.count(`SELECT count(*) FROM audit WHERE entity='alert_rule'`) < 3 {
		t.Fatal("alert changes were not audited")
	}
}

func TestIncidentLifecycle(t *testing.T) {
	a := newApp(t, 100)
	resp, viewer := a.responder(), a.viewer()
	c := a.send(resp, "POST", "/api/v1/incidents", map[string]any{"title": "Slow checkout", "severity": "sev2", "service": "checkout", "summary": "p95 up"})
	expect(t, c, 201)
	inc := c.obj(t)["incident"].(map[string]any)
	id := int64(inc["id"].(float64))
	path := fmt.Sprintf("/api/v1/incidents/%d", id)
	expect(t, a.send(resp, "POST", "/api/v1/incidents", map[string]any{"title": "", "severity": "sev9"}), 422)
	n := a.send(resp, "POST", path+"/events", map[string]any{"body": "Rolling back"})
	expect(t, n, 201)
	expect(t, a.send(viewer, "POST", path+"/events", map[string]any{"body": "x"}), 403)
	expect(t, a.send(resp, "POST", path+"/events", map[string]any{"body": " "}), 422)
	upd := map[string]any{"title": "Slow checkout", "summary": "p95 up", "severity": "sev1", "status": "identified", "service": "checkout", "commander": 2, "version": 1}
	u := a.send(resp, "PUT", path, upd)
	expect(t, u, 200)
	expect(t, a.send(resp, "PUT", path, upd), 409)
	upd["status"], upd["version"] = "resolved", 2
	r := a.send(resp, "PUT", path, upd)
	expect(t, r, 200)
	d := r.obj(t)
	if d["incident"].(map[string]any)["resolvedAt"] == "" {
		t.Fatal("resolvedAt not set")
	}
	kinds := []string{}
	for _, e := range d["events"].([]any) {
		kinds = append(kinds, e.(map[string]any)["kind"].(string))
	}
	want := []string{"opened", "note", "status", "severity", "assign", "resolved"}
	if fmt.Sprint(kinds) != fmt.Sprint(want) {
		t.Fatalf("timeline %v, want %v", kinds, want)
	}
	list := a.get(viewer, "/api/v1/incidents?status=resolved&service=checkout&q=Slow&pageSize=5")
	expect(t, list, 200)
	if list.obj(t)["total"].(float64) < 1 {
		t.Fatalf("list: %s", list.Raw)
	}
	open := a.get(viewer, "/api/v1/incidents?open=true&pageSize=100")
	for _, it := range open.obj(t)["items"].([]any) {
		if it.(map[string]any)["status"] == "resolved" {
			t.Fatal("open filter returned a resolved incident")
		}
	}
	expect(t, a.get(viewer, "/api/v1/incidents/99999"), 404)
}

func TestOncallShiftsDoNotOverlap(t *testing.T) {
	a := newApp(t, 100)
	admin := a.admin()
	start := testAnchor.AddDate(1, 0, 0)
	shift := map[string]any{"user": 3, "layer": "primary", "startAt": start.Format(time.RFC3339), "endAt": start.Add(24 * time.Hour).Format(time.RFC3339), "note": "Holiday cover"}
	c := a.send(admin, "POST", "/api/v1/oncall/shifts", shift)
	expect(t, c, 201)
	id := int64(c.obj(t)["id"].(float64))
	clash := map[string]any{"user": 4, "layer": "primary", "startAt": start.Add(12 * time.Hour).Format(time.RFC3339), "endAt": start.Add(36 * time.Hour).Format(time.RFC3339)}
	expect(t, a.send(admin, "POST", "/api/v1/oncall/shifts", clash), 409)
	clash["layer"] = "secondary"
	expect(t, a.send(admin, "POST", "/api/v1/oncall/shifts", clash), 201)
	backwards := map[string]any{"user": 3, "layer": "primary", "startAt": start.Format(time.RFC3339), "endAt": start.Format(time.RFC3339)}
	expect(t, a.send(admin, "POST", "/api/v1/oncall/shifts", backwards), 422)
	expect(t, a.send(a.responder(), "POST", "/api/v1/oncall/shifts", shift), 403)
	shift["note"] = "Changed"
	expect(t, a.send(admin, "PUT", fmt.Sprintf("/api/v1/oncall/shifts/%d", id), shift), 200)
	l := a.get(a.viewer(), "/api/v1/oncall/shifts?from="+start.Format("2006-01-02")+"&to="+start.AddDate(0, 0, 3).Format("2006-01-02"))
	expect(t, l, 200)
	if len(l.obj(t)["items"].([]any)) != 2 {
		t.Fatalf("shifts: %s", l.Raw)
	}
	expect(t, a.send(admin, "DELETE", fmt.Sprintf("/api/v1/oncall/shifts/%d", id), nil), 204)
	expect(t, a.send(admin, "DELETE", fmt.Sprintf("/api/v1/oncall/shifts/%d", id), nil), 404)
}

func TestOncallNow(t *testing.T) {
	// the seed covers three weeks around the anchor, not around the clock of the machine
	a := newApp(t, 100)
	r := a.get(a.viewer(), "/api/v1/oncall/now")
	expect(t, r, 200)
	if r.obj(t)["items"] == nil {
		t.Fatal("items missing")
	}
}

func TestStatusPage(t *testing.T) {
	a := newApp(t, 100)
	admin, resp := a.admin(), a.responder()
	page := a.get(a.viewer(), "/api/v1/status/page")
	expect(t, page, 200)
	comps := page.obj(t)["components"].([]any)
	id := int64(comps[0].(map[string]any)["id"].(float64))
	path := fmt.Sprintf("/api/v1/status/components/%d", id)
	expect(t, a.send(resp, "PUT", path+"/status", map[string]any{"status": "major_outage"}), 200)
	expect(t, a.send(resp, "PUT", path+"/status", map[string]any{"status": "on_fire"}), 422)
	expect(t, a.send(resp, "PUT", path, map[string]any{"name": "Renamed"}), 403)
	pub := a.get("", "/api/v1/public/status")
	expect(t, pub, 200)
	if pub.obj(t)["overall"] != "major_outage" {
		t.Fatalf("overall: %v", pub.obj(t)["overall"])
	}
	for _, p := range pub.obj(t)["posts"].([]any) {
		if p.(map[string]any)["published"] != true {
			t.Fatal("public status shows a draft")
		}
	}
	expect(t, a.send(admin, "PUT", "/api/v1/status/page", map[string]any{"title": "", "published": true}), 422)
	expect(t, a.send(admin, "PUT", "/api/v1/status/page", map[string]any{"title": "Status", "published": false, "supportUrl": "mailto:x"}), 422)
	expect(t, a.send(admin, "PUT", "/api/v1/status/page", map[string]any{"title": "Status", "published": false}), 200)
	expect(t, a.get("", "/api/v1/public/status"), 404)
	expect(t, a.send(admin, "POST", "/api/v1/status/components", map[string]any{"name": "Webhooks", "group": "Platform"}), 201)
	expect(t, a.send(admin, "POST", "/api/v1/status/components", map[string]any{"name": "Webhooks"}), 422)
	post := a.send(admin, "POST", "/api/v1/status/posts", map[string]any{"kind": "maintenance", "title": "Upgrade", "published": true})
	expect(t, post, 422) // needs a start
	post = a.send(admin, "POST", "/api/v1/status/posts", map[string]any{"kind": "maintenance", "title": "Upgrade", "published": true, "startsAt": "2026-12-20T01:00:00Z", "endsAt": "2026-12-20T02:00:00Z"})
	expect(t, post, 201)
	expect(t, a.send(admin, "DELETE", fmt.Sprintf("/api/v1/status/posts/%d", int64(post.obj(t)["id"].(float64))), nil), 204)
}

func TestSavedViewsAreOwnedByTheUser(t *testing.T) {
	a := newApp(t, 100)
	viewer, admin := a.viewer(), a.admin()
	c := a.send(viewer, "POST", "/api/v1/saved-views", map[string]any{"scope": "logs", "name": "Mine", "query": map[string]any{"rule": json.RawMessage(ruleJSON("all"))}})
	expect(t, c, 201)
	id := int64(c.obj(t)["id"].(float64))
	expect(t, a.send(viewer, "POST", "/api/v1/saved-views", map[string]any{"scope": "logs", "name": "Mine", "query": map[string]any{}}), 422)
	expect(t, a.send(admin, "DELETE", fmt.Sprintf("/api/v1/saved-views/%d", id), nil), 404)
	l := a.get(viewer, "/api/v1/saved-views?scope=logs")
	if len(l.obj(t)["items"].([]any)) != 1 {
		t.Fatalf("views: %s", l.Raw)
	}
	expect(t, a.send(viewer, "DELETE", fmt.Sprintf("/api/v1/saved-views/%d", id), nil), 204)
}

func TestOverviewAndServices(t *testing.T) {
	a := newApp(t, 300)
	r := a.get(a.viewer(), "/api/v1/overview")
	expect(t, r, 200)
	o := r.obj(t)
	if len(o["services"].([]any)) != len(serviceSeeds) || o["firing"] == nil || o["openIncidents"] == nil {
		t.Fatalf("overview: %.300s", r.Raw)
	}
	admin := a.admin()
	c := a.send(admin, "POST", "/api/v1/services", map[string]any{"key": "billing", "name": "Billing", "tier": 2})
	expect(t, c, 201)
	expect(t, a.send(admin, "POST", "/api/v1/services", map[string]any{"key": "billing", "name": "Billing", "tier": 2}), 422)
	expect(t, a.send(admin, "POST", "/api/v1/services", map[string]any{"key": "Bad Key", "name": "x", "tier": 9}), 422)
	id := int64(c.obj(t)["id"].(float64))
	d := a.get(a.viewer(), fmt.Sprintf("/api/v1/services/%d", id))
	expect(t, d, 200)
	if len(d.obj(t)["series"].([]any)) != len(metricSeeds) {
		t.Fatalf("series of the new service: %s", d.Raw)
	}
}

func TestPreferencesInSettingsShape(t *testing.T) {
	a := newApp(t, 200)
	tok := a.viewer()
	// the body Settings.encodePreferences writes
	r := a.send(tok, "PUT", "/api/v1/preferences", map[string]string{"locale": "nb", "mode": "dark", "density": "normal"})
	expect(t, r, 200)
	var p Preferences
	a.get(tok, "/api/v1/session").into(t, &struct{ Preferences *Preferences }{&p})
	if p.Locale != "nb" || p.Mode != "dark" || p.Theme != "dark" || p.Density != "normal" {
		t.Fatalf("preferences after PUT: %+v", p)
	}
	bad := a.send(tok, "PUT", "/api/v1/preferences", map[string]string{"mode": "sepia", "density": "tiny"})
	expect(t, bad, 422)
	fields := bad.obj(t)["fields"].(map[string]any)
	if fields["mode"] == nil || fields["density"] == nil {
		t.Fatalf("field errors: %s", bad.Raw)
	}
	if n := a.count(`SELECT count(*) FROM audit WHERE entity='preferences'`); n != 1 {
		t.Fatalf("audit rows for preferences: %d", n)
	}
	expect(t, a.send("", "PUT", "/api/v1/preferences", map[string]string{"mode": "dark"}), 401)
}

func TestSeedRebuildsLogIndexes(t *testing.T) {
	a := newApp(t, 1200)
	for _, ix := range logIndexes {
		if a.count(`SELECT count(*) FROM sqlite_master WHERE type='index' AND name=?`, ix[0]) != 1 {
			t.Fatalf("index %s missing after the seed", ix[0])
		}
	}
	if n := a.count(`SELECT count(*) FROM log_lines`); n != 1200 {
		t.Fatalf("log lines: %d", n)
	}
}

func TestMetricSeriesRange(t *testing.T) {
	a := newApp(t, 200)
	tok := a.viewer()
	for _, c := range []struct {
		r    string
		span float64
	}{{"1h", 3600}, {"6h", 6 * 3600}, {"24h", 24 * 3600}} {
		m := a.get(tok, "/api/v1/metrics/series?metric=cpu_percent&service=checkout&range="+c.r).obj(t)
		if m["to"].(float64)-m["from"].(float64) != c.span {
			t.Fatalf("range %s: from %v to %v", c.r, m["from"], m["to"])
		}
		pts := m["series"].([]any)[0].(map[string]any)["points"].([]any)
		if len(pts) == 0 || len(pts) > 2000 {
			t.Fatalf("range %s: %d points", c.r, len(pts))
		}
	}
	all := a.get(tok, "/api/v1/metrics/series?metric=error_rate_percent&range=6h").obj(t)
	if len(all["series"].([]any)) != 8 {
		t.Fatalf("every service: %d series", len(all["series"].([]any)))
	}
	bad := a.get(tok, "/api/v1/metrics/series?metric=cpu_percent&range=2y")
	expect(t, bad, 422)
	if bad.obj(t)["fields"].(map[string]any)["range"] == nil {
		t.Fatalf("no range field error: %s", bad.Raw)
	}
	expect(t, a.get("", "/api/v1/metrics/series?metric=cpu_percent&range=1h"), 401)
}
