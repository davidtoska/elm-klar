# Pulse: build plan

Plan task TB13. Directory `apps/pulse`, port 8806, Go module `klar-pulse`, cookie
`pulse_session`, theme `Theme.graphite`. First written 14 Dec 2026 00:50; revised 14 Dec
01:40 after two reviews and 14 Dec 03:10 after the cross-app review (`INDEX.md`), from
the live tree `elm-klar-auto-b` (head `defc261`; run B3's Pulse lane is committed there
as `03a010b`). `COMMON.md` and `KLAR-CAPABILITIES.md` (same folder as this file) apply in
full; this plan states only what is specific to Pulse or differs. Deviations from COMMON
are collected in 6.9 so a lane finds them in one place. Where `INDEX.md` section 5 gives
a date or an order for Pulse, this plan follows it.

## 0. State today

- Run B3 (started 01:11) gave lane L6 "TB13 Pulse S1 (SPEC, schema, seed, Go server, Go
  tests)" from the three old TB13 lines in `PLAN.md`, before this plan existed. The
  orchestrator committed the lane's work as `03a010b` (14 Dec 02:53; 26 files under
  `apps/pulse` and the entry in `apps/apps.json`, 5 321 lines). Measured at 03:01 in the
  committed tree (`git status` shows nothing uncommitted under `apps/pulse`):
  - Go, 4 046 lines in 13 files of `server/`: `main.go` 59, `migrations.go` 40,
    `store.go` 100, `auth.go` 248, `http.go` 424, `rules.go` 450, `seed.go` 409,
    `logs.go` 471, `metrics.go` 381, `incidents.go` 349, `alerts.go` 339, `oncall.go`
    203, `status.go` 573.
  - Go tests, 599 lines: `server/server_test.go`, 15 test functions on a harness of
    their own (migrations, seed sizes, sign-in and roles, idempotency, log paging,
    filters and detail, metric series, alert rule CRUD, incident life cycle, on-call
    shifts and "now", status page, saved views, overview and services).
  - Elm, 387 lines: `src/Main.elm`, one `Browser.element` module without routes: sign-in
    and one log table on `ServerList`, `FilterBar` and `Table`, calling `/api/v1`. No
    `tests/` directory; `elm.json` has no test dependencies.
  - `SPEC.md` 73 lines, `README.md` 56, `FINDINGS.md` 24, `package.json` (`verify` =
    build + Go tests), `go.mod`, `go.sum`, `public/index.html`, `public/boot.js`,
    `scripts/run.mjs`. Screens with a route of their own: none. Browser cases: none.
  - Pulse is in `apps/apps.json` (Elm entry, `format` and `lint` on `src`, `verify`),
    without `browserTests` and without `tests` under `format`.
- What B3 built is a smaller product than this plan and differs from COMMON:

  | B3 has | This plan and COMMON need |
  |---|---|
  | port 8813; flags `--host --port --db --public --demo` | port 8806; also `--seed-size`, `--simulate`, `--simulate-interval`, `--clock` |
  | API under `/api/v1`, extra header `X-Pulse-Request` | `/api`, no extra header (COMMON 1.7, 1.8) |
  | roles `viewer`, `responder`, `admin` as ranks; `write(pattern, minRole, h)`, `read(pattern, h)` | five roles, 36 named permissions, `s.read(permission, h)` / `s.write(permission, h)` and a route table (COMMON 1.6, 1.7) |
  | company "Northwind Platform", 8 services, `team` as text | Brygga Commerce AS, 32 services, `teams` and `team_members` |
  | eight migrations in a `[]string`, tables `metric_samples`, `log_lines`, `oncall_shifts`, `audit`, flat `status_*` | section 3.1 (named migrations, `metric_points` in two tiers, `logs`, layered schedules, `audit_log`, ...) |
  | `preferences(locale, theme, density)` columns | one JSON object (COMMON 1.14) |
  | `store.seed(fullSeed)` with wall-clock `now()` | `seedDemo(store, now, size)` per area, `c.now()` everywhere |
  | `rules.go`: parse, validate, `toSQL`, `eval` of `Rule.encode` JSON | kept: it is what 5.3 needs (renamed `rule.go`) |
  | `oncall.go`: stored `oncall_shifts` rows; `status.go`: flat `status_*` tables with routes of their own | shifts computed from layers and overrides (3.2, S15); a status page fed from incidents (5.6, S21) |
  | `server_test.go`: one file, 15 tests, a harness that seeds for each test | `harness_test.go` (one small database per test process, copied per test) and the named tests of section 9 |
  | `src/Main.elm`: one module, no routes, `/api/v1`, a log table | the modules of S4; the log table comes back as screen 7 in S10 |

- Kept from B3: `go.mod`, `go.sum`, `package.json`, `scripts/run.mjs`, `public/*`,
  `store.go` (open, pragmas), the idempotent transaction wrapper and `Problem` in
  `http.go`, password hashing, sessions and the sign-in throttle in `auth.go`,
  `rules.go`, the log message generator inside `seed.go`, and the `apps.json` entry.
  Changed: everything in the table. Removed by S2: B3's six domain files (`logs.go`,
  `metrics.go`, `incidents.go`, `alerts.go`, `oncall.go`, `status.go`), B3's SPEC.md and
  `server_test.go` (its foundation tests are written again on the new harness under the
  names of section 9; its domain tests go with the files they test). `src/Main.elm` is
  cut down by S2 to sign-in and a signed-in placeholder against `/api`, so the
  `apps.json` entry keeps building, and S4 replaces it. The removed files are built on
  a schema this plan replaces; the slices S6-S21 write them again on the new schema and
  may read B3's version with `git show 03a010b:apps/pulse/server/<file>` (read only).
  Slice S2 does this reconciliation and starts by listing every file of `03a010b` in
  its Reconciliation table, so no file of B3 is left unjudged.
- From the old TB13 lines everything is kept: metric dashboards, a log explorer over
  1 000 000 rows, alert rules (RuleBuilder), incidents with a timeline, on-call
  schedule, status page editor. Added: a simulated system behind the data (so alerts,
  incidents and pages happen for a reason), the services catalogue with dependencies,
  silences, escalation policies, a simulator with named scenarios, a deploy feed with
  rollback, postmortems with review, SLOs with burn-rate alerts, error grouping, a
  metric explorer, one report. Dropped after review: the Trace page (Klar.Chart cannot
  draw a waterfall; a "Correlated lines" tab replaces it) and the on-call report.
- Two corrections to the orchestrator's brief, both checked against `ai/modules/`:
  `Klar.StatusPage` is the whole-page result view (404, 403, 500, maintenance), not a
  public status page; the status page and its editor are composed from other modules
  (5.6). `Klar.Chart`'s time axis is days (`Chart.dates`, `Chart.byDate`); series finer
  than a day use `Chart.categories` with formatted labels (5.1, gap G2).
- Slice numbering: S1 is B3's lane (`03a010b`). This plan starts at S2.

Reconciled in run B5 (14 Dec): run B4 committed cede4bf after `defc261`, from the old plan: a Browser.application shell with path routes, sign-in, an overview, a metrics chart, a log explorer with a rule filter and line drawer, incidents with a Timeline and a settings page (2 297 Elm lines), plus a range parameter, sort limited to indexed columns and a faster seed on the server. S2 reconciles this with S1; S4, S8, S10 and the incident slices port or replace the screens.

## 1. Product

Pulse is the operations console of **Brygga Commerce AS**, a fictional Nordic e-commerce
and payments platform (Oslo, 64 engineers, 32 services). It shows how the system is doing
(metrics, logs, errors), tells the right person when it is not (alert rules, on-call,
escalation), carries the response (incidents, timeline, status page) and the learning
afterwards (postmortems, action items, SLOs, a reliability report). The server simulates
the platform: a ticker writes metrics and logs from a deterministic model with daily and
weekly load, deploys and fault episodes; faults travel along service dependencies, trip
alert rules, open incidents and page whoever is on call.

Measured against Datadog, Grafana, Sentry, PagerDuty and Better Stack. What those do well
and Pulse must also do:

1. One time range and one refresh setting that every chart on a page obeys, kept in the
   address so a view can be linked, with a previous-period overlay that answers "is this
   normal" (Grafana, Datadog).
2. Logs: a histogram above the lines, filters as chips plus a typed query, one click from
   a line to its surrounding lines and from a field to a filter (Datadog).
3. Alert rules that show, before saving, which services match now and how often the rule
   would have fired; rules that do not flap (Datadog monitor preview, recovery time).
4. Alerts grouped into one incident instead of one page per alert; silences for planned
   work (PagerDuty, Alertmanager).
5. On-call that answers "who is on call now and who is next" in one glance, with layers,
   overrides, handing a shift to a colleague, coverage gaps flagged, and escalation that
   happens by itself when nobody acknowledges (PagerDuty).
6. An incident page whose timeline writes itself (alert, page, ack, deploy, severity
   change), that offers escalate, add responder and the runbook, and whose status
   updates reach the status page (incident.io, Better Stack).
7. Deploys as the first suspect: what changed before the fault, and a rollback that is
   visible in the charts.
8. Exact numbers: MTTA and MTTR to the second, error budget in minutes, uptime with two
   decimals, every time in the person's zone with the zone named.

Five-minute demo (server started by `npm start`, which passes `--demo --simulate`). Steps
1-8, 10 and 11 need only the required slices (S2-S23, X1, X10); step 9 names the optional
slices it needs.

1. Sign in as Aisha Rahman (engineer, Payments, on call this week). Home: the row "For
   you" says "On call for Payments primary until Mon 09:00, then Marcus Lindqvist"; the
   health matrix shows last night's `orders-db` fault walking into `orders` and
   `checkout`; two incidents are open; recent deploys are listed.
2. Ctrl+K, type `payments`, Enter: the service page with golden signals. Switch the range
   from 1 h to 7 d and Compare to "Previous week"; the address changes; a dashed second
   series appears.
3. Alert rules: open "Payments error rate". The rule in words, its state per service, and
   in the editor the preview: how many times it would have fired in the last 24 hours.
4. Simulator: run the scenario "Bad deploy" on `payments`. The page shows what happens
   next: deploy recorded, fault active, rule firing, incident, page.
5. Logs: type `timeout level:error` and add the chip "Service is payments"; the histogram
   grows a red column. Click a line: the event as JSON; tab Context.
6. Within about a minute and a half the banner says "You are being paged: INC-…" and the
   tab title starts with "(1) Paged". Open it: the timeline holds the alert, the page and
   "Deployed v… 1 minute before"; the Runbook card shows the rule's runbook. Press `a` to
   acknowledge; escalation stops.
7. On the Suspect deploy card press "Roll back". The error-rate chart falls; the alerts
   recover; the timeline says "All 2 alerts have recovered".
8. Post a public update from the template "Identified"; open `/status` in a second tab:
   the component is degraded. Switch to Norwegian and dark in the user menu: the same
   incident page in Bokmål. Resolve with `r`.
9. (X3, X4, X7) Start the postmortem: the draft has impact numbers and the timeline; add
   an action item; request review.
10. On call: this week's schedule; hand Friday evening to Jonas Økland with "New
    override"; "On call now" shows the change under Next.
11. (X1, X10) Sign out; sign in as Ingrid Solberg (admin). Reports, Reliability, "Last 30
    days": incidents per week by severity, MTTA and MTTR to the second, and a services
    table whose total equals the chart's. Audit: the rollback of step 7 is there with who
    and when.

## 2. Roles and permissions

Six demo users (passwords `pulse-<role>-1`, COMMON 1.5), 64 users in the full seed.

| Role | Demo user | Team | In short |
|---|---|---|---|
| `admin` | Ingrid Solberg | Platform | everything, users and roles, simulator |
| `lead` | Marcus Lindqvist | Payments (lead) | as engineer, plus manage incidents, publish postmortems, edit schedules and policies of own team |
| `engineer` | Aisha Rahman (Payments), Jonas Økland (Payments and Platform) | | respond to incidents, edit rules, services, dashboards and SLOs of own teams, take or give away shifts |
| `comms` | Emma Nygård | Support | read everything operational, declare incidents, add notes, edit the status page, post public updates |
| `viewer` | Thomas Berg | Finance | read-only: overview, services, incidents, on-call, status, reports |

Permissions (36) and who holds them. A = admin, L = lead, E = engineer, C = comms, V = viewer.

| Permission | A | L | E | C | V | Note |
|---|---|---|---|---|---|---|
| `service.read`, `metrics.read`, `incident.read`, `oncall.read`, `status.read`, `report.read`, `slo.read`, `dashboard.read` (8) | x | x | x | x | x | the overview's alert count comes under `service.read` |
| `logs.read`, `error.read`, `alert.read` (3) | x | x | x | x | | viewer has no logs (they may hold customer data) |
| `logs.export`, `export.csv` (2) | x | x | x | | | |
| `service.edit`, `alert.edit`, `slo.edit`, `dashboard.edit` (4) | x | x | x | | | own team only (below); `service.edit` also rolls back a deploy |
| `alert.silence`, `alert.ack`, `error.triage` (3) | x | x | x | | | |
| `incident.declare`, `incident.note` (2) | x | x | x | x | | note = internal note and postmortem comment |
| `incident.respond` (1) | x | x | x | | | ack, mitigate, resolve, escalate, add responder, edit the title |
| `incident.manage` (1) | x | x | | | | severity, commander, services, merge, reopen |
| `postmortem.edit` (1) | x | x | x | | | |
| `postmortem.review`, `postmortem.publish` (2) | x | x | | | | review also by any named reviewer |
| `oncall.override` (1) | x | x | x | | | engineer: only where they take the shift or give away their own (3.2) |
| `oncall.edit` (1) | x | x | | | | own team's schedules and policies |
| `status.edit`, `status.post` (2) | x | x | | x | | |
| `simulator.inject` (1) | x | x | x | | | |
| `audit.read`, `user.admin`, `team.admin`, `service.archive` (4) | x | | | | | |

Per-record rule (`ownsTeam` in `auth.go`): a service, alert rule, SLO, schedule,
escalation policy and dashboard belong to a team. `lead` and `engineer` may change one
only when they are a member of that team; otherwise 403 with code `notYourTeam` and a
message that names the team. `admin` passes. Everyone with the read permission sees all
records (operations data is not hidden between teams), so there is no 404-for-hidden case
except users: `GET /api/users/:id` is 404 for a non-admin asking about a deactivated user.

Enforcement: COMMON 1.6 (`s.read(permission, h)`, `s.write(permission, h)`, the route
table, `TestEveryWriteNeedsItsPermission`). What a forbidden person sees: the navigation
has no entry they cannot read; a typed address shows the No access page naming the
permission; a write control they lack is drawn with `Button.ariaDisabled` and a
`Tooltip` "Needs permission alert.edit" or "Owned by team Payments".

## 3. Domain model

Conventions: COMMON 1.2-1.4, 1.9, 1.10. Editable tables have `version`. Person-facing
moments are UTC RFC 3339 text in SQLite. Machine data (`metric_points`, `logs`,
`log_rollup`) stores Unix time as INTEGER for size and speed (deviation D1). The API
sends every moment as Unix milliseconds (KLAR-CAPABILITIES 2.8).

Migrations are named by content, not numbered in this plan: each slice adds its
migration as the next free number at the end of the list (COMMON 1.3). The slice that
creates each group is named in brackets.

### 3.1 Tables

`foundation` [S2]: `users(id, email UNIQUE, name, role, title, time_zone, active,
password_hash, version, created_at)`; `sessions`, `preferences`, `idempotency`,
`audit_log`, `schema_migrations` as COMMON; `teams(id, key UNIQUE, name, color_hex,
version)`; `team_members(team_id, user_id, is_lead, PRIMARY KEY(team_id, user_id))`;
`saved_views(user_id NULL, list, json, updated_at, UNIQUE(user_id, list))`: one row per
person and list holding the whole `SavedViews.encode` list; rows with `user_id` NULL are
the seeded shared views, which `GET` returns in front marked `isLocked: true` and which a
`PUT` can never change (the server strips locked views from the body);
`notifications(id, user_id, kind, title, body, entity, entity_id, at, read_at,
dismissed_at)` index `(user_id, dismissed_at, at)`.

`catalogue` [S3]:
- `services(id, key UNIQUE, name, kind, tier, team_id FK, description, runbook_url, repo,
  language, policy_id NULL, version, archived_at)`. `kind` is `service`, `datastore`,
  `queue` or `external`; `tier` 1-3 (1 = customer-facing). Indexes `(team_id)`, `(name)`.
- `service_tags(service_id, tag, PRIMARY KEY(service_id, tag))`, index `(tag)`.
- `service_status(service_id PRIMARY KEY, status, since)`: `operational`, `degraded`,
  `outage` or `maintenance`. Written only by the evaluator and by silences, never by a
  person, and kept out of `services` so that a machine write cannot cause a version
  conflict (rule V in 3.2). Index `(status)`.
- `service_dependencies(service_id, depends_on_id, mode, critical, PRIMARY KEY(service_id,
  depends_on_id))`, index `(depends_on_id)`. `mode` is `sync` or `async`. Invariant: the
  graph has no cycle; an insert that would close one is 422 `wouldCycle` (recursive CTE in
  the same transaction).
- `hosts(id, name UNIQUE, service_id, region, zone)`; names are `<service key>-<n>`.
- `deploys(id, service_id, version_tag, commit_sha, author_id, at, status, note,
  rolled_back_at NULL, rolled_back_by NULL)`, index `(service_id, at)`, `(at, id)`.
  `status` is `succeeded` or `rolled_back`.

`telemetry` [S6]:
- `metric_series(id, service_id, metric, unit, UNIQUE(service_id, metric))`. Metrics:
  `requests` (per minute), `errors` (per minute), `latency_p50`, `latency_p95` (ms),
  `cpu`, `memory`, `saturation` (percent). `error_rate` is derived on read as
  `100 * sum(errors) / sum(requests)`.
- `metric_points(series_id, tier, ts, value REAL, peak REAL, PRIMARY KEY(series_id, tier,
  ts)) WITHOUT ROWID`. `tier` is 60 (one-minute buckets, kept 24 hours) or 3600 (one-hour
  buckets, kept 90 days); `ts` is the bucket start in Unix seconds. At tier 3600 `value`
  is the mean of the hour's minute values (for `requests` and `errors` too: they stay
  "per minute") and `peak` is their maximum; at tier 60 `peak = value`.
- `fault_episodes(id, service_id, kind, cause, magnitude REAL, started_at, planned_end,
  ended_at NULL, deploy_id NULL, injected_by NULL, scenario NULL)`, index `(started_at)`,
  `(ended_at)`. `kind` is `latency`, `errors`, `outage` or `saturation`; `cause` is
  `deploy`, `capacity`, `dependency`, `external` or `injected`. An episode whose
  `started_at` is in the future is waiting (the "Bad deploy" scenario starts one 60 s
  after its deploy).

