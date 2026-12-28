# Tracker: specification

Tracker is a project and issue tracker for a software company ("Northwind Labs"). It is a
demo application that exercises Klar on data-dense, keyboard-heavy screens. Elm client,
Go `net/http` server, SQLite (`modernc.org/sqlite`). All text is available in English and
Norwegian; the interface has a light and a dark theme.

## Users and roles

Changed 14 Dec 2026 (S4): five roles as sets of 24 named permissions (`server/perms.go`; the
plan section 2 has the matrix). A route names the permission it needs and no handler compares
roles. A lead holds sprint, release, project, workflow and board-override permissions only
in the projects they lead (`projects.lead` until S6 adds `is_lead`).

| Role      | Can do |
|-----------|--------|
| `guest`   | Read, create issues and comments, edit the title and description of issues they reported (`issue.editOwn`). Reads are limited to their own requests (S6); creating is limited to their projects and to project, type, title and description (S14). |
| `viewer`  | Read, export, reports, save personal views. |
| `member`  | Viewer plus create and edit issues, comment, bulk edit, move cards, rank. |
| `lead`    | Member plus share views, delete issues, and manage sprints, projects and workflow of the projects they lead. |
| `admin`   | Lead everywhere, plus create projects, manage users and read the audit log. |

Demo sign-in: eight people, see README. Other seeded users cannot sign in. Seed (S7, S8, built 15 Dec): see README "Seed"; the history is replayed in time order (seed_history.go) and the demo fixtures are asserted by TestDemoScriptData.

## Screens (target: 14)

1. Sign in
2. Home (`/`, built S23, 17 Dec 2026; `/dashboard` is the old address): four tiles (my open issues,
   due this week, blocked, untriaged in my projects), each its own request with its own retry and a
   link to the list it counts (the numbers equal the totals of those lists; a lead's blocked tile
   counts the projects they lead); Assigned to me (eight rows by priority then due date); the
   burn-down of the current project's active sprint (no card without one); created against closed
   for 12 weeks; open issues by status category (a segment opens the list); a lead's My projects
   with health, days left and remaining against ideal. Server: `GET /api/dashboard/{tile}`
   (`mine`, `due`, `blocked`, `untriaged`, `burndown`, `created-closed`, `by-status`,
   `my-projects`). The old workload and by-type/priority charts of the first dashboard are gone
   (`GET /api/dashboard` stays).
2c. Flow and cycle time (`/reports/flow`, built E4, `report.read`): project and period, tiles
   (to do and in progress now, median and 85th percentile of the last 60 days), cumulative flow,
   a point per finished issue, the two percentiles week by week, and the aging issues in
   progress in a table that opens the issue.
2e. Calendar (`/calendar`, built E9, `report.read`): a read-only month over all projects or the
   chosen ones, with sprints, epics, releases and dated issues; a span opens a drawer with the way
   to its record.
2d. Trash (`/trash`, built E4, `trash.restore`): deleted issues of the projects the person sees,
   newest first, search, restore; delete for good with a confirmation (`user.manage`).
2b. Velocity (`/reports/velocity`, built S23, `report.read`): project and period (at most 24
   months), committed against completed points per closed sprint, a line of the rolling
   three-sprint velocity, the same rows in a table, server CSV (`GET /api/reports/velocity`,
   `/export.csv`).
3. All issues (`/issues`): `ServerList` with filter bar (project, type, priority, assignee,
   status category, due date, blocked, overdue; status, sprint and label for one project), pills
   Open / Assigned to me / Overdue, totals line from `/api/issues/summary`, `?parent=` tag, row
   actions Open (a link) and Assign to me, default sort Updated descending, the whole query in the
   address, bulk edit of ticked rows or all matching (a preview step says how many change and which
   are skipped and why, then Apply; Undo toast and Ctrl+Z; `s a p l` on a selection: status, assignee, priority, labels; the dialog has Add labels and Remove labels
   as names separated by commas), Delete in the bulk bar (a confirm dialog that holds the focus on Cancel,
   then an Undo toast: `set.delete`, which stands alone), row action
   Delete with Undo, CSV download link  [built, S11 (15 Dec 2026), S17 (16 Dec 2026)]

   Bulk rule (S17, 16 Dec 2026): bulk is no longer all or nothing. An issue that cannot take the
   change is skipped and reported (`skipped: [{reason, count, sampleKeys}]`); the rest change in
   one transaction. Body `{ target: { ids } | { matching, except }, set, dryRun }`; a top-level
   `ids` or `patch` is 422. At most 5 000 issues (422 `tooMany`, with the number in `matches`). `POST /api/issues/bulk/preview`
   is the query form (writes nothing); `POST /api/bulk/{id}/undo` restores the issues whose changed
   fields nobody touched since. Delete is soft (`deleted_at`); `POST /api/issues/{id}/restore`.
