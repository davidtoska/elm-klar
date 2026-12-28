# Helpdesk

Customer support tickets with SLA timers, built with Klar (Elm), a Go HTTP server and
SQLite. See [SPEC.md](SPEC.md) for the screens, roles and data model, and
[FINDINGS.md](FINDINGS.md) for what the application found missing or awkward in Klar.

All planned slices are built (S1 to S44; the plan is `plans/apps/helpdesk.md`). So are the optional extras
X1 (import of customers from CSV), X2 (a public survey page), X3 (a shift plan), X4 (a desk without demo data), X5 (changing and resetting passwords) and X6 (contact reasons in the app).

## The guided tour

Five minutes with `npm start`. `scripts/browser-tour.test.mjs` walks the same eight steps through the same controls. The
tickets named here are made for the tour and are the same in every demo database, but the desk ages: with a database that has been
open for days other tickets come first. Delete `data/helpdesk.sqlite` to start again.

1. Press **Sign in as Ada Lindqvist (agent)**. The dashboard shows her own tickets: what needs a reply, what is at risk, what she
   solved today, her ratings and what is due next. Every number opens the list behind it. "Live" pauses the updates.
2. Press `g` then `i`: the inbox opens on "Needs reply" with "Charged twice for the November invoice" (breached) among the
   first. `j` and `k` move and the ticket follows. Press `m` and choose "Refund issued": the reply greets the customer by first
   name. `Ctrl+Enter` sends it and solves the ticket, the queue moves on, and a toast offers Undo. `x` takes the next ticket.
3. Tickets: find "Webhook signature check fails after key rotation". In the Demo menu choose "Simulate Jonas Moen replying here":
   a banner says that he is replying. Write a reply, choose "Simulate customer reply", and send: the new message is shown above
   your draft, with Review and Send anyway. Reload the page: the draft is still there.
4. Find "SSO login loop for new employees". It waits for the customer, so its SLA is paused; the SLA tab shows the plan, the
   targets and the paused time. Set it to open: the due time has moved by the time it waited.
5. In the user menu, switch to Leon Berg. Open a new ticket, choose Assistant beside Details, and let it propose: queue, priority, contact
   reason, tags and a reply, each with its reason and the solved tickets behind it. Approve two and reject the rest; a
   rejection needs a reason. The assistant is simulated (see below).
6. Find "Cannot download the October export" and open the newer of the two: "Possible duplicate: #n, 25 min earlier". Compare
   and merge. Then find the problem "Webhook deliveries delayed", open Related and solve its linked incidents: every
   customer gets the reply with their own name.
7. Tickets, Saved views, "Breached SLA". Select the rows and choose "Assign round robin": it says how many it changed. In
   Automations, open the run log for what each rule did, and "Pending 72 hours: remind" under Time-based: its second step counts the
   tickets it matches now.
8. SLA report: press the Technical bar, and the list opens with the same tickets and the same number. In Settings,
   Appearance, choose Norsk bokmål and dark; then print a ticket: the paper stays light, without the internal notes.

## Run

**Before the first start on a database from before 27 December 2026, stop the server and copy the file** (`data/helpdesk.sqlite`, and the
`-wal` and `-shm` files beside it when they are there). Migration 32 moves what klar-go keeps now into its tables and drops the
application's own; an older build cannot open the file afterwards.

From the repository root, install the root tools once (`npm install`), then:

    cd apps/helpdesk
    npm start

This builds the Elm client and starts the server with `--demo` on `http://127.0.0.1:8802`,
seeding `data/helpdesk.sqlite` on the first start (30 000 tickets, 15 to 30 seconds).
An existing database is never reset.

Server flags (`go run ./server`):

| Flag | Default | Meaning |
| --- | --- | --- |
| `--port` | `8802` | Port; `0` picks a free one and prints the address |
| `--host` | `127.0.0.1` | Must be a loopback address |
| `--db` | `data/helpdesk.sqlite` | SQLite file |
| `--public` | the files inside the program | A folder to read the compiled client from instead, for work on the client |
| `--demo` | off | Seed the synthetic company when the database is empty |
| `--seed-size` | `full` | `small` (150 tickets, under a second) or `full` (30 000 tickets); with `--demo` |
| `--simulate`, `--simulate-interval` | off, `8s` | A desk that moves by itself: new tickets, customer replies and ratings; only with `--demo` |
| `--create-admin`, `--admin-name` | | Make the first administrator of a desk without demo data, with this email address, and stop; asks for the password on standard input. See Deploy |
| `--clock` | real clock | An RFC 3339 instant the server clock starts at, for demos and tests, for example `2026-12-09T10:30:00+01:00`. Only with `--demo`; without it the server refuses to start. Use a fresh `--db`: a database seeded under one clock is not adjusted when opened under an earlier one |

