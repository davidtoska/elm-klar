# Console: build plan

Plan task TB15. Directory `apps/console`, port 8808, Go module `klar-console`, cookie
`console_session`, theme `Theme.klar` (INDEX 4.1 assigns one theme per app; indigo is
Tracker's).
Written Mon 14 Dec 2026 and revised the same day after two reviews, against
`elm-klar-auto-b` at `0da9e0c` (14 Dec 01:10). `COMMON.md` (same folder) is the rule
book: this plan refers to it as "COMMON n.n" and states only what is specific to Console
or differs. `KLAR-CAPABILITIES.md` is "the sheet".

How a lane reads this file (it is long): section 2 in full; in section 3 the conventions,
the tables its slice names, the rules its slice names and the seed rules; in section 4
the screens its slice builds; in section 5 the feature its slice names (F1-F6); in
section 6 the rows whose Slice column is its slice, and the paragraphs after the table;
section 7; then its slice in section 10. Sections 1, 8, 9, 11 and 12 are for the planner
and the closing slices.

Shape of the plan: 25 required slices (S1-S22 features, E1 the two report screens that
COMMON 2.3 item 7 requires, S23-S24 closing) that give a whole product, and six optional
slices (E2-E7) that are built only when the clock allows (rule at the top of section
10). The slices are planned at 1 300-2 200 lines, which is above what one lane-run
reliably lands, so six completion runs are budgeted: **31 lane-runs** for the required
plan, against the 35 that INDEX 5.3 gives Console. Everything marked E2-E7 in sections
3-9 belongs to an optional slice and must not be started by a required slice. "Core" in
this plan means S1-S22.

## 0. State today

- `apps/console` does not exist in `elm-klar-auto-b` at `0da9e0c` (checked with `ls`).
  No SPEC.md, no code, no entry in `apps/apps.json`, and run B3's lane list (LOG-B.md)
  has no Console lane. Go lines 0, Elm lines 0, screens 0, tests 0.
- `apps/testkit` does not exist either. Until the orchestrator writes it (COMMON 4.1),
  Console keeps the helper functions at the top of its own `scripts/server.mjs`.
- The only earlier text is the three-line TB15 entry in `PLAN.md`. All of it is kept
  (tenants, users and invitations, roles and permissions, flags with RuleBuilder, plans
  and billing with Money, usage charts, API keys, webhooks with delivery log, audit log,
  settings). Added here: two sign-in scopes (staff and tenant members), impersonation,
  custom roles that the server enforces, a small real API under `/v1` that the keys
  authenticate, a request log, the invitation accept page, a member home, sticky
  percentage rollout, dunning with recovery, proration with scheduled downgrades and a
  credit balance, the simulated delivery worker.
- Dropped from the first version of this plan, on purpose: change requests for
  production flags, CSV member import, the IANA zone endpoint (times are shown in the
  browser's zone or UTC), password re-confirmation, the event-type catalogue screen, the
  role page's Transfer, a separate attention work queue (the dashboard's attention list
  of S22 holds the same rows). Reports are their own required slice (E1). Moved to
  optional slices: the security policy, the outbox and administration pages, the
  rollouts board, the plan editor, the event log, single sign-on.
- So S1 and S2 are not done for this app; the slice list starts at S1.
- The tree at `0da9e0c` has `Settings.encodePreferences` / `preferencesDecoder`,
  `Rule.valuesOf` and `Date.posixFromIso` (run B3 merged `autobuild`; checked in
  `ai/modules`). Use them directly. It also has `Klar.PinInput`, `Klar.Indicator` and
  `Klar.ShowMore` (checked: `ai/modules/Klar.PinInput.md`, `Klar.Indicator.md`,
  `Klar.ShowMore.md`), which the sheet (written at `ccb5eed`) lists as missing. The
  sheet is wrong there: Console uses `Indicator.count` on the bell (S10) and `PinInput`
  on the enrolment page (E2) directly, with no substitute.

## 1. Product

Console is the admin console of **Fjordbase AS**, a fictional Norwegian company that
sells a hosted document-and-events API to other companies. Each customer is a *tenant*
(an organisation with members, API keys, webhook endpoints, a subscription and usage).
The seed holds Fjordbase's whole customer base: 1 200 tenants, 36 000 members, two years
of invoices, usage and webhook traffic. Two kinds of people sign in: Fjordbase **staff**
(they see every tenant and the platform: plans, flags, revenue) and **tenant members**
(they see only their own organisation, with whatever their role in that tenant allows,
and they start on a home page made for them). Staff can view the product as a member
when the customer has granted support access.

Measured against Stripe Dashboard (billing, API keys, request log, webhooks), Clerk and
WorkOS (organisations, members, invitations, roles, audit log), LaunchDarkly (flags,
targeting, percentage rollout, evaluation reasons), Vercel team settings (members, usage
against plan limits). What those do well and Console must also do:

1. A secret is shown exactly once, with its prefix and last four characters afterwards,
   and the key really authenticates a request that then shows up in a request log.
2. Every webhook delivery can be opened: request, signature, response, each attempt, the
   retry schedule, and a resend button.
3. A flag evaluation explains itself ("rule 2 matched, bucket 43.12 is under 50 %").
4. A percentage rollout is sticky: raising it only adds tenants, and the editor says how
   many before the change is saved.
5. A role change takes effect at once, says whom it affects before it is saved, and can
   be verified by seeing the app as that member.
6. Money is exact: proration to the day, tiered usage, Norwegian VAT, per-currency
   totals, credits that go somewhere, no floats.
7. An invited person can accept the invitation; an Owner has a home page that answers
   "how much of the plan is used, what is the next invoice, what needs me".
8. Dangerous actions say what will happen, need a typed confirmation, and land in an
   audit log that names the staff member, the impersonated member, the IP and the device.

Five-minute demo script (S24 turns it into the browser journey TOUR; the seed's anchor
records in section 3 exist for it; with `--demo` the user menu has "Switch demo user",
so a role change is one click):

1. Sign in as Ingrid (staff, support). The dashboard shows MRR, trials ending, overdue
   amount and webhook success rate; "Needs attention" names a disabled endpoint of
   Nordlys Energi AS. Click it.
2. The endpoint page says it was disabled automatically after 20 failed attempts with
   `connection refused`. Enable it, "Send test event" with type `document.created`: 200.
   On its Deliveries tab filter Failed, select all matching, Resend: the rows turn
   Delivered. Open one: the signed request, the JSON payload, every attempt.
3. Roles: untick "Create API keys" for the custom role Integrations. Save: the dialog
   says how many members are affected. Confirm.
4. Members, Ola Hansen (role Integrations), "View as Ola", reason "ticket 4812". The
   banner appears, the theme becomes the tenant's, the "New key" button is gone. Stop.
   The audit log has "Ingrid Solberg as Ola Hansen".
5. Switch demo user to Kari (Owner of Nordlys). Her home shows usage at 83 % of the plan,
   the upcoming invoice and what needs her. API keys, New key: the secret is shown once
   with a `curl` line for this server. (Run it, or let the tour's test do it.) API
   requests lists the call with status 200.
6. Switch to Marte (staff, engineer). Flags, `new-export-pipeline`, production: "Copy
   targeting from staging" brings the rule "plan is Scale or Enterprise and country is
   Norway" and a 25 % fallthrough as an unsaved draft; the save bar says how many tenants
   the change adds and that it removes none. Comment, save. "Try it" with Vestkyst
   Logistikk AS: on, rule 1. With a Starter tenant: off, with its bucket and the 25 %.
7. Switch to Jonas (staff, billing). Nordlys, Billing, Change plan Growth to Scale: the
   dialog says "Applies now" and lists the credit for the unused days and the charge for
   the same days of Scale, to the øre. Confirm. Open the new invoice, Print: a Norwegian
   invoice with seller and buyer, organisation numbers and MVA.
8. Settings, Appearance: Norwegian, dark, compact, times in UTC. Everything follows.

## 2. Roles and permissions

Two scopes. A **staff** user has one of five fixed staff roles (a Go map, COMMON 1.6). A
**member** belongs to one tenant and has one *tenant role*: five system roles shared by
all tenants plus the tenant's own custom roles, stored in SQLite and edited in the
PermissionMatrix. Members never hold platform permissions.

Demo users (password `console-<role>-1`, shown on the sign-in page with `--demo`):

| Person | Scope | Role | Email |
|---|---|---|---|
| Astrid Lund | staff | `admin` | astrid@fjordbase.example |
| Ingrid Solberg | staff | `support` | ingrid@fjordbase.example |
| Jonas Berg | staff | `billing` | jonas@fjordbase.example |
| Marte Nilsen | staff | `engineer` | marte@fjordbase.example |
| Sindre Aas | staff | `viewer` (read-only) | sindre@fjordbase.example |
| Kari Nordmann | member of Nordlys Energi AS | Owner (system) | kari@nordlys.example |
| Ola Hansen | member of Nordlys Energi AS | Integrations (custom) | ola@nordlys.example |
| Emma Dahl | member of Nordlys Energi AS | Member (system, read-only) | emma@nordlys.example |

Platform permissions (staff only; 23): `tenant.read`, `tenant.create`, `tenant.update`,
`tenant.transition`, `staff.read`, `staff.manage`, `plan.read`, `plan.manage`, `flag.read`,
`flag.write` (staging), `flag.publish` (production), `invoice.read`, `invoice.manage`,
`subscription.manage`, `billing.run`, `report.read`, `audit.read`, `audit.export`,
`impersonate.start`, `impersonate.write`, `delivery.read`, `delivery.resend`,
`platform.settings`.

| Platform area | admin | support | billing | engineer | viewer |
|---|---|---|---|---|---|
| Tenants: read / create, edit / suspend, cancel, restore | all | read, edit | read | read | read |
| Staff administration (E3) | manage | read | read | read | read |
| Plans: read / manage (E5) | both | read | both | read | read |
| Flags: read / staging / production | all | read | read | all | read |
| Invoices: read / manage; trials and payment demo (`subscription.manage`); bill run | all | read | all | read | read |
| Dashboard and reports (`report.read`) | yes | yes | yes | yes | yes |
| Audit: read / export | both | read | read | read | read |
| Impersonate: start / with writes | both | start | - | - | - |
| Deliveries: read / resend | both | both | read | both | read |
| Platform settings (E3) | yes | - | - | - | - |

Tenant permissions (31, in eight groups; these are the rows of the PermissionMatrix):
Organisation `org.read`, `org.update`, `org.audit`; Members `member.read`,
`member.invite`, `member.update`, `member.deactivate`, `invitation.resend`,
`invitation.revoke`; Roles `role.read`, `role.manage`; Security `security.read`,
`security.manage`, `sso.manage`, `domain.manage`, `session.revoke`; API keys
`apikey.read`, `apikey.create`, `apikey.rotate`, `apikey.revoke`; Webhooks
`webhook.read`, `webhook.manage`, `webhook.secret`, `webhook.resend`; Usage `usage.read`,
`usage.export`; Billing `billing.read`, `billing.invoices`, `billing.changePlan`,
`billing.cancel`; Features `entitlement.read`.

System tenant roles (locked in the matrix, `PermissionMatrix.locked`): Owner (all 31),
Admin (all but `billing.cancel`, `sso.manage`), Developer (read + API keys + webhooks),
Billing (read + the Billing group), Member (the `*.read` permissions and
`entitlement.read`). A custom role has `base_role_id` (one of the five) and own grants
or denials on top: the matrix draws those with
`PermissionMatrix.cell { own = Just PermissionMatrix.denied, inherited = Just { access = PermissionMatrix.granted, from = Just "Developer" } }`
(`from` is a `Maybe String`).

Staff on a tenant page: a fixed Go map from staff role to tenant permissions. `admin`
all 31; `support` all but `apikey.create`, `billing.changePlan`, `billing.cancel` and
`security.manage`; `billing` every `*.read` + `entitlement.read` + the Billing group;
`engineer` read + the Webhooks group + `apikey.read`; `viewer` read. Support access is
the customer's consent, so no staff role can switch it on (`security.manage` on that
route is refused for staff who are not impersonating; section 6).

Enforcement (extends COMMON 1.6; all in `auth.go`, `http.go`, `routes.go`):

- The route table row is `{kind, method, pattern, scope, permission, handler}`.
  `kind` is `read` (GET), `write` (POST/PUT/DELETE with Idempotency-Key, transaction,
  audit) or `query` (a POST with a JSON body that only reads: no key, no transaction, no
  audit row, nothing stored). COMMON 1.6 and 1.8 have `s.query` for exactly
  this: Console has five reads that need a body (a pasted key, a rule, a
  price question, a plan-change preview, unsaved matrix changes), and registering them
  as writes would demand keys and write audit rows for questions. The three ways to
  register are `s.read`, `s.write`, `s.query`; nothing else reaches the mux.
- `scope` is `platform`, `tenant`, `signedIn` or `open`.
  - `platform`: `c.require(p)` against the staff role map. A member gets 403. A staff
    user who is impersonating is a member for this purpose: 403.
  - `tenant`: the pattern contains `{tenant}`. `c.requireTenant(p)` reads the id from
    the path. Member (or staff impersonating a member): another tenant is **404**
    `notFound` (they may not learn it exists); own tenant without the permission is 403
    `forbidden`. The permission set is resolved from `role_permissions` with the base
    role, per request (one indexed query, no cache). Staff: the staff-to-tenant map.
    Every record id in a tenant route (`{id}`) is looked up with `AND tenant_id = ?`;
    a record of another tenant is 404.
  - `signedIn`: any session; the permission field is empty.
  - `open`: no session (health, sign-in, demo users, the demo switch, the invitation
    accept pair, `/v1/*`). `TestOpenRoutesAreListed` compares the open rows with a
    fixed list in the test, so an open route cannot be added by accident.
- **No route mixes scopes.** A list that both staff and members read has two routes
  that share a handler: `/api/deliveries` (platform) and `T/deliveries` (tenant); the
  same for one delivery, resend, bulk resend and one invoice. The tenant variant adds
  `AND tenant_id = ?`.
- `/v1/*` is authenticated by `Authorization: Bearer ck_...` and by nothing else; it is
  the one place a bearer header is read (**differs from COMMON 1.5**, this prefix only).
  The cookie is ignored there and the bearer is ignored everywhere else.
- While impersonating:
  - a `write` is 403 `readOnlyImpersonation` unless the session's mode is `write`
    (needs `impersonate.write` at start);
  - `query` routes are allowed in both modes;
  - always allowed: `DELETE /api/impersonations/current` (Stop) and
    `DELETE /api/session` (sign out; ends the impersonation with `end_reason
    signedOut`);
  - refused in any mode, 403 `blockedWhileImpersonating`: the tenant permissions
    `apikey.create`, `apikey.rotate`, `webhook.secret`, `security.manage`, `sso.manage`,
    `billing.changePlan`, `billing.cancel`, `role.manage`, and the routes
    `PUT /api/preferences`, `PUT /api/profile`, the own-session routes,
    `POST /api/notifications/read` and `PUT /api/saved-views/{list}` (the client hides
    them);
  - idempotency rows and the audit row's `user_id` use the staff user (the actor);
    the member goes in `on_behalf_of`; `GET /api/notifications` and the preferences in
    the session answer are the actor's.
- Tenant state (checked in the tenant wrapper, after the permission): a `suspended`
  tenant refuses every tenant write whose permission is outside the Billing group with
  409 `tenantSuspended`; a closed tenant (`cancelled` or `pendingDeletion`, section 3)
  refuses every tenant route with 409 `tenantClosed` for members, except `GET T/`,
  `GET T/closure/*.csv` and `POST T/restore`. Staff who are not impersonating can read a
  closed tenant.
- `GET /api/session` returns `user` (the effective person), `scope`, `tenantId`,
  `permissions` (platform list for staff; tenant list for a member), `preferences`,
  `pollMs`, `demo`, and during impersonation `actor` (the staff user) and
  `impersonation {id, mode, reason, endsAt}`. For staff, `GET T/` returns `permissions`
  for that tenant too.
- Forbidden in the client: a navigation entry the person cannot use is not built; a
  control is hidden, or disabled with the permission's name as its reason; an address the
  role may not open shows the No access page naming the permission; another tenant's
  address shows Not found; a closed tenant shows the Organisation closed page.
- Walking tests, from S1 and green in every slice: `TestEveryWriteNeedsItsPermission`
  (both scopes; `query` rows are walked for the permission too);
  `TestMemberCannotReachOtherTenant` (every tenant route as Kari against tenant 2, and
  every tenant route with a record id of tenant 2 substituted into `{id}`);
  `TestEveryRouteIsHit` (the harness records each pattern a test requests; a row without
  a hit fails).

## 3. Domain model

Conventions: COMMON 1.2 (UTC RFC 3339 text in SQLite, `YYYY-MM-DD` dates, integer minor
units + currency code). In JSON a moment is Unix milliseconds in a field ending `At` (one
decoder, no parsing in the client); a date is `YYYY-MM-DD`. Every editable table has
`version` (COMMON 1.10). `id` is `INTEGER PRIMARY KEY` unless stated. Indexes are created
after the bulk insert of the area that fills the table (the seeder ends with its
`CREATE INDEX IF NOT EXISTS` statements; the migration creates only primary keys and
unique constraints).

### Tables

Migration 1 (S1). Plans, prices, limits, exchange rates and platform settings are here
because the wizard (S5), the MRR column (S1) and the invoice (S19) read them long before
the slices that edit them.

- `users(id, kind 'staff'|'member', tenant_id NULL→tenants, staff_role NULL, role_id
  NULL→roles, email UNIQUE COLLATE NOCASE, name, password_hash, active, mfa 'none'|'totp',
  last_seen_at, created_at, version)`. Indexes `(tenant_id, active, name)`,
  `(tenant_id, role_id)`, `(tenant_id, last_seen_at)`. `mfa` is seeded and only shown
  until E2 adds enrolment (the README says so). Theme, zone, language, mode and
  density live only in `preferences` (section 7); there are no such columns here.
  The email is unique across all tenants: an invitation or a new member for an address
  that exists anywhere gets "This address already has an account." (it never names the
  other tenant).
- `sessions(token_hash PK, user_id, created_at, expires_at, last_seen_at (written at
  most once a minute), ip, user_agent, impersonation_id NULL)`; index `(user_id)`.
- `preferences(user_id PK, json)`; `idempotency` (COMMON 1.8);
  `saved_views(user_id, list, json, PRIMARY KEY(user_id, list))` (the person's own views
  only; shared views are Go constants, section 6).
- `audit_log` (COMMON 1.9, plus `tenant_id NULL`, `actor_kind 'user'|'staff'|'apiKey'|
  'system'`, `ip`, `user_agent`, `on_behalf_of_id NULL`, `on_behalf_of_name`). Indexes
  `(at, id)`, `(entity, entity_id)`, `(user_id)`, `(tenant_id, at, id)`, partial
  `(at, id) WHERE on_behalf_of_id IS NOT NULL`.
- `tenants(id, slug UNIQUE, name, org_number, vat_id, country, address_line, postal_code,
  city, region 'eu'|'us', industry, status 'trial'|'active'|'suspended'|'cancelled'|
  'pendingDeletion', plan_key, currency, seats, mrr_nok_minor, tags (text
  ",beta,partner,"), billing_email, timezone, theme NULL, support_access_until NULL
  (NULL = off; `9999-12-31T00:00:00Z` = until revoked), credit_balance_minor, created_at,
  last_activity_at, trial_ends_at NULL, trial_extensions, suspended_at NULL,
  suspended_cause 'manual'|'dunning' NULL, suspended_reason, suspended_by_name,
  closed_at NULL, delete_after NULL, version)`. Indexes `(status, name)`,
  `(plan_key, name)`, `(country)`, `(created_at)`, `(mrr_nok_minor)`,
  `(last_activity_at)`. `plan_key`, `seats` and `mrr_nok_minor` are **list copies**:
  one function `applySubscription(tx, tenantID)` rewrites all three and every write that
  changes a plan, seats, interval or price calls it. Until S19 it computes them from the
  tenant's own `plan_key`, `seats` and the plan's monthly price; from S19 from the
  subscription. `TestListCopiesMatchSubscription` compares them over the seed and after
  the 300 simulated steps. `last_activity_at` is set by the seed and by sign-in, key use
  and the ticker.
- `roles(id, tenant_id NULL (system), key, name, description, base_role_id NULL, version)`
  unique `(tenant_id, key)`; `role_permissions(role_id, permission, access 'granted'|
  'denied', PRIMARY KEY(role_id, permission))`.
- `invitations(id, tenant_id, email, role_id, status 'pending'|'accepted'|'expired'|
  'revoked', token_hash UNIQUE, invited_by, invited_by_name, created_at, expires_at,
  accepted_at NULL, revoked_at NULL, revoked_by NULL, sent_count)`; unique pending
  `(tenant_id, email) WHERE status='pending'`; index `(tenant_id, status, created_at)`.
- `plans(id, key UNIQUE, name, rank, description, public, archived_at NULL, features json
  (a list of customer flag keys, section 5 F1), version)`: Free, Starter, Growth, Scale,
  Enterprise. `plan_prices(plan_id, version, currency, monthly_minor, annual_minor,
  seat_minor, effective_from, PRIMARY KEY(plan_id, version, currency))`: a price is
  never rewritten; a change is a new version (the editor is E5; the seed has version 1
  everywhere and a version 2 of Starter effective eight months before `today`).
  `plan_limits(plan_id, metric, included, hard_cap 0|1, PRIMARY KEY(plan_id, metric))`.
- `fx_rates(month, currency, nok_num, nok_den, PRIMARY KEY(month, currency))`: one rate
  per month for 25 months, seeded.
- `platform_settings(id = 1, json, version)`: seller name, address, organisation number
  with "MVA", dunning days `[3, 7, 14]`, invoice payment terms 14 days. Seeded; the
  editor is E3. `number_series(name PK, next)` for `nextNumber`.

Later migrations, one per slice that names it:

- S8 `impersonations(id, staff_id, member_id, tenant_id, reason, mode 'read'|'write',
  started_at, ends_at, ended_at NULL, end_reason 'stopped'|'expired'|'signedOut'|
  'accessRevoked', writes)`; indexes `(tenant_id, started_at)`, `(staff_id, started_at)`.
- S10 `notifications(id, user_id, kind, params json, entity, entity_id, tenant_id, at,
  read_at)`; index `(user_id, read_at, at)`.
- S11 `api_keys(id, tenant_id, name, env 'live'|'test', prefix UNIQUE (16 characters,
  `ck_live_a1b2c3d4`), last4, secret_hash, scopes (comma text), ip_allowlist, status
  'active'|'rotating'|'revoked'|'expired', created_by, created_at, expires_at NULL,
  last_used_at NULL, last_used_ip, rotated_to NULL, grace_ends_at NULL, revoked_at NULL,
  version)`; index `(tenant_id, status, created_at)`.
- S12 `api_requests(id, public_id UNIQUE (`req_` + 12 characters), tenant_id, key_id, at,
  method, path, status, duration_ms, error_code, ip)`; indexes `(tenant_id, at, id)`,
  `(key_id, at)`. Seven days are kept (the ticker's sweep deletes older rows: the one
  exception to "the ticker never deletes", because a log is a window).
- S13 `flags(id, key UNIQUE, name, description, audience 'internal'|'customer', kind
  'boolean'|'string', variations json [{key,name,value}], tags, owner_id, salt,
  archived_at NULL, created_at, version)`; `flag_envs(flag_id, env 'production'|
  'staging', enabled, off_variation, fallthrough json {variation | rollout:[{variation,
  weight}]}, rules json [{id, name, rule (Rule.encode of the settled rule), serve}],
  snapshot_hash, updated_at, version, PRIMARY KEY(flag_id, env))`; `flag_overrides(
  flag_id, env, tenant_id, variation, note, by, at, PRIMARY KEY(flag_id, env,
  tenant_id))` with index `(tenant_id)`; `flag_versions(id, flag_id, env, n, at, user_id,
  user_name, comment, snapshot json, UNIQUE(flag_id, env, n))`.
- S16 `event_types(key PK, grp, description, example json)` (18 types);
  `events(id, public_id UNIQUE (`evt_…`), tenant_id, type, created_at, payload json (300
  bytes or less in the seed))`, indexes `(tenant_id, created_at)`, `(type, created_at)`;
  `webhook_endpoints(id, tenant_id, url, description, event_types (comma text or '*'),
  status 'enabled'|'disabled', disabled_reason, secret, secret_last4, old_secret,
  old_secret_until, sim_behaviour 'healthy'|'flaky'|'slow'|'down'|'gone', created_at,
  version)`, index `(tenant_id, status)`; `deliveries(id, public_id UNIQUE (`dlv_…`),
  event_id, event_type (copied at insert), endpoint_id, tenant_id, status 'pending'|
  'retrying'|'delivered'|'failed', attempts, next_attempt_at NULL, last_status_code,
  last_duration_ms, created_at, delivered_at NULL)`, indexes `(created_at, id)`,
  `(tenant_id, created_at)`, `(endpoint_id, created_at)`, `(status, next_attempt_at)`,
  `(event_type, created_at)`, `(last_status_code, created_at)`; `delivery_attempts(id,
  delivery_id, n, kind 'auto'|'manual', at, signed_at (Unix seconds), signature (the
  `v1=` values as sent), status_code, duration_ms, error, response_body (200 bytes or
  less), UNIQUE(delivery_id, n))`. Request headers are not stored: the detail endpoint
  rebuilds them from the delivery, `signed_at` and `signature`.
- S18 `plan_tiers(plan_id, version, metric, currency, up_to NULL, unit_price_micro)`
  (price per unit in millionths of the major unit, so 0.0004 NOK per call is exact);
  `usage_daily(tenant_id, metric, day, quantity, PRIMARY KEY(tenant_id, metric, day))
  WITHOUT ROWID`; `usage_monthly(tenant_id, metric, month, quantity, PRIMARY
  KEY(tenant_id, metric, month)) WITHOUT ROWID`; `usage_alerts(tenant_id, metric, month,
  threshold 80|100, at, PRIMARY KEY(tenant_id, metric, month, threshold))`.
- S19 `subscriptions(id, tenant_id UNIQUE, plan_id, price_version, interval 'month'|
  'year', currency, seats, status 'trialing'|'active'|'pastDue'|'suspended'|'cancelled',
  period_start, period_end, cancel_at_period_end, pending_plan_id NULL, pending_seats
  NULL, pending_interval NULL, pending_from NULL, custom_price_minor NULL, payment_method
  'card'|'invoice'|'none', card_last4, payment_sim 'ok'|'declined'|'insufficientFunds'|
  'expiredCard', version)`; `invoices(id, number UNIQUE, tenant_id, subscription_id, kind
  'invoice'|'creditNote', reason 'period'|'change'|'manual', credits_invoice_id NULL,
  status 'draft'|'open'|'paid'|'void'|'uncollectible', currency, net_minor, vat_rate_bp,
  vat_minor, total_minor, balance_applied_minor, paid_minor, credited_minor, vat_note,
  language 'nb'|'en', issued_on, due_on, period_start, period_end, paid_at NULL,
  dunning_step, next_retry_on NULL, version)`, indexes `(issued_on, id)`,
  `(tenant_id, issued_on)`, `(status, due_on)`, and
  `UNIQUE(subscription_id, period_start) WHERE kind='invoice' AND reason='period'`;
  `invoice_lines(id, invoice_id, kind 'plan'|'seats'|'usage'|'proration'|'credit', metric,
  description, quantity, unit_price_micro, amount_minor, period_start, period_end)`,
  index `(invoice_id)`; `payments(id, invoice_id, at, amount_minor, status 'succeeded'|
  'failed', method, failure_code)`, index `(invoice_id, at)`;
  `subscription_changes(id, subscription_id, at, kind, from_plan, to_plan, from_seats,
  to_seats, user_name)`, index `(subscription_id, at)`; `credit_entries(id, tenant_id,
  at, amount_minor (+ granted, - used), invoice_id, note)`, index `(tenant_id, at)`;
  `mrr_monthly(month, tenant_id, currency, plan_key, mrr_minor, PRIMARY KEY(month,
  tenant_id))`.
- Optional slices: E2 `security_policies`, `domains`, `simulated_dns`, `users.totp_secret`
  (by migration); E3 `outbox`, `tenant_notes`; E4 `rollouts`; E7 `sso_connections` (E1,
  E5 and E6 add no table). Their columns are in the E slices.

### State machines (the server refuses any other step with 409 and a state code)

- Tenant: `trial → active` (first paid invoice, the trial sweep, or manual),
  `trial|active → suspended` (manual with a reason of 10+ characters: cause `manual`; or
  dunning: cause `dunning`), `suspended → active` (staff `reactivate`: refused while an
  invoice is uncollectible unless the request has `override: true`; or automatically by
  the recovery rule below), `trial|active|suspended → cancelled` (staff "Cancel now" with
  the slug typed, or the sweep when a period ends with `cancel_at_period_end`),
  `cancelled → pendingDeletion` 30 days after `closed_at` (`delete_after` = +30 more
  days; nothing is ever deleted), `cancelled|pendingDeletion → active` (`restore`: staff,
  or an Owner through `POST T/restore`; the period goes on when an invoice covers
  today, otherwise a new period starts today and is invoiced at once, so that every day
  from the restore on is on one invoice).
  What members can do: `suspended`: sign in, read everything, Billing works, every other
  tenant write is 409 `tenantSuspended`, `/v1` answers 403, deliveries stay `pending`.
  `cancel_at_period_end` before the period ends: a scheduled plan change is dropped and
  none can be scheduled, everything works, Billing shows "Ends on
  <date>" and Resume. `cancelled`/`pendingDeletion` (closed): members reach one page,
  Organisation closed (section 4), everything else is 409 `tenantClosed`, `/v1` is 403.
- Invitation: `pending → accepted | expired (7 days) | revoked`; `revoked → pending`
  (restore: only within 60 seconds of the revoke, by the same user, and when no newer
  pending invitation for the address exists; else 409 `cannotRestore`); resend only when
  pending or expired (it becomes pending with a new token and expiry, `sent_count + 1`,
  at most 5).
- API key: `active → rotating → revoked`; `active → revoked`; `active → expired` (clock).
- Delivery: at most **6 attempts**: the first at once, then retries 1 min, 5 min, 30 min,
  2 h and 8 h after the previous failure. `pending → delivered | retrying`;
  `retrying → delivered`; the sixth failure sets `failed`.
- Invoice: `draft → open → paid | void | uncollectible`; `uncollectible → paid` (only
  through `POST /api/invoices/{id}/pay` or a successful retry). `void` is refused when
  `paid_minor > 0` (use a credit note). A credit note is created `paid` (meaning
  applied) and has no payments.
- Subscription and dunning: an open invoice past `due_on` sets the subscription
  `pastDue`; payment retries happen on days +3, +7, +14 after the due date (platform
  setting); each failure raises `dunning_step`; the third failure sets the invoice
  `uncollectible`, the subscription `suspended` and the tenant `suspended` with cause
  `dunning`, reason "Unpaid invoice <number>" and `suspended_by_name` "System". A
  successful payment before that returns the subscription to `active`. **Recovery:**
  when the last uncollectible invoice of a tenant becomes paid and `suspended_cause =
  'dunning'`, subscription and tenant become `active` in the same transaction, audited as
  `tenant.reactivate` by System. A manual suspension is never lifted by a payment.
- Trial: `trial_ends_at` can be extended by 1-30 days, at most twice
  (`trial_extensions`). The trial sweep: an ended trial with a payment method becomes
  `active` with its first invoice; one without moves to the Free plan and becomes
  `active` (not suspended), with a notification to its Owners.
- Flag environment: `off ↔ on`; flag `active ↔ archived` (archive refused with 409
  `flagStillServing` while production is on and serves a non-off variation to anyone).

### Rules for money, time and numbers

- Currencies NOK, EUR, USD, SEK, DKK, GBP. A plan has its own price in each currency (no
  conversion at billing). **A tenant in Norway is billed in NOK** (the wizard fixes the
  currency; the server refuses another: 422 on `currency`). `mrr_nok_minor` and the
  dashboard's NOK figures use `fx_rates` of the month.
- Usage metrics, named once: `api_calls` (a month's quantity is the sum of its days;
  graduated tiers), `events_delivered` (sum; graduated tiers), `storage_gb` (the month's
  quantity is the **peak** day; one price per GB above the included amount). Seats are
  not usage: they are a fourth meter on the screens, members against `seats`.
- **What is billed when.** Plan and seat lines are billed in advance for the anchored
  period. Usage is billed in arrears per calendar month (UTC): the first period invoice
  issued after a month ends carries one usage line per metric for that whole month,
  priced from `usage_monthly`. `usage_monthly` for the current month always equals the
  sum (or for `storage_gb` the maximum) of that month's `usage_daily` rows: the ticker
  and `/v1` update both in one transaction (`TestUsageMonthlyEqualsDaily`). The upcoming
  invoice shows the current month's usage to date.
  A month's usage is priced with the plan that applied in it; when the plan changed in
  the month, per metric with the plan of that month that included the most. A lower plan
  therefore never makes usage expensive that the old plan included; the change dialog
  says what a month's usage would cost on the new plan after that.
- Usage price: graduated tiers over the quantity above `included`:
  `amount_minor = round_half_away(Σ tier_units × unit_price_micro / 10 000)` for a
  two-decimal currency. One Go function `priceUsage` and the same function in Elm
  (`Pricing.elm`) with the same eight test vectors in both test suites; one vector is the
  peak metric, one sits exactly on a tier boundary.
- Periods are anchored to the start day, clamped to the month's last day (31 Jan → 28 Feb
  → 31 Mar: `addMonthsClamped`, never Go's `AddDate` overflow).
- Plan and seat changes. Compare the full-period price (plan + seats, same interval) of
  the target with the current one. **Higher or equal: applies now** as a proration
  invoice (`reason 'change'`): credit `old × remaining / days`, charge
  `new × remaining / days`, integer arithmetic, half away from zero, `remaining` counts
  the change day; the net is never negative. **Lower, or any interval change: scheduled**:
  `pending_plan_id`, `pending_seats`, `pending_interval`, `pending_from = period_end`;
  the bill run applies it when it bills that period; "Cancel change" clears it. Seats
  below the tenant's active member count are 422 on `seats` in both cases.
- Price versions: a subscription is pinned to `price_version`; `priceInvoice` reads the
  prices and tiers of that version. A plan change takes the version in effect that day.
- VAT, seller Fjordbase AS (Norway): tenant country NO → 25 %. Any other country → 0 %
  with `vat_note` "Sale of services abroad, outside Norwegian VAT"; for an EU country
  with a `vat_id` the note also says "Reverse charge" and prints the buyer's VAT id. A
  non-Norwegian tenant without `vat_id` is still 0 % and appears in the attention list
  as "VAT id missing". VAT is computed once on the invoice's net, half away from zero.
  `vat_id` format is checked per country (SE, DK, FI, DE, NL, GB: a regexp table in Go;
  422 on the field); Norwegian tenants use `org_number` (mod 11).
- Amounts on an invoice: `total = net + vat`;
  `remaining = total - balance_applied - paid - credited`, never negative.
  A credit note's amount is at most `total - credited` of its invoice (so a fully paid
  invoice can be credited). The part that covers what was still unpaid lowers
  `remaining`; the rest (money already paid, or balance already used) is added to
  `tenants.credit_balance_minor` with a `credit_entries` row. When `remaining` reaches 0
  through a credit, the invoice becomes `paid` if `paid + balance_applied > 0`, else
  `void`. `priceInvoice` uses the credit balance first on the next invoice
  (`balance_applied_minor`, at most the total, with a negative `credit_entries` row).
  Invariants: no invoice has a negative total or remaining; `credited_minor` equals the
  sum of the credit notes pointing at the invoice; `paid_minor` equals its succeeded
  payments; the balance equals the sum of the tenant's `credit_entries`.
