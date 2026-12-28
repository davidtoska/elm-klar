# Building Northstar as a Klar client

This is a consumer experiment, extended from the existing calendar application.
The new workplace was built from `AI.md` and generated public references in
`ai/modules/`. Klar implementation source was not read or edited. Existing
calendar application code was read and reused. Compiler and repository checks
necessarily compile the library; that is distinct from inspecting its source.

## Scope and data

- Elm client, ordinary HTTP, Go server, SQLite. No Node application server.
- Six sign-in personas, 5,006 directory employees, 30,000 seeded work items,
  twelve projects and eight departments. Synthetic employees cannot sign in.
- Eight department calendars with 2,400 dated meetings, plus the inherited personal
  calendars, recurrence and sharing examples. Some meetings invite the employee personas.
- Assignment, reassignment, checklists, comments, two sequential independent
  approval steps, rejection with a reason and reopening.
- Organization roles, independent calendar ACLs, a searchable employee directory,
  project aggregates and transactional audit history.
- A task can create a deadline event and invite its assignee through the existing
  calendar and RSVP protocol. This is an explicit, one-time scheduling operation.

## What worked from the public documentation

The first optimized build succeeded without inspecting component source after
fixing ordinary Elm syntax in the application. The generated signatures were
sufficient for AppShell composition, Tabs, server Table, Select with server search,
DatePicker, RemoteView, Form.Layout, Form.Submission and ApprovalFlow.

`Remote.refresh` and `Remote.settle` keep the old SQL page while a new request is
running or fails. Request counters discard older query replies. A separate
session generation in Main discards workplace messages from a previous login.
Submission tickets handle writes; domain versions handle competing editors.
Mutation controls stay unavailable until the refreshed version has arrived.
Checklist changes send the desired boolean value rather than blindly toggling it.

The browser exercise caught a focus mistake in the application: native disabled
controls lose focus while a request runs. The public Checkbox reference explicitly
documents `readOnly` with `onCheck`, and the Button reference documents
`ariaDisabled`. Using those APIs preserves the focus target. The checkbox handler
also ignores the unchanged value emitted by a read-only checkbox. This was a
consumer wiring correction, not a library defect.

`Table.server`, `Table.query` and the generated reference's server checklist make
the transport boundary understandable. Sorting and pagination are SQL operations,
not sorting one downloaded page and pretending it represents the full dataset.
The application uses a fixed page size of 25 and safe, whitelisted SQL sort names.
Search treats SQL wildcard characters as literal text and binds query parameters.

ApprovalFlow is useful as a projection of stored server decisions. It does not
claim to authorize the action: the Go server checks the actor's current role,
the active step, the assignee and prior decisions in the write transaction.

## Friction and suggested library work

