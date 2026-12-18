package klar

import (
	"database/sql"
	"errors"
	"net/http"
	"testing"
)

func TestConflictAndCheckVersion(t *testing.T) {
	h := newHarness(t)
	h.app.DB().Exec(`ALTER TABLE orders ADD COLUMN version INTEGER NOT NULL DEFAULT 1`)

	type versionedOrder struct {
		ID       int64  `json:"id"`
		Number   string `json:"number"`
		Customer string `json:"customer"`
		Version  int64  `json:"version"`
	}
	load := func(db DB, id int64) (versionedOrder, error) {
		var o versionedOrder
		err := db.QueryRow(`SELECT id, number, customer, version FROM orders WHERE id=?`, id).
			Scan(&o.ID, &o.Number, &o.Customer, &o.Version)
		return o, err
	}

	h.app.Route("PUT /api/orders/{id}", "order.write", func(c *Ctx[*user]) (any, error) {
		id, err := c.PathID("id")
		if err != nil {
			return nil, err
		}
		var in struct {
			Customer string `json:"customer"`
			Version  int64  `json:"version"`
		}
		if err := c.Decode(&in); err != nil {
			return nil, err
		}
		cur, err := load(c.DB, id)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, c.NotFound()
		}
		if err != nil {
			return nil, err
		}
		if err := c.CheckVersion(in.Version, cur.Version, cur); err != nil {
			return nil, err
		}
		ok, err := UpdateVersioned(c.DB, "orders", "id", id, in.Version, "", 0, "customer = ?", in.Customer)
		if err != nil {
			return nil, err
		}
		if !ok {
			latest, _ := load(c.DB, id)
			return nil, c.Conflict(latest)
		}
		cur.Customer = in.Customer
		cur.Version++
		return cur, c.Audit("order.update", "order", id, "Order updated", nil)
	})

	h.signIn("ada@example.com")

	// Version < 1 returns 422 on "version" (English and Norwegian).
	bad := h.call("PUT", "/api/orders/1", `{"customer":"New","version":0}`, "Idempotency-Key", "v-bad-en")
	bad.expect(t, 422, "validation")
	fields := bad.json["fields"].(map[string]any)
	if fields["version"] != "Version must be 1 or more." {
		t.Fatalf("unexpected en version error: %v", fields)
	}
	badNB := h.call("PUT", "/api/orders/1", `{"customer":"New","version":-2}`, "Idempotency-Key", "v-bad-nb", "Accept-Language", "nb")
	badNB.expect(t, 422, "validation")
	if badNB.json["fields"].(map[string]any)["version"] != "Versjon må være 1 eller mer." {
		t.Fatalf("unexpected nb version error: %v", badNB.json)
	}

	// Happy path: version 1 -> 2.
	ok1 := h.call("PUT", "/api/orders/1", `{"customer":"Nordlys Updated","version":1}`, "Idempotency-Key", "v-1")
	ok1.expect(t, http.StatusOK, "")
	if ok1.json["version"] != float64(2) || ok1.json["customer"] != "Nordlys Updated" {
		t.Fatalf("unexpected update result: %s", ok1.body)
	}

	// Stale version 1 -> 409 conflict with latest current payload (English).
	conf := h.call("PUT", "/api/orders/1", `{"customer":"Stale Edit","version":1}`, "Idempotency-Key", "v-stale-en")
	conf.expect(t, 409, "conflict")
	if conf.json["message"] != "This record was changed by someone else. Review the latest version and try again." {
		t.Fatalf("unexpected en conflict message: %s", conf.body)
	}
	cur, ok := conf.json["current"].(map[string]any)
	if !ok || cur["version"] != float64(2) || cur["customer"] != "Nordlys Updated" {
		t.Fatalf("unexpected conflict current: %s", conf.body)
	}

	// Norwegian conflict message.
	confNB := h.call("PUT", "/api/orders/1", `{"customer":"Stale Edit","version":1}`, "Idempotency-Key", "v-stale-nb", "Accept-Language", "nb")
	confNB.expect(t, 409, "conflict")
	if confNB.json["message"] != "Posten ble endret av noen andre. Se over siste versjon og prøv igjen." {
		t.Fatalf("unexpected nb conflict message: %s", confNB.body)
	}

	// Retry with latest version 2 -> 3 succeeds.
	ok2 := h.call("PUT", "/api/orders/1", `{"customer":"Merged","version":2}`, "Idempotency-Key", "v-2")
	ok2.expect(t, 200, "")
	if ok2.json["version"] != float64(3) || ok2.json["customer"] != "Merged" {
		t.Fatalf("unexpected second update: %s", ok2.body)
	}
}