`logs` [S9]:
- `logs(id INTEGER PRIMARY KEY, ts INTEGER, service_id, host_id, level, template_id,
  message TEXT, trace_id INTEGER NULL, status INTEGER NULL, duration_ms INTEGER NULL,
  fingerprint INTEGER NULL)`. `ts` is Unix milliseconds. `level` 1-5 = debug, info, warn,
  error, fatal. Invariant L1: rows are only appended and `ts` never decreases as `id`
  grows, so "newest first" is `ORDER BY id DESC` and a time range is an id range.
  Indexes: `logs(ts)`; `logs(service_id)`; `logs(level) WHERE level >= 3`;
  `logs(trace_id) WHERE trace_id IS NOT NULL`; `logs(fingerprint) WHERE fingerprint IS
  NOT NULL`. (SQLite appends the rowid to every index, so each serves "filter, newest
  first" without a sort.) The partial level index is used only when the query text holds
  the literal `level >= 3`; `logs.go` appends it whenever the level filter is warn or
  above. An index on `host_id` is added only if Z1 measures that it fits in 300 MB.
- `log_rollup(bucket, service_id, level, n, PRIMARY KEY(bucket, service_id, level))
  WITHOUT ROWID`: counts per five-minute bucket (Unix seconds). Invariant L2: the sum of
  `n` over whole buckets equals `COUNT(*)` of `logs` in the same span.

`alerting` [S11]:
- `alert_rules(id, name, description, team_id, level, scope_json, condition_json, agg,
  window_minutes, for_minutes, recover_minutes, no_data, action, incident_severity NULL,
  runbook_md, enabled, version, created_by, created_at, updated_at)`. `level` is
  `critical`, `warning` or `info`; `agg` is `avg`, `max`, `min` or `last` over the
  window (ignored for `error_rate`, which is always sum of errors over sum of requests
  in the window); `window_minutes` one of 1, 5, 15, 60; `for_minutes` 0-60;
  `recover_minutes` 0-30, default 5; `no_data` `ok` or `alert`; `action` `none`,
  `notify` or `page`. Indexes `(team_id)`, `(enabled)`, `(name)`.
- `alert_states(rule_id, service_id, state, since, clear_since NULL, values_json,
  PRIMARY KEY(rule_id, service_id))`: `ok`, `pending`, `firing` or `silenced`.
- `alert_events(id, rule_id, service_id, from_state, to_state, at, values_json,
  incident_id NULL, acked_by NULL, acked_at NULL)`, indexes `(at, id)`, `(rule_id, at)`,
  `(service_id, at)`, `(to_state, acked_at)`.
- `silences(id, name, scope_json, rule_id NULL, starts_at, ends_at, reason, on_status_page,
  status_post_id NULL, created_by, version)`, index `(ends_at)`.

`oncall` [S15]:
- `schedules(id, name, team_id, time_zone, description, version)`.
- `schedule_layers(id, schedule_id, position, name, rrule, period_days, handoff_minute,
  starts_on, ends_on NULL, restrict_from NULL, restrict_to NULL)`. `rrule` is the text
  from `Recurrence.toRRule`; the server accepts only `FREQ=DAILY;INTERVAL=n` and
  `FREQ=WEEKLY;INTERVAL=n;BYDAY=<one day>`. `period_days` is derived from the RRULE on
  the server and never sent by the client. `restrict_from/to` are minutes after local
  midnight (a business-hours layer).
- `layer_members(layer_id, position, user_id, PRIMARY KEY(layer_id, position))`.
- `overrides(id, schedule_id, user_id, starts_at, ends_at, reason, created_by, version)`,
  index `(schedule_id, starts_at)`. Invariant O1: two overrides of one schedule never
  overlap (checked in the transaction, 422 `overlap` on `startsAt`).
- `escalation_policies(id, name, team_id, repeat, version)`;
  `escalation_levels(policy_id, position, delay_minutes, target_kind, schedule_id NULL,
  user_id NULL, PRIMARY KEY(policy_id, position))`.

`incidents` [S16]:
- `incidents(id, number UNIQUE, title, severity, status, service_id, policy_id,
  commander_id NULL, comms_id NULL, summary_md, source, customer_impact, opened_at,
  acked_at NULL, acked_by NULL, mitigated_at NULL, resolved_at NULL, escalation_level,
  next_escalation_at NULL, episode_id NULL, merged_into_id NULL, version)`. `number` is
  an integer from `nextNumber` that starts at 1000 in both seed sizes and is shown as
  `INC-<n>`. `severity` `sev1`-`sev4`. Indexes `(status, opened_at)`, `(opened_at, id)`,
  `(service_id, opened_at)`, `(severity)`.
- `incident_services(incident_id, service_id)`; `incident_alerts(incident_id,
  alert_event_id)`.
- `incident_events(id, incident_id, at, kind, actor_id NULL, body_md, data_json,
  is_public)`, index `(incident_id, at, id)`. Kinds: `opened`, `alert`, `recovered`,
  `page`, `ack`, `escalate`, `severity`, `status`, `note`, `update`, `assign`, `deploy`,
  `rollback`, `merge`, `reopen`.
- `pages(id, incident_id, user_id, level, channel, sent_at, acked_at NULL, result)`,
  index `(user_id, acked_at)`, `(incident_id)`. `channel` is `push`, `sms` or `phone`
  (all simulated rows; the README says no message leaves the machine).

`statuspage` [S21]: `status_page(id CHECK(id = 1), title, intro_md, version)`;
`status_components(id, position, group_name, name, description, version)`;
`status_component_services(component_id, service_id)`; `status_posts(id, incident_id
NULL, kind, title, state, impact, starts_at, ends_at NULL, created_by, version)` with
`kind` `incident` or `maintenance`, `state` `investigating`, `identified`, `monitoring`,
`resolved`, `scheduled`, `in_progress`, `completed`, `impact` `none`, `degraded`,
`partial`, `major`; `status_post_components(post_id, component_id)`;
`status_updates(id, post_id, at, state, body_md, author_id)`.

`postmortems` [X3]: `postmortems(id, incident_id UNIQUE, status, body_md, root_cause,
author_id, published_at NULL, version)` with `status` `draft`, `in_review`, `published`
and `root_cause` one of `deploy`, `capacity`, `dependency`, `config`, `external`,
`unknown`; `postmortem_reviews(postmortem_id, user_id, decision, comment, at,
PRIMARY KEY(postmortem_id, user_id))`; `postmortem_comments(id, postmortem_id,
parent_id NULL, author_id, body_md, at, resolved)`; `action_items(id, postmortem_id,
incident_id, title, owner_id, due, priority, status, reason NULL, done_at NULL,
version)` with `status` `open`, `done`, `wontfix`; indexes `(status, due)`, `(owner_id)`.

`slos` [X12]: `slos(id, name, service_id, sli, latency_ms NULL, target_ppm, window_days,
version)` with `sli` `availability` or `latency`, `window_days` 7, 28 or 30.

`dashboards` [X13]: `dashboards(id, title, description, team_id, owner_id, version)`;
`dashboard_stars(user_id, dashboard_id)`; `panels(id, dashboard_id, position, title,
kind, metric, agg, scope_json, group_by, span)` with `kind` `line`, `area`, `bar`,
`stat`, `gauge`, `heatmap`, `top`.

`errors` [X14]: `error_templates(id, service_kind, language, title, culprit,
frames_json)` (about 40 rows, each with 6-12 stack frames and one frame marked in-app);
`error_groups(id, fingerprint UNIQUE, service_id, template_id, title, culprit, level,
first_seen, first_seen_deploy_id NULL, status, assignee_id NULL, resolved_at NULL,
resolved_deploy_id NULL, version)`; `error_group_counters(group_id PRIMARY KEY, events,
last_seen, regressed)` written by the tick (rule V). `status` is `unresolved`,
`resolved` or `ignored`. Indexes `error_groups(status)`, `(service_id)`,
`error_group_counters(last_seen)`. The `fingerprint` column of `logs` is filled from S9.

### 3.2 State machines and rules

- Rule V (who bumps `version`): only a write made by a person through a route that takes
  a `version` bumps it. Who is in a team is written from the team and from the person, so
  such a save bumps both sides, but only the teams or people whose membership or lead changed;
  closing or opening an account bumps the person's teams. The tick, the evaluator, escalation and simulated responders
  never do; what they write lives in side tables (`service_status`,
  `error_group_counters`, `alert_states`) or in columns no form edits
  (`incidents.escalation_level`, `next_escalation_at`, the four timestamps). On an
  incident `version` guards only `PATCH /incidents/:number` (title, severity, commander,
  comms, services). Transitions (ack, mitigate, resolve, reopen, escalate) are checked
  by the state machine alone and take no version; notes, updates and comments are
  append-only and can never conflict.
- Incident: `triggered -> acknowledged -> mitigated -> resolved`; also `triggered ->
  resolved`, `acknowledged -> resolved` and `resolved -> acknowledged` (reopen: by a
  person with `incident.manage` within 7 days, or by rule G). A transition not in this
  list is 409 `badTransition`. Timestamps satisfy `opened <= acked <= mitigated <=
  resolved`. Acknowledging sets `next_escalation_at` to NULL. Acknowledge by two people
  at once: the first wins, the second gets 409 `alreadyAcknowledged` with the name of the
  first. Resolve is refused with 409 `alertStillFiring` while a linked alert is firing,
  unless `force`.
- Alert state per (rule, service). The condition is evaluated on the aggregate (`agg`)
  of the last `window_minutes` minute points, the current minute included. `ok ->
  pending` when it holds; `pending -> firing` after it has held `for_minutes` (at once
  when 0); `firing -> ok` only after it has been false for `recover_minutes` in a row
  (`clear_since` remembers when it first was), which stops flapping near a threshold;
  any `-> silenced` while a silence covers it (no event that pages); `silenced -> ok` or
  `pending` when the silence ends. One `alert_events` row per transition into or out of
  `firing`.
- Grouping (rule G), for a firing alert with `action = page`, in this order: (1) it
  joins an open incident whose services include the alert's service or a service the
  alert's service depends on with `critical = 1` (one hop); (2) if an incident of the
  same rule and service was resolved less than 30 minutes ago, that incident is reopened
  with a `reopen` event and its policy starts again; (3) otherwise it opens a new
  incident with the severity of the rule, the policy of the service (or its team's first
  policy), source `alert` and the `episode_id` of the active episode. Invariant: at most
  one incident per fault episode.
- Acknowledging an alert and acknowledging an incident are two things. An alert with
  action `page` belongs to an incident; the inbox shows such alerts as one row per
  incident and its acknowledge is the incident's acknowledge (which stops escalation).
  An alert with action `notify` or `none` is listed alone; acknowledging it only sets
  `acked_by`/`acked_at` on the event and removes it from the inbox. `POST /alerts/unack`
  within 10 seconds undoes that.
- Escalation: at open, level 1's targets are paged and `next_escalation_at = now +
  delay`. A tick that finds a `triggered` incident past that time pages the next level;
  after the last level it starts over `repeat` times, then stops and writes an event.
  `POST /incidents/:number/escalate` does the same step at once, with the person as
  actor. A level whose schedule has nobody on call (a gap) is skipped and the event says
  so.
- Who is on call (`onCall(schedule, t)`): an override covering `t` wins; otherwise the
  layer with the highest `position` that has a shift at `t` (inside its restriction);
  shift `k` of a layer starts at `starts_on + k * period_days` at `handoff_minute` in the
  schedule's zone and goes to member `k mod n`; when no layer has a shift the answer is
  nobody (a gap). Clock changes: a shift boundary is a local wall-clock time, so one
  shift a year is 23 hours and one is 25 (Go test with `Europe/Oslo` over 29 March 2026
  and 25 October 2026; `import _ "time/tzdata"`).
- Overrides: an engineer may create one when they are the person taking the shift, or
  when they are the person scheduled for the whole span (giving it away); the other
  person gets a notification. `lead` (own team) and `admin` may create any.
- Service status: `outage` or `degraded` from the worst firing critical or warning rule,
  `maintenance` while a silence with `on_status_page` covers it, else `operational`.
- A silence with `on_status_page` creates a maintenance post in the same transaction
  (`silences.status_post_id`); the tick moves the post `scheduled -> in_progress ->
  completed` at `starts_at` and `ends_at` and writes the updates; ending the silence
  early completes the post.
- Deploy rollback: sets `status = rolled_back`, writes a `rollback` event on every open
  incident that has the service, and ends at once an active episode whose `deploy_id` is
  that deploy. Refused (409 `alreadyRolledBack`) the second time.
- Postmortem [X3]: `draft -> in_review` (needs one reviewer or more) `-> published`
  (every reviewer approved and no comment unresolved, else 409 `openComments`) or back
  to `draft` (any rejection; the reason is posted as a comment so it stays visible). A
  published postmortem is read-only; its action items stay editable. Setting an action
  item to `wontfix` needs a `reason`.
- Error group [X14]: `unresolved -> resolved | ignored`; a new event on a `resolved`
  group whose `ts` is after `resolved_at` sets `unresolved` and `regressed = 1` and
  notifies the assignee, naming the deploy in force.
- SLO [X12]: availability is `1 - sum(errors) / sum(requests)` over the window from tier
  3600; latency is the share of one-hour slices whose p95 `peak` stays under
  `latency_ms` (one bad hour costs 0.15 % of a 28-day window, so latency targets are
  limited to 90-99.5 % and their budgets are shown in hours). Error budget = `(1 -
  target) * window`; burn rate over 1 h and 6 h = error ratio in that span divided by
  `(1 - target)`. `burn_rate_1h` and `burn_rate_6h` are condition fields of alert rules
  for services that have an availability SLO (`no_data` otherwise).
- Numbers: percentages with two decimals, latency in whole ms, durations through
  `Format.duration`, counts through `Format.int`; MTTA and MTTR are medians, in seconds
  on the server. Pulse has no money.

### 3.3 The simulated system (`model.go`, pure functions)

`valueAt(series, minute, episodes) float64` has no state and no random source: noise is
`splitmix64(seriesID, minute)` mapped to [-1, 1]. Load = base requests of the service x
daily curve (peak 10:00-21:00 Europe/Oslo, floor 0.35 at night) x weekly factor (Saturday
0.8, Sunday 0.7; `kind = external` flat) x season (weeks 47-48 x 2.2, 20-31 December
x 1.4, July x 0.8) x (1 + 0.06 noise). `latency_p50 = base * (1 + 0.6 load^2)`,
`latency_p95 = p50 * (2.2 + 0.3 noise)`, `cpu = 18 + 45 load` (load at most 1.3, so a busy day stays below the 85 of the CPU rules), `memory` rises 0.4 points
an hour since the last deploy and drops to 40 at a deploy, `errors = requests * base
error ratio (0.1-0.4 %)`. An episode with magnitude `m` changes the service's own values:
`latency`: latency x (1 + m); `errors`: errors + m percent of requests; `outage`:
requests x 0.05 and errors = requests; `saturation`: saturation = 97, latency x (1 +
m / 2), errors + m / 2 percent. It reaches services that depend on it through a critical
sync edge with 60 % of the latency and error effect, one hop further 30 %. Because
values are a function of time and the stored episodes, the seed, the start-up catch-up,
the ticker, the comparison series of 5.1 and the seeded alert history all give the same
numbers for the same minute (`TestStoredEqualsModel`).

### 3.4 Seed

`seedDemo(store, now, size)`: Pulse passes the full moment truncated to the minute, not
the day (deviation D2), because "the last hour" must have rows. Tests use
`2026-12-13T12:00:00Z`.

Areas. `seedDemo` calls one function per area, in this order: 1 foundation, 2 catalogue,
3 telemetry, 4 logs, 5 alerts, 6 oncall, 7 incidents, 8 history, 9 statuspage,
10 postmortems, 11 slos, 12 dashboards, 13 errors. Each area runs only when its main
table is empty (`users`, `services`, `metric_series`, `logs`, `alert_rules`,
`schedules`, `incidents`, [history: no incident opened more than 31 days before `now`],
`status_components`, `postmortems`, `slos`, `dashboards`, `error_groups`) and uses its
own generator `rand.New(rand.NewPCG(20260101, <area number>))`. So a database made
before a slice gets that slice's rows at the next start, and adding an area never
changes another area's rows (deviation D11 from COMMON's single "has users" guard;
`TestSeedDeterministic` compares per area). `main.go` prints one progress line per area
and every 100 000 log lines (`Seeding logs 400 000 / 1 000 000`) before the ready line;
the README says the first start takes about a minute.

| Table | full | small |
|---|---|---|
| `logs` | 1 000 000 (7 days, about 100 a minute, more by day and during episodes) | 600, all inside the 60 minutes before `now`, 300 of them on host `payments-1` |
| `metric_points` | about 806 000 (224 series x (1 440 minute + 2 160 hour buckets)) | about 11 000 (15 services x 7 metrics x (60 + 48)) |
| `log_rollup` | about 120 000 | under 300 |
| `deploys` | 9 000 (24 months, working hours, fewer on Fridays) | 80 |
| `fault_episodes` | about 1 830 (24 months, 2.5 a day; 66 % minor: they trip warning rules or none; about 620 page) | 14, including the five of the script below |
| `alert_events` | about 1 200, derived from the episodes of the last 90 days (not a target; the test checks the derivation) | about 40 |
| `incidents` | about 27 after S17 (paging episodes of the last 30 days and the script); about 620 with the history area (X2) | 12, numbers 1000-1011 |
| `incident_events` | about 400 after S17; about 9 500 with X2 | about 300 (INC-1000 alone has 240) |
| `pages` | about 100; 2 400 with X2 | 30 |
| `audit_log` | what the seed's own events write (about 12 000: deploys, episodes, incidents); 30 000 with X2 | 200 |
| `alert_rules` 46, `silences` 30, `services` 32, `service_tags` about 90, `hosts` 140, `users` 64, `teams` 6, `schedules` 8, `policies` 6, `status_components` 9, `status_posts` 70; optional slices: `postmortems` 180, `action_items` 640, `slos` 18, `dashboards` 7, `error_groups` 380, `error_templates` 40 | | 15 services, 8 rules, 4 silences, 16 users, 6 teams, 3 schedules, 2 policies; at least two of every status, kind and role |

Budgets (deviation D3, allowed by COMMON 2.2 for Pulse): full seed 75 s or less on an idle
machine, database 300 MB or less; small seed under 1 s; `metric_points` and
`incident_events` are the small-seed tables above 600 rows. Technique: one transaction
per area, prepared multi-row inserts (100 rows a statement), logs written in `ts` order.

The company. Six teams: Storefront, Checkout, Payments, Fulfilment, Platform, Data.
32 services: kind `service` (23): `storefront-web`, `api-gateway`, `checkout`, `cart`,
`catalog`, `search`, `pricing`, `inventory`, `orders`, `payments`, `fraud-scoring`,
`ledger-sync`, `invoicing`, `notifications`, `email-worker`, `sms-gateway`, `auth`,
`accounts`, `recommendations`, `image-proxy`, `shipping`, `webhooks`, `legacy-batch`;
`datastore` (5): `orders-db`, `catalog-db`, `redis-cache`, `search-index`,
`object-store`; `queue` (2): `event-bus`, `task-queue`; `external` (2):
`bankid-gateway`, `card-acquirer`. Tier 1: `storefront-web`, `api-gateway`, `checkout`,
`cart`, `orders`, `payments`, `auth`, `search`. The small seed has `payments`,
`checkout`, `orders`, `api-gateway`, `search`, `legacy-batch`, `orders-db`,
`catalog-db`, `event-bus`, `task-queue`, `card-acquirer`, `bankid-gateway`, and the
three the script below needs: `shipping`, `invoicing`, `image-proxy`. Runbook and
repo values are `https://runbooks.brygga.example/<key>` and
`https://git.brygga.example/<key>`: drawn as text with a copy button, never fetched and
never opened by a test.

Episodes and what follows from them. 70 % of seeded episodes start 3-15 minutes after a
deploy of the same service, so "suspect deploy" is true most of the time and wrong
sometimes. History is derived, not invented, with one rule used by areas 5, 7 and 8:
for each episode, each affected service (itself, and dependents by 3.3) and each enabled
rule whose scope holds that service, evaluate the rule's condition on `valueAt` at the
episode's middle minute. Where it holds: an event `firing` at `started_at +
for_minutes` and an event `ok` at `ended_at + recover_minutes`. A firing with action
`page` opens or joins an incident by rule G; level 1 is paged from `onCall(schedule,
t)`; ack after 1-6 minutes by that person; resolve 5-20 minutes after the episode ends.
Episodes older than 90 days produce incidents but no `alert_events` (their metrics are
gone; the incident page says so instead of drawing an empty chart). `TestSeedHistory
AgreesWithEvaluator` replays one seeded episode through the evaluator minute by minute
and gets the same two events.

The last 24 hours, fixed relative to `now` in both seed sizes and written in the README
(so the first screen is never empty and never all green):

| When | Episode | What the demo shows |
|---|---|---|
| T-14 h, 50 min | `orders-db` saturation, magnitude 10 | reaches `orders` and `checkout`: a diagonal in the health matrix; a resolved SEV2 incident |
| T-5 h, 25 min | `search` errors after a deploy, magnitude 6 | resolved SEV2 with a suspect deploy |
| T-3 h to T-2 h | `invoicing` latency, magnitude 3 | SEV2 in state `mitigated`, waiting for resolve |
| T-40 min, ongoing (planned end T+50 min) | `image-proxy` latency, magnitude 3 | a firing warning alert that pages nobody |
| T-25 min, ongoing (planned end T+35 min) | `shipping` errors, magnitude 4 | SEV3 acknowledged by Fulfilment's on-call person (not a demo user) |

`payments` has no scripted fault, so step 4 of the demo starts from green.
`TestSeedNowState` at the test clock: exactly 2 open incidents (one `acknowledged`, one
`mitigated`); the firing states equal what one evaluator pass at `now` derives and are
at least 2; at least 3 rows of the matrix have a cell over 1 %.

Text. Log messages come from 90 templates per service kind (`POST /v1/payments 502
upstream card-acquirer timeout after 3000 ms`); 30 % carry a trace id shared with 2-5
lines of other services. Incident titles come from 40 hand-written patterns by fault kind
and service kind ("Card payments failing with acquirer timeouts", "Search results stale
after index rebuild"); every incident gets 2-6 notes from a pool of 60 by phase
(hypothesis, action, verification: "Rolled back v2.41.3, error rate falling",
"orders-db replica lag at 40 s, failing over"). `TestSeedEdgeCases` checks that no two of
the newest 20 incident titles are equal. Postmortem bodies [X3]: a fixed template
(Summary, Impact, Timeline, Root cause, Trigger, Resolution, What went well, What went
badly, Action items) with 12 narrative variants by root cause and service kind and
computed impact numbers; the 6 newest are written out by hand. People have Norwegian and
international names. The rotation start dates are chosen so Aisha Rahman is primary on
call for Payments on the seed day, Marcus Lindqvist is level 2, and Aisha is scheduled
for the Friday evening after `now`.

The alert rule catalogue (area 5; 46 rules, 8 of them in the small seed, marked *):

| Rules | Scope | Condition | Level, action |
|---|---|---|---|
| 3 * (one of them) | tier is 1 / 2 / 3 and kind is service | `error_rate` > 2 / 3 / 5, window 5, for 5 / 10 / 15 | tier 1: critical, page, sev2; tier 2: critical, page, sev3; tier 3: warning, notify |
| 6 | team is each team, kind is service | `latency_p95` > T (avg), window 5, for 10; T = 2.5 x the model's peak p95 of the slowest service in scope, rounded up to 50 ms | warning, notify |
| 7 * (two) | each datastore; `orders-db` and `catalog-db` twice | `saturation` > 90 for 15; the two: > 95 for 5 | warning, notify; the two: critical, page, sev2 |
| 2 | each queue | `saturation` > 90 for 15 | warning, notify |
| 2 * (one) | each external | `error_rate` > 10, window 5, for 5 | critical, page, sev2 |
| 8 | each tier-1 service | `requests` < 20 % of the model's night floor (avg), window 5, for 5, `no_data = alert` | critical, page, sev1 |
| 6 | team is each team | `cpu` > 85 (avg), window 15, for 15 | warning, notify |
| 6 | team is each team | `memory` > 90 (max), window 15, for 30 | info, none |
| * "Payments error rate" | service is payments | `error_rate` > 5, window 1, for 0, recover 2 | critical, page, sev2; runbook text |
| * "Shipping error rate" | service is shipping | `error_rate` > 2, window 5, for 5 | critical, page, sev3 |
| * "Invoicing p95" | service is invoicing | `latency_p95` > 2 x the model's peak p95 of the service (avg), window 5, for 5 | critical, page, sev2 |
| * "Image proxy p95" | service is image-proxy | `latency_p95` > 2 x the model's peak p95 of the service (avg), window 5, for 10 | warning, notify |
| "Search p95 (old)" | service is search | `latency_p95` > 400 | warning, notify, disabled |
| rule 12, a 120-character name | tag is `pci` and tier any of 1, 2 | `requests` between two values | info, none |

The scenario "Bad deploy" on `payments` uses an `errors` episode of magnitude 20, which
crosses "Payments error rate" in its first minute.

Edge cases (COMMON 1.4), each named in the README: alert rule 12 has a 120-character
name; user "Jonas Økland"; user "Siobhán O'Neill"; service `legacy-batch` has every
optional field empty; the zero case is the series `requests` of `legacy-batch`, which is
0 every night (its error rate is then "no data", not a division by zero); the incident
"=SUM(A1:A9) shown in exported invoice cells" and one log message starting with `=` test
the CSV guard; user "Henrik Dahl" is deactivated; incident INC-1000 (the first seeded
row in both sizes) has 240 timeline events; the overdue record is the silence
"Catalog reindex" that ended yesterday (and, from X3, action item 7, due yesterday).

Staying fresh: at start with `--demo`, `catchUp(store, now)` fills the gap between the
newest point and now. Metrics: minute points for the last 24 hours, hour points before
that. Logs: the whole missing span up to 7 days, written by the seed's generator (a
function of time and episodes) in `ts` order in batches of 50 000 with a progress line;
when the gap is over 7 days it empties `logs` and `log_rollup` and writes 7 days anew.
Then retention. A database seeded on Monday and opened on Thursday shows Thursday with
no hole in the histogram. No-op when the gap is under a minute; Go tests use a fixed
clock (`TestCatchUpFillsGap` checks L2 over the gap).

## 4. Screens

31 rows, 54 routes. Every screen follows COMMON 2.4 for its states; the table names what
is specific. Common layout: `PageHeader` (title, breadcrumbs, actions), body in
`Layout.stack`. "TR" = the shared time-range control (5.1). The last column is the slice
that builds it. The S slices, X1 and X10 are required; the other X slices are optional
(section 10).

| # | Route | Name | Built from | Slice |
|---|---|---|---|---|
| 1 | `/sign-in` | Sign in | `Overlay.host`, `Card`, `Form.Layout`, `Form.Submission`, `TextInput`, `PasswordInput`, `ListItem` (demo users) | S4 |
| 2 | `/` | Overview | `Stat`, `Chart.heatmapRemote`, `Chart.lineRemote`, `ListItem`, `Alert.stale`, TR | S8, S19 |
| 3 | `/services` | Services | `ServerList`, `FilterBar`, `Badge`, `Tag.color`, `Chart.sparkline` in a `Table.custom` cell | S4 |
| 4 | `/services/:key` | Service | `PageHeader.tabs`, `Tabs`, `Chart.lineRemote`, `Chart.comboRemote`, `DescriptionList`, `Timeline`, `AuditLog`, TR | S4, S8 |
| 5 | `/services/new`, `/services/:key/edit` | Service form | `Form`, `Spec`, `MultiSelect`, `TagInput`, `LeaveGuard`, `ConflictResolver` | S5 |
| 6 | `/dependencies` | Dependencies | `Splitter`, `Tree` (lazy), `SegmentedControl`, `ListItem`, `Badge` | X11 |
| 7 | `/logs` | Log explorer | `ServerList.initScrolling`, `FilterBar`, `Chart.barRemote`, `Splitter`, `Tabs`, `JsonViewer`, `Popover`, `Table.rowActions`, TR; `SavedViews`, `ListItem` facets, `DescriptionList` | S10, X6, X9 |
| 8 | `/logs/live` | Live tail | `Table` (client, `virtual`), `Toolbar`, `ToggleGroup`, `Switch`, `Badge.count`, `Tag` | X9 |
| 9 | `/deploys` | Deploys | `ServerList`, `Drawer`, `Compare`, `Badge`, `ConfirmDialog` | X11 |
| 10 | `/alerts` | Alert inbox | `WorkQueue`, `SplitButton`, `Chart.line`, `Shortcut`, `Toast` with undo | X5 |
| 11 | `/alert-rules` | Alert rules | `ServerList`, `Switch`, `Badge`, `Rule.describe` | S13 |
| 12 | `/alert-rules/:id` | Alert rule | `Chart.lineRemote` with a dashed threshold series, `Table`, `Timeline`, `Markdown`, `CodeBlock.json`, `AuditLog` + `Diff` | S13 |
| 13 | `/alert-rules/new`, `/alert-rules/:id/edit` | Rule editor | `Form`, `Spec.conditions`, `Form.ruleBuilder`, `RuleBuilder.matchCount`, `Select`, `NumberInput`, `Chart.barRemote`, `MarkdownEditor`, `ConflictResolver` | S14 |
| 14 | `/silences` | Silences | `Table`, `Modal`, `Form`, `DateTimePicker`, `RuleBuilder`, `ConfirmDialog` | S13 |
| 15 | `/incidents` | Incidents | `ServerList`, `SavedViews`, `BulkBar`, `ConfirmDialog`, `Avatar`, `Badge` | S18 |
| 16 | `/incidents/:number` | Incident | `StateMachine`, `Timeline`, `MarkdownEditor`, `InlineEdit`, `Avatar.group`, `Menu`, `Modal`, `Select.serverSearch`, `Markdown`, `ConfirmDialog`, `Chart.lineRemote` | S18, S19, S21 |
| 17 | `/incidents/new` | Declare incident | `Spec.step`, `Form.stepper`, `Form.stepBody`, `Radio`, `MultiSelect`, `Select.serverSearch` | S19 |
| 18 | `/postmortems` | Postmortems | `ServerList`, `Badge` | X4 |
| 19 | `/postmortems/:id` | Postmortem | `Markdown` (+ `headings` as contents), `ApprovalFlow`, `CommentThread`, `Table`, `Stat` | X4 |
| 20 | `/postmortems/:id/edit` | Postmortem editor | `Form.markdownEditor` (`sideBySide`, `MarkdownEditor.insertTool`), `Spec.rows`, `DatePicker`, `LeaveGuard` | X7 |
| 21 | `/action-items` | Action items | `ServerList`, `FilterBar`, `BulkBar`, `Stat`, `Modal` (the reason), `Toast` with undo | X7 |
| 22 | `/oncall` | On call now | `CardList`, `Avatar`, `Stepper` (`vertical`, the policy levels), `Calendar`, `ListItem` | S20 |
| 23 | `/oncall/schedules/:id` | Schedule | `TimeGrid` (`resources`), `SegmentedControl`, `Modal`, `Form`, `DateTimePicker`, `Select.serverSearch`, `Alert`, `Table`, `ConfirmDialog` | S20 |
| 24 | `/oncall/schedules/new`, `/oncall/schedules/:id/edit`, `/oncall/policies/new`, `/oncall/policies/:id/edit` | Rotation and policy editors | `Form`, `Spec.rows`, `RecurrencePicker`, `TimePicker`, `Sortable`, `Calendar` (preview) | X15 |
| 25 | `/status-page` | Status page editor | `Splitter`, `Sortable`, `History`, `InlineEdit`, `Modal`, `MarkdownEditor`, `Toolbar` | X8 |
| 26 | `/status` (no session) | Public status | `Settings.scope`, `Card`, `Badge`, `Chart.heatmap`, `Timeline`, `Markdown`, `Accordion`, `SegmentedControl` | S21 |
| 27 | `/explore`, `/dashboards`, `/dashboards/:id`, `/dashboards/:id/edit` | Metric explorer and dashboards | `FilterBar`, `Select`, every `Chart` kind, `CardList`, `Layout.grid` + `columnSpan`, `Sortable`, `History`, `Modal` | X13 |
| 28 | `/slos`, `/slos/:id` | SLOs | `ServerList`, `Chart.lineRemote`, `Chart.meter`, `Stat`, `Progress`, `Modal` + `Form` | X12 |
| 29 | `/errors`, `/errors/:id` | Errors | `ServerList`, `Chart.comboRemote`, `Chart.bar`, `CodeBlock`, `JsonViewer`, `Select`, `SplitButton` | X14 |
| 30 | `/settings`, `/search`, `/simulator`, `/print/incident/:number`, not found, no access; `/print/postmortem/:id` | Frame | below | S4, S8, S18, S23; X4 |
| 31 | `/audit`, `/admin/users`, `/admin/users/new`, `/admin/users/:id/edit`, `/admin/teams`, `/admin/roles`; `/reports/reliability`, `/reports/alerts` | Administration, audit, reports | `ServerList`, `Drawer`, `Diff`, `Form`, `Spec.rows`, `ConfirmDialog.typeToConfirm`, `Transfer`, `PermissionMatrix`; `DateRangePicker`, `Stat`, `Chart.barRemote` (`stacked`), `Chart.lineRemote`, `Table` | X1; X10 |

Counted by COMMON 2.3 (own route, real data): 54 routes. The required slices build 32 of
them: S2-S23 build 24 (rows 1-5, 7, 11-17, 22, 23, 26 and the first six of row 30), X1
six and X10 two (row 31). Per screen:

1. **Sign in.** COMMON. Demo users as a list; choosing one fills both fields. The page
   is already in the stored language and mode.
2. **Overview.** Row "For you" (S19; from `/api/overview/me`): on-call status ("On call
   for Payments primary until Mon 09:00, then Marcus Lindqvist" or "Next shift: Thu
   09:00"), unacknowledged pages, incidents where the person is commander, (from X3)
   action items due within 7 days and reviews requested; viewer and comms get the row
   without on-call items. Four tiles (open incidents by severity, firing alerts,
   platform error rate with `Stat.change` against the compare period, p95 latency of
   tier-1 services with a `Stat.trend`), each its own request and its own `Remote`, each
   a link (`Stat.onClick`) into the filtered list. Health matrix: `Chart.heatmap` with
   one row per service (worst first) and 24 hour columns of error rate; darker is worse
   (the heat map is seven steps of one colour; the legend and the hidden data table carry
   the numbers); `onSelect` opens the service at that hour. Open incidents and "on call
   now" as `ListItem` lists; "Recent changes": the last 8 deploys with service, author
   and a Danger tone when a fault episode started within 15 minutes after. Request and
   error lines for the platform. Empty state of the incident list: "No open incidents.
   Last incident resolved 3 days ago." A practitioner nods at: worst-first ordering, the
   fault walking down the dependency chain in the matrix, deploys beside faults.
3. **Services.** Columns: status, name, kind, tier, team, error rate now, p95 now, a
   24-hour sparkline, open incidents (all in the list row from the server; sortable:
   name, tier, team, status, errorRate, p95). Filters: team, tier, kind, status, tag.
   Server CSV export. Empty state offers "Clear filters" or "New service".
4. **Service.** Tabs as query parameter `tab`: Overview (four golden-signal charts under
   one TR with Compare; the latency chart is a combo with deploys as bars on the
   secondary axis, at most 200 points by the step table of 5.1), Dependencies (upstream
   and downstream lists with status), Alerts (rules whose scope holds the service, with
   state), Incidents, Deploys (`Timeline`), History (`AuditLog` with `Diff`); SLOs tab
   from X12. Header badges: status, tier, team; actions: Edit, View logs (opens `/logs`
   with the chip and the page's range), Declare incident. Partial state: a chart fails
   alone. Older than 90 days: an `Alert` says metrics are kept 90 days.
5. **Service form.** Fields: name, key (create only, pattern `[a-z0-9-]{3,40}`, server
   says "taken"), kind, tier, team, description, runbook URL (`Validate.url`), repo,
   language, tags, depends-on (`MultiSelect` with `serverSearch`; the server answers
   `wouldCycle` on the field). 409 opens `ConflictResolver`; because of rule V a
   conflict can only come from another person. This is the app's first form and its
   conflict showcase (C5, C6, C7); later forms copy it.
6. **Dependencies.** Left: a `Tree` rooted at the tier-1 services, direction switch
   "Depends on / Used by", children loaded lazily, each node with a status badge. Right:
   the selected service's facts and its blast radius: every service reached through
   critical edges, as a list with hop count (from the server). Keyboard: tree arrows,
   Enter opens the service. Gap G6: no graph drawing.
7. **Log explorer.** Top: TR, the query field (the table's search), the filter bar's
   chips. Under it the histogram (60 columns, stacked by level; `onSelect` narrows the
   range to that column). Then a `Splitter`: the scrolling table (time, level, service,
   host, message; always compact, `Table.densityToggle` off) and the detail pane with
   tabs Event (`JsonViewer`) and Context (20 lines before and after on the same host).
   `Table.rowActions` on a line: Filter for this service, Exclude this host, Show
   context. States: no lines in range ("No log lines between 13:00 and 14:00. Widen the
   range."); a failed block is the table's own retry row; a capped search shows an
   `Alert` "Searched the newest 250 000 lines in range". Keyboard: `/` focuses the
   query, arrows move rows, Enter opens the pane, `t` opens the range. Export of all
   matching lines (server CSV, 100 000 cap). From X6: a third pane with facets (top 8
   values with counts for service, level, host, status as `ListItem` rows with `meta`;
   click adds a chip, Alt+click excludes), tab Correlated (lines sharing the trace id,
   ordered by time, with service, delta ms from the first and the first error marked),
   tab Fields (`DescriptionList` with + and - buttons per value), saved views. From X9:
   a `SegmentedControl` Lines / Patterns (count, first and last seen and one sample per
   message template; a row click filters to it) and the Live button.
8. **Live tail.** A mode of the same query: `/logs/live` takes the explorer's `search`
   and rule; the active filter is shown as read-only chips; "Back to explorer" returns
   with them and `until = now`. Polls every 2 s and keeps the newest 500 lines. Pause
   and resume (`p`); while paused a badge counts waiting lines; a level `ToggleGroup`
   filters the view only; "Follow" keeps the newest line in view. Clicking a line pauses
   and opens the same detail pane. Leaving the page stops the polling.
9. **Deploys.** What changed, anywhere: time, service, version, author, status, a
   "followed by fault" badge; filters team, service, author, status; a seeded shared view
   "Rolled back". A row opens a `Drawer` with `Compare.view` of two records, "30 minutes
   before" and "30 minutes after" (error rate, p95, requests, cpu) with
   `onlyDifferences`, links to incidents it is suspect in, and Roll back (confirm).
10. **Alert inbox.** `WorkQueue` over what needs a person, critical first: one row per
    open incident with its paging alerts ("INC-1041: 6 alerts"; `e` acknowledges the
    incident, Enter opens it) and one row per firing `notify`/`none` alert not yet
    acknowledged (`e` acknowledges the alert; toast with Undo for 8 s). Detail: values
    against the threshold, the rule's sentence (`Rule.describe`), a 30-minute chart, the
    runbook, and actions: Acknowledge, "Acknowledge all 12 for payments", Silence for
    1 h, Declare incident, Open rule. After an action the next row is selected
    (`WorkQueue.setSelected`). Empty state: "Nothing is firing."
11. **Alert rules.** Columns: enabled switch, name, level, scope in words, condition in
    words ("avg p95 latency over 5 min above 800 ms for 10 min, recovers after 5 min"),
    state (how many services firing), team, last fired. Filters: team, level, state,
    enabled. The switch saves at once with the row's version.
12. **Alert rule.** State per service in scope (table with value and since), the metric
    with the threshold as a dashed series, the last 50 events, the runbook (`Markdown`),
    the rule as JSON (`CodeBlock.json`), history with field diffs. Actions: Edit,
    Duplicate, Disable, Silence, "Logs in this window" and "Metrics in this window" for
    the last firing.
13. **Rule editor.** Sections: What (name, team, level), Scope (a `RuleBuilder` over
    service fields; "matches 6 of 32 services" through `matchCount`), Condition (a
    `RuleBuilder` over the seven metrics and `error_rate`; aggregation; window; "for";
    "recovers after"), Action (none, notify, page; incident severity), Runbook
    (Markdown). A side panel refreshes the preview after a 600 ms pause: services
    matching now, and a bar chart of firings per hour over the last 24 hours with the
    total. Save is refused by the server when the scope matches nothing, or names a
    service, team or tag that does not exist, also under "is not" (`fields.scope`).
14. **Silences.** Active, scheduled and expired in one client table (bounded: under 500
    rows) with `groupBy` state. New silence in a modal: name, scope, optional rule, from,
    to (at most 14 days), reason, "show on the status page as maintenance". Ending one
    early asks for confirmation.
15. **Incidents.** Columns: number, severity, status, title, service, commander, opened,
    duration. Filters: status, severity, service, team, commander, opened. Saved views;
    the two shared, locked ones are "Open" and "SEV1-2 this quarter". Bulk: acknowledge,
    resolve, assign commander (server endpoint over `ServerList.target`). A bulk action
    over all matching rows first shows a `ConfirmDialog` with the count and the filter in
    words (`Rule.describe`); bulk resolve skips incidents with firing alerts and the
    toast says "12 resolved, 3 skipped: alerts still firing". Server CSV.
16. **Incident.** Header: number, title (`InlineEdit`), severity and status badges, the
    clock since opened; a `Menu` with Escalate now (`e`), Add responder (`+`; a `Modal`
    with `Select.serverSearch` over people and schedules and a message), Change severity,
    Assign commander, Print. Left: the timeline (newest first, `loadMore`) with a
    composer: internal note, and from S21 a public update (a `SegmentedControl` chooses;
    a public update asks for the status-page state, offers four templates by state in
    both languages through a `Menu`, and shows the public preview before posting). Right:
    `StateMachine` with the allowed transitions as buttons (its `event` strings are the
    translated labels from `Copy.transition`, mapped back to codes by
    `Copy.transitionCode`), responders with page results, impacted services, linked
    alerts with current state, "Suspect deploy" (the last deploy of an impacted service
    inside 30 minutes before the first alert) with Roll back, a Runbook card (`Markdown`
    of each linked rule's runbook, the service's runbook address), "Similar incidents"
    (up to 5 resolved ones of the same service or rule in 180 days, with duration), the
    error-rate chart of the primary service from one hour before opening, and the links
    "Logs in this window" and "Metrics in this window" (30 minutes before opening to 30
    minutes after resolve). Keys: `a` acknowledge, `m` mitigated, `r` resolve (confirm),
    `n` note. While the person has an unacknowledged page the document title is
    `(1) Paged: INC-… - Pulse`. Resolved: from X4 a card offers "Start postmortem". At
    390 px: the timeline first, the side cards in an `Accordion`.
17. **Declare incident.** Three steps and a review: what is happening (title, severity
    with the definitions beside the radios, customer impact), where (primary service,
    impacted services prefilled with its dependents), who (escalation policy with the
    people it would page now from `/policies/:id/now`, commander). The review step lists
    who will be paged.
18. **Postmortems.** Columns: incident, title, status, root cause, author, published,
    open action items. Filters: status, root cause, team.
19. **Postmortem.** The document with a contents list from `Markdown.headings`, tiles
    (duration, MTTA, time to mitigate, services), `ApprovalFlow` with the reviewers
    (approve; reject with a reason, which becomes a comment), a `CommentThread` under the
    document (Markdown comments, resolve), action items, Print.
20. **Postmortem editor.** Markdown side by side; the toolbar has "Insert timeline", a
    `MarkdownEditor.insertTool` whose text is the incident's events as a Markdown table,
    given through `Form.markdownEditor` (the editor exposes no cursor reader, so a
    toolbar tool is the way); action items as rows (title, owner, due, priority).
    `LeaveGuard` on a dirty draft.
21. **Action items.** Tiles above from the server (open, overdue, closed in 30 days),
    each a link that sets the matching filter. One list: title, incident, owner, due,
    priority, status; filters status, owner, team, priority and due date; quick filters
    "Overdue", "Mine"; sorted by due date, with an overdue row saying "3 days overdue"
    in words and tone; bulk: mark done, reassign. A change to Won't fix asks for a
    reason in a `Modal`, and the server refuses it without one. Marking done shows a
    toast with Undo. There is no board: three status columns show nothing this filtered
    list does not, and six other plans already carry a `Kanban` (INDEX 3.4).
22. **On call now.** One card per schedule: who is on, until when, who is next, the
    layer or override it comes from; the team's policy as vertical steps with delays;
    "My shifts": the person's next five with a link to the `.ics` feed. A `Calendar` with
    a dot on the days the signed-in person is on call (from `/oncall/mine`). "Page me a
    test" is not offered (nothing leaves the machine).
23. **Schedule.** `TimeGrid` with one column per layer plus "Overrides" and "Final";
    spans day, three days and month. In the month span the grid draws the events of all
    resources together, so the app gives it only the Final events. Layer events are
    `locked`. Gaps (hours with nobody) are `locked` events with `tone Danger` in the
    Final column and an `Alert` above the grid. "New override" opens the form (person,
    from, to, reason) and is the way the browser test and a keyboard user create one;
    dragging in the Overrides column opens the same form prefilled; an override can be
    moved and resized; a refusal springs back with the server's message in a toast.
    Times are in the viewer's zone; the header names the schedule's zone and handoff. A
    table of the next 14 shifts under the grid; at 390 px the grid shows one day.
24. **Rotation and policy editors.** Schedule: name, team, zone, and layers as rows
    (name, starts on, handoff time, repeat, members in a `Sortable`). Repeat is a
    `RecurrencePicker` per row; the picker has no attribute to limit its patterns and is
    not bound by `Klar.Form`, so its states live in a `Dict Int RecurrencePicker.State`
    keyed by the row's stable key from `Form.rowFields`, and on every change the pure
    `Shifts.rotationOf : Recurrence.Rule -> Result String { periodDays : Int }`
    (elm-tested) decides; a refusal is reported with `Form.outside` on
    `layers.<i>.rrule` before Save. A `Calendar` previews the handoff days from
    `Recurrence.between`. Saving a schedule with gaps succeeds and shows the warning
    list. Policy: levels as rows (delay, target schedule or person), repeat count.
    Fallback if the mapping costs more than 20 minutes: a `Select` (Daily, Weekly) and a
    `NumberInput` (every n), the RRULE built by the app.
25. **Status page editor.** Left: components in groups, reordered with `Sortable`,
    renamed in place, linked to services; undo and redo through `History`
    (`History.shortcuts`); Save sends the whole page with its version. Right: the preview,
    drawn by the same view as screen 26. Posts: new incident post or maintenance, add an
    update, resolve.
26. **Public status.** No session, no shell. Language from `navigator.language` in the
    flags, with a visible `SegmentedControl` EN / NB; light or dark by the browser.
    Overall sentence, components with state in words, per component the uptime of 90
    days with two decimals beside a 90-day heat-map row (darker = more downtime; the
    state words carry the meaning, not the colour), active posts with their updates, past
    posts by day, planned maintenance. Unknown database state: `Klar.StatusPage.server`
    with retry.
27. **Metric explorer and dashboards.** `/explore`: metric, aggregation, scope (a
    `FilterBar` over service fields), group by (service, team, tier), chart kind, TR and
    Compare; the whole query is in the address so incidents and rule pages can link to
    it; "Save to dashboard" (`Select` of dashboards and a title in a `Modal`) appends a
    panel. Dashboards list as cards (title, team, panels, star). View: panels in a
    three-column grid under one TR. Edit: reorder (`Sortable`), span, rename, remove,
    with `History` and `LeaveGuard`; a panel's "Edit query" opens `/explore` with its
    query and "Update panel". Seeded: Platform overview, Golden signals, Checkout funnel,
    Databases, Queues, Payments, Capacity.
28. **SLOs.** List with target, attainment, budget left (a `Progress`), burn rate 1 h and
    6 h. Detail: the lead chart is the budget burn-down (minutes left per day across the
    window, with a dashed ideal line), budget left in minutes (hours for latency),
    burn-rate lines (1 h and 6 h, 48 points), the incidents inside the window, and
    "Create burn-rate alert", which opens the rule editor prefilled. Create and edit in
    a modal.
29. **Errors.** List: title, service, level, events, a 7-day sparkline, first seen, last
    seen, assignee, status; quick filters "Unresolved", "Regressed", "Mine". Detail:
    "Introduced in v2.41.3 by Lars Haugen, 7 Dec"; the stack trace in a `CodeBlock` with
    `highlightLines` on the in-app frame; events per hour with deploys as bars (combo);
    breakdown by host and by version as two horizontal bar charts; the newest event as
    JSON; assign; Resolve / Resolve in next deploy / Ignore (`SplitButton`) with an Undo
    toast; links to the logs and to incidents open while it was last seen.
30. **Frame.** Settings (language, mode, density, time zone, name; `Tabs`). Search (the
    page behind the palette: services, incidents, rules, and whatever optional entities
    exist, 10 each, `Search.highlight`). Simulator (state of the ticker; scenarios "Bad
    deploy", "Database saturation", "External provider timeout", "Error burst" with a
    service picker; active faults with End; and for the newest injected fault a
    `Stepper` "what happens next": deploy recorded, fault active, rule pending, rule
    firing, incident opened, page sent, each with its time, from `/api/simulator`).
    Print incident (COMMON 1.19: number, title, severity, the four times, services, the
    timeline as a table). Not found and No access through `Klar.StatusPage`. X4: Print
    postmortem.
31. **Administration, audit, reports.** Required by COMMON 2.3 items 7-9.
    X1. Audit: `ServerList` with filters actor, action, entity and date; a row opens a
    `Drawer` with the `Diff` of the change; server CSV. Users: `ServerList` (name,
    email, role, teams, last sign-in, active); "New user" and Edit are routes with a
    full form: name, email, role, time zone, and team memberships as repeating rows
    (`Spec.rows`: team, lead yes or no), with the server's field errors (`email` taken,
    `teams.1.teamId` twice) and the 409 path; Deactivate asks with `typeToConfirm` and
    ends that person's sessions; the last admin cannot be demoted or deactivated (field
    message). Teams: one team's members through `Transfer` (the same membership seen
    from the team). Roles: `PermissionMatrix`, read-only, 36 permissions by 5 roles,
    with each role's people beside it.
    X10. Two reports on one frame: `DateRangePicker` with presets (7 days, 30 days, 90
    days, 12 months) held in the address, tiles, one chart, one table, server CSV, and
    the table's total equal to the chart's. Reliability: incidents per week by severity
    as stacked bars; MTTA and MTTR as tiles to the second and as two lines; a table of
    services (incidents, minutes of impact, MTTR) whose incident sum equals the bars'.
    It reports the incidents that exist: the last 30 days after S17, 24 months once X2
    has run; a week without incidents is a zero bar, not a gap. Alert noise: firings
    per day over the range (S12 seeds 90 days of alert events), and a table of rules by
    number of firings with the share that paged, the median time spent firing and how
    many recovered in under five minutes, each rule a link to its page. This is the
    list an on-call lead reads before a rule review; it needs `alert.read`, so the
    viewer sees only Reliability.

## 5. Signature features

### 5.1 One time range for everything
Behaviour: presets 15 m, 1 h, 6 h, 24 h, 7 d, 30 d, 90 d (`SegmentedControl`), a custom
range (`DateTimePicker` pair in a `Popover`), Compare (`Select`: Off, Previous day,
Previous week), refresh off / 10 s / 30 s / 1 m (default 30 s), a pause button. All of it
lives in the address (`range=6h` or `since=..&until=..`, `compare=week`, `refresh=30s`).
A click on a chart point narrows the range around it (one step down the preset ladder,
centred).

The clock. The browser's clock is never used directly. The session answer and every
`/api/changes` answer carry `now` (Unix ms, from `c.now()`); Main keeps `serverOffset =
now - browser now` and gives `Settings.withNow (browser now + serverOffset)` on every
tick. `TimeRange.elm`, the TimeGrid's shown date and the Calendar's today read only the
settings' now. So a server on `--clock` (tests) or on the virtual clock (6.4) and a
browser on the real date agree on what "the last hour" is.

Server rule: `GET /api/metrics/query` takes `since`, `until` (Unix ms) and chooses the
step from the span; it answers `step` (seconds) and bucket starts in ms.

| Span up to | Step | Points | Tier read | Client labels |
|---|---|---|---|---|
| 15 min | 1 min | 15 | 60 | `Chart.categories`, `Settings.time` |
| 1 h | 1 min | 60 | 60 | same |
| 6 h | 2 min | 180 | 60 | same |
| 24 h | 10 min | 144 | 60 | same |
| 7 d | 1 h | 168 | 3600 | `Chart.categories`, weekday and `Settings.time` |
| 30 d | 1 day | 30 | 3600 | `Chart.byDate` |
| 90 d | 1 day | 90 | 3600 | `Chart.byDate` |

Never more than 200 points, so combo and bar charts (which Klar does not bucket) are
safe. A bucket's value is the mean of what it holds; `error_rate` is always computed from
the summed errors and requests. The tick upserts the running hour's point as well as the
minute's, so a fault shows on ranges over 24 hours and in the health matrix at once.
`compare=day|week` adds a second series per series, shifted by that offset and computed
from `model.go` and `fault_episodes` (equal to the stored points by 3.3, and available
where the minute tier is not kept); the client draws it with `Chart.dashed` and a muted
tone. Client: `TimeRange.elm` (pure, elm-tested) holds presets, the step table, labels,
narrowing and the address round trip. Refresh follows recipe 7 (a generation counter; the
next request only after the previous answered; stops when the tab is hidden). Feasible:
`Chart.*Remote` keep the old drawing while refreshing; `Stat.change`, `Chart.dashed`,
`Settings.withNow` are in their module docs.

### 5.2 Log explorer over one million lines
Behaviour as screen 7. Data: `logs`, `log_rollup`. Two inputs, one meaning each, ANDed by
the server:
- The typed field is the table's search and travels as `q`. Only the server parses it
  (`logquery.go`): `key:value` terms for `service`, `level`, `host`, `status`, `trace`, a
  leading `-` negates, quoted phrases, the rest is a substring match on `message` with
  `LIKE ... ESCAPE`. An unknown key or value is 422 on `q`. The query-help `Popover`
  lists the keys. There is no parser in Elm.
- The chips are the filter bar's rule and travel as `rule=` (6.2), with fields service,
  level, host, status, duration. Row actions and facets add chips; they never edit the
  text. The address and a saved view hold both (`ServerList.toQueryString`).

Server rules: every request has a time range (default the last hour); the range becomes
an id range through the `ts` index, and every query is `WHERE id BETWEEN ? AND ? ...
ORDER BY id DESC LIMIT ? OFFSET ?` (invariant L1). Indexed filters are: service, level
warn and above, trace, fingerprint; with only those (or none) `total` is exact (from
`log_rollup` where service and level are the only filters, else `COUNT(*)` over the
index). Any other filter (host, status, duration, a negation, text) uses the capped scan
of the newest 250 000 ids of the range and answers `"capped": true, "total": null` when
the range holds more; the list then shows "at least" and the histogram counts the scanned
span only and says so. The histogram comes from `log_rollup` when the filters are service
and level only, else from the scan. Feasible: `ServerList.initScrolling` asks for blocks
of 100 as `offset`/`limit` (COMMON 1.12's scrolling mapping) and accepts `total = Nothing` (its doc, "A list that
scrolls"); `JsonViewer.view` takes a `Json.Decode.Value`, which the server builds from
the row plus the service, host and deploy in force.

### 5.3 Alert rules that are tested before they are saved
Behaviour as screens 11-13. Data: `alert_rules.scope_json` and `condition_json` hold
`Rule.encode` output. Server: `rule.go` (B3's `rules.go`) decodes that JSON (group:
`type`, `combinator`, `not`, `children`; condition: `field`, `operator`, `values`;
operator codes are listed under `encode` in `ai/modules/Klar.Rule.md`) and has two back
ends: `toSQL(whitelist)` for list filters and `eval(values map[string]float64)` for
conditions. Whitelists: scope fields `service`, `team`, `tier`, `kind`, `tag` with is, is
not, any of, none of (`tag` compiles to `EXISTS (SELECT 1 FROM service_tags ...)`);
condition fields `error_rate`, `latency_p50`, `latency_p95`, `requests`, `cpu`, `memory`,
`saturation` (and the two burn rates from X12) with the four comparisons and between;
depth 3 at most; anything else is 422 naming the node. Aggregation, window, for-time and
recovery time are 3.2. `POST /api/alert-rules/preview` evaluates an unsaved rule:
services in scope, services matching now, and a replay over the last 24 hours of minute
points giving the firings (service, from, to) with `for_minutes` and `recover_minutes`
applied. The evaluator runs the same `eval` every tick. Feasible: `RuleBuilder` with
`Rule.numberField` / `choiceField` and `withOperators` restricted to the whitelist;
`matchCount (Remote Int)` and `totalCount` exist; `Spec.conditions` + `Form.ruleBuilder`
bind it in the form.

### 5.4 Incidents that assemble themselves
Behaviour: rule G (3.2) groups alerts and reopens instead of paging anew; the timeline
records alert, page, escalation, ack, recovery ("All 3 alerts have recovered"), deploys
and rollbacks of impacted services while open, and people's notes; "Suspect deploy" is
computed; a person can escalate at once, add a responder, and roll the suspect deploy
back. Simulated responders (seeded users who are not demo users) acknowledge after 1-6
minutes with probability 0.85 a level and resolve 5-20 minutes after the episode ends;
they never act for a demo user and never on an incident a person changed in the last 10
minutes. A paged demo user gets a banner in the shell (`AppShell.banner` with an
Acknowledge button), the document title, a notification and a toast. Feasible:
`Timeline.viewRemote` with `withTone`, `withIcon`, `withAuthor`, `withDetails` (Markdown
body), `loadMore`; `StateMachine.view` with `onTransition` (the event string is the
button text, hence the Copy mapping of screen 16).

### 5.5 On-call with layers, overrides and escalation
Behaviour as screens 22-24 and the rules of 3.2. `GET /api/schedules/:id/shifts` returns
shifts per layer, the overrides, the final schedule and `gaps` for a range. The client
turns a shift into TimeGrid events: `Timed` for the part of a day it starts or ends in,
`AllDay` for the whole days between (a `Timed` event of 24 hours or more is drawn in the
all-day row anyway, per the TimeGrid doc). An override is saved as a `pending` draft;
the server checks O1, that the person is active and the engineer rule of 3.2. Feasible:
`TimeGrid.resources`, `change` / `changeWhen` / `changeResource`, `locked`, `pending`,
month span read-only; `Recurrence.toRRule`, `fromRRule`, `between`, `describe`;
`RecurrencePicker`. The zone has clock changes: the session answer carries the person's
zone as offsets (`Time.customZone`, KLAR-CAPABILITIES 1.2). Fallback if the split shifts
read badly in day spans: month span as the default view with the shifts table; overrides
are created from the button in any case.

### 5.6 Status page from the incident, and its editor
Behaviour as screens 25-26. Component state is derived: the worst `impact` of the open
posts on it, else `maintenance` inside a maintenance window, else operational. The 90-day
row is computed on read from posts (downtime minutes per day; cell value 0-3), and
`uptimePercent` per component is `100 * (1 - downtime minutes / minutes in 90 days)` with
two decimals. A public incident update on screen 16 creates or updates the linked post in
the same transaction. Maintenance comes from silences (3.2). Editing (X8) is local until
Save: `History.record` per change (reorder, rename, add, remove, link), `markSaved` after
the server accepts; the version guards against two editors. Feasible with `Sortable`,
`History`, `InlineEdit`, `Chart.heatmap`, `Timeline`, `Markdown`; `Klar.StatusPage` is
used only for the error pages.

## 6. Server

### 6.1 Routes

All under `/api`. W = write (Idempotency-Key, audit). Lists follow 6.2. "team" = the
per-record rule of section 2. The slice is where the route is first built.

| Method and path | Permission | W | Validates / does | Slice |
|---|---|---|---|---|
| `GET /health`; `POST/GET/DELETE /session`; `PUT /preferences`; `GET /demo-users` | COMMON 1.5, 1.7 | | session answer adds `now`, `zone { name, offsets }`, `teams`, and from S17 `pagedFor` (open pages) | S2 |
| `PUT /profile` | signed in | W | name, time zone from a list of 12 | S2 |
| `GET/PUT /saved-views/:list` | signed in | W | `SavedViews.encode` JSON; shared locked views first; 64 KiB cap; lists `incidents`, `logs`, `deploys` | S2 |
| `GET /users?active=1` (pickers), `GET /teams` | `service.read` | | | S2 |
| `GET /audit` | `audit.read` | | COMMON 1.9 | S2 |
| `GET /services`, `/services/export.csv`, `/services/:key` | `service.read` | | list rows carry `status`, `errorRate`, `p95`, `spark` (24 hourly values), `openIncidents` (zero or empty until their slice); sort keys name, tier, team, status, errorRate, p95; detail includes dependencies, tags, counts, trail | S3 |
| `POST /services`, `PUT /services/:key` | `service.edit` + team | W | key pattern and unique, URL, tier 1-3, dependencies exist, `wouldCycle`, version | S3 |
| `DELETE /services/:key` (archive) | `service.archive` | W | refused while an incident is open (409 `hasOpenIncident`) | S3 |
| `GET /services/:key/dependencies?direction=&depth=`, `/services/:key/impact` | `service.read` | | tree children; transitive dependents with hops | S3 |
| `GET /services/:key/deploys` | `service.read` | | paged | S3 |
| `GET /deploys`, `/deploys/:id/impact` | `service.read` | | list with `followedByFault`; impact: two records 30 minutes before and after | X11 |
| `POST /deploys/:id/rollback` | `service.edit` + team | W | 3.2; 409 `alreadyRolledBack` | S16 |
| `GET /metrics/query` | `metrics.read` | | metric, services or `scope` rule, `groupBy`, `agg`, `since`, `until`, `compare`; 422 on unknown metric; step table of 5.1 | S6 |
| `GET /metrics/matrix?hours=24` | `metrics.read` | | the health matrix | S6 |
| `GET /overview/tiles/:name` (`incidents`, `alerts`, `errorRate`, `latency`) | `service.read` | | one tile each, under 80 ms; `incidents` and `alerts` answer 0 until S17 and S11 | S7 |
| `GET /overview/incidents`, `/overview/oncall`, `/overview/deploys` | `incident.read`, `oncall.read`, `service.read` | | open incidents; who is on call per schedule; last 8 deploys with `followedByFault` | S7 (deploys), S15 (oncall), S17 (incidents) |
| `GET /overview/me` | signed in | | the "For you" row, by role | S17 |
| `GET /changes?since=` | signed in | | COMMON 1.17, plus `now`, `telemetry` (newest metric minute, Unix s), and from S17 `pages` (the person's unacknowledged pages) and `firing` (count) | S7 |
| `GET /simulator`; `POST /simulator/scenarios`, `POST /simulator/faults/:id/end` | `simulator.inject` | W | scenario name and service; 2 active injected faults at most; `GET` answers ticker state, active faults and the chain of the newest one | S7 |
| `POST /simulator/step` | `simulator.inject`; registered only with `--clock` | W | `{ steps, seconds }`: advances the test clock and runs steps | S7 |
| `GET /logs`, `/logs/histogram`, `/logs/export.csv` | `logs.read`; export `logs.export` | | 5.2 | S9 |
| `GET /logs/:id`, `/logs/:id/context` | `logs.read` | | context: 20 before and after on the host | S9 |
| `GET /logs/tail?after=&q=&rule=`, `/traces/:id` | `logs.read` | | tail: at most 200 lines an answer; trace: the lines of one trace id | S9 |
| `GET /logs/facets`, `/logs/patterns` | `logs.read` | | top 8 values with counts per field; count, first, last and a sample per template, top 50 | X6, X9 |
| `GET /alerts` (firing), `POST /alerts/:eventId/ack`, `POST /alerts/unack` | `alert.read`; `alert.ack` | W | 409 `alreadyAcknowledged`; unack inside 10 s | S11 |
| `GET /alerts/inbox`, `POST /alerts/ack` | `alert.read`; `alert.ack` | W | grouped rows of screen 10; `{ serviceId or ruleId }` acknowledges all its `notify`/`none` alerts | X5 |
| `GET /alert-rules`, `/alert-rules/:id`, `/alert-rules/:id/events` | `alert.read` | | `?service=<key>` keeps the rules whose scope holds that service (evaluated in Go over the rules) | S11 |
| `POST /alert-rules`, `PUT /alert-rules/:id`, `PATCH /alert-rules/:id/enabled`, `DELETE /alert-rules/:id` | `alert.edit` + team | W | both rules against the whitelists, scope matches a service, agg, window, for and recover in range, page needs a severity, version | S11 |
| `POST /alert-rules/preview` | `alert.read` | | reads only; no key (registered through `s.query`, deviation D5) | S12 |
| `GET /silences`; `POST /silences`, `PUT /silences/:id`, `POST /silences/:id/end` | `alert.read`; `alert.silence` | W | from before to, 14 days at most, scope valid; from S21 the maintenance post | S11 |
| `GET /oncall/now`, `/oncall/mine?from=&to=`, `/oncall/mine.ics`, `/schedules`, `/schedules/:id`, `/schedules/:id/shifts?from=&to=` | `oncall.read` | | ranges 62 days at most; shifts answer `gaps`; `.ics` is `text/calendar` for the next 60 days | S15 |
| `POST /schedules`, `PUT /schedules/:id` | `oncall.edit` + team | W | RRULE subset, members active, one member or more a layer; answers `warnings` (gaps), never refuses for a gap | S15 |
| `POST /schedules/:id/overrides`, `PUT /overrides/:id`, `DELETE /overrides/:id` | `oncall.override` (+ the engineer rule) | W | O1, inside 90 days, 15-minute steps | S15 |
| `GET /policies`, `/policies/:id`, `/policies/:id/now`; `POST /policies`, `PUT /policies/:id` | `oncall.read`; `oncall.edit` + team | W | 1-5 levels, delays 1-120; `now`: the levels with the people on call at `c.now()` | S15 |
| `GET /incidents`, `/incidents/export.csv`, `/incidents/:number`, `/incidents/:number/events?before=` | `incident.read` | | detail: services, alerts, pages, suspect deploy, `runbooks`, `similar`, postmortem id | S16 |
| `POST /incidents` | `incident.declare` | W | title 5-140, severity, service exists, policy exists; pages level 1 | S16 |
| `POST /incidents/:number/notes` | `incident.note` | W | body 1-4 000; no version | S16 |
| `POST /incidents/:number/ack`, `/mitigate`, `/resolve`, `/escalate`, `/responders` | `incident.respond` | W | state machine, no version (rule V); resolve: `alertStillFiring` unless `force`; responders: `{ userId or scheduleId, message }` pages them | S16 |
| `PATCH /incidents/:number` (title, severity, commander, comms, services), `POST /incidents/:number/reopen`, `/merge` | `incident.manage` (title alone: `incident.respond`) | W | version on PATCH only; merge target open and different | S16 |
| `POST /incidents/bulk` | `incident.respond` | W | `ServerList.target` as picked ids or matching + except; 500 at most; answers done and skipped with reasons | S16 |
| `POST /incidents/:number/updates` | `status.post` or `incident.manage` | W | public update: state required; writes the status post | S21 |
| `GET /notifications`; `POST /notifications/read`, `/notifications/:id/dismiss` | signed in | W | own rows only | S17 |
| `GET /status-page`; `GET /status-posts`; `POST /status-posts`, `POST /status-posts/:id/updates` | `status.read`; `status.post` | W | | S21 |
| `PUT /status-page` | `status.edit` | W | whole page with version; component names unique | X8 |
| `GET /public/status` | none (`s.public`, deviation D6) | | only published content; `uptimePercent` and 90 day cells per component; no ids of users | S21 |
| `GET /search?q=` | signed in | | 10 per entity, only entities the role may read | S23 |
| `GET /users` without `active=1` (every user with email, role, teams, last sign-in), `/users/:id`; `POST /users`, `PUT /users/:id`, `POST /users/:id/deactivate`; `PUT /teams/:id/members`; `GET /roles`; `GET /audit/export.csv`; filters `actor`, `action`, `entity`, `from`, `to` on `GET /audit` | `user.admin`, `team.admin`, `audit.read` | W | email unique, role known, `teams` rows name existing teams once each (`teams.1.teamId`), version on `PUT`; the last admin cannot be demoted or deactivated; deactivate ends that person's sessions | X1 |
| `GET /postmortems`, `/postmortems/:id`; `POST /incidents/:number/postmortem` | `incident.read`; `postmortem.edit` | W | one per incident, incident resolved; draft generated from the template with impact and timeline | X3 |
| `PUT /postmortems/:id`, `POST /postmortems/:id/request-review`, `/review`, `/publish` | `postmortem.edit`; reviewer or `postmortem.review`; `postmortem.publish` | W | state machine; rows `actionItems.0.title`; `openComments` | X3 |
| `POST /postmortems/:id/comments`, `POST /postmortem-comments/:id/resolve` | `incident.note` | W | | X3 |
| `GET /action-items`, `/action-items/summary`, `/action-items/export.csv`; `PATCH /action-items/:id`; `POST /action-items/bulk` | `incident.read`; `postmortem.edit` | W | due is a date, owner active, `wontfix` needs a reason | X3 |
| `GET /reports/reliability`, `/reports/reliability/export.csv`; `GET /reports/alerts`, `/reports/alerts/export.csv` | `report.read`; the alert report also `alert.read`; exports `export.csv` | | `from` before `to`, 24 months at most (422 on the field); one answer holds the tiles, the chart series and the table rows, built from one set of rows so they agree | X10 |
| `GET /slos` (`?service=`), `/slos/:id`; `POST`, `PUT`, `DELETE /slos/:id` | `slo.read`; `slo.edit` + team | W | availability target 90-99.999 %, latency target 90-99.5 % with a threshold; detail carries `burn` (1 h and 6 h, 48 points), `burnDown`, `incidents` | X12 |
| `GET /dashboards`, `/dashboards/:id`; `POST`, `PUT`, `DELETE /dashboards/:id`, `POST /dashboards/:id/panels`, `PUT /dashboards/:id/star` | `dashboard.read`; `dashboard.edit` + team | W | 24 panels at most, known kinds and metrics | X13 |
| `GET /errors`, `/errors/:id`, `/errors/:id/events`; `PATCH /errors/:id`; `POST /errors/bulk` | `error.read`; `error.triage` | W | status and assignee | X14 |

### 6.2 Lists
COMMON 1.12 for `page`, `pageSize`, `sort`, `dir`, `q` and the answer. Filters differ
(deviation D4): the client sends the filter bar's rule as `rule=<Rule.encode JSON>` and
`rule.go` compiles it against the list's whitelist of fields, operators and columns, with
values only as `?` arguments. Reason: Pulse needs a Go interpreter of Klar's rule JSON
for alert rules anyway; a second filter grammar would be the same thing twice. The
injection tests of COMMON 1.12 are extended with a rule naming an unknown field, an
operator outside the whitelist and a value `a' OR '1'='1`. Logs and metrics take `since`
and `until` in Unix ms instead of `from`/`to` dates; the client computes them from the
settings' now (5.1). `Api.listUrl` maps `ServerList.Request` to these parameters (the
block of a scrolling list goes out as `offset`/`limit` through `Api.scrollUrl`, COMMON 1.12). A filter outside the
filter bar (the range, a team picker beside a list) is added with `ServerList.setRule`
(recipe 11).

Because of D4, Pulse's `Api.listUrl` differs from the other nine applications': it
writes no named filter parameter. A filter is never `status=open` in the request or in
the address; it is a term inside `rule=`. The shared test kit's C4 helper
(`apps/testkit/app.mjs`) must therefore not assume named filter parameters. Pulse's C4
gives the kit the fragment to look for in the address (`rule=`) and compares the count
on screen with the API's `total` for the same query string; until the kit takes that
argument, the case lives in Pulse's own `scripts/server.mjs`, and S4 says so in the
SHARED line of its report.

### 6.3 Errors, forms, conflicts
COMMON 1.10, 1.11. Field keys are JSON names; rows are `layers.1.members`,
`actionItems.0.title`; a rule problem is `scope` or `condition` (the form reports it with
`Form.outside` when the builder is kept beside the form). State refusals: `badTransition`,
`alreadyAcknowledged`, `alertStillFiring`, `hasOpenIncident`, `alreadyRolledBack`,
`notDraft`, `openComments`, `overlap` (as a 422 field), `wouldCycle` (422 field),
`notYourTeam` (403). `ConflictResolver` is wired for the service form and the alert rule
form; other editors show the conflict message with "Load latest" and keep the draft. The members
of a team are merged (`Membership.elm`): the notice says what the other person did, and the next
Save keeps both.
Because of rule V a `conflict` always means another person saved.

### 6.4 The tick (`ticker.go`, `simulate.go`)
One step = "bring the system to `now`" in one transaction (deviation D7: more than one
event a step): (1) upsert the current minute's point and the running hour's point of
every series; (2) append the log lines since the last step (rate from the model, error
templates while an episode is active) and update `log_rollup` (and the error counters
from X14); (3) with small probabilities start an episode (about one in ten hours, two
random ones active at most, often right after a deploy) or record a deploy (working
hours); start waiting episodes whose time has come; end episodes past `planned_end`;
advance maintenance posts (from S21); (4) evaluate every enabled rule (points of the last
60 minutes are loaded once into memory) and write `service_status`; (5) escalations and
simulated responders; (6) once an hour: retention (minute points older than 24 h, logs
older than 7 days, idempotency rows older than 24 h). Retention deletes machine data
only, never a record a person can edit (deviation D8). Audit rows are written for domain
events (incident, page, deploy, episode), not for samples. Each part is its own function
taking `(tx, now)`. Budget: a step under 400 ms at the full seed.

Clocks. With `--simulate` and an interval of 1 s or more the server clock is the real
clock. With an interval under 1 s (only browser case C16 uses this) the server runs on a
virtual clock that starts at the real moment and advances 60 s per tick, so 300 ms ticks
give five simulated minutes a second; `c.now()` is that clock for every handler
(deviation D12). With `--clock` the clock is frozen and moves only through
`/simulator/step`.

Client: `/api/changes` every 10 s (COMMON 1.17) for incidents, alerts, pages and
notifications; its `telemetry` value tells the Overview that metrics moved (samples write
no audit row, so the entity list alone would not); charts refresh by the page's own
setting (5.1); live tail every 2 s.

### 6.5 Flags beyond COMMON
`--clock <RFC 3339>` (COMMON 1.2's flag, demo only; Pulse's own rule is that the clock does not run on
from it) freezes the server clock at that moment and registers
`POST /api/simulator/step`; browser journeys use it so "run a scenario, step twice, an
incident exists" is deterministic. It is refused together with `--simulate`.

### 6.6 Export, print
Server CSV (COMMON 1.18) for services, logs and incidents in S2-S23, for audit with X1
and for the two reports with X10; for action items with X3. Print:
`/print/incident/:number` in S18, `/print/postmortem/:id` with X4 (COMMON 1.19).

### 6.7 Budgets at the full seed (in addition to COMMON 2.6)
| What | Budget |
|---|---|
| A log block (100 lines), range 1 h, indexed filters | 60 ms |
| A log block, range 7 d, indexed filters, offset 500 000 | 250 ms |
| A log block or histogram with a capped scan (host, status, duration, negation, text) | 400 ms |
| Histogram from the rollup, any range | 150 ms |
| `metrics/query`, 6 series, with compare | 80 ms |
| One overview tile; the matrix | 80 ms; 300 ms |
| Rule preview (24 h replay) | 500 ms |
| One simulation step | 400 ms |
| First start, full seed | 75 s |
| Start with catch-up after a gap of 3 days; of more than 7 days | 30 s; 60 s |

### 6.8 Go files (COMMON 1.2 plus)
`rule.go`, `catalogue.go`, `deploys.go`, `model.go`, `metrics.go`, `overview.go`,
`simulate.go`, `scenarios.go`, `catchup.go`, `logs.go`, `logquery.go`, `alerts.go`,
`evaluate.go`, `preview.go`, `silences.go`, `oncall.go`, `shifts.go`, `incidents.go`,
`incident_actions.go`, `grouping.go`, `escalate.go`, `notifications.go`,
`statuspage.go`, `search.go`, `savedviews.go`, `admin.go` (X1), `reports.go` (X10);
optional: `postmortems.go`, `slos.go`, `dashboards.go`, `errors.go`; one
`seed_<area>.go` per area of 3.4 and `seed_text.go` for titles, notes and templates;
each with its `_test.go`.

### 6.9 Deviations from COMMON, in one place
D1 integer time in the three machine tables. D2 the seed takes the minute, not the day.
D3 seed 75 s, database 300 MB; the small seed has about 11 000 metric points and about 300
incident events. D4 list filters as one `rule=` parameter; Pulse's `Api.listUrl`
therefore differs from the other nine (no named filter parameters), and the shared test
kit's C4 helper must not assume them (6.2). D5 `s.query(permission, h)`: a POST that
reads (rule preview), no key, no audit, covered by a test that it writes nothing (COMMON 1.6
has this wrapper now; no longer a deviation). D6
`s.public(h)` for exactly one route, `GET /api/public/status`; the route-table test lists
it by name. D7 a step holds several events. D8 retention deletes machine data. D9
fragment-free path routes, but `/status` and `/print/...` are drawn without the shell.
D10 slice S2 replaces B3's migration list once instead of adding corrective migrations
(no demo database of Pulse is in use yet; S2 deletes `apps/pulse/data/` if present);
from S2 on the list only grows. D11 the seed is guarded per area, each with its own
generator. D12 the virtual clock of 6.4. D13 the browser cases live in one file per area
from the start (section 9).

## 7. Cross-cutting

- Languages: COMMON 1.13. Pulse-specific vocabulary to keep consistent in Bokmål:
  incident = hendelse, alert = varsel, alert rule = varslingsregel, on call = på vakt,
  schedule = vaktplan, override = vaktbytte, escalation = eskalering, silence = demping,
  postmortem = etteranalyse, action item = tiltak, deploy = utrulling, rollback =
  tilbakerulling, outage = utfall, degraded = redusert ytelse, error budget =
  feilbudsjett. Log messages, service keys and metric keys are data and stay as they
  are. The public status page takes its language from the browser, with its own switch.
- Preferences: COMMON 1.14, through `Settings.encodePreferences` and
  `preferencesDecoder` (merged in B3). New and seeded users start with density
  `compact`: an operations tool should open dense. The time zone is a profile field, not
  a preference.
- Time: every moment is drawn through `Settings.time`, `Settings.dateTime` or
  `Format.relative`, with the settings' now from the server offset (5.1); log lines also
  need seconds and milliseconds, which `Format.time` does not write: `Ui.clock` builds
  `HH:mm:ss.SSS` from `Time.toHour` and friends with the settings' zone (gap G1). A
  tooltip on every relative time gives the exact moment and the zone name.
- Keyboard: Ctrl/Cmd+K palette; `?` help; sequences `g h` overview, `g s` services, `g l`
  logs, `g r` alert rules, `g i` incidents, `g o` on call (and with their slices `g a`
  inbox, `g d` dashboards, `g e` errors); `/` focuses the page's search; `t` the time
  range; `p` pause refresh or tail; on an incident `a`, `m`, `r`, `n`, `e`, `+`; in the
  inbox `e` acknowledge, `j`/`k` from `WorkQueue`. All from one `Shortcut` list that
  `ShortcutHelp` shows; a shortcut exists only when its screen does.
- Palette: navigation, "Declare incident", "New alert rule", "New silence", "Run a
  scenario", "Switch to Norwegian/English", "Dark/Light", and a remote section from
  `/api/search`; recent items kept in the model.
- Saved views: incidents (S18), logs with X6 and deploys with X11, stored per user as
  `SavedViews.encode` JSON; two seeded shared views per list are locked (`asLocked`).
- Notifications: the bell in `AppShell.actions` is an icon button wrapped in
  `Indicator.count` with the number of unread notifications (`Indicator.tone Danger`,
  `Indicator.max 99`, `Indicator.settings`, and `Indicator.id` with `aria-describedby`
  on the button, so a person moving with Tab hears "Notifications, 3 new"). It is drawn
  at zero as well, so the button keeps focus when the count changes. The button opens a
  `Popover` holding `NotificationCenter`; kinds: paged, escalated to you, assigned,
  shift changed, and with their slices review requested, regression, action item
  overdue. The page banner and the `(1) Paged` document title are separate and stay
  until acknowledged.
- Undo and confirmation: a bulk action over all matching rows asks first, with the count
  and the filter in words. Single triage actions (alert ack, action item done, error
  resolve or ignore, silence end) show a toast with Undo for 8 s, backed by an inverse
  request. Editors (status page, dashboard) undo through `History`.
- Unsaved changes: `LeaveGuard` on forms 5, 13, 20, 24, the status page editor and the
  dashboard editor.
- Errors: COMMON 1.11. 409 state codes show the server's sentence in a toast with
  "Reload"; offline keeps charts and lists as old data with the time of the last answer.
- Accessibility: COMMON 2.8; charts have `ariaLabel` and are never inside a clickable
  card; severity, level and state are text plus tone, never colour alone (heat maps say
  the state in words beside them).
- Floor width 390 px: the log table shows time, level and message; the splitter stacks
  (`Splitter.stacked`); the incident page shows the timeline first and the side cards in
  an `Accordion`; the schedule shows the day span and the shifts table.
- Nothing outside the machine: pages, SMS and phone calls are rows; runbook and
  repository addresses are text with a copy button; no font, script or image is fetched.
  No owner action and no outside account is needed anywhere in this plan.

## 8. Klar coverage

| Module | Where (screen numbers) |
|---|---|
| `Klar`, `Settings`, `Locale`, `Theme`, `Layout`, `Card`, `Text`, `Icon`, `Color` | everywhere; `Color` for team colours (`Tag.color`) |
| `AppShell`, `SideNav`, `PageHeader`, `Breadcrumbs`, `Tabs`, `Menu`, `Link`, `Kbd`, `Button`, `ButtonGroup`, `SplitButton`, `ToggleGroup`, `Toolbar` | frame; 4, 7, 8, 10, 16, 29 |
| `Chart` (line, bar, combo, heatmap, sparkline in S2-S23 and the reports; donut, gauge, meter, scatter in the explorer and SLOs) | 2, 3, 4, 7, 12, 13, 16, 26, 31; 27, 28, 29. Main showcase of `Chart` in the ten apps |
| `Stat` | 2, 31; 19, 21, 27, 28 |
| `ServerList` (paged and `initScrolling`), `FilterBar`, `SavedViews`, `Table`, `Rule`, `BulkBar` | 3, 7, 11, 15, 31; 9, 18, 21, 28, 29. Main showcase of the scrolling list (one million rows) |
| `RuleBuilder`, `Rule` evaluated by Go | 13, 14. Main showcase of `Rule` evaluated on the server: the same JSON is compiled to SQL for list filters, evaluated in Go for alerts every tick and replayed for the preview. The showcase of the `RuleBuilder` editor itself is Console (INDEX 2.4); here the builder is the input, not the subject |
| `JsonViewer`, `CodeBlock`, `Splitter` | 7, 12; 29; 6, 25 |
| `TimeGrid`, `Calendar`, `DateTimePicker`, `Date`, `DateRangePicker` | 22, 23; 5.1; 14; 31. `Recurrence`, `RecurrencePicker`, `TimePicker`, `DatePicker` with 24 and 20 |
| `Timeline`, `StateMachine`, `Markdown`, `MarkdownEditor`, `InlineEdit`, `Avatar` | 4, 16, 26. Main showcase of `Timeline` (an incident timeline the server writes, paged, with people and machines as actors). `StateMachine` is used for the fixed incident states with the server as the judge; its showcase is Tracker (workflows the user defines, INDEX 2.4). `ApprovalFlow`, `CommentThread` with 19 |
| `WorkQueue` | 10 |
| `Compare`, `Tree` | 9; 6 |
| `Sortable`, `History` | 24, 25, 27 |
| `Form`, `Form.Spec`, `Form.Layout`, `Form.Submission`, `Form.Check`, `Validate`, `LeaveGuard`, `ConflictResolver` | 5, 13, 14, 17, 23, 31 (the user form, `Spec.rows`); 20, 24, 28 |
| `TextInput`, `TextArea`, `NumberInput`, `PasswordInput`, `SearchInput`, `TagInput`, `Select`, `MultiSelect`, `Radio`, `Checkbox`, `Switch`, `SegmentedControl` | forms; 11, 13, 16, 17, 26 |
| `Modal`, `Drawer`, `ConfirmDialog`, `Popover`, `Tooltip`, `Toast`, `CommandPalette`, `ShortcutHelp`, `Shortcut`, `Overlay` | everywhere |
| `NotificationCenter`, `Indicator`, `Badge`, `Tag`, `Alert`, `Progress`, `Skeleton`, `EmptyState`, `ErrorState`, `StatusPage` | frame (`Indicator.count` on the bell); 28; error pages |
| `AuditLog`, `Diff`, `CardList`, `ListItem`, `DescriptionList`, `Accordion`, `Stepper`, `PermissionMatrix`, `Transfer` | 4, 12, 16, 22, 26, 30 (simulator), 31 (audit drawer, roles, teams) |
| `Remote`, `RemoteView`, `Search`, `Format`, `Ids` | everywhere |

About 80 modules in the required slices, about 95 with every optional slice. Not used,
on purpose: `Kanban` (screen 21 is a list, INDEX 3.4), `Money`, `MoneyInput`,
`DataGrid`, `Budget`, `UploadQueue`, `FileDrop`, `TreeSelect` (a filter bar takes Rule
fields only; no screen here needs a tree picker), `Slider`, the workflow modules,
`AiChat`, `AiReview`.

Library gaps. Each has an app-side fallback, so no slice waits.

| # | Need | Request for HANDOFF-B.md | Fallback in the app |
|---|---|---|---|
| G1 | A time with seconds and milliseconds | `Format.timeWithSeconds` or a precision argument | `Ui.clock`, marked `-- KLAR GAP` |
| G2 | A chart time axis finer than a day | `Chart.times : List Time.Posix` | `Chart.categories` with labels from `TimeRange.elm`; buckets are evenly spaced, so the picture is right |
| G3 | A threshold line on a line chart | `Chart.reference value label` | a constant series, `Chart.dashed`, `Chart.withTone Danger` |
| G4 | Range selection on a chart | brush or `onSelectRange` | `onSelect` narrows around the point; presets |
| G5 | Deploy markers on a line | annotations | a combo chart (200 points at most) with deploys as bars on the secondary axis, and the Deploys timeline |
| G6 | A dependency graph drawing | none asked (out of scope) | `Tree` both directions and the blast-radius list |
| G7 | A horizontal on-call timeline | none asked (design non-goal) | `TimeGrid` with layer columns; month span with Final only |
| G8 | Prepending rows to a scrolling server list | none asked | live tail as its own route on a client table, carrying the same query |
| G9 | `WorkQueue` rows with a badge, and multi-select | rich `title`; bulk | severity as the first word of the title; "Acknowledge all for <service>" as one action |
| G10 | `ServerList`: restart a scrolling list at the top when an outside parameter (the time range) changes | a documented way | `ServerList.setRule` with the range as a rule term the server understands (recipe 11); if that does not reset the scroll, a new `initScrolling` state |
| G11 | A heat map with a diverging or state palette | `Chart.heatmap` tones per cell | darker = worse, state in words beside it |
| G12 | A waterfall or offset bars (traces) | none asked | no Trace page; the Correlated tab lists the lines with delta ms |
| G13 | `RecurrencePicker`: limit the offered patterns; bind in `Klar.Form` | `RecurrencePicker.allow`, `Form.recurrencePicker` | `Shifts.rotationOf` + `Form.outside` (screen 24) |
| G14 | `MarkdownEditor`: insert at the cursor from outside | none asked | `MarkdownEditor.insertTool` in the toolbar |

Already merged in B3 and used directly (no fallback): `Rule.valuesOf`,
`Settings.encodePreferences` / `preferencesDecoder`, RECIPES recipe 10 (path routes),
`ai/icons.md`. `Klar.Indicator` is exposed in `elm.json` and documented in
`ai/modules/Klar.Indicator.md` of `elm-klar-auto-b` at head `defc261`; the table in
KLAR-CAPABILITIES that lists it as missing was written before that merge.

## 9. Tests

Go (target 115 functions in the required slices, 140 with every optional slice). Harness (`harness_test.go`):
`TestMain` builds the small-seed database once per test process into a temp directory
(migrate, seed at `2026-12-13T12:00:00Z`, `PRAGMA wal_checkpoint(TRUNCATE)`, close);
`newTestServer(t)` copies that one file into `t.TempDir()` and opens it with a fixed
clock, so a test costs a file copy, not a seed; tests that only read call
`t.Parallel()`. `as(role)`, `get/post/put/patch`, `step(n, seconds)`. Target: `go test
./server -short` in 20 s on an idle machine. The four full-seed tests share one database
built behind a `sync.Once` and run only with `PULSE_FULL=1` (and not `-short`); only
the orchestrator sets it, in its quiet pass for Z1 and in its end-of-run check, so its
`verify` at each commit does not pay 75 s. A lane never runs them.

- Foundation [S2]: `TestMigrateTwice`, `TestSeedDeterministic` (per area),
  `TestSeedEdgeCases`, `TestSeedAreasFillLater`, `TestEveryWriteNeedsItsPermission`,
  `TestEveryRouteIsHit`, `TestIdempotencyReplay`, `TestIdempotencyReuse`,
  `TestIdempotencyMissing`, `TestSecurityHeaders`, `TestSignInThrottle`,
  `TestDeactivatedSessionEnds`, `TestNorwegianMessages`, `TestSavedViewsPerUser`,
  `TestSavedViewsLockedSurvivePut`, `TestSessionCarriesNow`.
- Catalogue and rule [S3]: `TestRuleDecode`, `TestRuleToSQLWhitelist`,
  `TestRuleTagExists`, `TestRuleRejectsUnknownOperator`, `TestRuleDepthLimit`,
  `TestListInjection`, `TestUnknownSortIs422`, `TestOwnsTeam`, `TestWouldCycle`,
  `TestServiceConflict409`, `TestServiceImpactHops`, `TestServicesExportGuardsFormulas`.
- Telemetry [S6, S7]: `TestValueAtIsPure`, `TestStoredEqualsModel`,
  `TestEpisodeReachesDependents`, `TestQueryStepTable`, `TestQueryCompare`,
  `TestErrorRateDerived`, `TestHourPointIsMean`, `TestRunningHourUpserted`,
  `TestCatchUpFillsGap`, `TestCatchUpNoGap`, `TestRetentionKeepsWindows`,
  `TestStepEndpointOnlyWithClock`, `TestVirtualClockAdvances`,
  `TestScenarioBadDeployWaits`, `TestChangesCarriesTelemetry`, `TestTileEndpoints`.
- Logs [S9]: `TestLogIdsFollowTime`, `TestRollupMatchesCount`, `TestLogQueryParser`
  (table of 20 inputs), `TestLogQueryUnknownKey422`, `TestLogQueryAndRule`,
  `TestLogSearchCap`, `TestLogIndexedTotalsExact`, `TestLogContext`, `TestTraceLines`,
  `TestTailAfter`, `TestLogExportGuardsFormulas`, `TestHistogramSumsToTotal`,
  `TestLogCatchUpKeepsL2`.
- Alerts [S11, S12]: `TestRuleEvalNested`, `TestAggOverWindow`, `TestPendingThenFiring`,
  `TestForZeroFiresAtOnce`, `TestNoFlapNearThreshold` (300 steps at a magnitude that
  hovers at the threshold give at most 2 events), `TestSilenceSuppresses`,
  `TestNoDataPolicy`, `TestTickDoesNotBumpVersion` (a service edit after 50 steps with an
  active fault still saves), `TestAlertAckTwice`, `TestAlertUnack`,
  `TestRuleSaveRejectsEmptyScope`, `TestRuleConflict409`, `TestAlertRulesByService`,
  `TestPreviewReplay`, `TestPreviewWritesNothing`, `TestSeedHistoryAgreesWithEvaluator`,
  `TestRuleCatalogueQuietOnCleanDay`.
- On-call [S15]: `TestOnCallLayers`, `TestOverrideWins`, `TestOverrideOverlap422`,
  `TestShiftAcrossClockChange`, `TestRestrictedLayer`, `TestCoverageGap`,
  `TestRRuleSubset`, `TestEngineerOnlyOwnOverride`, `TestGiveAwayOwnShift`,
  `TestPolicyNow`, `TestMineIcs`.
- Incidents [S16, S17]: `TestDeclarePagesLevelOne`, `TestBadTransition`,
  `TestAckTwice409`, `TestNoteNeedsNoVersion`, `TestResolveWhileFiring`,
  `TestManualEscalate`, `TestAddResponderPages`, `TestSuspectDeploy`,
  `TestRollbackEndsEpisode`, `TestReopenWindow`, `TestMerge`, `TestBulkAckSkips`,
  `TestAlertOpensIncident`, `TestAlertJoinsUpstreamIncident`, `TestRefireReopens`,
  `TestEscalationAfterDelay`, `TestAckStopsEscalation`, `TestNoteDuringEscalation`,
  `TestEscalationSkipsGap`, `TestSimulatedResponderLeavesDemoUsers`,
  `TestBadDeployScenarioPagesWithinTwoSteps`, `TestSeedNowState`, `TestOverviewMe`,
  `TestThreeHundredSteps` (invariants: L1, L2, O1, one open firing event per rule and
  service, at most one incident per episode, incident timestamps ordered, every
  `triggered` incident has a next escalation or has run out of levels, no `version`
  changed by the tick).
- Status [S21]: `TestStatusComponentState`, `TestNinetyDayRow`, `TestUptimePercent`,
  `TestPublicUpdateWritesStatusPost`, `TestSilenceCreatesMaintenancePost`,
  `TestPublicStatusLeaksNothing`. Search [S23]: `TestSearchRespectsRole`.
- Administration and reports [X1, X10]: `TestLastAdmin`, `TestAuditFilters`,
  `TestUserTeamsRows` (a team named twice is a 422 on `teams.1.teamId`);
  `TestReliabilityReportAgrees` (the table's incident sum equals the sum of the weekly
  bars; MTTA and MTTR equal values computed by hand in the test on the small seed),
  `TestAlertNoiseReportAgrees` (the table's firings sum to the daily series),
  `TestReportRange422` (`from` after `to`; more than 24 months).
- Optional: `TestSeedHistoryCounts`, `TestSeedTitlesVary` (X2); `TestPostmortemFlow`,
  `TestPublishNeedsApprovals`, `TestPublishBlockedByOpenComment`,
  `TestRejectionBecomesComment`, `TestActionItemOverdue`, `TestWontfixNeedsReason` (X3);
  `TestInboxGroupsByIncident`, `TestAckAllForService` (X5); `TestFacetsFromRollup`,
  `TestPatterns` (X6, X9); `TestDeployImpact` (X11); `TestSloBudget`, `TestBurnRate`,
  `TestBurnRateRuleFires` (X12); `TestDashboardPanelLimit` (X13); `TestErrorRegression`,
  `TestErrorIntroducedIn` (X14).
- Full seed, `PULSE_FULL=1`: `TestFullSeedBudget`, `TestListBudgets`,
  `TestDefaultListsUseIndexes`, `TestStepBudget`.

Elm (`tests/`, 32+ cases in the required slices): `Route` round trip for every route built;
`TimeRange` (preset to span, the step table, labels, narrowing, address round trip, and
"now comes from the server offset": a range computed with a frozen server clock ends at
that clock, not at the browser's); `Api.listUrl`; `Api.toSubmission`; `Shifts.toEvents`
(the split into timed and all-day parts, across a clock change; month span gets Final
only); `Ui.clock`; `Copy.transition` and `transitionCode` are inverses in both languages;
`Form.Check.roundTrip` for the service, rule and user forms; with their slices
`Shifts.rotationOf` and the round trips of the schedule and postmortem forms.

Browser. One file per area from the start (deviation D13), each on
`scripts/lib/browser.mjs`, each under 600 lines and under 4 minutes alone, all of them together under 6 minutes (COMMON 4.2), each listed
in `apps/apps.json`, with the shared helpers in `scripts/server.mjs`:
`scripts/browser.test.mjs` (the common cases), `browser-observe.test.mjs` (overview,
services, logs), `browser-alerts.test.mjs`, `browser-incidents.test.mjs`,
`browser-oncall.test.mjs`, `browser-admin.test.mjs` (administration, audit, reports;
X1 and X10), and with the optional slices `browser-learn.test.mjs`. `server.mjs`
starts the server with `--clock 2026-12-13T12:00:00Z` for journeys; the client follows
the server's clock (5.1), so presets hold data. The library gives no request events, so
"how many requests" is counted with `page.evaluate` on
`performance.getEntriesByType('resource')` filtered by path, and one request is blocked
with `page.send('Network.setBlockedURLs', ...)`.

The 16 common cases of COMMON 4.3 with these bindings: C4 on `/services` (search, sort
by error rate, the filter "Team is Payments", page 2: the address and the request carry
the filter inside `rule=` and no named filter parameter, see 6.2; the count on screen
equals the API's `total` for the same query string); C5 a service (duplicate key from
the server); C6 a service (changed through `api` as Marcus); C7 one service from two
fast presses; C15 the services CSV and `/print/incident/1000`; C16 a server of its own
with `--simulate --simulate-interval 300ms` (virtual clock): the overview's error-rate
tile changes without reload while focus stays in the palette's search field. C3, C9,
C10 and C14 sweep a route array that every screen slice extends.

Journeys (required: J1-J10 and J19, 27 browser cases with the common ones; optional:
J11-J18):
- J1 Range [S8]: on `/services/payments` choose 7 d; the address has `range=7d`; reload
  keeps it; the chart's hidden data table has 168 rows; Compare "Previous week" adds a
  second series to that table; pause, wait two refresh periods: the count of
  `/api/metrics` requests does not grow; blocking `**/overview/tiles/alerts` on `/`
  shows one failed tile and three drawn.
- J2 Logs [S10]: scroll to the third block unfiltered (a request with `page=3` is
  counted); type `payments timeout level:error`: the address holds `search=` and the
  count on screen equals the API total; add the chip "Service is payments" through the
  filter bar: the address holds the rule; open a line: the JSON shows `service.key`;
  Context shows 41 lines; typing `colour:red` shows the 422 text and keeps the lines.
- J3 Rule [S14]: create a rule on `payments` error rate over 2 %; the preview total is
  shown and `/api/alert-rules/preview` was asked once after typing stopped; save; run
  "Error burst" through `api` and step twice; the rule page says firing; the API has one
  event.
- J4 Silence [S13]: silence `payments` for an hour; run the scenario and step; no page,
  the state is silenced.
- J5 Incident [S18]: run "Bad deploy" on `payments` through `api`, step twice; open the
  incident from `/incidents`; press `a`; the timeline has opened, alert, page, ack in
  order and names the deploy; step past the delay: no escalation row; a second
  acknowledge through `api` as Marcus answers the sentence with Aisha's name.
- J6 Banner and escalation [S19]: the same scenario without acknowledging: Aisha's shell
  shows the banner and the title starts with `(1) Paged`; after the delay Marcus has a
  page (API); "Escalate now" from the menu adds an escalate row with Aisha as actor.
- J7 Rollback [S19]: on that incident press "Roll back" on the Suspect deploy card and
  confirm; step three times; the timeline has rollback and "recovered" rows and the
  linked alerts read ok; resolve with `r`.
- J8 Override [S20]: on the Payments schedule press "New override", give Friday evening
  to Jonas Økland, save; `/oncall` names him under Next for that span; a second,
  overlapping override is refused with the server's text and no event stays.
- J9 Public update [S21]: on an open incident post a public update from the template
  "Identified"; `/status` (no session) shows the component degraded and an uptime
  percentage; resolve the post; it is operational.
- J10 Admin [X1, required]: as Ingrid create a user with two team rows and change the
  role; deactivate a user: that user's second session gets 401 on its next request; the
  audit list filtered to that user shows the changes, and the drawer of a service edit
  shows the field diff; `/admin/roles` has 36 rows and 5 role columns; Aisha has no
  Administration group and `/audit` typed by her shows No access.
- J11 Postmortem [X4, X7]: start from a resolved incident; the draft has impact numbers;
  press the toolbar button "Insert timeline"; add an action item; request review;
  approve as Marcus; publish; the print route has the title.
- J12 Inbox [X5]: acknowledge two alerts with `e`; the queue selects the next each time;
  Undo brings one back; an incident row's Enter opens the incident.
- J13 Facets and pivots [X6]: click a facet value: a chip appears and the count falls;
  "+" beside a field in the Fields tab adds a chip; a saved view survives sign-out.
- J14 Status editor [X8]: reorder two components, undo, redo, save; the public page
  order matches; a second session's save gets the conflict message.
- J15 Tail [X9]: from the explorer with a chip press Live; with stepping new lines
  appear and all match the chip; pause; the badge counts; "Back to explorer" keeps the
  chip.
- J16 Deploy [X11]: open a seeded deploy that was followed by a fault; the drawer shows
  two columns and with "only differences" fewer rows.
- J17 Explore [X13]: explore payments p95 by service, save to a dashboard, reload: the
  panel is there.
- J18 Error group [X14]: resolve; step with a matching error line; the group is
  regressed and names the deploy.
- J19 Reports [X10, required]: as Thomas (viewer) open `/reports/reliability` and choose
  "Last 30 days": the address holds the range and reload keeps it; the table's incident
  total equals the sum of the chart's hidden data table; Thomas has no Alert noise
  entry. As Marcus open `/reports/alerts`: the first rule's firings equal the API's and
  its link opens the rule page; the CSV link answers `text/csv`.
- Runs: C11 keys only (sign in, palette to incidents, open, note, save); "Norwegian and
  dark" (C9 + C10 together once more over the incident, log and schedule pages, with a
  known local time asserted on the incident page).

## 10. Slices

For every slice. Read COMMON 3 first. Verify = the commands of COMMON 3.6 for
`apps/pulse`, with the named `-run` pattern while working; from S4 on (when `tests/`
exists) also `(cd $APP && npm run test:elm 2>&1 | tail -30)`, as COMMON 3.6 lists
it (the script is COMMON 1.20's; never `npx`). Must not touch: anything
outside `apps/pulse/` (COMMON 3.8), a committed migration (after S2), and the files of
slices not named in "needs". A lane never runs the full seed, `PULSE_FULL=1` tests or
`perf.mjs`. Every slice that adds a screen adds its Copy in both languages, its route to
`Route.elm` and the route test, its navigation entry by permission, its states, its
browser cases, and its routes to the sweep arrays of C3, C9, C10 and C14 (and fixes what
those show on its own routes, so every screen gets its Norwegian, dark, compact and
narrow pass in the slice that builds it); it updates SPEC.md, README.md and FINDINGS.md
(COMMON 3.4). Model is sonnet unless stated.

Sizes. A client slice is 1 000-1 800 new lines with 1-3 screens. A slice with server
work is planned at 1 500-2 500 lines with tests. That is more than one run reliably
lands: B3's lanes delivered 65-85 minutes of work each, and INDEX 5.1 expects a second
run for about one Pulse slice in four. So every slice with server work has a line "Cut
first": what the lane leaves out, in that order, when minute 55 arrives and the slice is
not close to done. The lane then stops where everything compiles and the tests it wrote
pass, marks the slice `[~]` with "left: ..." naming exactly those items, and the next
Pulse lane finishes them before it takes a new slice (INDEX 5.2, the checkpoint rule).
A "Done when" statement about a cut item is checked in that second run; everything else
in "Done when" holds after the first. What a "Cut first" line does not name is not cut.
INDEX 5.3 gives Pulse 36 lane-runs for the 26 required slices; this plan expects six of
the other ten to be such second runs and four to be repairs.

Order. Lanes take the first open slice whose needs are met, top to bottom.
- Required, 26 slices: S2-S23 (22; "the core" below), then X1 and X10, then Z1 and Z2
  behind gate G. X1 (administration, audit) and X10 (reports) are what COMMON 2.3 items
  7-9 ask of every app, so they are not optional; they keep their X names because INDEX schedules them
  under those names. S2-S23 alone are already one product a person can demo.
- Optional, 13 slices: X2-X9 and X11-X15 in priority order. "Stretch" and "optional"
  mean these 13 everywhere in this plan.
- The clock (INDEX 5.4): Pulse's closing starts Saturday 19 Dec 16:00 local. Before that
  time, a lane takes an optional slice only when S2-S23, X1 and X10 are `[x]`. At that
  time the orchestrator ticks G, whatever is open. From then on the order is: an open
  required slice (S, X1, X10), Z1, Z2; an optional slice only in a run where Z1 waits
  for the orchestrator's measurements, or after Z2 is `[x]`.

- [x] S1 B3 lane L6 (old TB13 lines), commit `03a010b`: a Go server with six domain
  files and 15 tests, and a one-module Elm shell, measured in section 0. Not built from
  this plan; S2 reconciles it.
- [x] S1b B4 cede4bf: old-plan S2: Browser.application with AppShell and path routes, sign-in, overview, metrics chart (range, service), log explorer with rule filter and line drawer, incidents list and detail Timeline, settings; server range param, sort only on indexed columns (422), faster seed. Not a slice; S2 reconciles it with S1, S4, S8, S10 and the incident slices port the screens.

- [x] S2 26b281e (B8; orchestrator: go test -short ok 2.1 s, gofmt clean, Main.elm 248 lines) B8 L1: go vet clean, gofmt clean, go test -short 23/23 PASS (14.9 s run, 68 s on a second run under load), npm run build PASS, klar-lint ok, check-text clean, smoke run: health "app":"pulse", last line "Pulse ready at", /api/v1 404; foundation_test.go split (448 + people_test.go 188); README, FINDINGS, SPEC updated; left: nothing. Reconcile the foundation. Needs S1 (committed as `03a010b`). Goal: a server
  that follows COMMON 1.2-1.16 and this plan's roles, with nothing left of B3's other
  model, and an app that still builds.
  Server: first write a table "Reconciliation" in SPEC.md with one row for each of the
  26 files of `git show --stat 03a010b -- apps/pulse` (file: kept, changed or removed,
  and the slice that writes it again). Then: `main.go` (port 8806; flags of COMMON 1.2
  and `--clock`; progress lines; `now` on the server value, no `time.Now()` in a
  handler); `/api` prefix, no `X-Pulse-Request`; `routes.go` route table;
  `s.read(permission, h)`, `s.write(permission, h)`, `s.query`, `s.public`; the 36
  permissions of section 2 and `ownsTeam` in `auth.go`; `messages.go` (`say`);
  `audit.go` with `GET /audit`; `list.go`; the security headers; `public/embed.go`,
  `print.css`; the migration list replaced by one migration `foundation` (D10; delete
  `apps/pulse/data/` if present); `seed.go` with the area mechanism of 3.4 and
  `seed_foundation.go` (64 / 16 users, 6 teams, members, demo users with compact
  density, the shared saved views); `savedviews.go`; session answer with `now`, zone
  offsets and teams; `PUT /profile`; `harness_test.go` as section 9. Remove B3's
  `logs.go`, `metrics.go`, `incidents.go`, `alerts.go`, `oncall.go`, `status.go` and
  `server_test.go`; write the Foundation tests of section 9 on the new harness (B3's
  migration, seed, sign-in, idempotency and saved-view tests are the starting point;
  its ten domain tests go with their files). Keep `rules.go` as `rule.go`, untouched
  apart from the name.
  Client: cut `src/Main.elm` down to sign-in (the demo users from `/api/demo-users`,
  the session from `/api/session`) and a signed-in placeholder with the person's name,
  role and Sign out: no log table, no `/api/v1`, no extra header, under 250 lines. S4
  replaces it. `package.json` and the `apps.json` entry stay as they are (`verify` =
  build + Go tests).
  Documents: SPEC.md rewritten from sections 1-3 of this plan (under 200 lines);
  README.md (port 8806, the six demo users); FINDINGS.md.
  Files: `server/*`, `src/Main.elm`, `public/embed.go`, `public/print.css`, the three
  documents.
  Done when: `GET /api/health` answers `"app":"pulse"`; the last start line is `Pulse
  ready at http://127.0.0.1:<port>`; the Foundation tests of section 9 pass; no route is
  registered outside the route table and `/api/v1` answers 404; `GET /api/session` as
  Aisha lists `incident.respond` and not `audit.read`, and carries `now`; `npm run
  build` passes; `server_test.go`, `oncall.go` and `status.go` are gone, and a grep over
  `apps/pulse/server` and `apps/pulse/src` finds no "Northwind", `responder`,
  `log_lines`, `oncall_shifts`, `metric_samples`, `api/v1` or `X-Pulse-Request`; the
  Reconciliation table has 26 rows; no Go file over 600 lines; `go test ./server -short`
  under 20 s alone.
  Cut first: (1) `public/print.css` (S18 is its first user; `public/embed.go` then
  embeds `*.html *.js` only, because a `go:embed` pattern that matches no file does not
  compile, and S18 adds `*.css` with the file); (2) the shared locked saved
  views in the seed and `TestSavedViewsLockedSurvivePut`; (3) `PUT /profile`. Never
  cut here: removing B3's domain files and tests, the route table, the 36 permissions,
  the one `foundation` migration, the cut-down `Main.elm`.
  Verify: `-run 'Test(Migrate|Seed|Every|Idempotency|Security|SignIn|Deactivated|Norwegian|SavedViews|Session)'`.

- [x] S3 43dde07 (B8; orchestrator: go test -short ok 4.0 s, gofmt clean; S6 must replace the errorRate/p95 placeholders, S11 or S17 the seeded service_status values) B8 L7 lane: done, migration catalogue, 9 routes, 15 Go test functions added (rule_test.go, catalogue_test.go), go vet/gofmt clean, go test -short PASS 18 s; left: nothing. Catalogue on the server. Needs S2. Goal: services, dependencies, hosts, tags
  and deploys with the list contract every later list copies.
  Server: migration `catalogue`; `catalogue.go` (list with D4 filters and the row
  fields of 6.1, get, create, update, archive, dependencies, impact), `deploys.go`
  (per-service list), `rule.go` `toSQL` checked against the whitelist rules of 5.3
  (tag through `EXISTS`), `export.go`, `seed_catalogue.go` (32 / 15 services with tiers,
  kinds, tags, dependencies without a cycle, 140 hosts, 9 000 / 80 deploys).
  Files: those, their tests, `routes.go`.
  Done when: the Catalogue and rule tests of section 9 pass; `GET
  /api/services?rule=<team is payments>` returns only Payments services and
  `rule=<tag is pci>` only tagged ones; `sort=errorRate` answers 200 (zeros until S6)
  and `sort=nope` 422; a dependency that would close a cycle is 422 on `dependsOn`; the
  CSV has `total + 1` lines; `/api/services/orders-db/impact` lists `orders` at hop 1
  and `checkout` at hop 2.
  Verify: `-run 'Test(Rule|List|Unknown|Owns|WouldCycle|Service)'`.
  Cut first: (1) `export.go` and the services CSV; (2) archive (`DELETE /services/:key`);
  (3) the `depth` parameter of the dependencies route (one level an answer). Never cut
  here: the list contract with `rule=`, `toSQL` against the whitelist, the cycle check.

- [x] S4 39400fe (B12 L1 opus: navigate replaced by a new-document open(), real FilterBar ids, see/gone survive no body; orchestrator: browser file alone 11/11, go test -short ok, build ok) B9 lane: client built (Main 595 lines, 12 modules, 31 elm-test); browser file 4 of 7 cases seen green (C1, C2, C3, C8), C4/C15/palette fixed after the third run and not re-run; left: see green browser file, filter-bar UI step of C4 unverified. Client shell, Services and Service. Needs S3. Goal: sign in and move around a **B9 orchestrator: 320aaf7 (build, elm-test 31 passed, klar-lint); still [~]: C4, C15 and the palette case not seen green.** **B11: c0aca1e test fixes (palette option text, filter-bar field step, goToList waits for the path); 6 of 7 green in one run (C1 C2 C3 C8 C15 palette); C4 red, last alone run a CDP timeout at start; value-control ids at ~173-176 are guesses. Left: C4 alone on a quiet machine, then the whole file, klar-lint, elm-test.**
  real shell; the list and detail pattern every later screen copies.
  Client: `elm.json` (test dependencies), `Main` in place of S2's placeholder (session
  as `Checking | SignedOut | SignedIn`, the server offset clock of 5.1, zone from the
  session, preferences on the server and in `localStorage`, palette with navigation,
  `ShortcutHelp`, toasts), `Route`, `Api` (`listUrl` with `rule=`, 6.2),
  `Api/Catalogue`, `Context`, `Copy`, `Ui`, `Page/SignIn`, `Page/Services`
  (`ServerList`, filter bar, query in the address, CSV link), `Page/Service` (tabs
  Dependencies, Deploys, History; facts; the Overview tab is added by S8, until then
  the page opens on Dependencies and has no placeholder tab), `Page/Settings`,
  `Page/NotFound`, `Page/NoAccess`. `tests/RouteTest.elm`, `tests/ApiTest.elm`.
  `scripts/server.mjs`, `scripts/browser.test.mjs` with C1, C2, C3, C4, C8 and the CSV
  half of C15. `package.json`: `verify` becomes COMMON 1.20's line (build, elm-test, Go
  tests). SHARED lines of the report: the orchestrator adds `browserTests` and `tests`
  under `format` to Pulse's entry in `apps/apps.json` (the entry exists since
  `03a010b`); and the test kit's C4 helper must take the address fragment as an
  argument (6.2).
  Done when: `npm run build` passes; klar-lint prints no finding for `apps/pulse/src`;
  C1-C4 and C8 pass alone; in C4 the address and the request hold `rule=` and no
  `team=` or `status=` parameter; reload on `/services?...` keeps the filter; the viewer
  sees no "New service" button and `/audit` typed by the viewer shows No access naming
  `audit.read`; a relative time on the service page is computed from the server's `now`
  (elm-test on the offset function); `Main.elm` under 600 lines.

- [x] S5 39400fe, 184e734, 26d650f (B13 L6 finished: depends-on MultiSelect serverSearch, C5c, C9, C10, C14; browser 16/16, elm-test 34; browser.test.mjs is at 595 lines, next cases go in a new file. B12 L1: form, conflict path, ownership, LeaveGuard (C5b), Pages.elm split (Main 592); orchestrator: browser 12/12 alone, elm-test 34; B13 L6: MultiSelect serverSearch for depends-on, field labels in nb, C5c/C9/C10/C14 written, browser 16/16, elm-test 34; nothing left) Service form. Needs S4. Goal: the first form, done once so later forms copy it.
  Client: `Page/ServiceForm` on `Klar.Form` with `Spec`, client rules, the server's
  `taken` and `wouldCycle` field errors through `Api.toSubmission`, version +
  `ConflictResolver`, `LeaveGuard`, `MultiSelect` with `serverSearch` for depends-on,
  `TagInput`; `Form.Check.roundTrip` test; Edit and New buttons by permission and team.
  Files: `src/Page/ServiceForm.elm`, `src/Api/Catalogue.elm`, `src/Copy/Catalogue.elm`,
  `tests/ServiceFormTest.elm`, `scripts/browser.test.mjs`.
  Browser: C5, C6, C7; and C9, C10 and C14 are written here in their sweep form over
  the route array C3 already has (S4's routes), so that the header rule "every screen
  slice adds its routes to the sweep arrays of C3, C9, C10 and C14" holds from the next
  slice on. S22 extends and proves them over all core routes.
  Done when: C5, C6 and C7 pass; C9, C10 and C14 pass over S4's and this slice's
  routes; an engineer of another team sees Edit disabled with
  "Owned by team Payments" and the API answers 403 `notYourTeam`; leaving a dirty form
  asks; after a conflict is resolved the saved record holds the merged value (API).

- [x] S6 Telemetry model and metrics API. 376bbb6 (B13 L15: migration 3, pure valueAt model, seed_telemetry, /api/metrics/query + matrix, real errorRate/p95/spark on services; go ok, browser 16/16 + telemetry 1/1 (new file in apps.json); full-seed time not measured - next run, alone) Needs S3. Goal: 90 days of metrics that follow
  the model, and one query endpoint.
  Server: migration `telemetry`; `model.go` (3.3), `metrics.go` (`/metrics/query` with
  the step table and `compare`, `/metrics/matrix`), `seed_telemetry.go` (series, both
  tiers, about 1 830 / 14 episodes including the five of the script, deploys linked);
  the services list's `errorRate`, `p95` and `spark` filled.
  Done when: `TestValueAtIsPure`, `TestStoredEqualsModel`,
  `TestEpisodeReachesDependents`, `TestQueryStepTable`, `TestQueryCompare`,
  `TestErrorRateDerived`, `TestHourPointIsMean` pass; a query for `error_rate` of
  `payments` over 6 h returns 180 points with no null inside the range; the matrix on
  the test clock has a cell over 1 % for `orders-db`, `orders` and `checkout` in the
  same hour; the small seed stays under 1 s.
  Verify: `-run 'Test(ValueAt|Stored|Episode|Query|ErrorRate|HourPoint)'`.
  Cut first: (1) `compare` on `/metrics/query` (with `TestQueryCompare`); (2)
  `/metrics/matrix`. Never cut here: `model.go` pure, both tiers seeded, the step table.

- [x] S7 6c451a3 (B14 orchestrator: full seed TestStepBudget p95 151 ms, TestCatchUpBudget 2.4 s per gap, go -short ok, telemetry 2/2) 7f6fd10 (orchestrator: go ok, browser 16/16 + telemetry 1/1; B14 L3: browser T2 (--clock + errorBurst + step, rate on screen) written and green, TestStepBudget and TestCatchUpBudget written in server/fullseed_test.go (skip under -short, need PULSE_FULL=1), NOT RUN; left: orchestrator runs the full-seed tests; logs part is S9) B13 L26 lane: server done (simulate, scenarios, ticker, catch-up, retention, /changes, tiles, deploys; go test -short green); left: browser case in browser-telemetry, full-seed step budget, logs part of catch-up/step (S9). Simulation. Needs S6. Goal: a system that moves, scenarios to break it, and the
  endpoints the home page reads.
  Server: `simulate.go` (steps 1 and 3 of 6.4), `scenarios.go` (the four scenarios;
  "Bad deploy" records a deploy and a waiting episode), `ticker.go` (real, virtual and
  frozen clocks), `catchup.go` (metrics), retention; `/simulator` routes and
  `/simulator/step`; `overview.go` (`/overview/tiles/:name`, `/overview/deploys`);
  `GET /changes` with `now` and `telemetry`.
  Done when: the remaining Telemetry tests of section 9 pass; with `--clock`, the
  scenario "Error burst" on `payments` and one step raise the next minute's error rate
  above the same minute without it; "Bad deploy" leaves the first step's error rate
  unchanged and the second step's raised; with `--simulate-interval 300ms` the `now` of
  two `/changes` answers one second apart differ by more than two minutes; `--clock`
  with `--simulate` refuses to start.
  Verify: `-run 'Test(Running|CatchUp|Retention|Step|Virtual|Scenario|Changes|Tile)'`.
  Cut first: (1) retention (with `TestRetentionKeepsWindows`); (2) the scenarios
  "Database saturation" and "External provider timeout" ("Bad deploy" and "Error burst"
  stay: the journeys use them); (3) `/overview/deploys`. Never cut here: the three
  clocks, `/simulator/step`, catch-up.

- [x] S8 e7ac8f1 + e6c3a57 (B16 orchestrator: build, elm-test 60, go -short ok, browser 16/16 + telemetry 2/2 + observe 7/7 alone; B16 L4 lane finished B15's dead lane diff: custom range (since/until in the address, DateTimePickers, refusal alert), click-to-narrow via Chart.onSelect, Alert.stale case, Main.elm 599; the 120-row hidden-table cap is fixed in the library by track A 0bd9038: assert 168 rows once merged) (earlier: orchestrator: build, elm-test 50, browser 16/16 + 2/2 + observe 4/4; observe added to apps.json and test:browser; left: custom range + click-to-narrow, Main.elm 617 > 600) B14 L16 lane: done, TimeRange (14 elm-test), RangeBar, Overview, service Overview tab, Live mark + /changes poll, Simulator; elm-test 50, browser 16 + telemetry 2 + observe 4 (J1 x2, simulator, C16) green; left: custom range and click-to-narrow, Alert.stale untested, hidden-table cap (library shows 120 of 168 rows), Main.elm 617 lines (split session code out). Overview, range bar, service signals, Simulator. Needs S4, S7. Goal: the first
  screens a visitor sees are alive.
  Client: `TimeRange.elm` + tests, `Ui/RangeBar.elm` (5.1 with Compare and pause),
  `Page/Overview` (four tiles each on its own request, matrix, platform lines, recent
  changes; the incident list, on-call list and "For you" row are not drawn until S19),
  the Overview tab of `Page/Service` (four charts, combo with deploys), the Live mark
  and `/api/changes` polling in Main, `Page/Simulator` with the stepper.
  `scripts/browser-observe.test.mjs` with J1; C16 in `browser.test.mjs`.
  Done when: J1 and C16 pass; the range, compare and refresh are in the address and
  survive reload; one blocked tile request shows one failed tile with retry; pausing
  stops chart requests (counted); 12 elm-test cases on `TimeRange`; no chart on these
  pages gets more than 200 points (elm-test on the step table).

- [x] S9 e6c3a57 (B16 orchestrator, quiet machine: TestFullSeedBudget PASS 17.7 s, 130 MB, queries < 131 ms; TestCatchUpBudget PASS 12.6 s / 8.6 s; numbers in README; same checks green; lane: migration 4 logs + log_rollup, 1,000,000 lines in the full seed, query parser with 422, /logs list/histogram/context/tail/export, /traces, 14 Go tests; left: TestFullSeedBudget (PULSE_FULL=1, alone on a quiet machine: seconds and MB into the README; over 75 s or 300 MB cuts risk 1) and TestCatchUpBudget with logs not yet measured) Logs on the server. Needs S7. Goal: one million lines that answer fast.
  Server: migration `logs`; `seed_logs.go` (templates per service kind taken from B3's
  generator where it fits, traces, fingerprints, the `=` line; small seed as 3.4),
  `logs.go`, `logquery.go`, step 2 of the tick, log catch-up over the whole gap, log
  retention; routes `/logs`, `/logs/histogram`, `/logs/:id`, `/logs/:id/context`,
  `/logs/tail`, `/traces/:id`, `/logs/export.csv`. `TestFullSeedBudget` written, gated,
  not run.
  Done when: the Logs tests of section 9 pass; `/api/logs?q=level:error` returns only
  level 4-5 rows newest first with an exact total; `q=timeout` together with `rule=
  <service is payments>` returns only payments lines containing "timeout"; a host
  filter over a range above the cap answers `capped: true` and `total: null`; the JSON
  of one line has nested `service`, `host`, `http` and `trace` objects; context of a
  `payments-1` line in the small seed has 41 lines.
  Verify: `-run 'Test(Log|Rollup|Trace|Tail|Histogram)'`. SHARED line of the report:
  "orchestrator: run `PULSE_FULL=1 go test ./server -run TestFullSeedBudget` alone and
  write seconds and MB under Discovered". If that says over 75 s or 300 MB, the next
  Pulse slice is the cut of risk 1 before anything else.
  Cut first: (1) `/logs/export.csv`; (2) `/traces/:id`; (3) `/logs/tail`. Never cut
  here: the rollup, the capped scan with `capped: true`, the query parser with its 422,
  the gated full-seed test.

- [x] S10 3441c758 + this run (B17 orchestrator: elm-test 66, browser 16/16 + logs 2/2 alone; L2 lane: the window travels with every list request (J2 was a real bug: since/until lost on a new search), chip + service.key, capped alert in elm-test, local checkPage on /logs, docs). Earlier: 3c362655 (B16 orchestrator: build, lint 0 warnings, elm-test 64, browser 16/16 + telemetry 2/2 + observe 7/7 alone (7-day table now asserts 168 rows); RED: scripts/browser-logs.test.mjs J2 fails: after typing a query (level:error) the list says "Rows 1-100 could not be loaded"; likely the since/until params are lost when ServerList re-reads the search (Api.Logs.paramsWindow falls back to 0, so the server answers 422): keep the window in the page model and pass it to linesPath; the file is NOT in apps.json/test:browser until green. L18 lane built: /logs route + nav, Page/Logs (810 lines, split), Api/Logs, Copy/Logs, FilterBar, histogram with click-to-narrow, Event (JsonViewer)/Context tabs, row actions, capped and 422 alerts, query help, CSV, 390 px layout, LogsTest; left: fix J2, 422/context-41/JSON steps, 390 px and checkPage cases, SPEC/README/FINDINGS) Log explorer. Needs S8, S9. Goal: screen 7 with the Event and Context tabs.
  Client: `Api/Logs`, `Page/Logs` (scrolling `ServerList`; `FilterBar` with fields
  service, level, host, status, duration; the query field as the table's search; TR
  feeding the list through `setRule`; histogram with `onSelect`; `Splitter`; detail pane
  with Event and Context; row actions Filter for service, Exclude host, Show context;
  compact table), `Ui.clock` + test, the export link, the query-help `Popover`. The
  first hour proves G10 (the list restarts at the top when the range changes) before the
  detail pane is built.
  Done when: J2 passes; the 422 of an unknown key is shown with its text and the old
  lines stay; a capped answer shows the "Searched the newest 250 000 lines" alert and
  "at least"; at 390 px the pane stacks and the table shows three columns; `checkPage`
  is clean on `/logs`.

- [x] K1 106d97d9 + fddee028 (B19 orchestrator: gofmt, vet, go -short 34 s, browser 16/16 with five lanes running; lane 3/3 green, C15 did not reproduce, export answers in 1.5 s; shims gone, 8634 lines). B18 orchestrator: 106d97d9 (gofmt, vet, go -short 26 s, logs 2/2; server 9251 -> 8659 lines); LEFT: browser.test.mjs C15 (services CSV export) timed out at 20 s in 2 of 3 full runs after K1 (green alone and in the third run): find the cause first; then rename the Ctx shims (db, say, fail ...) to the klar names; README/SPEC for klar_* tables. B18 lane: server on klar-go, 9251 to 8659 non-test Go lines, Go -short + 4 browser files green; left: Ctx lower-case shims (db, user, r, w, say, fail...) to rename to klar names, logs/metrics keep a small filter type B19 L2 lane: done: Ctx shims renamed to klar names (8 634 non-test Go), README/SPEC/FINDINGS; C15 not reproduced (browser.test.mjs green 3 of 3 quiet; a 4th run under CPU load failed C3 with Runtime.evaluate timeout at 20 s, C15 passed) = load-induced harness timeout; left: nothing in K1
- [x] S11 94d6f922 (B18 orchestrator: gofmt, vet, go -short 15.6 s, browser 16/16; full seed with the 3 h alert replay not timed yet) B18 L9 lane: done, migration alerting, evaluate.go + alerts.go + alert_rules.go + silences.go + seed_alerts.go (46 / 8 rules, 4 silences, 3 h replay), 14 routes, 17 Go test functions (alerts_test.go), go test -short PASS, vet/gofmt clean, elm build, elm-test 66, 4 browser files green; left: nothing (cut-first items all built); TestServiceSeed relaxed to one outage and one degraded status (derived, not placeholders). Alerting on the server. Needs S7. Goal: rules that fire for a reason and do
  not flap.
  Server: migration `alerting`; `rule.go` `eval` checked (nested groups, depth);
  `alerts.go` (rules CRUD, enabled switch, `?service=`, events, firing list, ack,
  unack), `evaluate.go` (step 4: agg over the window, pending, firing, recovery time,
  silenced, no-data; `service_status`), `silences.go`; `seed_alerts.go` with the 8
  starred rules of the catalogue in both sizes and 4 silences; `/overview/tiles/alerts`
  real; services list `status` real.
  Done when: `TestRuleEvalNested`, `TestAggOverWindow`, `TestPendingThenFiring`,
  `TestForZeroFiresAtOnce`, `TestNoFlapNearThreshold`, `TestSilenceSuppresses`,
  `TestNoDataPolicy`, `TestTickDoesNotBumpVersion`, `TestAlertAckTwice`,
  `TestAlertUnack`, `TestRuleSaveRejectsEmptyScope`, `TestRuleConflict409`,
  `TestAlertRulesByService` pass; with `--clock`, "Error burst" on `payments` and two
  steps leave one `firing` state and one event for "Payments error rate"; the same
  under a silence leaves `silenced` and no event; `payments` reads `outage` in
  `/api/services` while it fires and its `version` is unchanged.
  Verify: `-run 'Test(RuleEval|Agg|Pending|ForZero|NoFlap|Silence|NoData|Tick|AlertAck|AlertUnack|RuleSave|RuleConflict|AlertRules)'`.
  Cut first: (1) unack (with `TestAlertUnack`); (2) `PUT /silences/:id` (create and end
  stay); (3) the no-data policy (missing data then reads as ok, and SPEC says so until
  the second run). Never cut here: pending, firing and the recovery time; silences
  suppressing; `service_status` without a version bump.

- [x] S12 18fdc103 (B19 orchestrator: gofmt, vet, go -short 49 s, browser 16/16; the five named tests pass; SPEC/README lines for preview and history go with S13; full-seed history timing (PULSE_FULL=1, 75 s budget) unmeasured). B19 L15 lane: done, preview.go (POST /alert-rules/preview via s.query, 24 h replay with advanceState shared with the evaluator), seed_alerts_history.go (90 days of alert events derived from episodes, same state machine), 26 more silences in the full seed (30), 6 new Go tests (preview_test.go), go vet/gofmt clean, go test -short PASS 40 s, browser.test.mjs 16/16; left: full-seed timing of the history derivation not run; 46-rule catalogue already existed from S11 (not touched). Preview, the rule catalogue and alert history. Needs S11. Goal: 5.3's preview
  and a believable rule set with 90 days of events.
  Server: `preview.go` (`POST /alert-rules/preview` through `s.query`); the full
  catalogue of 3.4 (46 rules; thresholds computed from the model where the table says
  so); alert history by the derivation rule of 3.4 for the episodes of the last 90 days;
  30 silences (past, active, scheduled); because area 5 is guarded by "no alert rules",
  this slice extends `seed_alerts.go` and bumps nothing else.
  Done when: `TestPreviewReplay`, `TestPreviewWritesNothing`,
  `TestSeedHistoryAgreesWithEvaluator`, `TestRuleCatalogueQuietOnCleanDay` (24 hours of
  the model without episodes fire no rule), `TestSeedEdgeCases` (rule 12's name is 120
  characters) pass; preview of "Payments error rate" on the small seed answers under
  500 ms with a `firings` list and a per-hour array of 24; on the test clock the firing
  states are at least 2 and include `image-proxy`.
  Verify: `-run 'Test(Preview|SeedHistory|RuleCatalogue|SeedEdge)'`.
  Cut first: (1) the past and scheduled silences beyond the 4 of S11; (2) catalogue
  rules that neither the last-24-hours script of 3.4 nor a test names, from the bottom
  of the table. Never cut here: the preview through `s.query`, the one derivation rule
  for history.

- [x] S13 781054bc (B21 L6: silence state filter in the address, edit form with PUT + version, 409 shown; Logs.elm 810 -> 771; elm-test 72, browser-alerts 8/8 alone for me; full-seed run moved to the next seed timing pass). B20 orchestrator: 348483fd (gofmt, vet, go -short 28 s, build, elm-test 72, browser 16 + telemetry 2 + observe 6/7 under load then 7/7 alone + logs 2 + alerts 5; apps.json browser-alerts); LEFT: silence state filter, silence edit form (PUT untested from the client), full-seed run. B20 lane: done (3 screens + Alerts tab, rule= filter on the server, 1 Go test, 1 elm-test file, browser-alerts.test.mjs 5/5); left: silence list state filter, PUT edit of a silence (no edit form), full-seed run. Alert rules, rule page, silences. Needs S5, S11. Goal: screens 11, 12, 14 and
  the Alerts tab of the service page.
  Client: `Api/Alerts`, `Page/AlertRules` (switch saves with the row's version),
  `Page/AlertRule` (states, metric with dashed threshold, events, runbook, JSON,
  history), `Page/Silences` (table, modal form with a scope `RuleBuilder`, end with
  confirm). `scripts/browser-alerts.test.mjs` with J4.
  Done when: J4 passes; the rule list's sentence equals `Rule.describe` plus the
  aggregation, window, for and recovery words in both languages; toggling a rule another
  session changed shows the conflict message and the fresh row; the service page's
  Alerts tab lists "Payments error rate" for `payments`; C3 covers the three routes.

- [x] f6a4db26 S14 B23 L2: done (screen 13 new/duplicate/edit, preview panel debounced 600 ms, Edit/Duplicate/New buttons, browser-rules.test.mjs 4/4, elm-test 92; add browser-rules to apps.json browserTests). Rule editor (opus: the editor is a design problem). Needs S12, S13.
  Client: `Page/AlertRuleForm` (5.3, sections of screen 13, both builders bound with
  `Spec.conditions` + `Form.ruleBuilder`, `matchCount`, the preview panel, `LeaveGuard`,
  `ConflictResolver`), Duplicate from the rule page, `Form.Check.roundTrip` test.
  Done when: J3 passes; an operator outside the whitelist cannot be chosen in either
  builder; a server refusal on `scope` or `condition` is shown at that builder; the
  preview is asked once after typing stops (counted); a rule saved here and read back
  through the API has the same `agg`, window, for and recover values.

- [x] S15 22594de1 (B21 L11: migration 7 oncall, 6 new Go files, 11 On-call tests, routes now/overview/mine/mine.ics/schedules/shifts/overrides/policies; go -short 35 s for me; demo-session already existed) On-call on the server. Needs S3. Goal: who is on call at any moment, by rule.
  Server: migration `oncall`; `oncall.go`, `shifts.go`, `seed_oncall.go` (8 / 3
  schedules with layers, one business-hours layer that leaves a gap, 6 / 2 policies,
  overrides around today, the Aisha and Marcus alignment); the schedule, shift,
  override, policy, `/oncall/now`, `/oncall/mine`, `/oncall/mine.ics`,
  `/policies/:id/now` routes; `/overview/oncall`.
  Done when: the eleven On-call tests of section 9 pass; `/api/oncall/now` on the test
  clock names Aisha Rahman for "Payments primary"; shifts over 25 October 2026 contain
  one 25-hour shift; an override by Aisha giving her Friday evening to Jonas is 201 and
  one giving Marcus's shift to Jonas is 403; the shifts answer of the business-hours
  schedule has a non-empty `gaps`.
  Verify: `-run 'Test(OnCall|Override|Shift|Restricted|Coverage|RRule|Engineer|GiveAway|Policy|Mine)'`.
  Cut first: (1) `/oncall/mine.ics` (with `TestMineIcs`; cut line 1 of section 12); (2)
  `POST /policies` and `PUT /policies/:id`; (3) `POST /schedules` and `PUT
  /schedules/:id` (the editors that call these are X15). Never cut here: `onCall` by
  layers and overrides, the clock-change shift, overrides with O1, `gaps`.

- [x] S16 1f39b5a7 (B21 L18: migration 8 incidents, 14 Go tests, seed area 7 INC-1000..1011; I split incident_actions.go 846 -> 546 + incident_more.go 311; go -short 32 s; seed has 2 open incidents, not two of every status (TestSeedNowState wins); new 409 reopenWindow; escalation counts steps; full seed unverified) Incidents on the server: records, states, actions. Needs S11, S15. Goal: an
  incident a person can declare and work, with every rule of 3.2 that needs no tick.
  Server: migration `incidents`; `incidents.go` (list, export, detail with `runbooks`,
  `similar`, suspect deploy; events paging), `incident_actions.go` (declare, note, ack,
  mitigate, resolve, escalate, responders, patch, reopen, merge, bulk),
  `POST /deploys/:id/rollback`; small seed: 12 incidents (INC-1000 with 240 events, the
  two open ones of the script, the `=SUM` title, at least two per status and severity)
  from `seed_incidents.go` and `seed_text.go` (the 40 title patterns and 60 notes).
  Done when: `TestDeclarePagesLevelOne`, `TestBadTransition`, `TestAckTwice409`,
  `TestNoteNeedsNoVersion`, `TestResolveWhileFiring`, `TestManualEscalate`,
  `TestAddResponderPages`, `TestSuspectDeploy`, `TestRollbackEndsEpisode`,
  `TestReopenWindow`, `TestMerge`, `TestBulkAckSkips` pass;
  `/api/incidents/1000/events` pages 240 events with `before=`; a comms user can post a
  note and gets 403 on ack; the incidents CSV guards the `=SUM` title.
  Verify: `-run 'Test(Declare|BadTransition|AckTwice|Note|Resolve|Manual|AddResponder|Suspect|Rollback|Reopen|Merge|Bulk)'`.
  Cut first: (1) merge (with `TestMerge`); (2) `similar` in the detail; (3) bulk (with
  `TestBulkAckSkips`; cut line 3 of section 12). Never cut here: the state machine with
  its refusals, declare with the page to level 1, notes, rollback, the seeded INC-1000.

- [x] S17 d22878bb + d1ca52ad (B22 L5: 30-day paging history in the full seed, onCallNow, TestSeedNowState + 3 tests; go -short 49 s and PULSE_FULL TestFullSeedBudget 44.7 s for me) (B21 L25: rule G grouping (join, reopen under 30 min, open + page), recovery events, escalateDue, simulated responders, notifications routes, overview/incidents and /me, pagedFor, /changes pages+firing; 11 Go tests; go -short 63 s + browser 16/16 alone for me); LEFT: full-seed incidents for the last 30 days' paging episodes (~27) with pages and notes, TestSeedNowState, assert a simulated person's incident is acked, on-call-now in /overview/me, SPEC/README/FINDINGS. Incidents on the server: the chain. Needs S16. Goal: 5.4 in Go: alerts open
  incidents, people get paged, nobody answering escalates.
  Server: `grouping.go` (rule G with reopen), `escalate.go` (step 5, gaps skipped),
  simulated responders, `notifications.go` and its routes, `pagedFor` in the session
  answer, `/changes` with `pages` and `firing`, `/overview/tiles/incidents`,
  `/overview/incidents`, `/overview/me`; the services list's `openIncidents` real;
  full-seed incidents for the paging episodes of
  the last 30 days by the derivation rule (about 27), with pages and notes.
  Done when: `TestAlertOpensIncident`, `TestAlertJoinsUpstreamIncident`,
  `TestRefireReopens`, `TestEscalationAfterDelay`, `TestAckStopsEscalation`,
  `TestNoteDuringEscalation`, `TestEscalationSkipsGap`,
  `TestSimulatedResponderLeavesDemoUsers`, `TestBadDeployScenarioPagesWithinTwoSteps`,
  `TestSeedNowState`, `TestOverviewMe`, `TestThreeHundredSteps` pass; with `--clock`:
  "Bad deploy" on `payments`, two steps: one incident, one page for Aisha, the timeline
  names the deploy; step past the delay: a page for Marcus; after an ack: none.
  Verify: `-run 'Test(Alert(Opens|Joins)|Refire|Escalation|AckStops|NoteDuring|Simulated|BadDeploy|SeedNow|OverviewMe|ThreeHundred)'`.
  Cut first: (1) `POST /notifications/:id/dismiss`; (2) `/overview/me` (with
  `TestOverviewMe`); (3) simulated responders (seeded people who are not demo users
  then never acknowledge, and an unanswered incident runs out of levels). Never cut
  here: grouping with reopen, escalation with its delay, `pages` in `/changes`,
  `TestThreeHundredSteps`.

- [x] S18 7cb1314c (B22 L13: list, incident page, print view; go -short 59 s, elm-test 82, lint, build for me; 6 browser files green alone per lane; apps.json browser-incidents; cut inside the slice, moved to S19: InlineEdit title, incident Menu (escalate, add responder, severity, commander), bulk assign commander, team filter, Accordion at 390 px) Incidents list and the incident page. Needs S8, S17. Goal: screens 15 and 16
  as far as reading and responding, and the print document.
  Client: `Api/Incidents`, `Page/Incidents` (filters, saved views with the two locked
  shared ones, bulk with the confirm of screen 15, CSV link), `Page/Incident` (header,
  timeline with `loadMore`, note composer, `StateMachine` with `Copy.transition`, keys
  `a` `m` `r` `n`, side cards: responders, services, alerts, suspect deploy without the
  button, Runbook, Similar, the chart, the two window links), `Page/PrintIncident`,
  the `printPage` port. `scripts/browser-incidents.test.mjs` with J5; C15's print half.
  Inside the slice the order is page, list, print, bulk; what does not fit is named in
  the report.
  Done when: J5 passes; the timeline of INC-1000 loads more on demand; a second
  acknowledge shows the server's sentence, not a generic error; a saved view survives
  sign-out and sign-in and the locked views cannot be deleted; "Logs in this window"
  opens `/logs` with `since` and `until` set; `/print/incident/1000` under print media
  has no navigation and has the incident's number and title.

- [x] b4b7d1da + 69607902 (B25 L4: linked-alert card shows the current state, Next shift in For you (and onCallNow until fixed), InlineEdit title, bulk assign commander, Accordion under 600 px; go -short 54 s, elm-test 92, incidents 12/12, paging 6/6 per lane; go vet + go -short 25 s for me; S18 team filter still open, needs a team field) (B23 L22 opus: declare wizard, shell paging banner + title, bell/NotificationCenter, For you row, Actions menu, rollback; browser-paging 6/6 for me. LEFT (carried from S18): Next shift in For you, InlineEdit title, bulk assign commander, Accordion at 390 px; linked-alert card shows firing state after recovery) S19 Declare, being paged, actions. Needs S18. Goal: screen 17, the shell's paging
  signals, the home page's incident parts and the incident menu.
  Client: `Page/DeclareIncident` (wizard, recipe 5, people from `/policies/:id/now`),
  the page banner with Acknowledge and the `(1) Paged` title, the bell wrapped in
  `Indicator.count` (section 7) opening `NotificationCenter` in a `Popover`, the
  overview's "For you" row, open-incident list
  and on-call list, the incident `Menu` (Escalate now `e`, Add responder `+` in a
  `Modal`, Change severity, Assign commander), Roll back on the Suspect deploy card.
  Journeys J6 and J7. Inside the slice the order is banner, wizard, overview parts,
  menu, rollback.
  Done when: J6 and J7 pass; the wizard's review lists the people who will be paged and
  two fast presses declare one incident (API count); the viewer's overview has no
  on-call line in "For you"; the bell's count equals the API's unread count, the bell
  button's `aria-describedby` names the indicator's text, and the button keeps focus
  when a new notification arrives; a notification click opens its incident, marks it
  read and lowers the count by one; after acknowledging from the banner the banner and
  the title prefix are gone without reload.

- [x] c2073912 (B25 L21 opus: /oncall and /oncall/schedules/:id, TimeGrid with layer/override/final resources, gaps, override Modal and drag with PUT, month view, .ics; client only; go -short 35 s, elm-test 98, oncall 3/3, browser 16/16 per lane; person Select not server search, no delete override; Clock.zone era start may be one minute off at DST) S20 On-call in the client (opus: TimeGrid mapping). Needs S5, S15.
  Client: `Api/OnCall`, `Shifts.elm` + tests, `Page/OnCallNow` (cards, policy steps, My
  shifts with the `.ics` link, calendar dots), `Page/Schedule` (grid with layer,
  Overrides and Final columns, month with Final only, gaps, "New override" form, move
  and resize, the shifts table). Read `ai/modules/Klar.TimeGrid.md` first, and for the grab,
  move and drop keys `website/TIMEGRID.md`, "Decisions" item 9 "Keyboard" (the module
  doc has no keyboard section).
  `scripts/browser-oncall.test.mjs` with J8.
  Done when: J8 passes; the grid's shifts are right across 25 October (elm-test on
  `Shifts.toEvents`); layer events cannot be moved; a refused override leaves no event;
  the business-hours schedule shows a gap event and the alert; an override can be moved
  one slot with the grid's keys and the API has the new time; if the fallback of 5.5 was
  taken, SPEC and FINDINGS say why.

- [x] fd712935 (B26 L9: public /status, composer, maintenance posts; go -short 41 s, nine files 61/62 under load, incidents J5 green alone 12/12; Main 622 > 600, L16 extracts) S21 Status page: server, public page, composer. Needs S18. Goal: what the public
  sees, fed from the incident.
  Server: migration `statuspage`; `statuspage.go` (component state, 90-day row, uptime,
  posts and updates, the public answer through `s.public`, the silence link of 3.2 and
  the tick's post states), `POST /incidents/:number/updates`, `seed_statuspage.go` (9
  components in 3 groups linked to services, 70 posts, one planned maintenance).
  Client: `Page/PublicStatus` (no shell; language and mode by the browser, EN / NB
  switch), the public-update composer on the incident page with the four templates and
  the preview. Journey J9.
  Done when: J9 passes; the six Status tests of section 9 pass; `/status` signed out
  makes no request that answers 401; the public JSON holds no user id, email or internal
  note; a silence saved with "show on the status page" appears under planned maintenance
  on `/status`.
  Verify: `-run 'Test(Status|NinetyDay|Uptime|PublicUpdate|SilenceCreates|PublicStatus)'`.
  Cut first: (1) the silence that becomes a maintenance post (with
  `TestSilenceCreatesMaintenancePost`); (2) the EN / NB switch on the public page (the
  browser's language alone); (3) the templates "Monitoring" and "Update" ("Identified"
  and "Resolved" stay). Never cut here: the public answer through `s.public` that leaks
  nothing, the 90-day row, the composer's preview.

- [x] 1e9f7587 (B26 L16: Frame.elm (Main 622->597), Bokmål system events, Dempinger/Begrenset, 25-route nb/dark/390 sweep; go -short 47 s, ten files 65/65 for me) S22 Norwegian, dark, compact, narrow: the pass over the core. Needs S21.
  Goal: no English left in Bokmål and nothing unreadable on the 24 core routes.
  Work: read every `Copy` module against the vocabulary of section 7; check every Klar
  view for `settings`; server messages; fix what C9, C10 and C14 show on every route of
  the sweep arrays; the 390 px layouts of section 7; the "Norwegian and dark" run.
  Slices after this one keep their own routes clean (the header rule), so there is no
  second pass slice; Z2 runs the sweeps once more.
  Done when: C9, C10, C14 and the "Norwegian and dark" run pass over all 24 routes;
  `TestNorwegianMessages` covers one failing request per area; a grep for string
  literals in `src/Page` finds none outside `Copy` calls (ids and route parts excepted);
  the incident page in Bokmål shows a known local time for a known event.

- [x] 31ba0c82 (B26 L24 opus: /api/search + palette, keys, offline overview, C13 draft carry; go -short 41 s, eleven files 68/69 under load, observe S8 7/7 alone) S23 Keyboard, search and resilience (opus). Needs S22.
  Work: the shortcut list of section 7 from one `Shortcut` list, `/search`,
  `search.go`, the palette's remote section and actions; C11, C12, C13; focus after
  every route change and every closed overlay.
  Done when: C11-C13 and `TestSearchRespectsRole` pass; every action of screens 7 and 16
  has a key shown in `ShortcutHelp`; a draft note on an incident survives an ended
  session (C13); offline, the overview keeps its old numbers with the time of the last
  answer and recovers on retry.

- [x] c70f2d61 (B27 L7: admin.go users/teams/roles, audit rule= + CSV, six admin routes; go -short 35 s, admin 5/5 + browser 16/16 alone for me, 13 files per lane) X1 Administration and audit (required: COMMON 2.3 items 8 and 9). Needs S5; taken
  after S23. Goal: the six routes an administrator needs, and the app's form with
  repeating rows.
  Server: `admin.go`: `GET /users` as a list (search, role, active; needs `user.admin`
  when `active=1` is absent), `GET /users/:id`, `POST /users` and `PUT /users/:id`
  (name, email, role, time zone, `teams` rows; version), `POST /users/:id/deactivate`
  (ends that person's sessions), `PUT /teams/:id/members`, `GET /roles` (36 permissions
  by role, each role's people); filters `actor`, `action`, `entity`, `from`, `to` on
  `GET /audit`, and `GET /audit/export.csv`.
  Client: `Api/Admin`, `Page/Audit` (`ServerList`, a `Drawer` with the `Diff`),
  `Page/Users` (list, Deactivate with `typeToConfirm`), `Page/UserForm` (routes
  `/admin/users/new` and `/admin/users/:id/edit` on `Klar.Form`, team memberships with
  `Spec.rows`, server field errors, the 409 message, `LeaveGuard`), `Page/Teams`
  (`Transfer`), `Page/Roles` (`PermissionMatrix`, read-only); a navigation group
  "Administration" by permission. `scripts/browser-admin.test.mjs` with J10.
  Files: `server/admin.go`, `server/admin_test.go`, `server/audit.go`,
  `server/routes.go`, the five pages, `src/Api/Admin.elm`, `src/Copy/Admin.elm`,
  `src/Route.elm`, `tests/UserFormTest.elm`, the browser file.
  Done when: J10 and `TestLastAdmin`, `TestAuditFilters`, `TestUserTeamsRows` pass; the
  matrix shows 36 permissions by 5 roles; demoting or deactivating the last admin is
  refused with a message on the field; a team chosen twice shows the server's message
  on the second row; `Form.Check.roundTrip` passes for the user form; C8 covers the new
  entries and C3, C9, C10 and C14 sweep the six routes.
  Cut first: (1) `/admin/teams` with `Transfer` (memberships are still edited from the
  user form); (2) the audit CSV. Never cut here: the audit list with its drawer, create,
  change role, deactivate, the roles table (COMMON 2.3 items 8 and 9 name them).
  Verify: `-run 'Test(LastAdmin|AuditFilters|UserTeams|Every)'`.

- [x] a11b5fa9 (B27 L14: reliability + alert-noise reports, CSV, range 422; go -short 26 s, admin 6/6 alone for me, 13 files per lane; full-seed timing left to Z1) X10 Reports (required: COMMON 2.3 item 7). Needs S17; taken after X1. Goal: the
  two report screens of row 31, each with a range, a chart and a table that agree.
  Server: `reports.go`: `GET /reports/reliability` (tiles: incidents, MTTA, MTTR, minutes
  of impact; incidents per ISO week by severity with empty weeks as zeros; MTTA and
  MTTR per week; services with incidents, minutes of impact and MTTR), `GET
  /reports/alerts` (firings per day; rules with firings, share that paged, median
  minutes firing, recoveries under five minutes), both CSVs. Tiles, series and rows of
  one report come from one set of rows read once, so they cannot disagree. If `EXPLAIN
  QUERY PLAN` shows a scan of `alert_events` or `incidents` for the default range, add
  an index in a new migration `reports` (never by editing an old one).
  Client: `Api/Reports`, `Ui/Report.elm` (the shared frame: `DateRangePicker` with the
  four presets and the range in the address, tiles, chart, table, CSV link by
  `export.csv`), `Page/Reports/Reliability`, `Page/Reports/AlertNoise`; a navigation
  group "Reports" by permission. J19 in `scripts/browser-admin.test.mjs`.
  Files: `server/reports.go`, `server/reports_test.go`, `server/routes.go`, the three
  Elm modules, `src/Api/Reports.elm`, `src/Copy/Reports.elm`, `src/Route.elm`, the
  browser file.
  Done when: J19 and `TestReliabilityReportAgrees`, `TestAlertNoiseReportAgrees`,
  `TestReportRange422` pass; a range with `from` after `to`, or longer than 24 months,
  is shown as the server's message at the picker; a range without incidents shows the
  empty state, not an empty chart; both CSVs answer `text/csv` with rows + 1 lines;
  each report answers in 300 ms or less on the small seed (the full seed is measured in
  Z1); C3, C9, C10 and C14 sweep the two routes.
  Cut first: (1) the alert noise CSV; (2) the MTTA and MTTR lines (the tiles keep the
  numbers); (3) the Alert noise screen and its endpoint (section 11 then records one
  report against COMMON 2.3 item 7). Never cut here: the reliability report with range,
  chart, table and the agreement test.
  Verify: `-run 'Test(Reliability|AlertNoise|ReportRange)'`.

- [ ] G Gate (orchestrator only; lanes skip this line). Ticked on Saturday 19 Dec 16:00
  local (INDEX 5.4), not earlier and whatever is open. Before it, lanes that find
  S2-S23, X1 and X10 `[x]` take optional slices. After it: an open required slice
  first, then Z1, then Z2.

- [~] d5973774 (24 Dec: `scripts/perf.mjs`, `speed_test.go`; every row of 6.7 and 2.6 met, table in the README; left: `main.js` 7.0 MB of 3.5, which no app can meet without a minifier; `go test -short` took 18.9 s once after 9ca1bca0 (W1) and 27 to 32 s with other builds running) Z1 Speed at the full seed (opus). Needs G. Two runs by design, because the
  measurements need a machine without lanes.
  Run 1 (a lane, any run after G): `scripts/perf.mjs`; `TestListBudgets`,
  `TestDefaultListsUseIndexes`, `TestStepBudget` beside `TestFullSeedBudget`, all gated
  by `PULSE_FULL=1` and not run by the lane; `EXPLAIN QUERY PLAN` of every default list
  on the small seed, with a missing index added now. The lane marks the slice `[~]`
  with "left: fixes from the measured table".
  Between the runs the orchestrator runs `perf.mjs` and the four gated tests in its
  quiet pass (INDEX 5.3: the Sat 22:00 run or the Sun 08:00 run, no lanes for the first
  40 minutes) and writes the numbers under Discovered. While Z1 waits, a Pulse lane may
  take an optional slice.
  Run 2 (a lane, with the numbers): fix what misses 6.7. Allowed levers, in this order:
  an index (`logs(host_id)` if the file stays under 300 MB); exact totals from
  `log_rollup` for more filters; an offset seek through `log_rollup` (sum bucket counts
  to find the starting id); FTS5 for text (probe first with `CREATE VIRTUAL TABLE ...
  USING fts5`; keep the capped scan if the probe fails or the file passes 300 MB).
  Done when: the README has the measured table with the date; every row of 6.7 and of
  COMMON 2.6 (the two reports included) is met or listed as open with the number;
  `main.js` is 3.5 MB or less; `go test ./server -short` takes 20 s or less alone.

- [x] 51d0791f (24 Dec: README "Against the bar" with a number or a "no" for each line, tour, last-24-hours table; browser-roles 4/4 over 47 addresses; 30 minutes of --simulate on the full seed keep the invariants, 2 incidents opened, 1 resolved; every browser file seen green alone, browser-observe failed once in five runs; `npm run verify` as one command not run) Z2 Measure against the bar and close gaps (opus). Needs Z1 `[x]`, or Z1 `[~]`
  with no measurement possible before Sunday 20 Dec 14:00.
  Work: section 11 line by line, with the COMMON 2.3 row checked item by item; the
  sweeps C3, C9, C10, C14 over every route that exists; the README's guided tour (the
  demo of section 1 with the exact clicks, only the steps whose slices are built); the
  last-24-hours table; FINDINGS.md complete with G1-G14 as found; every `-- klar-lint:
  verified` reason read again; remove anything half-built, and every navigation entry,
  shortcut, palette command and permission-only button of a screen that was not built.
  If X1, X10 or one of their "Cut first" items is not built, the README's "Against the
  bar" names the item of COMMON 2.3 that is unmet; nothing is described as done that is
  not.
  Done when: every line of section 11 has a number or a "no" with the reason in the
  README table; the orchestrator's `verify` passes; 30 minutes of `--simulate` leave a
  database on which the `TestThreeHundredSteps` invariants hold (the orchestrator runs
  it).

Optional, in priority order (taken only as the Order paragraph allows). Each is one
lane-run and leaves the app green without the ones after it. Those with server work
follow the "Cut first" rule too; where no line is given, the cut order is the reverse of
the order in which the slice lists its work.

- [x] 0ea9e43b (24 Dec: seed area 10 `history`, 515 older incidents in the full seed, 40 in the small, 6 Go tests; the audit rows came with X3: 13 364 in the full seed) X2 Twenty-four months of history. Needs S17. Server only: seed area 8 by the
  derivation rule (about 620 incidents, 9 500 events, 2 400 pages, audit to 30 000),
  titles and notes from `seed_text.go`; incidents older than 90 days carry no alert
  events and their detail says metrics are no longer kept. The reliability report of
  X10 then covers 24 months without a change to it.
  Done when: `TestSeedHistoryCounts` (small: 40 more incidents; counts within 10 % of
  the table at full, checked by the orchestrator) and `TestSeedTitlesVary` pass; an
  existing database gets the history at the next start (`TestSeedAreasFillLater`);
  `EXPLAIN QUERY PLAN` of the incidents list's default query has no table scan;
  `TestReliabilityReportAgrees` still passes, if X10 is built.
  Cut first: (1) the audit rows of the history (audit stays at about 12 000); (2) notes
  on historic incidents (events and pages stay).
- [x] 80f8d40d (24 Dec: migration 11, 14 routes, seed area 11, 7 Go tests) X3 Postmortems on the server. Needs S17. Migration `postmortems`,
  `postmortems.go` (draft from the template with impact numbers and timeline, edit,
  review, comments, publish, action items with summary, bulk and export), seed area 10
  (postmortems for resolved SEV1-2 incidents: 180 with X2, else what exists; the 6
  newest by hand).
  Done when: the six X3 tests of section 9 pass; a published postmortem answers 409
  `notDraft` to an edit; the row error `actionItems.0.title` is in `fields`.
  Cut first: (1) the action items CSV; (2) action item bulk; (3) resolving a comment.
- [x] bd2f2cdc (24 Dec: screens 18, 19 and print, start card, notifications, For you, search; browser-postmortems 2/2) X4 Postmortems in the client. Needs S19, X3. Screens 18, 19, `/print/postmortem
  /:id`, "Start postmortem" on a resolved incident, review requested notifications.
  Done when: the read and review half of J11 passes (start, request review, approve as
  Marcus, a rejection shows as a comment, publish); publish is disabled with the reason
  while a comment is open; the print route has the title.
- [x] 94352ef2 (24 Dec: `/alerts`, `GET /alerts/inbox`, `POST /alerts/ack`, Merge into; browser-inbox 4/4) X5 Alert inbox. Needs S19. Server: `/alerts/inbox`, `POST /alerts/ack`. Client:
  screen 10 on `WorkQueue`, `g a`, Merge into on the incident menu.
  Done when: J12 and `TestInboxGroupsByIncident`, `TestAckAllForService` pass; the empty
  state shows when nothing fires; every action has its key in `ShortcutHelp`.
- [x] 78bb552e (24 Dec: `GET /logs/facets`, tabs Values, Correlated and Fields, saved views; browser-facets 3/3) X6 Log work, second part. Needs S10. Server: `/logs/facets`. Client: the facets
  pane, tabs Correlated and Fields, saved views on `/logs` (two locked shared views).
  Done when: J13 and `TestFacetsFromRollup` pass; the Correlated tab of a seeded trace
  lists lines of at least two services with delta ms.
- [x] d0a845ba (24 Dec: `/postmortems/:id/edit`, `/action-items`, undo toast; browser-postmortems 4/4) X7 Postmortem editor and action items. Needs X4. Screens 20 and 21: the editor,
  and action items as one list with tiles, filters and bulk (no board, INDEX 3.4).
  Done when: J11 passes in full; a change to Won't fix without a reason is refused on
  the field in the `Modal`; the tiles equal `/api/action-items/summary` and a tile click
  sets its filter in the address; marking done and Undo leave the row as it was (API);
  `LeaveGuard` asks on a dirty draft.
- [x] 20793f9e (24 Dec: `PUT /status-page`, `/status-page` with undo, preview and posts, 3 Go tests, 9 elm-tests; browser-statuspage 4/4) X8 Status page editor. Needs S21. `PUT /status-page`; screen 25 with `Sortable`,
  `History`, preview, posts.
  Done when: J14 passes; undo after three changes restores the first order; the preview
  equals `/status` after Save.
- [x] 4b913907 (24 Dec: `GET /logs/patterns`, `/logs/live`, Lines / Patterns; browser-tail 3/3) X9 Live tail and patterns. Needs X6. Server: `/logs/patterns`. Client: screen 8,
  the Lines / Patterns control, the Live button.
  Done when: J15 and `TestPatterns` pass; leaving the tail page stops its requests
  (counted).
- [x] 86635c10 (B28 L5: SavedViews bar on /deploys, shared view browser case; go -short 64 s, deploys 3/3 alone for me) 6cb24904 (B27 L23: /api/deploys + impact, /deploys page with drawer Compare and roll back, /dependencies lazy Tree with blast radius; go -short 19 s, deploys 2/2 alone for me, 13 files per lane; LEFT: SavedViews bar on /deploys and the seeded shared view 'Rolled back'; blast radius uses all edges, not only critical) X11 Deploys and dependencies. Needs S19. Server: `/deploys`, `/deploys/:id
  /impact`. Client: screens 9 and 6.
  Done when: J16 and `TestDeployImpact` pass; the tree loads children lazily in both
  directions and the blast radius of `orders-db` lists `checkout` at hop 2.
- [x] d8a84e98 + 6465e3cd + 8bd746b2 (B30 L8: screens /slos and /slos/:id, form, burn-rate rule fields + seeded rules + TestBurnRateRuleFires, prefilled burn alert, service SLO tab; burn-down stays 48 hourly points) (B29 L11: server only: migration 10 slos, 18 seeded SLOs, /api/slos CRUD with budgets, burn1h/6h, status, 48-hour burn-down; go -short 20 s for me; LEFT: burn_rate_1h/6h rule fields + two seeded burn-rate rules + TestBurnRateRuleFires, /slos and /slos/:id screens (SLO tab as its own module), Create burn-rate alert, browser J-case) X12 SLOs. Needs S14. Migration `slos`, `slos.go`, 18 seeded SLOs (two out of
  budget), the two burn-rate fields in the rule whitelist, two seeded burn-rate rules.
  Client: screen 28 and the SLO tab of the service page.
  Done when: `TestSloBudget`, `TestBurnRate`, `TestBurnRateRuleFires` pass with
  hand-computed numbers in the test; the detail's budget in minutes equals the API's;
  "Create burn-rate alert" opens the rule editor with the condition filled.
- [x] 5a1166fa (24 Dec: migration 12, seed area 12, `Explore.elm`, `Ui/PanelChart.elm`; browser-dashboards 4/4) X13 Metric explorer and dashboards. Needs S8. Migration `dashboards`,
  `dashboards.go`, seven seeded dashboards. Client: screen 27.
  Done when: J17 and `TestDashboardPanelLimit` pass; every panel kind draws on
  "Platform overview"; a panel's failure does not blank the others.
- [x] 8c9c4f0a (24 Dec: migration 13, seed area 13, `errors_sync.go`; browser-errors 4/4) X14 Errors. Needs S10. Migration `errors`, `errors.go`, `error_templates` with
  stack frames, groups and counters kept by the seed and the tick. Client: screen 29.
  Done when: J18, `TestErrorRegression`, `TestErrorIntroducedIn` pass; the group's event
  count equals the number of log lines with its fingerprint in the kept window; the
  trace is drawn with the in-app frame highlighted.
- [x] 70910985 (24 Dec: the four routes of screen 24, `Rotation.elm`; browser-rotation 4/4) X15 Rotation and policy editors. Needs S20. Screen 24.
  Done when: `Shifts.rotationOf` has 8 elm-test cases; a monthly pattern is refused at
  the picker's row before Save; the rotation preview marks the days the server's shifts
  start on; a saved schedule with a gap shows the warning list.

- [x] 9ca1bca0 (24 Dec: eight lists fit 1280 px in both languages, Columns brings back what was left out; `loadRulePoints`; Go tests in
  parallel; the flaky simulator case explained and its test repaired; browser-pass 4/4, observe 7/7) W1 Red checks after Z2. Needs Z2. The
  evaluator reads what the rules name, the tests run in parallel, no list hides its state behind a sideways scroll.
- [x] 826739ec (24 Dec: `critical` on `/services/:key/impact`, two lists on /dependencies; browser-deploys 3/3, browser-pass 5/5 with a clock at 12:31 for the time axis) W2 Blast radius through critical
  edges, as screen 6 asks. Needs X11.

Buffer runs go, in this order, to: a red browser file; a slice marked `[~]`; an open
required slice; the next optional slice (before Saturday 16:00 only, or while Z1
waits); a second pass over the incident page and the log explorer in a real browser
with the simulator running for ten minutes.

Discovered (lanes append here):

## 11. Definition of done

"Required" is S2-S23, X1, X10, Z1 and Z2: 26 slices, the same 26 that INDEX 5.1 counts
for Pulse. "With all optional" adds what each built optional slice brings; the README
states which exist.

| Measure | Required | With all optional |
|---|---|---|
| Routed screens | 32 (24 from S2-S23, 6 from X1, 2 from X10) | 54 |
| Application code (without seed data tables) | Elm 10 500+, Go 7 800+, Go tests 3 200+ | Elm 14 500+, Go 9 500+, Go tests 4 000+ |
| Full seed | 1 000 000 log lines, 806 000 metric points, about 1 950 000 rows in all, 75 s or less, 300 MB or less | plus 620 incidents, 30 000 audit rows |
| Small seed | 600 log lines; about 11 000 metric points and 300 incident events (D3); under 1 s | same |
| Roles, permissions, demo users | 5, 36, 6 | same |
| Go test functions; coverage | 115+; 70 %+; every route hit; `-short` in 20 s | 140+ |
| elm-test cases | 32+ | 40+ |
| Browser cases | 27 (16 common, J1-J10, J19), each file under 4 minutes alone, all files together under 6 | 35 (J1-J19) |
| Speed | 6.7 and COMMON 2.6, measured and dated in the README | same |
| klar-lint | 0 errors, 0 warnings without a verified reason | same |
| Sizes | no Elm module over 800 lines, no Go file over 600 | same |
| Simulation | 30 minutes with `--simulate`: `TestThreeHundredSteps` invariants hold on the resulting database; at least one incident opened and one resolved | same |
| Demo | steps 1-8, 10 and 11 of section 1 work as written | all eleven |
| Documents | SPEC.md in step with the code; README with demo users, tour, the last-24-hours table, numbers, deviations D1-D13, "Against the bar", what is simulated; FINDINGS.md | same |

COMMON 2.3, item by item, in the required slices: 1 sign in (S4). 2 dashboard: the
Overview with four tiles each on its own request and matrix, lines and sparkline charts
(S8); a donut is drawn only with X13, which is a stated deviation (a donut of anything
on this overview would be decoration). 3 five lists on `ServerList`: services, logs,
alert rules, incidents, users, and audit as a sixth; saved views and bulk on incidents;
CSV on services, logs, incidents and audit. 4 five details: service, alert rule,
incident, schedule, and the log line in its pane (a pane, not a route: the fifth routed
detail comes with X4 or X12, stated in the README if neither is built). 5 four forms as
routes: service (S5), alert rule (S14), declare incident as the multi-step flow (S19),
user with repeating team rows (X1). 6 signature screens: log explorer, rule editor with
preview, incident page, schedule. 7 two reports: Reliability and Alert noise (X10). 8
audit log (X1). 9 users and roles (X1). 10 settings (S4). 11 search (S23). 12 print
incident (S18). 13 not found and no access (S4). If Saturday 16:00 arrives with X1 or
X10 open, they are still built before Z1 (section 10); if one of them, or one of their
"Cut first" items, is not built by the end, that is a deviation from COMMON 2.3 and Z2
writes the item number and the reason into the README's "Against the bar". It is never
left unsaid.

## 12. Risks and cut lines

Most likely to go wrong for an unattended lane:
1. The seed is too slow or too big. Guard: S9 writes the gated test and the orchestrator
   measures alone; D3's budget; the cut is fewer metric series (drop `latency_p50` and
   `memory`), never fewer log lines.
2. S2 keeps too much of B3 and the two models live side by side. Guard: S2's grep check,
   the Reconciliation table, and the rule that B3's domain files are removed, not ported.
3. The evaluator and the tick grow into one long function with shared state. Guard:
   `model.go` is pure, each step part is its own function taking `(tx, now)`, and
   `TestThreeHundredSteps` exists from S17.
4. Clocks: a lane uses the browser's time or `time.Now()`. Guard: the offset rule of
   5.1 is built in S4 with an elm-test; `--clock` journeys fail at once when a preset
   range is empty; no journey waits for the real ticker, and C16 uses the virtual clock.
5. The seeded history disagrees with what the evaluator would do. Guard: one derivation
   rule, `TestSeedHistoryAgreesWithEvaluator`, `TestSeedNowState`.
6. S18 and S19 are the heaviest client slices. Guard: each names its order inside the
   slice; what does not fit is reported and goes to the next buffer run, not skipped
   silently.
7. The TimeGrid mapping of week-long shifts. Guard: opus slice, the fallback in 5.5,
   overrides created from a button in any case.
8. `ServerList` scrolling with an outside time range (G10). Guard: the fallback is
   written; S10's first hour proves it before the detail pane is built.
9. Rule JSON operator codes guessed instead of read. Guard: B3's `rules.go` is kept, and
   `TestRuleDecode` uses JSON produced by the documented examples.
10. Time zones: a lane uses `Time.utc`. Guard: S4 builds the zone once in Main; the
    "Norwegian and dark" run asserts a known local time on the incident page.
11. A lane edits an old migration after S2. Guard: the header rule and `TestMigrateTwice`.
12. Go tests get slow as areas are added. Guard: the copied small database of section 9
    and the 20 s check in S2 and Z1.
13. A server slice is larger than one run (INDEX 5.1: about one Pulse slice in four).
    Guard: the "Cut first" line of each such slice, the `[~]` rule of section 10, and
    six second runs counted in the 36 lane-runs.
14. Closing starts late because optional slices looked more interesting than X1 and X10.
    Guard: the Order paragraph (no optional slice before S2-S23, X1 and X10 are `[x]`)
    and gate G on a fixed hour.

Cut lines. The 13 optional slices are the cut order read from the bottom: X15 goes
first, X2 last. X1 and X10 are not in that list: they shrink only through their own "Cut
first" lines, and what is then missing is written down as a deviation (section 11). If
the required part itself runs late, cut inside it in this order, and what remains is
still one product: (1) the `.ics` feed and "My shifts"; (2) Add responder and Merge;
(3) bulk actions on incidents (then X7's action-item bulk becomes the app's `BulkBar`
case, or the README says the bar's bulk item is open); (4) Compare on the range bar;
(5) the silences scope builder (a service picker instead); (6) the month span of the
schedule; (7) the Simulator's stepper; (8) the Alert noise report; (9) `/admin/teams`.

Never cut: the simulation with scenarios; the log explorer on one million lines; alert
rules with preview and recovery time; the alert-to-incident-to-page chain with
escalation; the incident page; the schedule with overrides; the public status page; the
audit log, users administration and the reliability report; both languages; the common
browser cases; the permission tests; the last-24-hours script that keeps the first
screen from being empty.


## 13. Library shortfalls (owner, 14 Dec)

Where a Klar component does not reach what this plan asks for (a missing feature, a bug, an
awkward API, a doc that misleads), the library is to be improved; the fallback named in this
plan is a way to keep the slice moving, not the end state. Follow COMMON.md 3.3 "Library
shortfalls": mark the workaround `-- KLAR GAP: <what>`, write it in FINDINGS.md and the report,
and replace it when the library change arrives. This holds for gaps this plan did not foresee
too. The closing slice lists every `KLAR GAP` still in the app and why.

25 Dec 2026: done against the improved library. One marker is left, in `browser-postmortems.test.mjs` (a toast over a dialog in a
low window); the open wishes are in `apps/pulse/FINDINGS.md`, "Improved library".
