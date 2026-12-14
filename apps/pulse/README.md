# Pulse

Operations monitoring for a fictional platform team, built with Elm, Klar, Go and SQLite:
metric dashboards (time series), a log explorer over 1 000 000 rows, alert rules stored as
`Klar.Rule` JSON, incidents with a timeline, an on-call schedule and a status page editor.

This is a work in progress, built in slices. See [SPEC.md](SPEC.md) for the target and
[FINDINGS.md](FINDINGS.md) for the friction met while using Klar.

## What exists now (slice S1)

- **Go server** (`server/`): sessions with PBKDF2, three roles (viewer, responder, admin),
  8 migrations, a deterministic seed (1 000 000 log lines, 40 metric series of 2 016
  samples, 8 services, 8 alert rules, 24 incidents with timelines, 6 weeks of shifts, status
  page), JSON API with server-side paging, sorting and filtering, an `Idempotency-Key` on every
  write, an audit row for every write, Go handler tests.
- Log explorer API: `offset` and `limit` (what `Klar.ServerList.initScrolling` asks for), a
  `cursor` for keyset paging in time order, `q` (search), `sort` and `dir`, `service` and
  `level` lists, `from` and `to`, and `rule` (a `Klar.Rule.encode` JSON, translated to SQL
  and checked against the fields `service`, `level`, `host`, `message`, `trace_id`, `status`,
  `duration`, `time`).
- Alert rules use the same JSON and are evaluated on the server against the latest samples
  (`GET /api/v1/alert-rules/{id}/evaluate`).

The Elm client is a minimal shell (sign-in and the log explorer list) in this slice.

## What exists now (slice S2)

The client is a `Browser.application` with `Klar.AppShell`, a `SideNav` and path routes
(`/`, `/metrics`, `/logs`, `/incidents`, `/incidents/{id}`, `/settings`), split into `Main`,
`Route`, `Api`, `Session` and `Page/*`. Every screen is in English and Norwegian.

| Screen | Path | What it does |
| --- | --- | --- |
| 1 Sign in | any, signed out | Email and password with field errors, demo-user buttons |
| 2 Overview | `/` | Health tile per service (error rate, open incidents), firing rules, open incidents, error-rate chart (24 h) |
| 3 Metrics | `/metrics` | Line chart per service; metric, range (1h, 6h, 24h, 7d) and service filter |
| 5 Log explorer | `/logs` | Scrolling `ServerList` over 1 000 000 rows; search, rule filter (sent as `rule`), sort on time, service or level |
| 6 Log line | `/logs` (drawer) | Fields, the lines before and after it in the same service, lines in the same trace |
| 9 Incidents | `/incidents` | Server-paged table; search, status and severity filters, sort |
| 10 Incident | `/incidents/{id}` | Summary and the timeline of events with who and when |
| 14 Settings | `/settings` | Language, light or dark, density; kept on the server (`PUT /preferences`) |

Server changes in S2: `GET /metrics/series` takes `range=1h|6h|24h|7d`; the log list sorts
only by the indexed columns (`time`, `service`, `level`; other sorts are a 422 on `sort`);
`PUT /preferences` reads the body of `Settings.encodePreferences` (`locale`, `mode`,
`density` with `normal`); the seed runs with `synchronous=OFF`, batches of 500 log rows and
builds the log indexes after the bulk load.

Next slice: alert rules (7, 8), open incident form and incident updates (11), on-call (12),
status page (13), audit (14), service detail (4) and saved log views.

## Run

From `apps/pulse`, with the repository's tools installed:

```sh
npm start        # builds the Elm client and starts the server with demo data
```

Open **http://127.0.0.1:8813**. The database is `data/pulse.sqlite`; it is created and seeded
on first start (about a minute is never needed: see FINDINGS for the measured time) and is
never reset afterwards.

| Flag | Default | Meaning |
| --- | --- | --- |
| `--port` | `8813` | Port; `0` picks a free port and prints it |
| `--host` | `127.0.0.1` | Loopback address only |
| `--db` | `data/pulse.sqlite` | SQLite file |
| `--demo` | off (`npm start` turns it on) | Seed an empty database and list the demo users |

Tests: `npm test` (Go handler tests with a 5 000 line seed).

## Demo users

| User | Email | Password | Role |
| --- | --- | --- | --- |
| Ada Admin | ada@northwind.test | admin-demo-pass | admin |
| Ivar Admin | ivar@northwind.test | admin-demo-pass | admin |
| Rita Responder | rita@northwind.test | responder-demo-pass | responder |
| Ola Responder | ola@northwind.test | responder-demo-pass | responder |
| Vera Viewer | vera@northwind.test | viewer-demo-pass | viewer |
