# Tracker: Klar findings

Friction met while building Tracker on the public Klar API. Each entry: what, where, the
workaround. The library was not changed. These come from the first slices (Go server, Elm
shell, backlog and issue detail). The Elm client compiles and passes `klar-lint`, but it has
not yet been driven in a browser (S3 forms, projects and sprints included).

## S11 (15 Dec 2026)

- Entry 2 below is answered: `Page/Issues.elm` is on `ServerList` (`viewTable`, `viewFilterBar`),
  `Main.filterChanged` and its hand-wired page reset are gone (`grep -n filterChanged src` finds
  nothing). What stayed in the page: the choices of the per-project fields (status, sprint, label),
  which need the project's data loaded, and the removal of their conditions when the rule no
  longer names exactly one project (`follow`); both are the application's business.
- Default sort: `ServerList.init` started with no sort, so the Updated column showed no arrow
  although the server orders by `updated_at DESC`. A `mapTable` workaround put `sort=-updated`
  in every address. Answered (fixed in run 32): `ServerList.setDefaultSort` on the state of
  `init`, before `fromQueryString`; the arrow shows and the plain address has no `sort=`.
- Row action "Open" is `Menu.link` with `Link.internal`, so Ctrl+click or the middle button opens a
  new tab; no workaround needed. The row's own `Table.onRowClick` still opens in the same tab.
- The bulk dialog (`Page/BulkEdit.elm`) was ported in S17 and gained label fields and a delete mode (B22);
  the J6 to J8 cases of `scripts/browser-bulk.test.mjs` tick two rows with Space and check both issues
  through the API. The sprint field lost its `l` key to labels (it stays in the dialog). A browser case
  that signs in as someone else must sign the session out first: `signIn` keeps an earlier cookie.

## S10 (15 Dec 2026)

- No library gap met. Two notes for the next slices: Elm accepts several imports under one
  alias (`import Copy` and `import Copy.Sprint as Copy`), which let the Copy split leave every
  call site unchanged; and `SideNav.item` returns `SideNav.Entry`, not an `Item` (the module
  reference calls it an entry, a guess cost one compile).
- The browser helper `page.click(selector, text)` needs the exact text of one element; the
  segmented controls of the settings page have an id on a wrapper whose children are not
  reachable as `#setting-theme *`, so C10 clicks `label, button, span` by text.

## The role test (25 Dec 2026)

Two testers drove the app as all roles. What was wrong in the app is fixed; these are the library's, met in Klar as it is
today and not worked around, because no role is blocked:

- LIBRARY: `FileUpload` disables "Add file to queue" while one chosen file is refused, although it says "1 file added.
  Refused: ...". The good file goes only after the refused one is removed. WEB-3, a.txt and a file of 2.2 MB together (tracker-1-12).
- LIBRARY: after a choice in a searchable `Select` that a shortcut opened, the next letter is typed into the same select and
  not taken as a shortcut: WEB-4, `p`, arrow, Enter, then `a` opens the priority again with "a" in its search (tracker-1-24).
- LIBRARY: `.klar-filterbar__chip-value` is 12 px high for text that is 14 px, and cuts g, p and q: the chip "Open" (tracker-1-25).
- LIBRARY: the filter bar writes "1 matches" (tracker-1-26).
- LIBRARY: `Tooltip.wrap` makes its id from its text, so two tooltips with the same text on a page have one id: `/views` with
  two shared views of one owner (tracker-1-27).
- LIBRARY, trap: `Text.text` is a bare text node, so two of them side by side in a `Layout.row` become one word whatever the
  gap ("Closed2026-08-24"). Join the parts, or use `Text.paragraph` or `Text.caption` (tracker-1-14, 1-18, 2-13).

From the final test of the same day:

- LIBRARY, trap: `FormLayout.unsavedFlag []` compiles without the settings and then says "Unsaved changes" on a Norwegian
  page. It stood so in four forms here and in other apps, and `klar-lint` does not name it (tracker-f1-4).
- LIBRARY: a dialog that closes as the page changes gives the focus back by element id. When both pages are of the same kind
  (issue to issue) the new page has that id, so it opens scrolled down with the focus in the middle. The app's own dialog can
  send `AppShell.goToContent` in the same update and does (quick create). `LeaveGuard` does the same after "Leave", where the
  page that had the focus is given up by definition; `Main` sends `goToContent` there too. Without that line: write a comment on
  WEB-16, open WEB-12 with Ctrl+K, "Leave": WEB-12 opens with its title 1339 px above the window (tracker-f2-1).

From the third final test of the same day, all four in the app and fixed there:

- A rule that each handler has to remember is forgotten: 15 of the writes of an archived project had no check, the issue form's
  `PUT` among them. The Go test now lists every write, and the client reads `archived` from the row (tracker-f3-1).
- One way out for "say this to the person" made a refusal look like a success. `Context.Out` has `Notify` and `Refused`; a refusal
  is a `Toast` with `Theme.Danger`, which is in view however far the page is scrolled (tracker-f3-2).
- `c.Audit` takes one text, so the log was English for a Norwegian reader. The app translates the stored sentence when it is read
  (`server/audit_text.go`), also those klar-go writes itself, such as "signed in" (tracker-f3-3).
- A form wired by hand instead of with `Klar.Form` leaves the focus on the button after a refused save, unless the page sends
  `FormLayout.focusSummary` or `Klar.focus` itself (tracker-f3-4).

From the closing test (26 Dec):

- A 409 has more than one reason. The workflow editor read every 409 as "someone else saved first" and dropped the change; it now
  asks for the code (`projectArchived`) before it says why (tracker-g1-1).
- "Keep the draft on a 401" was a line in each page, and the pages without the line lost the text; the live poll ended the session
  past all of them. One place (`Driver.endSession`) now asks the open page what is typed (tracker-g1-2).
- LIBRARY, trap: `Submission.view`, `FormLayout.status` and `FormLayout.view` without `FormLayout.settings` compile and speak English
  on a Norwegian page ("Can't reach the service"), as `unsavedFlag` does. It stood so in five forms here, and `klar-lint` does not name it
  (tracker-g1-4).
- LIBRARY: when new data moves a row of a `Table`, the control that had the keyboard in that row loses it: the focus falls to the page.
  Focus the menu button of the seventh row of `/issues`, let another person change that issue and wait for the live update: the row
  goes to the top and `document.activeElement` is `BODY`. The app no longer asks for the list after a version conflict
  (tracker-g1-5), but the live update still does this, also after one's own change.

From the second round of the closing test (26 Dec):

- A draft without the version it was typed on is a silent overwrite: laid over the newest record it is saved with the newest version
  number. The issue form, the profile and the project settings had this. A draft now keeps what the form was opened on (tracker-g2-1, g2-2).
- LIBRARY: `InlineEdit` gives the app neither the text being typed nor a way to open the editor with a text, so a title edited in place
  cannot be kept when the session ends. Type in the title of `/issues/WEB-14`, delete the session cookie, sign in: the text is gone
  (tracker-g2-3).
