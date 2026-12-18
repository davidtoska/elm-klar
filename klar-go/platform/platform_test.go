package platform

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"testing/fstest"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

func init() {
	// Fast PBKDF2 rounds in tests (matches klar-go/klar_test.go practice).
	klar.PasswordRounds = 1000
}

type testClock struct {
	mu sync.Mutex
	t  time.Time
}

func newTestClock() *testClock {
	return &testClock{t: time.Date(2026, 12, 18, 10, 0, 0, 0, time.UTC)}
}

func (c *testClock) Now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.t
}

func (c *testClock) Advance(d time.Duration) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.t = c.t.Add(d)
}

func doReq(t *testing.T, h http.Handler, method, path string, body any, cookies []*http.Cookie, headers map[string]string) *httptest.ResponseRecorder {
	t.Helper()
	var buf bytes.Buffer
	if body != nil {
		if err := json.NewEncoder(&buf).Encode(body); err != nil {
			t.Fatalf("encode body: %v", err)
		}
	}
	req := httptest.NewRequest(method, path, &buf)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	for _, c := range cookies {
		req.AddCookie(c)
	}
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func decodeMap(t *testing.T, rec *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var m map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &m); err != nil {
		t.Fatalf("decode json (status %d): %v; body=%s", rec.Code, err, rec.Body.String())
	}
	return m
}

func ledgerSpec() AppSpec {
	return AppSpec{
		Name:        "ledger",
		Permissions: []string{"order.read", "order.write", "order.delete"},
		Migrations: []klar.Migration{
			{
				Version: 1,
				Name:    "orders",
				SQL: `CREATE TABLE orders(
					id INTEGER PRIMARY KEY,
					title TEXT NOT NULL,
					owner_id INTEGER NOT NULL,
					team TEXT NOT NULL DEFAULT '',
					department TEXT NOT NULL DEFAULT ''
				);`,
			},
		},
		Handler: func(rc *RequestContext) http.Handler {
			mux := http.NewServeMux()
			mux.HandleFunc("GET /api/orders", func(w http.ResponseWriter, r *http.Request) {
				where, args, ok := ScopeFilter(rc.Access, "order.read", "owner_id", "team", "department")
				if !ok {
					writeProblem(w, r, newProblem(r, 403, "forbidden", "Forbidden", "Ingen tilgang"))
					return
				}
				rows, err := rc.DB.Query(`SELECT id, title, owner_id, team, department FROM orders WHERE `+where+` ORDER BY id`, args...)
				if err != nil {
					writeProblem(w, r, err)
					return
				}
				defer rows.Close()
				items := []map[string]any{}
				for rows.Next() {
					var id, owner int64
					var title, team, dept string
					if err := rows.Scan(&id, &title, &owner, &team, &dept); err != nil {
						writeProblem(w, r, err)
						return
					}
					items = append(items, map[string]any{"id": id, "title": title, "ownerId": owner, "team": team, "department": dept})
				}
				writeJSON(w, 200, map[string]any{"tenant": rc.Tenant.Slug, "items": items})
			})
			mux.HandleFunc("POST /api/orders", func(w http.ResponseWriter, r *http.Request) {
				if !rc.Access.Can("order.write") {
					writeProblem(w, r, newProblem(r, 403, "forbidden", "Forbidden", "Ingen tilgang"))
					return
				}
				var in struct {
					Title      string `json:"title"`
					OwnerID    int64  `json:"ownerId"`
					Team       string `json:"team"`
					Department string `json:"department"`
				}
				if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
					writeProblem(w, r, err)
					return
				}
				if in.OwnerID == 0 {
					in.OwnerID = rc.User.ID
				}
				res, err := rc.DB.Exec(`INSERT INTO orders(title, owner_id, team, department) VALUES(?, ?, ?, ?)`,
					in.Title, in.OwnerID, in.Team, in.Department)
				if err != nil {
					writeProblem(w, r, err)
					return
				}
				id, _ := res.LastInsertId()
				writeJSON(w, 201, map[string]any{"id": id, "title": in.Title})
			})
			return mux
		},
	}
}

