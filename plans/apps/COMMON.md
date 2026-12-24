# Common rules for the ten example applications

Written Mon 14 Dec 2026 00:45 local, from the tree `<workspace>\elm-klar-auto-b`
at `ccb5eed` (branch `autobuild-b`; the work tree was clean at that moment, so HEAD and
the live tree were the same). Read by: the track B orchestrator, every app lane, and
whoever writes `.autobuild/apps/<app>.md`.

Where this file and an app plan disagree, the app plan wins for that app and says why.
Where this file and `BRIEF.md` or `apps/AGENTS.md` disagree, those win: tell the
orchestrator.

Contents: 1 architecture, 2 the bar, 3 slice protocol, 4 browser tests, 5 pitfalls,
6 state of the ten apps and the theme of each, 7 what each existing app must change to follow section 1.

Words used: **lane** = one subagent that owns one app directory for one run: Sonnet,
or Opus for a slice the plan marks `opus` when the orchestrator has one to give (section
3, INDEX 5.5). **Slice** = the work of one lane in one run (55-80 minutes).
**Orchestrator** = the Opus session that starts lanes, runs the checks and commits.

---

## 1. Architecture every app shares

Each rule names the variant chosen from the five apps built in run B1 and the file to copy
it from. "Reference" means: read that file before writing your own.

### 1.0 klar-go comes first (owner, 15 Dec 2026)

From the run that merges branch `klar-go` (BRIEF section 0, "klar-go"), an app that is on
klar-go, or that takes its K1 slice, does not write or copy the code of these sections: it
uses `klar-go` (read `klar-go/doc.go`; reference app: `apps/campus/server`). 1.3 migrations
(`klar.Migration`, run by `klar.Open`), 1.5 sessions and passwords (`POST/GET/DELETE
/api/session`, `klar.HashPassword`, `Ctx.SignIn` for the demo switch), 1.7 health and
limits, 1.8 Idempotency-Key and 1.9 the audit write (`App.Route` on a method other than
GET, `Ctx.Audit`), 1.11 the error JSON (`klar.Problem`, `Ctx.Fail`, `Ctx.Fields`), 1.12
the list builder (`klar.List`, `Ctx.Page`) and 1.16 headers and static files. The sections
still say what the client sees, and klar-go answers exactly that. What the app keeps: its
tables, its users and roles (1.6: `Can` and `AuditName` on its user type), its handlers,
its seed, clock, preferences, simulated activity, export and print. App helpers on a
request stay methods of the app's own `type Ctx struct{ *klar.Ctx[*User] }`.

Differences from the sections below, all on purpose:

- The tables are `klar_sessions`, `klar_idempotency` and `klar_audit` (same columns as 1.5,
  1.8 and 1.9). The app reads `klar_audit` with SQL and writes it only through `Ctx.Audit`.
- New password hashes use 600 000 rounds; a stored hash keeps its own count. Tests set
  `klar.PasswordRounds = 1000` in an `init`.
- A `DELETE` with no body needs no `Content-Type`.
- A missing static file with an extension is a 404, not `index.html`.
- 1.1's "modernc.org/sqlite only" has one more line: the `require` and `replace` of
  klar-go, copied from `apps/campus/go.mod`.
- A route is one line (`a.Route("POST /api/students", "student.write", handle(s.create))`);
  the route table tests walk is `app.Routes()`.

An app not yet on klar-go follows the sections as written until its K1.

### 1.1 Directory layout

```
apps/<app>/
  SPEC.md  README.md  FINDINGS.md  .gitignore
  elm.json            source-directories ["src", "../../src"]; only the eight elm/* packages
                      the other apps list (browser, core, file, html, http, json, time, url)
  go.mod  go.sum      module klar-<app>; go 1.26.0; modernc.org/sqlite v1.61.0 only
                      (copy both files from apps/ledger: the module cache has that version)
  package.json        scripts build, start, test, verify (1.20); no dependencies
  public/
    index.html        loads /main.js then /boot.js; links /print.css with media="print"
    boot.js           mounting, flags and the ports of 1.14; nothing else
    print.css         1.19
    main.js           build output, git-ignored
  scripts/
    run.mjs           as apps/ledger/scripts/run.mjs (go run / go test through scripts/lib/go.mjs)
    server.mjs        starts the built server for browser tests (4.1)
    browser.test.mjs  the browser cases (4)
    perf.mjs          the measurements of 2.6
  server/             one Go package, `package main`
  src/                Elm
  tests/              elm-test, for pure logic only (2.5)
  data/               the demo database, git-ignored
```

`.gitignore` (reference `apps/ledger/.gitignore`): `/public/main.js`, `/data/`,
`/elm-stuff/`, `/*.exe`, `/coverage.out`, `/screenshots/`.

Never build a binary into the app directory. `apps/helpdesk/server.exe` is such a
leftover (ignored, but it takes disk). Binaries go to a temp directory.

### 1.2 Go package layout

One package in `server/`. No file over 600 lines, tests included (2.7).

| File | Holds |
|---|---|
| `main.go` | flags, loopback check, the clock, open store, seed, ticker, listen, graceful shutdown. Reference `apps/ledger/server/main.go` |
| `store.go` | `openStore`, the `DB` interface, migrations, `nextNumber` |
| `http.go` | `Problem`, `fieldErrors`, `Ctx`, the four wrappers `read`, `write`, `query` and `upload` (1.6, 1.8), JSON writing, static files, security headers |
| `routes.go` | the route table (1.7), nothing else |
| `list.go` | the paging, sort and filter builder (1.12) |
| `auth.go` | password hashing, sign-in, sign-out, session, preferences, demo users |
| `audit.go` | audit writer, record trail, the audit list |
| `messages.go` | `say` (1.13) and the shared messages |
| `seed.go`, `seed_<area>.go` | the seed (1.4) |
| `ticker.go` | the simulated activity (1.17) |
| `export.go` | CSV writing (1.18) |
| `<area>.go` | one file per domain area: types, list, get, create, update, actions |
| `<area>_test.go`, `harness_test.go` | tests per area and the shared test harness |

Flags (all apps, same names): `--host` (default `127.0.0.1`; the server refuses a
non-loopback address), `--port` (a fixed default per app, listed in 6; `0` picks a free
port), `--db` (default `data/<app>.sqlite`, never reset by startup), `--public` (a
directory; empty means the embedded files, 1.16), `--demo`, `--seed-size` (`small` or
`full`, default `full`), `--simulate`, `--simulate-interval` (default `8s`),
`--clock <RFC 3339>`.

`--clock` sets where the server's clock starts, and is the one name for this in all ten
apps (not `--now`, not `--today`). It is honoured only with `--demo`: given without
`--demo`, or with a value `time.Parse(time.RFC3339, ...)` refuses, the server prints one
line that says why and exits. An app whose rules are about days, not hours, may also
accept a plain `YYYY-MM-DD`, which means 00:00 that day local (Europe/Oslo); its plan
says so. Under the flag `now()` answers the given instant plus the time since the process
started, so sessions, "today" and the ticker (1.17) advance from it, and the seed is built
around its date (1.4). Without the flag the clock is the real one. It is for demos and
tests, not for operation: browser files start every server with a fixed `--clock` (4.1),
so no case depends on the weekday or the hour it runs. The README shows the flag and says
to use a fresh `--db` with it: a database seeded under one clock is not adjusted when it
is opened under an earlier one. Go test `TestClockFlag`: the flag with `--demo` gives a
`now()` inside a minute of the value; without `--demo` it is refused; a bad value is
refused.

The last line the server prints before serving is exactly
`<App> ready at http://127.0.0.1:<port>` (all five do this already). Test helpers read it.

SQLite is opened as in `apps/ledger/server/store.go`: `busy_timeout(5000)`,
`foreign_keys(1)`, `journal_mode(WAL)`, `synchronous(NORMAL)`, `_txlock=immediate`,
`SetMaxOpenConns(4)`. Handlers take the `DB` interface (`Exec`, `Query`, `QueryRow`), so
one function serves the pool and a transaction. Inside a write, use only the
transaction: a second connection waits for the first and the request hangs.

No handler calls `time.Now()`. The server has `now func() time.Time` and handlers read
`c.now()`; `main.go` sets it from `--clock` or to the real clock, and tests set it
(reference: `srv.today` in `apps/ledger/server/server_test.go`). Times are stored as UTC
RFC 3339 text, calendar dates as `YYYY-MM-DD`; how a moment travels in JSON is in 1.11.
Money is integer minor units plus a currency code, never a float.

### 1.3 Migrations

Variant chosen: Ledger's (`apps/ledger/server/store.go`). A Go slice
`[]migration{{version, name, sql}}`, a table `schema_migrations(version, name, applied_at)`,
each migration in its own transaction, in order, at startup.

- The list only grows at the end. Never edit a migration that is committed: the owner's
  `data/<app>.sqlite` already has it. A change to a table is a new migration.
- Every foreign key used in a list filter and every default sort column has an index. A
  Go test runs `EXPLAIN QUERY PLAN` for each list's default query at the full seed and
  fails on `SCAN` of a table with more than 5 000 rows (2.6).
- Go test: a fresh database migrates to the last version; opening it again changes nothing.

### 1.4 Seed

Signature in every app: `seedDemo(store *Store, today time.Time, size seedSize) error`,
where `seedSize` is a struct of row counts with two values, `smallSeed` and `fullSeed`.
Variant chosen: Helpdesk's config struct (`apps/helpdesk/server/seed.go`) with Ledger's
`today` parameter (`apps/ledger/server/seed.go`).

- Does nothing when the database already has users. Runs in one transaction.
- Deterministic: `rand.New(rand.NewPCG(20260101, 7))` (math/rand/v2) and no other source
  of randomness or time. Two runs with the same `today` and size give the same rows. A Go
  test seeds twice and compares the row count of every table and a checksum of two tables.
- Relative to `today` (truncated to the day): the data covers the 24 months before it and
  a few weeks after, so "overdue", "this week" and "last month" always have rows.
  `main.go` passes the local date (Europe/Oslo, not the UTC date) of the server clock:
  the real date, or the date of `--clock` (1.2). Tests pass a fixed one (`2026-12-13`).
- `smallSeed`: at most 600 rows in the largest table, under 1 second, and still at least
  two rows of every status, kind and role, and every edge case of the list below. Go tests
  and browser tests use it.