4. Issue detail: fields, parent epic and children, attachments (E5: at most 10 of 2 MB, `UploadQueue` and download links), comments (Markdown), activity history  [built, S12
   (16 Dec 2026): title, due date, status (machine and control), priority, assignee, estimate, sprint, epic
   and labels save at once through PATCH with merge, failed/Retry per field and the permission named when
   disabled; description editor with conflict view and diff, and `LeaveGuard` on an edited description (Main
   holds the guard: links, Back and Forward ask "Leave without saving?"); history on Timeline; watch; Undo
   toast; breadcrumbs; keys s a p e w m u [ ] and Ctrl+Z. S13 (16 Dec 2026): the comments are a
   `CommentThread` (replies one level deep, Edit and Delete on one's own comments, an admin may delete; a deleted
   comment keeps its place and replies; `@first.last` mentions; issue keys the reader may see are links that open
   without a page load; paged by 100 with Load more; the draft survives a failure and a 401 (for the same person, until the page is loaded again), one Idempotency-Key per
   unchanged draft); a Relations card (blocks, blocked by, duplicates, relates; the other issue is picked with a
   server search; a cycle is refused on the field; an end the person cannot see is only counted); the triage banner
   of an untriaged issue (Accept, Close as duplicate, Decline with a reason) and the badge "Duplicate of ...";
   an epic's children table with progress by points. Not built: resolving a comment (the server has no
   resolved state; `CommentThread.onResolve` is not wired). `ConflictResolver` for the full form is S14 (built); PUT, bulk and the board move (a PUT) now run the same
   transition check as PATCH (B19)]
