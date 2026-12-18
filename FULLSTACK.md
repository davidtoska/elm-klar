# Building a fullstack SaaS product with Klar

Klar is a complete, autonomous fullstack toolkit designed for AI builders shipping robust,
data-dense SaaS applications: **Elm UI** (`src/Klar/`), **Go + SQLite application backend**
(`klar-go/`), and **multi-tenant SaaS hosting platform** (`klar-go/platform/`).
Zero code generators, zero external infrastructure, one way to do each thing.

Read [AI.md](AI.md) for UI component conventions; read this guide for end-to-end SaaS wiring.

## The four layers

| Layer | Package | Owns |
| --- | --- | --- |
| 1. UI Core | `Klar.*` (160 Elm modules) | Tables, forms, data grids, charts, time grids, overlays, a11y, themes, `en`/`nb` locales |
| 2. Shared Contract | [Klar.Api](ai/modules/Klar.Api.md), [Klar.Entity](ai/modules/Klar.Entity.md) | `Problem` → `Remote`, 422 → `Form.Submission`, 409 → `ConflictResolver`, idempotency keys, paged lists, `{ meta, fields }` envelopes, Go↔Elm contract parity |
| 3. Backend Services | [klar-go](klar-go/doc.go) | SQLite WAL + migrations, sessions, permissions, idempotent transactions, audit trail, optimistic locking, preferences, saved views, notifications, changes feed, clock, counters, durable jobs, outbox, FTS5 search, safe CSV import/export, history, comments, attachments, tags, state machines, deterministic demo data, `Resource[T]` CRUD |
| 4. SaaS Platform | [klar-go/platform](klar-go/platform/doc.go) | Modular monolith (`platform.Open` + `MountKlarApp` + `Config.Files`), unified identity, tenant lifecycle, physical DB-per-tenant (`VACUUM INTO` backup/restore/export), plans & feature flags, 3-level access control (`own`/`team`/`department`/`all`), staff admin API (mandatory TOTP 2FA + dual approval), tenant admin API & My Account |

See [apps/saas](apps/saas/README.md) for a complete runnable reference application wiring all four layers (Workspace + Tenant Admin + My Account + Platform Owner Console) live in Go + SQLite + Elm.

---

## 1. Define an entity once in Go and once in Elm (no generator)

### Go (`klar-go`: struct tags + traits + startup schema check)

```go
type Customer struct {
    Name        string     `klar:"name,required,max=120,sort,search" json:"name"`
    Notes       string     `klar:"notes,detail" json:"notes"`
    CreditLimit klar.Money `klar:"creditLimit,readonly,sort" json:"creditLimit"`
    Active      bool       `klar:"active,filter" json:"active"`
    Status      string     `klar:"status,filter,enum=draft|active|closed" json:"status"`
}
```
Notice the dual `klar` + `json` struct tags: `klar` drives validation, queries and contracts, while `json` ensures direct JSON marshaling matches camelCase wire names.

```go
spec, err := klar.NewResource[Customer](
    "customers", "/api/customers",
    klar.TraitVersioned, klar.TraitTimestamps, klar.TraitTenant, klar.TraitArchivable,
)
// MountResource checks pragma_table_info at startup (fails fast on missing columns)
// and mounts GET list (Row DTO), GET /{id} (Detail DTO), POST (Input DTO),
// PUT /{id} (409 conflict + field-diff audit), POST /{id}/archive & /restore.
err = klar.MountResource(app, spec, klar.ResourceOptions[*User, Customer]{
    ReadPermission:  "customer.read",
    WritePermission: "customer.write",
    DefaultSort:     "name",
    ExposeContract:  true, // GET /api/customers/_contract for Go↔Elm contract tests
})
```

**Struct tags & SQLite schema rules (`klar.NewResource`):**
- Tag grammar: `` `klar:"<jsonName>,required,min=N,max=N,email,sort,search,filter,readonly,detail,hidden,enum=a|b,col=<sql_col>"` `` (use `` `klar:"-"` `` to skip a field). Default SQL column is `snake_case` of the Go field name.
- `klar.Money` fields map to **two** SQLite columns: `<col>_amount INTEGER` (minor units) and `<col>_currency TEXT` (e.g. `CreditLimit klar.Money` → `credit_limit_amount`, `credit_limit_currency`).
- Trait SQLite columns verified at startup: `TraitIdentity` (`id`), `TraitVersioned` (`version`), `TraitTenant` (`tenant_id`), `TraitOwned` (`owner_id`), `TraitOrdered` (`position` → `meta.position`), `TraitStatus` (`status` → `meta.status` — do not also declare a `Status` field on `T` when `TraitStatus` is enabled), `TraitTimestamps` (`created_at`, `created_by`, `updated_at`, `updated_by`), `TraitArchivable` (`archived_at`, `archived_by`).

