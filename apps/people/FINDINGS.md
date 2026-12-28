# People: findings about Klar

Friction met while building the first slices as a consumer. Format: what, where,
workaround. Klar was not changed.

The library was improved in three rounds after this app was built. What it answers now is marked
**Answered** below, and the workaround is gone from the app.

1. **Wiring for a plain server `Table` is only visible in Harbor's `Main.elm`.**
   `ai/modules/Klar.Table.md` lists `Table.server` and `Table.remote`, but the
   request wiring (compare `Table.query` before and after `Table.update`, correlate
   replies) has to be copied from an app. Workaround: a generation counter for
   replies, `Remote.refresh` before the request, `Remote.settle` on the reply.
2. **Typed copy modules clash with `Msg` constructors.** Not Klar's fault, but
   `Copy.Key` constructors such as `SignOut` collide with `Msg` constructors under
   `exposing (Key(..))`. Workaround: a `...Label` suffix on the copy keys.
3. **`Table.filterSelect` for a server column** gives the selected value back only
   through `Table.query .filters` (`OneOf [ value ]`); the app maps column ids to
   its own query parameters by hand (`fetchEmployees` in `Main.elm`). Later slices
   should try `Klar.ServerList` with the filter bar, which owns this.
4. **No built-in persistence of language, theme and density.** `Settings` holds
   them, the application stores and restores them. Workaround: a `preferences` table
   and `PUT /api/me/preferences`, applied after sign-in. (Closed 27 December: klar-go keeps them, `PUT /api/preferences`,
   and `Klar.Api.savePreferences` sends them.)
5. **Built-in strings follow `Settings` only where the component gets
   `X.settings`.** A `Select` without `Select.settings` silently stays English.
   Workaround: every view passes `model.settings`. A klar-lint rule for a missing
   `settings` attribute would catch this.
6. **`PasswordInput` has its own `State` and `Msg` while `TextInput` is stateless**,
   so the sign-in form mixes two styles and the demo-user buttons call
   `PasswordInput.setValue`.

7. **Form labels are fixed strings in `Spec`, and the state keys come from them.**
   A declaration is a constant, so its labels cannot follow the language, and a
   `Form.State` made with English labels does not fit a declaration with Norwegian
   ones (the keys are slugs of the labels). Workaround: the declaration is a function
   of the application's `t` (`Page.EmployeeEdit.form`), the state is made on entering
   the page in the language of that moment, and the language cannot change while a form
   page is open (it is changed on the settings page). `Spec.serverKey` keeps the server
   names stable. A label that takes the language at `Form.bind` would remove this.
8. **`Table.dateTime` does not exist in this checkout** (the brief listed it). The history
   table uses `Table.text` with `Date.posixFromIso` and `Settings.dateTime`; the column
   then sorts by the formatted text, not by time. `Table.date` works for plain dates (My leave).
9. **`Rule.valuesOf` has no use here yet:** the directory filters come from `Table.filterSelect`
   (`Table.query .filters`), not from a `Rule`. It fits a `FilterBar` or `ServerList` later.
10. **A 409 carries no data into the form.** `Submission.Failed conflict` shows a status
    without retry, but the server's `current` record is not available to the form. Workaround:
    an `Alert` with "Load current values" that fetches the record again and refills the form
    (`Form.set` for every field, then `Form.markClean`). `ConflictResolver` would be the full answer.
    Since 26 December 2026 `Api.Failure.current` keeps the record of the 409, and `Ui.Conflict` goes on from it.
11. **Server-searched `Form.select` needs hand wiring:** compare `Form.query field` before and
    after `Form.update`, tag the reply with a counter, and give the saved choice a label with
    `Form.setOption`. It works, but the three steps are only found by reading `Select` and `Form`.
12. **`Form.finish` does not return the saved values**, so the reply message carries the decoded
    record itself (`Replied Ticket (Result Failure Detail)`), as documented.
13. **Idempotency-Key per attempt is the application's job.** `Shared.keyFor` keeps the key of a
    request that got no answer (network, timeout, 5xx) and reuses it for the same body, so the
    server can recognise the repeat; a changed body gets a new key. Nothing in `Form.submit`/`finish` helps.
    (Closed 27 December: `Klar.Api.write` and `settle` do it.)
14. **No confirmation on "Cancel request".** `ConfirmDialog` needs an overlay host in the shell;
    the cancel button acts at once (the server only cancels what the person may cancel).
15. **`Form.bind` takes a `Locale`, not `Settings`**, so every `datePicker` needs its own
    `DatePicker.settings`, and so on for each control with a zone or today (as documented).
16. **`Settings.encodePreferences`/`preferencesDecoder` fit the server well:** the preferences table
    keeps `locale`, `mode`, `density` and the client no longer maps strings by hand; the server
    accepts density `normal`. The select values still need small `Theme.modeFromKey` / density
    mappings because `Select` values are application ids.

Open for later slices: `Klar.Tree` for the org chart, `PermissionMatrix` fed from
`GET /api/permissions`, `ConflictResolver` for the 409, `ConfirmDialog` for destructive actions.

S4 (approvals, org chart, charts, audit log, command palette):

17. **`Tree.viewRemote` takes `Remote (List (Node id))`, but the nodes of a hierarchy are built from a
    flat list** (`GET /api/departments` answers the tree flattened with `parentId`). The application
    folds the list into `Tree.branch`/`Tree.leaf` on every render (`Page.Departments.nodes`); fine for
    tens of departments, a quadratic filter for thousands. There is no `Tree.fromParents` helper.