func helpdeskSpec() AppSpec {
	return AppSpec{
		Name:        "helpdesk",
		Permissions: []string{"ticket.read", "ticket.write"},
		Migrations: []klar.Migration{
			{
				Version: 1,
				Name:    "tickets",
				SQL:     `CREATE TABLE tickets(id INTEGER PRIMARY KEY, subject TEXT NOT NULL);`,
			},
		},
		Handler: func(rc *RequestContext) http.Handler {
			mux := http.NewServeMux()
			mux.HandleFunc("GET /api/tickets", func(w http.ResponseWriter, r *http.Request) {
				if !rc.Access.Can("ticket.read") {
					writeProblem(w, r, newProblem(r, 403, "forbidden", "Forbidden", "Ingen tilgang"))
					return
				}
				rows, err := rc.DB.Query(`SELECT id, subject FROM tickets ORDER BY id`)
				if err != nil {
					writeProblem(w, r, err)
					return
				}
				defer rows.Close()
				items := []map[string]any{}
				for rows.Next() {
					var id int64
					var subj string
					_ = rows.Scan(&id, &subj)
					items = append(items, map[string]any{"id": id, "subject": subj})
				}
				writeJSON(w, 200, map[string]any{"tenant": rc.Tenant.Slug, "items": items})
			})
			mux.HandleFunc("POST /api/tickets", func(w http.ResponseWriter, r *http.Request) {
				if !rc.Access.Can("ticket.write") {
					writeProblem(w, r, newProblem(r, 403, "forbidden", "Forbidden", "Ingen tilgang"))
					return
				}
				var in struct {
					Subject string `json:"subject"`
				}
				if err := decodeJSON(w, r, &in, maxJSONBody); err != nil {
					writeProblem(w, r, err)
					return
				}
				res, err := rc.DB.Exec(`INSERT INTO tickets(subject) VALUES(?)`, in.Subject)
				if err != nil {
					writeProblem(w, r, err)
					return
				}
				id, _ := res.LastInsertId()
				writeJSON(w, 201, map[string]any{"id": id, "subject": in.Subject})
			})
			return mux
		},
	}
}

