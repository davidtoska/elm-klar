package platform

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type testInvoice struct {
	Customer string     `klar:"customer,required,max=120,sort,search"`
	Total    klar.Money `klar:"total,sort"`
}

func TestMountKlarAppFullstackVerticalSlice(t *testing.T) {
	oldRounds := klar.PasswordRounds
	klar.PasswordRounds = 100
	t.Cleanup(func() { klar.PasswordRounds = oldRounds })

	p, err := Open(Config{DataDir: t.TempDir()})
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	t.Cleanup(func() { _ = p.Close() })

	invoiceMigrations := []klar.Migration{
		{
			Version: 1,
			Name:    "create_invoices",
			SQL: `CREATE TABLE invoices (
				id INTEGER PRIMARY KEY AUTOINCREMENT,
				version INTEGER NOT NULL DEFAULT 1,
				owner_id INTEGER NOT NULL DEFAULT 0,
				status TEXT NOT NULL DEFAULT 'draft',
				created_at TEXT NOT NULL DEFAULT '',
				created_by TEXT NOT NULL DEFAULT '',
				updated_at TEXT NOT NULL DEFAULT '',
				updated_by TEXT NOT NULL DEFAULT '',
				customer TEXT NOT NULL,
				total_amount INTEGER NOT NULL DEFAULT 0,
				total_currency TEXT NOT NULL DEFAULT 'NOK'
			);`,
		},
	}

	var registerCount int
	err = p.MountKlarApp(KlarAppSpec{
		Name:        "invoices",
		Permissions: []string{"invoice.read", "invoice.write"},
		Migrations:  invoiceMigrations,
		Register: func(app *klar.App[*Account]) error {
			registerCount++
			outbox, err := app.EnableOutbox("invoice.write")
			if err != nil {
				return err
			}
			spec, err := klar.NewResource[testInvoice](
				"invoices",
				"/api/invoices",
				klar.TraitVersioned,
				klar.TraitTimestamps,
				klar.TraitOwned,
				klar.TraitStatus,
			)
			if err != nil {
				return err
			}
			return klar.MountResource(app, spec, klar.ResourceOptions[*Account, testInvoice]{
				ReadPermission:  "invoice.read",
				WritePermission: "invoice.write",
				DefaultSort:     "id",
				DefaultStatus:   "draft",
				ExposeContract:  true,
				ScopeList:       ResourceScopeList("invoice.read", "owner_id", "", ""),
				ScopeRecord:     ResourceScopeRecord[testInvoice]("invoice.read"),
				AfterSave: func(c *klar.Ctx[*Account], isCreate bool, ent klar.Entity[testInvoice]) error {
					if isCreate {
						_, err := outbox.QueueEmail(c.DB, 0, "billing@example.test", "Invoice created for "+ent.Fields.Customer, "OK")
						return err
					}
					return nil
				},
			})
		},
	})
	if err != nil {
		t.Fatalf("MountKlarApp: %v", err)
	}

	// Bootstrap plan, two tenants, and three users (A-all, A-own, B-all).
	if err := p.UpsertPlan(Plan{Key: "pro", Name: "Pro", Apps: []string{"invoices"}, Limits: map[string]int64{"maxUsers": 50}}); err != nil {
		t.Fatalf("UpsertPlan: %v", err)
	}
	tenantAID, err := p.CreateTenant("alpha", "Alpha AS", TenantActive, "pro")
	if err != nil {
		t.Fatalf("CreateTenant A: %v", err)
	}
	tenantBID, err := p.CreateTenant("beta", "Beta AS", TenantActive, "pro")
	if err != nil {
		t.Fatalf("CreateTenant B: %v", err)
	}
	if err := p.EnableTenantApp(tenantAID, "invoices", true); err != nil {
		t.Fatalf("EnableTenantApp A: %v", err)
	}
	if err := p.EnableTenantApp(tenantBID, "invoices", true); err != nil {
		t.Fatalf("EnableTenantApp B: %v", err)
	}

	userAAllID, err := p.CreateUser("alice@alpha.test", "Alice Manager", "secret-pass-123")
	if err != nil {
		t.Fatalf("CreateUser AAll: %v", err)
	}
	userAOwnID, err := p.CreateUser("bob@alpha.test", "Bob Rep", "secret-pass-123")
	if err != nil {
		t.Fatalf("CreateUser AOwn: %v", err)
	}
	userBAllID, err := p.CreateUser("claire@beta.test", "Claire Beta", "secret-pass-123")
	if err != nil {
		t.Fatalf("CreateUser BAll: %v", err)
	}

	if err := p.AddMembership(tenantAID, userAAllID, "", ""); err != nil {
		t.Fatalf("AddMembership AAll: %v", err)
	}
	if err := p.AddMembership(tenantAID, userAOwnID, "", ""); err != nil {
		t.Fatalf("AddMembership AOwn: %v", err)
	}
	if err := p.AddMembership(tenantBID, userBAllID, "", ""); err != nil {
		t.Fatalf("AddMembership BAll: %v", err)
	}

	roleAllAID, err := p.CreateRole(tenantAID, "invoices", "Manager",
		[]string{"invoice.read", "invoice.write"},
		map[string]AccessScope{"invoice.read": ScopeAll, "invoice.write": ScopeAll}, false)
	if err != nil {
		t.Fatalf("CreateRole AllA: %v", err)
	}
	roleOwnAID, err := p.CreateRole(tenantAID, "invoices", "Rep",
		[]string{"invoice.read", "invoice.write"},
		map[string]AccessScope{"invoice.read": ScopeOwn, "invoice.write": ScopeOwn}, false)
	if err != nil {
		t.Fatalf("CreateRole OwnA: %v", err)
	}
	roleAllBID, err := p.CreateRole(tenantBID, "invoices", "Manager",
		[]string{"invoice.read", "invoice.write"},
		map[string]AccessScope{"invoice.read": ScopeAll, "invoice.write": ScopeAll}, false)
	if err != nil {
		t.Fatalf("CreateRole AllB: %v", err)
	}
	_ = p.AssignRole(tenantAID, userAAllID, roleAllAID)
	_ = p.AssignRole(tenantAID, userAOwnID, roleOwnAID)
	_ = p.AssignRole(tenantBID, userBAllID, roleAllBID)

	signIn := func(email string, tenantID int64) *http.Cookie {
		t.Helper()
		rec := httptest.NewRecorder()
		body, _ := json.Marshal(map[string]any{"email": email, "password": "secret-pass-123", "tenantId": tenantID})
		req := httptest.NewRequest(http.MethodPost, "http://example.test/api/session", bytes.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Origin", "http://example.test")
		p.ServeHTTP(rec, req)
		if rec.Code != http.StatusOK {
			t.Fatalf("signIn %s: status=%d body=%s", email, rec.Code, rec.Body.String())
		}
		for _, c := range rec.Result().Cookies() {
			if c.Name == "klar_platform_session" {
				return c
			}
		}
		t.Fatalf("signIn %s: missing session cookie", email)
		return nil
	}

	doJSON := func(cookie *http.Cookie, method, path string, key string, payload any) *httptest.ResponseRecorder {
		t.Helper()
		var buf bytes.Buffer
		if payload != nil {
			_ = json.NewEncoder(&buf).Encode(payload)
		}
		req := httptest.NewRequest(method, "http://example.test"+path, &buf)
		req.AddCookie(cookie)
		req.Header.Set("Origin", "http://example.test")
		if payload != nil {
			req.Header.Set("Content-Type", "application/json")
		}
		if key != "" {
			req.Header.Set("Idempotency-Key", key)
		}
		rec := httptest.NewRecorder()
		p.ServeHTTP(rec, req)
		return rec
	}

	cookieAAll := signIn("alice@alpha.test", tenantAID)
	cookieAOwn := signIn("bob@alpha.test", tenantAID)
	cookieBAll := signIn("claire@beta.test", tenantBID)

	// 1. Create invoice as Alice (Tenant A) + verify idempotency replay.
	rec1 := doJSON(cookieAAll, http.MethodPost, "/apps/invoices/api/invoices", "inv-create-1", map[string]any{
		"customer": "Nordic Freight",
		"total":    map[string]any{"amount": 25000, "currency": "NOK"},
	})
	if rec1.Code != http.StatusCreated {
		t.Fatalf("create A1: status=%d body=%s", rec1.Code, rec1.Body.String())
	}
	var envA1 klar.Entity[testInvoice]
	if err := json.Unmarshal(rec1.Body.Bytes(), &envA1); err != nil {
		t.Fatalf("decode A1: %v", err)
	}
	if envA1.Meta.ID <= 0 || envA1.Meta.Version != 1 || envA1.Meta.OwnerID != userAAllID || envA1.Meta.Status != "draft" {
		t.Fatalf("unexpected meta A1: %+v", envA1.Meta)
	}

	// Idempotency replay returns identical ID without duplicating row.
	recReplay := doJSON(cookieAAll, http.MethodPost, "/apps/invoices/api/invoices", "inv-create-1", map[string]any{
		"customer": "Nordic Freight",
		"total":    map[string]any{"amount": 25000, "currency": "NOK"},
	})
	if recReplay.Code != http.StatusCreated {
		t.Fatalf("replay A1: status=%d body=%s", recReplay.Code, recReplay.Body.String())
	}
	var envReplay klar.Entity[testInvoice]
	_ = json.Unmarshal(recReplay.Body.Bytes(), &envReplay)
	if envReplay.Meta.ID != envA1.Meta.ID {
		t.Fatalf("expected idempotent replay id %d, got %d", envA1.Meta.ID, envReplay.Meta.ID)
	}

	// 2. Create invoice as Bob (Tenant A, ScopeOwn) and Claire (Tenant B).
	recBob := doJSON(cookieAOwn, http.MethodPost, "/apps/invoices/api/invoices", "inv-bob-1", map[string]any{
		"customer": "Fjord Timber",
		"total":    map[string]any{"amount": 12000, "currency": "NOK"},
	})
	if recBob.Code != http.StatusCreated {
		t.Fatalf("create Bob: status=%d body=%s", recBob.Code, recBob.Body.String())
	}
	var envBob klar.Entity[testInvoice]
	_ = json.Unmarshal(recBob.Body.Bytes(), &envBob)

	recBeta := doJSON(cookieBAll, http.MethodPost, "/apps/invoices/api/invoices", "inv-beta-1", map[string]any{
		"customer": "Beta Secret Co",
		"total":    map[string]any{"amount": 99000, "currency": "NOK"},
	})
	if recBeta.Code != http.StatusCreated {
		t.Fatalf("create Beta: status=%d body=%s", recBeta.Code, recBeta.Body.String())
	}

	// 3. Level-3 Scope isolation on BOTH list AND single-record detail/PUT:
	// Bob (ScopeOwn) sees only his own invoice (1 total), NOT Alice's.
	listBob := doJSON(cookieAOwn, http.MethodGet, "/apps/invoices/api/invoices", "", nil)
	if listBob.Code != http.StatusOK {
		t.Fatalf("list Bob: status=%d body=%s", listBob.Code, listBob.Body.String())
	}
	var bobPage struct {
		Items []klar.Entity[testInvoice] `json:"items"`
		Total int                        `json:"total"`
	}
	_ = json.Unmarshal(listBob.Body.Bytes(), &bobPage)
	if bobPage.Total != 1 || len(bobPage.Items) != 1 || bobPage.Items[0].Meta.ID != envBob.Meta.ID {
		t.Fatalf("expected Bob to see only his own invoice, got %+v", bobPage)
	}

	// Bob requesting Alice's invoice by ID gets 404 (ScopeRecord).
	getAliceAsBob := doJSON(cookieAOwn, http.MethodGet, fmt.Sprintf("/apps/invoices/api/invoices/%d", envA1.Meta.ID), "", nil)
	if getAliceAsBob.Code != http.StatusNotFound {
		t.Fatalf("expected 404 when ScopeOwn user reads another user's invoice, got %d", getAliceAsBob.Code)
	}
	putAliceAsBob := doJSON(cookieAOwn, http.MethodPut, fmt.Sprintf("/apps/invoices/api/invoices/%d", envA1.Meta.ID), "bob-hijack", map[string]any{
		"version":  1,
		"customer": "Hijacked",
		"total":    map[string]any{"amount": 1, "currency": "NOK"},
	})
	if putAliceAsBob.Code != http.StatusNotFound {
		t.Fatalf("expected 404 when ScopeOwn user updates another user's invoice, got %d", putAliceAsBob.Code)
	}

	// Alice (ScopeAll in Tenant A) sees both Tenant A invoices (2) and ZERO Tenant B invoices.
	listAlice := doJSON(cookieAAll, http.MethodGet, "/apps/invoices/api/invoices", "", nil)
	var alicePage struct {
		Items []klar.Entity[testInvoice] `json:"items"`
		Total int                        `json:"total"`
	}
	_ = json.Unmarshal(listAlice.Body.Bytes(), &alicePage)
	if alicePage.Total != 2 {
		t.Fatalf("expected Alice to see 2 Tenant A invoices, got %d", alicePage.Total)
	}

	// Claire (Tenant B) sees only her 1 Tenant B invoice (physical DB isolation).
	listBeta := doJSON(cookieBAll, http.MethodGet, "/apps/invoices/api/invoices", "", nil)
	var betaPage struct {
		Items []klar.Entity[testInvoice] `json:"items"`
		Total int                        `json:"total"`
	}
	_ = json.Unmarshal(listBeta.Body.Bytes(), &betaPage)
	if betaPage.Total != 1 || betaPage.Items[0].Fields.Customer != "Beta Secret Co" {
		t.Fatalf("expected Claire to see only Tenant B invoice, got %+v", betaPage)
	}

	// 4. Optimistic concurrency (PUT v1 -> v2, stale v1 -> 409 with current).
	putOK := doJSON(cookieAAll, http.MethodPut, fmt.Sprintf("/apps/invoices/api/invoices/%d", envA1.Meta.ID), "put-v1", map[string]any{
		"version":  1,
		"customer": "Nordic Freight AS",
		"total":    map[string]any{"amount": 26000, "currency": "NOK"},
	})
	if putOK.Code != http.StatusOK {
		t.Fatalf("PUT v1: status=%d body=%s", putOK.Code, putOK.Body.String())
	}
	putStale := doJSON(cookieAAll, http.MethodPut, fmt.Sprintf("/apps/invoices/api/invoices/%d", envA1.Meta.ID), "put-stale", map[string]any{
		"version":  1,
		"customer": "Stale",
		"total":    map[string]any{"amount": 100, "currency": "NOK"},
	})
	if putStale.Code != http.StatusConflict {
		t.Fatalf("expected 409 conflict on stale PUT, got %d body=%s", putStale.Code, putStale.Body.String())
	}

	// 5. Verify Outbox received transactional emails inside Tenant A DB.
	outboxRec := doJSON(cookieAAll, http.MethodGet, "/apps/invoices/api/outbox", "", nil)
	if outboxRec.Code != http.StatusOK {
		t.Fatalf("GET outbox: status=%d body=%s", outboxRec.Code, outboxRec.Body.String())
	}
	var outboxPage struct {
		Total int `json:"total"`
	}
	_ = json.Unmarshal(outboxRec.Body.Bytes(), &outboxPage)
	if outboxPage.Total != 2 {
		t.Fatalf("expected 2 outbox emails in Tenant A, got %d", outboxPage.Total)
	}

	// 6. Verify Register ran once per tenant (cached, not rebuilt per request).
	if registerCount != 2 {
		t.Fatalf("expected Register called once per tenant (2), got %d", registerCount)
	}

	// 7. Verify TenantDBPool.Restore invalidates the cached klar.App cleanly (new *sql.DB pointer).
	snap, err := p.Pool().ExportBytes("invoices", tenantAID)
	if err != nil {
		t.Fatalf("ExportBytes: %v", err)
	}
	if err := p.Pool().Restore("invoices", tenantAID, snap); err != nil {
		t.Fatalf("Restore: %v", err)
	}
	listAfterRestore := doJSON(cookieAAll, http.MethodGet, "/apps/invoices/api/invoices", "", nil)
	if listAfterRestore.Code != http.StatusOK {
		t.Fatalf("list after restore: status=%d body=%s", listAfterRestore.Code, listAfterRestore.Body.String())
	}
	if registerCount != 3 {
		t.Fatalf("expected Register to rebuild once after Restore (3), got %d", registerCount)
	}
}

func TestMountKlarAppAPIKeyAndWriteScope(t *testing.T) {
	oldRounds := klar.PasswordRounds
	klar.PasswordRounds = 100
	t.Cleanup(func() { klar.PasswordRounds = oldRounds })

	p, err := Open(Config{DataDir: t.TempDir()})
	if err != nil {
		t.Fatal(err)
	}
	defer p.Close()

	if err := p.MountKlarApp(KlarAppSpec{
		Name:        "invoices",
		Prefix:      "/apps/invoices",
		Permissions: []string{"invoice.read", "invoice.write"},
		Migrations: []klar.Migration{
			{Version: 1, Name: "invoices", SQL: `
				CREATE TABLE invoices(
					id INTEGER PRIMARY KEY AUTOINCREMENT,
					version INTEGER NOT NULL DEFAULT 1,
					archived INTEGER NOT NULL DEFAULT 0,
					owner_id INTEGER NOT NULL DEFAULT 0,
					created_at TEXT NOT NULL DEFAULT '',
					created_by TEXT NOT NULL DEFAULT '',
					updated_at TEXT NOT NULL DEFAULT '',
					updated_by TEXT NOT NULL DEFAULT '',
					customer TEXT NOT NULL DEFAULT '',
					total_amount INTEGER NOT NULL DEFAULT 0,
					total_currency TEXT NOT NULL DEFAULT 'NOK'
				);`},
		},
		Register: func(app *klar.App[*Account]) error {
			spec, err := klar.NewResource[testInvoice](
				"invoices",
				"/api/invoices",
				klar.TraitVersioned,
				klar.TraitTimestamps,
				klar.TraitOwned,
			)
			if err != nil {
				return err
			}
			return klar.MountResource(app, spec, klar.ResourceOptions[*Account, testInvoice]{
				ReadPermission:  "invoice.read",
				WritePermission: "invoice.write",
				ScopeList:       ResourceScopeList("invoice.read", "owner_id", "", ""),
				ScopeRecord:     ResourceScopeRecord[testInvoice]("invoice.read", "invoice.write"),
			})
		},
	}); err != nil {
		t.Fatal(err)
	}

	if err := p.UpsertPlan(Plan{Key: "pro", Name: "Pro", Apps: []string{"invoices"}, Limits: map[string]int64{"maxUsers": 50}}); err != nil {
		t.Fatal(err)
	}
	tid, err := p.CreateTenant("scoped", "Scoped AS", TenantActive, "pro")
	if err != nil {
		t.Fatal(err)
	}
	if err := p.EnableTenantApp(tid, "invoices", true); err != nil {
		t.Fatal(err)
	}
	ownerID, _ := p.CreateUser("owner@scoped.test", "Owner", "secret123")
	editorID, _ := p.CreateUser("editor@scoped.test", "Editor", "secret123")
	_ = p.AddMembership(tid, ownerID, "", "")
	_ = p.AddMembership(tid, editorID, "", "")
	adminRoleID, _ := p.CreateRole(tid, "*", "Owner", nil, map[string]AccessScope{}, true)
	_ = p.AssignRole(tid, ownerID, adminRoleID)
	readAllWriteOwnRole, _ := p.CreateRole(tid, "invoices", "Reviewer", []string{"invoice.read", "invoice.write"}, map[string]AccessScope{
		"invoice.read":  ScopeAll,
		"invoice.write": ScopeOwn,
	}, false)
	_ = p.AssignRole(tid, editorID, readAllWriteOwnRole)

	doCookie := func(cookies []*http.Cookie, method, path, idem string, body any) *httptest.ResponseRecorder {
		var buf bytes.Buffer
		if body != nil {
			_ = json.NewEncoder(&buf).Encode(body)
		}
		req := httptest.NewRequest(method, path, &buf)
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Origin", "http://example.com")
		if idem != "" {
			req.Header.Set("Idempotency-Key", idem)
		}
		for _, c := range cookies {
			req.AddCookie(c)
		}
		rec := httptest.NewRecorder()
		p.ServeHTTP(rec, req)
		return rec
	}

	ownerSign := doCookie(nil, http.MethodPost, "/api/session", "", map[string]any{"email": "owner@scoped.test", "password": "secret123", "tenantId": tid})
	if ownerSign.Code != http.StatusOK {
		t.Fatalf("owner sign in: %d %s", ownerSign.Code, ownerSign.Body.String())
	}
	ownerCookies := ownerSign.Result().Cookies()

	editorSign := doCookie(nil, http.MethodPost, "/api/session", "", map[string]any{"email": "editor@scoped.test", "password": "secret123", "tenantId": tid})
	if editorSign.Code != http.StatusOK {
		t.Fatalf("editor sign in: %d %s", editorSign.Code, editorSign.Body.String())
	}
	editorCookies := editorSign.Result().Cookies()

	// Owner creates an invoice.
	created := doCookie(ownerCookies, http.MethodPost, "/apps/invoices/api/invoices", "own-inv-1", map[string]any{
		"customer": "Owner Customer",
		"total":    map[string]any{"amount": 5000, "currency": "NOK"},
	})
	if created.Code != http.StatusCreated {
		t.Fatalf("owner create invoice: %d %s", created.Code, created.Body.String())
	}
	var env struct {
		Meta klar.Meta `json:"meta"`
	}
	_ = json.Unmarshal(created.Body.Bytes(), &env)

	// Editor has invoice.read:all -> GET succeeds (200).
	if rec := doCookie(editorCookies, http.MethodGet, fmt.Sprintf("/apps/invoices/api/invoices/%d", env.Meta.ID), "", nil); rec.Code != http.StatusOK {
		t.Fatalf("expected editor read:all to GET owner's invoice (200), got %d %s", rec.Code, rec.Body.String())
	}
	// Editor has invoice.write:own -> PUT on owner's invoice must be blocked (404).
	if rec := doCookie(editorCookies, http.MethodPut, fmt.Sprintf("/apps/invoices/api/invoices/%d", env.Meta.ID), "edit-other-1", map[string]any{
		"version":  1,
		"customer": "Hijacked",
		"total":    map[string]any{"amount": 100, "currency": "NOK"},
	}); rec.Code != http.StatusNotFound {
		t.Fatalf("expected write:own editor PUT on owner's invoice to return 404, got %d %s", rec.Code, rec.Body.String())
	}

	// Tenant API key on MountKlarApp (with Bearer prefix & extra spaces).
	keyRec := doCookie(ownerCookies, http.MethodPost, "/account-api/api-keys", "", map[string]any{
		"name":          "erp-sync",
		"scopes":        []string{"invoice.read", "invoice.write"},
		"expiresInDays": 30,
	})
	if keyRec.Code != http.StatusCreated {
		t.Fatalf("create api key: %d %s", keyRec.Code, keyRec.Body.String())
	}
	var keyBody struct {
		Key string `json:"key"`
	}
	_ = json.Unmarshal(keyRec.Body.Bytes(), &keyBody)

	apiReq := httptest.NewRequest(http.MethodGet, "/apps/invoices/api/invoices", nil)
	apiReq.Header.Set("Authorization", "Bearer   "+keyBody.Key)
	apiRec := httptest.NewRecorder()
	p.ServeHTTP(apiRec, apiReq)
	if apiRec.Code != http.StatusOK {
		t.Fatalf("expected MountKlarApp with Bearer API key to succeed (200), got %d %s", apiRec.Code, apiRec.Body.String())
	}
}
