# Standalone Klar applications

Applications consume only Klar's exposed modules. Each owns its Elm client, HTTP
protocol, Go server and SQLite database. They run independently of the library
website and do not import its modules. Before package publication, each Elm
project includes `../../src`; replace that with the package dependency later.

**All applications under `apps/` must be built with Elm and Go, backed by SQLite.**
Node.js is permitted for build and test tooling only, never as an application server.

There are five maintained applications:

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
- [SaaS Suite](saas/README.md): the flagship four-layer multi-tenant SaaS reference
  application covering `Klar.Api`, `Klar.Entity`, `klar-go` (`Resource[T]`, `StateMachine`,
  `Outbox`, `History`, `Comments`), and `klar-go/platform` (physical DB-per-tenant,
  3-level access scopes, My Account, Tenant Admin, and Platform Owner Console with
  mandatory TOTP 2FA and two-person approvals).

From the repository root, install the root tools and each app's test tools,
then run `npm run dev` (`npm start` is an alias). The website at `http://localhost:8000` starts all five Go
processes. Calendar is proxied under `/calendar-app/`; `/kitchen-sink-app/` opens
Kitchen Sink on its own loopback origin, preserving its standalone URL contract.
`/realworld-app/` opens Conduit, `/harbor-app/` opens Harbor, and `/saas-app/` opens SaaS Suite on their own loopback
origins. All apps use automatically assigned ports. Ctrl+C stops the website and all five Go processes.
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
SaaS Suite stores `platform.sqlite` and per-tenant databases under `saas/data/`; override with `KLAR_SAAS_DATA`.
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