func TestUnifiedSignInMultiAppAndPhysicalTenantIsolation(t *testing.T) {
	clk := newTestClock()
	dir := t.TempDir()
	p, err := Open(Config{DataDir: dir, Now: clk.Now})
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	defer p.Close()

	if err := p.Mount(ledgerSpec()); err != nil {
		t.Fatalf("Mount ledger: %v", err)
	}
	if err := p.Mount(helpdeskSpec()); err != nil {
		t.Fatalf("Mount helpdesk: %v", err)
	}

	t1, _ := p.CreateTenant("acme", "Acme Corp", TenantActive, "")
	t2, _ := p.CreateTenant("globex", "Globex Inc", TenantActive, "")
	_ = p.EnableTenantApp(t1, "ledger", true)
	_ = p.EnableTenantApp(t1, "helpdesk", true)
	_ = p.EnableTenantApp(t2, "ledger", true)

	u1, _ := p.CreateUser("ada@acme.test", "Ada", "secret1234")
	u2, _ := p.CreateUser("bob@globex.test", "Bob", "secret1234")
	_ = p.AddMembership(t1, u1, "finance", "nordic")
	_ = p.AddMembership(t2, u2, "sales", "west")

	r1Ledger, _ := p.CreateRole(t1, "ledger", "member", []string{"order.read", "order.write"}, map[string]AccessScope{"order.read": ScopeAll, "order.write": ScopeAll}, false)
	r1Help, _ := p.CreateRole(t1, "helpdesk", "agent", []string{"ticket.read", "ticket.write"}, map[string]AccessScope{"ticket.read": ScopeAll, "ticket.write": ScopeAll}, false)
	r2Ledger, _ := p.CreateRole(t2, "ledger", "member", []string{"order.read", "order.write"}, map[string]AccessScope{"order.read": ScopeAll, "order.write": ScopeAll}, false)

	_ = p.AssignRole(t1, u1, r1Ledger)
	_ = p.AssignRole(t1, u1, r1Help)
	_ = p.AssignRole(t2, u2, r2Ledger)

	// Unified sign-in for Ada
	rec := doReq(t, p, "POST", "/api/session", map[string]any{"email": "ada@acme.test", "password": "secret1234"}, nil, nil)
	if rec.Code != 200 {
		t.Fatalf("sign in Ada: status %d body=%s", rec.Code, rec.Body.String())
	}
	adaCookies := rec.Result().Cookies()
	if len(adaCookies) != 1 || adaCookies[0].Name != UserSessionCookie || !adaCookies[0].HttpOnly || adaCookies[0].SameSite != http.SameSiteStrictMode {
		t.Fatalf("expected HttpOnly SameSite=Strict %s cookie, got %+v", UserSessionCookie, adaCookies)
	}

	// Single cookie works across BOTH mounted apps (ledger + helpdesk)!
	rec = doReq(t, p, "POST", "/apps/ledger/api/orders", map[string]any{"title": "Acme Order #1"}, adaCookies, nil)
	if rec.Code != 201 {
		t.Fatalf("create acme order: %d %s", rec.Code, rec.Body.String())
	}
	rec = doReq(t, p, "POST", "/apps/helpdesk/api/tickets", map[string]any{"subject": "Printer jam"}, adaCookies, nil)
	if rec.Code != 201 {
		t.Fatalf("create acme ticket: %d %s", rec.Code, rec.Body.String())
	}

	// Sign in Bob (Tenant 2)
	rec = doReq(t, p, "POST", "/api/session", map[string]any{"email": "bob@globex.test", "password": "secret1234"}, nil, nil)
	if rec.Code != 200 {
		t.Fatalf("sign in Bob: %d", rec.Code)
	}
	bobCookies := rec.Result().Cookies()

	rec = doReq(t, p, "POST", "/apps/ledger/api/orders", map[string]any{"title": "Globex Order #99"}, bobCookies, nil)
	if rec.Code != 201 {
		t.Fatalf("create globex order: %d", rec.Code)
	}

	// Verify physical SQLite files exist separately per (app, tenant)!
	for _, rel := range []string{
		filepath.Join(dir, "tenants", "ledger", fmt.Sprintf("tenant_%d.sqlite", t1)),
		filepath.Join(dir, "tenants", "ledger", fmt.Sprintf("tenant_%d.sqlite", t2)),
		filepath.Join(dir, "tenants", "helpdesk", fmt.Sprintf("tenant_%d.sqlite", t1)),
	} {
		if _, err := os.Stat(rel); err != nil {
			t.Fatalf("expected physical tenant db file %s: %v", rel, err)
		}
	}

	// Ada sees ONLY Acme Order #1; Bob sees ONLY Globex Order #99!
	rec = doReq(t, p, "GET", "/apps/ledger/api/orders", nil, adaCookies, nil)
	m := decodeMap(t, rec)
	items := m["items"].([]any)
	if len(items) != 1 || items[0].(map[string]any)["title"] != "Acme Order #1" {
		t.Fatalf("unexpected Ada orders: %+v", items)
	}

	rec = doReq(t, p, "GET", "/apps/ledger/api/orders", nil, bobCookies, nil)
	m = decodeMap(t, rec)
	items = m["items"].([]any)
	if len(items) != 1 || items[0].(map[string]any)["title"] != "Globex Order #99" {
		t.Fatalf("unexpected Bob orders: %+v", items)
	}

	// Bob tries X-Tenant-ID spoofing to tenant 1 -> 404!
	rec = doReq(t, p, "GET", "/apps/ledger/api/orders", nil, bobCookies, map[string]string{"X-Tenant-ID": fmt.Sprintf("%d", t1)})
	if rec.Code != 404 {
		t.Fatalf("expected 404 on cross-tenant X-Tenant-ID, got %d", rec.Code)
	}

	// Bob tries helpdesk (not enabled for t2) -> 403!
	rec = doReq(t, p, "GET", "/apps/helpdesk/api/tickets", nil, bobCookies, nil)
	if rec.Code != 403 {
		t.Fatalf("expected 403 for disabled app, got %d", rec.Code)
	}
}

