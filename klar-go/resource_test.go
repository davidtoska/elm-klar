package klar

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
)

type customerRecord struct {
	Name        string   `klar:"name,required,min=2,max=120,sort,search"`
	Email       string   `klar:"email,email,search"`
	Country     string   `klar:"country,sort,filter,enum=NO|SE|DK|GB"`
	CreditLimit int64    `klar:"creditLimit,min=0,max=1000000"`
	Active      bool     `klar:"active,filter"`
	Outstanding Money    `klar:"outstanding,readonly,sort"`
	AccountMgr  ID[user] `klar:"accountMgr,filter"`
	Notes       string   `klar:"notes,detail,max=2000"`
	InternalKey string   `klar:"internalKey,hidden"`
	Ignored     string   `klar:"-"`
}

const customersTableSQL = `
CREATE TABLE customers(
  id INTEGER PRIMARY KEY,
  version INTEGER NOT NULL DEFAULT 1,
  tenant_id INTEGER NOT NULL DEFAULT 0,
  owner_id INTEGER NOT NULL DEFAULT 0,
  position INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'active',
  created_at TEXT NOT NULL,
  created_by TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  updated_by TEXT NOT NULL,
  archived_at TEXT,
  archived_by TEXT NOT NULL DEFAULT '',
  name TEXT NOT NULL,
  email TEXT NOT NULL DEFAULT '',
  country TEXT NOT NULL DEFAULT '',
  credit_limit INTEGER NOT NULL DEFAULT 0,
  active INTEGER NOT NULL DEFAULT 0,
  outstanding_amount INTEGER NOT NULL DEFAULT 0,
  outstanding_currency TEXT NOT NULL DEFAULT 'NOK',
  account_mgr INTEGER NOT NULL DEFAULT 0,
  notes TEXT NOT NULL DEFAULT '',
  internal_key TEXT NOT NULL DEFAULT ''
);
`

func TestEntityIDAndTraits(t *testing.T) {
	id := ID[customerRecord](42)
	b, err := json.Marshal(id)
	if err != nil || string(b) != "42" {
		t.Fatalf("Marshal ID = %q, %v", string(b), err)
	}
	var back ID[customerRecord]
	if err := json.Unmarshal(b, &back); err != nil || back != 42 {
		t.Fatalf("Unmarshal ID = %d, %v", back, err)
	}
	v, err := id.Value()
	if err != nil || v != int64(42) {
		t.Fatalf("Value = %v, %v", v, err)
	}
	var scanned ID[customerRecord]
	if err := scanned.Scan("99"); err != nil || scanned != 99 {
		t.Fatalf("Scan = %d, %v", scanned, err)
	}

	tr := TraitIdentity | TraitVersioned | TraitTenant | TraitArchivable
	if !tr.Has(TraitVersioned) || tr.Has(TraitOrdered) {
		t.Fatalf("Trait.Has failed")
	}
	names := strings.Join(tr.Names(), ",")
	if names != "identity,versioned,tenant,archivable" {
		t.Fatalf("Trait.Names = %q", names)
	}
}

func TestResourceSpecValidationAndSchemaCheck(t *testing.T) {
	// SQL injection / bad table name rejected.
	if _, err := NewResource[customerRecord]("customers; DROP TABLE users", "/api/customers"); err == nil {
		t.Fatal("expected error for invalid table name")
	}
	// Bad pathPrefix rejected.
	if _, err := NewResource[customerRecord]("customers", "/customers"); err == nil {
		t.Fatal("expected error for invalid pathPrefix")
	}
	// Unknown tag option rejected.
	type badTag struct {
		Name string `klar:"name,requried"`
	}
	if _, err := NewResource[badTag]("bad_tags", "/api/bad"); err == nil {
		t.Fatal("expected error for unknown tag option")
	}
	// Invalid SQL col rejected.
	type badCol struct {
		Name string `klar:"name,col=bad col"`
	}
	if _, err := NewResource[badCol]("bad_cols", "/api/bad"); err == nil {
		t.Fatal("expected error for invalid SQL column")
	}
	// min > max rejected.
	type badBounds struct {
		Count int64 `klar:"count,min=10,max=5"`
	}
	if _, err := NewResource[badBounds]("bad_bounds", "/api/bad"); err == nil {
		t.Fatal("expected error for min > max")
	}

	// Schema mismatch fails fast at startup with exact missing column names.
	h := newHarness(t)
	if _, err := h.app.DB().Exec(`CREATE TABLE partial_customers(id INTEGER PRIMARY KEY, name TEXT NOT NULL)`); err != nil {
		t.Fatal(err)
	}
	spec, err := NewResource[customerRecord]("partial_customers", "/api/customers", TraitVersioned, TraitArchivable)
	if err != nil {
		t.Fatal(err)
	}
	err = MountResource(h.app, spec, ResourceOptions[*user, customerRecord]{
		ReadPermission:  "order.read",
		WritePermission: "order.write",
	})
	if err == nil {
		t.Fatal("expected schema verification error")
	}
	for _, col := range []string{"version", "archived_at", "archived_by", "email", "outstanding_amount", "outstanding_currency"} {
		if !strings.Contains(err.Error(), col) {
			t.Errorf("schema error should mention missing column %q, got: %v", col, err)
		}
	}
}