### Elm (`Klar.Entity` + `Klar.Api`: single field descriptor → decoder, encoder, columns, contract)

```elm
import Json.Decode as Decode
import Klar.Api as Api
import Klar.Entity as Entity exposing (Entity, Field)
import Klar.Money as Money

type alias CustomerFields =
    { name : String
    , notes : Maybe String
    , creditLimit : Money.Money
    , active : Bool
    , status : String
    }

nameField : Field CustomerFields String
nameField =
    Entity.text "name" .name
        |> Entity.label { en = "Name", nb = "Navn" }
        |> Entity.required
        |> Entity.maxLength 120
        |> Entity.sortable
        |> Entity.searchable

creditLimitField : Field CustomerFields Money.Money
creditLimitField =
    Entity.money "creditLimit" .creditLimit
        |> Entity.label { en = "Credit limit", nb = "Kredittgrense" }
        |> Entity.readOnly
        |> Entity.sortable

customerDecoder : Decode.Decoder (Entity CustomerFields)
customerDecoder =
    Decode.succeed CustomerFields
        |> Entity.decode nameField
        |> Entity.decode notesField
        |> Entity.decode creditLimitField
        |> Entity.decode activeField
        |> Entity.decode statusField
        |> Entity.decoder
```

- **Field descriptors**: `Entity.text`, `Entity.optionalText`, `Entity.int`, `Entity.optionalInt`, `Entity.float`, `Entity.optionalFloat`, `Entity.bool`, `Entity.optionalBool`, `Entity.money`, `Entity.optionalMoney`, `Entity.date`, `Entity.optionalDate`, `Entity.choice`, `Entity.optionalChoice`, `Entity.ref`, `Entity.optionalRef`, `Entity.email` (with `Entity.required`, `Entity.minLength`/`maxLength`, `Entity.minValue`/`maxValue`, `Entity.oneOf`, `Entity.sortable`, `Entity.searchable`, `Entity.filterable`, `Entity.detailOnly`, `Entity.readOnly`, `Entity.label`).
- **Shared list + detail decoders**: when one Elm decoder decodes both list (`Row`, omits `detail` fields) and detail (`Detail`, includes them), declare `detailOnly` text fields with `Entity.optionalText` (and nullable columns with `optionalInt`/`optionalDate`/`optionalMoney`/`optionalRef`).
- **Write payload**: `Entity.encodeVersionedInput (Entity.version customer) [ Entity.encodeField nameField, ... ] draft` omits `readOnly` fields automatically and attaches `"version"` for optimistic concurrency.
- **Table columns**: `[ Entity.column locale nameField, Entity.columnWith locale creditLimitField [ Table.pinned ] ]` derives localized headers, formatting and `Table.unsortable` automatically.
- **Drift check (no generator)**: compare `spec.Contract()` (Go: `{ table, path, traits, fields: [{ name, jsonName, type, min, max, ... }] }`) against `Entity.encodeContract "customers" [ Entity.contract nameField, ... ]` (Elm: `{ name, fields: [{ name, type, minLength, maxLength, ... }] }`, matching Go `jsonName` ↔ Elm `name` and `min`/`max` ↔ `minLength`/`maxLength`) in CI, as [scripts/fullstack-contract.test.mjs](scripts/fullstack-contract.test.mjs) demonstrates.

---

## 2. Wire requests, forms (422), conflicts (409) and lists in Elm (`Klar.Api`)