func TestTenantDBBackupExportRestoreDeleteAndPathTraversal(t *testing.T) {
	clk := newTestClock()
	dir := t.TempDir()
	pool := NewTenantDBPool(dir, 2, clk.Now)
	defer pool.Close()

	// Path traversal & invalid names MUST fail!
	for _, bad := range []string{"", "../etc", "a/b", "Upper", "0abc", "a..b", strings.Repeat("a", 33)} {
		if _, err := pool.DBPath(bad, 1); err == nil {
			t.Errorf("expected invalid app name %q to fail", bad)
		}
	}
	if _, err := pool.DBPath("ledger", 0); err == nil {
		t.Error("expected tenantID 0 to fail")
	}
	if _, err := pool.DBPath("ledger", -5); err == nil {
		t.Error("expected negative tenantID to fail")
	}

	if err := pool.RegisterMigrations("ledger", ledgerSpec().Migrations); err != nil {
		t.Fatal(err)
	}

	db, err := pool.Open("ledger", 1)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec(`INSERT INTO orders(title, owner_id) VALUES('Original Row', 1)`); err != nil {
		t.Fatal(err)
	}

	// Stats check
	st, err := pool.Stats("ledger", 1)
	if err != nil || !st.Exists || !st.Open || st.SchemaVersion != 1 || st.SizeBytes <= 0 {
		t.Fatalf("unexpected stats: %+v err=%v", st, err)
	}

	// Backup via VACUUM INTO + ExportBytes
	backupPath := filepath.Join(dir, "backups", "ledger_1.sqlite")
	if err := pool.Backup("ledger", 1, backupPath); err != nil {
		t.Fatalf("Backup: %v", err)
	}
	snapBytes, err := pool.ExportBytes("ledger", 1)
	if err != nil {
		t.Fatalf("ExportBytes: %v", err)
	}
	if !bytes.HasPrefix(snapBytes, []byte(sqliteMagicHeader)) {
		t.Fatal("exported bytes do not start with SQLite magic header")
	}

	// Mutate live DB after snapshot
	if _, err := db.Exec(`INSERT INTO orders(title, owner_id) VALUES('After Backup Row', 1)`); err != nil {
		t.Fatal(err)
	}

	// Restore rejects non-SQLite bytes without harming live DB
	if err := pool.Restore("ledger", 1, []byte("not a sqlite file at all")); err == nil {
		t.Fatal("expected invalid header restore to fail")
	}
	// Restore rejects corrupted SQLite payload with valid 16-byte header without harming live DB
	corrupt := append([]byte(sqliteMagicHeader), bytes.Repeat([]byte{0xFF}, 4096)...)
	if err := pool.Restore("ledger", 1, corrupt); err == nil {
		t.Fatal("expected corrupt sqlite restore to fail integrity check")
	}

	// Restore valid snapshot -> live DB rolls back cleanly to 1 row!
	if err := pool.Restore("ledger", 1, snapBytes); err != nil {
		t.Fatalf("Restore valid snapshot: %v", err)
	}
	db2, err := pool.Open("ledger", 1)
	if err != nil {
		t.Fatal(err)
	}
	var cnt int
	var title string
	if err := db2.QueryRow(`SELECT COUNT(*), MIN(title) FROM orders`).Scan(&cnt, &title); err != nil {
		t.Fatal(err)
	}
	if cnt != 1 || title != "Original Row" {
		t.Fatalf("expected 1 restored row 'Original Row', got cnt=%d title=%q", cnt, title)
	}

	// DeleteTenantDB removes .sqlite, -wal, -shm
	if err := pool.DeleteTenantDB("ledger", 1); err != nil {
		t.Fatalf("DeleteTenantDB: %v", err)
	}
	dbPath, _ := pool.DBPath("ledger", 1)
	for _, suf := range []string{"", "-wal", "-shm"} {
		if _, err := os.Stat(dbPath + suf); !os.IsNotExist(err) {
			t.Fatalf("expected %s to be deleted", dbPath+suf)
		}
	}
}