18. **A `Tree` sends no messages, so "open the detail" and "what is selected" are two different reads:**
    `Tree.onOpen` gives the id of an Enter or double click, while the selected node is read with
    `Tree.selectedId` after `Tree.update`. Works, but the split has to be learned from the docs.
19. **`Modal` takes its body as `List (Html msg)` and a form inside needs its own `Form.State` per target.**
    The decide dialog re-creates the `Form.State` on every open (`Form.init`) so an old comment or server
    error never shows on the next request. `Modal.setInitialFocus` needs the id of the field, which `TextArea.id`
    provides, so the id string lives in two places.
20. **A page with an overlay needs a second function and a hand-written case in `Main`.** `Page.Approvals.overlays`
    returns `Overlay Msg`, and `Main.overlays` maps it with `Overlay.map`; every new page with a dialog adds a case.
    An `Overlay` that a page could return from `view` itself would remove this wiring.
21. **`CommandPalette.open` wants an opener id** and klar-lint rightly rejects `""`; the palette therefore needs a
    visible "Search (Ctrl K)" button with an id, which is also the discoverable way in.
22. **`CommandPalette.remote` sections share one request here:** employees and departments come from one
    `/api/search`, so both sections map the same `Remote SearchResult`. An answer for a text that is no longer
    the palette's is dropped by comparing the text (`GotHits asked`), as documented.
23. **`Chart.bar` with `horizontal` and 12 long department names** shows values and a hidden table well, but there is no
    way to link a bar to the department page except `onSelect` with an index; not used.
24. **Table filter state as the request** (`Table.query .filters`) is copied again for approvals and audit; the
    repeated `fetch` + generation counter in three pages suggests `Klar.ServerList` should have been tried (see 3).

S4a (client structure, first browser cases):

25. **`Overlay.host` and `AppShell.overlays` are exclusive**, so the sign-in page uses the host and the shell uses
    `AppShell.overlays`; a page with a dialog still hands it to `Pages.overlays` by hand (see 20).
26. **`Card.settings` does not exist**: a Card follows the settings scope of the page, so only the sign-in page, which
    sits outside the shell, needs `Ui.centered` (`Settings.scope`).
27. **Elm forbids shadowing**, so a function per text cannot take a parameter named like another text (`name`, `status`);
    the generated `Copy` takes `a b c` and the locale last. The function per text reads better (`t Copy.save`) than
    the `Key` union, and a missing translation still cannot compile.
28. **The update route still asks for the job and pay fields** (S3b server validates title, department, status and the
    rest), so the personal-only form sends the loaded values back unchanged (`Api.Employee.unchangedJobFields`). S5
    refuses those fields; the helper goes then. Fixed in S5: the helper is removed and the form sends personal fields only.

S4b (Directory on ServerList):

29. **A `ServerList` id must differ from the shell's id**: the list `"people"` made a second DOM id `people` next to
    `AppShell.init { id = "people" }` and `checkPage` reported it. The list is called `"directory"`.
30. **`ServerList.Request` cannot be built in a test** (its `Ticket` is opaque): the `listUrl` cases take the request
    from the `requests` of `init`, `fromQueryString` or `setRule`. Worked, but a `Request` constructor for tests would
    be simpler.
31. **`fromQueryString` takes the page's own parameters from the address only**: an address without `managerId` clears it,
    so a test must put the parameter in the query, not in `setParams`. Documented, but easy to trip on.
32. **Adding a port made the browser cases depend on the browser's language** (flags `language`); the cases set
    `people.preferences` to English first.

S6 (employee record and edit form):

33. **Row keys of the server and of the form differ by one**: the server names emergency contacts
    `contacts.1.phone` (place 1 to 3), `Form.finish` reads `contacts.0.phone` (row from 0). The page rekeys the
    failure (`Page/EmployeeEdit.elm` `fromServer`). A `Spec.rowsFromOne` or a documented base in `serverKey`
    would save every app the mapping. **Answered:** `Spec.serverRowsFromOne`; the rekeying is gone.
34. **A `masked` field validates a value loaded from the server**: the seeded bank accounts had no valid check
    digit, so an unchanged record could not be saved. Fixed in the seed (version 4); worth a sentence in
    `Klar.Form.Spec` `masked`: a loaded value that fails the mask blocks the save.
35. **ConflictResolver needs the current record** (written when `Api.Failure` did not keep the 409 body; it does now, see `Api.current`): the page fetches
    `GET /api/employees/{id}` after a 409. Works; the decision is the app's.
36. **The mask of a field is fixed in the declaration**: Norway (account number) and elsewhere (IBAN) are two
    fields, one drawn. A `Spec.masked` whose mask can follow another field would be one field.

S7 (change, history, terminate):

37. **A `Menu` item that opens a dialog needs the trigger id, which only exists as `Menu.triggerId model.menu`**:
    works, and the same id is the stable DOM id for tests (`employee-actions-<id>`). Nothing missing; the first
    browser test found the button by its text, which breaks in the other language.
38. **A `Timeline` event has no selected state**: `Timeline.withOnClick` sends a message but the chosen event is not
    marked, so the page shows the chosen change's `Diff` below instead of highlighting the event. A
    `Timeline.selected` would let the address (`?record=`) show on the list itself. App workaround: the Diff card.