`GET /api/health` answers `{"status":"ok","app":"helpdesk","schema":3}` without a session. Every
answer carries the six security headers (nosniff, same-origin referrer policy, frame deny,
same-origin opener policy, permissions policy, and a content security policy that allows scripts
from this origin only, so `public/boot.js` mounts the client).

## Deploy

One program holds everything, the client and its files included (`public/embed.go`):

    npm run build                               # public/main.js, which the next line embeds
    go build -o <folder>/helpdesk ./server      # from apps/helpdesk
    <folder>/helpdesk --db <folder>/helpdesk.sqlite --create-admin you@example.com --admin-name "Your Name"
    <folder>/helpdesk --db <folder>/helpdesk.sqlite

The first of the two runs asks for a password, makes the administrator, one queue, the SLA plans and a few contact reasons, and
stops. Sign in and add queues, users, organisations, customers and contact reasons in the app; the words of a contact reason are what
the simulated assistant works from. A colleague changes the password you gave them under
Settings; one who has lost it gets a new one from you on their user page. The server listens on a loopback address only, so
put a proxy that ends TLS in front of it on the same machine. Copy the database (with its `-wal` file) to back it
up. Migrations run at start, each once; an older program refuses a newer database.

What the server refuses before a handler runs: a write from another origin (403), a body above
its limit (413; 1 MiB for JSON, 2 MiB for an attachment), a write without an `Idempotency-Key`. Stored answers to those keys
are swept after a day.

## Against the bar

Section 11 of the plan, measured 24 December 2026. The machine was running other builds, so times are upper bounds.

| Measure | Target | Now |
| --- | --- | --- |
| Routed screens | 36 | 46 routes besides sign-in and Not found; every one is opened in both languages by `browser-language.test.mjs` |
| Application code | 26 000 lines | Elm 39 400, Go 18 000 with the seed's text, Go tests 9 800 |
| File sizes | Elm 800, Go 600 lines | the largest are 800 and 597 |
| Seed | 30 000 tickets, 102 000 messages, 80 MB, 15 s (25 s accepted) | 30 000, 118 520, 67 MB; **11.3 s with other builds running** (24 December; it was 28 to 42 s before the seeding connection got a page cache) |
| Wire format | milliseconds in `...At` fields | `TestMomentsAreMillis` walks every GET route |
| Roles | 5 roles, 35 permissions, 7 demo users | the same; `TestEveryWriteNeedsItsPermission`, `TestRestrictedQueueNeverLeaks` |
| Go tests | 95 functions, 70 % coverage, `-short` under 20 s idle | 254 functions, 80.6 % (measured after X5); `-short` takes 22 to 34 s with other builds running and **was not measured alone** |
| elm-test | 35 | 168 |
| Browser | 43 cases | 189 cases in 33 files; the time of all files together was not measured |
| Demo script | all 8 steps | all 8, in one sitting: `browser-tour.test.mjs` |
| Speed | COMMON 2.6 | every budget holds but the seed time and the size of `main.js`; see "Speed" |
| Lint and format | clean | klar-lint, elm-format, gofmt, go vet and check-text say nothing |

## Demo users

All passwords are synthetic and only for local evaluation, and the demo sign-in is a demo
facility (`--demo`). They are stored as `pbkdf2$<rounds>$<salt>$<key>`. Only these users have a
password; every other seeded person has an empty hash and cannot sign in.

| Role | Email | Password |
| --- | --- | --- |
| observer (read-only) | `observer@helpdesk.test` (Oda Viken) | `helpdesk-observer-1` |
| agent | `agent@helpdesk.test` (Ada Lindqvist) | `helpdesk-agent-1` |
| agent (also in the restricted queue) | `agent2@helpdesk.test` (Jonas Moen) | `helpdesk-agent-2` |
| editor | `editor@helpdesk.test` (Eirin Åsheim) | `helpdesk-editor-1` |
| team lead | `lead@helpdesk.test` (Leon Berg) | `helpdesk-lead-1` |
| admin | `admin@helpdesk.test` (Alma Strand) | `helpdesk-admin-1` |
| deactivated agent, cannot sign in | `vidar.wold@helpdesk.test` (Vidar Wold) | `helpdesk-agent-9` |

Five failed sign-ins for one email inside a minute answer 429 `tooManyAttempts`. With `--demo`,
`GET /api/demo-users` lists the demo users and `POST /api/demo-session` switches to one; the user
menu has "Switch demo user". The demo list also carries each demo password, so the sign-in page draws one button
per demo user (demo mode only). Seed text is English.

## API contract (COMMON 1.5 to 1.13)

Public articles: a published article has an address a customer can open without signing in, `/help/<token>` (`GET /api/help/{token}`, anyone with the link; an article that is no longer published answers 404). "Article" in the reply box and the assistant's proposals write that address, never `/kb/N`. Migration 30 (`kb_articles.share_token`). Code: `server/help.go`, `src/Page/Help.elm`.

