package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// ---- helpers ----

// raw sends a request with the given headers and returns the whole response.
func (c *client) raw(method, path string, body []byte, headers map[string]string) (*http.Response, []byte) {
	c.e.t.Helper()
	req, _ := http.NewRequest(method, c.e.ts.URL+path, bytes.NewReader(body))
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	res, err := c.http.Do(req)
	if err != nil {
		c.e.t.Fatal(err)
	}
	defer res.Body.Close()
	out, _ := io.ReadAll(res.Body)
	return res, out
}

func jsonHeaders(key string) map[string]string {
	h := map[string]string{"Content-Type": "application/json"}
	if key != "" {
		h[idempotencyKey] = key
	}
	return h
}

// rowCounts is the row count of every table, so a test can prove nothing was written.
func rowCounts(t *testing.T, e *env) string {
	t.Helper()
	rows, err := e.store.db.Query(`SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name`)
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for rows.Next() {
		var n string
		rows.Scan(&n)
		names = append(names, n)
	}
	rows.Close()
	var out strings.Builder
	for _, n := range names {
		fmt.Fprintf(&out, "%s=%d ", n, count(t, e, `SELECT COUNT(*) FROM `+n))
	}
	return out.String()
}

func (e *env) anon() *client {
	return &client{e: e, http: &http.Client{}}
}

func concretePath(pattern string) string {
	return strings.NewReplacer("{id}", "1", "{macro}", "1", "{tile}", "counts", "{key}", "system-breached", "{token}", "no-such-token").Replace(pattern)
}

// ---- 1.6: permissions and the route table ----

func TestEveryWriteNeedsItsPermission(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	if len(permissions) != 35 {
		t.Fatalf("%d permissions, the plan names 35", len(permissions))
	}
	clients := map[string]*client{"observer": e.observer(), "agent": e.agent(), "editor": e.editor(), "lead": e.lead(), "admin": e.admin()}
	for _, rt := range e.s.app.Routes() {
		if rt.Permission == klar.Public {
			continue
		}
		if rt.Permission == klar.Anyone {
			// The one change a stranger may make: rating a ticket with a survey link.
			if key := rt.Method + " " + rt.Pattern; key != "POST /api/surveys/{token}" {
				t.Fatalf("%s is open to anyone", key)
			}
			continue
		}
		if _, ok := permissions[rt.Permission]; !ok && rt.Permission != klar.SignedIn {
			t.Fatalf("%s %s names the permission %q, which is not in the map", rt.Method, rt.Pattern, rt.Permission)
		}
		path := concretePath(rt.Pattern)
		status, _ := e.anon().do(rt.Method, path, map[string]any{}, "anon-key")
		if status != 401 {
			t.Fatalf("anonymous %s %s: %d, want 401", rt.Method, path, status)
		}
		if rt.Permission == klar.SignedIn {
			continue // a route that needs only a session
		}
		for role, cl := range clients {
			if (&User{Role: role}).Can(rt.Permission) {
				continue
			}
			before := rowCounts(t, e)
			status, body := cl.do(rt.Method, path, map[string]any{}, "perm-key-"+role)
			if status != 403 {
				t.Fatalf("%s %s as %s: %d %s, want 403", rt.Method, path, role, status, body)
			}
			if after := rowCounts(t, e); after != before {
				t.Fatalf("%s %s as %s wrote rows:\n%s\n%s", rt.Method, path, role, before, after)
			}
		}
	}
}

// TestQueryRoutesWriteNothing walks the table; Helpdesk has no query route yet, so the
// walk is empty, and the first one added is covered without editing this test.
func TestQueryRoutesWriteNothing(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	for _, rt := range e.s.app.Routes() {
		if rt.Kind != "query" {
			continue
		}
		before := rowCounts(t, e)
		lead.do(rt.Method, concretePath(rt.Pattern), map[string]any{}, "")
		if after := rowCounts(t, e); after != before {
			t.Fatalf("query route %s wrote rows", rt.Pattern)
		}
	}
}