39. **Splitting a page module by view needs message arguments**: the views of `Page.Employee` that sit in other
    modules take records of messages (`{ onRetry, onToggle }`, `{ toMsg, go, terminate }`) because the `Msg` type
    cannot be imported back. Plain Elm, but a recipe in RECIPES.md for "a page over 800 lines" would save a lane
    the design step.
40. **`Compare` and a `selectable` client `Table` have no "at most N" setting**: the cap of four is the page's
    (it refuses the fifth tick and keeps the old selection). **Answered:** `Table.maxSelection`; the check is gone.

K1 (server onto klar-go). Five gaps, with the name I would want. Only 43 is still marked `// KLAR-GO GAP` in the code:

41. **`klar.Open` does not know a database migrated before klar-go** (People kept versions 1 to 6 in a table
    `migrations`). Workaround: `adoptOldMigrations` in `store.go`. Wanted: `Config.AdoptMigrations string` (the old
    table name) that copies its versions into `schema_migrations`. **Answered:** `klar.Open` adopts a table `migrations` by itself and
    keeps the old one as `migrations_before_klar`; `TestMigrateFromB1Database` covers it.
42. **`List.Sorts` takes one expression and one direction.** A last-name-then-first-name sort needs
    `(e.last_name||char(1)||e.first_name) COLLATE NOCASE` (`byPerson`) and loses the `employees_name` index.
    Wanted: `List.Sorts map[string][]string` (columns that all take the direction). **Answered:** a sort may name several columns with a
    comma; `byPerson` does, and migration 17 gives it an index the directory reads in order.
43. **`List.Search`'s LIKE escaper is not exported**; `likePattern` in `lookups.go` repeats it for `/api/search`.
    Wanted: `klar.LikePattern(text string) string`.
44. **No raw body access**: `cancelLeave` tests `ContentLength != 0` and `updateEmployee` decodes into a map.
    Wanted: `Ctx.HasBody() bool` and `Ctx.Raw() []byte`.
45. **`List.From` cannot take bound arguments**, so the trail query embeds the numeric path id as a literal.
    Wanted: `List.FromArgs ...any`. **Answered:** `List.FromArgs`.
S9b (approvals, server). Nothing missing from klar-go for this slice. Two notes:

46. **A bulk write with per-row refusals fits `Ctx.Fail` badly**: `POST /leave/requests/bulk/decision` must answer 200
    with a result per row while the transaction keeps the rows that worked, so each row's checks run before its first
    write and a refusal is turned into a result by hand. Wanted: a documented `Ctx.Try(func() error) error` that
    rolls back one row (a savepoint) and keeps the rest.
47. **Override rows need a column**: the `ApprovalFlow` doc has `decidedBy` for a deputy but nothing for "a holder of a
    stronger permission decided this step"; migration 8 adds `override` and the server treats that row as final for
    the step. Fixed in the library (daa970d7): the client now draws it with `ApprovalFlow.overriddenBy`; the override row is left out of the step's approvers.

Also seen: no after-commit hook (avoided by reading grants per request; wanted `Ctx.AfterCommit(func())`), and the
audit action names `auth.login`/`auth.logout` changed what the Audit page shows (client labels added).

S10 (time off, client). One library note:

48. **`Radio` has no `settings` attribute**, so the type radio of the leave form cannot take the locale; its labels come from the form's
    `Spec.label`. Wanted: `Radio.settings`. The earlier "no 2027 holiday" finding was the seed, not the library: the demo employee is
    in DK and the seed had no Danish holidays; fixed in the seed.

S11a (inbox and leave requests). One library note:

49. **`Table.bulkActions` knows only the rows of the page.** "Select all N matching" has no way to hand the filter to the action, so a bulk
    approve over every matching row needs the server to take a filter, or the client to page through ids. Wanted: a bulk message that
    carries the selection as `Rows (List id) | AllMatching`.
    **Answered in be7eb4dc**: `Table.selection` gives `AllMatching { except }` and `ServerList.target` gives `Matching { query, rule, except }`; the
    client sends the query and the exceptions to the bulk endpoint and no longer pages through ids (the cap of 1000 stays on the server).

50. **A per-user default of a shared view** needs the application to keep it: the library marks a locked view as default, but a shared row has
    one owner. People stores the choice per user in `meta` (no migration); a rewrite of a shared view by its owner gives it a new id, which drops
    other people's default of it (they fall back to no default).

S14a (roles, access preview, users). Notes:

51. **`Form` has no password field**: the account dialog cannot ask for an initial password (`Form.textInput` shows the text; `PasswordInput` is not a
    form field). Workaround: the server makes a one-time password and the page shows it once in an Alert. Wanted: `Form.passwordInput`.
52. **`PermissionMatrix` group names are plain text**: `inGroup` takes the text of the group, so a list from the server in English shows English group
    names on a Norwegian page (roles and permissions are localised by the page, groups are not). Wanted: the group as a function of the locale, or
    a key with a label like roles and permissions have. Not worked around.
53. **`Compare` cells are text**: the "Restricted: <permission>" cell is a plain string; a Badge there would need `Compare.html` with a second text.
    Used text; fine.

S8a rest (organisation). Notes:

54. **`Splitter` has no responsive mode.** Two panes side by side stay side by side at 390 px. The page reads the viewport width
    (`Browser.Dom.getViewport`) when it opens and after every tree message, and passes `Splitter.stacked` with a taller height below 900 px. A
    window that is resized with nothing else happening keeps its layout until the next message. Wanted: a breakpoint attribute
    (`Splitter.stackedBelow 900`) or a container-width subscription. Browser case J8c checks it.
    **Answered:** `Splitter.stackBelow 720` with `Splitter.stackedAsContent`; the page no longer reads the width of the window.
55. **`Tree.lazy` count before the children are loaded**: a lazy node shows no count until its children arrive, so "everyone below" had to come from
    the server with the parent's answer (`belowCount` on each report) instead of from the loaded children. Fine; noted because the doc suggests the count follows the loaded list.

S13a (Home, palette, search, shortcuts). Notes:

56. **Resolved (B23): `ListItem.highlight`.** The Search page marks the match in the row's title with `ListItem.highlight text`; the second, hidden text at the end of the row is gone.
57. **`CommandPalette` keeps itself open for a message that is sent from outside it**: an item picked with a synthetic click (and, to be safe, with Enter) left the palette open on the next page, so `Main` closes it in `GoTo`, `Visit` and `OpenSearch`. Wanted: the doc says the palette closes when an item is picked; say what `close` is for when the item's message navigates. **Answered:** a pick closes it; `Main` no longer does.
58. **`Chart` data tables are hidden**: the chart writes its own visually hidden table, so the plan's "a table with the same numbers" needed a second, visible `Table` per chart (client mode, the same rows). Wanted: `Chart.showTable` that draws the built-in table visibly, so the numbers cannot differ from the picture.
59. **`Table.view` needs a `State` per table and a message per table**: four tables on Home cost four fields and four messages for static rows. Wanted: a stateless `Table.simple` for a short list that needs no sorting or paging.

S11b (absence calendar, deputy, CSV). Notes:

60. **Speed of the matrix**: a department of 54 people x 31 days is on screen 172 ms after the pick (browser case `Speed`, full seed), so the plan's fallback table "Who is away" was not needed.
61. **`Table` pages by default**: a client table of 60 people shows 25 rows until `Table.setPageSize 100` and `Table.pageSizes [ 100 ]` are given; an absence matrix must say so or it cuts people away.
62. **A row of a `Table` has no id to give a `Drawer`** except through `rowActionsId`, so the matrix has a row menu "Show absence" besides the row click (klar-lint `opener-without-id`).
63. **`TimeGrid.month` has its own previous and next**: its toolbar moves the month by itself, so the Month view keeps its own range and fetches it when `visibleRange` changes instead of following the page's month buttons. Wanted: a way to drive the grid only from outside.
64. **The CSV is a plain navigation** (`Api.download`, `Nav.load`) to a server file; `Content-Disposition: attachment` keeps the page.

- **B23, S14b.** The audit log (`/audit`): a row opens a drawer with a `Diff.fields` of `detail.changes` and a `JsonViewer` of the raw detail; a `DateRangePicker` and the table's filters narrow the list and the same filters go to `/api/audit/export.csv` (total + 1 lines, audited). Edits of employees, departments (update, move), users and the role matrix now store their changes (`q.auditChanges`); `TestEveryWriteHasChanges` also fails when an `update` audit call without changes is added (preferences, onboarding ticks, leave and review updates are the named exceptions: their summary says it all).
- **B23, Norwegian review.** Found by the C9 sweep and fixed: record reasons (`hire`, `promotion`...) as words, dates as `17. mai 2027` in the job and pay tables, the history and the leave preview (English keeps the ISO text), field names in the history, the permission areas of the roles matrix, two `SegmentedControl`s without settings. Audit summaries were English in both languages until S15.
- **B23, Chart.showTable** replaces the three hand-made tables beside the Home charts.
- **B23, S9c.** The full seed's time is spent per request (insert, approval chain, day rows) and in SQLite page reads on Windows: a 400 MB `cache_size` in the seed transaction cut it from 49 s to 20 s. The plan's 51 000 requests are 21 000 now (plan 3.4 cut: 18 months of history); leave days are over 100 000. No library gap found.
- **B23, S16.** `Popover.customTrigger` with `Indicator.count` around a `Button.iconOnly` works as the docs say; the `aria-describedby` has to be put in the same `Button.htmlAttrs` list as the attributes the popover hands over, and `Indicator` draws its hidden text element (empty at zero) so the id never dangles. `NotificationCenter.onReadAll` hands over only the loaded ids, so the app ignores them and asks the server to read all (the bell may hold more than a page). Main.elm had to give up 40 lines to take the Live glue (palette toggles and the two header buttons moved to `Shell`). The ticker acts through the HR account's session because only the six demo users have accounts; it renames the audit rows to "System" afterwards.
- **B25, S18a.** `Form.rejected` on a form whose last step is the field-less Review stays on Review (the summary lists the problems with buttons); to return to step 1 on a duplicate email the page calls `Form.goToProblem` with the first of `Form.problems`. A second port module (`Ports.elm`) keeps the print port out of `Main`, which was at its 600 lines. The `Select` combobox has the id `<form>-<field>` until opened, `<form>-<field>-search` once open (browser cases use the first). A start date in the hire month gives no vacation grant (the server pro-rates by whole months: December hires get 0); the wizard posts the grant on the hire date at once and roll-forward skips it then.
- **B25, S13b.** `Chart.combo` with `secondaryAxis`, `Chart.heatmap` and `Chart.showTable` worked from the docs; a `Table` with `groupBy` and `hiddenByDefault` on the group column exports the group first, as documented. No library gap found. The report totals come from one pass over the employees in Go (3 000 rows), not per-month SQL.
- **B26, S17.** `Engine` spike (plan 5.7): an `Engine` run of the onboarding definition follows the server's path exactly (start, before, wait, day1, week1, month1, probation, Extended back to month1, probation, done) when an input and a wait take `Engine.complete` and a task takes `Engine.choose` of its one label; `complete` alone leaves a task node where it is, and `complete` followed by `choose` skips a node. So `WorkflowRun.view` could draw the Process tab, but the server still decides, so the tab draws `WorkflowNode.view` per node from the server's status (tested in `ChecklistTest`). `Workflow.validate` refused an edge without a label, so the plain edges were called "Continue"/"Fortsett". **Answered:** a plain edge may have the empty label. `WorkflowNode.view` takes a `Workflow.Node` (title, kind) only; the status and the visit count go in as host text (`status`, `detail`), which worked. `Tabs.withCount` renders in the tab's text ("Onboarding,4"), so a test finds a tab with `startsWith`.

