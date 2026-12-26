# Tracker: build plan

Plan task TB12, directory `apps/tracker`, port 8805, cookie `tracker_session`, theme
`Theme.indigo` (INDEX 4.1's table of one theme per app; the committed client already
sets it). Written 14 Dec 2026 and revised the same night after two reviews and the
cross-app review (`INDEX.md`), against the tree `elm-klar-auto-b` at `e2d7892` (track
A's `autobuild` is merged: `Settings.encodePreferences`, `Rule.valuesOf`,
`Date.posixFromIso`, RECIPES recipes 10 and 11 and `ai/icons.md` are all there; so are
`Klar.ShowMore` and `Klar.Indicator`, which section 3 of `KLAR-CAPABILITIES.md` still
lists as missing: read `ai/modules/Klar.ShowMore.md` and `Klar.Indicator.md`). Read
`COMMON.md` and `KLAR-CAPABILITIES.md` (same folder) first: this plan follows both and
states only what is specific to Tracker or differs. "COMMON 1.12" and "recipe 11" point
there and to `website/RECIPES.md`; "INDEX 5.4" points to `INDEX.md`. A lane takes one
slice from section 10 and ticks it as COMMON 3.5 says.

Where this plan differs from the orchestrator's brief or from COMMON, and why:

- `Klar.Kanban` has no drag gesture and no swimlanes. Cards move through the "Move to..."
  panel and the keys. Lanes are an extension slice (E8), one `Kanban` per lane.
- `Klar.Timeline` is a vertical event history, not a roadmap. The roadmap (extension E1)
  is a client `Table` plus a read-only `TimeGrid.month` with epics as all-day spans.
- The browser file is `scripts/browser.test.mjs` (COMMON 1.1), not `tracker-browser.test.mjs`.
- Slice size is COMMON 2.1's: 800-1 500 changed lines and 2-3 finished screens per lane-run.
- The small seed has up to 2 000 activity rows, not COMMON 1.4's 600: a replayed history
  of 300 issues cannot be shorter and still feed burndowns (section 3, numbers stated).
- `CommentThread.comment` takes the body as a `String` and draws the Markdown itself, so
  `Klar.ShowMore` cannot cut a long comment inside the thread. `ShowMore` is used where
  the application draws the text: the description and the last three comments in the
  board's issue drawer (S18). The thread request is in section 8.
- The plan has a core of 26 slices (S3-S28) and an extension tier (E1-E9). Everything in
  sections 1-9 is marked core or with its extension slice. The core alone is a whole
  product and meets section 11; the extensions are taken in the order of section 10
  only after the core, with the triage queue (E2) and import (E6) last, because
  Helpdesk and Fleet are the apps that show those two in depth (INDEX 3.1, 3.3).

## 0. State today

Committed in `apps/tracker`, measured at `e2d7892`. Two commits: `6899087` (S1 and S2)
and `e2d7892` (run B3, the old two-line task "S3 detail + create/edit forms" from
`PLAN.md`; this plan calls it S2b). S2b was written on the old contract (`/api/v1`,
three roles, numeric project ids in addresses, a plain `Table` with filters beside it),
has compiled and passed klar-lint, and has never been driven in a browser.

| Measure | Value |
|---|---|
| Go, `server/*.go` | 4 269 lines, of which `server_test.go` 673; 18 `func Test` |
| Go files over 600 lines | `issues.go` 1 004, `projects.go` 842, `server_test.go` 673 |
| Elm, `src/` | 5 340 lines: `Main.elm` 1 554, `Copy.elm` 948, `Api.elm` 447, `Page/Sprints.elm` 934, `Page/IssueForm.elm` 625, `Page/Projects.elm` 530, `Page/BulkEdit.elm` 302 |
| Elm modules over 800 lines | `Main.elm`, `Copy.elm`, `Page/Sprints.elm` |
| Client routes | sign-in; `/` and `/issues` (backlog); `/issues/new`, `/issues/<key>`, `/issues/<key>/edit`; `/projects`, `/projects/new`, `/projects/<id>`, `/projects/<id>/edit`; `/sprints`, `/sprints/new`, `/sprints/<id>`, `/sprints/<id>/edit`; `/settings`; not found |
| Server | 4 migrations (17 tables), seed of 12 000 issues anchored at 2026-12-07 without replayed history, 3 roles by rank, cookie session with hashed token, Idempotency-Key per user, audit on every write, issue list with filters, bulk update, comments, activity, sprints start/close, projects, workflow statuses, labels, saved views, dashboard, board, roadmap, search and audit endpoints under `/api/v1`; preferences store `mode` (still read `theme`) and accept density `normal` |
| Tests | Go only; no browser file, no elm-test (`elm.json` has empty test dependencies), no `scripts/server.mjs`, no `perf.mjs`; `package.json` has `build`, `start`, `test`, `verify` only |
| Theme | `Settings.withTheme Theme.indigo` in `Main.elm` |

What S2b built, and what happens to each piece. "Port" means: the slice named keeps the
module and its tested parts and changes it to this plan's contract and screen; nothing
is deleted without its replacement landing in the same slice.

| S2b piece | What it is today | Slice | Kept | Changed |
|---|---|---|---|---|
| Issue page (in `Main.elm`) | fields in a `DescriptionList`, a status `Select` that saves with PUT, comments as `Markdown` with a `TextArea`, history as a list | S10 moves it to `Page/Issue.elm`; S12 ports it | the status `Select` as the side control, the comment draft's `Api.KeyBook`, the generation number against stale answers | saves go through PATCH with merge and undo; history becomes a `Timeline`; S13 replaces the comment list and `TextArea` by `CommentThread` |
| `Page/IssueForm.elm` (625) | new and edit as routes on `Klar.Form`; 422 on the fields; a 409 shows a warning `Alert`; labels as a free `TagInput`; sprint and epic options reloaded by hand when the project changes | S14 | the `Form` declaration (`Fields`, `Values`), `Api.KeyBook`, the 422 mapping to `Submission.Rejected`, the dependent reload | two columns; labels become a `MultiSelect` of the project's labels; the 409 `Alert` becomes `ConflictResolver`; status, start date, "Create and add another", `LeaveGuard`, quick-create; the spec is built per locale |
| `Page/BulkEdit.elm` (302) | a `Modal` that sends `{ ids, patch }` for the ticked rows of one page | S11 keeps it wired to the new list; S17 ports it | the modal and its field `Select`s | body becomes `{ target, set, dryRun }`; a preview step; "all matching"; Undo |
| `Page/Sprints.elm` (934) | all sprints in a client `Table`; a detail page with two tables to add and remove issues; start and close behind `ConfirmDialog`; create and edit as routes | S19; the planning half in S20 | the sprint `Form` declaration and `fill`, the start and close dialogs, the overlay hand-over to the shell | the list moves to `P/sprints` on `ServerList`; the detail becomes the report; the form moves into a `Modal`; the two tables move unchanged to `Page/SprintPlan.elm` at `/sprints/<id>/plan` and S20 rebuilds that page |
| `Page/Projects.elm` (530) | list as a `Table`, detail, create and edit forms, by numeric id | S21; the create form in S22 | the edit `Form` declaration (it becomes the General tab of project settings) | the list becomes a `CardList`; addresses use the key (`/projects/WEB`); the detail becomes the overview with tabs; S22 replaces the create form by the wizard |
| `Api.elm` (447), `Copy.elm` (948) | one request function with the `/api/v1/` prefix in one place; texts as functions per language | S4 (prefix, codes, permissions); S9 (moments, list parameters); S10 (split) | `Api.KeyBook`, the request function | `Copy.elm` is split by area in S10 |
| `TestSprintPlanningScreen` | moves issues into a planned sprint with the bulk route and back | S3 keeps it; S9 and S17 update its request | the assertions | `open=1` becomes `category=open` (S9); `{ ids, patch }` becomes `{ target, set }` (S17) |

S2b's FINDINGS entries 7-14 stay in `FINDINGS.md`; the slices above strike the ones
they resolve (2 and 11 by S11 and S17) and say so in their report.

What is kept from `SPEC.md`: the company (Northwind Labs), the four issue types, the four
priorities, points 0-100, the epic rules, one active sprint per project, the journeys,
and the "[built, S3]" marks S2b wrote (S3 of this plan rewrites them as "S2b").
Changed: 3 roles by rank become 5 roles with 24 named permissions (section 2); 14 screens
become 25 core screens and 7 extension screens (section 4); `/api/v1` becomes `/api` and
the `X-Tracker-Request` header (`src/Api.elm`, `server/http.go` line 26) is replaced by
COMMON 1.16's Origin check; error codes become camelCase; the seed becomes relative to
`today`, has two sizes, a replayed history and 30 000 issues; moments in JSON become Unix
milliseconds; bulk edit changes from all-or-nothing to "apply the valid ones and report
the rest" (5.5). Dropped: nothing. Added: workflow transitions and WIP limits, ranking,
relations, watchers and notifications, sprint membership history, daily snapshots,
triage, soft delete, field-level merge, undo. Each slice that changes a decision updates
`SPEC.md` with the date (COMMON 3.4).

Existing conformance debts are the tracker column of COMMON section 7. S3-S5 pay them.

Reconciled in run B5 (14 Dec): run B4 committed 3561d36 after `defc261`, from the old plan: a Kanban board with version-checked moves, dashboard charts with a sprint burn-down endpoint, an audit log and an activity feed. S3 splits the server with these in it; the board, dashboard, audit and activity slices port or replace them.

## 1. Product

Tracker is the issue tracker of Northwind Labs, a fictional Norwegian software company of
about 90 people with 12 projects: WEB (web platform), API (public API), MOB (mobile app),
INF (infrastructure), DAT (data), DSN (design system), BIL (billing), SEC (security),
SUP (customer requests, with guests from three customer companies), INT (internal tools),
LAB (a private research project) and LEG (an archived legacy portal). Teams plan two-week
sprints, pull work across a board, triage incoming requests and bugs, and watch the
numbers of each sprint.

Measured against Linear, Jira, GitHub Projects and Height. What those do well and Tracker
must also do:

1. Speed by keyboard: every action on an issue has a key, a command-palette entry and a
   menu entry, and none needs a page load (Linear).
2. An issue list that stays usable at tens of thousands of rows: rule filters including
   "is not", saved and shared views, bulk edit over "all matching" with a preview of what
   will and will not change (Jira, Height).
3. Workflows per project with allowed transitions, so "Done" cannot be reached from
   "Backlog" by accident (Jira).
4. Sprints with honest numbers: commitment frozen at start, scope added later shown
   separately, burndown per day, carry-over at close, velocity from history, and a report
   that does not change after the sprint is closed (Jira).
5. A board with WIP limits that push back, and an audited override for the lead.
6. Relations: blocks, duplicates, parent epic; a blocked issue says so everywhere.
7. Edits that never lose work: optimistic, merged per field, undoable, with a readable
   history of who changed what, including a diff of a changed description (Linear).
8. One notification per issue, not per event, and only for what one watches; incoming
   requests wait for triage and stay off the board until accepted (Linear).

Five-minute demo script. Every record it names is a seed fixture (section 3, "Demo
fixtures"), asserted by the Go test `TestDemoScriptData` and never touched by the ticker.
Steps 1-10 use core slices only.

1. Sign in as Mia (member). Home shows her open issues, the burndown of WEB's active
   sprint (WEB is her current project) and exactly two unread notifications on the bell.
   The "Live" mark ticks as the simulated company works.
2. Press `g` `i`: all issues, 30 000 rows. Pick the saved view "My open WEB bugs" (six
   rows or more), add the chip "Label is customer" (three rows), remove it again, sort by
   priority. The address carries the filter.
3. Select all matching, choose bulk "Sprint: active sprint". The preview says "3 will
   change, 3 are already there". Apply. Toast with Undo. Press Ctrl+Z: undone.
4. Press Enter on `WEB-311` (in "To do"). Edit the title in place, press `s` and pick
   "Start work" (only allowed transitions are offered; the diagram shows where it can go
   next). Write a comment that mentions `WEB-12`; it becomes a link. Add "blocked by
   API-87": the Blocked alert appears.
5. In a second window Ola changes the same issue's priority: Mia's next title edit is
   merged without a conflict. Both edit the description: Mia gets the conflict view with
   a line diff, picks, saves.
6. Press `g` `b`: the board of WEB. Move a card to "In review": the column holds 5 of 5
   and the board refuses with the reason.
7. Sign in as Ivar (lead of WEB and API). On the same board the same move asks "In
   review is at its limit of 5. Move anyway?" with a reason; the override is in the audit
   log. Open API, Sprints: the sprint that closed on the last working day shows its
   commitment, what was added after the start and what was carried over; print it. Open
   planning for the next API sprint: rank with keys, set a missing estimate in the row,
   one person is over capacity, the velocity of the last three sprints is the suggested
   commitment. Start the sprint.
8. Open WEB, Workflow: add a status "QA" between review and done, add the two
   transitions, undo, redo, save. The diagram on every WEB issue has the new state.
9. Ctrl+K, type `WEB-12`, Enter: jumps there. Ctrl+K, `assign ola`, Enter: assigned.
10. Sign in as Vera (viewer): everything readable, nothing editable, each disabled
    control says which permission it needs. Switch to Norwegian and dark; reload; still so.
    Sign in as Gus (guest of Fjordbank): he sees his own five requests and nothing else.

## 2. Roles and permissions

Five workspace roles as sets of named permissions (COMMON 1.6). Demo passwords follow
`tracker-<role>-<n>` and replace the current `*-demo-pass`.

| User | Email | Role | Notes |
|---|---|---|---|
| Ada Nilsen | ada@northwind.test | admin | workspace administrator |
| Ivar Berg | ivar@northwind.test | lead | lead of WEB and API |
| Tora Lund | tora@northwind.test | lead | lead of MOB and LAB (the private project) |
| Mia Dahl | mia@northwind.test | member | on WEB, API, DSN |
| Ola Haugen | ola@northwind.test | member | on WEB, MOB |
| Vera Moen | vera@northwind.test | viewer | read-only |
| Gus Fjeld | gus@fjordbank.test | guest | customer contact, member of SUP |
| Hanne Vik | hanne@nordkraft.test | guest | another customer's contact, member of SUP |
| Liam Aasen | liam@bergenmedia.test | guest (no password) | third customer; seeded reporter only |
| System | system@northwind.test | (no sign-in) | actor of the ticker's bookkeeping rows |

Eight demo users can sign in. Only they have a password hash (COMMON 1.4).

| Permission | guest | viewer | member | lead | admin |
|---|---|---|---|---|---|
| `issue.read` (within what is visible, below) | x | x | x | x | x |
| `issue.create`, `issue.comment` | x | | x | x | x |
| `issue.editOwn` (title and description of issues one reported) | x | | | | |
| `issue.edit` | | | x | x | x |
| `issue.bulk`, `board.move`, `issue.rank` | | | x | x | x |
| `issue.export`, `report.read`, `view.save` | | x | x | x | x |
| `view.share`, `issue.import`, `issue.delete`, `trash.restore` | | | | x | x |
| `sprint.manage`, `release.manage` | | | | own projects | x |
| `project.manage`, `workflow.manage`, `board.override` | | | | own projects | x |
| `project.create`, `user.manage`, `audit.read` | | | | | x |
| `role.read` | | x | x | x | x |

24 permission names (`issue.import`, `trash.restore` and `release.manage` guard extension
routes only, but are in the table from S4 so the matrix does not change later). A route
names one permission or a short list of alternatives; `PATCH /api/issues/{id}` is the
one route registered with a list (`issue.edit` or `issue.editOwn`).

Per-record rules, checked in the handler through two helpers in `visibility.go`:

- Project visibility, `c.visibleProjects()`: a project is `workspace` or `private`. A
  private project and its issues exist only for its members and admins (404 otherwise).
  Every project list, picker, search and report uses this helper.
- Issue visibility, `c.issueScope(alias)`: returns an SQL condition and arguments that
  every issue query adds. For everyone but guests it is `project IN (visible projects)`.
  For a guest it is `project IN (projects the guest is a member of) AND (reporter = me OR
  the guest watches the issue)`. A guest therefore never sees another customer's request,
  although both are in SUP. Guests get no activity feed, no report, and `GET /api/users`
  answers them only the people on their own issues. Comments have no "internal" kind: a
  guest reads every comment on an issue they can see (said in the README).
- A link whose other end is not visible to the caller is answered as `{ hidden: true }`
  and drawn as "1 issue you cannot see".
- "own projects": a lead's manage permissions hold only where
  `project_members.is_lead = 1` for that user; elsewhere 403.
- `issue.editOwn`: with only this permission the PATCH handler requires
  `reporter = caller` and the keys of `set` within `title`, `description`; else 403.
  Guests cannot change status, priority, links or use the full form (those routes need
  `issue.edit`, which `TestEveryWriteNeedsItsPermission` proves from the route table).
- A deactivated user keeps authorship, cannot sign in, cannot be assigned, is drawn with
  a muted avatar and "(deactivated)", and is left out of assignee pickers.

Forbidden in the client: navigation entries the role cannot use are not built; a write
control is drawn disabled with a `Tooltip` naming the permission ("Needs sprint.manage");
a forbidden address shows `StatusPage.forbidden` inside the shell with the permission name;
an invisible project's or issue's address shows the Not found page. `GET /api/session`
returns `permissions`, `leadOf: [projectId]` and `currentProject` (section 4, Navigation).

## 3. Domain model

Naming follows the existing schema: foreign key columns are named after the table
(`project`, `user`, `issue`), not `_id`. Times are UTC RFC 3339 text, dates `YYYY-MM-DD`,
empty string for "none" where the existing columns do so. Migrations 1-4 are committed
and never edited. New migrations, each added by the slice named:

| No | Slice | Content |
|---|---|---|
| 5 | S4 | `users`: add `title`, `color`, `version`, `deactivated_at`; replace `role` (add `access`, copy with `developer` to `member`, `DROP COLUMN role`, `RENAME COLUMN access TO role`; if the drop fails keep `access` and say so in FINDINGS). `preferences`: add `json TEXT NOT NULL DEFAULT '{}'`, filled from the three columns with `theme` as `mode`. `ALTER TABLE audit RENAME TO audit_log`; add `user_name`, `detail`. Table `meta(key PRIMARY KEY, value)` |
| 6 | S5 | Password format: `UPDATE users SET password_hash = 'pbkdf2$20000$' || salt || '$' || password_hash WHERE password_hash <> ''` (the `salt` column stays, unused) |
| 7 | S6 | `projects`: add `visibility` (backfill `workspace`), `template` (`simple`), `workflow_mode` (`free`), `color`, `version`. `project_members`: add `is_lead` (backfill 1 where `projects.lead` = user). `workflow_statuses`: add `wip_limit` (NULL), `resolution` (`done` for done-category rows, else `''`), `is_initial` (1 on the lowest `position` per project). Table `workflow_transitions`. `users`: add `current_project` |
| 8 | S6 | First `CREATE TABLE releases`. Then `DROP INDEX` for the five old issue indexes of migration 2 (`issues_project_status`, `issues_assignee`, `issues_sprint`, `issues_parent`, `issues_updated`). `issues`: add `rank` (backfill `id * 1024`), `resolution` (backfill `done` where the status is done-category), `has_estimate` (backfill `estimate > 0`), `triaged_at` (backfill `created_at`), `started_at`, `closed_at` (backfill `updated_at` where done), `deleted_at`, `deleted_by`, `release`, `comment_count` (backfill by count). The partial indexes below, each named with the suffix `_live`. `comments`: add `parent`, `edited_at`, `deleted_at`, `version`. `activity`: add `version_after`, `bulk_op` |
| 9 | S6 | Tables `issue_links`, `watchers`, `sprint_issues`, `sprint_days`, `project_days`, `sprint_capacity` (the four with an `issue` column: `ON DELETE CASCADE`); `sprints`: add `version`, `started_at`, `closed_at`, `committed_points`, `committed_issues`, `completed_points` |
| 10 | S6 | Tables `notifications`, `notification_settings`, `bulk_ops`; `saved_views`: drop `filters`, add `scope`, `json`, `position`, `version` |
| 11+ | E3-E7 | `attachments` (E5), `imports` (E6), FTS tables (E7): each extension slice adds its own migration at the end |

Tables after migration 10 (key columns only; every editable table has `version`):

| Table | Key columns | Notes |
|---|---|---|
| `workspaces` | id, name | one row; zone `Europe/Oslo` kept in `meta` |
| `users` | id, email UNIQUE, name, role, title, color, active, password_hash, current_project, version | 90 rows |
| `sessions`, `preferences`, `idempotency`, `audit_log`, `schema_migrations`, `meta` | COMMON 1.5, 1.8, 1.9, 1.14 | `audit_log` seeded for the last 60 days |
| `projects` | id, key UNIQUE (2-5 capitals), name, description, lead, next_number, visibility, template, workflow_mode, archived, version | 12 rows |
| `project_members` | (project, user) PK, is_lead | |
| `workflow_statuses` | (project, key) PK, name, category `todo`/`doing`/`done`, position, wip_limit, resolution (default resolution of a done status: `done` or `wontfix`; `''` otherwise), is_initial | 3-7 per project, at most 12; no `wip_limit` on a done status; `wip_limit` 1-50 |
| `workflow_transitions` | (project, from_status, to_status) PK, name, position | name unique per (project, from_status): `Klar.StateMachine.transition` needs one match per event |
| `sprints` | id, project, name, goal, state, start_date, end_date, capacity, started_at, closed_at, committed_points, committed_issues, completed_points, version | about 330 rows; unique index one active per project (exists) |
| `sprint_issues` | (sprint, issue) PK, added_at, removed_at (`''`), committed (1 = present at start), outcome (`''`, `completed`, `carried`, `removed`), points_at_start, points_at_end; index on issue | membership over time; frozen by close; about 7 000 rows |
| `sprint_capacity` | (sprint, user) PK, points | per-person capacity |
| `sprint_days` | (sprint, day) PK, remaining, completed, scope, open_issues | one row per finished sprint day; today's point is computed on read |
| `project_days` | (project, day) PK, todo, doing, done, created, closed | 12 x 730 rows; feeds created-versus-closed and (E4) cumulative flow |
| `labels`, `issue_labels` | as now | 10 labels per project; 60 000 issue_labels |
| `releases` | id, project, name, state `planned`/`released`/`archived`, target_date, released_at, notes, version | 100 seeded rows; no screen and no field in the client until E3 |
| `issues` | id, project, number, UNIQUE(project, number), type, title, description, status, priority 1-4, estimate, has_estimate, assignee, reporter, sprint, parent, release, rank, resolution, start_date, due_date, triaged_at, started_at, closed_at, deleted_at, deleted_by, comment_count, version, created_at, updated_at | 30 000 rows |
| `issue_links` | id, source, target, kind `blocks`/`duplicates`/`relates`, created_by, created_at, UNIQUE(source, target, kind); index on target | 5 000 rows |
| `watchers` | (issue, user) PK; index on user | 70 000 rows |
| `comments` | id, issue, author, parent, body, created_at, edited_at, deleted_at, version | 45 000 rows |
| `activity` | id, issue, actor, kind, field, old_value, new_value, at, version_after, bulk_op | 180 000 rows, the largest table; text values cut at 20 000 characters |
| `saved_views` | id, user, project, scope (`issues`, `my`), name, json (`SavedViews.encode`), shared, position, version | |
| `notifications` | id, user, kind, issue, actor, title, body, at, read_at, dismissed_at; indexes (user, id), (user, issue) | 8 000 rows |
| `notification_settings` | (user, kind) PK, enabled | a missing row means enabled |
| `bulk_ops` | id, user, at, action, count, changes (JSON: per issue the fields before), skipped (JSON), undone_at | |

Indexes that matter. All issue indexes are partial, `WHERE deleted_at = ''`, and every
issue query spells `deleted_at = ''` as a literal (not a bound parameter), or SQLite will
not use them: `issues_updated_live(updated_at, id)` (default sort),
`issues_rank_live(project, rank)`, `issues_status_live(project, status)`,
`issues_assignee_live(assignee, status)`, `issues_sprint_live(sprint)`,
`issues_parent_live(parent)`, `issues_reporter_live(reporter)`, `issues_due_live(due_date)`,
`issues_untriaged_live(project, created_at) WHERE deleted_at = '' AND triaged_at = ''`,
`issues_trash(deleted_at) WHERE deleted_at <> ''`; `activity(issue, id)`, `activity(at)`
(both exist), `comments(issue, id)` (exists), `notifications(user, id)`,
`audit_log(at, id)`, `audit_log(entity, entity_id)`.

Invariants and state machines (each enforced in the write transaction, each with a Go test):

- One writer. `writeIssueFields(tx, issue, set, actor, opts)` in `issue_write.go` is the
  only code that updates issue fields and `issues.version`. PATCH, PUT, bulk, board
  move, workflow remap, triage, duplicate, sprint close and the ticker all call it. It
  bumps `version` by one and writes one activity row per changed field, each carrying
  `version_after`. `version` and `updated_at` never change without such a row. Labels
  are one field (`labels`, old and new value as sorted names). Rank changes (and the
  rebalance), `comment_count`, watchers and notifications never change `version` or
  `updated_at`. Test: `TestVersionOnlyWithActivity`.
- Issue number: `projects.next_number`, incremented in the same transaction; never reused.
- Status must be a status of the issue's project. In a `strict` project a change from A
  to B needs a row in `workflow_transitions`; in a `free` project any change is allowed.
  A new issue starts in the status with `is_initial = 1`.
- Resolution is a field of the issue, set by the action. Normal entry into a
  done-category status sets `closed_at` and `resolution` = the status's default (`done`,
  or `wontfix` for a status such as Cancelled). Leaving a done status clears both and
  writes an activity row of kind `reopened`. First entry into a `doing` status sets
  `started_at` (cycle time = `closed_at - started_at`).
