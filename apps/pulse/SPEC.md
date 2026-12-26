# Pulse: specification

Updated 24 Dec 2026 (slice Z2). The product and the slice order are in the build plan
(`plans/apps/pulse.md`, sections 1-3 are the source of this file).

Pulse is the operations console of **Brygga Commerce AS**, a fictional Nordic e-commerce and
payments platform (Oslo, 64 engineers, 32 services). It shows how the system is doing (metrics,
logs, errors), tells the right person when it is not (alert rules, on-call, escalation), carries
the response (incidents, timeline, status page) and the learning afterwards (postmortems, SLOs,
a reliability report). The server simulates the platform from a deterministic model. Elm client,
Go `net/http` server, SQLite (`modernc.org/sqlite`). English and Norwegian, light and dark.
All data is synthetic; seed text is English.

## Roles

Five roles, 36 named permissions (`server/auth.go`, table `permissions`). A route names the
permission it needs; the client only hides or disables.

| Role | Demo user | Team | In short |
|---|---|---|---|
| `admin` | Ingrid Solberg | Platform | everything, users and roles, simulator, audit |
| `lead` | Marcus Lindqvist | Payments (lead) | as engineer, plus manage incidents, publish postmortems, edit schedules and policies of own team |
| `engineer` | Aisha Rahman (Payments), Jonas Økland (Payments, Platform) | | respond to incidents, edit rules, services, dashboards and SLOs of own teams |
| `comms` | Emma Nygård (Support) | | read operations, declare incidents, add notes, edit the status page, post public updates |
| `viewer` | Thomas Berg (Finance) | | read-only; no logs (they may hold customer data) |

| Permissions held by | Count |
|---|---|
| admin | 36 |
| lead | 32 |
| engineer | 26 |
| comms | 15 |
| viewer | 8 (the `*.read` of service, metrics, incident, oncall, status, report, slo, dashboard) |

Per-record rule (`ownsTeam`, `auth.go`): a service, alert rule, SLO, schedule, escalation policy
and dashboard belong to a team. `lead` and `engineer` change one only as a member of that team,
otherwise 403 `notYourTeam` naming the team. Everyone with the read permission sees all records.
Support and Finance (Emma, Thomas) are departments, not engineering teams: they have no team row.

## Conventions (COMMON 1)

- API under `/api`, no version segment and no extra header. Every answer error is a `Problem`
  (`code`, `message`, `fields`, `current` with a conflict). Codes are camelCase.
- A write is registered with `s.write(permission, ...)` through the route table (`routes.go`): JSON,
  an `Idempotency-Key` of 1-120 characters, one transaction, audit row, stored answer. Sign-in and
  the demo switch need no key. `query` routes read only (none yet).
- Moments in answers are Unix milliseconds in fields named `at` or ending in `At`. Stored as
  UTC RFC 3339 text. The server clock is `c.now()`; `--clock <RFC 3339>` (with `--demo`) freezes it.
- Lists: `page`, `pageSize` (1-200), `sort`, `dir`, `q`, `from`, `to` (`YYYY-MM-DD`); an unknown
  value is 422 with the parameter in `fields`. From S3 the filter bar sends one `rule=` (deviation D4).
- Messages are written in both languages where they are made (`c.Say(en, nb)`), in the language the person saved; a request without a person follows `Accept-Language`.
- Preferences: one JSON object `{"locale","mode","density"}` per user, `PUT /preferences`.

## Data model (migrations 1 `foundation`, 2 `catalogue`, 3 `telemetry`, 4 `logs`, 5 `alerting`, 7 `oncall`, 8 `incidents`)

Migration 5 (S11): `alert_rules(id, name, description, team_id, level, scope_json, condition_json, agg, window_minutes, for_minutes, recover_minutes, no_data, action, incident_severity, runbook_md, enabled, version, created_by, created_at, updated_at)`, `alert_states(rule_id, service_id, state ok|pending|firing|silenced, since, clear_since, values_json)`, `alert_events(id, rule_id, service_id, from_state, to_state, at, values_json, incident_id, acked_by, acked_at)` (one row per transition into or out of `firing`), `silences(id, name, scope_json, rule_id NULL, starts_at, ends_at, reason, on_status_page, status_post_id, created_by, version)`.

Migration 3: `metric_series(id, service_id, metric, unit)`, `metric_points(series_id, tier 60|3600, ts, value, peak)` WITHOUT ROWID, `fault_episodes(id, service_id, kind, cause, magnitude, started_at, planned_end, ended_at, deploy_id, injected_by, scenario)`.

`users(id, email, name, role, title, time_zone, active, password_hash, version, created_at)`;
`klar_sessions`, `klar_idempotency` and `klar_audit(id, at, user_id, user_name, action, entity, entity_id, summary, detail, idempotency_key)` (owned by klar-go; a K1 migration moves the old `sessions`, `idempotency` and `audit_log` rows over and drops those tables, B18); `preferences(user_id, json)`; `teams(id, key, name, color_hex,
version)`; `team_members(team_id, user_id, is_lead)`; `saved_views(user_id NULL, list, json,
updated_at)` (NULL user = locked shared views, two per list `incidents`, `logs`, `deploys`);
`notifications` (from S17); `sequences` (`nextNumber`, incident numbers from 1000).
Migration 2 `catalogue` (S3): `services(id, key, name, kind, tier, team_id, description, runbook_url,
repo, language, policy_id, version, archived_at)`, `service_tags`, `service_status` (written by the
evaluator, never by a person, so it takes no part in `version`), `service_dependencies(service_id,
depends_on_id, mode, critical)` (no cycle: 422 `wouldCycle` on `dependsOn`), `hosts`, `deploys`.
Later slices add their migrations at the end of the list (telemetry S6, ...).

## Routes built (S2, S3)