- **B26, S19.** No library gap found. Notes: `Page.Review` is one `Pages` variant for four screens (list, cycle, cycle form, review form) so `Pages.elm` grew by 37 lines, not 150. `Spec.date` with `required` is still a `Form.Field (Maybe Date)`. `Spec.choice` + `Form.segmented` draws radio inputs `<form>-<field>-<n>-<field>-group` / `-1` ... `-4` for 1 to 5 (the first has no suffix); a case sets a rating by clicking the input. `ListItem.listId` does not become the element id. The audience filter is shared with the directory by `employeeFilterOf(filterSource)` so the stored query and the list cannot drift. The plan's "review forms in /inbox" was not done: `Page.Inbox` decodes leave items only; a kind per slice needs a union decoder there. The "second confirmation" of an advance is the one dialog, whose text names the count of unsubmitted forms (manager phase) before it sends `force`.

- **B29, S20.** Calibration: `DataGrid` with `choice` columns, `Grid.changes` feeding the chart and the nine-box, `Grid.rejected` and `Grid.canSave` worked from the docs. Notes: (1) after a 409 the stale cell shows the other value as its problem only while the application row is not refreshed, so the page kept the model rows and the new version per row; since 26 December 2026 the rows of the 409 replace the old ones (`Ui.SheetConflict`), and the person keeps the typed values or takes the new ones. (2) `DataGrid` has no hook that says "the typed cells changed", so `dirty` is recomputed from `Grid.changes` after each `GridMsg`. (3) Fill down (Ctrl+D) over a department is one `PUT`; the small seed has only 4 rows in its largest department, so the browser case fills 4 rows, not 10.

- **B30, S21.** Pay and bands: `Table.money` in a `ServerList`, `DataGrid.money`, `Tabs.links`, `Chart.scatter` and a `Chart.line` with `dates` and three `dashed` series all worked from the docs; the app compiled on the first try. Notes: (1) `salary_bands.version` already existed from migration 5 (the plan listed it; no migration was needed). (2) A cross-column rule (min <= mid <= max) has no place in `DataGrid`: the grid checks one cell at a time, so the page compares the changed rows on Save and marks the cells with `Grid.rejected` before sending. Since a mark goes away only when its own cell changes, the page compares the marked rows again after every change in the grid (`Page.PayBands.Order.recheck`); before that, correcting the midpoint left the mark on the minimum and Save stayed off. `Grid.rejected` cuts off a long message in the last column ("The maximum cannot be below the midpoint."), so the text above the grid names the band and the fault too. A wish: a rule that sees the whole row. (3) The totals of a `ServerList` over all matching rows are one text per key (`setTotals`); a total per currency is several amounts, so the page keeps the totals beside the list from the same answer and draws one `Stat.money` per currency. (4) A person paid in DKK, EUR or USD has no band of their own: the page and the seed measure them against the NOK band (stated in `pay.go`).

- **S18b, documents.** `UploadQueue` in a `Modal` with `addImmediately`, `Http.track` and the ticket per transfer worked from the docs and RECIPES 9 on the first build. Notes: (1) an empty queue still draws "0 files · 0 waiting · 0 transferring · 0 failed · 0 completed · 0 cancelled" above "No files in the queue", which is a lot of noise in a small upload dialog; wanted: a way to leave the queue out while it is empty. (2) The summary says "1 files". (3) `maxSize` is shown in decimal megabytes, so the usual cap of 5 MiB reads "Max 5.2 MB". (4) `Tabs` on a phone does not scroll to the selected tab when the page opens on it. **Answered:** `Tabs.reveal`, which `Page.Employee` sends when the person arrives. (5) `ListItem` cuts `secondary` with an ellipsis and gives `trailing` all the room it asks for, so two labelled buttons and a status leave 25 px of the title at 390 px; the rows use icon buttons and put the urgent words first.
- **S18b, the top bar.** Four labelled buttons in `AppShell.actions` ran over the brand and out of the screen at 390 px and nothing warned (the document itself does not scroll, so an overflow check passes). The bar now has `AppShell.onSearch`, icon buttons and `Menu.kebab`.
- **S18b, a bug in our own keys.** `Api.keyFor` builds the idempotency key from a seed, a scope and a counter that starts at 0 in each page's model. The seed was one per load, so the same write after leaving and opening a page again replayed the first answer. The visit number is now part of the seed. klar-go answered as documented; its docs could warn about keys made from counters.