Who can have a ticket: active people whose role may change tickets and who work in its queue (for a restricted queue its members and the administrators). `GET /api/users` says it per person as `workQueues`; every way of assigning (the ticket, bulk, a macro, a rule, round robin) asks `server/assignees.go`. A person who loses the queue, the role or the account gives the open tickets back to the queue. A closed ticket changes in nothing but a reopen by a team lead (409 `ticketClosed`), and the ticket answer's `allowed` carries the reason for every action.

First response on time is one number everywhere (dashboard, SLA report): answered in time, of the tickets that were answered or are past due. Every span of the SLA is working time and says so; "Due" is a date, and a finished or paused ticket has none.

X3 (shift plan): "Shift plan" in the menu shows who works in a queue, by week and by day, and which opening hours nobody covers; a team lead changes it. `GET /api/shifts`, `GET /api/shifts/coverage` (`ticket.read`), `POST`, `PUT` and `DELETE /api/shifts` (`shift.write`). Round robin reads it. Code: `server/shifts.go`, `src/Page/Shifts.elm`; browser file `scripts/browser-shifts.test.mjs`. An existing demo database gets a demo plan at the next start.

X1 (import of customers): as a team lead press "Import (CSV)" on the customer list. The file is checked row by row before anything is made. `POST /api/customer-imports` and `POST /api/customer-imports/{id}/confirm` (`customer.import`). Code: `server/customer_import.go`, `src/Page/CustomerImport.elm`; browser file `scripts/browser-import.test.mjs`.

X2 (customer survey): on a solved ticket press "Make a survey link" on the rating card and open the link in a private window: the customer rates the help from 1 to 5, once, within 30 days, without signing in. `POST /api/tickets/{id}/survey` (`ticket.reply`), `GET` and `POST /api/surveys/{token}` (anyone with the link).

S41 (attachments): `POST /api/attachments` (multipart, `ticket.reply`, 2 MiB), `GET /api/attachments/{id}` (`ticket.read`), `DELETE /api/attachments/{id}` (own unsent file); `attachmentIds` on a message and on a new ticket; messages carry `attachments`, the ticket answer my `unsent` files. The seed puts a screenshot, a log or a CSV on 400 recent customer messages (40 in the small seed). Code: `server/attachments.go`, `src/Attach.elm`. Browser file `scripts/browser-files.test.mjs` (J18 and four more).

S39 (assistant chat): the Assistant tab of a ticket has a chat (`AiChat`) that is as simulated as the proposals: keywords, no outside service. Ask it to summarise, find similar tickets, explain the SLA or draft a reply ("Use as reply" fills the reply box). Browser case J22 in `scripts/browser-assistant.test.mjs`.

S40 (pinned views): a saved view of your own can be pinned to the inbox (`/views`, at most 5): it becomes a tab, a navigation entry with a count, and `/inbox/<key>`. `GET /api/inbox?view=<key>` (`ticket.read`) and the `inbox.<key>` numbers of `GET /api/counts` use the filter of the ticket list (`server/inbox_views.go`). Browser file `scripts/browser-pins.test.mjs`.

S36 (SLA plans and business hours, `sla.write`): `PUT /api/sla/plans/{id}` (name, calendar, match, active, twelve targets, version), `PUT /api/sla/plans/order` (`{ids}`; the last must be active and match everything), `PUT /api/calendars/{id}` (periods per weekday, holidays, version), `GET /api/sla/recalculate` (the count) and `POST` (`{active, changed}`). A ticket's `sla.resumesAt` says when a clock outside business hours starts again. Browser file `scripts/browser-sla.test.mjs`.

S37 (organisation): `GET /api/organisations/{id}` (`customer.read`) also carries `notes`, `version`, `slaPlans`, twelve `months`, the ten `openTickets` due first and `allowed.edit`. `GET /api/organisations/{id}/plan-changes?plan=` and `PUT /api/organisations/{id}` (`organisation.write`): the first counts, the second moves, the active tickets that get another SLA plan (`slaPlanChanges`).

S38 (reports): `GET /api/reports/csat` and `/api/reports/agents` (`report.read`; the same `from`, `to`, `queue` as the other reports). The dashboard's `csat` tile carries `query`, the period of the report with the same number.

S34 (articles): `POST /api/kb/articles`, `PUT /api/kb/articles/{id}`, `POST /api/kb/articles/{id}/status` (`kb.write`; deciding needs `kb.publish`), `GET /api/kb/articles/{id}/revisions` (`kb.read`), `POST /api/kb/articles/{id}/restore`, `POST /api/kb/categories`, `PUT /api/kb/categories/{id}` (`kb.publish`); `POST /api/tickets/{id}/messages` takes `articleIds`; `GET /api/reports/volume` has `gaps`.