func TestResourceCRUDDTOsConflictHooksAndArchive(t *testing.T) {
	h := newHarness(t)
	if _, err := h.app.DB().Exec(customersTableSQL); err != nil {
		t.Fatal(err)
	}

	spec, err := NewResource[customerRecord](
		"customers",
		"/api/customers",
		TraitVersioned, TraitTimestamps, TraitArchivable, TraitOwned, TraitOrdered, TraitStatus,
	)
	if err != nil {
		t.Fatal(err)
	}

	// Verify Contract() omits hidden field "internalKey".
	contract := spec.Contract()
	if contract.Table != "customers" || contract.Path != "/api/customers" {
		t.Fatalf("unexpected contract header: %+v", contract)
	}
	for _, f := range contract.Fields {
		if f.JSONName == "internalKey" {
			t.Fatal("hidden field must not appear in Contract()")
		}
	}

	afterCount := 0
	if err := MountResource(h.app, spec, ResourceOptions[*user, customerRecord]{
		ReadPermission:  "order.read",
		WritePermission: "order.write",
		DefaultSort:     "name",
		DefaultStatus:   "active",
		ExposeContract:  true,
		Validate: func(c *Ctx[*user], isCreate bool, fields *customerRecord, errs *Fields) {
			if strings.EqualFold(fields.Name, "Forbidden Corp") {
				errs.Add("name", "Name is reserved.", "Navnet er reservert.")
			}
		},
		BeforeSave: func(c *Ctx[*user], isCreate bool, meta *Meta, fields *customerRecord) error {
			if isCreate {
				fields.Outstanding = Money{Amount: 5000, Currency: "NOK"}
				fields.InternalKey = "top-secret-hash"
			}
			return nil
		},
		AfterSave: func(c *Ctx[*user], isCreate bool, entity Entity[customerRecord]) error {
			afterCount++
			return nil
		},
	}); err != nil {
		t.Fatal(err)
	}

	h.signIn("ada@example.com")

	// Contract endpoint works.
	cRes := h.call("GET", "/api/customers/_contract", "")
	cRes.expect(t, 200, "")
	if cRes.json["table"] != "customers" {
		t.Fatalf("unexpected contract response: %s", cRes.body)
	}

	// Validation errors (422): missing required, bad email, invalid enum, min/max, readonly/hidden writes, custom hook.
	bad := h.call("POST", "/api/customers", `{
		"name": "A",
		"email": "not-an-email",
		"country": "ZZ",
		"creditLimit": -5,
		"outstanding": {"amount": 1, "currency": "NOK"},
		"internalKey": "hack"
	}`, "Idempotency-Key", "cust-bad-1")
	bad.expect(t, 422, "validation")
	badFields := bad.json["fields"].(map[string]any)
	for _, key := range []string{"name", "email", "country", "creditLimit", "outstanding", "internalKey"} {
		if badFields[key] == nil {
			t.Errorf("expected 422 field error for %q, got %v", key, badFields)
		}
	}

	// Unknown field rejected with 400.
	h.call("POST", "/api/customers", `{"name":"Nordlys","bogus":123}`, "Idempotency-Key", "cust-bad-2").expect(t, 400, "badRequest")

	// Custom Validate hook rejected with 422.
	h.call("POST", "/api/customers", `{"name":"Forbidden Corp"}`, "Idempotency-Key", "cust-bad-3").expect(t, 422, "validation")

	// Valid POST -> 201 Detail DTO (includes detail field "notes", omits hidden "internalKey", keeps BeforeSave readonly "outstanding").
	c1 := h.call("POST", "/api/customers", `{
		"name": "Nordlys AS",
		"email": "post@nordlys.no",
		"country": "NO",
		"creditLimit": 250000,
		"active": true,
		"accountMgr": 2,
		"notes": "Key strategic customer"
	}`, "Idempotency-Key", "cust-create-1")
	c1.expect(t, 201, "")
	c1Meta := c1.json["meta"].(map[string]any)
	c1Fields := c1.json["fields"].(map[string]any)
	c1ID := int64(c1Meta["id"].(float64))
	if int64(c1Meta["version"].(float64)) != 1 || c1Meta["status"] != "active" || c1Meta["createdBy"] != "Ada" {
		t.Fatalf("unexpected meta: %v", c1Meta)
	}
	if c1Fields["notes"] != "Key strategic customer" {
		t.Fatalf("detail field missing in POST response: %v", c1Fields)
	}
	if _, leaked := c1Fields["internalKey"]; leaked {
		t.Fatal("hidden field internalKey leaked in POST response")
	}
	if out := c1Fields["outstanding"].(map[string]any); int64(out["amount"].(float64)) != 5000 {
		t.Fatalf("BeforeSave readonly field missing: %v", out)
	}

	// Create second customer for search/filter/sort testing.
	c2 := h.call("POST", "/api/customers", `{
		"name": "Alpha Logistics",
		"email": "info@alpha.se",
		"country": "SE",
		"creditLimit": 10000,
		"active": false,
		"accountMgr": 3,
		"notes": "Sweden warehouse"
	}`, "Idempotency-Key", "cust-create-2")
	c2.expect(t, 201, "")

	// GET list returns Row DTO: omits detail ("notes") AND hidden ("internalKey")!
	list := h.call("GET", "/api/customers?sort=name&dir=asc", "")
	list.expect(t, 200, "")
	items := list.json["items"].([]any)
	if len(items) != 2 {
		t.Fatalf("expected 2 customers, got %d", len(items))
	}
	firstRow := items[0].(map[string]any)["fields"].(map[string]any)
	if firstRow["name"] != "Alpha Logistics" {
		t.Fatalf("expected Alpha Logistics first, got %v", firstRow["name"])
	}
	if _, hasDetail := firstRow["notes"]; hasDetail {
		t.Fatal("Row DTO must omit detail field 'notes'")
	}
	if _, hasHidden := firstRow["internalKey"]; hasHidden {
		t.Fatal("Row DTO must omit hidden field 'internalKey'")
	}

	// Filter by country + search q.
	filtered := h.call("GET", "/api/customers?country=NO&q=nordlys&active=true", "")
	filtered.expect(t, 200, "")
	if int(filtered.json["total"].(float64)) != 1 {
		t.Fatalf("expected 1 filtered match, got %s", filtered.body)
	}

	// GET detail returns Detail DTO: includes "notes", omits "internalKey".
	detail := h.call("GET", fmt.Sprintf("/api/customers/%d", c1ID), "")
	detail.expect(t, 200, "")
	dFields := detail.json["fields"].(map[string]any)
	if dFields["notes"] != "Key strategic customer" {
		t.Fatalf("Detail DTO missing 'notes': %v", dFields)
	}
	if _, hasHidden := dFields["internalKey"]; hasHidden {
		t.Fatal("Detail DTO leaked hidden field 'internalKey'")
	}

	// PUT without version -> 422.
	h.call("PUT", fmt.Sprintf("/api/customers/%d", c1ID), `{"name":"Nordlys ASA"}`, "Idempotency-Key", "cust-put-nover").expect(t, 422, "validation")

	// PUT with wrong version -> 409 conflict with Current record!
	conflict := h.call("PUT", fmt.Sprintf("/api/customers/%d", c1ID), `{"version":99,"name":"Nordlys ASA"}`, "Idempotency-Key", "cust-put-stale")
	conflict.expect(t, 409, "conflict")
	curObj, ok := conflict.json["current"].(map[string]any)
	if !ok || curObj["fields"].(map[string]any)["name"] != "Nordlys AS" {
		t.Fatalf("409 conflict missing Current record: %s", conflict.body)
	}

	// Valid PUT increments version, preserves readonly & hidden, writes field-by-field audit diff.
	updated := h.call("PUT", fmt.Sprintf("/api/customers/%d", c1ID), `{
		"version": 1,
		"name": "Nordlys ASA",
		"email": "post@nordlys.no",
		"country": "NO",
		"creditLimit": 300000,
		"active": true,
		"accountMgr": 2,
		"notes": "Upgraded tier"
	}`, "Idempotency-Key", "cust-put-ok")
	updated.expect(t, 200, "")
	if int64(updated.json["meta"].(map[string]any)["version"].(float64)) != 2 {
		t.Fatalf("expected version 2, got %s", updated.body)
	}
	if out := updated.json["fields"].(map[string]any)["outstanding"].(map[string]any); int64(out["amount"].(float64)) != 5000 {
		t.Fatalf("readonly field was not preserved on PUT: %v", out)
	}

	// Verify hidden field stayed intact in SQLite and was NOT logged in audit history.
	var dbSecret string
	if err := h.app.DB().QueryRow(`SELECT internal_key FROM customers WHERE id=?`, c1ID).Scan(&dbSecret); err != nil || dbSecret != "top-secret-hash" {
		t.Fatalf("hidden field corrupted in DB: %q, %v", dbSecret, err)
	}
	hist, err := ReadHistory(h.app.DB(), 0, "customer", c1ID, 10)
	if err != nil || len(hist) != 2 {
		t.Fatalf("expected 2 history entries (create + update), got %+v, err=%v", hist, err)
	}
	if hist[0].Action != "customer.update" || len(hist[0].Changes) < 3 {
		t.Fatalf("expected field-by-field update changes, got %+v", hist[0])
	}
	for _, ch := range hist[0].Changes {
		if ch.Field == "internalKey" {
			t.Fatal("hidden field must never appear in audit changes")
		}
	}

	// Archive and restore flow.
	arch := h.call("POST", fmt.Sprintf("/api/customers/%d/archive", c1ID), `{}`, "Idempotency-Key", "cust-arch-1")
	arch.expect(t, 200, "")
	if arch.json["meta"].(map[string]any)["archivedAt"] == nil {
		t.Fatalf("expected archivedAt in meta: %s", arch.body)
	}
	// Double archive -> 409.
	h.call("POST", fmt.Sprintf("/api/customers/%d/archive", c1ID), `{}`, "Idempotency-Key", "cust-arch-2").expect(t, 409, "alreadyArchived")

	// Default list excludes archived; ?archived=true includes it.
	noArch := h.call("GET", "/api/customers", "")
	noArch.expect(t, 200, "")
	if int(noArch.json["total"].(float64)) != 1 {
		t.Fatalf("expected 1 active customer, got %s", noArch.body)
	}
	withArch := h.call("GET", "/api/customers?archived=true", "")
	withArch.expect(t, 200, "")
	if int(withArch.json["total"].(float64)) != 2 {
		t.Fatalf("expected 2 customers with archived=true, got %s", withArch.body)
	}

	// Restore returns customer to active list.
	rest := h.call("POST", fmt.Sprintf("/api/customers/%d/restore", c1ID), `{}`, "Idempotency-Key", "cust-rest-1")
	rest.expect(t, 200, "")
	h.call("POST", fmt.Sprintf("/api/customers/%d/restore", c1ID), `{}`, "Idempotency-Key", "cust-rest-2").expect(t, 409, "notArchived")
	afterRest := h.call("GET", "/api/customers", "")
	afterRest.expect(t, 200, "")
	if int(afterRest.json["total"].(float64)) != 2 {
		t.Fatalf("expected 2 customers after restore, got %s", afterRest.body)
	}
	if afterCount != 3 {
		t.Fatalf("AfterSave hook count = %d, want 3", afterCount)
	}
}