```elm
-- Build client from Klar.Settings (sets Accept-Language automatically).
-- Standalone default basePath is "/api"; under klar-go/platform use Api.withBasePath "/apps/<name>/api".
-- Add Api.withCredentials True when calling a separate API origin with cookies.
client =
    Api.defaultClient
        |> Api.withBasePath "/apps/orders/api"
        |> Api.withSettings model.settings

-- Paged list for Klar.ServerList (Api.withQuery appends & or ? safely)
Api.get client (Api.serverListUrl "/customers" req) (Api.pageDecoder rowDecoder) (GotCustomers req)
-- On answer:
ServerList.got req (Result.map Api.toServerListAnswer result)

-- Idempotent write (keep Api.Idempotency seeded from flags via crypto.randomUUID(); reuse Key on retry!)
let ( key, idemp ) = Api.nextKey model.idempotency
in Api.put client key ("/customers/" ++ String.fromInt id) body customerDecoder (SavedCustomer ticket)
-- Use Api.postNoContent / Api.putNoContent / Api.patchNoContent / Api.deleteNoContent for 200/204 empty replies,
-- and Api.uploadTracked with Klar.FileDrop for multipart file uploads.
-- Use Api.itemsDecoder, Api.notificationsDecoder, and Api.changeEventDecoder for standard feed envelopes.

-- Settle into Klar.Form / Klar.Form.Submission and Klar.ConflictResolver:
SavedCustomer ticket (Err problem) ->
    case Api.conflictCurrent customerDecoder problem of
        Just latest ->
            -- Open Klar.ConflictResolver with (base = model.loaded, yours = draft, theirs = latest)
            openConflict latest model

        Nothing ->
            -- Also check Api.isUnauthorized / Api.isForbidden / Api.isNotFound / Api.isConflict /
            -- Api.isValidation / Api.hasCode / Api.errorMessage for non-form failures.
            Form.finish ticket (Err (Api.toSubmissionError problem)) model.form
```

**Forms, auth inputs, and strict CSP boot:**
- Define `Klar.Form` specs as module-level constants (`Spec.label (\loc -> Locale.pick loc { ... })`), draw `[ Form.summary bound, Submission.view ... ]` on declared forms, and hydrate edit forms with `Form.set field val |> Form.markClean`.
- Use `Klar.PasswordInput` for login/staff secrets and `Klar.PinInput` for 6-digit TOTP challenges; keep `Api.initIdempotency flags.seed` initialized from an external `boot.js` script (`crypto.randomUUID()`) with no inline `<script>` so `script-src 'self'` CSP works cleanly.

---

## 3. Enable opt-in SaaS services in `klar-go` (one line each)

Every service creates its own `klar_*` tables idempotently, respects `Ctx.Tenant()`, writes audit rows, and needs zero external infrastructure:

| Service | Enable / Call | What it provides |
| --- | --- | --- |
| Optimistic locking (409) | `c.CheckVersion`, `c.Conflict`, `klar.UpdateVersioned` | Standardized 409 `Problem` with `Current` for `Klar.ConflictResolver` |
| Preferences | `app.EnablePreferences()` | `GET/PUT /api/preferences` (locale, theme, density, extra JSON) |
| Saved views | `app.EnableSavedViews("view.share")` | CRUD `/api/saved-views` with sharing & 409 versioning |
| Notifications | `app.EnableNotifications()` + `c.Notify(...)` | `GET /api/notifications`, read, read-all, dismiss |
| Live changes feed | `app.EnableChangesGuarded(permFn)` (`app.EnableChanges()`) | Cursor-paged `GET /api/changes?since=...` with per-entity authorization (max 50 entity filters) |
| Virtual clock | `clock := klar.NewClock(start)` | Thread-safe `Now`/`Advance`/`Set`, pluggable into `Config.Now` |
| Atomic counters | `c.NextNumber("INV-2026", 4)` | Tenant-scoped gap-free series (`INV-2026-0001`) |
| Durable jobs | `jobs, _ := app.EnableJobs()` + `jobs.EnableJobsAdmin("ops.jobs")` | Transactional `Enqueue`, leases, exponential backoff, dead-letter, `DedupKey`, worker |
| Autonomous outbox | `outbox, _ := app.EnableOutbox("ops.outbox")` | Transactional `QueueEmail` / `QueueWebhook`; stored safely until optional `SetSender` is attached |
| Full-text search | `fts, _ := klar.NewFTSIndex("customers_fts", "name", "email")` | SQLite FTS5 with safe query sanitization, plugs into `klar.List` |
| Safe CSV | `klar.ExportListCSV(...)` & `klar.ParseCSVImport(...)` | Formula-injection-safe export (`klar.File`) + 2-phase validated import preview |
| Record history | `app.EnableHistory(permFn)` | `GET /api/history/{entity}/{id}` structured field diffs from `klar_audit` |
| Threaded comments | `app.EnableComments(read, write, moderate)` | CRUD `/api/comments/{entity}/{id}` with soft-delete moderation |
| Attachments | `app.EnableAttachments(cfg)` | SHA-256 content-addressed disk store, MIME allowlist, zero path traversal |
| Tags | `app.EnableTags(read, write)` | Tenant-scoped `/api/tags` & `/api/tags/{entity}/{id}` |
| State machines | `sm, _ := klar.NewStateMachine(name, transitions)` + `klar.Apply(...)` | Enforces legal transitions, per-transition permission, and status-diff audit |
| Demo data | `d := klar.NewDemo(seed)` | Deterministic Norwegian & English names, companies, addresses, money, timestamps |