- Invoice numbers `INV-<year>-<6 digits>` and `CN-<year>-<6 digits>`, gapless per series,
  taken from `nextNumber` inside the write's transaction.
- An invoice is written in the tenant's country language (`nb` for NO, `en` otherwise),
  stored in `invoices.language`; the print view uses it, not the viewer's language.
- All billing dates are UTC days. `tenants.timezone` is for display only. The client
  shows moments in the browser's zone or, by the person's choice, in UTC
  (`Settings.withZone Time.utc`); the column header says which ("Time (UTC)").
- Percentage bucket: `bucket = uint32(first 4 bytes of SHA-256(flag.salt + "." +
  tenant.slug)) mod 100 000 / 1 000` (0.000-99.999). A tenant is in when
  `bucket < percent`. With several variations the weights are cumulative ranges in the
  listed order.

### Seed

`seedDemo(store, today, size)`, COMMON 1.4. **Differs from COMMON**: the seed runs per
area. `seed.go` calls one seeder per area in slice order; each runs only when its anchor
table is empty, in its own transaction, with its own stream
`rand.NewPCG(20260101, <area number>)`. A seeder reads only core tables, its own tables
and the areas it names (requests read keys; billing reads plans and usage). So a
database made by an earlier slice gains the new area's rows at the next start, and the
result does not depend on which slices existed when the file was created.
`TestSeedAreasAreIndependent` proves it per table: a database seeded with core only and
then opened by the full binary has, for every table, the same row count and the same
checksum over the non-id columns ordered by natural key as a database seeded in one go
(ids of `audit_log` and `notifications` interleave differently and are not compared).
Each area writes its own audit rows at the end of its seeder.

| Table (slice) | full | small | How it stays believable |
|---|---|---|---|
| tenants (S1) | 1 200 | 80 | 62 % Norway, then SE, DK, DE, GB, US, NL, FI; plans Free 38 %, Starter 30 %, Growth 20 %, Scale 9 %, Enterprise 3 %; created over 24 months with more signups in Jan-Mar and Sep-Oct; statuses active 78 %, trial 9 %, suspended 3 %, cancelled 8 %, pendingDeletion 2 %; every tenant has an address; 80 % of non-Norwegian tenants have a VAT id |
| users (S1) | 36 000 members + 12 staff | 500 | Pareto: Hafslund Kraftnett AS 2 400, ten tenants over 500, median 9; names from Norwegian, Swedish, English, German lists; 6 % inactive; second factor 41 % |
| roles / role_permissions (S1) | 5 + 350 / 7 000 | 5 + 8 | custom roles named Integrations, Finance read-only, Support lead, Auditor in a third of paid tenants |
| invitations (S1) | 4 000 | 60 | 55 % accepted, 20 % pending, 18 % expired, 7 % revoked |
| plans / plan_prices / plan_limits / fx_rates (S1) | 5 / 36 / 15 / 125 | same | |
| sessions (S1) | 1 500 | 40 | each demo user has 3 |
| audit_log (all areas) | 56 000 | 600 | written by each area beside the rows it describes: core 20 000, keys 6 000, flags 1 500, webhooks 2 500, billing 25 000, impersonation 1 000 |
| impersonations (S8) | 300 | 12 | past sessions with reasons that read like ticket references |
| notifications (S10) | 500 | 100 | each demo user has 12, four unread; Kari's include "support accessed your organisation" |
| api_keys (S11) | 6 000 | 80 | 15 % revoked, 4 % expiring within 14 days of `today`, 2 % rotating |
| api_requests (S12) | 30 000 | 400 | last 7 days; working-hour peaks; 96 % 200, the rest 401, 403, 429 |
| flags / flag_versions / flag_overrides (S13) | 60 / 1 500 / 900 | 10 / 40 / 20 | keys like `new-export-pipeline`; 12 with audience `customer` whose first rule is a plan rule; 9 stale (100 % for 60+ days) |
| events / deliveries / delivery_attempts (S16) | 40 000 / 55 000 / 70 000 | 300 / 400 / 500 | last 30 days; 18 event types; 93 % delivered first try; three endpoints down, one gone |
| webhook_endpoints (S16) | 1 800 | 40 | |
| usage_daily (S18) | 201 000 (1 080 live tenants x 3 metrics x 62 days) | 558 (6 tenants x 3 x 31) | weekday pattern, 2 % growth per month, 40 tenants over quota |
| usage_monthly (S18) | 52 000 | 400 | from each tenant's start month |
| subscriptions / changes (S19) | 1 200 / 3 000 | 80 / 100 | 14 % annual |
| invoices / lines / payments (S19) | 22 000 / 55 000 / 21 000 | 300 / 700 / 280 | made with the real `priceInvoice`; 3 % of the last month's unpaid; every dunning step present |
| mrr_monthly / credit_entries (S19) | 20 000 / 400 | 800 / 20 | |

Total about 710 000 rows; largest table `usage_daily` (201 000); five tables over
30 000. Budget: 15 s and 80 MB (COMMON 2.2). All inserts use prepared statements inside
the area's transaction; indexes are created after the inserts. The orchestrator measures
time and size after S12, S16, S18 and S19 (`TestFullSeedTimeAndSize`, not run by lanes).
If over, reduce in this order: events to 30 000 (deliveries 41 000, attempts 52 000),
`api_requests` to 20 000, `audit_log` to 45 000, `usage_daily` to 45 days; never below
`usage_daily` 100 000 and 400 000 rows in all.

The small seed has 80 tenants so that 1 % and 10 % buckets are not empty; its largest
table has 700 rows or fewer (COMMON 1.4 says 600; the difference is the price of the
bucket tests).

Dates are relative to `today`; "overdue today", "trial ends in 2 days", "key expires in
6 days" always exist. Norwegian organisation numbers are generated with a valid mod-11
check digit (weights 3 2 7 6 5 4 3 2), because `MaskedInput` verifies it.

Anchor records. Each seeder creates its part by name, in both sizes;
`TestSeedAnchors` asserts this table and gains rows as areas arrive:

| Record | Core (S1) | Added by later areas |
|---|---|---|
| **Nordlys Energi AS** (`nordlys`, Norway, Growth, NOK, 86 members) | Kari (Owner), Ola (Integrations), Emma (Member), `deaktivert@nordlys.example` (inactive); custom roles Integrations (base Developer, denies `webhook.secret`), Finance read-only (base Billing, denies `billing.changePlan` and `billing.cancel`), Support lead (base Member, grants `member.invite`, `invitation.resend`), Auditor (base Member, grants `org.audit`); 9 pending and 2 expired invitations; support access until revoked | S11: 12 keys (8 active of which one expires in 6 days and one was never used, 1 rotating, 2 revoked, 1 expired). S16: 6 endpoints, one disabled automatically with 20 failed attempts (`connection refused`) whose `sim_behaviour` is `healthy` (the customer fixed their server), one flaky. S18: `api_calls` at 83 % of the plan this month. S19: monthly, card, `payment_sim ok`, 14 months of invoices, one overdue today |
| **Vestkyst Logistikk AS** (`vestkyst`, Norway, Scale) | 40 members | S13: matches the staging rule of `new-export-pipeline` |
| **Hafslund Kraftnett AS** (`big-org`, Norway, Enterprise) | 2 400 members | S11: 40 keys. S16: an endpoint with 240 deliveries. S19: annual, custom price, invoice by email |
| **Dunning Demo AS** (`dunning-demo`) | suspended, cause `dunning` | S19: one uncollectible invoice, `payment_sim declined` |
| **Fjell & Fjord Reiser AS** (`trial-ending`) | trial ends in 2 days | S19: no payment method |
| **Gamle Sagbruk AS** (`closed-org`) | cancelled 10 days ago | S19: last invoices paid |
| **Kvikk Kode AS** (`over-cap`, Free) | | S18: over the hard cap of `api_calls` this month |
| Edge cases of COMMON 1.4 | a 120-character name (`long-name`), `Blåbærøy Sjømat AS`, `O'Neill & Sønner AS`, `Minimal Org` (every optional field empty), `=SUM Consulting` (CSV guard) | S19: a zero-amount invoice (Free plan) |
| Flag `new-export-pipeline` (S13) | | internal, boolean; production on, no rules, fallthrough 10 % true; staging has the rule "plan is Scale or Enterprise and country is Norway" serving true and fallthrough 25 % |

## 4. Screens

39 required screens and three edge pages (S1-S22 and E1), and seven optional rows (E2-E7). T = the tenant sub-navigation
(built as the first group of the side menu while a tenant is open, headed by its name, with
breadcrumbs on every page; not as tabs); a member sees the same pages as
sidebar entries of their own tenant. Every screen uses `AppShell`, `PageHeader`,
`RemoteView` or the component's own remote states, `Copy` in both languages and
`X.settings`; those are not repeated in the table. Every screen has the four states of
COMMON 2.4 (loading skeleton, empty with the next step, failed with retry and old
content kept, loaded), No access by permission and Not found for another tenant.

| # | Route | Name | Slice | Purpose | Klar modules |
|---|---|---|---|---|---|
| 1 | `/sign-in` | Sign in | S2 | Email, password, demo users by scope | `Overlay`, `Card`, `Form.Layout`, `Form.Submission`, `TextInput`, `PasswordInput`, `ListItem`, `Avatar` |
| 2 | `/invite/{token}` | Accept invitation | S6 | An invited person becomes a member | `Card`, `Form`, `PasswordInput`, `StatusPage` |
| 3 | `/` (staff) | Dashboard | S3, S22 | Platform health and what needs attention | `Stat`, `Chart` (bar stacked, line, combo), `Layout.grid`, `Alert.stale`, `ListItem`, `SegmentedControl` |
| 4 | `/` (member) | Organisation home | S22 | Usage, next invoice, what needs the Owner | `Chart.meter`, `Stat`, `ListItem`, `Card`, `Progress`, `Money` |
| 5 | `/tenants` | Tenants | S2, S4 | Find and act on tenants | `ServerList`, `FilterBar`, `SavedViews`, `Table`, `Badge`, `Tag`, `Menu`, `ConfirmDialog` |
| 6 | `/tenants/new` | New tenant | S5 | Four-step wizard | `Form`, `Form.Spec` (`step`), `Form.stepper`, `MaskedInput`, `Select`, `Radio`, `LeaveGuard` |
| 7 | `/tenants/{id}` | Tenant overview (T) | S3, S4 | One tenant at a glance | `Tabs`, `DescriptionList`, `StateMachine`, `Stat`, `Timeline`, `SplitButton`, `Alert` |
| 8 | `/tenants/{id}/edit` | Edit tenant | S4 | The 409 showcase | `Form`, `ConflictResolver`, `LeaveGuard`, `TagInput`, `Select`, `MaskedInput` |
| 9 | `/tenants/{id}/members` | Members (T) | S3, S5 | Members of a tenant, bulk work | `ServerList`, `Avatar`, `Badge`, `Table.bulkActions`, `BulkBar` |
| 10 | `/tenants/{id}/members/{uid}` | Member | S5, S7, S8 | Profile, role, access, sessions, View as | `DescriptionList`, `Select`, `Accordion`, `Table`, `AuditLog`, `Modal`, `Toast` |
| 11 | `/tenants/{id}/invitations` | Invitations (T) | S6 | Pending and past invitations | `ServerList`, `Badge`, `Toast` (undo), `EmptyState`, `Modal`, `TextInput` (read-only) |
| 12 | `/tenants/{id}/invitations/new` | Invite members | S6 | Several people at once | `Form` (`Spec.rows`), `Select`, `Alert` |
| 13 | `/tenants/{id}/roles` | Roles and permissions (T) | S7 | The matrix | `PermissionMatrix`, `Button`, `Alert`, `ConfirmDialog` (`consequences`), `LeaveGuard` |
| 14 | `/tenants/{id}/roles/{rid}` | Role | S7 | Name, base, members, compare | `Form`, `Compare`, `ServerList`, `Drawer`, `MultiSelect` (`serverSearch`), `ConfirmDialog` |
| 15 | `/tenants/{id}/support-access` | Support access (T) | S8 | The customer's consent and its history | `Card`, `Radio`, `Table`, `Alert`, `ConfirmDialog` |
| 16 | `/impersonations` | Support sessions | S8 | Who viewed as whom, why | `ServerList`, `Drawer`, `AuditLog`, `Badge` |
| 17 | `/audit` | Audit log | S9 | 56 000 entries, filtered | `ServerList`, `FilterBar`, `SavedViews`, `Drawer`, `Diff`, `Badge`, `DateRangePicker` |
| 18 | `/tenants/{id}/audit` | Audit (T) | S9 | The tenant's own log, with export | `AuditLog`, `Button`, `Link` |
| 19 | `/search` | Search | S10 | Results by kind | `TextInput`, `ListItem`, `Search`, `EmptyState` |
| 20 | `/settings/profile` | Profile | S3 | Name, own sessions | `Form`, `Table`, `ConfirmDialog` |
| 21 | `/settings/appearance` | Appearance | S3 | Language, mode, density, theme, UTC | `Radio`, `SegmentedControl`, `Select`, `Switch`, `Card` |
| 22 | `/tenants/{id}/api-keys` | API keys (T) | S11 | Keys with status and last use | `Table` (client mode), `Badge`, `Tag`, `Menu`, `ConfirmDialog` (`typeToConfirm`), `Drawer` |
| 23 | `/tenants/{id}/api-keys/new` | New API key | S11 | Create, then the secret once | `Form`, `MultiSelect`, `DatePicker`, `TagInput`, `CodeBlock`, `TextInput` (read-only), `Checkbox` |
| 24 | `/tenants/{id}/api-requests` | API requests (T) | S12 | What the keys did, last 7 days | `ServerList`, `FilterBar`, `Drawer`, `JsonViewer`, `Chart.sparkline` |
| 25 | `/flags` | Flags | S13 | All flags, state per environment | `ServerList`, `Switch`, `Tag`, `Badge`, `Form` in `Modal` (key check) |
| 26 | `/flags/{key}` | Flag | S13, S14, S15 | Targeting per environment, try it, history | `Tabs`, `RuleBuilder`, `Rule`, `Sortable`, `Slider`, `NumberInput`, `Progress`, `Select` (`serverSearch`), `AuditLog`, `Diff`, `History` |
| 27 | `/tenants/{id}/features` | Features (T) | S15 | Member: what the plan includes. Staff: every flag evaluated | `Table`, `Badge`, `Link`, `Select`, `Modal` |
| 28 | `/tenants/{id}/webhooks` | Webhook endpoints (T) | S16 | Endpoints and their health | `Table`, `Badge`, `Progress`, `EmptyState`, `Form` in `Drawer`, `Tree` (`checkboxes`) |
| 29 | `/tenants/{id}/webhooks/{eid}` | Endpoint | S17 | Health, secret, test, deliveries | `Tabs`, `Chart` (bar stacked), `ServerList`, `Select`, `JsonViewer`, `Modal`, `CodeBlock` |
| 30 | `/deliveries` | Delivery log | S17 | 55 000 deliveries, bulk resend | `ServerList`, `FilterBar`, `DateRangePicker`, `Table.bulkActions`, `Table.expandedRow` |
| 31 | `/deliveries/{id}`, `/tenants/{id}/deliveries/{did}` | Delivery | S17 | Request, response, attempts | `JsonViewer`, `CodeBlock`, `Timeline`, `Splitter`, `Tabs`, `DescriptionList` |
| 32 | `/plans` | Plans | S18 | Price list, limits, tiers, calculator | `CardList`, `Compare`, `Money`, `NumberInput`, `Table` |
| 33 | `/tenants/{id}/usage` | Usage (T) | S18 | Meters against the plan, daily use | `Chart` (meter, line with a dashed quota series, heatmap), `Stat`, `Table`, `SegmentedControl` |
| 34 | `/invoices` | Invoices | S19 | All invoices | `ServerList`, `Table.money`, `FilterBar`, `Money` |
| 35 | `/invoices/{id}`, `/tenants/{id}/invoices/{iid}` | Invoice | S19, S21 | Lines, payments, dunning, actions | `Table.money`, `StateMachine`, `Timeline`, `MoneyInput`, `Modal`, `DescriptionList` |
| 36 | `/print/tenants/{id}/invoices/{iid}` | Print invoice | S19 | The document | `Text`, `DescriptionList`, `Table` |
| 37 | `/tenants/{id}/billing` | Billing (T) | S19, S20 | Subscription, upcoming invoice, change plan | `DescriptionList`, `Money`, `Table`, `Modal`, `Compare`, `Radio`, `NumberInput`, `Alert` |
| 38 | any | Not found, No access, Organisation closed | S2, S20 | The edges | `StatusPage`, `Button`, `Link` |
| 39 | `/reports/revenue` | Revenue report | E1 (required) | MRR movements | `DateRangePicker`, `Chart` (bar stacked), `Table` (`footerSum`), `ToggleGroup` |
| 40 | `/reports/usage` | Usage report | E1 (required) | Usage per month, top tenants | `DateRangePicker`, `Chart.bar`, `ServerList`, `Select` |
| 41 | `/tenants/{id}/security`, `/mfa/enrol` | Security (T), second-factor enrolment | E2 | A policy that is enforced | `Form`, `Switch`, `TagInput`, `Table`, `CodeBlock`, `PinInput`, `PasswordInput` |
| 42 | `/outbox`, `/tenants/{id}/outbox` | Outbox | E3 | What the customer receives | `ServerList`, `Drawer`, `Markdown`, `Alert.banner` |
| 43 | `/staff`, `/settings/platform`, tab Notes on 7 | Administration | E3 | Staff, platform settings, internal notes | `Table`, `PermissionMatrix` (locked), `Form`, `MarkdownEditor`, `CommentThread`, `ConflictResolver` |
| 44 | `/rollouts` | Rollouts | E4 | Board of staged rollouts with a guard | `Kanban`, `Drawer`, `Progress`, `ConfirmDialog` |
| 45 | `/plans/{id}/edit` | Plan editor | E5 | New price versions | `Form` (`Spec.rows`, `Spec.money`), `Compare`, `ConfirmDialog` |
| 46 | `/events` | Event log | E6 | Every event the platform emitted, with its payload and deliveries | `ServerList`, `FilterBar`, `DateRangePicker`, `Drawer`, `JsonViewer`, `Table` |
| 47 | `/tenants/{id}/security/sso`, `/sso/{slug}` | Single sign-on | E7 | Connection, test, enforce, simulated provider | `Form`, `TextArea`, `Stepper`, `DescriptionList`, `ConfirmDialog` |

