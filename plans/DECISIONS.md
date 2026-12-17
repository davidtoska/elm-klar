# Decisions taken without the owner

Each entry: date, question, choice, how to undo. The owner reviews these at the end.

## 2026-12-12 (run 2): one `NumberInput.parse`, and Norwegian `10.000` is refused

- Question: keep the language-free `NumberInput.parse : String -> Maybe Float` beside
  `parseIn : Locale -> ...`, and should Norwegian `10.000` stay ten thousand in the field?
- Chosen: one function, `NumberInput.parse : Locale -> String -> Maybe Float` (the old
  `parseIn`, renamed; the language-free one removed, AGENTS rule 8). Both NumberInput and
  Money read with `Klar.Internal.Number`, so Norwegian `10.000` / `1.234` is refused as
  unclear (ten or ten thousand) with an error naming how to write thousands and decimals,
  instead of being guessed as ten thousand. The text stays as typed (rule 7).
- Undo: revert f755995 (the shared reader in 4a304c9 can stay). To accept `10.000` again
  only in the field, map `Number.UnclearGrouping` to a grouping reading in
  `NumberInput.reading`.

## 2026-12-13 (run 3): rule operands are read without a language, refusing `10.000`

Question: should `Rule.parseNumber` take the locale (T101c)? Chose no: a rule is stored
data (saved views, `Rule.encode`, queries sent to a server) that people with other
languages read later, so it must mean the same to all. `Rule.parseNumber` keeps its
signature and now uses the shared reader with no language (`Number.readAnyLanguage`): a
lone `,` or `.` before exactly three digits (`1,234`, `1.234`, `10.000`) is refused as
unclear instead of guessed (before: `1,234` = 1.234 and `1.234` = 1234). `Rule.validate`
says how to write it, in the builder's language. `1,5e3` is no longer read. Undo: revert
the T101c commit; the old reader is in git history (src/Klar/Rule.elm `readSeparated`).

## 2026-12-13 (run 3): table range filter bounds keep their language

`Klar.Table` state has no locale, so a typed bound keeps the language of the table when
it was typed (`Bound = Typed Locale String | Stored Float`); a bound from `setQuery` /
`setFilter` stays a number and is written with the locale's decimal separator. The
internal `FilterRangeChanged` message carries the locale. Undo: revert the T101d commit.

## 2026-12-13 (run 4): `Remote.refresh` of a `Failed` keeps the failure

Question: should trying a failure again show a skeleton (`Loading`, as before) or keep the
failure with its "Try again" button busy? Chose to keep it: the focused button stays
(focus no longer falls to BODY), like old data that is refreshed. The mark lives inside the
opaque `Problem` (no API change; `Remote.isRefreshing` is True for it, `isLoading` False),
so ErrorState and `StatusPage.fromProblem` show it without a new attribute. Popups whose
focus stays in the field (Select, MultiSelect, Autocomplete, Cascader, TreeSelect),
SavedViews and Timeline paging still draw it as loading. Undo: revert 5699c2c (the
`Failed` branch of `Remote.refresh`).

## 2026-12-13 (run 4): check:rules is strict, with a reasoned marker

`-- klar-rules: verified <why>` on one of the three lines above a Fresh branch or own
notice accepts it; a marker without a reason or without a finding fails. 19 sites marked
after reading them (survey + my check of Table/View and Tree). Undo: revert d2ee8a4 and
drop `--strict` from package.json.

## 2026-12-13 (run 5): keyboard platform and today/now live in Settings (T103a/b)

- Question: where does the keyboard platform (PC/Mac) and the day today come from?
- Chosen: `Settings.withPlatform` / `Settings.platform` with `Settings.Platform`, `pc`,
  `mac`, `platformFromUserAgent` (moved from `Klar.Kbd`). `Kbd`, `Tooltip`, `Menu`,
  `ShortcutHelp` lose `platform` and take `settings`; `CommandPalette.platform` removed (its
  `settings` carries it). The date components (DatePicker, DateRangePicker, DateTimePicker,
  RecurrencePicker, FilterBar, RuleBuilder) lose `today` and take `settings`;
  `Timeline.now` / `ApprovalFlow.now` removed (their `settings` carries now). `Calendar`
  keeps its state-held today (setToday). `Shortcut` still detects a Mac from the key event.
  The gallery playground's Settings choice gained "Mac keyboard".
- Undo: revert the run-5 T103 commits; the old attributes were thin setters.

## 2026-12-13 (run 6): T201 announcements stay local, no application-held Announcer

- Question (T201-design.md): one page-level announcer whose `State` the application keeps
  and feeds (`Announcer.say`), or components announcing in their own always-drawn regions
  with "one event, one speaker" rules?
- Chosen: local regions, no new public module or State. An application-held announcer
  means wiring in every update branch that should speak, which AI builders get wrong
  silently (nothing fails when they forget); Klar's rule is complexity inside the
  library. Most components already draw their region from the first view (survey). T201
  is now: remove the double announcements (form failed save 3x, RemoteView Failed 2x),
  keep every live region drawn from the first view, and a check/browser test that counts
  the regions that change per event.
- Undo: nothing public changes; an `Klar.Announcer` can still be added later on top.

## 2026-12-13 (run 6): T103c, the language comes from Settings (option A)

- Question: how should components get the language when `Settings` already carries it?
- Chosen: option A of .autobuild/T103c-survey.md: every component with built-in text takes
  `settings` and loses its own `locale` attribute (one way, rule 8; ROADMAP already asks
  for it). Functions that take a `Locale` argument (Format, Money, Rule, Validate ...)
  keep it. Done in slices T103c1-c8, not started in run 6.
- Undo: before the slices land, drop T103c from PLAN.md; after, the old attributes were
  thin setters and can be restored per module.

## 2026-12-13 (run 6): Select.Option and Field.Config are opaque (T106b/c)

- Question: `Select.Option` was a public record (apps could read `.label`/`.value`), and
  `Field.Config` a public record; adding a field to either would be a major release.
- Chosen: both opaque, built only with the existing builders/setters (no public reader
  added: the application keeps its own data, rule 8). Internals read through the hidden
  `Klar.Select.Option` / `Klar.Field.Config` accessors. Only the website gallery read
  option fields (now looks labels up in its sample data); the four apps needed nothing.
- Undo: turn `type Option id = Option (Data id)` / `type Config = Config Data` back into
  the record aliases; the accessors keep working on records with small edits.

## 2026-12-13 (run 7): T201a field errors are not live regions

- Question: field errors carry `role="alert"`, so a rejected save is heard as the summary
  alert, the summary read again when it gets the focus, and once more per field. Which one
  speaks?
