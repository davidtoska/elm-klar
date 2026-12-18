// Package platform is the Multi-Tenant SaaS Platform layer for Klar applications: a modular
// monolith runtime providing unified identity, tenant lifecycle management, physical database
// per tenant, 3-level access control, plans and deterministic feature flags, a separate
// platform-owner staff admin API, and a tenant-scoped admin & self-service account API.
//
// Each mounted application retains its own schema migrations and can still run standalone,
// while in platform mode it receives a verified [RequestContext] containing the signed-in user,
// active tenant, dedicated tenant SQLite handle, and resolved 3-level [Access].
//
//	p, err := platform.Open(platform.Config{
//		DataDir: "data",
//	})
//	if err != nil {
//		log.Fatal(err)
//	}
//	defer p.Close()
//
//	err = p.MountKlarApp(platform.KlarAppSpec{
//		Name:        "invoices",
//		Permissions: []string{"invoice.read", "invoice.write"},
//		Migrations:  invoiceMigrations,
//		Register: func(app *klar.App[*platform.Account]) error {
//			spec, err := klar.NewResource[Invoice]("invoices", "/api/invoices", klar.TraitVersioned, klar.TraitOwned)
//			if err != nil {
//				return err
//			}
//			return klar.MountResource(app, spec, klar.ResourceOptions[*platform.Account, Invoice]{
//				ReadPermission:  "invoice.read",
//				WritePermission: "invoice.write",
//				ScopeList:       platform.ResourceScopeList("invoice.read", "owner_id", "", ""),
//				ScopeRecord:     platform.ResourceScopeRecord[Invoice]("invoice.read", "invoice.write"),
//			})
//		},
//	})
//
// For raw http.Handler apps without klar.App, use [Platform.Mount] with [AppSpec].
//
// # Architecture & Storage
//
// The platform stores shared control-plane state in <DataDir>/platform.sqlite (WAL mode,
// foreign keys enforced, 5s busy timeout, immediate write transactions): users, user sessions,
// tenants, memberships, groups, roles, app enablements, invitations, API keys, plans, feature
// flags, staff accounts and sessions, time-limited staff grants, two-person approvals, support
// access consent requests, access reviews, access requests, and an append-only audit log
// (protected by SQLite BEFORE UPDATE and BEFORE DELETE triggers).
//
// Application data is physically isolated per (app, tenant) in
// <DataDir>/tenants/<appName>/tenant_<id>.sqlite via [TenantDBPool]. App names are strictly
// validated against ^[a-z][a-z0-9_-]{0,31}$ and tenant IDs must be positive integers so path
// traversal is impossible. Databases are opened on demand, migrated automatically using the
// app's []klar.Migration, backed up consistently online via SQLite VACUUM INTO ([TenantDBPool.Backup],
// [TenantDBPool.ExportBytes]), restored atomically after magic-header, read-only trusted_schema=0
// PRAGMA integrity_check, trigger rejection, and migration verification ([TenantDBPool.Restore]),
// and deleted cleanly including -wal and -shm files ([TenantDBPool.DeleteTenantDB]).
//
// # Unified Identity & App Mounting
//
// Tenant users authenticate once on the shared origin via POST /api/session, receiving an
// HttpOnly, SameSite=Strict cookie (klar_platform_session). Mounted apps at /apps/<name>/...
// also accept scoped Bearer API keys. On every request to a mounted app the platform enforces:
//   - Same-origin check on state-changing HTTP methods
//   - User session or API key validity and account lock/disable status
//   - Tenant lifecycle state (suspended -> 403, closed/deleted -> 409)
//   - Tenant security policy (required TOTP 2FA and custom session TTL)
//   - Level 1–3 access resolution and dedicated tenant database injection
//
// # Three-Level Access Control
//
// [Platform.ResolveAccess] enforces three server-side levels:
//  1. App access: tenant has the app enabled, tenant's plan allows it, and the user has active
//     membership and at least one role for the app (directly, through a group, or as wildcard admin).
//  2. Action permissions: union of permissions across direct and group roles, bounded by the
//     mounted app's declared permissions (and intersected with API key scopes when applicable).
//  3. Record-level scope per permission: [ScopeOwn] < [ScopeTeam] < [ScopeDepartment] < [ScopeAll]
//     (widest scope wins across roles). [ScopeFilter] and [ApplyScopeFilter] plug directly into
//     [klar.List.Where] and single-record queries so an app cannot omit record isolation.
//
// # Plans & Feature Flags
//
// [Platform.CheckEntitlement] enforces tenant plan limits (such as maxUsers), returning a 403
// Problem with code "planLimitExceeded". [Platform.EvaluateFlag] checks explicit tenant overrides
// first, then a deterministic FNV-1a percentage rollout over (appName:key:tenantID), then defaultOn.
//
// # Platform Owner & Staff Admin API (/platform-api/...)
//
// Staff accounts are completely separate from tenant users and authenticate with a dedicated
// cookie (klar_staff_session, Path=/platform-api, default 2h TTL). TOTP two-factor authentication
// ([GenerateTOTPSecret], [TOTPCode], [VerifyTOTP], [TOTPProvisioningURI]) is mandatory for all
// staff admin endpoints and is replay-proof (rejecting any step <= lastUsedStep).
//
// Safety invariants enforced on the server:
//   - At least one active staff member always holds staff.manage (last-owner lockout guard).
//   - TOTP verification is rate-limited (5 failures per 5 minutes) and audited on every failure.
//   - Staff cannot modify their own account/role or grant themselves temporary permissions, and
//     cannot create or modify roles/grants beyond their own permanent permissions and tenant/app scopes.
//   - Written reason required for dangerous actions (tenant suspend/close/delete, DB restore, staff role changes).
//   - Two-person approval required for tenant.delete and database.restore (24h expiry, self-approval refused).
//   - Time-limited grants expire automatically against Config.Now (capped at 24h).
//   - Support inspection requires active, non-expired tenant-admin consent.
//   - Deactivating a staff member immediately terminates their sessions, grants, and support access.
//
// # Tenant Admin API & My Account (/account-api/...)
//
// Tenant administrators manage only their own tenant; any cross-tenant ID returns 404.
// Every tenant retains at least one active administrator (409 lastAdmin), and admin 2FA reset is
// refused for multi-tenant users (403 multiTenantUser). Custom role permissions, role assignments,
// and API key scopes are bounded by the mounted app's declared permissions, plan allowances, and the
// caller's own permissions to prevent privilege escalation; API keys require non-empty scopes and fail
// closed. End users manage their own profile, password (throttled, ending all other sessions), TOTP 2FA,
// active sessions, personal API keys, effective app roles/scopes, and access requests under /account-api/me/....
package platform
