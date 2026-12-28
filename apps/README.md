# Standalone Klar applications

Applications consume only Klar's exposed modules. Each owns its Elm client, HTTP
protocol, Go server and SQLite database. They run independently of the library
website and do not import its modules. Before package publication, each Elm
project includes `../../src`; replace that with the package dependency later.

**All applications under `apps/` must be built with Elm and Go, backed by SQLite.**
Node.js is permitted for build and test tooling only, never as an application server.
The servers are built on [`klar-go`](../klar-go/doc.go), the Go package in this repository: sign-in, permissions, writes
with an `Idempotency-Key`, lists, errors, the audit log and the built client. Start with its `doc.go`; the lines for
`go.mod` and the Elm side of the protocol are in [HTTP.md, "A klar-go server"](../website/HTTP.md#a-klar-go-server).

The first four start with the website (`npm run dev`); the others run by themselves, as their READMEs say:

- [Northstar / Calendar](calendar/README.md): a company workspace with 5,006
  employees, 30,000 tasks, projects, roles, two-stage approvals, shared calendars,
  invitations, recurrence and imports. [Consumer findings](calendar/FINDINGS.md).
- [Kitchen Sink](kitchen-sink/README.md): the broad public API exercise, including
  server lists, validated saves, uploads, review, collaboration and workflows.
- [Conduit / RealWorld](realworld/README.md): articles, Markdown editing, comments,
  favorites, author feeds and profiles with one-click demo identities.
  [Consumer findings](realworld/FINDINGS.md).
- [Harbor](harbor/README.md): a persistent operations simulation connecting
  quotations, independent approvals, purchasing, stock, deliveries, settlement,
  quality, reviewed AI suggestions and versioned processes.
  [Implementation coverage](harbor/COVERAGE.md) distinguishes working paths from
  the larger specification's outstanding requirements and evaluation gates.
- [Ledger](ledger/README.md): the accounts of a trading company, from invoices and bills to the journal. **The one to
  copy from** for a new application on klar-go and `Klar.Api`.
- [Fleet](fleet/README.md): delivery dispatch with depots, vehicles, drivers, orders, routes and exceptions.
- [Pulse](pulse/README.md): an operations console with metrics, logs, alert rules, incidents, on-call and a status page.
- [Console](console/README.md): the admin console of a company that sells a hosted API, for its staff and its tenants.
- [Campus](campus/README.md): a school office with students, staff, courses, attendance and grades.
- [People](people/README.md): an HR system for about 3,000 employees, where the role decides which fields a person sees.
- [Tracker](tracker/README.md): projects and issues, with sprints, a Kanban board and a roadmap.
- [Helpdesk](helpdesk/README.md): customer support tickets with SLA timers.

## What klar-go serves for each

klar-go can serve each person's preferences, saved views and notifications (`App.ServePreferences`, `App.ServeViews`,
`App.ServeNotifications`), and `Klar.Api` reads them. An application whose own are something more keeps its own:

| Application | Preferences | Saved views | Notifications |
| --- | --- | --- | --- |
| Ledger, Fleet, Pulse, Console, Campus | klar-go | klar-go | klar-go |
| People | klar-go | its own: HR publishes a view to everybody | klar-go |
| Tracker | klar-go | its own: with revisions, shared in a project | its own: one per issue, and a guest sees fewer |
| Helpdesk | klar-go | its own: with revisions, shared with a team | its own: a ticket the person may no longer see is hidden |
| Harbor | its own: a member of an organization, not a user with a number, owns them | its own, with a permission per list | its own: records with a revision |
| Northstar | its own: the owner is an e-mail address | its own, for the same reason | its own, for the same reason |
| Conduit | none: its API is given by RealWorld | none | none |
| Kitchen Sink | none: it shows components, with documents of its own | none for a person: one shared document | none |

All but Conduit and Kitchen Sink make their requests with `Klar.Api` and send them from `src/Transport.elm`.

From the repository root, install the root tools and each app's test tools,
then run `npm run dev` (`npm start` is an alias). The website at `http://localhost:8000` starts the Go processes of the first four. Calendar is proxied under `/calendar-app/`; `/kitchen-sink-app/` opens
Kitchen Sink on its own loopback origin, preserving its standalone URL contract.
`/realworld-app/` opens Conduit and `/harbor-app/` opens Harbor on their own loopback
origins. The four use automatically assigned ports. Ctrl+C stops the website and their Go processes.
Use `npm run dev -- 8001` for a different website port. Calendar, the company
workspace, invitations/notifications and Google connections are views in the same
Northstar application, sharing its session and database. The startup output and
the website's Applications page provide direct links to every view.
No application API is implemented in Node or in an Elm dummy server.

Calendar's local website database is `calendar/data/showcase.sqlite`; Kitchen Sink
uses `kitchen-sink/data/kitchen-sink.sqlite`. Existing databases are preserved.
Set `KLAR_CALENDAR_SHOWCASE_DB` and `KLAR_KITCHEN_SINK_DB` to override them.
Conduit uses `realworld/data/realworld.sqlite`; override it with `KLAR_REALWORLD_DB`.
Harbor uses `harbor/data/harbor.sqlite`; override it with `KLAR_HARBOR_DB`.
See each app's README to run it by itself or verify it.

## Consolidated examples

The former small programs and simulated business pages have been removed. Their
useful component compositions are represented by the website's isolated demos
and by the larger Kitchen Sink consumer:

- Application starter: AppShell, settings, routing, overlays and remote tables.
- Inbox: server-side search, sort, filters, pagination and saved views (Rules).
- Edit form and multi-step flow: validation, request tickets, server field errors,
  wizard steps and the leave-draft sandbox (Forms and Structure).
- Confirm action and command palette: overlays, pending/failure states and focus.
- Dashboard: separate component regions and real order-backed remote states.
- Review desk: queue/card views, conflicts, audit events and notifications.
- Process studio: editable workflow definitions persisted through Go; pure engine
  execution remains local and explicit. No AI provider is connected.

These are reference consumers for further product development, not a claim that
every former simulated business workflow has a production implementation. The
apps' READMEs and Kitchen Sink's coverage file describe the verified boundaries.
Keep new applications few and substantial, and use Elm/Go/SQLite.

## Adding an application

Every application is listed in [`apps.json`](apps.json): its Elm entry and output, the
Elm directories `elm-format` and `klar-lint` cover, the npm script `verify:apps` runs, whether
CI installs its npm tools, and the browser tests `test:browser` runs. `build:apps`,
`lint:apps`, `format`, `check:format`, `verify:apps`, `test:browser` and CI all read it
through `scripts/apps/run.mjs`, so a new application adds one entry there and changes
nothing else outside `apps/`.
