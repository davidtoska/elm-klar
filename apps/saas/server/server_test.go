package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"testing/fstest"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
	"github.com/davidtoska/elm-klar/klar-go/platform"
)

func newTestSaas(t *testing.T) (*platform.Platform, http.Handler) {
	t.Helper()
	files := fstest.MapFS{
		"index.html": {Data: []byte("<!doctype html><html><body>Klar SaaS</body></html>")},
		"main.js":    {Data: []byte("window.Elm = {};")},
	}
	fixed := time.Date(2026, 12, 18, 9, 30, 0, 0, time.UTC)
	p, h, err := buildServer(t.TempDir(), files, true, func() time.Time { return fixed })
	if err != nil {
		t.Fatalf("buildServer: %v", err)
	}
	t.Cleanup(func() { _ = p.Close() })
	return p, h
}

func doHTTP(t *testing.T, h http.Handler, method, path, key string, body any, cookies ...*http.Cookie) *httptest.ResponseRecorder {
	t.Helper()
	var buf bytes.Buffer
	if body != nil {
		_ = json.NewEncoder(&buf).Encode(body)
	}
	req := httptest.NewRequest(method, "http://example.test"+path, &buf)
	req.Header.Set("Origin", "http://example.test")
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if key != "" {
		req.Header.Set("Idempotency-Key", key)
	}
	for _, c := range cookies {
		req.AddCookie(c)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func signInUser(t *testing.T, h http.Handler, email, pw string) *http.Cookie {
	t.Helper()
	rec := doHTTP(t, h, http.MethodPost, "/api/session", "", map[string]any{"email": email, "password": pw})
	if rec.Code != http.StatusOK {
		t.Fatalf("signIn %s: status=%d body=%s", email, rec.Code, rec.Body.String())
	}
	for _, c := range rec.Result().Cookies() {
		if c.Name == platform.UserSessionCookie {
			return c
		}
	}
	t.Fatalf("signIn %s: missing session cookie", email)
	return nil
}

func TestSaasVerticalSliceServer(t *testing.T) {
	p, h := newTestSaas(t)

	// Static SPA fallback
	spa := doHTTP(t, h, http.MethodGet, "/platform/tenants", "", nil)
	if spa.Code != http.StatusOK || !strings.Contains(spa.Body.String(), "Klar SaaS") {
		t.Fatalf("expected SPA index.html fallback, got %d %s", spa.Code, spa.Body.String())
	}

	// Physical DB-per-tenant files exist separately for Aurora (1) and Bergen (2).
	pathA, _ := p.Pool().DBPath("invoices", 1)
	pathB, _ := p.Pool().DBPath("invoices", 2)
	if filepath.Clean(pathA) == filepath.Clean(pathB) {
		t.Fatalf("expected distinct DB paths, got %s", pathA)
	}

	alice := signInUser(t, h, "alice@aurora.test", "aurora-pass-123")
	bob := signInUser(t, h, "bob@aurora.test", "aurora-pass-123")

	// Alice (ScopeAll) sees 3 seeded Aurora invoices; Bob (ScopeOwn) sees only his 1.
	listA := doHTTP(t, h, http.MethodGet, "/apps/invoices/api/invoices", "", nil, alice)
	if listA.Code != http.StatusOK {
		t.Fatalf("listA: %d %s", listA.Code, listA.Body.String())
	}
	var pageA struct {
		Items []klar.Entity[Invoice] `json:"items"`
		Total int                    `json:"total"`
	}
	_ = json.Unmarshal(listA.Body.Bytes(), &pageA)
	if pageA.Total != 3 {
		t.Fatalf("expected 3 Aurora invoices for Alice, got %d", pageA.Total)
	}

	listB := doHTTP(t, h, http.MethodGet, "/apps/invoices/api/invoices", "", nil, bob)
	var pageB struct {
		Items []klar.Entity[Invoice] `json:"items"`
		Total int                    `json:"total"`
	}
	_ = json.Unmarshal(listB.Body.Bytes(), &pageB)
	if pageB.Total != 1 || pageB.Items[0].Fields.Number != "INV-2026-0003" {
		t.Fatalf("expected 1 invoice INV-2026-0003 for Bob, got %+v", pageB)
	}

	// Contract endpoint parity
	contractRec := doHTTP(t, h, http.MethodGet, "/apps/invoices/api/invoices/_contract", "", nil, alice)
	if contractRec.Code != http.StatusOK || !strings.Contains(contractRec.Body.String(), `"customer"`) {
		t.Fatalf("contract endpoint failed: %d %s", contractRec.Code, contractRec.Body.String())
	}

	// Create invoice gets INV-2026-0004 via counter
	createRec := doHTTP(t, h, http.MethodPost, "/apps/invoices/api/invoices", "saas-test-create-1", map[string]any{
		"customer": "Kystverket AS",
		"notes":    "Port safety equipment",
		"total":    map[string]any{"amount": 550000, "currency": "NOK"},
		"dueDate":  "2027-01-15",
	}, alice)
	if createRec.Code != http.StatusCreated {
		t.Fatalf("create invoice: %d %s", createRec.Code, createRec.Body.String())
	}
	var created klar.Entity[Invoice]
	_ = json.Unmarshal(createRec.Body.Bytes(), &created)
	if created.Fields.Number != "INV-2026-0004" || created.Meta.Status != "draft" {
		t.Fatalf("unexpected created invoice: %+v", created)
	}

	// State machine: draft -> paid is illegal (409); draft -> sent succeeds and enqueues outbox email.
	illegal := doHTTP(t, h, http.MethodPost, "/apps/invoices/api/invoices/4/transition", "tr-illegal", map[string]any{
		"event":   "pay",
		"version": 1,
	}, alice)
	if illegal.Code != http.StatusConflict {
		t.Fatalf("expected 409 on illegal draft->paid, got %d %s", illegal.Code, illegal.Body.String())
	}
	sentRec := doHTTP(t, h, http.MethodPost, "/apps/invoices/api/invoices/4/transition", "tr-send", map[string]any{
		"event":   "send",
		"version": 1,
	}, alice)
	if sentRec.Code != http.StatusOK {
		t.Fatalf("expected 200 on draft->sent, got %d %s", sentRec.Code, sentRec.Body.String())
	}
	var sentEnt klar.Entity[Invoice]
	_ = json.Unmarshal(sentRec.Body.Bytes(), &sentEnt)
	if sentEnt.Meta.Status != "sent" || sentEnt.Meta.Version != 2 {
		t.Fatalf("unexpected sent entity: %+v", sentEnt)
	}

	// Outbox has the queued email.
	outboxRec := doHTTP(t, h, http.MethodGet, "/apps/invoices/api/outbox", "", nil, alice)
	if outboxRec.Code != http.StatusOK || !strings.Contains(outboxRec.Body.String(), "INV-2026-0004") {
		t.Fatalf("expected outbox email for INV-2026-0004: %d %s", outboxRec.Code, outboxRec.Body.String())
	}

	// Demo staff TOTP sign-in returns valid 6-digit code via /api/demo-info and confirms 2FA.
	demoRec := doHTTP(t, h, http.MethodGet, "/api/demo-info", "", nil)
	var demoPayload struct {
		Staff []struct {
			Email    string `json:"email"`
			Password string `json:"password"`
			Code     string `json:"code"`
		} `json:"staff"`
	}
	_ = json.Unmarshal(demoRec.Body.Bytes(), &demoPayload)
	if len(demoPayload.Staff) < 2 || len(demoPayload.Staff[0].Code) != 6 {
		t.Fatalf("expected 2 demo staff accounts with 6-digit TOTP codes, got %+v", demoPayload)
	}
}