func TestResourceTenantIsolation(t *testing.T) {
	h := newTenantHarness(t)
	app := h.other.(*App[*person])
	if _, err := app.DB().Exec(customersTableSQL); err != nil {
		t.Fatal(err)
	}
	spec, err := NewResource[customerRecord]("customers", "/api/customers", TraitTenant, TraitVersioned, TraitTimestamps, TraitArchivable)
	if err != nil {
		t.Fatal(err)
	}
	if err := MountResource(app, spec, ResourceOptions[*person, customerRecord]{
		ReadPermission:  "thing.read",
		WritePermission: "thing.write",
	}); err != nil {
		t.Fatal(err)
	}

	// Tenant 1 creates a customer.
	h.signIn("kari@example.com")
	c1 := h.call("POST", "/api/customers", `{"name":"Tenant 1 Client","country":"NO"}`, "Idempotency-Key", "tc-1")
	c1.expect(t, 201, "")
	c1ID := int64(c1.json["meta"].(map[string]any)["id"].(float64))

	// Tenant 2 cannot see, update, or archive Tenant 1's customer.
	h.signIn("vera@example.com")
	list2 := h.call("GET", "/api/customers", "")
	list2.expect(t, 200, "")
	if int(list2.json["total"].(float64)) != 0 {
		t.Fatalf("tenant 2 saw tenant 1 customer: %s", list2.body)
	}
	h.call("GET", fmt.Sprintf("/api/customers/%d", c1ID), "").expect(t, 404, "notFound")
	h.call("PUT", fmt.Sprintf("/api/customers/%d", c1ID), `{"version":1,"name":"Stolen"}`, "Idempotency-Key", "tc-steal").expect(t, 404, "notFound")
	h.call("POST", fmt.Sprintf("/api/customers/%d/archive", c1ID), `{}`, "Idempotency-Key", "tc-arch").expect(t, 404, "notFound")
}