func TestTenantLifecycleStateMachineAndMountedAppEnforcement(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	_ = p.Mount(ledgerSpec())

	tid, _ := p.CreateTenant("nordic", "Nordic AS", TenantTrial, "")
	_ = p.EnableTenantApp(tid, "ledger", true)
	uid, _ := p.CreateUser("u@nordic.test", "U", "password123")
	_ = p.AddMembership(tid, uid, "", "")
	rid, _ := p.CreateRole(tid, "ledger", "all", []string{"order.read"}, map[string]AccessScope{"order.read": ScopeAll}, false)
	_ = p.AssignRole(tid, uid, rid)

	// Invalid transition: trial -> deleted must fail!
	if err := p.TransitionTenant(tid, TenantDeleted, "system", 0, "sys", "nope"); err == nil {
		t.Fatal("expected trial -> deleted transition to fail")
	}

	// Sign in user while trial -> allowed (200)
	rec := doReq(t, p, "POST", "/api/session", map[string]any{"email": "u@nordic.test", "password": "password123"}, nil, nil)
	cookies := rec.Result().Cookies()
	if r := doReq(t, p, "GET", "/apps/ledger/api/orders", nil, cookies, nil); r.Code != 200 {
		t.Fatalf("expected 200 for trial tenant, got %d", r.Code)
	}

	// trial -> active -> suspended (refused with 403!)
	if err := p.TransitionTenant(tid, TenantActive, "system", 0, "sys", "activated"); err != nil {
		t.Fatal(err)
	}
	if err := p.TransitionTenant(tid, TenantSuspended, "system", 0, "sys", "unpaid"); err != nil {
		t.Fatal(err)
	}
	if r := doReq(t, p, "GET", "/apps/ledger/api/orders", nil, cookies, nil); r.Code != 403 {
		t.Fatalf("expected 403 for suspended tenant, got %d", r.Code)
	}

	// suspended -> closed (refused with 409!)
	if err := p.TransitionTenant(tid, TenantClosed, "system", 0, "sys", "closing"); err != nil {
		t.Fatal(err)
	}
	if r := doReq(t, p, "GET", "/apps/ledger/api/orders", nil, cookies, nil); r.Code != 409 {
		t.Fatalf("expected 409 for closed tenant, got %d", r.Code)
	}

	// closed -> deleted (terminal; deleted -> active must fail!)
	if err := p.TransitionTenant(tid, TenantDeleted, "system", 0, "sys", "purged"); err != nil {
		t.Fatal(err)
	}
	if err := p.TransitionTenant(tid, TenantActive, "system", 0, "sys", "revive"); err == nil {
		t.Fatal("expected deleted -> active transition to fail")
	}
	if r := doReq(t, p, "GET", "/apps/ledger/api/orders", nil, cookies, nil); r.Code != 409 {
		t.Fatalf("expected 409 for deleted tenant, got %d", r.Code)
	}
}