S22 (automations): `GET /api/automations`, `GET /api/automations/{id}` (`automation.read`), `POST /api/automations` (validated; `automation.write`), `PUT /api/automations/{id}` with `{active, version}` (the switch; 409 `conflict` on a stale version), `GET /api/automation-runs` (paged, newest first; filters `automation`, `ticket`, `outcome`, `q`, `from`, `to`; each run has `changes: [{field, from, to}]`); `POST /api/tickets/bulk` takes action `roundRobin`. The engine, its hooks and the eleven seeded rules are described in SPEC.md. Browser: `scripts/browser-automations.test.mjs` (J11, J12, order). S29: `PUT /api/automations/{id}` with a full rule, `DELETE /api/automations/{id}`, `PUT /api/automations/order {ids}`, `POST /api/automations/match-count`, `POST /api/automations/dry-run` (both only over the tickets the person may see, as `runCount` is); screens `/automations` (list, `Sortable`), `/automations/new` and `/automations/:id` (wizard), the run log at `/automations/runs`.

S15 (properties): `GET /api/tickets/{id}` also carries `followers` (`id`, `name`) and `orgRelated` (the newest five tickets of the organisation from other customers, as far as I may see them); `POST /api/tickets/{id}/followers` `{userIds, from?}`: with `from` (the list the person saw) only the difference is written, so a follower somebody else added stays (`ticket.update`, queue membership; active colleagues only, else 422 on `userIds`) replaces the followers and writes one audit row. Each property is saved on change through `PUT /api/tickets/{id}` with `version`; a stale save is 409 `conflict` with `current`. The agent-entered rating route (`POST /api/tickets/{id}/csat`) is gone: the rating is read-only on the ticket.