func TestResourceMassAssignmentProtection(t *testing.T) {
	// Default (AllowInputOwner=false, AllowInputStatus=false): ownerId and status rejected with 422.
	h := newHarness(t)
	if _, err := h.app.DB().Exec(customersTableSQL); err != nil {
		t.Fatal(err)
	}
	spec, err := NewResource[customerRecord](
		"customers",
		"/api/customers",
		TraitVersioned, TraitTimestamps, TraitOwned, TraitStatus,
	)
	if err != nil {
		t.Fatal(err)
	}
	if err := MountResource(h.app, spec, ResourceOptions[*user, customerRecord]{
		ReadPermission:  "order.read",
		WritePermission: "order.write",
		DefaultStatus:   "active",
	}); err != nil {
		t.Fatal(err)
	}

	h.signIn("ada@example.com")

	// POST attempting to set ownerId and status is rejected by default.
	badPost := h.call("POST", "/api/customers", `{"name":"Nordlys AS","ownerId":999,"status":"closed"}`, "Idempotency-Key", "ma-post-1")
	badPost.expect(t, 422, "validation")
	badFields := badPost.json["fields"].(map[string]any)
	if badFields["ownerId"] == nil || badFields["status"] == nil {
		t.Fatalf("expected 422 errors on ownerId and status, got %v", badFields)
	}

	// Valid POST uses signed-in owner and DefaultStatus.
	created := h.call("POST", "/api/customers", `{"name":"Nordlys AS"}`, "Idempotency-Key", "ma-post-2")
	created.expect(t, 201, "")
	meta := created.json["meta"].(map[string]any)
	cid := int64(meta["id"].(float64))
	origOwner := int64(meta["ownerId"].(float64))
	if origOwner == 0 || meta["status"] != "active" {
		t.Fatalf("unexpected default meta: %v", meta)
	}

	// PUT attempting to hijack ownerId or status is rejected with 422.
	badPut := h.call("PUT", fmt.Sprintf("/api/customers/%d", cid), `{"version":1,"name":"Nordlys ASA","ownerId":999,"status":"closed"}`, "Idempotency-Key", "ma-put-1")
	badPut.expect(t, 422, "validation")
	putFields := badPut.json["fields"].(map[string]any)
	if putFields["ownerId"] == nil || putFields["status"] == nil {
		t.Fatalf("expected 422 errors on PUT ownerId and status, got %v", putFields)
	}

	// Verify DB row was not mutated.
	var dbOwner int64
	var dbStatus string
	if err := h.app.DB().QueryRow(`SELECT owner_id, status FROM customers WHERE id = ?`, cid).Scan(&dbOwner, &dbStatus); err != nil {
		t.Fatal(err)
	}
	if dbOwner != origOwner || dbStatus != "active" {
		t.Fatalf("DB mutated despite rejection: owner=%d status=%q", dbOwner, dbStatus)
	}

	// Opt-in (AllowInputOwner=true, AllowInputStatus=true): client input is accepted.
	h2 := newHarness(t)
	if _, err := h2.app.DB().Exec(customersTableSQL); err != nil {
		t.Fatal(err)
	}
	if err := MountResource(h2.app, spec, ResourceOptions[*user, customerRecord]{
		ReadPermission:   "order.read",
		WritePermission:  "order.write",
		DefaultStatus:    "active",
		AllowInputOwner:  true,
		AllowInputStatus: true,
	}); err != nil {
		t.Fatal(err)
	}
	h2.signIn("ada@example.com")
	optPost := h2.call("POST", "/api/customers", `{"name":"OptIn AS","ownerId":42,"status":"vip"}`, "Idempotency-Key", "ma-opt-1")
	optPost.expect(t, 201, "")
	optMeta := optPost.json["meta"].(map[string]any)
	if int64(optMeta["ownerId"].(float64)) != 42 || optMeta["status"] != "vip" {
		t.Fatalf("opt-in POST did not apply ownerId/status: %v", optMeta)
	}
	optID := int64(optMeta["id"].(float64))
	optPut := h2.call("PUT", fmt.Sprintf("/api/customers/%d", optID), `{"version":1,"name":"OptIn ASA","ownerId":77,"status":"paused"}`, "Idempotency-Key", "ma-opt-2")
	optPut.expect(t, 200, "")
	optPutMeta := optPut.json["meta"].(map[string]any)
	if int64(optPutMeta["ownerId"].(float64)) != 77 || optPutMeta["status"] != "paused" {
		t.Fatalf("opt-in PUT did not apply ownerId/status: %v", optPutMeta)
	}
}