| Observation | Application response | Suggested library/documentation work |
| --- | --- | --- |
| The existing calendar has its own `Grid.elm`; the public Calendar reference describes a date-selection calendar, rather than a day/week employee scheduling surface. | **Fixed by `Klar.TimeGrid` (N1, 15 Dec 2026):** day, work week, week and month are `TimeGrid`; `Grid.elm` and `Occurrence.layoutDay` are deleted. | Done. The gaps of N1 are the rows below. |
| `TimeGrid.month` has no way to learn which day was clicked or to create an all-day event on a day of the month (nothing is created with the pointer in a month). The old grid's day headers and month day numbers opened that day. | The mini month beside the grid is the day chooser; the editor's "All day" creates on any date. Clicking a day header no longer opens the day. | Request: `TimeGrid.onDayOpen : (Date -> msg)` on the day headers and month days, or a `Change` with no event for a day picked in a month (Enter on a focused day). Fixed: `TimeGrid.onOpenDay` arrived and is used (N8a, 16 Dec 2026). |
| `Time.customZone` applies an era from the minute *after* its `start`; the docs of `Klar.Settings.withZone` and `TimeGrid` say "build the zone with `Time.customZone`" but not that, so a server that gives the first minute of the new offset is a minute off at each change. | `Zone.decoder` passes `start - 1`; `ZoneTest` pins it. | Doc: one line in `Settings.withZone` (and TimeGrid's zone paragraph) on the meaning of `start`, or a `Settings.zoneFromEras` helper. |
| The grid's event buttons have ids `<grid id>-event-<key>` with the key percent-encoded, and the time in the label reads "13:00 to 14:00"; neither is in the docs, so a browser test finds events by the start of their `aria-label`. | `scripts/browser.test.mjs` J2, J3, J8 match on the label. | Doc: say the label shape (title, day, times, "read only") so tests can rely on it. |
| Busy time of free/busy calendars is drawn as locked events titled "Busy"; `TimeGrid.background` exists now but is not used yet (the busy blocks still come as events of the legacy API). | Unchanged in N1. | None: N14 uses `background` for busy bands. |
| ApprovalFlow takes concrete approvers, but this company authorizes a role pool: any independent manager, then any independent administrator. | Adapt each role seat to the eligible viewer until a real decision identifies its actor. The server remains authoritative. | Document role-pool adaptation, or consider named approval groups without invented person identities. This is a modeling limitation of this composition, not a verified implementation defect. |
| Role checks and calendar ACLs are separate. A manager can assign work and still be unable to write to another person's calendar. | SQL supplies only writable calendar options; Go checks ACLs again before inserting an event. | Add a consumer example showing organization permissions composed with resource permissions. Do not embed business authorization in Klar. |
| A deadline, a calendar event, an invitation and an approval are different domain objects. No component synchronizes them. | Keep the relation in SQL and create task link, event and audit entry in one transaction. | Add a calendar-plus-workflow recipe; keep synchronization policy at the application boundary. |
| A large directory cannot be one static Select.options list. | Server-search Select returns at most 25 employees and drops old search replies. | Include a complete Go/SQL remote-picker recipe, especially selected-label retention and retry behavior. |
| A reusable save lifecycle still needs application-specific correlation, versions and retry policy. | Use Form.Submission plus HTTP request and task versions, and preserve the user's draft on failure. | A concise recipe connecting Submission tickets, HTTP 409 and a reload/reapply interaction would reduce client wiring. |

These are proposals from consuming the documented API. They are not claims
about how Klar is implemented. No library change was made to accommodate the app.

## Scale architecture and measured limits

Workplace endpoints read a single authenticated session and bounded SQL pages.
They deliberately bypass the inherited calendar server's whole-calendar state
loader. The directory is separate from login accounts, so adding 5,000 employees
does not create 5,000 password hashes or expose 5,000 dummy sign-in buttons.

SQLite indexes cover due order and status/assignee/project plus due order. The
server tests check the assignee query plan uses `work_task_assignee`. Snapshot
statistics and project summaries are real SQL aggregates over the full corpus.
One local test run measured approximately 150 ms for a 30,000-task snapshot,
including the page and aggregates. This is a single functional measurement on a
development machine, not a concurrency benchmark or a capacity guarantee.

SQLite currently serializes requests through one connection and immediate
transactions. Search uses escaped LIKE, not full-text search. Pagination uses
OFFSET; deep pages and substring searches are future profiling targets. JSON
stores task detail while indexed scalar columns drive queries. Audit responses
are bounded to the most recent fifty entries. These choices demonstrate tens of
thousands of rows; they do not establish million-row or multi-region readiness.
The current task page includes the full detail of its 25 records. High-activity
tasks would need a separate detail endpoint and paginated comments before their
individual histories grow very large.

The inherited calendar API still loads its calendar aggregate (since N6c from a per-process copy
kept while `metadata.state_version` is unchanged, and written back as a row diff), expands recurrence
in Elm, and has no resource/room capacity planning. Scaling the task register does
not prove the calendar will handle thousands of simultaneously displayed calendars.
That is a separate follow-up experiment rather than a hidden success claim.

## Product boundaries

This is a runnable dummy company application, not production enterprise software.
It is a single-company workspace: staff and auditors can read its work register;
departments are organization metadata, not tenant or confidentiality boundaries.
No SSO, MFA, outgoing email, background reminders, attachments, holiday calendars,
or shift optimization is implemented. Google one-way synchronization and calendar-sharing notifications are now implemented; see [GOOGLE-CALENDAR.md](GOOGLE-CALENDAR.md) for their verification and remaining live-account checks.

The six seeded personas use four permission classes: administrator, manager,
employee and auditor. Role changes are persisted and checked on every action;
an administrator cannot remove their own access. Directory-only staff can receive
assigned work, but have no login accounts. Registration cannot claim their reserved
demo addresses. Provisioning real accounts for them is outside this experiment.

Scheduling creates an all-day deadline event, with the calendar's ordinary guest
RSVP. It does not reserve working hours, enforce free/busy capacity or continuously
synchronize later task/event edits.
Reassigning a scheduled task does update its linked invitation in the same SQL
transaction; the manager also needs write permission to that calendar.
Approval actors cannot approve their own work, and a single actor cannot satisfy
both steps. A manager-owned item may therefore
need the second manager persona for the first approval.

Task creation has no network idempotency key. A manual retry after a lost success
response could duplicate a newly created task; versioned task actions and the
schedule-once guard prevent the corresponding duplicate mutations. Account
provisioning remains the inherited registration flow; role editing is not an
external employee invitation service.

## Verification

The complete `npm run check` passed: 11,473 library tests, 165 website tests,
11 calendar Elm tests, compiler checks, Go/SQLite and HTTP integration tests,
all three repository browser scenarios, public-import checks and Kitchen Sink's
own verification. The workplace browser scenario runs at 1024px and checks the
six-person login surface, large-data search, assignment, scheduling, checklists,
independent approvals and valid ARIA references. It is not a load test or a
transport-outage browser test. The final remote-picker retry wiring was also
compiled with optimization and format-validated.

`npm run test:calendar-server` includes real Go HTTP/SQLite tests. Workplace tests
cover dataset counts, bounded pages, composed filters, literal wildcard searches,
employee lookup, query plans, reopen without reseeding, role changes, read-only
auditors, invalid transitions, checklist requirements, independent approvals,
rejection, optimistic conflicts, concurrent writes, calendar ACLs and guest RSVP.

`npm run test:workplace` builds Elm and runs the real-browser workplace scenario.
The root `test:browser` also includes this scenario. The calendar's existing Elm,
HTTP and browser suites remain part of the repository check sequence. See the
README for commands and the final validation results reported with this change.


## Calendar-sharing and Google integration follow-up

This iteration used public Klar documentation and application code only. The new
`Connections.elm` consumer uses `Remote.refresh/settle` for retained inbox/status data,
`RemoteView` retry regions and `Form.Submission` for consent/sync actions. No library
changes were made. Session generations prevent old users' replies from entering a
new session, and request tickets invalidate reads superseded by a mutation.

The useful product change is a consent lifecycle rather than instant sharing:
pending invitation, recipient notification, accept/decline/cancel, atomic ACL change,
and sender notification. A retry cannot duplicate an invitation or acceptance
notification. Google calendars have a separate read-only/private lifecycle; remote
guest lists must not be interpreted as local invitations. This was an application
boundary issue found and fixed during the experiment, not a Klar defect.

The application owns the polling schedule, visible-tab subscription, OAuth grant,
refresh, encrypted storage, pagination, cursor integrity, lease and retry policy.
Klar remains transport neutral. `Form.Submission` and retained `Remote` data were
sufficient for this interface; a documented recipe for background job status and
polling would reduce consumer work. Recurrence expansion still belongs to the
application; the time grid is `Klar.TimeGrid` since N1 (15 Dec 2026).

[GOOGLE-CALENDAR.md](GOOGLE-CALENDAR.md) records the implemented contract and tests,
the fake-provider versus real-account distinction, the private launcher and the
pending Google consent checklist. Do not equate the 5,006-person SQL fixture with a
load-tested Google polling installation or production enterprise readiness.

Follow-up verification: the full Go server suite and process-level HTTP integration,
all 11 calendar Elm tests, all three calendar/workplace/connections browser scenarios,
`npm run check:quick`, consumer import checks and `git diff --check` passed. The full
repository test command was not repeated for this application-only iteration.

## N3: Main.elm split, part 2 (16 Dec 2026)

`Main.elm` is the shell only (599 lines, was 2 281); no Elm module is over 800. The calendar
page is `Page/Calendar.elm` (state, update) and `Page/Calendar/View.elm`; the editor is
`Event/Quick.elm`, the details state `Event/Details.elm`, the delete confirmation
`DeleteConfirm.elm`; `Dialogs.elm` owns the four dialogs; `Clock.elm`, `Preferences.elm`,
`Work.elm` and `Navigation.elm` hold the rest of the shell state; `Workplace/View.elm` is the
workplace view. Pages ask the shell for things through `Context.Out`. No library gap found.
Left: `Api/Calendar.elm` (Api.elm is 740 lines, under the limit).

## N7a: seed sizes, company, series (16 Dec 2026)

Friction, no library gap. The Go suite took 262-451 s under load because every test called
`host(..., demo=true)` and so seeded 5 006 people and 30 000 tasks. `host` now seeds the `small`
size and `hostSized` takes a size; only `TestStandardSeedKeepsWorkplaceNumbers` uses `standard`
(skipped by `-short`): `-short` now takes about 45 s. The workplace-number assertions of the
contract test (5 006, 30 000, Engineering over 500) moved into that test. `TestHorizonIsExtended`
needs the 18-month horizon of the standard size, so it opens `hostSized(..., "standard")` without
demo data. Standard seed first start: 3.8 s; `full` not measured. Left for N7b: replies, edge
cases, demo fixtures.

## N7b: meetings, replies, edge cases, demo fixtures (16 Dec 2026)

Friction, no library gap. (1) The plan's "full" size writes 24 000 single meetings: the first full run
took 193 s on a busy machine with a 200 MB database, so `full` now holds 12 000 singles (the size
rule of plan section 3). (2) Seeded events are not alone in a persona's calendar any more, so
tests that counted the old seed's events (`TestSeedTopsUpExistingDatabase`) count them by title
and `TestIdempotentReplayAndReuse` compares audit rows before and after instead of expecting 0.
(3) `TestSeedRoomsNeverOverlap` counts accepted bookings only: a pending or declined room request
is not a booking. (4) The demo week moved: on 19 Dec 2026 it is 4 Jan 2027, not 21 Dec, because
the Christmas weeks are thinned.

J8 and Bob's stand-up (N7b): Ada sees Bob's calendar (free/busy ACL). Two events at the same time on
the same day lost one aria-label in the week grid (only the second Stand-up kept its label, so J8
found 2 of 5). Bob's "Operations stand-up" therefore runs 60 weekday occurrences (about twelve
weeks around the demo week), not forever, so the frozen J8 week (22 March 2027) stays clean. Library
request for N8a: when events overlap exactly, `TimeGrid` should keep every event's `aria-label`
and the app must not draw another person's free/busy block over the user's own event.

N8a (16 Dec 2026), calendar on occurrences. Library: (1) the month span of `TimeGrid` draws `id=""` on its weekday header row and its weekday column headers, so a duplicate-id check counts them; the browser file's `checkPage` ignores empty ids (`-- KLAR GAP`). Request: draw no `id` attribute without a value. (2) `TimeGrid.onOpenDay` now exists, so the old KLAR GAP comment about a day opener in `Page/Calendar/View.elm` is outdated; the day headers are not wired to it yet (the mini month is the day chooser, as the plan says). Product: (3) the Google "Sync now" of the stale Alert sends `force: true` because the server's back-off (next_sync) would otherwise ignore a stream with failures; the plain button on the import page keeps its old behaviour. (4) `holidays=1` now also adds the holiday calendar to an explicit `calendars` list (the page always sends the list of the checked calendars). (5) An agenda row of an event that spans days has one row for each day; only the first day's row has the opener id (the others got a duplicate id before). (6) The second-zone line needs `api/zones/<name>` of that zone, fetched once the session says which. (7) The details dialog fetches the whole event (legacy GET) before it opens, because the list holds only title, place and time; an invitation whose calendar the person cannot read opens from the list's data.

