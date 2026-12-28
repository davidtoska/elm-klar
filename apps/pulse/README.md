# Pulse

The operations console of Brygga Commerce AS, a fictional Nordic payments platform: metrics,
logs, alert rules, incidents, on-call and a status page. Elm with Klar, a Go `net/http`
server and SQLite (`modernc.org/sqlite`). English and Norwegian. All data is synthetic.

See [SPEC.md](SPEC.md) for the target and [FINDINGS.md](FINDINGS.md) for the friction met
while using Klar. The build plan is [plans/apps/pulse.md](../../plans/apps/pulse.md).
Start with [the tour](#guided-tour), or see what is met and what is not under [Against the bar](#against-the-bar).

## Improved library (25 Dec 2026)

Pulse uses what the library and klar-go gained after it was built; the workarounds are gone but one, in a browser test (FINDINGS,
"Improved library"). New for people: the incident page has the state machine at every width, a conflict takes the focus when it appears and
no longer undoes a changed dependency, and exported files are in the language chosen in the app. Both conflicts go through `src/Merge.elm`.

## Slice W2 (24 Dec 2026)

W2 finishes screen 6 as the plan has it: the blast radius follows critical dependencies. `GET /services/:key/impact` answers `critical` for
each dependent, and the page shows what fails with the service apart from what only loses a part. Tests: `TestServiceImpactHops` and
the tree case of `browser-deploys.test.mjs` (both lists, a service nothing depends on, a failed answer and Try again). Ten minutes in the browser with the simulator running found the log
explorer scrolling sideways at some times of day (a chart label, see FINDINGS); fixed and tested at 12:31.

## Slice W1 (24 Dec 2026)

W1 repairs what Z1 and Z2 left red. Eight tables (services, errors, alert rules, silences, incidents, postmortems, SLOs, users) hid
columns behind a sideways scroll at 1280 px, among them whether a rule fires and whether an SLO is within its budget. They fit now:
the state stands beside the name, and on the six lists where something had to go (kind; level and first seen; team and action; number of services;
duration; service and type) the Columns button brings it back. `browser-pass.test.mjs` measures eleven tables in both languages.
The alert evaluator reads the last hour of the metrics that enabled rules name, and the five hours before it only for the
six-hour burn and services with an SLO (`loadRulePoints`, `TestRulePointsAreEnough`); most Go tests run in parallel. The unexplained failure
of the simulator case is explained (FINDINGS, W1): a click soon after a scroll in a long `Select` can be lost.

## Slice Z2 (24 Dec 2026)

Z2 measures Pulse against the bar (the table at the end) and closes what the measuring found: every role goes through 47 addresses
in `scripts/browser-roles.test.mjs`; a viewer no longer asks for alert rules on a service page; the overview's "For you", open
incidents and on call now follow its refresh; seeded alerts no longer fire twice without
an end between; silences say which service they cover; the Norwegian word for a silence is "demping" everywhere (outage is "stans");
the slow Go tests run in parallel. `invariants_test.go` holds the rules a database must keep after any time of simulation.

## Slice X7 (24 Dec 2026)

The postmortem editor and the action items: `Page/PostmortemForm.elm`, `Page/ActionItems.elm`; `Context.Undoable` is a toast with an Undo button whose request is data (`Pages.undo` sends it), so it works after the person has gone to another page. Browser cases in `scripts/browser-postmortems.test.mjs`, form round trip in `tests/PostmortemFormTest.elm`.

## Slice X4 (24 Dec 2026)

Postmortems in the client: `Page/Postmortems.elm`, `Page/Postmortem.elm`, `Page/PostmortemParts.elm`, `Page/PrintPostmortem.elm`, `Api/Postmortems.elm`, `Copy/Postmortems.elm`; browser file `scripts/browser-postmortems.test.mjs` (J11 from start to publish with three roles, the viewer, print, Bokmål at 390 px).

## Slice X3 (24 Dec 2026)

Postmortems on the server: `postmortems.go` (list, detail, the draft with impact numbers and the timeline), `postmortems_write.go` (the state machine and comments), `action_items.go` (list, tiles, CSV, change, bulk). Seed area 11 (`seed_postmortems.go`) writes one for each resolved SEV1-2 incident except the newest, at most 180: one waits for Marcus Lindqvist's review with an open comment, one is a draft of Aisha Rahman, one action item was due yesterday.

## Slice X2 (24 Dec 2026)

X2 gives the store 24 months of incidents. Seed area 10 `history` (`seed_history.go`): the full seed derives them from the fault episodes older than 31 days (each reached service, each enabled paging rule, the model at the episode's middle minute, then rule G), the small seed makes 40 up. Measured on the full seed (24 Dec, other work on the machine): 545 incidents, 515 of them older than 31 days, 7 646 events, 645 pages; first start 57 s. Their numbers end at INC-999, so a lower number is always an older incident and the next declared one is unchanged. Alert events and metrics are kept 90 days: an older incident has no linked alerts and its chart card says so. An existing database gets the history at the next start. The audit log stays at the seed's own rows (the plan's 30 000 are cut). Go tests: `seed_past_test.go` (6, one gated by `PULSE_FULL=1`).

## Slice X11 (17 Dec 2026)

X11 adds Deploys (screen 9, `/deploys`) and Dependencies (screen 6, `/dependencies`). Server: `GET /api/deploys` (`deploys_feed.go`: the list contract with `followedByFault`, filters team, service, author, status, version through `rule=`) and `GET /api/deploys/:id/impact` (two records, 30 minutes before and after, error rate, p95, requests, CPU read from the model, plus the incidents opened on the service within 90 minutes after). Client: `Page/Deploys` (ServerList, Drawer with Compare and only differences, incidents links, Roll back behind a ConfirmDialog) and `Page/Dependencies` (lazy Tree in both directions, SegmentedControl, Splitter, facts and blast radius). Browser file `scripts/browser-deploys.test.mjs` (J16 and the tree). Not built: the seeded shared saved view "Rolled back" and a SavedViews bar on the deploy list.

## Status (slice S23, 17 Dec 2026)

S23 (B26) adds keyboard, search and resilience. Server: `GET /api/search?q=` (`search.go`: ten services, incidents and alert rules each, a list the role may not read is absent; an incident is also found by `INC-n`), Go test `TestSearchRespectsRole`. Client: `/search` (`Page/Search.elm`, `Api/Search.elm`, `Copy/Search.elm`; the query in the address, highlighted hits, an empty state with Clear, old hits kept with the stale notice when a request fails). The palette's remote sections (services, incidents, rules by permission) come from `/api/search`, and an Actions section offers Declare incident, New alert rule, New silence, Run a scenario, the other language, dark or light, and Go to search. Keys: `g l` logs, `g r` alert rules, `g o` on call, `g f` search; on the log explorer (`Ui/LogKeys.elm`) `/` the query, `t` the range, `p` pause, `f` `x` `c` on the open line; on an incident also `s` severity, `c` commander, Shift+P print, Ctrl+Enter add the note. A draft note on an incident survives an ended session (`Pages.carryDraft`). The overview shows "Last answer from the server at ..." beside the stale notice. Browser file `browser-keys.test.mjs` (C11, C12 search, C12 overview offline, C13). Main.elm is 598 lines.

## Slice S22 (17 Dec 2026)

S22 (B26) is the pass over the core in Bokmål, dark, compact and narrow: `browser-pass.test.mjs` runs C9, C10 and C14 over 25 routes (24 core plus not found), and checks INC-1001 opens at 22.11.2026 10:00 in Oslo. The server sends the system timeline events in Bokmål (`incident_text.go`); silences are "Dempinger", mitigated "Begrenset"; uptime on /status uses a decimal comma. `Main.elm` is 597 lines (page parts moved to `Frame.elm`). Go test `TestNorwegianMessagesPerArea` (nine failing requests) and `TestEventTextNorwegian`.

## Speed at the full seed (slice Z1, 24 Dec 2026)

`node scripts/perf.mjs` measures it (median of 7; `--no-fail`, `--server`, `--small`): 1 000 000 log lines, 806 000 metric points, 136 MB. Measured on a developer machine with other builds running, so a quiet machine is faster.

| What | Budget | Measured |
| --- | --- | --- |
| First start, full seed; start on an existing database | 75 s; 2 s | 51 s (74 s and once 77 s when the machine was busiest); 0.09 s |
| Every table list, page 1; last page and with `q` | 100 ms; 250 ms | 1 to 39 ms (SLOs the slowest); 1 to 11 ms |
| Logs, 1 h with a level; 7 days with a level | 60 ms; 250 ms | 3 ms; 138 ms |
| Logs, 7 days, offset 500 000 | 250 ms | 3 ms |
| Log list or histogram with a capped scan | 400 ms | 4 to 7 ms; 51 to 170 ms |
| Histogram of the week from the rollup | 150 ms | 101 ms |
| `metrics/query`, 6 series, with compare | 80 ms | 36 ms |
| Overview tile; the matrix | 80 ms; 300 ms | 1 to 16 ms; 10 ms |
| Rule preview over all services, 24 h | 500 ms | 266 ms |
| Reports | 300 ms | 1 and 10 ms |
| One simulation step, 95th of 30 (`TestStepBudget`) | 400 ms | 248 to 345 ms in four runs, 424 ms once when the machine was busiest; 395 ms after W1, also with other builds running |
| Catch-up after 3 days; after 5 more | 30 s; 60 s | 23 s; 14 s |
| Browser: sign in to the start page drawn | 1.5 s | 0.43 s |
| Browser: a list from the navigation, rows drawn | 500 ms | 86 to 144 ms |
| `main.js` | 3.5 MB | **open: 7.0 MB** (1.15 MB with gzip). `elm make --optimize` without a minifier; the other apps are at 6 to 7.4 MB |
| `go test ./server -short` | 20 s | 18.9 s in one run; 27 to 32 s in three more with other builds running (40 s on the same day before W1). Coverage 80.4 % |

What the first measurement found, and the repair: the services list 600 to 900 ms and the error-rate tile 251 ms (SQLite read all of `metric_points`; `CROSS JOIN` keeps the series first); every log request paid 100 ms to find the ends of its range (`MIN(id)` over the range; now one step in the index); offset 500 000 took 725 ms (ids have no hole, so it is a sum); the week's histogram 384 ms (grouped in key order now); the preview 1 170 ms (reads only the metrics the rule names); a step 584 ms (it loads six hours of two metrics instead of seven, and the hourly clean-up seeks per series). `speed_test.go` keeps the plans: `TestDefaultListsUseIndexes` runs on every `go test`, `TestListBudgets` with `PULSE_FULL=1`.

The same work found a fault in X12: the query for what an SLO allows lacked its quotes and its error was swallowed, so a burn-rate rule never had a value outside its own test. The test now reads the real cache.

## Slice X14 (24 Dec 2026)

X14 adds the errors (`/errors`, `/errors/:id`; `g e`). A group is every log line of one kind of failure in one service (the `fingerprint` the log writer has set since S11). `errors_sync.go` reads the counts from the kept lines after every simulator step and at catch-up: a new fingerprint makes a group with the deploy in force at its first line, and a line after a group was resolved reopens it, names the deploy it came back in and tells the person it is assigned to. Decisions are Resolve, Resolve in next deploy, Ignore and Reopen, each with an Undo. Tests: `errors_test.go` (5: the counts equal the lines, regression, introduced in, by role, writes) and `scripts/browser-errors.test.mjs` (4, among them J18 on the virtual clock).

What is made up: the stack traces. The seed writes one per kind of failure and language (25), so two groups of the same kind in two Go services show the same frames.

## Slice X13 (24 Dec 2026)

X13 adds the metric explorer (`/explore`) and the dashboards (`/dashboards`, `/dashboards/:id`, `/dashboards/:id/edit`; `g d`). A panel is a query of `GET /metrics/query` with a way to draw it: lines, areas, stacked bars, one number, a gauge, a heat map or a ranking. `src/Explore.elm` holds the query, its address and what a chart shows of an answer; `Ui/PanelChart.elm` draws it; `Page/Dashboard/Board.elm` gives each panel its own request and failure, for the page and for the editor's preview. Server: `dashboards.go`, migration 12, seed area 12 (seven dashboards; "Platform overview" has every kind). Tests: `dashboards_test.go` (5), `tests/ExploreTest.elm` (6), browser file `browser-dashboards.test.mjs` (4).

## Slice X15 (24 Dec 2026)

X15 adds the editors of screen 24: `/oncall/schedules/new` and `/oncall/schedules/:id/edit` (layers as rows: first day, handoff, repeat, people and their order, a daily window), and `/oncall/policies/new` and `/oncall/policies/:id/edit` (levels as rows). The routes behind them are from S15. `src/Rotation.elm` decides which repeats are rotations and counts the handoffs of the preview as the server does. Tests: `oncall_edit_test.go` (2), `tests/RotationTest.elm` (13), `tests/OnCallFormsTest.elm` (9), browser file `browser-rotation.test.mjs` (4: a rotation against the server's shifts, a gap, a policy with a conflict, roles). `Pages.elm` is split: types in `Pages/Model.elm`, drawing in `Pages/View.elm`.

It also repairs a fault in every page that writes: the pages counted their Idempotency-Keys from 0 each time they were opened, so a second save from the same kind of page without a reload was refused ("Use a new key"). `Main.context` now gives each opened page its own prefix. Since 27 December the keys themselves are kept by `Klar.Api.Keys` (see "Klar.Api and klar-go").

## Slice X9 (24 Dec 2026)

X9 is the live tail and the patterns. Server: `logs_patterns.go`. Client: `Page/Tail.elm` (`/logs/live`) and `Page/Logs/Patterns.elm`; both use the pane `Page/Logs/Detail.elm`. Tests: `logs_patterns_test.go`, browser file `browser-tail.test.mjs` (3: J15 with counted requests, patterns, a wrong query with 390 px and roles). The clock must run or be stepped in the simulator for lines to arrive.

## Slice X6 (24 Dec 2026)

X6 is the second part of the log explorer: the commonest values beside the lines, the lines of one trace over all services, the fields of a line with plus and minus, and saved views. Server: `logs_facets.go` (`GET /logs/facets`). Client: `Page/Logs/Detail.elm` (split from `Page/Logs.elm`). Tests: `logs_facets_test.go` (2), `tests/LogFilterTest.elm` (5), browser file `browser-facets.test.mjs` (3: J13, a trace and its fields, 390 px and roles).

## Slice X5 (24 Dec 2026)

X5 adds the alert inbox at `/alerts` (`g a`): open incidents and alerts that page nobody, one at a time with the keyboard. Server: `inbox.go` (`GET /alerts/inbox`, `POST /alerts/ack`), and `/alerts/unack` takes many. Also Merge into on the incident menu, and links on two overview tiles. Tests: `inbox_test.go` (3), browser file `browser-inbox.test.mjs` (4: J12, all of a service and silence, declare and merge, roles and the empty state).

## Slice X8 (24 Dec 2026)

X8 adds the status page editor at `/status-page` for those with `status.edit` (admin, lead, comms): order, names, groups and services of the components with undo and redo, a preview drawn by the public page's own view, Save with the page's version, and posts that are published at once. Server: `status_edit.go` (`PUT /status-page`); a maintenance post sent without a state takes it from its times. Tests: `status_edit_test.go` (3), `tests/StatusDraftTest.elm` (9), browser file `browser-statuspage.test.mjs` (4: J14, a component, posts, roles). The browser files from here on share `scripts/steps.mjs`. The public page no longer cuts a long update to one line, and a maintenance says from when to when.

## Slice S21 (17 Dec 2026)

S21 (B26) adds the status page: `/status` for anyone (no session, no shell, EN / NB switch), fed by incidents. On an incident the composer has a Public update mode (status, impact, four templates, a preview of what the public reads); the first update creates the post, later ones extend it, Resolved closes it. A silence saved with "show on the status page" becomes planned maintenance that the tick starts and completes. Server: `statuspage.go`, `status_write.go`, `seed_statuspage.go` (9 components, 70 posts); Go tests `status_test.go` (6); elm-test `StatusTest.elm`; browser file `browser-status.test.mjs` (J9 and the maintenance case).

## Earlier status (slice S20, 17 Dec 2026)

The test round of 25 Dec 2026 (two testers, every role; the list is in FINDINGS, the decisions in SPEC) added what the server could do and no
screen offered: Reopen in an incident's menu, Archive on a service, Activate on a deactivated user. It closed the controls on another team's
records before the work, guards a half-written note and moved team members, and shows shifts whole. Tests: `qa_test.go`, `WordsTest.elm` and the
cases named `QA <id>` in the browser files.

S20 (B25) brings on-call to the client: `/oncall` (cards per schedule with who is on call now and next, the escalation policies as steppers, My shifts with the `.ics` link and a calendar) and `/oncall/schedules/:id` (a TimeGrid week with a column per layer, Overrides and Final, or a month of Final; gaps as red events and an alert; New override; an override moved or resized in the grid, also with the grid's keys, is saved at once; a click or Enter opens one, to change it or to delete it after a question). `Shifts.toEvents` cuts a week-long shift into a morning, whole days and a morning on the zone's clock (elm-test across 25 October). Tests: `tests/ShiftsTest.elm` (6), browser file `browser-oncall.test.mjs` (5: J8, grid keys, opening and deleting, gaps and month, today first).

S19 (B23) adds declaring and being paged: the wizard at `/incidents/new` (three steps, the review lists who will be paged now, two fast presses declare one incident) with a Declare button on the incidents list; the shell's paging banner with Acknowledge and the `(1) Paged` title prefix; the bell with the unread count opening the notification inbox; the overview's "For you" row, open incidents and on call now; the incident's Actions menu (Escalate now `e`, Add responder `+`, Change severity, Assign commander) and Roll back on the Suspect deploy card. Tests: browser file `browser-paging.test.mjs` (6: J6, banner acknowledge, J7, declare, bell, For you and viewer). The inbox is klar-go's since 27 December: `/overview/me` is what is polled, and the inbox is asked for when it shows something else than the poll says.

S14 (B23) adds the rule editor at `/alert-rules/new` (also `?from=<id>` to duplicate) and `/alert-rules/:id/edit`: both rule builders inside one form, a preview panel that asks the server once the rule has been still for 600 ms (services in scope, matching now, firings per hour over the last 24 hours), save with the version and the conflict resolver, Edit and Duplicate on the rule page, New rule on the list. The preview waits while any condition is unfinished. Tests: elm-test 92, browser file `browser-rules.test.mjs` (4: J3, operator whitelist, scope refusal at the builder, duplicate and edit); `/alert-rules/new` is in the C9, C10 and C14 sweeps.

S18 adds the incidents list at `/incidents` (filters, server-kept saved views beside two locked shared ones, bulk acknowledge and resolve with a confirm over all matching rows, CSV), the incident page at `/incidents/:number` (state machine, keys `a` `m` `r` `n`, notes, timeline with Load more, side cards, error-rate chart, window links) and the print document `/print/incident/:number`. Tests: elm-test 82, browser file `browser-incidents.test.mjs` (9: J5, a refused second acknowledge, load more, saved views, bulk picked, bulk matching, window links, print under print media, viewer). Not built yet: Declare (S19), the incident menu and Roll back (S19), public updates (S21).

## Earlier status (slice S8, 15 Dec 2026)

S8 adds the Overview at `/` (tiles, health matrix, request and error lines, recent deploys), the time range bar (range, compare, refresh and pause, all in the address), the golden-signal charts on the service page, the Live mark with the `/api/changes` poll, and the Simulator at `/simulator`. Run B16 finished it: a custom range (two date-time pickers, `since=&until=` in the address), a click on a chart point narrows the range one step, and a failed refresh shows the stale notice. Tests: elm-test 60, browser files `browser.test.mjs` (16), `browser-telemetry.test.mjs` (2), `browser-observe.test.mjs` (7: J1 range, narrow, custom, tile, stale, simulator, C16).

S9 (B16) adds logs on the server: migration `logs`, 600 lines in the small seed and 1 000 000 in the full one, `GET /api/logs` (offset/limit, `q`, `rule`, `since`/`until`), `/logs/histogram`, `/logs/{id}`, `/logs/{id}/context`, `/logs/tail`, `/traces/{id}` and `/logs/export.csv`. The explorer screen is S10.

S11 (B18) adds alerting on the server: migration `alerting`, the evaluator in every tick (pending, firing, recovery time against flapping, silences, no-data policy), service status derived from the firing alerts, alert rule CRUD with the scope and condition whitelists, silences, the firing list with acknowledge and unacknowledge, 8 or 46 seeded rules and 4 silences, and the overview's alert tile. S13 (B20) adds the screens: Alert rules at `/alert-rules` (switch saves with the row's version; a 409 shows the server's message and the fresh row; the filter bar travels as `rule=` on `level`, `action`, `team`), one rule at `/alert-rules/:id` (sentence, state per service, metric with a dashed threshold, events, runbook, JSON, history with diffs), Silences at `/silences` (modal form with a scope `RuleBuilder`, end with a confirmation; `?service=<key>` opens it with that service) and the Alerts tab of the service page. Tests: elm-test 72, browser file `browser-alerts.test.mjs` (8: C3 rules, rule, service tab, switch conflict, J4, silence state filter, silence edit with PUT, silence edit conflict). `Page/Logs/Filter.elm` holds the log filter fields (split from `Page/Logs.elm`).

S17 (seed and overview, 17 Dec) gives the full seed incidents for the paging episodes of the last 30 days (INC-1012 on, about 27, each with its page, acknowledge, notes and resolve; the small seed keeps its 12), and `GET /api/overview/me` answers `onCallNow`. Tests: `TestSeedNowState`, `TestSeedPagingEpisodeIncidents`, `TestSimulatedPersonAcksTheirIncident`, `TestOverviewMeOnCallNow`.

S10 (B16-B17) adds the log explorer at `/logs`: the scrolling list in blocks, the typed query and the filter-bar chips in the address, a histogram with click-to-narrow, the Event and Context tabs, row actions, the 422 text and the capped-answer alert, the CSV link and a stacked 390 px layout. Tests: elm-test 66, browser file `browser-logs.test.mjs` (J2: blocks, query, chip, JSON, Context 41, 422, page check; J2 narrow). The capped alert is covered by an elm-test case (decoder and text) and the Go cap tests; the small seed cannot reach the 250 000-line cap in a browser.

## Earlier status (slice S4, 14 Dec 2026)

S4 built the client shell: `Browser.application` with path routes, a session model `Checking | SignedOut | SignedIn`, the server-offset clock (`Clock.elm`, the settings's now is the server's), preferences kept on the server and in `localStorage`, a command palette (Ctrl+K, finds services), the shortcut sheet (`?`), toasts, sign-in with the demo users, Services (list with `rule=` in the address and a CSV link), Service (facts, Dependencies, Deploys, History), Settings, Not found and No access. S5 (partial, run B12) adds the service form at `/services/new` and `/services/:key/edit`: one `Klar.Form` spec, the server's field problems on their fields, the version on save and a `ConflictResolver` on 409; Edit on a service is open to an administrator and the owning team, disabled with "Owned by team ..." for others. The depends-on field searches the server (`MultiSelect.serverSearch`, one request after the typing pause; chosen services keep their labels). Tests: `npm run test:elm` (34 cases) and `npm run test:browser` (16 cases: C1-C4, C5, C5b, C5c, C6, C7, C8, C8b, C9, C10, C14, C15, palette).

Slice S3 text follows.

S3 added the catalogue on the server: services, tags, dependencies (no cycles), hosts and
deploys, the list contract with `rule=` that every later list copies, the CSV export and the
impact and dependency routes. Details of S2 follow.

S2 reconciled the foundation. The server follows COMMON 1.2-1.16: one route table under
`/api` (no `/api/v1`), five roles and 36 named permissions, the per-team rule `ownsTeam`,
one migration `foundation`, a seed in areas, an audit log, saved views, a profile, the demo
switch and the security headers. B3's domain files (logs, metrics, incidents, alerts,
on-call, status) are removed; later slices write them again on the new schema (the
"Reconciliation" table in SPEC.md says which). The client is only sign-in (demo users) and
a signed-in placeholder with name, role and Sign out; S4 builds the shell and the screens.

S15 (on-call, server only): schedules with layers (daily, or weekly on one weekday; an optional
daily window that leaves gaps), overrides that never overlap, escalation policies, `/api/oncall/now`,
`/api/oncall/mine(.ics)`, `/api/schedules/:id/shifts` (per layer, final, `gaps`; one 25-hour shift on
25 October 2026 in Europe/Oslo). Aisha Rahman is on call for "Payments primary" at the seed moment,
Marcus Lindqvist next. `POST /api/demo-session` already existed (S2).

## Run

From `apps/pulse`, with the repository's tools installed:

```sh
npm start        # builds the Elm client, then: go run ./server --demo --simulate --public public
```

Open **http://127.0.0.1:8806**. The database is `data/pulse.sqlite`, seeded when empty and
never reset. The last start line is `Pulse ready at http://127.0.0.1:<port>`.

**Before the first start on a database from before 27 December 2026, stop the server and copy the file** (`data/pulse.sqlite`, and the
`-wal` and `-shm` files beside it when they are there). Migration 15 moves the preferences, the saved views and the notifications into
klar-go's tables and drops the application's own; an older build cannot open the file afterwards.

| Flag | Default | Meaning |
| --- | --- | --- |
| `--port` | `8806` | `0` picks a free port and prints it |
| `--host` | `127.0.0.1` | loopback only |
| `--db` | `data/pulse.sqlite` | SQLite file |
| `--demo` | off | seed an empty database, list the demo users, allow the demo switch |
| `--seed-size` | `full` | `small` (16 users) or `full` (64 users) |
| `--clock` | none | freeze the server clock at an RFC 3339 moment (needs `--demo`) |
| `--public` | embedded files | directory of the compiled client |
| `--simulate`, `--simulate-interval` | off, 8 s | the simulated platform (S7): real clock at 1 s or more; under 1 s a virtual clock that runs 60 s a tick; `--clock` freezes it and registers `POST /api/simulator/step` (refused with `--simulate`) |

## Test

```sh
npm test                                   # go test ./server -short -count=1
npm run build                              # elm make --optimize
```

The Go tests seed one small database per test process (`harness_test.go`) and copy it per
test. `npm run test:elm` runs elm-test, `npm run test:browser` the 25 browser files one after the
other (about 15 minutes); one file alone: `node --test scripts/browser-roles.test.mjs`.
`PULSE_FULL=1 go test ./server -run TestFullSeed -v` measures the full seed.
`PULSE_CHECK_DB=<file> go test ./server -run TestInvariantsOfDatabase -v` checks a database the
server has run on.

## Demo users

All on the sign-in page with `--demo`. Synthetic people; the passwords are demo values.

| Person | Email | Password | Role | Team |
| --- | --- | --- | --- | --- |
| Ingrid Solberg | ingrid.solberg@brygga.example | pulse-admin-1 | admin | Platform (lead) |
| Marcus Lindqvist | marcus.lindqvist@brygga.example | pulse-lead-1 | lead | Payments (lead) |
| Aisha Rahman | aisha.rahman@brygga.example | pulse-engineer-1 | engineer | Payments |
| Jonas Økland | jonas.okland@brygga.example | pulse-engineer-1 | engineer | Payments, Platform |
| Emma Nygård | emma.nygard@brygga.example | pulse-comms-1 | comms | Support |
| Thomas Berg | thomas.berg@brygga.example | pulse-viewer-1 | viewer | Finance |

## Seed (area `foundation`)

| | Small | Full |
| --- | --- | --- |
| Users (the six demo users among them; `System` and Henrik Dahl deactivated) | 16 | 64 |
| Teams | 6 | 6 |
| Shared locked saved views | none in the database: 2 per list (`incidents`, `logs`, `deploys`) are in `src/SharedViews.elm` | same |

## Seed (area `catalogue`)

| | Small | Full |
| --- | --- | --- |
| Services (kinds service, datastore, queue, external; tiers 1-3) | 15 | 32 |
| Hosts, named `<service>-<n>` (`payments-1` exists in both) | 58 | 140 |
| Deploys (working hours, fewer on Fridays; about 3 % rolled back; four scripted in the last 6 hours) | 80 over 30 days | 9 000 over 24 months |
| Statuses | derived by the evaluator since S11 (see area `alerts`) | same |

Edge case: `legacy-batch` has every optional field empty. Edges that name a service the small
seed leaves out are left out too.

## Seed (area `telemetry`, S6)

Small: 105 series, 11 340 points (60 minutes and 48 hours each), 14 fault episodes. Full: 224 series, 806 000 points, 1 830 episodes. The last 24 hours hold five scripted faults: `orders-db` saturation at T-14 h 50 min (reaches `orders` and `checkout`), `search` errors at T-5 h 25 min, `invoicing` latency at T-3 h, and the ongoing `image-proxy` latency (T-40 min) and `shipping` errors (T-25 min). `legacy-batch` has no requests at night, so its error rate there is no data.

## Seed (area `alerts`, S11)

| | Small | Full |
| --- | --- | --- |
| Alert rules (rule 12 has a 120-character name, one rule is disabled) | 8 | 48 |
| Silences (ended yesterday, planned, active now on `legacy-batch` and `task-queue` and on the status page, ended a week ago) | 4 | 30 |
| Replayed history | the 60 stored minutes | the last 3 hours; 90 days of alert events derived from the fault episodes, each firing with its end |

The seed runs the evaluator minute by minute over the replayed span, so with the test clock, and in the full seed at any time of day and year, `shipping` (critical rule, outage) and `image-proxy` (warning rule, degraded) are firing, `legacy-batch` and `task-queue` are in maintenance and `payments` starts green. A scenario such as "Error burst" on `payments` fires "Payments error rate" one step later (its `for` is 0). Without a fault no rule of the full seed holds at any hour (`TestSeedRulesAreQuietWithoutFaults`): the CPU of the model ends below 80 % on the busiest day, and its rules fire over 85. No message leaves the machine: paging is simulated and arrives with the incidents (S16).

## API (S2, S3, S6, S11)

| Route | Needs |
| --- | --- |
| `GET /api/health` | nothing: `{"status":"ok","app":"pulse","schema":1}` |
| `POST /api/session`; `GET`, `DELETE /api/session` | nothing; signed in |
| `PUT /api/preferences`, `PUT /api/profile` | signed in (writes need `Idempotency-Key`) |
| `GET /api/demo-users`, `POST /api/demo-session` | `--demo` only |
| `GET`, `PUT /api/saved-views/{list}` (`{"views":[...],"default":key}`; `views` is `null` before the first save) | signed in |
| `GET /api/notifications`, `POST /api/notifications/read`, `/notifications/dismiss` (`{"ids":[...]}`; each answers the inbox) | signed in, the person's own |
| `GET /api/overview/me`, `GET /api/changes?since=`: both also say `unread` (`unreadNotifications` in the first) and `newestNotification` | signed in |
| `GET /api/users`, `GET /api/teams` | `service.read` (`/users` without `active=1`: `user.admin`) |
| `GET /api/audit` | `audit.read` |
| `GET /api/reports/reliability`, `/reports/alerts` and their `/export.csv` (`from`, `to`) | `report.read` (alerts also `alert.read`) |
| `GET /api/services`, `/services/export.csv`, `/services/{key}` | `service.read` |
| `POST /api/services`, `PUT /api/services/{key}` | `service.edit` and the person's team (`notYourTeam`) |
| `DELETE /api/services/{key}` (archive; 409 `hasOpenIncident`) | `service.archive` |
| `GET /api/services/{key}/dependencies?direction=down\|up&depth=1-5`, `/impact`, `/deploys` | `service.read` |
| `GET /api/alerts`, `/alert-rules` (`?service=<key>`), `/alert-rules/{id}`, `/alert-rules/{id}/events`, `/silences` (S11) | `alert.read` (not the viewer) |
| `POST /api/alerts/{eventId}/ack`, `POST /api/alerts/unack` | `alert.ack` |
| `POST /api/alert-rules`, `PUT`, `PATCH .../enabled`, `DELETE /api/alert-rules/{id}` (Delete on the rule's page, behind a question) | `alert.edit` and the rule's team |
| `POST /api/silences`, `PUT /api/silences/{id}`, `POST /api/silences/{id}/end` | `alert.silence` |
| `GET /api/metrics/query` (S6: `metric`, `services=a,b` or `rule=`, `groupBy`, `agg`, `since`, `until` in ms, `compare=off\|day\|week`), `GET /api/metrics/matrix?hours=1-48` | `metrics.read` |

Simulation (S7): `simulate.go` (`simulateStep(db, now, rng)`: due episodes end, faults and working-hours deploys start, minute and running-hour points are upserted from the model, retention once an hour: minute points 24 h, hour points 90 days, idempotency rows 24 h), `catchUp` at start with `--demo`, `ticker.go`, `scenarios.go`, `overview.go`. Routes: `GET /api/changes?since=` (`latest`, `entities`, `now` ms, `telemetry` Unix s), `GET /api/overview/tiles/{incidents,alerts,errorRate,latency}`, `GET /api/overview/deploys` (last 8, `followedByFault`), `GET /api/simulator`, `POST /api/simulator/scenarios {scenario: badDeploy|dbSaturation|providerTimeout|errorBurst, service}` (two injected faults at most), `POST /api/simulator/faults/{id}/end`, `POST /api/simulator/step {steps, seconds}` (only with `--clock`). Bad deploy records the deploy and a waiting fault that starts at the second minute boundary after it.

Metrics (S6): seven stored metrics per service (`requests`, `errors`, `latency_p50`, `latency_p95`, `cpu`, `memory`, `saturation`) and the derived `error_rate` (summed errors over summed requests, `null` where there are no requests). The step follows the span (up to 1 h: 1 min, 6 h: 2 min, 24 h: 10 min, 7 d: 1 h, then 1 day, UTC days); an answer is `{metric, unit, step, times, series[{key, name, values, compare}]}` with `null` for a bucket without data. The model (`model.go`) is a pure function of the minute and the stored fault episodes, so a point the table does not hold (the small seed stores 60 minutes and 48 hours) is filled from it with the same value. `GET /api/services` rows carry the error rate and p95 of the last hour and 24 hourly error rates (`spark`), and sort by them.

A services list also takes `rule=<Rule.encode JSON>` over the fields `service`, `team`, `tier`,
`kind`, `status` and `tag` (deviation D4: no named filter parameters); a field or operator
outside that list, a value of the wrong kind or groups nested more than 3 deep is 422 on `rule`.
Errors are `{"code","message","fields","current"}`; lists take `page`, `pageSize`, `sort`,
`dir`, `q`, `from`, `to` and answer `{"items","total","page","pageSize"}`; an unknown sort
key or value is 422.

## Guided tour

Start with `npm start` and open http://127.0.0.1:8806. About five minutes; steps 4 to 7 follow the real clock.

1. **Sign in** as Aisha Rahman (press her row). The overview's "For you" says who is on call; the health
   matrix shows last night's `orders-db` fault reach `orders` and `checkout`; two incidents are open.
2. **Ctrl+K**, type `payments`, choose the service. In the range bar press `7 d`, then Compare "Previous week":
   the address changes and a dashed second series appears.
3. **Alert rules**, open "Payments error rate": the rule in words and its state per service. **Edit** shows how often
   it would have fired in the last 24 hours. Go back without saving.
4. **Simulator**: Scenario "Bad deploy", Service "Payments", **Run scenario**. "What happens next" fills in as it happens: a step says "Happened" or "Not yet", and a scenario without a deploy has no step for one.
5. **Logs**: type `timeout level:error`, Enter; **Add filter**, Service, Payments. Press a line for the event as JSON,
   then the tab Context for the lines around it.
6. After about a minute and a half to two minutes the red banner says "You are being paged" and the tab title starts with "(1) Paged".
   Open the incident: the alert, the page and the deploy are in the timeline. Press `a` to acknowledge.
7. On the card "Suspect deploy" press **Roll back** and confirm. The error rate falls and the alerts recover.
8. Sign out and in as **Emma Nygård** (a public update needs `status.post`, which an engineer does not have). Open the same
   incident, choose the public update in the note box, template "Identified", and post it. `/status` in a second tab
   shows it. Settings changes to Norwegian and dark.
9. As Aisha again: resolve with `r`, then **Start postmortem**: the draft has the impact numbers and the timeline. Add an action
   item, save, **Request review**.
10. **On call**, open "Payments primary", **New override**: give Friday evening to Jonas Økland.
11. Sign in as **Ingrid Solberg**. **Reliability**: the total of the table equals the chart's. **Audit log**: the rollback of
    step 7 is there with who and when.

## The last 24 hours of the seed

Fixed relative to the moment of the first start, in both sizes, so the first screen is never empty and never all green.

| When | Fault | What it shows |
| --- | --- | --- |
| T-14 h, 50 min | `orders-db` saturation | reaches `orders` and `checkout` in the health matrix; a resolved SEV2 |
| T-5 h 25 min, 25 min | `search` errors after a deploy | a resolved SEV2 with a suspect deploy |
| T-3 h, 1 h | `invoicing` latency | a SEV2 that is mitigated and waits for resolve |
| T-40 min, ongoing | `image-proxy` latency | a firing warning that pages nobody |
| T-25 min, ongoing | `shipping` errors | a SEV3 acknowledged by Mari Eide of Fulfilment |

`payments` has no fault, so step 4 of the tour starts from green.

## What is simulated

Everything Pulse watches: metrics, log lines, stack traces, deploys, faults and the people who answer pages that are not for a demo
user. Push, SMS and phone are rows in the incident's timeline; no message leaves the machine and the server contacts no other host.
Runbook addresses end in `.example` and lead nowhere. What is not simulated: alert rules are evaluated on the stored points,
incidents, escalation, on-call, SLOs, uptime and reports are worked out from the rows in the database.

## Klar.Api and klar-go (27 December 2026)

What every application wrote for itself is the library's now. In the client `Klar.Api` makes every request, reads every answer into a
`Remote.Problem` and keeps the `Idempotency-Key`s; `src/Transport.elm` is the one module that sends, and `src/Api.elm` holds the paths, the
session and the sentence for a problem. A page has a field `keys`, sends with `Api.send` and hears its own save with `Klar.Api.settle`, so a save
that is pressed again after a lost answer has the same key and is done once. The preferences and the sign-out have the keys of `Main`, and the
Undo of a toast has a key of its own. A change that can be wanted again later in the same words (acknowledge, opened again, acknowledge) also
says what the person saw (`Api.seen`), so that it is not taken for the first. A change that pages somebody (Escalate now, Add responder) says what was
seen when the wish began, not at each press, since the page has read the incident again by the retry. A star and a settled comment, which are harmless to do twice, take a new key for each press
(`Api.sendAnew`), and so does a dialog that is opened again (every step of a page has a new `keySeed`); what remains is in FINDINGS. Tests: `server/seen_test.go`,
`tests/SeenTest.elm`, `tests/PagedOnceTest.elm`, an Undo in `browser-inbox.test.mjs`, and the last case of `browser-paging.test.mjs`.

On the server klar-go keeps and serves the preferences, the saved views and the notifications (`klar_preferences`, `klar_saved_views`,
`klar_notifications`; migration 15 moves what was there).

- **Saved views** (`Page/ListViews.elm`): each person has a list of their own. The views everybody has are constants of the client
  (`src/SharedViews.elm`), with a key that is the same in both languages; one can be made the default. Nothing is saved before the views have
  come, and a save that failed is told beside the menu with Try again.
- **Notifications** (`src/Paging.elm`, `src/Copy/Notices.elm`): the server stores a code and its values, and the client words them in the language
  the screen shows. A notice from before the migration keeps the sentence it was written with.
- **Two people in one window** (`Main.From`): somebody else who signs in gets nothing of the one before, also not an answer that was on its way.
  The mark counts the sign-ins too, so a late 401 does not end the next session of the same person.
  Browser file `browser-session.test.mjs`.

## Against the bar

Measured on 24 December 2026 on the code of slice Z2, on a machine with other builds running.

| Measure | Bar | Now | Met |
| --- | --- | --- | --- |
| Routed screens | 32, 54 with every optional slice | 53 addresses in `src/Route.elm`, with not found; No access is drawn on the address that was asked for | yes |
| Elm | 14 500 lines | 44 800 in 146 modules (27 Dec) | yes |
| Go without seeds; Go tests | 9 500; 4 000 lines | 17 100; 8 850 | yes |
| Full seed | 1 000 000 log lines, 806 000 points, 75 s, 300 MB | same counts; first start 51 to 77 s; 135 MB | on a quiet machine |
| Incidents and audit in the full seed | 620; 30 000 | 545; 13 462 | **no**: 545 is what the episodes give; the audit rows of the history were cut (X2) |
| Small seed | 600 log lines, under 1 s | 600 | yes |
| Roles, permissions, demo users | 5, 36, 6 | 5, 36, 6; the per-record rule is `ownsTeam` | yes |
| Go test functions; coverage | 140; 70 % | 235 (27 Dec); 80.4 % (25 Dec) | yes |
| `go test ./server -short` | 20 s | 18.9 s once, 27 to 32 s with other builds running | on a quiet machine; see Speed |
| elm-test | 40 | 225 (27 Dec) | yes |
| Browser cases | 35, each file under 4 min | 160 in 25 files (27 Dec); the longest 2 min 44 s (roles) | yes |
| All browser files together | 6 min | about 15 min | **no**: three times the planned cases, one at a time |
| Speed | plan 6.7, COMMON 2.6 | see Speed at the full seed | all but `main.js` |
| `main.js` | 3.5 MB | 7.4 MB, 1.2 MB with gzip | **no**: `elm make --optimize` without a minifier |
| klar-lint | 0 and 0 | ok; no `klar-lint: verified` exceptions in the code | yes |
| Largest Elm module; Go file | 800; 600 | `Page/Incident.elm` 799; `evaluate.go` 600 | yes |
| 30 minutes of `--simulate` | the invariants of `TestThreeHundredSteps` hold; one incident opened, one resolved | hold on the full seed; 2 opened, 1 resolved; 2 971 log lines | yes |
| Demo | the eleven steps | built; steps 1 to 7 and 11 were gone through on the full seed with the real clock; 8, 9 and the override of 10 are covered by the browser files (J9, J11, J8) | yes, step 8 as Emma Nygård |

COMMON 2.3, item by item:

| Item | Where |
| --- | --- |
| 1 Sign in | `/sign-in` with the demo users |
| 2 Dashboard | `/`: four tiles, a health matrix, two line charts, each on its own request with retry. **No donut**: a share of a whole says nothing on this page. `/dashboards` has lines, areas, stacked bars, gauge, heat map and ranking |
| 3 Five lists | services, logs, alert rules, incidents, deploys, SLOs, errors, postmortems, action items, users, audit; saved views on incidents and logs; bulk on incidents, errors and action items; CSV on services, logs, incidents, action items and audit |
| 4 Five details | service, alert rule, incident, SLO, error, postmortem, schedule, dashboard |
| 5 Four forms | service, alert rule, SLO, postmortem (rows), user (rows), schedule and policy (rows); declare incident is the flow in steps |
| 6 Signature screens | log explorer, rule editor with preview, incident page, schedule, alert inbox |
| 7 Two reports | Reliability, Alert noise |
| 8 Audit log | `/audit` |
| 9 Users and roles | `/admin/users`, `/admin/roles`, `/admin/teams` |
| 10 Settings | `/settings` |
| 11 Search | `/search` and Ctrl+K |
| 12 Print | incident and postmortem |
| 13 Not found, No access | both |

## Deviations from COMMON

D1 Unix time as INTEGER in the three machine tables. D2 the seed takes the minute, not the day. D3 the full seed may take 75 s and
300 MB, the small one has about 11 000 points. D4 list filters travel as one `rule=`. D5 a POST that only reads
(`s.query`; COMMON has it now). D6 one public route, `GET /api/public/status`. D7 a simulation step holds several
events. D8 retention deletes machine data. D9 `/status` and `/print/...` are drawn without the shell. D10 slice S2 replaced
the first migration list once. D11 the seed is guarded per area. D12 the virtual clock. D13 one browser file per area.