---

## 4. Multi-tenant SaaS hosting (`klar-go/platform`)

Run multiple Klar apps in one modular monolith with unified sign-in and physical SQLite database isolation per `(app, tenant)`. Use `p.MountKlarApp` to mount a full `klar.App[*platform.Account]` directly onto `TenantDBPool`'s single per-tenant `*sql.DB` handle — giving you `klar.MountResource`, `Outbox`, `Jobs`, `SavedViews`, `Notifications`, `Changes`, `History`, `Comments`, `Attachments`, and `Tags` with zero custom auth or DB bridges:

```go
p, err := platform.Open(platform.Config{DataDir: "data"})
if err != nil {
    log.Fatal(err)
}
defer p.Close()

err = p.MountKlarApp(platform.KlarAppSpec{
    Name:        "invoices",
    Permissions: []string{"invoice.read", "invoice.write"},
    Migrations:  invoiceMigrations,
    Register: func(app *klar.App[*platform.Account]) error {
        outbox, err := app.EnableOutbox("invoice.write")
        if err != nil {
            return err
        }
        spec, err := klar.NewResource[Invoice](
            "invoices", "/api/invoices",
            klar.TraitVersioned, klar.TraitTimestamps, klar.TraitOwned, klar.TraitStatus,
        )
        if err != nil {
            return err
        }
        return klar.MountResource(app, spec, klar.ResourceOptions[*platform.Account, Invoice]{
            ReadPermission:  "invoice.read",
            WritePermission: "invoice.write",
            DefaultSort:     "id",
            DefaultStatus:   "draft",
            ExposeContract:  true,
            // Enforce Level-3 scopes (own/team/department/all) on BOTH list and GET/PUT/archive/restore:
            ScopeList:   platform.ResourceScopeList("invoice.read", "owner_id", "", ""),
            ScopeRecord: platform.ResourceScopeRecord[Invoice]("invoice.read", "invoice.write"),
            AfterSave: func(c *klar.Ctx[*platform.Account], isCreate bool, ent klar.Entity[Invoice]) error {
                if isCreate {
                    _, err := outbox.QueueEmail(c.DB, 0, "billing@example.test", "New invoice", ent.Fields.Customer)
                    return err
                }
                return nil
            },
        })
    },
})
```

For custom non-`Resource` routes, use `platform.ApplyScopeFilter(&list, c.User.Access, "invoice.read", "o.owner_id", "o.team", "o.department")` inside `klar.Handler[*platform.Account]`, or `p.Mount(platform.AppSpec{...})` + `platform.ScopeFilter` for raw `http.Handler`s.

### Programmatic bootstrap & session contract