S16 (collision): `GET /api/tickets/{id}/presence?mode=viewing|replying` (`ticket.read`) records me for 30 s in memory and lists the others (`userId`, `name`, `mode`, `draftAt`); `POST /api/tickets/{id}/messages` takes `lastMessageId` and `force` and answers 409 `newActivity` with `current: { messages, lastMessageId }`; with `--demo`: `POST /api/demo/customer-reply` `{ticketId}` and `POST /api/demo/presence` `{ticketId,userId,mode,seconds}` (`demo.simulate`), and `GET /api/demo-users` carries `id`. Without `--demo` these answer 404.
S14 (conversation): `GET /api/tickets/{id}` holds the last 50 messages (`via`, `macroId`), `earlier` (how many before them), `allowed` (`reply`, `note`, `macro`, `update`: `ok` and the `reason` when not) and my `draft`; `GET /api/tickets/{id}/messages?before=<id>` the 50 before; `POST /api/tickets/{id}/messages` takes `status`, `waitingOn`, `topicId`, `macroId` (the macro's status, priority, tag and assignment apply with the reply) and deletes my draft; `PUT /api/tickets/{id}/draft` (`ticket.reply`, body up to 20 000, empty deletes); `POST /api/tickets/{id}/macros/{macro}` with `{"preview": true}` answers the rendered body, its language, the customer's language and the changes, and writes nothing.

S13 (ticket list): `GET /api/tickets` filters `status, priority, type, queue, assignee (me, none, ids), sla, awaiting, topic, tag, plan, channel, customer, organisation, rating=bad, when (pending3, solvedWeek), ids, from, to, q`; `GET /api/tickets/export.csv` (same filters, `ticket.export`, formula-safe cells, at most 50 000 rows); `POST /api/tickets/bulk` (`ticket.bulk`; `ids` or `filter` plus `except`; action `assign`, `status`, `priority`, `addTag`, `macro`; `preview: true` does the work in a savepoint and rolls it back; at most 5 000 tickets); `GET/POST /api/views`, `PUT/DELETE /api/views/{key}` (system views are locked, a view that is not yours is 403).

Cookie `helpdesk_session` (HttpOnly, SameSite=Strict, 12 hours; the table holds its SHA-256).
Every write needs `Content-Type: application/json` and an `Idempotency-Key` (1 to 120 characters,
per user; same key and request replays with `Idempotent-Replay: true`, another request is 422
`idempotencyKeyReused`). A write with a new key that asks for what is so already (snooze, followers, profile, orders,
survey link) changes nothing: no audit row, no line in the history and no new version. Sign-in and the demo switch take no key. Errors are
`{code, message, fields, current?}`. Lists take `page`, `pageSize` (at most 200), `sort`, `dir`,
`q`, `from`, `to` and filters; an unknown sort, filter value or date is 422. Moments are Unix
milliseconds in fields ending `At`. Records that can be edited carry `version`; a stale save is 409
`conflict` with `current`. Messages follow `Accept-Language` (`nb` or `en`).

SLA (slice S8): every ticket answers `sla: {state, clock, dueAt, remainingMinutes, running, planName, calendarName, asOf}` and
`awaiting`; the list filters `sla=breached|atRisk|paused|ok|met|missed` and sorts by `due`;
`GET /api/sla/preview` shows the plan and due times a new ticket would get; `GET /api/session` carries the
Oslo `zone`. A scheduler goroutine sweeps the clocks every minute (also without `--simulate`).

## Test

    npm test              # go test ./server; add -short to leave the full seed out
    npm run test:elm      # elm-test --offline
    node --test scripts/browser-tour.test.mjs    # one browser file; each starts its own server and database
    npm run verify        # Elm build, the Go tests, then browser.test.mjs
    node scripts/perf.mjs # the budgets, at the full seed

`scripts/browser-persons.test.mjs` signs two people in after each other in one tab: nothing of the first is left for the second.

`scripts/browser-qa.test.mjs` holds what two testers found on 25 December in all roles, by their ids (`helpdesk-1-*`, `helpdesk-2-*`), the recheck after it (`helpdesk-r-*`), and what two fresh testers found then (`helpdesk-f1-*`, `helpdesk-f2-*`), a third (`helpdesk-f3-*`), and the closing test (`helpdesk-g1-*`).

The Go tests cover sign-in and roles, paging, sorting and filtering, validation per field, idempotent writes, version conflicts,
the SLA clocks, the rules of automation, the audit row of every write, migrations, and the size and determinism of the seed.
`TestEveryRouteHasATest` fails when a route has none.

## Layout

    server/     one Go package. routes.go has every route with its permission; store.go the migrations; seed*.go and topics_*.go the
                synthetic company; perf_test.go the budgets. A subject has its reads, its writes and its tests in files that start
                with its name (tickets, inbox, kb, sla, automation, reports, organisation, ...).
    src/        Main.elm (session, shell, update), Load.elm (what an address asks for), Answer.elm (what a page asks of Main),
                View.elm and AppView.elm (the pages in the shell), Types.elm, Route.elm, Context.elm, Keys.elm (every shortcut)
    src/Api/    decoders and requests; Api.elm has get, query, write, writeAnew and settle over Klar.Api (the keys of a page are in its state)
    src/Transport.elm    sends every request, with the language
    src/Copy/   the words, English and Norwegian; Names.elm names the codes of the server
    src/Page/   one module per page, with its parts in a folder of the same name
    tests/      elm-test
    scripts/    server.mjs (starts a server for a test), browser*.test.mjs, perf.mjs
    public/     index.html, boot.js, print.css, embed.go; main.js is built

The server answers index.html for every path that is neither under /api/ nor a file.

## The seed at scale (S11, partial)

Sizes (`seedSize`): full 30 000 tickets, 9 000 customers, 600 organisations, 16 staff; `midSeed` (tests only) 3 000 / 900 / 60; small 150 / 60 / 20. The full seed (`TestFullSeedNumbers`, without `-short`, GOMAXPROCS=3, 15 Dec 2026): 118 828 messages, **15.9 s and 50.8 MB** (it was 47.9 s before the speed work; the plan's target is 15 s, the accepted bound 25 s). What made it fast (`server/seed_batch.go`): one transaction with every statement prepared once (`stmtCache`, which also cut the SQL compile time inside `applySLA`), tickets, messages and tags inserted in multi-row batches of 200, and the plain secondary indexes of the big tables dropped before the rows go in and built once at the end (`deferIndexes`). The profile before showed 47 % of the time in `backfillDerived`/`applySLA` and the rest in inserts that kept twelve ticket indexes current. On 24 December the same seed took 35 to 41 s on a busy machine; a profile showed 40 % of it reading back pages from the file. Three changes brought it to **11.3 s** under the same load: the seeding connection has a 96 MiB page cache (`beginBulk`), the indexes of `messages` come back before the fixtures replace the messages of single tickets, and the read in `applySLA` is written `t.id=+?`, because with a bare `?` SQLite planned the join again for each of the 30 000 tickets. Earlier note: what remained was `backfillDerived` (about half of the 15.9 s, one ticket at a time through the same `applySLA` the handlers use). The mid seed runs in about 5 s or less (`TestMidSeedShape`).

Edge-case records (`TestSeedEdgeCases`): customer 1 has a 120-character name; the ticket "Kassesystem: recurring sync failure" has 210 messages; the ticket "No details" has every optional field empty; organisation 2 has MRR 0; one ticket subject starts with `=SUM(`; Vidar Wold is deactivated and keeps 30 closed tickets; about 7 % of the tickets sit in the restricted Security queue (reasons "Two-factor lockout" and "API key rotation", worked by Alma and one agent, never by Ada or Jonas). Ada has 18 active tickets, Jonas 14. Seed text is English, plus Norwegian text for customers whose language is `nb` (their agents answer in Norwegian too).

## Speed (S43)

`node scripts/perf.mjs` builds the program, seeds the full size, and measures every list, tile and report over HTTP (the median of
seven) and sign-in and route changes in a browser. It fails when one is over its budget. Measured 24 December 2026 at 30 000
tickets and 118 520 messages, on a machine that was running other builds at the same time:

| What | Budget | Measured |
| --- | --- | --- |
| Page 1 of tickets, inbox, customers, organisations, audit log, automation runs, articles, users | 100 ms | 1 to 26 ms |
| Their last page, and page 1 with a search | 250 ms | 1 to 46 ms |
| Each dashboard tile, for all tickets and for my queues | 200 ms | 2 to 68 ms |
| Report over 731 days: SLA, volume, CSAT, agents | 300 ms | 169, 244, 64, 264 ms |
| Search over everything | 250 ms | 84 ms |
| The ticket with 210 messages | 80 ms | 15 ms |
| A reply that runs three automations | 150 ms | 29 ms |
| Sign in until the dashboard is drawn | 1.5 s | 0.5 to 0.9 s |
| Route change until the rows are drawn: tickets, customers, organisations | 500 ms | 232, 48, 131 ms |
| Six letters typed in a list search | 1 request | 1 request |
| Start on an existing database | 2 s | 0.1 s |
| First start with the full seed | 15 s, 25 s accepted | 8.5 to 13.9 s with other builds running (24 December) |
| `main.js`, optimised, not minified | 3.5 MB | 7.2 MB, over the budget (1.2 MB with gzip); every application of the repository is between 5.9 and 7.4 MB |

`TestListBudgets` and `TestDefaultListsUseIndexes` (not with `-short`) hold the same requests under a wide limit at the
middle and the full size, and read the query plans: no list may walk or sort a large table.

## Seed content and demo fixtures (S12)

The words of every conversation come from the contact reasons (`server/topics_<area>.go`, six files, one per product area) and `server/seed_content.go`. Each of the 24 reasons has 8 subject patterns with slots (invoice number, amount, plan, error code, month; a pattern without such a slot gets a reference suffix), 3 English and 2 Norwegian customer openings, 2 English and 1 Norwegian closing line. Five arcs are shared by all reasons (answered at once; question and answer; vendor wait with an internal note; solved then reopened; escalated with internal notes), each arc line with at least 4 English and 3 Norwegian phrasings; about 10 % of the messages are internal notes. Every ticket has its own small random stream (ticket number as seed), so the words do not move the main seed stream or any distribution. `TestSeedContentVaried` (no subject more than twice among the 50 newest tickets of a queue, no ticket with two identical consecutive messages, 80 % distinct openings, 5-15 % internal notes) and `TestSeedContentPools` (the counts above) guard it. The ticket seed version is 3.

Demo fixtures (`server/seed_demo.go`; each overwrites an existing seeded ticket in place, so totals and distributions stay; `TestDemoFixtures` asserts each on the small and the mid seed):

| Subject | State |
|---|---|
| Charged twice for the November invoice | Billing, Ada, high, created 14:00 on the last business day before the seed day, no agent reply, breached |
| Payment failed after card renewal | Billing, unassigned, urgent |
| Webhook signature check fails after key rotation | Technical, Jonas, open, 4 messages, the first with 40+ lines (log excerpt and quoted mail) |
| SSO login loop for new employees | Accounts and access, Ada, pending, waiting on customer, one public agent reply |
| Cannot download the October export (two tickets) | same customer and reason, email and web form, 25 minutes apart, both active; 40 more such pairs at the full seed (4 at mid, 2 at small) |
| Webhook deliveries delayed (problem) | with 23 incidents "Webhooks arrive late: <organisation>" from 23 organisations, 3 breached (6 incidents at the small seed); the link to the problem is S32's |
| Kassesystem: recurring sync failure | 210 messages with no two identical neighbours |
| Refund for cancelled plan (Norwegian customer) | solved, customer language `nb`, four Norwegian messages |

## Server on klar-go (K1)

The preferences are klar-go's too since migration 32 (`App.ServePreferences`: `PUT /api/preferences`, table `klar_preferences`).

The session, password, request-wrapper, idempotency, audit-write, list-builder, migration-runner, static-file and header code is klar-go's (`require github.com/davidtoska/elm-klar/klar-go`, `replace ... => ../../klar-go`). The old `sessions`, `idempotency` and `audit_log` tables are retired by migration 8 `klar_tables`; klar-go keeps `klar_sessions`, `klar_idempotency` and `klar_audit`. Non-test server Go: 7 805 lines before, 6 979 after.

S30 (queues and tags): `/admin/queues` (drawer with the restricted switch and a `Transfer` of members, saved as `PUT /api/queues/{id}` then `PUT /api/queues/{id}/members`) and `/admin/tags` (create, rename, recolour, archive and restore; usage counts); `PUT /api/tags/{id}`, `GET /api/tags?all=1`; an archived tag is not offered on new work (`GET /api/tags`, 422 on a ticket write that adds it). Files: `server/queues_admin.go`, `src/Page/Admin/Queues.elm`, `src/Page/Admin/Tags.elm`. Go tests `TestQueueMembers`, `TestQueueRestrictedSwitch`, `TestTagRenameAndArchive`; browser file `scripts/browser-queues.test.mjs`.

## Languages (S42)

The interface is in English and Norwegian bokmål, chosen per person. Codes of the server (statuses, audit actions, events, permissions, the five system views) are named in `src/Copy/Names.elm` and `src/Copy.elm`; `tests/CopyTest.elm` and `TestClientNamesEveryCode` fail when one is missing. `scripts/browser-language.test.mjs` opens every route in both languages, dark and light, at 390 and 1280 px.

English only, on purpose, because it is content and not interface: the articles of the knowledge base (each says its content language), the seed's subjects, messages, notes, queue names and descriptions, tag names, macro and automation names, plan and calendar names, attachment names, and the summaries of the audit log. Article categories and contact reasons have both names; most macros have a Norwegian body. The CSV files keep the codes.

## The assistant is simulated (S35)

The assistant on the ticket page is not an AI model and calls no outside service. `server/assist.go` is a small deterministic classifier: it matches the subject and the last customer message against the keywords of the contact reasons (English and Norwegian) and proposes a queue, a priority, a contact reason, tags and a reply made from the reason's macro. The same ticket at the same version always gets the same proposals; every proposal shows why (the words it matched) and its sources (the three newest solved tickets of the same reason, and the macro). Nothing is applied until a person approves it in the Assistant tab (or with `Shift+.`, which approves all); a rejection needs a reason; a proposal made before someone else changed the ticket is stale and must be made again. The label "Simulated assistant" is on the tab. API: `GET` and `POST /api/tickets/{id}/suggestions`, `POST /api/tickets/{id}/suggestions/decisions`. Go tests `TestSuggestionsAreDeterministic`, `TestDecisionsApplyApprovedOnly`, `TestRejectionNeedsReason`, `TestStaleSuggestion409`, `TestSuggestionSourcesHideRestrictedTickets` (and the restricted-queue walk in `TestRestrictedQueueNeverLeaks`); browser file `scripts/browser-assistant.test.mjs` (J13, D1 step 5, a stale proposal, the keys); elm-test `AssistWireTest`.

## S31 Merge and the duplicate hint

`POST /api/tickets/{id}/merge` (ticket.merge) moves the source's messages to the target (ordered by time, `original_ticket_id` kept), unites tags and followers, closes the source with `merged_into_id` and writes a system message on both sides (in both languages: `messages.body` and `body_nb`, migration 31, `systemLine` in `server/conversation.go`; the reader's is shown). Refusals are 409: `sameTicket`, `merged`, `targetClosed`, `differentCustomer` (unless `confirmDifferentCustomer`). Every write on a merged ticket is 409 `merged` with `fields.mergedInto`. The ticket answer carries `possibleDuplicate` (same customer and contact reason, active, within 2 hours). Screen `/tickets/:id/merge[?target=n]` (`Page/Merge.elm`, hosted in `Page.Ticket`); the bulk bar offers Merge for exactly two selected rows (newer into older). Migration 19. Tests: `TestMerge*`, `TestPossibleDuplicate`, browser `J10` in `scripts/browser-merge.test.mjs`.

## S32 Problems, incidents, follow-ups

Migration 20: `tickets.problem_id` and `follow_up_of` (and a link of older databases by the fixture names). `POST /api/tickets/{id}/link` (ticket.update) links an incident to an open problem or unlinks it (`{problemId: n|null}`; 409 `notIncident`, `problemClosed`). `POST /api/tickets/{id}/solve-incidents` (ticket.bulk) sends one public reply per active linked incident, each with its own customer's placeholders (`body`, or a `macroId` read in each customer's language), solves them in one transaction and answers `{solved, detail}`. Solving an incident of an unsolved problem by hand is 409 `problemUnsolved` until `solveAnyway` is sent (the reply box asks to send again). A customer message on a closed ticket creates a follow-up ticket (`follow_up_of`, same customer, queue, priority and reason, a system message on both) and a message on a merged ticket goes to its target. The ticket answer carries `problem`, `incidents` (50), `incidentCount`, `followUpOf`, `followUps`; the list filter is `problem=linked|none|<id>`. Client: `Page/Ticket/Problem.elm` on the Related tab (link picker, linked incidents, reply text, count dialog). Seed: the fixture problem is linked to its incidents. Tests: `TestSolveIncidents`, `TestLinkProblem`, `TestClosedTicketCreatesFollowUp`, browser `J16` in `scripts/browser-problems.test.mjs`.