func TestThreeLevelAccessAndScopeFilter(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	_ = p.Mount(ledgerSpec())

	tid, _ := p.CreateTenant("scope", "Scope Org", TenantActive, "")
	_ = p.EnableTenantApp(tid, "ledger", true)

	uOwn, _ := p.CreateUser("own@scope.test", "Own", "pass12345")
	uTeam, _ := p.CreateUser("team@scope.test", "Team", "pass12345")
	uDept, _ := p.CreateUser("dept@scope.test", "Dept", "pass12345")
	uAll, _ := p.CreateUser("all@scope.test", "All", "pass12345")

	_ = p.AddMembership(tid, uOwn, "eng", "alpha")
	_ = p.AddMembership(tid, uTeam, "eng", "alpha")
	_ = p.AddMembership(tid, uDept, "eng", "beta")
	_ = p.AddMembership(tid, uAll, "sales", "gamma")

	rOwn, _ := p.CreateRole(tid, "ledger", "own", []string{"order.read", "order.write"}, map[string]AccessScope{"order.read": ScopeOwn, "order.write": ScopeOwn}, false)
	rTeam, _ := p.CreateRole(tid, "ledger", "team", []string{"order.read"}, map[string]AccessScope{"order.read": ScopeTeam}, false)
	rDept, _ := p.CreateRole(tid, "ledger", "dept", []string{"order.read"}, map[string]AccessScope{"order.read": ScopeDepartment}, false)
	rAll, _ := p.CreateRole(tid, "ledger", "all", []string{"order.read"}, map[string]AccessScope{"order.read": ScopeAll}, false)

	_ = p.AssignRole(tid, uOwn, rOwn)
	_ = p.AssignRole(tid, uTeam, rOwn)
	_ = p.AssignRole(tid, uTeam, rTeam) // widest scope wins: team > own!
	_ = p.AssignRole(tid, uDept, rDept)
	_ = p.AssignRole(tid, uAll, rAll)

	// Seed 4 orders directly into tenant ledger DB
	db, _ := p.Pool().Open("ledger", tid)
	_, _ = db.Exec(`INSERT INTO orders(title, owner_id, team, department) VALUES
		('Own Order',  ?, 'alpha', 'eng'),
		('Team Order', ?, 'alpha', 'eng'),
		('Dept Order', ?, 'beta',  'eng'),
		('Other Dept', ?, 'gamma', 'sales')`, uOwn, uTeam, uDept, uAll)

	checkCount := func(email string, want int) {
		t.Helper()
		rec := doReq(t, p, "POST", "/api/session", map[string]any{"email": email, "password": "pass12345"}, nil, nil)
		cookies := rec.Result().Cookies()
		r := doReq(t, p, "GET", "/apps/ledger/api/orders", nil, cookies, nil)
		if r.Code != 200 {
			t.Fatalf("%s: status %d %s", email, r.Code, r.Body.String())
		}
		items := decodeMap(t, r)["items"].([]any)
		if len(items) != want {
			t.Fatalf("%s: got %d orders (%+v), want %d", email, len(items), items, want)
		}
	}

	checkCount("own@scope.test", 1)  // only Own Order
	checkCount("team@scope.test", 2) // Own + Team (team=alpha)
	checkCount("dept@scope.test", 3) // Own + Team + Dept (department=eng)
	checkCount("all@scope.test", 4)  // all 4

	// Verify ScopeFilter rejects unsafe SQL column names and integrates with klar.List.Where
	acc, _ := p.ResolveAccess(tid, uTeam, "ledger")
	if sqlFrag, _, ok := ScopeFilter(acc, "order.read", "owner_id; DROP TABLE orders", "team", "dept"); ok || sqlFrag != "1=0" {
		t.Fatalf("expected SQL injection column to fail closed, got %q ok=%v", sqlFrag, ok)
	}
	var list klar.List
	if !ApplyScopeFilter(&list, acc, "order.read", "o.owner_id", "o.team", "o.department") {
		t.Fatal("expected ApplyScopeFilter to succeed")
	}
}

func TestPlansEntitlementsFeatureFlagsAndImmutableAudit(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()

	// Plans & CheckEntitlement
	if err := p.UpsertPlan(Plan{
		Key:        "starter",
		Name:       "Starter",
		Limits:     map[string]int64{"maxUsers": 2},
		Apps:       []string{"ledger"},
		PriceMinor: 49900,
		Currency:   "NOK",
	}); err != nil {
		t.Fatal(err)
	}
	tid, _ := p.CreateTenant("small", "Small AS", TenantActive, "starter")
	if err := p.CheckEntitlement(tid, "maxUsers", 1); err != nil {
		t.Fatalf("expected usage 1 < 2 allowed, got %v", err)
	}
	if err := p.CheckEntitlement(tid, "maxUsers", 2); err == nil {
		t.Fatal("expected usage 2 >= 2 to fail with planLimitExceeded")
	}

	// Deterministic feature flags rollout + explicit override
	if err := p.UpsertFlag(FeatureFlag{AppName: "ledger", Key: "ai_ocr", RolloutPct: 50, DefaultOn: false}); err != nil {
		t.Fatal(err)
	}
	onCount := 0
	for id := int64(1); id <= 100; id++ {
		v1, err := p.EvaluateFlag("ledger", "ai_ocr", id)
		if err != nil {
			t.Fatal(err)
		}
		v2, _ := p.EvaluateFlag("ledger", "ai_ocr", id)
		if v1 != v2 {
			t.Fatalf("flag evaluation not deterministic for tenant %d", id)
		}
		if v1 {
			onCount++
		}
	}
	if onCount < 25 || onCount > 75 {
		t.Fatalf("expected ~50%% rollout across 100 tenants, got %d%%", onCount)
	}

	// Explicit override flips tenant regardless of rollout
	baseVal, _ := p.EvaluateFlag("ledger", "ai_ocr", tid)
	if err := p.SetFlagOverride("ledger", "ai_ocr", tid, !baseVal); err != nil {
		t.Fatal(err)
	}
	overridden, _ := p.EvaluateFlag("ledger", "ai_ocr", tid)
	if overridden != !baseVal {
		t.Fatalf("expected override %v, got %v", !baseVal, overridden)
	}
	_ = p.DeleteFlagOverride("ledger", "ai_ocr", tid)
	reverted, _ := p.EvaluateFlag("ledger", "ai_ocr", tid)
	if reverted != baseVal {
		t.Fatalf("expected revert to %v, got %v", baseVal, reverted)
	}

	// Append-only platform_audit triggers must reject UPDATE and DELETE!
	if err := p.WriteAudit(p.DB(), "system", 0, "sys", ptrInt64(tid), "ledger", "test.event", "order", "1", "reason", nil); err != nil {
		t.Fatal(err)
	}
	if _, err := p.DB().Exec(`DELETE FROM platform_audit`); err == nil {
		t.Fatal("expected DELETE on platform_audit to be blocked by trigger")
	}
	if _, err := p.DB().Exec(`UPDATE platform_audit SET action='tampered'`); err == nil {
		t.Fatal("expected UPDATE on platform_audit to be blocked by trigger")
	}
}

