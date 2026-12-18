package klar

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

type contractUser struct {
	ID   int64
	Name string
	Role string
}

func (u *contractUser) Can(permission string) bool { return u.Role == "admin" }
func (u *contractUser) AuditName() string          { return u.Name }

type contractCustomer struct {
	Name        string `klar:"name,required,max=120,sort,search"`
	Notes       string `klar:"notes,detail"`
	CreditLimit Money  `klar:"creditLimit,readonly,sort"`
	Active      bool   `klar:"active,filter"`
	Status      string `klar:"status,filter,enum=draft|active|closed"`
}

// TestExportContractPayloads exercises real HTTP routes of klar-go (Resource CRUD,
// 422 validation Problem, 409 conflict Problem with Current, paged list, notifications,
// changes feed, and ResourceContract) and optionally writes the captured wire payloads
// to KLAR_EXPORT_CONTRACT for cross-language Elm decoding tests.
func TestExportContractPayloads(t *testing.T) {
	dir := t.TempDir()
	clock := NewClock(time.Date(2026, 12, 18, 10, 0, 0, 0, time.UTC))
	oldRounds := PasswordRounds
	PasswordRounds = 1000
	defer func() { PasswordRounds = oldRounds }()

	migrations := []Migration{
		{
			Version: 1,
			Name:    "init",
			SQL: `
CREATE TABLE users(id INTEGER PRIMARY KEY, email TEXT UNIQUE NOT NULL, name TEXT NOT NULL, role TEXT NOT NULL, password_hash TEXT NOT NULL);
CREATE TABLE customers(
  id INTEGER PRIMARY KEY,
  version INTEGER NOT NULL DEFAULT 1,
  tenant_id INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL DEFAULT '',
  created_by TEXT NOT NULL DEFAULT '',
  updated_at TEXT NOT NULL DEFAULT '',
  updated_by TEXT NOT NULL DEFAULT '',
  archived_at TEXT,
  archived_by TEXT,
  name TEXT NOT NULL,
  notes TEXT NOT NULL DEFAULT '',
  credit_limit_amount INTEGER NOT NULL DEFAULT 0,
  credit_limit_currency TEXT NOT NULL DEFAULT 'NOK',
  active INTEGER NOT NULL DEFAULT 1,
  status TEXT NOT NULL DEFAULT 'draft'
);`,
		},
	}

	app, err := Open(Config[*contractUser]{
		Name:       "contract",
		Database:   filepath.Join(dir, "contract.sqlite"),
		Migrations: migrations,
		Now:        clock.Now,
		LoadUser: func(db DB, id int64) (*contractUser, error) {
			u := &contractUser{}
			err := db.QueryRow(`SELECT id, name, role FROM users WHERE id = ?`, id).Scan(&u.ID, &u.Name, &u.Role)
			return u, err
		},
		Credentials: func(db DB, email string) (int64, string, error) {
			var id int64
			var hash string
			err := db.QueryRow(`SELECT id, password_hash FROM users WHERE email = ?`, email).Scan(&id, &hash)
			return id, hash, err
		},
		Session: func(c *Ctx[*contractUser]) (any, error) {
			return map[string]any{
				"id":          c.User.ID,
				"name":        c.User.Name,
				"permissions": []string{"customer.read", "customer.write"},
			}, nil
		},
		Tenant: func(c *Ctx[*contractUser], asked int64) (int64, *contractUser, error) {
			return 1, c.User, nil
		},
	})
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	defer app.Close()

	if _, err := app.DB().Exec(`INSERT INTO users(id, email, name, role, password_hash) VALUES(1, 'ada@example.com', 'Ada', 'admin', ?)`, HashPassword("secret123!")); err != nil {
		t.Fatalf("seed user: %v", err)
	}
	if err := app.EnableNotifications(); err != nil {
		t.Fatalf("EnableNotifications: %v", err)
	}
	if err := app.EnableChanges(); err != nil {
		t.Fatalf("EnableChanges: %v", err)
	}

	spec, err := NewResource[contractCustomer]("customers", "/api/customers", TraitVersioned, TraitTimestamps, TraitTenant, TraitArchivable)
	if err != nil {
		t.Fatalf("NewResource: %v", err)
	}
	if err := MountResource(app, spec, ResourceOptions[*contractUser, contractCustomer]{
		ReadPermission:  "customer.read",
		WritePermission: "customer.write",
		DefaultSort:     "name",
		ExposeContract:  true,
		AfterSave: func(c *Ctx[*contractUser], isCreate bool, entity Entity[contractCustomer]) error {
			action := "update"
			if isCreate {
				action = "create"
			}
			if _, err := c.EmitChange("customer", entity.Meta.ID, action, entity.Fields.Name); err != nil {
				return err
			}
			_, err := c.Notify(1, NotificationInput{
				Kind:     "info",
				Title:    "Customer saved",
				Body:     entity.Fields.Name,
				Entity:   "customer",
				EntityID: "1",
			})
			return err
		},
	}); err != nil {
		t.Fatalf("MountResource: %v", err)
	}

	// Sign in
	loginReq := httptest.NewRequest("POST", "http://example.test/api/session", bytes.NewBufferString(`{"email":"ada@example.com","password":"secret123!"}`))
	loginReq.Header.Set("Content-Type", "application/json")
	loginRec := httptest.NewRecorder()
	app.ServeHTTP(loginRec, loginReq)
	if loginRec.Code != http.StatusOK {
		t.Fatalf("login status %d: %s", loginRec.Code, loginRec.Body.String())
	}
	cookies := loginRec.Result().Cookies()

	do := func(method, target, body, key string) *httptest.ResponseRecorder {
		var rdr *bytes.Buffer
		if body != "" {
			rdr = bytes.NewBufferString(body)
		} else {
			rdr = &bytes.Buffer{}
		}
		req := httptest.NewRequest(method, "http://example.test"+target, rdr)
		req.Header.Set("Origin", "http://example.test")
		if body != "" {
			req.Header.Set("Content-Type", "application/json")
		}
		if key != "" {
			req.Header.Set("Idempotency-Key", key)
		}
		for _, ck := range cookies {
			req.AddCookie(ck)
		}
		rec := httptest.NewRecorder()
		app.ServeHTTP(rec, req)
		return rec
	}

	// 1. Session payload
	sessRec := do("GET", "/api/session", "", "")
	if sessRec.Code != 200 {
		t.Fatalf("session: %d %s", sessRec.Code, sessRec.Body.String())
	}

	// 2. 422 Validation error payload
	valRec := do("POST", "/api/customers", `{"name":"","status":"invalid"}`, "k-val-1")
	if valRec.Code != 422 {
		t.Fatalf("expected 422, got %d: %s", valRec.Code, valRec.Body.String())
	}

	// 3. Create customer -> 201 Entity
	createRec := do("POST", "/api/customers", `{"name":"Nordic Supply AS","notes":"Priority","active":true,"status":"active"}`, "k-create-1")
	if createRec.Code != 201 {
		t.Fatalf("expected 201, got %d: %s", createRec.Code, createRec.Body.String())
	}

	// 4. Get detail -> 200 Entity
	detailRec := do("GET", "/api/customers/1", "", "")
	if detailRec.Code != 200 {
		t.Fatalf("expected 200 detail, got %d: %s", detailRec.Code, detailRec.Body.String())
	}

	// 5. Update to bump version -> 200, then stale PUT -> 409 Conflict with Current
	updRec := do("PUT", "/api/customers/1", `{"version":1,"name":"Nordic Supply ASA","notes":"Updated","active":true,"status":"active"}`, "k-upd-1")
	if updRec.Code != 200 {
		t.Fatalf("expected 200 update, got %d: %s", updRec.Code, updRec.Body.String())
	}
	conflictRec := do("PUT", "/api/customers/1", `{"version":1,"name":"Stale Write","notes":"","active":true,"status":"draft"}`, "k-upd-stale")
	if conflictRec.Code != 409 {
		t.Fatalf("expected 409 conflict, got %d: %s", conflictRec.Code, conflictRec.Body.String())
	}

	// 6. List page -> 200 Page
	listRec := do("GET", "/api/customers?sort=name&dir=asc&page=1&pageSize=25", "", "")
	if listRec.Code != 200 {
		t.Fatalf("expected 200 list, got %d: %s", listRec.Code, listRec.Body.String())
	}

	// 7. Changes feed -> 200 Changes
	changesRec := do("GET", "/api/changes?since=0", "", "")
	if changesRec.Code != 200 {
		t.Fatalf("expected 200 changes, got %d: %s", changesRec.Code, changesRec.Body.String())
	}

	// 8. Notifications -> 200
	notifRec := do("GET", "/api/notifications", "", "")
	if notifRec.Code != 200 {
		t.Fatalf("expected 200 notifications, got %d: %s", notifRec.Code, notifRec.Body.String())
	}

	// 9. Contract -> 200 ResourceContract
	contractRec := do("GET", "/api/customers/_contract", "", "")
	if contractRec.Code != 200 {
		t.Fatalf("expected 200 contract, got %d: %s", contractRec.Code, contractRec.Body.String())
	}

	if outPath := os.Getenv("KLAR_EXPORT_CONTRACT"); outPath != "" {
		bundle := map[string]any{
			"session":       sessRec.Body.String(),
			"validation422": valRec.Body.String(),
			"detail":        detailRec.Body.String(),
			"conflict409":   conflictRec.Body.String(),
			"page":          listRec.Body.String(),
			"changes":       changesRec.Body.String(),
			"notifications": notifRec.Body.String(),
			"contract":      contractRec.Body.String(),
		}
		raw, err := json.MarshalIndent(bundle, "", "  ")
		if err != nil {
			t.Fatalf("marshal bundle: %v", err)
		}
		if err := os.WriteFile(outPath, raw, 0o600); err != nil {
			t.Fatalf("write bundle: %v", err)
		}
	}
}
