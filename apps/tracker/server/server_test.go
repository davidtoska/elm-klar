package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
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

func newApp(t *testing.T, issues int) *app {
	t.Helper()
	store, err := openStore(filepath.Join(t.TempDir(), "test.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.db.Close() })
	if err = store.seed(seedConfig{Issues: issues}); err != nil {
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

func (a *app) admin() string  { return a.login("ada@northwind.test", "admin-demo-pass") }
func (a *app) member() string { return a.login("mia@northwind.test", "member-demo-pass") }
func (a *app) viewer() string { return a.login("vera@northwind.test", "viewer-demo-pass") }

func (a *app) get(token, path string) reply {
	r := httptest.NewRequest("GET", path, nil)
	if token != "" {
		r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	}
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	return reply{w.Code, w.Header(), w.Body.Bytes()}
}

// send writes with a fresh Idempotency-Key.
func (a *app) send(token, method, path string, body any) reply {
	a.n++
	return a.sendKey(token, method, path, fmt.Sprintf("test-key-%d", a.n), body)
}

func (a *app) sendKey(token, method, path, key string, body any) reply {
	var rd *bytes.Reader
	if body == nil {
		rd = bytes.NewReader(nil)
	} else {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	}
	r := httptest.NewRequest(method, path, rd)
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

type issueList struct {
	Items []IssueRow `json:"items"`
	Total int        `json:"total"`
	Page  int        `json:"page"`
	Size  int        `json:"pageSize"`
}

func TestMigrationsAreRecordedAndRepeatable(t *testing.T) {
	path := filepath.Join(t.TempDir(), "m.sqlite")
	s, err := openStore(path)
	if err != nil {
		t.Fatal(err)
	}
	if s.schemaVersion() != len(migrations) {
		t.Fatalf("version %d, want %d", s.schemaVersion(), len(migrations))
	}
	s.db.Close()
	s, err = openStore(path)
	if err != nil {
		t.Fatal("a second open must not fail:", err)
	}
	s.db.Close()
}

func TestSeedIsDeterministic(t *testing.T) {
	digest := func() string {
		a := newApp(t, 300)
		var sum string
		err := a.store.db.QueryRow(`SELECT group_concat(project||':'||number||':'||type||':'||title||':'||status||':'||priority||':'||created_at, '|') FROM (SELECT * FROM issues ORDER BY id)`).Scan(&sum)
		if err != nil {
			t.Fatal(err)
		}
		return sum
	}
	if digest() != digest() {
		t.Fatal("two seeds of the same size differ")
	}
}

func TestFullSeedSize(t *testing.T) {
	if testing.Short() {
		t.Skip("full seed")
	}
	a := newApp(t, fullSeed.Issues)
	if n := a.count(`SELECT count(*) FROM issues`); n < 10000 {
		t.Fatalf("%d issues", n)
	}
	if n := a.count(`SELECT count(*) FROM activity`); n < 20000 {
		t.Fatalf("%d activity rows", n)
	}
	if n := a.count(`SELECT count(*) FROM issues i JOIN issues p ON p.id=i.parent JOIN workflow_statuses w ON w.project=p.project AND w.key=p.status WHERE w.category='done' AND EXISTS(SELECT 1 FROM issues c JOIN workflow_statuses cw ON cw.project=c.project AND cw.key=c.status WHERE c.parent=p.id AND cw.category<>'done')`); n != 0 {
		t.Fatalf("%d done epics have open children", n)
	}
	// A large page of the biggest table stays quick and correct.
	token := a.member()
	var list issueList
	r := a.get(token, "/api/v1/issues?pageSize=200&page=5&sort=priority&dir=desc")
	expect(t, r, 200)
	r.into(t, &list)
	if list.Total < 10000 || len(list.Items) != 200 || list.Page != 5 {
		t.Fatalf("total %d items %d page %d", list.Total, len(list.Items), list.Page)
	}
}

func TestSignIn(t *testing.T) {
	a := newApp(t, 100)
	expect(t, a.get("", "/api/v1/issues"), 401)
	body, _ := json.Marshal(map[string]string{"email": "ada@northwind.test", "password": "wrong"})
	r := httptest.NewRequest("POST", "/api/v1/session", bytes.NewReader(body))
	r.Header.Set(requestHeader, "1")
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	if w.Code != 401 {
		t.Fatalf("wrong password gave %d", w.Code)
	}
	token := a.admin()
	r2 := a.get(token, "/api/v1/session")
	expect(t, r2, 200)
	if got := r2.obj(t)["user"].(map[string]any)["role"]; got != "admin" {
		t.Fatalf("role %v", got)
	}
	// A seeded user without a password cannot sign in even with an empty guess.
	body, _ = json.Marshal(map[string]string{"email": "user01@northwind.test", "password": "x"})
	r = httptest.NewRequest("POST", "/api/v1/session", bytes.NewReader(body))
	r.Header.Set(requestHeader, "1")
	w = httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	if w.Code != 401 {
		t.Fatalf("user without password gave %d", w.Code)
	}
	// Sign out ends the session.
	r = httptest.NewRequest("DELETE", "/api/v1/session", nil)
	r.Header.Set(requestHeader, "1")
	r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	a.h.ServeHTTP(httptest.NewRecorder(), r)
	expect(t, a.get(token, "/api/v1/session"), 401)
	if a.count(`SELECT count(*) FROM audit WHERE action IN ('sign_in','sign_out')`) < 2 {
		t.Fatal("sign-in and sign-out should be audited")
	}
}

func TestWritesNeedHeaders(t *testing.T) {
	a := newApp(t, 100)
	token := a.member()
	issue := map[string]any{"projectId": 1, "title": "Header test"}
	expect(t, a.sendKey(token, "POST", "/api/v1/issues", "", issue), 400)
	// Without the request header the write is refused as cross-site.
	b, _ := json.Marshal(issue)
	r := httptest.NewRequest("POST", "/api/v1/issues", bytes.NewReader(b))
	r.Header.Set(idempotencyKey, "k")
	r.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
	w := httptest.NewRecorder()
	a.h.ServeHTTP(w, r)
	if w.Code != 403 {
		t.Fatalf("missing header gave %d", w.Code)
	}
}

func TestRoles(t *testing.T) {
	a := newApp(t, 100)
	issue := map[string]any{"projectId": 1, "title": "Role test"}
	expect(t, a.send(a.viewer(), "POST", "/api/v1/issues", issue), 403)
	expect(t, a.send(a.member(), "POST", "/api/v1/issues", issue), 201)
	sprint := map[string]any{"projectId": 1, "name": "X", "startDate": "2027-01-04", "endDate": "2027-01-17"}
	expect(t, a.send(a.member(), "POST", "/api/v1/sprints", sprint), 403)
	expect(t, a.send(a.admin(), "POST", "/api/v1/sprints", sprint), 201)
	expect(t, a.get(a.member(), "/api/v1/audit"), 403)
	expect(t, a.get(a.admin(), "/api/v1/audit"), 200)
	expect(t, a.send(a.member(), "DELETE", "/api/v1/issues/1", nil), 403)
	// A viewer may still store a personal view and read everything.
	expect(t, a.send(a.viewer(), "POST", "/api/v1/saved-views", map[string]any{"name": "Mine", "filters": map[string]any{"open": "1"}}), 201)
	expect(t, a.get(a.viewer(), "/api/v1/dashboard"), 200)
}

func TestIssueListPagingSortingFiltering(t *testing.T) {
	a := newApp(t, 1500)
	token := a.member()
	var all issueList
	r := a.get(token, "/api/v1/issues?pageSize=10")
	expect(t, r, 200)
	r.into(t, &all)
	if all.Total != 1500 || len(all.Items) != 10 || all.Page != 1 {
		t.Fatalf("total %d items %d page %d", all.Total, len(all.Items), all.Page)
	}
	// Pages do not overlap and offset agrees with page.
	var p2, off issueList
	a.get(token, "/api/v1/issues?pageSize=10&page=2").into(t, &p2)
	a.get(token, "/api/v1/issues?limit=10&offset=10").into(t, &off)
	if p2.Items[0].ID == all.Items[0].ID || p2.Items[0].ID != off.Items[0].ID {
		t.Fatal("page 2 must differ from page 1 and equal offset 10")
	}
	// A page size above the cap is cut.
	var big issueList
	a.get(token, "/api/v1/issues?pageSize=5000").into(t, &big)
	if len(big.Items) != 200 {
		t.Fatalf("cap gave %d rows", len(big.Items))
	}
	// Sort by priority descending then ascending.
	var hi, lo issueList
	a.get(token, "/api/v1/issues?sort=priority&dir=desc&pageSize=5").into(t, &hi)
	a.get(token, "/api/v1/issues?sort=priority&dir=asc&pageSize=5").into(t, &lo)
	if hi.Items[0].Priority != "urgent" || lo.Items[0].Priority != "low" {
		t.Fatalf("priority sort: %s then %s", hi.Items[0].Priority, lo.Items[0].Priority)
	}
	// A sort key outside the list is ignored, not injected.
	expect(t, a.get(token, "/api/v1/issues?sort=title;DROP+TABLE+issues"), 200)
	// Filters combine and the total follows them.
	var f issueList
	a.get(token, "/api/v1/issues?type=bug&priority=high,urgent&open=1&pageSize=200").into(t, &f)
	if f.Total == 0 || f.Total >= 1500 {
		t.Fatalf("filter total %d", f.Total)
	}
	for _, it := range f.Items {
		if it.Type != "bug" || (it.Priority != "high" && it.Priority != "urgent") || it.StatusCategory == "done" {
			t.Fatalf("row outside filter: %+v", it)
		}
	}
	var web issueList
	a.get(token, "/api/v1/issues?project=WEB&pageSize=200").into(t, &web)
	for _, it := range web.Items {
		if it.ProjectKey != "WEB" {
			t.Fatalf("project filter leaked %s", it.Key)
		}
	}
	var q issueList
	a.get(token, "/api/v1/issues?q="+web.Items[0].Key).into(t, &q)
	if q.Total != 1 || q.Items[0].Key != web.Items[0].Key {
		t.Fatalf("key search found %d", q.Total)
	}
	var none issueList
	a.get(token, "/api/v1/issues?assignee=none&sprint=none&pageSize=200").into(t, &none)
	for _, it := range none.Items {
		if it.AssigneeID != nil || it.SprintID != nil {
			t.Fatal("assignee=none and sprint=none must match only unassigned backlog rows")
		}
	}
	var mine issueList
	a.get(token, "/api/v1/issues?assignee=me&pageSize=200").into(t, &mine)
	for _, it := range mine.Items {
		if it.AssigneeName != "Mia Member" {
			t.Fatalf("assignee=me returned %s", it.AssigneeName)
		}
	}
}

func TestCreateIssueValidation(t *testing.T) {
	a := newApp(t, 200)
	token := a.member()
	r := a.send(token, "POST", "/api/v1/issues", map[string]any{"projectId": 1, "title": "  ", "type": "saga", "estimate": 500, "priority": "asap", "dueDate": "tomorrow"})
	expect(t, r, 422)
	var p Problem
	r.into(t, &p)
	for _, f := range []string{"title", "type", "estimate", "priority", "dueDate"} {
		if p.Fields[f] == "" {
			t.Errorf("no message for %s: %v", f, p.Fields)
		}
	}
	if a.count(`SELECT count(*) FROM issues`) != 200 {
		t.Fatal("a rejected create must not insert")
	}
	// Domain rules: the parent must be an epic of the same project.
	var epicIssue, storyIssue IssueDetail
	a.send(token, "POST", "/api/v1/issues", map[string]any{"projectId": 1, "title": "An epic", "type": "epic"}).into(t, &epicIssue)
	a.send(token, "POST", "/api/v1/issues", map[string]any{"projectId": 1, "title": "A story", "type": "story"}).into(t, &storyIssue)
	epic, story := epicIssue.ID, storyIssue.ID
	r = a.send(token, "POST", "/api/v1/issues", map[string]any{"projectId": 1, "title": "Child", "parentId": story})
	expect(t, r, 422)
	r = a.send(token, "POST", "/api/v1/issues", map[string]any{"projectId": 1, "title": "Child", "parentId": epic, "labels": []string{"frontend"}, "estimate": 3, "priority": "high"})
	expect(t, r, 201)
	var d IssueDetail
	r.into(t, &d)
	if d.ParentID == nil || *d.ParentID != epic || d.Key == "" || d.Estimate != 3 || len(d.Labels) != 1 || d.Version != 1 {
		t.Fatalf("created issue: %+v", d)
	}
	r = a.send(token, "POST", "/api/v1/issues", map[string]any{"projectId": 1, "title": "Child", "unknownField": 1})
	expect(t, r, 400)
}

func TestIdempotentCreate(t *testing.T) {
	a := newApp(t, 200)
	token := a.member()
	body := map[string]any{"projectId": 2, "title": "Only once"}
	first := a.sendKey(token, "POST", "/api/v1/issues", "same-key", body)
	expect(t, first, 201)
	second := a.sendKey(token, "POST", "/api/v1/issues", "same-key", body)
	expect(t, second, 201)
	if second.Header.Get("Idempotent-Replay") != "true" || !bytes.Equal(first.Raw, second.Raw) {
		t.Fatal("the repeat must return the stored response")
	}
	if n := a.count(`SELECT count(*) FROM issues WHERE title='Only once'`); n != 1 {
		t.Fatalf("%d issues created", n)
	}
	if n := a.count(`SELECT count(*) FROM audit WHERE idempotency_key='same-key'`); n != 1 {
		t.Fatalf("%d audit rows for one write", n)
	}
	other := a.sendKey(token, "POST", "/api/v1/issues", "same-key", map[string]any{"projectId": 2, "title": "Different"})
	expect(t, other, 422)
	// A failed request stores nothing, so the corrected request can use the same key.
	bad := a.sendKey(token, "POST", "/api/v1/issues", "fix-key", map[string]any{"projectId": 2})
	expect(t, bad, 422)
	good := a.sendKey(token, "POST", "/api/v1/issues", "fix-key", map[string]any{"projectId": 2, "title": "Now valid"})
	expect(t, good, 201)
	// The same key from another user is another request.
	expect(t, a.sendKey(a.admin(), "POST", "/api/v1/issues", "same-key", body), 201)
	if n := a.count(`SELECT count(*) FROM issues WHERE title='Only once'`); n != 2 {
		t.Fatalf("%d issues after the second user", n)
	}
}

func TestUpdateConflictAndActivity(t *testing.T) {
	a := newApp(t, 200)
	token := a.member()
	r := a.send(token, "POST", "/api/v1/issues", map[string]any{"projectId": 1, "title": "Versioned"})
	var d IssueDetail
	r.into(t, &d)
	path := fmt.Sprintf("/api/v1/issues/%d", d.ID)
	r = a.send(token, "PUT", path, map[string]any{"version": 1, "status": "in_progress", "assigneeId": 3})
	expect(t, r, 200)
	r.into(t, &d)
	if d.Version != 2 || d.Status != "in_progress" || d.AssigneeID == nil {
		t.Fatalf("after update: %+v", d)
	}
	r = a.send(token, "PUT", path, map[string]any{"version": 1, "title": "Stale"})
	expect(t, r, 409)
	var p Problem
	r.into(t, &p)
	if p.Code != "version_conflict" || p.Current == nil {
		t.Fatalf("conflict body: %s", r.Raw)
	}
	expect(t, a.send(token, "PUT", path, map[string]any{"title": "No version"}), 422)
	expect(t, a.send(token, "PUT", path, map[string]any{"version": 2, "status": "nonsense"}), 422)
	var act struct{ Items []ActivityRow }
	a.get(token, path+"/activity").into(t, &act)
	fields := map[string]bool{}
	for _, it := range act.Items {
		fields[it.Kind+":"+it.Field] = true
	}
	if !fields["created:"] || !fields["changed:status"] || !fields["changed:assignee"] {
		t.Fatalf("history: %v", fields)
	}
	byKey := a.get(token, "/api/v1/issue-keys/"+strings.ToLower(d.Key))
	expect(t, byKey, 200)
	expect(t, a.get(token, "/api/v1/issues/99999999"), 404)
}

func TestEpicCannotCloseWithOpenChildren(t *testing.T) {
	a := newApp(t, 200)
	token := a.admin()
	r := a.send(token, "POST", "/api/v1/issues", map[string]any{"projectId": 1, "title": "Epic", "type": "epic"})
	var epic IssueDetail
	r.into(t, &epic)
	expect(t, a.send(token, "POST", "/api/v1/issues", map[string]any{"projectId": 1, "title": "Child", "parentId": epic.ID}), 201)
	r = a.send(token, "PUT", fmt.Sprintf("/api/v1/issues/%d", epic.ID), map[string]any{"version": 1, "status": "done"})
	expect(t, r, 422)
	var p Problem
	r.into(t, &p)
	if p.Fields["status"] == "" {
		t.Fatalf("no status message: %s", r.Raw)
	}
	expect(t, a.send(token, "DELETE", fmt.Sprintf("/api/v1/issues/%d", epic.ID), nil), 422)
}

func TestBulkUpdateIsAllOrNothing(t *testing.T) {
	a := newApp(t, 400)
	token := a.member()
	var list issueList
	a.get(token, "/api/v1/issues?project=1&type=task&open=1&pageSize=5").into(t, &list)
	ids := []int64{}
	for _, it := range list.Items {
		ids = append(ids, it.ID)
	}
	r := a.send(token, "POST", "/api/v1/issues/bulk", map[string]any{"ids": ids, "patch": map[string]any{"priority": "urgent", "addLabels": []string{"release"}}})
	expect(t, r, 200)
	var got issueList
	a.get(token, fmt.Sprintf("/api/v1/issues?project=1&type=task&priority=urgent&label=release&pageSize=200")).into(t, &got)
	if got.Total < len(ids) {
		t.Fatalf("only %d of %d issues changed", got.Total, len(ids))
	}
	// One issue from another project cannot take a sprint of project 1.
	var other int64
	_ = a.store.db.QueryRow(`SELECT id FROM issues WHERE project=2 LIMIT 1`).Scan(&other)
	var sprint int64
	_ = a.store.db.QueryRow(`SELECT id FROM sprints WHERE project=1 AND state='planned' LIMIT 1`).Scan(&sprint)
	before := a.count(`SELECT count(*) FROM issues WHERE sprint=?`, sprint)
	r = a.send(token, "POST", "/api/v1/issues/bulk", map[string]any{"ids": []int64{ids[0], other}, "patch": map[string]any{"sprintId": sprint}})
	expect(t, r, 422)
	var p Problem
	r.into(t, &p)
	if len(p.Failures) != 1 || p.Failures[0].ID != other || p.Failures[0].Fields["sprintId"] == "" {
		t.Fatalf("failures: %s", r.Raw)
	}
	if a.count(`SELECT count(*) FROM issues WHERE sprint=?`, sprint) != before {
		t.Fatal("a failed bulk update must change nothing")
	}
	expect(t, a.send(token, "POST", "/api/v1/issues/bulk", map[string]any{"ids": []int64{}, "patch": map[string]any{"priority": "low"}}), 422)
}

func TestSprintLifecycle(t *testing.T) {
	a := newApp(t, 600)
	admin := a.admin()
	var active, planned, second int64
	_ = a.store.db.QueryRow(`SELECT id FROM sprints WHERE project=1 AND state='active'`).Scan(&active)
	_ = a.store.db.QueryRow(`SELECT id FROM sprints WHERE project=1 AND state='planned' ORDER BY id LIMIT 1`).Scan(&planned)
	_ = a.store.db.QueryRow(`SELECT id FROM sprints WHERE project=1 AND state='planned' ORDER BY id DESC LIMIT 1`).Scan(&second)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/v1/sprints/%d/start", planned), nil), 409) // one is active
	r := a.send(admin, "POST", "/api/v1/sprints", map[string]any{"projectId": 1, "name": "", "startDate": "2027-02-10", "endDate": "2027-02-01", "capacity": -4})
	expect(t, r, 422)
	var p Problem
	r.into(t, &p)
	if p.Fields["name"] == "" || p.Fields["endDate"] == "" || p.Fields["capacity"] == "" {
		t.Fatalf("sprint messages: %v", p.Fields)
	}
	open := a.count(`SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.sprint=? AND w.category<>'done'`, active)
	r = a.send(admin, "POST", fmt.Sprintf("/api/v1/sprints/%d/close", active), map[string]any{"moveOpenTo": planned})
	expect(t, r, 200)
	if a.count(`SELECT count(*) FROM issues i JOIN workflow_statuses w ON w.project=i.project AND w.key=i.status WHERE i.sprint=? AND w.category<>'done'`, active) != 0 {
		t.Fatal("open issues must leave a closed sprint")
	}
	if open > 0 && a.count(`SELECT count(*) FROM issues WHERE sprint=?`, planned) < open {
		t.Fatal("open issues should have moved to the planned sprint")
	}
	expect(t, a.send(admin, "PUT", fmt.Sprintf("/api/v1/sprints/%d", active), map[string]any{"name": "Late"}), 409)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/v1/sprints/%d/start", planned), nil), 200)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/v1/sprints/%d/start", second), nil), 409)
	var list struct{ Items []SprintRow }
	a.get(admin, "/api/v1/sprints?project=WEB&state=active").into(t, &list)
	if len(list.Items) != 1 || list.Items[0].ID != planned {
		t.Fatalf("active sprints: %+v", list.Items)
	}
}

func TestProjectsWorkflowAndLabels(t *testing.T) {
	a := newApp(t, 100)
	admin := a.admin()
	r := a.send(admin, "POST", "/api/v1/projects", map[string]any{"key": "web", "name": "Duplicate"})
	expect(t, r, 422)
	r = a.send(admin, "POST", "/api/v1/projects", map[string]any{"key": "OPS", "name": "Operations"})
	expect(t, r, 201)
	var pd ProjectDetail
	r.into(t, &pd)
	if len(pd.Workflow) != 5 {
		t.Fatalf("default workflow has %d statuses", len(pd.Workflow))
	}
	flow := map[string]any{"statuses": []map[string]string{{"key": "open", "name": "Open", "category": "todo"}, {"key": "closed", "name": "Closed", "category": "done"}}}
	expect(t, a.send(admin, "PUT", fmt.Sprintf("/api/v1/projects/%d/workflow", pd.ID), flow), 200)
	// A status that issues use cannot be dropped.
	r = a.send(admin, "PUT", "/api/v1/projects/1/workflow", flow)
	expect(t, r, 422)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/v1/projects/%d/labels", pd.ID), map[string]any{"name": "urgent-fix", "color": "#ff0000"}), 201)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/v1/projects/%d/labels", pd.ID), map[string]any{"name": "urgent-fix", "color": "red"}), 422)
}

func TestCommentsAndSavedViews(t *testing.T) {
	a := newApp(t, 100)
	token := a.member()
	expect(t, a.send(token, "POST", "/api/v1/issues/1/comments", map[string]any{"body": " "}), 422)
	expect(t, a.send(token, "POST", "/api/v1/issues/1/comments", map[string]any{"body": "Hello"}), 201)
	var page struct {
		Items []CommentRow
		Total int
	}
	a.get(token, "/api/v1/issues/1/comments?pageSize=100").into(t, &page)
	if page.Total == 0 || page.Items[len(page.Items)-1].Body != "Hello" {
		t.Fatalf("comments: %+v", page)
	}
	expect(t, a.send(token, "POST", "/api/v1/saved-views", map[string]any{"name": "Mine", "filters": map[string]any{"status": "todo"}, "shared": true}), 201)
	expect(t, a.send(token, "POST", "/api/v1/saved-views", map[string]any{"name": "Mine", "filters": map[string]any{}}), 422)
	var views struct{ Items []SavedView }
	a.get(a.viewer(), "/api/v1/saved-views").into(t, &views)
	found := false
	for _, v := range views.Items {
		found = found || v.Name == "Mine"
	}
	if !found {
		t.Fatal("a shared view must be visible to others")
	}
}

func TestReports(t *testing.T) {
	a := newApp(t, 1200)
	token := a.viewer()
	r := a.get(token, "/api/v1/dashboard")
	expect(t, r, 200)
	d := r.obj(t)
	if len(d["weekly"].([]any)) != 12 || len(d["byStatus"].([]any)) == 0 || d["totals"].(map[string]any)["issues"].(float64) != 1200 {
		t.Fatalf("dashboard: %s", r.Raw)
	}
	r = a.get(token, "/api/v1/board?project=WEB&sprint=active")
	expect(t, r, 200)
	var board struct {
		Columns []BoardColumn
	}
	r.into(t, &board)
	if len(board.Columns) != 5 {
		t.Fatalf("%d columns", len(board.Columns))
	}
	expect(t, a.get(token, "/api/v1/board"), 422)
	r = a.get(token, "/api/v1/roadmap?project=API")
	expect(t, r, 200)
	var road struct {
		Items []EpicRow
	}
	r.into(t, &road)
	if len(road.Items) == 0 || road.Items[0].StartDate == "" {
		t.Fatalf("roadmap: %s", r.Raw)
	}
	var first IssueRow
	var list issueList
	a.get(token, "/api/v1/issues?pageSize=1").into(t, &list)
	first = list.Items[0]
	r = a.get(token, "/api/v1/search?q="+first.Key)
	expect(t, r, 200)
	var found struct{ Issues []IssueRow }
	r.into(t, &found)
	if len(found.Issues) == 0 || found.Issues[0].Key != first.Key {
		t.Fatalf("search for %s: %s", first.Key, r.Raw)
	}
	expect(t, a.get(token, "/api/v1/activity?pageSize=20"), 200)
	expect(t, a.get(token, "/api/v1/projects"), 200)
	expect(t, a.get(token, "/api/v1/users?q=ada"), 200)
	expect(t, a.get(token, "/api/v1/demo-users"), 200)
}

func TestPreferences(t *testing.T) {
	a := newApp(t, 50)
	token := a.viewer()
	expect(t, a.send(token, "PUT", "/api/v1/preferences", map[string]any{"locale": "fr"}), 422)
	expect(t, a.send(token, "PUT", "/api/v1/preferences", map[string]any{"locale": "nb", "mode": "dark", "density": "normal"}), 200)
	expect(t, a.send(token, "PUT", "/api/v1/preferences", map[string]any{"density": "huge"}), 422)
	expect(t, a.send(token, "PUT", "/api/v1/preferences", map[string]any{"theme": "light"}), 200)
	s := a.get(token, "/api/v1/session").obj(t)
	p := s["preferences"].(map[string]any)
	if p["locale"] != "nb" || p["mode"] != "light" || p["density"] != "normal" {
		t.Fatalf("preferences: %v", s)
	}
}

// TestSprintPlanningScreen follows the calls of the sprint plan screen: the backlog candidates of
// a project, a bulk move into a sprint and back out, and the shapes the Elm decoders read.
func TestSprintPlanningScreen(t *testing.T) {
	a := newApp(t, 600)
	member := a.member()
	var planned int64
	_ = a.store.db.QueryRow(`SELECT id FROM sprints WHERE project=1 AND state='planned' ORDER BY id LIMIT 1`).Scan(&planned)
	var cands struct{ Items []IssueRow }
	a.get(member, "/api/v1/issues?project=1&sprint=none&open=1&pageSize=3").into(t, &cands)
	if len(cands.Items) == 0 {
		t.Skip("seed has no open backlog issue")
	}
	ids := []int64{}
	for _, it := range cands.Items {
		ids = append(ids, it.ID)
	}
	expect(t, a.send(member, "POST", "/api/v1/issues/bulk", map[string]any{"ids": ids, "patch": map[string]any{"sprintId": planned}}), 200)
	var in struct {
		Items []IssueRow
		Total int
	}
	a.get(member, fmt.Sprintf("/api/v1/issues?sprint=%d&pageSize=200", planned)).into(t, &in)
	for _, id := range ids {
		found := false
		for _, it := range in.Items {
			found = found || (it.ID == id && it.SprintID != nil && *it.SprintID == planned)
		}
		if !found {
			t.Fatalf("issue %d should be in sprint %d", id, planned)
		}
	}
	expect(t, a.send(member, "POST", "/api/v1/issues/bulk", map[string]any{"ids": ids, "patch": map[string]any{"sprintId": nil}}), 200)
	if a.count(`SELECT count(*) FROM issues WHERE id IN (?,?,?) AND sprint IS NOT NULL`, ids[0], ids[len(ids)-1], ids[0]) != 0 {
		t.Fatal("issues should be back in the backlog")
	}
	// A member cannot plan a sprint lifecycle.
	expect(t, a.send(member, "POST", fmt.Sprintf("/api/v1/sprints/%d/start", planned), nil), 403)
	// A viewer cannot move issues.
	expect(t, a.send(a.viewer(), "POST", "/api/v1/issues/bulk", map[string]any{"ids": ids, "patch": map[string]any{"sprintId": planned}}), 403)
	// The project detail has what the project screen reads.
	var d map[string]any
	a.get(member, "/api/v1/projects/1").into(t, &d)
	for _, k := range []string{"leadId", "leadName", "description", "archived", "issueCount", "openCount", "workflow", "members", "labels"} {
		if _, ok := d[k]; !ok {
			t.Fatalf("project detail lacks %q: %v", k, d)
		}
	}
}