- `fullSeed`: the numbers of 2.2. Only the demo, `perf.mjs` and one Go test use it; that
  test starts with `if testing.Short() { t.Skip() }`.
- Edge cases every seed has, each findable by a stable name or number written in the
  README: a name of 120 characters, a name with `æøå` and one with an apostrophe, a record
  with every optional field empty, a zero amount, a record that is overdue today, a record
  whose text starts with `=` (for the CSV guard), a deactivated user, a record with 200+
  child rows.
- Content reads like a company: real-looking Norwegian and international names, skewed
  distributions (a few customers with most of the volume), working-hour time patterns.
  No "Test 1", no lorem ipsum. Seed text is English; say so in the README.
- Only the demo users (2.3) have a password. Other seeded people have an empty hash and
  cannot sign in, so a 10 000-person seed hashes six passwords, not 10 000.

### 1.5 Sessions and passwords

- Password hash: PBKDF2-SHA256 from the standard library (`crypto/pbkdf2`), stored as one
  text column `pbkdf2$<rounds>$<salt hex>$<key hex>` (People's format,
  `apps/people/server/permissions.go`), so the cost can change without breaking stored
  hashes. `var pbkdf2Rounds = 100_000`. Test files set `func init() { pbkdf2Rounds = 1000 }`
  (Tracker does, `apps/tracker/server/server_test.go` line 41). Compare with
  `subtle.ConstantTimeCompare`. An unknown email costs one hash too, so timing does not
  show whether the account exists.