| Route | Permission |
|---|---|
| `GET /api/health` | none: `{"status":"ok","app":"pulse","schema":n}` |
| `POST /api/session` (sign in), `GET`, `DELETE /api/session` | none; signed in |
| `PUT /api/preferences`, `PUT /api/profile` (name, time zone from 12, `version`) | signed in |
| `GET /api/demo-users`, `POST /api/demo-session` (switch demo user) | only with `--demo` |
| `GET`, `PUT /api/saved-views/{list}` | signed in |
| `GET /api/users` (`active=1` is the picker; without it `user.admin`), `GET /api/teams` | `service.read` |
| `GET /api/audit` (entity, action, user, q, from, to) | `audit.read` |
| `GET /api/services` (`rule`, `q`, sort name, key, tier, kind, team, status, errorRate, p95), `GET /api/services/export.csv`, `GET /api/services/{key}` | `service.read` |
| `POST /api/services`, `PUT /api/services/{key}` (needs `version`; body `teamKey`, `tags`, `dependsOn[{key,mode,critical}]`) | `service.edit` + `ownsTeam` |
| `DELETE /api/services/{key}` (archive, 204; the button is on the service page, for an administrator) | `service.archive` |
| `GET /api/services/{key}/dependencies`, `/impact`, `/deploys` | `service.read` |
| `GET /api/alerts` (firing; `level`, `service`, `acked`, `q`; sort level, at, service, rule), `POST /api/alerts/{eventId}/ack` (409 `alreadyAcknowledged`, `notFiring`), `POST /api/alerts/unack {eventId}` (the same person, 10 s; 409 `tooLate`, `notAcknowledged`) | `alert.read`; `alert.ack` |
| `GET /api/alert-rules` (`level`, `action`, `team`, `enabled`, `q`, `service=<key>`), `/alert-rules/{id}` (with `states` per service, `measured`: the service its chart is about, and the trail), `/alert-rules/{id}/events` | `alert.read` |
| `POST /api/alert-rules`, `PUT /api/alert-rules/{id}`, `PATCH /api/alert-rules/{id}/enabled`, `DELETE /api/alert-rules/{id}` (204; 409 `inUse` while a live silence names it) | `alert.edit` + `ownsTeam` |
| `GET /api/silences` (`state=active,scheduled,ended`, `q`) | `alert.read` |
| `POST /api/silences`, `PUT /api/silences/{id}`, `POST /api/silences/{id}/end` | `alert.silence` |

Decisions of S3 (14 Dec): the list filter is `rule=` only (D4). `openIncidents` is 0 until S16.
Decisions of S6 (15 Dec): `errorRate` and `p95` are the last 60 minute points (summed errors over summed
requests; mean p95), `spark` the 24 hourly error rates, and the list sorts on the same two expressions through a
join on `metric_points`. `GET /api/metrics/query` and `/metrics/matrix` need `metrics.read`; the step table is plan 5.1;
buckets of 30 and 90 day ranges are UTC days. The model fills ticks the table lacks, inside the retention
(24 h of minutes, 90 d of hours); `compare` is always computed from the model. Telemetry seed: 7 series per
service, tier 60 and 3600 (small: 60 + 48 points, full: 1 440 + 2 160), 14 / 1 830 fault episodes of which five are
the script of plan 3.4 (the four deploy-linked ones match `scriptedDeploys`); random episodes keep out of the last 26 hours. Seeded
service statuses are derived since S11 (below). Open incidents
are looked up in the tables `incidents` and `incident_services` when S16 creates them (nothing is open before).
Decisions of S11 (16 Dec): the evaluator (`evaluate.go`, step 4 of the tick, also once at the end of `catchUp`) reads the last 60 minute points once, truncates the clock to the minute and moves each (rule, service) pair through ok, pending, firing and silenced. `error_rate` is summed errors over summed requests of the window; the other fields use `agg`; a field with no point (or a rate over zero requests) is no data, which follows the rule's `no_data` (`ok` reads as the condition being false, `alert` as true). Firing needs `for_minutes` of holding (0 fires at once); leaving firing needs `recover_minutes` of the condition being false in a row. A silence covering the pair makes it `silenced` and writes no event, except that a firing alert that becomes silenced writes one event out of firing. When a silence ends the pair starts again from ok. A rule that is disabled, deleted or whose scope no longer holds a service has its states removed (an event out of firing is written first). `service_status` is derived after every pass (maintenance while a silence with `on_status_page` covers the service, else outage for a firing critical rule, degraded for a firing warning rule, else operational) and a row changes only when its status does; the tick never touches `services.version` or `alert_rules.version` (rule V). Scope whitelist: `service`, `team`, `tier`, `kind`, `tag`; condition whitelist: `error_rate`, `latency_p50`, `latency_p95`, `requests`, `cpu`, `memory`, `saturation`; a scope or condition with no complete condition, or a scope that matches no service now or names a service, team or tag that does not exist (also under "is not"), is 422 on `scope` or `condition`. A rule that pages needs `incidentSeverity`. Acknowledging an alert (S11) only marks its newest firing event; from S16 an alert with action `page` is acknowledged through its incident. The seed (area 5 `alerts`) writes the catalogue of plan 3.4 (46 rules in the full seed, the 8 starred in the small one, rule 12 with the 120-character name), four silences (one ended yesterday, one planned, one active on `legacy-batch` and `task-queue` that is on the status page, one ended a week ago), then replays the evaluator over the last three hours (the small seed's 60 stored minutes) and derives the service status.
`GET /api/session` answers `user` (with `teams`), `permissions`, `preferences`, `demo`, `services` (key and name of the live ones) and `tags` (those in use), which the scope builders and the filters offer, `now`
(Unix ms), `zone {name, offsets[{at, minutes}]}` (UTC offsets from 400 days before to 400 days
after now, so the client needs no time zone database) and `teams` (every team with members).

## Two years of incidents (X2, 24 Dec 2026)

Seed area 10 `history` writes incidents below INC-1000 for the 24 months before the newest 31 days: derived from the fault episodes in the full seed, 40 made up in the small one. No migration. An incident older than 90 days has no `alerts` and its chart card names the retention. The reliability report covers the 24 months unchanged.

## Postmortems on the server (X3, 24 Dec 2026)

Migration 11 `postmortems` (`postmortems`, `postmortem_reviews`, `postmortem_comments`, `action_items`), seed area 11. One postmortem per resolved incident. States: `draft -> in_review -> published`, or back to `draft` when a reviewer rejects; the reason is then a comment. Publishing needs every named reviewer's approval (409 `needsApproval`) and no open thread (409 `openComments`); an edit outside `draft` is 409 `notDraft`. The body of a 409 has the postmortem as it is now. A reviewer is an active person who may comment and is not the author; a named reviewer needs no `postmortem.review`. Asking for a review again drops the older decisions. Action items stay editable after publishing; `wontfix` needs a reason; overdue means open with a due date before today in the reader's time zone.

