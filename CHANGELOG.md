# Changelog

## Unreleased

The first release, 1.0.0, establishes the public API; the date is set when it is
published. There is no earlier history, so this is a feature list. Current contracts
and examples live in the [module documentation](ai/modules/README.md); possible
future work is in [ROADMAP.md](ROADMAP.md).

Klar is a toolkit of more than 150 modules for data-intensive Elm applications.

### Changes since the pre-release

The API in this list differs from the pre-release that the example applications and the
gallery first used. If you built against a source checkout, change these before 1.0.0:

- `Klar.Api` is the client side of a klar-go server: requests and how to read every answer, the
  `Idempotency-Key` of every write (`write`, and `writeAnew` for a press that sets a state), the
  parameters of a list, preferences, saved views and notifications. It sends nothing: the
  application's adapter imports `elm/http`.
- klar-go: `Config.Language` is gone. An application whose users choose a language calls
  `App.ServePreferences`, and the locale a user has stored is the language of their requests.
- `ServerList`: the `save` of a `Step` holds all the views, the locked ones too, so a locked
  default is no longer lost. `Api.saveViews` and `SavedViews.changes` take it as it is; a backend
  of your own that stores the list leaves out the views with `isLocked`.
- `SavedViews`: with `remote`, the list offers no save, rename, delete, share or default until the
  views have come. A save after a failed load wrote over the stored views.
- klar-go: `App.ServePreferences`, `App.ServeViews` and `App.ServeNotifications` serve each
  person's preferences, saved views and notifications; `klar.Notify` writes a notice in the
  transaction of the change.
- klar-go: the replay of a sign-out ends the session it came with. A sign-out whose answer was
  lost, sent again with its key after a new sign-in, answered 204 and left that session alive.
  It holds in another tenant and with `Ctx.NoReplay` too.
- The buttons of a `CommentThread` keep the focus while a comment is sent or saved: they are
  `aria-disabled`, not `disabled`.
- `MultiSelect`: a field made `readOnly` or `disabled` while its list is open closes the list and
  keeps the focus. With `creatable`, text typed but not chosen becomes a value when the user
  leaves the list; Escape drops it.
- `InlineEdit`: `setValue` no longer replaces a refused text that is open again, and after a
  conflict it makes "Try again" and Enter send the same text once more.
- `DatePicker.isEditing` says whether `setValue` would throw typed work away, as in
  `DateRangePicker`.
- `DateRangePicker`: a reversed period stays invalid until the text typed next is read.
- `DataGrid`: the message of a marked cell is no longer cut at the edge of the grid, and
  `rejected` with an empty `problem` takes the marks of the row away.
- `Table`, `ServerList`: a row that new data moves keeps the focus that was in it. In `WorkQueue`
  too, where leaving the page with the focus in the list no longer sends the next page a message.
- `Select`, `MultiSelect`, `TreeSelect`, `Cascader`: a page that is replaced while the list is open
  no longer sends the next page a message, and a button of the list that goes away gives the focus
  to the search box in every browser.
- Every field and component: a page that is replaced while the focus is in one no longer gets a
  message meant for the page before it. So the `onBlur` of `TextInput`, `TextArea`,
  `PasswordInput` and `MarkdownEditor` is not sent for a field that is taken off the page with
  the focus in it: save from `onInput`, or when the page changes. A field with a state of its own
  keeps what was typed and reads it when it is drawn again. Until then `value` (`picked`, `values`)
  does not have it: before you save from a dialog that your code closes or a field that you hide,
  call `setLimits` of `DatePicker`, `TimePicker`, `DateRangePicker`, `DateTimePicker` or
  `TagInput` (new), and read `Autocomplete.text`.
- `Form`: a date, a time or a tag that is being typed when your code changes the step is in the
  values.
- `WorkQueue.focusSelected` for a record that is gone no longer takes the focus from a newer
  selection.
- An open list, menu or calendar lies over the toasts, and the toasts keep clear of the last
  row of buttons in the detail of a `WorkQueue`. A toast whose view went away while the pointer was in it no longer
  waits for ever.
- Focus that the page moves a moment after a `Modal`, `ConfirmDialog`, `Drawer`, `LeaveGuard` or
  `Popover` closed stays there; the dialog no longer takes it back.
- `AppShell`: focus that goes to the start of the page, because the opener of a closed dialog is gone,
  no longer scrolls the page by its top padding.
- `TimeGrid.withdraw`, `Kanban.withdraw` and `Sortable.withdraw` take back what the live text said
  about a move that came to nothing.
- `WorkQueue`: a focused row that is sorted to another place keeps the focus, unless the
  application sends the focus somewhere else in the same update.
- Closing the row menu of a wide `Table` no longer scrolls it sideways, and a cell of a `Budget` that
  gets the focus is scrolled clear of the sticky columns.
- `TimeGrid`: the label of now covers the label of an hour it would lie on, and of several `reveal`s
  the last one counts.