- **S21b, equality statement.** A client `Table` with `groupBy`, `unpaged` and `unsortable` columns, `Chart.bar` with `referenceLine` and a printed page worked from the docs. Note: groups are drawn in alphabetical order of their label and a statement's order (levels first, then all) cannot be given; "All levels" happens to come first in English and in Norwegian, which reads well here.

- **S19b, goals.** `InlineEdit` in a `Table.cell` (one state per row in a `Dict`), `Table.progress`, `Slider` and `Timeline` in a `Drawer` worked from the docs. Notes: (1) a `Modal` with the id `x` draws its title with the id `x-title`, so a field "x-title" inside is a duplicate id and loses its label; nothing says so in the docs of `init`, and only our own page check found it. (2) `Timeline.ungrouped` shows only the time of day, so a history over several days must stay grouped. (3) `ListItem` cuts a long text, so it is no place for a note a person has written. (4) `InlineEdit.failed` with a `Remote.conflict` never sends the same text again, also when the page has taken the new version from the 409 and the next save would go through; the page hands over a `Remote.unknown` with its own title to get "Try again". A wish: let the app say that a problem can be sent again. (5) `InlineEdit` in a `Table.cell` needs `Table.wrap` on the column, or what a refused save says is cut at the edge; the docs do not say so. (6) `InlineEdit.setValue` replaces a refused text that was opened again and not yet changed, so the page leaves an open editor alone.

- **S28, sick leave.** `Spec.shownWhen` with `requiredWhen` for a last day that is only asked for when it is known, `Form.switch`, `NumberInput.suffixText`, `Progress.outOf` with `valueText` and `Form.bind` in a `Modal` worked from the docs. `ApprovalFlow.withDue` takes a moment, so a step that is due on a day read "Due 2026-06-17 00:00 UTC". **Answered:** `ApprovalFlow.withDueDate`.
- **Full seed, speed.** Indexes of the leave tables are dropped while the seed runs and made again after it, days and ledger rows are inserted many at a time, and holidays, work patterns and chains are read once: `TestFullSeedLeaveVolume` went from 28 s to 18-20 s on the same machine, still over its 15 s. SQLite chose the date index for `updateOnLeave` on the full seed and took 95 s; `INDEXED BY leave_employee` names the right one.

- **S27, proposals.** `WorkQueue` with several kinds of line, `Diff.fields` and `ApprovalFlow` together in its detail worked from the docs. The old `GET change-preview` told a manager without `compensation.viewTeam` the pay in force and the ends of the band; it does not any more.

- **S22, pay round.** `Grid.computed`, `Grid.setCells` ("Use the suggestions"), `Grid.changes` feeding the budget tiles while typing and `Grid.rejected` worked from the docs. `Grid.money` has one currency for the whole column, so the sheet had number columns beside a currency column. **Answered:** `Grid.moneyIn .currency`; the currency column is gone. Note: `setCells` compares texts, so "839520" in a cell that shows "839 520" counts as a change; write the text with `Format.decimal` in the language of the page.

- **S15, language and finish sweep (24 Dec 2026).** Every route opened in Norwegian, dark, compact and at 390 px. Found in the app and fixed: raw dates (`2027-05-01`) and months on 14 pages, "1.4" with a point in Norwegian, job families and field names as codes, audit summaries and "Latest activity" in English (now translated by `server/audit_nb.go`), "Kansellert", "Nødkontakt" and "Lønnsrunde" replaced by the words Norwegian HR systems use, counts without a noun under the title, checklist buttons that pushed the title out at 390 px, the "By department / By reporting line" control cut to "By d..." at 390 px, one page with "kr" where the rest write the currency code. On Klar: the `item` of `Spec.rows` and the label of `Spec.step` were one text each (**answered:** both take the locale), and `WorkQueue` had no text for an empty queue (**answered:** `WorkQueue.emptyState`); `Stat.money` writes "kr" for NOK, SEK and DKK alike, so tiles of several currencies use `Stat.value` with `Money.toString`.
- **S24, keyboard and accessibility (24 Dec 2026).** `scripts/browser-keys.test.mjs` does three journeys with no mouse and no `focus()`. Found and fixed: after a decision in the Inbox by key or by button focus was on `body`, so the next key did nothing; `g c` and `/` were missing; the help did not list the keys of the Inbox and the pay grids. `WorkQueue` could not focus its selected line when the decided one was gone. **Answered:** `WorkQueue.focusSelected`; the next key works at once. The absence matrix (`Table.onRowClick`: Tab, arrows, Enter, Escape), the `Tree`, dialogs and drawers gave focus back without help from the app. Every disabled control has a reason (`aria-describedby`), save Save and Discard that wait for a change and the ends of a pager.

