# Helpdesk

Customer support tickets with SLA timers, built with Klar (Elm), a Go HTTP server and
SQLite. See [SPEC.md](SPEC.md) for the screens, roles and data model, and
[FINDINGS.md](FINDINGS.md) for what the application found missing or awkward in Klar.

Status: slices S1 to S4. The Go server is complete for the specified API; the Elm client has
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

## Demo users

All passwords are synthetic and only for local evaluation. They are stored hashed
(PBKDF2-SHA256).

| Role | Email | Password |
| --- | --- | --- |
| agent | `agent@helpdesk.test` | `agent-demo-1` |
| team lead | `lead@helpdesk.test` | `lead-demo-1` |
| admin | `admin@helpdesk.test` | `admin-demo-1` |

The seed also holds 21 more staff (agents, some leads) with the agent password. Five failed
sign-ins for one email lock it for ten minutes.

## Test

    npm test          # go test ./server
    npm run verify    # Elm build, then the Go tests

The Go tests cover sign-in and roles, paging, sorting and filtering, validation errors per
field, idempotent writes, revision conflicts, permissions, the SLA and macro behaviour, the
audit row of every write, the dashboard, migrations and the size and determinism of the seed.
One test seeds the full 10 500 tickets twice and takes about half a minute on a busy machine.

## Layout

    server/   main.go routes.go http.go store.go seed.go tickets.go admin.go dashboard.go *_test.go
    src/      Main.elm Api.elm Route.elm Copy.elm (English and Norwegian) Fmt.elm Listing.elm Options.elm
    src/Page/ Customers.elm Organisations.elm NewTicket.elm TicketEdit.elm MyQueue.elm Views.elm Macros.elm Sla.elm Audit.elm
    public/   index.html (main.js is built)