## What the slices added

Newer slices describe themselves in SPEC.md and in the sections above.

S15 (properties): the ticket page has a properties column where status, priority, type, queue, assignee, tags and followers are each saved as they change, with Undo in a toast and, on a version conflict, an inline choice, which names what the other person changed, between keeping mine (only the fields I changed go on top) and taking the current value; customer and organisation cards; History (the audit trail) and Related (same customer, same organisation) tabs; the rating is shown read-only.

S16 (collision): a banner names who else is on the ticket and who has a draft; a reply sent after new activity opens a review state with the new messages above the kept draft (Review, Send anyway); the demo menu can put Jonas on a ticket or make the customer reply.

S28 (macros): `/macros` lists macros grouped by queue (languages, actions, use count, active switch); `/macros/new` and `/macros/:id` edit one with an English and a Norwegian body, placeholder buttons, ordered actions and a live preview; applying a macro writes the customer's language (English with a visible note when the macro has no Norwegian text). API: `POST /api/macros/preview`, macros carry `bodies`, `actions`, `queueId`, `active`, `usageCount`, `version`; `GET /api/macros` lists only active macros of the person's queues unless they hold `macro.write`. A macro of a restricted queue does not exist for a person who may not know of the queue, whatever the role: not in the lists, by its address, in a reply, in a rule or in the audit log (`visibleMacros`, `server/queues.go`). Browser file: `scripts/browser-macros.test.mjs`.