func TestConcurrentMountedAppRequestsUnderRace(t *testing.T) {
	clk := newTestClock()
	p, err := Open(Config{DataDir: t.TempDir(), Now: clk.Now, MaxOpenTenantDBs: 4})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()
	_ = p.Mount(ledgerSpec())

	var cookiesByTenant [][]*http.Cookie
	for i := 0; i < 6; i++ {
		tid, _ := p.CreateTenant(fmt.Sprintf("t%d", i), fmt.Sprintf("Tenant %d", i), TenantActive, "")
		_ = p.EnableTenantApp(tid, "ledger", true)
		uid, _ := p.CreateUser(fmt.Sprintf("u%d@t.test", i), "U", "pass12345")
		_ = p.AddMembership(tid, uid, "", "")
		rid, _ := p.CreateRole(tid, "ledger", "rw", []string{"order.read", "order.write"}, map[string]AccessScope{"order.read": ScopeAll, "order.write": ScopeAll}, false)
		_ = p.AssignRole(tid, uid, rid)
		rec := doReq(t, p, "POST", "/api/session", map[string]any{"email": fmt.Sprintf("u%d@t.test", i), "password": "pass12345"}, nil, nil)
		cookiesByTenant = append(cookiesByTenant, rec.Result().Cookies())
	}

	var wg sync.WaitGroup
	for i := 0; i < 6; i++ {
		for j := 0; j < 5; j++ {
			wg.Add(1)
			go func(idx, n int) {
				defer wg.Done()
				c := cookiesByTenant[idx]
				r1 := doReq(t, p, "POST", "/apps/ledger/api/orders", map[string]any{"title": fmt.Sprintf("T%d-O%d", idx, n)}, c, nil)
				if r1.Code != 201 {
					t.Errorf("concurrent write t%d/%d: %d %s", idx, n, r1.Code, r1.Body.String())
				}
				r2 := doReq(t, p, "GET", "/apps/ledger/api/orders", nil, c, nil)
				if r2.Code != 200 {
					t.Errorf("concurrent read t%d/%d: %d %s", idx, n, r2.Code, r2.Body.String())
				}
			}(i, j)
		}
	}
	wg.Wait()
}