- LIBRARY: `CommentThread` gives its Post button `disabled` while it sends, and the browser then drops the focus to the page. The app
  puts it back in the comment after a refusal (tracker-g2-4). `Button.ariaDisabled` keeps it; the app's own buttons use that.
- `MultiSelect.disabled` or `readOnly` while a save is in flight closes the open list and drops the focus. The labels are no longer
  disabled: a pick made during a save is sent when the save has answered (tracker-g2-4).

## Open

1. **Icon names cannot be searched from the module reference.** I guessed `Icon.listChecks`
   (it does not exist; `Icon.list` does). The compiler suggested close names, which was
   enough. Where: `Klar.Icon`, 500 icons spread over 16 `Klar.Icon.*` modules.
   Workaround: used `Icon.list`.
2. ~~**Server filters outside the table need hand-wired refetching.**~~ Fixed in S11 (`Page/Issues.elm`
   is on `ServerList`; `Main.filterChanged` is gone). Old text: the backlog has filters
   (project, type, priority, scope) that are not `Table` filters, so a change must also reset
   the table to page 1 and refetch. Where: `Main.filterChanged`. Workaround: compare
   `Select.value` before and after `Select.update`, call `Table.setPage 1`, then
   `reloadIssues`. `Klar.ServerList` is the documented answer; it was not used in this slice,
   to learn plain `Table` wiring first. The next slice should try `ServerList` and record
   whether it removes this code.
3. **Path routes with `AppShell` need a server fallback.** `SideNav.item` hrefs are
   addresses such as `/issues`, so the Go server must serve `index.html` for every non-API
   path (it does, in `ServeHTTP`). The guide shows `#/route` hrefs; path routes work with
   `AppShell.onUrlRequest` but this is only implied.
4. **A session is not really a `Remote`.** To read "is there a session" I use
   `Remote.toMaybe` (and `Remote.isLoading` for the spinner), with `Failed unauthorized`
   meaning "show the sign-in screen". It works, but sign-in and sign-out are transitions the
   type does not describe.
5. **`PageHeader.title` and `RemoteView.view` split the page.** The `h1` must be outside
   remote content (guide), so an issue page shows the key as title and the issue title as
   subtitle until the data is there. A detail page whose real title is remote data cannot
   make it the `h1`.
6. **`Select` keeps its value in the state but its options in the view.** After loading an
   issue, `Select.setValue (Just status)` is called on a state that may not have seen the
   options yet. To check in the browser that the label renders on first paint.

7. **Form labels are not localized.** (fixed: `Spec.label (\locale -> ...)` gives a label per language; S14 declares every field of the issue form with it, and the summary and the controls follow the locale. The text below is the old finding.) `Spec.text "Title"` fixes the label (and the summary
   text) in the declaration, a constant. Where: `Klar.Form.Spec`. Workaround: every control
   gets the translated label as an attribute (`TextInput.label (Copy.title l)`); the summary
   and the "Required" texts follow the `Locale` given to `Form.bind`, but the label of a
   problem in the summary stays English.
8. **`Form.finish` takes a `Result Submission.Error String`.** The success value is a string
   that nothing reads; I pass `Ok "saved"`. The saved record travels in my own message.
9. **A choice field needs its options as `Remote (List Option)` on every draw**, while the
   value is kept in the form. For a record that is loaded after the options (edit form) the
   label shows only once the options arrive; `Form.setOption` would be needed for
   searched selects. Dependent options (sprints and epics of the chosen project) are
   reloaded by hand when the project field changes: read `Form.get` before and after
   `Form.update`.
10. **No `Table.dateTime`.** The library announced it, but this checkout only has
    `Table.date` (a `Date`, no time). The backlog "Updated" column is a `Table.text` of
    `Settings.dateTime` (the sort is on the server anyway). `Table.progress` (0..100) works for
    done percent of projects and sprints.
11. **Table selection in a server table needs `Table.selection`, and "Select all N matching"
    cannot be sent to a bulk endpoint** that takes ids. ~~The bulk edit works on the ticked rows
    of the page only.~~ Fixed in S17 (16 Dec 2026): `ServerList.target` gives `Matching`, and
    the bulk body is `{ target: { matching, except }, set, dryRun }`.
13. **Single keys on a list selection** (`s a p l`): `Table` does not tell the application which
    row has focus, so the keys act on the selection. `l` opens the dialog on the sprint field
    (the dialog has no label field yet). Rows are tab stops: a test focuses `tbody tr[tabindex]`
    and presses Space.
12. **Overlays of a page module.** A page that owns a `ConfirmDialog` (start or close a
    sprint) must hand its overlays to the shell: `Sprints.overlays` is mapped with
    `Overlay.map` and given to `AppShell.overlays` in `Main`. Easy to forget; klar-lint
    catches a missing one.
13. **`PageHeader.actions` is outside the page `h1` rule but inside the loading state**, so an
    Edit button appears only once the record is there: I read the detail with `Remote.toMaybe`.
14. **`Date.fromIso` on an empty string** is `Nothing`, which is what a cleared date field
    needs; the server wants `""` to clear a date and the form gives `Nothing`: the encoder
    writes `""`.
15. **`Kanban.applyMove` returns columns without the server's answer.** After a confirmed move
    the card in the board still carries the old `version` and status. `Column` is opaque, so
    `Page.Board.replaceCard` rebuilds every column from `Kanban.cards` with `Kanban.column` and
    keeps its own list of ids and names. A `Kanban.replaceCard` (or a `mapCards`) would remove it.
16. **A move inside one column cannot be refused by the board.** The server orders cards by
    priority, so a same-column move is only a message ("cards stay in priority order"); the board
    state has already moved its proposal. `Kanban.move` reports `source == target` and the app
    ignores it. Library-side, an attribute such as `Kanban.reorderable False` would say so up front.
17. **Chart categories are strings; dates for weeks need `Chart.byDate`.** The weekly chart uses
    `byCategory` with ISO week starts, because `byDate` wants `Klar.Date` values and the server sends
    text. Works, but the axis labels are raw ISO dates. `Chart.seriesMaybe` is what makes the
    burn-down stop at the data clock; the ideal line is a `dashed` series.
18. **`Remote.settle` on a board stays in the app's types.** `Kanban.view` takes a
    `Remote (List Column)` but `Column` has no `Remote` of its own, so the page keeps its own
    `Remote Loaded` record (columns plus ids) and maps it on every draw.
19. **Not driven in a browser.** The board, dashboard, activity and audit screens compile and pass
    `klar-lint`, and their endpoints have Go tests, but no page has been opened in a browser yet.

20. **Browser harness has no role or label finders yet.** `scripts/lib/browser.mjs` clicks by CSS
    selector and exact text and `navigate` waits for the exact address, which an app that rewrites
    the address on start never shows. `scripts/server.mjs` therefore has its own `goto`, `see`, `gone`,
    `signIn`, `checkPage` and `problems` until `apps/testkit/app.mjs` exists (library/tooling, not Klar).