func TestUpdateVersionedTenantAndSafety(t *testing.T) {
	h := newTenantHarness(t)
	db := h.other.DB()
	if _, err := db.Exec(`ALTER TABLE things ADD COLUMN version INTEGER NOT NULL DEFAULT 1`); err != nil {
		t.Fatal(err)
	}

	// Wrong tenant does not match.
	updated, err := UpdateVersioned(db, "things", "id", 1, 1, "tenant_id", 2, "name = ?", "hacked")
	if err != nil || updated {
		t.Fatalf("wrong tenant: updated=%v err=%v", updated, err)
	}
	// Right tenant and version updates and bumps version to 2.
	updated, err = UpdateVersioned(db, "things", "id", 1, 1, "tenant_id", 1, "name = ?", "renamed")
	if err != nil || !updated {
		t.Fatalf("right tenant: updated=%v err=%v", updated, err)
	}
	// Re-running with old version 1 returns false.
	updated, err = UpdateVersioned(db, "things", "id", 1, 1, "tenant_id", 1, "name = ?", "again")
	if err != nil || updated {
		t.Fatalf("stale version: updated=%v err=%v", updated, err)
	}
	var name string
	var ver int64
	if err := db.QueryRow(`SELECT name, version FROM things WHERE id=1`).Scan(&name, &ver); err != nil {
		t.Fatal(err)
	}
	if name != "renamed" || ver != 2 {
		t.Fatalf("got name=%q ver=%d", name, ver)
	}

	// Expected version < 1 returns (false, nil).
	updated, err = UpdateVersioned(db, "things", "id", 1, 0, "tenant_id", 1, "name = ?", "x")
	if err != nil || updated {
		t.Fatalf("version 0: updated=%v err=%v", updated, err)
	}

	// Invalid identifiers and unsafe setSQL are rejected.
	badCalls := []struct {
		name      string
		db        DB
		table     string
		idCol     string
		tenantCol string
		setSQL    string
	}{
		{"nil db", nil, "things", "id", "", "name = ?"},
		{"empty table", db, "", "id", "", "name = ?"},
		{"sql injection table", db, "things; DROP TABLE things--", "id", "", "name = ?"},
		{"bad idCol", db, "things", "id OR 1=1", "", "name = ?"},
		{"leading digit", db, "1things", "id", "", "name = ?"},
		{"bad tenantCol", db, "things", "id", "tenant_id; --", "name = ?"},
		{"empty setSQL", db, "things", "id", "", "   "},
		{"semicolon setSQL", db, "things", "id", "", "name = ?; DELETE FROM things"},
		{"comment setSQL", db, "things", "id", "", "name = ? -- comment"},
		{"block comment setSQL", db, "things", "id", "", "name = /*x*/ ?"},
		{"trailing comma setSQL", db, "things", "id", "", "name = ?,"},
	}
	for _, tc := range badCalls {
		if _, err := UpdateVersioned(tc.db, tc.table, tc.idCol, 1, 1, tc.tenantCol, 1, tc.setSQL, "x"); err == nil {
			t.Errorf("%s: expected error, got nil", tc.name)
		}
	}
}