// routeTests names the test that exercises each route. A route without an entry, or an
// entry whose test does not exist, fails TestEveryRouteHasATest.
var routeTests = map[string]string{
	"GET /api/health":                              "TestHealth",
	"POST /api/session":                            "TestSignInAndSession",
	"GET /api/session":                             "TestSignInAndSession",
	"DELETE /api/session":                          "TestSignInAndSession",
	"PUT /api/preferences":                         "TestEveryWriteIsAudited",
	"PUT /api/me/password":                         "TestChangeOwnPassword",
	"PUT /api/users/{id}/password":                 "TestResetPassword",
	"PUT /api/me":                                  "TestProfile",
	"GET /api/roles":                               "TestRolesAndPermissionTable",
	"GET /api/counts":                              "TestCounts",
	"GET /api/inbox":                               "TestInboxOrder",
	"POST /api/inbox/next":                         "TestTakeNextIsAtomic",
	"POST /api/tickets/{id}/snooze":                "TestSnooze",
	"GET /api/demo-users":                          "TestSessionDemoSwitch",
	"POST /api/demo-session":                       "TestSessionDemoSwitch",
	"POST /api/demo/customer-reply":                "TestReplyNewActivity409",
	"POST /api/demo/new-ticket":                    "TestDemoNewTicketAndRoutesNeedDemo",
	"POST /api/demo/csat":                          "TestNotificationWriters",
	"GET /api/changes":                             "TestChangesSince",
	"GET /api/notifications":                       "TestNotificationWriters",
	"POST /api/notifications/read":                 "TestNotificationReadAndDismiss",
	"POST /api/notifications/dismiss":              "TestNotificationReadAndDismiss",
	"POST /api/demo/presence":                      "TestDemoPresence",
	"GET /api/tickets/{id}/presence":               "TestPresenceExpires",
	"GET /api/tickets":                             "TestTicketListPagingSortingFiltering",
	"POST /api/tickets":                            "TestCreateTicketValidation",
	"GET /api/tickets/{id}":                        "TestCreateTicketValidation",
	"PUT /api/tickets/{id}":                        "TestVersionConflictAndPermissions",
	"POST /api/tickets/{id}/messages":              "TestMessagesMacrosAndSLA",
	"GET /api/tickets/{id}/messages":               "TestMessagePaging",
	"PUT /api/tickets/{id}/draft":                  "TestDraftSaveLoadDeleteOnSend",
	"POST /api/tickets/{id}/macros/{macro}":        "TestMessagesMacrosAndSLA",
	"POST /api/tickets/{id}/followers":             "TestFollowers",
	"POST /api/tickets/{id}/survey":                "TestSurveyLink",
	"GET /api/surveys/{token}":                     "TestSurveyRating",
	"POST /api/surveys/{token}":                    "TestSurveyRating",
	"POST /api/attachments":                        "TestAttachmentLimits",
	"GET /api/attachments/{id}":                    "TestAttachmentDownloadVisibility",
	"DELETE /api/attachments/{id}":                 "TestAttachmentRemove",
	"POST /api/tickets/{id}/merge":                 "TestMergeMovesMessages",
	"POST /api/tickets/{id}/link":                  "TestLinkProblem",
	"POST /api/tickets/{id}/solve-incidents":       "TestSolveIncidents",
	"GET /api/customers":                           "TestCustomerAndOrganisationScreens",
	"GET /api/customers/{id}":                      "TestCustomerAndOrganisationScreens",
	"POST /api/customers":                          "TestCustomerDuplicateEmail",
	"PUT /api/customers/{id}":                      "TestCustomerVersionConflict",
	"GET /api/shifts":                              "TestShiftWeek",
	"GET /api/shifts/coverage":                     "TestShiftCoverage",
	"POST /api/shifts":                             "TestShiftWrites",
	"PUT /api/shifts/{id}":                         "TestShiftWrites",
	"DELETE /api/shifts/{id}":                      "TestShiftWrites",
	"POST /api/customer-imports":                   "TestImportCheck",
	"POST /api/customer-imports/{id}/confirm":      "TestImportConfirm",
	"GET /api/reports/csat":                        "TestCsatDefinition",
	"GET /api/reports/agents":                      "TestAgentReport",
	"GET /api/organisations":                       "TestCustomerAndOrganisationScreens",
	"GET /api/organisations/{id}":                  "TestOrganisationDetail",
	"GET /api/organisations/{id}/plan-changes":     "TestOrganisationPlanChange",
	"POST /api/organisations":                      "TestCreateOrganisation",
	"PUT /api/organisations/{id}":                  "TestOrganisationPlanChange",
	"GET /api/users":                               "TestPermissionsByRole",
	"POST /api/users":                              "TestPermissionsByRole",
	"GET /api/users/{id}":                          "TestUsersListAndDetail",
	"PUT /api/users/{id}":                          "TestUserVersionConflict",
	"GET /api/queues":                              "TestTicketListPagingSortingFiltering",
	"GET /api/tags":                                "TestTicketUpdate",
	"GET /api/topics":                              "TestTopicsEndpoint",
	"POST /api/topics":                             "TestTopicWrites",
	"PUT /api/topics/{id}":                         "TestTopicWrites",
	"POST /api/tags":                               "TestEveryWriteIsAudited",
	"PUT /api/tags/{id}":                           "TestTagRenameAndArchive",
	"POST /api/queues":                             "TestCreateQueue",
	"PUT /api/queues/{id}":                         "TestQueueRestrictedSwitch",
	"PUT /api/queues/{id}/members":                 "TestQueueMembers",
	"GET /api/macros":                              "TestMessagesMacrosAndSLA",
	"POST /api/macros":                             "TestPermissionsByRole",
	"POST /api/macros/preview":                     "TestUnknownPlaceholder422",
	"PUT /api/macros/{id}":                         "TestMessagesMacrosAndSLA",
	"DELETE /api/macros/{id}":                      "TestMessagesMacrosAndSLA",
	"PUT /api/sla/plans/{id}":                      "TestSlaPlanUpdate",
	"PUT /api/sla/plans/order":                     "TestSlaPlanUpdate",
	"GET /api/sla/recalculate":                     "TestRecalculateActive",
	"POST /api/sla/recalculate":                    "TestRecalculateActive",
	"PUT /api/calendars/{id}":                      "TestCalendarUpdate",
	"GET /api/sla/plans":                           "TestSlaPlansRoute",
	"GET /api/calendars":                           "TestSlaPlansRoute",
	"GET /api/sla/preview":                         "TestSlaPreview",
	"GET /api/views":                               "TestSettingsViewsAndSearch",
	"POST /api/views":                              "TestEveryWriteIsAudited",
	"DELETE /api/views/{key}":                      "TestViewsPerViewWrites",
	"PUT /api/views/{key}":                         "TestViewsPerViewWrites",
	"GET /api/tickets/export.csv":                  "TestTicketExportCsv",
	"GET /api/customers/export.csv":                "TestCustomerExportCsv",
	"POST /api/tickets/bulk":                       "TestBulkByFilter",
	"GET /api/automations":                         "TestAutomationRoutes",
	"POST /api/automations":                        "TestAutomationRoutes",
	"GET /api/automations/{id}":                    "TestAutomationRoutes",
	"PUT /api/automations/{id}":                    "TestAutomationRoutes",
	"DELETE /api/automations/{id}":                 "TestAutomationEditAndDelete",
	"PUT /api/automations/order":                   "TestOrderSave",
	"POST /api/automations/match-count":            "TestMatchCountEqualsDryRun",
	"POST /api/automations/dry-run":                "TestMatchCountEqualsDryRun",
	"GET /api/automation-runs":                     "TestTriggerRunsInTransaction",
	"GET /api/dashboard/{tile}":                    "TestDashboardTilesAgreeWithList",
	"GET /api/reports/sla":                         "TestSlaReportAgreesWithList",
	"GET /api/reports/volume":                      "TestVolumeBacklogIdentity",
	"GET /api/audit/export.csv":                    "TestAuditExportCsv",
	"GET /api/print/ticket/{id}":                   "TestPrintHidesNotes",
	"GET /api/audit":                               "TestEveryWriteIsAudited",
	"GET /api/kb/categories":                       "TestDraftVisibleToAuthorOnly",
	"GET /api/kb/articles":                         "TestArticleSearch",
	"GET /api/kb/articles/{id}":                    "TestDraftVisibleToAuthorOnly",
	"GET /api/kb/articles/{id}/revisions":          "TestRevisionOnSave",
	"POST /api/kb/articles":                        "TestArticleStatusTransitions",
	"PUT /api/kb/articles/{id}":                    "TestRevisionOnSave",
	"POST /api/kb/articles/{id}/status":            "TestArticleStatusTransitions",
	"POST /api/kb/articles/{id}/restore":           "TestRestoreRevision",
	"POST /api/kb/categories":                      "TestCategoryWrites",
	"PUT /api/kb/categories/{id}":                  "TestCategoryWrites",
	"GET /api/help/{token}":                        "TestHelpArticle",
	"GET /api/search":                              "TestSearchKinds",
	"GET /api/tickets/{id}/suggestions":            "TestSuggestionsAreDeterministic",
	"POST /api/tickets/{id}/suggestions":           "TestSuggestionsAreDeterministic",
	"POST /api/tickets/{id}/suggestions/decisions": "TestDecisionsApplyApprovedOnly",
	"GET /api/tickets/{id}/assist":                 "TestAssistIntents",
	"POST /api/tickets/{id}/assist":                "TestAssistIntents",
	"GET /api/assist/runs/{id}":                    "TestAssistChunks",
	"DELETE /api/assist/runs/{id}":                 "TestAssistChunks",
}