func TestResourceWhitespaceOnlyValidation(t *testing.T) {
	type optRec struct {
		Name    string  `klar:"name,required,max=20"`
		Email   string  `klar:"email,email"`
		Country string  `klar:"country,enum=NO|SE"`
		Notes   string  `klar:"notes,max=10"`
		OptMail *string `klar:"optMail,email"`
		OptCode *string `klar:"optCode,enum=A|B"`
		OptNote *string `klar:"optNote,max=5"`
	}
	h := newHarness(t)
	if _, err := h.app.DB().Exec(`
		CREATE TABLE opt_recs(
			id INTEGER PRIMARY KEY,
			name TEXT NOT NULL,
			email TEXT NOT NULL DEFAULT '',
			country TEXT NOT NULL DEFAULT '',
			notes TEXT NOT NULL DEFAULT '',
			opt_mail TEXT,
			opt_code TEXT,
			opt_note TEXT
		)`); err != nil {
		t.Fatal(err)
	}
	spec, err := NewResource[optRec]("opt_recs", "/api/opt-recs")
	if err != nil {
		t.Fatal(err)
	}
	if err := MountResource(h.app, spec, ResourceOptions[*user, optRec]{
		ReadPermission:  "order.read",
		WritePermission: "order.write",
	}); err != nil {
		t.Fatal(err)
	}

	h.signIn("ada@example.com")

	// Whitespace-only values must NOT bypass max, email, or enum (both string and *string).
	body := fmt.Sprintf(`{
		"name": "Valid",
		"email": "   ",
		"country": "  ",
		"notes": %q,
		"optMail": "   ",
		"optCode": " ",
		"optNote": "      "
	}`, strings.Repeat(" ", 11))
	res := h.call("POST", "/api/opt-recs", body, "Idempotency-Key", "ws-1")
	res.expect(t, 422, "validation")
	fields := res.json["fields"].(map[string]any)
	for _, k := range []string{"email", "country", "notes", "optMail", "optCode", "optNote"} {
		if fields[k] == nil {
			t.Errorf("expected 422 validation error for whitespace-only field %q, got %v", k, fields)
		}
	}

	// Truly empty optional strings and nil pointers remain valid.
	ok := h.call("POST", "/api/opt-recs", `{"name":"Valid","email":"","country":"","notes":""}`, "Idempotency-Key", "ws-2")
	ok.expect(t, 201, "")
}