21. **S4 (14 Dec): migration 5 on SQLite.** `ADD COLUMN access ... CHECK(...)`, copy, `DROP COLUMN role` and
    `RENAME COLUMN access TO role` run as written in one transaction; the old column carried a CHECK of its
    own and was still droppable (`TestMigration5KeepsOldUsers`).
22. **S4: guests are not yet limited to their own requests.** They hold the guest permissions but read all
    issues until S6 adds `issueScope`; the demo says so in the README.

## Checked and fine (by compiling and linting only)

- `Table` in server mode: `Table.server`, `Table.remote`, and `Table.query` compared before
  and after `Table.update`; `Table.columnName` matches the server's sort names directly.
- `Remote.refresh` and `Remote.settle` with a generation number in the reply message drop
  stale answers.
- A comment draft keeps one `Idempotency-Key` until its text changes, so a retry after a
  network failure repeats the same write.
- `Settings.withMode` and `Klar.stylesheetFor` give the light and dark theme without CSS.
- `Settings.preferencesDecoder` and `encodePreferences` replaced the hand-written preference
  JSON: the server stores `mode` (it still reads `theme`) and accepts density `normal`.
- One `Api.KeyBook` per page instance keeps an `Idempotency-Key` for an unchanged body (a retry
  repeats the write) and forgets it after a success.
- A 422 with `fields` becomes `Submission.Rejected`, keyed by `Spec.serverKey`; a 409 becomes
  `Submission.Failed` plus an alert with "Load current version".

## S5: clock, two languages, security (15 Dec 2026)

- The server's `now` is a field of `Server`; handlers read `c.now()` / `c.nowText()`. `--clock` is demo only and
  `parseFlags` refuses it without `--demo` or with a value that is not RFC 3339 (exit status 2).
- Messages are written in both languages where they are made (`c.say`, `sayFor(r, ...)`). Helpers that
  have no `Ctx` take the request (`validateList`, `forbiddenFor`) or the context (`applyPatch`,
  `checkSprint`, `conflict`); the shared `errNotFound` carries both texts in the `Problem`.
- Client workaround: the 46 call sites of `Api.get` and `Api.send` in the page modules do not send
  `Accept-Language`; Main's own requests use `Api.getIn` / `Api.sendIn`. The server falls back to the
  signed-in person's stored locale when the header is absent. A later slice that passes the locale to
  the pages can send the header everywhere.
- Audit actions stay `sign_in`, `sign_out`; new: `sign_in_failed` (no user id, the address in `user_name`)
  and `auth.switch`. COMMON 1.9's `auth.login` naming is not applied (the client has no text for either yet).

S12 (16 Dec 2026):

- **KLAR GAP (library request): `Failure`/`Remote.Problem` carry no `current`.** A 409 `conflict` body has the current record
  and `changedFields`, but `Api.Failure` drops both, so the page re-reads the issue after a conflict.
  Fixed in 4ffba0c9 (`Remote.withBody`, `Remote.extension`): `Api.Failure` keeps the body, `Api.toProblem` calls
  `Remote.withBody`, and `Page.Issue` reads `Remote.extension "current" Api.issueDetailDecoder`; the second GET is gone.
- **Toast actions need the page's own `Msg`.** `Toast` holds the application's message (`State msg`), so the
  Undo toast lives in the issue page, with its own state, and Main only forwards its overlay.
- `InlineEdit` fits the conflict flow well: `failed` with a retryable problem gives "Try again" (keep mine) and
  "Cancel" (take theirs) without a modal; only the description needed a modal with `Diff.viewStatic`.
- `PUT` (the full form and the board move), bulk edit and `PATCH` all run `checkTransition` now (fixed in B19; bulk
  reports it per issue in `failures`). Undo of a status change restores `closed_at` by recomputing it, not from a stored copy.
- `Page/Issue.elm` was over 800 lines after elm-format (about 1 370): fixed by the split in B18 (743 lines now).
- Update, second pass (16 Dec 2026, B18 L20): `Page/Issue.elm` was split by an earlier lane (`Issue/Types`, `Issue/View`,
  `Issue/Sync`) and is 743 lines now; the sending helpers moved to `Issue/Send` and the sprint, epic and label
  options to `Issue/Scope`, so the page stays under 800 lines.
- `LeaveGuard` fits an application with its own `Route`: `initAt` with `Route.parse`, `onUrlRequest` goes to `LinkClicked`
  and `AppShell.follow` when the guard says `Proceed`, and `onUrlChange` stays the shell's: its address goes to
  `LeaveGuard.onUrlChange`. Friction: the guard needs `Main` to call `setDirty` after every message of a page that
  can be dirty (here `guardIssue` after `IssueMsg`), so every page with a draft adds a line to `Main`.
- (Changed 26 Dec: the control is no longer disabled, see tracker-g2-4 above.) `MultiSelect` for labels saves on every pick, so while a save is in flight the control is disabled (a second pick
  would send a stale version and conflict on the same field). That closes the popup after each pick. A "save when
  the popup closes" mode, or an `onClose` message, would give a nicer flow (library request).
- Option lists for sprint, epic and labels are three GETs after the issue arrives (`/sprints?project=`,
  `/issues?project=&type=epic`, `/projects/{id}`); the detail answer could carry them. A failed list leaves the control
  with the current value only and no message.
