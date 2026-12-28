# Console

The admin console of **Fjordbase AS**, a fictional Norwegian company that sells a hosted
document-and-events API. Staff see every tenant and the platform; tenant members see their own
organisation. Go server, SQLite, Elm client on Klar.

Plan: `plans/apps/console.md`. Specification: `SPEC.md`. Friction with Klar: `FINDINGS.md`.

## Status

Every slice of the plan is built, required (S1 to S24) and optional (E1 to E7): 51 client routes and 47
screens (`SPEC.md` lists each with its state), 5 staff roles, 5 system tenant roles and custom roles,
Norwegian and English, light and dark. All data is synthetic. What each slice added is at the end of
this file.

**Simulated, inside the app.** Nothing leaves the machine:

| Part | What stands in for it |
|---|---|
| The customers' webhook receivers | `deliver.go` answers for each endpoint by its "Demo" behaviour (healthy, flaky, slow, down, gone); the request and its signature are real |
| Payments and cards | rows written by the bill run and the "Payment demo" buttons on Billing; there is no payment provider |
| Mail | the outbox (`/outbox`): every message is stored and shown, none is sent |
| DNS for domain checks | the table `simulated_dns` |
| The SAML identity provider | `/sso/{slug}`, only with `--demo` |
| Customer activity | the ticker (`--simulate`): sign-ins, usage, events, deliveries, renewals |

## Guided tour

Five minutes, the same steps as `scripts/browser-tour.test.mjs`. Start with `node scripts/run.mjs`, sign in
with the demo users on the sign-in page; "Switch to ..." in the user menu changes person in one click.

1. **Ingrid Solberg** (support). "Needs attention" on the Dashboard names a disabled endpoint of Nordlys Energi AS. Open it. A tenant that is open has its
   own group at the top of the side menu (Members, API keys, Billing and the rest the role may read), and its name stands above every page.
2. The endpoint was disabled automatically after 72 hours of failures. Enable it, "Send test event": 200. On Deliveries choose
   Failed, tick the page, Resend selected. Open a delivery: the signed request, the payload, every attempt.
3. Nordlys, Roles and permissions: take "Revoke API keys" from the custom role Integrations. The dialog says how many
   members it touches.
4. Members, Ola Hansen, "View as Ola", with a reason. A banner stays on every page and New key is gone. Stop. The audit log
   says "Ingrid Solberg as Ola Hansen".
5. Switch to **Kari Nordmann** (Owner of Nordlys). Home: 83 % of the month's API calls used, the next invoice, what needs her. API
   keys, New key: the secret is shown once, with a `curl` line that works. API requests then lists the call.
6. Switch to **Marte Nilsen** (engineer). Flags, `new-export-pipeline`: Copy targeting from staging; the save bar says how many
   organisations are added and that none is removed. "Try it" explains Vestkyst Logistikk AS (rule 1) and a Starter organisation (its bucket).
7. Switch to **Jonas Berg** (billing). Nordlys, Billing, Change plan to Scale: "Applies now", with the credit and the charge to the øre.
   Open the new invoice and print it: a Norwegian invoice with MVA.
8. Appearance: Norsk bokmål, Dark, Compact, UTC.

## Run and test

```sh
npm run build                        # Elm to public/main.js (then run the next line)
node scripts/run.mjs                 # the demo on http://127.0.0.1:8808 (--demo --simulate; --port 0 for a free port)
node scripts/run.mjs --test          # go test ./server -short
npm test                             # the same
npm run test:browser                 # the first browser file (port 0, small seed, fixed clock)
node --test scripts/browser-tour.test.mjs   # any other browser file, one at a time
npm run verify                       # build + Go tests + browser
```

Go is not on the path: the scripts use `apps/kitchen-sink/.tools/go/bin/go.exe` through
`scripts/lib/go.mjs`. A database is created at `data/console.sqlite` (git-ignored) and is never
reset by startup; use a fresh `--db` with `--clock`.

**Before the first start on a database from before 27 December 2026, stop the server and copy the file** (`data/console.sqlite`, and the
`-wal` and `-shm` files beside it when they are there). Migration 20 moves the preferences, the saved views and the notifications into
klar-go's tables and drops the application's own; an older build cannot open the file afterwards.

| Flag | Meaning |
|---|---|
| `--host` | listen address, loopback only (default `127.0.0.1`) |
| `--port` | default 8808; `0` picks a free port |
| `--db` | SQLite file, default `data/console.sqlite` |
| `--demo` | seed the demo company when the tables are empty; registers `GET /api/demo-users` |
| `--seed-size` | `small` or `full` (default `full`) |
| `--simulate`, `--simulate-interval` | simulated activity, one step per interval (default 8 s) |
| `--clock <RFC 3339>` | start the clock at this time; needs `--demo` |
| `--poll-ms` | the change-poll interval returned in `GET /api/session` as `pollMs` (default 10000) |
| `--public <dir>` | serve the client from this directory instead of the embedded `public/` files |
| `--fault <path>` | **test only, needs `--demo`**: that API path, or several separated by commas, answers 500 (exit 2 with "--fault needs --demo" otherwise) |

The server prints `Console ready at http://127.0.0.1:<port>` as its last line before serving.

## Demo users

The sign-in is a demo facility. Passwords are synthetic: `console-<role>-1`.

| Person | Email | Password |
|---|---|---|
| Astrid Lund, staff admin | astrid@fjordbase.example | console-admin-1 |
| Ingrid Solberg, staff support | ingrid@fjordbase.example | console-support-1 |
| Jonas Berg, staff billing | jonas@fjordbase.example | console-billing-1 |
| Marte Nilsen, staff engineer | marte@fjordbase.example | console-engineer-1 |
| Sindre Aas, staff viewer | sindre@fjordbase.example | console-viewer-1 |
| Kari Nordmann, Owner of Nordlys Energi AS | kari@nordlys.example | console-owner-1 |
| Ola Hansen, Integrations (custom role) | ola@nordlys.example | console-integrations-1 |
| Emma Dahl, Member (read-only) | emma@nordlys.example | console-member-1 |

Only these eight users have a password; every other seeded person has an empty hash.

## Seed

`seedDemo(store, today, size)` seeds per area, each only when its anchor table is empty, with
its own stream `rand.NewPCG(20260101, area)`: reference data (plans, prices, limits, exchange
rates, system roles) and core (tenants, staff, members, custom roles, invitations, sessions,
audit). Two runs with the same date and size give the same rows.

| Table | Small (tests) | Full (demo) |
|---|---|---|
| tenants | 80 | 1 200 |
| members / staff | 500 / 12 | 36 000 / 12 |
| plans / prices / limits / exchange rates | 5 / 36 / 15 / 125 | same |
| invitations | 59 | about 4 000 |
| sessions | 40 | 1 500 |
| audit rows (core) | 250 | 20 000 |
| API keys / request log | 80 / 400 | 6 000 / 20 000 |
| events / deliveries | 300 and their deliveries | 30 100 / 45 700 |
| invoices | fewer | 13 300 |
| daily usage | six organisations | about 200 000 |