5. Create issue / edit issue (`/issues/new`, `/issues/<KEY>/edit`)  [built, S14 (16 Dec 2026): `Klar.Form` in two columns (title, type, description; planning beside it), labels as a `MultiSelect` over the project's labels, status and start date, sprint and epic options reloaded when the project changes, 422 messages on their fields (`Spec.serverKey`), "Create and add another", `LeaveGuard` through Main, quick-create `Modal` on `c` (title and project), and on a 409 a `ConflictResolver` over base (the record as loaded), yours (the form) and theirs (`current` in the problem body, read with `Remote.extension`); "Apply resolved values" writes the choices into the form and saves on the new version. Two fast presses make one write (a submit is ignored while one is in flight, one Idempotency-Key per body). A 401 keeps the draft: Main stores it with the address and the form is filled again after sign-in. Labels are declared per language with `Spec.label`, so the error summary names fields in Norwegian. The full form needs `issue.edit`; a guest sees the request form (project, type, title, description) at `/issues/new` and the server refuses planning fields from a guest]
   Guests (S14): the navigation is "My requests" and Settings; `/` lands on their requests; a request is untriaged; creation is limited to projects the guest is a member of.
6. Board: Kanban by status for one project  [built, S18 (16 Dec 2026): scope switch (the active sprint, or all work in play: doing issues, planned work in an active or planned sprint, done issues of the last 14 days), assignee filter, columns by rank with at most 50 cards (`more` says how many are cut), done columns start collapsed, a Blocked mark on cards. A move is `POST /api/board/move` (`{ issue, version, status, before | after, override, reason }`): version check, strict transition, WIP, rank next to the neighbour; the card is moved at once and put back with the server's sentence when refused. WIP (plan 3): the count of a status is the triaged, non-deleted issues in the project's work in play (the active sprint when there is one); a member gets the limit on the column (`Kanban.withLimit`, the component refuses, `problemText`), a lead gets `allowOverLimit` and a 409 `wipLimitReached` opens a reason dialog; the override is audited as `board.override` with the reason. With a filter or the wider scope the server is the only guard. The issue page uses the same dialog (PATCH and PUT accept `override` and `reason`). The drawer of a card has the side fields, the description in a `ShowMore` cut at 6 lines and the last three comments each cut at 4. `POST /api/issues/{id}/rank` (`{ before | after }`) ranks with midpoints and rebalances at gaps under 2 without touching version or updated_at. Not built: `Alert.stale` on outside changes (the changes feed is S24). Lanes by assignee (E8): the switch "Lanes" divides the board into one `Accordion` section per person, each with its own `Kanban`; a lane has no component limit, so the server guards WIP there]
7b. Backlog and sprint planning  [built, S20 (16 Dec 2026). `/backlog` (current project, changed with the project `Select` on the page, no `P/` address yet): `Page/Backlog.elm`, one client `Table` over `GET /api/projects/<id>/backlog` (`prepareRows`, `virtual`, search, CSV, a group-by `SegmentedControl` for none / status / priority / assignee with the count and the point sum on each group row, row menu). `/sprints/<id>/plan` is `Page/Sprints/Plan.elm`: a `Splitter` with the unplanned backlog on the left (`Table`, selectable, search, "Add to sprint") and the sprint in rank order on the right (`Sortable` with move buttons; a drop calls `POST /api/issues/<id>/rank` with the neighbour `Rank.neighbour` picks), an estimate `Select` per issue, capacity per person (`NumberInput`, saved with `PUT /api/sprints/<id>/capacity`) against the points the person carries, an alert per person over capacity, the velocity hint, and an Undo for add and remove. The S2b tables are gone. Not built: Undo as a toast (an inline notice with a button), the Stat tiles of the page, the `P/backlog` address (decision 16 Dec 2026: `/backlog` until routes are project-scoped).]
7. Sprints: planned, active and closed  [built, S19 (16 Dec 2026). Built: the list (committed, completed as progress, a burndown trend per row), the report at `/sprints/<id>` (tiles committed, or planned before the start / completed / added after start / removed / remaining / days left while it runs, burndown against a dashed ideal line with weekends flat, the issues grouped "1 Completed", "2 Not completed", "3 Added after start", "4 Removed" from `sprint_issues` with footers and CSV, start `ConfirmDialog` that names commitment and capacity, close `Modal` that asks where open issues go: the backlog or a planned sprint of the project), the planning tables unchanged at `/sprints/<id>/plan`, the list is a `ServerList` of the current project (a project `Select` changes it; routes are not yet project-scoped, so it stays at `/sprints`), the sprint form is a `Modal` opened from "New sprint", a row menu and the plan page (`/sprints/new` and `/sprints/<id>/edit` are gone), `PUT /api/sprints/{id}` needs the sprint's `version` (422 without, 409 `conflict` when it moved; each edit adds one), and a ticker (every 10 minutes) writes the days that have ended, so a server that stays up over midnight keeps its burndown. "New sprint" suggests the next number, the period after the last sprint and its capacity (`GET /api/projects/{key}/next-sprint`, `sprint.manage`; a typed field is never replaced; 24 Dec 2026). Not built: the `P/sprints` address. A closed sprint offers no write control and its report reads frozen points (`points_at_end`).]
7b. Sprint report, print (`/print/sprint/<id>`, screen 26)  [built, S19: no shell, light mode whatever the setting, header, a description list of the numbers, the burndown with its data table (`Chart.showTable`), the grouped table; the button calls the `printPage` port; `public/print.css` holds `@page`, `.print-hide`, `.print-row`. The report's Print button opens it in the same tab (`Link` has no new-tab option)]
8b. Releases  [built, E3 (24 Dec 2026). `/projects/KEY/releases` (state, issues done, dates; "New release" for the project's lead and an admin), `/releases/ID` (numbers, notes in Markdown, issues grouped by status; the edit form has "Draft from issues"; "Mark released" asks where open issues go: another planned release or none), `/print/release/ID`. A release that is out is read-only and takes no issues. An issue's release is set on its page or in its form; `release` is a filter of All issues when one project is named. A customer sees none of it]
8. Roadmap  [built, E1 (24 Dec 2026). `/projects/KEY/roadmap`: the epics grouped by the quarter of their due date (no date last), outlook, points done, projected finish, slip; a row opens to its issues; the due date is edited in place by those with `issue.edit`. `/projects/KEY/roadmap/schedule`: a read-only month with epics and sprints as spans, a drawer per span. `g r` opens it. Projection rule: points of the epic's own children closed in 42 days over 30 working days; an open or closed child without an estimate counts as the project's median; "Stalled" is open work with nothing closed; "At risk" is a projection after the due date and makes an on-track project at risk]
7c. Triage queue  [built, E2 (24 Dec 2026). `/triage` (needs `issue.edit`): a `WorkQueue` of the open untriaged issues in the person's
   projects, oldest first, eight at a time. The pane shows the description, saves priority, assignee and labels at once, and lists possible
   duplicates. Accept, close as duplicate and decline (with a reason) take the issue out and move on to the next. Keys: 1-4, a, l, Enter, d, x]
7d. Import issues  [built, E6 (24 Dec 2026). `/import` (needs `issue.import`: leads and administrators; `g m`): a `Stepper` of four steps.
   File: the project and a CSV file (comma, semicolon or tab; at most 1 MB and 2 000 rows). Columns: which column fills title, description,
   type, priority, status, points, assignee, labels, start and due; names in English, Norwegian and from Jira are recognised, only the title
   is required. Review: every row in a `DataGrid`; a value that cannot be read keeps its text and is marked, a row can be corrected or
   removed, and a title the project already has is pointed out, not refused. "Send the issues to triage" makes them untriaged. Done: how
   many, and the keys. All rows are made or none; the server checks every row again and answers with the cell. An import can be used once
   and only by the person who read the file. Not imported: parent, sprint, release, comments. WIP limits are not checked for new issues,
   here or in the issue form, and an import notifies nobody. Leaving with corrections asks first]
9. Projects: list, overview and settings  [built, S21 (17 Dec 2026). `/projects` is a `CardList` (lead, health badge, open / all issues with `Progress`, `Avatar.group` of the first five people) with a `SearchInput` and a `SegmentedControl` active / archived. A project is addressed by its key: `/projects/WEB` is the overview (`Page/Project.elm`: five `Stat`s from `GET /api/projects/{key}/overview`, a created-versus-closed `Chart.lineRemote` of the last 30 days with its table, a health `Alert`, the description as Markdown, the members, the latest activity from `GET /api/projects/{key}/activity`), `/projects/WEB/settings`, `/settings/members` and `/settings/labels` are `Page/ProjectSettings.elm` (tabs are routes, `Page/Projects/Nav.elm`). General is a `Form` (name, description, lead, visibility) plus Archive, a `ConfirmDialog` with `typeToConfirm` = the key (an active sprint answers 409 `sprintActive`). Members: add by `Select`, Remove per row; the lead stays (422), a person with open issues needs "Unassign and remove" (409 `memberHasIssues`, then `unassign: true`); a deactivated member is marked. Labels: add with a colour `Select.withColor`, rename in the row, delete (a label on issues is deleted with `?force=1`, 409 `labelInUse` without). An archived project shows a banner, every write answers 409 `projectArchived` (issues with their comments, files, relations and triage, restore and delete for good, sprints, releases, workflow, members, labels, project edits; only watching an issue still works, and a bulk change skips its issues) and Unarchive reopens it. A lead of another project, and anyone without `project.manage`, gets the No access page on settings. `/projects/1`, `/projects/1/edit` and lower-case keys are Not found. `/projects/new` is the S22 wizard (item 9b). Tabs are `Tabs.links` since S22 (no tab state), cards link with `CardList.href`. Health (plan 5.6): off track for an overdue open epic or an active sprint over 25 % above its ideal line with under 3 working days left; at risk 10-25 % above. Not built: `Transfer` for members (a list with Add and Remove), `Timeline.viewRemote` with `loadMore` for the activity (a list of the newest 8), `InlineEdit` for label names (a row editor), the project `version` and 409 on the general form (the server has none yet), "marked on their issues" for a deactivated assignee on the issue page, `P/backlog` and `P/sprints` addresses]
9b. New project wizard and workflow editor  [built, S22 (17 Dec 2026). `/projects/new` (`Page/ProjectNew.elm`, recipe 5): steps Basics (key with a "key is taken" check while typing through `GET /api/projects/key-free` + `Form.awaiting`/`answered`, name, description, visibility as a segmented control), Workflow (the three templates of `GET /api/workflow-templates` as `Form.radio` with descriptions, the chosen one previewed as a `StateMachine`, names in the request's language), Members (`Form.transfer`, lead `Select`), Review (a `DescriptionList` with an Edit per row, `Form.goTo`). `POST /api/projects` takes `template` (scrum, kanban, simple; default simple) and `members`; statuses, limits and transition names come from the template in the creator's language. `/projects/<KEY>/workflow` (`Page/WorkflowEdit.elm`, screen 18): statuses in a `Sortable` (move buttons), the selected status (name, category, WIP limit as `NumberInput`, initial mark, and in strict mode where it can go: a checkbox per target with the transition's name), the live `StateMachine` diagram; a `Menubar` (Workflow: save, discard, reset to template; Edit: undo, redo with the step labels, add and remove status; View: diagram, strict, free) and `History.controls`. Pure steps and the rules in `src/Workflow.elm` (elm-test `WorkflowEditTest`). Save sends the whole workflow with the project `version` and a `remap`; a removed status that holds issues opens the remap `Modal` (a `Radio` per status); 409 `conflict` reloads the other lead's version and keeps the edits in the undo history; the `LeaveGuard` holds unsaved edits. `PUT /api/projects/{id}/workflow` checks every rule of plan 5.2 (one initial, a todo and a done, 2-12 statuses, unique keys, transition names unique per source, no limit on done, limits 1-50, reachability in strict mode, a remap for every removed status in use), moves the issues through `writeIssueFields` and bumps the version. Viewer and leads of other projects: No access. Deviation: the targets of a status are checkboxes, not a `MultiSelect` (each target needs its own name field beside it)]
10. Saved views
11. Search and command palette (search issues, projects, people and, on the search page, comments (E7); run commands)
12. Activity feed (workspace-wide history)
13. Administration (admin)  [built, S25 (17 Dec 2026). Three routes under Administration in the navigation (the section is drawn only for a person with user.manage or audit.read): `/admin/users` (`Page/Users.elm`: paged table with role filter and search, a Switch for can-sign-in, a modal to create and edit, a confirmation before deactivating that names the open issues and offers to unassign them; `GET /api/admin/users`, `POST /api/users`, `PUT /api/users/{id}` with `{ name, title, role, active, unassign, version }`; refused with 409 `lastAdmin` or `self`; a new person gets no password), `/admin/roles` (`Page/Roles.elm`: read-only `PermissionMatrix.viewRemote` over `GET /api/roles`, readable with role.read) and `/admin/audit` (`Page/Audit.elm`: filters entity, action, period from/to and text; a row opens a drawer with `AuditLog`, the changed fields and a `JsonViewer` of the detail; `GET /api/audit/export.csv` with the same filters; the sentence of a row is stored in English and shown, searched and exported in the reader's language, `server/audit_text.go`). Edit handlers (issue PUT/PATCH, board move, project update, users) write `detail.changes = { field: { from, to } }`. Without the permission the page shows the forbidden page naming it. Not built: the user filter of the audit list, `ServerList` (plain `Table.server` as Logs does), Roles editing]
14. Settings: appearance, profile, notifications, shortcuts  [built, S24 (17 Dec 2026). `Tabs.links` over four addresses: `/settings` (language, mode, density, `Page/Settings.elm`), `/settings/profile` (name, title, colour; `GET/PUT /api/profile` with the `version` that was read, 409 `conflict` reloads the newest and keeps what was typed), `/settings/notifications` (a `Switch` for each kind: assigned, mention, comment, change, blocker, sprint; `GET/PUT /api/notification-settings`, a missing row means on) and `/settings/shortcuts` (the one list of `Shortcuts.all` with `Kbd`), all in `Page/Account.elm`. Deviation: the profile is plain `TextInput`s with the server's field messages, not a `Klar.Form`]
14b. Inbox and live updates  [built, S24 (17 Dec 2026). `/inbox` (`Page/Inbox.elm`) and the bell in the header share `Live.elm`: `GET /api/notifications` answers one item for each issue (newest sentence, unread rows, up to three actor names), `POST /api/notifications/read` and `/dismiss` take `{ issues }`, `{ ids }` (rows without an issue) or `{ all: true }`. The bell is an icon button inside an always-drawn `Indicator.count` (`bell-unread`, `aria-describedby`) that opens a `Popover` with `NotificationCenter`; the Inbox entry in the navigation shows the same number. `GET /api/changes?since=<audit id>` answers `{ latest, entities, unread }` (the caller's own writes are left out of `entities`); Main polls it every 10 s while the tab is visible and the Live mark (`#live-mark`) pauses it. A change refreshes the list, My issues, Home and the logs in place (`ServerList.refresh`, `RetryAll`, `Reload`: old rows stay, focus and drafts stay); the board, an issue, a form and the other pages show a notice with Refresh (`stale`). A new mention shows a notice at the top. `--simulate` and `--simulate-interval` (default 8 s) start `ticker.go`: one event for each tick (comment, status move by a non-demo assignee that respects WIP and strict workflows, assignment, a guest's request, an accept of such a request), written as System in the audit with the key `sim-<audit id>`; it spares the demo fixtures, planned sprints, WEB's review column, epics, issues a real session changed in the last ten minutes and the demo people's issues, and notifies only for mention and assignment, a person at most once in 90 seconds]

Client layout (S10, 15 Dec 2026): `Main.elm` holds flags, session, shell and dispatch; one
module per screen under `Page/`; `Route.elm` holds the addresses (and the targets of the
projects and sprints screens); `Context.elm` is what every page gets; the texts are split
into `Copy.elm`, `Copy/Project.elm` and `Copy/Sprint.elm`.

## Data model

- `workspaces`, `users` (role of five, title, colour, version, deactivated_at, password hash), `meta` (migration 5)
- `projects` (key such as `WEB`, lead, counter for issue numbers)
- `workflow_statuses` per project (key, name, category todo/doing/done, position)
- `sprints` (project, state planned/active/closed, start, end, capacity in points)
- `labels` and `issue_labels`
- `issues` (project, number, type epic/story/task/bug, title, description, status,
  priority low/medium/high/urgent, estimate points, assignee, reporter, sprint, parent epic,
  start and due date, version)
- `comments`, `activity` (field-level history of each issue, the largest table with issues)
- `saved_views` (a name and a stored filter, personal or shared)
- `klar_audit` (klar-go: every write, with the request method and path in `detail`; copied from `audit_log` by migration 11)
- `klar_idempotency` and `klar_sessions` (klar-go; copied from `idempotency` and `sessions` by migration 11)
- `klar_preferences` (klar-go: one JSON object per user; copied from `preferences` by migration 16)

Domain rules: an issue number is unique per project; a parent must be an epic of the same
project; an epic has no parent and cannot be closed while a child is open; a sprint must be
planned or active and belong to the issue's project; only one sprint per project is active;
estimate is 0 to 100 points; status must exist in the project's workflow.

## API conventions

JSON under `/api` (14 Dec 2026: was `/api/v1`). Cookie session (`tracker_session`, HttpOnly,
SameSite Strict, 12 hours, expired rows deleted at sign-in); a write with an `Origin` that is not this server is 403, and a body that is not JSON is 415. Every POST, PUT and DELETE (except sign-in and
sign-out) needs `Idempotency-Key`; a repeat returns the stored response with
`Idempotent-Replay: true` (the demo switch `POST /api/demo-session`, only with `--demo`, takes no key), the same key with another body is a 422. A write with a new key that asks for what is so already changes nothing: no audit row, no new version. Lists take `page`,
`pageSize`, `sort`, `dir` and filters, and answer `{items, total, page, pageSize}`.
Errors are `{code, message, fields}` with camelCase codes and a message per field name (422
`validation`, 409 `conflict` with the current record, 403 `forbidden`, 404 `notFound`). Lists answer
422 for an unknown sort key, parameter or filter value. Moments in JSON are Unix milliseconds
(15 Dec 2026, S9); the issue list filters and sort keys are those of the plan's section 6, and
`GET /api/issues/summary` takes the same filters.

## Main journeys

1. A member signs in, opens the backlog, filters on "my open bugs", sorts by priority,
   opens an issue, changes status and comments.
2. A member creates an issue with a missing title and sees the server's field error, fixes
   it and saves; a retry with the same key creates only one issue.
3. A member selects 30 issues and moves them to a sprint in one bulk edit.
4. An admin plans a sprint, starts it, watches the board and closes it.
5. A viewer reads the dashboard and the roadmap, and cannot change anything.
6. Anyone presses Ctrl+K, types an issue key and jumps to it, all without the mouse.