- `Select` has no accessor for an option's id, so the options are built from `( id, name )` pairs first.
- `main.js` is 4.37 MB with `--optimize`, over the 3.5 MB bar of COMMON 2.2. Measured in B19: 3.67 MB (84%) is
  library code, 0.69 MB is the app, Elm core and runtime. Biggest library parts: `Klar.Internal.*` (CSS as Elm
  strings and records) 0.87 MB, `Klar.Table` 0.44 MB, `Klar.Form` 0.17, `Klar.Chart` 0.17, `Klar.Markdown` 0.15,
  `Klar.Diff` 0.12, `Klar.Calendar` 0.10, `Klar.Kanban` 0.10 (the app's own `Page.*` is 0.33). The app imports
  only components the plan names, so the bar cannot be met from the app; it needs the library to shrink
  `Klar.Internal.Css.*` or to split the pieces dead-code elimination cannot drop. Library request.

## S13 (16 Dec 2026)

- `Remote.withBody` / `Remote.extension` (fixed in 4ffba0c9) answer the S12 entry above: a 409 on a field save gives the
  page the issue as it is now, with no second GET (elm-test: "a conflict keeps the answer").
- `CommentThread` draws the body it is given as Markdown, so `bodyLinked` (issue keys the reader may see turned into
  `[KEY-n](/issues/KEY-n)` by the server) gives links; the app's `onUrlRequest` keeps them from loading the page.
  No friction there. The composer's DOM id is `<thread id>-draft` and is not documented: the page key `m` and the
  browser cases use it (library request: document the composer's id, or give `Thread.composerId`).
- `CommentThread` has `onResolve` but the server keeps no resolved state, so the slice's "resolve" is not built (see SPEC).
- `Select.serverSearch` fits the relation picker well. The ids of the hits are the issue keys (a `String`), so the
  chosen value is what the server takes as `target` and `valueText identity` labels the field; no `setOption` was needed.
- The PATCH, watch and undo answers and the 409 `current` were plain details (no `links`, no `descriptionLinked`, no
  `untriaged`), so a save made the relations and key links vanish; they now come from `visibleDetail` (server change,
  plus `untriaged` in the detail for the triage banner).
- Admin may delete any comment; the client has no role in `Context`, so `ctx.can "audit.read"` (admin only) stands for it.

## K1: server onto klar-go (B19 L8)

Non-test server Go: 7 649 lines before, 7 138 after (`http.go`, `messages.go` gone; `auth.go` 346 to 143, `list.go` 176 to 130, `store.go` 261 to 185; new `server.go` 78, `klar_gaps.go` 189).
Tables: `klar_sessions`, `klar_idempotency`, `klar_audit` and `schema_migrations` belong to klar. Migration 11 `klar_tables` copies audit rows (request method and path go into `detail`), sessions and stored answers, then drops `audit_log`, `sessions`, `idempotency`. Migrations 1-10 keep their numbers.
Audit actions are klar's now: `auth.login`, `auth.logout`, `auth.failed`, `request.write`; `auth.switch` stays. Sign-out needs an Idempotency-Key (klar's rule); `Main.elm` sends one.

As it was then; what is left today is in "The library after three rounds" at the end.

KLAR-GO GAP list (all in `server/klar_gaps.go` unless noted, marked `// KLAR-GO GAP:`):
- `Problem` has no extension fields: `changedFields` (409 conflict) and `failures` (bulk 422) are added by a response writer around klar.
- An old `schema_migrations(version, applied_at)` table (no `name`) is not adopted; renamed to `migrations` before Open (`prepareOldSchema`).
- `klar_audit` has no method/path columns; the audit list reads them from `detail`.
- `Ctx.Page` defaults to 25 rows, this app to 50 (`paged`).
- A route takes one permission; PUT/PATCH issue need `issue.edit` or `issue.editOwn` (`requireAny`, route is `SignedIn`).
- `Fields` cannot be built from finished messages (`invalid`); the language comes from `Accept-Language` only (stored locale added in `storedLocale`).
- No unknown-parameter or filter-value check (`validateList`, `list.go`); no condition builder outside `List` (`where`, for summary, board, reports, search).
- A handler cannot see whether a body was sent (close sprint reads `Content-Length`).
- A `List` sort has one direction for all columns, so the sprint order negates the date (`-julianday`).
Wording changes: the 422 message and the 403 text of `Require` are klar's.

## S14: the issue forms, the conflict flow, guests

- The plan said "the form is built by a function of the locale". `Klar.Form.Spec` says never to declare a `Locale -> Form` and offers `Spec.label`; the form is one constant and the language change needs no rebuild (FINDINGS entry 7 is answered by it).
- `Form.textInput` and the other controls ignore a label attribute passed at draw time (the declared label is the one shown); the old code passed `TextInput.label` in vain.
- `TextInput.autofocus` on the title made the first click on the project select (above it) blur the title; its "Required" and the summary appeared above at once, the layout moved between mouse press and release and the click was lost. The title no longer autofocuses (a user-visible jump of the page that a library component causes: the summary should reserve its space or wait for a submit; library request, low).
- The `ConflictResolver` works well with `fieldWith` for choices and dates and `resolvedValue` on apply; "Use all yours" / "Use all theirs" and the automatic result for a field only one side changed are exactly what a form needs. It shows only the fields that differ.
- A server bug found by the guest test: `POST /api/issues` accepted any project id from a guest (and a private project from a non-member). It now answers like a missing project, and a guest may send only project, type, title and description. `TestEditOwnIsLimitedToTheReportersText` assumed the old behaviour and now writes into SUP.
- The global shortcut `c` lives in `Main.globalShortcuts` until S15's one list; `Modal.open ""` is used (no opener button exists for a key), marked with a klar-lint "verified" line.

## S15 frame (shortcuts, palette, current project, search)

- `Shortcut` has no `map`, so a list of the root's shortcuts and a list of a page's cannot be given to
  `ShortcutHelp.view` together; the issue page's keys go in through `ShortcutHelp.extra`
  (`Page.Issue.shortcutHints`). LIBRARY: a `Shortcut.map` would let the help sheet take one list.
- `ListItem.view` takes a plain `String` label, so `Search.highlight` (which returns `Html`) can mark the
  key in `ListItem.leading` but not the title; the search page highlights the key only.
- `CommandPalette.query` is debounced 300 ms, so the items of a command word (`assign ola`) filter after
  the pause; a browser test must wait for the first option to be the filtered one before Enter.
- A person now always has a current project by fallback, so a new issue form opens with the project filled
  in (C5 expects one error, not two).
- S16: `Table` has no row reorder, so the Views page moves a view with up and down buttons instead of `Sortable` (plan screen 20). `Switch.label` makes a DOM id from its text, so a list of switches must use `ariaLabel` only (duplicate id otherwise). `SavedViews.changes` reports a rename as `Updated` with the same key; the app matches records by `key` = the view id.

## S19 sprints and print

- `Link` and `Button.href` have no way to open a page in a new tab; the Print button of the report goes to `/print/sprint/<id>` in the same tab (COMMON 1.19 says new tab). LIBRARY, low: `Link.newTab`.
- `Table.groupBy` takes the text of a column, so the group column shows "1 Completed" etc. as a visible column; there is no hidden group column that still groups. Works, costs a column.
- `Select.init` takes the id, `Select.id` does not exist; a `Select` in a `Modal` with `clearable` and a placeholder reads well as "the backlog" for no value.
- `Chart.byDate` needs a `Date` per point, so a day that is not valid ISO is dropped from both series; the server sends every day of the sprint (remaining null after today), the ideal line is computed in the client (`Sprint.idealLine`, weekends flat).
- The sprint list adds `spark` per row (remaining points of the stored days) with one query per row (50 at most); a decoder that insists on a list broke the dashboard when a route without it answered `null`, so the decoder defaults to `[]`.
- Server: `writeIssueFields` and issue creation call `syncSprintMembership`, so `sprint_issues` follows every sprint change (join inserts or reopens a row, leaving sets `removed_at` and, in an active sprint, `outcome = removed`, a closed sprint is never written). Start freezes `committed`, `points_at_start` and `committed_points/issues` (409 `sprintEmpty` for none); close freezes `outcome`, `points_at_end`, `completed_points`.

- S19 list and modal: the sprint list is a `ServerList` with no filter bar (a project `Select` feeds `setParams`); every column is `Table.unsortable` because the server sorts sprints by state only. The Edit item of a row menu has no element to give back focus to, so it opens the modal with the id "sprint-edit", which only exists on the plan page. `PUT /api/sprints/{id}` now needs `version` (409 `conflict`).

## S18 board

- `Kanban` answered two plan gaps: `allowOverLimit` lets a lead's move into a full column through to the server (the label still reads "5 / 5"), and `replaceCard` puts the server's copy of a card in place with its limit kept. The override path is therefore `Kanban.withLimit` for everyone plus `allowOverLimit` for leads, not a column without a limit.
- FIXED in BUF2 (library run 38, `Kanban.withTotalCount`): the board no longer draws an `Alert` per cut column; `Page.Board.Data.toLoaded` gives each column the server's count and the component says "n more cards not loaded". The `boardTruncated` text is gone. Also BUF2: the sprint report's `groupBy` column is `Table.hiddenByDefault`; Print is `Button.newTab`. Still open: klar-lint's `opener-without-id` still flags `Modal.open ""` / `Drawer.open ""` (docs say valid), so the four `klar-lint: verified` lines stay. Old text: - `Kanban.view` has no per-column count of cards cut by the server (the server cuts at 50, the component's own "Show 50 more" starts above 50): the page shows an `Alert` per cut column. LIBRARY, low: a way to say "this column has n more than the cards you gave".
- `Alert.stale` on outside changes is not built: it needs `GET /api/changes` (S24). The board refreshes quietly after its own successful move (`quiet`: the Kanban state, so collapsed columns and focus, is kept).
- `Drawer.open` and `Modal.open` need an opener id; a Kanban card has no element id the page can name for the drawer, and the override dialog is opened by an answer, so both use `""` (klar-lint "verified" lines in `Page/Board.elm`, `Page/Board/Drawer.elm`, `Page/Issue/Override.elm`).
- The 415 of a POST without a body (run B22): `Api.sendIn` now sends `{}` as JSON for POST, PUT and PATCH without a body.
- Server: the WIP check now guards PATCH and PUT too, so a test that walks an issue into "In review" in WEB (limit 5, five fixture issues in it) must clear the limit first (`TestUndoStatusBypassesTransition` does).
- FIXED (library run 39): `Table.groupBy` hides the grouped column while grouped, so the backlog no longer repeats it; nothing in the app had to change. Old text: S20 (B25 L15): `Table.groupBy` takes a column id and `hiddenByDefault` is per column, so a backlog that lets the person pick the grouping (status, priority, assignee) repeats the grouped column on every row; request: a way to hide the group column while it groups (`Table.groupBy` could hide it by itself, or `hideGroupColumn`). Workaround: none, the column stays visible. Also: the plan page undo is an inline notice with a button, not a `Toast` (a page-level Toast needs the shell's toast stack, which `Context.Out` does not offer a button for).

## S21 projects

- `Api.send` read a 204 (empty body) as a decode error: `D.decodeString decoder ""` fails whatever the decoder. Now an empty body is read as `null`.
- FIXED (library run 39, used in S22): `CardList.href` now links each card. Old text: `CardList.onOpen` makes the title a button, not a link, so a card cannot be opened in a new tab or copied as an address. LIBRARY, low: `CardList.href : (record -> Link.Target)`.
- FIXED (library run 39, used in S22): `Page/Projects/Nav.elm` draws `Tabs.links`; no tab state or messages are left. Old text: `Tabs` has state and messages of its own, so "tabs as routes" costs a state per page that compares `Tabs.active` before and after `Tabs.update` and goes to the address (`Page/Projects/Nav.elm`). LIBRARY, low: a `Tabs.links` variant whose tabs are addresses.
- `ConfirmDialog.open` with an opener id that is built from a row (`"label-delete-" ++ id`) satisfies klar-lint; one that is a plain literal with no element of that id does not. The unassign dialog is opened by an answer (409), so it has a `klar-lint: verified` line.
- `SegmentedControl` options are `radio` elements: a browser test that looks for `button` does not find them.
- `TextInput` has no state, so a rename in a row is a `Maybe ( Int, String )` in the model; `InlineEdit` would be the component but needs a state per label. Not used.
- The small seed has no archived project (LEG is a large-seed project), so the browser case archives its own.

## S22 wizard and workflow editor

- `Radio` and `Card` have no `settings` attribute, unlike most components; a guess costs a compile. Low.
- `StateMachine` draws only the transitions it is given and `Workflow.toMachine` (the issue page) gives the ones out of the current status; the editor and the template preview draw all transitions (`Workflow.editMachine`). There is no "whole diagram, no current state" mode: the initial status is shown as current. LIBRARY, low: a machine view without a current state.
- A wizard field has no id of its own (`Form.domId` is generated), so the browser case finds the key field by its label text.
- `Form.radio` with `Select.withDescription` gives the template cards their description; the preview is drawn below the radio group, not inside each card (`Radio` options take no content). LIBRARY, low: an option with its own content (a radio card).
- The editor keeps the transitions of a status as a checkbox per target with a name field beside each checked one: a `MultiSelect` of targets cannot carry a name per chosen target.

## S23 Home and the velocity report

- The issue list's filter bar had no "triaged" field, so the untriaged tile could not open a list whose total equals its number; the app added a `triaged` boolean field (`Page/IssueFields.elm`, `Api/Issues.elm`). No library change needed.
- `Chart.donutRemote` with `onSelect` sends the segment's index only, so `Page/Home.elm` keeps the segments in the model and looks the category up. Low.
- A chart draws its values as a hidden data table (`Chart.showTable` behaviour), which the browser case reads to prove the chart and the velocity table agree.
- Fixed: the unused `Klar.Toast` import in `Page/WorkflowEdit.elm` (left from S22).

## S24 Live

- The ticker has no `klar.Ctx` to call the handlers with (a Ctx is made only for a request), so `ticker.go` repeats the few rules of the writers by hand (version, activity row, WIP, strict transitions) and writes `klar_audit` with SQL as klar-go's doc says for a scheduled job. KLAR-GO GAP, low: a way to run a handler's code as a named system actor.
- `NotificationCenter` draws only title, body and time, so the actor names and "+3 more" go into the body text. Items have no per-item menu, so "Stop watching" stays on the issue page.
- `Popover.customTrigger` made the bell with `Indicator.count` possible; the doc's `aria-describedby` pattern works and the button keeps its focus through a poll (browser case J13).
- Entering `GET /api/changes` with the caller's own writes left out keeps a page from calling itself stale after the person's own save.
- Fixed with library run 40: `Machine.noCurrent` on the workflow editor's diagram (`Page/WorkflowEdit.elm`), no state is marked current any more.
- The shell's user name does not follow a profile save until the next sign-in or switch (the session body is read once). Low; the next slice may read the session again after `PUT /api/profile`.
- S26 (17 Dec): `<html lang>` stayed "en" in Norwegian; Main now sends `setLang` (RECIPES 21) on init and whenever the language setting changes, and C3 in Norwegian checks it. Four word-for-word Norwegian texts were reworded (workflow category rule, "ferdig-status", the bulk preview line). The browser waits of J14 and C11 are longer (40 s) and C11 re-sends a key until its effect shows. Still open from S26: C9/C10/C12/C13/C14 on every form route, C11 with J7's board move and J6's list keys, the offline draft check on every write.

## S26 finished (24 Dec 2026)

- **`ServerList.setParams` keeps nothing, and says nothing, without `setParamNames`.** The sprint list set `project=WEB` and asked `/api/sprints` with no project, so it showed the sprints of every project under a filter that said WEB. Nothing failed: no compile error, no lint, no console line. Workaround: `ServerList.setParamNames [ "project" ]` in `init` (`Page/Sprints.elm`), and the browser case S19 checks the rows. LIBRARY, bug-prone: declare the name on first use, or a klar-lint rule "setParams without setParamNames in the module"; the signature list of `Klar.ServerList` should say it beside `setParams`.
- Opening `/projects/API` did not make API the current project (only an issue did). `Navigation.currentProject` now follows the project pages, and a key the server refuses (422) puts the earlier project back.
- The palette opened Search, not the issue, when Enter came before the search answer: the only item that held the typed key was "See all results". A typed issue key is now an item of its own at once. This was the flake of C11.
- A failed bulk Apply goes back to the choices (kept) and asks for the counts again; that is on purpose, since the matching issues may have changed.

## E1 Roadmap (24 Dec 2026)

- KLAR GAP (known, plan section 7): no horizontal timeline component. The roadmap is a grouped `Table` with `expandedRow`, and `TimeGrid.month` read-only draws the spans; both worked from the docs without a surprise, and the month was right at 390 px.
- KLAR GAP, low: the title of a shown month ("December 2026") has no function in `Klar.Format` (only `date`, `dateShort`, `dateLong`), so every page around `TimeGrid` or `Calendar` writes its own month names in two languages (`Copy/Roadmap.elm` `monthTitle`). Wanted: `Format.month : Locale -> Date -> String`.
- `Table.maybeDate` writes 2026-12-06 and `InlineEdit.date` writes 6 December 2026: side by side in one table they looked like two kinds of value. The projected column uses `Table.cell` with `Format.dateLong`. DOCS, low: say it at `InlineEdit.date`.
- `report.read` guards both routes in the code (`reports` in routes.go); it is every role but the guest.

## E3 Releases (24 Dec 2026)

- Fixed on the way: an estimate set after an issue was made never marked it as estimated (`has_estimate` followed only the create), so "not estimated" counted it for ever. `writeIssueFields` sets both now.
- The form's field ids come from `Spec.define "release"` ("release-notes"), and a `Card.id "release-notes"` on the page behind the modal gave two elements with one id. The page check found it; klar-lint cannot, since one id is built at run time. DOCS, low: say at `Spec.define` that its name is a prefix of DOM ids shared with the page.
- C11 of the journeys was red one time in three: a key pressed at once after `g l` put the focus in the search box, and the shell's move of the focus to the new page's content took it away again. The case waits for the page's focus first. A person is not that fast.
- An `h1` inside `RemoteView` was caught by klar-lint in the print view, but not in the same file where the `PageHeader` stood in a helper function. Both stand outside now.
- The backlog case (S20) counted the table's skeleton rows as rows and then found no answer to time ("draws in -1 ms", red two times in three). It waits for rows with an issue key now. TEST TOOLS, minor: a helper that waits for real rows, since `tbody tr` matches the skeleton.

## E4 Flow report and trash (24 Dec 2026)

- KLAR GAP: `Chart.stacked` works on bars only, so a cumulative flow diagram (stacked areas) is not one attribute. The report sums the states itself, draws three area lines from the largest to the smallest, names each line after its sum ("In progress or done") and says so above the chart; the tooltip and the hidden table therefore show sums, not the count of each state. Wanted: `stacked` for `line` with `area`, with the tooltip giving each series its own value.
- `Chart.byDate` on a narrow chart (390 px, 92 days) draws the first two date labels into each other ("16 Sep6 Oct"). LIBRARY, minor.
- `Format.plural` gives the word without the number; "Last 60 days, issues" was read in the screenshot, not by the compiler. The doc's example is right; a `Format.count` (number and word) would take the trap away. LIBRARY, minor.
- `Chart.scatterRemote` has no date axis: x is `Date.toEpochDay` and `xValueFormat` writes it back. Works; worth a line in the doc of `scatter`. DOCS, low.

## E5 Attachments (24 Dec 2026)

- The plan asked for a JSON body with base64. klar-go caps every JSON body at 1 MiB, and `App.Upload` gives the same wrapper (session, permission, Idempotency-Key over the parts, one transaction) for multipart, so the route uses it: less code on both sides, and `UploadQueue` counts the real bytes. The doc of `Upload` was enough to get it right the first time.
- Recipe 9 and `UploadQueue.addImmediately` fitted as written. The app adds one rule: an answer that arrives after a cancel reads the list again, since the server may have stored the file.
- `TestPrivateProjectIsInvisible` walks every read route and failed until the new route had a fixture. That is the test doing its work: worth copying to the other apps.
- `UploadQueue.addImmediately` always draws the queue: with nothing to send the card still says "0 files · 0 waiting · 0 transferring · 0 failed · 0 completed · 0 cancelled" and "No files in the queue" under the drop zone. On an issue page, where the files themselves are listed above, that is noise. KLAR GAP, minor: hide an empty queue (or an attribute for it).
- Seen on the way, not new: a transition with a long name ("Request changes → In progress") runs out of its box in the state diagram of the issue page, and is cut off at 390 px. LIBRARY, bug: the text of a transition button should wrap.

## E9 Calendar (24 Dec 2026)

- `TimeGrid.month`, `visibleRange` and `remote ids range` carried a second page without a change: the whole month moved into one module (`Page/Month.elm`) that takes the request as an argument.
- A month cell shows three entries and "+3 more". The long epics always come first, so a sprint or a one-day release in a busy month lies behind "more". LIBRARY, minor: an attribute for how many entries a day shows, or a priority on the event.
- The plan gave the route `issue.read`. A customer holds that, and epics, sprints and releases are not for customers, so the route asks for `report.read` like the schedule.

## E8 Lanes by assignee (24 Dec 2026)

- KLAR GAP (known, plan section 7): `Kanban` has no swimlanes. One `Kanban` per lane in an `Accordion.lazySection` works, with a state per lane in a `Dict`. The prices: the column headings repeat in every lane, and a card cannot move from one person's lane to another's (that is a change of assignee, made in the drawer or on the issue).
- The column limit counts the whole column, so a lane cannot show it; the 409 of the server gives the sentence or, for a lead, the reason dialog, as with a filter.

## E7 Full-text search (24 Dec 2026)

- FTS5 works in `modernc.org/sqlite`. External-content tables with triggers need no change in any write function, and the seed fills them by itself; `integrity-check` in the test proves that they are in step.
- FTS5 has its own query language. `ftsQuery` quotes every word, so `OR`, `NEAR`, `title:` and quotes in the box are plain words; words joined by signs ("sign-in") become a phrase. Without that, "WEB-12" would find every text with "web" and "12".
- The palette's groups (issues, projects, people) are unchanged: a comment is found on the search page only.

## E2 Triage queue (24 Dec 2026)

- KLAR GAP: a letter in `WorkQueue.onKey` also takes the last key of an application shortcut sequence. With `d` bound to "close as duplicate", pressing `g d` (go to the dashboard) in the list closed the issue instead. The letters of the page are therefore application shortcuts (`Page.Triage.shortcuts`, given to `Shortcut.update` with the others), where a sequence under way wins; Enter and the digits stay in `onKey`. The browser case presses `g d` in the list and checks that nothing left the queue.
- On a phone `WorkQueue` puts the pane under the whole list, so 40 issues pushed the shown one 4 000 px down. The page draws eight at a time with `onLoadMore`.
- Triaged issues only are suggested as duplicates: an issue that itself waits is no place to send people. Equal scores put the title with the fewest other words first, then the newest.
- `Shortcut` has no `map`: a nested page takes the parent's message constructor as an argument.

## E6 Import (24 Dec 2026)

- APPLICATION BUG found by the Norwegian browser case: `main` called klar's `App.Serve`, which serves klar's own handler, so everything in `Server.ServeHTTP` ran in the Go tests and never in the running program: the stored language, `changedFields` of a 409 and `failures` of a bulk 422. `server/serve.go` serves the `Server` now. KLAR-GO GAP: `App.Serve` takes no wrapping handler (Console has the same copy of 20 lines). Wanted: `Config.Wrap func(http.Handler) http.Handler`, used by `Serve` and `ServeHTTP` alike.
- KLAR-GO GAP: the language is `Accept-Language` only, and a browser always sends one, so a person who chooses Norwegian in an English browser gets English messages. The app puts the stored language in its place. Wanted: `Config.Language func(U) string`, or the language as part of the session. (Closed 27 Dec: `ServePreferences` keeps the language, and klar-go answers in it.)
- `DataGrid.setCells` with the file's unread texts and `Grid.rejected` for the server's own problems did the whole review: the typed columns mark "Blocker" by themselves. Two prices: the footer counts the unread texts as "Changed 3 cells" before the person has touched anything, and Mod+Z in a new grid takes them out one by one (the cell then holds nothing). Wanted: a way to give cells their first text that is neither a change nor undoable (`Grid.initialCells`). KLAR GAP, minor.
- A `DataGrid` text column has no length rule and no width; a title is cut at about 170 px in a grid with room to spare on a wide screen. KLAR GAP, minor.
- `Indicator.count` on a ghost icon button in an `AppShell` header sat half outside the page (the button is as tall as the header, the mark sticks out by half its size). `Indicator.round` pulls it in. DOCS, minor: the bell example, which is this case, should have `round`.

## S27 Speed, embedding, clean-up (24 Dec 2026)

Before this slice the list of all issues took 0.9 s for the first page and 1.9 s for the last at the full seed, the activity feed 2.2 and 5.7 s, the seed 43 s. After: 3 and 2 ms, 17 and 31 ms, 11.5 s. What it was:

- KLAR-GO GAP, large: SQLite's page cache is left at its default of 2 MB a connection, and `database/sql` keeps two idle connections where klar opens four. A scan of 30 000 rows then reads the file again each time. `PRAGMA cache_size=-32768` on every connection made the same queries 3 to 8 times faster (a count over the list: 353 to 41 ms). The app holds all four connections at start and sets it (`warmPool`). Wanted in `openDB`: `_pragma=cache_size(-32768)` in the address and `SetMaxIdleConns(4)`. Every app with a large table gains.
- KLAR-GO GAP: `List` runs the full `From` for the count and for the sort, so six joins are made for 30 000 rows to show 50. `pagedWide` pages the keys over the tables that the conditions and the order name, then reads the wide rows of the page. Wanted: `List.Wide` (the columns and tables of the page alone), or at least `List.CountFrom`.
- `project IN (SELECT visible projects)` made SQLite start with the projects and sort all rows. `+i.project IN (...)` and an index on (updated_at, id, project) let it walk the order and stop.
- A feed over 190 000 rows counts faster with "not one of the few hidden issues" than with "one of the 30 000 visible ones".
- KLAR-GO GAP: `Ctx.DB` prepares every call anew. For a bulk change that is most of the time; `prepareAll` in `prepared.go` keeps one statement for each text. SQLite still prepares some again at each bind (`WHERE id=?` on a table with partial indexes); `id=+?` was twice as fast in a measurement.
- The seed: the FTS triggers row by row were most of its time; the search index built at the end takes about 2 s.
- `Config.Files` takes an `embed.FS` as it is: `TestEmbeddedClient` and the perf script run the program from an empty folder.
- The audit log showed raw codes ("auth.login", "issue.update") for sign-ins and seeded rows. The seed now writes `update` as the application does, so the filter finds the rows, and the sign-in actions have names in both languages. The seed also told of changes "priority medium -> medium". Seed version 6: an old demo database needs `--reset-demo`.
- `g l`, "Go to the backlog", led to a filtered issue list from before the backlog page existed; it opens the backlog now, and `g i` is all issues, as in the demo script.

## S28 Against the bar (24 Dec 2026)

What the demo script found, and fixed:

- FIXED (24 Dec, library: `Select.open` and `MultiSelect.open` scroll their field into view). On a window 768 px high, `s` on an issue opened the list of statuses below the visible part: nothing was seen, and a click on an option missed. The page's own scrolling (`Reveal.elm`) worked against the library's and is gone.
- The keys of the issue page were in English only in the help sheet.
- `/` did nothing in the backlog and the users.
- `g` sequences on the issue page go where they say, although `s` alone opens the status (`g s` is a step of J17).

The gaps the plan expected (section 8), and what the application does instead. The library may have changed since the slice; these were not tried again:

| Need | In the application |
| --- | --- |
| Drag a card between columns | the panel and keys only; README says so |
| A lead's override of a full column | no component limit for leads, "5 of 5" in the label, the server's 409 and a `Modal` |
| Swimlanes | assignee filter; E8: one board per lane |
| Roadmap bars over time | grouped `Table` + read-only `TimeGrid.month` spans (E1) |
| Single keys on the focused table row | keys act on the selection; Shift+F10 opens the row menu |
| Edit a choice, number or date in place | `Select`/`DatePicker` that save on change |
| Row reorder in a `Table` | row actions "Move to top/bottom"; `Sortable` on the planning page |
| Group order in a `Table` | group texts that sort right by name |
| Totals on a server list | `/api/issues/summary` drawn as a line above the table |
| Edit, avatars and a menu per comment; `@` completion | `actions` buttons and a `Modal`; plain names; the server resolves `@first.last` |
| Cut a long comment inside the thread | the thread shows comments in full; `ShowMore` is used in the board drawer, where the app draws the text |
| A menu per notification | "Stop watching" on the issue page |
| Threshold or ideal line as an annotation | a second dashed series |
| A disabled event with a reason in `StateMachine` | the app omits the transition and shows an `Alert` with the reason (WIP, open children) |
| Server problems on single `DataGrid` cells (E6) | column rules mark cells; server problems per row through `saves` |
| Clipboard | read-only `TextInput` in a modal |

## The library after three rounds (25 Dec 2026)

Every marker in the code was read against the library of today. The entries above are left as they were written; this is what holds now.

Answered, and the workaround is gone:

- klar-go: `App.Serve` serves the wrapped handler (`serve.go`), `Config.Language` gives the stored language (`storedLocale`; since 27 Dec klar-go reads it itself and has no `Config.Language`), `Problem.Extra` carries `changedFields`, `List.PageSize` (`paged`), `List.Joins` (`pagedWide`), prepared statements in a change (`prepared.go`), the page cache and four idle connections (`connections.go`), and the adoption of an old `schema_migrations` (`prepareOldSchema`). `node scripts/perf.mjs` at the full seed is within every budget: a bulk change of 4 314 issues 560 to 710 ms (1 829 before) on a quiet machine, 1 801 ms on a busy one.
- `Chart.stacked` on areas: the flow report gives each state its own value, in the tooltip and the table too.
- `Format.monthYear`, `Shortcut.map`, `Grid.width`, `WorkQueue.appShortcuts` and `focusSelected`; the narrow queue shows the list or the issue, so the queue is no longer drawn eight at a time.
- The 20 control labels that `Klar.Form` ignored are gone; the labels are declared with `Spec.label`, and the project wizard's form is one constant.
- `UploadQueue` hides an empty queue, and a long transition name wraps in `StateMachine`.

Still missing, each with its marker:

- KLAR GAP: no component draws bars over quarters on a horizontal time axis (`Page/Roadmap.elm`), and `Kanban` has no swimlanes (E8).
- KLAR GAP: `Grid.rejected` on an optional cell cannot be answered by leaving the cell empty: the problem stays as long as the cell holds the value that was sent, and for "Nobody Known" as assignee that value is empty. `Page/Import/Grid.elm` keeps `setCells`; the footer therefore says "Changed 2 cells" before anyone has typed, and Mod+Z takes the texts out.
- KLAR-GO GAP: a route takes one permission (`requireAny`); nothing refuses a query parameter that no code reads (`validateList`); `Fields` takes both languages when added (`invalid`); `klar_audit` has no method and path; a handler cannot see that an optional body was left out (closing a sprint).

Found:

- LIBRARY, bug: `Select.open` loses the keys that follow the shortcut. It focuses the field, then the search box, then sets the active option, one frame after another. Measured with `p`, an arrow and Enter on an issue: the list was ready 35 to 93 ms after `p`. With 20 or 40 ms between the keys the choice was lost four to six times in six, with 60 ms or more never. With the processor slowed to a quarter it was lost even at 250 ms, most times. The arrow goes nowhere and Enter closes the list, so the person believes the value was changed. This is C11's old flake: a quick person on a slow machine meets it, so it is not only the test. The case waits for the active option; the app cannot mend it.
- APPLICATION, fixed: on a narrow queue (a phone, or a window zoomed in) `a` and `l` opened the assignee and the labels inside the hidden issue, and nothing was seen. The issue is shown first now. Browser case "E2 on a narrow queue". The app has to measure the control to know that the pane is hidden: WANTED from `WorkQueue`, a `focusDetail` that takes the id of a control, or a way to ask which pane is shown.
- Left alone: `Api.Failure.details` reads a field `failures` that the server no longer sends, so it is always empty. Taking it away changes a type that `ApiTest.elm` builds.

## The shared core of the server and the client (27 December 2026)

The preferences moved to klar-go, and the `Idempotency-Key`s and the reading of answers to `Klar.Api`. `Api.Failure`, `Api.KeyBook`,
`Api/Paging.elm` and the seeds of the pages are gone; the entries above that name them tell what was so then.

What the app did wrong before, and does right now:

- **Somebody else in the same tab met what the one before had left**: pages, drafts and answers still on their way. Another person starts from an
  empty model, and an answer of another session is dropped. A 401 of a session that has ended does not end the next one, and a late answer to a
  sign-out only settles its key (`browser-persons.test.mjs`).
- **A press that sets a state could be answered as an older one.** Watch (answer lost), unwatched in another tab, Watch again: the same key and the old
  answer. Such presses use `Api.writeAnew`.
- **A form that is opened again is a new wish** and takes new keys (`Api.newKeys`); only "Try again" in the open form is the same write.
- **After a view was deleted the focus could land one view too far** (`Page/Views.elm`). The rows had no keys, so when the list was read again the link with the
  focus became the link of the next view. Seen in 5 of 25 deletions, in none of 25 since the list is keyed.
- The live poll's writes took the same key after a second sign-in in one tab, since the counter began again. The keys differ per sign-in.
- **A press that was repeated because its answer was lost changed the sprint, the project or the label again**: a second row in the audit log and a raised
  version, so a colleague's open form was refused for nothing. A handler behind `Api.writeAnew` looks first whether things are so already, and
  answers with them as they are (`asItIs` in `server/server.go`, `server/pressed_twice_test.go`). An archived project that is archived again is no
  longer a 409.
- **The page was Norwegian and the server's refusals English** for a person who never chose a language and signed in where the last one read Norwegian.
  Who has chosen nothing gets the browser's language and look, as the server does (`Preferences.withSession`). The page takes the browser's
  first language and klar-go the first of `Accept-Language`, which is the same one: a browser with French first and Norwegian second gets English from both
  (`browser-persons.test.mjs`). An earlier version of this entry said that the two could differ; that was wrong.
- **Opening a dialog took the keys of a sprint's start or close, and of a user's switch, away.** Those writes keep keys of their own (`Api.behind`).

What the port met:

- This server puts `version` or `status` among the `fields` of a 409, and the text there is half of the sentence ("Another sprint is active.").
  `Klar.Api` explained every refusal by the texts of its fields and made a `conflict` with fields an error of the form. It now does so for a 422 only,
  and the app's own `Api.inFull` and `Api.submissionError` are gone. The number of a 422 `tooMany` stood in `fields`; it is `matches` beside them now.
- A notification that could not be marked or dismissed was put back without a word (it stayed as marked when the next read failed too). The bell and the
  Inbox put it back as the server last said it was, and say that the notifications were not changed, or, without an answer,
  that it is not certain (`tests/BellTest.elm`, `browser-live.test.mjs`).
- **A save answered after its form was left** marked the next form of the same kind as saved and left it, so what was typed there was lost without a
  question. An answer to a page that was left is dropped now (`Types.isOfPage`,
  `browser-persons.test.mjs`).
- **A sign-out that failed looked like one that was done**, while the session lived on. The page stays and says that the person is still signed in
  (`browser-persons.test.mjs`).
- Choices that were not saved, and the switch of a kind of notification that went back, said nothing. Both say why now (`browser-persons.test.mjs`).
- Without an answer the page says "The server could not be reached." in the library's words, no longer the app's own "The connection was interrupted."
- The audit log tells a change of preferences in the words of Settings, for klar-go's rows and for the older ones.