Named records (by slug): `nordlys` (Nordlys Energi AS, Growth, 86 members, Kari, Ola, Emma, a
deactivated member, four custom roles, 9 pending and 2 expired invitations), `vestkyst` (Scale,
40 members), `big-org` (Enterprise, 2 400 members in the full seed, 210 in the small one),
`dunning-demo` (suspended by dunning), `trial-ending` (trial ends in 2 days), `closed-org`
(cancelled 10 days ago), `over-cap` (Free). Edge cases: `long-name` (120 characters),
`blabaroy-sjomat` (æøå), `oneill-sonner` (apostrophe and ampersand), `minimal-org` (every optional
field empty, including the address), `sum-consulting` (a name that starts with `=`), the
deactivated member `deaktivert@nordlys.example`, and `big-org` with 200+ members.

## API

`server/routes.go` is the whole route table with the permission of every route; `TestEveryRouteIsHit` calls each of them. The rules, and the
routes of the first slices:

Errors are `{code, message, fields}` (COMMON 1.11). A change needs `Content-Type: application/json`
and an `Idempotency-Key`; moments are Unix milliseconds in fields named `at` or ending in `At`.
Lists take `page`, `pageSize` (at most 200), `sort`, `dir`, `q`, `from`, `to` and their filters;
an unknown sort key or filter value is 422 with the parameter's name.

| Route | Who | Answer |
|---|---|---|
| `GET /api/health` | open | `{"status":"ok","app":"console","schema":20}` |
| `POST /api/session`, `GET /api/session`, `DELETE /api/session` | open, signed in | sign in (no key), the session, sign out |
| `GET /api/demo-users` | open, `--demo` only | the eight demo users without passwords |
| `POST /api/session/switch` | open, `--demo` only | sign in as one of the eight demo users without a password (the old session ends) |
| `PUT /api/profile`, `GET /api/profile/sessions`, `DELETE /api/profile/sessions/{id}` | signed in | name 1-120; own sessions (the current one marked); end another session (the current one is 409) |
| `GET /api/dashboard/{tile}` | staff, `report.read` | tiles `tenants`, `trials`, `members`, `invitations`, `requests` (counts; S12); other tiles arrive in S16-S22; unknown tile 404 |
| `PUT /api/preferences` | signed in, not in a support view | klar-go: any part of `locale`, `mode`, `density`, `theme`, `zone`; answers them all |
| `GET /api/permissions` | signed in | the 31 tenant permissions in nine groups and the five system roles |
| `GET /api/plans`, `GET /api/plans/{id}` | signed in | plans with current prices and limits |
| `GET /api/tenants` | staff, `tenant.read` | list; filters status, plan, country, region, tag, industry, from, to, mrrMin, mrrMax; sorts name, status, plan, seats, mrr, created, lastActivity |
| `GET /api/tenants/{tenant}` | tenant scope, `org.read` | the tenant with counts, the caller's permissions and `trail` (last ten audit rows) |
| `PUT /api/tenants/{tenant}` | tenant scope, `org.update` | edit with `version`; 409 `conflict` with `current` |
| `POST /api/tenants/{id}/transition` | staff, `tenant.transition` | `event`, `reason` (10+ for suspend, cancel), `confirm` = slug for cancel |
| `POST /api/tenants/bulk` | staff, `tenant.update` | `ids` or `matching` + `except`; `addTag`/`removeTag`; at most 500 rows |
| `GET /api/tenants/tags`, `GET /api/tenants/export.csv` | staff, `tenant.read` | distinct tags; CSV of the list's filters, audited |
| `GET`, `PUT /api/saved-views/{list}` | signed in; `PUT` not in a support view | klar-go: the person's own `{views, default}` for `tenants` and `deliveries`; `views` is `null` before the first save, `default` the key of a fixed view; at most 100 views and 64 KiB |
| `GET /api/tenants/{tenant}/members`, `.../members/{id}` | tenant scope, `member.read` | list (filters role, status, mfa, from, to) and detail with sessions, trail and the roles to offer |
| `POST /api/tenants`, `GET /api/tenants/slug-available` | staff, `tenant.create` | S5: create a tenant and its owner invitation in one transaction (201, `acceptLink`); free slug check with a suggestion |
| `PUT .../members/{id}`, `POST .../deactivate`, `POST .../reactivate`, `DELETE .../sessions`, `POST .../members/bulk`, `GET .../members/export.csv`, `GET .../members/roles` | tenant scope, `member.update` / `member.deactivate` / `session.revoke` / `member.read` | S5: role and name with the version (409 `conflict`, `lastOwner`, or `self` for the own role), deactivate (not yourself, not the last Owner), reactivate (seats), bulk `setRole` / `deactivate` with per-id results |

