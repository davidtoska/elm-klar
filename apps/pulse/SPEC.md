# Pulse: specification

Pulse is an operations monitoring application for a fictional platform team ("Northwind
Platform"): metric dashboards, a log explorer, alert rules, incidents with a timeline, an
on-call schedule and a status page editor. It is a demo that exercises Klar on time
series, a million-row server list and rule editing. Elm client, Go `net/http` server,
SQLite (`modernc.org/sqlite`). English and Norwegian; light and dark theme.

## Users and roles

| Role        | Can do |
|-------------|--------|
| `viewer`    | Read everything (dashboards, logs, rules, incidents, schedule, status page); save personal log views and preferences. |
| `responder` | Viewer plus open and update incidents, post timeline events, acknowledge, change the status of a status-page component. |
| `admin`     | Responder plus alert rules (create, edit, enable, delete), services, on-call shifts, status page content and posts, the audit log. |

Demo users (see README): Ada Admin, Ivar Admin (admin), Rita Responder, Ola Responder
(responder), Vera Viewer (viewer). Other seeded users are on call but cannot sign in.

## Screens (target: 14)

1. Sign in
2. Overview: service health tiles, open incidents, firing rules, error-rate chart
3. Metrics: chart per metric with a time axis, range picker (1h, 6h, 24h, 7d), service filter, step
4. Service detail: its metrics, recent logs, incidents, on-call now
5. Log explorer: ServerList over 1 000 000 rows (scrolling), search, sort, rule filter, saved views
6. Log line detail (drawer): fields, trace id, context lines around it
7. Alert rules: list with state (enabled, firing)
8. Alert rule editor: RuleBuilder, severity, window, test against current data
9. Incidents: list with filters (status, severity, service)
10. Incident detail: timeline of events, status and severity changes, notes, assign
11. Open incident (form with server errors)
12. On-call schedule: week grid per layer (primary, secondary), current responders
13. Status page editor: components, groups, posts (incident, maintenance, notice), preview
14. Settings and audit log (language, theme, density; admin: audit)

## Data

`users`, `sessions`, `preferences`, `services` (8), `metric_series` (service x metric,
40) with `metric_samples` (5 minute samples for 7 days), `log_lines` (1 000 000 rows: ts,
service, level, host, message, trace id, HTTP status, duration), `alert_rules` (the rule is
stored as JSON in the shape of `Klar.Rule.encode`), `incidents` with `incident_events`
(the timeline), `oncall_shifts`, `status_components`, `status_posts`, `status_page`,
`saved_views`, `audit`, `idempotency`, `schema_migrations`. Times are UTC; logs and samples
store unix seconds, other tables RFC 3339 text.

## Main journeys

1. Sign in, read the overview, open a service with a degraded metric.
2. Find the cause in the logs: scroll a million rows, filter with a rule (service is
   `checkout` and level is any of `error`, `fatal`), save the view, open a line.
3. An alert fires: open the rule, adjust the threshold in the RuleBuilder, test it.
4. Open an incident, assign the commander, add notes, move it to resolved; the timeline
   keeps each change with who and when.
5. Check who is on call, add or move a shift.
6. Mark a component as degraded and publish a status post; the public status endpoint shows it.

## HTTP API (JSON, `/api/v1`, cookie session)

Writes need roles as above, `X-Pulse-Request: 1` and an `Idempotency-Key`; each writes audit rows.
Errors are `{code,message,fields}`.

- `POST/DELETE /session`, `GET /session`, `PUT /preferences`, `GET /demo-users` (demo only), `GET /health`
- `GET /users`, `GET|POST|PUT /services`
- `GET /overview`, `GET /metrics/catalog`, `GET /metrics/series?service&metric&from&to&step&agg`
- `GET /logs?offset&limit&q&sort&dir&rule&service&level&from&to&cursor`, `GET /logs/{id}` (with context),
  `GET /logs/histogram`, `GET /logs/facets`
- `GET|POST /alert-rules`, `GET|PUT|DELETE /alert-rules/{id}`, `GET /alert-rules/{id}/evaluate`
- `GET|POST /incidents`, `GET|PUT /incidents/{id}`, `POST /incidents/{id}/events`
- `GET /oncall/shifts`, `GET /oncall/now`, `POST|PUT|DELETE /oncall/shifts[/{id}]`
- `GET /status/page`, `PUT /status/page`, `GET|POST /status/components`, `PUT|DELETE /status/components/{id}`,
  `GET|POST /status/posts`, `PUT|DELETE /status/posts/{id}`, `GET /public/status` (no sign-in)
- `GET|POST /saved-views`, `DELETE /saved-views/{id}`, `GET /audit` (admin)