func TestPlatformStaticFiles(t *testing.T) {
	files := fstest.MapFS{
		"index.html": {Data: []byte("<!doctype html><html><body>Klar SaaS</body></html>")},
		"main.js":    {Data: []byte("console.log('klar');")},
	}
	p, err := Open(Config{DataDir: t.TempDir(), Files: files})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()

	check := func(path string, wantCode int, wantCache, wantBodySubstr string) {
		t.Helper()
		rec := doReq(t, p, "GET", path, nil, nil, nil)
		if rec.Code != wantCode {
			t.Fatalf("%s: expected status %d, got %d (%s)", path, wantCode, rec.Code, rec.Body.String())
		}
		if wantCache != "" {
			if got := rec.Header().Get("Cache-Control"); got != wantCache {
				t.Fatalf("%s: expected Cache-Control=%q, got %q", path, wantCache, got)
			}
		}
		if wantBodySubstr != "" && !strings.Contains(rec.Body.String(), wantBodySubstr) {
			t.Fatalf("%s: body missing %q: %s", path, wantBodySubstr, rec.Body.String())
		}
	}

	check("/", 200, "no-store", "Klar SaaS")
	check("/main.js", 200, "no-cache", "console.log('klar')")
	check("/platform/tenants", 200, "no-store", "Klar SaaS")
	check("/missing.js", 404, "", "")
	check("/api/health", 200, "no-store", `"status":"ok"`)
}

func TestPlatformHealthAndSecurityHeaders(t *testing.T) {
	p, err := Open(Config{
		DataDir:      t.TempDir(),
		CookieSecure: true,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()

	for _, ep := range []string{"/healthz", "/readyz", "/api/health"} {
		rec := doReq(t, p, "GET", ep, nil, nil, nil)
		if rec.Code != 200 {
			t.Fatalf("GET %s: want 200, got %d (%s)", ep, rec.Code, rec.Body.String())
		}
		if got := rec.Header().Get("Strict-Transport-Security"); !strings.Contains(got, "max-age=") {
			t.Fatalf("GET %s: missing Strict-Transport-Security header when CookieSecure=true, got %q", ep, got)
		}
	}

	if err := p.UpsertPlan(Plan{Key: "free", Name: "Free"}); err != nil {
		t.Fatal(err)
	}
	tid, err := p.CreateTenant("failclosed", "Fail Closed", TenantActive, "free")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := p.DB().Exec(`UPDATE platform_tenants SET security_policy_json='{invalid' WHERE id=?`, tid); err != nil {
		t.Fatal(err)
	}
	if _, err := p.GetTenant(tid); err == nil {
		t.Fatalf("expected invalid security_policy_json to fail closed, got nil error")
	}
}

func TestPlatformPoolConcurrencyAndDeleteBusy(t *testing.T) {
	pool := NewTenantDBPool(t.TempDir(), 2, nil)
	defer pool.Close()

	if err := pool.RegisterMigrations("ledger", []klar.Migration{
		{Version: 1, Name: "init", SQL: `CREATE TABLE items(id INTEGER PRIMARY KEY, name TEXT NOT NULL)`},
	}); err != nil {
		t.Fatal(err)
	}

	var wg sync.WaitGroup
	errs := make(chan error, 64)
	for g := 0; g < 16; g++ {
		wg.Add(1)
		go func(gid int) {
			defer wg.Done()
			for step := 0; step < 5; step++ {
				tid := int64((gid+step)%4 + 1)
				db, release, err := pool.Acquire("ledger", tid)
				if err != nil {
					errs <- err
					return
				}
				if _, err := db.Exec(`INSERT INTO items(name) VALUES(?)`, fmt.Sprintf("g%d-%d", gid, step)); err != nil {
					release()
					errs <- err
					return
				}
				release()
			}
		}(g)
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Fatalf("concurrent Acquire/Exec failed: %v", err)
	}

	// Pinning a DB must cause DeleteTenantDB to fail cleanly with 409 databaseBusy.
	_, release, err := pool.Acquire("ledger", 1)
	if err != nil {
		t.Fatal(err)
	}
	err = pool.DeleteTenantDB("ledger", 1)
	release()
	if err == nil {
		t.Fatalf("expected 409 databaseBusy when deleting pinned DB")
	}
	if !strings.Contains(err.Error(), "databaseBusy") && !strings.Contains(err.Error(), "in use") {
		t.Fatalf("expected databaseBusy error, got %v", err)
	}
	if err := pool.DeleteTenantDB("ledger", 1); err != nil {
		t.Fatalf("DeleteTenantDB after release: %v", err)
	}
}