| `GET /api/notifications`, `POST /api/notifications/read`, `POST /api/notifications/dismiss` | signed in, not in a support view | klar-go: own rows `{items, unread}`, the organisation a notice is about in `params.tenantId`; read and dismiss take `{ids}` and answer the inbox (another person's id changes nothing) |
| `GET /api/changes?since=` | signed in | the newest audit id and the changed entities the caller may read, `unread` and `newestNotification` (which tell the client when to ask for the inbox) |
| `GET /api/search?q=` | signed in | S10: `{items: [{kind, id, tenantId, label, description, exact}], more: [kind]}`, exact hits first, then names in which a word starts with the text (those that start with it first), slugs and emails by prefix; under two characters an empty list; only what the caller may read |

A member gets 404 for another tenant and 403 for a missing permission.

## Against the bar (COMMON 2.2)

Measured 24 Dec 2026. The machine was at 90 to 100 % load from other work the whole time, so times are upper limits.

| | Bar | Now |
|---|---|---|
| Routed screens | 24+ | 47 (51 client routes) |
| Application code | 18 000+ (Elm 8 000, Go 6 000, Go tests 2 000) | Elm 50 281, Go 17 600 (and 4 000 of seed), Go tests 9 100 |
| Largest table at the full seed | 50 000+ | `usage_daily`, about 200 000; five tables over 30 000 |
| Full seed | 15 s idle, 80 MB | 79.6 MB; 25 s on the loaded machine (26 s of CPU; it was 99 s before the seed fix); idle time not measured |
| Small seed | under 1 s, 600 rows | 0.2 s; the largest table has 512 members |
| Roles, permissions, demo users | 4+, 12+, 6+ | 10 and custom, 23 + 31, 8 |
| Go test functions, coverage | 60+, 70 % | 193 (25 Dec), 83.3 % (measured 24 Dec) |
| `go test ./server -short` | 20 s idle, 60 s loaded | 27 to 60 s loaded (154 s once, with the machine out of CPU); idle not measured |
| elm-test cases | 15+ | 196 (26 Dec) |
| Browser | 22+ cases, each file under 4 min | 174 cases in 28 files, all green one file at a time (26 Dec); the longest file 51 s on 25 Dec, 172 s on a loaded machine |
| klar-lint | 0 and 0 | 0 and 0 (2 findings verified by hand) |
| Largest Elm module, Go file | 800, 600 | 800, 564 |
| `main.js` | 3.5 MB | 6.8 MB, over: Klar itself is most of it (the app uses 93 of its modules) |

Speed at the full seed (`node scripts/perf.mjs`, median of 7; every line was within budget):

| | Budget | Now |
|---|---|---|
| Start on an existing database | 2 s | 0.2 s |
| A list, page 1 | 100 ms | 3 to 13 ms; invoices with totals per currency 51 ms |
| A list, last page or with a search | 250 ms | 3 to 24 ms; searches in the big logs 25 to 81 ms |
| Dashboard tiles, reports | 300 ms | 2 to 94 ms |
| Every flag evaluated for one organisation | 100 ms | 34 ms |
| Sign in to the drawn dashboard | 1.5 s | 0.7, 1.3 and 1.8 s in three runs on the loaded machine |
| To a list with its rows drawn | 500 ms | 74 to 160 ms (one of twelve 609 ms) |

## Deploy

`npm run build`, then `go build -o <dir>/console ./server`: the client files are embedded (`public/embed.go`); a database is created beside it. `--public public` serves the files from disk instead.

## The /v1 API (S12)

`GET /v1/whoami` (any scope) and `GET /v1/documents` (scope `documents.read`; three fixed documents) answer
to `Authorization: Bearer <secret>` only; the session cookie opens nothing there and a bearer opens nothing under
`/api/`. Refusals, in order: no or unknown key 401 `invalidKey` (not logged), 401 `keyRevoked` / `keyExpired`
(a rotating key works until its grace ends), 403 `ipNotAllowed`, 403 `tenantSuspended`, 403 `insufficientScope`
(429 `quotaExceeded` is S18: hard cap of the plan). Every call with a known key is a row of `api_requests` (kept 7 days; the
ticker sweeps older rows); `last_used_at` is set by served calls, at most once a minute. The server answers /v1 in
`Config.Wrap`, in front of klar-go (`Server.inFront`). `node scripts/perf.mjs [--small]` measures
the budgets of COMMON 2.6 (the orchestrator runs it at the full seed).

## Plans, pricing and usage (S18)

`/plans` (any signed-in person) and `/tenants/{id}/usage` (`usage.read`; the CSV needs `usage.export`).
`priceUsage` is one function in `server/billing.go` and in `src/Pricing.elm`, with the same eight vectors in
`billing_test.go` and `tests/PricingTest.elm`. Tiers (`plan_tiers`) are graduated over the units above the included
amount; the last tier is open. Only served `/v1` calls (status below 400) count as `api_calls`; a hard cap (Free)
answers 429 `quotaExceeded` once the month's calls reach the plan. The 80 and 100 percent alerts are written once a
month (`usage_alerts`) with a "quota reached" notification to the owners. The small seed has usage for six
organisations (62 days each); the full seed for every live one. Nothing leaves the machine: there is no payment provider.

## Slice by slice

The shared core (27 Dec 2026): migration 20 (`preferences`, `saved_views` and `notifications` into klar-go's `klar_preferences`, `klar_saved_views` and `klar_notifications`; health reports schema 20). klar-go serves the three (`servePersonal` in `server.go`); `savedviews.go` is gone and `notifications.go` only tells who hears what. The two lists' fixed views are the client's (`fixedViews` in `Page/Tenants` and `Page/Deliveries`). Client: `Klar.Api` makes every request, reads every answer and keeps the `Idempotency-Key`s; `Transport.elm` is the one module that sends; `Context.write` makes a page's write, and `Context.writeAnew` one that sets a state (off and on, revoke and restore), with a new key for each press; `Page/ListViews.elm` reads and saves the views; a notice can be dismissed; the bell is not shown and no preference is offered in a support view; somebody else who signs in in the same tab starts with empty pages (`Main.From`). Go: `personal_test.go`, `migrate_personal_test.go`, `switch_test.go` (each such press twice); elm-test: `InboxTest`, `ListViewsTest`, `PreferencesTest`, `ApiTest`; six new cases in `browser-tenants` (somebody else in the tab, a late 401, a late sign-out, a save on its way when the session ended) and one in `browser-admin`. FINDINGS, last section.

A fresh tester (25 Dec 2026): migration 19 (`subscription_changes.from_interval`, `to_interval`; health reports schema 19). A refused save moves the focus to the field, the message or the conflict (`Context.refused`, `Out.FocusOn`); nobody changes their own role (`staff.go`, `member_write.go`: 409), and a role that a colleague changes is followed at the next poll; a list is read again when its page is opened again (`Context.openList`); a change between monthly and yearly billing is said in words; the seed has no moment after its own day and flag versions in order. Go: `seed_moments_test.go`, `own_role_test.go`; elm-test `CorrectionsTest`; new cases in five browser files.

A second fresh tester (25 Dec 2026): no migration. `Api.fieldUnder` and `Api.toSubmission` put the error of one value at the field that holds it; `Copy.EventTypes` has the event types in Norwegian; the pages before sign-in follow the device; the focus moves on when the element that had it goes; `server/seed_order_test.go` holds the seed's times in order. FINDINGS, last sections.

A third fresh tester (25 Dec 2026): no migration. `Conflict` sets what someone else saved beside what the person has written, in the endpoint drawer, Edit staff, a role, Security and a plan's details; `Api.changedMeanwhile` reads the newer record from the 409. The search finds a word inside a name (`wordStarts` in `search.go`). A plan's history carries the tiers of every version, and Compare versions shows every price and tier (`Page.PlanEdit.Comparison`). `Api.PlanWrite` writes and reads the numbers of the plan editor in the reader's language. Tests: `ConflictTest`, `PlanWriteTest`, `search_test.go`, and new cases in the browser files for webhooks, security, admin and planedit.

The closing check (26 Dec 2026): no migration. Single sign-on compares what someone else saved (`Page.Sso.Draft`, `Conflict`); the page's still parts are in `Page.Sso.Parts`. `GET /api/search` answers `more`, the kinds with more hits than it holds. A rollout someone else moved is shown as it is now, on the board and in the drawer. A change of the matrix that someone else has saved already leaves the draft (`Page.Roles.Draft`), and the focus after a step of a rollout goes to the button for the way on. The amounts in the outbox are written in English, as the messages are. The limits, name and description of a plan show their own errors. A control that turns itself off keeps the focus. Tests: `ConflictTest`, `PlanWriteTest`, `CorrectionsTest`, `RolesDraftTest`, `RolloutsTest`, `search_test.go`, `outbox_test.go`, and cases in the browser files for sso, roles, planedit, rollouts, flag-editor, shell and admin.

Library rounds (25 Dec 2026): migration 18 (drops the triggers `api_key_secret_once` and `webhook_secret_once`; health reports schema 18). An answer with a secret calls `Ctx.NoReplay`: the same request again is 409 `alreadyDone` and changes nothing, and the page says to revoke the new key or roll the secret. Since 27 Dec 2026 the same goes for invitations, a resent invitation, a new organisation (the owner's link) and the start of an authenticator. `Config.Wrap` and `App.Serve` replace the app's own listener, `Ctx.AuditIn` the corrected tenant, `App.Run` the ticker's own transaction. Client: find in the JSON of an event and a delivery, a refused cell in the permission matrix, Delivery scrolls with the page when narrow. What still stands is in `FINDINGS.md` ("After the three library rounds").

S24 (speed, the bar, the tour, 24 Dec 2026): migration 17 (event indexes made after the seed, two duplicates and an unused index dropped); the count of the audit, event, delivery and invoice lists reads one table; `tenantPermissions` in the session, so the controls of a staff role follow the server's map; links that open a searched list use `search=`; a date filter on the audit log; copy fields for links and secrets; counts of one. Browser files `browser-errors` (every address as every role, 404, offline, 500) and `browser-tour`.

Slice E7 (single sign-on, 24 Dec 2026): migration 16 (`sso_connections`). Server `sso.go` (`GET/PUT T/sso`, `POST T/sso/test`, `/activate`, `/enforce`; `security.read` to read, `sso.manage` to change), `sso_login.go` (the simulated identity provider `GET/POST /api/sso/{slug}`, only with `--demo`; `ssoRefusal` in the session policy answers a password with 409 `ssoRequired`), `seed_sso.go` (three Ed25519 certificates made from the seed). Client: `Page/Sso`, `Page/SsoLogin`, `Api/Sso`, `Copy/Sso`, the "Continue with SSO" offer on the sign-in page; `Api.Failure` now carries the server's `current`; an accepted invitation leaves the address `/invite/...`. Go: `TestSsoSeedIsDeterministic`, `TestSsoCertificateRules`, `TestSsoEnforceNeedsTestAndDomain`, `TestSsoRequiredOnPasswordSignIn`; browser file `scripts/browser-sso.test.mjs` (3 cases, JE7).

Slice S23 (language, dark, compact, narrow and keyboard pass, 17 and 24 Dec 2026): no migration, no new feature. `TestServerMessagesNorwegian` now sends one failing request per area file (33 cases: members, roles, keys, API requests, webhooks, deliveries, events, flags, rollouts, plans, subscription, payments, usage, reports, audit, domains, platform settings, preferences, profile, notes, staff, tenant create, closure, two-step, besides the earlier ones). Client: environment names translated on the rollouts board, its drawer and the Features staff view (`Copy.Rollouts.envName`, `flagHeading`, `statusHeading`); hand-built numbers replaced by `Format` (usage meter percent, rollout health shares, the MRR chart values on the dashboard and the revenue report). New browser file `scripts/browser-language.test.mjs`: ten routes at 390 px in nb + dark + compact and en + light + comfortable, each with a heading in the person's language, clean page checks and no sideways scroll; screenshots go to `screenshots/` (ignored). The roles case "a role in use cannot be deleted" saves the member picker with one click (its retry raced the save). Left: the keyboard pass (focus after route change, focus return from dialogs, `Klar.focus` after retry), N1/K1 per area, invoice line texts in the invoice's language, header actions that run off at 390 px (FINDINGS, S23).

Slice E6 (event log, 17 Dec 2026): migration 14 (indexes `events(created_at,id)`, `events(type,created_at,id)`, `events(tenant_id,created_at,id)`, `deliveries(event_id)`; health reports schema 14). Server `events.go`: `GET /api/events` (filters `type` (several), `tenant`, `from`, `to`, `q`; newest first; `delivery.read`; a member is 403) and `GET /api/events/{id}` (payload, signed body and the deliveries). Client: `Page/Events` (screen 46: `ServerList` with a filter bar for type and date, a `Drawer` with the payload in a `JsonViewer` and the deliveries as a `Table` linking to the inspector; `?event=evt_...` opens the drawer), `Api/Events`, `Copy/Events`, route `/events`, a nav entry "Event log" under the delivery log, an "Event" link in the delivery inspector. Go: `TestEventsList`; browser file `scripts/browser-events.test.mjs` (JE6).

Slice E5 (plan editor, 17 Dec 2026): no migration. `plan_write.go`: `POST /api/plans` (a plan with a zero version 1), `PUT /api/plans/{id}` (name, description, limits, features; stale version is 409 `conflict`), `POST /api/plans/{id}/prices` (a new version of the prices in all six currencies and the tiers; the date is today or later and after the version before, default the first of next month; a list of tiers the version before had must come again, limits rising, the last tier open; nothing older is ever written), `POST /api/plans/{id}/move-subscriptions` (typed confirmation: the plan key; puts subscriptions on an older price version on the one in effect at the end of their period, so the next invoice is priced on it), `POST /api/plans/{id}/archive` (409 `planInUse`). The plan answer has `subscriptions` per history version and `version`. Client: `Page/PlanEdit`, `Api/PlanWrite`, `Copy/PlanEdit`, route `/plans/{id}/edit` and an Edit link on each plan card for `plan.manage`. Go: `plan_write_test.go` (TestPriceChangeDoesNotRepriceExisting, TestTierRowsValidated, TestPlanInUse); elm-test `PlanWriteTest`; browser file `scripts/browser-planedit.test.mjs` (JE5).

Slice E4 (rollouts board with a guard, 17 Dec 2026): migration 13 (`rollouts`). `rollouts.go`: `GET/POST /api/rollouts`, `GET /api/rollouts/{id}` (card with exposure and the health numbers), `POST .../advance` (a draft starts at its first stage; 409 `soakNotElapsed` with `availableAt` in `current` unless `force` with a comment of 5 characters and `flag.publish`), `.../complete`, `.../pause`, `.../resume`, `.../rollback`; one open rollout per flag and environment (409 `rolloutExists`); every step writes a flag version; while a rollout runs or is paused the environment `PUT` and a version revert refuse a changed fallthrough (409 `rolloutOwnsFallthrough`); the environment answer carries `rollout {id, status}`. `rollouts_guard.go`: the always-step `rollouts.guard` looks at each running rollout every ten minutes and pauses it when, over 24 hours, the API error share (status 500 and up, 20 requests and 3 errors at least) or the webhook failure share (10 deliveries and 3 failures at least) of the exposed tenants is more than twice the other tenants', with an audit row by System and the notification `rolloutPausedByGuard` to the flag owner. Exposed means a bucket under the stage percentage (the sticky rule). `seed_rollouts.go`: 36 rollouts (24 running across the stages, 4 paused of which one by the guard, 8 ended; 12 in the small seed); the seeded flags are not changed. Client: `Page/Rollouts` and `Page/RolloutParts` (in `AdminArea`), `Api/Rollouts`, `Copy/Rollouts`, route `/rollouts`, nav item next to Flags. Go: `rollouts_test.go` (TestRolloutAdvanceRules, TestRolloutOwnsFallthrough, TestRolloutGuardPauses, TestRolloutsSeeded); elm-test `RolloutsTest`; browser file `scripts/browser-rollouts.test.mjs` (JE4 and the drawer). `TestFullSeedTimeAndSize` has not been run for E4.

Slice E3 (outbox and administration, 17 Dec 2026): migration 12 (`outbox`, `tenant_notes`). `outbox.go`: `mailIn` / `Ctx.mail` write a message in the same transaction as its cause (invitation create and resend, new invoice in the bill run, each dunning step, support session started, usage 80 and 100 %, trial moved to Free; the last four go through `notify`, which mails the same Owners it notifies); nothing leaves the machine. Templates (invitation, invoice, three dunning steps; variables `{{tenant}}`, `{{amount}}`, `{{dueDate}}`, `{{link}}`) live in `platform_settings.json` under `templates` and fall back to built-in text. `GET /api/outbox` (`delivery.read`), `GET T/outbox` (`org.audit`); `staff.go` (`GET/POST /api/staff`, `PUT /api/staff/{id}`, `POST .../deactivate`, `.../reactivate`; 409 `lastAdmin`); `settings.go` (`GET/PUT /api/platform-settings`, `platform.settings`, version and 409 `conflict`); `notes.go` (`GET/POST /api/tenants/{id}/notes`, `POST .../notes/resolve`; platform routes, so members get 403). The seeded seller organisation number is now valid (923 456 783). Client: `Page/AdminArea` (one door for `Page/Outbox`, `Page/Staff`, `Page/PlatformSettings`, `Page/TenantNotes`), `Api/Admin`, `Copy/Admin`, routes `/outbox`, `/tenants/{id}/outbox`, `/staff`, `/settings/platform`, `/tenants/{id}/notes`. Go: `outbox_test.go` (TestMailWrittenInSameTransaction, TestTemplatesRender, TestStaffLastAdminKept, TestNotesHiddenFromMembers, TestPlatformSettingsConflict); elm-test `AdminTest`; browser file `scripts/browser-admin.test.mjs` (JE3 and three more). `TestFullSeedTimeAndSize` has not been run for E3.

Slice E2 (security policy, 17 Dec 2026): migration 11 (`security_policies`, `domains`, `simulated_dns`, `users.totp_secret`, `session_info.mfa`); every tenant has a policy row (seeder and `POST /api/tenants`; a tenant without one has the defaults). Server `security.go` (`GET/PUT T/security` in four sections saved separately, `password`, `mfa`, `sessions`, `ips`, each with the policy version, 409 `conflict`; 422 `wouldLockYouOut` when a member saves an address list without their own address; `GET T/security/impact`), `security_domains.go` (domains add, delete, verify against `simulated_dns`; `GET T/sessions`, `DELETE T/sessions/{id}`), `totp.go` (RFC 6238 with the standard library, `GET/POST /api/mfa/enrol`, `POST /api/session/mfa`, `POST /api/profile/password`). Enforcement is in `Config.Tenant` (`policyGate`): a member session older than the policy hours or idle longer than its minutes is 401, an address outside the list is 403 `ipNotAllowed` (also at sign-in), and with the second factor required and the grace passed a member without one gets 403 `mfaRequired` on every route except the session and enrolment routes; an enrolled member signs in with the session marked `pending` until the code is given. The accept page and the profile form use the tenant minimum (`minPasswordLength` in the accept info). Client: `Page/Security`, `Page/MfaEnrol` (shown in place of every page while the session says `secondFactor.state` is `enrol` or `code`), `Page/PasswordCard` on Profile, `Copy/Security`, route `/tenants/{id}/security`, nav and palette entries. Go: `security_test.go` (TestTotpVectors, TestPolicyRowsExist, TestPolicyEnforcedOnSession, TestSecurityLockoutRefused, TestPasswordMinLength, TestMfaEnrolFlow, TestDomainVerify, TestTenantSessionsListAndRevoke); browser file `scripts/browser-security.test.mjs` (JE2). Seeded members who have a second factor share the synthetic secret `JBSWY3DPEHPK3PXP`; the eight demo users have none. `TestFullSeedTimeAndSize` has not been run for E2.

Slice S21 (billing III, 17 Dec 2026): `Pages.elm` split first (`Pages/Types`, `Pages/Shown`, `Pages/Overlays`). Server `payments.go` (`POST /api/invoices/{id}/pay`, `retry`, `void`, `credit-notes`, `PUT /api/tenants/{id}/subscription/payment-sim`; one `settle` and one `recoverTenant` for every path), `billrun.go` (`POST /api/billing/run`: period invoices with usage in arrears, the credit balance used first, `pending_*` applied at its period end with a `subscription_changes` row, closing at period end, the trial sweep and the dunning retries as always-steps of the ticker, tiles `mrr` and `overdue`), notifications `paymentFailed`, `trialEnding`, `trialMovedToFree`. Client: `Billing/InvoiceActions` (Record payment and Credit note dialogs with MoneyInput and the stated split), Retry and Void on `Page/Invoice`, the payment demo buttons on `Page/Billing`, Run billing on `Page/Invoices`. Go: 7 new test functions in `payments_test.go`, the 300-step test asserts the billing invariants and a changed dunning step; browser file `scripts/browser-billing-pay.test.mjs` (J13, J14). `TestFullSeedTimeAndSize` has not been run for S21.

Slice S20 (billing II, 17 Dec 2026): server `subscription_change.go` (`POST T/subscription/preview-change`, `change`, `cancel-change`, `cancel`, `resume`: one `previewChange` prices both the preview and the write, which refuses a stale `effect` or total with 409 `previewChanged` and the new preview in `current`; an upgrade or equal price applies now with a proration invoice `reason change` (credit and charge lines, VAT once on the net), a lower price or any interval change is stored in `subscriptions.pending_*` with `pending_from = period_end`; seats below the active members are 422 on `seats`), `closure.go` (`POST T/restore`, `GET T/closure/members.csv`, `invoices.csv`, `audit.csv` for a closed tenant only, `POST /api/tenants/{id}/subscription/extend-trial` days 1-30 with a reason, two extensions at most then 409 `trialLimit`, and the bulk `POST /api/tenants/extend-trials`). The session answer says `tenantClosed` for a member of a closed organisation. Client: `Billing/ChangePlan` (the dialog: plan, interval, seats, a `Compare` of now and after, "Applies now" / "Applies on <date>", the lines, handling of `previewChanged`), `Billing/Trial` (Extend trial), the scheduled-change `Alert` with Cancel change, Cancel at period end and Resume on `Page/Billing`, `Page/OrgClosed` (Main shows it in place of every page when the session says the organisation is closed; three downloads, Restore), `Page/ExtendTrials` (the bulk dialog on Tenants), `Copy/Change`. Go: 6 new test functions (`TestChangePlanPreviewMatchesWrite`, `TestPreviewChanged409`, `TestDowngradeIsScheduled`, `TestExtendTrialRules`, `TestTenantClosedRules`, `TestSuspendedTenantRules`); browser file `scripts/browser-billing-change.test.mjs` (J11, J12, J15, J16, J17); elm-test 90. Not built: payments, credit notes, dunning, the bill run that applies a scheduled change (S21; until then `pending_*` stays until cancelled). `TestFullSeedTimeAndSize` has not been run for S20.

Slice S19 (billing I, 17 Dec 2026): migration 10 and `seed_billing.go` (every organisation has a subscription; 24 months of invoices made by `priceInvoice`; payments, every dunning step, credit notes with the credit balance, `mrr_monthly`, change history; anchors Nordlys (14 months, overdue), Vestkyst and O'Neill & Sønner (dunning steps 1 and 2), Dunning Demo (uncollectible), Hafslund (yearly, own price, by invoice), the Free plan's zero invoice). Server `billing_calc.go` (prorate, vatFor, addMonthsClamped, priceInvoice), `invoices.go` (`GET /api/invoices` with `totals` per currency, `/export.csv`, `/{id}`, and the twins `GET T/invoices`, `T/invoices/{id}`; INV-/CN- numbers in search), `subscriptions.go` (`GET T/subscription`, `GET T/billing/upcoming`, `POST /api/tenants/estimate`, `applySubscription` from the subscription), `POST /api/tenants` inserts the subscription and answers `firstInvoice`. Client: `Page/Invoices`, `Page/Invoice`, `Page/PrintInvoice`, `Page/Billing`, `Api/Billing`, `Copy/Invoices`, open invoices on the overview, the estimate on the wizard's Review step. Go: 7 new test functions plus TestInvoiceListTotalsAndSearch; browser file `scripts/browser-billing.test.mjs` (3 cases: C15, print in the buyer's language, the member's own invoice and Not found); elm-test 88. Not built: any billing write (S20, S21). `TestFullSeedTimeAndSize` has not been run for S19.

Slice E1 (reports, 17 Dec 2026): server `reports.go`: `GET /api/reports/revenue` (+ `.csv`; `from`, `to` as YYYY-MM, at most 24 months, `currency` nok or each; per month opening, new, expansion, contraction, churn, reactivation, net, closing, a `total`, per-currency tables and the rates used; the running month is the tenants as the MRR tile sums them), `GET /api/reports/usage`, `GET /api/reports/usage/tenants` (+ `.csv`; list contract with `share` and `overQuota`, filters plan, overQuota), all `report.read`; 422 on `range`, `currency`, `metric`, `month`. Client: `Page/ReportRevenue`, `Page/ReportUsage`, `Api/Reports`, `Copy/Reports`, routes `/reports/revenue` and `/reports/usage`, a "Reports" group in the staff navigation, palette entries and `g r`. Browser file `scripts/browser-reports.test.mjs` (5 cases: JE1, 25 months in both languages, No access, usage address and CSV, N1).

Slice S17 (webhooks II, 16 Dec 2026): server `deliveries.go`: `GET /api/deliveries` (+ `/export.csv`, `/{id}`; `delivery.read`; filters status, type, tenant, endpoint, codeClass (only with tenant, endpoint or status), from, to, q), `POST /api/deliveries/{id}/resend` and `POST /api/deliveries/bulk-resend` (`delivery.resend`; a disabled endpoint is 409 `endpointDisabled`, an inactive organisation 409 `tenantSuspended`; the bulk target is `ids` or `matching` + `except`, at most 1 000, the answer counts delivered, retrying, failed and skipped), and the tenant twins `GET T/deliveries`, `GET T/deliveries/{id}`, `POST T/deliveries/{id}/resend`, `POST T/deliveries/bulk-resend` (`webhook.read`, `webhook.resend`; another organisation's delivery is 404). A delivery is found by its public `dlv_` id; the detail rebuilds the ordered request headers (`Console-Signature` last) from each attempt's stored `signed_at` and `signature`, so the signature on the page verifies against the secret that signed it, also after a roll. Search resolves `dlv_`, `evt_` (the event's first delivery) and `whsec_` with its last four characters (the endpoint). Saved views for `deliveries`. Client: `Page/Deliveries`, `Page/Delivery`, `Page/Endpoint`, `Page/DeliveriesArea`, `Api/Deliveries`, `Copy/Deliveries`, `Copy/Endpoint`, routes `/deliveries`, `/deliveries/{id}`, `/tenants/{id}/deliveries/{did}`, `/tenants/{id}/webhooks/{eid}` (a row of the endpoint table opens it), a nav entry "Delivery log" for staff with `delivery.read`. Go: 5 new test functions (TestResendAddsManualAttempt, TestBulkResendCap, TestDeliveryTwinsScoped, TestDeliveryDetailHeadersOrdered, TestDeliveryListsUseIndexes); browser file `scripts/browser-deliveries.test.mjs` (4 cases: J9, J10, the inspector and Endpoint page, No access).

Slice S16 (webhooks I, 16 Dec 2026): migration 8 (`event_types` 18 rows, `events`, `webhook_endpoints`, `deliveries`, `delivery_attempts`, and the trigger `webhook_secret_once`); server `webhooks.go` (`GET/POST T/webhooks`, `GET/PUT/DELETE T/webhooks/{id}`, `GET .../health`, `POST .../enable`, `.../disable`, `.../roll-secret` (`webhook.secret`; overlap 0 or 24 hours), `.../test` (a subscribed type, the type's example payload, one attempt in the request), `GET /api/event-types`), `deliver.go` (F5: the simulated receiver, `t=<unix>,v1=<HMAC-SHA256>` signatures with a second `v1` while an old secret is valid, up to 6 attempts at 1 min, 5 min, 30 min, 2 h, 8 h, auto-disable after 20 failed attempts over 72 hours without a success, `410` disables at once with an audit row and an Owner notification `endpointDisabled`), `seed_webhooks.go` (Nordlys has six endpoints, one disabled automatically, one flaky; Hafslund's endpoint has 240 deliveries; three endpoints down and one gone; every seeded attempt carries a real signature), ticker steps `webhook.event`, `webhook.deliver`, `webhook.oldSecrets`, dashboard tile `webhooks`. Nothing leaves the machine: a URL is a label and is never called. Client: `Page/Webhooks`, `Api/Webhooks`, `Copy/Webhooks`, route `/tenants/{id}/webhooks`, the nav item and the palette entry; the notification text. Go: 7 new test functions (TestEndpointRules, TestSignatureVerifies, TestTestEventUsesType, TestDeliveryBackoffAndExhaustion, TestEndpointAutoDisable, TestSimulateWebhooks, TestSeededDeliveriesAreConsistent); browser file `scripts/browser-webhooks.test.mjs` (3 cases); elm-test 61. `Pages.elm` was shortened from 798 to 685 lines (the let-blocks of `enter` and `update` use `|>`). Not built (S17): the endpoint page, the delivery log and detail, resend, search for `evt_` and `dlv_`.

Slice S15 (flags III, 16 Dec 2026): server `flag_overrides.go` (`GET/PUT/DELETE .../environments/{env}/overrides`, `POST .../overrides/bulk`, `GET /api/flags/evaluate-all`), `flag_versions.go` (`GET .../versions`, `POST .../versions/{n}/revert` makes a new version with the same snapshot, audited `flag.revert`; `GET T/features`: customer flags, production, no reason, no bucket); the snapshot hash now hashes the rule as a value, so a copy of staging's targeting that the editor re-encoded is equal. Client: `Flag/Overrides`, `Flag/History` (versions table, `AuditLog` with `Diff.json`, Revert dialog, `compare`), `Flag/Panels` (the read-only panels moved out of `Page/Flag`), `Page/Features`, `Api/FlagExtras`, `Copy/FlagExtras`, route `/tenants/{id}/features`; `Editor.CopyDraft` is one `History.record` followed by `sync`. Go: 4 new test functions (TestFlagOverrides, TestFlagVersionsAndRevert, TestFeaturesHideInternalFlags, TestFlagsDifferFilter); browser file `scripts/browser-flag-overrides.test.mjs` (3 cases: J19, Revert, J18); elm-test 60. Not built: the bulk override on Tenants (cut first in the plan), the Change plan link on Features.

Slice S10 (notifications, search, command palette, shortcuts, B19 L12, 16 Dec 2026): migration 3 `notifications` and its seeder (twelve per demo user, four unread; Kari's include "support accessed your organisation"), `server/notifications.go` (`GET /api/notifications` own rows newest first with the unread count, `POST /api/notifications/read` by `ids` or `all`; reading writes no audit row; `startImpersonation` now notifies the tenant's active Owners), `server/search.go` (`GET /api/search?q=`, two characters at least, exact resolvers for slug, nine-digit organisation number and member email first, then at most eight per kind by prefix over tenants and members; a member only the own organisation and only with `org.read` / `member.read`). Client: `Shell/Bell` (`Indicator.count` on a bell, `NotificationCenter` in a `Drawer`, reloaded when the changes poll sees new rows), `Shell/Palette` (`CommandPalette`: navigation and actions by permission, `remote` records, recent records, an exact hit first), `Page/Search`, `Api/Search`, `Api/Notifications`, `Copy/Shell`, the `Shortcut` set in `Main` (Ctrl+K, `?`, `g d/t/a/s`, `n` on Tenants, `e` on an organisation) with `ShortcutHelp`. Go: 3 new named test functions (TestNotificationsOwnRows, TestSearchRespectsScope, TestSearchExactIdentifiers) and a Norwegian message case; browser file `scripts/browser-shell.test.mjs` (5 cases: K1, the bell, Search and scope, C14, N1); C3 sweeps `/search`. Not built: recent records survive only in the model (not a reload), the `/` and `g f/w/i` shortcuts (no such screens yet), staff emails as exact hits (no staff screen), Switch demo user in the palette, counts per kind on the Search page, the full-key hint (S11).

Slice S9 (audit screens, live changes, the ticker, 16 Dec 2026): server `server/audit_list.go` (`GET /api/audit` with filters entity, action, actorKind, tenant, impersonated, date range, `q` over summary, name, action, IP and the impersonated member; `GET /api/audit/{id}` with the changed fields; `GET /api/audit/export.csv` for `audit.export`; `GET T/audit` and `T/audit/export.csv` for `org.audit`, scoped to the tenant, the export audited as a row of the tenant; `GET /api/changes?since=` answers the newest audit id and the entities written since, a member only those of the own organisation), `server/ticker.go` (the step registry, `simulateStep(db, now, rng)`; housekeeping that runs every tick: invitation and impersonation expiry sweeps; weighted steps: member sign-in, invitation accepted; started by `--simulate`), the dashboard tile cache keyed by tile, newest audit id and minute (the Pending invitations tile no longer counts expired rows). Client: `Page/Audit`, `Page/TenantAudit`, `Api/Audit`, `Copy/Audit`, `Ui.trail` (the shared trail card of the tenant overview and the member page) and `Ui.changes`, `Live` (the changes poll every `pollMs` while the tab is visible, a Live/Paused toggle in the top bar, `Pages.refresh` asks the open dashboard or audit page again and keeps what is on screen). Go: 4 new named test functions (TestAuditListFiltersAndIndex, TestTenantAuditExportScoped, TestChangesSince, TestSimulate300StepsKeepsInvariants) and the three full-seed ones written in `budget_test.go` (TestListBudgets, TestDefaultListsUseIndexes, TestFullSeedTimeAndSize; skipped by `-short`, not run by the lane); browser file `scripts/browser-audit.test.mjs` (3 cases: the platform log, the tenant log with export, C16 with the ticker on). Not built: the date range on the Audit screen, saved views on Audit (cut), the tile cache is per server process only.

Slice S8 (impersonation and support access, 16 Dec 2026): migration 2 `impersonations` and its seeder (12 past sessions in the small seed, 300 in the full one, with their audit rows; three Nordlys anchors); `server/impersonation.go`: `POST /api/impersonations` (reason of 10 or more characters, 15/30/60 minutes, read or write mode, refused with `supportAccessDisabled`, `memberInactive`, `tenantClosed`), `DELETE /api/impersonations/current`, `GET /api/impersonations` (+ `/{id}` with the session's audit rows), `POST /api/impersonations/{id}/end`, `GET/PUT T/support-access` (`customerOnly` for staff; switching off ends running sessions). The session switches the staff user's own session to the member: `GET /api/session` answers the member with `actor` and `impersonation {mode, leftMs, ...}`; a session ends by itself on the first request after its time (`impersonation.expire`), after the customer withdraws consent or the member is deactivated. In a session a write is 403 `readOnlyImpersonation` in the read mode, a query always passes, the blocked list (`apikey.create`, `apikey.rotate`, `webhook.secret`, `security.manage`, `sso.manage`, `billing.changePlan`, `billing.cancel`, `role.manage`, preferences, profile, own sessions, saved views) is 403 `blockedWhileImpersonating` in both modes, Stop and sign-out always work; every audit row names the staff user and the member (`on_behalf_of`), and idempotency rows belong to the staff user. Client: `ViewAs` dialog, the banner with minutes left and Stop, a full model reset on start and stop, the tenant's theme while viewing, `Page/SupportAccess`, `Page/Impersonations`, `Api/Impersonation`, `Copy/Support`. Go: 4 new test functions (TestImpersonationRules, TestImpersonationExpiresByTheClock, TestImpersonatedWritesAuditBothActors, TestSupportAccessWindow); browser file `scripts/browser-support.test.mjs` (4 cases: J3, J16, J17, the list with End now). Not built: notifications to the Owners on a start (S10), the audit screens (S9; `/audit` is not routed yet, so J16 asserts `/impersonations` instead).

Slice S7 (roles and the permission matrix, B16, 15 Dec 2026): server `server/roles.go` (`GET T/roles`, `GET/PUT T/roles/matrix` with each role's version, `POST T/roles/matrix/impact` as a query, `POST/PUT/DELETE T/roles`, `GET T/members/options`; system roles refused with `roleLocked`, own `role.manage` kept with `selfLockout`, `roleInUse` with the count; the member answer lists effective permissions with their source). A save changes `GET /api/session` at the member's next request. Client: `Page/Roles`, `Page/Role`, `Api/Roles`, `Copy/Roles`, Effective access on `Page/Member`, a Roles entry in the sidebar and a button on Members; the session now carries `roleId`. Go: 3 new test functions (TestMatrixSaveAndSelfLockout, TestMatrixImpact, TestRoleInUse); browser file `scripts/browser-roles.test.mjs` (5 cases: J2 by keys, refused save, roleInUse + add members, C8 as Emma and Sindre, Support lead on the invitation pages). Not built: `Compare` on the Role page.

Slice S6 (invitations and the accept page, B16, 15 Dec 2026): server `server/invitations.go` (list with expiry applied on read, create 1-50 rows all or nothing with `invitations.N.field` errors, resend (max 5), revoke, restore within 60 s by the same person, the open accept pair; the wizard's owner invitation uses the same `newInvitation`), `GET T/invitations/options` (roles, seats left, seat price). Client: `Page/Invitations`, `Page/InviteMembers`, `Page/AcceptInvitation` (drawn without the shell by `Main`), `Api/Invitations`, `Copy/Invitations`, an Invitations entry in a member's sidebar and buttons on Members. Go: 4 new test functions (TestInvitationRowsAllOrNothing, TestInvitationStates, TestInvitationRestoreWindow, TestAcceptInvitationStates); browser file `scripts/browser-invitations.test.mjs` (3 cases: J1, refusal pages, Undo + Resend); elm-test 25. Seats do not block an invitation (the page says how many are left). No mail is sent: the link is shown on screen.

Slice S5 (new-tenant wizard and the member page, B14, 15 Dec 2026): server `POST /api/tenants` (tenant + owner invitation in one transaction, VAT id table, NOK for Norway, plan price check), `GET /api/tenants/slug-available`, member `PUT` (version, 409 `conflict` and `lastOwner`), `deactivate`, `reactivate` (seats), `DELETE .../sessions`, `POST .../members/bulk` (`setRole`, `deactivate`, per-id results), `members/export.csv`, `members/roles`. Client: `Page/TenantNew` (four steps, async slug check, plan cards, review, accept link after create), `Page/Member` (role Select with an Undo toast through `Out.NotifyUndoRole`, sessions, trail, Deactivate/Reactivate/Revoke dialogs), bulk set role / deactivate and CSV export on Members, a New tenant button and clickable rows on Tenants. Also: the C6 expectation is now `unresolved of 2` (ConflictResolver lists only differing fields) and the C7 double-submit race is fixed in `Page/TenantEdit` (FINDINGS 10). Browser: 19 + 7 cases (B14 L17 added the Members bulk bar; the export links use Link.serverFile), elm-test 22.

Slice S4 (pattern slice, partly, 15 Dec 2026): server `PUT /api/tenants/{tenant}` (version, 409 `conflict` with `current`), `POST /api/tenants/{id}/transition` (activate, suspend, reactivate, cancel, restore), `POST /api/tenants/bulk` (`bulkTarget`: ids or matching + except; add/remove tag), `GET /api/tenants/tags`, `GET /api/tenants/export.csv` (`export.go`), `GET|PUT /api/saved-views/{list}` (own + three shared, `savedviews.go`), the `trail` in the tenant answer. Client: Edit tenant (`Page/TenantEdit`, the form pattern) with the 409 merge, an Edit button on the overview; `tests/` (RouteTest, ApiTest; 20 cases, `npm run test:elm`). Run B13 L14 added: `LeaveGuard` in Main (leaving a dirty edit form asks; a lost session keeps the draft, C13), one write per double Save (C7), the lifecycle actions on the overview (`SplitButton`, `ConfirmDialog` with a reason for suspend and cancel, the slug typed for cancel, the server's refusal shown in the dialog), "Recent activity" (`Timeline` from `trail`), the CSV export link on Tenants (C15 CSV part), and `PATTERNS.md`. Run B13 L22 added on Tenants: saved views (own on the server, the three shared ones locked), bulk add/remove tag through `ServerList.target` (ids, or `matching` + `except`), quick pills (Trials, Suspended, Enterprise), C12, and dropped the hand-made address guard (`ServerList.fromQueryString` handles its own echo). Run B13 L27 added the theme `Select` on the edit form (a `Spec.choice`, key `theme`, part of the 409 merge, 11 fields) and split the browser file: `scripts/browser-tenants.test.mjs` holds the Tenants list cases.

Slice S1 (server foundation) and S2 (client shell) are built. The server has the two-scope
authorisation, tenants, members, plans, sessions, preferences, audit, idempotency, the seed and the Go
tests. The client has the shell (side navigation by permission, user menu, toasts), Sign in with the
demo users, the Tenants list (search, sort, paging and filters in the address) and the Not found and
No access pages. Elm: 17 modules; the browser file has seven cases (C1, C3 and the S2 cases; FINDINGS 6 has the sign-in loop that kept it red until run B9). All data
is synthetic and the seed text is English.

Slice S3 (first pages, 15 Dec 2026) adds the staff Dashboard (four tiles from core tables, each with its
own endpoint and retry), the Tenant overview (facts, stats, the read-only lifecycle for staff), the Members
list, Profile (name, own sessions) and Appearance (five preferences, saved to the server and
`localStorage`), the demo user switch in the user menu, and a member's start on the own tenant's overview.