N8a rest (16 Dec 2026): KLAR GAP: a `ListItem` row takes no context menu (no `ContextMenu.attrs` slot, and an `area` between the `ul` and the `li` is invalid list markup), so each agenda row is its own one-item `ListItem.list` inside a `ContextMenu.area`; request: `ListItem.contextTarget` or rows that accept extra attributes. Undo of a move is client-side until N10 (a PATCH with the old times through the legacy route, within the toast's life); `undoOf` and the reply snapshot are N10. "Load 30 more days" asks for the next 30 days in its own request (the server caps one request at 62 days) and a reload of the period drops the extra days.

N8b (16 Dec 2026), events list. Library: (1) `ServerList` writes its own names into the address (`search`, `sort`, `page`, `size`, `view`), so a link to the list is not the server's `q` and `pageSize`; harmless, but a test or a dashboard tile that links to the list must use the library's names or a saved view by name. (2) The CSV of a server list: `Table.exportCsv` only has the rows on the page and `Link.download` needs the text first, so the page fetches the server's CSV when the person asks and shows a link when it has arrived (two clicks). Request: a `Link` target for a same-origin relative file address with `download`, so a server file is one click. (3) A 401 inside the list is a failure with Try again: the page has no way to send the person to sign in (the shell has no `SignedOut` out); the session check of the next request does it. (4) `SavedViews.label` is the accessible name (no `ariaLabel`); `Table.sortableColumns` is how a server table says which columns the server sorts (the others draw no sort button). Product: (5) the date range is a `period` choice (next 62 days, today, week, month, last 30 days) so a saved view can say "this week"; `from` and `to` in the address give any range of at most 62 days. (6) The list is built in Go over the masked rows of `occurrencesFor` (at most 5 000 occurrences of the period), not in SQL, because masking decides what may be searched; a larger corpus (rooms, people) filters in SQL as COMMON 1.12 says.

N8c (16 Dec 2026), event page. (1) `Tabs.withCount` is part of the tab's text, so a tab labelled "History" with a count of 0 reads "History0" to `Button`-style lookups by text and to a screen reader; the page leaves the count out. (2) `StatusPage` is the right size for Not found and No access but has no slot for the permission name, so it is the description text. (3) `Table.link` makes the title of every row a real link, which is what the list needed; with `searchable` the highlighted title is still one link. (4) The details `Modal` is English only (N20); the new link in it uses `Copy.Event` in English for the same reason. (5) Test isolation, not the library: the 401s of requests that were in flight when J16 and J17 signed out stay in `page.errors` and failed the strict `problems()` of C4 (they did not before the case order changed under load); C4 now starts by clearing the errors earlier cases have already judged. The right-click case of the agenda waited for the row and pressed where it was measured; a redraw between the two missed it, so `rightClick` now measures after two frames and presses again until the menu is there.

N9 server half (B25, 16 Dec 2026), event editor API. (1) The plan names the coded notification `notify(tx, recipient, code, entity, id, data, cause)`, but `notify` is the legacy share notification, so the new one is `notifyCode`; it fills the legacy `kind` and `message` too, so the old inbox shows the new rows. (2) `Main.elm` was 776 lines; the model, messages and the questions both update and view ask moved to `App.elm`, the view to `AppView.elm` (Main 484), so the editor page can be wired without passing 600. (3) The editor's body is its own shape, not Google's: wall clock without offset plus `zone`, inclusive all-day dates; a stale `version` answers `current` in that same shape, which is what `ConflictResolver` will compare field by field.

N9 client (B25, 16 Dec 2026), event editor page. (1) `Form.Spec` has no wall-clock date-time with a zone, so the start and the end are a `date` and a `time` field each; `dateTime` would need a `DateTimePicker.DateTime` round trip and the zone apart. (2) `ConflictResolver.field` compares text, so start and end are compared as the wall-clock text `YYYY-MM-DDTHH:MM`; a merge that takes their start and my end can make an end before the start, which the server then refuses on the field (no library change asked). (3) Not built in this slice, no library reason: `LeaveGuard` (it needs Main to route every address change through the guard), the draft across a lost session (C13), `RecurrencePicker` in the form, the guest picker over `api/people` and the location `Autocomplete`.
(4) Two things the browser cases found. First, `==` on a `Remote` that holds a record threw `Cannot read properties of undefined (reading '$')` in `_Utils_eqHelp` (optimized build), so the page now uses `case`. A one-line note in Klar.Remote's docs ("never compare a Remote with ==") would help. Second, after a save that followed a resolved 409, the event page replaced the editor and an editor message reached `Page.Event.update` through `EventMsg`, then threw in its `==`. This is the virtual-dom `Html.map` mix-up between pages drawn in the same place. The fix is a keyed node around the editor (AppView); it has had no browser run yet, so C6/C7 is a skipped case until the next slice runs it. (5) The "Saved." toast of one save can lie over the Save button of the next form, so the cases save with a DOM click.

N9 rest (B25 L24, 17 Dec 2026), event editor. Built: `LeaveGuard` (Main routes every link through `LinkClicked` and every address through `LeaveGuard.onUrlChange`; a held Back or Forward leaves the page and the dialog asks; "Leave" resets the editor and `follow`s; a skip link `#main` never asks), C13 (a 401 on Save is `Out.SessionLost`: the shell shows the sign-in with the page, address and draft kept, and `enterRoute` does not re-enter a dirty editor, so the same page comes back with the draft; the key of the save stays, so it still makes one event), the guest picker (`Spec.choices Ids.string`, `Form.multiSelect` with `MultiSelect.serverSearch` over `GET api/people?groups=1&q=`, a hit is a person `email` or a group `team:<name>`; `Form.setOptions` gives saved guests their labels), and `RecurrencePicker` beside the form (`Form.outside` carries its problem; the picker is not a form field, so the editor's dirty flag adds `repeatEdited`). (1) KLAR GAP, not built: location `Autocomplete`. `Form.autocomplete` is a `Maybe id` choice and refuses text that is no suggestion; a location is free text with at most hints, so the field stays a text input (no server list of places exists either). (2) The picker for guests no longer takes an outside address typed freely (the tag input did); the people route only knows the directory. A free address needs a "create option" in `MultiSelect`; asked for, not worked around. (3) `RecurrencePicker` has no id-per-control for `Form.outside` focus: the problem points at `event-repeat`, the id given to `init`. (4) A stored rule the library cannot read (`Recurrence.fromRRule` Err) shows an empty picker and is kept as it was on Save. All-day Edit is still not built.

N9 close (B26 L6, 17 Dec 2026), event editor. Built with run 39's answers: (1) the location is free text with suggestions, the recipe "Free text with suggestions" of `Form.autocomplete`: `Spec.text` drawn as `Klar.Autocomplete` (its state made with `Form.domId`, each text change sent with `Form.edit`, `focusout` sends `Form.left`, `Form.problemText` gives its error); the suggestions are the company sites from `GET api/sites` (name, with address and city as description). The KLAR GAP of B25 is closed. The form's text and the field's text are kept in step in `synced` (a stored event, the quick dialog and a merge set the form; `Autocomplete.setText` follows). (2) Guests take an outside address as typed through `MultiSelect.creatable identity`; the server checks that it is an address (422 on `guests`). (3) All-day: a `Spec.toggle "All day"`; the times are `shownWhen` and `requiredWhen` not all-day, so an all-day event sends `allDay`, `from` and `to` (inclusive dates; serverKeys `from` and `to` on the date fields) and no wall clock; the edit shape gives `from` and `to`; the event page now offers Edit for all-day events too. (4) A bug the new browser case found: "Leave" on a dirty editor reset the page to `init`, so its `WriteKey` started again at the same clock reading (the clock ticks every 30 s) and the next create could send a key the server had stored for an earlier, different create (422 idempotencyKeyReused). `EventEdit.giveUp` keeps the keys counting; an elm-test holds it. No library request: `WriteKey` is the app's own. (5) `Remote.isNotAsked` replaces the app's own `asked` helper.

N10 (B27 L4, 17 Dec 2026), series scopes, drag rules, Undo. Built: the scopes of PATCH and DELETE and `undoOf` (`server/events_scope.go`, eight Go tests in `events_scope_test.go`), the grid's move through the event API with one `ConfirmDialog` for the guest count and the scope `Radio` (`src/Page/Calendar/Move.elm`), Undo as a server write, and "Only <date>" of a served series as DELETE `scope=this`. (1) A bug the new J7 case found: since N8a the grid's occurrences come from `api/occurrences` and carry no rule, so the delete dialog no longer saw that an event repeats and "Delete" removed the whole series; `DeleteConfirm` now also reads the served `recurring` flag. (2) A `TimeGrid` column with four or more overlapping events did not draw the fourth: the moved occurrence of J5 at 09:00 on a Tuesday with three seeded 09:00 meetings was in the page's data but not in the grid (no "+1 more" either, as far as the case could see). The cases use an empty hour; whether the cap is meant and how the hidden event is reached should be checked against `website/TIMEGRID.md` (not asked yet: not verified beyond that one observation). (3) A DELETE through the route table without a body is refused (the write wrapper reads JSON); the client sends `{}`. (4) The drag writes the wall clock of the viewer's zone with that zone, so moving an event of another zone sets the event's zone to the viewer's (the series still repeats on one wall clock); converting needs the event's zone rules on the client (`api/zones/<name>`), left for N19a's zone work. Not built: Undo after quick create and after delete in the client (the server undoes both), "moved from Tue 09:00" (the grid says "moved"), the unsupported-rule read-only state, the scope question in the editor and on the event page, a browser case for a refused drag.

N10 rest (B28, 17 Dec 2026): client Undo after quick create and after delete, "moved from", the unsupported-rule read-only state, the editor's scope question, a refused-drag browser case. (1) Undo keys: the grid's `WriteKey` was only started by a move, so an Undo on a fresh page sent `grid-move-0-1`, which the server held for an earlier page's Undo and replayed; Undo now starts the key with the clock. (2) The quick dialog creates through the Google-shaped route, whose audit row has no entity id, so `undoOf` cannot name it: its Undo is a `DELETE` of the new event (app decision, not a library gap). (3) J6 read the API as soon as the grid drew the new time, but the grid draws the `pending` draft before the save lands: the case now waits for the server (a test race, not an app bug). (4) No library gap found in this part: `Toast.duration`, `Radio`, `ConfirmDialog.body` covered it. (5) Not built: the scope question in the quick dialog's Edit (details dialog) for an occurrence of a series still edits the whole series through the legacy route; all-day series on the event page open the editor for the whole series (no `at`); a `PATCH` with scope `all` through `applyInput` rewrites `recurrence` to the RRULE line only, so EXDATEs of the series are lost on an edit of all events (seen in the code, not tested).

N11a (B29 L8, 17 Dec 2026), rooms in meetings. Built: R2 as a putEvent hook (`server/rooms_rule.go`: new API, legacy routes in the Google 409 shape, imports store the room as declined, horizon extension declines the later event with `room.lost`), R1 `tooFarAhead`, R3 policy (`restricted` 403 `roomRestricted`, longest booking, shortest notice), R4 `roomTooSmall` warning, `skipRoomOn`, 409 `roomBusy` with clashes and alternatives, `GET api/rooms/free`, `GET api/rooms/tree` (`server/rooms_api.go`, 8 Go tests in `rooms_test.go`); client: `Page/EventEdit/Rooms.elm` (`TreeSelect.single` + `Picking`, busy rooms `Picking.disabled` with "Booked until 11:00", the clash panel), `Api/Rooms.elm`, "No room on this date" on the event page. (1) The 409 body of a refusal reaches the client only as `Failure.current` (raw JSON text, new field of `Api.Failure`): klar-go `Problem` has `Current` but the app writer sends no other keys, so `clashes` and `alternatives` travel inside `current` (a deviation from the plan, which names them as fields of the answer). (2) The clash choices are an inline panel above the room field, not a modal dialog: a dialog needs an overlay handed to `AppShell.overlays` from `Page.EventEdit.view`, which today returns plain Html (open: change `view` to a record with `overlays`). (3) KLAR GAP candidate: `TreeSelect` branches cannot be marked "not a choice" without disabling them, so site and floor nodes are choosable and the app drops ids that start with `~` before saving. (4) `Page.EventEdit` was 795 lines: `FieldId`, `fieldIds`, `withRule` and the query parser moved to `Page/EventEdit/Wall.elm`.

N15a (24 Dec 2026), replies and the inbox. Built: `server/replies.go`, `Page/Inbox.elm`, `Page/Event/Reply.elm`, `scripts/browser-inbox.test.mjs`. (1) KLAR GAP: a `WorkQueue` row takes no checkbox, so several invitations are chosen with a checkbox in the detail pane and "Select all unanswered"; request: `WorkQueue.selectable` with a set of ids that feeds `BulkBar`. (2) `WorkQueue.onKey` answers only while a row has the focus; the page's own `Shortcut` list also works after a click elsewhere, so the keys live there. (3) A guest's note was lost when the organiser changed the title: PATCH kept only `responseStatus`; now `keepReply` carries both. (4) The details dialog keeps its frozen "Going?" control (whole event, no note); the note is on the event page and in the inbox.

N12 (24 Dec 2026), rooms board and requests. Built: `server/rooms_board.go`, `server/room_requests.go`, `Page/Rooms/Board.elm`, `Page/Rooms/Requests.elm`, `scripts/browser-board.test.mjs`; `Move` writes in both languages and can swap a room; the navigation is in both languages. (1) `TimeGrid` with `resources` and one day repeats the weekday and the date over every room; request: with one day, one day header over all resources. (2) `TextArea.autofocus` is the HTML attribute, which a browser honours once per page, so a field that appears after a key press needs `Klar.focus`; the doc says so, but the name invites the mistake. (3) On a phone `WorkQueue` puts the whole list above the detail, so the request that opens is a long way down; request: below 640 px show the list or the detail, with a way back. (4) `attendeeCount` counted the room as a guest, so moving a meeting with only a room asked "1 guest will be asked to reply again". (5) An edit of the title sent an approved room back to the queue; `keepDecisions` keeps it while the time stands.

N14a (24 Dec 2026), free/busy and suggestions. Built: `server/schedule.go`, `server/freebusy_api.go`, `Api/Schedule.elm`, `Page/EventEdit/Availability.elm`, `Page/EventEdit/Fields.elm` (split out of the editor), `scripts/browser-availability.test.mjs`. (1) `ListItem` with a `Badge` in `trailing` and `RemoteView` for the answer were enough; nothing was missing in Klar. (2) A field value that others depend on is followed by a `sync` after `Form.update`, as for the rooms: compare the question, not the message. (3) The editor's labels were English only although `Spec.label` takes the locale; they are translated now. `Spec.hint` takes one text, so the hint of the guest field is given at view time (`MultiSelect.hint`). Request: `Spec.hint` in two languages, as `Spec.label` has. (4) Ten proposals fifteen minutes apart are one proposal, so overlapping ones are left out of the list.

## N14b, Find a time (24 Dec 2026)

- `Calendar.count`: the marker lies on top of the day number. At `Theme.Small` (the mini month in the sidebar) the number cannot be read at all, at the default size the second digit of 10-31 is half hidden. No workaround but the larger size. Asked for: a marker beside or below the number.
- `TimeGrid.pending` says "saving", so a proposal that is not being saved cannot use it. The proposals are plain events with a `tone`; asked for: a draft look without the word, or the word as an argument.
- `TimeGrid.reveal` sent with the message that opens the page does nothing, because the hours are not drawn before the first answer. The docs do not say so; the page sends it again with the first answer (`FindTime.revealed`).
- `LeaveGuard` had what was needed: a parser that maps both addresses to one route makes the change between them `SamePage`.

## N15b, Out of office and reminders (24 Dec 2026)

- `Toast` has one action and does not tell the application when a toast is closed, so a reminder closed with the cross cannot be marked read; it comes back when the page is loaded anew. Asked for: `Toast.onDismiss : msg -> Attribute msg`.
- The sidebar month shows a dot instead of `Calendar.count`: the count hid the day number (see N14b).
- A guest typed as plain text ("Frida") made `api/freebusy` answer 422 and the editor show a rejected request; only addresses and groups are asked for now.

## N15c, Ticker, changes, bell and Live (24 Dec 2026)

- `Popover.alignEnd` is not kept inside the window: with a button in the middle of a phone's top bar a panel wider than the room to its left is cut off at the left edge (seen at 390 px with `width 400`). `Popover.width` promises "never wider than the window", which does not help. Workaround: the page follows the window width and asks for 290 px. Asked for: shift the panel into the window.
- Found by the old browser cases, a bug from N14b: an editor opened straight from the events list was empty ("New event" without a date), because "already there" was true for any page left for the list. Fixed in `Main.addressChanged`.
- A refresh every ten seconds did not disturb a `TimeGrid` move held with the keyboard; nothing had to be deferred.

## N19a, Palette, search, keys and the View menu (24 Dec 2026)

- When nothing had the focus, `AppShell` moves it to the content a frame after the new page is drawn, also when the page has just focused a field of its own (seen 5 ms after `Klar.focus`, one time in ten). `Page.Search` asks for the focus once more after 120 ms (`-- KLAR GAP`). Asked for: look at the focus again at the moment of moving it.
- `CommandPalette.ariaLabel` names the dialog, not its field: `#palette-input` has only its placeholder, which `checkPage` of the browser helper counts as unnamed.
- `TimeGrid.hours` draws an event outside the hours as a line at the edge without a word about it. The page counts them and says so. Asked for: a "2 later" mark, or a sentence in the docs.
- The session's answer could come after the first choice in the View menu and undo it; the menu now waits for the stored choices, and an older answer never replaces a newer choice.
- Found on the way: Enter in the title of the quick dialog did not save, because the Save button stands outside the form (`TextInput.onEnter` now). The create buttons are hidden without `calendar.write`.
- `MultiSelect` shows "Unknown value" for a value without an option, so a guest from the address needs `Form.setOptions` first.

## N18a, Dashboard (24 Dec 2026)

- `Stat.remote` and `Chart.lineRemote`/`barRemote` with `onRetry` gave "one tile fails alone" without a line of layout code.
- `Chart.annotationOn` with `byDate` is left out without a warning (the docs say so further down); `annotationAt` wants a moment, and midnight UTC of the date is what lands on it. Asked for: `annotationOnDate : Date -> String -> Annotation`.
- `Format.duration` turns 26 hours into "1 d 2 h", which is wrong for working hours; the page writes decimal hours. Asked for: a duration in hours and minutes only.
- `Main.elm` was at 785 lines; what is read when a page opens moved to `src/Enter.elm`, the addresses to `src/Links.elm`.
- "Find a time" stayed at midnight in about one opening of six: `TimeGrid.reveal` sent together with the answer that draws the columns runs before the hours stand in their place, and does nothing. The page asks a second time after 150 ms (`RevealAgain`). Asked for: a `reveal` that waits for the body, or a start minute in `init`. `FindTime.elm` was over 800 lines and is split into state and view.

## N13a, People (24 Dec 2026)

- A form declared with translated words as the names of its fields shows no rows and says nothing when it is drawn in another language than it was filled in: the names are the keys. `Spec.label` is the right way and the module's docs say so, but `Spec.rows` takes `item` as plain text, which invites a `Locale -> Form` and with it the mistake. Both came in the library on 24 Dec: `item` is a `Locale -> String`, and a field of another declaration is named in an alert.
- A list's own "Clear search and filters" replaces the `EmptyState.actions` given to `Table.noMatchState` in a `ServerList`; the page's own button was never drawn. No word about it.
- `TimeGrid.reveal 420` puts 07:00 behind the sticky header: the first hour in view is 08:00. The page asks for 06:00.
- A toast after "Save" lay on top of the Save button at the end of the page; the form's own "saved" is enough, and the toast is gone.
- "Find a time" moved down when the availability answer came, just as it was pressed; it stands above that list now.

## N19b, Settings, organisation and calendars (24 Dec 2026)

- The toasts of three writes in a row lie over the lower right corner for some seconds, and with them the primary button of a card at the end of the page (Share). A press there hits the toast and nothing is said. Asked for: toasts that make room, or a place for them that the page chooses.
- One form in a dialog and on a page needs two sets of ids, because the dialog can open on top of the page; `emptyForm ids` takes the prefix.
- `Page/Calendar.elm` passed 800 lines; `needsWhole` and `isInvitation` moved to `Occurrence.elm`, `replaceEntry` to `Gcal.elm`.

## N13b, Audit log, users and offboarding (24 Dec 2026)

- `Table.bulkActions` puts a button "Cancel" beside the actions; it clears the selection. Beside an action that cancels meetings the two read alike, and the text cannot be changed.
- `ServerList` sends messages that change nothing in the list (focus, a closed popup). A page that threw away a finished CSV file on every one of them lost it now and then; it now compares `ServerList.toQueryString` before and after.
- A column of checkboxes that waits for the permissions moves every other column when it comes, so the events list draws it until it knows better.
- `PermissionMatrix` without `onChange` is a good read-only table: no work.

## N18b, Reports (24 Dec 2026)

- `Chart` has eight colours and starts again with the ninth series, as its docs say: two departments had the same blue. The page adds up the smallest ones.
- `Chart.heatmap` with `range 0 1` is one pale blue when the shares are small; the page ends the scale at the busiest hour, in whole tens.
- `Layout.columns 2` stays two columns on a phone; `minColumn` is what a page of cards needs.

## N11b, Room administration (24 Dec 2026)

- `ServerList.target` gives a bulk action "these ids" or "all that match, except" in one value; the page only encodes it.
- `ConflictResolver` wants every field as text, both ways. One list of records (key, stored text, typed text, how the form takes the stored value) gives the fields, the merge and the first fill of the form.
- The room form's 409 message told the user to reload, while the page offered the merge above it: the message of a conflict belongs to the page, not to the server.

## N20, Norwegian everywhere (24 Dec 2026)

- klar-lint named 135 views without `X.settings`: a view without it draws its own words ("Loading", "Try again", "Rows per page") in English inside a Norwegian page. The lint list was the work list, and it is empty now.
- `Remote.title` and `Remote.detail` want a locale; a helper that fixed it to English hid that from 30 callers.
- `Table`: a column of buttons is cut on the right when the button's text grows in another language ("Open task" and "Åpne oppgave"). The page gives the column a width; a column that is never narrower than its button would need none.

## N21, Dark, narrow, keys (24 Dec 2026)

- `TimeGrid.remote` wants the dates the data was fetched for. The page gave it the dates it was going to fetch, so an unanswered period read "No events in this period". It now gives the dates of the answer it holds, and the grid says "Loading" by itself.
- KLAR GAP: `Klar.Table` draws an empty cell's dash with 3.3 to 1 on a dark page (WCAG AA asks for 4.5). It is the only text under the limit on 32 pages.
- `TimeGrid` does not know its own width, so every application that has a week view must listen to the window and choose the span; a span "as many days as fit" would save the subscription, the message and the rule.
- The grid's keyboard help is five lines above the grid on a phone, where nobody has the keys.
- An exposed type with constructors cannot be passed on from another module, so splitting a page's module moves its state and functions, not its `Msg`.

## N22, Speed and sessions (24 Dec 2026)

- The full size had never been asked for a week: it took 2.6 s, because the range had an end but no beginning, so every past occurrence of a calendar was read. "Nothing is longer than 32 days, and what is has its own index" gives the range a beginning; the week now takes about 10 ms.
- Small seeds hide this completely: every address was under 10 ms at `--seed-size small`. Measure at the full size before a slice is called done.
- SQLite's default page cache of 2 MB is far below a year of the company; 64 MB halved the reports.
- An index on `fold(name)` works because the function is registered as deterministic; the SQLite command line cannot write to that table any more, because it does not have the function.
- `SameSite=Strict` and a sign-in at another site do not go together without a page in between.
- Tests that move the server's clock by months must move the sessions too (`setClock`), now that a session has an end.

## E4, Team day (24 Dec 2026)

- One `TimeGrid` with `resources` was enough for a third screen (rooms, find a time, team). The keys must be unique per column, so a meeting two people share has two keys and one move.
- "My team" is empty for the people a demo starts with: a page about the reader's own team needs an answer for somebody without one. "Everybody with the same manager" was 207 people, most without a calendar; the order matters more than the rule.
- A failed `TimeGrid.remote` says the title of the problem but not its detail, so an unknown name in the address read as "The request was rejected"; the page shows an `Alert` instead.
- In a month where every day has 20 events the colleague's hours are behind "+14 more"; the overlay is at its best in a week.
- An answer that takes a range from the client needs its own limit: `overlay=1` allows six weeks for one person, while many people stay at two weeks.
- `AppShell.overlays` remembers the focus for at most 12 closed dialogs. The page of this slice brought the 13th, and `?` on an unrelated page stopped giving the focus back; nothing says so when the list grows too long. The dialogs of a page are now listed only while the page is shown (`AppView.dialogsOf`). C11 caught it.

## E1 and E2, Booking pages (24 Dec 2026)

- FIXED (24 Dec, library: `Spec.step` and the `item` of `Spec.rows` take a `Locale -> String`): the wizard was made for one language (`form l`) and is a plain value now.
- KLAR GAP: `DescriptionList.values` puts several values after each other without a space or a line break ("15:00Tuesday"). The page gives `DescriptionList.html` a stack of lines.
- The children of `Form.stepBody` have no space between them, unlike a form's own body; each step wraps its content in a `Layout.stack`.
- There is no way to copy a text without a port; the link is a read-only field.
- A page outside `AppShell` has no `main` of its own: `checkPage` found it, the screenshots did not.
- A slot list and a booking that count free times in two places drift apart. One function, asked again inside the transaction, is why the second visitor gets `slotTaken`.
- A stored answer for a repeated request would have kept the token of the booking in the clear; the replay row is without it.
- A 204 answer has no body: `Api` reads it as `null`.

## E3, The display at the door (24 Dec 2026)

- `writeOccurrences` deletes and writes the dates of an event whenever it is saved, so a mark on a date was gone after a new title. `rewriteOccurrences` keeps the marks of the dates that stay.
- A release is the room's own "declined" for one date, which every reader of rooms already knew; no query had to learn a new state.
- Releasing by the clock alone would empty every room of a company without displays. The release is part of the simulated company, not of the server.
- A page outside the shell shows no toasts; its answers are an `Alert` on the page.
- KLAR GAP: `Text.figure` has one size. A display that is read from three metres wants a larger one, and the app may not set a font size of its own.

## E5, Delegates (24 Dec 2026)

- The delegation is a row beside the sharing rule, not a new role: every older route already knew "writer". The row says only who may answer for whom, and it counts only while the rule is there.
- `Ctx.behalf` is set in three places (a write in the owner's calendar, a reply, a read with `for`), and the audit and the notifications read it. No handler had to be told about delegates one by one.
- `WorkQueue`, `Select` and `TimeGrid` needed nothing new to show another person's queue: the state is started again when the person changes, so no row or note of the first person stays on the screen.

## E6, The calendar as an address (24 Dec 2026)

- The feed is written from the stored dates. A rule with exceptions and a time zone block would ask every program to come to the same answer as the server.
- The answer to "make an address" holds a secret, and stored answers are kept for repeats. `Ctx.replay` says what is stored instead. klar-go's idempotency has the same question to answer when K1 moves the app over.
- The list of calendars can arrive before the permissions of the session. A page that decides at that moment what to read never reads it; the read asks only what the list tells, and the view asks for the permission.
- `Klar.CopyField` is made for an address that is shown once, but it copies through a port, and COMMON 1.14 allows an app two ports, neither of them this one. The address is in a read-only `TextInput` (as the link of a booking page) and is marked by hand. With a third port allowed, both are a one-line change.

## E7, Embedded files; the `state` type stays for now (24 Dec 2026)

- `go:embed` sees only files below its own package, and the launchers read the page from the app's root, so the package that embeds is the root of the module.
- Embedded files have no time of change. Without an ETag of their own a browser reads 6 MB of main.js at every visit.
- The other half of the slice contradicts itself: `TestLegacyWriteTouchesOnlyChangedRows` must pass unchanged, and it says that a read with an unchanged version reads none of users, calendars and preferences, while the slice wants every legacy handler to read them by SQL; `state_test.go` also names the type. Somebody has to choose between the cache and the deletion first.

## N23, Against the bar (24 Dec 2026)

What walking the demo script at the full size found, none of which any smaller test had seen:

- A submenu that was open closed under the pointer when the answer of `api/session` arrived. `Klar.Menu` knows an open submenu by its
  place in the list (its docs say so), and "Out of office..." was put in above it. The items that arrive late now stand below, and the item is
  there, disabled, from the start. This was the browser case in `browser-keys` that failed now and then without a reason. A submenu known by its id or label would not close.
- The bell was to move within a minute. A random colleague invited a random person, so for one given person it seldom did.
- "Find a time" proposed the smallest free room of the whole company, in another city.
- The organiser of a team's meeting read as the id of the calendar.
- The small seed shows none of the last three. A demo script is worth running as a test, at the size it is shown at.

New for the library:

- KLAR GAP: `TimeGrid` puts the shortest events of a full group behind "+2", so a new half hour of one's own vanishes at once while other
  teams' meetings stay. The order of the list does not matter. Wanted: an event attribute that says "keep in sight" (or a weight).
- `Klar.Shortcut` does nothing while a checkbox has the focus (seen with `c` in the calendar list, which is all checkboxes). Its docs name text fields,
  text areas, selects and editable elements. A checkbox takes no letters, so the shortcut could fire; else the docs should say it.
- A toast with an action lies on the Save button at the bottom right of a page for 8 seconds, and stays while the pointer rests on it.
- An event of 15 minutes in `TimeGrid` cuts its second line in half.

The gaps that are still worked around in the code are in the last section of this file.

## The shared core of the client (27 Dec 2026)

The sending of requests and the reading of answers moved to `Klar.Api`; `src/WriteKey.elm` and `src/Api/Write.elm` are gone, and
`src/Transport.elm` is the only module that knows `elm/http`. What the app did wrong before, and does right now:

- **A draft that one person left reached the next one in the same tab.** After a session that ended, whoever signed in found the open
  editor, the dialogs and the pages of the person before. The same person still finds them; anybody else starts from empty pages.
- **A late answer counted for the person who came after.** The events, views or calendars one person asked for could be shown to the next, a late
  401 or a late answer to the sign-out ended the new session. Every command carries a mark of the person and the sign-in (`Main.late`).
- **The saved views could be emptied.** A view saved before the stored ones had come, or after they could not be read, replaced the whole list
  with one. The popover has "Try again" now, and shows what is kept when a save is refused.
- **A question asked again could be answered with an old answer.** After a lost answer the key of a delete, a booking or a delegate was kept by what was sent, so
  the same thing wished for a second time could be told "done" from the first. A dialog has new keys each time it opens,
  and days away have new keys once a stretch has been ended.
- Every page and dialog counts its keys from a word of its own. Three pages move events and two save working hours: with one word between them, the first
  save on the second page was refused as another write with a known key. `tests/KeysTest.elm` lists them all: a new `Keys` is added there.
- The twenty-fifth Google calendar, chosen again after a lost answer, was refused because the account was full.
- **A page could wait for ever** when its answer came while the sign-in page was shown: it was dropped. The page behind takes it now.
- The same choice, views, read notification, check-in or answer to an invitation sent twice is one row in the log, and the organiser is told
  once (`server/pressed_twice_test.go`). A role that is so already is answered with yes, not with "Employee changed".
- **A save answered after its form was left** marked the next form as saved and went to the page of the first, so what was typed was lost without
  a question. The form on the screen stays as it is, and a toast says how the save went (`Main.answered`, `Page/Left.elm`, `browser.test.mjs`).
- **A sign-out that failed looked like one that was done**, while the session lived on. The page stays and says that the person is still signed in
  (`browser.test.mjs`).
- A notification that could not be marked as read was unread again without a word. A toast says why (`browser-live.test.mjs`).

The quick dialog still creates through the Google-shaped route, which has its own memory of keys, by
person and address. It does not compare the body, so the client must give a changed request a new key (`Klar.Api.write` does).

## K1, moving to klar-go: what stands in the way (24 Dec 2026)

Tried on 25 Dec 2026: most of this list has fallen, and other things were found. The answer for each is in
`plans/apps/calendar.md` under K1. What follows is the list as it was read from the code and docs, not tried. Steps b to g would move sessions, permissions, idempotency, audit and migrations.

- `klar.Open` opens the database itself: no own `*sql.DB`, so no registered functions (`fold`, used by an index) and no cache size (which halved the reports).
- The session cookie always has the path "/". The frozen contract, and the website that mounts the app under `/calendar-app/`, need the prefix.
- Routes exist only under `/api/`. `/auth/*` and `/calendar/v3/*` need the same session, and answer errors in Google's shape, which `Config.ErrorBody` cannot tell apart, because it is not given the request.
- A migration is SQL only; three of the app's also fill their columns with Go.
- A stored answer cannot leave a secret out (the address of a feed is shown once).
- The check of `Origin` refuses the website's proxy.
- Users are numbered; the app knows a person by address in every table.

## The improved library taken into use (25 Dec 2026)

Workarounds that are gone, and what answers them now:

| Where | Was | Now |
| --- | --- | --- |
| `Page/Inbox.elm` | a checkbox in the detail pane chose an invitation to answer together with others | `WorkQueue.selectable` with `checkedIds` and `setCheckedIds`; `x` checks the row |
| `Page/Inbox.elm` | the answer button went away with its invitation and the focus with it (found now, in no list) | `focusSelected` after a key and after a common answer, `focusDetail` after a button in the detail |
| `Occurrence.elm` | one's own short meeting went behind "+2" while other teams' stayed | `TimeGrid.keepInSight` on the person's own; the demo test no longer turns calendars off |
| `Page/Calendar.elm`, `Page/EventEdit/FindTime.elm`, `Page/People/Detail.elm` | `TimeGrid.reveal` after a pause of 150 or 200 ms, and 06:00 asked for to see 07:00 | one `reveal` in the update that opens the page. It waits for the hours to be drawn, so two that wait at once land in any order: `FindTime` asks only when the proposal is known |
| `Page/Search.elm` | the focus asked for again after 120 ms | one `Klar.focus` |
| `Notices.elm` | the width of the window followed, to give the bell's panel 290 px on a phone | `Popover.width 400` |
| `Notices.elm` | a reminder closed with the cross came back with the next page load | `Toast.onDismiss` marks it read |
| `Page/EventEdit/Rooms.elm` | a site or a floor could be chosen as the room and was dropped before the save | `TreeSelect.leavesOnly` |
| `browser-fit.test.mjs` | the pale dash of an empty cell was let through | checked like other text |

`DescriptionList.values` is side by side on purpose and its docs now show the stack of lines the booking page uses, so that is
no workaround any more.

What still stands (only the first has a marker in the code):

- `Ui.swatch`: neither a checkbox nor a list row has a color of its own.
- `Text.figure` has one size, too small for the display at a door.
- `Klar.CopyField` copies through a port, and COMMON 1.14 allows the app two, neither of them this one.

Not a gap of Klar: `browser.test.mjs` still passes over an empty id. The month view draws none any more, but an element that Elm uses
again on the next page keeps `id=""` where it had an id (`events-views` from the list to an event; none after a fresh load).

## Two testers with every role (25 Dec 2026)

Two people drove the app as all seven demo users. What was wrong in the app, and what holds it now:

- An event saved with a warning (a busy guest) left the page on "New event", and the next Save made a second one. The page is the saved
  event's editor now. A form that stays open after a create must stop being a form for a create.
- The older routes asked for a signed-in person and the calendar's sharing rule, not for `calendar.write`, so the auditor could answer,
  import and share in the own calendar. One guard stands before all of them (`legacy_guard.go`); its test tries each kind of write.
- The older routes wrote no history. An event of the quick dialog now says who made it, and for whom.
- An error at the top of a long page is an error nobody sees. The workplace checks its fields, and says what the server refused beside the
  button that was pressed.
- The demo clock is a Monday, which hid that a week proposes its first day for a new event. The browser test runs on a Thursday.

Found on the way, by the tests of the above:

- A list writes its search in the address when it asks the server. When that came after the person had left, it led back to the list
  (People, then Team at once). `Links.replace` writes an address only while its page is the open one.
- A reminder at sign-in was made before the person's language and zone were known, and a toast keeps its words. It is asked for after them.

Gaps in Klar that were met, not worked around:

- `Toast` lies over an open `Modal` and takes the presses meant for its fields (a reminder while a new event is written).
- `FilterBar.matchCount` writes "1 matches" when there is one.
- `TimeGrid.focusEvent` with the id of an event the grid no longer has, sent in the update that closes a `ConfirmDialog`, scrolls the
  hours to 00:00. Without the dialog they stay.

And in the app, from the round after that:

- The open row of a `WorkQueue` stays open when the search hides it, and a button in the detail then acts on a record that is not in the
  list. The library says so ("does not erase the selection"); `Queue.keep` chooses among the rows the search shows.
- A moved occurrence has another key, and one date taken out of a series another event id. Whoever gives the focus back must use the new
  one (`Draft.landed`).
- `TimeGrid.reveal` does nothing in a pane that is not shown: on a phone the day is scrolled when the row is opened, not when it is read.
- A save refused with 409 is told once, in the alert with its button; the form's own summary then has nothing to add.

## The final test (25 Dec 2026)

A tester who had not seen the app found eight things. Six were the app's and are fixed; what they taught:

- A refused save must bring its answer to the person. The event editor, the room form and the booking wizard now do as Settings does: the
  form is refused without a problem of its own (`Submission.Rejected []`), an alert says it once and takes the focus, and after the choice
  the focus goes on in the form. The buttons "Show what is saved" left the focus on nothing in five other forms too.
- The merge of an event compared six fields and sent eleven. A guest, a room, a rule or a visibility added in the other window was undone
  by the save that followed. `Merge.parts` is now the one list, and `tests/MergeTest.elm` changes every field but the title.
- A note belongs to the invitation it was typed for. With a common answer to others it was sent to their organisers. `Queue.onward` moves
  on only when the open row was answered.
- `WorkQueue` does not carry the focus when the answered rows are sorted down the list: the focused row is taken out of the document and
  put in again. `refocus` gives it back when the list has been read (Invitations; Room requests had it already).
- `Drawer.open ""` returns the focus to what had it only when the closed drawer is in the page before it opens. The audit log drew it from
  the first row pressed, so the first closing went to the start of the page.
- With two people as each other's delegate, "Stop acting for" ended the wrong one. The request now says the side.
- A permission has a name in both languages (`permissionNames`, `Copy.Admin.permission`); a refusal never shows its code.

Gaps in Klar that were met, not worked around:

- `Modal` (and `ConfirmDialog`) on a page shorter than the window: the shade is darker below the end of the page, with a hard edge. It is
  even when the overlay host is as tall as the window (`#/book/manage/<token>` at 390 by 844).
- `TimeGrid` at a full hour: the label of now covers the upper half of the hour's label, so "08:00" stands twice.
- `Form.finish` with `Rejected []` still moves the focus to the empty summary of a form with steps, so the booking wizard leaves that
  command out.

## The second final test (25 Dec 2026)

Nine findings, all real, all faults of the application:

- A place for the focus must be there before the control goes away. The answer to a shared calendar, an event deleted from its dialog and
  "Stop sharing" each took the focused button away. The first two now name their target when the write is done; "Stop sharing" asks first
  (`CalendarSettings.Stop`), as "Delegates" does.
- After a delete the focus must be asked for in the same update that closes the dialogs. Asked for when the events were read again, a few
  frames later, it was taken back: the closing dialog tries its opener and the elements that had the focus before, one frame each, and
  ends at the start of the page. `Page.Calendar.Gone.nearest` chooses the event, and never one of the same series.
- A list with a filter is not the place that decides whether a task is open. `api/workplace` sends the open task beside the list.
- One submission drawn on two pages tells on both. `Connections.outcome` draws it only where its write belongs, and a success is
  forgotten when another page opens.
- A row of form fields is `Layout.alignStart`, so a message moves no neighbour; only the remove button after them stands at the end.

Gap in Klar that was met: the reference of `Layout.id` calls it "the target of `Klar.focus`", but the element has no `tabindex`, so the
focus never arrives and nothing says so. `Card.id` takes the focus, and is what the shared calendars use.

## The third final test (25 Dec 2026)

Eight findings, all real. Seven were faults of the application; the eighth (calendar-f3-2) is a fault of the library that the application
brought about.

- Who somebody is must be settled with the sign-in, not by the first page that asks. The row with the role was written by
  `api/workplace`, so `api/session` sometimes answered before it: the first account of a new company had no administrator's menu in two of
  seven new databases. The row is now written with the session (`server/employees.go`), with the calendar and the zone that the directory
  had left out.
- A company without demo data is a case of its own. It had no site and no way to make one, so no room and no new person either.
  Organisation has "New site", and the rooms, the form of a room and the dialog of a new person say what is missing.
  `startApp({ demo: false })` starts such an installation for a browser case.
- A button that goes away takes the focus and the place under the finger with it. "Choose another time" now hides "Cancel booking" as
  well and moves the focus to the card with the times; a time that somebody else took gives the focus to the message.
- An action that changes nothing writes nothing: "Start work" is there until the work has started, and the server answers a second start,
  a task given to the one who has it, and an employee saved unchanged without a line in the trail.
- What cannot be undone asks first, and what can be undone says so. To disconnect a Google account asks; the simulator ends at once and has an
  Undo that brings the chosen calendars back. The simulator has no question because the frozen browser file
  `scripts/connections-browser.test.mjs` presses its button once and expects it to be done (plan section 0.1).
- An identifier is not a name. A scheduled task tells the calendar and the date, with a link; a shared calendar has a link to its page.

Three more were found because browser files went red now and then, one run in two at the most:

- A message for a grid can arrive after its page has been emptied. After a change of user the rooms board compared the day of its new grid
  with the empty day of its own and sent the person to `#/rooms/board//2000-01-03`. The rooms board and Team day now go to another day only
  when the message moved the grid.
- An answer to a question asked before a decision is an old answer. In Room requests it used up the note that the focus had to be given
  back, so the focus stayed on the queue. Room requests and Invitations now number their rounds and drop an older list.
- A form that is being sent takes no values. In the event editor and the room form "Apply resolved values" pressed during a second Save
  did nothing and said nothing; the button is now busy meanwhile (`ConflictResolver.saving`).

Fault in Klar, avoided here: two `TimeGrid.reveal` that wait at the same time. The reference says that a waiting one gives up when a newer
one is sent. Both scroll, some 30 ms apart, and in about four of ten tries the second leaves the body at 00:00. It takes one `reveal` sent
while no grid with hours is drawn (the month has none) and one with the message that draws it. The calendar therefore sends none under
Month and Agenda, and only one when a person signs in; the page of a person waits until it knows that there is a calendar; the rooms
board no longer sends a second one when the session arrives.

Gap in Klar that was met: `ListItem.emptyState` is an attribute of every list and does nothing in `ListItem.list`, only in `viewRemote`.

## The closing test (26 Dec 2026)

Seven findings, all real, all faults of the application, and one that the browser files found on the way:

- A list of choices made from what is there already cannot hold what is new. The floors of a room were those that had rooms and one more,
  so the first room of a site could only be on floor 1. The floor is now a number, with the limits the server always had.
- An address that names a period has to go along when the period changes. `Main.followCalendar` replaces a dated address (one step of Back
  for the whole visit), and `addressChanged` knows an address that the calendar wrote itself and reads nothing again.
- An identifier is not a name, once more: the guests of a stored event were addresses in the editor, in the two versions after a conflict
  and after "Meet with". `Page.EventEdit.Guests` keeps the names that the picker, the stored event and the directory have told.
- Page and server have to agree on the language of somebody who has not chosen one. The page used the last language of the browser, the
  server the browser's own. The page now says which it is, in a cookie, so that it holds for links to files too.
- A file is read by people: rooms, events and the audit log had the codes of the database in their CSV files.
- One thing has one word: a site is "sted" in Norwegian everywhere, no longer "kontor" on some pages.
- A `Badge` is one line of at most 260 px. A sentence does not fit; the label of a scheduled deadline is shorter in Norwegian.
- After a delete in the agenda the focus was lost, or stood on the wrong row, when the nearest event came after the deleted one: the rows
  had no keys, so every row below took over the element of the one above. The rows are a `ListItem.keyedList` now, and the event leaves
  the screen in the update that asks for the focus.

## The second closing test (26 Dec 2026)

Two findings, both real, both faults of the application:

- Two forms for one thing drift apart. "More options" carried the fields the quick dialog had when the event editor was made; calendar,
  colour, all day, repetition and guests came to the dialog without coming along, and were dropped without a word. The editor had no
  calendar and no colour either. `Event/Carried.elm` now writes all of it, `CarriedTest` compares what the editor would save, and
  what cannot be carried over is told in the dialog.
- The guests of the dialog were a `TagInput`, which shows its values as they are, so addresses. They are a `MultiSelect` with the search of the
  event editor now. Two things of `TagInput` had to be kept by hand (`settled` in `Event/Quick.elm`): several addresses pasted at once, and an
  address that is typed and left without Enter.

Found on the way: the colour of an event was stored and never drawn, because `api/occurrences` did not have it, and it could not be
taken away again. Both work now, and the event editor has the field.

Room requests lost the focus now and then after an approval that declined another request (3 of 12 runs of J15, before these changes too).
The next request got the focus, was gone from the list that came a moment later, and the focus ended on the queue instead of
on the row that opened. The page now waits for that list. The fault behind it is in Klar: `WorkQueue.focusSelected` for a row that is
gone goes to the queue one frame later, also when a newer `focusSelected` has given the focus to another row meanwhile.

The form of a room said "There are no sites yet" for a moment right after the first site was made (5 of 16 runs of that case): it showed the old,
empty list while the new one was being read. An old empty list is no answer; the notice now waits for one.

Gap in Klar that was met: `MultiSelect.creatable` drops the text that was typed when the list closes, and has no attribute to keep it as
`TagInput` does. The event editor still drops an address that is typed and left without Enter; its field is empty then, so it shows.