- "Close as duplicate" and "decline" are system actions (`closeAs(tx, issue, resolution,
  actor)`): they move the issue to the project's first done-category status whose
  default resolution is `wontfix` if there is one, else the first done status by
  position; set `resolution` to `duplicate` or `wontfix` explicitly; skip the transition
  table; still run the open-children check; write one activity row of kind `closedAs`.
  The badge everywhere reads "Done", "Duplicate of WEB-12" or "Won't fix" from
  `resolution`. The workflow validator keeps "at least one done status", so the target
  always exists.
- Triage: an issue created by a member, lead or admin is triaged at creation
  (`triaged_at = created_at`). One created by a guest, by the ticker's "customer
  request" step or (E6) by an import with "send to triage" is untriaged. Untriaged
  issues are left out of the backlog, the board, sprint pickers and WIP counts; they are
  in All issues with a "Triage" badge and on the issue page with a banner offering
  Accept, Close as duplicate and Decline (`POST /api/issues/{id}/triage`).
- WIP: a status's count is the number of triaged, non-deleted issues in it within the
  project's work in play: the active sprint when the project has one, else the whole
  project. This is exactly what the board draws in its default scope without a filter,
  so the component's count and the server's agree. A move into a status whose count has
  reached `wip_limit` is refused with 409 `wipLimitReached`; `override: true` plus a
  reason of 3+ characters with `board.override` passes and is audited
  (`board.override`, the reason in `detail`). Bulk edits and the seed's history before
  the limit was set do not check WIP; live single moves always do.
- Epics: an epic has no parent; a parent must be an epic of the same project; an epic
  cannot enter a done status while a child is open (409 `openChildren` with the count).
  A soft delete of an epic with open children is 409 `hasChildren`.
- Sprint: `planned -> active -> closed`, no way back. Start needs one or more issues and
  no other active sprint in the project; it stores `committed_points` and
  `committed_issues` and stamps every current `sprint_issues` row `committed = 1`,
  `points_at_start`. While a sprint is planned or active, every change of an issue's
  `sprint` field writes `sprint_issues`: joining inserts or reopens a row (`added_at`,
  `removed_at = ''`), leaving sets `removed_at` and, when the sprint is active,
  `outcome = removed`. Close needs `moveOpenTo`: `backlog` or a planned sprint of the same
  project; it sets `outcome` (`completed` for issues in a done status, `carried` for the
  rest) and `points_at_end` on every row still open in the sprint, stores
  `completed_points`, and then moves the open issues through `writeIssueFields`. A closed
  sprint takes no issues (409 `sprintClosed`) and its `sprint_issues` rows are never
  written again, so its report cannot change when an issue is later re-estimated,
  reopened or deleted. Dates: `end_date >= start_date`, at most 42 days.
- Links: no self link; no second link of the same kind between two issues; `blocks` may
  not form a cycle (depth-first search from the target, capped at 500 nodes, 422 on a
  cycle naming the path); `A duplicates B` runs `closeAs(A, duplicate)` and makes A's
  watchers watch B. An issue is "blocked" when a `blocks` link points at it from an
  issue that is not done. Closing the last open blocker notifies the blocked issue's
  watchers.
- Rank: integer, gaps of 1 024. A reorder writes the midpoint between two neighbours;
  when the gap is under 2 the project's ranks are rewritten in order in the same
  transaction (no version change, see "One writer").
- Delete is soft (`deleted_at`, `deleted_by`, an activity row `deleted`). Deleted issues
  are in no list, count, board, search or export. Restore
  (`POST /api/issues/{id}/restore`) is allowed for the deleter within 60 seconds (the
  Undo toast) and for `trash.restore`; it puts the issue back, in the initial status if
  its status no longer exists. The trash screen and purge are extension E4.
- Undo of a field change: PATCH accepts `undo: <activityId>` in place of `set`. When the
  activity row belongs to the caller, is under 60 seconds old and the issue's version
  equals that row's `version_after`, the server restores `old_value` for that field
  without the transition and WIP checks (and restores `closed_at`, `resolution`,
  `started_at` as they were), writes an activity row of kind `undone`, and bumps the
  version. Otherwise 409 `undoExpired`.
- Archived project: every write to an issue (with its comments, files, relations and
  triage), sprint, release or workflow of an archived project is 409 `projectArchived`;
  watching an issue is the person's own and still works. Its issues are left out of Home tiles, triage and pickers,
  and are in All issues only when the filter names the project or `archived=1` is set.
- Estimates are whole points 0-100 with `has_estimate`: JSON `estimate` is a number or
  `null` ("not estimated"; `WEB-4` is a real 0-point issue). Point sums count `null` as
  0 and every screen that sums also shows "n not estimated". No money in this app.
- Time: the workspace zone is `Europe/Oslo` (`import _ "time/tzdata"`, standard library).
  "Today", sprint days and overdue are computed in that zone from `c.now()`; `main.go`
  passes `seedDemo` the Oslo date of `now()`, not the UTC date. With `--demo`, the flag
  `--clock <RFC 3339>` (the one name all ten apps use, INDEX 4.1) starts the server's
  clock at that moment: `now()` is then that moment plus the time since start, so the
  seed is built around that day, the ticker advances from it, and the browser files
  start the server at a fixed Wednesday 10:00 Oslo time (weekends and the "last working
  day" fixtures are the same on every run). Without `--demo` the flag is refused: the
  server prints one line and exits. `GET /api/session`
  returns `zone: { name, changes: [{ atMs, offsetMinutes }] }` for three years so the
  client builds `Time.customZone` (KLAR-CAPABILITIES 1.2), and `today` as `YYYY-MM-DD`.
  Moments in JSON are Unix milliseconds in fields ending `At`; dates are strings.

Seed (`seedDemo(store, today, size)`, COMMON 1.4; `rand.NewPCG(20260101, 7)`):

| Table | small | full |
|---|---|---|
| users | 20 (all demo users) | 90 |
| projects | 4: WEB, API, SUP, LAB (private) | 12 |
| history window | 120 days | 24 months |
| sprints | about 21 (WEB and API) | about 330 (7 sprint projects) |
| issues | 300 (including `WEB-7` with 220 children) | 30 000 |
| activity | 2 000 or fewer | about 180 000 |
| comments | 400 (250 of them on `WEB-8`) | about 45 000 |
| watchers, issue_labels | 500 each | about 70 000 and 60 000 |
| issue_links, notifications, releases | 40, 60, 6 | 5 000, 8 000, 100 |
| sprint_issues | about 350 | about 7 000 |
| sprint_days, project_days | 250 or fewer, 480 | about 4 600, 8 760 |
| audit_log | 200 | about 8 000 (last 60 days) |

Small seed: under 1 second (measured by the lane, reported). Full seed: about 425 000
rows, 15 s or less, file 80 MB or less. Tests seed once per test binary: `harness_test.go`
seeds the small size into a temp file under `sync.Once`, checkpoints the WAL, and gives
each test a file copy; a test that needs an empty or special database opts out.

How the seed is built (two slices: S7 writes steps 1-3 with final states drawn directly;
S8 replaces the direct states by the replay of steps 4-9):

1. People: 90 names, Norwegian and international, with `æøå`; ten people get 40 % of
   assignments; three guest contacts; one deactivated developer who still owns issues.
2. Projects, members, leads, labels, releases, and workflows from the three templates:
   Scrum (Backlog, To do, In progress, In review limit 5, Done, Cancelled = wontfix;
   strict), Kanban (Ready, Doing limit 6, Review limit 4, Done; strict) and Simple (To do,
   In progress, Done; free). WEB, API, MOB, DAT, DSN, BIL, INT use Scrum; INF, SEC, SUP
   Kanban (INF and SEC with limits raised to 12 and 8); LAB and LEG Simple. Sprints are
   named `<KEY> Sprint <n>`, goals come from 40 written goals per area, releases are
   versions per project (`web 4.12`, `api 2026.11`).
3. Issues: WEB and API hold 45 %; bugs 30 %, stories 35 %, tasks 30 %, epics 5 %; 60 % of
   estimates are 1, 2 or 3 points and 12 % of open issues have none. Titles come from
   templates by type and project area (about 60 x 80 x 20 parts, bug-style titles such as
   "Crash when ... on ..."); descriptions are Markdown with steps to reproduce, a task
   list, sometimes a code block or a table. A hand-written core of 24 issues in WEB, API
   and MOB (the demo fixtures, the edge cases and three epics with their first children)
   has real descriptions and discussions that mention each other by key and people by
   name. Creation volume dips in July and around Christmas.
4. Each issue gets a life: a list of timed events drawn from its type (created,
   triaged, assigned, joins sprint n, moves along its project's transitions, comments,
   closed or left open). Cycle times are log-normal by type. Events fall on weekdays
   08-17 Oslo time with a lunch dip. Each sprint contributes a start event on its first
   morning and a close event on its last afternoon.
5. All events go into one queue ordered by time (`container/heap`) and are applied in
   order by `applyEvent`, which updates an in-memory issue and appends the rows a live
   write would make: activity (with `version_after`), `sprint_issues`, audit rows for
   the last 60 days, notifications for the last 14 days, and per-day counters.
6. WIP in the replay: limits bind only from 30 days before `today` (an audit row "WIP
   limit set" of that day explains it). From then on a move into a full status is put
   back in the queue one working day later, at most five times, then dropped.
7. Sprint events: start freezes commitment and `points_at_start`; close sets outcomes and
   moves open issues to the next sprint. Each closed sprint completes 70-105 % of its
   commitment and gets 15 % of its issues after the start.
8. When the queue passes midnight Oslo time, the day's `project_days` and `sprint_days`
   rows are written from the counters, so charts, burndowns and histories agree.
9. Comments are produced by situation from the issue's replayed life (question to the
   reporter, repro confirmed with environment, review request, "fixed in <release>",
   reopened because, pointer to a duplicate): six situations, eight variants each, slots
   filled from the issue's own data. No two comments on one issue share a body.
10. Insert everything in one transaction with prepared statements; write
    `meta.seed_version`.

Relative to `today`: every sprint project but API has an active sprint with `today`
inside it and two planned; 3 % of open issues are overdue; 40 issues are untriaged (8 of
them written as near-duplicates of named open issues, 5 without steps to reproduce);
each demo user has unread notifications. Health spread (5.6): overdue open epics exist
in exactly two projects, two more have an active sprint 10-25 % above its ideal line,
the rest are on track.

Demo fixtures (written by hand in `seed_fixtures.go`, both sizes, asserted by
`TestDemoScriptData`, skipped by the ticker):

- WEB's active sprint has exactly 5 triaged issues in "In review" at `today` (no
  generated WEB issue moves into "In review" in the last three working days; five
  fixture issues do, on the last working day).
- API is between sprints: `API Sprint <n>` closed on the last working day with scope
  added after the start and three issues carried over; `API Sprint <n+1>` is planned,
  holds 14 issues (two without an estimate) and starts today; its `sprint_capacity`
  has one person over capacity. WEB's and MOB's active and planned sprints have capacity
  rows too.
- Mia has exactly 2 unread notifications and 6 open WEB bugs assigned to her, 3 of them
  in the active sprint and 3 with the label `customer`; her saved view "My open WEB
  bugs" exists. `WEB-311` is one of them, in "To do", with a "Start work" transition.
- `WEB-12` and `API-87` exist, are open and visible to Mia.
- Gus has reported exactly 5 open SUP requests; Hanne 4; Liam 3.

Edge cases of COMMON 1.4, findable by key and listed in the README: `WEB-1` (title of
120 characters), `WEB-2` (`æøå` and an apostrophe), `WEB-3` (every optional field
empty), `WEB-4` (0 points), `WEB-5` (overdue today), `WEB-6` (title starts with `=`),
epic `WEB-7` with 220 children, `WEB-8` (250 comments), `WEB-9` (a description of 80
lines and a newest comment of 40 lines with a code block; assigned to Ola, in "In progress" in WEB's
active sprint, so its card is on the board), `API-1` blocked by three open issues, the
deactivated user's issues, the archived project LEG (full seed). The ticker skips these
keys as it skips the demo fixtures.

An existing database from an older seed is never reset by startup. With `--demo`, a
`meta.seed_version` that differs from the code's makes the server print one line telling
the owner to run `node scripts/run.mjs --reset-demo` (which deletes
`data/tracker.sqlite*` and reseeds) and exit, instead of serving data the new code
cannot read. `apps/tracker/data` does not exist today.

## 4. Screens

27 core routes and 7 extension routes. Path routes. Every screen follows COMMON 2.4 for
the four states; the table lists what is specific and which slice builds it. `P` stands
for `/projects/<KEY>`.

| No | Route | Name | Slice | Built from (Klar modules) |
|---|---|---|---|---|
| 1 | `/sign-in` | Sign in | S10 | `Overlay`, `Card`, `Form.Layout`, `Form.Submission`, `TextInput`, `PasswordInput`, `ListItem` (demo users), `Alert` |
| 2 | `/` | Home | S23 | `Layout.grid`, `Stat`, `Chart.lineRemote`, `Chart.barRemote`, `Chart.donutRemote`, `ListItem`, `Card`, `Badge`, `Alert.stale` |
| 3 | `/my`, `/my/reported`, `/my/watching` | My issues | S16 | `Tabs` as routes, `ServerList`, `Badge`, `Avatar` |
| 4 | `/inbox` | Notifications | S24 | `NotificationCenter`, `SegmentedControl` (all, unread), `Button` |
| 5 | `/issues` | All issues | S11, S16, S17 | `ServerList` (`viewTable`, `viewFilterBar`, `viewSavedViews`), `Menu`, `Modal` (bulk edit with preview), `Toast`, `Tag`, `Link.download` |
| 6 | `/issues/new` | New issue | S14 | `Form`, `Form.Spec`, `Form.Layout`, `MarkdownEditor`, `Select`, `MultiSelect`, `DatePicker`, `NumberInput`, `LeaveGuard` |
| 7 | `/issues/<KEY-n>` | Issue | S12, S13 | `PageHeader`, `Breadcrumbs`, `InlineEdit`, `StateMachine`, `Markdown`, `MarkdownEditor`, `CommentThread`, `Timeline`, `Diff`, `DescriptionList`, `Select`, `MultiSelect`, `DatePicker`, `Tag`, `Avatar`, `Tabs`, `Progress`, `Table`, `Menu`, `Modal`, `ConfirmDialog`, `ConflictResolver`, `Alert` |
| 8 | `/issues/<KEY-n>/edit` | Edit issue | S14 | as 6, plus `ConflictResolver` |
| 9 | `/projects` | Projects | S21 | `CardList`, `Progress`, `Avatar.group`, `SearchInput`, `SegmentedControl` (active, archived), `Badge` |
| 10 | `/projects/new` | New project | S22 | `Form` wizard: `Form.stepper`, `Form.stepBody`, `Radio` with descriptions (template), `Transfer` (members), `StateMachine` (template preview) |
| 11 | `P` | Project overview | S21 | `PageHeader` with `Tabs` as routes, `Stat.row`, `Chart.lineRemote`, `Timeline.viewRemote` with `loadMore`, `Avatar.group`, `Markdown`, `Alert` |
| 12 | `P/backlog` | Backlog | S20 | client `Table` with `groupBy`, `footerSum`, `prepareRows`, `virtual`, `rowActions`, `exportCsv`; `ToggleGroup`, `Toolbar` |
| 13 | `P/board` | Board | S18 | `Kanban`, `Drawer` with `ShowMore` and `Markdown`, `SegmentedControl` (scope), `Select` (assignee filter), `Avatar.group`, `Modal` (override reason), `Alert` |
| 14 | `P/sprints` | Sprints | S19 | `ServerList`, `Table.progress`, `Chart.sparkline`, `Modal` (sprint form), `Badge` |
| 15 | `/sprints/<id>` | Sprint report | S19 | `Stat.row`, `Chart.lineRemote` (burndown), client `Table` with `groupBy`, `ConfirmDialog` (start), `Modal` (close with carry-over), `Alert` |
| 16 | `/sprints/<id>/plan` | Sprint planning | S20 | `Splitter`, client `Table` (`selectable`, `searchable`, `bulkActions`, `virtual`), `Sortable`, `Select` (estimate), `Progress`, `NumberInput` (capacity), `Stat` |
| 17 | `P/settings` | Project settings | S21 | `Tabs` (general, members, labels), `Form`, `Transfer`, `Table`, `InlineEdit`, `Select.withColor`, `Tag.color`, `Switch`, `ConfirmDialog` with `typeToConfirm` (archive) |
| 18 | `P/workflow` | Workflow editor | S22 | `Menubar`, `Sortable`, `StateMachine`, `History`, `MultiSelect`, `NumberInput`, `TextInput`, `Select`, `Modal` (remap issues), `LeaveGuard` |
| 19 | `/reports/velocity` | Velocity | S23 | `DateRangePicker`, `Select`, `Chart.barRemote`, `Chart.lineRemote`, `Table`, `Stat`, `Link.download` |
| 20 | `/views` | Saved views | S16 | `Table`, `InlineEdit` (name), `Switch` (shared), `Sortable` (order), `ConfirmDialog` |
| 21 | `/search` | Search results | S15 | `SearchInput`, `Tabs` with counts, `ListItem`, `Pagination`, `Search.highlight` |
| 22 | `/admin/users` | Users | S25 | `ServerList`, `Modal` (create), `Select` (role), `Switch`, `ConfirmDialog` |
| 23 | `/admin/roles` | Roles | S25 | `PermissionMatrix.viewRemote` (read-only) |
| 24 | `/admin/audit` | Audit log | S25 | `ServerList`, `Drawer`, `AuditLog` with `withDiff`, `Diff`, `JsonViewer`, `Link.download` |
| 25 | `/settings` | Settings | S10, S24 | `Tabs`, `SegmentedControl`, `Select`, `Form` (profile), `Switch` (notification kinds), `Kbd` |
| 26 | `/print/sprint/<id>` | Sprint report, print | S19 | `Text`, `DescriptionList`, `Table`, `Chart.line`; no shell (COMMON 1.19) |
| 27 | any other | Not found, No access | S10 | `StatusPage` |
| 28 | `P/roadmap`, `P/roadmap/schedule` | Roadmap | E1 | client `Table` with `groupBy` and `expandedRow`, `Progress`, `Badge`, `DatePicker`, `TimeGrid` (`month`, `readOnly`), `Drawer` |
| 29 | `/triage` | Triage | E2 | `WorkQueue`, `Markdown`, `Select`, `SplitButton`, `Shortcut`, `Kbd` |
| 30 | `P/releases`, `/releases/<id>`, `/print/release/<id>` | Releases | E3 | `Table`, `Progress`, `Modal` (form), `PageHeader`, `Stat.row`, `MarkdownEditor`, `ConfirmDialog` |
| 31 | `/reports/flow` | Flow and cycle time | E4 | `Chart.lineRemote` with `area` and `stacked`, `Chart.scatterRemote`, `Stat`, `Table` |
| 32 | `/trash` | Trash | E4 | `ServerList`, `ConfirmDialog`, `Toast` |
| 33 | `/import` | Import issues | E6 | `Form` wizard, `FileDrop`, `Select`, `DataGrid`, `Alert`, `Progress`, `Stepper` |
| 34 | `/calendar` | Calendar across projects | E9 | `TimeGrid` (`month`, `readOnly`, the schedule view of screen 28), `MultiSelect` (projects), `Alert` (`truncated`) |

Under COMMON 2.3 the core counts 25 screens (23 and 27 are small). Against COMMON 2.3:
five server lists (All issues, My issues, Sprints, Users, Audit; Trash is a sixth in E4);
saved views and bulk actions on All issues; server CSV on issues, audit and velocity; full
forms as routes: issue (new and edit), project wizard (multi-step), workflow editor
(repeating rows), project settings; detail screens: issue, project, sprint (release is
the fourth, in E3; the domain has no fifth record kind, said in the README).

### Navigation and the current project

Built in S10 (entries for what exists) and completed in S15 (the rule). `SideNav`
entries, top to bottom; an entry is added by the slice that builds its screen and never
before:

1. Home
2. Inbox, with `SideNav.withCount` = unread
3. My issues
4. Triage, with the untriaged count (E2; until then the Home tile opens the list filter)
5. All issues
6. `SideNav.section` "Views": the user's first 5 saved views by `position`, then "All views"
7. `SideNav.section` "Projects": the projects the user is a member of, each to its board
   (private ones with a lock icon), then "All projects"