- **S26, measured against the bar (24 Dec 2026).** `scripts/browser-tour.test.mjs` does the README's tour start to end. It
  found a checklist that offered "Read and accept" and "Skip" to people the server refuses, a scheduled promotion of
  somebody paid far over her band, and an audit log of four rows. Notes on klar-go: (1) `List` reads the joins of every
  skipped row, so the last page of 21,000 leave requests took 535 ms; finding the 25 ids over the narrow table first takes
  9 to 15 ms. **Answered:** `List.Joins` does this; `listLeave` uses it. (2) The store has no `ANALYZE`, so SQLite prefers the status or date index to the employee's; three queries
  name their index. (3) A `sql.Tx` starts a goroutine per query; a seed of 200,000 small queries is a third faster on one
  `sql.Conn` with its own BEGIN and COMMIT.
- **S26, the first whole `verify` (24 Dec 2026).** Two of 121 browser cases pressed Sign out and nothing happened. The
  account menu came into the bar when `/api/demo-users` answered and pushed the buttons before it 40 px to the left, so a
  press during the load missed. The menu is now there from the first draw. The docs of `AppShell.userMenu` could say that a
  menu that comes later moves the actions. Found beside it: a sign-out that failed showed the sign-in form with the
  session still open; it now stays and says so. The seed writes its leave many rows to a statement and takes about half the time.

