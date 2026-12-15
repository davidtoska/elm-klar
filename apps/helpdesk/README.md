# Helpdesk

Customer support tickets with SLA timers, built with Klar (Elm), a Go HTTP server and
SQLite. See [SPEC.md](SPEC.md) for the screens, roles and data model, and
[FINDINGS.md](FINDINGS.md) for what the application found missing or awkward in Klar.

Status: slices S1 to S6 (S5: path routes, pages with their own state behind a `Context`,
`Accept-Language` from the chosen language on every request, elm-test; S6: language, mode and density kept per
user on the server and in `localStorage` so the sign-in page already speaks the person's language, one exit for a lost
session (401) that returns to the asked address, demo users on the sign-in page from `/api/demo-users`, theme plum,
browser cases C2, C2b, C3, C9, C10). The Go server is complete for the specified API; the Elm client has
sign-in, the shell, dashboard counts, the ticket list, the ticket detail with its edit form and
CSAT, the new ticket form, customers and organisations (list and detail), settings, and (S4) My queue with keyboard triage
(`j`/`k`, `a` take, `s` next status, `o` open, `g q` go to the queue), saved views, macros, SLA policies
and the audit log (the last three for team leads). Dashboard charts and the command palette (`Ctrl+K`) are next.

## Run

From the repository root, install the root tools once (`npm install`), then:

    cd apps/helpdesk
    npm start

This builds the Elm client and starts the server with `--demo` on `http://127.0.0.1:8802`,
seeding `data/helpdesk.sqlite` on the first start (about 4 seconds for 10 500 tickets).
An existing database is never reset.

Server flags (`go run ./server`):

| Flag | Default | Meaning |
| --- | --- | --- |
| `--port` | `8802` | Port; `0` picks a free one and prints the address |
| `--host` | `127.0.0.1` | Must be a loopback address |
| `--db` | `data/helpdesk.sqlite` | SQLite file |
| `--public` | `public` | Compiled Elm client |
| `--demo` | off | Seed the synthetic company when the database is empty |
| `--seed-size` | `full` | `small` (150 tickets, under a second) or `full` (10 500 tickets); with `--demo` |
| `--simulate`, `--simulate-interval` | off, `8s` | Accepted; simulated activity arrives in a later slice |
| `--clock` | real clock | An RFC 3339 instant the server clock starts at, for demos and tests, for example `2026-12-09T10:30:00+01:00`. Only with `--demo`; without it the server refuses to start. Use a fresh `--db`: a database seeded under one clock is not adjusted when opened under an earlier one |

`GET /api/health` answers `{"status":"ok","app":"helpdesk","schema":3}` without a session. Every
answer carries the six security headers (nosniff, same-origin referrer policy, frame deny,
same-origin opener policy, permissions policy, and a content security policy that allows scripts
from this origin only, so `public/boot.js` mounts the client).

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

Cookie `helpdesk_session` (HttpOnly, SameSite=Strict, 12 hours; the table holds its SHA-256).
Every write needs `Content-Type: application/json` and an `Idempotency-Key` (1 to 120 characters,
per user; same key and request replays with `Idempotent-Replay: true`, another request is 422
`idempotencyKeyReused`). Sign-in and the demo switch take no key. Errors are
`{code, message, fields, current?}`. Lists take `page`, `pageSize` (at most 200), `sort`, `dir`,
`q`, `from`, `to` and filters; an unknown sort, filter value or date is 422. Moments are Unix
milliseconds in fields ending `At`. Records that can be edited carry `version`; a stale save is 409
`conflict` with `current`. Messages follow `Accept-Language` (`nb` or `en`).

SLA (slice S8): every ticket answers `sla: {state, clock, dueAt, remainingMinutes, running, planName, calendarName, asOf}` and
`awaiting`; the list filters `sla=breached|atRisk|paused|ok|met|missed` and sorts by `due`;
`GET /api/sla/preview` shows the plan and due times a new ticket would get; `GET /api/session` carries the
Oslo `zone`. A scheduler goroutine sweeps the clocks every minute (also without `--simulate`).

