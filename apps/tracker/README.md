# Tracker

A project and issue tracker for a fictional software company, built with Elm, Klar, Go
and SQLite. It is the large demo application of the repository: workspaces with projects,
issues (type, workflow status, priority, estimate, assignee, labels, parent epic), sprints,
a Kanban board, a roadmap, comments, an activity history, saved views and an audit log.

This is a work in progress, built in slices. See [SPEC.md](SPEC.md) for the target and
[FINDINGS.md](FINDINGS.md) for the friction met while using Klar.

## What exists now

- **Go server** (`server/`): sign-in with sessions and three roles, migrations, a
  deterministic seed of 12 000 issues, JSON API with server-side paging, sorting and
  filtering, bulk update, comments, history, sprints (start and close), projects,
  workflow, labels, saved views, dashboard numbers, board, roadmap, search, audit log.
  Every write needs an `Idempotency-Key` and writes an audit row. Go handler tests cover it.
- **Elm client** (`src/`, pages in `src/Page/`): sign-in, application shell with navigation,
  the backlog (server table with search, sort, filters, paging, bulk edit of ticked rows),
  issue detail (status change, Markdown comments, history), create and edit issue (declared
  Klar form, server errors on the fields, version conflict, Idempotency-Key), projects (list,
  detail, create, edit), sprints (list, plan with add and remove of issues, start, close,
  create, edit), settings (language, light/dark/system, density, kept with
  `Settings.encodePreferences`), English and Norwegian.

- **Slice 4**: the board (`/board`, Klar.Kanban by workflow status for one project, sprint
  filter; moving a card is `PUT /issues/{id}` with the card's version and an Idempotency-Key, shown
  as saving, saved or not saved with retry, taken back when the server refuses; viewers cannot move),
  the dashboard (`/dashboard`, counts, charts by status, type and priority, created against closed
  per week, workload, and the sprint burn-down from `GET /sprints/{id}/burndown`), the workspace
  activity feed (`/activity`) and the audit log (`/audit`, administrators, server paged, sorted,
  filtered by record and searched).

Not built yet: saved views screen, command palette (Ctrl+K), roadmap timeline, editing the
workflow, members and labels of a project.

## Run

From `apps/tracker`, with the repository's tools installed (`npm install` in the root):

```sh
npm start        # builds the Elm client and starts the server with demo data
```

Open **http://127.0.0.1:8805**. The database is `data/tracker.sqlite`; it is created and
seeded on first start and never reset afterwards. The server flags are:

| Flag | Default | Meaning |
| --- | --- | --- |
| `--port` | `8805` | Port; `0` picks a free port and prints it |
| `--host` | `127.0.0.1` | Loopback address only |
| `--db` | `data/tracker.sqlite` | SQLite file |
| `--public` | `public` | Compiled Elm assets |
| `--demo` | off | Seed an empty database; lists demo users at `/api/demo-users` and offers `POST /api/demo-session` (switch user without a password) |
| `--clock` | real time | RFC 3339 instant the server's clock starts at, for example `2026-12-16T10:00:00+01:00`. Demo only: refused without `--demo` or with a value that is not RFC 3339. It is for demos and tests, not for operation; use a fresh `--db` with it, because a database seeded under one clock is not adjusted when opened under an earlier one |
| `--seed-size` | `full` | `small` (300 issues, for browser tests) or `full` (12 000) |

