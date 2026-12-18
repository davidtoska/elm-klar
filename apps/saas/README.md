# Klar SaaS Suite (`apps/saas`)

A complete multi-tenant SaaS reference application demonstrating all four layers of the Klar fullstack toolkit with zero external infrastructure or code generators:

1. **UI Core (`Klar.*`)**: AppShell, Settings (`en`/`nb` + light/dark mode), Tables, Forms, ConflictResolver, AuditLog, PinInput, CopyField, Badges, Modals, and Toasts.
2. **Shared Contract (`Klar.Api` + `Klar.Entity`)**: typed `{ meta, fields }` envelopes, `Api.Idempotency`, 422 field errors into `Klar.Form.Submission`, 409 conflicts into `Klar.ConflictResolver`, and Go↔Elm schema contract verification (`GET /apps/invoices/api/invoices/_contract`).
3. **Backend Services (`klar-go`)**: `NewResource[Invoice]` + `MountResource`, `EnsureCounters` / `NextNumber`, `NewStateMachine` (`draft` → `sent` → `paid` / `void`), transactional `Outbox`, `EnableHistory`, and `EnableComments`.
4. **Multi-Tenant SaaS Platform (`klar-go/platform`)**:
   - Unified identity (`klar_platform_session`) and physical SQLite database isolation per `(app, tenant)` via `MountKlarApp`, `ResourceScopeList`, and `ResourceScopeRecord`, plus embedded SPA serving via `platform.Config.Files`.
   - **Workspace** (`#/invoices`, `#/invoices/:id`): tenant switcher, `ScopeOwn` vs `ScopeAll` isolation, state machine, outbox, and 409 merge.
   - **My Account & Tenant Admin** (`#/me`, `#/account/*`): active sessions, scoped personal API keys, user invitations, custom roles, security policy & plan usage, support access consent, and audit export.
   - **Platform Owner Console** (`#/platform/*`): separate staff session (`klar_staff_session`) with mandatory RFC 6238 TOTP 2FA, tenant lifecycle, two-person approval for destructive actions, per-tenant SQLite database export, plans, feature flags, and immutable audit log.

## Run

```bash
npm --prefix apps/saas start
```

Or verify everything (Elm `--optimize`, Go `-race` tests, and Chromium end-to-end workflows):

```bash
npm --prefix apps/saas run verify
```