Required client routes: 40, of which 38 in S1-S22 (rows 3 and 4 share `/`; rows 31 and
35 have two routes each; row 38 adds none) and two in E1. With every optional slice: 51.

Per screen (layout; states; keyboard; what a practitioner looks for):

1. **Sign in.** One card; below it the demo users in two groups, "Fjordbase staff" and
   "Customer: Nordlys Energi AS", each a row that fills the form. Wrong password keeps the
   email. Throttle message for 429. Already in the stored language and mode. Enter in
   either field submits once (`PasswordInput.onEnter`).
2. **Accept invitation.** No shell: a card with the organisation, the role, who invited,
   and a form (name, password of 10+ characters, repeated). Submit creates the member and
   signs in, landing on `/`. A token that is expired, revoked, used or unknown shows a
   `StatusPage` with the reason and "Ask <inviter> for a new invitation" (unknown says
   only "This link is not valid"). A signed-in person sees "Sign out first".
3. **Dashboard** (staff). Six tiles: MRR in NOK with change against last month; active
   tenants; trials ending within 7 days; overdue amount; webhook success rate 24 h; API
   requests today. Each has its own endpoint, `Remote` and retry, and `Stat.onClick`
   opens the matching filtered list. Charts: MRR 12 months stacked by plan; signups and
   churn per month; deliveries by outcome 14 days; overdue amount by dunning step.
   `Chart.onSelect` opens the filtered list. "Needs attention": at most 12 rows from
   `/api/attention`, each a link to where it is fixed. The order of the sections follows
   the staff role (support: attention and webhook health first; billing: overdue first;
   engineer: deliveries and stale flags first). S3 builds four tiles from core tables
   (active tenants, trials ending, members, pending invitations); S22 completes it.
4. **Organisation home** (member). Four meters (API calls, events, storage, seats) with
   "Projected 112 % by 31 Dec" as text under each; the upcoming invoice amount and date
   with a link to Billing; "Needs your attention" rows (keys expiring within 14 days,
   disabled endpoints, invitations pending for more than 3 days, an overdue invoice);
   a setup checklist for a new tenant (invite a colleague, create a key, add an endpoint)
   with a `Progress`, so the empty tenant from the wizard looks intentional. Rows the
   role cannot act on are left out. Until S22 a member lands on the tenant overview.
5. **Tenants.** Columns name + slug, status, plan, country, seats, MRR (`Table.money`),
   created, last activity. Filters status, plan, country, region, tag, created (date),
   MRR (number). Quick pills: Trials ending, Past due, Enterprise. Saved views: the
   person's own on the server, and three shared, locked views from the server ("Trials
   ending this week", "Suspended", "Enterprise in Norway"). Bulk across pages: add tag,
   remove tag, export. (Suspending is never a bulk action.) Row menu: open, edit, view as
   owner. Empty after filters offers "Clear filters". Server CSV export. `/` focuses the
   search, `n` opens New tenant.
6. **New tenant.** Steps Organisation (name, slug with availability check
   `Form.awaiting`/`answered`, country, organisation number masked for NO/SE/DK/FI, VAT
   id for other countries, address with `MaskedInput.norwegianPostalCode` for NO,
   industry), Plan (plan cards as `Radio` with the price in the tenant's currency from
   `plan_prices`, interval, seats, trial days; currency fixed to NOK for Norway), First
   owner (name, email), Review (everything; from S19 also the first invoice estimate).
   One POST; a 422 returns to the step that owns the field (`Form.rejected`, recipe 5).
7. **Tenant overview.** Header: name, status badge, plan, slug; actions by permission in
   a `SplitButton` (Edit; Suspend; Reactivate; Cancel now; Restore; View as owner). Body:
   for staff the lifecycle `StateMachine` with the allowed events as buttons; stats
   (members, MRR; S12 adds API requests in the last 7 days; S19 adds open invoices);
   facts including address and VAT id; "Recent activity" `Timeline` from the audit trail
   (S4). A suspended tenant shows an `Alert` with the cause, the reason and who did it.
8. **Edit tenant.** Name, billing email, country, organisation number or VAT id, address,
   timezone, tags, theme. Saves with `version`; a 409 opens `ConflictResolver` with
   base, yours, theirs per field; the draft survives. `LeaveGuard` when dirty.
9. **Members.** Columns name + email with avatar, role, status, second factor, last seen,
   joined. Filters role, status, second factor, last seen (date). Bulk across pages
   (`ServerList.target`, with the unticked rows excepted): change role, deactivate,
   export. The last active Owner cannot be deactivated or demoted: 409 `lastOwner`,
   shown on the dialog. Server CSV export.
10. **Member.** Facts; a role `Select` that saves at once, with a toast whose Undo sends
    the previous role with the new version; "Effective access" (S7): the member's
    permissions by group in an `Accordion`, each marked "from Developer" or "own";
    sessions with device, IP, last seen and revoke; the member's audit trail. Actions:
    Deactivate, Reactivate, Revoke sessions, and from S8 View as (dialog: reason
    required, 15/30/60 minutes, read-only or with writes).
11. **Invitations.** Status pills; columns email, role, invited by, sent, expires in
    (relative), status. Row actions: Copy link (a dialog with the accept link in a
    read-only `TextInput`; the link is only available right after create or resend,
    because the server stores a hash), Resend (disabled with the reason after 5 sends),
    Revoke (sent at once; the toast's Undo calls restore within 60 seconds). Empty:
    "Nobody is waiting. Invite members".
12. **Invite members.** Rows of email + role (`Spec.rows`, add row; several addresses
    pasted into the first field are split into rows). The server answers all row
    problems at once (`invitations.2.email`: already has an account / already invited).
    Shows seats left on the plan and what an extra seat costs (`plan_prices.seat_minor`).
    After sending, the page lists the new invitations with their links.
13. **Roles and permissions.** The matrix: columns system roles (locked) then custom
    roles; rows 31 permissions in 8 groups; filter box; unsaved cells marked; Save and
    Discard in the toolbar; `LeaveGuard`. Save first asks the server for the impact
    (`POST T/roles/matrix/impact`) and opens a `ConfirmDialog` whose
    `ConfirmDialog.consequences` list, per change, the role, the permission and how many
    members are affected, and warnings ("Nobody but Owner would hold Manage webhooks").
    A change that removes `role.manage` from the signed-in member's own role is dropped
    in the page's `CellsChanged` branch with an `Alert` above the matrix; a save the
    server refuses keeps the unsaved marks and shows the server's message in the same
    `Alert` (the matrix has no per-cell error). "New role" opens a dialog (name, base).
14. **Role.** Rename, description, base role; "Compare with" another role in `Compare`
    with `onlyDifferences`; the role's members as the Members list pre-filtered by the
    role, with the bulk "Change role…" of screen 9; "Add members" opens a `Drawer` with a
    `MultiSelect` (`serverSearch`, 25 hits per query) and Save. Delete is refused while
    members hold the role (409 `roleInUse` with the count and a link).
15. **Support access.** For the tenant's Owner (`security.manage`): the current state
    ("Fjordbase support can view your organisation until 21 Dec 14:00" / "Off"), Grant
    for 24 hours, 7 days, or until revoked, Revoke now (ends a running session with
    `accessRevoked`). Below: past support sessions (who, when, how long, the reason,
    writes made). Staff see the page read-only with a line saying only the customer can
    change it.
16. **Support sessions** (staff). List with staff member, member, tenant, reason, mode,
    start, duration, writes, state; filters staff, tenant, active, date. A row opens a
    `Drawer` with the audit rows written during the session; End now for a running one.
17. **Audit log.** Columns time, actor (with an actor-kind `Badge`: person, staff, API
    key, system), action, entity, tenant. Filters entity, action, actor kind, user,
    tenant, IP, date range, text; pill "On behalf of" (impersonated only). A row opens a
    `Drawer`: `Diff.fields` of the change, IP, device, idempotency key, "as <member>"
    when impersonated, and links "All from this session" and "All from this IP". Saved
    views. Server CSV export (`audit.export`).
18. **Audit (T).** `AuditLog` with `onLoadMore` over the tenant's entries (actor text
    "Ingrid Solberg as Ola Hansen" for an impersonated one), and "Export CSV" for
    `org.audit`.
19. **Search.** A field and results by kind with counts; an exact identifier (section 6)
    is a "Go to" row first. The same data as the palette.
20. **Profile.** Name (a route form); "Your sessions" with device, IP, last seen, "this
    session" marked, Revoke on the others.
21. **Appearance.** Language, mode (light, dark, system), density, theme (ten), times in
    the browser's zone or UTC; a preview card that follows the choice at once. Saved to
    the server and `localStorage`.