| Route | Permission |
|---|---|
| `GET /postmortems`, `/postmortems/:id`, `/action-items`, `/action-items/summary` | `incident.read` |
| `GET /action-items/export.csv` | `export.csv` |
| `POST /incidents/:number/postmortem`, `PUT /postmortems/:id`, `POST /postmortems/:id/request-review`, `PATCH /action-items/:id`, `POST /action-items/bulk` | `postmortem.edit` |
| `POST /postmortems/:id/review` | `incident.note`, and a named reviewer or `postmortem.review` |
| `POST /postmortems/:id/publish` | `postmortem.publish` |
| `POST /postmortems/:id/comments`, `/postmortem-comments/:id/resolve` | `incident.note` |

`/overview/me` has `reviews` and `actionItems` (due within seven days); `/search` has `postmortems`.

Screens (X4): `/postmortems` (`g m`; `ServerList` with filters status, root cause, team, severity, author), `/postmortems/:id` (the document with its contents, tiles, `ApprovalFlow`, `CommentThread`, action items; Request review, Approve, Return for changes, Publish by state and permission, and the reason beside a disabled Publish), `/print/postmortem/:id`. A resolved incident has a card that starts or opens its postmortem. The overview's "For you", the notification inbox and search open it too. A comment that is written but not posted holds the leave guard.

Screens (X7): `/postmortems/:id/edit` (`postmortem.edit`, only a draft: root cause, the document in a Markdown editor with "Insert timeline", the action items as rows; a 409 offers the other version; a dirty draft holds the leave guard) and `/action-items` (`incident.read`, `g t`: three tiles from the server, each a link that sets its filter; filters status, owner, team, priority, due, closed; quick filters Overdue and Mine; open ones first, by due date). With `postmortem.edit` a row menu marks done, reopens, reassigns or says Won't fix with a reason, and the bar does the first and third with many. Marking done has Undo. The editor sends no status, so an item keeps the one it has; the bulk "done" leaves items that will not be done alone.

## Incidents on the server (S16, 16 Dec 2026)

Migration 8 `incidents`: `incidents`, `incident_services` (the primary service is always one of them), `incident_alerts`, `incident_events`, `pages`. Reads: `GET /incidents` (rule= filter on status, severity, source, service, title, commander, opened; sort number, opened, title, service, severity, status, commander; q also matches `INC-n`), `/incidents/export.csv` (formula guard), `/incidents/:number` (detail: services, alerts, pages, policy, `suspectDeploy`, `runbooks`, `similar`, `postmortemId` always null until X3), `/incidents/:number/events?before=<event id>&limit=` (newest first, `hasMore`, `nextBefore`). Writes: `POST /incidents`, `/notes`, `/ack`, `/mitigate`, `/resolve` (`{force}`), `/escalate`, `/responders` (`{userId | scheduleId, message}`), `PATCH /incidents/:number` (title with `incident.respond`; severity, `commanderId`, `commsId`, `services` (keys) with `incident.manage`; `version` required), `/reopen`, `/merge` (`{intoNumber}`), `POST /incidents/bulk` (`{action: ack|mitigate|resolve, numbers | matching + rule + q + except, force}`, answers `{done, skipped: [{number, code, reason}]}`, 500 at most) and `POST /deploys/:id/rollback`.

