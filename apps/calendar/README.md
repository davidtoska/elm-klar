# Northstar: company workspace and calendar

An Elm calendar with a Go HTTP server and SQLite persistence. It supports day,
week, month and agenda views, shared calendars, invitations, recurrence and
ICS/Google-calendar import. The app uses public Klar modules; transport and
calendar-specific behavior stay here, outside the library.

The **Company workspace** at `#/workplace` extends the calendar into a large
dummy company: 5,006 employees, 30,000 tasks, twelve projects and eight departments,
with SQL search, filters, sorting, pages, project counts, role editing, comments,
checklists, assignment and reassignment, two-stage approvals and an audit trail.
Managers can schedule a task deadline and invite its assignee using the existing
calendar/RSVP flow. Eight department calendars contain 2,400 additional meetings.
Reassigning scheduled work moves its invitation to the new assignee, atomically,
when the manager has calendar write access. [FINDINGS.md](FINDINGS.md) records
the experience of building against Klar's public documentation, proposed
improvements and measured limits.

## Run

Install the repository's npm tools and Go 1.26+ on PATH. `KLAR_GO` can instead
point to a Go executable. From the repository root:

```sh
npm install
npm run calendar -- --demo
```

Open `http://localhost:8080`. Without `--demo`, register the first account.
Demo mode offers six one-click sign-ins. The demo password is read from `CALENDAR_DEMO_PASSWORD`; when it is unset the local-demo-only fallback `calendar123` is used (never logged). Set the variable before the first `--demo` start, because the accounts are seeded once:

| Persona | Organization permission | Useful scenario |
| --- | --- | --- |
| Ada Lovelace | Administrator | Assign work, manage roles, final approval |
| Bob Hansen | Operations manager | Assign, schedule and first-stage approval |
| Cleo Berg | Employee | Complete assigned checklists, comment, submit, RSVP |
| Dana Solberg | Second manager | Independent approval of another manager's work |
| Evan Lund | Auditor | Read the company register and audit trail; no writes |
| Frida Nilsen | Second employee | Assignment, reassignment and invitation isolation |

Organization permissions are independent of calendar owner/writer/reader roles.
The other 5,000 employees are searchable directory records, not sign-in accounts.
On the first workplace migration, demo mode adds its three extra personas and
seeds the work tables once. Existing calendar data is preserved. Restarting never
replaces or duplicates work data. Without `--demo`, the work tables start empty;
the first company account becomes administrator and later accounts are employees.

To try the whole flow: sign in as Ada, open Company workspace, assign a task to
Cleo, then schedule its deadline into a writable calendar. Sign out and use Cleo
to complete both checklist items, add a comment, request approval and reply to the
invitation. Bob approves operations; Ada approves leadership. Rejection needs a
comment and the assignee can reopen and resubmit. Use Employees to edit roles,
Projects for aggregated workloads and Audit trail for the latest fifty changes.

For the library website, `npm start` builds both app clients and starts their Go
servers. Calendar is available behind `/calendar-app/`. Open it from Applications
or the Calendar component's **Open full calendar** link.
Node handles repository tooling and the showcase proxy only, not the calendar API.

The standalone app also runs without Node once Elm is compiled:

```sh
cd apps/calendar
go run ./server --demo
```

| Setting | Default |
| --- | --- |
| `--port` / `PORT` | `8080`, on loopback |
| `--addr` | Overrides host/port; `127.0.0.1:0` chooses a free port |
| `--db` / `CALENDAR_DB` | `data/calendar.sqlite` |
| Showcase database | `data/showcase.sqlite`, independent of standalone data |
| `--assets` | Working directory containing `index.html` and compiled `main.js` |
| `--prefix` | Empty; the showcase uses `/calendar-app` and scoped cookies |
| `--google-client-id` / `GOOGLE_CLIENT_ID` | Empty; Google OAuth client identifier (private server) |
| `--import-json` / `CALENDAR_DATA` | Legacy JSON to import into an uninitialized database |

## Existing data

On first start, the server imports an existing legacy JSON store when provided,
or looks for `server/data.json`, preferring the old root backup if it still exists.
The showcase similarly supplies its legacy `showcase-data.json`. Users, scrypt
password hashes, sessions, calendar and
event ids, sharing rules and preferences are retained. The JSON file is not
modified, and initialization is recorded transactionally so it is not reapplied
over newer SQLite changes. Invalid JSON stops startup instead of seeding over it.

The migration retains the original ignored JSON backups under the old
`calendar/server/` directory as well. Stop/restart any old showcase instances
before using the new app: already running Node servers still use their old JSON
store. To migrate a later backup, give its path with `--import-json` and choose a
new `--db` path. Do not delete an existing SQLite database to force an import.

SQLite has separate users, sessions, calendars, events and preferences tables.
The company register adds indexed `work_employees`, `work_tasks` and `work_audit`
tables. It queries these directly rather than loading the complete calendar store.
Event resources retain their JSON fields for import/export compatibility.
Each request reads and writes within one transaction; a failed commit returns an
error and leaves the previous persisted state intact. Data and build output are
ignored by Git.

## HTTP and calendar behavior

The existing Elm client uses ordinary HTTP calls. The server retains the app's
Google-Calendar-shaped `/calendar/v3` resource paths and JSON errors, plus `/auth`
for accounts and sessions, `/api/users`, `/config.json` and `/api/import/google`.
The implementation is a subset: series are returned without expansion/pagination;
Elm expands recurrence with Klar.Recurrence. Guest updates change only their own
RSVP, guest deletion declines an invitation, and free/busy access omits event text.

ICS imports update matching iCalUIDs instead of duplicating events. Whole-calendar
Google import converts changed/cancelled instances into exclusions on the series;
changed instances also become standalone events. Sharing uses owner, writer,
reader and freeBusyReader roles. Time zones use Go's bundled IANA database and
recognize common Windows zone names from calendar files.

**Connections and import** now supports ongoing server-side Google synchronization,
with a deterministic simulator, incremental cursors, polling, token refresh, deletion,
backoff and private read-only mirrors. Real OAuth access is enabled only in a private
instance without demo sign-ins. See [GOOGLE-CALENDAR.md](GOOGLE-CALENDAR.md) for the
simulator walkthrough, private launcher, tested behavior and pending real-account
acceptance checklist. Google consent has not yet been tested with a real account.

Sharing through calendar settings now creates a pending invitation. The recipient
accepts or declines under **Invitations**; acceptance grants access and notifies the
sender. Inbox updates are polled while the tab is visible. The Google-shaped ACL API
remains an immediate permission-management endpoint; the product's sharing workflow
uses the separate consent API.

Not included: email delivery, reminders, rooms/resources, attachments, conferencing,
dragging/resizing events or editing one occurrence independently. Grid.elm retains
the app-specific time grid; the library does not yet provide that component.

## Verify

From the repository root:

```sh
npm run test:calendar-server
npm run calendar:test -- --workers 2
npm run test:workplace
npm run test:connections
npm run build:website
npm run build:apps
```

Go tests exercise accounts, permissions, guest replies, query/update/import
contracts, timezone transitions, SQLite rollback/reopening, concurrent writes and
legacy migration. The HTTP integration check launches real Go processes with
fresh temporary databases, mounted and standalone. Elm tests cover ICS, Google
JSON, recurrence and overlapping-event layout. `npm run check` includes these
checks; production Google authorization is not exercised by the local test suite.