S14 (conversation and composer): the ticket page reads like a support tool: Conversation and SLA tabs, message cards by kind with day dividers, the last 50 messages with paging to earlier ones, long forwarded customer mails cut with Show more, and a reply box with Public reply / Internal note, macros (`m`, previewed by the server in the customer's first name), a split Send with the status to set, `Ctrl+Enter`, and a server draft ("Draft saved 10:42") that survives a reload.

S34 (writing the knowledge base): an agent writes an article at `/kb/new` and asks a named editor for a review; the editor finds it under "Waiting for your review" on `/kb` and approves it or returns it with a comment; every save is a version that can be compared and restored; `i` in the reply box inserts a link to an article, and the article counts the tickets it was used in. Browser file `scripts/browser-kb-write.test.mjs` (J14 and four more). Articles are written in one language each (English or Norwegian); the app does not translate them.

S27 (notifications): the bell shows the newest ten as a `NotificationCenter` with a link to `/notifications` (the full list); read, dismiss and read-all go to `POST /api/notifications/read|dismiss`; Settings, tab Notifications, switches a kind off (`users.notification_kinds_off`). Browser file `scripts/browser-notifications.test.mjs`.

S19 (live updates): the page asks `GET /api/changes?since=` every 10 s while the tab is visible; when tickets changed, the dashboard, My queue, the ticket list (rows only) and the open ticket (detail only, the reply box and its draft stay) ask again and keep their old rows until the answer arrives. The header has a Live mark that pauses the polls, a bell (unread count from `GET /api/notifications`, the newest ten in a popover, each linking to its ticket) and, after two failed polls, an offline banner with Try again. With `--demo` the Demo menu has Simulate new ticket and, on a ticket, Simulate a customer rating (`POST /api/demo/new-ticket`, `/api/demo/csat`). `--simulate --simulate-interval 300ms` makes the desk move; the browser file `scripts/browser-live.test.mjs` (C16, L1 to L4) starts its own server that way. The ticker and the handlers share `insertTicket` and `recordRating` (`server/ticket_make.go`).

R1 (the improved library): `Ctrl+Enter` sends from the reply box only; text in the box is saved as a draft also when another ticket is opened or a send is refused; a view is shared with the toggle in the list of saved views. Browser files `browser-drafts` (4 cases) and `browser-twice` (4).

S18 (inbox triage): `/inbox` with five views as tabs with counts, a `WorkQueue` beside the selected ticket (conversation, reply box with its draft, properties), every key of plan section 7 that is built (`src/Keys.elm`), Take next (`POST /api/inbox/next`, one statement, two agents never get the same ticket), snooze (`POST /api/tickets/{id}/snooze`, migration 12, woken by a customer message or the scheduler), next-after-action with an Undo toast, and the selected ticket in the address (`?t=`). Only the reader's own change moves the queue on (`src/Page/Inbox/Own.elm`); a ticket that somebody else took, solved or moved stays open with its row, its reply box and a notice until the reader chooses another one (`src/Page/Inbox/Held.elm`). Go: TestTakeNextIsAtomic, TestInboxOrder, TestInboxNeedsReply, TestSnooze. Browser: `scripts/browser-inbox.test.mjs`.
