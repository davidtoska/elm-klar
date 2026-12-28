# Console: specification

Written 14 Dec 2026 from the build plan (`plans/apps/console.md`); the states below are those of 24 Dec 2026.
Console is the admin console of **Fjordbase AS**, a fictional Norwegian company that sells a
hosted document-and-events API. Each customer is a *tenant*. Two kinds of people sign in:
Fjordbase **staff** (every tenant and the platform) and **tenant members** (their own
organisation, with what their role allows). All data is synthetic; seed text is English.

Port 8808, Go module `klar-console`, cookie `console_session`. Stack: Go `net/http`, SQLite
through `modernc.org/sqlite`, Elm on Klar.

## Product

1. A secret is shown once; the key really authenticates a request that appears in a request log.
2. Every webhook delivery can be opened: request, signature, response, attempts, resend.
3. A flag evaluation explains itself (rule, bucket, percentage).
4. A percentage rollout is sticky: raising it only adds tenants, and the editor says how many.
5. A role change takes effect at once, says whom it affects before it is saved, and can be
   checked by viewing the app as that member.
6. Money is exact: proration to the day, tiered usage, Norwegian VAT, credits, no floats.
7. An invited person can accept; an Owner's home answers "how much is used, what is next, what needs me".
8. Dangerous actions say what will happen, need a typed confirmation and land in an audit log
   naming the staff member, the impersonated member, the IP and the device.

## Roles and permissions