- `Form.finish` with `Rejected []` moves no focus: the summary has nothing to show.
- In Norwegian one line of a `RuleBuilder` is a "betingelse" ("Legg til betingelse", "Felt,
  betingelse 2") and its operator is named "Operator", in `FilterBar` too; "regel" is the whole.
- klar-lint: `missing-settings` also reads `Form.Layout.unsavedFlag`, `unsavedChanges`,
  `errorSummary`, `status` and `requiredNote` and `Form.Submission.view`, and `text-run-together`
  a list built with `::` and `List.map`.
- A toast never lies on an open dialog or drawer: it stands beside it or in a band above it, and
  the dialog keeps its place until it closes. The button that sends a comment, a chat message
  or a `form` stays free while the focus is in it, and so does the field with the focus when
  there is room; a press on a toast then leaves the focus in the field.
- klar-go: the 403 text of `Ctx.Require` no longer ends with the code of the permission. The code
  is in the answer's `permission`; `Config.PermissionName` gives its name in words for the text.
- `UploadQueue.canAdd` is `True` when a refused file stands beside accepted ones, and a file
  that `FileDrop` refuses no longer stops the good ones chosen with it.
- `Spec.whole` keeps typed decimals and shows its problem; it no longer rounds them.
- The all-day row of a `TimeGrid` stays under the header while the hours scroll (`maxHeight`).
- `WorkQueue.showDetail` shows the detail pane of a narrow queue without moving the focus, for
  an update that opens a form or a list in the detail itself.
- `WorkflowBuilder.readOnly True` shows the facts of the selected step as text, not disabled
  fields, and no inspector when nothing can be selected.
- Delete on an empty `DataGrid` cell answers a problem that `rejected` put there.
- `DatePicker.setValue` with the date the user has just typed keeps the text, so the `Enter`
  that ends the typing does not open the calendar.
- A picture in a `Layout.stack` is no longer stretched past its own size.
- `klar.LikePattern` (klar-go) is the pattern of `List.Search` for a LIKE of your own.
- `ConfirmDialog.setInitialFocus` starts the focus in a field of the question (the reason
  of a rejection).
- `TimeGrid.keepInSight` marks the events a full group draws before the others.
- `DateRangePicker.isEditing` says whether `setValue` would throw typed work away. An accepted
  period that `setLimits` refused later is not typing, so it does not count until the user
  changes it.
- `Overlay.host` remembers the focus for 32 closed dialogs instead of 12, so 20 more wrapper
  elements lie around the page: a test that finds the page by its depth must look for an id.
- A stepped form can be saved again after a refusal that no shown field owns (another key, or
  `""`): `Form.advance`, `Form.goTo` and the stepper no longer stop on it, and the summary
  lists it until the next save.
- A `Menu` keeps its highlight and its open submenu on the same item when the items
  change while it is open; a `Shortcut` with a plain key fires with the focus on a
  checkbox, a radio button or another input nobody types in; the title of a `Kanban` card
  has an id (`<board id>-title-<card key>`), so focus goes back to it after a dialog.
- A missing value is an en dash everywhere. Tests that look for `-` in a
  `DescriptionList`, a `Compare` or a chart's table, or `—` in a `Budget`, change to `–`.
- `Chart.states` is removed; `Chart.thresholds` takes `List { upTo, label, tone }` and is
  the one way to name value zones (gauge, meter, heat map).
- `Stepper.withHref` takes a `Link.Target`, like `Button.href`.
- `JsonViewer.setFind` is now `JsonViewer.setQuery`, with `JsonViewer.query` to read it back.
- `TimeGrid.category` counts 1-8 like `Chart.withSlot` and wraps the same way (0 is 8):
  add 1 to values written for the old 0-7 count.
- `Kanban.allowOverLimit` takes a `Bool`. A move into a full column is refused unless it
  is set; `Kanban.validateMove` gives the reason instead of a silent snap.
- `InlineEdit.choice` takes `Select.Option String` values.
- `DataGrid.serverChoice` takes `Select.Option` in `get` and `set`, `DataGrid.query`
  returns a `String` (`""` when nothing is searched), and `DataGrid.pinned` follows
  `Table.pinned`'s rule.
- `Spec.hint`, the text of `Spec.step` and the `item` of `Spec.rows` are functions of the
  locale, like `Spec.label`: write `(\_ -> "Company")` in an application with one language.
- After a successful `Form.finish` a field that still holds the saved value counts as not
  visited. `Form.set`, `setOption`, `setOptions`, `fillRows` and `markClean` clear a
  `Remote.conflict` failure, so the merged values can be saved without another step.
- `Stat.money` writes the currency code, `NOK 57,939.93`, as `Money.toString` does (before,
  the symbol). `Stat.change` and `Stat.moneyChange` show their current value when no number
  is set (before, a dash).
- `Chart.stacked` also stacks the areas of `line` and `lineRemote` with `area`.
  `Chart.maxLabels` is an upper limit: every x axis thins its labels by the width of the plot,
  at least 8 pixels apart and never cut. `Chart.valueLabels` on upright bars go away when the
  longest does not fit. Charts of whole numbers have whole ticks.
- `Layout.width` is a width in a `Layout.stack` too (before, it became a height there).
- `WorkQueue` and `Table.onKey`: a single-character key bound with `onKey` does nothing within
  1.2 seconds after a character that is not bound, so that `g d` can be a shortcut of the
  page. In a `WorkQueue`, `appShortcuts` names the real sequences and every other key works
  at once. A held key sends its message once.
- The rows of `VirtualList.view` and `viewGrouped` stand inside block elements with
  `role="presentation"`: a test or a stylesheet that expects rows as direct children of the
  list must look one level deeper.
- The root of `VirtualList.list` is a `div` with the role (`list` or `listbox`), and its `li`
  rows stand in `ul` blocks with `role="presentation"`: look one level deeper here too.
- The button of a `Table` that empties the selection is named "Clear selection" ("Fjern
  valg") instead of "Cancel" ("Avbryt").
- A field in a form row shows only its own label ("Debit"); the row ("Line 2, ") is visually
  hidden text in the same label, so the accessible name is still "Line 2, Debit".
- An overlay that closes leaves the focus where the same update sent it. An open dialog or
  popover has a hidden element `<id>-lookout` for this, which stays after the first close,
  and the page has one `klar-page-lookout`: a test that counts the children of an overlay host
  finds one more.
- A `DataGrid` stops the keydown that starts an edit, makes a range or is refused by a
  read-only cell, so a key listener of your own on the page no longer sees it.
- `Workflow.validate` accepts a blank label on the only way out of a step that is not a
  decision, and `Workflow.Engine.choose ""` follows it with the outcome "completed".
- `CardList` draws its count bar only with a selection or `onLoadMore`.
- A `Card` with an id can take focus (`tabindex="-1"`), so `Klar.focus` works on it.
- `Timeline.ungrouped` shows dates when the events span more than one day, and a one-day
  `TimeGrid` with resources has two header rows (its `aria-rowcount` is one higher).
- `Rule.describe` writes a condition the fields do not know, marked as not applied, instead
  of leaving it out.
- `PermissionMatrix.locked`: roles with the same reason share one line under the grid.
- Escape with the focus in a toast closes it.
- The form's own regions have the ids `<form id>--summary`, `--status` and `--asked`.
- `ConflictResolver` lists only the fields that differ; use `showUnchangedFields` for the
  old, complete list. Fields that are not text use `ConflictResolver.fieldWith` and
  `resolvedValue` (below).
- `StateMachine`: events are the application's own type (`Machine id event`), and each
  `Transition` has a `label` (the button text and accessible name); `transition`,
  `onTransition` and `notAllowed` take the event. Add `label` to every transition.
- `Form.fillRows` keeps the ids of the rows that are there; only extra rows get new ones.
- `Table.money` columns are 144 pixels wide instead of 136, so that seven digits fit
  (`−NOK 6,952,620.35`). A total in a group or subtotal row is never cut: the word (`Sum`)
  gives way first. Only with `Table.virtual` a value of more than two lines ends in "…".
- `Table.noMatchState` alone words a search that finds nothing; `emptyState` is only for a
  table with nothing filtered, in client and server mode. Row menu ids follow the row key.
- `AppShell.searchShortcut` takes `Shortcut.Keys` (was a list of strings).
- `ServerList` page parameters (`setParamNames`/`setParams`) are no longer filters and are
  not cleared by "Reset filters". `ServerList.fromQueryString` asks for nothing for the
  address its own last step wrote: remove any loop guard of your own.
- `Format.iso8601` is gone; use `Date.posixFromIso` and `Date.posixToIso`.
- `Shortcut.listen`: `update` decides with the model's state, and a key that ends a
  sequence is always kept from the browser.
- `WorkQueue.Attribute` has the type parameters `record id msg`.
- `Picking.fromFlat` and `Tree.fromFlat` follow one rule set: a row whose parent is missing or itself is at the top, a circle of parents is cut at its first row, and of two rows with the same id only the first is kept.
- A `Table` ignores messages that are not its own.
- `Klar.TimeGrid` and `Klar.DataGrid` are exposed in `elm.json`, so their names are now
  bound by semantic versioning.
- `ContextMenu.attrs` takes the menu's `State` (`ContextMenu.attrs ContextMsg model.context order`):
  an element with it cancels the click after a long press and is tinted while its menu is
  open. Put `aria-keyshortcuts="Shift+F10"` on the element that has the focus yourself.
- A `Switch` without `Switch.id` no longer gives its label an id made from the text (the
  label is its `aria-label`): give switches with the same label in table rows an id each.
- `UploadQueue` with no `uploads` draws only the file chooser (no "0 files" bar, no "No files
  in the queue"), and its summary names only the statuses there are. With one file chosen
  the button reads "Add file to queue".
- `TextArea.onCtrlEnter` stops the key going further, as `MarkdownEditor.onCtrlEnter` does.
- A gauge or meter with no value (`0 / 0`) draws a neutral ring and is an image named by
  its text ("No value" or `Chart.emptyText`) instead of a meter at 0.

- ServerList's `save` holds only the user's own views: locked (shared) views are left
  out, and `SavedViews.changes` never deletes one. Store the default view's name per user
  apart from `save`.
- A `CommandPalette` option is the inner `.klar-palette__item` (its row is `role="none"`),
  so a click on the option, also a script's `click()`, always closes the palette.
- A `SegmentedControl` segment's label has the id `<id>-option-<index>`.
- `Table.groupBy` hides the column it groups by while grouped (the group rows name the
  value); the user's column-chooser choice still wins, `alwaysVisible` columns stay, and the
  column is still searched and exported first in CSV. Tick it or `setColumnVisible … True`
  if you want it beside the group rows; `hiddenByDefault` on a group column is no longer needed.
- `Form.rejected` moves to the step of the first problem also from a review step with no
  fields (it used to stay there): drop a `goToProblem` written for that.
- `Layout.grid` with both `columns n` and `minColumn px` has at most `n` columns of at least
  `px` each, fewer as it narrows, and a `columnSpan` child stacks to the whole row when fewer
  columns fit (before, `columns` won and `minColumn` was ignored).
- The `SavedView` record has a `params` field (`Nothing` for a view that keeps no page
  parameters): add `params = Nothing` where you build one literally.
- Editing any field of a `Klar.Form` row clears the server problems (from `Form.rejected` or
  `Form.finish`) of every field in that row, so a sibling that depends on a changed kind no
  longer keeps a stale problem: drop a `Form.rejected []` written to clear it.
- A visible `Chart.showTable` table is always a focusable region; without a title or label
  it is named "Data table" ("Datatabell").
- `AiReview` starts every proposal as "Decide later" and `AiReview.decisions` returns the
  decided ones (Save says how many); before, every shown proposal had to be decided.
- `Popover.trigger [ Button.id "x" ]` keeps the given id (before, it became `<id>-trigger`),
  and focus returns to that button when the panel closes.

### Foundations and components

- New from the last round with the example applications and the AI trials: `Kanban.columnId`
  (read the stage of a record from its column after `applyMove`), `ApprovalFlow.withDueDate`
  (due on a day, overdue from the day after), `WorkQueue.emptyState` (an empty queue in your own words) and
  `AiReview.notAi` (proposals no model made). `ApprovalFlow.id` also gives the buttons the ids
  `<id>-approve`, `<id>-return` and `<id>-reject`, the openers of a dialog that asks for a
  reason. `WorkflowRun` says the outcomes "completed" and "failed" in the reader's language.
- Fixed in overlays: toasts never cover the title, the close button, the first field or the
  footer of a dialog, nor a `FormLayout.actions` row at the end of its body; a page in an
  `AppShell` no longer jumps 10 pixels when a dialog opens; a brand of your own Html is cut
  off before the buttons of the bar. A click on a row of `VirtualList.list` that falls across
  a redraw after a scroll is no longer lost.
- New from the ten example applications: `Splitter.stackedAsContent` (stacked panes as high
  as their content), `DataGrid.width` (the width of one column), `Format.monthYear` ("October
  2026"), `Shortcut.map`, `Toast.onDismiss` (the user closed the toast, not the clock) and
  `Compare.notCompared` (a field shown but never marked or counted). `WorkQueue.selectable`,
  `focusSelected`, `focusDetail` and `appShortcuts` are described with the queue below.
- Fixed in lists and pickers: a click on an option just after a scroll chose another option or none
  (`Select`, `MultiSelect` and every other `VirtualList`); `RecurrencePicker` lost a weekday
  pressed before the redraw; the `open` of `Select`, `MultiSelect`, `TreeSelect`, `Cascader`
  and the date pickers brings a field that is scrolled away into view; `VirtualList.scrollTo`
  past the end drew no rows once more rows came. `TimeGrid.reveal` works before the hours are
  drawn and clears the sticky header, so a `Process.sleep` around it can go.
- Fixed on narrow screens: a `WorkQueue`, `Compare`, `RuleBuilder`, a horizontal `Stepper`,
  `SegmentedControl`, `StateMachine` buttons, `FormLayout.actions` and `AppShell.actions`
  wrap, stack or shorten instead of being cut; toasts stay clear of form actions and dialogs,
  and a popup that fits on neither side of its anchor is moved into the window. A vertical
  `Tabs` strip no longer scrolls the page when it loads.
- Fixed in charts: the labels of horizontal bars stay inside the chart, and that of a negative
  bar stands right of the zero line. A `TimeGrid` whose working hours look like hours given
  as minutes says so in a warning. A `Klar.Form` field or state from another declaration is
  named in an alert where it stands.
- New in run 42: `TreeSelect.leavesOnly` (only nodes without children are choices;
  branches open, close and are walked through but never chosen, and a multiple value is
  always leaves), `Budget.rejected` (a refused save's problems in the State on their line
  and column, with a "needs attention" count) and `Budget.addLabel`,
  `SegmentedControl.withDescription` (a segment's reason, e.g. why it is disabled: tooltip
  and `aria-describedby`). `PageHeader.actions` wrap instead of being cut off on a narrow
  screen; line, bar and combo chart category labels thin out with the plot's width instead
  of being cut; after a page change that leaves focus on nothing, `AppShell` moves it to the
  content. Markdown headings take focus (`tabindex="-1"`) for a table of contents. The
  context menu key opens a `TimeGrid` event's menu on every OS. Printing: an AppShell page
  prints without its bar, sidebar, page-header actions, dialogs or palette, and a
  `maxHeight`/`fillHeight` table prints every row (no print trigger exists in pure Elm;
  recipe 15 shows the alternative). Docs: `UploadQueue` file info in `onAdd`, recipes for a
  Markdown table of contents and `Tree.fromFlat` parent totals. DataGrid's Remove column
  stays pinned at the end of a wide grid; a range ending in it keeps its fill handle on data.
- New in run 41: `DataGrid.onRemove` (a keyboard-reachable Remove column; Enter or a click
  sends the row id, use `focusAfterRemoval`), `Form.setCurrency` (a money field's currency at
  run time: one row per currency in a `Spec.rows` group), `MarkdownEditor.previewWith` (the
  preview shows sample values for template variables). `Shortcut.shift` with a symbol or
  digit matches the key by its place, so `shift (char '.')` works on any keyboard layout (also
  in WorkQueue, Table and History keys). `AiReview` sources whose url is a path are links. A
  form summary names two fields of one level that share a `Spec.serverKey`. An event just moved
  or resized into a full `TimeGrid` overlap group stays drawn and keeps the focus. The website start
  page no longer stalls re-preparing a rule for every sample row (`Rule.matches` docs say
  how to prepare a rule once).
- New in run 40: `SplitButton.htmlAttrs` (like `Button.htmlAttrs`, e.g. a Mod+S tooltip on
  the main part), `Radio.withContent` (radio cards: an option with its own preview in one
  native radio group), `RuleBuilder.noNegation` (no Not box; Import JSON refuses a negated
  rule), `StateMachine.noCurrent` (the whole machine with no current state). `Card` never
  renders `id=""`. A default view given to `ServerList.init` sets its kept parameters also
  without `fromQueryString`. Docs: the stepped save with `Form.advance`, `submit` and
  `finish`; a `Select` search that adds rows; `Klar.RemoteView` for loading/failed/loaded;
  the `<html lang>` recipe from `AppShell` and `Settings.withLocale`; the `Chart.onSelect`
  index; a value per chosen `MultiSelect` item. Test helper `scripts/lib/browser.mjs`: `click`
  takes `{ hold }` (ms between press and release), `navigate` to a fragment
  waits for its hashchange.
- New in run 39: `Remote.isNotAsked` (and docs: never compare a `Remote` with `==`),
  `NumberInput.text` (the text that is not a number yet, so an invalid entry is told from an
  empty field), `CardList.href` (card titles as real links that can open in a new tab),
  `Tabs.links` (tabs that are pages: a nav of links with `aria-current`, no State),
  `SavedViews.withParams`, `SavedViews.currentParams` and `ServerList.setViewParamNames`
  (saved views carry the page parameters you name, such as a quick filter), `Menu.newTab`
  (a `Menu.link` to a page of the app opens in a new tab, like `Link.newTab`). Docs: one fixed
  unit is `NumberInput.suffixText`, not QuantityInput; `MultiSelect.creatable` for a
  directory plus free values; free text with suggestions in a Klar.Form (Autocomplete beside
  `Form.edit`); `FormLayout.errorSummary` never rewords a message; a ServerList summary with
  a shape of its own; saved views beside a `WorkQueue`; filter your own records before
  `TimeGrid` events. A visible chart table with no name is no longer a Tab stop. klar-lint's
  `opener-without-id` accepts a literal `""` opener.

- New in run 38: `Kanban.withTotalCount` (a column the server cut short shows the true
  count, ends with how many cards were not loaded, and counts them against the WIP limit),
  `Link.newTab` (a page of the app in a new tab, like `Button.newTab`; neither touches
  `mailto:`, `tel:` or file links), `RuleBuilder.emptyText` (the text of an empty rule, in
  place of "No conditions yet. Every row is included." and of "All rows" in the summary). A narrow RuleBuilder (a
  condition under 340px) puts its move/copy/remove buttons under the editor, so a text value
  is no longer squeezed to nothing. A CSV export of a table grouped by a hidden column puts
  that column first. Docs: hiding the `groupBy` column with `Table.hiddenByDefault`; row DOM
  ids (from 1) against server paths (from 0) and an undrawn stored row id in `Spec.rows`;
  `ConflictResolver` with a Klar.Form with rows; opener-less Drawer and Modal; every
  Pagination on a page needs its own id; `Tree.checkedIds` lists leaves; single-key
  shortcuts off; `Form.query` before and after `update`; CommentThread Show more after a
  resize. Test helper: `page.key("a", 2)` selects an input's text, and `browser()` passes
  over a browser that will not start headless for the next one installed.
- New in run 37: `Chart.showTable` (the chart's own data table drawn visibly below it, the
  same single table), `ListItem.highlight` (marks the search text in a row's title as
  `Search.highlight` does), `WorkQueue.assignee` (an initials avatar of the assignee),
  `Form.chosenOption` and `Select.chosenOption` (the option of the chosen value, readable
  after a server search replaced the hits). A failed upload's server messages show one per
  line through `Remote.withDetail`; an empty `AppShell.banner` takes no room; the rule
  match count is one line. Docs: `Table.unpaged` for short lists and a fixed-table recipe,
  TimeGrid driven from the app's own controls, Kanban titles read at view time,
  `Shortcut.subscription` vs `AppShell.shortcuts`, the address names ServerList reads.
  Test helper: `page.setViewport` / `page.resetViewport` in `scripts/lib/browser.mjs`.
  A table row's Shift+F10 menu opens without scrolling a wide table sideways.

- New in run 36: `ListItem.contextMenu` (a list row opens a `ContextMenu` while the list
  stays `ul > li`), `Splitter.stackBelow` (below a width of the splitter itself the panes
  stack and the separators go away, with a CSS container query), `Stat.href` (a KPI tile
  that is a real link for a drill-down). CommentThread's "Show more" names the author;
  the Form error summary settles the same way after `outside`, `set` and `answered`.

- Theme (ten themes, density, light and dark mode), Settings (language, zone, today;
  `encodePreferences`/`preferencesDecoder` keep the person's language, mode and density),
  Locale (English and Norwegian Bokmål), Layout, Card, Text and about 500 icons
  in the `Klar.Icon.*` modules.
- Actions, feedback, inputs, choosing (Select, MultiSelect, Autocomplete, TreeSelect,
  Cascader, Transfer, VirtualList), overlays (Modal, Drawer, Popover, Tooltip,
  CommandPalette), navigation (AppShell, SideNav, Menubar, Tabs, Stepper), structure,
  Sortable, Splitter and Kanban (with columns that load and fail on their own;
  `Kanban.validateMove` refuses a place by the application's rule with a reason, also inside
  a stage, `Kanban.replaceCard` puts the server's copy of a card in place, and a card whose
  save is on its way is `aria-busy`). A ConfirmDialog ignores its own cancel while busy.
  `Kanban.allowOverLimit model.isLead` (a Bool) lets a lead move a card into a full column: announced, shown over
  its limit ("2 / 1", "WIP limit exceeded"); the server still checks the role.
  `Transfer.serverSearch` and `Transfer.query` search the remote source as the user types
  (after a 300 ms pause, like Autocomplete), announcing the count; `Transfer.setOptions`
  labels saved values the current hits do not hold.
  `Stepper.withHref` (takes a `Link.Target`, like `Button.href`) and `withCount` draw a chain of documents (Order, Delivery (2), Invoice):
  real links, a count in the locale outside the cut label, and link steps never marked
  completed. `InlineEdit.number`, `date` and `choice` (with `required`, `min`, `max`) edit a
  number, a date or a choice in place; confirming an untouched value saves nothing.
- Dates and time: Date, DatePicker, DateRangePicker, TimePicker, DateTimePicker,
  Calendar, Recurrence and RecurrencePicker. `Date.posixFromIso`/`posixToIso` read and
  write server timestamps (`Format.iso8601` is gone).
- `Klar.TimeGrid`: a day, work week or week of hours with events placed by their time and
  optional resource columns with working hours of their own (shaded to the minute), and a month of events with multi-day bars and "+n more"; create, move and resize by keyboard or pointer, overlap
  layout, remote states and a typed `Change` the application applies. A held event goes
  on into the next or previous period (arrow keys, or a mouse held at the edge); in a
  right-to-left page the arrow keys follow the screen. `TimeGrid.declined` marks an
  invitation the person declined, and `TimeGrid.background` draws a shaded range (out of
  office, holidays) behind the events that the focused slot names. `TimeGrid.menu` gives
  each event an actions menu of `Klar.Menu` items (Shift+F10, the context-menu key or a
  right click; the focus goes back to the event). `TimeGrid.color` fills an event with a
  `Klar.Color` and black or white text by WCAG contrast; `tone`, `category` and `color`
  replace each other. In a month, an all-day event can be moved by a day or a week and its
  last day changed with the keyboard, giving the same `Change` as in the hours; Space on
  such an event picks it up (Enter still opens it), and `readOnly` applies in a month.
- Exact money: Money, MoneyInput and Budget.
- `Link.serverFile` links to a file the server makes (`<a href download>`).
  `ConflictResolver` shows only the fields that differ (`showUnchangedFields` lists all)
  and says when nothing differs.
- Text and change: Markdown, MarkdownEditor, Diff, Compare, AuditLog,
  ConflictResolver, CodeBlock and CommentThread. MarkdownEditor's toolbar is
  chosen with `toolbar` (built-in tools, `separator`, the application's own
  `wrapTool` and `insertTool`); Ctrl B/I/K follow the tools shown. `MarkdownEditor.insert`
  puts text chosen at run time (a macro, a link, a mention) at the caret, undoable.
  CommentThread has internal notes (`internal`), system lines (`event`), a menu per comment
  (`menu`), editing in place with Save, Cancel and an announced error (`editing`) and
  `commentId` for focus and links. `AuditLog.withActingAs` names a person acting as another.
- `Klar.PinInput`: one-time codes and PINs in a row of boxes, with paste of a whole
  code, `one-time-code` autofill, masked PINs and letters.
- `Klar.Indicator`: a count or dot on the corner of an icon button, avatar or nav
  item, with text for screen readers.
- `Klar.ShowMore`: long content cut to a number of lines or a height, with a
  "Show more" button only when it overflows.
- Charts: line, bar, combo, scatter, heat map, donut and sparkline; a time axis,
  keyboard walking of points, series told apart by marker shape, and lines of many
  thousand points drawn from buckets that keep every peak; the hidden data table reaches
  1 000 rows; a scatter chart says whether y rises or falls with x. A `combo` over
  uneven `dates` or any `times` sits on the time axis like a bar chart (bars as wide as
  the smallest step, lines bridged over a hole; daily revenue with a 7-day average).
  `Chart.referenceLine`
  draws one dashed, labelled target or threshold line that the axis reaches, the legend
  lists and the trend note says (a sloped ideal line is a `dashed` series). `Chart.times`
  and `Chart.byTime` give a time axis for moments from minutes to days (ticks on the clock
  in the settings' zone, gaps to scale); month and ISO-week buckets are categories.
  `Chart.annotations` (with `annotationAt` a moment and `annotationOn` a category) marks
  deploys and other events on line, bar and combo charts, said in the trend note and the
  tooltip; `Chart.joined` and `labelled` draw a point series as a route with labels; and
  `Chart.thresholds` (zones of `{ upTo, label, tone }`) colours a gauge, meter or heat map
  by named zones; the zone name is said after the value, and a heat map lists it in the
  legend and counts its cells.
- Review, rules, AI and workflow: PermissionMatrix, ApprovalFlow, Rule, RuleBuilder,
  FilterBar, SavedViews, AiReview, AiChat, Workflow (with Engine and Codec),
  WorkflowNode, WorkflowBuilder, WorkflowRun, StateMachine and UploadQueue.
  `UploadQueue.withPreview` shows an image thumbnail on a row. `JsonViewer.findBox`,
  `setQuery` and `query` (named as in Tree) find keys and values in a long payload ("2 of 3", Enter and Shift+Enter, the
  path to the current match opened, accents ignored).
  `StateMachine.notAllowed` draws a transition as a focusable, aria-disabled button with
  a visible reason. `WorkQueue.meta` ends each row with short facts (text with an optional
  tone) and `WorkQueue.onKey` binds the application's keys on the selected row; rows are
  named by their title alone. `WorkQueue.totalCount` adds the server's count, and Load more
  becomes an "All loaded" button that keeps the focus. `WorkQueue.loadingMore` keeps Load
  more busy while a page is on its way. `WorkQueue.selectable` puts a checkbox on every row
  (`checkedIds`, `setCheckedIds`, `x`) and `focusSelected` and `focusDetail` move the focus
  after a decision. A queue at most 640 pixels wide shows the list or the detail, with "Back
  to the list". The last key of a `Shortcut.sequence` (`g d`) is no longer taken by an
  `onKey` binding for that letter (`WorkQueue.appShortcuts` names the application's shortcuts,
  so that only real sequences are waited for), and a held key sends its `onKey` message once.
  `Shortcut.map` lifts a page's shortcuts into the application's messages. ApprovalFlow has `returned` decisions (Returned for
  changes, `onReturn`, `isReturned`) and deputies (`decidedBy`: "Bo Berg for Ada Lund", who
  may decide for a pending seat). `PermissionMatrix.refused` shows a change the application
  refused with its reason (marked cell, a note under the grid, announced).
  `AppShell.searchShortcut` takes `Shortcut.Keys` (was a list of strings), so its caps, title
  and `aria-keyshortcuts` agree, also on a Mac.
  `Shortcut.listen` completes a sequence whose keys arrive before the page is redrawn
  (`update` decides with the model's state; a wrong key in between still ends it). A letter,
  digit or symbol that ends a sequence is always kept from the browser; Ctrl+S, space or
  Enter only while the drawn view has the sequence under way. `AppShell.shortcuts` says that
  `Shortcut.subscription` is still needed for keys pressed with focus on the page itself.
- `Remote.withBody` keeps the JSON body of an answer in its `Problem`, and `Remote.extension`
  reads one of its RFC 9457 members (a 409's `current`, a 422's `failures`). `Remote.map3`
  joins three remotes with the rules of `map2`.
- `ApprovalFlow.overriddenBy` settles a step with an override (HR, an administrator) whatever
  its rule, drawn as its own line with an Override mark and announced ("..., by override").
- `SavedViews.shareable`: people share and unshare their own views from the list.
- `UploadQueue.addImmediately`: a fully accepted pick, drop or paste goes straight to `onAdd`
  (one tap on a phone).
- `NotificationCenter.unreadCount`: the server's unread count in the status of a paged inbox.
- `MarkdownEditor.onCtrlEnter`: Ctrl+Enter (Cmd+Enter on a Mac) sends a message, the same
  attribute as `TextArea.onCtrlEnter`; a plain Enter is still a new line.
- `Menu.open` (and `SplitButton.open`, a table row's Shift+F10 menu) first brings a button
  scrolled out of view, in the page or in a scrolling box, into view, so the menu is never
  drawn beside an off-screen button.
- `CommentThread` cuts a long comment after six lines with Show more / Show less
  (`Klar.ShowMore`); the composer's id `<id>-draft` is documented for `Klar.focus`.

### Tables and data grid

- `Table.maybeInt` is a column of whole numbers that may be missing: a dash that sorts last both
  ways, is an empty field in the CSV export and is left out of ranges and footers.
- `DataGrid.moneyIn` is an amount in the currency of its row, and `DataGrid.computedMoney` an
  amount worked out from the row as it is being edited. Both have one footer total for each
  currency. A changed currency reads a typed text again and never converts an amount.
- Keys typed into a `DataGrid` faster than it is drawn do what they do with a pause between them:
  19, Enter, 46 (or 19, Tab, 46) fills two cells, also right after a paste or a cut.
- `Table.noMatchState` words the state shown when a search or filter hides every row
  ("Clear search and filters" stays). A table ignores messages with another table's id,
  so a message routed to it by a page switch cannot break its update.
  `AppShell.pageKey` keys the page content by its kind, so a page switch replaces the
  page instead of patching it, and a blur from the old page never reaches the new
  page's update (recipe 22 shows the same with `Html.Keyed`).
- Table: sorting, filters, pinned, resizable and reorderable columns (mouse and
  Alt+Shift+Arrow), grouping with footers, selection, CSV export, prepared rows,
  `Table.virtual`, `Table.serverScroll` (millions of server rows) and saved views.
- ServerList (server paging, filters and saved views, reply tickets), Pagination and
  a virtual Tree. `Rule.valuesOf` gives a choice field's values for servers that take one
  parameter per field. `Table.progress` (a percentage bar) and `Table.trend` (a sparkline per row). `Table.dateTime` shows an instant in the settings' zone and
  language, sorts by time and exports ISO 8601. `Table.link` is a column of real links to a
  `Link.Target` that sorts, searches and exports by its text and never fires `onRowClick`. `Rule.setConditionOn` lets a control outside
  the filter bar (a status Select) set its own field's condition and keep the rest.
  `ServerList.setParamNames`/`setParams` keep a page's own scope (a tab, a period) in the
  address and the request. `Table.sortableColumns` names the only sortable columns.
  `Tree.fromFlat` (as `Picking.fromFlat`) builds nodes from rows with parent ids.
  `Tree.withAmount` ends a row with a right-aligned amount (a balance) that is part of the
  node's name.
  `Table.onKey` binds the application's keys on the focused row (the matcher WorkQueue
  uses), `Table.groupOrder` orders groups by a rank and `Table.groupSubtotals` adds a
  "Subtotal: <group>" row of the footer aggregates to each open group. A sort on a
  column that does not sort is never applied. `ServerList.rowsAdded` is a live tail: new
  rows show in place at the top and otherwise wait behind "Show N new rows" while requests
  skip them; `ServerList.setTotals`/`totals` carry the server's totals over all matching
  rows. Page parameters are no longer counted as filters or cleared by "Reset filters".
  `ServerList.fromQueryString` asks for nothing for the address its own last step wrote,
  also before the first answer, and keeps a view that waits for the saved views
  (`toQueryString` writes its name): give it every address, with no guard of your own.
- `Klar.DataGrid`: editable cells, range selection by keyboard or mouse drag, Tab and
  Enter inside a range, copy, cut, paste and clear, fill down and right (also by dragging
  the fill handle, which continues series such as 1, 2, 3 and fills down on double click),
  Mod+A, Shift+Space and Mod+Space with the focus kept, edge scrolling while dragging, a visible cue on read-only cells, per-row save
  states, undo and redo, tap to edit on touch, and virtual scrolling. `DataGrid.rejected`
  shows the problems the server found in cells (`lines.2.debit`) like a rule's problem.
  `DataGrid.setCells` writes the application's values as one undo step, `readOnlyWhen`
  locks cells per row, `footerSum`/`footerAverage`/`footerCount` add a footer of totals in
  the arrow path, and a choice cell takes a unique label prefix. `DataGrid.pinned` keeps
  the leading pinned columns in view while the grid scrolls sideways, by `Table.pinned`'s
  rule (12rem each; sticky from 480px wide).
  `DataGrid.serverChoice` (its `get`/`set` carry a `Select.Option`) and `DataGrid.query` (a `String`, `""` when nothing is searched) make a choice column searched on the server
  as the user types (request out, answer in through `options`; each written text keeps the
  option it named; Alt+Down tries a failed search again). `DataGrid.computed` is a
  read-only column that follows the row's unsaved cells.
- `DataGrid.focusCell` focuses a given cell, also before the grid was ever focused and in
  a `virtual` grid (a row not drawn yet is scrolled to); an open edit on another cell ends
  as Tab ends it.

### Forms

- `Form.setOptions` loads the labels of a choices field's saved values, so a
  `multiSelect` or `transfer` that searches the server shows them by name. The error
  summary, status region and announcement line have the ids `<form id>--summary`,
  `--status` and `--asked`, so they never collide with fields named Summary, Status or
  Asked. `InlineEdit.choice` takes `Select.Option` values; InlineEdit keeps every
  kind's value as text on purpose.
- Form with Form.Spec, Layout, Submission and Check; Field and Validate. One
  submission lifecycle (`Form.submit` and `finish`), stable row keys and server
  problems mapped by `Spec.serverKey`, and server checks of a value while it is typed. `Spec.label` gives a field's label in
  each language (the kind's text stays the key); `Form.rejected` and `finish` place row paths
  such as `lines.2.debit`; a problem `rejected` cannot place on a field is listed in the
  summary without blocking the form. MaskedInput, QuantityInput, TagInput and FileDrop.
  `Form.autocomplete`, `treeSelect`, `multiTreeSelect` and `transfer` draw choice fields
  with Autocomplete, TreeSelect and Transfer, their state kept in the form; any choice
  control can draw any choice field.
  `Spec.recurrence` and `Form.recurrencePicker` add a repeat field drawn with
  RecurrencePicker: its value is a `Recurrence.Rule` (`Nothing` does not repeat), a
  half-filled rule is a problem in the picker's words, the start date comes from the view
  and is taken only on a change to the rule, and an end before the start is left to the
  application's `Spec.checkFields`. `Form.query` also gives the search text of a `transfer`
  drawn with `Transfer.serverSearch`.
- `TimeGrid.onOpenDay` makes the day headers and month day numbers open a day (named by
  their visible text, then "Open Monday 14 December"; Shift+Enter on the focused slot or day).
  The accessible names and ids of TimeGrid events are documented as stable, and
  `Settings.withZone` says that a `Time.customZone` era applies from the minute after its start.
- `Form.Spec.initial` gives a field the value it starts with, in `Form.init` and in every
  new row of a group (`Form.addRow`, `Spec.atLeast`, `Form.fillRows`); it is part of the
  clean baseline, so a new form is not dirty. Recipe 13 shows a server-searched select in
  the rows of a group, with hits kept by search text.
- `Spec.serverRowsFromOne` reads a server's row paths counted from 1 (`contacts.1.phone`
  is the first row). A `Spec.masked` value loaded from the server that fails its mask is
  kept as the server wrote it: it blocks the save until corrected, and `Form.revert` puts
  it back. Recipe 23 shows an account number or an IBAN as two masked fields; recipe 13's
  rows search a failed text again only on its Try again.
- `Select.optionValue` and `Select.optionLabel` read an option back (also the options of
  MultiSelect, Autocomplete and Transfer). RuleBuilder's field, operator and value
  controls are named with the condition's place in its group ("Field, condition 2";
  Bokmål "Felt, regel 2"); `Klar.FilterBar` and `Klar.RuleBuilder` document their DOM ids
  and accessible names for browser tests, and how a test should scope its lookup.
- Remote and RemoteView: data kept across loading, failure and refresh, with every
  state shown in the gallery.
- `Menu.link` is a menu entry that is a real link (`<a role="menuitem" href>`), with the
  icon, hint, shortcut, danger and disabled options of `Menu.item`. Enter or a click follows
  it and closes the menu, Ctrl/Cmd or the middle button opens a new tab, and a link to
  another site opens in a new tab as with `Klar.Link`. It works wherever menu items do
  (`Table.rowActions`, `ContextMenu`, `Menubar`, `SplitButton`, `CommentThread.menu`).
  Tab counts are named "Waiting list, 3". `readOnly` with the reason in `hint` shows why a
  field is locked.
- A chart's hidden data table lists every row, up to 1,000, in one table.
  `SegmentedControl.settings` is taken like every other component's. `Date.posixFromIso`
  is documented as the RFC 3339 reader (Go's `time.RFC3339` and `RFC3339Nano`).

- `Klar.CopyField`: a read-only text (an accept link, a reference) with a Copy button that
  copies through the application's port (`CopyField.update copyToClipboard`), says "Copied"
  and announces it; a press in the text from outside selects all of it, and the browser's
  own copy is announced too. English and Norwegian.
- `Table.maxSelection n` caps the selection: a tick past the limit (checkbox, Space, Shift
  range, Ctrl+A, header) is refused whole, the other boxes are read only at the limit, the
  bulk bar says why and a refusal is announced. `Table.rowActionsId` is the id of a row's
  more-button, the opener for a dialog started from a `rowActions` item.
- `ServerList.setDefaultSort` sets the sort a list starts with and that an address without
  `sort` means (also Reset and `view=Name`); it is shown and sent but not written into the
  address. `Rule.conditionsOn` gives every condition on a field that a matching row
  satisfies, with any operator. The ServerList docs show extra answer facts (capped,
  scanned) kept with `setTotals`, and a scrolling backend reading `offset`/`limit`.
- `ConflictResolver.fieldWith` and `ConflictResolver.resolvedValue`: conflict fields of
  any type (a `Select` choice, a time, `Money`, `Bool`, `Date`) compared with `==` and shown
  through your own function; the winning version is read back typed, never parsed from text.
- `Form.update` shows how to react to one field (compare `get`, or `query` for a
  server-searched select, before and after); `Klar.Form.Spec` says how a label is
  translated. `PermissionMatrix.refused` is shown marking the cells of a refused save.
  Recipe 24 splits a page module that has grown past 800 lines.
- `StateMachine.eventId` is the id of an event's button (buttons have ids `<id>-event-<n>`
  when the machine has `StateMachine.id`; reason ids use the same number), so a
  `ConfirmDialog` opened from an event returns focus to it; with an id the machine can take
  focus after a confirmed event. A transition button is named "Finish to Done" for screen
  readers (the arrow stays visible). The ServerList docs say when a scrolling list asks
  for blocks (after scrolling rests, for the rows drawn there).
- DataGrid: Ctrl/Cmd+Enter (with or without Shift) on a cell is left to the page, so a
  `Klar.Shortcut` save fires from inside the grid. `changes`, `problems` and `canSave`
  include the cell being edited, and `accept` after such a save takes the saved text as the
  cell's own. `money`'s currency can follow the model, keeping typed text and undo. The docs
  say how a browser test pastes and what to do with a paste longer than the grid.
- `Select`, `MultiSelect`, `TreeSelect` and `Cascader` lists are no longer modal: with a list
  open, one click on a button outside it (Save in a Drawer footer) closes the list and
  presses the button; the list closes when focus leaves the field (not when the window loses
  focus). A press on a dialog backdrop, or outside a Popover or FilterBar, with such a list
  open closes only the list (the FilterBar keeps its draft). On touch screens a tap outside
  closes the list and is not passed on. Menus, popovers and date pickers keep their modal layer.
- A field's problem that appears while a press is held (leaving an empty required field by
  pressing Next or Save below it) takes its room only when the press ends, so the button
  does not move away and the click is not lost.
- `Spec.password` and `Form.passwordInput`: a password kept exactly as typed (never
  trimmed), `new-password` by default, hidden again when the values go out, its value
  never in the form's text.
- `Form.summary` lists a step's problems only after a try (submit, advance, reveal,
  rejected) and until they are fixed; leaving a field shows its problem at the field only.
  A successful `finish` clears `attempted`.

### Accessibility

- Keyboard models and roving focus (Tabs, tables, trees, charts, menus), focus return
  from overlays, live regions, contrast checks of every theme color pair, and axe and
  dark-mode browser checks of every gallery page.
- Text fields no longer point `aria-describedby` at a blank hint or error.
- SideNav's collapsed rail shows each link's label as a tooltip on hover and keyboard
  focus; a group's flyout opens only when the group is expanded (Enter, Space, Arrow
  Right) and Escape closes it and returns focus to the group button. A closed rail group
  shows its name as a tooltip on keyboard focus, and a group opened with the mouse closes
  when the pointer leaves and focus is elsewhere, so `aria-expanded` stays true to the screen.
- `AppShell` always keys the page element, so a switch between a page with a `pageKey` and
  one without replaces the page instead of patching it.
- The command palette highlights the first item that can run, also when a `remote`
  section's answer arrives after it opened, so Enter runs it (checked in Chrome).
- The invisible submit button of `FormLayout.onSubmit` is named ("Submit" / "Send inn").
- A Stepper link step that opens a new tab says so to screen readers.
- Not verified: Firefox, Safari, screen readers, touch and Windows high contrast.

### Go servers (klar-go)

- `Migration.After` ends a migration in Go, in the same transaction as its SQL. A `Migration`
  written without field names no longer compiles: name them (`Version`, `Name`, `SQL`).
- `Config.ErrorBody` is `func(r *http.Request, p *Problem) any` (was `func(p *Problem) any`), so
  an application with two APIs can tell which one was called: add the request parameter.
- `List.Joins` names the joins only the shown columns need: the list counts, sorts and skips
  rows without them, which keeps the last page of a large table fast. A default sort that is
  no key of `Sorts`, and with `Joins` a sort that names a joined column or an alias, is now a
  500 that says so (before, the first was ignored).
- `Config.Wrap` puts the application's own handler in front (`/v1` with API keys, a request
  log) and `Config.Language` lets the user's chosen language win over the Accept-Language
  header. Every API answer has a Content-Language.
- `Problem.Extra` adds members to an error body (read with `Remote.extension`),
  `Ctx.NoAudit` leaves out the row `request.write`, `Ctx.NoReplay` keeps an answer with a
  secret out of the database (a repeat is a 409 `alreadyDone`), `Ctx.WithQuery` reads a stored
  filter as the list reads the request's, and `File.Inline` shows a picture, a PDF or a text.
- A change or `Query` without a body needs no `Content-Type` (was a 415). `Ctx.SignIn` writes
  the audit row `auth.login` itself: drop your own, or keep one whose action starts with
  `auth.`, which takes its place.
- The built client is sent gzipped with an `ETag`, so an unchanged file is a 304.
- The new package `klar-go/klartest` lists the routes no test calls (`Hits`) and the tables a
  list reads from end to end (`Scans`).
- `Ctx.AuditIn` writes an audit row in the log of a tenant the route learns of on the way, for a
  platform route that creates or closes one.
- A path with a dot that is no file (`/users/ada@example.com`) is `index.html` when a browser
  opens it as a page (its Accept names `text/html`); a script, an image or a fetch still gets
  the 404.
- `Open` takes over an application's own `schema_migrations` with the versions 1 to n and
  rebuilds it in the package's shape. Any other shape (a gap, an unknown column, a version that
  is no whole number) is an error that says what was found; before, a gap could make it skip a
  migration.
- The package documentation has recipes for lists that scroll, acting for someone else, the
  security policy of the page and `ANALYZE`; `website/HTTP.md` has the Elm side of klar-go as
  one module.

### Performance

- Prepared Table rows, virtual Table, Tree, VirtualList and PermissionMatrix, one-pass
  permission counts, cheap Tree key presses, and `npm run perf:large` (100 000+ rows).
- The hidden data table of line and bar charts is drawn through `Html.Lazy` on the
  series, categories, dates, value format, unit and locale, so a re-render with the
  same data in the model no longer rebuilds and diffs up to a thousand rows.
- PermissionMatrix walks its cells once per render and, past 48 roles, draws only the
  role columns in view: first render at 500 x 100 about 4.5-5.3 s -> 1.4-2 s. The
  window moves in chunks of 16 columns, so sideways scrolling redraws a quarter as often.
- The stylesheet text in every application's bundle is 138 KB smaller: its comments and blank
  lines no longer ship (the rules are unchanged).

### Dependencies and tooling

- The stylesheet is written in `css/<Group>.css` and generated into compact Elm strings
  (`npm run gen:css`): about 112 KB less in every application's optimized `main.js`.
- Only the official `elm/*` packages: `core`, `html`, `browser`, `json`, `time`, `url`
  (application navigation and leave guards) and `file` (file controls hand values to
  applications; table CSV export uses `File.Download.string`). No ports, JavaScript or
  transport dependency; applications own persistence, networking and integrations.
- Elm 0.19.0 to 0.19.3, checked against 0.19.1 and the oldest allowed dependencies.
- klar-lint has the error `params-undeclared` and the warnings `layout-step-not-pixels` and
  `form-label-not-declared`; `h1-inside-remote` follows one function further.
- In `scripts/lib/browser.mjs`, `page.click` fails when something covers its target (`{ force }`
  presses anyway) and prefers the topmost dialog, `page.rows(selector, { atLeast })` reads the
  rows of a settled table, `page.wait` returns the value that held, and `checkPage` skips
  `aria-hidden` content and reports cut segment labels and amounts.
- A generated AI reference (`ai/`), a library website with a component gallery, and the
  Kitchen Sink, RealWorld, Harbor and Calendar applications.

After publication, record changes and migration guidance by released version.