- **The improved library (25 Dec 2026).** All six KLAR GAPs of the client and four of the five of the server are answered and their
  workarounds deleted. Defects of our own found on the way, each fixed with a test: `Settings` never had the time or the zone, so the
  employment confirmation was printed as "Issued" with no date and no list knew what is overdue (the session answer now carries the
  server's clock); the organisation said "0 (0 direct)" people for every department, because the answer about one department has no
  counts and the decoder put 0 in their place (the card reads them from the tree); the outcome of a bulk change went away again
  when the closed dialog gave the focus back; the rows of a review form were called "Competency" in Norwegian too.
- **Two testers in every role (25 Dec 2026).** 42 findings, 41 fixed. Most had one of four causes, each fixed in one place: the
  client guessed what a role may do (the record now carries `can`); the seed wrote a history that was not the records (it is now
  derived from them); a sick leave without a last day was read as one that ends today; and a key or an English word was printed as
  it came from the server. On Klar, still open: (1) `PermissionMatrix` cuts the names of the permissions at 1280 px with no way to
  widen or wrap the column, so the roles page shows "See the team's private phon..." (the whole name is in `title`).
  (2) `Chart.dates` writes days without a year on an axis of two points years apart; the salary chart uses `Chart.categories` with
  whole dates when there are fewer than three points. (3) `Text.paragraph` and `Text.muted` do not break a very long word, so a
  long name pushed the page sideways at 390 px; the approvers are a `DescriptionList`, which breaks it. (4) The error summary
  names a row of `Spec.rows` by its number only; the message of the server names the competency instead. (5) klar-go's
  `Ctx.Require` puts the key of the permission in its text; `Copy.Permission.inWords` puts the name in its place.
- **A fresh tester (25 Dec 2026).** 11 findings, all real, all fixed. The faults that stood in more than one place: a form in a
  dialog drew `Form.summary` but not `Submission.view`, so a 403 or a lost connection was silent (balances, policies, days off,
  end employment, back at work, accounts, departments); a drawer with typed changes closed without a question (now `Ui.Discard`);
  a button that goes away with what it did left the focus on the page body (`Ui.landing` and `Klar.focus`). On Klar, still open:
  (1) a toast lies over the decision buttons in the detail of a `WorkQueue` in a narrow window; only a row of form actions lifts
  it, so the Inbox says what it did in an `Alert` above the queue. (2) The bulk bar of a `Table` with the id `x` takes the id
  `x-bulk` without saying so; our dialog had the same id and opened without the focus, and no check of the library says it.
- **A second fresh tester (25 Dec 2026).** 9 findings, all real, all fixed. The causes that stood in more than one place: a rule
  that the stored query cannot say was left out in silence, so an unfinished condition, "Any" over two fields, "Not" and a group
  all became everyone (now refused with a reason, `Api.Review.audienceProblem`); the button that goes away took the focus with it in
  bulk changes, deleted documents, removed days off, cancelled changes and the last phase of a cycle; the audit drawer wrote the
  amounts of a band in minor units and days in hundredths. On Klar, still open: (1) `DataGrid.pinned` lets go in a grid narrower
  than 480 px, and there is no way to keep a short name column in view on a phone. Three grids have a second set of columns there
  (`Context.phone`): the name and the cells to fill in first, with fixed widths. (2) `RuleBuilder` has no way to offer "All" only,
  for an application whose stored filter has no "Any"; `noNegation` and `maxDepth` cover the rest.
- **A third fresh tester (25 Dec 2026).** 5 findings, all real, all fixed. The list of running checklists asked for one page of
  200 and said nothing about the rest; it is now a `ServerList`, and the numbers on its tabs are the totals of the server. No other
  list of the app reaches its limit in the full company (the longest Inbox has 10 lines of 100). The rest had
  causes that stood in more than one place: Save and Discard of a sheet are disabled by what they did, so the focus fell to the page
  body (bands, pay round, calibration and the roles; now the message, the first marked cell or the grid); a form that is not a
  `Klar.Form` marked its fields and left the focus on the button (documents, goals, deputy, password; now `Ui.focusFirst`); a day or
  a count was written without `Ui.day` or `Ui.count` (probation, planned moves, the names of record rows for a screen reader; bands,
  ratings, days off, unsaved changes).
- **A fourth fresh tester, on two people at once (26 Dec 2026).** 3 findings, all real, all fixed. A 409 answered with the
  current record and the app threw it away, so a dialog kept the old version and was refused for ever (department, policy,
  account; the same in the review form, the review cycle and the goals, whose 409 carried no record at all). `Api.current` reads
  it and `Ui.Conflict` merges: what was typed stays, the rest follows the server, and the message names each field with its new
  value. The three sheets marked the first money or rating column of a stale row whatever had been changed; `Ui.SheetConflict`
  marks the cell both changed, and only that. The two pages with `ConflictResolver` open the card far above the button on a
  phone; the focus goes to it now, and back to the button when it closes. On Klar, still open: (1) a mark set with
  `DataGrid.rejected` blocks `canSave` until another text is typed, and there is no call that takes it away and keeps the text
  ("my value stands"). `Ui.SheetConflict.keepMine` names the row with a column the grid does not have, which works because
  `rejected` replaces the marks of a row and skips unknown columns. (2) The text of a marked cell is cut off at the right edge of
  the grid in the last column, so the message above the sheet says the value too.
- **The Process tab** drew a read-only `WorkflowBuilder` (with its disabled palette) above the stages, so the process stood there
  twice. The builder is gone, the tab is only for those who run checklists, and each stage names who works on it.

## The shared core of the server and the client (27 December 2026)

The preferences, the inbox, the `Idempotency-Key`s and the reading of answers moved to klar-go and `Klar.Api`. What the app did
wrong before, and does right now:

- **Somebody else in the same tab got the saved views of the one before**, when a session had ended and another person signed in, and
  when an answer was still on its way at a sign-out. Another person starts from empty pages, and what was asked for in another session
  is dropped (`Main.elm`). A late 401 no longer ends the next session of the same person. `scripts/browser-persons.test.mjs`.
- **A grant could be answered as an older one.** Grant (answer lost), taken back by a colleague, Save again: the same key, the old answer,
  and the grant was not there. A press that sets a state takes a new key each time (`Api.writeAnew`).
- **A dialog that is opened again is a new wish** and takes new keys (`Klar.Api.newKeys`): the same goal or the same adjustment twice can be meant.
- **A list of saved views that could not be read said nothing**, and neither did a save that failed. The button says the first, and the
  second can be tried again (`Page/ListViews.elm`).
- **A deputy could not be ended after the session had ended**: "End" told the 401 as a notice. It leads to
  the sign-in page like everywhere else.
- **A notice belongs to a user in klar-go, and to an employee here.** An employee can be told something before the account exists. Such
  notices wait in `notifications_waiting` and are delivered when the account is made, in the order of the time they were sent.

- **Done, undone, done again was answered as the first time.** An open key belongs to the same address and body, and stays open when an
  answer is lost. Approve, undo (answer lost), approve, undo: the page said "Decision undone." and the request stayed approved. The
  same held for follow-ups, a last day, a deputy, a day off, a scheduled change that was cancelled, a pay round that was sent back and
  a review cycle's next phase. A step now carries the `event` or the `version` the person saw, or the dialog takes new keys at each
  opening. New keys alone would be wrong for the two steps that go on from wherever they are: a page that is behind would skip a phase
  of a review cycle or answer the next round of a checklist. Those say which phase or step they are about, and the server refuses another.
- **A save of the views by HR took the default from others**, because every row got a new id. A view keeps its id now (`server/views.go`).
- **The settings page went back on a choice made in the palette**: its three fields kept what they had, and the next change of one of them
  sent all three. They follow what holds.
- **The address of the one before stood in the sign-in form** after a sign-out, and **a demo switch that failed threw the person out** to the
  sign-in page. Both are gone.
- `Page/EmployeeForm.elm` was imported by nothing and did not compile, and is deleted; `Page/EmployeeEdit.elm` has its work. So are 20
  unused imports.

- **A one-time password was in the database in clear text for a day**, in the stored answer that a repeat gets. The two routes that make one
  call `NoReplay`, and the page tells a lost answer in words (`Page/Users.elm`, `server/password_test.go`).
- **A mark or a dismissal that failed made the inbox look old** ("Refresh failed"), though nothing was read. The list stays as it was, and an
  alert in the bell says that the notifications were not changed, or, without an answer, that it is not certain.
- **A save answered after its form was left** marked the next form of the same kind as saved and left it, so what was typed there was lost without a
  question. An answer to a page that was left is dropped now (`Main.answered`,
  `browser-persons.test.mjs`).
- In a fresh demo database today's notice stood below older ones in the bell: the sick leave was seeded before the notices.
- **Somebody who never chose a language got that of the one before** at the same machine, and the look too. They get the browser's.
- **A press repeated after a lost answer was a second change** for grants, a department's move and saved views: one more row in the log, and a
  raised version of the department. The handler looks first (`req.asItIs`, `server/pressed_twice_test.go`). The log counts only the grants
  that were different.

Not closed: a leave form that stays open after a lost answer, while the same request is cancelled in another tab, gets the old
answer when it is saved again; the page of the request then shows it as cancelled.

## KLAR GAPs in the code

| Where | What is missing | What the app does |
| --- | --- | --- |
| `server/lookups.go` | klar-go does not export the LIKE pattern of `List.Search` | `likePattern` escapes the text for `/api/search` |