## Test

    npm test          # go test ./server
    npm run test:elm      # elm-test --offline: routes, list addresses, form errors
    npm run test:browser  # eleven headless-browser cases on a small-seed server (needs Chrome or Edge)
    npm run verify    # Elm build, the Go tests, then the browser cases

The Go tests cover sign-in and roles, paging, sorting and filtering, validation errors per
field, idempotent writes, version conflicts, permissions, the SLA and macro behaviour, the
audit row of every write, the dashboard, migrations and the size and determinism of the seed.
One test seeds the full 10 500 tickets twice and takes about half a minute on a busy machine.

## Layout

    server/   main.go routes.go http.go store.go list.go auth.go audit.go export.go seed.go
              tickets.go messages.go macros.go sla.go customers.go organisations.go users.go
              views.go search.go dashboard.go calendar.go sla_plans.go sla_seed.go *_test.go (harness_test.go has the shared helpers)
    scripts/  run.mjs server.mjs browser.test.mjs (npm run test:browser: cases C1, T0, R1, N1, K1, D0, C2, C2b, C3, C9, C10)
    tests/    RouteTest.elm ListUrlTest.elm SubmissionTest.elm (npm run test:elm, 17 cases)
    src/      Main.elm (flags, the preferences port, session, shell, one state per page; 599 lines) Types.elm (Model, Msg) View.elm (shell, dispatch)
              Context.elm (Context in, Out back: Go, Address, SessionEnded, Notify) Route.elm (path routes)
              Api.elm (transport with Accept-Language and Idempotency-Key, Failure, toProblem, toSubmission, listUrl)
              Api/Tickets.elm Api/Session.elm (decoders)
              Copy.elm Copy/Session.elm Copy/Customers.elm Copy/NewTicket.elm (English and Norwegian) Fmt.elm Options.elm
    src/Page/ SignIn Tickets Ticket (own state, update and Out) Dashboard Settings NotFound Customers Organisations
              NewTicket TicketEdit MyQueue Views Macros Sla Audit
    routes    /, /tickets, /tickets/12, /tickets?status=..., /customers, /organisations, /queue, /settings ...
              the server answers index.html for every path that is neither /api/ nor a file
    public/   index.html boot.js (flags: seed, language, preferences from localStorage `helpdesk.preferences`; the
              port `savePreferences`) (main.js is built)

## The seed at scale (S11, partial)

Sizes (`seedSize`): full 30 000 tickets, 9 000 customers, 600 organisations, 16 staff; `midSeed` (tests only) 3 000 / 900 / 60; small 150 / 60 / 20. The full seed (`TestFullSeedNumbers`, without `-short`, GOMAXPROCS=3, 15 Dec 2026): 118 828 messages, **15.9 s and 50.8 MB** (it was 47.9 s before the speed work; the plan's target is 15 s, the accepted bound 25 s). What made it fast (`server/seed_batch.go`): one transaction with every statement prepared once (`stmtCache`, which also cut the SQL compile time inside `applySLA`), tickets, messages and tags inserted in multi-row batches of 200, and the plain secondary indexes of the big tables dropped before the rows go in and built once at the end (`deferIndexes`). The profile before showed 47 % of the time in `backfillDerived`/`applySLA` and the rest in inserts that kept twelve ticket indexes current. What remains is `backfillDerived` (about half of the 15.9 s, one ticket at a time through the same `applySLA` the handlers use). The mid seed runs in about 5 s or less (`TestMidSeedShape`).

Edge-case records (`TestSeedEdgeCases`): customer 1 has a 120-character name; the ticket "Kassesystem: recurring sync failure" has 210 messages; the ticket "No details" has every optional field empty; organisation 2 has MRR 0; one ticket subject starts with `=SUM(`; Vidar Wold is deactivated and keeps 30 closed tickets; about 7 % of the tickets sit in the restricted Security queue (reasons "Two-factor lockout" and "API key rotation", worked by Alma and one agent, never by Ada or Jonas). Ada has 18 active tickets, Jonas 14. Seed text is English plus Norwegian customer opening lines.