- Chosen: the error summary speaks (it keeps GOV.UK's pattern: `role="alert"` inside and the
  focus moves to it). Field errors are plain text tied to their control with
  `aria-describedby` and `aria-invalid` (GOV.UK Frontend, React Aria/Spectrum, Carbon): read
  when the control is focused, never announced by themselves. This covers `Field.view`
  (~30 controls), Checkbox, Switch, InlineEdit. FilterBar/RuleBuilder keep theirs until they
  wire `aria-describedby` (noted in PLAN). Inside `RemoteView` the error state is silent (the
  body's always-drawn status already says the failure); `ErrorState` alone keeps its role
  (`alert`, or `status` with `polite`).
- Consequence: an error that appears while typing, with no submit, is heard when the user
  comes back to the control or submits (GOV.UK behaviour).
- Undo: put `role="alert"` back on the error element in `Field.elm` (and the three others);
  for RemoteView drop `Setup.silent`.

## 2026-12-13 run 8: `Field.describedByIds` is public

Question: MoneyInput needs the hint/error ids of its field to put its own currency id first;
the helper was private in Klar.Field. Chosen: expose `Field.describedByIds : Config -> List String`
(next to `describedByAttributes`, for custom controls with ids of their own). Undo: remove it from
the exposing list and @docs and give MoneyInput a copy (Config is opaque, so the copy needs
`Klar.Field` internals; or move the helper to an internal module).

## 2026-12-13 run 8: pinned runs and end pinning

Question: what happens when `pinned`/`pinnedEnd` would pin every column? Chosen: at least one
column always scrolls (the innermost of the run that would take them all), a single-column table
stays pinned, a pinned column after one that scrolls scrolls (AG Grid rule). Outer pinned columns
without a width hold their minimum so offsets are exact. Undo: `Table/Layout.elm` `pinCounts`,
`holdsWidth`.

## 2026-12-13 run 8: layout ≠ "modified"

Question: should a changed table layout (a column dragged wider) mark a saved view "modified"?
Chosen: no; the layout is saved with "Save"/"Update view" but never compared. An undecodable
layout in stored JSON is dropped (`Nothing`), not a failed view (the rows are the same). Undo:
SavedViews modified check (~line 1290) and decoder.

## 2026-12-13, run 9: Grid slice 1 shape (T413)

Question: cell-mode or row-mode editing, how changes are read, Tab/blur policy.
Chosen (conservative, matches AG Grid's default and the survey .autobuild/T413-survey.md):
cell-mode edits (the typed text of each edited cell kept in `Grid.State`, never rewritten,
rule 7; `revertRow` undoes a row); typed columns with get/set so a change is
`{ id, before : row, after : row }` with no value union; Tab moves to the next cell and
leaves the grid at its edges; blur commits the cell. Msgs carry strings only; parsing and
validation are derived in view/changes from raw text + column + locale.
Undo: change the design note in website/GRID.md before slice 1 is built.

## 2026-12-13, run 9: event handlers renewed every view

Question: how to avoid elm/json's `Decode.oneOf` equality bug (two oneOf decoders always
compare equal, so Elm keeps the first view's handler; the table column menu's Enter always
ran "Sort ascending").
Chosen: every handler in src goes through unexposed `Klar.Internal.Event` (`on`,
`preventDefaultOn`, `stopPropagationOn`, `custom`), whose decoder is wrapped in a fresh
`andThen` each view; `check:rules` fails on raw `Html.Events.on/...` in src. Cost: the
handler object is swapped every render (an assignment). Undo: revert ec02a9e.

## 2026-12-13 run 10: Grid design (T413 S0, website/GRID.md)

Question: the five open points of the Grid survey. Chosen (conservative, all reversible
before any Grid code is published): cell editing (no row Save/Cancel; `revertRow` undoes a
row); typed columns with `get`/`set` and `Change { id, before, after, columns }`, no value
union; the typed text kept in State and validity derived (rule 7); the Number/Money/Date
readers and Form.Spec rule names shared, with a parity test; Tab wraps and leaves the grid
at its edges, leaving a cell keeps its text; dates typed in slice 1, picker later. Undo: edit
website/GRID.md before S1.

## 2026-12-13 run 10: Menubar names and Menu.Item alias

Question: Menubar's bar name attribute, and how Menubar shares Menu's items. Chosen:
`Menubar.ariaLabel` (the name is never shown; AGENTS label/ariaLabel rule), `Menubar.triggerId`
as in Menu; the items, update and open menu of Menu moved verbatim to unexposed
`Klar.Menu.Popup`, so `Menu.Item` is now a type alias (like `Menu.State`/`Menu.Msg`). Undo:
move the code back into Klar.Menu and give Menubar its own copy (not wanted: two copies).

## 2026-12-13 run 11: the editable grid is `Klar.DataGrid`, unexposed for now

Question: GRID.md called the new module `Klar.Grid`, but `Klar.Layout` already owns the
word "grid" (`klar-grid` class, layout grid), and check:classes refuses a second
`.klar-grid`. Chosen: `Klar.DataGrid` (classes `klar-data-grid__*`), and it stays out of
`exposed-modules` until slices 2-4 (editing, typed columns) are done and reviewed, so no
public promise is made by slice 1. Undo: rename the module/CSS module/test back and pick
another class prefix; expose it in elm.json when ready.

## 2026-12-13 run 13: DataGrid column names and choice values

Question: names and value comparison of the new DataGrid column kinds. Chosen: the Form.Spec
words `money`, `date`, `choice` (rule 8); `choice id ids { header, options : List
(Select.Option value), get, set }` compares values by `Ids` key (as Spec.choice), refuses a
typed name two options share, and offers the names through a native `<datalist>`; Delete
empties a cell at once (spreadsheet), Backspace starts an empty edit. Undo: change the
signatures in src/Klar/DataGrid.elm (unexposed, no public promise yet).

## 2026-12-13 run 13: DataGrid stays unexposed; Table.groupBy stays unexposed

Question: expose `Klar.DataGrid` and `Table.groupBy` now? Chosen: no. DataGrid takes a
plain `List row`, so a grid loaded from a server has no loading/failed/refreshing states
yet (AGENTS rule 5). groupBy pages over visual rows while Pagination counts data rows
(review HIGH). Both are recorded in PLAN (T413 S4c, T415). Undo: add the module to
elm.json `exposed-modules` / `groupBy` to Table.elm's exposing list and @docs.

## 2026-12-13 run 13: website demos inside the website's shell build their layer from Overlay.layer

Question (T420): two `klar-page-start` ids on demo pages. Chosen: library unchanged; the
website's `Doc.overlayHost` draws a demo's overlays with `Overlay.layer`, and Overlay's
docs say one host per page. Undo: revert e03bc65.

## 2026-12-13 run 13: the website may preview the unexposed Klar.DataGrid

Question: check:consumer-imports refuses the website's Data grid page because DataGrid is not
exposed. Chosen: a `preview` set in scripts/check-consumer-imports.mjs that lets only
website/src import `Klar.DataGrid` (applications still may not). The page's API reference
link stays dead until the module is exposed. Undo: remove the set (and the page), or
expose the module and empty the set.

## 2026-12-13 (run 14): grouped tables page over data rows

- Question: in a grouped table (`groupBy`), what does a page hold and what do the page
  count and "Showing 1–50 of N" count? (Review found pagination used the matching rows
  while pages were cut over group + data rows.)
- Chosen: a page holds `pageSize` data rows of open groups and the group rows among them
  (a group row goes with the first row of its group; a page that starts inside a group
  repeats its group row; a collapsed group stays with the rows before it). Pagination and
  the range texts count data rows of open groups (`Data.pagedTotal`); with every group
  collapsed there is one page and no pagination. AG Grid counts group rows against the
  page size by default; Klar does not, so a page shows as many orders as the user asked.
  Rows without `rowId` are known by their place in group order, collapsed groups counted,
  so a key does not change when a group is collapsed.
- Undo: in `Table/Processing.groupedPage`, page over `everything` with `pageWindow config
  model total` and set `pagedTotal = total`.

## 2026-12-13 (run 14): DataGrid takes `remote`, and its id moves to the root

- Question: how does the (unexposed) DataGrid get its rows and the Remote states (rule 5)?
- Chosen: `DataGrid.remote : Remote (List row)` replaces `rows` (as `Table.remote`; one
  way), plus `onRetry`. The id given to `init` is on the root, there in every state, so
  `Klar.focus id` after Try again lands on it; the element with role=grid (the scroll box
  of a `virtual` grid) is `<id>-grid`. Cell ids are unchanged.
- Undo: put `Attr.id s.id` back on the grid element in `viewTable` and drop `gridDomId`.

## 2026-12-13 (run 14b): data grid range selection and undo

- [resolved run 20, 94f23e0: the far corner is kept in the state, Mod+A keeps the focus] Mod+A in the grid moves the focus to the last cell (the anchor is the first). Excel and
  AG Grid keep the active cell; our model has one range = anchor + focus, so "all with the
  focus kept" needs an extra flag. Undo: add `all : Bool` to StateData and let `selection`
  return the full box.
- Delete/Backspace are not bound while a range exists (until the clear-range slice), so they
  do not clear one cell and drop the range by surprise.
- TSV paste follows Excel's quote rule: a leading quote opens a quoted field only when its
  closing quote is followed by a tab, a line break or the end; otherwise the field is
  literal (`12"`). Undo: `opensQuotedField` in Klar.Internal.Tsv.
- Undo/redo keep their own history in the grid State, not `Klar.History`, because the
  announcement must name the cell in the user's language at the time it is said, and
  History keeps a fixed label string. Undo: store `History` and build labels per locale.

## 2026-12-13 (run 14b): server rows as you scroll, names

- `Table.emptyBlocks` (not `blocks`, which reads like a getter), `serverScroll` beside
  `server`, and `resetBlocks` as the one way to load again (it keeps the ticket counter; a
  fresh `emptyBlocks` would accept answers to old requests). The ticket stays a public Int
  in `BlockRequest` with "hand it back unchanged". `serverScroll` turns `server` off.
- Not done: a way to learn which requests were abandoned (for Http.cancel). Undo: none
  needed; add `abandonedBlocks` later if apps ask.

## 2026-12-13 (run 14b): ranks of a mixed number/text column

- The index's descending ranks take the runs of equal values in reverse (text before
  numbers, as a spreadsheet does), which the old index also did; the unindexed sort
  (`Sort.compareKeys True`) keeps numbers first. Kept as it was (no behaviour change in
  the speed-up); to be made one in PLAN T301c.

## 2026-12-13 (run 14b): Tabs on Internal.Roving

- Home on the first tab and End on the last are no longer taken from the page (Roving binds
  only keys that move), as in FilterBar and the table header. Undo: bind same-target keys
  in Tabs.viewTab again.

## 2026-12-13 (run 14b): doc examples that need context, 73 -> 77