8. Reports (by `report.read`)
9. `SideNav.section` "Admin": Users, Roles, Audit log (each by permission)

Guests get: My requests (the `/my/reported` list as their home), Inbox, Settings.

Current project: `users.current_project`, written by `PUT /api/session/project` when the
client opens any `P/...` route for another project than the stored one.
`GET /api/session` answers `currentProject`: the stored one if it is still visible and
not archived; else the project with an active sprint where the user has most open
assigned issues; else the first project they are a member of; else none. `g b`, `g s`,
`g l` (backlog), Home's sprint card and quick-create's default project all use it; with
none they open `/projects`. The palette has "Switch project <name>" for every visible
project. `Context` carries `currentProject`. elm-test covers the client half (a project
route changes it, other routes do not).

Per screen:

**1 Sign in.** One card, email and password, the demo users as a list that fills both
fields (`PasswordInput.setValue`). Wrong password: message on the form, email kept. 429:
says to wait a minute. Language and mode already follow `localStorage`.

**2 Home.** Row of four tiles (my open issues, due this week, blocked, untriaged in my
projects), each its own `Remote` with retry. Left: "Assigned to me" as `ListItem`s ordered
by priority then due date, Enter opens. Right: the burndown of the current project's
active sprint (the card is not drawn when that project has no active sprint),
created-versus-closed for 12 weeks (bar), open issues by status category (donut;
`Chart.onSelect` opens `/issues` filtered). A lead also gets "My projects": one row per
project they lead with health badge, days left and remaining against ideal for the
active sprint; a lead's blocked tile counts their projects, not only their own issues.
Empty for a new user: "Nothing assigned. Create an issue or open All issues" with both
actions. A practitioner nods at: the numbers on the tiles equal the totals of the lists
they open (asserted by a test and a browser case).

**3 My issues.** Three tabs as routes, each a `ServerList` preset (`assignee=me`,
`reporter=me`, `watching=1`). Columns: key, title, status badge, priority, sprint, due
(toned when overdue), updated. Empty state per tab explains what puts an issue there.

**4 Notifications.** Full page of the bell's list: one item per issue (section 6), with
the latest sentence, "+3 more" and the actors. Unread filter, mark all read; opening an
item marks the whole group read and goes to the issue. Failed: retry, old rows kept.
Empty: "You are up to date. You get a notification when an issue you watch changes."

**5 All issues.** The main list (5.5). Filter bar fields: project, status category, type,
priority, assignee, reporter, blocked, overdue, triaged, due, created, updated; and, only
while the rule names exactly one project, status, sprint and label with that project's
options (when the project condition changes, conditions on those three are removed and a
toast says so). Operators are limited with `Rule.withOperators` to what section 6 maps,
including "is none of". Quick pills: "Open", "Mine", "Unassigned", "Overdue", "Blocked",
"Untriaged". An epic's "Open in list" link arrives as `?parent=WEB-7`, kept outside the
rule and drawn as a removable `Tag` above the table. Saved views at the end of the bar.
Row actions (also Shift+F10 on the focused row): open, open in new tab, assign to me,
change status, copy as link (a read-only `TextInput` in a small `Modal`, since Elm has no
clipboard), delete. Bulk actions on the table's own bar (5.5). Above the table one line
with server totals: "1 284 issues, 3 410 points, 96 not estimated". Columns chosen,
order, widths and density are stored in the saved view (`withLayout`). Empty: the rule in
words and "Clear filters". Failed and offline: old rows kept, retry.

**6 New issue, 8 Edit issue.** Two-column `Form`: left title and description
(`Form.markdownEditor`), right project, type, status, priority, assignee, labels, sprint,
epic, estimate, start and due date. Changing the project reloads the dependent option
lists and clears values that no longer exist, with a note saying which. Client rules:
title 3-200 characters, due on or after start, estimate whole 0-100 or empty. Server-only
rules land on their fields (`parent` must be an epic; sprint closed; project archived).
"Create and add another" keeps project, type and sprint. 409 on edit opens
`ConflictResolver` (5.4). `LeaveGuard` on a dirty draft. Also reachable as a quick-create
`Modal` on `c` with title, project (default: current), type, priority and assignee;
"Open full form" carries the values.