- **Bootstrap sequence** (tests / initial seed): `p.UpsertPlan(Plan{Key, Name, Apps, Limits, PriceMinor, Currency})` → `p.CreateTenant(slug, name, TenantActive, planKey)` → `p.EnableTenantApp(tenantID, appName, true)` → `p.CreateUser(email, name, password)` → `p.AddMembership(tenantID, userID, department, team)` → `p.CreateRole(tenantID, appName, roleName, perms, scopes, isAdmin)` → `p.AssignRole(tenantID, userID, roleID)`.
- **Unified identity**: `POST /api/session` (`{ "email", "password", "tenantId" }`), `GET /api/session`, `DELETE /api/session`, `POST /api/session/totp` (`{ "code" }`), `POST /api/session/tenant` (`{ "tenantId" }`), plus user 2FA enrollment at `POST /account-api/me/totp/setup` → `POST /account-api/me/totp/confirm`.
- **Platform Owner & Staff Admin (`/platform-api/...`)**: isolated `klar_staff_session` cookie (2h TTL), mandatory replay-proof + rate-limited RFC 6238 TOTP 2FA (5 failures / 5 min; `/platform-api/session` redacts sensitive permissions/scope before 2FA with `staffRedactedBefore2FA`, and enrollment uses `/platform-api/totp/setup` + `/platform-api/totp/confirm`), built-in & custom staff roles with tenant/app scoping and permanent permission ceiling (no self-modification or self-granting), time-limited grants (max 24h), mandatory written reasons, **two-person approval** for `tenant.delete` (requires tenant in `closed` state first) and `database.restore` (self-approval refused, 24h expiry, status transitions `pending` → `executed` on success, restore rejects triggers and busy DBs with `409 databaseBusy`), consent-enforced support access (`GET /platform-api/support/tenants/{tenant}`), last-owner lockout guard, append-only SQLite trigger-protected audit log (`tenant.create`, `tenant.transition`, `tenant.delete`, `flag.upsert`, `support.inspect`, `database.restore`).
- **Tenant Admin & My Account (`/account-api/...`)**: strictly tenant-isolated (cross-tenant IDs return 404, strict slug `^[a-z0-9][a-z0-9-]{0,62}$`), users, invitations (existing users require authenticated confirmation + `maxUsers` plan check inside transaction; invitation department/team stay server-bound), custom roles & role assignments bounded by mounted app, plan & caller permissions (no self-approval of access requests, sole `*` wildcard admin cannot be deactivated or stripped), groups, app access, security policy (require 2FA, session TTL `0|5..43200`, min password length `0|8..128`, single-tenant-only admin 2FA reset), org settings, scoped non-empty tenant & personal API keys (fail closed), tenant audit + formula-safe CSV export, support consent approve/deny/revoke, data export (`VACUUM INTO` snapshots), access overview & periodic access reviews, and `/account-api/me/...` self-service.

---

## Production deployment checklist

1. **TLS & cookies**: behind a TLS-terminating reverse proxy, run with `--cookie-secure` (or `KLAR_COOKIE_SECURE=true`) so session cookies carry `Secure` and responses emit `Strict-Transport-Security`. Never pass `--demo` in production.
2. **CSP & static assets**: serve `index.html` with external `main.js` and `boot.js` (`script-src 'self'`, `object-src 'none'`, `frame-ancestors 'none'`). Pass a per-session random seed (`crypto.randomUUID()`) from `boot.js` to `Api.initIdempotency`.
3. **Probes & isolation**: wire container orchestration liveness to `/healthz` and database-backed readiness to `/readyz`; grant the process exclusive read/write access to `KLAR_DATA` so SQLite WAL/SHM files and `VACUUM INTO` backups remain consistent.
4. **Concurrency & backups**: keep `TenantDBPool` sized appropriately (active transactions reject `DeleteTenantDB` / restore cleanly with 409) and verify periodic `VACUUM INTO` exports on the Platform Databases tab or via CLI backups.

---

## Non-negotiable SaaS invariants

1. **Never hardcode an `Idempotency-Key`.** Generate with `Api.nextKey` (seeded via `crypto.randomUUID()`), reuse the same `Key` on retry, and never reuse a key for a different write.
2. **Never send external emails or webhooks inside a SQLite transaction.** Enqueue in `Outbox` (`c.DB`) so rollbacks leave nothing behind and deliveries are retried durably.
3. **Never expose `Ctx.SessionToken()` to browser pages.** Browser clients use `HttpOnly; SameSite=Strict` cookies exclusively.
4. **Always enforce `ScopeFilter` / `tenant_id` on single-record lookups as well as lists** (in standalone mode check `AND tenant_id = ?`; in platform mode `rc.DB` physically isolates tenants, and `ScopeFilter` enforces `own`/`team`/`department`/`all` on GET/PUT/transition/archive/history/comments/CSV).
5. **Never trust client-supplied ownership or workflow status on generic CRUD.** `MountResource` ignores `ownerId` and `status` in POST/PUT input by default (`AllowInputOwner` / `AllowInputStatus` are `false`); change status through `StateMachine` / `Apply` and derive ownership from `c.User` unless explicitly opted in.
6. **Always verify schema at startup** (`MountResource` / `VerifySchema`) and run `npm run test:fullstack` + `npm run test:klar-go` before shipping.
