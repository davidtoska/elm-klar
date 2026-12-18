package klar

import (
	"fmt"
	"strings"
	"testing"
)

func TestPreferencesLifecycleAndValidation(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	if err := app.EnablePreferences(); err != nil {
		t.Fatal(err)
	}

	// Unauthenticated requests get 401.
	h.call("GET", "/api/preferences", "").expect(t, 401, "unauthenticated")
	h.call("PUT", "/api/preferences", `{"locale":"nb"}`, "Idempotency-Key", "p0").expect(t, 401, "unauthenticated")

	// Defaults when no row exists yet.
	h.signIn("kari@example.com")
	def := h.call("GET", "/api/preferences", "")
	def.expect(t, 200, "")
	if def.json["locale"] != "" || def.json["theme"] != "" || def.json["density"] != "" {
		t.Fatalf("unexpected defaults: %s", def.body)
	}
	if extra, ok := def.json["extra"].(map[string]any); !ok || len(extra) != 0 {
		t.Fatalf("unexpected default extra: %s", def.body)
	}

	// Validation rejects bad locale, theme, density, and non-object extra in one 422.
	bad := h.call("PUT", "/api/preferences", `{"locale":"fr","theme":"neon","density":"huge","extra":[1,2]}`, "Idempotency-Key", "p-bad")
	bad.expect(t, 422, "validation")
	fields := bad.json["fields"].(map[string]any)
	for _, k := range []string{"locale", "theme", "density", "extra"} {
		if _, ok := fields[k]; !ok {
			t.Errorf("missing validation field %q in %v", k, fields)
		}
	}

	// Oversized extra (> 32 KiB) is rejected.
	bigExtra := fmt.Sprintf(`{"locale":"en","theme":"dark","density":"compact","extra":{"blob":%q}}`, strings.Repeat("a", 33*1024))
	h.call("PUT", "/api/preferences", bigExtra, "Idempotency-Key", "p-big").expect(t, 422, "validation")

	// Valid save + upsert + audit + idempotency replay.
	saved := h.call("PUT", "/api/preferences", `{"locale":"nb","theme":"ocean","density":"compact","extra":{"sidebar":false,"pageSize":50}}`, "Idempotency-Key", "p-1")
	saved.expect(t, 200, "")
	if saved.json["locale"] != "nb" || saved.json["theme"] != "ocean" || saved.json["density"] != "compact" {
		t.Fatalf("unexpected saved prefs: %s", saved.body)
	}
	replay := h.call("PUT", "/api/preferences", `{"locale":"nb","theme":"ocean","density":"compact","extra":{"sidebar":false,"pageSize":50}}`, "Idempotency-Key", "p-1")
	replay.expect(t, 200, "")
	if replay.header.Get("Idempotent-Replay") != "true" {
		t.Fatal("expected idempotent replay")
	}
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action='preferences.update' AND tenant_id=1`); n != 1 {
		t.Fatalf("expected 1 preferences.update audit row, got %d", n)
	}

	// Update overwrites atomically (omitting extra normalizes to {}).
	upd := h.call("PUT", "/api/preferences", `{"locale":"en","theme":"dark","density":"comfortable"}`, "Idempotency-Key", "p-2")
	upd.expect(t, 200, "")
	got := h.call("GET", "/api/preferences", "")
	got.expect(t, 200, "")
	if got.json["locale"] != "en" || got.json["theme"] != "dark" || got.json["density"] != "comfortable" {
		t.Fatalf("unexpected fetched prefs: %s", got.body)
	}
	if extra, ok := got.json["extra"].(map[string]any); !ok || len(extra) != 0 {
		t.Fatalf("expected empty object extra, got %s", got.body)
	}

	// Another user in same tenant and another tenant have independent defaults.
	h.signIn("emma@example.com")
	emma := h.call("GET", "/api/preferences", "")
	emma.expect(t, 200, "")
	if emma.json["locale"] != "" {
		t.Fatalf("emma saw kari's preferences: %s", emma.body)
	}

	// Staff switching tenants gets isolated preferences per tenant.
	h.signIn("ingrid@example.com")
	app.DB().Exec(`UPDATE people SET tenant_id=1 WHERE id=1`)
	h.call("PUT", "/api/preferences", `{"locale":"nb","theme":"dark","density":"compact"}`, "Idempotency-Key", "ing-t1").expect(t, 200, "")
	app.DB().Exec(`UPDATE people SET tenant_id=2 WHERE id=1`)
	t2 := h.call("GET", "/api/preferences", "")
	t2.expect(t, 200, "")
	if t2.json["locale"] != "" {
		t.Fatalf("tenant 2 saw tenant 1 preferences: %s", t2.body)
	}
}

func TestSavedViewsPermissionsVersioningAndTenants(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	// "thing.write" is held by owner (Kari in t1, Vera in t2) and staff (Ingrid), NOT reader (Emma in t1).
	if err := app.EnableSavedViews("thing.write"); err != nil {
		t.Fatal(err)
	}

	// Kari (tenant 1, owner) creates a personal view and a shared view.
	h.signIn("kari@example.com")
	h.call("GET", "/api/saved-views", "").expect(t, 422, "validation") // missing list param

	own1 := h.call("POST", "/api/saved-views", `{"listKey":"orders","name":"My Open","shared":false,"isDefault":true,"state":{"status":["open"]}}`, "Idempotency-Key", "sv-1")
	own1.expect(t, 201, "")
	ownID := int64(own1.json["id"].(float64))
	if own1.json["version"] != float64(1) || own1.json["own"] != true || own1.json["isDefault"] != true {
		t.Fatalf("unexpected own view: %s", own1.body)
	}

	// Duplicate personal view name in same list is 422.
	h.call("POST", "/api/saved-views", `{"listKey":"orders","name":"My Open","shared":false,"state":{}}`, "Idempotency-Key", "sv-dup1").expect(t, 422, "validation")

	// Creating another default personal view clears the old default.
	own2 := h.call("POST", "/api/saved-views", `{"listKey":"orders","name":"My Closed","shared":false,"isDefault":true,"state":{"status":["closed"]}}`, "Idempotency-Key", "sv-2")
	own2.expect(t, 201, "")
	if n := h.count(`SELECT count(*) FROM klar_saved_views WHERE user_id=2 AND shared=0 AND is_default=1`); n != 1 {
		t.Fatalf("expected exactly 1 personal default, got %d", n)
	}

	// Shared view created by Kari (who has thing.write).
	shared1 := h.call("POST", "/api/saved-views", `{"listKey":"orders","name":"Team Queue","shared":true,"isDefault":true,"state":{"sort":"number"}}`, "Idempotency-Key", "sv-3")
	shared1.expect(t, 201, "")
	sharedID := int64(shared1.json["id"].(float64))

	// Duplicate shared view name is 422.
	h.call("POST", "/api/saved-views", `{"listKey":"orders","name":"Team Queue","shared":true,"state":{}}`, "Idempotency-Key", "sv-dup2").expect(t, 422, "validation")

	// Emma (tenant 1, reader — lacks thing.write):
	h.signIn("emma@example.com")
	// Sees ONLY shared view, NOT Kari's personal views.
	emmaList := h.call("GET", "/api/saved-views?list=orders", "")
	emmaList.expect(t, 200, "")
	eItems := emmaList.json["items"].([]any)
	if len(eItems) != 1 || eItems[0].(map[string]any)["name"] != "Team Queue" {
		t.Fatalf("emma list: %s", emmaList.body)
	}
	// Cannot create a shared view (403).
	h.call("POST", "/api/saved-views", `{"listKey":"orders","name":"Rogue Shared","shared":true,"state":{}}`, "Idempotency-Key", "e-sh1").expect(t, 403, "forbidden")
	// CAN create her own personal view with the same name as Kari's personal view.
	emmaOwn := h.call("POST", "/api/saved-views", `{"listKey":"orders","name":"My Open","shared":false,"state":{"q":"nord"}}`, "Idempotency-Key", "e-own1")
	emmaOwn.expect(t, 201, "")
	// Cannot edit or delete Kari's private view (404).
	h.call("PUT", fmt.Sprintf("/api/saved-views/%d", ownID), `{"name":"Hack","version":1,"state":{}}`, "Idempotency-Key", "e-hack1").expect(t, 404, "notFound")
	h.call("DELETE", fmt.Sprintf("/api/saved-views/%d", ownID), "", "Idempotency-Key", "e-hack2").expect(t, 404, "notFound")
	// Cannot edit or delete Kari's shared view without sharePermission (403).
	h.call("PUT", fmt.Sprintf("/api/saved-views/%d", sharedID), `{"name":"Hack Shared","version":1,"state":{}}`, "Idempotency-Key", "e-hack3").expect(t, 403, "forbidden")
	h.call("DELETE", fmt.Sprintf("/api/saved-views/%d", sharedID), "", "Idempotency-Key", "e-hack4").expect(t, 403, "forbidden")

	// Vera (tenant 2, owner): sees ZERO views from tenant 1 and gets 404 on tenant 1 IDs.
	h.signIn("vera@example.com")
	veraList := h.call("GET", "/api/saved-views?list=orders", "")
	veraList.expect(t, 200, "")
	if len(veraList.json["items"].([]any)) != 0 {
		t.Fatalf("vera saw tenant 1 views: %s", veraList.body)
	}
	h.call("PUT", fmt.Sprintf("/api/saved-views/%d", sharedID), `{"name":"Cross","version":1,"state":{}}`, "Idempotency-Key", "v-cross1").expect(t, 404, "notFound")
	h.call("DELETE", fmt.Sprintf("/api/saved-views/%d", sharedID), "", "Idempotency-Key", "v-cross2").expect(t, 404, "notFound")

	// Ingrid (staff acting in tenant 1, holds thing.write) CAN edit Kari's shared view with optimistic locking.
	h.signIn("ingrid@example.com")
	app.DB().Exec(`UPDATE people SET tenant_id=1 WHERE id=1`)
	updShared := h.call("PUT", fmt.Sprintf("/api/saved-views/%d", sharedID), `{"name":"Team Queue v2","version":1,"state":{"sort":"customer"}}`, "Idempotency-Key", "i-upd1")
	updShared.expect(t, 200, "")
	if updShared.json["version"] != float64(2) || updShared.json["name"] != "Team Queue v2" {
		t.Fatalf("unexpected updated shared view: %s", updShared.body)
	}

	// Kari tries to update with stale version 1 -> 409 conflict with current at version 2!
	h.signIn("kari@example.com")
	stale := h.call("PUT", fmt.Sprintf("/api/saved-views/%d", sharedID), `{"name":"Kari Rename","version":1,"state":{}}`, "Idempotency-Key", "k-stale")
	stale.expect(t, 409, "conflict")
	cur := stale.json["current"].(map[string]any)
	if cur["version"] != float64(2) || cur["name"] != "Team Queue v2" {
		t.Fatalf("unexpected conflict current: %s", stale.body)
	}

	// Kari deletes her shared view -> 204 and audited.
	h.call("DELETE", fmt.Sprintf("/api/saved-views/%d", sharedID), "", "Idempotency-Key", "k-del").expect(t, 204, "")
	if n := h.count(`SELECT count(*) FROM klar_audit WHERE action IN ('savedView.create','savedView.update','savedView.delete')`); n < 6 {
		t.Fatalf("expected savedView audit rows, got %d", n)
	}
}

func TestSavedViewRevokedSharePermission(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	if err := app.EnableSavedViews("thing.write"); err != nil {
		t.Fatal(err)
	}

	// Kari (owner, has thing.write) creates a personal view and a shared view.
	h.signIn("kari@example.com")
	own := h.call("POST", "/api/saved-views", `{"listKey":"orders","name":"Kari Personal","shared":false,"state":{}}`, "Idempotency-Key", "rev-1")
	own.expect(t, 201, "")
	ownID := int64(own.json["id"].(float64))

	shared := h.call("POST", "/api/saved-views", `{"listKey":"orders","name":"Kari Shared","shared":true,"state":{}}`, "Idempotency-Key", "rev-2")
	shared.expect(t, 201, "")
	sharedID := int64(shared.json["id"].(float64))

	// Revoke Kari's thing.write permission by demoting her to reader.
	if _, err := app.DB().Exec(`UPDATE people SET role = 'reader' WHERE id = 2`); err != nil {
		t.Fatal(err)
	}

	// Kari can NO LONGER edit or delete the shared view even though she created it.
	h.call("PUT", fmt.Sprintf("/api/saved-views/%d", sharedID), `{"name":"Tampered","version":1,"state":{}}`, "Idempotency-Key", "rev-put").expect(t, 403, "forbidden")
	h.call("DELETE", fmt.Sprintf("/api/saved-views/%d", sharedID), "", "Idempotency-Key", "rev-del").expect(t, 403, "forbidden")

	// Kari can still edit and delete her own personal view.
	h.call("PUT", fmt.Sprintf("/api/saved-views/%d", ownID), `{"name":"Kari Personal Updated","version":1,"state":{}}`, "Idempotency-Key", "rev-own-put").expect(t, 200, "")
	h.call("DELETE", fmt.Sprintf("/api/saved-views/%d", ownID), "", "Idempotency-Key", "rev-own-del").expect(t, 204, "")
}