**7 Issue.** `h1` is the key (`WEB-311`), the title is an `InlineEdit` under it
(KLAR-CAPABILITIES 4.2). Breadcrumbs: project, epic, key. Main column: description
(`Markdown` of the server's `descriptionLinked`; "Edit" swaps in a `MarkdownEditor` with
save and cancel), children (for an epic: a client table with progress by points and "n
not estimated"), relations grouped by kind with add and remove (a hidden end reads "1
issue you cannot see"), then `Tabs`: Comments and History. Comments: `CommentThread` with
replies and resolve from the component; Edit and Delete are `CommentThread.actions`
buttons shown to the author (Delete also to admins): Edit opens a `Modal` with a text
area (`LeaveGuard` when dirty), saves with PUT and `version`, and the comment is then
given `CommentThread.edited`; Delete asks with `ConfirmDialog` and the comment becomes
`CommentThread.removed`. History: `Timeline` grouped by day, each change as "Mia changed
priority from High to Urgent"; a description change carries `Timeline.withDetails` with
`Diff.viewStatic (Diff.lines [] old new)`. Side column: `StateMachine.view` with the
allowed events, then status, assignee, priority, labels, sprint, epic, estimate, dates as
controls that save at once (a failed save puts the old value back and shows an inline
message with Retry under the control, not only a toast), then watchers (`Avatar.group`
as display, a Watch / Stop watching button), then created and updated. A blocked issue
shows an `Alert` naming the blockers; an untriaged one a banner with Accept, Close as
duplicate, Decline; a deleted one a banner with Restore for those who may; one in an
archived project a banner and no write control. Keys: `s` status, `a` assignee, `p`
priority, `l` labels, `e` edit description, `m` comment box, `w` watch, `[` and `]`
previous and next issue of the list page one came from (nothing happens at either end or
when the page was opened directly; the tooltip says so), `u` back to that list. Loading:
skeleton of the layout. Not found or invisible: the Not found page.

**9 Projects.** Cards with key, name, lead, member avatars, open issue count, active
sprint progress, health badge (5.6). Archived behind a toggle. Search by name or key.
Empty for a guest: not in the guest's navigation.

**10 New project.** Three steps and a review: basics (name, key with a server "key is
taken" check while typing through `Form.awaiting`/`answered`, visibility), workflow
template (three radio cards from `GET /api/workflow-templates`, each previewed with
`StateMachine.view`, status names in the creator's language), members and lead
(`Transfer`). The last `advance` has no ticket: recipe 5.

**11 Project overview.** Tabs as routes: Overview, Backlog, Board, Sprints, Settings,
Workflow (the last two by permission; Roadmap and Releases when E1 and E3 are built).
Overview, from `GET /api/projects/{key}/overview`: open, in progress, closed last 30
days, median cycle time; created-versus-closed line; the project's recent activity
(`Timeline.viewRemote`, 30 per load with `loadMore`); members. An archived project
shows an `Alert` with Unarchive for those who may.

**12 Backlog.** Triaged open issues of one project not in a closed sprint, at most 2 000
by rank, loaded once into a client `Table` (`prepareRows`, `virtual`). Group by sprint
(default), status, assignee, epic or priority through a `ToggleGroup`. Group rows
come in name order (`Table.groupBy`), so each grouped column has a text that sorts
right: sprint "2026-12-07 WEB Sprint 47 (active)", "2026-12-21 WEB Sprint 48", and "No
sprint" (sorts after the dates); priority "1 Urgent" ... "4 Low"; status with its
position first ("2 To do"). The endpoint returns open issues only; there is no "show
done" switch. Footers show issue count
and point sum per group and in total. Row actions: open, assign to me, move to sprint,
move to top, move to bottom, delete. Over 2 000: an `Alert` says the first 2 000 by rank
are shown and links to All issues filtered to the project.

**13 Board.** One project. Scope: the active sprint when there is one, with a switch to
"All work in play" (all triaged issues in doing-category statuses plus todo-category
issues that are in an active or planned sprint; the unsprinted backlog is never on the
board). Columns are the workflow statuses in order; done columns start collapsed
(`Kanban.setCollapsedIds`) and hold the last 14 days. At most 50 cards per column by
rank; a column cut short shows "n more" as a link to the list (a limited column is never
cut: limits are 50 or less). Card: key, title, type icon, priority badge, points,
assignee avatar, "Blocked" badge. Move: the "Move to..." panel or the keys; the page
saves optimistically with `Kanban.saves` and puts the card back when the server
refuses, with the server's sentence in an `Alert` above the board. WIP (5.2): for a
user without `board.override`, in the default scope with no filter, limited columns get
`Kanban.withLimit`, the component itself refuses and the page shows
`Kanban.problemText`; for a lead the column has no component limit, its label reads "5
of 5", and a 409 `wipLimitReached` opens the override `Modal`. With a filter or the
wider scope no column has a component limit and the server is the guard. Filter: a
`Select` of the people with cards on the board (`Avatar.group` beside it is display
only). `onOpen` opens the issue in a `Drawer` with the side fields, the description
and the last three comments. A drawer is narrow and one long text would push the rest
out of sight, so the description is drawn in a `ShowMore` cut at 6 lines and each
comment in its own `ShowMore` cut at 4 (`ShowMore.init` with the comment id, the states
in a `Dict`; `ShowMore.measure` when the drawer's content arrives and on window
resize); "Open issue" leads to the full page. Live changes: the board is not refreshed under the user (a refreshing board
cannot be moved); a change notice shows `Alert.stale` "The board changed" with Refresh,
and the page refreshes by itself only after its own successful move.

**14 Sprints.** Server list of one project's sprints: name, dates, state, committed,
completed (as a progress cell), a sparkline of the burndown. Filter by state, search by
name. "New sprint" suggests the two weeks after the last one and the next number. Start
and close are on the sprint report.

**15 Sprint report.** Tiles: committed ("Planned" before the start), completed, added after start, removed,
days left (while the sprint runs).
Burndown: remaining points per day against the ideal line (a dashed second series),
weekends flat. Table of the sprint's issues grouped by outcome with texts that sort
right ("1 Completed", "2 Not completed", "3 Added after start", "4 Removed"), read from
`sprint_issues` (for a closed sprint the frozen points, never the live issue). Start
(lead): confirm dialog with the commitment and the capacity check. Close: a modal
listing open issues and asking where they go. Print button. A closed sprint has no
write control.

**16 Sprint planning.** `Splitter` (stacked under 900 px). Left: the project's ranked
backlog as a client `Table` (`prepareRows`, `virtual`, `selectable`, `searchable`,
`bulkActions [ "Move n to sprint" ]`; Space, Shift ranges and Ctrl+A come from the
table). Right: the sprint's issues in a `Sortable` (rank by handle or by keys, a remove
button per row). Both sides have an estimate `Select` per row over 1, 2, 3, 5, 8, 13, 21
and "none" that saves through PATCH. Above the right pane: total points against capacity
(`Progress`, warning tone over 100 %), one meter per assignee against their
`sprint_capacity` (editable by the lead), the mean of the last three sprints as the
suggested commitment, and "n not estimated" with their keys. Every move saves at once
and can be undone from the toast.

**17 Project settings.** General (name, description, lead, visibility, archive with
`typeToConfirm`), Members (`Transfer`, lead flags; removing an assignee of open issues
asks to unassign), Labels (table with colour from a fixed list of 12, rename in place
with `InlineEdit`, delete says on how many issues the label is).

**18 Workflow editor.** See 5.2. Left: statuses in a `Sortable` with name, category,
WIP limit, initial mark, default resolution; right: the transitions of the selected
status (`MultiSelect` of target statuses, a name per transition) and the live
`StateMachine` diagram. `Menubar`: Workflow (save, discard, reset to template), Edit
(undo, redo, add status, remove status), View (show diagram, strict or free mode).
`History` gives undo and redo with labels. Save validates on both sides; removing a
status in use opens the remap modal.

**19 Velocity.** Project and period. Bar chart of committed versus completed per closed
sprint, a line of the rolling three-sprint velocity, and the same numbers in a table
(chart and table come from one answer, so they agree). Server CSV export.

**20 Saved views.** The user's own and the shared views: rename in place, share or
unshare (by permission), reorder (`Sortable`; the first five are in the navigation), set
default, delete. Opening one goes to its list.

**21 Search.** The page behind the palette's "See all results". Tabs: issues, projects,
people, with counts; matches highlighted; paged. A person opens All issues filtered to
that assignee with category open. (A comments tab arrives with E7.)

**22-24 Administration.** Users: server list with role and active switch, create (the
person gets no password in the demo; said on the form), change role, deactivate (asks,
names how many open issues they own and offers to unassign them). Roles: the matrix of
section 2, read-only, from `GET /api/roles`. Audit: server list with filters (entity,
user, action, period, text); a row opens a drawer with the field changes as a `Diff` and
the raw detail in a `JsonViewer`; CSV export.

**25 Settings.** Appearance (language, mode, density) from S10; Profile (name, title,
colour), Notifications (a switch per kind) and Shortcuts (the list with `Kbd`) from S24.

**26 Print.** The sprint report as a document: header, tiles as a description list, the
burndown, the grouped table; light mode, no shell.

**28 Roadmap (E1).** Two tabs as routes. Plan: open epics plus epics closed in the last
90 days, at most 60 rows, grouped by the quarter of their due date ("No date" last):
title, progress (done points of total), open issues, "n not estimated", start, due,
projected finish, "Slip" (projected finish minus due in days, toned), a badge "At risk"
or "Stalled" (5.6); `Table.expandedRow` shows the epic's children; due date editable in
place with a `DatePicker` for those who may. Schedule: `TimeGrid.month`, read-only, for
this project: epics as all-day spans from start to due (tone by risk) and sprint periods
as spans; "+n more" and `onOpen` open a drawer. The README says that horizontal bars
over quarters are a Klar gap.

**29 Triage (E2).** `WorkQueue` of untriaged issues in the user's projects, oldest first.
Detail pane: title, description, reporter, possible duplicates (5.6). Keys: `1`-`4`
priority, `a` assign, `l` label, `Enter` accept (moves on with `WorkQueue.setSelected`),
`d` close as duplicate of a suggestion, `x` decline (needs a comment). Empty: "Triage is
clear" with the count handled today. Helpdesk is the app that shows `WorkQueue` in depth
(INDEX 3.1); what this queue has that a ticket inbox does not is the ranked duplicate
suggestions with a one-key close. It is built second to last; until then the triage
actions on the issue page and the "Untriaged" pill on All issues are the whole flow.

**30 Releases (E3).** List per project with progress; release page with issues by status,
notes in Markdown with "Draft from issues" (labelled as generated), "Mark released"
(refused with a list when open issues remain, unless they are moved in the same dialog);
the release field and filter appear on issues; print of the notes.

**31 Flow (E4).** Cumulative flow from `project_days`; cycle-time scatter for the last 60
days with at most 400 points (the answer says `truncated`; tiles for median and 85th
percentile are computed over all); a line of weekly median and 85th percentile for the
long period; "Aging work in progress": open doing issues with days in status, toned over
the project's 85th percentile, oldest first. **32 Trash (E4).** Deleted issues with who
and when, restore, "Delete for good" (admin, confirm; an epic with children is refused).

**33 Import (E6).** Four steps: project and file (`FileDrop`, CSV up to 1 MiB, read with
`File.toString`, sent as JSON text); map columns; review in a `DataGrid` whose own column
rules mark the cells (title: text, `required`; type, priority, status, assignee: `choice`
columns with the target project's options, so an unknown CSV value is empty and
`required` marks it; estimate: `number |> whole |> range 0 100`; dates: `date`); row
problems from the server's preview are shown per row through `DataGrid.saves` (a failed
`Remote` with the server's sentence) and as a list above the grid; import with a result.
Fleet's order import is the app that shows this flow in depth (INDEX 3.3), so this is
the last extension, taken only when every other one is built.

## 5. Signature features

### 5.1 Keyboard-first work (core: S12, S15, S17)

Behaviour: two-key sequences navigate (`g h` home, `g i` issues, `g m` my issues, `g n`
inbox, `g b` board, `g s` sprints, `g l` backlog of the current project, `g t` triage and
`g r` roadmap when built); `c` quick-create, `/` focuses the list search, `?` help,
Ctrl+K palette, Ctrl+Z fires the newest live Undo (single change or bulk). On the issue
page every action has a single key (screen 7). In lists the table's own keys move the
focus and select (arrows, Space, Shift ranges, Ctrl+A, Enter opens, Shift+F10 the row
menu); with rows selected, `s`, `a`, `p`, `l` open the bulk dialog pre-set to that field.
Klar's `Table` does not tell the application which row has keyboard focus, so single
keys act on the selection, not on the focused row; the README says so and the request is
in section 8. Main keeps `ListContext { ids, index, returnRoute }`, filled when a row is
opened from any server list, for `[`, `]` and `u`.
The palette has navigation, creation, "Switch project", the actions of the open issue,
saved views, recent issues (last 8, kept in the model), a server search section, and
command words with an argument on the open issue: `assign <name>`, `status <name>`,
`priority <1-4 or name>`, `label <name>`, `sprint <name>`; `<KEY-n>` alone jumps.
Data and server: `GET /api/search?q=&limit=10` (key prefix, title words, people,
projects); an exact key match is first.
UI: `Shortcut.sequence`, `Shortcut.listen` + `subscription`, `CommandPalette.withCommand`
and `argument`, `CommandPalette.remote` with a ticket, `ShortcutHelp` from the same list.
Feasible because all of these are in the signatures. Fallback if a command word matches
badly: the command opens the issue's `Select` for that field with `Select.open` instead.

### 5.2 Workflows per project and WIP limits (core: S12, S18, S22)

Behaviour: each project owns its statuses and, in strict mode, its transitions. The issue
page draws the machine and offers only the allowed events; lists and the board refuse
other moves with the server's sentence. A lead edits the workflow with undo and redo;
removing a status that holds issues asks where they go. A column at its WIP limit
refuses a card; a lead may override with a reason, which is audited.
Data: `workflow_statuses`, `workflow_transitions`, `projects.workflow_mode`.
Server rule: `PUT /api/projects/{id}/workflow` takes the whole workflow, the project's
`version` and `remap: { removedKey: targetKey }`; in one transaction it validates (one
initial status, at least one `todo` and one `done`, at most 12 statuses, unique keys,
transition names unique per source, no limit on a done status, limits 1-50, every status
reachable from the initial one in strict mode, a remap for every removed status in use),
rewrites both tables, moves the issues through `writeIssueFields`, and bumps the version.
409 `conflict` when another lead saved first. WIP is in section 3.
UI: `Workflow.toMachine` builds the `Machine` with `current` = the issue's status and
`terminal` false, so reopening stays possible. In a strict project the events are the
transitions out of the current status. In a free project it emits one transition from
the current status to each other status, named "Move to <name>", and none between other
states (so at most 11 arrows, not 132); the status `Select` is the main control there.
`Sortable`, `History`, `Menubar` in the editor; `Kanban.withLimit` and
`Kanban.problemText` on the board as screen 13 says.
Lanes by assignee are extension E8: an `Accordion` section per assignee, each with its
own `Kanban` (id `board-<lane>`), no component limits, the server as guard, at most 12
lanes and "Others". Fallback and core behaviour: the assignee `Select` filter.

### 5.3 The sprint cycle (core: S19, S20)

Behaviour: plan (rank, estimate in the row, capacity per person, velocity hint), start
(commitment frozen), run (burndown per day, scope changes visible), close (open work
carried over by choice), report (printable). Numbers never change after close.
Data: `sprints` commitment columns, `sprint_issues`, `sprint_capacity`, `sprint_days`.
Server rule: `snapshotDay(db, day)` writes `sprint_days` and `project_days` for a
finished day; it runs at startup for every missing day up to yesterday, from the ticker
when the Oslo date changes, and at sprint start and close. Today's point is computed on
read. The report reads `sprint_issues` only: "Committed" = `committed = 1`, "Added after
start" = `committed = 0`, "Removed" = `outcome = removed`, "Completed" and "Not
completed" from `outcome` once closed and from the live status while active. Velocity =
mean `completed_points` of the last three closed sprints of the project.
UI: `Chart.lineRemote` with `Chart.byDate` and a dashed ideal series, `Stat.row`, client
`Table` with `groupBy`, `Sortable`, `Splitter`, `Progress`, the print route.
Feasible: all chart and table parts exist; the time axis is days.

### 5.4 Edits that do not lose work: field merge, conflict view, undo (core: S12, S14, S17)

Behaviour: a field edit shows at once and saves in the background (title: `InlineEdit`
`pending` then `saved` or `failed`; board: `Kanban.saves`; side fields: the control shows
the new value with a small spinner). Two people changing different fields of one issue
never see a conflict. Two people changing the same field: the later one gets the conflict
view with base, theirs and mine. Status changes, sprint moves, deletes and bulk edits
answer with a toast that has Undo for 10 seconds; Ctrl+Z does the same.
Server rule: `PATCH /api/issues/{id}` takes `{ version, set: { field: value } }` or
`{ version, undo: activityId }`. If `version` is current: apply. If older: collect the
fields changed since from `activity.version_after > version` (complete by the "One
writer" invariant); when they do not intersect the keys of `set`, apply on top and
answer 200 with the whole current issue plus `merged: [fields]`; otherwise 409 `conflict`
with `current` and `changedFields`. After a merge the handler validates the whole record
again; a failure is a 409. `PUT /api/issues/{id}` (the full form) never merges. Undo is
the `undo` form (section 3), because the reverse of a strict transition is usually not
allowed. Bulk undo is `POST /api/bulk/{id}/undo`, which restores each issue whose changed
fields were not touched since and reports the ones it skipped.
UI: `InlineEdit`, `Toast.action` and `Toast.key`, `ConflictResolver` (recipe 2) on the
edit form and in a `Modal` for a single-field conflict. For the description the modal
draws `Diff.viewStatic` of theirs against mine above three choices: "Keep mine", "Take
theirs", "Edit merged" (opens the editor with both texts separated by a marker line).
Fallback: if merge proves wrong in tests, PATCH answers 409 on any older version; the
client flow is the same.

### 5.5 Thirty thousand issues: rules, views, bulk, export (core: S9, S11, S16, S17)

Behaviour: the list answers in under 100 ms with any filter; a view stores rule, sort,
columns and density, personal or shared; bulk edit works on "all 3 912 matching" without
loading them and first shows what will and will not change; CSV export of all matching.
Data: `saved_views.json` (`SavedViews.encode`), `bulk_ops`.
Server rule: bulk takes `target: { ids } | { matching: <list parameters>, except }`,
`set` and `dryRun`; at most 5 000 issues (422 `tooMany` with the count). Each issue is
checked against its own project (status exists, transition allowed in strict mode, epic
rule, sprint open, project not archived); WIP is not checked. The answer is
`{ willChange, unchanged, skipped: [{ reason, count, sampleKeys }], singleProject }`.
Without `dryRun` the valid ones are changed in one transaction through
`writeIssueFields` (one `bulk_ops` row with the before-values and the skipped list, one
audit row). What may be set depends on the selection: assignee and priority always;
status as a key when `singleProject`, else as `category: start | done`, resolved per
project to the first doing status or the first done status and applied only where a
transition allows it; sprint as `active`, `next` or `none`, resolved per issue's project
(issues of projects without such a sprint are skipped with that reason), or as an id when
`singleProject`; labels by name, applied where the project has a label of that name;
delete. The dialog disables what the selection does not allow, with the reason.
UI: `ServerList` with `target`, `FilterBar` fields limited by `Rule.withOperators`,
`SavedViews.changes` to store one change per request, the bulk `Modal` with the preview
("3 900 will change, 12 cannot: no transition from Backlog to Done (WEB-14, ...)").
Rule mapping: `Api.Issues.ruleParams : Date -> Rule -> List ( String, String )` uses
`Rule.valuesOf` for choice fields ("is any of" gives `status=a,b`; "is none of" and "is
not" give `statusNot=a,b`) and walks the conditions only for date and empty operators:
dates become `dueFrom`/`dueTo` (relative ones resolved against the date the page passes:
`Settings.today settings |> Maybe.withDefault <today of the session answer>`); `IsEmpty`
on assignee or sprint gives `none`. A nested or "any" group cannot be made in the filter
bar; if a stored view has one, the list shows an `Alert` and ignores that part. elm-test
covers the mapping. Import with a review grid is extension E6 (screen 33).

### 5.6 Relations, health and risk (core: S13, S21; roadmap and suggestions: E1, E2)

Behaviour: blocks, duplicates and relates links with the rules of section 3; "Blocked"
shows on rows, cards and the issue page; closing the last blocker notifies the watchers
of the blocked issue. An epic shows progress by points. A project's health is "On
track", "At risk" or "Off track" on the project cards and the lead's Home.
Server rule, core: working days are Monday to Friday. Health is off track when the
active sprint's remaining is more than 25 % above the ideal line with under 3 working
days left, or an open epic is overdue; at risk when it is 10-25 % above; else on track.
Server rule, E1: an epic's throughput = points closed on its own children in the last 42
days / 30 working days; remaining = open estimated points + open unestimated count x the
project's median estimate; projected finish = today + remaining / throughput working
days. Throughput zero with open work: no projection and the badge "Stalled". "At risk"
when the projection is after the due date; an at-risk epic makes its project at risk.
Server rule, E2: duplicate suggestions rank open issues of the same project by shared
title words weighted by rarity across the project's open titles (computed in Go at
request time), ties by newest, top 5.
UI: `Badge`, `Alert`, `Progress`, `Select.serverSearch` for picking the other issue
(recipe 6). Feasible: all arithmetic is in Go; the client only draws.

## 6. Server

Conventions are COMMON section 1 without change, except: the prefix moves from `/api/v1`
to `/api` (S4), and field edits use PATCH with merge (5.4). File layout as COMMON 1.2
with these area files: `issues.go`, `issue_write.go`, `issue_bulk.go`, `comments.go`,
`links.go`, `visibility.go`, `projects.go`, `workflow.go`, `sprints.go`, `snapshots.go`,
`board.go`, `views.go`, `reports.go`, `search.go`, `notifications.go`, `users.go`; the
seed in `seed.go`, `seed_people.go`, `seed_projects.go`, `seed_issues.go`,
`seed_history.go`, `seed_text.go`, `seed_fixtures.go`.

Routes. "W" = write through the idempotent wrapper. "Slice" = where the route reaches
the shape below ("has" = exists since S1 under `/api/v1` and is renamed in S4). Session
routes, health, demo users and preferences are as COMMON 1.5, 1.7.

| Method and path | Permission | W | Slice | Validates or answers |
|---|---|---|---|---|
| GET `/api/issues` | issue.read | | has, S9 | list contract; filters below |
| GET `/api/issues/summary` | issue.read | | S9 | same filters: `{ total, points, unestimated, open, overdue }` |
| GET `/api/issues/export.csv` | issue.export | | S17 | same filters, COMMON 1.18 |
| GET `/api/issues/{id}`, `/api/issue-keys/{key}` | issue.read | | has, S12 | detail: fields, `descriptionLinked`, workflow with allowed transitions, children, links, watchers, `blocked`, trail |
| POST `/api/issues` | issue.create | W | has, S14 | all fields; status defaults to the initial one; triage rule of section 3 |
| PUT `/api/issues/{id}` | issue.edit | W | has, S14 | full record + `version`; 409 `conflict` with `current` |
| PATCH `/api/issues/{id}` | issue.edit or issue.editOwn | W | S12 | `{ version, set }` or `{ version, undo }`; merge (5.4); transition, WIP, epic rules |
| POST `/api/issues/{id}/rank` | issue.rank | W | S18 | `{ before or after: issueId }` in the same project |
| DELETE `/api/issues/{id}`, POST `/api/issues/{id}/restore` | issue.delete; restore: the deleter within 60 s or trash.restore | W | S17 | soft delete; 409 `hasChildren` |
| POST `/api/issues/bulk` | issue.bulk | W | has, S17 | 5.5 |
| POST `/api/bulk/{id}/undo` | issue.bulk | W | S17 | own operation, not undone, under 24 h old |
| GET `/api/issues/{id}/comments` | issue.read | | has, S13 | paged, oldest first; each with `body` and `bodyLinked` |
| POST `/api/issues/{id}/comments` | issue.comment | W | has, S13 | body 1-10 000 chars, optional `parent` (one level); parses `@first.last` mentions |
| PUT, DELETE `/api/comments/{id}` | issue.comment | W | S13 | author only (admin may delete); `version`; delete leaves a "removed" marker |
| GET `/api/issues/{id}/activity` | issue.read | | has | paged, newest first |
| GET `/api/projects/{key}/activity` | issue.read (not guests) | | S21 | paged, newest first; filters user, kind |
| POST `/api/issues/{id}/links`, DELETE `/api/issues/{id}/links/{link}` | issue.edit | W | S13 | section 3 link rules |
| PUT, DELETE `/api/issues/{id}/watch` | issue.read | W | S12 | self only |
| POST `/api/issues/{id}/triage` | issue.edit | W | S13 | `{ action: accept | duplicate (of) | decline (comment) }` |
| GET `/api/issues/{id}/duplicates` | issue.read | | E2 | suggestion list, top 5 (5.6) |
| GET `/api/projects`, `/api/projects/{key}` | issue.read | | has, S21 | visible ones; detail has workflow, labels, members, health |
| GET `/api/projects/{key}/overview` | issue.read | | S21 | the numbers and the created-versus-closed series of screen 11 |
| GET `/api/workflow-templates` | issue.read | | S22 | the three templates, names in the request's language |
| GET `/api/projects/key-free?key=` | project.create | | S22 | `{ free: bool }` |
| POST `/api/projects` | project.create | W | S22 | key format and uniqueness, template, members; statuses named in the creator's language |
| PUT `/api/projects/{id}` | project.manage | W | has, S21 | `base` (the values the form was opened on), 409 `conflict` per field; archive needs no active sprint |
| PUT `/api/projects/{id}/workflow` | workflow.manage | W | S22 | 5.2 |
| PUT `/api/projects/{id}/members` | project.manage | W | S21 | `userIds`, or `add` and `remove`; at least one lead; cannot remove an assignee of open issues without `unassign: true` |
| POST, PUT, DELETE `/api/projects/{id}/labels[/{labelId}]` | project.manage | W | has, S21 | name unique in project, colour from the list |
| GET `/api/projects/{key}/backlog` | issue.read | | S20 | triaged open issues by rank, at most 2 000, `truncated` |
| GET `/api/projects/{key}/board?scope=` | issue.read | | has, S18 | columns with `limit`, `count`, at most 50 cards each, `more` |
| POST `/api/board/move` | board.move | W | S18 | `{ issue, version, status, before or after, override, reason }` |
| GET `/api/sprints?project=`, `/api/sprints/{id}` | issue.read | | has, S19 | list contract; detail: issues by outcome from `sprint_issues`, burndown days, capacity, velocity |
| POST `/api/sprints`, PUT `/api/sprints/{id}` | sprint.manage | W | has, S19 | dates, name unique in project, `version`; closed is read-only |
| PUT `/api/sprints/{id}/capacity` | sprint.manage | W | S20 | points 0-200 per member |
| POST `/api/sprints/{id}/start`, `/close` | sprint.manage | W | has, S19 | section 3 sprint rules |
| GET `/api/print/sprint/{id}` | issue.read | | S19 | everything the print page needs in one answer |
| GET `/api/views?scope=`, POST, PUT, DELETE `/api/views[/{id}]` | view.save (`shared` needs view.share) | W | has, S16 | `json` is a JSON object of at most 16 KiB; own views only, shared ones by their owner or admin |
| GET `/api/dashboard/{tile}` | issue.read | | has, S23 | `mine`, `due`, `blocked`, `untriaged`, `burndown`, `created-closed`, `by-status`, `my-projects` |
| GET `/api/reports/velocity`, `/api/reports/velocity/export.csv` | report.read | | S23 | `project`, `from`, `to` (at most 24 months) |
| GET `/api/search?q=&kind=&page=` | issue.read | | has, S15 | 2-100 chars; `c.issueScope`; no people for guests |
| PUT `/api/session/project` | issue.read | W | S15 | `{ project }` visible and not archived |
| PUT `/api/profile` | (self) | W | S24 | name, title, colour; `version` |
| GET, PUT `/api/notification-settings` | (self) | W | S24 | `{ kind: bool }` for the known kinds |
| GET `/api/notifications`, POST `/api/notifications/read`, `/dismiss` | (self) | W | S24 | grouped per issue (below); `{ issues }` or `{ all: true }` |
| GET `/api/changes?since=` | issue.read | | S24 | COMMON 1.17, plus `unread` |
| GET `/api/users`, POST `/api/users`, PUT `/api/users/{id}` | issue.read (guests: only people on their own issues) / user.manage | W | has, S25 | email unique; cannot deactivate or demote the last admin or oneself |
| GET `/api/roles` | role.read | | S25 | roles, permissions, grants |
| GET `/api/audit`, `/api/audit/export.csv` | audit.read | | has, S25 | COMMON 1.9 |
| GET `/api/projects/{key}/roadmap`, `/api/projects/{key}/schedule?from=&to=` | issue.read | | E1 | at most 60 epics; at most 300 events, `truncated` |
| GET, POST `/api/releases`, GET, PUT `/api/releases/{id}`, POST `.../release`, GET `.../notes-draft`, GET `/api/print/release/{id}` | issue.read / release.manage | W | E3 | name unique in project; open issues need `moveOpenTo` |
| GET `/api/reports/flow`, `/cycle-time`, `/aging` | report.read | | E4 | scatter capped at 400 points |
| GET `/api/trash`, DELETE `/api/trash/{id}` | trash.restore (purge: user.manage) | W | E4 | purge of an epic with children: 409 `hasChildren` |
| POST `/api/issues/{id}/attachments`, GET, DELETE `/api/attachments/{id}` | issue.comment / issue.read | W | E5 | 2 MiB each, 10 per issue |
| POST `/api/imports/preview`, `/api/imports` | issue.import | W (both) | E6 | body cap 2 MiB; the preview writes only its stored answer and an audit row |
| GET `/api/calendar?from=&to=&projects=` | report.read | | E9 | at most 62 days and 300 events, `truncated` |

Issue list filters (COMMON 1.12; an unknown parameter, value or sort key is 422):
`project` (keys), `status` (needs exactly one project), `category` (`todo`, `doing`,
`done`, `open` = not done), `type`, `priority`, `assignee` (ids, `me`, `none`),
`reporter` (ids, `me`), `sprint` (ids, `active`, `none`), `label` (names), `parent`
(key), `blocked`, `overdue`, `triaged`, `watching`, `archived`, `from`/`to` (updated),
`dueFrom`/`dueTo`, `createdFrom`/`createdTo`; the negations `statusNot`, `typeNot`,
`priorityNot`, `assigneeNot`, `labelNot`, `sprintNot`; `q` (title `LIKE`, or an exact key
or number). `release` arrives with E3. Sort keys: `key`, `title`, `status`, `priority`,
`estimate`, `assignee`, `sprint`, `due`, `created`, `updated`, `rank`. Multi-column sort:
the first column only. `Api.listUrl` maps `ServerList.Request` (`offset`, `limit`) to
`page` and `pageSize`.

Concurrency: `version` on issues, comments, projects, sprints, saved views and users
(and releases in E3). The conflict showcase is the issue (form and field level).

Key links: comment and description answers carry `bodyLinked` / `descriptionLinked`,
made in Go (`regexp`, no Elm package): each `[A-Z]{2,5}-\d+` outside code spans and
existing links that names an issue visible to the caller becomes
`[WEB-311](/issues/WEB-311)`. The raw text is what editors load. `CommentThread` and
`Markdown` draw the linked text; an internal link goes through `Browser.application`'s
`onUrlRequest`, so no `customLink` is needed.

Notifications are written by `notify(tx, kind, issue, actor)` in the same transaction as
their cause: assigned to you, mentioned, comment on a watched issue, status change of a
watched issue, a blocker closed, sprint started or closed (members). Never to the
actor, never for a kind the receiver switched off in `notification_settings`. Reporter,
assignee and commenters watch automatically. The list endpoint groups a user's rows per
issue: one item with the latest sentence, the count of unread rows and up to three actor
names; marking read takes issue ids and marks every row of those issues.
`NotificationCenter` has no per-item menu, so "Stop watching" is the button on the issue
page the item opens.

Simulated activity (`--simulate`, COMMON 1.17; S24). One step picks by weight: a customer
request from a guest (untriaged), an accept of an untriaged issue, an allowed status
move by the assignee (respecting WIP), a comment, an assignment, a link. It calls the
same functions as the handlers and takes its times from the server's clock, so under
`--clock` it advances from the given moment. Activity rows carry the seeded person who acts; the
audit row carries user "System", `idempotency_key = 'sim-<n>'` and the acting person in
`detail`. "A real session changed it in the last 10 minutes" = an `audit_log` row for
that issue (index `(entity, entity_id)`) in that time whose key does not start with
`sim-`. The ticker never touches such an issue, a demo fixture issue, WEB's "In review"
column or API's planned sprint, never starts or closes a sprint, and notifies only for
assignment and mention, so a demo user's bell rises a few times in five minutes, not
every 8 seconds. `TestSimulateKeepsInvariants` runs 300 steps and then checks: no status
outside its workflow, no limited status over `max(limit, its count before the steps)`,
no closed epic with open children, one active sprint per project, `comment_count` equals
the comments, every issue's last `version_after` equals its `version`.
The client polls `GET /api/changes` every 10 s while visible; the answer also carries
`unread`. A page whose entity is named refreshes with `Remote.refresh` /
`ServerList.refresh`, except the board (screen 13) and any page with an open form or
dialog, which show `Alert.stale` with a Refresh action instead.

Export and print, core: server CSV for issues, audit and velocity; `Table.exportCsv` on
backlog and sprint report; print of the sprint report.

Budgets: COMMON 2.6, plus: issue detail 60 ms, board 150 ms, backlog (2 000 rows) 200 ms,
bulk dry run over 5 000 issues 1 s and apply 2 s, workflow save with remap of 3 000
issues 2 s, search 150 ms (title `LIKE` over 30 000 rows; comments are searched only
with E7's FTS tables).

## 7. Cross-cutting

Only what is specific; the rest is COMMON 1.13-1.19 and 2.4.

- Languages: `Copy.elm` is already functions per text. Label names and project names
  are data and are not translated. Status names are data too, but the three workflow
  templates carry both languages and a new project's statuses and transition names are
  created in the creator's language; the seeded projects are English and the README says
  why. Status categories, types, priorities, resolutions, activity kinds, audit actions
  and notification kinds are codes the client translates. Activity sentences are built
  in `Copy/Activity.elm` from kind + field + values in both languages. Server messages
  through `c.say`.
- Theme: `Theme.indigo` (already set in `Main.elm`; plum is Helpdesk's, INDEX 4.1).
  Mode, density and locale in preferences as COMMON 1.14 with
  `Settings.encodePreferences` and `Settings.preferencesDecoder`; the server accepts only
  the nine tokens. The current project and the notification switches are not
  preferences: they have their own routes (section 6).
- Shortcuts: the list in 5.1, one source list in `Shortcuts.elm` used by the listener,
  the palette (`withShortcut`), menus (`Menu.withShortcut`) and `ShortcutHelp`. Single
  keys are not `inInputs`. `Shortcut.conflicts` is asserted empty in an elm-test.
- Command palette: sections Navigation, Create, Switch project, This issue (when one is
  open), Views, Recent, Issues (remote), Projects and people (remote), Preferences
  (switch language, mode, density).
- Saved views: on All issues and My issues; the first five are in the navigation; shared
  views show the owner and are locked for others (`asLocked`).
- Notifications: the bell in `AppShell.actions` is an icon button wrapped in
  `Indicator.count` with the number of unread items (one per issue, the same number as
  the Inbox entry's `SideNav.withCount`): `Indicator.tone Danger`, `Indicator.max 99`,
  `Indicator.id "bell-unread"` named by the button's `aria-describedby`, and
  `Indicator.ariaLabel` "3 unread notifications" in the user's language. The indicator
  is always drawn, also at zero, so the button keeps focus when the poll changes the
  count. The list opens in a `Popover`, the full page is `/inbox`, and a new mention
  while the tab is open also shows a toast.
- Audit screen and activity are separate: activity is the readable history of issues for
  members; audit is every write (including sign-in, export, settings, overrides) for
  admins.
- Unsaved changes: `LeaveGuard` on issue forms, the description editor, the comment edit
  modal, the workflow editor and a non-empty comment draft.
- Accessibility: COMMON 2.8. Specific: the board is fully usable by keys (it is the
  component's only interaction); the state diagram's text is real text; colour never
  carries status alone (priority and type have an icon and a word).
- Floor width 390 px: lists scroll inside their container; the issue page stacks the side
  column under the main one; the planning splitter stacks (`Splitter.stacked`); the board
  scrolls sideways inside its own region.
- Errors: 401 ends the session and keeps drafts (comment draft, form state stay in the
  model); 403 toast naming the permission; 404 the Not found page; 409 per 5.4 or the
  state code's sentence (`wipLimitReached`, `transitionNotAllowed`, `openChildren`,
  `sprintClosed`, `projectArchived`, `undoExpired`, `hasChildren`); 422 on the field;
  500 and offline keep content and offer retry.

## 8. Klar coverage

| Module | Where |
|---|---|
| `Klar`, `Settings`, `Locale`, `Theme`, `Layout`, `Text`, `Icon`, `Card` | everywhere |
| `AppShell`, `SideNav`, `PageHeader`, `Breadcrumbs`, `Tabs` | frame; project tabs as routes |
| `ServerList`, `SavedViews`, `Rule` | All issues, My issues, sprints, users, audit (trash in E4) |
| `FilterBar` (main showcase among the ten) | All issues: 12 fields plus 3 that exist only while one project is chosen, operators limited per field with `Rule.withOperators` including "is none of", quick pills, the rule in the address and in saved views, and the same rule as the target of a bulk edit over all matching |
| `Table` (main showcase among the ten) | every mode in one app: server mode with selection over all matching and bulk actions (All issues); client mode with `groupBy` switched between five groupings, `footerSum` per group and in total, `prepareRows` and `virtual` over 2 000 rows, `rowActions`, `exportCsv` (backlog); `selectable`, `searchable`, `bulkActions` (planning); grouped by outcome (sprint report); children, views (roadmap with `expandedRow` in E1). Harbor also groups a table; Tracker is where grouping, footers, virtual rows and bulk meet on one screen |
| `Kanban` | board (best showcase among the ten) |
| `StateMachine` | issue page, workflow editor, project wizard (best showcase) |
| `InlineEdit` | issue title, view names, label names (best showcase) |
| `CommandPalette`, `Shortcut`, `ShortcutHelp`, `Kbd` | 5.1 (best showcase) |
| `Menubar`, `Menu`, `Toolbar`, `ToggleGroup` | workflow editor, row actions, backlog |
| `Sortable`, `Splitter` | sprint planning, workflow statuses, view order |
| `History` | workflow editor |
| `ConflictResolver`, `Diff`, `LeaveGuard`, `Toast`, `ConfirmDialog`, `Modal`, `Drawer`, `Popover`, `Tooltip` | 5.4 and all pages |
| `Form`, `Form.Spec`, `Form.Layout`, `Form.Submission`, `Form.Check`, `Validate` | issue, project wizard, sprint, user, profile |
| `TextInput`, `PasswordInput`, `NumberInput`, `SearchInput`, `Select`, `MultiSelect`, `DatePicker`, `DateRangePicker`, `Switch`, `Radio`, `SegmentedControl`, `Transfer` | forms, filters, settings |
| `Markdown`, `MarkdownEditor`, `CommentThread`, `Timeline`, `AuditLog`, `JsonViewer` | issue page, project activity, audit |
| `Stat`, `Chart` (line, bar, donut, sparkline), `Progress`, `Badge`, `Tag`, `Avatar`, `Color` | home, reports, sprint, cards |
| `Date`, `Format` | all dates and numbers |
| `NotificationCenter`, `Indicator` | bell (`Indicator.count` on the button) and inbox |
| `ShowMore` | the description and the comments in the board's issue drawer |
| `PermissionMatrix` | roles |
| `CardList`, `ListItem`, `Pagination`, `Search`, `DescriptionList` | projects, home, search, issue, print |
| `Remote`, `RemoteView`, `Ids`, `Alert`, `EmptyState`, `ErrorState`, `StatusPage`, `Skeleton`, `Spinner`, `Link`, `Button`, `Overlay` | everywhere |
| Extensions: `TimeGrid` (E1, E9), `WorkQueue`, `SplitButton` (E2), `Chart` scatter and stacked area (E4), `UploadQueue` (E5), `FileDrop`, `DataGrid`, `Stepper` (E6), `Accordion` (E8) | as named |

About 87 distinct modules in the core, 95 with the extensions. Not used, on purpose:
`Money`, `MoneyInput`, `Budget`, `Workflow*`, `AiChat`, `AiReview`, `Recurrence*`,
`Tree*`, `Cascader`, `VirtualList` (it has one selected row and its rows may not hold
controls, so the planning pane is a `Table`), `BulkBar` (the table's own bar is used),
`Compare`, `Calendar`, `ContextMenu` (Shift+F10 on a table row opens `rowActions`).

Library gaps (the lane writes the request in its report; the orchestrator moves it to
HANDOFF-B.md; the fallback keeps the slice going):

| Need | Request | App-side fallback |
|---|---|---|
| Drag a card between columns | `Kanban`: a pointer drag in addition to "Move to..." | the panel and keys only; README says so |
| A lead's override of a full column | `Kanban`: let the application allow a move into a full column for some users | no component limit for leads, "5 of 5" in the label, the server's 409 and a `Modal` |
| Swimlanes | `Kanban`: lanes over shared columns with shared limits | assignee filter; E8: one board per lane |
| Roadmap bars over time | a horizontal timeline component | grouped `Table` + read-only `TimeGrid.month` spans (E1) |
| Single keys on the focused table row | `Table`: expose the keyboard-current row id, or `onRowKey` | keys act on the selection; Shift+F10 opens the row menu |
| Edit a choice, number or date in place | `InlineEdit` variants for select, number, date | `Select`/`DatePicker` that save on change |
| Row reorder in a `Table` | drag or keyboard reorder of rows | row actions "Move to top/bottom"; `Sortable` on the planning page |
| Group order in a `Table` | `groupBy` with an order function | group texts that sort right by name |
| Totals on a server list | `ServerList`: a totals slot | `/api/issues/summary` drawn as a line above the table |
| Edit, avatars and a menu per comment; `@` completion | `CommentThread`: an edit mode, author as Html; `MarkdownEditor`: a mention picker | `actions` buttons and a `Modal`; plain names; the server resolves `@first.last` |
| Cut a long comment inside the thread | `CommentThread`: collapse a body over n lines (it takes the body as a `String`, so `ShowMore` cannot wrap it) | the thread shows comments in full; `ShowMore` is used in the board drawer, where the app draws the text |
| A menu per notification | `NotificationCenter`: item actions | "Stop watching" on the issue page |
| Threshold or ideal line as an annotation | `Chart.line`: reference lines | a second dashed series |
| A disabled event with a reason in `StateMachine` | `disabledEvent reason` | the app omits the transition and shows an `Alert` with the reason (WIP, open children) |
| Server problems on single `DataGrid` cells (E6) | an attribute for external cell problems | column rules mark cells; server problems per row through `saves` |
| Clipboard | none possible in pure Elm | read-only `TextInput` in a modal |

## 9. Tests

Each Go test name below is added (or, for the existing 18, renamed) by exactly one
slice, named in brackets; later slices may extend it. Section 10 repeats the names per
slice. Target: 125+ functions in the core, every route of section 6 hit.

- Kept from S1 and S2b, renamed in S3 [S3]: `TestMigrationsFreshAndRepeat` (was
  `TestMigrationsAreRecordedAndRepeatable`), `TestSeedDeterministic` (was
  `TestSeedIsDeterministic`), `TestFullSeedSize`, `TestSignIn`, `TestWritesNeedHeaders`,
  `TestIdempotencyReplayReuseMissing` (was `TestIdempotentCreate`),
  `TestIssueListFilters` (was `TestIssueListPagingSortingFiltering`),
  `TestCreateIssueValidation`, `TestPutConflictReturnsCurrent` (was
  `TestUpdateConflictAndActivity`), `TestEpicCannotCloseWithOpenChildren`,
  `TestSprintLifecycle`, `TestProjectsAndLabels` (was `TestProjectsWorkflowAndLabels`),
  `TestCommentReplyEditDelete` and `TestViewsOwnAndShared` (the two halves of
  `TestCommentsAndSavedViews`), `TestReports`, `TestPreferences`, and S2b's
  `TestSprintPlanningScreen` renamed `TestBulkMovesIssuesIntoSprint` (its list
  parameters change in S9, its bulk body in S17). Two keep their old name until the
  slice that changes their rule: `TestRoles` (replaced in S4),
  `TestBulkUpdateIsAllOrNothing` (replaced in S17).
- Contract [S4]: `TestMigration5KeepsOldUsers`, `TestEveryWriteNeedsItsPermission`,
  `TestLeadManagesOnlyOwnProjects`, `TestHealth`, `TestUnknownApiPathIsJson404`,
  `TestUnknownSortIs422`, `TestListInjection`.
- Common [S5]: `TestSecurityHeaders`, `TestNorwegianMessages`, `TestSignInThrottle`,
  `TestDeactivatedUserSessionEnds`, `TestAuditRowPerWrite`, `TestPasswordFormatMigrates`,
  `TestClockFlag` (with `--demo` and `--clock 2026-12-16T10:00:00+01:00` the session
  answer's `today` is `2026-12-16` and a created issue's creation time is within a
  minute of that moment; the flag parser refuses `--clock` without `--demo` and a value that
  is not RFC 3339).
- Schema and visibility [S6]: `TestMigrationsBackfill`, `TestPrivateProjectIsInvisible`
  (walks all read routes), `TestGuestSeesOnlyOwnRequests`.
- Seed [S7]: `TestSeedEdgeCases`, `TestSeedWorkflowsValid`, `TestSeedTextIsVaried`.
  [S8]: `TestSeedHistoryAgreesWithSnapshots`, `TestSeedSprintIssuesAgree`,
  `TestSeedRespectsWipToday`, `TestDemoScriptData`.
- List contract [S9]: `TestIssueSummaryMatchesList`, `TestIssueListNotFilters`,
  `TestMomentsAreUnixMs`.
- Issue writes [S12]: `TestPatchMergesDisjointFields`, `TestPatchConflictsOnSameField`,
  `TestStrictTransitionRefused`, `TestFreeWorkflowAllowsAny`,
  `TestDoneSetsClosedAndResolution`, `TestReopenClearsResolution`,
  `TestUndoStatusBypassesTransition`, `TestUndoExpires`, `TestVersionOnlyWithActivity`,
  `TestGuestEditsOnlyOwnReported`, `TestParentMustBeEpicOfSameProject`,
  `TestIssueNumbersNeverReused`, `TestWatchSelfOnly`.
- Comments, links, triage [S13]: `TestOnlyAuthorEditsComment`, `TestMentionNotifies`,
  `TestKeyLinksOnlyVisibleIssues`, `TestLinkRules`, `TestBlocksCycleRefused`,
  `TestBlockedFlag`, `TestHiddenLinkEnd`, `TestDuplicateClosesAndMovesWatchers` (one case
  per template), `TestTriageActions`, `TestBlockerClosedNotifies`,
  `TestActorIsNotNotified`.
- Forms [S14]: `TestIssueFormFieldMessages`, `TestCreateDefaultsAndTriageRule`.
- Frame [S15]: `TestSearchRanksExactKeyFirst`, `TestSearchRespectsVisibility`,
  `TestCurrentProjectFallback`.
- Views [S16]: `TestViewsLockedForOthers`.
- Bulk, export, delete [S17]: `TestBulkSkipsInvalidAndReports`,
  `TestBulkDryRunWritesNothing`, `TestBulkMatchingWithExcept`, `TestBulkTooMany`,
  `TestBulkAcrossProjects`, `TestBulkUndoSkipsTouched`, `TestExportRowsEqualTotal`,
  `TestExportFormulaGuard`, `TestSoftDeleteHidesEverywhere`, `TestRestoreDeleted`.
- Board [S18]: `TestWipLimitRefuses`, `TestWipOverrideAudited`,
  `TestWipIgnoresUntriagedAndDeleted`, `TestBoardMoveSetsRankAndStatus`,
  `TestBoardCapsCardsPerColumn`, `TestRankMidpointAndRebalance`.
- Sprints [S19]: `TestSprintStartFreezesCommitment`, `TestSprintCloseCarriesOver`,
  `TestClosedSprintIsReadOnly`, `TestOneActiveSprint`, `TestSprintReportStableAfterClose`
  (re-estimate, reopen and delete an issue after close; the report is unchanged),
  `TestScopeAddedAfterStart`, `TestSnapshotDayIsIdempotent`, `TestBurndownTodayIsLive`,
  `TestSprintNotifiesMembers`.
- Backlog and planning [S20]: `TestBacklogOrderAndCap`, `TestVelocityIsMeanOfLastThree`,
  `TestCapacityValidation`.
- Projects [S21]: `TestProjectHealth` (asserts the seeded spread on both sizes),
  `TestProjectOverviewNumbers`, `TestMembersRules`, `TestArchivedProjectIsReadOnly`,
  `TestDeactivatedNotAssignable`.
- Wizard and workflow [S22]: `TestCreateProjectFromTemplate` (both languages),
  `TestWorkflowSaveValidation`, `TestWorkflowRemapMovesIssues`,
  `TestWorkflowUnreachableStatusRefused`, `TestWorkflowConflict`.
- Home and velocity [S23]: `TestDashboardTilesMatchLists`,
  `TestVelocityReportAgreesWithSprints`.
- Live [S24]: `TestSimulateKeepsInvariants`, `TestSimulateSparesFixtures`,
  `TestChangesSince`, `TestNotificationsOwnOnly`, `TestNotificationsGroupPerIssue`,
  `TestNotificationSettingsSkipKinds`, `TestProfileUpdate`.
- Admin [S25]: `TestLastAdminCannotBeDemoted`, `TestDeactivateOffersUnassign`,
  `TestAuditListFilters`, `TestAuditDetailHasChanges`, `TestRolesAnswer`.
- Hardening [S27], the first two not `-short`: `TestListBudgets`,
  `TestDefaultListsUseIndexes`, `TestCleanupOldRows`.
- Extensions: [E1] `TestRoadmapProjectionAndRisk` (two epics sharing a team, a stalled
  epic, an epic with only unestimated children), `TestRoadmapCaps`; [E2]
  `TestTriageSuggestionFindsSeededDuplicates`, `TestTriageQueueScope`; [E3]
  `TestReleaseNeedsOpenIssuesMoved`, `TestNotesDraftGroupsByType`,
  `TestReleaseNameUnique`; [E4] `TestCycleTimePercentiles`, `TestFlowSumsEqualIssueCount`,
  `TestAgingWip`, `TestTrashListAndPurge`; [E5] `TestAttachmentLimits`,
  `TestAttachmentVisibility`; [E6] `TestImportPreviewReportsRows`,
  `TestImportAllOrNothing`, `TestImportExportRoundTrip`; [E7] `TestFtsProbe`,
  `TestSearchFindsCommentText`; [E8] `TestBoardLanesSumEqualsTotal`; [E9]
  `TestCalendarCapsAndVisibility`.

Elm (`tests/`, set up in S10, 25+ cases by S28): `Route` round trip for every route;
`Api.listUrl`; `Api.toSubmission`; `Api.Issues.ruleParams` (each operator, the
negations, relative dates, unsupported groups); `Shortcuts` has no conflicts;
`Nav.currentProject` (a project route changes it, others do not); `ListContext`
previous and next at both ends; `Workflow.toMachine` (strict and free) and the
client-side workflow validation (reachability, unique names); `Sprint.idealLine`;
`Rank` neighbour choice for "move to top"; `Copy.Activity` sentences in both languages;
`Form.Check.roundTrip` for the issue, sprint and project forms.

Browser (`scripts/browser.test.mjs`, split by area past 600 lines: `browser.test.mjs`
for C1-C16 and `browser-journeys.test.mjs` for J1-J17). The 16 common cases of COMMON
4.3 arrive with these slices: C1 and a first C3 (the S2b routes) in S4; C2, C9, C10 in
S10, where C3 moves to the new route table; C4, C12 in S11; C8 in
S12; C5, C6, C7, C13 in S14 (C6 changes the issue through `api` as Ola); C11, C14 in
S15; C15 in S17 (CSV half) and S19 (print half); C16 in S24. Every page slice adds its
routes to C3's sweep. Journeys:

- J1 [S16] Filter and view: add two chips (one "is none of"), save as a view, reload,
  apply the view; the row count equals the API total with the same parameters.
- J2 [S13] Issue life: create, open, edit title in place, "Start work", comment with an
  issue key (it is a link), close; the API shows the status, `closedAt` and the
  activity rows.
- J3 [S12] Forbidden transition: in a strict project the status control offers only
  allowed targets; a direct PATCH to another answers 409 `transitionNotAllowed`; Undo
  after "Start work" puts the old status back.
- J4 [S12] Field merge and conflict: Mia edits the title while `api` as Ola changes
  priority: both hold, no conflict view; both change the description: the conflict modal
  with the diff, "Keep mine" saves.
- J5 [S17] Bulk preview and undo: select all matching a filter that spans two projects,
  set sprint "active": the preview shows changed and skipped counts that equal the dry
  run's; apply; Ctrl+Z; the API shows the old sprints.
- J6 [S17] List keys: select two rows with Space, press `p`, pick; the API shows both
  changed; open a row, `]` goes to the next issue of the page, `u` returns to the list
  with its address.
- J7 [S18] Board: as Mia move a card with keys only; the API shows the new status and
  rank; a move into WEB's full "In review" shows the component's refusal and the card
  stays; a direct `api` move answers 409 `wipLimitReached`; as Ivar the same move asks
  for a reason, goes through, and the audit list has `board.override`.
- J8 [S19, S20] Sprint: as Ivar plan API's next sprint (add two issues from the left
  table, reorder with keys, set an estimate), start it, the report shows the
  commitment; add an issue (it is under "Added after start"); close with carry-over to
  the next sprint; re-estimate a completed issue; the closed report is unchanged.
- J9 [S22] Workflow edit: add a status and two transitions, undo, redo, save; an issue
  of the project shows the new state in its diagram; remove a status in use: remap
  modal, save, the issues moved.
- J10 [S13] Relations and triage: add "blocked by", the Blocked alert shows; a cycle is
  refused on the field; "Close as duplicate" on an untriaged SUP issue closes it with
  the badge "Duplicate of ..." in a Kanban-template project.
- J11 [S15] Palette and navigation: Ctrl+K `WEB-5` opens it; `assign ola` on it sets
  the assignee; `g b` opens the current project's board; opening an API page and then
  `g b` opens API's board, also after reload.
- J12 [S14] Guest: Gus sees only his own requests, creates one (it is untriaged), cannot
  open a WEB address or Hanne's request (Not found), and `api` as Gus gets 403 on a
  status change of his own request.
- J13 [S24] Notifications: `api` as Ola mentions Mia twice on one issue; within the poll
  the bell count rises by one item with "+1 more"; opening it marks both read.
- J14 [S23] Numbers agree: each Home tile's number equals the total of the list it
  opens; the velocity chart's values equal the table beside it; one tile whose URL the
  test blocks shows its own retry while the others stay.
- J15 [S22] New project: create one from the Kanban template in Norwegian; "key is
  taken" appears while typing a used key; the new board has four columns with Norwegian
  names.
- J16 [S21] Archived and deactivated: an archived project's issue page has the banner
  and no write control, and `api` gets 409 `projectArchived`; the deactivated user is
  absent from the assignee picker and marked on their issues.
- J17 [S28] The demo script of section 1, steps 1-10, as one long journey.
- Extensions: JE1 roadmap (the epic's progress equals its children table; the schedule
  shows it as a span), JE2 triage with keys (three issues leave the queue), JE3 release
  (mark released needs open issues moved), JE4 import (a 6-row CSV with `priority =
  Blocker` in one row; fix the cell in the grid; 6 created), JE5 attachment (upload,
  failed upload retried with the same key, download), JE6 lanes (lane counts sum to the
  board total).

Also a keyboard-only run (C11 extended with J7 and J6 in S26) and one run of C3 in
Norwegian, dark and compact (S26).

## 10. Slices

Marks as COMMON 3.5. Rules for every slice:

- Size: 800-1 500 changed lines, at most 3 finished screens. A slice that runs long is
  cut at a green point and marked `[~]` with what is left; the next buffer run finishes it.
- Both languages for every new text, `settings` and `ariaLabel` on every Klar view,
  SPEC/README/FINDINGS kept in step (COMMON 3.4).
- "Tests" lists the Go tests the slice adds (names of section 9) and "Browser" the cases;
  each new route also joins C3's sweep and must pass `checkPage`.
- Verify with the commands of COMMON 3.6: while working
  `GOMAXPROCS=3 $GO test ./server -short -count=1 -run '<the slice's test names joined by |>'`,
  then the whole `-short` run, `npm run build`, klar-lint, `npm run test:elm` (from S10)
  and the browser files (from S4), each through `tail`.
- Must not touch: anything outside `apps/tracker/` and the lane's own line here;
  migrations already committed; and what the slice's own line names.
- Run order: the list order. Counted runs: 26 core slices plus 3 buffer runs = 29, inside
  the 25-35 runs this app can expect; extensions only after S28 or in a buffer run that
  finds nothing to fix. If S19 is not ticked by Fri 18 Dec 12:00, apply section 12's cut
  order to the core at once. The closing slices S26-S28 start no later than Sat 19 Dec
  08:00 (INDEX 5.4), whatever is still open before them.
- "opus" marks a slice that needs design judgement. The orchestrator gives it an Opus
  lane when the run has one free (INDEX 5.5); after one run's wait a Sonnet lane takes
  it with the same "Done when" list and the "If time runs out" line of the slice.
- Porting S2b: a slice whose text has a "Port" line starts by reading the module it
  names, keeps what the line says is kept, and deletes the old route or code only in
  the same slice that lands its replacement. Section 0's table is the full list.

The orchestrator does (collected here; a lane only reports under SHARED):

| When | What |
|---|---|
| before S3 | nothing is uncommitted: run B3's Tracker lane is commit `e2d7892` (S2b below); give the S3 lane that hash |
| after S4 | `apps/apps.json`: add `"browserTests": ["apps/tracker/scripts/browser.test.mjs"]`; if `apps/testkit/app.mjs` exists by then, the lane uses it, else the orchestrator later moves the helpers out of `scripts/server.mjs` |
| after S8 | run `TestFullSeedSize` without `-short`; write seconds and file size into the README; remove any `apps/tracker/data/tracker.sqlite*` so the demo reseeds |
| after S10 | `apps/apps.json`: `"format": ["src", "tests"]`; `verify` now includes `test:elm` |
| after S12 | `apps/apps.json`: add `apps/tracker/scripts/browser-journeys.test.mjs` |
| before S27 | run the full-seed Go tests and `scripts/perf.mjs` alone and give the lane the numbers |
| every run | move the lane's LIBRARY lines to HANDOFF-B.md; COMMON section 6 records `Theme.indigo` for Tracker (INDEX 4.1) and the hash `e2d7892` |

- [x] S1 Server: schema, seed, auth, audit, idempotency, issue API (6899087)
- [x] S2 Shell: sign-in, backlog table, issue page, settings (6899087)
- [x] S2b B3 e2d7892: issue detail and form, project and sprint screens, backlog bulk
  edit, on the old contract (the old plan's "S3"). Not a slice of this plan. It built
  `Page/IssueForm.elm`, `Page/BulkEdit.elm`, `Page/Projects.elm`, `Page/Sprints.elm`,
  the issue page's status change, comments and history in `Main.elm`, and
  `TestSprintPlanningScreen`. Ported by S4, S9, S10 (contract and layout), S11, S12,
  S14, S17, S19, S20, S21, S22 (screens); each of those has a "Port" line.
- [x] S2c B4 3561d36: old-plan S4: board on Kanban with version-checked moves, dashboard charts with a sprint burn-down endpoint, audit log and activity feed. Not a slice of this plan; the board, dashboard, audit and activity slices port them.

- [x] S3 fbd4668 (B9: go test -short 16.5 s alone, under 20 s): committed (orchestrator: go test -short ok, 29 s with six lanes running; gofmt clean); server in 24 files, largest 440 lines, one route table, 21 Go tests. Left: the -short run is over the 20 s of Done when on a loaded machine: re-time it alone before ticking. Needs: S2b.
  Goal: the Go package has the file layout of COMMON 1.2 and a fast test harness.
  Step 0: read `git show --stat e2d7892 -- apps/tracker` and section 0's table; S2b
  touched `server/auth.go` and `server_test.go` only, and both are kept as they are.
  In `SPEC.md` rewrite S2b's "[built, S3]" marks as "[S2b]" so they do not read as this
  plan's S3.
  Server: move code, one file at a time, compiling after each: `routes.go` (the one route
  table `{method, pattern, permission-or-rank, handler}`), `list.go` (`listSpec`,
  `paged`, `where.in`), `messages.go`, `audit.go`; `issues.go` into `issues.go`,
  `issue_write.go`, `issue_bulk.go`, `comments.go`; `projects.go` into `projects.go`,
  `workflow.go`, `sprints.go`, `views.go`; `reports.go` into `reports.go`, `board.go`,
  `search.go`. Tests into `harness_test.go` (seed once per binary into a temp file with
  `sync.Once`, WAL checkpoint, file copy per test) and one `_test.go` per area; rename
  the tests as section 9's first bullet says.
  Client: none. Files: `server/*` and the marks in `SPEC.md` only.
  Tests: the 17 names of section 9's first bullet plus `TestRoles` and
  `TestBulkUpdateIsAllOrNothing` (19 functions, same assertions as before).
  Done when: `go test ./server -short` passes with 19 functions; `gofmt -l server` prints
  nothing; no Go file is over 600 lines; `http.HandleFunc`/`mux.Handle` appear only in
  `routes.go`; the `-short` run takes under 20 s on the lane's machine (reported);
  `npm run build` passes untouched.
  Must not touch: any SQL, any JSON shape, any route path, `src/`.

- [x] S4 e7374be (B12: browser file alone C1+C3 green, teardown clean, 46 s; in apps.json) B6 647d028 (orchestrator: elm-format, gofmt, vet, klar-lint ok; go test -short ok 61.8 s under load; left: run the browser file once after the lane's last edit, then tick; add it to apps.json) B6 lane: applied B5's work; Go -short green (all but one test in one run, the fix then green alone), Elm build ok, lint ok, C1 passes, C3 swept 7 routes clean in the last run; `/issues/new` left out of the sweep until S14 (hidden submit button without name, duplicate id `issue-status`). Left: one full green browser run after the sweep edit (not run, 3 runs used), full -short rerun. Needs: S3. **B9: lane saw C1+C3 green after rebuilding the stale public/main.js (npm run build is needed before the browser file); my rerun: C3 green, C1 "Timed out: Page.navigate" on the first load (browser.mjs 15 s CDP timeout, HANDOFF-B). Still [~]; apps.json browserTests not added yet.** **B11: 2a7f585 harness: the hang was a blocking go build (spawnSync) in startApp; now async with an 8 min kill, /health warm-up, one retry of a timed-out first navigate, bounded teardown; run 3: C1 and C3 green, after-hook timed out (fixed, not re-run). Left: one full run green including teardown, then tick.**
  Goal: the API has COMMON's shape and the role model of section 2.
  Server: migration 5; the 24 permissions and 5 roles as a map; `s.read(permission, h)`
  and `s.write(permission, h)` as the only ways to register (a permission may be a short
  list); "own projects" through `projects.lead` until S6 adds `is_lead`; prefix `/api`;
  `GET /api/health`; JSON 404 for unknown `/api/` paths; camelCase codes; 422 on an
  unknown sort key, filter parameter or value (the parameters the committed client
  sends today, `open` and `state` among them, stay accepted until S9 renames them); one
  paging form (`page`, `pageSize`); preferences as one JSON object with the nine tokens
  (S2b already stores `mode`; the reading of the old `theme` field goes); the demo
  users and passwords of section 2; `GET /api/demo-users` with `--demo`.
  Client: `Api.elm` base path `/api` (one place, line 322 today), no `X-Tracker-Request`
  header, the renamed codes; the sign-in page lists the demo users.
  Port (S2b): the session answer's `permissions` and `leadOf` replace the role checks
  in `Main.elm` (`isAdmin`, `role /= "viewer"`) and the `isAdmin` argument of
  `Projects.view` and `Sprints.view` by a `can : String -> Bool` built from the session;
  every code the four `Page/` modules and `Main.elm` match on is renamed with the
  server (grep the old snake_case codes in `src/` and find none).
  Browser: `scripts/server.mjs` (helpers of COMMON 4.1 at its top unless
  `apps/testkit/app.mjs` exists), `scripts/browser.test.mjs` with C1 and the first C3
  (INDEX 5.3 wants both by Mon 22:00); `package.json`
  gains `test:browser` and `verify` runs it.
  Tests: `TestMigration5KeepsOldUsers` (builds a database at migration 4 with rows first),
  `TestEveryWriteNeedsItsPermission` (walks the route table; replaces `TestRoles`),
  `TestLeadManagesOnlyOwnProjects`, `TestHealth`, `TestUnknownApiPathIsJson404`,
  `TestUnknownSortIs422`, `TestListInjection`.
  Done when: the seven tests pass; `GET /api/health` answers the COMMON shape;
  `GET /api/issues?sort=nope` is 422 with `fields.sort`; no handler compares role ranks
  (`grep -n "rank" server/*.go` finds none outside list sorting) and no Elm module
  compares a role name (`grep -n '"admin"\|"viewer"' src` finds none outside `Copy`);
  C1 passes, and a first C3 as Ada sweeps what exists: the four navigation entries
  (issues, projects, sprints, settings), `/issues/new`, one issue page, one project
  page and one planned sprint's page, each with `checkPage` clean (the first time the
  S2b pages are driven in a browser; what breaks is fixed here, or listed in the
  report for the slice that ports the page and left out of the sweep with a comment
  naming that slice); README lists the eight demo users. SHARED: the `apps.json` line above.
  Must not touch: migrations 1-4; features; the seed beyond users and roles.

- [x] S5 1dba721 (B12 L7: clock + flags, ~110 bilingual messages, six headers, pbkdf2 text format (migration 6), throttle on Server, demo-session + user-menu switch; seven Done-when tests pass; orchestrator: go test -short ok, browser C1+C3 alone; left for S6+: pages do not send Accept-Language (server falls back to the stored locale), no browser case clicks the demo switch, audit codes stay sign_in/sign_out) Clock, both languages on the server, security, flags (sonnet). Needs: S4.
  Goal: the rest of COMMON section 1 for the server.
  Server: `now func() time.Time` on the server, `c.now()` in every handler (no
  `time.Now()` left outside `main.go` and the default clock); `c.say(en, nb)` on every
  message a person can read; the six headers; the Origin check on writes; session cookie
  `SameSite=Strict`; migration 6 and the one-column password format with
  `pbkdf2Rounds = 100_000` (1 000 in tests) and a hash spent on unknown emails; the
  sign-in throttle kept on the `Server` value; sessions join `users.active = 1`;
  `SetMaxOpenConns(4)` with `_txlock=immediate` and every write inside its transaction;
  flags `--host` (loopback only), `--port`, `--db`, `--public`, `--demo`, and
  `--clock <RFC 3339>` (demo only, section 3: `parseFlags` returns an error for
  `--clock` without `--demo` or with a value `time.Parse(time.RFC3339, ...)` refuses,
  and `main` prints it and exits with status 2; the clock is
  `func() time.Time { return given.Add(time.Since(started)) }`, handed to the server
  as `now` and to `seedDemo` as the Oslo date); `today` (`YYYY-MM-DD`, Oslo date of
  `c.now()`) in the session answer; audit rows for sign-in, failed sign-in and
  sign-out; the generic audit row when a handler wrote none.
  Client: `Accept-Language` from `Settings.locale` on every request.
  Browser: `scripts/server.mjs` starts the server with
  `--clock 2026-12-16T10:00:00+01:00` (a Wednesday) unless a case asks for another
  moment; if `apps/testkit/app.mjs` exists it takes the value as an option.
  Tests: `TestSecurityHeaders`, `TestNorwegianMessages` (one failing request per area
  file), `TestSignInThrottle`, `TestDeactivatedUserSessionEnds`, `TestAuditRowPerWrite`,
  `TestPasswordFormatMigrates`, `TestClockFlag`; `TestWritesNeedHeaders` gains the
  Origin case.
  Done when: the seven tests pass; `grep -n "time.Now()" server/*.go` finds it only in
  `main.go` and `store.go`'s default clock; a wrong-password answer with
  `Accept-Language: nb` is Norwegian; C1 and C3 still pass under the fixed clock and the
  session answer it reads has `today` = `2026-12-16`; the README's flag table has
  `--clock` with "demo only"; the seeded demo users of an old database can still sign
  in after migration 6 (the test proves it).
  Must not touch: features; JSON shapes of S4.

- [x] S6 916e3f8 (B12 L7: migrations 7-10 with idempotent backfills, visibility.go applied to every read route, SUP + LAB seed; TestMigrationsBackfill, TestPrivateProjectIsInvisible, TestGuestSeesOnlyOwnRequests pass; orchestrator: go test -short ok 25 s, browser C1+C3; writes do not yet keep the derived columns and delete is still hard (S12+)) Domain schema, visibility, the soft-delete filter (sonnet). Needs: S5.
  Goal: every table of section 3 exists with backfilled rows, and nobody sees what they
  may not.
  Server: migrations 7-10 exactly as section 3's table (releases before the ALTER, the
  five `DROP INDEX`, the `_live` partial indexes, every backfill, `ON DELETE CASCADE` on
  the new child tables); `visibility.go` with `c.visibleProjects()` and
  `c.issueScope(alias)` applied to every existing read route (issues, issue detail,
  comments, activity, projects, board, sprints, dashboard, search, views); literal
  `deleted_at = ''` in every issue query; the guest rule; in the existing seed: LAB
  becomes private, SUP gets the three guests and their requests, one user deactivated.
  Client: only a decoder that a new field breaks.
  Tests: `TestMigrationsBackfill` (a database at migration 6 with old rows: one initial
  status per project, `is_lead` from `lead`, `rank = id * 1024`, no issue untriaged,
  `has_estimate`), `TestPrivateProjectIsInvisible` (walks the read routes of the route
  table as a non-member: 404 or absent), `TestGuestSeesOnlyOwnRequests` (Gus does not get
  Hanne's SUP request from the list, the detail, search or comments).
  Done when: the three tests pass; `EXPLAIN QUERY PLAN` of the default issue list names
  `issues_updated_live` (asserted in `TestMigrationsBackfill`); all earlier tests pass;
  the lane reports the table list of the migrated database.
  Must not touch: handlers' write rules (S12 and later); the client.

- [x] S7 (B14: full seed builds in 7-12 s under load per L12, TestDemoScriptData 16.7 s + TestFullSeedSize 1.7 s by me after S8; the 22 s/214 s were a slow test query, fixed in ba97435) 0e0b9ee (orchestrator: go test -short ok, browser 2/2; only the 15 s full-seed time is open - re-time on a quiet machine; 22 s was under six lanes) B13 L7: done (seed split into 6 files, 5 new tests, full seed 22 s, over 15 s); left: none for S7 Done-when except full-seed speed. Seed, part 1: people, projects, workflows, issues, text (sonnet). Needs: S6.
  Goal: `seedDemo(store, today, size)` with two sizes and believable content, final
  states still drawn directly (no replay yet).
  Server: `seed.go` (sizes, entry point, `--seed-size`, `meta.seed_version`, the exit
  with the reset instruction on a mismatch under `--demo`), `seed_people.go`,
  `seed_projects.go` (templates with both languages, limits, transitions, labels,
  releases, sprints with names and goals), `seed_issues.go` (distributions of section 3
  step 3, relative to `today`, links, watchers, labels, untriaged issues with the
  near-duplicates), `seed_text.go` (title parts, description builders), the hand-written
  core of 24 issues and the edge cases in `seed_fixtures.go`;
  `scripts/run.mjs --reset-demo`; `main.go` passes the Oslo date.
  Tests: `TestSeedEdgeCases` (every key of section 3's list), `TestSeedWorkflowsValid`
  (every seeded workflow passes the validator of 5.2 as far as it exists: one initial,
  a todo and a done status, unique transition names per source), `TestSeedTextIsVaried`
  (no "Test", no lorem ipsum, at most 3 issues per title in the small seed);
  `TestSeedDeterministic` compares row counts of every table and a checksum of `issues`
  and `comments`.
  Done when: the three tests pass on the small seed; the small seed takes under 1 s and
  the lane reports the row count per table; every status of every issue belongs to its
  project's workflow; README lists the edge-case keys and says seed text is English; C1
  and C3 still pass.
  Must not touch: handlers; the client.

- [x] S8 ba97435 + 108f55e (orchestrator: go -short ok, full seed TestDemoScriptData 6.4 s + TestFullSeedSize 1.1 s, browser 2/2) (B14 L19: step 9 done, situational comments via id hash in seed_text.go/seed_issues.go, TestSeedCommentsAreSituational, full seed tests pass, browser 2/2) (orchestrator: go -short ok, full seed TestDemoScriptData + TestFullSeedSize PASS, browser 2/2; left: step 9 situational comments) B14 L4: done for the four tests (replay in seed_history.go with container/heap, applyEvent, WIP from 30 days with put-back, sprint start/close with carry-over, day rows at midnight for the whole window (no 6-month fallback needed), audit 60 d, notifications 14 d; snapshots.go; TestSeedHistoryAgreesWithSnapshots, TestSeedSprintIssuesAgree, TestSeedRespectsWipToday, TestDemoScriptData, TestSmallSeedSize pass; small seed 330 issues, 1 740 activity, 0.06-0.2 s); left: step 9 situational comments (comments are still the S7 generic texts), WEB-311/API-87 exist only in the full seed, full-seed run and timing not done (orchestrator). Seed, part 2: the replayed history and the demo fixtures (opus). Needs: S7.
  Goal: activity, sprint membership, snapshots and commitments come from one replay and
  agree with each other; the demo script's records exist.
  Server: `seed_history.go` implementing steps 4-10 of section 3 (lives, the event
  queue, `applyEvent`, WIP from 30 days back with put-back, sprint start and close
  events, day rows at midnight, situation comments, notifications, audit rows);
  `seed_fixtures.go` gains the demo fixtures; `snapshots.go` gets the pure functions the
  replay and (later) `snapshotDay` share.
  Tests: `TestSeedHistoryAgreesWithSnapshots` (recomputes one sprint's burndown and one
  project's `project_days` from `activity`), `TestSeedSprintIssuesAgree` (for every
  closed sprint: committed sum = `committed_points`, completed sum = `completed_points`;
  every issue's last `version_after` = its `version`), `TestSeedRespectsWipToday` (no
  limited status over its limit at `today`), `TestDemoScriptData` (every fixture of
  section 3 on the small seed; the full seed in the non-short test).
  Done when: the four tests pass; the small seed stays under 1 s with at most 2 000
  activity rows; `TestSeedDeterministic` still passes; the lane reports small-seed row
  counts per table. If the replay cannot agree with the snapshots in this run: write
  day rows for the last 6 months only, mark `[~]` and say so.
  Must not touch: handlers; the client. SHARED: the full-seed run.

- [x] S9 (B14: C3 asserts the planned sprint lists candidates, seeded views use category=open + TestSeedSavedViewsAreValidQueries; committed with S8, see S8 line) 24b1732 (orchestrator: go ok, browser 2/2; left: confirm C3 visits the planned sprint page (unchecked), seed saved view still stores open=1) B13 L19: done (Moment type = Unix ms on every read route, session zone, 30 filters incl. 6 negations, 11 sort keys, /issues/summary, client Posix decoders + category=open); left: none for Done-when except orchestrator full verify. Server list contract: moments, zone, filters, summary (sonnet). Needs: S6.
  Goal: the issue list answers every filter and sort of section 6, and JSON has one
  time format.
  Server: every moment in JSON as Unix milliseconds in `...At` fields; `zone` in the
  session answer (`today` is there since S5); all filters including the six negations and
  `archived`, 422 for `status` without exactly one project; the 11 sort keys;
  `GET /api/issues/summary`; `q` as title `LIKE` with `ESCAPE`, or an exact key or number.
  Client: decoders for the millisecond fields (`Time.millisToPosix`) in `Api.elm`.
  Port (S2b): the list addresses the S2b pages build by hand take the section 6 names
  (`Page/Sprints.elm`: `sprint=none&open=1` becomes `sprint=none&category=open`;
  `Page/BulkEdit.elm`: `state=planned,active` stays a sprint-list filter and is in the
  sprint list's allowed set); after this slice the server accepts no parameter outside
  section 6, and `TestBulkMovesIssuesIntoSprint` uses `category=open`.
  Tests: `TestIssueSummaryMatchesList`, `TestIssueListNotFilters`,
  `TestMomentsAreUnixMs` (walks every read route's answer for RFC 3339 strings);
  `TestIssueListFilters` becomes table-driven with one case per filter;
  `TestUnknownSortIs422` gains unknown filter values.
  Done when: the three tests pass and `TestIssueListFilters` has a case per filter of
  section 6; `summary.total` equals the list's `total` for five filter sets; the
  session answer has `zone.changes` for three years; `GET /api/issues?open=1` is 422;
  `npm run build`, C1 and C3 pass, and C3's visit of the planned sprint's page still
  lists candidate issues.
  Must not touch: write rules; the seed.

- [x] S10 88e583a (B16 orchestrator: build, elm-test 50, go -short ok, browser 5/5 alone after merging track A's language pin 64a3f0d (C1 was red twice before it: the browser turned Norwegian); L7 lane: Route/Context/Navigation/Ui/Api.Issues/Preferences/Events/Pages/UserMenu, Page.SignIn/Issues/Issue/Settings/NotFound, Main 1859 -> 598, port savePreferences, boot.js per COMMON 1.14, RouteTest + ApiTest, C2 C9 C10, C3 reads the route list from RouteTest; left: C3 skips checkPage on the issue form until S14) Client restructure, elm-test, navigation shell, C2 C9 C10 (sonnet). Needs: S9.
  Goal: the client has the module layout of COMMON 1.15 with no change in what it does.
  Client: `Route.elm` (the 15 routes that exist today, section 0; later slices add
  theirs), `Context.elm` (with `settings`, `can`, `currentProject`, `today`, `zone`),
  `Api.elm` (`Failure`, `toProblem`, `toSubmission`, `listUrl`), `Api/Issues.elm`,
  `Page/SignIn.elm`, `Page/Issues.elm` and `Page/Issue.elm` (the backlog and the issue
  page moved out of the 1 554-line `Main.elm`, unchanged),
  `Page/Settings.elm` (appearance: language, mode, density, stored on the server and
  through the `savePreferences` port), `Page/NotFound.elm` (Not found and No access),
  `Ui.elm` (status, priority, type badges), `Main.elm` under 600 lines; `SideNav` with
  the entries that exist; path routes as recipe 10; 401 handling and return to the asked
  address; `Time.customZone` from the session; document titles; `public/boot.js` and
  `index.html` as COMMON 1.14; the theme stays `Theme.indigo`.
  Port (S2b): `Page/IssueForm.elm`, `Page/BulkEdit.elm`, `Page/Projects.elm` and
  `Page/Sprints.elm` stay where they are and keep their behaviour; their `init`,
  `update` and `view` take `Context` in place of `Settings` and the `isAdmin`/`can`
  argument, their `Target` types move into `Route.elm`, and their decoders and
  requests move to `Api/Projects.elm` and `Api/Sprints.elm` only if the module would
  otherwise pass 800 lines. `Copy.elm` (948 lines) is split by area into `Copy.elm`
  (frame and shared words), `Copy/Issue.elm`, `Copy/Project.elm`, `Copy/Sprint.elm`,
  functions moved without rewording. `Page/Sprints.elm` (934) is the one module allowed
  over 800 lines until S19 splits it.
  elm-test: copy the `test-dependencies` block of `apps/calendar/elm.json` into
  `apps/tracker/elm.json` by hand (`elm-explorations/test` 2.2.1 direct, `elm/random`
  1.0.0 indirect; no `elm install`); `package.json` scripts `test:elm` and `verify` per
  COMMON 1.20; `tests/RouteTest.elm`, `tests/ApiTest.elm`.
  Browser: C2, C9, C10; C3 reads its routes from the same list as `Route.elm`'s test.
  Done when: no Elm module but `Page/Sprints.elm` is over 800 lines and `Main.elm` is
  under 600; every address of section 0's route list still opens its page (C3);
  klar-lint has
  0 errors and 0 unverified warnings; `(cd $APP && npm run test:elm 2>&1 | tail -40)`
  shows 10+ passing cases; C1, C2, C3, C9, C10 pass; preferences survive sign-out and
  sign-in. SHARED: the `apps.json` format line.
  Must not touch: `server/`; the behaviour of the moved screens and of the four S2b
  page modules.

- [x] S11 f7e6bbbf (B17 orchestrator: build, elm-test 72, browser 10/10 alone; L4 lane: default sort via ServerList.setDefaultSort, Open row action as Menu.link, C4c bulk change of two ticked rows, C4d sort in address) 41a63b4f (B16 orchestrator: build, elm-test 72, browser 8/8 alone; L15 lane: /issues on ServerList with filter bar (project/type/priority/assignee/status category/due/flags; status/sprint/label only for one project), Open/Assigned to me/Overdue pills, totals line from /api/issues/summary, ?parent= tag, row actions Open + Assign to me, address round trip, C4 C4b C12, RuleParamsTest 22; left: browser assertion for the bulk dialog on two ticked rows, open-in-new-tab row action (needs Menu.link), default sort arrow (ServerList clears sort), SPEC/README/FINDINGS, C10 flaked once in four runs) All issues on ServerList (sonnet). Needs: S10.
  Goal: one list done to the bar that every later list copies (recipe 11).
  Client: `Page/Issues.elm` on `ServerList` (`viewTable`, `viewFilterBar`): the filter
  fields and per-project fields of screen 5, quick pills, `Api.Issues.ruleParams` with
  `Rule.valuesOf`, the query in the address (compare before `fromQueryString`), the
  totals line from `/api/issues/summary`, the `?parent=` tag, row click and row actions
  (open, open in new tab, assign to me), empty and failed states, `Remote.unauthorized`
  checked before `ServerList.got`.
  Port (S2b): the backlog's plain server `Table`, its four filter `Select`s (project,
  type, priority, scope) and `filterChanged` with the hand-wired page reset are
  replaced by the `ServerList` and its filter bar (this is what FINDINGS entry 2 asked
  the next slice to try: strike it and record whether the code went away). The "Bulk
  edit" button and `Page/BulkEdit.elm` stay as they are, fed the ticked ids from the
  list's selection; S17 ports the dialog. The "New issue" action keeps opening
  `/issues/new`.
  elm-test: `ruleParams` (each operator, negations, relative dates, an unsupported
  group), `listUrl`.
  Browser: C4, C12.
  Done when: C4 and C12 pass; the address survives reload; the totals line equals
  `/api/issues/summary` for the same address (browser assertion through `api`); choosing
  one project adds the status, sprint and label fields and choosing a second removes
  them and their conditions; ticking two rows and using S2b's bulk dialog still
  changes both (browser assertion through `api`); `grep -n "filterChanged" src` finds
  nothing; elm-test has 18+ cases.
  Must not touch: `server/` except a bug the cases find (reported).

- [x] K1 0325e74c (B19 orchestrator: gofmt, vet, go -short 9 s, elm-test 85, browser 10/10 + journeys 6/6 with lanes running). B19 L8 lane: done: server onto klar-go (7649 to 7138 non-test lines), all checks green, GAP list in FINDINGS.md; left: nothing. K1: server onto klar-go (BRIEF klar-go 3; one slice, no new feature; the orchestrator gives it when the next slice is a server slice anyway, never with the closing slice)
- [x] BUF1 e9f84627 (B17: all COMMON 3.6 checks green per L15 lane, browser 10/10 alone, klar-lint 0 warnings, README numbers current; optional seed step 9 (comment variants, read-through) not done) Buffer run: green and whole (sonnet). Needs: S11.
  Goal: every command of COMMON 3.6 is green, every `[~]` remainder of S3-S11 is done.
  No new screen or route. If nothing is red or left: raise the comment variants of seed
  step 9 and read every seeded description of the hand-written core for sense.
  Done when: all checks green; no `[~]` above this line; README numbers current.

- [x] S12 1564e2a7 + fa0f1370 + 2488dc2e + ff2d9e1b (B19 orchestrator: gofmt, vet, go -short 8 s, browser 10/10 alone, journeys 6/6 by lane; transition check on PUT/bulk/board, grep holds; main.js 4.37 MB is 84 % library code: handed to HANDOFF-B, not an app fault). B18 orchestrator: 1564e2a7 + fa0f1370 + 2488dc2e (final: build, elm-test 85, browser 10/10 + journeys 6/6 alone; LEFT for the tick: Done-when grep 'UPDATE issues SET' still matches store.go/seed.go/seed_issues.go, PUT/bulk/board skip the transition check (S14/S17/S18 may absorb), main.js 4.37 MB > 3.5 MB) (build, elm-test 85, browser 10/10 + journeys 5/5 alone, go -short 13 s at 1564e2a7); B18 L3 lane (opus): PATCH with merge/undo/transitions, writeIssueFields as the one writer, watch routes, 13 Go tests pass; client: Page/Issue.elm with InlineEdit title and due, StateMachine via Workflow.elm, Selects for status/priority/assignee/estimate with inline Retry, description editor + conflict modal with Diff, Timeline history, watch, Undo toast, keys s a p e w m u Ctrl+Z; elm-test 82; browser-journeys J3 J4 C8 + title offline pass. B18 L12 lane: browser-journeys made reliable (cause: signIn returned right after clicking Sign in, and the next goto aborted the POST, so no cookie; fixed in scripts/server.mjs by waiting for the app; 3 green runs in a row), Page/Issue.elm split into Issue (772), Issue/Types, Issue/View, Issue/Sync (no behaviour change), breadcrumbs, `[` `]` through ListContext (Main keeps the list's keys across list -> issue -> issue; elm-test 85, journey case added), the page takes focus so its keys reach Shortcut.listen. B18 L20 lane: sprint, epic and labels controls on the issue page (Issue/Scope, Issue/Send; options from `/sprints?project=`, `/issues?project=&type=epic`, project detail; save at once with failed/Retry, disabled with the permission named), LeaveGuard wired in Main (links, Back/Forward, description editor dirty), journeys case for sprint + label + leave question (6/6 alone), SPEC/README (Against the bar)/FINDINGS updated; build, klar-lint 0 warnings, elm-test 85, browser 10/10 + journeys 6/6, check-text clean; Go untouched. Left: PUT/bulk/board skip the transition check (S14/S17/S18), `UPDATE issues SET` still in store.go (migrations) and seed.go (Done-when grep not literally met), main.js 4.37 MB. B19 L4 lane: done: PUT (full form and board move), bulk and PATCH all call checkTransition before writeIssueFields (bulk reports it per issue in failures, 422); Go tests TestPutRefusesStrictTransition, TestBulkRefusesStrictTransition, TestBoardMoveRefusesStrictTransition (409 transitionNotAllowed), board test now picks an allowed move; `grep -n "UPDATE issues SET" server/*.go` now finds issue_write.go only (derived backfills, rank helper and the seed touch-ups moved there); go -short ok, build ok, browser 10/10 + journeys 6/6; left: main.js 4.37 MB > 3.5 MB: measured 3.67 MB (84%) is library (Klar.Internal CSS 0.87, Table 0.44, Form 0.17, Chart 0.17, Markdown 0.15), app 0.33 + other 0.36; cannot be met from the app, library request (FINDINGS). The S12 The issue page, done to the bar (opus). Needs: S11.
  Goal: one detail page that every later page copies: optimistic field edits with merge
  and undo.
  Server: `writeIssueFields` as the one writer; `PATCH /api/issues/{id}` with `set`,
  merge and `undo` (5.4, section 3); strict and free transitions; done, reopen and
  `started_at` rules; `issue.editOwn`; allowed transitions, `blocked`, watchers and
  `descriptionLinked` (plain copy until S13) in the detail answer; watch routes.
  Client: `Page/Issue.elm` as screen 7 without comments editing, relations and triage:
  `InlineEdit` title, `StateMachine` through `Workflow.toMachine` (this slice creates the
  app's own pure module `src/Workflow.elm` with `toMachine`; S22 extends it), side controls that
  save on change with the inline failure and Retry, description view and editor, History
  on `Timeline` with `Copy/Activity.elm` and the description `Diff`, watch button, the
  single-field conflict `Modal` (resolver, and the diff with three choices for the
  description), Undo toast for status, page keys `s a p l e w`; `Main` keeps
  `ListContext` and the page has `[`, `]`, `u`.
  Port (S2b): the page S2b built (moved to `Page/Issue.elm` in S10) is the starting
  point, not a blank file. Kept: the status `Select` (it becomes the side control and
  now saves with PATCH; the `StateMachine` beside it offers the same moves), the
  generation number that drops stale answers, the Edit link to S2b's form route, and
  the comment list with its `TextArea` and `Api.KeyBook` draft, untouched until S13.
  Replaced: the `DescriptionList` of fields by the side controls; the history list by
  the `Timeline`; the PUT on status change by PATCH.
  elm-test: `Workflow.toMachine` strict and free; `Copy.Activity`; `ListContext`.
  Tests: `TestPatchMergesDisjointFields`, `TestPatchConflictsOnSameField`,
  `TestStrictTransitionRefused`, `TestFreeWorkflowAllowsAny`,
  `TestDoneSetsClosedAndResolution`, `TestReopenClearsResolution`,
  `TestUndoStatusBypassesTransition`, `TestUndoExpires`, `TestVersionOnlyWithActivity`,
  `TestGuestEditsOnlyOwnReported`, `TestParentMustBeEpicOfSameProject`,
  `TestIssueNumbersNeverReused`, `TestWatchSelfOnly`.
  Browser: `scripts/browser-journeys.test.mjs` with J3, J4; C8 (Vera on the list and the
  issue page: controls disabled with the permission named, 403 from `api`).
  Done when: the 13 tests pass; J3, J4, C8 pass; the title edit shows pending, saved and
  failed (offline) in a browser case; `grep -n "UPDATE issues SET" server/*.go` finds it
  only in `issue_write.go` and the rank helper; posting a comment from S2b's box still
  works (asserted at the end of J3 through `api`). If time runs out: the Go side and the
  page without the description diff modal; mark `[~]`.
  Must not touch: the list page beyond `ListContext`.

- [x] S13 B20 da00fae9 (orchestrator: gofmt, vet, go -short 8 s, build, elm-test 88, browser 10/10 + journeys 10/10 alone; journeys now in package.json test:browser; left to S14: Go asserts for untriaged; Resolve not built, the server keeps no resolved state). B19 orchestrator: 817d59f4 (server only: gofmt, vet, go -short 11 s, browser 10/10 by lane, journeys 6/6 for me); LEFT: all client work (CommentThread, decoders, relations block, triage banner, descriptionLinked, children table, epic progress, J2, J10, WEB-8/9 checks), SPEC/README/FINDINGS. B19 L26 lane: done server only (comments reply/edit/delete, mentions, bodyLinked/descriptionLinked, links+cycle+hidden ends, closeAs, triage, notify; 11 Go tests green, browser.test.mjs 10/10); left: all Elm (CommentThread, relations block with Select.serverSearch, children table/progress, triage banner, breadcrumbs), J2/J10, browser-journeys, docs. Needs: S12. B20 lane: client done (Discuss/Relations modules: CommentThread with reply, edit, delete, load more; relations with Select.serverSearch; triage banner and modal; duplicate badge; epic children table and progress; conflict from Remote.extension; server: links/untriaged in PATCH answers); J2, J10, comment life, WEB-8/9 case pass (browser-journeys 10/10), browser 10/10, elm-test 88; left: comment resolve (server has none), Go tests for untriaged field.
  Server: comment replies, edit, delete with `version`; `@first.last` mentions;
  `bodyLinked` and `descriptionLinked` (section 6); `comment_count`; links with all
  rules and hidden ends; `closeAs`; `POST /api/issues/{id}/triage`; `notify` with
  assignment, mention, watched comment, watched status change and blocker closed.
  Client: Comments tab on `CommentThread`, which replaces S2b's comment list and
  `TextArea` (reply, resolve, Edit and Delete as `actions` with the `Modal` and
  `ConfirmDialog`, draft kept on failure and on 401 with one Idempotency-Key per
  unchanged draft as S2b's `Api.KeyBook` did, `m` focuses the box). The thread draws
  each body in full: it takes the body as text, so a long comment cannot be cut inside
  it (`ShowMore` is used in the board drawer, S18; the request is a LIBRARY line of
  this slice's report). Also: relations block with a `Select.serverSearch` picker; children table and
  progress on epics; Blocked alert; triage banner; breadcrumbs with the epic.
  Tests: `TestOnlyAuthorEditsComment`, `TestMentionNotifies`,
  `TestKeyLinksOnlyVisibleIssues`, `TestLinkRules`, `TestBlocksCycleRefused`,
  `TestBlockedFlag`, `TestHiddenLinkEnd`, `TestDuplicateClosesAndMovesWatchers`,
  `TestTriageActions`, `TestBlockerClosedNotifies`, `TestActorIsNotNotified`;
  `TestCommentReplyEditDelete` gains reply, edit and delete.
  Browser: J2, J10.
  Done when: the 11 tests pass; J2 and J10 pass; `WEB-8` (250 comments) opens with paging
  and no console error; `WEB-9`'s 40-line comment draws whole, with its code block
  scrolling inside the comment and no sideways scroll of the page at 390 px; a comment
  naming `WEB-12` shows a link that opens it without a page load.

- [x] S14 B20 f240f593 (orchestrator: gofmt, vet, go -short 13 s, build, elm-test 93, browser 14/14 + journeys 12/12 alone; guest create bug in another project fixed). B20 lane: done; Page/IssueForm (two columns, MultiSelect labels, ConflictResolver on 409 via Remote.extension, Create and add another, LeaveGuard, draft survives a 401), quick create on c, guest nav and request form, server guest-create fix, Go TestIssueFormFieldMessages + TestCreateDefaultsAndTriageRule + untriaged asserts, elm-test 93, C5 C6 C7 C13 J12 + quick create + C9 Norwegian summary; left: nothing known. Issue forms, the conflict flow, guests (sonnet). Needs: S12.
  Port (S2b): `Page/IssueForm.elm` (625 lines, routes `/issues/new` and
  `/issues/<key>/edit`) is brought to screens 6 and 8, not rewritten. Kept: the `Form`
  declaration (`Fields`, `Values`), `Api.KeyBook`, the 422 mapping to
  `Submission.Rejected` by `Spec.serverKey`, the reload of sprint and epic options when
  the project changes. Changed: one column becomes two (`Form.Layout`); the free
  `TagInput` for labels becomes a `MultiSelect` over the chosen project's labels; the
  `conflict : Bool` with its warning `Alert` becomes `ConflictResolver`; status and
  start date are added; the form is built by a function of the locale, so the error
  summary names fields in the user's language (FINDINGS entry 7), and a language change
  while the form is open builds the new form and fills it with the current values.
  Server: `PUT` full-record rules complete; `POST` defaults and the triage rule; field
  messages in both languages for every rule of the form.
  Client: `Page/IssueForm.elm` for new and edit on `Klar.Form` (screens 6 and 8),
  dependent option lists per project, "Create and add another", `LeaveGuard`,
  `ConflictResolver` on 409 with base, yours, theirs; quick-create `Modal` on `c`; the
  guest's navigation and "My requests" home.
  elm-test: `Form.Check.roundTrip` for the issue form.
  Tests: `TestIssueFormFieldMessages`, `TestCreateDefaultsAndTriageRule`;
  `TestPutConflictReturnsCurrent` gains `current`.
  Browser: C5, C6, C7, C13, J12.
  Done when: the two tests pass; C5, C6, C7, C13 and J12 pass; a server-only rule (parent
  not an epic) lands on its field; two fast submits create one issue (API count); the
  draft survives a 401; in Norwegian the error summary of an empty form names "Tittel"
  (a step added to C9); `grep -n "TagInput\|conflict : Bool"
  src/Page/IssueForm.elm` finds nothing.

- [x] S15 2404278f (B21 L2: Main.elm 1067 -> 770 (Types, AppView), / on every list with a search box, g l and Board follow the current project (signedIn tracks it), people link via Route.issuesWhere, Ctrl+Z in the root list; elm-test 101, browser 14/14 + journeys 17/17 alone; still over 800: Page/Sprints.elm 940 (S19), Page/Issue.elm 846: split first in the next slice that touches them). B20 orchestrator: ffcd3ebf (gofmt, vet, go -short 9 s, build, elm-test 99, browser 14/14 + journeys 13/13 alone); LEFT: split Main.elm (1067 > 800, first), C11 keys only, C14 on /search, check the / search-box ids in the browser, g l and Board on the current project, History shortcuts at the root, people link /issues?assignee=. Frame: shortcuts, palette, current project, search (sonnet). Needs: S12.
  Server: `GET /api/search` (issues, projects, people; `c.issueScope`; exact key first);
  `PUT /api/session/project` and `currentProject` in the session answer.
  Client: `Shortcuts.elm` (one list), sequences, `CommandPalette` with the sections and
  command words of 5.1 and section 7, `ShortcutHelp`, recent issues, `Nav.elm` with the
  navigation of section 4 and the current-project rule, "Switch project",
  `Page/Search.elm`, focus into the page after a route change.
  elm-test: `Shortcut.conflicts` is empty; `Nav.currentProject`.
  Tests: `TestSearchRanksExactKeyFirst`, `TestSearchRespectsVisibility`,
  `TestCurrentProjectFallback`.
  Browser: C11 (as far as built screens allow), C14 on the routes built so far, J11.
  Done when: the three tests pass; C11, C14, J11 pass; typing `s a p` into the comment
  box opens nothing (in C11); the palette finds `WEB-5` first when typed exactly; a
  private project's issue is not found by a non-member.

- [x] S16 c1af39aa (B21 L19: /api/views with scope, share lock, order, version 409; Api/Views, My issues tabs, Views page (up/down, not Sortable; plain list, not Table), nav views; go -short 10 s, elm-test 117 for me; browser 14/14 + journeys 17/17 + views 3/3 alone per lane; apps.json browser-views (add it to package.json test:browser next slice)) Saved views, My issues, the Views page (sonnet). Needs: S11.
  Server: views routes storing `SavedViews.encode` JSON with `scope`, `position`,
  `version`, shared and locked.
  Client: `ServerList.viewSavedViews` wired to the server through `SavedViews.changes`,
  layout stored in the view; `Page/MyIssues.elm` with its three tabs; `Page/Views.elm`;
  the Views section of the navigation.
  Tests: `TestViewsLockedForOthers`; `TestViewsOwnAndShared` gains scope and position.
  Browser: J1.
  Done when: the tests pass; J1 passes; a shared view of Ivar's is listed for Mia with
  its owner and cannot be renamed by her (403 from `api`, control disabled); reordering
  views changes the navigation; C3 covers `/my`, `/my/reported`, `/my/watching`, `/views`.

- [x] S17 6902a84d + 6da29052 (B22 L16: label field + l key, bulk delete with confirm/undo, Main 803 -> 522, Issue 860 -> 739, Sprints 946 -> 524; go -short 9 s, lint, build for me; browser 14+17+3+5 alone per lane) (B22 L6: bulk target ids|matching+except, preview route, skip reasons, undo 24 h, soft delete + restore, CSV export, s a p l keys; go -short 15 s, elm-test 120, lint, build for me; browser 14+17+3+3 alone per lane; apps.json browser-bulk); LEFT: label field in the bulk dialog, bulk delete in the bulk bar, split Main.elm 803 (>800), Issue.elm 860, Sprints.elm 940. Bulk edit with preview, undo, export, delete, list keys (sonnet). Needs: S16.
  Server: bulk with `matching` target, `dryRun`, skip-and-report, the cross-project
  rules of 5.5, cap and `bulk_ops`; bulk undo; soft delete and restore;
  `GET /api/issues/export.csv` and `export.go`.
  Port (S2b): `Page/BulkEdit.elm` (302 lines) keeps its `Modal` and its field
  `Select`s. Its request changes from `{ ids, patch }` to `{ target, set, dryRun }`;
  it gains the preview step between choosing and applying, takes "all matching" as a
  target (the limit FINDINGS entry 11 names; strike it), disables what the selection
  does not allow, and its sprint options come from `active`, `next`, `none` instead of
  the list of sprints when the selection spans projects.
  `TestBulkMovesIssuesIntoSprint` sends the new body.
  Client: bulk actions on the table's bar and the bulk `Modal` with the preview; "all
  matching" through `ServerList.target`; Undo toast and Ctrl+Z; `s a p l` on a selection;
  delete from row actions with Undo; download link; the restore banner on a deleted
  issue.
  Tests: `TestBulkSkipsInvalidAndReports` (replaces `TestBulkUpdateIsAllOrNothing`; the
  rule changed, SPEC updated with the date), `TestBulkDryRunWritesNothing`,
  `TestBulkMatchingWithExcept`, `TestBulkTooMany`, `TestBulkAcrossProjects`,
  `TestBulkUndoSkipsTouched`, `TestExportRowsEqualTotal`, `TestExportFormulaGuard`,
  `TestSoftDeleteHidesEverywhere`, `TestRestoreDeleted`.
  Browser: J5, J6, the CSV half of C15.
  Done when: the 10 tests pass; J5, J6 and C15's CSV half pass; the preview's numbers
  equal the dry run's answer; with a two-project selection the Status field offers only
  the category moves and says why; the server refuses a body with `ids` or `patch` at
  the top level (422), so no caller is left on the old shape.

- [x] dacf618e S18 Board (sonnet). Needs: S12.
  Server: board answer with scope, `limit`, `count`, the 50-card cap and `more`;
  `POST /api/board/move` (transition, WIP by section 3, override with reason, rank);
  the rank helper with rebalance; `POST /api/issues/{id}/rank`.
  Client: `Page/Board.elm` as screen 13: `Kanban` with optimistic `saves` and put-back,
  the two WIP paths (component limit and `problemText` for members; label count, 409 and
  the reason `Modal` for leads), issue `Drawer` (side fields, the description in a
  `ShowMore` cut at 6 lines, the last three comments each in a `ShowMore` cut at 4
  lines, `ShowMore.measure` when the content arrives and on `Browser.Events.onResize`),
  scope switch, assignee `Select`, done columns collapsed at start, `Alert.stale` on outside changes, `Kanban.focusCard` after
  the server confirms; the status change on the issue page uses the same override modal.
  Tests: `TestWipLimitRefuses`, `TestWipOverrideAudited`,
  `TestWipIgnoresUntriagedAndDeleted`, `TestBoardMoveSetsRankAndStatus`,
  `TestBoardCapsCardsPerColumn`, `TestRankMidpointAndRebalance`.
  Browser: J7.
  Done when: the six tests pass; J7 passes for Mia and for Ivar; in J7 the drawer of
  `WEB-9` shows "Show more" under the description, pressing it shows the last line of
  the description, and the 40-line comment has its own "Show more"; the count in a
  column label equals the server's `count`; a rebalance changes no issue's `version` (asserted
  in `TestRankMidpointAndRebalance`).

- [x] 55e60a65 + fc0bcd01 S19 B23 L17 lane: done: 9 Go tests, sprint_issues sync, start/close freeze, report + print endpoints, report page, print page, J8 + C15 print (browser-sprints); left: P/sprints ServerList, sprint form in a Modal (/sprints/new and /edit stay routes), snapshot ticker (Sprints list/report in sonnet)
  Server: `snapshots.go` (`snapshotDay`, startup catch-up, live today); `sprint_issues`
  written by every sprint change through `writeIssueFields`; sprint list on the list
  contract; sprint detail from `sprint_issues` with burndown and capacity; start and
  close with all rules; sprint notifications; `GET /api/print/sprint/{id}`.
  Port (S2b): `Page/Sprints.elm` (934 lines: list, detail with two planning tables,
  start and close dialogs, create and edit routes) is split and ported. Kept: the
  sprint `Form` declaration with `fill` (it moves to `Page/SprintForm.elm` and is shown
  in a `Modal` for new and edit), the start `ConfirmDialog`, the overlay hand-over to
  the shell. Changed: the list of all sprints in a client `Table` at `/sprints` becomes
  the `ServerList` of one project at `P/sprints` (`/sprints` redirects to the current
  project's list, or `/projects` when there is none); the detail page becomes the
  report; the close `ConfirmDialog` becomes the modal that asks where open issues go;
  `/sprints/new` and `/sprints/<id>/edit` leave the route table. The two tables that
  add and remove issues move, code unchanged, to `Page/SprintPlan.elm` at
  `/sprints/<id>/plan`, linked from the report of a planned or active sprint as "Plan";
  S20 rebuilds that page.
  Client: `Page/Sprints.elm` (`ServerList`), `Page/Sprint.elm` (tiles, burndown with
  ideal line, grouped client table with footers and `exportCsv`, start confirm, close
  modal with carry-over choice), `Page/SprintForm.elm` in a modal,
  `Page/PrintSprint.elm`, `public/print.css`, the `printPage` port.
  elm-test: `Sprint.idealLine`.
  Tests: `TestSprintStartFreezesCommitment`, `TestSprintCloseCarriesOver`,
  `TestClosedSprintIsReadOnly`, `TestOneActiveSprint`,
  `TestSprintReportStableAfterClose`, `TestScopeAddedAfterStart`,
  `TestSnapshotDayIsIdempotent`, `TestBurndownTodayIsLive`, `TestSprintNotifiesMembers`.
  Browser: J8 without the planning page (the case fills the sprint through `api`, then
  starts it, adds an issue, closes it and checks the unchanged report in the browser);
  the print half of C15.
  Done when: the nine tests pass; the burndown's last point equals the "remaining" tile;
  a closed sprint shows no write control; the report of API's fixture sprint shows
  commitment, added after start and three carried over; C15 passes in full; no Elm
  module is over 800 lines; `/sprints/<id>/plan` of a planned sprint still adds and
  removes an issue with S2b's tables (C3 visits it, one add asserted through `api`).

- [x] 9de5cffd (B25 L10: Kanban.withTotalCount, hiddenByDefault group column, Button.newTab Print; go -short for me; browser 14/14, board 4/4, sprints 3/3, bulk 5/5, views 3/3, journeys 17/17 (third run; C11/J11 timeouts under load before) per lane) BUF2 Buffer run: green and whole (sonnet). Needs: S19.
  As BUF1, for S12-S19. If nothing is red or left: read every empty state and every
  Norwegian text built so far as a Norwegian speaker would, and fix them.

- [x] 9de5cffd + 01f3bd2f (B25 L15 client: Page/Backlog.elm, Page/Sprints/Plan.elm with Splitter, Sortable ranks, estimates, capacity, Undo; browser 14/14 for me, sprints 4/4, journeys 17/17, elm-test 142 per lane; route /backlog until project routes; Undo inline not toast) (server half: GET /api/projects/{id}/backlog, PUT /api/sprints/{id}/capacity, 3 Go tests; LEFT: the whole client: Api decoders, Page/Backlog.elm, SprintPlan tables, Rank elm-test, J8) S20 Backlog and sprint planning (sonnet). Needs: S18 (rank), S19.
  Server: `GET /api/projects/{key}/backlog`; velocity in the sprint answer;
  `PUT /api/sprints/{id}/capacity`.
  Client: `Page/Backlog.elm` (screen 12: client `Table`, `prepareRows`, `virtual`,
  group-by toggle with texts that sort right, footers, row actions, `exportCsv`);
  `Page/SprintPlan.elm` (screen 16: `Splitter`, the left `Table` with selection and
  `bulkActions`, the `Sortable` sprint list, estimate `Select` per row, capacity meters,
  velocity hint, Undo toasts).
  Port (S2b): `Page/SprintPlan.elm` holds S2b's two tables since S19 (candidates
  loaded 200 at a time, add and remove through the bulk route). This slice replaces
  both: the left table reads `GET /api/projects/{key}/backlog`, the right side becomes
  the `Sortable`, and add, remove and reorder save per move with Undo. Nothing of the
  old tables is left when the slice is ticked.
  elm-test: `Rank` neighbour choice.
  Tests: `TestBacklogOrderAndCap`, `TestVelocityIsMeanOfLastThree`,
  `TestCapacityValidation`.
  Browser: J8 in full.
  Done when: the three tests pass; J8 passes in full; group footers show a count and a
  point sum that equal the API's numbers for the small seed; reordering with keys changes
  the API order; the backlog of WEB (small seed) draws in under 500 ms in the browser
  case; API's planned fixture sprint shows one person over capacity.

- [x] d68f0341 (B25 L23: routes by key, overview/activity, health, archived 409 everywhere, member and label rules, CardList list, overview with chart, settings tabs as routes, typed archive confirm; go -short 6 s, sprints/board/bulk/views/projects 19/20 then sprints 4/4 alone for me (J8 line 78 focus race); browser 14/14, journeys 17/17, elm-test 147 per lane; no Transfer for members, P/backlog + P/sprints still open) S21 Projects: list, overview, settings, archived and deactivated (sonnet). Needs: S12.
  Server: project detail with health (5.6 core rule); overview; project activity; update,
  archive and unarchive with the `projectArchived` rule on every issue, sprint and
  workflow write; members (lead and unassign rules); labels create, rename, delete;
  deactivated users left out of pickers.
  Port (S2b): `Page/Projects.elm` (530 lines: list as a `Table`, detail, create and
  edit forms, addressed by numeric id) is split. Kept: the edit `Form` declaration,
  which becomes the General tab of `Page/ProjectSettings.elm` (visibility and lead
  added); the create form, moved as it is to `Page/ProjectNew.elm` at `/projects/new`
  until S22 replaces it by the wizard. Changed: the list `Table` becomes the
  `CardList`; the detail page becomes the overview under `P` with tabs as routes;
  addresses use the key, and `/projects/<number>` and `/projects/<number>/edit` leave
  the route table (a key is 2-5 capitals, so a number is Not found).
  Client: `Page/Projects.elm` (`CardList`), `Page/Project.elm` (tabs as routes,
  overview), `Page/ProjectSettings.elm` (general, members with `Transfer`, labels with
  colours); the archived banner; the muted deactivated avatar.
  Tests: `TestProjectHealth`, `TestProjectOverviewNumbers`, `TestMembersRules`,
  `TestArchivedProjectIsReadOnly`, `TestDeactivatedNotAssignable`;
  `TestProjectsAndLabels` gains rename and delete-in-use.
  Browser: J16.
  Done when: the five tests pass; J16 passes; archive needs the typed key; a lead of
  another project gets the No access page on `P/settings`; `/projects/WEB` opens the
  overview and `/projects/1` the Not found page; creating a project with S2b's form
  at `/projects/new` still works (C3 visits it); the health badges on the
  small seed show at least one of each of two kinds.

- [x] S22 a39816e9 (B26 L7 opus; go -short 11 s, seven browser files 53/53 for me; wizard 4 steps with key-free check, templates in both languages, Transfer members; workflow editor with Sortable, History, Menubar, remap modal, LeaveGuard, 409 reload; Tabs.links + CardList.href; 5 Go tests, J9 + J15, 8 elm-test; targets are checkboxes not MultiSelect) New project wizard and the workflow editor (opus). Needs: S21.
  Server: `GET /api/workflow-templates`; key-free check; create from a template with
  members, statuses named in the creator's language; `PUT /api/projects/{id}/workflow`
  with every rule of 5.2 and the remap.
  Port (S2b): `Page/ProjectNew.elm` holds S2b's one-page create form since S21. Its
  name, key and description fields with their rules become step 1 of the wizard; the
  one-page form is gone when the slice is ticked.
  Client: `Page/ProjectNew.elm` (wizard with review, recipe 5), `Page/Workflow.elm`
  (screen 18), `Workflow.elm` (S12's module, extended, not replaced: pure validation and
  reachability beside `toMachine`) with elm-test, `History`
  with labelled steps, `Menubar`, remap modal, `LeaveGuard`, conflict on a stale project
  version.
  Tests: `TestCreateProjectFromTemplate`, `TestWorkflowSaveValidation`,
  `TestWorkflowRemapMovesIssues`, `TestWorkflowUnreachableStatusRefused`,
  `TestWorkflowConflict`.
  Browser: J9, J15.
  Done when: the five tests pass; J9 and J15 pass; undo and redo restore the exact
  previous workflow (elm-test on the history steps); a viewer gets the No access page.
  If time runs out: the wizard first, the editor without the remap modal; mark `[~]`.

- [x] 2f0afecf (B26 L13: tiles with conditions, burndown, donut, velocity + CSV; go -short 16 s, eight files 57/57 for me) S23 Home and the velocity report (sonnet). Needs: S19, S21.
  Server: the eight dashboard tile endpoints on `c.issueScope`; velocity report and its
  CSV.
  Client: `Page/Home.elm` (recipe 3: one `Remote` and retry per tile, the sprint card by
  current project, the lead's "My projects", `Chart.onSelect` drill-down into the issue
  list), `Page/ReportVelocity.elm`.
  Tests: `TestDashboardTilesMatchLists` (each tile's number equals the `total` of the
  list filter it links to), `TestVelocityReportAgreesWithSprints`; `TestReports` kept.
  Browser: J14.
  Done when: the two tests pass; J14 passes; Home as Mia shows WEB's burndown and as a
  member of a project without sprints draws no sprint card; Home is the landing page
  after sign-in for every role but guest.

- [x] d35af0f5 (B27 L6: ticker.go --simulate, /api/changes, notifications, settings, profile; Live.elm bell + NotificationCenter, /inbox, account tabs; StateMachine.noCurrent in WorkflowEdit; go -short 20 s, live 4/4 + browser 14/14 alone for me) S24 Live: ticker, change polling, bell, inbox, profile and notification settings
  (sonnet). Needs: S13, S23.
  Server: `ticker.go` with `simulateStep` (section 6) and the flags `--simulate`,
  `--simulate-interval`; `GET /api/changes` with `unread`; notifications list grouped
  per issue, read, dismiss; `notification_settings` and its routes; `PUT /api/profile`.
  Client: the 10 s poll with visibility, the Live mark with pause, refresh of the
  visible page without losing focus or drafts (`Alert.stale` where section 6 says), the
  bell as section 7 says (an icon button in `Indicator.count`, always drawn, with
  `Indicator.id` and `ariaLabel`) opening a `Popover` with `NotificationCenter`,
  `Page/Inbox.elm`, the Inbox count in the navigation, a toast for a new mention, Settings tabs Profile, Notifications, Shortcuts.
  Tests: `TestSimulateKeepsInvariants`, `TestSimulateSparesFixtures`, `TestChangesSince`,
  `TestNotificationsOwnOnly`, `TestNotificationsGroupPerIssue`,
  `TestNotificationSettingsSkipKinds`, `TestProfileUpdate`.
  Browser: J13, C16.
  Done when: the seven tests pass; J13 and C16 pass; in J13 the bell's indicator reads
  the same number as `unread` from `GET /api/changes`, shows no mark at zero, and the
  bell button still has focus after a poll changed the count; with `--simulate`
  running for 60 steps in a test, Mia's unread count rises by at most 3; `scripts/run.mjs` starts the
  demo with `--simulate`.

- [x] dd901bd3 (B27 L19: users_admin.go, roles, audit detail.changes + CSV, /admin/users|roles|audit, Subs.elm (Main 560); go -short 8 s, admin 4/4 + journeys 17/17 alone for me) S25 Administration: users, roles, audit (sonnet). Needs: S15.
  Server: users create, update, deactivate with rules; `GET /api/roles`; audit list with
  filters; `detail.changes` on every edit handler; audit CSV.
  Client: `Page/Users.elm`, `Page/Roles.elm`, `Page/Audit.elm` (drawer with `AuditLog`,
  `Diff`, `JsonViewer`), the Admin section of the navigation.
  Tests: `TestLastAdminCannotBeDemoted`, `TestDeactivateOffersUnassign`,
  `TestAuditListFilters`, `TestAuditDetailHasChanges`, `TestRolesAnswer`.
  Done when: the five tests pass; C3 covers the three routes; C8 gains: Vera has no Admin
  section and `/admin/audit` shows No access; the audit drawer shows from and to for an
  edited issue and the reason of a WIP override; the audit CSV has `total` + 1 lines.

- [x] 72d7f226 (B28 L10: no [~] above; Page/Issues.elm 806 -> 733 (Issues/Grid.elm); README "Against the bar" 17 Dec; go -short 8 s, build, lint, format, home+live+projects+sprints+browser 32/32 alone for me; open: seed_issues.go 712 lines (> 600), main.js 5.66 MB (> 3.5 MB bar), Go coverage unmeasured) BUF3 Buffer run: green and whole (sonnet). Needs: S25.
  As BUF1, for S20-S25. Also walk section 0's table: every S2b piece is ported or
  gone, no address of section 0's route list opens a page unless section 4 has it, and
  FINDINGS entries 2 and 11 are struck. If nothing is red or left: take E1.

- [x] 2e537fd3 + 98cf5ac9 + the commit "Finish Tracker's quality pass" S26 (24 Dec: new browser-offline 6/6 (C12 on six form routes, offline wizard, workflow, comment, bulk), suggested sprint, project parameter of the sprint list, grouped navigation with icons, palette key item; C10 is covered by the dark sweep of every route) (B30 L7: C9/C11/C13/C14 + offline writes on the form routes in new browser-forms 7/7; profile and project drafts survive a lost session, Spec labels in nb, u keeps the list query, J14 waits for its data; LEFT: C10 and C12 on the form routes, offline drafts for workflow save/project wizard/comment/bulk, sprint dates suggestion; journeys C11 sign-in still load-flaky) B29 L10 lane: partly; done: html lang follows the language, C3 in nb+dark+compact, narrow 390 px sweep, 9 more TestNorwegianMessages areas, J14/C11 waits; left: C9-C14 on all form routes, C11 with J7+J6, offline draft per write. Quality pass: Norwegian, dark, density, keys, narrow, failures (sonnet).
  Needs: S25.
  Work, no new feature: read every `Copy` text as a Norwegian speaker would and fix
  word-for-word translations; grep for string literals outside `Copy`; every `c.say`;
  every number, date and duration through `Format`; C3 in Norwegian, dark and compact;
  C9, C10, C12, C13, C14 extended to every list and form route; C11 extended with J7's
  board move and J6's list keys; `checkPage` on every route; focus after route change
  and dialog focus return; the 390 px layout of the issue page, planning and board;
  offline behaviour on every write (the draft stays, retry works).
  Done when: C9-C14 pass on all built routes; the Norwegian C3 run is clean;
  `TestNorwegianMessages` covers one failing request per area file; `checkPage` returns
  no problem on any route; klar-lint has 0 errors and 0 warnings or verified markers.

- [x] 24 Dec 2026, 40a15e0c S27 Performance, embed, hardening (sonnet). Needs: S26.
  Work: `scripts/perf.mjs`; `TestListBudgets`, `TestDefaultListsUseIndexes`; indexes as
  measured (a new migration, never an edited one); `public/embed.go` and `--public`;
  idempotency rows older than 24 hours and (if E4 is built) trash older than 30 days
  cleaned by the ticker; request size caps; the README deploy paragraph. The lane fixes
  what the orchestrator's numbers show over budget.
  Tests: `TestListBudgets`, `TestDefaultListsUseIndexes`, `TestCleanupOldRows`.
  Done when: every budget of section 6 and COMMON 2.6 is met or listed with its number
  and reason in the README; `go test` without `-short` passes (orchestrator); the full
  seed is 15 s or less and 80 MB or less; `go build` of the server gives one file that
  serves the app with no `--public`.

- [x] 24 Dec 2026, 105cf57e S28 (one line of section 11 is not met: main.js is 6.8 MB against 3.5, library code) Measure against the bar and close gaps (opus). Needs: S27.
  Work: fill the "Against the bar" table of the README from measured numbers; write J17
  (the demo script) and fix what breaks; remove anything half-built from the navigation;
  read every empty state; write the guided tour in the README; bring FINDINGS.md up to
  date with one line per library gap of section 8 and its workaround; list under
  "Discovered" what is left, and which extension comes next in the order above (E2
  and E6 last).
  Done when: J17 passes; section 11 holds line by line, each with the command that
  measured it.

Extension tier, each one lane-run, each leaving the app green and adding its entries to
the navigation, C3 and the README. None is needed by the core. The numbers are names,
not the order. The order is: E1, E3, E4, E5, E7, E8, E9, then E2, then E6. E2 (a triage
queue on `WorkQueue`) and E6 (CSV import with a review grid) come last because Helpdesk
and Fleet build those two flows in depth and a third and fourth copy adds least to the
ten apps (INDEX 3.1, 3.3); the first seven are things only Tracker shows. E6 is taken
only when all eight others are ticked.

- [x] 24 Dec 2026, c054d43b E1 Roadmap with schedule (sonnet). Needs: S21. (Seed 4: WEB-7 reads "At risk", WEB-10 "Stalled", a third epic ends before its due date: "35 days early", still open. browser-roadmap 3/3.)
  Server: roadmap answer with the epic throughput rule of 5.6, caps; schedule feed; an
  at-risk epic feeds project health. Client: `Page/Roadmap.elm` with the two tabs of
  screen 28. Tests: `TestRoadmapProjectionAndRisk`, `TestRoadmapCaps`. Browser: JE1.
  Done when: both tests pass; JE1 passes; the seed's three fixture epics of WEB read "At
  risk", "Stalled" and done early; `g r` works.
- [x] 24 Dec 2026, de3f68bf E2 Triage queue (sonnet). Needs: S13. Order: eighth, after E9.
  Server: duplicates suggestion (5.6), queue scope. Client: `Page/Triage.elm` (screen
  29), `g t`, the navigation entry with its count. Tests:
  `TestTriageSuggestionFindsSeededDuplicates`, `TestTriageQueueScope`. Browser: JE2.
  Done when: both tests pass; JE2 passes with keys only; the 8 seeded near-duplicates
  each get their original as the first suggestion.
- [x] 24 Dec 2026, c054d43b and the commit "Put the release on Tracker's issue form" E3 Releases (sonnet). Needs: S21. (The three tests, JE3 and the read-only rule hold; the release is set on the issue page and on the create and edit form, with its row in the conflict view; browser-releases 3/3.)
  Server: the release routes of section 6, notes draft, `release` filter. Client:
  `Page/Releases.elm`, `Page/Release.elm`, the release field on the issue page, form
  and filter bar, `Page/PrintRelease.elm`. Tests: `TestReleaseNeedsOpenIssuesMoved`,
  `TestNotesDraftGroupsByType`, `TestReleaseNameUnique`. Browser: JE3.
  Done when: the three tests pass; JE3 passes; a released release is read-only.
- [x] 24 Dec 2026, 6a4873ae E4 Flow report and trash (sonnet). Needs: S23.
  Server: flow, cycle-time (400-point cap), aging; trash list and purge. Client:
  `Page/ReportFlow.elm`, `Page/Trash.elm` (screens 31, 32). Tests:
  `TestCycleTimePercentiles`, `TestFlowSumsEqualIssueCount`, `TestAgingWip`,
  `TestTrashListAndPurge`. Done when: the four tests pass; both routes are in C3; the
  flow chart's last day equals the project's open and done counts from the list.
- [x] 24 Dec 2026, c1fadf45 (multipart through klar-go's `App.Upload` instead of base64 in JSON) E5 Attachments (sonnet). Needs: S13.
  Server: migration `attachments(id, issue, name, mime, size, bytes BLOB, created_by,
  created_at, deleted_at)` with cascade; upload as a JSON body with base64 content, so
  the write wrapper and Idempotency-Key apply unchanged (2 MiB decoded, 10 per issue,
  body cap 3 MiB on this route); download with `Content-Disposition`; delete by author
  or lead; 300 small seeded attachments (seed version bumped). Client: an Attachments
  block on the issue page with `UploadQueue` (recipe 9: progress, cancel, retry with the
  same key) and `Link.download` rows. Tests: `TestAttachmentLimits`,
  `TestAttachmentVisibility`. Browser: JE5. Done when: both tests pass; JE5 passes; the
  full seed stays under 80 MB.
- [x] 24 Dec 2026, 92a7a7e1 E6 Import (sonnet). Needs: S17. Order: last, only when E1-E5 and E7-E9 are ticked.
  Server: migration `imports`; preview and import (both through the write wrapper; all
  or nothing; at most 2 000 rows; "send to triage"). Client: `Page/Import.elm` (screen
  33). Tests: `TestImportPreviewReportsRows`, `TestImportAllOrNothing`,
  `TestImportExportRoundTrip`. Browser: JE4. Done when: the three tests pass; JE4
  passes; an export of 20 issues imports into another project with the same titles,
  types, priorities and estimates.
- [x] 24 Dec 2026, 788dfa1a E7 Full-text search (sonnet). Needs: S15.
  First step: `TestFtsProbe` creates an FTS5 table through modernc.org/sqlite. If it
  passes: a migration adds `issue_fts(title, description)` and `comment_fts(body)` kept
  in step by the write functions and the seed; `q` and `/api/search` use them with a
  snippet; the search page gains a Comments tab. If it fails: nothing else changes and
  FINDINGS says so. Tests: `TestFtsProbe`, `TestSearchFindsCommentText`. Done when: the
  probe's result is in the README and, if it passed, search over comments answers in
  150 ms on the small seed and the orchestrator's full-seed number is reported.
- [x] 24 Dec 2026, 2469948a E8 Lanes by assignee (sonnet). Needs: S18.
  Client: the lanes of 5.2 in an `Accordion`. Server: `lanes=assignee` on the board
  answer. Tests: `TestBoardLanesSumEqualsTotal`. Browser: JE6. Done when: both pass; a
  move inside a lane still honours WIP through the server.
- [x] 24 Dec 2026, 135c8221 E9 Calendar across projects (sonnet). Needs: E1.
  Server: `GET /api/calendar` (sprints, epics, releases if E3, issues with a due date
  that are assigned to the caller or unassigned and overdue; caps). Client:
  `Page/Calendar.elm` (screen 34, route `/calendar`, added to `Route.elm`, the navigation
  and C3) reusing E1's schedule view with a project `MultiSelect`. Tests:
  `TestCalendarCapsAndVisibility`. Done when: the test passes; the page asks only for
  `TimeGrid.visibleRange` and refetches when it changes; `truncated` shows an `Alert`.

## 11. Definition of done

The bar is measured on the core (S3-S28). Extensions add to it and never replace a line.

| Item | Bar for Tracker | Measured by |
|---|---|---|
| Routed screens | 25 core screens of section 4 (27 routes), none a placeholder; up to 32 with extensions | C3 route sweep count |
| Code | 21 000+ lines: Elm 10 000+, Go 7 500+, Go tests 3 500+; seed text tables excluded | `wc -l` |
| Seed | 30 000 issues, 180 000 activity rows, about 425 000 rows in all; 15 s; 80 MB; small seed under 1 s with 300 issues and at most 2 000 activity rows | `TestFullSeedSize`, lane report |
| Roles | 5 roles, 24 permissions, 4 per-record rules (private projects, guests' own requests, leads' own projects, guests' own title and description), 8 demo users | `TestEveryWriteNeedsItsPermission`, section 9's visibility tests, README |
| Go tests | 125+ functions (section 9, core), every route hit, coverage 70 %+, `-short` 20 s idle | `go test -cover` |
| elm-test | 25+ cases | `npm run test:elm` |
| Browser | 16 common + 17 journeys (J1-J17), two files, under 6 minutes idle together | `node --test` |
| Speed | section 6 budgets and COMMON 2.6 at the full seed | `scripts/perf.mjs`, in the README with date |
| Lint and size | klar-lint 0 errors, 0 unverified warnings; no Elm module over 800, no Go file over 600; `main.js` 3.5 MB or less | klar-lint, `wc -l` |
| Languages and modes | English and Norwegian including server messages and new projects' workflows; light, dark, three densities | C9, C10, J15 |
| Documents | `SPEC.md` matching the code; `README.md` with run, test, deploy, demo users, edge-case keys, demo fixtures, guided tour, "Against the bar"; `FINDINGS.md` with every gap of section 8 confirmed or struck | read |
| Signature features | 5.1-5.5 and the core of 5.6 pass their journeys (J3-J11, J13) and the demo script (J17) | browser files |

## 12. Risks and cut lines

Most likely to go wrong for an unattended lane:

1. Run B3 added 3 300 lines of Elm (S2b, `e2d7892`) on the old contract, never driven
   in a browser. Risk: a lane rebuilds a page that exists, or deletes one whose
   replacement is slices away, or S4 and S9 change the API under pages nobody opens.
   Guard: section 0's table and the "Port" line in S4, S9, S10, S11, S12, S14, S17,
   S19, S20, S21 and S22; the first C3 in S4 sweeps the S2b routes and stays green
   through every later slice; BUF3 checks that nothing of S2b is left unported.
2. S3 and S10 move 4 300 and 2 500 lines (S10: `Main.elm` 1 554 and `Copy.elm` 948). Risk: a half-moved file that does not compile
   at minute 55. Guard: one file at a time, compile after each; stop at a compiling
   point and report which files are left (the size limit may stay broken for one more
   run; green may not).
3. Migration 5's `DROP COLUMN` and migration 8's index swap. Guard: the fallbacks in
   section 3, `TestMigration5KeepsOldUsers`, `TestMigrationsBackfill`.
4. The seed replay (S8) is the hardest piece of code in the app. Guard: it is its own
   opus slice with the steps written out, built for the small seed first with
   `TestSeedHistoryAgreesWithSnapshots`; the 6-month fallback in S8.
5. The demo depends on fixtures. Guard: `TestDemoScriptData`, `TestSimulateSparesFixtures`
   and J17; a slice that changes the seed bumps `meta.seed_version`.
6. Field merge (5.4) can produce an issue that breaks a rule neither edit broke alone.
   Guard: the handler validates the whole record after merging; a failure is a 409.
7. `StateMachine.transition` wants exactly one transition per event name from the
   current state. Guard: the server enforces unique names per source status, and the
   client sends the target status key, not the name.
8. The board's two WIP paths. Guard: J7 runs as a member and as a lead; the component
   limit is given only in the default scope without a filter.
9. `ServerList` + address + saved views can loop or drop a filter. Guard: recipe 11's
   compare-before-apply; C4 from S11 and J1 from S16 stay green.
10. Single-key shortcuts firing while typing. Guard: none is `inInputs`; C11 types
    "s a p" into a comment and asserts no control opened.
11. Browser cases that depend on the ticker or on timing. Guard: only C16 and J13 use
    polling, both with `page.wait` on a condition.
12. Text drifting to English-only in late slices. Guard: `Copy` functions cannot compile
    without both languages; S26 reads them.
13. Go test time growing with 125 tests. Guard: the seed-once harness of S3; the lane
    reports the `-short` seconds in every slice.

Already cut from the core by this plan, and where they live now: roadmap (E1), releases
(E3), flow report and trash (E4), attachments (E5), full-text and comment search (E7),
lanes (E8), calendar (E9), and last the triage queue (E2; the triage actions are core)
and import (E6); dropped altogether: `Compare` on releases, the heat map, lanes by epic and by
priority, the backlog `Menubar`, the workspace `/activity` page (the project overview has
the feed), the mini `Calendar`.

Cut order inside the core when time runs out (first cut first). After each cut the
product is still whole:

1. The Views page (S16 part); views stay in the list and the navigation.
2. Bulk undo and Ctrl+Z; the preview and the single-change Undo toast stay.
3. The lead's "My projects" on Home and project health.
4. The backlog screen (S20 part); planning stays and `g l` opens All issues by rank.
5. Field-level merge; plain 409 with the conflict view stays.
6. Guests' issue-level rule and private projects (the app then has four roles and one
   per-record rule: leads manage their own projects).
7. The velocity report (S23 part); the sprint report stays.

Never cut: strict transitions with the state diagram on the issue page; the board with
WIP limits and the override; sprint start, burndown, close with carry-over and the frozen
report; the issue list with filter bar, saved views and bulk edit over all matching with
its preview; the conflict view; the command palette with the shortcut list; the demo
fixtures and script steps 1-7; both languages; the 16 common browser cases; the role and
visibility tests; the three buffer runs.

## Discovered

(lanes add proposed slices here, COMMON 3.5)


## 13. Library shortfalls (owner, 14 Dec)

Where a Klar component does not reach what this plan asks for (a missing feature, a bug, an
awkward API, a doc that misleads), the library is to be improved; the fallback named in this
plan is a way to keep the slice moving, not the end state. Follow COMMON.md 3.3 "Library
shortfalls": mark the workaround `-- KLAR GAP: <what>`, write it in FINDINGS.md and the report,
and replace it when the library change arrives. This holds for gaps this plan did not foresee
too. The closing slice lists every `KLAR GAP` still in the app and why.