Two scopes. A staff user has one of five fixed roles (a Go map, `server/perms.go`); a member
belongs to one tenant and has one tenant role (five system roles shared by all tenants plus the
tenant's own custom roles, stored in `roles` and `role_permissions`).

Demo users (password `console-<role>-1`, listed by `GET /api/demo-users` with `--demo`):

| Person | Scope | Role | Email |
|---|---|---|---|
| Astrid Lund | staff | admin | astrid@fjordbase.example |
| Ingrid Solberg | staff | support | ingrid@fjordbase.example |
| Jonas Berg | staff | billing | jonas@fjordbase.example |
| Marte Nilsen | staff | engineer | marte@fjordbase.example |
| Sindre Aas | staff | viewer (read-only) | sindre@fjordbase.example |
| Kari Nordmann | member of Nordlys Energi AS | Owner | kari@nordlys.example |
| Ola Hansen | member of Nordlys Energi AS | Integrations (custom) | ola@nordlys.example |
| Emma Dahl | member of Nordlys Energi AS | Member (read-only) | emma@nordlys.example |

Platform permissions (23): `tenant.read`, `tenant.create`, `tenant.update`, `tenant.transition`,
`staff.read`, `staff.manage`, `plan.read`, `plan.manage`, `flag.read`, `flag.write`, `flag.publish`,
`invoice.read`, `invoice.manage`, `subscription.manage`, `billing.run`, `report.read`,
`audit.read`, `audit.export`, `impersonate.start`, `impersonate.write`, `delivery.read`,
`delivery.resend`, `platform.settings`.

| Platform area | admin | support | billing | engineer | viewer |
|---|---|---|---|---|---|
| Tenants read / create, edit / suspend, cancel, restore | all | read, edit | read | read | read |
| Staff administration (E3) | manage | read | read | read | read |
| Plans read / manage (E5) | both | read | both | read | read |
| Flags read / staging / production | all | read | read | all | read |
| Invoices read / manage, trials, bill run | all | read | all | read | read |
| Dashboard and reports | yes | yes | yes | yes | yes |
| Audit read / export | both | read | read | read | read |
| Impersonate start / with writes | both | start | - | - | - |
| Deliveries read / resend | both | both | read | both | read |
| Platform settings (E3) | yes | - | - | - | - |

Tenant permissions (31, nine groups: organisation 3, members 6, roles 2, security 5, API keys 4,
webhooks 4, usage 2, billing 4, features 1; the plan's text says eight groups, its list has nine).
System tenant roles: Owner (all 31), Admin (all but `billing.cancel`, `sso.manage`), Developer
(reads, API keys, webhooks), Billing (reads and the Billing group), Member (the nine `*.read`).
A custom role has a base role and its own grants or denials; the effective set is the base's
grants with the role's own rows applied, resolved on every request (no cache). Staff on a tenant
page use a fixed map from staff role to tenant permissions (`staffTenantPerms`).

Route scopes: `platform` (staff permission), `tenant` (`{tenant}` in the path; another tenant is
404 for a member, a missing permission 403, a closed tenant 409 `tenantClosed` except `closedOK`
routes, a write on a suspended tenant outside Billing 409 `tenantSuspended`), `signedIn`, `open`.
Writes need an `Idempotency-Key` (sign-in is exempt), run in one transaction and are audited.

## Screens

State per screen: `built`, with what was left out on purpose.

| # | Route | Screen | Slice | State |
|---|---|---|---|---|
| 1 | `/sign-in` | Sign in | S2 | built (demo users by scope; a 401 elsewhere returns here with a message and comes back to the same address) |
| 2 | `/invite/{token}` | Accept invitation | S6 | built (B16): no shell; a card with organisation, role and inviter, name + password (10+, repeated); used, withdrawn, expired and unknown tokens each a `StatusPage` (unknown says only "This link is not valid"); a signed-in person is asked to sign out first. Plain TextInput/PasswordInput, not `Klar.Form` |
| 3 | `/` (staff) | Dashboard | S3, S22 | built: tiles for organisations, trials, members, invitations, MRR, overdue, requests and webhooks, each with its own request and retry; four charts; "Needs attention"; the order of the sections follows the role |
| 4 | `/` (member) | Organisation home | S22 | built: usage meters, the next invoice, "Needs your attention", a checklist for a new organisation |
| 5 | `/tenants` | Tenants | S2, S4 | built: search, sort, paging, filters status, plan, country, region, tag, created, MRR in the address; CSV export link with the list query, saved views (the person's own on the server; three fixed and locked ones, of which one can be made the default), bulk add/remove tag across pages, quick pills Trials, Suspended, Enterprise (S4, 15 Dec: "Trials ending" and "Past due" have no server filter yet, so the pills are Trials and Suspended); not built: a row menu (the row opens the organisation) |
| 6 | `/tenants/new` | New tenant | S5 | built (15 Dec, B14): four steps, slug check while typing, plan cards with the price in the tenant's currency (no invoice estimate until S19), one POST, a 422 returns to its step; the result page shows the owner's accept link once |
| 7 | `/tenants/{id}` | Tenant overview | S3, S4 | built: facts, stats, the lifecycle with its actions for staff (SplitButton, ConfirmDialog with reason and typed slug), the suspended Alert, Recent activity (Timeline from the trail) (S3, S4) |
| 8 | `/tenants/{id}/edit` | Edit tenant | S4 | built: Form.Spec form, 422 on the fields, 409 with ConflictResolver and merge (C6), LeaveGuard (leaving asks; a lost session keeps the draft); theme Select (S4 done) |
| 9 | `/tenants/{id}/members` | Members | S3, S5 | built except two filters (15 Dec, B14): search, sort, paging, filters status and second factor in the address; a row opens the member; bulk set role and deactivate across pages (the last Owner and yourself are skipped and reported); CSV export; not built: filters for role and last seen (the server takes the role) |
| 10 | `/tenants/{id}/members/{uid}` | Member | S5, S7, S8 | built (S8, 16 Dec: "View as member" button and dialog added): facts, role Select that saves at once with an Undo toast, sessions with Revoke, trail, Deactivate / Reactivate dialogs (`lastOwner` shown in the dialog); effective access built in S7 (`Accordion`, each permission "from Developer" or "own") |
| 11 | `/tenants/{id}/invitations` | Invitations | S6 | built (B16): status filter, search, sort, paging in the address; row menu Copy link (only after a Resend in this visit: the server keeps a hash), Resend (disabled after 5), Revoke with an Undo toast (restore within 60 s) |
| 12 | `/tenants/{id}/invitations/new` | Invite members | S6 | built (B16): `Spec.rows` of email + role, several addresses typed or pasted into one field become rows, row errors from the server (`invitations.N.email`), seats left and the price of an extra seat (informational: seats do not block an invitation), the result list with the links |
| 13 | `/tenants/{id}/roles` | Roles and permissions | S7 | built (B16): `PermissionMatrix` (system columns locked, custom roles editable by cell, row, column, keys), filter, unsaved marks, Save and Discard, the impact `ConfirmDialog` (per change the role, permission and members affected, plus warnings), the own-`role.manage` guard with an `Alert`, a refused save keeps the marks, New role dialog, `LeaveGuard` through `Pages.isDirty`, links to every role |
| 14 | `/tenants/{id}/roles/{rid}` | Role | S7 | built (B16): name, description, base, effective access, members with the role (a plain list, not a `ServerList`), "Add members" `Drawer` with `MultiSelect` `serverSearch` saving through the members bulk route, Delete (`roleInUse` shown in the dialog); cut: `Compare` with another role |
| 15 | `/tenants/{id}/support-access` | Support access | S8 | built (16 Dec): the customer's consent as a `Radio` (off, 24 hours, 7 days, until withdrawn) with a `ConfirmDialog` that says what happens (switching off ends running sessions), disabled with an `Alert` for staff and for members without `security.manage`, the past sessions of the tenant in a `Table`; also a sidebar entry for a member and a button on the tenant overview |
| 16 | `/impersonations` | Support sessions | S8 | built (16 Dec): `ServerList` (filters status and mode, search, sort, query in the address), a row opens a `Drawer` with the session and its audit rows (`Timeline`, both names), End now for `impersonate.start`; sidebar entry for `audit.read`. Also the "View as" dialog (Member page, and "View as Owner" on the tenant overview) and the banner (`Alert.banner` in `AppShell.banner`, on every route during a session) |
| 17 | `/audit` | Audit log | S9 | built (16 and 24 Dec): `ServerList` (filter bar on entity, kind of actor, "On behalf of" and date; search over summary, name, IP; sort; query in the address), a row opens a `Drawer` (who, kind, on behalf of, organisation link, IP, device, the changed fields as `Diff.viewStatic`, the two "All from..." links that search the name or the IP), CSV export for `audit.export`. Cut: saved views |
| 18 | `/tenants/{id}/audit` | Audit (tenant) | S9 | built (16 Dec): `AuditLog` of the tenant's rows with "Show more" (25 at a time, 200 at most), diffs, "as <member>", CSV export (audited as a row of the tenant); sidebar entry for `org.audit`, link under Recent activity |
| 19 | `/search` | Search | S10 | built (16 Dec): `TextInput` with Enter and a Search button, the text in the address (`?q=`), results by kind in `ListItem` lists with the exact "Go to" hit first, `EmptyState`, `RemoteView` with retry; scope as the palette. Cut: counts per kind in the page |
| 20 | `/settings/profile` | Profile | S3 | built (name, own sessions, end another session; a plain text field and button; the change-password card is from E2) |
| 21 | `/settings/appearance` | Appearance | S3 | built (language, mode, density, theme, UTC switch; the preview card is one alert) |
| 22 | `/tenants/{id}/api-keys` | API keys | S11 | built: `Table` with quick choices (active, expiring, never used, revoked), Rotate and Revoke (the name is typed), a new secret shown once in a `CopyField`, "Check a key", a `Drawer` with facts, requests per day and trail |
| 23 | `/tenants/{id}/api-keys/new` | New API key | S11 | built: `Form.Spec` with name, environment, scopes, expiry and address list; the secret once with a `curl` line, Done waits for the box |
| 24 | `/tenants/{id}/api-requests` | API requests | S12 | built: ServerList with search and a response-class filter, Drawer with JsonViewer and the refusal explained; the list does not follow the changes poll (requests are not audited), it refreshes on reload |
| 25 | `/flags` | Flags | S13 | built: `ServerList` with filters and search, the state per environment, the New flag dialog with a key check while typing |
| 26 | `/flags/{key}` | Flag | S13-S15 | built: editable targeting per environment (S14: switch, rule cards with RuleBuilder and live counts, Sortable order, default rule and off variation, exposure diff, comment, undo/redo, conflict view); S15: overrides table with a tenant `Select` (server search), tab History (versions, `AuditLog` with `Diff.json`, Revert to this), Compare environments, Copy targeting from staging (one `History` step in the production editor); cut: the bulk "Add flag override…" on Tenants (the server route exists) |
| 27 | `/tenants/{id}/features` | Features | S15 | built: a member sees the customer flags as Included / Not included (from `GET T/features`: no reason, no bucket); staff see every flag evaluated for the tenant in a chosen environment with the reason and bucket, and Add override (dialog) changes the row without a reload; no Change plan link yet (billing is S18) |
| 28 | `/tenants/{id}/webhooks` | Webhook endpoints | S16 | built (16 Dec 2026): `Table` with the 7-day success share as a progress bar, the reason a disabled endpoint carries, row menu Edit / Enable or Disable / Delete; New and Edit are a `Drawer` form (URL, description, event types as a checkbox `Tree` by group or all, "Demo" receiver behaviour as a `Radio`); the signing secret of a new endpoint is shown once in a dialog (`CopyField`) |
| 29 | `/tenants/{id}/webhooks/{eid}` | Endpoint | S17 | built (16 Dec 2026): tabs Overview (14-day stacked bar chart with its data table, facts, signing secret `whsec_...ab12` with Roll (overlap 0 or 24 h; the new secret is shown once), Enable or Disable, the Send test event dialog with a `Select` of the subscribed types and the example in a `JsonViewer`, then the receiver's code and a link) and Deliveries (the log scoped to the endpoint, bulk resend). The scoped list keeps no query in the address |
| 30 | `/deliveries` | Delivery log | S17 | built (16 Dec 2026): `ServerList` with filters status, event type, HTTP class, created; `?tenant=` and `?endpoint=` in the address narrow it; `Table.expandedRow` lists the attempts; bulk resend of the ticked rows or all matching minus the unticked (cap 1 000, the dialog says how many); saved views (fixed: Failed, Retrying); server CSV. No date-range picker: the filter bar has created on or after / before |
| 31 | `/deliveries/{id}`, `/tenants/{id}/deliveries/{did}` | Delivery | S17 | built (16 Dec 2026): `Splitter`; left the facts and the attempts as a `Timeline` (click an attempt), right tabs Request (headers in a `CodeBlock` with the `Console-Signature` line highlighted, body in a `JsonViewer`, a Raw view with download), Response, Event; Resend adds a manual attempt. A member sees No access on `/deliveries` |
| 32 | `/plans` | Plans | S18 | built: plan cards, the comparison, a price calculator that agrees with the server, Edit for `plan.manage` |
| 33 | `/tenants/{id}/usage` | Usage | S18 | built: meters against the plan, a daily line or bars per month per metric, the quota alert, CSV for `usage.export` |
| 34 | `/invoices` | Invoices | S19 | built (17 Dec): `ServerList` with `Table.money`, filters status, currency, overdue, dates and tenant, a totals line per currency from the server's `totals`, CSV; no saved views, no Run billing (S21) |
| 35 | `/invoices/{id}`, `/tenants/{id}/invoices/{iid}` | Invoice | S19, S21 | built (S21): lines, VAT note, balance applied, payments, credit notes, dunning `StateMachine`, attempts `Timeline`, and for staff Record payment, Retry, Credit note and Void |
| 36 | `/print/tenants/{id}/invoices/{iid}` | Print invoice | S19 | built: in the invoice's own language (nb for Norway, en otherwise), seller and buyer blocks, MVA or the VAT note, `printPage` port |
| 37 | `/tenants/{id}/billing` | Billing | S19, S20 | built (S20, 17 Dec): the read form of S19 plus Change plan (dialog with `Compare`, interval, seats, "Applies now" / "Applies on <date>", the server preview line by line, `previewChanged` asks again; it opens with the plan, interval and seats the subscription has), the scheduled-change `Alert` with Cancel change, Cancel at period end and Resume, and for staff Extend trial; S21 (17 Dec): the payment demo buttons (staff) |
| 38 | any | Not found, No access, Organisation closed | S2, S20 | built: Not found and No access (S2); Organisation closed (S20, 17 Dec): Main shows `Page.OrgClosed` in place of every page when the session says `tenantClosed`: the closing date, when the data is removed, three CSV downloads (`org.update`) and Restore organisation (`billing.cancel`) |
| 39 | `/reports/revenue` | Revenue report | E1 | built (DateRangePicker snapped to months, ToggleGroup NOK or per currency, stacked bar, Table with footerSum on Net, per-currency tables and rates, CSV; No access for a member) |
| 40 | `/reports/usage` | Usage report | E1 | built (metric and month Selects, bar chooses the month, ServerList with plan and over-quota filters, CSV; query in the address) |
| 41 | `/tenants/{id}/security`, second-factor page (shown by Main) | Security | E2 | built (four sections saved separately, impact line, domains with the TXT record in a `CodeBlock`, live sessions; the enrolment page with `PinInput`; a change-password card on Profile). Domains and sessions are plain rows, not a `Table`; the Support access page stays its own nav item |
| 42 | `/outbox`, `/tenants/{id}/outbox` | Outbox | E3 | built (banner "Simulated: nothing is sent", `ServerList` with a kind filter and search, a `Drawer` with the message rendered by `Markdown`; the tenant page is for `org.audit`, the platform page for `delivery.read`) |
| 43 | `/staff`, `/settings/platform`, `/tenants/{id}/notes` | Administration | E3 | built (staff table with add, edit, deactivate and the five fixed roles as a locked `PermissionMatrix`; the own role is locked, and another administrator changes it; platform settings with the seller, a masked organisation number, dunning days, payment terms, five Markdown templates with a sample-invoice preview and a `ConflictResolver`; the notes are a route linked from the overview, not a tab: a `CommentThread` with post and resolve) |
| 44 | `/rollouts` | Rollouts | E4 | built (`Kanban` with Draft, 1 %, 10 %, 25 %, 50 %, 100 % and Ended; a move is one stage at a time: the same column is ignored, a skip is not sent and an `Alert` says so, the next stage is applied at once and saved, put back with the server text when refused; a card opens a `Drawer` with the progress, the 24-hour health of exposed and not exposed tenants, pause, resume, next stage, complete and roll back with a `ConfirmDialog`; a modal plans a draft; the flag editor shows "Managed by rollout" with a link in place of the fallthrough control). Not built: the early move with a comment (`force`) has no button, only the API |
| 45 | plan editor (`/plans/{id}/edit`, `plan.manage`) | | E5 | built (17 Dec 2026): details and limits, new price version (a `Form` with one row per currency, `Form.setCurrency`), move subscriptions, compare, archive; no "new plan" screen yet |
| 46 | `/events` | Event log | E6 | built (17 Dec 2026): tenant filter is the address (`?tenant=`), not a filter-bar field |
| 47 | `/tenants/{id}/sso`, `/sso/{slug}` | Single sign-on | E7 | built (24 Dec 2026): a `Stepper` over four cards (Configure with a `Form.Spec` form and the parsed certificate, Test, Activate, Require with the members outside the verified domains), read by `security.read`, changed by `sso.manage`; reached from the Security page and the palette. `/sso/{slug}` is the page of the simulated identity provider (no shell, three members, only with `--demo`) |

## Access to the pages (S24, 24 Dec 2026)

The session answers two lists: `permissions` (the person's own scope) and `tenantPermissions` (what the person may do in an
organisation: for staff the fixed map `staffTenantPerms`, for a member the same as `permissions`). Pages, buttons and the
command palette follow them; the server decides in the end. `scripts/browser-errors.test.mjs` holds the table of 43 addresses
by 8 demo users (page, No access, Not found) and fails on any refused request a page sends by itself.

## Data model (migration 1, built in S1)

`tenants` (list copies `plan_key`, `seats`, `mrr_nok_minor`, rewritten by `applySubscription`),
`users` (kind staff or member, `email` unique across all tenants, `mfa` seeded and only shown),
`roles` and `role_permissions` (system roles have `tenant_id` NULL; custom roles store only their
own grants and denials), `sessions` (SHA-256 of the token, `last_seen_at` at most once a minute,
IP, device, `impersonation_id` for S8), `idempotency`, `audit_log`
(actor kind, IP, device, tenant, on-behalf-of), `invitations`, `plans`, `plan_prices` (a price is
never rewritten; a change is a new version), `plan_limits`, `fx_rates`, `platform_settings`,
`number_series`. Later slices add their tables as new migrations (plan section 3).
The preferences, the saved views and the notifications of each person are in klar-go's `klar_preferences`, `klar_saved_views` and
`klar_notifications` since migration 20. A notice has no tenant column; the organisation it is about is `params.tenantId`.

Decisions taken in S1 (14 Dec 2026):

- MRR (`mrr_nok_minor`) is the plan's monthly price plus seats times the seat price, converted
  with the month's rate; only an `active` tenant counts. S19 replaces it with the subscription's price.
- `delete_after` is a date (`YYYY-MM-DD`) in JSON as `deleteAfter`; a moment is Unix milliseconds
  in a field named `at` or ending in `At`; `supportAccessUntilAt` for the support-access window
  (`9999-12-31` means until revoked).
- The route for a tenant (`GET T/`) is `/api/tenants/{tenant}` without a trailing slash.
- A custom role stores only its own differences from its base, so `role_permissions` has far
  fewer rows than the plan's 7 000 (the 5 system roles store all their grants).
- Preferences hold five keys (`locale`, `mode`, `density`, `theme`, `zone`); `PUT /api/preferences`
  accepts any subset and answers 400 on an unknown key and 422 on a value that is not allowed. klar-go serves it since 27 Dec 2026 and writes the audit
  row `preferences.update`, which the log tells in the words of the settings page.
- A support view reaches no personal matter of the member: the preferences, a save of the views and the whole inbox answer 403
  `blockedWhileImpersonating`, the shell shows no bell, and the Appearance page and the palette offer no preference.
- Sign-in is throttled per address: five wrong passwords inside a minute give 429.

Decisions taken in S2 (15 Dec 2026):

- Client routes are paths. `/` and `/sign-in` while signed in replace the address with `/tenants` for staff
  with `tenant.read`; for a member they show Not found until S3 gives members a start page.
- The sign-in page fills the password of a demo user as `console-<role>-1` (the server's demo-users answer
  deliberately carries no password, TestDemoUsersOnlyWithDemo).
- `--public <dir>` serves the client from disk; without it the embedded `public/` files are served. Any path
  that is no file, outside `/api/` and `/v1/`, answers `index.html`.

## Billing data (S19, 17 Dec 2026)

Migration 10: subscriptions, invoices, invoice_lines, payments, subscription_changes, credit_entries, mrr_monthly. No outside payment service exists: payments are rows the simulator and the seed write. A subscription is anchored on the day its organisation was created; the invoice of a period is issued on its first day, due 14 days later, and carries the plan, the seats and last month's usage priced by `priceUsage`, with what the plans of that month included (`billing_usage.go`). `priceInvoice` (billing_calc.go) is the one function the seed, the upcoming invoice and the wizard's estimate call. A subscription pins the price version in effect on its current period's first day; `applySubscription` now reads the subscription (a yearly one counts a twelfth of its year in MRR). Credit notes are positive amounts; the list totals subtract them. Numbers are gapless per series (INV, CN) in the order of issue; search resolves them. `POST /api/tenants/estimate` and the answer of `POST /api/tenants` carry `firstInvoice`.

## Plan changes, trials, suspension and closing (S20, 17 Dec 2026)

- `previewChange` is the one function behind `preview-change` and `change`. Same interval and a price of the target (plan plus seats, the price version in effect today) at or above the current: effect `now`, a proration invoice (`reason change`, status open, due in 14 days) with a credit line (old price x remaining / days) and a charge line, `remaining` counting the change day; the plan, seats and `price_version` of the subscription change at once and `applySubscription` rewrites the list copies. Lower price or another interval: effect `scheduled`, `pending_*` set with `pending_from = period_end`, no invoice. In a trial a change applies now and costs nothing. Seats below the active members: 422 on `seats`. The write must send the `effect` and `previewTotalMinor` it was shown, else 409 `previewChanged` with the new preview in `current`.
- `cancel` and `resume` set `cancel_at_period_end` (the tenant keeps working until the period ends); `cancel-change` clears `pending_*`. Each may be pressed twice: the second time answers 200 and changes nothing. `cancel` also drops a scheduled change, and while the end is set a change that would be scheduled is 422 on `planKey`. Each of them writes a row in `subscription_changes`. Staff use the same routes through the tenant scope; their client permission is `subscription.manage`.
- Trials: `extend-trial` adds 1-30 days to `trial_ends_at` (and to a trialing subscription period end), at most two times (`trial_extensions`), then 409 `trialLimit`; the bulk form skips and reports tenants not in trial or at the limit.
- A suspended tenant refuses every tenant write outside the Billing group (409 `tenantSuspended`), reads and bills as before; a closed tenant refuses every tenant route for its members except `GET T/`, the three closure files and `POST T/restore` (409 `tenantClosed`); `closure/*.csv` is 409 `notClosed` for an open tenant. Restore makes the tenant and the subscription active, and lets the period go on when an invoice covers today (one that is void or credited in full covers nothing); otherwise it clears the pending change, starts a period today (a month or a year by the interval) and invoices it; it is audited as `tenant.restore`.
- The scheduled change is applied by the bill run (S21); S20 only stores it.

## Single sign-on (E7, 24 Dec 2026)

- Migration 16: `sso_connections`, one SAML connection per organisation: `draft` -> `tested` (a passed test) -> `active`; `enforced` only on an active one. Saving makes it a draft again; while it is enforced it cannot be edited (409 `ssoEnforced`), and the last verified domain cannot be removed (409 `ssoNeedsDomain`).
- The test reads the certificate's dates: under 30 days left passes with a warning, expired or not yet valid fails. Testing an active connection never changes its state.
- Enforced: a right password of a member who is not an Owner answers 409 `ssoRequired` with the organisation's slug in `current`; a wrong password answers as always. Owners keep the password as the way back in when the provider or its certificate fails. Staff, sessions already open, an accepted invitation and the demo switch are not affected.
- The identity provider is simulated and exists only with `--demo`: `GET /api/sso/{slug}` lists three members, `POST /api/sso/{slug}` signs one of them in (audit `auth.sso`). The security policy of the organisation (address list, second factor) still holds.
- Seed: Nordlys active, not required, 530 days left; Vestkyst active, 20 days left; Hafslund a draft whose certificate has expired. The certificates are byte-identical between two seeds of one day.