func TestEveryRouteHasATest(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	files, _ := filepath.Glob("*_test.go")
	var source strings.Builder
	for _, f := range files {
		raw, _ := os.ReadFile(f)
		source.Write(raw)
	}
	seen := map[string]bool{}
	for _, rt := range e.s.app.Routes() {
		key := rt.Method + " " + rt.Pattern
		seen[key] = true
		name, ok := routeTests[key]
		if !ok {
			t.Fatalf("route %s has no entry in routeTests", key)
		}
		if !strings.Contains(source.String(), "func "+name+"(") {
			t.Fatalf("route %s names %s, which does not exist", key, name)
		}
	}
	for key := range routeTests {
		if !seen[key] {
			t.Fatalf("routeTests lists %s, which is not a route", key)
		}
	}
}

// ---- 1.12: lists ----

func TestListInjection(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	c := e.lead()
	var all Page[Ticket]
	c.get("/api/tickets", &all)
	for _, q := range []string{
		"sort=id%3BDROP+TABLE+users", "dir=asc%3B--", "status=a'+OR+'1'%3D'1", "priority=x'--", "queue=1)+OR+(1%3D1", "assignee=1+OR+1%3D1", "from=2026-13-40", "to=yesterday", "sla=x'",
	} {
		if status := c.get("/api/tickets?"+q, nil); status != 422 {
			t.Fatalf("%s answered %d, want 422", q, status)
		}
	}
	var hit Page[Ticket]
	if c.get("/api/tickets?q=%25'+OR+1%3D1+--", &hit) != 200 || hit.Total != 0 {
		t.Fatalf("a quote in q matched %d rows", hit.Total)
	}
	var percent Page[Ticket]
	if c.get("/api/tickets?q=%25", &percent) != 200 || percent.Total != 0 {
		t.Fatalf("a bare %% matched %d tickets: it must be escaped", percent.Total)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM users`); n == 0 {
		t.Fatal("the users table is gone")
	}
	for _, path := range []string{"/api/audit?from=2026-02-31", "/api/customers?sort=x", "/api/organisations?plan=gold", "/api/audit?pageSize=500"} {
		if status := c.get(path, nil); status != 422 {
			t.Fatalf("%s answered %d, want 422", path, status)
		}
	}
	var ranged Page[Ticket]
	c.get("/api/tickets?from=2026-11-01&to=2026-11-30&pageSize=200", &ranged)
	for _, tk := range ranged.Items {
		if s := string(tk.CreatedAt); s < "2026-11-01" || s >= "2026-12-01" {
			t.Fatalf("ticket %d created %s is outside the range", tk.ID, s)
		}
	}
}

// ---- 1.9: audit ----

func TestEveryWriteIsAuditedGeneric(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	e.s.app.Route("POST /api/probes", klar.SignedIn, func(c *klar.Ctx[*User]) (any, error) { c.Status = http.StatusNoContent; return nil, nil })
	c := e.agent()
	before := count(t, e, `SELECT COUNT(*) FROM klar_audit`)
	if status, _ := c.write("POST", "/api/probes", map[string]any{}); status != 204 {
		t.Fatalf("probe: %d", status)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit`) != before+1 || count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE action='request.write'`) != 1 {
		t.Fatal("a write that audited nothing got no generic row")
	}
}

// ---- 1.10: versions ----

func TestUserVersionConflict(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	admin := e.admin()
	var users struct{ Items []User }
	admin.get("/api/users", &users)
	var jonas User
	for _, u := range users.Items {
		if u.Email == "agent2@helpdesk.test" {
			jonas = u
		}
	}
	edit := func(name string) (int, []byte) {
		return admin.write("PUT", fmt.Sprintf("/api/users/%d", jonas.ID), map[string]any{"name": name, "role": "agent", "version": jonas.Version})
	}
	if status, body := edit("Jonas M."); status != 200 {
		t.Fatalf("first save: %d %s", status, body)
	}
	status, body := edit("Jonas Again")
	var p struct {
		Code    string `json:"code"`
		Current User   `json:"current"`
	}
	decodeInto(t, body, &p)
	if status != 409 || p.Code != "conflict" || p.Current.Name != "Jonas M." || p.Current.Version != jonas.Version+1 {
		t.Fatalf("second save from the same version: %d %s", status, body)
	}
}

// ---- 1.11 and 1.13: errors, moments, languages ----

func TestNorwegianMessages(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	agent, lead, admin := e.agent(), e.lead(), e.admin()
	steps := []struct {
		c      *client
		method string
		path   string
		body   any
		status int
	}{
		{e.anon(), "POST", "/api/session", map[string]string{"email": "", "password": ""}, 422},
		{e.anon(), "POST", "/api/session", map[string]string{"email": "agent@helpdesk.test", "password": "wrong"}, 401},
		{agent, "POST", "/api/tickets", map[string]any{"subject": "", "body": "", "priority": "x"}, 422},
		{agent, "GET", "/api/tickets?sort=nope", nil, 422},
		{agent, "GET", "/api/tickets/999999", nil, 404},
		{agent, "GET", "/api/customers/999999", nil, 404},
		{agent, "POST", "/api/views", map[string]any{"name": ""}, 422},
		{agent, "PUT", "/api/preferences", map[string]any{"locale": "x", "mode": "x", "density": "x"}, 422},
		{agent, "POST", "/api/macros", map[string]any{"name": "x", "body": ""}, 403},
		{lead, "POST", "/api/macros", map[string]any{"name": "", "body": ""}, 422},
		{lead, "POST", "/api/tags", map[string]any{"name": ""}, 422},
		{lead, "PUT", "/api/sla/plans/3", map[string]any{"name": "", "version": 1}, 422},
		{lead, "PUT", "/api/sla/plans/order", map[string]any{"ids": []int{3, 2, 1}}, 422},
		{lead, "PUT", "/api/calendars/3", map[string]any{"version": 1, "holidays": []Holiday{{"2026-12-24", ""}}}, 422},
		{admin, "POST", "/api/users", map[string]any{"email": "x", "name": "", "role": "king", "password": "s"}, 422},
		{agent, "GET", "/api/dashboard/flow?days=1", nil, 422},
		{agent, "POST", "/api/kb/articles", map[string]any{"title": "", "body": "", "locale": "x"}, 422},
		{lead, "POST", "/api/kb/categories", map[string]any{"name": ""}, 422},
		{agent, "GET", "/api/organisations/999999", nil, 404},
		{lead, "PUT", "/api/organisations/1", map[string]any{"plan": "x", "version": 1}, 422},
		{lead, "POST", "/api/organisations", map[string]any{"name": "", "domain": "a b", "plan": "x", "mrrMinor": -1}, 422},
		{admin, "POST", "/api/queues", map[string]any{"name": ""}, 422},
		{admin, "PUT", "/api/queues/999999", map[string]any{"name": "x", "version": 1}, 404},
		{lead, "POST", "/api/automations", map[string]any{"name": "", "kind": "x"}, 422},
		{lead, "GET", "/api/automation-runs?sort=nope", nil, 422},
		{lead, "GET", "/api/audit?sort=nope", nil, 422},
		{agent, "GET", "/api/audit", nil, 403},
		{agent, "GET", "/api/inbox?view=nope", nil, 422},
		{agent, "GET", "/api/search?q=ab&page=0", nil, 422},
		{agent, "GET", "/api/reports/sla?from=x&to=y", nil, 422},
		{agent, "POST", "/api/tickets/1/merge", map[string]any{"targetId": 2}, 403},
		{lead, "POST", "/api/tickets/1/merge", map[string]any{"targetId": 1}, 409},
		{lead, "POST", "/api/tickets/bulk", map[string]any{"ids": []int{}}, 422},
		{lead, "POST", "/api/tickets/1/snooze", map[string]any{"snoozedUntilAt": 1}, 422},
		{agent, "POST", "/api/tickets/999999/messages", map[string]any{"body": "x"}, 404},
		{agent, "GET", "/api/attachments/999999", nil, 404},
	}
	for i, s := range steps {
		var en, nb klar.Problem
		for lang, into := range map[string]*klar.Problem{"en": &en, "nb": &nb} {
			var body []byte
			if s.body != nil {
				body, _ = json.Marshal(s.body)
			}
			h := jsonHeaders(fmt.Sprintf("nb-%d-%s", i, lang))
			h["Accept-Language"] = lang
			res, out := s.c.raw(s.method, s.path, body, h)
			if res.StatusCode != s.status {
				t.Errorf("step %d %s %s (%s): %d %s", i, s.method, s.path, lang, res.StatusCode, out)
			}
			decodeInto(t, out, into)
		}
		if nb.Message == "" || nb.Message == en.Message {
			t.Errorf("step %d %s %s: the Norwegian message is %q, the English %q", i, s.method, s.path, nb.Message, en.Message)
		}
		for field, msg := range nb.Fields {
			if msg == en.Fields[field] {
				t.Fatalf("step %d %s %s: field %s is not translated: %q", i, s.method, s.path, field, msg)
			}
		}
	}
	// A missing key too.
	h := map[string]string{"Content-Type": "application/json", "Accept-Language": "nb-NO,nb;q=0.9"}
	_, out := agent.raw("POST", "/api/views", []byte(`{"name":"x"}`), h)
	var p klar.Problem
	decodeInto(t, out, &p)
	if p.Code != "idempotencyKeyRequired" || strings.Contains(p.Message, "Send an") {
		t.Fatalf("missing key message: %s", out)
	}
}

// momentsIn walks a decoded JSON value and fails on a field named at or ending in At that
// is not a number (null is allowed for an absent moment).
func momentsIn(t *testing.T, where string, v any) {
	t.Helper()
	switch x := v.(type) {
	case map[string]any:
		for k, val := range x {
			if k == "at" || strings.HasSuffix(k, "At") {
				if _, isNumber := val.(float64); !isNumber && val != nil {
					t.Fatalf("%s: field %s is %T %v, want Unix milliseconds", where, k, val, val)
				}
			}
			if strings.HasSuffix(k, "Due") {
				t.Fatalf("%s: field %s must be named ...DueAt", where, k)
			}
			momentsIn(t, where, val)
		}
	case []any:
		for _, item := range x {
			momentsIn(t, where, item)
		}
	}
}

func TestMomentsAreMillis(t *testing.T) {
	t.Parallel()
	e := newEnv(t)
	lead := e.lead()
	var list Page[Ticket]
	lead.get("/api/tickets?pageSize=5", &list)
	id := list.Items[0].ID
	var customers Page[Customer]
	lead.get("/api/customers?pageSize=1", &customers)
	for _, path := range []string{
		"/api/session", "/api/tickets?pageSize=10", fmt.Sprintf("/api/tickets/%d", id), fmt.Sprintf("/api/customers/%d", customers.Items[0].ID),
		"/api/customers?pageSize=5", "/api/macros", "/api/audit?pageSize=10", "/api/dashboard/counts", "/api/dashboard/flow", "/api/views",
	} {
		_, raw := lead.do("GET", path, nil, "")
		var v any
		decodeInto(t, raw, &v)
		momentsIn(t, path, v)
	}
	var one Ticket
	var d struct{ Ticket Ticket }
	lead.get(fmt.Sprintf("/api/tickets/%d", id), &d)
	one = d.Ticket
	if ms := millis(string(one.CreatedAt)); ms < 1_700_000_000_000 || fromMillis(ms).UTC().Format(timeLayout) != string(one.CreatedAt) {
		t.Fatalf("millis round trip: %d %s", ms, one.CreatedAt)
	}
	_, raw := lead.do("GET", fmt.Sprintf("/api/tickets/%d", id), nil, "")
	if !strings.Contains(string(raw), `"createdAt":1`) || strings.Contains(string(raw), "T12:") {
		t.Fatalf("createdAt is not a number: %.300s", raw)
	}
}

func TestSmallSeedSize(t *testing.T) {
	store := openStore(t, filepath.Join(t.TempDir(), "small.sqlite"))
	started := time.Now()
	if err := seedDemo(store, testNow, smallSeed); err != nil {
		t.Fatal(err)
	}
	if took := time.Since(started); took > time.Second {
		t.Fatalf("the small seed took %s, want under 1 s", took)
	}
	rows, _ := store.db.Query(`SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'`)
	var names []string
	for rows.Next() {
		var n string
		rows.Scan(&n)
		names = append(names, n)
	}
	rows.Close()
	for _, n := range names {
		var c int
		store.db.QueryRow(`SELECT COUNT(*) FROM ` + n).Scan(&c)
		if c > 600 {
			t.Fatalf("table %s has %d rows in the small seed, want at most 600", n, c)
		}
	}
	// Seeding again does nothing.
	if err := seedDemo(store, testNow, smallSeed); err != nil {
		t.Fatal(err)
	}
	var tickets int
	store.db.QueryRow(`SELECT COUNT(*) FROM tickets`).Scan(&tickets)
	if tickets != smallSeed.Tickets {
		t.Fatalf("%d tickets after seeding twice", tickets)
	}
}