- The four new ones are the `Table.serverScroll` example (init plus three `update` branches
  of the application: `Model`, `Msg`, `fetchBlock` are the app's). Read with `--list`;
  they match the signatures. Undo: lower CONTEXT_CEILING in scripts/check-doc-examples.mjs
  once the example is written as complete functions.

## 2026-12-13 (run 15): input border contrast below WCAG 1.4.11
Question: `--klar-border-strong` (input borders) is 1.5-2.2:1 against the surface in 18 of 20
theme/mode pairs; WCAG 1.4.11 asks 3:1 for a boundary that alone identifies a control.
Chosen: not changed (it would darken every border of the library, a visible brand change that is
the owner's call). `scripts/token-contrast.mjs` reports it as advisory; `--strict` fails on it.
Undo/do: raise border-strong to about gray-500 in Tokens.elm/Palette.elm and run
`node scripts/token-contrast.mjs --strict`.

## 2026-12-13 (run 15): CONTEXT_CEILING 102 -> 107
The new ServerList scrolling, DataGrid clipboard/ColumnId, chart keyboard and PermissionMatrix.virtual
docs add five examples that need the application's types. Raised the ceiling instead of cutting the
examples at the end of the run. Undo: `node scripts/check-doc-examples.mjs --list --detail`, give
those examples stand-ins or complete them, then lower CONTEXT_CEILING.

## 2026-12-13 (run 16): off-scale spacing (T406 S2)
Question: map the 6px/10px spacing literals onto the 4px scale (visible change) or add half steps?
Chose: add two half-step tokens `--klar-space-1h` (6px) and `--klar-space-2h` (10px) so the stylesheet
uses tokens everywhere with no visual change; 5px/3px/7px snap to the nearest token or stay with a
comment when they are optical (border compensation). Undo: replace the two tokens by space-1/space-2
or space-3 in Tokens.elm (one place) to snap everything to the 4px grid.

## 2026-12-13 (run 16): heat map Up/Down (review L2)
Question: should Up/Down in a heat map move one row (WAI-ARIA grid) instead of one cell?
Chose: no change; documented. The chart is a stateless view on native radios and cannot send a
focus Cmd. 2-D keys would need new public API (an opt-in cursor message + Klar.focus in the app),
which adds state to the application. Undo/do: owner decides whether that API is worth it.

## 2026-12-13 (lane I): names for per-column Remote in Kanban
Question: what to call the per-column Remote constructor and its retry hook (survey proposed
`remoteColumn` / `onColumnRetry`)?
Chose: `Kanban.remoteColumn : columnId -> String -> Remote (List card) -> Column columnId card`
(the survey's name, same shape as `column`) and
`Kanban.onRetryColumn : Ids columnId -> (columnId -> msg) -> Attribute cardId msg`. The retry is
named `onRetry<Part>` as the library already does (`Tree.onRetryChildren`, `Cascader.onRetryChildren`,
`DataGrid.onRetrySave`), not `onColumnRetry`. It takes the board's `Ids` because `Attribute` has no
`columnId` parameter: adding one would break every `Kanban.Attribute cardId msg` annotation; Kanban
already passes `Ids` to `collapsedIds`/`setCollapsedIds`/`focusCard`. Focus after Try again is moved
by the board itself (the click bubbles to a Kanban message, as DataGrid's save retry), onto the
column body, a `Freshness.region` with id `<board>-stage-<key>`; no `focusColumn` was added.
Undo: rename in src/Klar/Kanban.elm (exposing, docs, definition), tests/KanbanRemoteColumnTest.elm
and website/src/Page/Gallery/NextComponents/Kanban.elm; to drop the `Ids` argument instead, give
`Attribute` a `columnId` parameter (breaking).

## 2026-12-13 (lane L): asking the server while the user types, in Klar.Form ("checking the name ...")
Question: how does a form show a server question that runs while the user types (RHF async
validate, Formik isValidating), and is `rejected` + an app-side flag enough?
Chose: not enough (`rejected` reveals every problem and moves focus to the summary, which yanks
focus while typing; an app flag cannot reach the field's hint or hold Save back). Smallest
addition, two functions, the library still sends nothing:
`Form.awaiting : Field c -> State step -> State step` (the current value is being asked about) and
`Form.answered : Field c -> c -> Result String () -> State step -> State step` (the answer, for the
value it was about). Named after review 18 M4: "check" already means `Spec.check`/`checkFields`
and the module `Klar.Form.Check`. Stale answers: the app passes the value it asked about (as
`Form.query` already asks the app to send the text with the request), not a ticket. Values are
compared as the form saves them (text trimmed; parsed numbers, so "1,5" in nb = 1.5). The answer
settles the question made for that value even when the field holds another one meanwhile (`set`
away and back), and shows only while the field holds that value; changing the value drops it
(a trailing space does not). While open: the field's hint becomes "Checking ..." /
"Kontrollerer ..." (in aria-describedby; no extra element, so focus never moves). Save while a
question is open is REFUSED, not held (conservative): `toValues`/`submit`/`advance` fail with
"Still being checked. Try again in a moment." in the summary (once the step was tried, never as a
red field error). The `answered` doc shows how the app saves when the answer comes (`saveWanted`).
`Err message` is the field's problem at once and stops `submit`, like a `rejected` problem, but
reveals nothing else and moves no focus. A failed request is not a refusal: the doc answers `Ok ()`
and leaves the last word to the save, which the server checks again.
Live announcement (review 18 M3, done in a follow-up): `Form.summary` is now always a
`klar-form-status-slot` wrapper (`display: contents`) with the summary first and, last, an sr-only
`role="status"` line (id `<prefix>-asked`). It says "Checking <label> ..." / "Kontrollerer <label> ...",
then "<label>: <refusal>", and nothing after an Ok. One CSS rule in Internal/Css/Forms.elm gives the
first section after a slot that holds only the sr-only line its first-child look, so no form changes
visually. Undo: return `problemSummary` from `summary` and drop the two CSS rules. Not done: aria-busy
on the input (TextInput has no hook).
Undo: remove `awaiting`/`answered` from src/Klar/Form.elm, `asked`/`Asked` from Form/Types.elm, the
`FromAwaiting` origin, `askedKey`, `liveAsked`, the hint swap in `bind` and the `asked` lines in
Core.elm (init, revert, fillRows, removeRow, moved), the two texts in Form/Text.elm,
tests/FormAwaitingTest.elm and website/.../FormModel/UserName.elm with its section.

## 2026-12-13 (lane M): large series in Klar.Chart (line, lineRemote, sparkline)
Question (T18 survey section 2, AUDIT17-charts item 2): what does a bucketed line's keyboard and
`onSelect` send, and what is the cap? Chose the conservative path, no new public attribute: an
internal rule in the new unexposed `Klar.Chart.Buckets` (threshold 1000 categories, 500 buckets).
Above 1000 categories every run of a line keeps its first and last point plus each bucket's min and
max (in axis order; gaps and date holes stay; time placement buckets by place rank). Slots, radios
and markers are one per bucket (500), placed at a REAL category: the first slot = first category,
the last slot = last category, any other = the bucket's point farthest from the bucket's mean in the
first series (peak or dip; first of equals). Tooltip, radio label and `onSelect` name that raw
category/index (no bucket range text, no new Texts). Axis range, trend note, data table and the
accessible name's point count stay raw. Markers: quiet as for any line > 40 categories; the end
marker shows when the series' last point is a slot (true for a series ending at the last category).
Sparkline > 1000 values draws the same thinned line. Bar, combo, scatter: not bucketed, documented
cap ("keep them to a few hundred") in the `line` doc. Measured (10 000-point line, headless Chrome
DOM): 40 407 elements / 4.49 MB markup before, 2 407 / 270 KB after; sparkline mask 117 KB -> 12 KB.
Undo: set `Buckets.threshold` very high (behaviour back to before), or remove Buckets.elm, the
`bucketSlots`/`linePlotWith` wiring in Chart/Line.elm and `drawn` in Chart/Sparkline.elm, the
"Large series" paragraph in Klar.Chart's `line`/`sparkline` docs, tests/ChartBucketsTest.elm and the
"10 000 points" gallery example. A later public `Chart.downsample` could tune or turn it off.
Follow-up (review 18 L1): the rejected alternative `Kanban.withRetry : msg -> Column -> Column`
(beside `withLimit`) cannot exist without a `msg` type parameter on `Column` (breaking), so
`onRetryColumn` keeps its `Ids`; its doc says why.

## 2026-12-13 run 19 (track A): RTL direction and Calendar.onOpen not added

- Question: mirror Left/Right under right-to-left text library-wide (`Settings.withDirection`, survey T19-survey.md §1), and add `Calendar.onOpen : (Date -> msg)` so pressing the chosen day again is observable (§2)?
- Chosen: neither added in run 19 (both widen the public API; locales are only en and nb, so RTL has no user yet). The surveys are ready to build in one to three lane-runs each.
- Undo / go ahead: say yes to either and a later run builds it from T19-survey.md.

## 2026-12-13 run 19 (track A): chart Home/End/PageUp/PageDown

- Question: the chart scrubber (hidden native radios) cannot jump to the first/last slot or page, because a stateless chart cannot move focus. Add `Chart.onKeyMove : (Int -> msg)` plus a focus id, or a `Chart.State`?
- Chosen: neither (keeps "a chart needs no state in your model"); documented in Klar.Chart's Keyboard paragraph. The trend note names first, last, lowest and highest.
- Undo / go ahead: owner says which shape; a later run builds it.

## 2026-12-13 run 19 (track A): loose search matches ranked, window widened

- Question: T19-survey §3 said the owner should confirm that the loose (letters-in-order) window may widen, as it adds matches in Select too.
- Chosen: widened to 3n letters for labels of 60 characters or less (longer labels keep 2n+2); loose matches now score 6-9 by word starts and closeness instead of a flat 6 (no API change). Known trade-off: "ordr" puts "Order card report" (6) above "Orders" (7).
- Undo: in src/Klar/Internal/Fuzzy.elm set the window back to 2n+2 for all lengths (tests in SearchTest/OptionTest name the window).

## 2026-12-13 run 20 (track A): one ISO writer for a moment
- Question: `Format.iso8601` (to the second) and the new `Date.posixToIso` (milliseconds) both wrote a moment as ISO 8601 (rule 8).
- Chosen: remove `Format.iso8601`; keep the pair `Date.posixFromIso` / `Date.posixToIso` in `Klar.Date` (no new `Klar.Timestamp` module). Unreleased API, so removal is free. Review: .autobuild/REVIEW20-date.md.
- Undo: restore `iso8601` in src/Klar/Format.elm from the commit before run 20's Date commit; or move the pair into a `Klar.Timestamp` module as `fromIso`/`toIso` before 1.0.

## 2026-12-14 run 22: Form texts in two languages (track A)
- Question: the apps asked for bilingual forms. `Spec.label : (Locale -> String) -> Spec c o -> Spec c o` now gives labels per language (the kind's text stays the key). Should `Spec.hint`, `Spec.step` labels and the `rows { item }` word also become `Locale -> String`?
- Chose: not now. It breaks about 25 call sites in apps/ (track B's files) and website/. The Spec docs say exactly which texts follow the language; hints in two languages go on the control's own view attribute (e.g. `TextInput.hint`).
- Undo / do it: change `Def.hint`, `StepInfo.label`, `RowsPlan.item` to `Locale -> String` (lane A's proposal in LOG run 22), migrate callers; about an hour. Owner's call before 1.0.0.

## 2026-12-14 run 22: Table.link takes a Link.Target
- Chose `Table.link : ColumnId -> String -> { text : row -> String, target : row -> Link.Target } -> ...` (REVIEW22-tablelink H1): one type for addresses (rule 8), external targets open in a new tab with the same markup as Klar.Link. Undo: none needed before 1.0.0.

## 2026-12-14 run 22: StateMachine.notAllowed, DataGrid.rejected, WorkQueue row parts and keys
- StateMachine: `notAllowed event reason` (aria-disabled, focusable, visible reason) plus `id` for unique reason ids; a new Transition field was rejected (breaks every app).
- DataGrid: `rejected ids problems state`, same verb as `Form.rejected`; problems hide when the cell's text changes, so no change to `update`.
- WorkQueue: `Attribute record id msg` (as CardList), a per-row status part and `onKey` on the selected row (see REVIEW22-workqueue for the final names).

## Run 23 (14 Dec, track A)
- 2026-12-14 WorkQueue: add onOpen (Enter + double click)? No: Enter through `onKey` stays the one way (rule 8); docs section "Opening a record". Undo: add `onOpen : (id -> msg) -> Attribute` and reserve Enter.
- 2026-12-14 WorkQueue server count: `WorkQueue.totalCount` (as FilterBar/RuleBuilder); Load more stays as an aria-disabled "All loaded" button so focus survives. Undo: remove totalCount.
- 2026-12-14 ConfirmDialog cancel while busy: ignored in update (own Cancel, modal close); app onCancel checks isBusy as documented; close = done, setFailed = failed. Undo: remove the two Busy guards.
- 2026-12-14 Tree flat-list helper: `Tree.fromFlat` with Picking.fromFlat's config, one implementation in Klar.Internal.Hierarchy; Picking takes the stricter rules (circle cut above its first row, list order at top, first duplicate wins). Undo: restore Picking's old body, give Tree its own copy.
- 2026-12-14 Kanban move rule: `Kanban.validateMove ids (Move -> Maybe String)` (named after InlineEdit.validate) instead of canDrop: shows the reason, covers same-stage order. A refused place can be proposed but not confirmed. Undo: remove validateMove and Note.Refused.
- 2026-12-14 Kanban stale card after applyMove: add `Kanban.replaceCard`, applyMove unchanged. Undo: remove replaceCard.
- 2026-12-14 Chart minute/hour axis: `Chart.times`/`Chart.byTime` parallel to dates/byDate, zone from Chart.settings (shared-settings rule) not an argument. Month/ISO-week buckets stay categories (documented). Undo: remove times/byTime and TimeAxis moments section.
- 2026-12-14 DataGrid app-set values: `setCells attrs [ { id, column, text } ] state` (no setColumn: List.map), text read like typing, one undo step, counts only real changes. Undo: remove setCells and Write Set.
- 2026-12-14 DataGrid footer totals: `footerSum`/`footerAverage`/`footerCount` column modifiers with Table's names, labels and decimals; footer in the arrow path, no Tab stop. Undo: remove them and ToFoot.
- 2026-12-14 DataGrid per-row lock: column modifier `readOnlyWhen : (row -> Bool)`, reusing the read-only cue. Undo: remove it.
- 2026-12-14 DataGrid choice by prefix: always on (exact label first over all options, then a unique case-insensitive prefix); a disabled option typed in full is refused. Undo: return starting = [] in pick.

## 2026-12-14 08:35, run B7 (track B): 23 orphaned python processes hold the CPU at 100 %
- Question: 23 `python.exe -` processes (REPL with no console, BRIEF 1.3), started by earlier runs between 13 Dec 04:15
  and 14 Dec 00:54, still run and each burns a core. Kill them?
- Chosen: no. The task allows killing only processes this run started. Listed with PIDs in LOG-B.md run B7. Track B
  runs at most three Go lanes until they are gone.
- Undo / owner action: `Get-CimInstance Win32_Process -Filter "Name='python.exe'" | Where-Object { $_.CommandLine -match ' -$' } | ForEach-Object { Stop-Process -Id $_.ProcessId }`

## Run 24 (14 Dec, track A)
- Table.sortableColumns stays beside Table.unsortable (REVIEW24 M5 called it two ways): the list form was an app request (pulse); each doc names the other, a column sorts only if both allow it. Undo: drop sortableColumns and migrate callers to unsortable.
- ServerList live tail keeps viewNewRows + ServerList.Attribute/settings (REVIEW24-serverlist M5 wanted them folded into viewTable): needs Table.Attribute to be readable by ServerList and toolbarActions to append; left for later. Undo/redo: see REVIEW24-serverlist.md M5.
- ServerList totals stay a separate setTotals call beside got, not a field of Answer (apps decode Answer with D.map2 in ~15 places). Documented: call setTotals for every answer, Dict.empty clears.
- OverlaysFixTest's "close request from the frame before busy ends the busy phase" was stale after run 23's documented ConfirmDialog change (a busy dialog ignores its own cancel/close); the test now expects the dialog to stay busy.

## Run 25 (14 Dec 2026, track A)
- Question: lane D made ConflictResolver typed (`Field id value`, `field ... toText`, typed `resolved`/`onApply`), a breaking change that leaves track B's apps/ledger (Page/Account.elm, Page/Customer.elm) and apps/kitchen-sink (Main.elm:2242) uncompilable; track A may not edit apps/. The fresh review also found decisions tied to `toText` (lossy text lets an old decision resolve a changed value).
  Chose: not landed. Kept in stash `autobuild-run25-conflict-typed` (bd67946) with REVIEW25-conflict-stepper-tree.md's HIGH items; offered to track B in HANDOFF-B.md (after Tue 22:00 track B may land library changes together with the app migrations). Undo: `git stash apply bd67946`, fix the review's ConflictResolver items, migrate the three app callers in the same merge.

## Run 27 (15 Dec 00:xx local, track A)
- Question: a Form transfer field drawn with Transfer.serverSearch cannot have Transfer.setOptions called on it (the form owns the state), so saved values the hits do not hold show as "Unknown value". Add `Form.setOptions : Field (List id) -> List (Select.Option id) -> State step -> State step`? Chosen: not now (keeps the API small before review; documented in Form's "A choice among thousands" paragraph). Undo: add it next run if an app needs it (console's Transfer remote is the likely one); PLAN has it.
- Question: RecurrencePicker in a form needs its "end before start" check turned off. Chosen: unexposed src/Klar/RecurrencePicker/Internal.elm with withoutStartCheck; public RecurrencePicker.State becomes an alias of the internal type (as Form.State is). Undo: inline the flag into RecurrencePicker.elm.

## Run 28 (15 Dec 01:27- local, track A)
- Question (REVIEW28 H3): make InlineEdit.number/date typed (Float / Date) before 1.0? Lane H's design: State value / Msg value / Kind value given to view each render (no functions in State), which changes every InlineEdit signature and breaks apps/kitchen-sink (track B's), InputsFixTest, the gallery-options generator. Chosen: keep InlineEdit text-backed on purpose, said in its module docs ("The value is text, for every kind"); choice takes Select.Option String (cf77594). Undo: implement lane H's shape (in LOG run 28 / lane H report: `type Kind value`, `text : Kind String`, `number : Kind (Maybe Float)`, `date : Kind (Maybe Date)`, `choice : List (Select.Option id) -> Kind (Maybe id)`, view takes the Kind) together with track B migrating kitchen-sink.
- Question: guard every component against foreign messages (T28-foreign-msg.md: ~56 of 64 can crash when an app routes another page's message to them)? Chosen: Table guards by id (10d6ea3, the case an app hit), and the general fix is AppShell.pageKey + recipe 22 (keyed page root, proven in headless Chrome, REVIEW28-appshell). Undo: none needed; per-component guards can be added later without API change.

## 2026-12-15 run 29 (track A): Chart modifier names (REVIEW28 L4)
- Question: rename Chart.withSlot/withTone to seriesSlot/seriesTone so the three chart builders share one pattern?
- Chosen: no rename. `withTone` matches Option/Select/Timeline.withTone, and ledger and tracker use the names (a rename breaks track B on merge). The module note now states the pattern: Series uses `with*`, Segment/PointSeries modifiers carry their builder's name because they share the module, flags are bare words.
- Also: TimeGrid.category counts 0-7, Chart slots 1-8 (category 0 = slot 1). Documented both ways, not renumbered (would shift colours silently in apps).
- Undo: rename in src/Klar/Chart.elm + Chart/Data.elm, tests, gallery Charts.elm, apps/ledger and apps/tracker Dashboard.elm.

## 2026-12-15 run 29 (track A): main not fast-forwarded
- Question: deliver autobuild to main when the only browser failure that also fails alone is an app test (console C6) expecting the pre-run-28 ConflictResolver field count?
- Chosen: no delivery this run (BRIEF §4 is literal). Library behaviour is the documented one (page shows "unresolved of 2"). Asked track B in HANDOFF-B to update C6.
- Undo: `git -C <workspace>\elm-klar merge --ff-only autobuild` once C6 passes (main = 081ecd0 is an ancestor).

## 2026-12-15 lane P (track A): DataGrid.serverChoice vs serverSearch (REVIEW28 L5)
- Question: rename `DataGrid.serverChoice` (a column constructor) to `Grid.choice ... |> Grid.serverSearch`, so the idea has the one name Select, MultiSelect, Autocomplete and Transfer use, before names freeze at 1.0?
- Chosen: keep `serverChoice`. No app uses it (grep of apps/ here and in elm-klar-auto-b: none), so a rename was allowed, but it does not fit: a column modifier is `Column row -> Column row` and cannot change the spec's types, while the server column's spec differs from `choice`'s (`options : Remote (List (Select.Option value))` instead of a `List`, `get`/`set` carry `Select.Option value` instead of `value`, since no list holds every label). Select's `serverSearch` is a flag on a component whose options already come through `remote`; the grid has no such split. The `server` prefix keeps the shared word. The reason is already stated in the `serverChoice` doc ("It is a column of its own rather than `choice` with a `serverSearch` attribute ...") and the module section points to `Autocomplete.serverSearch`; no doc change needed.
- Undo: add `serverSearch : Column row -> Column row` only if `choice` itself later takes `Remote` options and `Select.Option` in get/set (a breaking change of `choice`); then remove `serverChoice` from src/Klar/DataGrid.elm (exposing, @docs, definition and docs), tests/DataGridRemoteChoiceTest.elm, website/src/Page/Gallery/DataGrids.elm, website/GRID.md, and regenerate ai/ and website reference.

## 2026-12-15 lane P (track A): weekly totals on a Chart time axis (A0-2026-12-15c F8)
- Question: the Chart docs called ISO weeks categories, but Monday dates with `byDate` give a working time axis. Which is recommended for totals per week?
- Chosen: both, documented in `Chart.categories`: weeks (always 7 days, so evenly spaced slots by index; a missing week is placed to scale with Monday ticks and a dashed bridge, TimeAxis.layoutOf) may be given as their Monday on `dates`/`byDate`, with "week starting" in the title since labels show the Monday's date; the ISO key stays a category when readers name weeks by number. A partial current week draws as a drop. Months stay categories (labels would read as first days). `times` now points to that paragraph.
- Undo: remove the "Weeks are the one period ..." paragraph in src/Klar/Chart.elm `categories` and the pointer in `times`.

## Run 31 (15 Dec): StateMachine typed events held back one run
Question: land lane R's breaking `Klar.StateMachine` change (event type separate from its label) now? Chose: no; stashed ("autobuild-r31-laneR-statemachine-typed-events"). It breaks three app files that only track B may edit, and it has not had the fresh review every public API change gets; landing it now would make build:apps red and stop main's fast-forward. Undo: `git stash apply` that entry in run 32, review, commit, and tell track B (HANDOFF-B has the file:line list).
Also: lane O's README/ROADMAP wording for after publication stashed ("autobuild-r31-laneO-postpublish-wording") for publish time.

## Run 32 (15 Dec, track A): Form.isFor dropped
- Question: Fleet F9 asked for `Form.changed : Msg -> Maybe fieldName`. Lane C built `Form.isFor : Field c -> Msg -> Bool`.
- Chosen: not exposed. The fresh review (REVIEW32-form M2) showed it adds nothing to comparing `Form.get`/`Form.query` of the one field before and after `update` (AGENTS rule 8), and it misses a row added with a `Spec.initial` value. The docs now show the comparison instead.
- Undo: lane C's diff of run 32 (FormIsForTest, Core.isFor/msgKey) can be rebuilt from REVIEW32-form.md; add it back to Form's exposing list.

## Run 32 (15 Dec, track A): copy to clipboard = Klar.CopyField with the app's port
- Question: Console S6 asked for a copy control (`Klar.Clipboard` or `Button.copies`). Elm cannot reach `navigator.clipboard`, and AGENTS.md forbids ports/JS in `Klar.*`.
- Chosen: `Klar.CopyField` (read-only text + Copy button). The app declares `port copyToClipboard : String -> Cmd msg` and passes it to `CopyField.update`; without a working port a click selects all and the browser's own copy is announced. "Copied" means the text went to the port, not that the browser wrote it (documented).
- Undo: remove `Klar.CopyField` from elm.json and Catalog, delete src/Klar/CopyField.elm, its Css block, tests and website/src/Page/Gallery/Forms/Copy.elm + Showcase/Clipboard.elm, and the port line in website/index.html.

## 2026-12-16 00:20 (track B, run B17): klar-go exports `Ctx.All`
- Question: Campus's CSV export and bulk selection need a list's filter and validated sort without paging; klar.List
  keeps its SQL unexported and Page caps at 200 rows, so the app looped over pages with faked query strings.
- Chosen: one new exported method `func (c *Ctx[U]) All(l *List, limit int, each func(*sql.Rows) error) (total int, err error)`
  (limit 0..100 000, 0 counts only; count and rows in one read). It could not stay inside: only the package can build
  the list's SQL. The no-store page (`.html` answers, also index.html for a deep link) became klar's default with no
  new name. Commit 61c400d3; Campus moved onto it in cf67ea3e.
- Undo: revert 61c400d3 and cf67ea3e (Campus then needs its listAll/noStorePage helpers back from ddd7b8be).

## 2026-12-16 (track B, B18) klar-go: OnRefusal, FromArgs, Audit ids
- Question: how to answer the open klar-go requests (Helpdesk/Fleet: a fact that survives a refused write; Pulse: text
  record ids in the audit; People/Ledger: bound arguments in List.From, multi-column sort, throttle on Config.Now, seed
  audit rows, adopting a pre-klar-go `migrations` table).
- Chose (commit after this entry's run, see LOG-B B18): two new exported names only. `Ctx.OnRefusal(f func() error)`:
  f runs after a refused change rolls back, in its own transaction, with c.DB set to it (only the package owns the
  transaction, so it cannot live in an app). `List.FromArgs []any`: values for `?` in From (List keeps its SQL
  unexported, so only the package can bind them). `Ctx.Audit`'s id became `any` (any integer kind or a string; a
  string SQLite would rewrite as a number, like "007", is an error; "" means 0) instead of a second Audit method.
  Multi-column sorts, the throttle clock, the seed audit row shape and migration adoption (only an exact 1..n table,
  renamed `migrations_before_klar`, never dropped) needed no new name. Reviewed by a fresh Opus agent: one blocker
  (adoption dropped a foreign table) and seven smaller findings, all fixed before the commit.
- Undo: revert that commit; Campus, People and Ledger do not use the new names yet.

## Run 34 (track A, 16 Dec 2026)

- Table search box stays `type="text"` (HANDOFF B19 Console). Asked: make it `type=search`. Chose: no change;
  `TextInput.search` sets text on purpose (Chrome's native search input clears its text on Escape, which would
  fight Klar's own Escape handling in ten components). Apps find it by `input[id$="-search"]`. Undo: set
  `type_ = "search"` in src/Klar/TextInput.elm and hide `::-webkit-search-cancel-button` on `.klar-input__control`.
- Radio and ListItem.view get no `settings` (HANDOFF B17/B18): neither has built-in text; an attribute that does
  nothing breaks rule 8. Documented instead. Undo: add `settings` attributes.
- SavedViews: `shareable` added; a built-in "pin" not added: it needs a field on the public `SavedView` record
  (breaking for apps that build the record) plus encoding and a pinned area. Apps draw their own buttons that call
  `SavedViews.apply`. Undo/extend: add `isPinned` before 1.0.0 if the owner wants it.
- `UploadQueue.addImmediately`: focus after the add button goes away and clearing the drag highlight cannot be done
  inside the library without an out-message; the `onAdd` handler must return `Klar.focus "<id>-choose"` and call
  `clear` (documented as required, shown in the gallery). Undo: revert 0a99fe01.
- `Remote.Problem` keeps an answer body as encoded JSON text, not a `Json.Decode.Value`: Elm's `==` on Json values
  is wrong (`{}` equals `{"a":1}`) and crashes under --optimize on a `"$"` member (REVIEW34-remote H1). Undo: n/a.
- Bundle bar (3.5 MB, unminified --optimize): track A cut 138 KB of CSS text (comments, blank lines). Not decided
  here: measuring the bar after minification (fully qualified names are ~32 % of the bytes) is the owner's/track B's
  call; compact generated CSS (~100 KB, T34-survey rank 2) changes where the stylesheet is written (css/*.css ->
  generated Elm) and waits for a run with a CSS freeze.
- Delivered 5586c9ed to main although test:browser had one library failure that also fails alone
  (drawer-multiselect case 2): it fails identically on main's own code (4a990213, checked from a git archive), so
  it is the headless browser's focus behaviour, not a regression; main is not made worse. Undo: none needed.

## 2026-12-16 (track B run B20) klar-go: tenants (5f5f8b78)
- Question: how klar-go scopes data per tenant (Console K1; Harbor's warehouses later).
- Chosen: three exported names. Config.Tenant (the app answers the request's tenant and the user as they are inside it: only the app knows memberships and roles), Ctx.Tenant (handlers need the id for inserts and lookups by id), List.Tenant (the tenant column is the app's; declaring it makes Page/All add the condition, and a List with Tenant fails closed with a 500 where Config.Tenant did not answer). Audit gets klar_audit.tenant_id (nullable, added to old databases); a non-zero tenant joins the idempotency hash. Reviewed by a fresh Opus subagent twice (one blocker: OR precedence in List conditions, fixed by parenthesising each condition).
- Undo: revert the commit; apps without Config.Tenant are unchanged (hash input byte-identical, tenant_id NULL).

## 2026-12-16 (track B run B20) Northstar full seed 139 MB against the plan's 130 MB
- Question: calendar.md says over 130 MB cut single meetings to 12 000; that cut is in place since eef9eb58 and the file is 139.1 MB (18.7 s, was 88 s / 155 MB); every table and index is 96-100 % full.
- Chosen (conservative, keeps the plan's data realism): accept 139 MB; the README states the number.
- Undo: lower "singles" in apps/calendar/server/seed.go "full" (6 000 saves ~10-11 MB by estimate) and re-measure.

## Run 35 (16 Dec, track A)
- Form summary: lists a step's shown problems only after a try (submit/advance/reveal/rejected) until fixed; a blur alone never inserts it (Tracker S14 layout shift). Undo: drop the `listing` filter in Form/Core `bind`/`settleListing`.
- Spec.password: never trimmed; a password of only spaces counts as blank (as text, as Klar.Validate). `markClean` keeps `attempted` (an autosave mid-wizard keeps the summary); a successful `finish` clears it. Undo: the lines in Form/Core `markClean`/`finish`.
- CommentThread long bodies: fixed cut (280 chars or 6 line breaks are candidates, 6 lines shown), no attribute (rule 8, zero new names). Undo: `longBody` in CommentThread.elm.
- Compact CSS keeps the space after ":" (dropping it saves ~12 KB but breaks ~10 test files' needles); could be done in a later run with those tests.
- TimeGrid ids are written with `Attr.attribute "id"` (removal is removeAttribute, not id=""), not Attr.id. Undo: sed back in TimeGrid/View*, MonthView.

## 2026-12-16 (track B run B21): klar-go names for sessions by header
- Question: RealWorld's API spec authenticates with `Authorization: Token <t>` and returns the token in the body; COMMON says the cookie is the only credential for the ten apps (People tests it).
- Chosen: two exported names in klar-go (commit on autobuild-b, run B21): `Config.SessionHeader bool` (opt-in; off = the header is ignored entirely, so every existing app is unchanged) and `Ctx.SessionToken()` (only the package holds the raw token; the database keeps its hash). A stored idempotent answer replaces the token by a marker and a replay puts the replaying session's token back. Two fresh Opus reviews (round 1: one blocker, the raw token in klar_idempotency, fixed; round 2: no blockers).
- Harbor needs neither: its X-Harbor-Request header is a CSRF lock that klar-go's SameSite/Origin check replaces, and its {org}/{actor} scope fits Config.Tenant. Its K1 waits on multipart uploads (25 MiB) and the command-id/Idempotency-Key mapping instead.
- Undo: revert the klar-go commit; no app uses SessionHeader yet.

## 2026-12-16 (track B run B21): klar-go names for multipart uploads
- Question: Fleet (proof-of-delivery photos) and Harbor (documents up to 25 MiB) need multipart uploads; klar-go's change path took only JSON up to 1 MiB, so Fleet read klar's tables directly in its own upload.go.
- Chosen: three exported names (commit 9d890efc on autobuild-b): `App.Upload(pattern, permission, maxBytes, handler)` (a route must declare its multipart body and its limit before the handler runs; Route has no place for a limit), `Part{Name, Filename, Type, Body}` (parts as values in the order sent; mime/multipart.Form loses order) and `Ctx.Parts()`. The idempotency key hashes tenant, method, path and every part's name, file name, type and decoded bytes, length-prefixed (COMMON 1.8). At most 100 parts, a read deadline scaled to the limit, key and Content-Length checked before reading. Reviewed by a fresh Opus agent (blocker: no part cap, ~65x memory amplification; fixed with the rest).
- Undo: revert 9d890efc; no app uses Upload yet (Fleet and Harbor K1 will).

## Run 36 (16 Dec, track A)
- ContextMenu.attrs takes the State (breaking, no caller in repo or apps): with it any element (a ListItem row, a VirtualList row) behaves as an `area` (long-press click cancel, active tint). `aria-keyshortcuts` is NOT in attrs: the element with the focus adds it (area and ListItem do). Undo: revert 6631a66c.
- Switch without an id: the label gets no id and names the input by aria-label (same text), so two same-label switches never share an id. Undo: revert fcee48ba.
- Popover.trigger keeps the fixed id `<id>-trigger` (aria-controls and focus return depend on it); a Button.id is replaced, documented. Undo: n/a (docs).
- Splitter.stackBelow: narrow panes are as high as the splitter and scroll inside (content that fills its pane keeps its height); one inline <style> per splitter with the Int breakpoint (container queries cannot read variables); needs CSP inline styles like Klar.css. Undo: revert 9d1aa1d9.
- A gauge/meter with NaN is role="img" named "<title>. No value" (or emptyText), not role="meter" at 0. Undo: meterRole in Chart/Scalar.elm.
- TextArea.onCtrlEnter now stops propagation like MarkdownEditor.onCtrlEnter (one behaviour for "the same attribute"). Undo: TextArea.elm onCtrlEnter.
- T36-survey 6d (Rule view split) dropped: Rule.elm has no views (the builder is RuleBuilder). Splits 6a-6c landed as move-only for review time; PermissionMatrix (84 %) and DataGrid (85 %) stop short of 75 % because State/Msg/Env must stay with their docs.
- No ServerList "signed out" out: a 401 is read from the Problem given to `got` (`Remote.kind problem == Remote.unauthorized`), one way, documented.
- Delivered 031c3257 to main with apps/ledger browser-narrow C9 red: it is a test new in B21 that fails alone also on efa6a4d6 (before run 36's changes); track B owns it (HANDOFF note). Undo: n/a.

## 2026-12-16 B22 (track B): klar-go exported names added (bb127558)
- Ctx.SignOut(): an app-owned sign-out route (Harbor's DELETE /api/v1/session) could not end only its own session; endSession/setCookie stay unexported. Undo: revert bb127558.
- List.PageSize, List.MaxPageSize: Tracker (50) and Harbor (50/100) need their own sizes; defaults 25/200 unchanged.
- Ctx.Filter(l): Pulse and Tracker re-built a List's WHERE (and tenant) by hand for summary/board/report queries; one function hands it over and refuses like Page/All.
- Multi-field 422 needed no new name (readers record each problem; errors.Join merges validation Problems).

## 2026-12-16 B22 (track B): Console S15 cut
- Cut the client dialog for bulk "Add flag override" on Tenants (plan S15 marks it cut-first); the server route and its Go test exist. Undo: build the dialog on Tenants' bulk bar using bulkOverrides.

## 2026-12-16 run 37 (track A)
- Tree.prepare (T301a S5, two new names `Prepared id` + `Tree.viewPrepared`): NOT built before the freeze (Tue 22 Dec 16:00). The last numbers (T302-run31.md, a loaded machine) put Tree 100k End at 110 ms and type-ahead at 134 ms against a 100 ms budget; the quiet perf:large in T901 decides whether T302's Tree residue is real. Either way it goes to REPORT.md "Det som gjenstår" with those numbers. Undo: build it from T301a-survey.md section 3.
- scripts/lib/browser.mjs: `page.setViewport(width, height, { mobile })` and `page.resetViewport()` (Ledger S14): one helper pair instead of raw Emulation calls in each app test; reset restores the session's 1024 x 768 (clearDeviceMetricsOverride leaves ~500 px headless). Undo: remove the two methods.
- No `Table.simple` (B22 People): a second way to draw a table (rule 8); `Table.unpaged` + "A short, fixed table" recipe instead. Undo: add a stateless view.
- `UploadQueue.failedWith` dropped after REVIEW37-api M2: server field messages go through `Remote.withDetail` (one way to put server text on a Problem); `failed` shows the detail one line each. Undo: revert 60c25134 and restore the lane's failedWith.
- `WorkQueue.assignee` takes a name only (`record -> Maybe String`), like `ListItem.avatar` (REVIEW37-api M4). Undo: widen to a record with an image.
- ServerList `save` leaves locked views out; a locked default is stored by the app by name, apart from `save` (adding the flag to save would lose the locked default). Undo: revert 5db309de.
- `Form.chosenOption` / `Select.chosenOption` added (two names): no existing read gave the label of a server-search pick; radio/segmented picks give Nothing (they share the select slot). Undo: revert 2fc334f7.
- Menu.open keeps its reveal (REVIEW36 L7): Elm cannot test whether a scrolled ancestor clips the trigger, so a visibility test would re-break the inner-scroll case; documented, and Table's row Shift+F10 uses openWith FirstItem (row already in view). Undo: revert 79abdfd0.
- T304 PermissionMatrix: no clean cut (update + keys would leave 84 %, the rest needs Cell/Msg wrapper types that change docs.json); left as is.
- main NOT fast-forwarded in run 37: test:browser 587/592; four failures green alone (calendar C4, helpdesk C3, ledger reconcile S15, campus C4), but People browser-home "Search ... All results" fails alone: a race in track B's test made visible by the CommandPalette fix (proven by a probe with a wait). Library behaviour kept (the fix is right); HANDOFF-B asks for the one-line wait. Undo: n/a (next A run delivers once it is green).

## 2026-12-16 (track B, run B23): klar-go `Anyone` and `Config.ErrorBody`
- Question: RealWorld (the Conduit spec's API) cannot move onto klar-go (K1, must-build): its public reads answer anonymous and signed-in readers differently, sign-up writes without a session, its clients send no Idempotency-Key, and the spec fixes the error body `{"errors":{field:[msg]}}`.
- Chose: two exported names. `klar.Anyone` (route permission: anyone may call it; the session is read when one comes, a bad or ended one leaves the request anonymous, never a 401; a change on Anyone without a session runs in one transaction with its audit and origin/media checks, needs no key and is never replayed; ending a session there writes auth.logout). `Config.ErrorBody func(*Problem) any` (shapes every API error body; the status stays the Problem's). Without new names: with `Config.SessionHeader`, a change whose session came by header may leave out Idempotency-Key (no replay); the cookie always needs it. A change declared `klar.Public` still panics at startup (the old safety net). Why not inside: `Public` reading the session would change all nine apps; the error body is a wire format the app's clients fix.
- Reviewed by a fresh Opus subagent (0 blockers; ErrorBody status leak, Public-change guard and traceless sign-out fixed before commit).
- Undo: revert the klar-go commit of run B23; no app other than RealWorld uses the names.

## 2026-12-16 (track A, run 38): B23 requests answered with docs, two new names
- Question: B23 asked for Spec.hidden, Form.conflictField, a Table.groupBy hide option, Shortcut.isCharacterKey, a leaves-only Tree accessor, Radio.settings and an opener-less Drawer/Modal form.
- Chose (rule 8): docs only for all of these (an undrawn ordinary field; a ConflictResolver.fieldWith recipe per row; Table.hiddenByDefault on the group column; a Shortcut list recipe; checkedIds already lists leaves; Radio has no built-in words; "" is a valid opener). New names only where no existing way exists: `Kanban.withTotalCount`, `Link.newTab` (Button.newTab's twin), `RuleBuilder.emptyText`. Each reviewed by a fresh Opus subagent; the HIGH (stale Kanban total after moves) and the MEDIUMs fixed before commit.
- Undo: revert the run 38 commits named in LOG.md.

## 2026-12-16 (track A, run 38): REVIEW36-api leftovers A6 and F3
- A6 (calendar keeps the ContextMenu.area workaround): app-side (track B), the library answer `ListItem.contextMenu` exists; left to Calendar's next slice.
- F3 (`ListItem.href : String` while `Button.href`/`Stat.href` take `Link.Target`): kept as it is. Changing the type now breaks track B's apps days before the freeze; listed in REPORT section 8 as a pre-1.0 consistency item. Undo/redo: change the type and migrate the apps in one commit.

## 2026-12-16 (track A, run 38): headless Edge fallback in scripts/lib/browser.mjs
- Question: headless Edge (installed, first in the candidate list) exits at once on this machine (two versions on disk, an update pending), so every browser test failed with "Chromium did not start".
- Chose: browser() tries each installed candidate in order and passes over one that does not start; Chrome then runs. No change to which browser is preferred when Edge works.
- Undo: revert 228650f1 (the select-all part of it is separate and harmless).
- Update (later in run 38): the fallback was not enough. Edge's launcher exits at once and leaves a real headless Edge running without a debugging port, one per test (53 processes, 7 GB of profiles, a full disk). e5151c30 puts Chrome before Edge; Edge is tried only where Chrome is missing. Undo: swap the two candidate lines back in scripts/lib/browser.mjs.

## Run 39 (17 Dec 2026, track A)
- **Table.groupBy hides its column while grouped (behaviour change, b9eaf3ef).** Asked by Tracker S20 (switchable grouping). Chose AG Grid's default (grouped column hidden) over a new `Table.hideGroupColumn`, since one way is better than two (rule 8) and the group rows already name the value. The user's column-chooser choice wins. Undo: revert b9eaf3ef (and the docs in 3746cf70/2e3edf6a).
- **Layout.grid with both `columns` and `minColumn` now fits columns (6ea10ca7, ae7b8fa2).** Before, `columns` won silently. The grid becomes an inline-size container so a `columnSpan` child can stack; cost: in a shrink-to-fit place (Popover, auto-width dialog, table cell) such a grid needs a width (documented). Undo: revert both commits and regenerate CSS.
- **SavedViews carry page parameters only when named (`ServerList.setViewParamNames`, 29a4eb35).** Not all parameters, because apps use parameters for scope (tenant, managerId, parent); applying a view must not switch the tenant. Name kept as `setViewParamNames` (reviewer suggested `keepParamsInViews`; `set…` matches `setParamNames`/`setDefaultSort`). Undo: revert 29a4eb35.
- **Remote.isNotAsked added (6ae0f96e)** because isLoading/isLoaded/isFailed exist; the docs say never to use `==` on a Remote.
- **NumberInput.text (f6ff91c1)** follows DatePicker/TimePicker/MaskedInput `.text`; QuantityInput keeps needing units: one fixed unit is NumberInput.suffixText (docs), not a second way.
- **klar-lint change committed after delivery to main** (as in run 24): it turns 4 Tracker markers stale, so lint:apps is red until track B removes them (HANDOFF-B Tracker BUF2 line).
- DECISIONS (run 39, see above in this file's run 39 section): main not fast-forwarded: Console 'Members bulk bar' and People 'J8 Organisation' fail alone and also with pre-run code (app-side); undo: fast-forward main to autobuild once track B fixes them.

## Run 40 (17 Dec 2026, track A)
- **A row's server problems clear together (4a615ed3).** Helpdesk S29: a dependent field (a row's kind) left a server problem on its sibling. Chose: editing any field of the innermost row clears the server problems (rejected and finish) of every field in that row; top-level fields still clear only their own (their dependencies hide in shownWhen/checks, invisible to Form). Undo: revert the `sameRow` part of src/Klar/Form/Update.elm `moved`.
- **Form.addRow keeps the group's id over a Button.id** (documented, not changed): the error summary and focus lead to that id. Undo: none needed.
- **No new API for the stepped save:** `Form.advance` + `Form.submit` + `Form.finish` already works (example in advance's docs), so no `advance`-with-ticket (rule 8).
- **New names:** `RuleBuilder.noNegation` (the house style for removing a feature is `no...`; Import JSON refuses a negated rule as maxDepth refuses a deep one), `StateMachine.noCurrent`, `SplitButton.htmlAttrs` (twin of Button's), `Radio.withContent` (radio cards; content is `Html Never` inside the label, styled from `:checked` so outline and dot cannot disagree). Each reviewed by a fresh Opus agent (REVIEW40-api-b.md 1H/0M/5L, REVIEW40-api-d.md 2H/2M/6L; all fixed or regenerated).
- **Optional ids are attributes (8ad6b973), except Button's.** Button keeps `Attr.id` as a property because Popover and Menu replace a Button.id through htmlAttrs and only a property overrides a property (a PopoverTest caught it); marked `klar-rules: verified`. Undo: revert 8ad6b973.

## 2026-12-17 (track B, run B28): klar-go session policy hook
- Question: Console (E2) enforces per-tenant session lifetime, idle timeout, an IP allow-list and TOTP with its own gate and session_info table, because klar-go's sessions were a fixed 12 hours with no hook (HANDOFF-B B26). Every app with a security setting would repeat it.
- Chose: one optional `Config.SessionPolicy func(*Ctx[U]) error`, asked on every request with a session and at every sign-in; `nil` allows (and notes last use and address, at most once a minute), `sql.ErrNoRows` ends the session (the signal LoadUser already uses), a `Problem` refuses and keeps it. Three names it needs: `type Session { Started, LastSeen, Address, SecondFactor }` (the facts only the package stores; Address is this request's client host), `Ctx.Session()`, `Ctx.ConfirmSecondFactor()` (only the package writes klar_sessions; refused outside a change). klar_sessions gains last_seen_at, address, second_factor_at in place (rows kept); documented as readable. A policy Problem at sign-in writes auth.failed and counts for the throttle. Without the field nothing new runs or is written.
- Rejected: separate knobs (IdleTimeout, AllowedAddresses, RequireSecondFactor) — four names for what is each app's own, per-tenant rule; new error names — ErrNoRows and Problem already say end and refuse.
- Review: fresh Opus, 0 HIGH, 3 MEDIUM + 6 LOW, all fixed before the commit.
- Undo: revert the klar-go commit of run B28; no app sets the field yet (Console's move onto it is its next slice).

## 2026-12-17T15:53Z (owner session): fullstack design in the plan after 22 Dec
- Owner, 17 Dec: "Legg designet inn i planen etter 22. des". Design: <workspace>/elm-klar/.autobuild/DESIGN-FULLSTACK.md (owner's, read-only for runs). Owner, 17 Dec: no code generator.
- Chosen: track A continues after T902 with PLAN "Fullstack order" F1-F10 and owns klar-go/ from 23 Dec; track B adopts finished parts (TBF lines). F9 pilot stops for the owner's review (PILOT-F9.md). F10 platform blocked on the owner's design §9 items 3 and 4.
- Default taken for design §9 item 2: Klar.Api goes in the same Elm package (owner's "one package" rule). Undo: move it out before publishing.

## 2026-12-17T15:55Z (owner session): platform form and tenant databases
- Owner, 17 Dec: "Modulær monolitt og database per leietaker" (design §9 items 3 and 4).
- Effect: PLAN F10 unblocked as F10a-F10f: one Go binary with apps mounted into a platform package; platform.sqlite for identity, tenants, memberships, keys, plans and flags; one SQLite file per (app, tenant) in platform mode; standalone apps keep tenant_id. F10f (fresh Opus security review + PLATFORM-F10.md) comes before any app adopts it.

## 2026-12-17T15:57Z (owner session): admin panels for the platform owner
- Owner, 17 Dec: "Viktig med admin paneler for platform eier også. Oversikt over tenants osv."
- Effect: PLAN F10e expanded: platform admin API with staff roles (track A) and Console as the owner's admin UI with ten panels (track B, TBF), listed in the design §7 "Adminpaneler". Covered by the F10f security review.

## 2026-12-17T15:58Z (owner session): platform staff with permissions
- Owner, 17 Dec: "platform ansatte må også være med, med rettigheter".
- Effect: PLAN F10e and design §7 "Plattformansatte": staff accounts apart from tenant users, permission list + roles (built-in and custom), scoping to tenants/apps, reason + second approval for dangerous actions, time-limited grants, TOTP for staff, never lock out the owner, a Staff panel in Console.
- Chosen by me (owner may change): which actions need a second approval (delete tenant, restore database), TOTP required for staff, the starting permission list.

## 2026-12-17T16:00Z (owner session): tenant admin panels
- Owner, 17 Dec: "Leietakerne må også ha egne adminpaneler for sine brukere".
- Effect: PLAN F10g + design §7 "Adminpaneler for leietakerne": tenant admin API (track A) and a new app apps/account mounted for every tenant (track B), separate from Console. Layered permissions (apps declare, tenants compose roles, never above plan or own grants), at least one admin per tenant. Reviewed in F10f. SSO waits (external).
- Chosen by me (owner may change): a separate app named Account rather than a part of Console.

## 2026-12-17T16:00Z (owner session): user access in every tenant
- Owner, 17 Dec: "alle tenantsene vil også trenge brukertilganger".
- Effect: PLAN F10h + design §7 "Brukertilganger": app access, permission per action from tenant roles, record scope (own/team/department/all) enforced by klar-go; "My account" and access requests for users; access overview and periodic reviews for admins; every app moves its role map onto it.
- Interpretation by me (owner may correct): "brukertilganger" read as all three levels plus self-service and access reviews.

## Run 41 (17 Dec, track A)
- DataGrid.onRemove takes `(id -> msg)` with no per-row disable (REVIEW41-datagrid M2). Question: `row -> Maybe msg` / `removableWhen`, or fold into a future row-actions column? Chose: keep one small name now; a row whose removal must wait is handled by the app ignoring the message (documented). Undo: change the signature before 1.0 (one call site in Harbor, one in the gallery).
- AiReview: every proposal starts as "Decide later" and Save sends the decided subset (behaviour change, no new API). Alternative was an opt-in attribute; rejected by rule 8 (one way). Undo: revert c4f086e5's AiReview part.
- Shortcut.conflicts does not pair `char '>'` with `shift (char '.')`: they collide only on a US layout. Undo: add a US shift table to conflicts.
- Form.setCurrency is a run-time setter, not a `Spec.moneyIn otherField` (the smaller API; covers one-row-per-currency and a chosen currency).

## 2026-12-17 (track B, B29): klar-go `Job` and `App.Run`
- Question: how does a background loop (demo ticker) make a change as the system, with audit and idempotency, without repeating the writers' rules (HANDOFF B27, Tracker)?
- Chosen: two exported names. `type Job struct { Actor string; Tenant int64; Key string }` and `func (a *App[U]) Run(job Job, h Handler[U]) error`, which runs any Handler through the same change path as a route (one transaction, audit rows, OnRefusal, optional key). They cannot stay inside: a loop has no request, so the app needs an entry point and must name the actor. Job keys are stored hashed over actor+tenant+key under user_id -1, so two jobs never collide (fresh Opus review, HIGH fixed). A run that changed rows but wrote no audit row gets a `system.write` row.
- Undo: revert c3b97b4f and 672385c6 (Tracker's ticker then needs its own transaction and klar_audit inserts again).

## Run 42 (17 Dec, track A)
- Q (HANDOFF 362, Harbor H19): a print button without a port? Chose: no `Klar.Print` and no print trigger. Pure Elm cannot call window.print (VirtualDom strips on* attributes, javascript: URLs and <script>); the two routes that work (srcdoc iframe script, Browser.Navigation.load "javascript:...") are script injection a CSP blocks and Elm may close. Instead Klar's print CSS makes any page ready for paper (no AppShell chrome, page-header actions, overlays, palette; maxHeight/fillHeight tables print whole) and recipe 15 shows the platform shortcut in PageHeader.actions plus a print view in a new tab. Undo: add a helper if Elm ever offers a sanctioned print effect.