22. **API keys.** Client-mode table (a tenant has at most 50 active keys): name, prefix
    `ck_live_a1b2c3d4…9f3d`, environment, scopes as tags, status, created, expires, last
    used (relative, with IP). Pills: Active, Expiring soon, Never used, Revoked. Rotate
    (choose 0, 1, 24 or 72 hours of overlap; the new secret once); Revoke (type the
    key's name). A row opens a `Drawer` with the facts, the scopes, requests per day for
    7 days (S12) and the trail. "Check a key": paste a value, learn which key it is.
    Empty state explains what a key is for.
23. **New API key.** Name, environment, scopes, expiry (never, 30, 90, 365 days, a date),
    allowed IPs. After save the page becomes "Copy your key now": the secret in a
    `CodeBlock` and a read-only field, a `curl` line against this server's `/v1/whoami`
    (S12), and "I have stored this key", which enables Done. Leaving before that asks
    for confirmation. Reload shows the list; the secret is gone for good.
24. **API requests.** Columns time, method and path, status, duration, key, IP, request
    id. Filters key, status class, date (within 7 days). A row opens a `Drawer` with the
    request line, the key, the response body as `JsonViewer`, and for a refusal what the
    code means and what to do ("The key was revoked on 3 Dec by Kari Nordmann").
25. **Flags.** Columns key, name, audience, kind, tags, owner, production (on/off +
    served percentage), staging, updated, badges "stale" and "differs" (staging and
    production snapshots differ). Filters state per environment, audience, tag, owner,
    stale, differs. New flag dialog: key (slug, uniqueness checked while typing), name,
    audience, kind, variations.
26. **Flag.** Environment tabs. Per environment: master switch (needs a comment in
    production); ordered rules, each a card with a `RuleBuilder`, the server's match
    count, and what it serves (a variation or a percentage split); the fallthrough: a
    `Slider` for a two-variation flag, one `NumberInput` per variation otherwise, and
    one `Progress` bar per variation (value = its share, labelled with its name) under
    it; the off variation. Save bar: what the change does to exposure ("118 → 301
    tenants: adds 183, removes 0"), comment, Save; undo/redo before save (`History`).
    Side panel "Try it": pick a tenant, see variation, reason, bucket. "Compare
    environments" (`Diff.json` of the two snapshots) and "Copy targeting from staging"
    (S15). Overrides table (S15). Tab History: versions with JSON diff and "Revert to
    this" (S15). S13 ships the page read-only (each rule as `Rule.describe` text) with
    Try it; S14 makes it editable.
27. **Features.** A member sees only flags with audience `customer`, as two lists
    "Included in your plan" and "Not included (available on Scale)", from the production
    evaluation, with no reason and no bucket, and a link to Change plan. Staff (not
    impersonating) see every non-archived flag evaluated for the tenant in the chosen
    environment with variation, reason and bucket, and "Add override".
28. **Webhook endpoints.** URL, description, events (count or "all"), status, success
    rate 7 days as `Progress`, last delivery. A disabled endpoint carries its reason
    ("Disabled automatically after 72 hours of failures"). New and edit are a `Drawer`
    form: URL, description, event types as a checkbox `Tree` by group, and, labelled
    "Demo", how the simulated receiver answers.
29. **Endpoint.** Tabs Overview (deliveries by outcome 14 days, facts, signing secret
    `whsec_…ab12` with Roll, Enable/Disable, "Send test event": a dialog with a `Select`
    of the endpoint's subscribed types and the example payload in a `JsonViewer`, then
    the attempt's code and duration) and Deliveries (the list of screen 30 scoped to the
    endpoint, with bulk resend).
30. **Delivery log.** Columns time, event type, tenant, endpoint host, status, HTTP code,
    attempts, duration, next attempt. Filters status, event type, tenant, endpoint, HTTP
    code class, date range. `Table.expandedRow` lists the attempts. Bulk resend of the
    selection or of all matching minus the unticked (capped at 1 000; the dialog says
    how many). Server CSV. Saved views.
31. **Delivery.** `Splitter`: left the attempts as a `Timeline` (code, duration, error,
    automatic or manual, the next scheduled time); right tabs Request (headers in a
    `CodeBlock`; the server sends them as an ordered list with `Console-Signature` last
    and the client highlights that line with `CodeBlock.highlightLines [ n ]`; body in
    `JsonViewer`; a "Raw" view in a `CodeBlock` with `download`), Response (code, body),
    Event (id, type, time). Resend button; the result is a new attempt in the timeline.
32. **Plans.** `CardList` of five plans with price per currency (a currency `Select`),
    limits, and included features (the customer flags' names); "Compare" opens `Compare`
    over all plans; usage tiers per metric in a table; "Price history" lists the
    versions of each plan with their effective dates and how many subscriptions are on
    each (from S19); a calculator "What does 1 200 000 calls cost?" that runs
    `Pricing.elm` and agrees with the server's preview. Read-only (the editor is E5).
33. **Usage.** Period control: this month, last month, last 30 days (daily lines, inside
    the 62 days kept), last 12 months (monthly bars from `usage_monthly`; the chart
    title says "per month"). Four `Chart.meter` (value = used as a percentage of
    included, `Chart.range 0 120`, thresholds 80 Success, 100 Warning, 120 Danger) with
    the projection as a text line under each; a line per metric with a dashed
    "Included in plan" series; "Requests by weekday and hour, last 7 days" heat map from
    `api_requests`; "By API key" table (7 days). Over quota on Free shows the hard-cap
    `Alert` and "Change plan". CSV export.
34. **Invoices.** Number, tenant, issued, due, status, net, VAT, total, remaining
    (`Table.money`); filters status, currency, date range, tenant, overdue. A line above
    the table gives the matching totals per currency (from the server). CSV. From S21
    "Run billing" for `billing.run`.
35. **Invoice.** Lines; VAT line with its note; balance applied; payments; credit notes;
    the dunning `StateMachine` and a `Timeline` of attempts with the failure explained
    ("Card declined: ask the customer to contact their bank"). Actions (S21, staff):
    Record payment, Retry, Credit note (at most total minus earlier credit notes; the
    dialog says how much goes to the unpaid remainder and how much to the credit
    balance), Void. A member sees the same page without actions, through the tenant route.
36. **Print invoice.** Seller block (name, address, organisation number with MVA), buyer
    block (name, address, organisation number or VAT id), invoice number, dates, period,
    payment reference, lines, VAT with its note, total, in the invoice's language.
    COMMON 1.19.
37. **Billing.** Current plan, interval, seats, next invoice date, payment method ("Visa
    ending 4242" or "Invoice by email"; no card entry anywhere), credit balance;
    "Upcoming invoice" with the lines so far, usage priced to date; the tenant's
    invoices; history of plan and seat changes. S20 adds: Change plan (`Compare` of
    current and target, interval and seats; the dialog states "Applies now" or "Applies
    on 1 Jan" before the server's preview line by line); a scheduled change with "Cancel
    change"; Cancel at period end and Resume; for staff Extend trial and, labelled
    "Demo", how the next payment attempt answers.
38. **Edges.** Not found and No access as `StatusPage` inside the shell (No access names
    the permission). Organisation closed (S20): the closing date, when the data is
    removed, three CSV downloads (members, invoices, audit) for `org.update`, and for
    `billing.cancel` holders "Restore organisation".
39. **Revenue report (E1, required).** A `DateRangePicker` snapped to whole months (at
    most 24, default the last 12) and a `ToggleGroup` for NOK-converted or per currency.
    MRR movements (new, expansion, contraction, churn, reactivation) as a stacked bar,
    and a table with one row per month and the same numbers, opening and closing MRR and
    a `footerSum` row; the footer, the chart's total and the API's `total` are the same
    figure. Below: the per-currency table and the exchange rates used. CSV of the table.
    States: skeleton for chart and table; empty ("No subscriptions in this range" with
    "Last 12 months"); failed with retry and the old range kept; No access without
    `report.read`. The closing MRR of the current month equals the dashboard's MRR tile:
    a practitioner checks exactly that.
40. **Usage report (E1, required).** Metric (`Select` over the three usage metrics of
    section 3: API calls, events delivered, storage in GB) and a month range; total per month as bars; clicking a bar (or the month
    `Select`) chooses the month for the `ServerList` below: tenants by quantity with plan,
    included quantity, share of the month's total and an over-quota `Badge`; a row opens
    the tenant's Usage screen (33). CSV of the list. Same states as 39; the list keeps
    its query in the address. The month's total above the list equals the bar's value.
41. **Security (E2).** Sections saved separately: password (minimum length as a whole
    number 8-32), second factor (require switch, grace days, and the impact line from
    the server), sessions (lifetime and idle minutes), allowed IP ranges, domains. Each
    rule is enforced (E2). The enrolment page shows the secret once and takes six digits
    in a `PinInput`.
42. **Outbox (E3).** Every message the product would send, with a banner "Simulated:
    nothing is sent"; a row opens the rendered text.
43. **Administration (E3).** Staff list with invite, role and deactivate, and the staff
    role table as a locked `PermissionMatrix`; platform settings (seller details, dunning
    days as rows, message templates in a `MarkdownEditor` with a preview filled from a
    sample invoice); internal notes on a tenant as a `CommentThread`.
44. **Rollouts (E4).** Columns Draft, 1 %, 10 %, 25 %, 50 %, 100 %, Ended; rules in E4.
45. **Plan editor (E5).** A price change is a new version with an effective date.
46. **Event log (E6).** The event stream as a `ServerList` (type, tenant and range
    filters); a row opens a `Drawer` with the payload in a `JsonViewer` and the event's
    deliveries, each a link to the delivery inspector (31). There is no separate
    attention queue: the dashboard's attention list (S22) is the one place for open
    items.
47. **Single sign-on (E7).** Connection, test, enforce, with a simulated identity
    provider page so that Enforce has an effect.

## 5. Signature features

**F1. Flag targeting that explains itself.** Behaviour: an environment of a flag is
evaluated for a tenant in this order: flag archived or environment off → off variation
(reason `off`); an override for the tenant (`override`); the rules top to bottom, first
match serves its variation or its percentage split (`rule`, with the rule's number and
the bucket); else the fallthrough (`fallthrough`, with the bucket). Data: `flag_envs`,
`flag_overrides`, `flag_versions` (section 3). Server rule: a rule is the JSON of
`Rule.encode (Rule.settled fields rule)`; `flagrule.go` translates it to a SQL `WHERE`
over `tenants`. The whitelist has ten fields, each restricted in the client with
`Rule.withOperators` to exactly what the translator handles:

| Field | Kind | Operators (encoded key) | SQL |
|---|---|---|---|
| `plan`, `country`, `region`, `status`, `industry` | choice | `is`, `isNot`, `anyOf`, `noneOf` | `col = ?`, `col <> ?`, `col IN (…)`, `col NOT IN (…)` |
| `tag` | choice (choices from `GET /api/tenants/tags`) | `is`, `isNot`, `anyOf`, `noneOf` | `tags LIKE '%,' \|\| ? \|\| ',%'` per value, joined with OR / AND NOT |
| `seats`, `mrrNok` | number | `is`, `isNot`, `lt`, `lte`, `gt`, `gte`, `between` | comparisons; `mrrNok` values are multiplied by 100 and compared with `mrr_nok_minor` |
| `createdOn` | date | `before`, `after`, `onOrBefore`, `onOrAfter`, `inLastDays`, `moreThanDaysAgo` | on `substr(created_at, 1, 10)`; the relative ones use `c.now()` |
| `slug` | text | `is`, `startsWith`, `contains` | `=`, `LIKE ? ESCAPE '\'` on the lower-cased, trimmed value (slugs are ASCII lower case) |

Number values are parsed in Go with a port of the rule `Rule.parseNumber` documents
("12.5", "12,5", "1 000"; a value it would refuse is 422). Groups: `combinator` all or
any, `not`, at most depth 3 and 20 conditions per rule. Any other field, operator or
shape is 422 on `rules.<n>.rule`. `TestRuleToSQLEveryOperator` is a table with one row
per field and operator, written before the translator. One translation serves three
uses: the match count (`SELECT COUNT(*)`), the evaluation of one tenant
(`... AND id = ?`), and the exposure count (matching ids, bucketed in Go). Every save
needs the `version`, writes a `flag_versions` snapshot and the snapshot's hash, and in
production needs a comment and `flag.publish`. Customer flags: a flag with audience
`customer` is an entitlement; its first rule is a plan rule; `plans.features` lists such
flag keys, so the plan comparison, the Features page and the evaluator cannot disagree
(`TestPlanFeaturesAreCustomerFlags`). UI: `RuleBuilder` per rule with
`RuleBuilder.matchCount` fed by `POST /api/flags/match-count` (ticketed, asked when the
rule settles), `Rule.describe` as the rule's one-line summary when collapsed, `Sortable`
to order rules, "Try it" panel, History with `Diff.json`, Compare environments and Copy
targeting from staging (the staging rules, fallthrough and off variation become an
unsaved production draft, one `History` step; overrides are not copied). Feasible: the
module doc gives the encoded rule format and `bareField` for server-side fields.

**F2. Sticky percentage rollout.** Behaviour: the fallthrough (or a rule) serves a
percentage; a tenant is in when its bucket is under the percentage (section 3), so
raising the percentage only adds tenants and lowering only removes. Before saving, the
editor asks `POST .../exposure-diff` with the draft and shows "118 → 301 tenants: adds
183, removes 0"; a draft that removes tenants shows the number in a warning tone. Server:
`exposure` returns counts per variation; `exposure-diff` evaluates every tenant under
the stored and the draft configuration and returns before, after, added, removed. Go
property test `TestBucketMonotonicAndFair`: monotonic for every seeded flag salt and p in
0..99 (the set at p is a subset of the set at p+1); fair for the fixed salt `test-salt`
and 10 000 synthetic slugs `t-<n>`: the share at 50 % is within 48-52 % and at 10 %
within 9-11 %. UI: `Slider` (two variations) or weights as `NumberInput`s with the sum
rule (`Split.elm`), one `Progress` per variation, the diff line in the save bar. The
staged board on top of this (stages, soak time, a health guard) is E4.

**F3. Custom roles that are enforced, verified by impersonation.** Behaviour: a tenant
admin edits the matrix; the save says whom it affects; the next request of every member
with that role obeys it. Support checks the result with "View as", if the customer has
granted support access. Server rules: section 2; plus a tenant must keep one active
Owner; a person cannot remove `role.manage` from their own role; impersonation needs a
reason of 10+ characters, lasts 15, 30 or 60 minutes, ends by itself (checked on every
request with `c.now()`), is refused when `support_access_until` is NULL or past (409
`supportAccessDisabled`) and for a deactivated member, and cannot be nested; revoking
support access ends a running session. Every audit row written while impersonating
carries the staff user as actor and the member in `on_behalf_of`; the tenant's Owners
get a notification when a session starts (from S10). UI: `PermissionMatrix` with `saved`
and `unsavedChanges`, the impact dialog; the banner is `AppShell.banner`, which takes
any Html: a `Layout` stack of `Alert`s with `Alert.banner` (impersonation: who, as whom,
minutes left from `Settings.now`, Stop; below it, when they apply, suspended tenant and
maintenance); on start and stop the client drops every page model, reloads the session
and goes to the tenant overview; the theme becomes the tenant's.

**F4. Secrets shown once; keys that authenticate.** Behaviour: screens 22-24. Data:
`api_keys` holds SHA-256 of the secret, the 16-character prefix and the last four;
`api_requests`. Server rules: the secret is `ck_<env>_<8 base62>_<32 base62>` from
`s.random` (crypto/rand; tests inject a fixed reader); it appears in the create and
rotate answers only, and those two answers are excluded from the idempotency store's
replay body (a replay answers 409 `secretAlreadyShown` with the key's id, never the
secret); rotate makes a new key row, marks the old one `rotating` with `grace_ends_at`,
and the clock revokes it; revoke is final; an expired key cannot be extended;
`POST T/api-keys/check` hashes the pasted value and answers the key's name, status and
scopes or `unknownKey`, in constant shape. The API: `GET /v1/whoami` (any scope) and
`GET /v1/documents` (scope `documents.read`; a fixed list of three documents per
tenant). Checks in order: no or malformed bearer or unknown key → 401 `invalidKey` (not
logged: no tenant is known); revoked or expired → 401 `keyRevoked` / `keyExpired`; a
rotating key works until `grace_ends_at`; IP not in the allow-list → 403 `ipNotAllowed`;
tenant suspended or closed → 403 `tenantSuspended`; over a hard cap (from S18) → 429
`quotaExceeded`; scope missing → 403 `insufficientScope`. Every request with a known key
writes an `api_requests` row with the outcome, sets `last_used_at`/`last_used_ip` (at
most once a minute) and, from S18, adds one to `api_calls`. Requests through `/v1` are
not audited; key create, rotate and revoke are, with the key prefix as the target. The
same shown-once rule is used for webhook signing secrets. UI: `CodeBlock`, read-only
`TextInput`, the acknowledgement `Checkbox`, `LeaveGuard`, the request log.

**F5. Webhook deliveries with retries you can read.** Behaviour: an event fans out to
the tenant's enabled endpoints that subscribe to its type; each delivery has at most 6
attempts (section 3). An endpoint whose attempts all failed for 72 hours (and at least
20 of them) is disabled with a reason, an audit row and a notification; a `410 Gone`
disables it at once. Nothing leaves the machine: `deliver.go` has
`attempt(endpoint, delivery, now, rng)`, which simulates the receiver from
`sim_behaviour` (healthy: 200 in 60-400 ms; flaky: 30 % 500; slow: half time out at
10 000 ms; down: `connection refused`; gone: 410) and writes the attempt with
`signed_at` and the signature
`t=<unix>,v1=<hex HMAC-SHA256(secret, t + "." + body)>` (two `v1` values while an old
secret is still valid). The ticker runs due deliveries; "Resend" and "Send test event"
run one attempt inside the request and return it. A test event has a type chosen from
the endpoint's subscribed types and `event_types.example` as its payload. The README and
the endpoint form say plainly that the receiver is simulated. UI: screens 28-31.

**F6. Exact subscription billing.** Behaviour: section 3's money rules: upgrades prorate
to the day and apply now; downgrades are scheduled; usage above the included quantity is
priced in graduated tiers, in arrears per month; Norwegian VAT; credit notes with a
credit balance; dunning with retries, suspension and recovery; the upcoming invoice is
always visible. Server rules: `billing.go` has pure functions `priceUsage`, `prorate`,
`vatFor`, `priceInvoice(subscription, prices, tiers, usage, period, balance) → lines`
used by the seed, the bill run, the preview and the upcoming invoice, so all four agree;
`POST T/subscription/change` runs preview and write in one transaction and refuses when
the preview the client confirmed (`previewTotalMinor`, `effect`) differs from the
recomputed one (409 `previewChanged`, with the new preview); the bill run is idempotent
by the unique index on `(subscription_id, period_start)` for `reason = 'period'`.
Invariants tested over the seed and after the 300 simulated steps: section 3's four, and
every invoice's lines sum to its net; no subscription has two period invoices for a
period; the list copies on `tenants` match the subscription. UI: `Money` everywhere
(`Table.money`, `Money.totals`, `Money.toString`), `MoneyInput` for credit notes and
payments, `Compare`, `StateMachine` for dunning, the print invoice.

## 6. Server

Layout, flags, wrappers, idempotency, audit, errors, lists, export, headers: COMMON
1.2-1.19, with the deviations of section 2 (`query` routes, the bearer on `/v1`). Area
files: `tenants.go`, `members.go`, `invitations.go`, `roles.go`, `impersonation.go`,
`apikeys.go`, `v1.go`, `flags.go`, `flagrule.go`, `webhooks.go`, `deliver.go`,
`deliveries.go`, `plans.go`, `usage.go`, `billing.go` (pure functions), `invoices.go`,
`subscriptions.go`, `dashboard.go`, `search.go`, `notifications.go`, `savedviews.go`,
`reports.go` (E1); optional: `security.go`, `outbox.go`, `staff.go`, `settings.go`,
`rollouts.go`, `events.go`, `sso.go`.

Two more server flags than COMMON 1.2. `--poll-ms` (default 10000) is returned in
`GET /api/session` as `pollMs`; the client uses it for the changes poll, and the browser
case C16 starts its server with `--poll-ms 1000`. `--fault <path>` is for tests only: it
makes that one API path answer 500 with a Problem body, for the browser's error cases.
The server refuses to start with `--fault` unless `--demo` is also given (exit code 2
and the line "--fault needs --demo" on stderr; `TestFaultFlagNeedsDemo`), so a
production start can never carry it. The README's flag table lists it as "test only,
needs --demo".

Routes. "T/" stands for `/api/tenants/{tenant}/`. Scope: P platform, T tenant, S signed
in, O open (section 2). Kind: R read, W write (needs an Idempotency-Key, is audited, is
idempotent by that key), Q query (a POST that only reads). All lists follow COMMON 1.12.

| Method and path | Scope, kind | Permission | Slice | What it validates or does |
|---|---|---|---|---|
| `GET /api/health` | O R | - | S1 | COMMON 1.7 |
| `POST /api/session`, `GET /api/demo-users` | O | - | S1 | COMMON 1.5; demo users only with `--demo` |
| `POST /api/session/switch` | O | - | S3 | only with `--demo`; `email` must be one of the eight demo users; signs in as that user |
| `GET /api/session`, `DELETE /api/session` | S R, S W | - | S1 | section 2's answer; sign-out ends an impersonation |
| `PUT /api/preferences` | S W | - | S1 | keys `locale`, `mode`, `density` (COMMON 1.14), `theme` (one of the ten theme keys), `zone` (`browser` or `utc`); unknown key or value 422 |
| `GET /api/permissions` | S R | - | S1 | the tenant permission catalogue with groups, and the system roles' cells |
| `GET /api/plans`, `GET /api/plans/{id}` | S R | - | S1, S18 | plans with current prices and limits; S18 adds tiers, features, price history |
| `PUT /api/profile`, `GET /api/profile/sessions`, `DELETE /api/profile/sessions/{id}` | S W, S R, S W | - | S3 | name 1-120; not the current session |
| `GET /api/saved-views/{list}`, `PUT` the same | S R, S W | - | S4 | list name from a fixed set; the answer is the person's views followed by the shared views of that list (Go constants; the client marks them `SavedViews.asShared |> SavedViews.asLocked`); PUT stores only the person's own, JSON under 64 KiB |
| `GET /api/changes?since=` | S R | - | S9 | COMMON 1.17; a member gets only entities of the own tenant |
| `GET /api/notifications`, `POST /api/notifications/read` | S R, S W | - | S10 | own rows; ids or `all` |
| `GET /api/search?q=` | S R | - | S10 | 2+ characters; exact resolvers first, then at most 8 per kind where a word of the name starts with the text; only kinds and tenants the caller may read |
| `GET /api/event-types` | S R | - | S16 | the 18 types with group, description, example |
| `GET /api/tenants`, `GET /api/tenants/export.csv` | P R | `tenant.read` | S1, S4 | filters status, plan, country, region, tag, industry, `from`/`to` on created, `mrrMin`, `mrrMax`; sorts name, status, plan, seats, mrr, created, lastActivity |
| `GET /api/tenants/tags`, `GET /api/tenants/options?q=` | P R | `tenant.read` | S4, S13 | distinct tags; id, name, slug of at most 25 tenants for pickers |
| `POST /api/tenants` | P W | `tenant.create` | S5 | name 2-120, slug `[a-z0-9-]{3,40}` unique, country, org number check digit for NO, `vat_id` format for the six listed countries, address, currency (NOK for NO), plan exists and is not archived, seats ≥ 1, trial 0-60 days, owner email not in use; creates the tenant and the owner invitation in one transaction and returns the accept link. **S19 extends it** to insert the subscription and return the first-invoice estimate |
| `GET /api/tenants/slug-available` | P R | `tenant.create` | S5 | `{available, suggestion}` |
| `POST /api/tenants/{id}/transition` | P W | `tenant.transition` | S4 | `event` one of `activate`, `suspend`, `reactivate`, `cancel`, `restore`, allowed from the current status (section 3); reason 10+ characters for suspend and cancel; cancel needs `confirm` equal to the slug; reactivate takes `override` |
| `POST /api/tenants/bulk` | P W | `tenant.update` | S4 | target (below); action `addTag` or `removeTag`; at most 500 rows; answers per-id results |
| `GET /api/dashboard/{tile}` | P R | `report.read` | S3-S22 | S3: `tenants`, `trials`, `members`, `invitations`; S12: `requests`; S16: `webhooks`; S21: `mrr`, `overdue`; S22: the four series and the page that shows all six tiles; the answer of each is cached in memory keyed by the latest audit id, so a change invalidates it |
| `GET /api/attention` | P R | `report.read` | S22 | open items computed by query, at most 12 per kind: endpoint disabled, payment failed at dunning step n, trial ends within 3 days, quota reached, key expiring, VAT id missing |
| `GET T/` | T R | `org.read` | S1 | the tenant with counts, the caller's tenant permissions; S4 adds the trail; a closed tenant answers only name, status, `closedAt`, `deleteAfter` to a member |
| `PUT T/` | T W | `org.update` | S4 | version; 409 `conflict` with `current`; theme key; tags `[a-z0-9-]`, at most 12; address and VAT rules as create |
| `GET T/home` | T R | `org.read` | S22 | meters, upcoming invoice, attention rows the caller may act on, checklist |
| `GET T/members`, `GET T/members/{id}` | T R | `member.read` | S1 | filters role, status, mfa, `from`/`to` on last seen; detail has sessions and trail; S7 adds effective permissions |
| `GET T/members/export.csv`, `GET T/members/options?q=` | T R | `member.read` | S5, S7 | CSV; id, name, email of at most 25 active members for pickers |
| `PUT T/members/{id}` | T W | `member.update` | S5 | version; name; role belongs to the tenant or is a system role; 409 `lastOwner` |
| `POST T/members/{id}/deactivate`, `/reactivate`, `DELETE T/members/{id}/sessions` | T W | `member.deactivate`, `member.update`, `session.revoke` | S5 | `lastOwner`; not yourself; reactivate checks seats |
| `POST T/members/bulk` | T W | `member.update` / `member.deactivate` (by action) | S5 | target (below); action `setRole`, `deactivate`; skips and reports the last Owner |
| `GET T/invitations` | T R | `member.read` | S6 | filter status; expiry is applied on read |
| `POST T/invitations` | T W | `member.invite` | S6 | 1-50 rows; per row: email form, no account with the address anywhere, no pending invitation, role exists; seats left; all or nothing with `invitations.<n>.<field>`; answers each invitation with its accept link |
| `POST T/invitations/{id}/resend`, `DELETE T/invitations/{id}`, `POST T/invitations/{id}/restore` | T W | `invitation.resend`, `invitation.revoke`, `invitation.revoke` | S6 | state rules of section 3; resend answers the new link |
| `GET /api/invitations/accept/{token}`, `POST` the same | O | - | S6 | GET: organisation, role, inviter, or the state `expired`/`revoked`/`accepted`/`unknown`; POST: name 1-120, password 10+ characters (E2: the tenant's policy), creates the member, marks accepted, signs in; one transaction; the write is exempt from the Idempotency-Key like sign-in, and a second POST answers 409 `invitationUsed` |
| `GET T/roles`, `GET T/roles/matrix`, `GET T/roles/{id}` | T R | `role.read` | S7 | roles with member counts; cells with own and inherited access |
| `PUT T/roles/matrix` | T W | `role.manage` | S7 | `changes: [{roleId, permission, access: granted\|denied\|inherit}]` with each role's version; system roles refused; own `role.manage` kept (422 with a message naming role and permission); unknown permission 422 |
| `POST T/roles/matrix/impact` | T Q | `role.manage` | S7 | the unsaved changes; answers per change `{role, permission, membersAffected}` and warnings |
| `POST T/roles`, `PUT T/roles/{id}`, `DELETE T/roles/{id}` | T W | `role.manage` | S7 | name unique in the tenant; base is a system role; `roleInUse` |
| `GET T/support-access`, `PUT T/support-access` | T R, T W | `security.read`, `security.manage` | S8 | `until`: `off`, `24h`, `7d`, `open`; refused for staff who are not impersonating (403 `customerOnly`) and blocked while impersonating; switching off ends a running session; the GET lists past support sessions |
| `POST /api/impersonations` | P W | `impersonate.start` (`impersonate.write` for mode write) | S8 | rules of F3 |
| `DELETE /api/impersonations/current` | S W | - | S8 | ends the caller's impersonation; always allowed |
| `GET /api/impersonations`, `GET /api/impersonations/{id}`, `POST /api/impersonations/{id}/end` | P R, P R, P W | `audit.read`, `audit.read`, `impersonate.start` | S8 | filters staff, tenant, active, date; detail lists the session's audit rows |
| `GET /api/audit`, `GET /api/audit/{id}`, `GET /api/audit/export.csv` | P R | `audit.read`, `audit.read`, `audit.export` | S9 | filters entity, action, actorKind, user, tenant, ip, `impersonated`, date range, `q` |
| `GET T/audit`, `GET T/audit/export.csv` | T R | `org.audit` | S9 | the tenant's rows; the export is audited |
| `GET T/api-keys`, `GET T/api-keys/{id}` | T R | `apikey.read` | S11 | never the hash; S12 adds requests per day for 7 days |
| `POST T/api-keys` | T W | `apikey.create` | S11 | name 1-80 unique among active keys; env; 1+ scopes from the catalogue (`documents.read`, `documents.write`, `events.read`, `webhooks.manage`, `usage.read`); expiry in the future; IPs are valid CIDR, at most 20; at most 50 active keys |
| `PUT T/api-keys/{id}`, `POST T/api-keys/{id}/rotate`, `POST T/api-keys/{id}/revoke` | T W | `apikey.create`, `apikey.rotate`, `apikey.revoke` | S11 | version; rename only; grace 0, 1, 24 or 72; revoke needs `confirm` equal to the name; state rules |
| `POST T/api-keys/check` | T Q | `apikey.read` | S11 | body at most 200 bytes; nothing of it is stored or logged |
| `GET T/api-requests`, `GET T/api-requests/{id}` | T R | `apikey.read` | S12 | filters key, statusClass, `from`/`to` |
| `GET /v1/whoami`, `GET /v1/documents` | O (bearer) | key scope | S12 | F4 |
| `GET /api/flags`, `GET /api/flags/{key}`, `GET /api/flags/key-available` | P R | `flag.read` | S13 | filters state per env, audience, tag, owner, stale, differs, archived |
| `POST /api/flags`, `PUT /api/flags/{key}`, `POST /api/flags/{key}/archive`, `/restore` | P W | `flag.write` | S13 | key `[a-z0-9-]{3,60}` unique; boolean has exactly two variations, string 2-6 with unique keys; `flagStillServing` |
| `GET /api/flags/{key}/environments/{env}` | P R | `flag.read` | S13 | the environment with its version |
| `POST /api/flags/match-count` | P Q | `flag.read` | S13 | a rule; answers `{count, total}` |
| `GET /api/flags/{key}/environments/{env}/evaluate?tenant=`, `GET …/exposure` | P R | `flag.read` | S13 | `{variation, reason, ruleIndex, bucket}`; counts per variation |
| `PUT /api/flags/{key}/environments/{env}`, `POST …/toggle` | P W | `flag.write` (staging) or `flag.publish` (production) | S14 | version; every rule translates (F1); a split's weights are whole numbers summing to 100; variations exist; at most 20 rules; comment 5+ characters in production |
| `POST /api/flags/{key}/environments/{env}/exposure-diff` | P Q | `flag.read` | S14 | a draft environment; answers before, after, added, removed |
| `GET …/overrides`; `PUT`, `DELETE …/overrides/{tenant}` | P R; P W | `flag.read`; as the environment | S15 | tenant exists; note at most 200 |
| `POST /api/flags/{key}/environments/{env}/overrides/bulk` | P W | as the environment | S15 | tenants target (below, at most 500), variation, note; comment in production; answers per-tenant results |
| `GET …/versions`; `POST …/versions/{n}/revert` | P R; P W | `flag.read`; as the environment | S15 | makes a new version equal to n |
| `GET /api/flags/evaluate-all?tenant=&env=` | P R | `flag.read` | S15 | every non-archived flag evaluated for the tenant, with reasons (the staff view of screen 27) |
| `GET T/features` | T R | `entitlement.read` | S15 | only flags with audience `customer`, production: `{key, name, included, availableOn}`; no reason, no bucket |
| `GET T/webhooks`, `GET T/webhooks/{id}`, `GET T/webhooks/{id}/health` | T R | `webhook.read` | S16, S17 | health = per-day outcome counts, 14 days |
| `POST T/webhooks`, `PUT T/webhooks/{id}`, `DELETE T/webhooks/{id}`, `POST …/enable`, `…/disable` | T W | `webhook.manage` | S16 | URL is `https://` (or `http://localhost`), at most 500 characters, unique per tenant; event types exist; at most 20 endpoints; `sim_behaviour` from the list |
| `POST T/webhooks/{id}/roll-secret`, `POST T/webhooks/{id}/test` | T W | `webhook.secret`, `webhook.manage` | S16 | overlap 0 or 24 hours; `type` is one of the endpoint's subscribed types; creates the event and runs one attempt |
| `GET /api/deliveries`, `/export.csv`, `GET /api/deliveries/{id}` | P R | `delivery.read` | S17 | filters status, type, tenant, endpoint, codeClass (accepted only together with tenant, endpoint or status), date; detail has event, attempts, the ordered request headers |
| `POST /api/deliveries/{id}/resend`, `POST /api/deliveries/bulk-resend` | P W | `delivery.resend` | S17 | endpoint enabled and tenant not suspended; bulk target (below) at most 1 000, answers counts by outcome |
| `GET T/deliveries`, `GET T/deliveries/{id}`, `POST T/deliveries/{id}/resend`, `POST T/deliveries/bulk-resend` | T R, T R, T W, T W | `webhook.read`, `webhook.read`, `webhook.resend`, `webhook.resend` | S17 | the same handlers with `AND tenant_id = ?`; filter endpoint for the Endpoint page |
| `POST /api/plans/price-preview` | S Q | - | S18 | metric, quantity, currency, plan → priced tier lines |
| `GET T/usage/summary`, `/series`, `/heatmap`, `/by-key`, `GET T/usage/export.csv` | T R | `usage.read` (`usage.export` for the CSV) | S18 | `period` one of `thisMonth`, `lastMonth`, `last30`, `last12`; the series answers `granularity: day\|month`; the heat map is 7 x 24 counts from `api_requests` |
| `GET /api/invoices`, `/export.csv`, `GET /api/invoices/{id}` | P R | `invoice.read` | S19 | filters status, currency, tenant, overdue, date; the list answer adds `totals: [{currency, netMinor, totalMinor, remainingMinor}]` |
| `GET T/subscription`, `GET T/billing/upcoming` | T R | `billing.read` | S19 | subscription with pending change, payment method, credit balance; upcoming lines with a scheduled change applied, or `{none: ends\|free, on}` when the bill run will make no invoice |
| `GET T/invoices`, `GET T/invoices/{id}` | T R | `billing.invoices` | S19 | the tenant's invoices; one invoice (also what the print route reads) |
| `POST T/subscription/preview-change` | T Q | `billing.changePlan` | S20 | plan, interval, seats → `{effect: now\|scheduled, effectiveOn, lines, totalMinor}` |
| `POST T/subscription/change`, `POST T/subscription/cancel-change` | T W | `billing.changePlan` | S20 | F6; `previewChanged`; seats ≥ active members |
| `POST T/subscription/cancel`, `/resume`, `POST T/restore` | T W | `billing.cancel` | S20 | cancel at period end; resume before it; restore a closed tenant |
| `GET T/closure/members.csv`, `/invoices.csv`, `/audit.csv` | T R | `org.update` | S20 | only for a closed tenant; audited |
| `POST /api/tenants/{id}/subscription/extend-trial`, `PUT /api/tenants/{id}/subscription/payment-sim` | P W | `subscription.manage` | S20, S21 | days 1-30, reason, at most two extensions; sim one of four |
| `POST /api/tenants/extend-trials` | P W | `subscription.manage` | S20 | target (below), days, reason; skips and reports tenants not in trial or at the limit |
| `POST /api/invoices/{id}/pay`, `/retry`, `/void`, `/credit-notes` | P W | `invoice.manage` | S21 | pay: amount > 0 and ≤ remaining; retry: uses `payment_sim`; void only when nothing is paid; credit: amount ≤ total - credited, reason 5+ characters |
| `POST /api/billing/run` | P W | `billing.run` | S21 | `through` not in the future; answers created, skipped, changes applied |
| `GET /api/reports/revenue`, `GET /api/reports/revenue.csv` | P R | `report.read` | E1 | `from`, `to` as `YYYY-MM`, `from` ≤ `to`, at most 24 months, not after the current month; `currency` `nok` or `each`; answers months with opening, new, expansion, contraction, churn, reactivation, closing, and `total` |
| `GET /api/reports/usage`, `GET /api/reports/usage/tenants`, `GET /api/reports/usage/tenants.csv` | P R | `report.read` | E1 | `metric` one of `api_calls`, `events_delivered`, `storage_gb`; the same range rules; `tenants` takes `month` and the list contract (sort `quantity`, `share`, `name`; filter `overQuota`, `plan`) |
| Optional slices | | | E2-E7 | named in each E slice |

Bulk targets. Every bulk body carries either `{ "ids": [...] }` or
`{ "matching": { <the list's query parameters> }, "except": [ids] }`, which is what
`ServerList.target` gives (`Picked` or `Matching { query, rule, except }`). The server
builds the same `listSpec` as the list, adds `AND id NOT IN (...)`, refuses more than
500 exceptions (422) and more rows than the route's cap (422 with the count).
`TestBulkMatchingWithExcept` covers it once; every bulk route reuses `bulkTarget()`.

Validation reaches the form as COMMON 1.11 says: `fields` keyed by the request's JSON
names, rows as `invitations.2.email`, `rules.1.rule`; `Api.toSubmission` turns them into
`Submission.Rejected`; `Spec.serverKey` where a form key differs. State refusals are 409
with their own code (`lastOwner`, `roleInUse`, `tenantSuspended`, `tenantClosed`,
`previewChanged`, `flagStillServing`, `supportAccessDisabled`, `secretAlreadyShown`,
`cannotRestore`, `invitationUsed`, `trialLimit`) and are shown on the dialog or as an
`Alert` in the form, translated in `Copy` by code. A 409 has no "Try again"
(`Remote.isRetryable` is false for a conflict).

List to SQL: `Api.listUrl` maps `ServerList.Request` to COMMON 1.12 parameters. Filter
chips come from the request's `Rule` through `Rule.valuesOf fields "<id>" request.rule`;
number and date chips map to `mrrMin`/`mrrMax` and `from`/`to`. Only "all of" chips are
supported by lists (the filter bar's own limit); the full `Rule` JSON is used only by
flags (F1).

Optimistic concurrency with `ConflictResolver`: tenant edit (the showcase; E3 adds
platform settings, E2 the security policy). Version check with a plain reload prompt:
member, role, API key, endpoint, subscription, flag environment (a flag conflict shows
the other person's comment and a JSON diff against the draft, since merging rules field
by field is not meaningful).

Undo. One pattern: the write is sent at once and Undo is a compensating request
(`Toast.action`): a role change sends the previous role with the new version; an
invitation revoke calls restore. No request is ever delayed to make room for an undo.

Simulated activity (COMMON 1.17): `ticker.go` holds a registry
(`steps = append(steps, step{weight, fn})`), so a slice adds steps without editing the
loop. Steps and the slice that adds each: member sign-in, invitation accepted, expiry
sweeps for invitations and impersonations (S9); API request through the `/v1` handler's
function, key expiry and grace end, deletion of requests older than 7 days (S12); a new
event with its deliveries, due delivery attempts, old-secret expiry (S16); usage sample
for an active tenant, which may cross 80 or 100 % and raise the alert and a
notification (S18); payment attempt on an open invoice past a retry day, trial sweep,
period-end sweep (S21). All through the handlers' own functions, audited as "System".
`TestSimulate300StepsKeepsInvariants` advances `now` by 30 minutes per step (150 hours
in all) and asserts the invariants of the areas that exist, and from S16 that at least
one delivery reached `failed` and one endpoint was auto-disabled, and from S21 that one
invoice changed dunning step. Client: `/api/changes` every `pollMs` while the tab is
visible; dashboard tiles, the delivery log, the request log, usage and the notification
bell refresh.

Search (S10, extended by later slices): before the prefix search the server tries exact
resolvers and puts a "Go to" result first. Each is added by the slice that owns the
kind, with one case in `TestSearchExactIdentifiers`: tenant slug, 9-digit organisation
number, email of a member or staff user (S10); `ck_` prefix of 16 characters, `req_` id
(S11, S12); `evt_` and `dlv_` ids, `whsec_` last four (S16, S17); `INV-`/`CN-` number
(S19). A `ck_` value longer than 40 characters is never looked up, stored or logged: the
answer is the hint "Looks like a full key: use Check a key on the API keys page".
Prefix search covers tenants (name, slug), members (name, email), flags (key, name).

Export and print: server CSV for tenants, members, audit (platform and tenant),
deliveries, invoices, usage; `Table.exportCsv` on API keys and plans; the print route
for the invoice.

Budgets: COMMON 2.6. Console adds: flag match count under 50 ms; evaluation of all 60
flags for one tenant under 100 ms; exposure-diff under 200 ms; delivery log page 1 with
a tenant filter under 100 ms; every dashboard tile under 300 ms uncached (MRR series
from `mrr_monthly`, never from invoices).

## 7. Cross-cutting

- Languages: COMMON 1.13. Server messages through `c.say`. Event type names, permission
  names, failure codes and audit actions are codes translated in `Copy/*.elm`. Seed text
  is English. From S4 on, every slice adds one failing request per new area file to
  `TestServerMessagesNorwegian`, and from S10 on extends the browser case N1.
- Appearance: one preferences object with five keys: `locale`, `mode`, `density`
  (written by `Settings.encodePreferences`, read by `Settings.preferencesDecoder`) plus
  `theme` and `zone`, which the app adds and reads by hand (the encoder writes three
  keys). Stored per user, returned by `GET /api/session`, kept in `localStorage` as
  `console.preferences`. A member session uses the tenant's theme when it has one.
- Time zone: the browser's zone (`Time.here`) or UTC, by `zone`; `Settings.withZone`.
  Audit, delivery and request timestamps carry the zone in the column header.
- Keyboard: Ctrl/Cmd+K palette; `?` help; `g` then `d` dashboard, `t` tenants, `f` flags,
  `w` deliveries, `i` invoices, `a` audit, `s` settings, and from E1 `r` the revenue
  report (`Shortcut.sequence`); `n` new
  record on a list; `/` focuses the list's search; `e` edit on a detail page; `Esc`
  closes. The palette holds: navigation by permission; actions by permission (New
  tenant, New flag, Invite members, New API key, Stop impersonating, Switch language,
  Toggle dark, and with `--demo` Switch demo user); `CommandPalette.remote` sections
  from `/api/search`; recent records (kept in the model). Enter on an exact "Go to" hit
  navigates at once. `ShortcutHelp` lists the same `Shortcut` list. A member's palette
  has only the own organisation's entries.
- Saved views: tenants, audit, deliveries, invoices. Notifications: `NotificationCenter`
  in a `Drawer` opened from a bell that carries the unread count
  (`Indicator.count [ Indicator.max 99, Indicator.ariaLabel … ] unread bellButton`);
  kinds: impersonation started (S10), key expiring (S12),
  endpoint disabled (S16), quota reached (S18), payment failed, trial ending, trial
  moved to Free (S21); read state on the server.
- Audit: `/audit` for staff, the Audit tab for a tenant, a trail on every detail page
  (`Ui.trail`, S9).
- Unsaved changes: `LeaveGuard` on every route form, the matrix and the flag editor.
- Errors: 401 → sign-in, the route and any open draft kept; 403 → No access or a disabled
  control with the permission; 404 → Not found in the shell; 409 → section 6; 422 → the
  form; 429 → the sign-in message, and for `/v1` the request log; 500 and offline →
  `ErrorState` with retry, old rows kept. The browser's error cases get their 500 from
  the test-only server flag `--fault <path>`, which the server refuses without `--demo`
  and the README lists (section 6).
- Accessibility and width: COMMON 2.4 and 2.8; floor 390 px; tables scroll inside their
  own container; the matrix gets `maxHeight` and scrolls on its own.

## 8. Klar coverage

97 exposed modules in the required slices (96 in S1-S22, `ToggleGroup` in E1), 104 with the optional ones
(the plan template's aim is 45 or more; COMMON sets no module number). Console is the best showcase
of the ones in bold.

| Module | Where |
|---|---|
| `Klar`, `Settings`, `Locale`, `Theme` | Main; **Appearance** (all ten themes, three modes, three densities, zone) |
| `Layout`, `Card`, `Text`, `Icon` (+ `Icon.Developer`, `Icon.Business`) | everywhere |
| `AppShell`, `SideNav`, `PageHeader`, `Breadcrumbs`, `Tabs` | frame with stacked banners; tenant sub-navigation; flag environments |
| `Button`, `SplitButton`, `Menu`, `Link`, `Kbd` | actions; row menus; shortcut hints |
| `Badge`, `Tag`, `Alert`, `Skeleton`, `Progress`, `EmptyState`, `ErrorState`, `StatusPage` | statuses; scopes and tags; banners; split shares, endpoint success, checklist; edges |
| `Remote`, `RemoteView`, `Format`, `Ids`, `Search`, `Shortcut` | every page; palette highlighting |
| **`Form`, `Form.Spec`, `Form.Layout`, `Form.Submission`**, `Form.Check`, `Validate`, `Field` | 11 forms: wizard, rows, masked, tags, async check, drawer forms; elm-test round trips |
| `TextInput`, `PasswordInput`, `NumberInput`, `TagInput`, `MaskedInput`, `Checkbox`, `Switch`, `Radio`, `SegmentedControl`, `Slider` | forms; shown-once secret; flag fallthrough percentage; appearance |
| **`Money`**, `MoneyInput` | plans, invoices, proration preview, credit notes, per-currency totals |
| `Select`, `MultiSelect`, `Tree` | pickers with server search; scopes; add members; event types |
| `Date`, `DatePicker`, `DateRangePicker` | key expiry; log ranges; billing periods |
| **`ServerList`**, `Table`, `FilterBar`, `SavedViews`, `BulkBar`, `ListItem`, `CardList` | nine server lists; client tables; attention rows; plans |
| **`Rule`, `RuleBuilder`**, `Sortable`, `History` | flag targeting |
| **`PermissionMatrix`**, `Compare` | tenant roles; role, plan and plan-change comparison |
| `Modal`, `Drawer`, `ConfirmDialog`, `Toast`, `Tooltip`, `Overlay` | dialogs; undo; help on permissions |
| `CommandPalette`, `ShortcutHelp`, `LeaveGuard`, `NotificationCenter`, `Indicator` | cross-cutting; `Indicator.count` on the notification bell |
| `ToggleGroup` | revenue report: NOK-converted or per currency (E1) |
| **`JsonViewer`, `CodeBlock`**, `Splitter`, `Timeline` | delivery, request and event detail; secrets; samples |
| **`AuditLog`**, `Diff`, `ConflictResolver` | trails; audit drawer; flag history and environment compare; tenant edit |
| `Stat`, `Chart` (line, bar, combo, meter, heatmap, sparkline), `Avatar`, `DescriptionList`, `Accordion`, `StateMachine` | dashboard, home, usage; facts; effective access; lifecycles |
| Optional: `PinInput` (E2), `Markdown`, `MarkdownEditor`, `CommentThread` (E3), `Kanban` (E4), `Stepper`, `TextArea` (E7) | as named |

Not used on purpose: `Transfer` (it filters only the options it was given, in the
client; a tenant can have 2 400 members), `UploadQueue`/`FileDrop` (the import is
dropped), `ApprovalFlow` (change requests are dropped), `WorkQueue` (the dashboard's
attention list already holds the open items, so a second queue page would show the same
rows; INDEX 3.1 names the apps that showcase it).

Library gaps (each: what, the line for HANDOFF-B.md, the fallback so no slice waits):

1. No clipboard. Request: none (a decided non-goal). Fallback: `CodeBlock` + a read-only
   `TextInput` + the acknowledgement checkbox.
2. `AuditLog.entry.actor` is one string. Request: "console: an audit entry with a second
   actor line (on behalf of) or a badge". Fallback: actor text "Ingrid Solberg as Ola
   Hansen" and `withDetail`.
3. A percentage split over several variations has no control and no multi-part bar
   (`Progress.segments` only cuts one bar into equal steps of one tone). Request:
   "console: a weights control (n named shares summing to 100) and a bar with several
   named parts". Fallback: one `NumberInput` per variation with a form rule on the sum,
   one `Progress.view [ Progress.value pct, Progress.label name, Progress.showValue ]`
   per variation in a `Layout` stack; a `Slider` for the two-variation case.
4. `PermissionMatrix` has no per-cell error and no hook to refuse a change. Request:
   "console: mark one cell as refused with a message". Fallback: drop the change in the
   page's update and show an `Alert` above the matrix (screen 13).
5. `Chart.line` has no threshold line. Fallback: a constant dashed series (`dashed`)
   named "Included in plan". Request: "console: a reference line on line and bar charts".
6. `Chart.meter` shows one value. Fallback: the projection as text under the meter. Not
   a request.
7. `JsonViewer` has no search and no copy. Fallback: a "Raw" view with `CodeBlock` and
   `CodeBlock.download`. Request: "console: find-in-JSON for payloads over a screen long".
8. `Form` does not bind `Tree`, `PermissionMatrix`, `Slider` or `MultiSelect` with server
   search as field kinds. Fallback: keep their state beside the form and report problems
   with `Form.outside` (sheet 2.5).
9. `Transfer` has no server search. Request: "console: Transfer over a remote source
   (search callback, counts)". Fallback: the Role page's list and drawer (screen 14).
10. `CodeBlock.highlightLines` takes line numbers only. Fallback: the server orders the
    headers. Not a request.

## 9. Tests

Go (111 named test functions, 108 of them run with `-short`; names are the contract, the lane may add more). Every
test uses `harness_test.go` (S1): the small seed is built once per test process into a
temp file (`sync.Once`); `newTestServer(t)` copies that file (and `-wal` if present)
into `t.TempDir()` and opens it; `newEmptyServer(t)` gives an unseeded database;
`pbkdf2Rounds = 1000`; no test seeds on its own except the `TestSeed*` ones. The harness
records every route pattern requested, for `TestEveryRouteIsHit`.

- S1: `TestMigrateFreshAndAgain`, `TestSeedDeterministic`, `TestSeedAreasAreIndependent`,
  `TestSeedAnchors`, `TestSeedEdgeCases`, `TestSeedOrgNumbersValid`,
  `TestSignInAndThrottle`, `TestDeactivatedUserSessionEnds`,
  `TestEveryWriteNeedsItsPermission`, `TestMemberCannotReachOtherTenant`,
  `TestOpenRoutesAreListed`, `TestEveryRouteIsHit`, `TestCustomRoleInheritsAndOverrides`,
  `TestIdempotencyReplayReuseMissing`, `TestListInjectionAndUnknownSort`,
  `TestSecurityHeaders`, `TestFaultFlagNeedsDemo` (the flag parser refuses `--fault`
  without `--demo`; with both, that path answers 500 and every other path is untouched).
- S3: `TestDashboardTilesCore`, `TestProfileAndOwnSessions`, `TestDemoSwitchOnlyWithDemo`.
- S4: `TestTenantConflictReturnsCurrent`, `TestTenantTransitions` (table of every pair),
  `TestBulkMatchingWithExcept`, `TestCsvExportGuardAndCount`,
  `TestSavedViewsSharedAndOwn`, `TestServerMessagesNorwegian` (grows with each area).
- S5: `TestCreateTenantWizardAtomic`, `TestVatIdFormats`, `TestLastOwnerKept`,
  `TestMemberRoleChangeAndUndo`.
- S6: `TestInvitationRowsAllOrNothing`, `TestInvitationStates`,
  `TestInvitationRestoreWindow`, `TestAcceptInvitationStates`.
- S7: `TestMatrixSaveAndSelfLockout`, `TestMatrixImpact`, `TestRoleInUse`.
- S8: `TestImpersonationRules` (reason, expiry by clock, read-only, queries allowed, the
  blocked list, stop and sign-out succeed in read mode, no nesting),
  `TestImpersonatedWritesAuditBothActors`, `TestSupportAccessWindow`.
- S9: `TestAuditListFiltersAndIndex`, `TestTenantAuditExportScoped`, `TestChangesSince`,
  `TestSimulate300StepsKeepsInvariants` (grows with each area).
- S10: `TestNotificationsOwnRows`, `TestSearchRespectsScope`,
  `TestSearchExactIdentifiers` (grows).
- S11: `TestApiKeySecretOnce` (greps every table's text columns for the secret),
  `TestApiKeyRotateGrace`, `TestApiKeyCheckConstantShape`, `TestApiKeyLimitsAndNames`.
- S12: `TestV1AuthOutcomes` (one row per refusal of F4), `TestV1RequestLogged`,
  `TestApiRequestsScoped`.
- S13: `TestRuleToSQLEveryOperator`, `TestRuleRejectsUnknownField`,
  `TestRuleNumberAndTextNormalised`, `TestEvaluateOrder` (off, override, rule,
  fallthrough), `TestBucketMonotonicAndFair`, `TestFlagCreateRules`,
  `TestPlanFeaturesAreCustomerFlags`.
- S14: `TestFlagSaveNeedsCommentInProduction`, `TestFlagEnvConflict`, `TestExposureDiff`,
  `TestSplitWeights`.
- S15: `TestFlagOverrides`, `TestFlagVersionsAndRevert`, `TestFeaturesHideInternalFlags`,
  `TestFlagsDifferFilter`.
- S16: `TestDeliveryBackoffAndExhaustion`, `TestEndpointAutoDisable`,
  `TestSignatureVerifies`, `TestEndpointRules`, `TestTestEventUsesType`.
- S17: `TestResendAddsManualAttempt`, `TestBulkResendCap`, `TestDeliveryTwinsScoped`,
  `TestDeliveryDetailHeadersOrdered`.
- S18: `TestPriceUsageVectors` (the eight shared vectors), `TestUsageMonthlyEqualsDaily`,
  `TestUsageThresholdAlertOnce`, `TestUsageGranularity`, `TestV1HardCap`.
- S19: `TestProrateVectors`, `TestAddMonthsClamped`, `TestVatByCountry`,
  `TestInvoiceNumbersGapless`, `TestBillingInvariantsOnSeed`,
  `TestListCopiesMatchSubscription`, `TestInvoiceTwinScoped`.
- S20: `TestChangePlanPreviewMatchesWrite`, `TestPreviewChanged409`,
  `TestDowngradeIsScheduled`, `TestExtendTrialRules`, `TestTenantClosedRules`,
  `TestSuspendedTenantRules`.
- S21: `TestCreditNoteLimit`, `TestCreditOnPaidInvoiceGoesToBalance`,
  `TestDunningSchedule`, `TestDunningRecovery`, `TestBillRunIdempotent`,
  `TestTrialSweep`, `TestPaymentSim`.
- S22: `TestDashboardAgreesWithSources`, `TestAttentionKinds`, `TestOrgHome`.
- E1: `TestRevenueMovementsSumToDelta` (closing = opening + movements for every month
  of the small seed, and the last closing equals the `mrr` tile),
  `TestReportUsageTotals` (the month total equals the sum of the tenant rows and of
  `usage_monthly`; range and metric refusals are 422).
- With the full seed, skipped by `-short`, written in S9 and extended by every slice
  that adds a server list, run only by the orchestrator: `TestListBudgets`,
  `TestDefaultListsUseIndexes`, `TestFullSeedTimeAndSize`.

Elm (`tests/`, from S4; 25+ cases): `RouteTest` (round trip of every route; every slice
adds its routes), `ApiTest` (`listUrl`, `toSubmission`), `PricingTest` (the eight
vectors, the tier boundary; S18), `FormsTest` (`Form.Check.roundTrip` for the tenant,
API key and endpoint forms), `SplitTest` (weights to cumulative ranges and the sum rule;
S14).

Browser (`scripts/browser.test.mjs`, split by area after 600 lines into
`browser-<area>.test.mjs`). The 16 common cases of COMMON 4.3 bound to Console, with the
slice that adds each: C1, C3 (S2); C2, C4 on Tenants, C9, C10 (S3); C6 on Edit tenant
with Jonas changing the billing email through `api`, C7 on the edit save (two fast
presses write one audit row), C12, C13 (the edit draft survives a lost session), C15's
CSV part (S4); C5 through the wizard (S5); C8 as Sindre and as Emma (S7); C16 (S9: the
"Pending invitations" tile drops when the ticker accepts one; server started with
`--simulate --simulate-interval 300ms --poll-ms 1000`); C11, C14 (S10); C15's print part
(S19). Journeys:

- J1 Invite and accept (S6): as Kari add three rows, one already has an account → the
  error is on row 2; fix, send; the list shows two more pending and the API total rose
  by two; open one accept link signed out, set a password, land signed in as the new
  member; the API shows the invitation accepted.
- J2 Roles bite (S7): as Kari untick "Create API keys" for Integrations; the dialog's
  member count equals the impact API's; save; as Ola a direct POST of a key answers 403
  (from S11 the "New key" button is absent too).
- J3 View as (S8): as Ingrid start a session as Ola with a reason; banner visible; a
  write is refused with the read-only message; Stop works; the audit API has a row with
  both names.
- J16 Member scope (S8): as Kari, another tenant's address shows Not found; the sidebar
  has no platform entries; `/audit` shows No access.
- J17 Support access (S8): as Kari switch it off; as Ingrid "View as" is refused with
  the message that the customer has not granted access; Kari switches it on again.
- K1 Keys only (S10, C11 extended): sign in, `g t`, open a tenant, `e`, change a field,
  save; Ctrl+K, paste a seeded organisation number, Enter lands on that tenant; `?`.
- N1 Norwegian + dark + compact (S10; every later slice adds its main journey): rerun
  C3, C4 and J1 after switching; assert Norwegian headings, a Norwegian server message,
  `kr` amounts with a comma (from S19), and a dark background.
- J4 Key once and used (S11, extended in S12): as Kari create a key; the secret is on
  screen; Done is disabled until the checkbox; after reload the secret text is nowhere
  in the page; "Check a key" recognises it; S12: `fetch` `/v1/whoami` with the secret
  from Node answers 200 and the row appears in API requests.
- J5 Rotate and revoke (S11): rotate with 24 h; the old key shows Rotating; revoke needs
  the name typed; S12: the revoked key's request is logged as 401 `keyRevoked`.
- J7 Try it (S13): evaluation of Vestkyst and of a Starter tenant shows the variation
  and reason the API gives.
- J6 Flag rule (S14): as Marte add a rule "plan is Scale"; the count on screen equals
  the API's; save without a comment is refused in production; with a comment it is
  saved and the version rose.
- J8 Sticky percentage (S14): raise the fallthrough from 10 to 25; the save bar's
  "removes" is 0 and "adds" equals the API's diff; after saving, the exposure API's
  count equals "after".
- J19 Copy from staging (S15): copy, the draft has staging's rule, save with a comment,
  History has the version, the flag no longer shows "differs".
- J18 Features (S15): as Kari the page lists only customer flags and the page text holds
  no internal flag key.
- J9 Resend (S17): open a failed delivery of the seeded disabled endpoint after enabling
  it; Resend; a new attempt with 200 appears; the payload tree opens with the keyboard.
- J10 Bulk resend (S17): filter failed for one endpoint, select all matching, untick
  one, resend; the toast's count equals the API's and is one less than the total.
- J11 Upgrade now (S20): as Jonas preview Growth → Scale; the dialog says "Applies now"
  and its total equals the API's preview; confirm; a new invoice with proration lines
  exists and the tenants list shows Scale.
- J12 Downgrade is scheduled (S20): preview Scale → Starter on a seeded tenant: "Applies
  on <period end>"; confirm; no new invoice; Billing shows the pending change; Cancel
  change removes it.
- J15 Suspend (S20): suspend a tenant with a typed reason; as its owner (through `api`
  with a second session) a webhook write is 409 `tenantSuspended` while the Billing
  request answers 200; the overview shows the reason and who.
- J13 Dunning recovery (S21): open Dunning Demo AS (suspended by dunning, one
  uncollectible invoice); set the payment demo to OK; Retry; the invoice is Paid, the
  tenant Active, and the audit has `tenant.reactivate` by System.
- J14 Credit to balance (S21): credit part of a paid invoice; the dialog says the amount
  goes to the credit balance; Billing shows the balance; the API's balance equals it.
- JE1 Reports agree (E1): as Sindre open Revenue for the last 12 months; the table's
  footer, the chart's total and the API's `total` are equal, and the last closing MRR
  equals the dashboard tile; open Usage, choose API calls and the last full month; the
  first row's quantity equals the API's and the month total equals the bar's value; the
  CSV link answers 200 with as many data rows as the list's total.
- TOUR (S24): section 1's demo script, start to end, as one journey in its own file.

That is 16 common cases, 20 journeys (J1-J19 and JE1), K1, N1 and TOUR. Each optional
slice adds one journey (JE2-JE7).

## 10. Slices

Protocol, ticking and the verify commands: COMMON 3. "Verify" below names only the
focused Go test pattern to use while working (`$GO test ./server -short -run '<pattern>'`);
before reporting, every slice runs the full list of COMMON 3.6, and from S4 on (when
`tests/` and the `test:elm` script exist) also `(cd $APP && npm run test:elm 2>&1 | tail -30)`,
as COMMON 3.6 lists it (never `npx`: it may fetch from the network).

Rules for every slice:

- It adds its texts in both languages; its routes to `Route.elm` and `RouteTest` (from
  S4); its browser cases; from S4 one failing Norwegian request per new area file in
  `TestServerMessagesNorwegian`; from S10 its main journey in N1; from S9 its server
  lists in `TestListBudgets` and `TestDefaultListsUseIndexes`; from S12 its list
  endpoints in `scripts/perf.mjs`. It keeps SPEC.md, README.md and FINDINGS.md in step,
  keeps files under the size limits (Elm 800, Go 600), and touches nothing outside
  `apps/console/` (shared files go in the report under SHARED).
- Every route it registers is hit by a test (`TestEveryRouteIsHit` fails otherwise) and
  passes the two walking tests of section 2. A route is registered only through
  `s.read`, `s.write`, `s.query`.
- A slice that adds a table adds a migration at the end of the list and a seeder for
  its area (section 3) that also creates its anchor records; "extends" lines say which
  earlier function it changes.
- "Needs" lists the slices that must be `[x]` or `[~]`. One lane owns the directory, so
  slices run one per run in the listed order.
- Size: each slice is planned at 1 300-2 200 new lines. "Cut first" names what the lane
  leaves out, in order, if minute 55 arrives: it marks the slice `[~]` with "left: …",
  and the next run finishes the leftovers before it takes a new slice. That size is
  above what one lane-run reliably lands (INDEX 5.1 expects a second run for about one
  slice in four), so the plan budgets six such completion runs on top of the 25
  required slices: 31 lane-runs, against the 35 of INDEX 5.3.
- The clock (the orchestrator owns it; INDEX 5.3 and 5.4). Checkpoints: S12 `[x]` by
  **Wed 16 Dec 22:00** and S22 `[x]` by **Fri 18 Dec 22:00**; on a miss section 12's
  cut order applies. E1 follows S22 and is required. Optional slices E2-E7 are taken in
  order, only after E1 is `[x]`, and only in a run that starts before Sat 19 Dec 18:00.
  **S23 starts no later than Sat 19 Dec 20:00**: the first run that starts at or after
  that time takes S23, whatever is open, and S23 may start earlier when E1 is `[x]` and
  no optional slice can still be started. S24 follows S23 in the first run after the
  orchestrator's performance pass has Console's numbers (the Sat 22:00 or the Sun 08:00
  run, INDEX 5.3), and starts no later than Sun 20 Dec 10:00, which leaves it one
  completion run before the last lanes start at Sun 18:00.

- [x] S1 B5 1e392fa: (orchestrator: go test -short ok in 18.0 s with lanes running, gofmt clean, check-text clean, FINDINGS.md written from the lane report) 12 routes, 33 Go test functions (all 17 named), -short run 11.0 s, SPEC/README documents; left: FINDINGS.md (the Write was refused, text is in the lane report), coverage number, full-seed run. Model: sonnet. Needs: nothing.
  Goal: a running, tested Go server with the two-scope authorisation, tenants, members
  and plans.
  Server: copy `go.mod`/`go.sum` from `apps/ledger`. `main.go` (COMMON's flags plus
  `--poll-ms` and the test-only `--fault`, which is refused unless `--demo` is given:
  section 6), `store.go` (migration 1: every table under
  "Migration 1" in section 3; `nextNumber`), `http.go` (`Problem`, `Ctx`, the `read`,
  `write`, `query` wrappers, the tenant-state check, headers), `routes.go` (rows with
  `kind` and `scope`), `list.go`, `auth.go` (staff map, staff-to-tenant map, tenant
  permissions from `role_permissions` with the base role, `require`, `requireTenant`,
  sessions with `last_seen_at`), `audit.go` (with actor kind, IP, user agent,
  on-behalf-of), `messages.go`, `seed.go` + `seed_core.go` + `seed_names.go` (core rows
  and anchors of section 3, both sizes; `applySubscription` in its first form),
  `tenants.go` (list, get), `members.go` (list, get), `plans.go` (list, get), session,
  preferences (five keys), demo-users, health, permissions catalogue.
  `harness_test.go` as section 9 says (seed once per process, copy per test, route-hit
  recorder). `SPEC.md` first (product, roles, screens with state `planned`, data model:
  taken from this plan), `README.md`, `FINDINGS.md`, `.gitignore`, `scripts/run.mjs`,
  and `package.json` with `test` and `verify` both `node scripts/run.mjs --test` (the
  Elm build, elm-test and browser steps join the chain in S2 and S4).
  Client: none.
  Files: `server/*.go` as named, the four documents, `scripts/run.mjs`, `package.json`.
  Done when: (1) `GET /api/health` answers `{"status":"ok","app":"console","schema":1}`;
  (2) sign-in works for the eight demo users and `GET /api/session` returns `scope`,
  `tenantId`, `pollMs` and the right permission list for Astrid, Sindre, Kari and Ola;
  (3) `GET /api/tenants?status=trial&sort=mrr&dir=desc&page=2` pages and `sort=nope` is
  422; (4) Kari gets 404 on `/api/tenants/2` and 200 on her own; (5) the 17 tests listed
  under S1 in section 9 pass, among them `TestFaultFlagNeedsDemo`, and the README's flag
  table has the row `--fault` "test only, needs --demo"; (6) the small seed takes under 1 s and the whole `-short`
  run under 20 s on an idle machine (both printed by a test); (7) the report asks under
  SHARED for nothing yet (the `apps.json` entry comes with S2).
  Verify: `-run 'TestSeed|TestSignIn|TestEvery|TestMember|TestList|TestOpen|TestFault'`.
  Must not touch: no Elm, no `public/`, no ticker.
  Cut first: `GET /api/plans/{id}`; the 120-character and CSV-guard edge tenants' extra
  asserts (keep the rows).

- [x] S2 7ee84d0 (B8; committed partial: build, klar-lint, gofmt, go test -short ok per lane (138 s); browser file never green: all 7 cases timed out in CDP under the orphan load; the lane also saw the page stop answering after sign-in in two browsers, so the next run must first run it alone and tell a real loop in signedInAs/enter from load; SHARED: apps.json console entry with browserTests still to add; red for INDEX 5.2) B8 L5 lane: done, client shell + Sign in + Tenants list (Elm builds --optimize, klar-lint ok, Main 434 lines), static server + 2 Go tests; left: browser file written (7 cases) but NOT yet green (machine saturated, CDP timeouts), apps.json entry (SHARED). Client shell, sign-in, the Tenants list, first browser cases. Model: sonnet. B9 lane: two real causes found and fixed (no library defect): (1) a synchronous loop after sign-in, Page.Tenants replaceUrl echo -> AppShell address -> enter -> fromQueryString asks again before the first answer -> replaceUrl (page stopped answering CDP for 27 s; after the fix 2 replaceState, 3 requests); (2) session cookie Expires = fixed test clock + 12 h is in the past, browser dropped it, first list request 401 (now MaxAge). Browser file run 2 (output partly overwritten by another lane in the shared scratchpad): filter case green, Tenants search/sort and 401-return cases still time out at ~42 s; left: those two (and confirm C1, demo row, member, C3 alone), go vet and go test -short after the cookie change, apps.json entry (SHARED). **B9 orchestrator: 65218c4 (cookie test updated to Max-Age; go test -short ok 4 s, build, klar-lint); still [~]: browser file not green.** **B11: [x] 720bebe (Opus lane: no app loop left; the test file waited for exact hrefs, a missing input[type=search], startsWith on rows with avatar initials, a RegExp name lost in JSON; browser 7/7, go test -short 9.9 s, klar-lint ok); apps.json entry 5e7207c.**
  Needs: S1.
  Goal: a person can sign in and browse tenants; the browser file exists.
  Server: `public/embed.go` and `--public` (COMMON 1.16); static files and the
  `index.html` fallback for client routes.
  Client: `elm.json`, `public/index.html`, `boot.js`, `print.css` (empty rules), `Main`
  (session as `Checking | SignedOut | SignedIn`, shell, banners slot, toasts, ports),
  `Pages` (one union with model, msg, init, update, view per page, so `Main` stays
  small), `Route`, `Api` (`Failure`, `toProblem`, `toSubmission`, `listUrl` with
  `Rule.valuesOf`), `Api/Session`, `Api/Tenants`, `Context`, `Copy`, `Copy/Tenants`,
  `Ui` (status badges, money cell, page frame, tenant tabs), `Page/SignIn`,
  `Page/Tenants` (`ServerList` with filter bar and the query in the address),
  `Page/NotFound`, `Page/NoAccess`. Sidebar by scope and permission (only entries whose
  page exists). `scripts/server.mjs` with the helper functions of COMMON 4.1 at its top
  (`apps/testkit` does not exist), `scripts/browser.test.mjs` with C1 and C3.
  `package.json` gains `build`, `start`, `test:browser` and `verify` = build + Go tests
  + browser.
  Files: as named; no page for a member yet beyond the shell (Kari sees Not found on
  `/tenants` and her sidebar is empty until S3).
  Done when: (1) `npm run build` and klar-lint are clean; (2) C1 and C3 pass and
  `checkPage` is clean on the two routes; (3) the tenants list address carries search,
  sort and filters and survives reload; (4) a 401 on a list request shows sign-in and
  returns to the same address after sign-in; (5) `Main.elm` is under 600 lines; (6) the
  report asks under SHARED for the `apps.json` entry (elm entry, format `src`, lint,
  verify, the browser file).
  Verify: the build; the browser file.
  Must not touch: no form on `Klar.Form` yet (S4 sets that pattern); no dashboard.
  Cut first: the quick pills on Tenants (S4 adds them anyway).

- [x] S3 2fde3d2 (B12 L9: dashboard tiles, tenant overview, members, profile + own sessions, appearance, demo switch; orchestrator: go test -short ok 7 s, browser 13/13 alone; deviations: Profile uses TextInput+Button not Form, no ConfirmDialog on ending a session, tiles link to unfiltered /tenants, members filter status + second factor only; S4 must add tests/ and test:elm) First pages: dashboard tiles, tenant overview, members, settings. Model:
  sonnet. Needs: S2.
  Goal: staff and members each land on a real page, in both languages, light and dark.
  Server: `GET /api/dashboard/tenants|trials|members|invitations`, `PUT /api/profile`,
  own sessions list and revoke, `POST /api/session/switch` (registered only with
  `--demo`).
  Client: `Page/Dashboard` (four `Stat.remote` tiles, each with retry and
  `Stat.onClick`), `Page/TenantOverview` (facts, stats members and MRR, the lifecycle
  `StateMachine` read-only and for staff only), `Page/Members` (`ServerList`),
  `Page/Profile`, `Page/Appearance` (five preferences, saved to the server and
  `localStorage`, preview card), `Api/Members`, `Copy/Settings`; the user menu with
  "Switch demo user" when the session says `demo`; a member lands on the own tenant's
  overview and sees the own organisation's sidebar.
  Files: as named; extends `Main` (user menu, preference handling), `Ui`.
  Done when: (1) `TestDashboardTilesCore`, `TestProfileAndOwnSessions`,
  `TestDemoSwitchOnlyWithDemo` pass; (2) C2, C4, C9 (on the pages that exist: navigation,
  a heading, the sign-in error from the server in Norwegian, a date) and C10 pass;
  (3) as Kari the sidebar shows only her organisation and `/` lands on her tenant;
  (4) one click in the user menu switches from Ingrid to Kari and every page model is
  dropped; (5) with one tile's endpoint blocked the other three still draw and the
  failed one retries.
  Verify: `-run 'TestDashboard|TestProfile|TestDemoSwitch'`; the browser file.
  Must not touch: charts (S22); no write on a tenant or member.
  Cut first: the preview card; `Stat.onClick` targets.

- [x] S4 872ac20, 760034b, cd775a9, f227851 (orchestrator: elm-test 20, browser 23/23; L22 added saved views, bulk tag on all matching, quick pills, C12, removed the Tenants.shown guard; L27 added the theme field and split the browser file (browser-tenants.test.mjs in apps.json): 19/19 + 4/4. C7 Enter-twice wrote two audit rows once under load: watch for a double-submit race; Main 621) B13 L10: server complete (PUT T/ with 409 current, transition, bulk+bulkTarget, tags, export.csv, saved views, trail; the six S4 Go tests pass), Edit tenant page with Form.Spec + ConflictResolver merge (browser C6 green, 14/14), tests/ RouteTest+ApiTest 20 cases + test:elm in verify. B13 L14: LeaveGuard in Main + C13 + guard case, C7, lifecycle actions (SplitButton, ConfirmDialog reason/typeToConfirm, failure in the dialog), Recent activity Timeline, Tenants export link + C15 CSV, PATTERNS.md; browser 19/19, go -short ok, elm-test 20; left: Tenants SavedViews UI, bulk add/remove tag via ServerList.target (done-when 3, 4), quick pills, C12, theme field on the form, remove the Tenants.shown guard if the list allows. The pattern slice: edit with conflict, lifecycle, saved views, bulk, CSV,
  elm-test. Model: opus (later slices copy this code). Needs: S3.
  Goal: one list + detail + form done completely, as the model for every later slice.
  Server: `PUT T/` (version, 409 with `current`), `POST /api/tenants/{id}/transition`,
  `POST /api/tenants/bulk` with `bulkTarget()`, `GET /api/tenants/tags`,
  `GET /api/tenants/export.csv` (`export.go`), `savedviews.go` (own + shared constants),
  the trail in the tenant answer.
  Client: `Page/TenantEdit` (`Form.Spec`, `Form.submit`/`finish`, `Api.toSubmission`,
  `ConflictResolver`, `LeaveGuard`), lifecycle actions on the overview (`SplitButton`,
  `ConfirmDialog` with `typeToConfirm` for cancel, a reason field for suspend, a failure
  shown in the dialog, the suspended `Alert`), Tenants: `SavedViews` (own on the server,
  shared locked), bulk add tag and remove tag through `ServerList.target`, export link,
  quick pills; "Recent activity" `Timeline`. `tests/` with `RouteTest` and `ApiTest`,
  the `elm.json` test dependency, `test:elm` in `package.json` and in `verify`. Write
  `apps/console/PATTERNS.md` (under 80 lines): where each piece lives and which file to
  copy for a list, a detail page, a route form, a dialog action, a bulk action, a query
  route, a seeder.
  Files: as named; `export.go`, `savedviews.go`, `tests/RouteTest.elm`,
  `tests/ApiTest.elm`.
  Done when: (1) the six tests listed under S4 pass; (2) browser C6 (conflict resolved
  and saved), C7 (two fast presses on Save write one audit row), C12, C13 (the edit
  draft is still there after sign-in) and C15's CSV part pass; (3) a saved view survives
  reload and sign-out, and the three shared views cannot be renamed or deleted;
  (4) "select all matching", untick one, add tag: every matching tenant but that one has
  the tag (asserted through the API); (5) leaving the dirty edit form asks first;
  (6) `elm-test` runs 8+ cases green.
  Verify: `-run 'TestTenant|TestBulk|TestCsv|TestSavedViews|TestServerMessages'`;
  `(cd $APP && npm run test:elm 2>&1 | tail -30)`.
  Must not touch: Members and Invitations writes (S5, S6).
  Cut first: remove-tag; the quick pills; `FormsTest` is not part of this slice.

- [x] S5 db21f2c + f660edd (B14 orchestrator: bulk-bar case and Link.serverFile done; browser 19/19 + 7/7, elm-test 22; bulk Deactivate has no confirm dialog, toast only; since 25 Dec it asks first, with the number of members) (orchestrator: build, elm-test 22, go -short ok, browser 19/19 + 6/6; left: Members bulk-bar browser case, Link.serverFile for the export links; B14 L17: both done, browser-tenants 7/7) B14 L8 lane: done, wizard (4 steps, slug check, plan cards, accept link), member page (role Select + Undo toast, sessions, trail, dialogs), bulk setRole/deactivate + CSV on Members, 5 Go tests + C5 + member case, C6 fixed (unresolved of 2), C7 race fixed in TenantEdit; left: no browser case for the Members bulk UI, Link.serverFile not yet used. New-tenant wizard and the member page. Model: sonnet. Needs: S4.
  Goal: staff can create a tenant; a member can be opened and managed.
  Server: `POST /api/tenants` (tenant + owner invitation, atomic; plan price from
  `plan_prices`; VAT id table; NOK for Norway), slug-available, member
  update/deactivate/reactivate/sessions, member bulk, members export.
  Client: `Page/TenantNew` (four steps, recipe 5, async slug check; the Review step
  shows the plan price and no invoice estimate yet), `Page/Member` (facts, role `Select`
  with the undo toast, sessions with revoke, trail, Deactivate/Reactivate dialogs), bulk
  actions and export on Members.
  Files: `Page/TenantNew.elm`, `Page/Member.elm`, `Copy/Members.elm`; extends
  `tenants.go`, `members.go`, `Page/Members.elm`.
  Done when: (1) the four tests listed under S5 pass; (2) C5 passes (empty form:
  summary and field messages; a taken slug lands on step 1; success: the tenant is in
  the list and in the API, with one pending owner invitation); (3) a role change shows
  an undo toast, Undo restores the previous role and the API agrees; (4) the last
  Owner's deactivate shows the `lastOwner` text in the dialog; (5) a Norwegian tenant
  cannot be created in EUR (422 on `currency`), a Swedish one with a malformed VAT id
  gets the error on that field.
  Verify: `-run 'TestCreateTenant|TestVatId|TestLastOwner|TestMemberRole'`.
  Must not touch: invitations pages (S6); "View as" (S8); effective access (S7).
  Cut first: member bulk deactivate (keep set role); members export.

- [x] S6 f776518 (B16 orchestrator: build, elm-test 25, go -short ok, browser 19/19 + tenants 7/7 + invitations 3/3 alone, invitations file added to apps.json; B16 L8 lane: invitations.go (list/options/create 1-50 rows all or nothing/resend max 5/revoke/restore 60 s), open accept pair with expired/revoked/accepted/unknown, one-transaction accept with session, 4 Go tests, pages Invitations/InviteMembers/AcceptInvitation, J1 + refusal pages + Undo/Resend cases; C6 was not stale (19/19 before any change); left: copy button (Klar has none, HANDOFF-B), invite page has no LeaveGuard, seats left informational only, dashboard pending tile counts expired rows until S9) Invitations and the accept page. Model: sonnet. Needs: S5.
  Goal: a member can invite several people and an invited person can join.
  Server: `invitations.go`: list (expiry on read), create rows (all or nothing; token,
  hash stored, link returned), resend, revoke, restore (60-second window), the open
  accept pair (state check, member creation, sign-in). The wizard's owner invitation
  now goes through the same function.
  Client: `Page/Invitations` (pills, Copy link dialog, Resend, Revoke with Undo),
  `Page/InviteMembers` (`Spec.rows`, paste splitting, row errors, seats left and seat
  price, the result list with links), `Page/AcceptInvitation` (no shell; the four
  refusal states).
  Files: `server/invitations.go`, `invitations_test.go`, the three pages,
  `Api/Invitations.elm`, `Copy/Invitations.elm`.
  Done when: (1) the four tests listed under S6 pass; (2) J1 passes; (3) Undo within 60
  seconds restores a revoked invitation and after 61 seconds (clock moved in the Go
  test) the answer is 409 `cannotRestore`; (4) an expired, a revoked, a used and an
  unknown token each show their own page, and unknown does not say whether the token
  ever existed; (5) the accept POST for an address that got an account in the meantime
  is refused without naming a tenant.
  Verify: `-run 'TestInvitation|TestAccept'`.
  Must not touch: no mail (the outbox is E3; the link is shown on screen).
  Cut first: paste splitting; the seat price line.

- [x] S7 78a5dfb0 (B16 orchestrator: build, elm-test 27, go -short ok, browser 19/19 + tenants 7/7 + invitations 3/3 + roles 5/5 alone, roles file added to apps.json; L14 lane: roles.go (matrix GET/PUT with per-change version, impact query, role CRUD, roleLocked, selfLockout, roleInUse, members/options), effective access on a member, Page/Roles with PermissionMatrix + impact ConfirmDialog + LeaveGuard, Page/Role with Add members drawer, J2, C8 as Emma and Sindre, Support lead on invitation pages; cut: Compare on the Role page, members as a pre-filtered ServerList with bulk Change role (to S8 or later), README Against the bar) Roles and the permission matrix. Model: sonnet. Needs: S6.
  Goal: a tenant admin edits roles, sees the impact, and the server obeys at once.
  Server: `roles.go`: list, get, create, update, delete, matrix get/put, impact (query),
  `GET T/members/options`; effective permissions in the member answer.
  Client: `Page/Roles` (`PermissionMatrix` with `onChange`, `saved`, `unsavedChanges`,
  filter, `LeaveGuard`, the own-`role.manage` guard and `Alert`, the impact
  `ConfirmDialog` with `consequences`, New role dialog), `Page/Role` (form, `Compare`
  with `onlyDifferences`, members list pre-filtered, "Add members" `Drawer` with
  `MultiSelect` `serverSearch` that saves through the members bulk route), "Effective
  access" `Accordion` on the member page. Every write control in the pages of S3-S6 now
  reads `ctx.can`.
  Files: `server/roles.go`, `roles_test.go`, `Page/Roles.elm`, `Page/Role.elm`,
  `Api/Roles.elm`, `Copy/Roles.elm`; extends `Page/Member.elm`.
  Done when: (1) the three tests listed under S7 pass and a matrix save changes what
  `GET /api/session` returns for Ola at his next request; (2) J2 and C8 pass; (3)
  deleting a role in use shows `roleInUse` with the count; (4) the system role columns
  are locked with a reason and a refused save keeps the unsaved marks; (5) the matrix
  page passes `checkPage` and can be operated with keys only (one cell toggled and
  saved in the browser case).
  Verify: `-run 'TestMatrix|TestRole|TestCustomRole|TestEvery'`.
  Must not touch: staff administration (E3).
  Cut first: `Compare` on the Role page; the impact warnings (keep the member counts).

- [x] K1 B20 c395ef67 (orchestrator: gofmt, vet, go -short 3 s, build, all seven browser files green alone; non-test server Go 7832 -> 7140; tenants via klar-go Config.Tenant 5f5f8b78; KLAR-GO GAPs: session metadata, audit actor/tenant override, audit-free change, pre-handler hook): server onto klar-go (BRIEF klar-go 3; one slice, no new feature; the orchestrator gives it when the next slice is a server slice anyway, never with the closing slice)
- [x] S8 3d952399 (B17 orchestrator: build, elm-test 29, go -short ok, browser 19/19 + support 4/4 + tenants 7/7 + invitations 3/3 + roles 5/5 alone; browser-support added to apps.json; L12 lane: migration 2 impersonations, session switch, read/write modes, blocked routes, expiry/consent ends, support-access window, banner, /impersonations; sign-out now sends {}; left: README Against-the-bar numbers) B17 L12 lane: done, all five "Done when" hold (4 Go test functions, browser-support file 4 cases, full -short, elm-test 29, other browser files green); left: README "Against the bar" numbers, add scripts/browser-support.test.mjs to apps.json (orchestrator). Impersonation and support access. Model: sonnet. Needs: S7.
  Goal: support can see the product as a member, with the customer's consent, and every
  trace of it is kept.
  Server: migration `impersonations` and its seeder; start, stop, end by staff, expiry
  on request; the session answer with `actor`; the impersonation rules of section 2 in
  the wrappers; audit `on_behalf_of`; `GET/PUT T/support-access` (customer only), which
  ends a running session; list and detail.
  Client: "View as" dialog on Member and in the tenant's `SplitButton` (as an Owner);
  the banner stack (`AppShell.banner` with a `Layout` stack of `Alert.banner`s) with
  minutes left and Stop; full model reset on start and stop; the tenant's theme while
  impersonating; `Page/SupportAccess`; `Page/Impersonations` (list, detail `Drawer`
  with the session's audit rows, End now).
  Files: `server/impersonation.go`, `impersonation_test.go`, the two pages,
  `Api/Impersonation.elm`, `Copy/Support.elm`; extends `http.go`, `auth.go`, `Main`.
  Done when: (1) the three tests listed under S8 pass; (2) J3, J16 and J17 pass;
  (3) with the clock moved 31 minutes in a Go test the next request is the staff user
  again and an `impersonation.expire` audit row exists; (4) the banner is present on
  every route during a session (the route sweep run as an impersonated Kari); (5) in
  read mode a `query` route answers 200, Stop answers 200, `PUT /api/preferences`
  answers 403 `blockedWhileImpersonating`.
  Verify: `-run 'TestImpersonat|TestSupportAccess'`.
  Must not touch: notifications (S10 adds "support accessed your organisation").
  Cut first: End now by staff; the past-sessions table on Support access.

- [x] S9 812ee1b0 (B18 orchestrator: gofmt, vet, go -short 6.9 s, build, elm-test 31, browser 19/19 + audit 3/3 alone after a drawer-wait fix; full-seed tests not run) B18 L6 lane: done, audit_list.go (audit list/detail/export, tenant audit + export, changes), ticker.go (registry, simulateStep, 4 steps), tile cache; Page/Audit, Page/TenantAudit, Ui.trail, Live poll + toggle; 4 named Go tests + 3 full-seed written (not run); browser-audit file 3 cases incl. C16; left: date range and saved views on Audit, browser-audit.test.mjs to apps.json (orchestrator), full-seed tests unrun. Audit screens, live changes, the ticker. Model: sonnet. Needs: S8.
  Goal: everything done so far can be read back, and the demo moves.
  Server: `GET /api/audit` (+ detail, export), `GET T/audit` (+ export),
  `GET /api/changes`, the dashboard tile cache keyed by the latest audit id,
  `ticker.go` with `simulateStep` and the step registry; first steps: member sign-in,
  invitation accepted, expiry sweeps for invitations and impersonations. The three
  full-seed tests (written, not run by the lane).
  Client: `Page/Audit` (`ServerList`, filters, the "On behalf of" pill, `Drawer` with
  `Diff.fields`, IP, device, the two "all from…" links, saved views, export),
  `Page/TenantAudit` (`AuditLog` with `onLoadMore`, export), a shared `Ui.trail` used by
  the detail pages built so far, the changes poll with the Live mark and pause.
  Files: `server/ticker.go`, `ticker_test.go`, `audit_list.go`, `budget_test.go`, the
  two pages, `Api/Audit.elm`, `Copy/Audit.elm`; extends `Main` (poll), `dashboard.go`.
  Done when: (1) the four tests listed under S9 pass (invariants so far: one active
  Owner per live tenant, no pending invitation past expiry, no running impersonation
  past its end); (2) C16 passes with the Pending invitations tile; (3) the audit list
  filtered "On behalf of" returns the rows of S8's test session; (4) the tenant export
  holds only that tenant's rows and writes an audit row; (5) the default audit query
  plan has no `SCAN` (asserted on the small seed too).
  Verify: `-run 'TestAudit|TestTenantAudit|TestChanges|TestSimulate'`.
  Must not touch: notifications and search (S10).
  Cut first: saved views on Audit; the "all from this IP" link.

- [x] S10 51892e9e + 6cced7bf (B19: Main split 1097 -> 504, build, elm-test 36, browser 19/19 + shell 5/5 for me; the / key and g f/w/i move to the slices that build their screens). B19 orchestrator: 51892e9e (gofmt, vet, go -short 3 s, build, elm-test 36, shell 5/5, tenants 7/7, audit 3/3, browser 18/19 under load: C9 timed out at 40 s, green alone); LEFT: src/Main.elm 1097 lines > 800 (split), the / key and g f/w/i once their screens exist. B19 L12 lane: done, migration 3 notifications + seeder, notifications.go, search.go (3 named Go tests + Norwegian case), Shell/Bell, Shell/Palette, Page/Search, Shortcut set + ShortcutHelp, browser-shell.test.mjs 5 cases (K1, bell, search scope, C14, N1); go -short ok, elm-test 36, browser 19/19 + shell 5/5 + audit 3/3 + support 4/4 alone; left: browser-shell file to apps.json (orchestrator), `/` and g f/w/i keys, staff-email exact hit, Switch demo user in palette, counts per kind, full-seed unrun. Notifications, search, command palette, shortcuts. Model: sonnet. Needs: S9. B19 L20 lane: done, Main.elm 1097 -> 504 lines, split into Shell/Types (95), Shell/Keys (82), Shell/Wiring (352, owns the savePreferences port), Shell/View (151); no behaviour change; build, klar-lint, elm-format, elm-test 36, browser 19/19 and shell 5/5 alone green; left: `/` and g f/w/i keys, S10 items of L12.
  Goal: the shell's services work: the bell, Ctrl+K, `?`, `g` sequences, a search page.
  Server: migration `notifications` and seeder, `notifications.go` with `c.notify`
  (impersonation start now notifies the tenant's Owners), `search.go` (exact resolvers
  for slug, organisation number, email; prefix search for tenants, members; scope
  rules; the full-key hint).
  Client: the bell with `NotificationCenter` in a `Drawer`, `Page/Search`, the palette
  of section 7 with `CommandPalette.remote` (ticketed), the `Shortcut.sequence` set,
  `ShortcutHelp`, recent records. Browser: C11, C14, K1, and N1 over the screens that
  exist.
  Files: `server/notifications.go`, `search.go`, their tests, `Page/Search.elm`,
  `Shell/Palette.elm`, `Shell/Bell.elm`, `Api/Search.elm`; extends `Main`.
  Done when: (1) the three tests listed under S10 pass; (2) C11, C14, K1 and N1 pass;
  (3) starting an impersonation creates a notification that Kari sees after her next
  poll; (4) a pasted organisation number in the palette lands on the tenant with one
  Enter; (5) as Kari the palette and the search return nothing outside her
  organisation; (6) `checkPage` is clean on every route in C3.
  Verify: `-run 'TestNotif|TestSearch'`; the browser file.
  Must not touch: the outbox (E3).
  Cut first: recent records; the Search page's counts per kind.

- [x] S11 8970eee5 (B21 L5: key Drawer, expiry DatePicker, CopyField secret (port copyToClipboard: an allowed deviation from COMMON 1.14, CopyField needs it), Bell unreadCount, FormsTest (elm-test 43), J4 typing, J2 no New key for Ola; all eight browser files green alone; full-seed 6000 keys run moved to the seed timing pass). B20 orchestrator: 4aca56ae (gofmt, vet, go -short 3 s, build, elm-test 38, all eight browser files green alone; apps.json browser-keys); LEFT: key Drawer (facts, scopes, trail), expiry DatePicker, tests/FormsTest.elm, J4 typing the form, J2 no New key for Ola, use Klar.CopyField for the secret (exists since run 32; the lane missed it), Bell.elm NotificationCenter.unreadCount, full-seed run (6000 keys). API keys (F4). Model: sonnet. Needs: S10. B20 lane: server, list, new, Check, rotate, revoke done; left: key Drawer, expiry date choice, FormsTest forms, J4 form typing and J2 button assertion.
  Goal: a member creates, rotates and revokes keys; a secret is shown once.
  Server: migration `api_keys`, seeder with the anchors, `apikeys.go` per F4 (create,
  rename, rotate, revoke, check as a query, list, get), the `ck_` prefix resolver in
  search.
  Client: `Page/ApiKeys` (client `Table`, pills, rotate and revoke dialogs, key
  `Drawer` with facts and trail, "Check a key"), `Page/ApiKeyNew` (form, then the
  shown-once state with `CodeBlock`, read-only field, the acknowledgement, `LeaveGuard`),
  `FormsTest` with the tenant and API key forms.
  Files: `server/apikeys.go`, `apikeys_test.go`, `seed_keys.go`, the two pages,
  `Api/Keys.elm`, `Copy/Keys.elm`, `tests/FormsTest.elm`.
  Done when: (1) the four tests listed under S11 pass (the create answer has the
  secret; get, list, audit detail, the idempotency table and a replay do not); (2) J4
  (without its `/v1` part) and J5 pass; (3) Emma sees the list without any write
  control, and J2 now also asserts that Ola's "New key" button is absent; (4) the seed has keys in all
  four statuses and "Expiring soon" is not empty; (5) rotate and create are refused
  while impersonating, in both modes.
  Verify: `-run 'TestApiKey'`.
  Must not touch: `/v1` and the request log (S12).
  Cut first: rename; the Never used pill.

- [x] S12  (B21 L13: /v1 whoami + documents by API key, api_requests log (30 000 rows full), request list + drawer with explained refusals, per-key sparkline, perf.mjs (small seed all ok); go -short 4 s; eight browser files green alone; left for later slices: Elm dashboard tile for requests, list on the changes poll; full-seed timing and perf at full seed go to the perf pass; KLAR-GO GAP: /v1 served beside klar by the app's own ServeHTTP) The `/v1` API, the request log, `perf.mjs`. Model: sonnet. Needs: S11.
  Goal: a key authenticates a real request and the customer can see what it did.
  Server: migration `api_requests`, seeder (30 000 rows over 7 days), `v1.go` (bearer
  check in F4's order, `whoami`, `documents`, the log row, `last_used_at`), request
  list and detail, requests per day in the key answer, ticker steps "API request", key
  expiry, grace end, the 7-day sweep; notification "key expiring"; the `req_` resolver;
  the dashboard tile `requests`. `scripts/perf.mjs` (COMMON 2.6) for the lists that
  exist.
  Client: `Page/ApiRequests` (`ServerList`, filters, `Drawer` with `JsonViewer` and the
  refusal explained), the `curl` line on the shown-once page pointing at this host, the
  7-day chart in the key `Drawer`, "API requests in the last 7 days" on the tenant
  overview.
  Files: `server/v1.go`, `v1_test.go`, `seed_requests.go`, `Page/ApiRequests.elm`,
  `scripts/perf.mjs`; extends `apikeys.go`, `ticker.go`, `Page/ApiKeys.elm`,
  `Page/ApiKeyNew.elm`.
  Done when: (1) the three tests listed under S12 pass; (2) J4 and J5 pass in full
  (a `fetch` from Node with the secret answers 200 and the row is in the list; the
  revoked key's call is logged as 401 `keyRevoked`); (3) a request with the session
  cookie and no bearer answers 401 on `/v1`, and a bearer on `/api/tenants` is ignored
  (401 without a cookie); (4) a suspended tenant's key answers 403; (5) the request list
  of another tenant is 404 for Kari; (6) the report asks the orchestrator to run
  `TestFullSeedTimeAndSize`.
  Verify: `-run 'TestV1|TestApiRequests|TestSimulate'`.
  Must not touch: usage counting (S18 extends `/v1` to add to `api_calls` and to apply
  the hard cap).
  Cut first: the key `Drawer` chart; the overview stat.

- [x] S13 efa6a4d6 (B21 L24: migration 7 flags, 12 routes, evaluator off/override/rule/fallthrough with buckets, rule translator over ten fields, seed; Flags list + New flag dialog, read-only Flag page with Try it; 9 Go tests, browser-flags 4/4 per lane; go -short 4 s, elm-test 45 for me; apps.json browser-flags; cut to S15: flag search in /api/search and the palette, tag and owner filters in the client; docs not updated) Flags I: model, evaluator, list, read-only flag page, Try it. Model: sonnet.
  Needs: S10.
  Goal: flags exist, evaluate and explain themselves; nothing is edited yet.
  Server: migration (flags, flag_envs, flag_overrides, flag_versions), seeder with the
  anchor flag and the 12 customer flags (and `plans.features` set to their keys),
  `flags.go` (list with stale and differs, get, create, update, archive, restore,
  key-available, environment get), `flagrule.go` (F1's table: write
  `TestRuleToSQLEveryOperator` first), the bucket function, evaluate, match-count,
  exposure, `GET /api/tenants/options`; flag key and name in the prefix search.
  Client: `Page/Flags` (`ServerList`, filters, New flag dialog with the key check),
  `Page/Flag` read-only: environment tabs, each rule as its name, `Rule.describe` text,
  match count and what it serves; fallthrough as `Progress` bars; exposure counts; the
  "Try it" panel (tenant `Select` with `serverSearch`, variation, reason, bucket).
  `Flag/Fields.elm` holds the ten `Rule.bareField`s with `Rule.withOperators`, used by
  `describe` now and the editor in S14.
  Files: `server/flags.go`, `flagrule.go`, `flag_eval.go`, their tests, `seed_flags.go`,
  `Page/Flags.elm`, `Page/Flag.elm`, `Flag/Fields.elm`, `Api/Flags.elm`,
  `Copy/Flags.elm`.
  Done when: (1) the seven tests listed under S13 pass; (2) J7 passes; (3)
  `POST /api/flags/match-count` with the anchor rule returns the same count as a direct
  SQL count in the test; (4) a rule with an unknown field, an operator outside the
  table, depth 4 or a number like `10.000` is 422 on its rule; (5) Sindre can open
  every flag and sees no write control; (6) the new-flag dialog refuses a taken key
  while typing and on save.
  Verify: `-run 'TestRule|TestEvaluate|TestBucket|TestFlag|TestPlanFeatures'`.
  Must not touch: the environment PUT, toggle and the editor (S14).
  Cut first: flag update and archive (keep create); the stale badge.

- [x] S14 cd10b66f (B22 L2 opus: editor, exposure diff, conflict, production comment; go -short 10 s, elm-test 56, lint for me; browser-flag-editor 3/3 + flags 4/4 alone per lane; apps.json browser-flag-editor) Flags II: the targeting editor (F1, F2). Model: opus (the editor's shape
  needs judgement). Needs: S13.
  Goal: an engineer edits targeting with live counts, sees what the change does to
  exposure, and saves with a comment.
  Server: environment `PUT` and `toggle` (version, rules translate, weights, comment in
  production, `flag_versions` row, snapshot hash), `exposure-diff` (query).
  Client: `Page/Flag` becomes editable: master switch (comment dialog in production),
  rule cards (`RuleBuilder` per rule with `matchCount`, ticketed; name; serve editor),
  `Sortable` order, add and remove rule, the fallthrough editor (`Slider` or weights),
  the off variation, the save bar (exposure diff, comment, Save, Discard), `History`
  undo and redo before save, the conflict view (the other person's comment and
  `Diff.json` against the draft), `LeaveGuard`. `Flag/Editor.elm` (the draft and its
  update), `Split.elm` (weights to ranges, the sum rule) with `SplitTest`.
  Files: `Flag/Editor.elm`, `Flag/RuleCard.elm`, `Split.elm`, `tests/SplitTest.elm`;
  extends `Page/Flag.elm`, `server/flags.go`.
  Done when: (1) the four tests listed under S14 pass; (2) J6 and J8 pass; (3) the match
  count on screen changes after the rule settles, with one request per change (asserted
  on the network log); (4) undo after two edits restores the first state and redo the
  second; (5) a save against a stale version shows the conflict view and keeps the
  draft; (6) Marte may save staging and production, a user with only `flag.write` (a
  test user made through the harness) gets 403 on production; (7) `elm-test` runs 20+
  cases green.
  Verify: `-run 'TestFlagSave|TestFlagEnv|TestExposure|TestSplit'`;
  `(cd $APP && npm run test:elm 2>&1 | tail -30)`.
  Must not touch: overrides, history, copy from staging (S15).
  Fallback: if nested groups cost too long, the editor offers one "all of" group per
  rule first and says so in FINDINGS.md; the server keeps accepting depth 3.
  Cut first: the weights editor for string flags (keep the two-variation `Slider`);
  redo.

- [x] S15 b6e2f471 (B22 L12: overrides, history + revert, copy from staging, evaluate-all, tenant features page; go -short 13 s, elm-test 60, lint, build for me; 11 browser files green alone per lane; apps.json browser-flag-overrides; cut 16 Dec: the bulk "Add flag override" dialog on Tenants (the plan's cut-first item; server route and Go test exist)) Flags III: overrides, history, compare and copy, features. Model: sonnet.
  Needs: S14.
  Goal: the flag workflow is whole: staging to production, per-tenant exceptions, a
  history that can be reverted, and what a customer sees.
  Server: overrides list/put/delete/bulk, versions list and revert, evaluate-all,
  `GET T/features`.
  Client: on `Page/Flag`: overrides table with a tenant `Select` (`serverSearch`), tab
  History (`AuditLog` + `Diff.json`, Revert), "Compare environments" (`Diff.json`),
  "Copy targeting from staging"; `Page/Features` (the member view and the staff view
  with "Add override"); on Tenants the bulk action "Add flag override…" (flag,
  environment, variation, note; comment in production).
  Files: `server/flag_overrides.go`, `flag_versions.go`, their tests,
  `Page/Features.elm`, `Flag/History.elm`; extends `Page/Flag.elm`, `Page/Tenants.elm`.
  Done when: (1) the four tests listed under S15 pass; (2) J18 and J19 pass;
  (3) reverting to version n makes a new version whose snapshot equals n's; (4) an
  override changes the tenant's row on the staff Features view without reload and
  "Try it" then answers `override`; (5) Kari's `GET T/features` answer holds no internal
  flag key, no reason and no bucket; (6) the plan cards' feature names (S18 reads them)
  come from the same customer flags (`TestPlanFeaturesAreCustomerFlags` still green).
  Verify: `-run 'TestFlagOverrides|TestFlagVersions|TestFeatures|TestFlagsDiffer'`.
  Must not touch: rollouts (E4).
  Cut first: the bulk override; the "differs" filter (keep the badge).

- [x] eaabb6f9 S16 Webhooks I: events, endpoints, the delivery worker (F5). Model: sonnet.
  Needs: S10.
  Goal: endpoints exist, events are delivered and retried by the simulated worker.
  Server: migration (five tables), seeder (events, endpoints, deliveries, attempts with
  real signatures; the anchors), `webhooks.go` (endpoint list, get, create, update,
  delete, enable, disable, roll-secret, test with a chosen type, health), `deliver.go`
  (F5: `attempt`, the schedule, exhaustion, auto-disable, `410`), event types, ticker
  steps "new event", "due deliveries", old-secret expiry; notification "endpoint
  disabled"; the tile `webhooks`.
  Client: `Page/Webhooks` (table with success `Progress`, the disabled reason, empty
  state), the endpoint `Drawer` form for new and edit (URL, description, event-type
  `Tree` with checkboxes, the "Demo" behaviour), the shown-once secret view reused from
  S11 for a new endpoint's signing secret.
  Files: `server/webhooks.go`, `deliver.go`, their tests, `seed_webhooks.go`,
  `Page/Webhooks.elm`, `Webhook/EndpointForm.elm`, `Api/Webhooks.elm`,
  `Copy/Webhooks.elm`.
  Done when: (1) the five tests listed under S16 pass; (2) after the 300 simulated
  steps every delivery has `attempts` equal to its attempt rows, none has more than 6,
  no delivered delivery has a next attempt, one reached `failed` and one endpoint was
  auto-disabled; (3) the endpoint list shows Nordlys's disabled endpoint with its
  reason; (4) a new endpoint's secret is shown once and is not in any later answer;
  (5) the report asks the orchestrator to run `TestFullSeedTimeAndSize` (this area adds
  167 000 rows).
  Verify: `-run 'TestDelivery|TestEndpoint|TestSignature|TestTestEvent|TestSimulate'`.
  Must not touch: the Endpoint page, the delivery log and detail (S17).
  Cut first: delete endpoint; the `slow` behaviour.

- [x] d2c54962 S17 Webhooks II: endpoint page, delivery log, delivery inspector. Model: sonnet.
  Needs: S16.
  Goal: every delivery can be found, opened, understood and resent.
  Server: `deliveries.go`: platform list, export, detail (ordered headers rebuilt from
  `signed_at` and `signature`), resend, bulk resend, and the tenant twins; the `dlv_`,
  `evt_` and `whsec_` resolvers.
  Client: `Page/Endpoint` (tabs Overview with the outcome chart, facts, secret with
  Roll, Enable/Disable, the Send test event dialog; Deliveries with the scoped list and
  bulk resend), `Page/Deliveries` (`ServerList`, filters, `Table.expandedRow`, bulk
  resend with the count dialog, saved views, export), `Page/Delivery` (`Splitter`,
  `Timeline`, `CodeBlock` with the highlighted signature line, `JsonViewer`, Raw view,
  Resend), used by both routes.
  Files: `server/deliveries.go`, `deliveries_test.go`, the three pages,
  `Api/Deliveries.elm`.
  Done when: (1) the four tests listed under S17 pass; (2) J9 and J10 pass; (3) the
  default delivery list and the tenant-filtered list use indexes (`EXPLAIN` test);
  (4) as Kari `/deliveries` shows No access and her endpoint's Deliveries tab shows only
  her tenant's rows; a delivery id of another tenant in her route is 404; (5) the
  signature shown on the page verifies against the endpoint secret in the Go test, also
  after the secret was rolled later.
  Verify: `-run 'TestResend|TestBulkResend|TestDeliveryTwins|TestDeliveryDetail'`.
  Must not touch: the event log (E6).
  Cut first: saved views and CSV on the log; the Raw view.

- [x] 2eb5f9c3 S18 Plans, pricing, usage. Model: sonnet. Needs: S12.
  Goal: plans can be read and compared, usage is measured against them, and one pricing
  function exists on both sides.
  Server: migration (`plan_tiers`, usage tables), seeder (201 000 daily rows: prepared
  statement, indexes after; the anchors), plan answers with tiers, features and price
  versions, `billing.go` with `priceUsage` and the eight vectors, price-preview (query),
  `usage.go` (summary, series with `granularity`, heat map from `api_requests`, by key,
  export), threshold alerts with notification "quota reached", ticker step "usage
  sample". **Extends `/v1`**: a logged request adds one to `api_calls` (daily and
  monthly in one transaction) and a hard cap answers 429 `quotaExceeded`.
  Client: `Pricing.elm` (same function, same vectors in `PricingTest`), `Page/Plans`
  (`CardList`, currency `Select`, `Compare`, tiers table, price history, calculator),
  `Page/Usage` (period control, four meters with projection text, lines with the dashed
  quota, heat map, by-key table, the hard-cap `Alert`, export).
  Files: `server/usage.go`, `billing.go`, `usage_test.go`, `billing_test.go`,
  `seed_usage.go`, `Pricing.elm`, `tests/PricingTest.elm`, `Page/Plans.elm`,
  `Page/Usage.elm`, `Api/Usage.elm`, `Api/Plans.elm`, `Copy/Billing.elm`.
  Done when: (1) the five tests listed under S18 pass, and `TestPriceUsageVectors` and
  `PricingTest` use the same eight vectors; (2) the calculator's amount equals
  `POST /api/plans/price-preview` for three quantities in a browser case; (3) "last
  month" shows a full daily line for Nordlys and "last 12 months" shows monthly bars
  whose title says so; (4) Nordlys's API-calls meter reads 83 %; Kvikk Kode AS shows the
  hard-cap alert and its key answers 429; (5) a call to `/v1/whoami` raises today's
  `api_calls` by one in both usage tables; (6) the report asks the orchestrator to run
  `TestFullSeedTimeAndSize` and gives the reduction order.
  Verify: `-run 'TestPriceUsage|TestUsage|TestV1HardCap'`; `(cd $APP && npm run test:elm 2>&1 | tail -30)`.
  Must not touch: plan editing (E5); subscriptions and invoices (S19).
  Cut first: the by-key table; `Compare` on Plans; the 12-month view.

- [x] 5d07758f (B25 L11: migration 10 billing tables, seed with dunning/trial/yearly anchors, invoices list+detail+print, subscription, estimate on the wizard; gofmt, vet, go -short 10 s, TestFullSeedTimeAndSize 17.7 s for me; browser-billing 3/3, shell 5/5, browser 19/19, tenants 7/7, elm-test 88 per lane) S19 Billing I: subscriptions and invoices: data, list, detail, print. Model:
  sonnet. Needs: S18.
  Goal: every tenant has a subscription and two years of correct invoices that can be
  read and printed.
  Server: migration (subscriptions, invoices, lines, payments, changes, credit entries,
  `mrr_monthly`), `prorate`, `vatFor`, `addMonthsClamped`, `priceInvoice`, seeder (24
  months through `priceInvoice`, payments, every dunning step, the anchors;
  `applySubscription` in its final form rewrites the list copies of every tenant),
  invoices list with `totals`, detail, export, the tenant twins, subscription get,
  upcoming; the `INV-`/`CN-` resolver. **Extends `POST /api/tenants`** to insert the
  subscription and answer the first-invoice estimate, and the wizard's Review step to
  show it.
  Client: `Page/Invoices` (`ServerList`, `Table.money`, totals line, export),
  `Page/Invoice` (lines, VAT note, balance applied, payments, credit notes, dunning
  `StateMachine` and `Timeline`, read-only; both routes), `Page/PrintInvoice` with the
  `printPage` port and `print.css`, `Page/Billing` in its read form (plan, payment
  method, credit balance, upcoming invoice, the tenant's invoices, change history);
  "open invoices" on the tenant overview.
  Files: `server/invoices.go`, `subscriptions.go`, `billing.go`, their tests,
  `seed_billing.go`, the four pages, `Api/Billing.elm`.
  Done when: (1) the seven tests listed under S19 pass; (2) C15 passes fully (CSV line
  count and the print route under print media); (3) the totals line above the list
  equals the API's `totals` per currency; (4) the zero-amount, the overdue-today and
  the uncollectible invoices open cleanly; (5) Nordlys's printed invoice is Norwegian
  with "MVA 25 %", seller and buyer organisation numbers and addresses; a Swedish
  tenant's is English with "Reverse charge" and the buyer's VAT id; (6) Kari opens her
  invoice through the tenant route and gets 404 for another tenant's invoice id;
  (7) the report asks the orchestrator to run `TestFullSeedTimeAndSize`.
  Verify: `-run 'TestProrate|TestAddMonths|TestVat|TestInvoice|TestBilling|TestListCopies'`.
  Must not touch: any billing write (S20, S21).
  Cut first: the change-history table; the invoice CSV export.

- [x] 8ded732e (B25 L18: preview-change/change/cancel-change/cancel/resume/restore, proration invoices, pending_* for downgrades, trial extensions incl. bulk, closure CSVs, closed page; go -short 13 s, full seed 17.7 s for me; billing 3/3, billing-change 5/5, elm-test 90 per lane; pending change applied by S21's bill run; Pages.elm 797 must split first) S20 Billing II: plan change, trials, suspension and closing. Model: sonnet.
  Needs: S19.
  Goal: a customer or staff changes plan and seats with an exact preview; the tenant
  states have their effects.
  Server: preview-change (query), change (now or scheduled), cancel-change, cancel,
  resume, restore, extend-trial and the bulk form, the closure CSV routes, the
  `tenantSuspended` and `tenantClosed` rules proven by tests.
  Client: on `Page/Billing`: the Change plan dialog (`Compare`, interval, seats, the
  "Applies now / Applies on <date>" statement, the preview lines, `previewChanged`
  handling), the pending-change `Alert` with Cancel change, Cancel at period end and
  Resume, Extend trial (staff); on Tenants the bulk "Extend trial…";
  `Page/OrgClosed` shown to members of a closed tenant (dates, three downloads,
  Restore).
  Files: `server/subscription_change.go`, `closure.go`, their tests,
  `Billing/ChangePlan.elm`, `Page/OrgClosed.elm`; extends `Page/Billing.elm`,
  `Page/Tenants.elm`, `Main` (closed state).
  Done when: (1) the six tests listed under S20 pass; (2) J11, J12 and J15 pass;
  (3) seats below the active member count show the error on Seats; (4) after an upgrade
  the tenants list shows the new plan and MRR without reload of the server (list
  copies); (5) a member of Gamle Sagbruk AS (through `api` with a harness session)
  reaches only the closed page data, the three CSVs and restore; after restore the
  tenant is active with a period starting today; (6) a third trial extension is 409
  `trialLimit`.
  Verify: `-run 'TestChangePlan|TestPreview|TestDowngrade|TestExtendTrial|TestTenantClosed|TestSuspended'`.
  Must not touch: payments, credit notes, dunning (S21).
  Cut first: bulk extend trial; the audit CSV of the closure page.

- [x] e1de5cc4 (B25 L27: Pages.elm split 797 -> 426, pay/retry/void/credit-notes, payment sim, bill run applying pending changes, dunning to suspension and recovery, ticker steps, mrr/overdue tiles; go -short 15 s, full seed 16.7 s, browser + shell + billing-pay 26/26 for me; billing 3/3, billing-change 5/5, elm-test 90 per lane) S21 Billing III: payments, credit notes, dunning, bill run. Model: sonnet.
  Needs: S20.
  Goal: money moves: invoices are paid, credited, retried, written off and recovered.
  Server: pay, retry (by `payment_sim`), void, credit-notes with the balance rule, the
  payment-sim route, `POST /api/billing/run` (period invoices, usage in arrears,
  scheduled changes applied, balance used), dunning transitions and the recovery rule,
  ticker steps "payment attempt", trial sweep, period-end sweep; notifications "payment
  failed", "trial ending", "trial moved to Free"; tiles `mrr` and `overdue`.
  Client: on `Page/Invoice`: Record payment and Credit note dialogs (`MoneyInput`, the
  split between remainder and balance stated), Retry, Void, failure codes explained; on
  `Page/Billing` the "Demo" payment control (staff); "Run billing" on Invoices with the
  result counts.
  Files: `server/payments.go`, `dunning.go`, `billrun.go`, their tests,
  `Billing/InvoiceActions.elm`; extends `Page/Invoice.elm`, `Page/Invoices.elm`,
  `Page/Billing.elm`, `ticker.go`.
  Done when: (1) the seven tests listed under S21 pass and the 300-step test now
  asserts F6's invariants and that one invoice changed dunning step; (2) J13 and J14
  pass; (3) running the bill run twice for the same day creates nothing the second
  time; (4) a credit note for more than total minus earlier credits is refused on the
  amount field; (5) a manual suspension is not lifted by a payment (Go test inside
  `TestDunningRecovery`); (6) a scheduled downgrade is applied by the bill run at its
  period end and the next invoice has the new plan line.
  Verify: `-run 'TestCredit|TestDunning|TestBillRun|TestTrialSweep|TestPaymentSim|TestSimulate'`.
  Cut first: Void; the trial sweep's Free-plan branch (keep the paid branch).

- [x] fdd54f94 (B26 L1: staff dashboard 6 tiles + 2, 4 charts, attention list, org home; browser-tenants Select click race fixed in its server.mjs; go -short 17 s, all 18 browser files 84/86 under load, the two fails green alone 10/10) S22 Dashboards: staff dashboard, attention list, organisation home. Model:
  sonnet. Needs: S21, S17.
  Goal: each kind of person opens the product on a page that tells them what matters.
  Server: the four series (MRR by plan from `mrr_monthly`, signups and churn,
  deliveries by outcome, overdue by dunning step), `GET /api/attention`, `GET T/home`.
  Client: the full `Page/Dashboard` (six tiles with `Stat.onClick`, four charts with
  `Chart.onSelect` drill-downs, the attention list, section order by staff role,
  `Alert.stale` when the poll fails), `Page/OrgHome` (meters, upcoming invoice,
  attention rows by permission, setup checklist); a member's `/` is now the home.
  Files: `server/dashboard.go`, `attention.go`, `home.go`, their tests,
  `Page/OrgHome.elm`; extends `Page/Dashboard.elm`, `Route`, `Main`.
  Done when: (1) the three tests listed under S22 pass (the MRR tile equals the last
  month of the series and the sum of `tenants.mrr_nok_minor` of live tenants; the
  overdue tile equals the invoices list's overdue total in NOK); (2) each tile fails and
  retries on its own (browser: one endpoint blocked with `--fault`); (3) clicking the
  overdue chart's step-2 bar opens Invoices filtered to that step; (4) as Kari the home
  shows 83 % on API calls, the upcoming invoice amount equal to the API's, and the key
  expiring in 6 days; as Emma the rows she cannot act on are absent; (5) the tenant
  created in C5 shows the checklist with nothing done; (6) every dashboard endpoint
  answers under 300 ms on the small seed in a Go test.
  Verify: `-run 'TestDashboard|TestAttention|TestOrgHome'`.
  Cut first: section order by role; `Chart.onSelect` drill-downs.

- [x] df2bcc37 (B26 L15: revenue + usage reports, CSV, 422 on range; go -short 20 s, four files 34/34 for me) E1 Reports: revenue and usage. Model: sonnet. Needs: S22 (and with it S18's
  `usage_monthly` and S19's `mrr_monthly`). Required: these are the two report screens
  of COMMON 2.3 item 7. It keeps the id E1 because INDEX's schedule names it so.
  Goal: two reports whose chart, table, export and dashboard tile show the same figure.
  Server: `reports.go`, no new table. `GET /api/reports/revenue` from `mrr_monthly`:
  per month opening, new, expansion, contraction, churn, reactivation and closing,
  computed by comparing each tenant's row with its row of the month before (absent
  before = new, or reactivation when an older row exists; absent now = churn); in NOK
  through the stored rates or per currency (`currency=each`); the rates used; `total`.
  `GET /api/reports/usage` from `usage_monthly`: the total per month for one metric.
  `GET /api/reports/usage/tenants`: the list contract over one month's rows with
  `share` and `overQuota`. The two CSV twins (COMMON 1.18, the formula guard). All
  `report.read`; range rules as in section 6's rows; 422 on the field named.
  Client: `Page/ReportRevenue` and `Page/ReportUsage` as screens 39 and 40 describe; a
  "Reports" group with two entries in the staff `SideNav` and two "Go to" entries in
  the palette, both by `report.read`; the range, currency, metric and month live in
  the address; `g` then `r` opens the revenue report.
  Files: `server/reports.go`, `reports_test.go`, `src/Page/ReportRevenue.elm`,
  `src/Page/ReportUsage.elm`, `src/Copy/Reports.elm`; extends `Route.elm`, `Pages.elm`,
  `RouteTest`, the shell's navigation, `scripts/perf.mjs`, the browser file, N1.
  Done when: (1) `TestRevenueMovementsSumToDelta` and `TestReportUsageTotals` pass;
  (2) JE1 passes: footer = chart total = API `total`, and the last closing MRR equals
  the dashboard's MRR tile; (3) a range of 25 months is refused on the range field in
  both languages; (4) Kari (a member) gets No access on both routes and 403 from both
  endpoints (the walking tests cover the routes); (5) the usage list's address
  reproduces the same month, metric, sort and page after a reload; (6) the usage
  tenants list is in `TestListBudgets` and `TestDefaultListsUseIndexes`; (7) both
  reports answer under 300 ms on the small seed in a Go test.
  Verify: `-run 'TestRevenue|TestReportUsage|TestEvery|TestMember'`.
  Must not touch: `mrr_monthly` and `usage_monthly` writers (S18, S19, S21); the
  dashboard's series.
  Cut first: the per-currency table and rates on the revenue report; then the CSV of
  the revenue report; if the run is nearly over with one report standing, the usage
  report is the one that is finished and the revenue report is left as "left:" (INDEX
  5.1's reduction).

Optional slices, in this order, under the clock rule above. Each is a whole feature
with its own tests and one journey; none is needed by S23 or S24.

- [x] 6308869e (B26 L23: migration 11, policy gate in Config.Tenant (klar-go has no hook: HANDOFF-B), TOTP, domains, sessions; go -short 23 s + full-seed budgets 84 s, all 20 files 92/92 for me) E2 A security policy that is enforced. Model: sonnet. Needs: S22.
  Server: migration `security_policies(tenant_id PK, min_password_length, require_mfa,
  mfa_grace_days, session_hours, idle_minutes, allowed_ips, version)`, `domains(id,
  tenant_id, name, token, status, checked_at)`, `simulated_dns(name, txt)`,
  `users.totp_secret`; the seeder gives every tenant a policy row and **extends
  `POST /api/tenants`** to insert one. `security.go`: `GET/PUT T/security`
  (`security.read`/`security.manage`; 422 `wouldLockYouOut` when the IP list excludes
  the caller), `GET T/security/impact`, domains add/delete/verify (`domain.manage`),
  tenant sessions list and revoke, `POST /api/profile/password` (the tenant's minimum
  length applies; **extends the accept page** to use it). The member session lookup
  checks lifetime, idle time and allowed IPs. Second factor: when the policy requires
  it and the grace has passed, a member without one gets a session that answers 403
  `mfaRequired` everywhere except `GET/POST /api/mfa/enrol`; an enrolled member is asked
  for the code after the password (`POST /api/session/mfa`). TOTP per RFC 6238 with the
  standard library (hmac, sha1, base32); with `--demo` the page shows the current code
  under a "Demo" label.
  Client: `Page/Security` (sections saved separately; minimum length as
  `Spec.number |> Spec.whole |> Spec.range 8 32`; the impact line; domains with the TXT
  record in a `CodeBlock`; sessions), a change-password form on Profile
  (`PasswordInput.newPassword`, `strengthMeter`), `Page/MfaEnrol` (the secret once, six
  digits in a `PinInput` with `PinInput.digits` and `setLength 6`, submitted when
  `PinInput.isComplete`), the code step on Sign in (the same `PinInput`); the Support access page becomes a section link here.
  Done when: `TestPolicyEnforcedOnSession` (clock), `TestPasswordMinLength`,
  `TestTotpVectors` (the RFC's vectors), `TestMfaEnrolFlow`,
  `TestSecurityLockoutRefused`, `TestDomainVerify` pass; JE2: as Kari flip Require
  two-step, the impact number equals the API's; sign in as Emma and land on enrolment;
  enter the demo code; she is in.

- [x] 9bfd8ed3 (B27 L8: migration 12, outbox, staff, platform settings, tenant notes; go -short 16 s, admin 4/4 + browser 19/19 alone for me; 12 other files not rerun) E3 Outbox and administration. Model: sonnet. Needs: S22.
  Server: migration `outbox(id, tenant_id, to_email, kind, subject, body_md, at,
  entity, entity_id)` and `tenant_notes(id, tenant_id, parent_id, author_id, body_md,
  at, edited_at, resolved)`; `c.mail(...)` called in the same transaction by invitation
  create and resend (the body holds the accept link), invoice issue, each dunning step,
  impersonation start, usage 80 and 100 %, trial moved to Free; templates (invitation,
  invoice, three dunning steps) in `platform_settings` with variables `{{tenant}}`,
  `{{amount}}`, `{{dueDate}}`, `{{link}}`; `GET /api/outbox` (`delivery.read`),
  `GET T/outbox` (`org.audit`); `staff.go` (list, create, update, deactivate; the last
  active admin is kept); `GET/PUT /api/platform-settings` (`platform.settings`, version,
  `ConflictResolver`); notes routes (`tenant.read` to see, `tenant.update` to write;
  never answered to members or while impersonating).
  Client: `Page/Outbox` (`ServerList`, `Drawer` with `Markdown`, the "Simulated: nothing
  is sent" banner), `Page/Staff` (table, invite dialog, role select, the staff role
  table as a locked `PermissionMatrix`), `Page/PlatformSettings` (seller details with
  the masked organisation number, dunning days as rows, templates in `MarkdownEditor`
  with a preview filled from a sample invoice), tab Notes on the tenant
  (`CommentThread` with `onSubmit`, `sending`, `onResolve`; the draft survives a failed
  post).
  Done when: `TestMailWrittenInSameTransaction`, `TestTemplatesRender`,
  `TestStaffLastAdminKept`, `TestNotesHiddenFromMembers`,
  `TestPlatformSettingsConflict` pass; JE3: invite a member, open the outbox row, follow
  its link to the accept page.

- [x] 362e58ec (B27 L13: migration 13, rollouts API + guard, Kanban board, drawer, flag editor 'Managed by rollout'; no UI for force; go -short 11 s, rollouts 2/2 + flag-editor 3/3 alone for me) E4 Rollouts board with a guard. Model: sonnet. Needs: S22.
  Server: migration `rollouts(id, flag_id, env, variation, stages json [1,10,25,50,100],
  stage (index, -1 = draft), stage_started_at, min_soak_hours, status 'draft'|'running'|
  'paused'|'completed'|'rolledBack', paused_by_guard, version)`, seeder (36: 24 running
  across the stages, 4 paused of which one by the guard, 8 ended), `rollouts.go`: list,
  create, advance (one stage, only after the soak time: 409 `soakNotElapsed` with
  `availableAt`, unless `force` with a comment and `flag.publish`), pause, resume,
  rollback (0 %), complete; one running rollout per flag and environment; each step
  writes a flag version. While a rollout is running or paused the environment `PUT`
  refuses a fallthrough change with 409 `rolloutOwnsFallthrough`. Guard: a ticker sweep
  compares, over 24 hours, the API error share (`api_requests`) and the webhook failure
  share (`deliveries`) of exposed against unexposed tenants and pauses a rollout whose
  exposed share is more than twice the other, with a notification.
  Client: `Page/Rollouts` (`Kanban`; columns Draft, 1 %, 10 %, 25 %, 50 %, 100 %, Ended;
  a paused rollout keeps its column with a "Paused" badge). On a `Move`: the same
  column is ignored (cards are ordered by `stage_started_at`; `applyMove` is not
  called); a target that is not exactly the next stage is not sent and an `Alert` above
  the board says "A rollout moves one stage at a time"; otherwise `applyMove`
  optimistically, call advance (or complete from 100 %), and on refusal put the columns
  back and show the server's text through `Kanban.saves`. Card `Drawer`: exposure
  counts, the two health numbers for exposed and unexposed, pause, resume, roll back.
  The flag editor shows "Managed by rollout" with a link in place of the fallthrough
  control.
  Done when: `TestRolloutAdvanceRules`, `TestRolloutOwnsFallthrough`,
  `TestRolloutGuardPauses` pass; JE4: move a card one stage → saved; a second move →
  refused with the soak text; a skip → not sent.

- [x] fec7ebe7 (B27 L20: plan_write.go create/update/prices/move/archive, /plans/{id}/edit with versions, Compare, Move ConfirmDialog; no new-plan screen, features not editable on the client; KLAR GAP Spec.money per-row currency; go -short 11 s, planedit 1/1 + plans 3/3 alone for me) E5 Plan editor with price versions. Model: sonnet. Needs: S22.
  Server: `POST /api/plans`, `PUT /api/plans/{id}` (name, limits, features: version,
  `plan.manage`), `POST /api/plans/{id}/prices` (a new price and tier version with
  `effective_from`, default the first day of next month; a price in every currency;
  tiers ascending with the last open-ended; never rewrites a version),
  `POST /api/plans/{id}/move-subscriptions` (moves the subscriptions on an older
  version to the newest from their next renewal; typed confirmation), archive (409
  `planInUse`).
  Client: `Page/PlanEdit` (`Spec.rows` with `Spec.money` per currency, tier rows, the
  line "N subscriptions stay on version n", the move action with `typeToConfirm`,
  `Compare` between two versions).
  Done when: `TestPriceChangeDoesNotRepriceExisting`, `TestTierRowsValidated`,
  `TestPlanInUse` pass; JE5: add a version, the upcoming invoice of an existing
  subscriber is unchanged, a new tenant gets the new price.

- [x] b2f59dc2 (B28 L11: migration 14 indexes, GET /api/events + detail, screen 46 /events with drawer, Event link in the delivery inspector; go -short 16 s, events 1/1 + deliveries 4/4 alone for me; tenant filter by address only) E6 Event log. Model: sonnet. Needs: S22 (and S17's delivery inspector).
- [x] 763cce25 K1b (B28 L12): Console's own session gate moved onto klar-go Config.SessionPolicy (63075dec): policyGate/judge gone, ConfirmSecondFactor, session lists read klar_sessions, migration 15 copies session_info use; server Go 20 529 -> 20 474 lines; go -short 10 s, security 1/1 + shell 5/5 alone for me.
  Server: `events.go`, no new table (the `events` table is S16's; an index
  `(type, created_at)` by migration if `EXPLAIN` asks for it): `GET /api/events` (the
  list contract; filters `type`, `tenant`, `from`, `to`; default sort newest first),
  `GET /api/events/{id}` (the payload and the event's deliveries with endpoint, status
  and attempts); both `delivery.read`.
  Client: `Page/Events` (screen 46: `ServerList`, `FilterBar` with type, tenant and
  `DateRangePicker`; a row opens a `Drawer` with the payload in a `JsonViewer` and the
  deliveries as a small `Table`, each a link to the delivery inspector); the delivery
  inspector's facts gain an "Event" link back; a navigation entry under Webhooks. No
  attention queue page and no snooze: the dashboard's attention list (S22) stays the
  one place for open items.
  Done when: `TestEventsList` passes (filters, paging, the index is used, a member gets
  403); JE6: filter by one seeded event type, the count on screen equals the API's
  total, open the first row, the payload tree shows the type, follow a delivery link
  and land on its inspector, and "Event" leads back.

- [x] 561b9598 E7 (24 Dec: migration 16, four routes + the simulated provider with --demo only, seeded certificates, Page/Sso + Page/SsoLogin, Failure.current; go -short 41 s under load, elm-test 125, browser-sso 3/3, security 1/1, invitations 3/3, shell 6/6) Single sign-on with a simulated identity provider. Model: sonnet. Needs: E2.
  Server: migration `sso_connections(tenant_id PK, protocol 'saml', entity_id, sso_url,
  certificate_pem, cert_fingerprint, cert_not_after, status 'draft'|'tested'|'active',
  enforced, last_test_at, last_test_result, version)`; the seeder makes certificates
  that are byte-identical between runs: key = `ed25519.NewKeyFromSeed` of 32 bytes read
  from the area's PCG stream; serial, NotBefore and NotAfter derived from `today`;
  `x509.CreateCertificate(nil, …)` (Ed25519 signing is deterministic); one valid, one
  expiring in 20 days, one expired. `sso.go`: get, put, test (parse the PEM: subject,
  fingerprint, expiry; warn under 30 days, refuse expired), enforce (needs a passed
  test and a verified domain; the answer lists members outside the verified domains).
  When enforced, password sign-in for a member of that tenant answers 409 `ssoRequired`
  (Owners keep a break-glass password) and the sign-in page offers "Continue with SSO"
  to `/sso/{slug}`, a page labelled "Simulated identity provider" that lists three
  members and signs in as the chosen one.
  Client: `Page/Sso` (`Stepper` of Configure, Test, Activate, Enforce), `Page/SsoLogin`.
  Done when: `TestSsoCertificateRules`, `TestSsoEnforceNeedsTestAndDomain`,
  `TestSsoRequiredOnPasswordSignIn` pass; JE7: enforce, sign out, password sign-in as
  Emma is refused with the SSO offer, the simulated provider signs her in.

Closing slices (fixed last two; they start by the clock rule whatever is open):

- [x] f04bc78d + af560ac7 + 6f7a68fa + the commit after 561b9598 (24 Dec: literal grep clean, plan editor on Form.setCurrency, leave guard complete; browser-language 5/5, planedit 2/2, plans 3/3, roles 5/5, invitations 3/3, admin 4/4, webhooks 3/3) S23 Language, dark, compact, narrow and keyboard pass. Model: opus (reads screens
  for quality). Needs: E1, or the clock rule (Sat 19 Dec 20:00) whatever is open.
  Goal: every screen reads as a product in Norwegian Bokmål, dark, compact, at 390 px,
  and with keys alone.
  Work: open every route in a browser in `nb` + dark + compact and in `en` + light +
  comfortable at 390 px; fix English leftovers, hand-built number or date strings,
  clipped tables, unreadable badges, word-for-word Norwegian. Then drive every screen
  with keys only and fix what fails: focus after a route change, focus return from
  dialogs, `Klar.focus` after retry, opener ids. Extend N1 to C3, C4, J1, J6, J11 and
  K1 to one journey per area.
  Done when: (1) `TestServerMessagesNorwegian` covers every area file; (2) N1 and K1
  pass; (3) a grep for string literals in `src/Page` finds none shown to a person
  outside `Copy`; (4) C14 is clean on ten routes; (5) screenshots of ten routes in both
  setups are in `screenshots/` (ignored) and the report lists what was changed per
  screen; (6) FINDINGS.md lists each problem that was a library matter.
  Verify: `-run 'TestServerMessages'`; the browser files.
  Must not touch: no new feature.

- [x] d2ece31d f2e71d39 a87dd80d (24 Dec: migration 17, errors + tour files, date filter on the audit log, README bar; whole Go suite green with the full seed, 83.3 %) S24 Speed, the bar, the tour. Model: opus. Needs: S23.
  Work: read the orchestrator's `perf.mjs` and full-seed results; fix each budget miss
  (an index by migration, a query, a cache) or write why it stands; split any file over
  the limits; the error sweep in the browser (a 500 through `--fault`, offline, a 404
  record, a 403 route) on five screens; the TOUR journey (section 1's script) in
  `scripts/browser-tour.test.mjs`; fill the README table "Against the bar" (COMMON 2.2)
  from measured numbers; the guided tour in the README with the exact names and the
  seed's numbers; README names the simulated parts (webhook receiver, payments, cards,
  mail, and with E2/E7 DNS and the identity provider) and lists every server flag, with
  `--fault` marked "test only, needs --demo"; FINDINGS.md final; SPEC.md
  states match the code; remove anything unused; klar-lint 0 warnings.
  Done when: (1) TOUR passes; (2) the lane's `-short` run passes in under 60 s under
  load and the README records the orchestrator's idle figure (target 20 s); (3) no Elm
  module over 800 lines and no Go file over 600; (4) every line of section 11 is ticked
  with a number or a command output, or has a written reason; (5) the report asks the
  orchestrator for a last run of the full-seed tests and `perf.mjs`.
  Must not touch: no new feature.

Discovered (lanes add lines here):

## 11. Definition of done

- [x] 40 required client routes; 39 required screens plus the three edge pages (COMMON
  2.3 asks for 24); every item of 2.3's list present: nine ServerLists (tenants, members,
  invitations, support sessions, audit, API requests, flags, deliveries, invoices);
  route forms (new tenant wizard, edit tenant, invite rows, new API key, profile) and
  drawer or dialog forms; three signature screens (flag targeting, permission matrix,
  delivery inspector); two report screens (revenue and usage, slice E1, required: 2.3
  item 7) whose chart, table and API total agree; print invoice; search; settings;
  audit; roles administration. No deviation from 2.3 is planned. Only if section 12's
  cut 2 fires does the app ship with one report (usage); the README then says so and
  names the dashboard's MRR chart as the stand-in.
  Result 24 Dec: 51 client routes, 47 screens, both reports.
- [x] Application code 24 000+ lines: Elm 12 000+, Go 9 000+, Go tests 3 000+.
  Result 24 Dec: Elm 50 300, Go 17 600 without seed and tests, Go tests 9 100.
- [~] Full seed: about 710 000 rows, `usage_daily` 201 000, five tables over 30 000, in
  15 s and 80 MB or less; small seed under 1 s with 700 rows or fewer in the largest
  table (COMMON says 600; Console needs 80 tenants for the bucket tests).
  Result 24 Dec: 79.6 MB; `usage_daily` about 201 000, five tables over 30 000; small seed 0.2 s (0.8 s under load). The full seed took
  25 to 52 s on a machine at 90 to 100 % load. Left: measure it on an idle machine against 15 s.
- [x] 5 staff roles + 5 system tenant roles + custom roles, 23 platform and 31 tenant
  permissions, the own-tenant rule, 8 demo users.
  Result 24 Dec: built.
- [~] Go: the 108 named `-short` test functions and the three full-seed ones, every
  route hit (`TestEveryRouteIsHit`), coverage 70 %+, `-short` under 20 s idle (60 s
  with other lanes working).
  Result 24 Dec: 172 test functions, all green with the full seed, 83.3 %; `-short` 27 to 62 s under load. Left: `-short` on an idle
  machine against 20 s.
- [~] Elm: 25+ elm-test cases. Browser: 16 common + 20 journeys + K1 + N1 + TOUR, each
  file under 4 minutes alone and all files together under 6 (COMMON 4.2).
  Result 24 Dec: 129 elm-test cases; 131 browser cases in 28 files, each file under 4 minutes. All files together take more than 6
  minutes; accepted, because the optional slices added files and COMMON runs them one by one.
- [x] Speed: COMMON 2.6 and section 6's extra budgets, measured and dated in README.
  Result 24 Dec: measured under load, every API line within budget; README has the table.
- [~] klar-lint 0 errors, 0 warnings (or verified markers); format clean; `check-text`
  clean; no file over 800 / 600 lines; `main.js` 3.5 MB or less.
  Result 24 Dec: all but `main.js`, which is 6.8 MB unminified; accepted, Klar itself is most of it.
- [x] README: run, test, deploy, the server flags (`--fault` as "test only, needs
  --demo"), demo users, anchor and edge-case records by name, the simulated parts
  named, guided tour, "Against the bar", which optional slices exist.
  Result 24 Dec: done.
- [x] FINDINGS.md with every Klar friction and the ten gap entries of section 8
  resolved to "requested", "fallback kept" or "fixed in <hash>".
  Result 24 Dec: done.
- [x] Nothing on screen without an effect: no navigation entry, button or setting whose
  rule the server does not apply (checked by S24 against the list of settings).
  Result 24 Dec: the pages by role are held by `browser-errors`; every platform and security setting is read by the server.

## 12. Risks and cut lines

Most likely to go wrong for an unattended lane:

1. Two authorisation scopes get mixed (a tenant route registered as platform, or a
   member reaching another tenant's record by id). Guard: no mixed-scope route exists
   in section 6; the three walking tests exist from S1 and every slice's routes pass
   through them, including record ids of another tenant.
2. The rule translation (S13). Guard: the operator table is a Go test written first;
   every field is restricted with `Rule.withOperators`; everything else is 422. The
   editor (S14) is a separate slice with its own fallback.
3. Billing arithmetic drifting between seed, preview, bill run and upcoming invoice.
   Guard: one `priceInvoice`, shared vectors, the invariant test over the seed and
   after 300 steps, section 3's written rules for what is billed when.
4. The seed passing 15 s or 80 MB (710 000 rows). Guard: indexes after inserts, no
   stored request headers, short payloads, the reduction order in section 3; measured
   by the orchestrator after S12, S16, S18 and S19, not by lanes.
5. `Main.elm` growing past 600 lines with 40 routes. Guard: route dispatch through one
   `Pages.elm` union from S2; S4 documents it.
6. Per-area seeding against an old database. Guard: a seeder reads only core tables,
   its own and the areas it names; `TestSeedAreasAreIndependent`; a slice that needs a
   new column on an old table adds a migration with a default and a backfill.
7. A slice is too big for one run (1 300-2 200 lines is above what a lane reliably
   lands). Guard: "Cut first" on every slice, `[~]` with "left:", six budgeted
   completion runs (31 lane-runs of the 35 scheduled), and the checkpoints Wed 22:00
   (S12) and Fri 22:00 (S22).
8. Browser cases timing out under load. Guard: COMMON 4.2; split the file by area at
   600 lines; C16 uses `--poll-ms 1000`.
9. A shown-once secret leaking into the idempotency store, the audit detail, the
   request log or a log line. Guard: `TestApiKeySecretOnce` greps every table's text
   columns; the search never looks up a long `ck_` value.
10. Go tests getting slow. Guard: the harness seeds once per process; `-short` time is
    printed by a test from S1 and reported by every slice.

Cut order if the clock rule fires (each cut leaves a whole product; cut from the top):

1. Every optional slice not started (E7 first, then E6, E5, E4, E3, E2).
2. E1's revenue report (the usage report stays, with its chart, list and CSV; section
   11's report line then states one report). E1 as a whole is cut only under item 9.
3. Inside the remaining slices, their "Cut first" items.
4. S22's attention list and drill-downs (keep the six tiles, the charts and the
   organisation home).
5. S21's bill run button, Void and the trial sweep (keep pay, retry, credit notes and
   dunning recovery; the seed still shows every state).
6. S20's bulk trial extension and the closure downloads (keep plan change, scheduled
   downgrade, the closed page with Restore).
7. S15's bulk override and compare view (keep overrides, history with revert, copy
   from staging, Features).
8. S12's request detail drawer (keep `/v1`, the list and the `curl` line).
9. Whole slices, only if a feature slice cannot start before Sat 19 Dec 20:00: E1
   (the README states the deviation from COMMON 2.3 item 7 and names the dashboard's
   charts and the Usage screen as what stands in), then S22 (the dashboard keeps its
   four tiles and a member lands on the tenant overview), then S15, then S21 (Billing
   then shows seeded payments and credit notes read-only).

Never cut: the two-scope authorisation with its tests; impersonation with the banner,
the customer's consent and dual audit; the permission matrix being enforced; secrets
shown once and `/v1` accepting them; flag targeting with match count and "Try it"; the
delivery inspector with resend; exact proration with `Money`; the invitation accept
page; both languages; the 16 common browser cases; the audit log; S23 and S24.


## 13. Library shortfalls (owner, 14 Dec)

Where a Klar component does not reach what this plan asks for (a missing feature, a bug, an
awkward API, a doc that misleads), the library is to be improved; the fallback named in this
plan is a way to keep the slice moving, not the end state. Follow COMMON.md 3.3 "Library
shortfalls": mark the workaround `-- KLAR GAP: <what>`, write it in FINDINGS.md and the report,
and replace it when the library change arrives. This holds for gaps this plan did not foresee
too. The closing slice lists every `KLAR GAP` still in the app and why.

## 14. A fresh tester (25 Dec)

- [x] console-f1-2 to f1-10 mended in the app, with tests. This changes two rules of the plan: a person cannot change their own role (section 3 only kept the last
  administrator and the last Owner), and seeded moments end at the start of the seed day.
- [ ] console-f1-1 (closing a row menu scrolls the table sideways) belongs to the library: `css/Table.css`, cause and a tried rule are in `apps/console/FINDINGS.md`.
- [x] console-f3-1 to f3-9 mended in the app, with tests. This changes one rule of the plan: the search finds a word inside a name too, not only the start of it.
- [x] console-g1-1 to g1-6 and console-g2-1 to g2-3 mended in the app, with tests. No rule of the plan changes.