Passwords are stored as `pbkdf2$<rounds>$<salt hex>$<key hex>` (100 000 rounds). Server messages come in English and Norwegian by `Accept-Language` (without the header, the signed-in person's stored locale). `GET /api/session` also answers `today`, the Oslo date of the server clock.

Go is found as in the other apps (`KLAR_GO`, the bundled toolchain or `go` on `PATH`).
To run the server by hand: `go run ./server --demo --port 0 --db /tmp/tracker.sqlite`.

## Test and verify

```sh
npm test               # go test ./server
npm run test:browser   # browser cases C1 and C3 (scripts/browser.test.mjs)
npm run verify         # elm make (optimized), go test and the browser file
```

## Demo users

Only these users can sign in. They are synthetic; the password hashes are PBKDF2-SHA256.

| Email | Name | Role | Password |
| --- | --- | --- | --- |
| ada@northwind.test | Ada Nilsen | admin | `tracker-admin-1` |
| ivar@northwind.test | Ivar Berg | lead (WEB, API) | `tracker-lead-1` |
| tora@northwind.test | Tora Lund | lead (MOB) | `tracker-lead-2` |
| mia@northwind.test | Mia Dahl | member | `tracker-member-1` |
| ola@northwind.test | Ola Haugen | member | `tracker-member-2` |
| vera@northwind.test | Vera Moen | viewer | `tracker-viewer-1` |
| gus@fjordbank.test | Gus Fjeld | guest | `tracker-guest-1` |
| hanne@nordkraft.test | Hanne Vik | guest | `tracker-guest-2` |

Liam Aasen (guest, bergenmedia.test) is a seeded reporter without a password. The other 55
seeded users own issues but have no password. The sign-in page lists the eight people when
the server runs with `--demo`; the sign-in is a demo facility. Guests are not yet limited to
their own requests (S6 adds the visibility rules).

## API in brief

JSON under `/api`, cookie session `tracker_session`. Writes need `Idempotency-Key: <unique per
write>`, a JSON body, and an `Origin` (when sent) that is this server. A repeat of the same key
and body returns the first response (`Idempotent-Replay: true`). Each route names one of 24
permissions (`GET /api/session` lists the caller's, and `leadOf`); a lead holds the project
permissions only in projects they lead. `GET /api/health` answers `{status, app, schema}`; an
unknown `/api/...` path is a JSON 404. Lists answer `{items, total, page, pageSize}` and take
`page`, `pageSize` (1 to 200), `sort`, `dir`, `from`, `to`, `q` and the filters of that list; an
unknown sort key, parameter or filter value is 422 with the name in `fields`. Errors are
`{code, message, fields}` with camelCase codes (`badCredentials`, `notFound`, `conflict`,
`idempotencyKeyRequired`, `sprintState` ...).

| Path | Notes |
| --- | --- |
| `POST/GET/DELETE /session`, `PUT /preferences` | Sign in and out; preferences are one JSON object `{locale, mode, density}` as `Settings.encodePreferences` writes them (the old `theme` field is refused) |
| `GET /issues` | Filters: `project`, `status`, `type`, `priority`, `assignee` (`me`, `none`), `sprint` (`none`), `label`, `parent`, `open`, `overdue`, `q` |
| `GET /issues/{id}`, `GET /issue-keys/WEB-12` | Detail with children and workflow |
| `POST /issues`, `PUT /issues/{id}` (with `version`), `DELETE`, `POST /issues/bulk` | 422 per field, 409 `conflict` |
| `GET/POST /issues/{id}/comments`, `GET /issues/{id}/activity`, `GET /activity` | |
| `GET/POST/PUT /sprints`, `POST /sprints/{id}/start`, `/close` | `sprint.manage` (a lead: own projects) |
| `GET/POST/PUT /projects`, `PUT /projects/{id}/workflow`, `/members`, `POST /projects/{id}/labels` | `project.create` (admin), `project.manage`, `workflow.manage` |
| `GET/POST/DELETE /saved-views` | Personal or shared filters |
| `GET /dashboard`, `/board`, `/roadmap`, `/search`, `/audit` (admin) | |
| `GET /sprints/{id}/burndown` | Points left per day against the ideal line; `remaining` is null after the data clock |

The data clock of the dashboard is the newest issue change, because the seed is anchored in
time (December 2026), not on the wall clock.

## Who sees what (S6)

Projects are `workspace` or `private`; a private project (LAB in the seed) and its issues exist only for its members and admins, everyone else gets 404. A guest sees only the projects they belong to and, in them, only the issues they reported or watch (Gus does not see Hanne's request in SUP, not in the list, the detail, search, comments or activity). Comments have no internal kind: a guest reads every comment on an issue they can see. Every issue query carries the literal `deleted_at = ''`. The seed has SUP (the three guests and their requests), LAB (private, led by Tora) and one deactivated user (`user05@northwind.test`, who keeps the issues they own).
