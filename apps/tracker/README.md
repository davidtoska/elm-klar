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
| `--demo` | off | Seed an empty database and list demo users at `/api/v1/demo-users` |

Go is found as in the other apps (`KLAR_GO`, the bundled toolchain or `go` on `PATH`).
To run the server by hand: `go run ./server --demo --port 0 --db /tmp/tracker.sqlite`.

## Test and verify

```sh
npm test         # go test ./server
npm run verify   # elm make (optimized) and go test
```

## Demo users

Only these users can sign in. They are synthetic; the password hashes are PBKDF2-SHA256.

| Email | Role | Password |
| --- | --- | --- |
| ada@northwind.test | admin | `admin-demo-pass` |
| ivar@northwind.test | admin | `admin-demo-pass` |
| mia@northwind.test | member | `member-demo-pass` |
| ola@northwind.test | member | `member-demo-pass` |
| vera@northwind.test | viewer | `viewer-demo-pass` |

The other 55 seeded users own issues but have no password.

## API in brief

JSON under `/api/v1`, cookie session `tracker_session`. Writes also need the header
`X-Tracker-Request: 1` and `Idempotency-Key: <unique per write>`. A repeat of the same key and
body returns the first response (`Idempotent-Replay: true`). Lists answer
`{items, total, page, pageSize}` and take `page`, `pageSize` (max 200) or `offset` and
`limit`, `sort`, `dir` and filters. Errors are `{code, message, fields}`.

| Path | Notes |
| --- | --- |
| `POST/GET/DELETE /session`, `PUT /preferences` | Sign in and out; preferences are `{locale, mode, density}` as `Settings.encodePreferences` writes them (`theme` is still read as `mode`; density may be `normal`) |
| `GET /issues` | Filters: `project`, `status`, `type`, `priority`, `assignee` (`me`, `none`), `sprint` (`none`), `label`, `parent`, `open`, `overdue`, `q` |
| `GET /issues/{id}`, `GET /issue-keys/WEB-12` | Detail with children and workflow |
| `POST /issues`, `PUT /issues/{id}` (with `version`), `DELETE`, `POST /issues/bulk` | 422 per field, 409 `version_conflict` |
| `GET/POST /issues/{id}/comments`, `GET /issues/{id}/activity`, `GET /activity` | |
| `GET/POST/PUT /sprints`, `POST /sprints/{id}/start`, `/close` | Admin writes |
| `GET/POST/PUT /projects`, `PUT /projects/{id}/workflow`, `/members`, `POST /projects/{id}/labels` | Admin writes |
| `GET/POST/DELETE /saved-views` | Personal or shared filters |
| `GET /dashboard`, `/board`, `/roadmap`, `/search`, `/audit` (admin) | |
| `GET /sprints/{id}/burndown` | Points left per day against the ideal line; `remaining` is null after the data clock |

The data clock of the dashboard is the newest issue change, because the seed is anchored in
time (December 2026), not on the wall clock.