Decisions. A transition takes no version (rule V). Refusals are 409 `badTransition`, `alreadyAcknowledged` (names the first person), `alertStillFiring` (unless `force`), `reopenWindow` (resolved more than 7 days ago; a new code, not in plan 6.3) and `noMoreLevels`. A POST without arguments needs no body. `escalation_level` counts steps, not positions: step k pages level ((k-1) mod n)+1, and a policy allows n x (repeat+1) steps; a level nobody covers is skipped with an `escalate` event and still counts. `next_escalation_at` is now plus the delay of the level just paged, also after the last step (S17 writes the "ran out" event when it falls due); a manual escalate of an acknowledged incident leaves the timer empty. Paging writes a `pages` row (channel push, then sms, then phone), a `page` event and a `notifications` row; a responder added by hand has page level 0. Server-written event bodies are English with the facts in `data`, so the client can write Bokmål. A title change is a `status` event (data.field = title); commander, comms and services are `assign`. Suspect deploy: the newest deploy of an incident service in the 90 minutes before it opened, the one that started its episode first. Merge folds services and alerts into the target and resolves the source with `merged_into_id`. Rollback ends the episode the deploy caused and writes a `rollback` event on each open incident of the service (needs `service.edit` and the service's team).

X9 (24 Dec 2026): `GET /logs/patterns` (`logs.read`, the list's parameters): the 50 commonest message templates, `{items: [{pattern, text, level, count, services, first, last, sample}], capped, scanned}`, over at most the newest 250 000 lines. The rule knows `pattern` (`is`, `isNot`; an unknown number is 422). `/logs/live` (`logs.read`) reads `GET /logs/tail` every 2 s with the explorer's `search` and `rule`, keeps 500 lines, and goes on asking while paused so it can say how many wait. A query the server refuses ends the asking; so does leaving the page. The range is not carried over and not brought back.

X13 (24 Dec 2026): `GET /dashboards` (all, the person's starred ones first) and `GET /dashboards/:id` with the panels in order, `dashboard.read`. `POST /dashboards` `{title, description, teamId, panels}`, `PUT /dashboards/:id` (the same with `version`; a panel keeps its id, one left out is deleted; an old version answers 409 with `current`), `DELETE /dashboards/:id` and `POST /dashboards/:id/panels` (one panel, no version), `dashboard.edit` and the team. A panel is `{id, title, kind, metric, agg, scope, groupBy, span}`: at most 24 on a dashboard and 200 dashboards in all, known codes only, `scope` a rule over the service fields or null, else 422 with `panels.N.field`. `PUT /dashboards/:id/star` `{starred}` with `dashboard.read`: the person's own. The team of a dashboard is chosen when it is made and does not change. Every panel asks `/metrics/query` by itself.

X14 (24 Dec 2026): `GET /errors` (table list; `q`; rule over `status`, `level`, `service`, `team`, `assignee`, `regressed`; each row with `days`, the events of the last seven days), `GET /errors/:id` (frames, `introduced`, `regressedBy`, 48 hours of events and deploys, the ten busiest hosts and versions, the newest line, incidents open when it was last seen) and `GET /errors/:id/events` (the newest 100 lines), `error.read`. `PATCH /errors/:id` `{version, status?, inNextDeploy?, assigneeId?}` (0 takes the assignee away; 409 with `current`) and `POST /errors/bulk` `{status, ids}` or `{status, matching, q, rule, except}`, at most 500, without versions, answering `{done, before, unchanged}` where `before` is the status they all had, or "" when they differed (then the page offers no Undo); `error.triage`, no team check. `events` is the number of lines kept now (seven days), not a total since the first. A decision about the status clears `regressed`. The simulator writes status and counters without touching `version`.

X15 (24 Dec 2026): the clients of `POST /schedules`, `PUT /schedules/:id`, `POST /policies` and `PUT /policies/:id` (`oncall.edit` and the team). The client refuses before Save what the server would: a repeat that is not daily or weekly on one weekday, a first day the repeat does not include, half a daily window. A saved schedule whose next 14 days have hours without anyone keeps the editor open and lists them. A 409 offers the other version.

X6 (24 Dec 2026): `GET /logs/facets` (`logs.read`; the list's own `since`, `until`, `q`, `rule`): `{facets: [{field, values: [{value, label, count}], more, capped, source}], scanned}`. Service and level read `log_rollup` on the histogram's terms, host and status count the lines, at most the newest 250 000. The rule knows `trace` too. `isNot` is now SQL `IS NOT` in every list, so a row without a value counts as "not this one". Seeded and simulated lines of a request share a trace with their neighbours (about four lines, at most 64 traces a minute), so a trace crosses services; the draw is kept, so nothing else in the seed moved.

X5 (24 Dec 2026): `GET /alerts/inbox` (`alert.read`; incident rows only with `incident.read`; order: what needs an acknowledge first, then critical, warning, info, then newest). sev1 and sev2 count as critical, sev3 as warning, sev4 as info. A firing alert with action `page` is listed alone only when no open incident holds it (an incident resolved with `force`). An alert under an active silence is left out at once, before the evaluator has moved it. `POST /alerts/ack` (`alert.ack`, `{serviceKey | ruleId}`, exactly one) takes the `notify` and `none` alerts and answers `{done, eventIds}`; 409 `nothingToAcknowledge`. `POST /alerts/unack` also takes `{eventIds}`: all or none. `/incidents/new?service=&title=` fills the first step. The incident menu has Merge into (`incident.manage`).

Seed area 7: 12 incidents, INC-1000 to INC-1011, in both sizes (INC-1000 the oldest, 240 events; 1008 to 1011 follow the scripted faults; 1005 has the `=SUM` title). Exactly two are open (1010 mitigated, 1011 acknowledged by Mari Eide), so no seeded incident is `triggered`: the plan's "two of every status" conflicts with "exactly 2 open" of `TestSeedNowState`, and the second won.

S17 (17 Dec 2026), seed: in the full seed only (`seedSize.incidentHistory`), `seed_incidents_history.go` derives one incident per group of paging alerts of the last 30 days that lie before the scripted last 26 hours: every firing `alert_events` row of a rule with action `page` goes through rule G in time order (join an open incident that has the service or a critical dependency of it, reopen one of the same rule and service resolved under 30 minutes before, else open a new one). Level 1 is paged from the schedule at the opening minute, ack 1-6 minutes later (a level 2 sms page when it took over 4), resolve 5-20 minutes after the last alert recovered, 2-6 notes by phase, titles from the 40 patterns by the rule's name (the newest 20 never repeat). Numbers continue from INC-1012, so the full seed has about 25-35 incidents; the small seed keeps its 12 so the tests of S16 hold. `GET /overview/me` also answers `onCallNow`: the schedules (id, name, span) this person is on call for at the clock's minute. A simulated person (a seeded user with no password) acknowledges the page they got with probability 0.85 by a stable roll (`TestSimulatedPersonAcksTheirIncident`); demo users never do.

## Screens

| Screen | State |
|---|---|
| 1 Sign in `/sign-in` (demo users) | built (S4) |
| 3 Services `/services` (ServerList, filter bar, `rule=` in the address, CSV link) | built (S4) |
| 4 Service `/services/:key` (facts, tabs Overview with four signal charts under the range bar, Dependencies, Deploys, History) | built (S8, 15 Dec): range, compare and refresh in the address (`range=7d&compare=week&refresh=10s`), pause button; latency chart is a combo with deploys as bars on the second axis |
| 2 Overview `/` (four tiles each on its own request, health matrix worst first, request and error lines, recent deploys) | built (S19, 16 Dec: the "For you" row from `/overview/me` with the on-call line (not for viewer and comms), unacknowledged pages and the person's incidents; open incidents; on call now; in `Page/Overview/ForYou.elm`; a "Next shift" line (the first shift that starts in the next 30 days, `nextShift` of `/overview/me`) for the roles that can be on call) (custom range, B16: two date-time pickers under the bar, `since=&until=` in the address; a click on a chart point narrows one step down the preset ladder, centred on the point) |
| 30 Simulator `/simulator` (clock state, four scenarios on a service, active faults with End, the chain deploy to page, advance one minute on a frozen clock) | built (S8); every step of the chain gets its time and a link as it happens (25 Dec), and says whether it has happened; a fault no deploy caused has no deploy step |
| 7 Log explorer `/logs` (scrolling ServerList in blocks of 100; the typed query is the table's `search=`, chips are `rule=`, the range is `range=` or `since=&until=`; histogram above with click-to-narrow; Splitter with the Event (JsonViewer) and Context (41 lines) tabs; row actions Filter for service, Exclude host, Show context (keys `f` `x` `c` on the open line, `/` query, `t` range, `p` pause, S23); query help Popover; CSV link; the server's own 422 sentence in `#log-query-problem`, with the histogram and the values of the last search taken away; "Searched the newest 250 000 lines" alert when the server caps; stacked pane and three columns at 390 px) | built (S10, 16 Dec). Needs `logs.read`. Every request carries the page's own `since`/`until` window (rounded to five minutes), not the list's params (fix 3441c758). X6 (24 Dec): the pane has five tabs, in `Page/Logs/Detail.elm`: Values (the eight commonest values of level, service, host and status with their counts; a press keeps only those lines and a second press takes the chip away, the minus leaves them out), Event, Context, Correlated (the lines of the trace over all services, ms from the first, the first error marked) and Fields (a plus and a minus beside each value the filter knows). Saved views (rule and query, not the range) with the two locked shared ones. X9 (24 Dec): Lines / Patterns, and Live tail opens `/logs/live` with the same query |
| 10 Alert inbox `/alerts` (`alert.read`, `g a`; `WorkQueue` over one row per open incident with its paging alerts and one per firing alert that nobody has taken; the pane has the measured value, the rule in words, 30 minutes of its metric against the threshold and the runbook; keys `e` acknowledge, Shift+E all of the service, Shift+R the rule on every service, `s` silence 1 h, `d` declare, `o` or Enter open; Undo in the toast; read again every 30 s) | built (X5, 24 Dec). An acknowledged incident stays, behind what still needs somebody. The overview's incident and alert tiles are links now |
| 15 Incidents `/incidents` (ServerList on `rule=`, filter bar on status, severity, service, commander, opened; saved views kept on the server with the two locked shared ones; bulk Acknowledge and Resolve over picked rows, or over all matching after a `ConfirmDialog` with the count and the filter in words; `incidents.csv` link) | built (S18, 16 Dec). Bulk Assign commander is built (S19, B25; `POST /incidents/bulk` with `action: assign` and `commanderId`, `incident.manage`, a resolved incident or the same commander is skipped with its reason). Not built: a team filter (the server has no team field); the Declare button (S19) is built |
| 16 Incident `/incidents/:number` (header with the clock, `StateMachine` with three events, keys `a` `m` `r` `n`, note composer `MarkdownEditor`, timeline with Load more and the suspect deploy as a row, side cards: responders with page results, services, linked alerts, suspect deploy, runbook, similar, the error-rate chart of the primary service from one hour before, the two window links) | built (S19, 16 Dec): the Actions `Menu` (Escalate now `e`, Add responder `+` in a `Modal` with a person searched on the server, Change severity (`s`) and Assign commander (`c`) for `incident.manage`; S23: Shift+P print, Ctrl+Enter add the note, a draft note survives an ended session, sent with the version) and Roll back on the Suspect deploy card behind a `ConfirmDialog` are built (`Page/Incident/Actions.elm`). Also built (S19 carry-overs, 16 Dec): the title is an `InlineEdit` (PATCH with the version, 5 to 140 characters), the side cards go into an `Accordion` of two groups under 600 px (the page reads the viewport width with `Browser.Events.onResize`; one column then), and the Linked alerts card shows the alert's state now (`state` next to the event's `to` in `GET /incidents/:number`). Public updates came with S21 |
| 26 Public status `/status` (no session, no shell; reads only `/api/public/status`; EN / NB switch, the browser sets the mode; overall banner, current incidents and maintenance with their updates in a `Timeline`, planned maintenance, components in cards per group with uptime over 90 days, a `Chart.heatmap` of 90 days per component, the past two weeks in an `Accordion`) | built (S21, 17 Dec). Screen 16 gained the public update composer: a `SegmentedControl` (Internal note / Public update), a `Select` for the status, a `Select` for the impact on the first update, a `Menu` of four templates, a preview and Post. Screen 25 is the next row |
| 25 Status page editor `/status-page` (`status.edit`: admin, lead, comms; components in cards per group, put in order by `Sortable` or its buttons, renamed in place, edited in a `Modal` with their services, groups moved; undo and redo with `History`, also by key; Save sends the whole page with its version, a 409 offers the other version or "Save mine"; the preview is the view of screen 26 over the draft; below, the open and planned posts with New post (incident or maintenance) and Add update, published at once) | built (X8, 24 Dec). A grid, not a `Splitter`: a splitter has a fixed height and would scroll inside the page on a phone |
| 17 Declare incident `/incidents/new` (`Spec.step` wizard: What with title, severity `Radio` and the service by `Select.serverSearch`; Impact with customers affected and summary; Review listing who is paged level by level from `/policies/:id/now`; one idempotency key per declaration, a second press is ignored while sending; server field problems go to their step with `Form.rejected`) | built (S19, 16 Dec); needs `incident.declare`. No `MultiSelect` of more services: `POST /incidents` takes one service |
| Shell paging signals (section 7) | built (S19, 16 Dec, `Paging.elm`): a Danger banner with Acknowledge while a page waits for the person, the document title starts with `(n) Paged ·`, the bell (`Indicator.count` with `aria-describedby`) opens `NotificationCenter` in a `Popover`; open, read, read all and dismiss go to the server; polled every 10 s |
| 30 Frame: settings, not found, no access (S4); sign-in lands on `/services`; `/print/incident/:number` (S18: no shell, light mode, the four times, services and the whole timeline as a table, a Print button that calls the `printPage` port; `public/print.css` hides it when printing); `/search`, `/print/postmortem/:id` | built: settings, not found, no access, print incident; `/search` built (S23, 17 Dec: `GET /api/search`, ten per entity by permission, highlighted, empty state with Clear, stale notice offline); `/print/postmortem/:id` (X4) |
| 13 Rule editor `/alert-rules/new`, `/alert-rules/new?from=:id` (duplicate), `/alert-rules/:id/edit` (one `Spec` with both builders as `Spec.conditions` + `Form.ruleBuilder`, whitelisted operators, sections What, Scope, Condition with aggregation, window, for and recovery, Action with severity shown only for page, Runbook in `MarkdownEditor`; preview panel after 600 ms of stillness: services in scope of all, matching now, firings per hour over 24 hours and the total; `matchCount` on both builders; version and `ConflictResolver` on 409; leave guard) | built (S14, 16 Dec). The team is one the person may write for, and a copy of another team's rule starts with the own team (25 Dec) |
| 5 Service form `/services/new`, `/services/:key/edit` (Form + Spec, server field problems, version and ConflictResolver on 409, Edit by permission and team) | built (S5, 15 Dec): LeaveGuard; depends-on is a `MultiSelect` with `serverSearch` over `GET /api/services?q=`; field labels in both languages; C5c, C9, C10 and C14 pass over the routes of S4 and S5 |
| 22 On call now `/oncall` (`CardList` of schedules: team, who now with `Avatar`, until, who next and when, a gap as "Nobody on call"; escalation policies as vertical `Stepper`s; My shifts as `ListItem`s with the `.ics` link and a `Calendar` with a dot per day on call) | built (S20, 17 Dec) |
| 23 Schedule `/oncall/schedules/:id` (`TimeGrid` week with a column per layer, Overrides and Final, 15-minute slots; a month of Final alone; Previous, Today, Next and a Week / Month `SegmentedControl`; gaps as red events and an `Alert`; "New override" `Modal` with a person `Select` of the schedule's members, two `DateTimePicker`s and a reason; an override moved or resized in the grid is saved at once (`pending` until the answer, springs back with the server's text in a toast when refused); the final schedule as a `Table`) | built (S20, 17 Dec). Since 25 Dec an event opens with a click or Enter (`Page/Schedule/Override.elm`): an override to be changed or, after a question, deleted (`DELETE /api/overrides/{id}`; 422 `ended` once it is over); a shift, a gap and an override of others as facts. Not yet: `Select.serverSearch` for any active person (members only). Shifts are cut per day by `Shifts.toEvents` on the zone's clock (plan 5.5, no fallback taken). |
| 29 Errors `/errors`, `/errors/:id` (`ServerList` with quick filters Unresolved, Regressed and Mine, `Chart.sparkline`, bulk decisions; detail: `CodeBlock` with the service's own frame marked, `Chart.combo` of events and deploys, two `Chart.bar`, `JsonViewer`, assignee `Select`, `SplitButton`) | built (X14, 24 Dec) |
| 27 Metric explorer and dashboards `/explore`, `/dashboards`, `/dashboards/:id`, `/dashboards/:id/edit` (`FilterBar`, `Select`, every `Chart` kind, `CardList`, `Layout.grid` with `columnSpan`, `Sortable`, `History`, `Modal`) | built (X13, 24 Dec) |
| 24 Rotation and policy editors `/oncall/schedules/new`, `/oncall/schedules/:id/edit`, `/oncall/policies/new`, `/oncall/policies/:id/edit` (`Spec.rows` with `Spec.recurrence`, `Sortable` for the order of the people, `Calendar` for the handoffs) | built (X15, 24 Dec) |
| 9 Deploys `/deploys`, 6 Dependencies `/dependencies` | built (X11, 17 Dec; saved views on the deploy list with the shared view "Rolled back"). Blast radius (W2, 24 Dec): `GET /services/:key/impact` marks a dependent `critical` when an unbroken chain of critical dependencies leads to it, and its `hops` are those of that chain; the page lists those as "Fails with it", first, and the others as "Loses something, keeps running"; a failed answer has Try again |
| 28 SLOs `/slos`, `/slos/:id` (`ServerList` with a `Progress` for the budget left and the two burn rates, a kind `SegmentedControl`; detail: `Stat` tiles, `Chart.meter` for budget used, two `Chart.lineRemote` (budget left per hour and burn rates, 48 hourly points), the incidents in the window; New / Edit `Modal` + `Form`, Delete behind a `ConfirmDialog`) | built (X12 client, 17 Dec); the burn-down is the server's 48 hourly points, not a point per day over the window; "Create burn-rate alert" opens `/alert-rules/new?service=KEY&burn=1h` with the scope and the condition filled; the service page has an SLOs tab (`Page/ServiceSlos.elm`) |
| 31 Audit, users, roles, teams `/audit`, `/admin/...`; reports `/reports/reliability`, `/reports/alerts` | built (X1, X10, 17 Dec) |
| 8 Live tail `/logs/live`; 18-21 postmortems and action items; search `/search` | built (S23, X3, X4, X7, X9) |

Every address in `Route.elm` has its screen. Z2 (24 Dec): the incident page draws the `StateMachine` at every width; the Alerts tab of a service needs `alert.read`; the overview's refresh also covers "For you", open incidents and on call now.

Tables (W1, 24 Dec): every list shows its columns without a sideways scroll from 1280 px in both languages, the state beside the name.
Hidden until the person asks for them with Columns: kind (services), level and first seen (errors), team and action (alert rules), number of
services (silences), duration (incidents), service and type (SLOs).

## Reconciliation of `03a010b` (S1) and `cede4bf` (S1b)

| File of `03a010b` | S2 | Written again by |
|---|---|---|
| `.gitignore` | kept | |
| `FINDINGS.md` | changed (B3 notes kept, S2 added) | every slice |
| `README.md` | changed | every slice |
| `SPEC.md` | changed (this file) | every slice |
| `elm.json` | kept | S4 adds test dependencies |
| `go.mod` | kept | |
| `go.sum` | kept | |
| `package.json` | kept | S4 (`verify`) |
| `public/boot.js` | changed (flags, two optional ports) | S4 |
| `public/index.html` | changed (print.css link) | |
| `scripts/run.mjs` | changed (`--simulate`, `--public`) | |
| `server/alerts.go` | removed | S11 |
| `server/auth.go` | changed (hash format, 36 permissions, `ownsTeam`, demo switch) | |
| `server/http.go` | changed (`/api`, wrappers, headers, embed) | |
| `server/incidents.go` | removed | S16 |
| `server/logs.go`, `logquery.go`, `seed_logs.go` | built (S9, B16): list, histogram, detail, context, tail, trace, CSV | S9 |
| `server/main.go` | changed (port 8806, flags, clock) | |
| `server/metrics.go` | removed | S6 |
| `server/migrations.go` | changed (one `foundation` migration, D10) | |
| `server/oncall.go`, `shifts.go`, `overrides.go`, `oncall_write.go`, `seed_oncall.go` | built (S15): layers, overrides (O1), gaps, policies, now/mine/.ics; migration 7 `oncall`; seed area 6 | S15 |
| `server/rules.go` | kept as `rule.go` | S3 (whitelist `toSQL`) |
| `server/seed.go` | changed (areas; area 4 `logs`) | S9 |
| `server/server_test.go` | removed | foundation tests in `foundation_test.go` |
| `server/statuspage.go`, `status_write.go`, `seed_statuspage.go` | built (S21): component state, 90-day row, uptime, posts and updates, the public answer, the silence link, the tick |
| `server/store.go` | changed (4 connections, named migrations, `nextNumber`) | |
| `src/Main.elm` | changed (sign-in and placeholder, 248 lines) | S4 |

Run B4's `cede4bf` (client, not in the 26): `src/Api.elm`, `Route.elm`, `Session.elm` and
`Page/{Overview,Metrics,Logs,Incidents,Incident}.elm` are removed because they speak `/api/v1`.
S4 (shell, routes), S8 (metrics), S10 (logs) and S18-S19 (incidents) write them again and may read
them with `git show cede4bf:apps/pulse/src/<file>`.

Decisions of S7 (15 Dec): the step order is episodes first, then points, so the model that writes the points knows the new faults. "Bad deploy" starts its waiting fault at the second minute boundary after the deploy (60-120 s, not exactly 60 s) so the first one-minute step still shows the old error rate. Retention runs when a step crosses an hour boundary and at catch-up. Tiles: `errorRate` and `latency` (p95 of tier-1 services) compare the last 60 minutes with the 60 before and carry 12 five-minute trend values; `incidents` and `alerts` answer 0 until S17 and S11.

Migration 4 `logs` (S9, 15 Dec): `logs(id, ts ms, service_id, host_id, level 1-5, template_id, message, trace_id, status, duration_ms, fingerprint)` with indexes on `ts`, `service_id`, `level` where >= 3, `trace_id` and `fingerprint`; `log_rollup(bucket, service_id, level, n)` per five minutes. L1: ids follow time. L2: the rollup sums to `COUNT(*)`. Decisions of S9: `level:error` means error and above (levels 4-5; a comma list means exactly those); the typed query is `service`, `level`, `host`, `status` (`500` or `5xx`), `trace`, `-` negation, quoted phrases and substring text, an unknown key or value is 422 on `q`; the chips travel as `rule=` (service, level, host, status, duration). A filter the indexes answer (service, trace, level >= warn, no negation, no text, no rule) gives an exact `total`; any other scans the newest 250 000 ids of the range and answers `capped: true, total: null` when the range holds more. The histogram reads `log_rollup` for service and level filters when both edges are on five-minute marks (bucket 5 minutes or wider), else the lines. The seed spreads lines evenly over time (no day/night curve; deviation from plan 3.4) and does not raise errors during fault episodes yet. `/traces/:id` of an unknown trace is an empty list, not 404. The small seed has 600 lines in the last hour, every second one on `payments-1`; the tick and the catch-up write whole minutes at the rate of the newest stored minute (10 a minute small, 100 full), up to seven days, and retention drops older lines on a rollup bucket edge. The full-seed budget test `TestFullSeedBudget` is written and gated, not run.


S13 (B20, 16 Dec): screens 11 (Alert rules), 12 (Alert rule), 14 (Silences) and the Alerts tab of screen 4 are built; the rule editor (13) is S14.

S14 (B23, 16 Dec): screen 13. The editor sends the same body to `POST /api/alert-rules` and `PUT /api/alert-rules/{id}` (with `version`); the preview is `POST /api/alert-rules/preview`, asked only when both builders hold a condition and every condition and group in them is complete, 600 ms after the last change (a token drops older timers and older answers). The scope builder counts "services in scope of all services" and the condition builder "services meeting it now of those in scope". Rule page: Edit and Duplicate (`alert.edit`); the rules list: New rule. At widths where form and preview do not both fit (the form keeps 640 px), the preview sits under the form. `GET /api/alert-rules` also reads the filter bar as `rule=` (fields `level`, `action`, `team`; `alertRuleFields`). The rules list sentence is `Rule.describe` of the condition plus `(<aggregation> over <window>, <for|at once>, recovers after <n> min)` in both languages (`Copy.Alerts.ruleSentence`). The silence list has a state filter (All, Active, Scheduled, Ended: the page parameter `state=`, kept in the address) and an Edit button on every silence that has not ended: the same modal, filled, saving with `PUT /api/silences/{id}` and the version it was opened on (a 409 shows the server's message and refreshes the list behind the dialog; the rule of the silence is sent back unchanged). The services of a silence are a field of its form: without a finished condition nothing is sent, and the problem stands at the field.


Decisions of S18 (16 Dec 2026): page shortcuts (`a` `m` `r` `n`) go in the shell's root list (`Pages.shortcuts`, `Shell.shortcuts ... pageKeys`), because `Shortcut.subscription` only hears a key pressed while nothing has focus and the shell focuses its content area. `PUT /saved-views/{list}` also drops a view that comes back with the key of a shared one: `SavedViews.encode` leaves the lock out (the server sends it as `locked`, the name Klar's decoder reads; until 25 Dec it was `isLocked` and no lock showed), so a client that sends back what it read would copy the shared views (the client filters them too). The timeline shows the suspect deploy as a client-side row at its own time once the oldest events are loaded. Event bodies are the server's English text; only their kind is translated.


Migration 9 `statuspage` (S21, 17 Dec): `status_page`, `status_components`, `status_component_services`, `status_posts`, `status_post_components`, `status_updates`. Routes: `POST /incidents/:number/updates` (`status.post`: admin, lead, comms; `{state, body, impact?, componentIds?}`; the first update creates the post from the incident (components from its services, impact from the severity unless given), later ones extend it, a resolved post is closed and the next update starts a new one; writes a public `update` event on the timeline), `GET /status-page` (with `version` and the services of each component), `PUT /status-page` (X8, `status.edit`; `{version, title, intro, components: [{id | null, group, name, description, services: [key]}]}` in the order of the page; names unique whatever the case, 1 to 40 components, field errors `components.<i>.name`; a component with an open or planned post cannot be removed; removing one takes it out of past posts), `GET /status-posts?incident=&open=1`, `POST /status-posts`, `POST /status-posts/:id/updates`, and `GET /public/status` through `klar.Public` (no session read; no user, author, internal note or incident number in the answer). Component state: the worst impact of open incident posts, else maintenance while a maintenance post is in progress. The 90 cells: 0 nothing, 1 degraded, 2 partial, 3 major; only partial and major minutes count as downtime (union per component) in `uptimePercent`, two decimals, over 129 600 minutes (decision of S21). A silence with `on_status_page` keeps one maintenance post in step on create, edit and end (`syncMaintenance`); a silence ended before it began removes its post; the tick (`advanceMaintenance`) moves scheduled to in progress to completed. Seed area 8: 9 components in 3 groups, 70 posts (8 follow resolved incidents, 7 completed maintenance, one planned maintenance 30 hours ahead), no open post. Not built: the silence form does not show the post, RSS or subscriptions.


Decisions of X1 (17 Dec 2026): administration and audit, screen 31 (six routes: `/audit`, `/admin/users`, `/admin/users/new`, `/admin/users/:id/edit`, `/admin/teams`, `/admin/roles`; a navigation group "Administration" by permission, `audit.read`, `user.admin`, `team.admin`). Server `admin.go`: `GET /users/:id`, `POST /users`, `PUT /users/:id` (name, email, role, title, timeZone, `teams` rows `{teamId, isLead}`, `version`; 422 field paths `email`, `role`, `teams.N.teamId` with N from 0; 409 `conflict` with `current`), `POST /users/:id/deactivate` (ends the sessions with `klar.EndSessions`; 409 `self` and `lastAdmin`), `PUT /teams/:id/members` (`members.N.userId`, team `version`), `GET /roles` (the 36 permissions by role, each role's active people). A new person has no password (the demo users are the only ones who can sign in). The last active admin cannot be demoted (422 on `role`). `GET /users` (without `active=1`) answers `version` and `lastSignIn` (the newest `auth.login` audit row) and reads `rule=` (fields `role`, `state`, `team`); `GET /audit` reads `rule=` (fields `actor`, `action`, `entity`, `date`) besides the older named parameters; `GET /audit/export.csv` has the same parameters and is itself audited. Client: `Api/Admin`, `Copy/Admin`, `Page/Audit` (Drawer with `Diff.fields` of `detail.changes`), `Page/Users` (`ConfirmDialog.typeToConfirm` with the person's name), `Page/UserForm` (`Spec.rows` of team and lead; `Form.Check.roundTrip` in `tests/UserFormTest.elm`; a 409 offers "Load their version" instead of the three-way resolver), `Page/Teams` (`Transfer`; a person added is not a lead, one kept keeps the mark), `Page/Roles` (read-only `PermissionMatrix`). Browser: `scripts/browser-admin.test.mjs` (J10, last admin, roles, teams, viewer).

Decisions of X10 (17 Dec 2026): reports, screen 31 (two routes: `/reports/reliability`, `/reports/alerts`; a navigation group "Reports" by permission: Reliability with `report.read`, Alert noise with `report.read` and `alert.read`). Server `reports.go`: `GET /reports/reliability` and `/reports/alerts` with `from` and `to` (days, both included; default the last 30 days; 422 on `from` when it is after `to` or the range is longer than 24 months), each with `/export.csv` (one row per table row, audited). One answer holds the tiles, the chart series and the table rows, built from one read of the rows. Reliability: incidents opened in the range, merged ones left out; MTTA mean of opened-to-acknowledged, MTTR mean of opened-to-resolved, impact minutes from opening to resolution (to now while open); weeks start on Monday (UTC), empty weeks are zeros. Alert noise: events into `firing`; a firing counts as paged when it opened or joined an incident; time firing runs to the next event out of firing for the same rule and service (still firing: counted in no median); recovered quickly is under five minutes. The alert report answers 403 without `alert.read`. No new migration: `incidents_opened` and `alert_events_at` serve the default range. Client: `Api/Reports`, `Copy/Reports`, `Ui/Report` (the `DateRangePicker` with 7 days, 30 days, 90 days and 12 months, the range in the address as `?from=&to=`, the server message shown at the picker, the CSV address), `Page/Reports/Reliability` (tiles, stacked bars by severity, two lines, services table with footer sums), `Page/Reports/AlertNoise` (tiles, firings per day, rules table linking to each rule); an empty range shows the empty state. Browser: J19 in `scripts/browser-admin.test.mjs`.

Decisions of the test round of 25 Dec 2026 (two testers, every role; ids in FINDINGS):

- `GET /services` fills `openIncidents`, and `sort=match` puts the name that begins with `q` first (the service pickers use it).
- A note or a public update that is being written is a draft like any form: leaving the page asks. So do members moved in `/admin/teams`.
- The first public update of an incident needs an impact. The timeline has the plain text of a Markdown note, with the formatted one under "Show details"; `/status` draws the Markdown.
- What another team owns is closed before the work: `Teams.ownedActions` and `Teams.notYours` on rules, SLOs, schedules, services and Roll back. The states of an incident name the missing permission. Links to pages a person may not open are not drawn.
- Bulk Resolve always asks. `POST /incidents/bulk` takes `force` with `resolve`; the answer dialog lists every skipped incident with its reason and offers to resolve those whose alert still fires. Reopen is in the incident's menu for seven days, for `incident.manage`.
- `POST /users/{id}/activate` (`user.admin`). `GET /users/{id}` has `duties`: the schedules and policies the person stands in, shown before a deactivation. From the moment of deactivation the person's shifts are gaps; "on call now", the declare review and the paging read the same shifts.
- Shifts are whole: a shift that touches the period asked for keeps its own start and end, also in `/oncall/mine` and the `.ics`.
- The schedule shows seven days from the chosen day, today at first, not a week from Monday: today is the first column on a phone too.
- A metric window that begins before the minute points are kept reads the hour points.
- `GET /simulator`: a step of `chain` has `ref`, the id or number its link opens. `chain` has six steps, or five without `deploy` when no deploy caused the fault. Only what came after the scenario was run is in it: migration 14 `episode-before` keeps the newest alert event and the pending rules of that moment (`event_before`, `pending_before`), and a rule that waited already is pending from the start of the fault once it fires. A rule that fires already does not fire again, so it is not in the chain. A step of the clock shows no toast.
- A number in a rule may be written with a decimal comma. The units stand in the labels ("Error rate (%)"), because a rule field has no unit of its own.
- An action of the audit log is shown in words; its filter still takes the code.
- An administrator who gives up the own role is asked first. The server still refuses the last one.