- Session: a random 32-byte token in a cookie `<app>_session`; the table stores its
  SHA-256, not the token (Tracker's `token_hash`). Cookie: `HttpOnly`, `SameSite=Strict`,
  `Path=/`, 12 hours. The server checks `expires_at` on every request and deletes expired
  rows at sign-in. The cookie is the only credential (no bearer header).
- Five wrong passwords for one address inside a minute give 429 `tooManyAttempts`
  (reference `apps/tracker/server/auth.go`), kept on the `Server` value so each test has
  its own.
- Routes: `POST /api/session` (sign in; needs no Idempotency-Key, 1.8),
  `DELETE /api/session`, `GET /api/session` (user, permissions, preferences, and
  `demo: true` when the server runs with `--demo`), `PUT /api/preferences`, and two that
  are registered only with `--demo`: `GET /api/demo-users` (name, email and role, no
  passwords) and `POST /api/demo-session`.
- Demo passwords are synthetic and follow `<app>-<role>-<n>` (Ledger's README). The
  README lists them and says the sign-in is a demo facility.
- Switching demo user without typing, in all ten apps. `POST /api/demo-session` takes
  `{"email": "..."}` from a signed-in session, accepts only the address of a demo user
  (anything else is 404 `notFound`), ends the caller's session, starts one as that user
  and answers as `GET /api/session` does. Like sign-in it needs no Idempotency-Key, and
  it writes an audit row `auth.switch`. Without `--demo` the route does not exist: 404.
  Client: when the session says `demo`, the user menu has "Switch demo user" with the
  demo users of `GET /api/demo-users` (name and role); choosing one posts, resets the
  model as a sign-in does, and stays on the same address when the new role may open it,
  else goes to the dashboard. The sign-in page keeps its list of demo users (2.3 item 1);
  this is the same facility after sign-in. The demo, C8 and every journey with more than
  one role use it instead of signing out and in. Go test: a server without `--demo`
  answers 404; with it, an address that is not a demo user is refused and the old
  session stays; a switch gives the new user's permissions and the old cookie stops
  working.
- A deactivated user's sessions stop working at once (the session query joins
  `users.active = 1`). Go test.

### 1.6 Roles and server-side authorisation

Variant chosen: Ledger's permission names (`apps/ledger/server/http.go`), not Tracker's
role ranks: a role is a set of named permissions, and a route names the permission it needs.

```go
var permissions = map[string][]string{ "invoice.issue": {"accountant", "controller"}, ... }
func (u *User) can(permission string) bool
func (c *Ctx) require(permission string) error   // 403 forbidden
```

- A route cannot be registered without a permission. There are four ways to register
  and no other reaches the mux: `s.read(permission, handler)` for a GET,
  `s.write(permission, handler)` for a change (1.8), `s.query(permission, handler)` for a
  POST that only reads, and `s.upload(permission, maxBytes, handler)` for a file (1.8).
- `s.query` is for a question that needs a body: a preview, a check, a match count (a
  rule's hits before it is saved, the price of a plan change, the rooms free for a
  draft). It takes a JSON body under the same limits as a write (1.7) and checks the
  permission; it takes no Idempotency-Key, opens no write transaction, writes no audit
  row and stores nothing. Registered as a write, every press on "Check" would store an
  answer, write an audit row and move `/api/changes` (1.17), and other pages would
  refresh for nothing. A handler that changes anything is a write, whatever it is called.
- Rules about one record (own records, own department, own tenant) are checked inside the
  handler with a helper that returns 404 for a record the user may not know exists and 403
  for one they may see but not change.
- `GET /api/session` returns `permissions: ["invoice.issue", ...]`. The client uses it only
  to hide or disable controls (a disabled control says which permission it needs). The
  server decides.
- Go test `TestEveryWriteNeedsItsPermission` walks the route table (1.7) and proves, for
  every write, query and upload route, that the role without the permission gets 403 and
  nothing is written.
- Go test `TestQueryRoutesWriteNothing` walks the same table and, for every query route,
  compares the row count of every table and the last audit id before and after a valid
  call: they are equal.

### 1.7 Routes, health, limits

- API under `/api/`. Routes are registered from one table in `routes.go`
  (`{kind, method, pattern, permission, handler}`, where `kind` is `read`, `write`,
  `query` or `upload`: the wrapper of 1.6 that registers it), so tests can walk it. Reference for the
  shape: the list in `apps/ledger/server/http.go` lines 154-205.
- `GET /api/health` needs no session, runs `SELECT 1`, and answers
  `{"status":"ok","app":"<app>","schema":<last migration>}`.
- An unknown `/api/...` path is a JSON 404 Problem, not the HTML page.
- Request bodies: at most 1 MiB (`http.MaxBytesReader`); an upload route sets its own
  larger cap, the `maxBytes` of `s.upload` (1.8). JSON is decoded with `DisallowUnknownFields` (Tracker), so a field the
  client sends and the server does not know is a 400 in tests, not silence.
- `http.Server` has `ReadHeaderTimeout` 5 s and `IdleTimeout` 60 s; Ctrl+C drains for 5 s.

### 1.8 Idempotency-Key

Variant chosen: Ledger's wrapper (`apps/ledger/server/http.go` lines 289-395) with
Tracker's per-user key.

- Every POST, PUT, PATCH and DELETE needs `Content-Type: application/json` and an
  `Idempotency-Key` header of 1 to 120 characters. Missing: 400
  `idempotencyKeyRequired`. Three kinds of request are outside this rule, and only
  these: sign-in and the demo switch (1.5) take no key; a query route (`s.query`, 1.6)
  takes no key because it writes nothing; an upload route takes the key but not JSON
  (below).
- Table `idempotency(user_id, key, method, path, body_hash, status, body, at,
  PRIMARY KEY(user_id, key))`.
- The wrapper opens the transaction, looks the key up, runs the handler, writes the audit
  rows and the stored answer, and commits: all in one transaction.
- Same key, same method, path and body: the stored status and body are returned with the
  header `Idempotent-Replay: true`, and nothing is written. Same key, different request:
  422 `idempotencyKeyReused`. A failed request stores nothing, so the user can correct and
  send again with the same key.
- Rows older than 24 hours are deleted at startup and by the ticker.
- Client: a key is `<app>-<page seed>-<counter>`; the seed is `crypto.randomUUID()` passed
  as a flag (all five apps do this). One attempt, one key: a retry after a network
  failure reuses the key, changed content takes a new key (Tracker's comment draft does
  exactly this, `apps/tracker/src/Main.elm` line 577).
- Uploads: `s.upload(permission, maxBytes, handler)` is the one way to take a file. It
  accepts `multipart/form-data` only (anything else is 415), caps the body at its own
  `maxBytes` (over it: 413), and otherwise behaves as `s.write`: permission, key, one
  transaction, audit row, stored answer. The body hash of an upload is the SHA-256 of
  what was sent without the boundary: every part in order, as its field name, its file
  name and its bytes. (The raw bytes will not do: the browser writes a new boundary on
  every attempt, so a retry with the same key would be taken for another request.) So
  the same file sent again with the same key replays, and another file with the same key
  is 422 `idempotencyKeyReused`. The handler checks what the file is by its first bytes,
  never by its name or the content type the client claims. Client: `Klar.UploadQueue`
  (`website/RECIPES.md` recipe 9); one file, one key.
- Go tests per app: replay returns the same body and writes one row; reuse with another
  body is 422; a missing key is 400; a failed validation stores nothing; a query route
  answers without a key (and `TestQueryRoutesWriteNothing`, 1.6); and where the app has
  an upload: the same file twice with one key stores it once, another file with that key
  is 422, a body over the cap is 413.

### 1.9 Audit log

- Table `audit_log(id, at, user_id, user_name, action, entity, entity_id, summary, detail,
  idempotency_key)`, indexes on `(at, id)`, `(entity, entity_id)` and `user_id`.
- Written by `c.audit(action, entity, id, summary, detail)` in the same transaction as the
  change (Ledger's `writeAudit`). If a write handler commits without calling it, the
  wrapper writes a generic row (Tracker's `transact`), so no change is unaudited. Sign-in,
  failed sign-in, sign-out, CSV export and the ticker's events are audited too (the
  ticker's actor is a seeded user named "System").
- `action` is `<entity>.<verb>` (`invoice.issue`, `auth.login`). The client translates
  action codes through Copy; `summary` is a short English sentence used when the client
  has no text for the code. `detail` is JSON: `{"changes":[{"field","from","to"}]}` for
  an edit, so the detail page can show what changed.
- Read side: `GET /api/audit` (paged, filter by entity, user, action, date range, text;
  needs its own permission) and a trail of one record inside the record's own answer
  (Ledger's `trailOf`, at most 100 rows).

### 1.10 Optimistic concurrency

- Every editable table has `version INTEGER NOT NULL DEFAULT 1`. The JSON name is
  `version`. (Ledger and Harbor say `revision` today; see section 7.)
- A change to an existing record carries the `version` the client read. The update is
  `UPDATE ... SET ..., version = version + 1 WHERE id = ? AND version = ?`; zero rows
  changed means 409 with code `conflict` and `current`: the record as it is now
  (reference `apps/ledger/server/accounts.go` line 210).
- A change refused because of the record's state (not a draft any more, already paid) is
  also 409, with its own code (`notDraft`) and no `current`.
- Client: a `conflict` goes to the form as
  `Err (Submission.Failed (Remote.problem Remote.conflict))` and the page shows
  `Klar.ConflictResolver` with `current` beside the user's draft
  (`ai/modules/Klar.Form.Submission.md`, table "Which server outcome goes where";
  `website/RECIPES.md` recipe 2). The draft is never thrown away.
- Go test per editable entity: two saves from the same version; the second is 409 with
  `current`. Browser case C6 (4.3).

### 1.11 Error JSON and the Elm Api module

Every error answer has this body and no other (Ledger's `Problem`):

```json
{ "code": "validation", "message": "Some fields need attention.",
  "fields": { "email": "Another customer already uses this address." },
  "current": { } }
```

`fields` is always present (empty object when there are none). Field names are the JSON
names of the request body; a field in a row is `lines.0.debit` (0-based position in the
array that was sent). `current` only with `conflict`.

| Status | `code` | When |
|---|---|---|
| 400 | `badRequest`, `idempotencyKeyRequired` | unreadable JSON, unknown field, missing key |
| 401 | `unauthenticated`, `badCredentials` | no or ended session; wrong email or password |
| 403 | `forbidden` | the role lacks the permission |
| 404 | `notFound` | no such record or route |
| 409 | `conflict`, or a state code such as `notDraft` | 1.10 |
| 413 | `payloadTooLarge` | body over the cap |
| 415 | `unsupportedMedia` | a write or query that is not JSON; an upload that is not multipart |
| 422 | `validation`, `idempotencyKeyReused` | field messages in `fields` |
| 429 | `tooManyAttempts` | sign-in throttle |
| 500 | `internal` | logged on the server; the body never carries the Go error text |

Codes are camelCase. All field problems of a request are reported at once, not the first.

Moments in JSON, in answers and in request bodies: Unix milliseconds as a number, in a
field named `at` or ending in `At` (`createdAt`, `snoozedUntilAt`). A calendar date is a
`YYYY-MM-DD` string in a field that does not end in `At` (`dueOn`, `from`); a time of day
without a date is minutes from midnight. One helper on each side and no other: the server
writes a stored RFC 3339 text (1.2) through one function, and `Api.elm` has
`moment : Decoder Time.Posix` (`Decode.map Time.millisToPosix Decode.int`) and its
encoder. Go test `TestMomentsAreMillis` reads one answer per area and fails on a field
ending in `At` that is not a number. Exceptions, each stated in the app's plan: Harbor
keeps RFC 3339 text (its commands and stored record data carry it; read in one place with
`Date.posixFromIso`); Northstar keeps the Google-shaped legacy API as it is and sends
`startMs`/`endMs` plus `zone` on its new routes. Helpdesk and People send text today and
change in their S4 and S3a (one decoder each).

Elm side: `src/Api.elm` is the one place that sends requests. Reference
`apps/ledger/src/Api.elm`, which already has the three pieces:

- `type alias Failure = { status : Int, code : String, message : String, fields : Dict String String }`;
  status `0` is no network, `-1` a timeout, `200` with code `decode` a body the decoder
  refused.
- `toProblem : Failure -> Remote.Problem` maps 0, -1, 401, 403, 404, 409, 422, 429 and
  5xx to `Remote.network`, `timeout`, `unauthorized`, `forbidden`, `notFound`, `conflict`,
  `validation`, `tooManyRequests`, `server` (all listed in `ai/modules/Klar.Remote.md`),
  adds `Remote.withCode failure.code`, and `Remote.withDetail failure.message` when the
  server sent a message.
- New, the same in every app: `toSubmission : Failure -> Submission.Error`. 422 with
  fields gives `Rejected` with one `{ field, message }` per entry; 422 without fields
  gives `Rejected [ { field = "", message = failure.message } ]`; anything else gives
  `Failed (toProblem failure)`. The form's field keys are the server's JSON names; use
  `Spec.serverKey` where they differ (`ai/modules/Klar.Form.Spec.md`).

Rules around it:

- A 401 on any request while signed in ends the session in the model: Main shows sign-in,
  remembers the route, and returns to it after sign-in. For a `ServerList`, check
  `Remote.kind problem == Remote.unauthorized` before giving the answer to
  `ServerList.got` (HANDOFF-B, answered in 7d4c6fe).
- A `decode` failure is a bug in the app. It is shown as a failure with its code, so the
  route sweep (browser case C3) catches it.
- Requests send `Accept-Language: nb` or `en` from `Settings.locale` (1.13), and writes
  send the Idempotency-Key. Timeout 20 s.

### 1.12 Lists: one query contract, one SQL builder

Query parameters, the same for every list of every app:

| Parameter | Meaning |
|---|---|
| `page` | 1-based, default 1 |
| `pageSize` | default 25, at most 200 |
| `sort`, `dir` | a key from the list's own sort map; `asc` or `desc` |
| `q` | text search over the columns the list names |
| `from`, `to` | `YYYY-MM-DD` on the list's main date |
| any other | a filter the list declares; several values comma-separated (`status=open,pending`) |

Answer: `{ "items": [...], "total": n, "page": p, "pageSize": s }`; `total` counts the
matching rows before paging.

A list that scrolls instead of paging (`ServerList.initScrolling`: Pulse's logs, Harbor's
stock ledger) asks for blocks, and has one mapping too: `offset` (0-based, default 0) and
`limit` (default 100, at most 200) take the place of `page` and `pageSize`; `sort`,
`dir`, `q`, the dates and the filters are the same. Answer: `{ "items": [...],
"total": n, "offset": o, "limit": l }`, the same shape with the block named instead of
the page. `total` is `null` when the server cannot count the match cheaply; the list then
takes the end from the first block shorter than its `limit`. An app may add fields of its
own to the answer (Harbor's `sum`). A list answers one of the two forms, not both.
Go test per scrolling list: two blocks next to each other share no row and
skip none while the ticker writes between them (the order ends with the primary key).

An unknown `sort` key, an unknown filter value or a malformed date is 422 `validation`
with the parameter name in `fields` (not a silent fallback: Fleet's finding 5 is that a
misspelt column id is otherwise invisible).

Server: the builder in `list.go`. Variant chosen: Ledger's `listSpec` + `paged`
(`apps/ledger/server/http.go` lines 403-505) with Tracker's `where.in`
(`apps/tracker/server/http.go` line 391).

```go
type listSpec struct {
    columns, from string            // written by the programmer, never from the request
    sorts map[string]string         // request key -> SQL expression, written by the programmer
    defaultSort, defaultDir string
    where []string; args []any
}
func (l *listSpec) and(cond string, args ...any)
func (l *listSpec) like(q string, columns ...string)       // escapes % _ \ and uses ESCAPE '\'
func (l *listSpec) in(column string, values []string)      // placeholders, one per value
func (c *Ctx) paged(l *listSpec, scan func(*sql.Rows) (any, error)) (*Page, error)
```

Safe against injection because of three rules, each with a Go test: (1) text from the
request reaches SQL only as a `?` argument; (2) `sort` is looked up in the map and the
map's value is used, `dir` is one of two constants, `LIMIT` and `OFFSET` are integers the
server made; (3) the order always ends with the primary key, so paging is stable. The
test sends `sort=id;DROP TABLE users`, `q=%' OR 1=1 --` and `status=a' OR '1'='1` and
expects 422 or zero rows, and the table still there.

Client: `Klar.ServerList` for every server list (`ai/modules/Klar.ServerList.md`), not a
hand-wired `Table` (Fleet, People and Tracker each wrote the same hand-wiring and each
noted that `ServerList` should replace it). One function in `Api.elm`,
`listUrl : String -> ServerList.Request -> String` (reference `apps/ledger/src/Api.elm`
line 141), maps the request to the parameters above; column ids are the server's sort
keys. A scrolling list has its own function beside it,
`scrollUrl : String -> ServerList.Request -> String`, which sends the request's `offset`
and `limit` as they are. Simple filters come from `Rule.valuesOf` (after the merge,
section 5). The list's
query lives in the address through `ServerList.toQueryString` and `fromQueryString`, so a
filtered list can be linked and survives reload; give `fromQueryString` every address, it
asks for nothing for the address its own last step wrote, so no guard is needed. Before sign-in keep `(ServerList.init id views).state`
and call `ServerList.refresh` when the page opens.

### 1.13 Two languages

Client. Variant chosen: Helpdesk's (`apps/helpdesk/src/Copy.elm`): one function per text,
`signIn : Locale -> String`, built on `Locale.pick locale { nb = ..., en = ... }`
(`ai/modules/Klar.Locale.md`). A missing translation cannot compile. Not chosen: a
`Key` union (Ledger); Fleet and People both found that its constructors collide with
`Msg` constructors.

- `src/Copy.elm` holds what several pages share (navigation, actions, statuses, error
  texts by code); `src/Copy/<Area>.elm` holds the rest. No user-visible string literal
  outside these modules.
- Texts with a number or a name are functions: `ticketsWaiting : Locale -> Int -> String`.
- Numbers, money, dates and durations go through `Klar.Format`, `Klar.Money` and
  `Klar.Date` with the settings. Never build such a string by hand.
- Every Klar component gets `X.settings model.settings`, or its built-in text stays
  English (People's finding 5; klar-lint now warns `missing-settings`).
- Norwegian is written with `æ`, `ø`, `å`, in files that are UTF-8 without a byte order
  mark. Norwegian texts are real Bokmål, not word-for-word English.

Server. Every message a person can read is written in both languages where it is made:

```go
func (c *Ctx) say(en, nb string) string       // picks by the request's Accept-Language
v.add("email", c.say("Enter an email address.", "Skriv inn en e-postadresse."))
```

No catalogue file; the two strings sit side by side, so one cannot be forgotten. Codes
(`status`, `role`, `kind`, audit `action`) are never translated on the server; the client
translates them. A Go test sends one failing request per area with `Accept-Language: nb`
and checks the message is not the English one.

### 1.14 Preferences

One JSON object, the one `Settings.encodePreferences` writes:
`{"locale":"nb","mode":"dark","density":"compact"}` (locale `en`/`nb`, mode
`light`/`dark`/`system`, density `compact`/`normal`/`comfortable`). This function arrived
on `autobuild` in 0a19a85 and is not in `autobuild-b` at `ccb5eed`: see section 5 before
using it.

- Stored per user on the server: table `preferences(user_id PRIMARY KEY, json TEXT)`.
  `GET /api/session` returns it as `preferences`; the client applies it with
  `Decode.decodeValue (Settings.preferencesDecoder model.settings) value`.
  `PUT /api/preferences` takes the same object; the server accepts only the nine tokens.
- Also kept in `localStorage` under `<app>.preferences`, so the sign-in page is already in
  the person's language and mode. This is the one reason for a port.
- `public/boot.js` (reference `apps/fleet/public/boot.js`, 10 lines) does only this:
  read `localStorage`, call `Elm.Main.init({ flags: { seed: crypto.randomUUID(),
  language: navigator.language, preferences: <text or null> } })`, and subscribe the three
  ports an app may have: `savePreferences : String -> Cmd msg`,
  `printPage : () -> Cmd msg` (calls `window.print()`) and
  `copyToClipboard : String -> Cmd msg` (calls `navigator.clipboard.writeText`), only for
  `Klar.CopyField`: `CopyField.update Ports.copyToClipboard`. Elm leaves out a port the app does not
  use, so guard each one: `if (app.ports.copyToClipboard) { ... }`, as `apps/console/public/boot.js`
  does. No other port, no other JavaScript.

### 1.15 Routing and Elm module layout

- `Browser.application` with path routes (`/invoices/1042`), parsed with `Url.Parser`,
  wired to `AppShell.onUrlRequest` and `AppShell.onUrlChange` exactly as
  `website/RECIPES.md` recipe 10 shows (on `autobuild` since 55f357f; section 5). The Go
  server answers `index.html` for every path that is neither `/api/...` nor a file.
  Fleet, People and Tracker do this already; Ledger and Helpdesk use `#/` and change
  (section 7). Harbor and Calendar keep their fragment routes.
- `src/Route.elm`: `type Route`, `parse : Url -> Route`, `href : Route -> String`, and
  `title : Locale -> Route -> String`. `parse (href r) == r` for every route (elm-test).
- An unknown address shows a Not found page inside the shell. An address the role may not
  open shows a No access page that names the permission. Neither is a blank page.
- The document title is `<page> - <App>` and changes with the route.
- After sign-in the person lands on the address they asked for.

No Elm module over 800 lines (2.7). The layout that keeps it so:

| Module | Holds |
|---|---|
| `Main.elm` | flags, session, shell, route dispatch, command palette, toasts, the ports. Under 600 lines |
| `Route.elm` | above |
| `Api.elm` | transport, `Failure`, `toProblem`, `toSubmission`, `listUrl`; no domain types |
| `Api/<Area>.elm` | the area's types, decoders, encoders and requests |
| `Page/<Screen>.elm` | one screen: `Model`, `Msg`, `init`, `update`, `view`, `subscriptions` |
| `Copy.elm`, `Copy/<Area>.elm` | 1.13 |
| `Ui.elm` | view helpers several pages share: status badges, money cells, the page frame |
| `Context.elm` | the record every page gets, below |

```elm
type alias Context =
    { settings : Settings, user : Api.User, can : String -> Bool, keySeed : String }

init   : Context -> params -> ( Model, Cmd Msg )
update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
view   : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
```

`Out` is a small union every app has: `Notify`, `Go Route`, `SessionEnded`. Main turns it
into a toast, a navigation or the sign-in page. A page's overlays are handed to
`AppShell.overlays` by Main (klar-lint checks that overlays reach the shell). The `h1`
comes from `header` and is outside `RemoteView.view` (lint rule).

No `Debug.*` (the build is `--optimize`), no `Klar.Internal.*`, no `style` or `class` on
a Klar component, no application CSS except `print.css`.

### 1.16 Security headers and static files

Set on every answer, in `ServeHTTP` (reference `apps/tracker/server/http.go` lines
156-161, plus three more):

```
X-Content-Type-Options: nosniff
Referrer-Policy: same-origin
X-Frame-Options: DENY
Cross-Origin-Opener-Policy: same-origin
Permissions-Policy: camera=(), microphone=(), geolocation=()
Content-Security-Policy: default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline';
  img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'
```

`style-src 'unsafe-inline'` is needed because `Klar.stylesheetFor` draws a `style`
element. `script-src 'self'` is why `boot.js` is a file and `index.html` has no inline
script. API answers add `Cache-Control: no-store`; static files `no-cache`. A write whose
`Origin` header is present and does not match the `Host` is refused (403). Go test: the
headers are on `/`, on an API answer and on an error answer.

Static files are embedded, so `go build -o <app>.exe ./server` gives one file that runs
anywhere with a database beside it (this is the "deploy" paragraph of the README, TB7):

```go
// apps/<app>/public/embed.go
package public
import "embed"
//go:embed *.html *.js *.css
var Files embed.FS
```

`server` imports `klar-<app>/public`. The pattern compiles without `main.js` (the other
files match), so `go vet` and `go test` do not need an Elm build; the `verify` script
builds Elm first, so a built server has it. `--public <dir>` serves from disk instead
(for development: rebuild Elm, reload, no Go rebuild). `scripts/run.mjs` passes
`--public public`. This is one piece of the hardening slice, not a reason to stop
feature work earlier.

### 1.17 Simulated activity

A demo that stands still looks dead. Each app has a ticker that makes the company move.

- Off unless `--simulate` is given. `scripts/run.mjs` (the demo) gives it; Go tests and
  browser tests do not, except the one case that tests it.
- `ticker.go`: one goroutine, `time.NewTicker(interval)`, stopped by the shutdown
  context. Each tick calls `simulateStep(db DB, now time.Time, rng *rand.Rand) error` in
  one transaction, with `now` from the server clock, so under `--clock` (1.2) the events
  carry times that advance from the given moment. A step is one event a real company would have: a ticket arrives, a
  delivery is completed, a payment comes in, a metric sample is written. It calls the same
  functions the handlers call, so every rule holds, and it writes an audit row as the
  seeded "System" user.
- `simulateStep` takes the clock and the random source as arguments, so a Go test runs
  300 steps in a loop with a fixed seed and then checks the app's invariants (Ledger:
  every entry balances; Fleet: no driver on two routes at once). The ticker never deletes
  and never touches a record a person changed in the last 10 minutes.
- Client: `GET /api/changes?since=<audit id>` answers `{ "latest": id, "entities":
  ["ticket", ...] }` and is cheap (one indexed query). Main asks every 10 seconds while
  the tab is visible (`Browser.Events.onVisibilityChange`); a page whose entity is named
  refreshes with `Remote.refresh` / `ServerList.refresh`, which keeps the old rows on
  screen until the new ones arrive (`ai/modules/Klar.Remote.md`; polling pattern in
  `website/RECIPES.md` recipe 7). Focus, scroll position, an open dialog and a draft are
  never lost to a refresh. The header shows a "Live" mark that the person can pause.

### 1.18 CSV export

Two kinds, both required on at least two lists per app:

- What is on screen: `Table.exportCsv "<name>.csv"` (`ai/modules/Klar.Table.md`).
- Everything that matches: `GET /api/<list>/export.csv` with the same parameters as the
  list, without paging. Server rules (`export.go`, `encoding/csv`):
  streamed row by row; `Content-Type: text/csv; charset=utf-8`;
  `Content-Disposition: attachment; filename="<app>-<list>-<date>.csv"`; a UTF-8 byte
  order mark first, so a spreadsheet reads `æøå`; header row in the request's language;
  dates as `YYYY-MM-DD`, money as a plain decimal with a dot and the currency in its own
  column, codes as codes; a cell that starts with `=`, `+`, `-`, `@` or a tab gets a
  leading `'` (formula guard); at most 100 000 rows, and a last line says so when cut.
  It needs the list's read permission and writes an audit row `export.csv`.
- Client: a link with the `download` attribute (the cookie authenticates it).
- Go test: the export of a filtered list has as many rows as the list's `total`; the
  seeded record whose text starts with `=` comes out guarded.

### 1.19 Print

Each app has at least one document a person would print (an invoice, a delivery note, a
report card, an incident report). Klar has no print API (nothing in `ai/modules/Klar.md`),
so the app owns this, with one rule: no selector on a Klar class name, because class names
are not public.

- A route `/print/<document>/<id>` draws only the document: no `AppShell`, light mode
  whatever the person's mode is (`Klar.stylesheetFor (Settings.withMode Theme.Light settings)`),
  built from `Klar.Text`, `Klar.DescriptionList`, `Klar.Table` and plain `Html`.
- The detail page has a Print button that opens this route in a new tab; the print page
  has its own button that calls the `printPage` port.
- `public/print.css` (under 40 lines) holds `@page { size: A4; margin: 15mm }` and rules
  on the app's own wrapper elements only (`.print-hide { display: none }`,
  `.print-row { break-inside: avoid }`).
- Friction (a Klar part that prints badly) goes to FINDINGS.md and the lane's report.

### 1.20 package.json

```json
{ "name": "<app>", "private": true,
  "scripts": {
    "build": "elm make src/Main.elm --optimize --output=public/main.js",
    "start": "npm run build && node scripts/run.mjs",
    "test": "node scripts/run.mjs --test",
    "test:elm": "elm-test --offline",
    "test:browser": "node --test --test-concurrency=1 scripts/browser.test.mjs",
    "verify": "npm run build && npm test && npm run test:elm && npm run test:browser" } }
```

`elm`, `elm-test` and `elm-format` resolve to the repository's `node_modules/.bin` (npm
puts every parent's `.bin` on the path); an app has no `node_modules` and no dependencies.
`--offline` makes elm-test use only the packages already in the Elm cache, so a test run
never waits on the network (3.6).
`apps/apps.json` gets `"browserTests": ["apps/<app>/scripts/browser.test.mjs"]` and
`"format": ["src", "tests"]` for the app (the orchestrator edits `apps.json`, 3.5).
While an app has no browser file or no `tests/`, its `verify` leaves that step out.

---

## 2. The raised bar

### 2.1 Why these numbers

Measured in run B1: one Sonnet lane, about 55 minutes, wrote 5 350 to 6 560 lines per app
(Go 3 432-4 213 with 11-17 test functions, Elm 1 621-2 645): a server with schema, seed,
auth, audit and idempotency, and a shell with sign-in and two to four screens. That was
new code in an empty directory. Later slices read existing code, split modules, fix what
the checks find and write browser cases, so plan on 800 to 1 500 net lines and 2 to 3
finished screens per lane-run. With 16 to 24 planned lane-runs per app that is 13 000 to
36 000 more lines and 30 to 70 screens of capacity. Volume is not the limit. The bar
below therefore sets floors that a careful app passes with room, and spends the rest of
the runs on tests, the second language, keyboard use, speed and finish. No number below
may be reached by padding: generated code, seed data tables and copied blocks do not count.

### 2.2 The numbers

| | Old bar | Raised bar | Today (best of the five new apps) |
|---|---|---|---|
| Routed screens with their own content | 12+ | **24+** (2.3) | 8 declared (Helpdesk), 3-5 built |
| Application code, Elm + Go, with tests, without seed data tables | 8 000+ | **18 000+**: Elm 8 000+, Go 6 000+, Go tests 2 000+ | 6 344 (Helpdesk) |
| Largest table at the full seed | 10 000+ | **50 000+**, 120 000+ rows in all, three tables over 5 000 | 20 000+ journal lines (Ledger) |
| Full seed time, idle machine | - | **15 s or less**; database file 80 MB or less | "a few seconds" (Ledger README) |
| Small seed | - | **600 rows or fewer** in the largest table, under 1 s | Helpdesk 400 tickets |
| Roles | 2+ | **4+**, one read-only and one administrator; **12+ named permissions**; one per-record rule | 3 (Ledger, Tracker) |
| Demo users | - | **6+**, one per role at least, on the sign-in page with `--demo` | 4 (Ledger) |
| Go test functions | "tests for the handlers" | **60+**, every route in the route table hit by a test; statement coverage of `server` **70 %+** | 17 (Tracker) |
| `go test ./server -short`, idle machine | - | **20 s or less** (60 s with other lanes working) | 27-132 s with five lanes working (B1) |
| elm-test cases | - | **15+** on pure logic (2.5) | 0 (Calendar has 267 lines of them) |
| Browser cases | 8+ | **22+**: the 16 common cases of 4.3 and 6+ journeys of the app | 0 (Harbor 4, Calendar 3) |
| Browser files alone, idle machine | - | each file **4 minutes or less**; all files of the app together **6 minutes or less** (4.2) | - |
| Languages | English and Norwegian | the same, plus: server messages in both, case C9 | client only |
| klar-lint | (errors only) | **0 errors and 0 warnings**, or `-- klar-lint: verified <why>` | 0 errors; 7-9 warnings in four apps, 0 in Ledger |
| Largest Elm module / Go file | - | **800 / 600 lines** | 1 451 / 1 004 |
| `main.js`, `--optimize`, not minified | - | **3.5 MB or less** | 1.9-2.6 MB |

Pulse's log table is larger by its own plan (TB13: 1 000 000 rows); its database may be
300 MB. The disk has 13 GB free and both tracks stop under 3 GB, so no other app may go
past 80 MB, and no test leaves a database behind.

### 2.3 What the 24 screens must include

A screen counts when it has its own route, real data from the server, all Remote states
and both languages. A dialog or a tab is not a screen. Required in every app:

1. Sign in (with the demo users)
2. Dashboard: 4+ `Stat` tiles and 3+ charts (`Klar.Chart` line, bar, donut), each tile
   loading and failing on its own with retry (`website/RECIPES.md` recipe 3)
3. Five list screens on `ServerList`, each with search, sort, 2+ filters, paging, an empty
   state with an action, and the query in the address; one with saved views
   (`SavedViews`), one with bulk actions (`BulkBar`), two with the server CSV export
4. Five detail screens: page header with breadcrumbs, the record, related lists, actions
   by permission, the record's audit trail
5. Four full forms (create and edit as routes) on `Klar.Form` with client rules, server
   field errors, the 409 path, `LeaveGuard` on a dirty draft; one of them has repeating
   rows; one is a multi-step flow (recipe 5)
6. Three "signature" screens: the Klar parts named in the app's PLAN line (TB8-TB15) used
   for real work, for example `DataGrid`, `Kanban`, `TimeGrid`, `Tree`,
   `PermissionMatrix`, `RuleBuilder`, `WorkQueue`, `Timeline`, `UploadQueue`
7. Two report screens with a date range, a chart and a table that agree with each other
8. Audit log (by permission)
9. Users and roles administration (by permission): invite or create, change role,
   deactivate; the role and permission table is visible
10. Settings: language, mode, density, profile
11. Search results (the full page behind the command palette)
12. One print document (1.19)
13. Not found, and No access

And across the screens: a command palette on Ctrl+K / Cmd+K with navigation, actions and
record search from the server (`CommandPalette.remote`); a shortcut help on `?`
(`ShortcutHelp`); toasts for results; confirmation before anything that cannot be undone;
`NotificationCenter` fed by the ticker.

### 2.4 Finish: what "people would pay for it" means here, as checks

- No placeholder. The navigation shows only screens that work; no button without an
  effect; no "coming soon"; no lorem ipsum.
- Every list and tile has four states that were each seen in a browser: loading
  (skeleton, not a jump), empty (says why and offers the next step), failed (says what
  and offers retry), loaded. A refresh keeps the old content visible.
- Every write shows that it is working (busy button), cannot be sent twice, and ends in
  a visible result. A failure keeps what the person typed.
- Everything works with the keyboard alone, focus is always visible, a dialog returns
  focus to its opener, and the address bar always describes what is on screen.
- The same thing looks the same everywhere: one status badge per status, one money
  format, one date format, one place for page actions (`PageHeader`).
- At 390 px wide and at 200 % zoom nothing scrolls sideways except a table inside its
  own container.
- Light and dark both read well on every screen.
- The data is believable: a person opening the dashboard sees a company with a history,
  things overdue and things arriving.

### 2.5 elm-test

Only for functions without a view: `Route.parse`/`href` round trip for every route, the
app's arithmetic (VAT and rounding, SLA clock, capacity, grade averages), `Api.listUrl`,
`Api.toSubmission`. `tests/` beside `src/`, `elm-explorations/test` in the app's
`elm.json` test dependencies: copy the `test-dependencies` block of
`apps/calendar/elm.json` by hand (`elm-explorations/test` 2.2.1 direct, `elm/random`
1.0.0 indirect; no `elm install`). 15+ cases. The command is in 3.6.

### 2.6 Speed

Measured by `scripts/perf.mjs` at the full seed on an idle machine (the orchestrator
runs it, in the closing slices) and written into the README with the date:

| What | Budget |
|---|---|
| Server start on an existing database | 2 s |
| Any list, page 1, default sort | 100 ms |
| Any list, last page, and with `q` | 250 ms |
| Dashboard and report endpoints | 300 ms |
| Sign-in page to dashboard drawn, after pressing Sign in | 1.5 s |
| Route change to a list with its rows drawn | 500 ms |
| Typing in a list's search: one request after the pause, not one per key | - |

In Go, at the full seed and skipped with `-short`: `TestListBudgets` allows each list
500 ms (wide, because other lanes may be working) and `TestDefaultListsUseIndexes` is the
`EXPLAIN QUERY PLAN` check of 1.3.

### 2.7 Size limits

No Elm module over 800 lines and no Go file over 600, tests included. A lane that would
pass the limit splits first. Files over the limit today are listed in section 6; each of
those apps starts its next slice with the split, because adding to a 1 400-line `Main.elm`
makes every later slice slower.

### 2.8 Accessibility checks, automated in the browser file

Run by case C3 on every route and by C11:

- exactly one `h1`; the document title names the page
- every button, link and form control has an accessible name
- no `aria-labelledby` or `aria-describedby` that points at a missing id, no duplicate id
  (Harbor's test has the first check, `apps/harbor/scripts/browser.test.mjs` line 129)
- no console error and no failed request other than the ones the case causes
- after a route change focus is in the new page, not on `body`
- C11: one full journey with keys only

The orchestrator's TB5 pass (keyboard, screen reader, zoom) still happens once per app;
these checks keep the result from regressing.

### 2.9 Every item of the old bar still holds

Go `net/http`; SQLite through `modernc.org/sqlite`; schema migrations; a realistic seeded
company; sign-in with roles; audit log; idempotent writes; server-side paging, sorting
and filtering; Go tests for the handlers. Elm on public Klar only (`../AI.md`, `../ai/`),
no `Klar.Internal.*`, no library fix from an app (friction to FINDINGS.md and
HANDOFF-B.md); routing; lists, detail, create and edit forms with server errors; a
dashboard with charts; settings; search and command palette; all Remote states; English
and Norwegian; light and dark; usable by keyboard alone. `SPEC.md` written first,
`README.md` (run, test, demo users; and deploy, TB7), `FINDINGS.md`. A browser test file
on `scripts/lib/browser.mjs` (CDP, no new npm dependency, no `node_modules` in the app),
a free port, its own temp database. Listed in `apps/apps.json`.

---

## 3. Slice protocol for a lane

The orchestrator owns the clock of the week; a lane does not plan by dates. Two things a
plan may say about time are settled in `INDEX.md` and not here or in the plan: when an
app's closing slices start (INDEX 5.4, one table for all ten, which replaces every date
and every "runs left" rule in the plans), and who builds a slice marked `opus` (INDEX
5.5: an Opus lane when the run has fewer than two already; otherwise the slice waits one
run and then goes to a Sonnet lane with the plan's "Done when" list). Which app gets a
lane in a run is INDEX 5.2. A lane takes the slice it is given, or the one 3.2 finds.

### 3.1 Before anything else

A lane is told its app and nothing more. It works only in
`<workspace>\elm-klar-auto-b` (Bash `<workspace>/elm-klar-auto-b`),
with absolute paths, and never touches `<workspace>\elm-klar`.

Never start `python`/`py` without a script: only `python -I <file>.py` (write the script
to a scratch file first) or `python -c "..."`.

### 3.2 Read, in this order (10 minutes at most)

1. This file: sections 1 and 3-5 in full, 2 for the numbers.
2. `<workspace>\elm-klar-auto\.autobuild\apps\<app>.md`: the plan. If the
   orchestrator named a red slice (its `verify` failed, a browser file of the app fails
   alone, or the line is `[~]` with "left"), finish or repair that one and take no new
   one (INDEX 5.2). Otherwise take the first slice marked `[ ]` whose "needs" are all
   `[x]` or `[~]`, in the order of the list, not of the numbers. Take one slice. A date
   or a "start closing when" rule in the plan is not the lane's to apply.
3. `apps/<app>/SPEC.md`, `README.md`, `FINDINGS.md`.
4. `apps/AGENTS.md` and `AI.md` at the repository root.
5. For each Klar module the slice names: `ai/modules/Klar.<Module>.md`. For each recipe it
   names: `website/RECIPES.md`. Icons: `ai/icons.md` if it exists (section 5), before
   guessing a name.
6. The files of the app the slice will change, and the reference files section 1 names
   for what it will add.

Do not read other apps beyond the named reference files, and do not read the library's
`src/`: the app is a measurement of what the docs alone give.

### 3.3 Work

- Server first, with its Go tests; then the client; then the browser cases; then the
  documents. Compile after every module (Elm reports one module at a time).
- Write files with the Write and Edit tools. Never a heredoc or `sed` for Elm (backslash
  lambdas break) and never PowerShell `Set-Content` or `Out-File` (CRLF, byte order mark).
- A slice is finished when section 3.6 passes. Budget: stop adding at minute 55, verify
  and report by minute 75. A slice that cannot finish is cut at a point where everything
  compiles and passes, and the report says what is left.
- **Library shortfalls (owner, 14 Dec: the library is to be improved where its components
  do not reach).** The apps exist to prove and improve Klar. When a component falls short
  (a missing feature, a bug, an awkward API, a doc that misleads), whether the plan foresaw
  it or not: work around it so the slice keeps moving, mark the workaround in the code with
  `-- KLAR GAP: <what>`, write it in `FINDINGS.md` (what, where, workaround) and in the
  report under "Library requests". Never hold a request back because a fallback exists, and
  never bend the screen to fit the component without reporting it. Do not edit `src/`: the
  orchestrator files the request and the library is changed there (BRIEF section 0, step 6).
  When the library change has arrived, the app's next slice replaces the workaround and
  removes the marker.

### 3.4 Keep the documents in step, in the same slice

- `SPEC.md`: the screen list has a state per screen (`built`, `partial: what is missing`,
  `planned`); the role and permission table and the data model match the code. A changed
  decision is changed here, with the date.
- `README.md`: status paragraph, run, test, demo users, seed numbers, API shape, and a
  table "Against the bar" with the numbers of 2.2 as they are now.
- `FINDINGS.md`: new friction; mark old entries `fixed in <hash>` when the library
  answered (HANDOFF-B.md has the answers).
- `.autobuild/apps/<app>.md`: 3.5.

### 3.5 Ticking, and the files a lane does not own

In `<workspace>\elm-klar-auto\.autobuild\apps\<app>.md` a slice line has one
of four marks:

```
- [ ] S7 Invoice editor ...                     open
- [~] S7 B4 lane: done, 3 screens, 9 Go tests, 4 browser cases; left: credit note form
- [x] S7 B4 1a2b3c4: ...                        the orchestrator, after its checks and commit
- [!] S7 B4: blocked: <why, and what would unblock it>
```

The lane changes `[ ]` to `[~]` or `[!]` on its own slice line and edits nothing else in
that file, except to add lines under "Discovered" at the end (a gap it found, as a
proposed slice). Only the orchestrator writes `[x]` and the hash. If the Write is
refused, put the line in the report.

Shared files are the orchestrator's: `apps/apps.json`, `apps/README.md`,
`apps/AGENTS.md`, `apps/testkit/**` (4.1), `HANDOFF-B.md`, `PLAN.md`, `STATUS.md`,
`LOG-B.md`. The lane says in its report what should change there.

### 3.6 Verify: the exact commands

Set once per command (the shell forgets between calls):

```sh
ROOT=<workspace>/elm-klar-auto-b
APP=$ROOT/apps/<app>
GO=$ROOT/apps/kitchen-sink/.tools/go/bin/go.exe
GOFMT=$ROOT/apps/kitchen-sink/.tools/go/bin/gofmt.exe
```

A lane runs these, for its own app only, each with a Bash timeout of 600000 ms and never
two at once:

```sh
(cd $APP && npm run build 2>&1 | tail -60)                         # elm make --optimize
(cd $ROOT && node scripts/klar-lint.mjs apps/<app>/src 2>&1 | tail -60)
(cd $ROOT && node_modules/.bin/elm-format --yes apps/<app>/src/ apps/<app>/tests/ 2>&1 | tail -20)
(cd $APP && $GOFMT -l server)                                      # must print nothing; fix with $GOFMT -w server
(cd $APP && $GO vet ./server 2>&1 | tail -40)
(cd $APP && GOMAXPROCS=3 $GO test ./server -short -count=1 -timeout 300s 2>&1 | tail -80)
(cd $APP && npm run test:elm 2>&1 | tail -30)                      # elm-test --offline; once tests/ exists
(cd $APP && node --test --test-concurrency=1 scripts/browser.test.mjs 2>&1 | tail -120)
(cd $ROOT && node scripts/check-text.mjs 2>&1 | grep "apps/<app>/" | tail -20)   # must print nothing
```

- elm-test for the lane's own app is `npm run test:elm`, which is `elm-test --offline`
  (1.20) through the repository's `node_modules/.bin/elm-test` (0.19.3). Without the
  script yet, the same thing is `(cd $APP && $ROOT/node_modules/.bin/elm-test --offline
  2>&1 | tail -30)`. Never `npx elm-test` and never without `--offline`: both may fetch
  from the network. It needs `tests/` and the test dependencies of 2.5 in the app's
  `elm.json`; those two packages are in the Elm cache already. A run that says a package
  is missing is reported, not answered with `elm install`. elm-test compiles in the app's
  `elm-stuff`, as `npm run build` does: never two of the two in one directory at once,
  and never a second elm-test while one runs. Run it after a change to a tested module
  and before reporting, not after every edit.
- An app with more than one browser file (4.1) runs each the same way, one after the
  other: `node --test --test-concurrency=1 scripts/<file>`.
- While working, run one Go test at a time: `-run 'TestInvoice'`. The whole `-short` run
  at most four times in a slice, the browser file at most three times: five lanes share
  twelve cores, and B1's Go tests took up to 132 seconds under that load.
- The first `go test` after a change to dependencies compiles SQLite and can take 40 s
  with no output. That is not a hang.
- A lane does not run: the full-seed tests (no `-short`), `scripts/perf.mjs`,
  `npm run check`, `npm run check:quick`, `npm test` at the repository root, `elm-test`
  of the library (in `$ROOT` or `website/`), another app's tests, `node scripts/check-text.mjs --fix` (it rewrites files outside the app),
  `go clean -cache`.

The orchestrator, before it commits an app's slice, one app at a time and with no lane of
that app working:

```sh
(cd $ROOT && npm run format)
(cd $ROOT && node scripts/apps/run.mjs check-format && node scripts/apps/run.mjs lint)
(cd $ROOT && npm --prefix apps/<app> run verify 2>&1 | tail -150)   # build, go test (full), elm-test, browser
(cd $ROOT && node scripts/check-text.mjs)
(cd $APP && $GO test ./server -count=1 -cover 2>&1 | tail -5)       # the coverage number for the README
```

and at the end of the run, alone: `node scripts/apps/run.mjs build`,
`node scripts/apps/run.mjs test-browser` (all app browser files, concurrency 2), then
TB1's rule: red browser tests are fixed before new slices start.

### 3.7 The report back to the orchestrator

Plain text, at most 50 lines, these headings in this order:

```
SLICE      <app> S<n> <title>: done | partly (what is left) | blocked (why)
BUILT      screens, endpoints, tables and migrations added, by name
FILES      new and changed files with line counts; the largest Elm module and Go file now
CHECKS     each command of 3.6 that was run and its last line (PASS/FAIL, counts, seconds)
NUMBERS    screens built / Go test functions / browser cases / elm-test cases / lines Go, Elm
DOCS       SPEC, README, FINDINGS, plan line: updated or not
SHARED     what the orchestrator should change in apps.json, testkit, HANDOFF-B.md
LIBRARY    requests for the library: what, why, the workaround used
DEVIATIONS where the slice differs from the plan or from COMMON.md, and why
NEXT       what the next slice of this app should know that is not written anywhere else
```

No claim without a command behind it: "passes" means the command above printed it.
"Not run" is an acceptable entry; "should pass" is not.

### 3.8 A lane never

- edits a file outside `apps/<app>/`, other than its own line in
  `.autobuild/apps/<app>.md`
- edits `src/`, `ai/`, `website/`, `scripts/`, `package.json`, `apps/apps.json`
- runs a git command that changes state: no commit, add, stash, reset, checkout, merge,
  clean, restore
- installs anything: no `npm install`, no `elm install`, no `go get`; no new Go module
  besides `modernc.org/sqlite`, no new Elm package besides the listed ones
- adds a port, JavaScript or CSS beyond 1.14 and 1.19
- fetches anything from the network at run time (fonts, images, scripts): the app works
  offline on loopback
- listens on a fixed port in a test, or stops a process it did not start (stop by the
  PID you started)
- leaves a background process, an unbounded loop, or a command whose output is not piped
  through `tail`
- makes a test pass by weakening it, deletes a failing test, or marks a slice done with a
  check red
- leaves a placeholder screen, a dead button or a `Debug.todo`
- uses real personal data or real credentials; demo data is synthetic and says so

---

## 4. Browser tests

### 4.1 Files

`apps/<app>/scripts/server.mjs` and `apps/<app>/scripts/browser.test.mjs`, both on
`scripts/lib/browser.mjs` and `scripts/lib/go.mjs` (track A's files: import, do not
edit). `browser.test.mjs` holds the common cases and is extended in every slice that adds
a screen: the slice that builds a screen adds its cases. No file passes 600 lines: an app
splits by area (`browser-<area>.test.mjs`), each file listed in `apps.json`, and a plan
may start with several files by area instead of splitting later. Every file added costs a
server start and a browser start, and the budget of 4.2 counts all of them together.

Shared helpers live in `apps/testkit/app.mjs`, written and owned by the orchestrator
(task for run B3, before the lanes start; until then a lane keeps the same functions at
the top of its own `server.mjs` and the orchestrator moves them). Its interface:

```js
// Builds ./server once per test process into a temp directory, starts it, waits for the ready line.
startApp({ name, dir, seedSize = 'small', clock, args = [] }) -> { url, close }
//   spawn: <tmp>/<name>.exe --demo --port 0 --seed-size small --db <tmp>/<name>.sqlite --public <dir>/public
//          --clock <clock>   (1.2; the app's fixed moment from its plan, the same in all its files)
//   ready: /<Name> ready at (http:\/\/\S+)/ on stdout, 90 s limit (a cold Go build is slow)
//   close: stops the child by its PID, removes the temp directory (checked to be under os.tmpdir(), with retries)

byRole(role, name)      -> a JavaScript expression (string) for the element with that ARIA role
                           (explicit or implied by the tag) and accessible name (aria-label,
                           aria-labelledby, its label, or its text)
click(page, role, name)       // waits for it, scrolls to it, real mouse press and release, two frames
fill(page, label, value)      // focuses the control with that label, selects all, Input.insertText
type(page, text)              // into the focused element, keys only (for the keyboard case)
see(page, text) / gone(page, text)       // page.wait on document.body.innerText
frames(page)                  // two requestAnimationFrame, capped at 250 ms
signIn(page, url, { email, password }, landingHeading)
switchDemoUser(page, name)    // the user menu's "Switch demo user" (1.5); waits for the new name in the shell
api(url, cookie, method, path, body)     // fetch from Node, for a second session and for totals
checkPage(page)               // the checks of 2.8; returns a list of problems, empty when clean
problems(page, allow)         // page.errors without the network errors the case caused (allow: regex)
```

`apps/harbor/scripts/server.mjs` is the model for `startApp` (35 lines); it builds per
call, which the kit must not do: build once, start per file.

### 4.2 Rules

- One server and one browser per file: `before` starts `startApp` and
  `browser({ waitMs: 20000 })`, `after` closes both, also when a case fails. Each `test`
  has `{ timeout: 60000 }`.
- The server runs on port 0 with a temp database, the small seed and a fixed `--clock`
  (1.2), so no case depends on the day or the hour it runs. Nothing in a test reads or
  writes `apps/<app>/data/`.
- Cases share the server, so a case changes only records it created itself, with a name
  that carries the case (`"C5 Nordlys AS"`), and never depends on another case having
  run. A case that needs a clean or special server (C16) starts its own.
- Find things the way a person does: by role and name, by label, by visible text. An id
  only where the app gave one on purpose (`#sign-in`). Never a Klar class name and never
  a position in the DOM (`div > div:nth-child(3)`): both change with the library.
- Elm draws on `requestAnimationFrame`. `page.click` and `page.key` already wait two
  frames. After anything else (a network answer, `evaluate`, a timer) wait for the
  condition with `page.wait(expression, description)`. Never a fixed sleep.
- Each case ends with `assert.deepEqual(problems(page, /.../), [])`: no console error, no
  exception, no failed request except the ones the case made on purpose (a 401, a 422).
- Assert what the server holds, not only what the screen shows: after a create, ask the
  API (`api(...)`) and compare the total.
- Screenshots are optional and go to `apps/<app>/screenshots/` (ignored).
- The budget is per app, not per file: each file runs alone in 4 minutes or less, and
  all browser files of one app, run one after the other on an idle machine, take 6
  minutes or less. Ten apps at 6 minutes is an hour at the end of a run; 25 files at 4
  minutes each could not be run at all. An app that passes its 6 minutes makes its cases
  cheaper (one sign-in per file through the cookie, `switchDemoUser` instead of signing
  out and in, `api(...)` to prepare records) before it drops a case. The orchestrator
  runs app browser files with concurrency 1 while lanes work and 2 at the end of a run;
  three calendar files under five working lanes did not finish in 70 minutes in B1.

### 4.3 The cases: 16 common, 6 or more of the app's own

| Case | What it proves |
|---|---|
| C1 Sign in | wrong password: message on the form, email kept, no navigation; right password: the dashboard, with the person's name |
| C2 Deep link and sign out | a detail address opened signed out returns there after sign-in; after sign-out, Back shows no data |
| C3 Route sweep | as the administrator, every navigation entry: heading, data drawn, `checkPage` clean, no error state. Catches a decoder that no longer matches the server |
| C4 List | search, sort, a filter, page 2; the address carries them; reload keeps them; the count on screen equals the API's `total` |
| C5 Create | empty form: summary and field messages; a server-only rule (a duplicate) lands on its field; success: toast, the record is in the list and in the API |
| C6 Conflict | open edit; change the record through `api` as another user; save: the 409 view with both versions; resolve; saved with the merged value |
| C7 One write | two fast presses on Save (and Enter twice) create one record |
| C8 Roles | the read-only user (reached with "Switch demo user", 1.5): no administration entry, write buttons absent or disabled with a reason; a forbidden address shows No access; the API answers 403 to a direct write |
| C9 Norwegian | switch in settings: navigation, a heading, a validation message from the client and one from the server, a date and an amount are Norwegian; still so after reload and after signing in again |
| C10 Dark and compact | switch both; they persist; five main routes clean; the page background is dark |
| C11 Keys only | sign in, open a list, open a record, edit, save, with keys alone; Ctrl+K, type, Enter navigates; `?` opens the shortcut help; Escape closes and focus is back on the opener |
| C12 Empty and failed | a search with no hits shows the empty state and its clear action; offline (`Network.emulateNetworkConditions`): the failure with retry, old rows kept; online: retry works |
| C13 Session ended | clear the cookie; the next action shows sign-in with a message; after sign-in the same page, and a draft that was open is still there |
| C14 Narrow | 390 x 844: no sideways scroll on five main routes; the navigation opens from its button; a form can be filled and saved |
| C15 Export and print | the CSV link answers `text/csv` with `total` + 1 lines; the print route under print media has no navigation and has the document's numbers |
| C16 Live | a server started with `--simulate --simulate-interval 300ms`: a dashboard number changes without reload while focus stays in a search field that has text in it |
| J1-J6+ | the app's main journeys from its SPEC, start to end, each ending in an assertion on server state (Ledger: draft, issue, pay, reconcile, the period's figures change) |

Order of arrival: C1 and C3 with the first slice that has a browser file; C4-C7 with the
first list, form and edit; C8-C10 as soon as roles, the second language and settings
exist; the rest with their features. An app is not ticked with a case missing.

---

## 5. Pitfalls recorded so far: a checklist

From `BRIEF.md`, `LOG-B.md`, the five `FINDINGS.md` and `HANDOFF-B.md`.

Machine and tools
- [ ] Never start `python`/`py` without a script: only `python -I <file>.py` (write the
      script to a scratch file first) or `python -c "..."`. A bare `python` opens a
      console-less REPL that wrote 5 GB of errors into the task output, three times.
- [ ] No unbounded background loop; every noisy command ends in `| tail -N`; stop a
      background task whose output passes 100 MB. A full disk emptied a source file once:
      after any disk error, `git status` (read-only) and tell the orchestrator.
- [ ] Disk: 13 GB free on 14 Dec 00:45; both tracks stop under 3 GB. No binary in the app
      directory, no database outside temp in tests, no screenshots committed.
- [ ] Go is `apps/kitchen-sink/.tools/go/bin/go.exe`, not on the path. A Go build that
      fails on a missing cache file is run again (the other track may have cleaned it).
- [ ] Go tests are slow when five lanes build: small seed, `pbkdf2Rounds = 1000` in
      tests, `-short`, one run at a time, `-run` while iterating.
- [ ] Bash permission prompts stalled lanes in B1. Use Read, Grep, Glob, Edit and Write
      for files; keep to the command forms of 3.6, which are already allowed.
- [ ] A Write can be refused (Helpdesk's FINDINGS.md in B1). Try once more with the full
      Windows path; then put the whole text in the report under `FILE <path>` so the
      orchestrator writes it. Do not fall back to a shell heredoc for Elm.
- [ ] CRLF and byte order marks: Windows tools add them, `check-text` and
      `elm-format --validate` reject them. Write with the Write tool; the orchestrator
      runs `npm run format`.
- [ ] Subagents start in the owner's checkout. Every path is absolute and under
      `elm-klar-auto-b`.
- [ ] Windows keeps temp files locked for a moment after a process ends: remove temp
      directories with retries, and never fail a test on cleanup.
- [ ] Browser tests under load time out for no fault of the app. Before changing a
      test, run it alone.

The branch
- [ ] `autobuild-b` at `ccb5eed` does not have what track A answered in HANDOFF-B.md
      after 22:41: `Settings.encodePreferences` / `preferencesDecoder` (0a19a85),
      `Rule.valuesOf` and the ServerList deferred-start and 401 notes (7d4c6fe),
      `Date.posixFromIso` / `posixToIso` (run 20; `Format.iso8601` is removed), the
      `Table.money` + `Money.minorDecoder` note (f412d8a), RECIPES recipe 10 and the
      PasswordInput Enter note (55f357f), `ai/icons.md` (75f341e), and the klar-lint
      warnings `missing-settings`, `table-without-aria-label`, `tabs-without-aria-label`
      (2312699). They arrive when the orchestrator merges `autobuild` at the start of a
      run. Before using one: `grep -c encodePreferences $ROOT/src/Klar/Settings.elm`
      (0 means not merged yet: tell the orchestrator, do not write a substitute).
- [ ] `lock-b` said run B2 started 22:41 local, yet at 00:45 the tree had no uncommitted
      change and no new commit. The orchestrator should check what B2 left before B3.

Elm and Klar
- [ ] Elm stops at the first module with errors: compile after each module.
- [ ] A `Copy.Key` union collides with `Msg` constructors (Fleet, People): use a function
      per text (1.13).
- [ ] Icon names: look in `ai/icons.md`; a guessed name (`Icon.landmark`,
      `Icon.listChecks`) costs a compile.
- [ ] Every Klar view gets `X.settings model.settings`; every `Table` and `Tabs` gets
      `ariaLabel`.
- [ ] The `h1` is outside `RemoteView.view`; overlays go to `AppShell.overlays`; an
      opener has an id (the klar-lint rules in `apps/AGENTS.md`).
- [ ] `ServerList.init` always returns a first request: before sign-in keep only
      `.state`, call `ServerList.refresh` when the page may ask. No "started" flag.
- [ ] A 401 inside a list answer: check `Remote.kind` before `ServerList.got`.
- [ ] `ServerList.Request` says `limit`, the server says `pageSize`; the mapping is in
      `Api.listUrl` and nowhere else. Column ids are the server's sort keys.
- [ ] The list query in the address goes through `toQueryString` / `fromQueryString` with no hand-made guard (the library ignores its own address).
- [ ] Money from the server is minor units: decode with `Money.minorDecoder` and use
      `Table.money` (right-aligned, sortable, summed, exported), not formatted text.
- [ ] Sign-in: Enter in `PasswordInput` and the form's submit both fire. Use `onEnter` or
      the form's `onSubmit`, one message, and ignore a submit while one is in flight.
- [ ] `Select` keeps its value in the state and its options in the view: set the value
      after the options are known, and check the label in the browser (Tracker 6).
- [ ] A session is not a `Remote`: model it as `Checking | SignedOut | SignedIn` in Main.
- [ ] `Remote.fromResult` on data that is refreshed loses the old rows: use
      `Remote.refresh` and `Remote.settle` (lint rule).
- [ ] `Format.duration` takes milliseconds.
- [ ] No functions in a `Msg` (the library's rule; a lane did it in run 14).

Server
- [ ] `time.Now()` in a handler makes tests depend on the day: `c.now()`.
- [ ] A read cursor left open while the same handler writes on another connection hangs:
      inside a write, everything through the transaction; close rows before the next query.
- [ ] `LIKE` needs the `ESCAPE` clause and the escaped pattern (1.12), or `%` in a search
      matches everything.
- [ ] An unknown sort key must be 422, not a silent default.
- [ ] `go:embed` cannot reach `../public` from `server/`: the embed file lives in
      `public/` (1.16).
- [ ] The seed must not hash a password per seeded person.

---

## 6. The ten apps today

Measured at `ccb5eed` with `wc -l` (blank lines included). "Go" is all of `server/*.go`
with tests; "tests" is `func Test` count. "Routes" is what the client's router knows.
Port is the default of `--port`.

| App | Port | Go lines (of which tests) | Go tests | Elm lines | Routes in the client | Browser cases | Slice reached | Files over the limit (Elm 800, Go 600) |
|---|---|---|---|---|---|---|---|---|
| ledger (TB8) | 8801 | 4 116 (705) | 12 | 1 621 | 11 declared; built: sign-in, accounts, journal, settings | 0 | S2 | `Main.elm` 939; `invoices.go` 714, `server_test.go` 705 |
| helpdesk (TB9) | 8802 | 3 699 (655) | 13 | 2 645 | 8 (sign-in, dashboard, tickets, ticket, new ticket, customers, settings, not found) | 0 | S2 | `Main.elm` 1 451; `tickets.go` 909, `admin.go` 896, `server_test.go` 655 |
| fleet (TB10) | 8803 | 3 432 (471) | 11 | 1 721 | 5 (dashboard, orders, vehicles, settings, not found) | 0 | S2 | `Main.elm` 999; `routes.go` 625 |
| people (TB11) | 8804 | 3 894 (712) | 14 | 1 968 | 5 (dashboard, directory, employee, settings, not found) | 0 | S2 | `Main.elm` 1 146; `server_test.go` 712 |
| tracker (TB12) | 8805 | 4 213 (621) | 17 | 2 063 | 3 (backlog, issue, settings) | 0 | S2 | `Main.elm` 1 247; `issues.go` 1 004, `projects.go` 842, `server_test.go` 621 |
| pulse (TB13) | 8806 | - | - | - | - | - | not started (no directory) | - |
| campus (TB14) | 8807 | - | - | - | - | - | not started (no directory) | - |
| console (TB15) | 8808 | - | - | - | - | - | not started (no directory) | - |
| calendar / Northstar (TB16, TB2) | 8080 | 4 530 (1 021) | 21 | 7 751 + 267 of elm-test | one page with views (calendar, workplace, connections); `Grid.elm` 777 to be replaced by `Klar.TimeGrid` | 3 files, one long test each, in `scripts/` | exists; below the bar on roles, audit, browser cases, module size | `Main.elm` 3 401, `Workplace.elm` 926; `workplace.go` 775, `http.go` 688, `google.go` 678 |
| harbor (TB16) | 8084 (`--addr`) | 4 951 (784) | 21 | 2 167 | fragment routes over generic record screens | 4 | exists; `SPEC.md` 1 135 lines, `COVERAGE.md` lists what is partial | `Main.elm` 1 703; `commands.go` 951, `http.go` 855, `server_test.go` 784, `execution.go` 684 |

Theme per app. Each app starts in its own theme, so ten demos side by side do not look
like one product. The names are the values of `Klar.Theme` (`ai/modules/Klar.Theme.md`);
all ten are used, each once. An app whose settings page lets the person pick a theme
uses its row as the default.

| App | Theme | |
|---|---|---|
| ledger | `Theme.slate` | |
| helpdesk | `Theme.plum` | |
| fleet | `Theme.teal` | |
| people | `Theme.violet` | |
| tracker | `Theme.indigo` | already set in the committed client |
| pulse | `Theme.graphite` | |
| campus | `Theme.sand` | |
| console | `Theme.klar` | the library's default blue; a tenant's own theme replaces it for its members |
| calendar / Northstar | `Theme.contrast` | its event colours carry the page; the theme doc names contrast for a wall display, which suits the room display |
| harbor | `Theme.ocean` | |

Not among the ten, but in `apps/`: `kitchen-sink` (the broad API exercise; holds the Go
toolchain in `.tools/`) and `realworld` (3 869 lines; its browser test uses Playwright,
which new apps must not: no `node_modules` per app).

All five new apps have: `SPEC.md` (69-96 lines), `README.md`, `FINDINGS.md`, migrations,
a deterministic seed over 10 000 rows, roles, an audit table, an Idempotency-Key store,
server paging, and `verify` = build + Go tests in `apps.json`. None has: a browser test,
elm-test, Norwegian on the server, a ticker, server CSV export, a print route, embedded
files, a command palette, a dashboard with charts in the client (Helpdesk, Fleet and
People have stat tiles).

---

## 7. What each existing app changes to follow section 1

Do these inside the slice that touches the code anyway, the split first. Each is small;
none is a reason to rewrite an app.

| | ledger | helpdesk | fleet | people | tracker |
|---|---|---|---|---|---|
| Split `Main.elm` into `Page/*`, `Api/*`, `Context` (1.15) | yes | yes | yes | yes | yes |
| Path routes | change from `#/` (`Route.elm` is 89 lines) | change from `#/` | has | has | has |
| Copy as functions (1.13) | change from the `Key` union | has | change from `Key` | change from `Key` | has |
| `ServerList` for lists | has | has | change from hand-wired `Table` | change | change |
| Preferences (1.14) | from `localStorage` only (`language`, `mode`) to server + `locale`/`mode`/`density` | from user fields `language`, `theme` | from `localStorage` only | rename `theme` to `mode` | rename `theme` to `mode`; allow `normal` density |
| `seedDemo(store, today, size)` + `--seed-size` | has `scale` divisor: make it a size struct | has config; add flag | add size and `today` (fixed `anchor` now) | has `n`; add `today`, flag | has config; fixed anchor date 2026-12-07: make it relative to `today` |
| Password format + test rounds | 100 000, salt and hash columns: one column; set 1 000 in tests | check | 60 000: set 1 000 in tests | has the format | has; 20 000: raise the default |
| Session token stored hashed, `SameSite=Strict` | plain token; has Strict; drop the bearer header | Lax | Lax | Lax | has the hash; Lax |
| Permission names + `require` (1.6) | has | check | check | has `permissions.go` | change from role ranks |
| Idempotency per user, body hash | key alone is the primary key: add the user | same as Ledger | check | check | has |
| Audit table shape (1.9) | `audit_log`: add `summary`, `idempotency_key` | table `audit`: rename by migration | has `audit_log` | `audit`: rename | `audit`: rename; has the key |
| `version` in JSON (1.10) | says `revision` | check | check | check | has |
| Error codes camelCase (1.11) | has | check | check | check | snake_case: change |
| Lists: 422 on unknown sort; `pageSize` | falls back silently | uses `size`: rename | check | check | accepts `limit`/`offset` too: keep one |
| API prefix `/api/`, `GET /api/health` | add health | add health | add health | add health | has `/api/v1/health`; may keep `/api/v1` (say so in the README) |
| Security headers (1.16) | two of six | one | one | two | four |
| `c.now()` clock | has `today` | check | has `now` | has a clock | add |
| `--clock`, demo only (1.2) | add | add | add | add | add |
| Moments in JSON as milliseconds in `...At` (1.11) | check | text: change (S4) | check | text: change (S3a) | check |
| `POST /api/demo-session` and "Switch demo user" (1.5) | add | add | add | add | add |

"check" means the planner or the lane reads the file and writes down what it finds; the
pass that produced this file did not open that part.

Harbor keeps its command protocol, `revision` and fragment routes (its SPEC describes
them); it takes from section 1: the size limits, the test kit, the 16 common cases, the
two-language server messages, preferences, health, the header set, the seed size flag,
`--clock`, the demo switch (under its own prefix, `/api/v1/demo-session`) and the
scrolling-list mapping of 1.12; it keeps RFC 3339 text for moments (1.11).
Calendar keeps its mount prefix and its three browser files (moved under
`apps/calendar/scripts/` when TB1 is green) and takes the same list, after TB2; its
`--clock` also accepts a plain date (1.2).
