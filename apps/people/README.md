# People

An HR application for a company of about 3,000 employees, built with Elm, Klar,
Go and SQLite. See [SPEC.md](SPEC.md) for users, screens, data model and journeys
and [FINDINGS.md](FINDINGS.md) for the friction met while consuming Klar.

Status: slice S4. The Go server (schema migrations, deterministic seed,
sessions, roles, audit log, idempotent writes, server paging/sorting/filtering,
handler tests) is complete for employees, departments, leave, reviews,
onboarding, audit, dashboard and search. The Elm client has the shell, sign-in,
directory, dashboard figures, settings and, as page modules in `src/Page/`:
employee detail (sections, onboarding checklist, change history), the employee
create/edit form (server field errors, version conflict), department detail with
members, my leave (balance, requests, new request, cancel) and performance
reviews (list, create, submit). Slice S4 adds: leave approvals (`/approvals`, manager and HR: pending queue,
decide dialog with a comment and server field errors), the org chart (`/departments`, Klar.Tree),
dashboard charts (headcount by department, hires per month, leave days by kind), the audit log
(`/audit`, HR: server paging, sorting, search, entity and action filters) and a command palette
(Ctrl K or the Search button: screens, employees and departments from `/api/search`).
The team calendar, onboarding and the PermissionMatrix are the next slice.

## Run

From the repository root run `npm install` once, then from `apps/people`:

```sh
npm start                      # builds the client, seeds an empty database, serves port 8804
node scripts/run.mjs --port 0  # an automatically assigned port, printed on start
```

Open **http://127.0.0.1:8804**. Flags of the Go server (`go run ./server`):

| Flag | Default | Meaning |
| --- | --- | --- |
| `--port` | `8804` | Port; `0` picks a free one and prints it |
| `--host` | `127.0.0.1` | Must be a loopback address |
| `--db` | `data/people.sqlite` | SQLite file; never reset by startup |
| `--public` | `public` | Compiled Elm files |
| `--demo` | off | Seed the synthetic company when the database is empty; enables the demo flags |
| `--seed-size` | `full` | `small` or `full` (accepted; one size until S3b) |
| `--simulate` | off | Accepted; the ticker comes later |
| `--clock` | real clock | RFC 3339 moment or `YYYY-MM-DD`; only with `--demo`, else the server exits naming `--demo`. Use a fresh `--db` with it |

The seed is deterministic (3,000 employees, about 13,500 history entries, 5,400
leave requests and 22,700 leave days) and takes a few seconds on first start.

## Demo users

All data is fictional. Passwords are stored as salted PBKDF2-SHA256 hashes.

| Role | Email | Password |
| --- | --- | --- |
| Employee | `employee@people.example` | `employee-demo-2026` |
| Manager (of the employee) | `manager@people.example` | `manager-demo-2026` |
| HR admin | `hr@people.example` | `hr-demo-2026` |

The sign-in page has buttons that fill in these credentials.

## Test and verify

```sh
npm test      # go test ./server: handlers, validation, idempotency, roles, seed
npm run build # elm make --optimize
npm run verify
```

`npm run verify` is the build and the Go tests for now. Browser tests come with
the later slices.

## API in short

JSON under `/api`, session in the `people_session` cookie (HttpOnly, SameSite=Strict; no bearer header). `GET /api/health` needs no session. Moments in JSON are Unix milliseconds; five wrong passwords for one address in a minute give 429.
Lists answer `{items,total,page,pageSize}` and take `page`, `pageSize` (1 to 200),
`sort`, `dir`, `q` and filters (`status`, `department`, ...). Errors are
`{code,message,fields}`. Every POST, PUT and DELETE except sign-in needs an
`Idempotency-Key`; see SPEC.md. The permission table is `server/permissions.go`.

## Layout

- `server/`: `main.go` (flags), `store.go` (migrations), `seed.go`, `http.go`
  (errors, JSON, headers, static files), `routes.go` (route table, wrappers, idempotency), `list.go` (list builder), `auth.go`, `audit.go`, `messages.go`, `permissions.go`,
  `employees.go`, `departments.go`, `leave.go`, `reviews.go`, `lookups.go` (pick lists for forms),
  `overview.go` (onboarding, audit, dashboard, search), tests per area (`harness_test.go`, `auth_test.go`, `routes_test.go`, ...).
- `src/`: `Main.elm` (shell, sign-in, directory, dashboard, settings, routing to the pages),
  `Api.elm` (HTTP boundary), `Route.elm`, `Copy.elm` (English and Norwegian),
  `Shared.elm` (context of a page, failure mapping, Idempotency-Key discipline),
  `Page/*.elm` (one module per screen: its own model, messages, update and view; `Approvals`, `Departments`
  and `Audit` are new; their texts are written beside their use with `Shared.pick`, Norwegian then English).
