# Klar capability sheet for the ten applications

Written 14 Dec 2026 00:40 from the tree `elm-klar-auto-b` (branch `autobuild-b`, head
`ccb5eed`): `elm.json` (exposed-modules), `AI.md`, `apps/AGENTS.md`, `website/RECIPES.md`,
`website/HTTP.md`, `website/GRID.md`, `website/TIMEGRID.md`, every `ai/modules/Klar.*.md`
that is not an icon category, `.autobuild/HANDOFF-B.md`, `.autobuild/DECISIONS.md` and the
apps' `FINDINGS.md`.

How to use it. A planner picks modules and quotes names from here. A building lane still
opens `ai/modules/Klar.<Name>.md` for each module it uses and reads the "Signatures" block
before writing a call: this sheet lists names, not full signatures. Where this sheet says
"check the doc", the detail was not read closely enough to quote. Every name below was
copied from a Signatures block of this tree. If a name here does not compile, the module
doc wins; record the difference in the app's FINDINGS.md.

Counts: 157 exposed modules = 141 non-icon modules (listed in section 2, `Klar.Icon`
included; `Klar.PinInput`, `Klar.Indicator` and `Klar.ShowMore` arrived after the first
writing and were added from their docs) + 16 icon library modules (`Klar.Icon.Library`, `Klar.Icon.Arrows`, `.Business`,
`.Calendar`, `.Communication`, `.Data`, `.Developer`, `.Devices`, `.Documents`, `.Editor`,
`.Interface`, `.Logistics`, `.Media`, `.Nature`, `.People`, `.Science`).

Contents: 1 rules for every app; 2 modules by purpose (2.1 to 2.22); 3 names that do not
exist; 4 known limits and open decisions; 5 screen type to modules.

---

## 1. Rules every application must follow

Sources: `AI.md`, `apps/AGENTS.md`, `website/RECIPES.md` ("Common to all recipes").

### 1.1 Stack and boundaries (apps/AGENTS.md)

- Elm client, Go `net/http` server, SQLite. Node is build and test tooling only, never a
  server. Each app runs on its own.
- Import only exposed `Klar.*` modules. Never `Klar.Internal.*`. Do not copy library code.
- Do not fix the library from an app. Friction goes to the app's `FINDINGS.md` (what,
  where, workaround) and, when the library should change, to `.autobuild/HANDOFF-B.md`.
- No CSS, class names, `style` strings or copied components in app code. Layout is
  `Klar.Layout`, text is `Klar.Text`, colour is a `Theme.Tone` or one of the ten themes.
- Where Klar lacks something: write `-- KLAR GAP: ...` at the place and build the best
  honest version from public modules. Do not change user input silently.
- Klar sends no requests and has no ports. Persistence, credentials, authorization, HTTP,
  timers and any port live in the application.

### 1.2 Settings, language, zone, theme

- One `settings : Settings.Settings` in the model. `Klar.stylesheetFor model.settings`
  once in the view (it draws the theme and mode).
- Build it with `Settings.default |> Settings.withLocale .. |> Settings.withZone ..
  |> Settings.withNow .. |> Settings.withPlatform .. |> Settings.withDensity ..
  |> Settings.withTheme .. |> Settings.withMode ..`. Keep `withNow` fresh with
  `Time.every 60000` (ApprovalFlow "Overdue", relative times and "today" depend on it).
- Pass `X.settings model.settings` to EVERY component that has that attribute. A component
  without it silently stays English and writes times as UTC. There is no per-component
  `locale` attribute.
- The app's own text: `Locale.pick (Settings.locale model.settings) { nb = "Lagre", en = "Save" }`.
  Only `Locale.en` and `Locale.nb` exist.
- `Time.here` has no daylight-saving changes. For TimeGrid, audit logs and histories that
  cross a clock change, have the Go page put the zone's offsets in the flags and build the
  zone with `Time.customZone` (see `Settings.withZone` and the TimeGrid doc).
- The app persists language, mode and density itself (server field or localStorage port).
  See 4.1 for the encoder that is on its way.

### 1.3 Stateful components, ids

- A stateful component has `State`, `Msg`, `init`, `update`, `view`. State lives in the
  model; map its `Cmd` with `Cmd.map`. There are no out-messages: read the value before
  and after `update` and compare (`Table.query`, `Select.value`, `TimeGrid.change`,
  `Kanban.move`, `SavedViews.revision`, `Tree.loadRequests`, `WorkQueue.selected`).
- The string given to `init` is a DOM id, unique on the page. Keep DOM ids and table
  column ids as named values (`Table.columnId "total"`).
- Domain ids are the app's own types, with one `Klar.Ids` per type: `Ids.make`,
  `Ids.list`, `Ids.string`, `Ids.int`, `Ids.map`.
- View-only components take attributes and content:
  `Button.view [ Button.primary, Button.onClick Save ] "Save"`. The last repeated
  attribute wins, except state flags, which add up.

### 1.4 Remote data

- Backend data is a `Remote a`. Start a request with `Remote.refresh old`, finish with
  `Remote.settle old result` (or `Remote.refreshWith old result at`). Do not use
  `Remote.fromResult` over data that is refreshed, and keep no separate loading flag.
- For a NEW question (another record, another period) set `Remote.Loading`, not `refresh`.
- Map transport failures to `Remote.Problem` once, at the API boundary
  (`Remote.problem Remote.network`, `.timeout`, `.server`, `.notFound`, `.forbidden`,
  `.unauthorized`, `.validation`, `.conflict`, `.tooManyRequests`, `.unknown`).
- Correlate every reply with a ticket, a generation counter or the record id; drop late ones.
- A `case` of your own on a `Remote` needs a branch for `Kept` (or use `Remote.toMaybe`).
- Every screen must be right in all states: not asked, loading, failed (with retry), empty,
  loaded, refreshing, old data. Components draw these when given the `Remote` and an
  `onRetry`. A retry region needs a stable id so focus can return (`Klar.focus id NoOp`).
- A page's `h1` stays outside remote content (`PageHeader.title` or `Text.title`), so it
  exists while loading and after a failure. Card and form-section titles are `h2`.

### 1.5 Overlays, focus, shortcuts

- Every overlay (`Modal`, `Drawer`, `ConfirmDialog`, `Toast`, `CommandPalette`,
  `ShortcutHelp`, `LeaveGuard`) goes to ONE `AppShell.overlays` (or `Overlay.host`), also
  while closed.
- An opener needs an id (`Button.id "new-order"`) and that id is passed to `open` so focus
  returns. A table row opens with `Drawer.open ""` (focus returns to the row).
- `setInitialFocus` for a field inside a dialog, drawer or popover.
- Do not write popup positioning, click-away layers, focus traps, scrolling, date
  arithmetic or keyboard infrastructure. Page focus is `Klar.focus id NoOp`.
- Global shortcuts need BOTH `Shortcut.listen` (through `AppShell.shortcuts` or the
  `attributes` of `Overlay.host`) and `Shortcut.subscription`.
- A handler whose decoder is `Decode.oneOf` must be wrapped:
  `Decode.succeed () |> Decode.andThen (\_ -> Decode.oneOf [ ... ])`.

### 1.6 Forms

- Record forms: declare with `Klar.Form.Spec`, keep one `Form.State`, save with
  `Form.submit` (returns `{ state, cmd, request : Maybe { ticket, values } }`) and
  `Form.finish ticket result`. Draw the save state with
  `Submission.view [ .. ] (Form.submission model.form)` and the problems with `Form.summary`.
  No second save status.
- Map the server's answer as in the table in section 2.5 (422 to `Submission.Rejected`,
  409 to `Remote.conflict`, the rest to `Submission.Failed`). `Spec.serverKey "email"`
  maps a backend field name; unmatched problems stay in the summary.
- Send the record's version with a save; on 409 load the latest and show a
  `ConflictResolver`. Never overwrite the draft.
- Wizard: draw the step's fields inside `Form.stepBody`.
- Hand-wired forms (sign-in): `Form.Layout` + `Form.Submission`; a `Submission.view` needs
  a `FormLayout.errorSummary` beside it.
- Sign-in: use ONE of `PasswordInput.onEnter` or the form's `FormLayout.onSubmit`, not
  both (both fire on Enter; HANDOFF-B item 1).

### 1.7 Tables on a server

- A server list with filters or saved views is `Klar.ServerList`. A bare server `Table`
  uses `Table.server { total = .. }` and compares `Table.query` before and after `update`.
- Do not add a debounce: the table waits 350 ms (`Table.searchDebounce`), `Select` 300 ms.
- In a server table read `Table.selection` (`Selected ids | AllMatching { except }`), not
  `Table.selectedIds`. With `ServerList` read `ServerList.target`. Cross-page bulk actions
  and exports are backend endpoints.

### 1.8 klar-lint (`npm run lint:apps`, `scripts/klar-lint.mjs`)

Findings in this tree, each naming its fix: `overlay-not-hosted`, `shortcut-without-listen`,
`style-on-klar-view` (a `style`/`class` passed to a Klar component),
`selected-ids-for-server-bulk`, `submission-without-summary`, `opener-without-id`,
`oneOf-handler`, `fromResult-drops-kept` (`Remote.fromResult` on refreshed data) and
`h1-inside-remote` (an `h1` inside `RemoteView.view`); `marker` reports a bad marker.
A finding that was read and found sound carries, on one of the three lines above it,
`-- klar-lint: verified <why it is sound>`; the reason is required and a marker with no
finding under it is an error. Track A has added warnings (`missing-settings`,
`table-without-aria-label`, `tabs-without-aria-label`) that arrive with the next merge:
plan to pass `settings` and `ariaLabel` everywhere now.

### 1.9 App frame

- `Browser.application` with `AppShell`. `AppShell.update` returns
  `( State page, Cmd Msg, Maybe Url.Url )`; the third part is the one place the app learns
  of a route change. `elm/url` is a direct dependency. Mount with `Elm.Main.init()`.
- Fragment routes start with `/` (`#/orders/10482`). Path routes (`/orders`) also work
  (Fleet and Tracker use them): the Go server must answer `index.html` for every non-API path.

---

## 2. Modules by purpose

Format of a short entry: purpose; names a plan would quote; NOT: what it cannot do or is
misused for; Suits: kinds of screen.

### 2.1 Start here and foundations

**Klar** (`import Klar`). The stylesheet and focus. `stylesheet`, `stylesheetFor`, `css`,
`focus : String -> msg -> Cmd msg`. NOT: holds no components.

**Klar.Settings**. One value for language, zone, now, keyboard platform, density, theme,
mode. `default`, `withLocale`, `withZone`, `withNow`, `withPlatform`, `withDensity`,
`withTheme`, `withMode`; readers `locale`, `zone`, `now`, `today`, `platform`, `density`,
`theme`, `mode`; `pc`, `mac`, `platformFromUserAgent`; `scope` (density and `lang` for a
page without the shell); `time`, `dateTime`, `toDate` to write a moment yourself.
NOT: no persistence in this tree (see 4.1); no custom colours; no RTL.
Suits: every app; a settings page with language, mode, density and theme pickers.

**Klar.Locale**. `en`, `nb`, `default`, `all`, `pick`, `name`, `toCode`, `fromCode`,
`thousandSeparator`, `decimalSeparator`, `firstDayOfWeek`, `monthLong`, `monthShort`,
`weekdayLong`, `weekdayShort`. NOT: only English and Norwegian Bokmål; it does not
translate the app's own strings (keep a typed copy module and use `pick`).

**Klar.Theme**. Ten themes: `klar`, `ocean`, `teal`, `indigo`, `violet`, `plum`, `slate`,
`graphite`, `sand`, `contrast`; `all`, `name`, `key`, `fromKey`; `Mode = Light | Dark |
System`, `modes`, `modeName`, `modeKey`, `modeFromKey`; `Tone = Neutral | Primary | Info |
Success | Warning | Danger`; `Size = Small | Medium | Large`; `Density = Compact | Normal |
Comfortable`. NOT: no way to define a brand colour or a custom theme. Each app should pick
a different theme so the ten apps do not look the same.

**Klar.Color**. A colour that is data (a team, a category): `rgb`, `hex`, `toHex`, `toRgb`.
Used by `Tag.color`, `Select.withColor`. NOT: for status meaning use a `Tone`.

**Klar.Layout**. `stack`, `row`, `grid`, `container`; `gap`, `padding`, `fill`, `grow`,
`width`, `fillRest`, `maxWidth`, `maxHeight`, `scroll`; `alignStart/Center/End/Stretch/
Baseline`, `justifyCenter/End/Between`, `wrap`; `columns`, `minColumn`, `columnSpan`;
`id`, `ariaLabel`; `spacer`, `divider`, `dividerLabelled`, `dividerVertical`.
NOT: no absolute positioning, no drag-to-arrange dashboard grid.
Suits: every page; dashboards are `Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]`.

**Klar.Card**. `view`, `title`, `headingLevel`, `subtitle`, `actions`, `footer`, `flush`,
`sunken`, `raised`, `accent`, `id`. Body of remote data: `RemoteView.view`.
NOT: do not put a `Chart` inside a clickable card.

**Klar.Text**. `title` (the h1), `heading`, `subheading`, `headingAt`, `overline`,
`figure`, `paragraph`, `paragraphWith`, `lead`, `text`, `secondary`, `muted`, `caption`,
`strong`, `truncated`, `mono`, `code`, `codeBlock`.

**Klar.Icon**. `view`, `labelled`, `sized`, `fromSvg`, `custom`, `all`, plus about 200
common icons as values (`Icon.list`, `Icon.layers` ...). The rest are in `Klar.Icon.*`.
NOT: do not guess names (`Icon.landmark` and `Icon.listChecks` do not exist): grep
`ai/modules/Klar.Icon*.md` for the name first.

### 2.2 Actions

**Klar.Button**. `view`, `iconOnly`; `primary`, `secondary`, `ghost`, `link`, `danger`;
`small`, `large`, `size`, `block`; `icon`, `iconRight`, `loading`; `onClick`, `submit`,
`href`, `newTab`, `disabled`, `ariaDisabled`; `id`, `title`, `ariaLabel`, `pressed`,
`expanded`, `settings`, `htmlAttrs`. Use `ariaDisabled` (not `disabled`) on a button that
must keep focus while a request runs.

**Klar.Menu**. Dropdown from a button. `init`, `update`, `view`, `isOpen`, `open`, `close`,
`triggerId`; items `item`, `checkItem`, `radioItem`, `submenu`, `separator`, `heading`,
`withIcon`, `withShortcut`, `withHint`, `danger`, `disabledItem`; attributes `items`,
`label`, `kebab`, `trigger`, `alignEnd`, `settings`. NOT: an item has no `href`; a menu
entry that navigates sends an app message. Suits: user menu, row "more", view options.

**Klar.Menubar**. File/Edit/View row. `init`, `update`, `view`, `menu`, `menus`,
`ariaLabel`, `isOpen`, `close`, `triggerId`. Suits: editors and designers (Tracker plans it).

**Klar.ButtonGroup** (`view`, `size`, `disabled`), **Klar.ToggleGroup** (`single`,
`multiple`, `option`, `iconOption`, `withIcon`, `disabledOption`, field attributes),
**Klar.SplitButton** (`init`, `update`, `view` with `{ label, onClick, items }`, `primary`,
`loading`, `menuLabel`, `mainId`, `triggerId`).

**Klar.Link**. `view`, targets `internal`, `external`, `download`; `current`, `disabled`,
`inline`, `standalone`, `truncate`, `icon`, `id`, `onClick`. Use for every navigation.

**Klar.Kbd**. Key caps: `view`, `key`, `toString`, `small`, `inline`, `settings`.

### 2.3 Status and feedback

**Klar.Badge**. `view`, `status`, `count`; `tone`, `solid`, `outline`, `dot`, `icon`,
`size`, `max`. Read-only state. **Klar.Tag**. Removable chip: `view`, `tone`, `color`,
`outline`, `size`, `icon`, `onRemove`, `removeId`, `removeLabel`, `nextFocus`.

**Klar.Alert**. `view`, `viewWith`, `stale`; `tone`, `title`, `icon`, `actions`,
`onDismiss`, `banner`, `compact`, `polite`, `id`. `Alert.stale [] ReloadAll (Remote.staleIn
"Orders" model.orders ++ ...)` once per dashboard page.

**Klar.Spinner** (`view`, `panel`), **Klar.Skeleton** (`line`, `lines`, `block`, `circle`),
**Klar.Progress** (`view`, `ring`, `value`, `outOf`, `indeterminate`, `label`, `showValue`,
`valueText`, `tone`, `size`, `striped`, `segments`). For a `Remote`, use the component's
own remote API or `RemoteView`, not a hand-drawn spinner.

**Klar.EmptyState** (`view`, `icon`, `title`, `description`, `actions`, `compact`,
`headingLevel`) and **Klar.ErrorState** (`view attrs problem`, `onRetry`, `actions`,
`compact`, `polite`). Most components take `emptyState : List (EmptyState.Attribute msg)`.

**Klar.NotificationCenter**. A durable inbox, view-only: `view attrs { label, ids, items :
Remote (List (Notification id)) }`, `notification` (fields: check the doc), `unreadOnly`,
`onOpen`, `onRead`, `onDismiss`, `onReadAll`, `onLoadMore`, `onRetry`, `id`.
NOT: no push, no polling, no bell button or popover of its own: the app fetches (poll with
recipe 7), stores read state on the server and places the list in a `Drawer` or `Popover`.

**Klar.Indicator** (2.17) pins a count or a dot to the corner of another element (the
bell with unread notifications). **Klar.StatusPage** (2.14) covers whole-page results
(404, 403, 500).

### 2.4 Data and utilities

**Klar.Remote** (heavy).
- `type Remote a = NotAsked | Loading | Loaded a | Failed Problem | Kept (Kept a)`.
- Life cycle: `refresh`, `settle`, `refreshWith`; never `fromResult` over kept data.
- Read: `map`, `map2`, `toMaybe`, `withDefault`, `isLoading`, `isLoaded`, `isFailed`,
  `isRefreshing`, `isStale`, `staleProblem`, `loadedAt`, `staleIn`.
- Problems: `problem kind`, `withTitle`, `withDetail`, `withCode`, `isRetryable`, `title`,
  `detail`, `code`, `kind`; kinds `network`, `timeout`, `server`, `notFound`, `forbidden`,
  `unauthorized`, `validation`, `conflict`, `tooManyRequests`, `unknown`.
- `Remote.refresh` of a `Failed` keeps the failure (button busy) instead of a skeleton.
- 401 handling: compare `Remote.kind problem == Remote.unauthorized` in the app's reply
  handler BEFORE handing the result to a component, and go to sign-in.
- NOT: it does not describe a session (sign-in/out are app states), and it sends nothing.

**Klar.RemoteView**. Body of a card, dialog or drawer for one remote value:
`view attrs remote (\a -> [ .. ])` returns a `List (Html msg)`; `onRetry`, `id`,
`loadingLabel`, `skeleton`, `emptyState`, `settings`. NOT: no heading inside it; not for a
table or list (those take a `Remote` themselves). Suits: every detail page and drawer.

**Klar.Search**. Client-side matching, accent- and case-insensitive, ranked: `filter`,
`filterBy`, `rank`, `score`, `matches`, `highlight`, `prepare`, `prepareMany`, `query`,
`scorePrepared`, `normalize`. NOT: not a server search; a 10 000+ row search is SQL.
Suits: filtering a loaded list, highlighting matches in palette or list results.

**Klar.Format**. `int`, `decimal`, `decimalUpTo`, `percent`, `abbreviated`, `signed`,
`currency`, `plural`, `bytes`, `duration` (takes milliseconds), `date`, `dateShort`,
`dateLong`, `time`, `dateTime`, `iso8601`, `relative`. Argument order: check the doc.
NOT: `iso8601` is removed on track A (4.1): do not use it in new code.

**Klar.Shortcut**. `shortcut`, `inInputs`, `repeats`, `conflicts`; keys `char`, `function`,
`escape`, `enter`, `mod`, `alt`, `shift`, `sequence` (two-key sequences such as g then o; keys typed within one frame work),
arrows and others; wiring `init`, `update : List (Shortcut msg) -> Msg -> State ->
( State, Maybe msg )`, `listen`, `subscription`. Pair with `ShortcutHelp` and `Kbd`.

**Klar.Ids**. `make`, `list`, `string`, `int`, `map`, `toKey`, `fromKey`. One per id type.

### 2.5 Forms

**Klar.Form.Spec** (heavy). The declaration, a constant at the top of the file.
- Shape: `Spec.define "customer" Fields Values |> Spec.with (Spec.text "Name" |>
  Spec.required |> Spec.serverKey "name") |> ... |> Spec.build`. `Fields` (handles) and
  `Values` (the produced record) are filled by position.
- Kinds: `text`, `number`, `choice ids`, `choices ids`, `toggle`, `date`, `time`,
  `dateTime`, `dateRange`, `money currency`, `masked mask`, `quantity ids`, `tags`,
  `files`, `conditions label ruleFields` (a `Rule`), `rows { label, item } subForm`
  (a repeating group: invoice lines, contacts).
- Rules: `required` (turns `Maybe a` into `a`), `atLeast`, `atMost`, `one`, `rule pred
  message`, `rules [ Validate... ]`, `range`, `whole`, `minDate`, `maxDate`, `minMoney`,
  `maxMoney`, `hint`, `serverKey`, `withMessage`.
- Structure: `step key "Title"` (wizard), `check` (rule over several fields or rows),
  `checkFields`, `shownWhen`, `requiredWhen`.
- NOT: it is never stored in the model or a message.

**Klar.Form** (heavy). Using the declaration.
- State: `init form`, `update form msg state`, `set`, `setOption` (a select's label before
  options load), `get`, `query` (server-search text of a select field), `rawFiles`,
  `rowFields`, `fillRows` (load a record's rows), `toValues`, `isDirty`, `markClean`, `revert`.
- Saving: `submit locale form state`, `finish ticket result form state`, `submission`.
- Problems and focus: `problems`, `hasProblems`, `outside` (problems from parts kept
  outside the form), `problem`, `problemInRow`, `rejected` (server problems with their
  step), `reveal`, `focus`, `domId`, `goToProblem`.
- Server check while typing ("name is taken"): `awaiting`, `answered`.
- Steps: `currentStep`, `attempted`, `advance` (returns `{ state, cmd, submit : Maybe
  values }`), `back`, `goTo`; draw with `stepper` and `stepBody`.
- Drawing: `bind locale FormMsg form state` gives a `View`; then one call per field:
  `textInput`, `textArea`, `markdownEditor`, `numberInput`, `select` (takes `Remote (List
  (Select.Option id))`), `multiSelect`, `radio`, `segmented`, `slider`, `switch`,
  `checkbox`, `datePicker`, `timePicker`, `dateTimePicker`, `dateRangePicker`,
  `moneyInput`, `maskedInput`, `quantityInput`, `tagInput`, `fileDrop`, `ruleBuilder`;
  rows: `addRow`, `removeRow`, `moveRowUp`, `moveRowDown`; `summary`.
- Own control: `edit`, `left`, `problemText`.
- Bound pickers: `autocomplete`, `treeSelect`, `multiTreeSelect`, `transfer` (each takes the
  options as a `Remote`) and `recurrencePicker view field startDate attrs` with the field
  `Spec.recurrence` (a `Maybe Recurrence.Rule`; an end before the start is the app's
  `Spec.checkFields`).
- NOT: no built-in binding for `Cascader`, `CheckboxGroup`, `PasswordInput` or `DataGrid`:
  keep those states beside the form, report their problems with `Form.outside` (or wire
  them with `edit` / `left`; check the doc, section "Your own control").
- NOT: a wizard's last `advance` gives values but no ticket, so `Form.finish` does not
  apply there: keep a `FormLayout.Status` for it and use `Form.rejected` on a 422 (recipe 5).
- NOT: `Form.submit` does not send; a double submit is the app's to ignore.
- Suits: create/edit pages and drawers, wizards with a review step, forms with line items.

**Klar.Form.Submission** (heavy). The save life cycle.
- `init`, `update`, `begin` (hand-wired forms), `finish`, `edited`, `reset`, `status`,
  `problems`, `view : List (Form.Layout.Attribute msg) -> State -> Html msg`.
- `type Error = Rejected (List Problem) | Failed Remote.Problem`; `Problem = { field, message }`.
- Server outcome to `finish`: 200/201 `Ok "Saved"`; 400/422 with fields `Err (Rejected
  [ { field = "email", message = ".." } ])`; 422 without keys `Rejected [ { field = "", .. } ]`;
  409 `Err (Failed (Remote.problem Remote.conflict))` (no "Try again"); network, timeout,
  5xx, 429 `Failed` with `Remote.network` / `timeout` / `server` / `tooManyRequests` (with
  "Try again" when `FormLayout.onRetry` is given, draft kept); 401/403 `Remote.unauthorized`
  / `Remote.forbidden`.
- Tickets reject duplicate and older replies inside one state; the app still correlates
  with the record when it replaces the state with a new `init`.

**Klar.Form.Check**. Tests only: `roundTrip`, `lostIds`, `failingWhenHidden`. Each app
should have one `elm-test` file calling `Check.roundTrip` per form (catches two swapped
fields of the same type).

**Klar.Form.Layout** (alias it `FormLayout`). The frame: `view`, `section`, `grid`,
`fullRow`, `actions`, `stickyActions`, `requiredNote`, `errorSummary`, `focusSummary`,
`status`, `focusStatus`, `unsavedChanges`, `unsavedFlag`; `type Status = Idle | Submitting
| Succeeded String | Failed Remote.Problem`; attributes `id`, `ariaLabel`, `onSubmit`,
`stacked`, `settings`, `labels`, `onFocusField`, `onRetry`, `onDismiss`, `onSave`,
`onDiscard`, `saving`, `sticky`.

**Klar.Field**. Wrapper for a custom control: `view`, `viewWithAside`, `viewGroup`,
`empty`, `setId`, `setLabel`, `setHint`, `setError`, `setRequired`, `controlAttributes`.
Only for a control Klar does not have.

**Klar.Validate**. Text validators for `Spec.rules` or hand-wired forms: `required`,
`minLength`, `maxLength`, `email`, `phone`, `norwegianPhone`, `integerBetween`, `sameAs`,
`digits`, `url`, `oneOf`, `date`, `notInFuture`, `all`, `when`, `withMessage`, `custom`,
`customWith`; `run`, `firstError`, `collect`, `errorFor`, `parseDate`.

### 2.6 Inputs

All inputs share the field attributes `label`, `labelHidden`, `hint`, `error`,
`errorMaybe`, `required`, `optionalText`, and most have `disabled`, `readOnly`, `size`,
`settings`. Stateless ones take `value` + `onInput`; stateful ones have `init id`,
`update`, `view`, `value`.

- **Klar.TextInput** (stateless). `value`, `onInput`, `onEnter`, `onBlur`, `email`, `tel`,
  `url`, `search`, `verbatim`, `prefixIcon`, `prefixText`, `suffixText`, `clearable`,
  `maxLength`, `autofocus`, `autocomplete`, `inputMode`, `id`. `TextInput.search` filters
  a loaded list at every keystroke; `TextInput.readOnly True` is the "copy this link" field.
- **Klar.TextArea** (stateless). `rows`, `minRows`, `maxRows`, `noResize`, `maxLength`,
  `onCtrlEnter`.
- **Klar.NumberInput** (stateful). `value : State -> Maybe Float`, `setValue`,
  `setLimits`, `min`, `max`, `step`, `noSteppers`, `decimals`, `grouped`, `prefixText`,
  `suffixText`, `alignRight`, `parse`. Norwegian `10.000` is refused as unclear with a
  message that says how to write it (DECISIONS run 2); tests must type `10 000` or `10000`.
- **Klar.PasswordInput** (stateful). `value`, `onEnter`, `currentPassword`, `newPassword`,
  `strengthMeter`, `strength`, `reveal`, `hide`. Sign-in screens only.
- **Klar.SearchInput** (stateful, debounced). `committed`, `isPending`, `debounce`,
  `shortcut`, `busy`, `setValue`, `clear`. For a server search outside a `Table`.
- **Klar.TagInput** (stateful). Free words: `values`, `setValues`, `delimiters`, `maxTags`,
  `validate`. For tags from a fixed list use `MultiSelect`.
- **Klar.FileDrop** (stateful). `values`, `rawFiles`, `rejected`, `accept`, `maxSize`,
  `maxFiles`, `multiple`, `compact`, `problemText`. Hands over `File`s; uploads are the app's.
- **Klar.InlineEdit** (stateful). Click-to-edit one text with its own save: `init id
  text`, `pending`, `saved`, `failed`, `validate`, `maxLength`, `multiline`, `emptyText`.
  Attributes `number`, `date` and `choice options` edit a number, a date or a choice in
  place (with `required`, `min`, `max`); confirming an untouched value saves nothing.
  Suits a title on a detail page.
- **Klar.Checkbox**, **Klar.Switch** (stateless: `checked`, `onCheck`; Switch has
  `loading`, `controlAtEnd`; Checkbox has `indeterminate`). Switch = takes effect at once.
- **Klar.CheckboxGroup**, **Klar.Radio**, **Klar.SegmentedControl** (stateless:
  `option`/`options`, `withDescription`, `selected`, `onChange`, `horizontal`;
  CheckboxGroup adds `selectAll`; SegmentedControl adds `iconOption`, `fullWidth`).
- **Klar.Slider**. `view`, `viewRange`, `min`, `max`, `step`, `value`, `onInput`,
  `onCommit`, `range`, `onRangeInput`, `onRangeCommit`, `unit`, `ticks`, `marks`.
- **Klar.MaskedInput** (stateful). `init id mask`; masks `iban`,
  `norwegianOrganisationNumber`, `norwegianBankAccount`, `norwegianPostalCode`,
  `postalCode`, `phone`, `ean13`, `pattern`, `swedishOrganisationNumber`,
  `danishCvrNumber`, `finnishBusinessId`; `value`, `isComplete`, `isValid`. Check digits
  are verified, so seed data must hold valid numbers.
- **Klar.PinInput** (stateful). A one-time code or PIN in a row of boxes, one character
  each: `init id` (the id of the first box), `update`, `view Msg attrs state`; in `init`
  `setLength n` (1 to 12, default 6) and `setKind` with `digits` (default) or
  `alphanumeric`; `value` (`Nothing` until every box is filled, then `Just` the code),
  `isComplete`, `setValue`, `clear`; attributes `masked` (dots, for a PIN known by
  heart), `name`, `size`, `disabled`, `readOnly`, `settings` and the field attributes.
  Focus moves from box to box, a pasted code fills all boxes (spaces and hyphens
  dropped), the phone offers the code from a text message. To act when the code is
  complete, compare `value` before and after `update`; after a wrong code `clear`, then
  `Klar.focus` with the id. Enter is left to the page.
  NOT: not a password field (`PasswordInput`) and not an identifier with groups or a
  check digit (`MaskedInput`); a character or paste it does not take is refused whole,
  never filtered; no `Form` binding in the docs (keep the state beside the form); it
  does not verify or resend a code, the app and the server do.
  Suits: the second step of a sign-in, confirming an email address or a phone number, a
  delivery code read out by a recipient, a four-digit PIN at a kiosk or room display.
- **Klar.QuantityInput** (stateful). Number + the app's unit type: `unit`, `init`,
  `setUnit`, `value`, `between`, `atLeast`, `atMost`, `limits`. Fixed unit: use
  `NumberInput.suffixText`.

**Klar.Money** (heavy). Exact amounts: whole minor units + currency, no `Float`.
- Make and read: `fromMinor currency int` (a `Maybe`), `fromMajorAndMinor`, `zero`,
  `toMinor`, `currencyOf`.
- Currencies: `nok`, `sek`, `dkk`, `isk`, `eur`, `usd`, `gbp`, `chf`, `jpy`, `cad`, `aud`,
  `cny`; any ISO 4217 code with `currency "KWD"` (a `Maybe`); `currencyCode`, `decimals`,
  `symbol`, `isActive`, `allCurrencies`.
- Arithmetic returns `Result Problem Money`: `add`, `subtract`, `sum currency list`,
  `totals` (one total per currency), `multiply`, `percentOf`, `fraction`, `convert
  { numerator, denominator } target`, `allocate` (split by ratios without losing a minor
  unit), `split`; `negate`, `abs`; `compare`, `isZero`, `isPositive`, `isNegative`.
- Text: `parse`, `parseRounded`, `toString`, `toSymbolString`, `toAmountString`,
  `toDecimalString`, `fromDecimalString`, `toFloat`, `problemText`.
- JSON: `minorDecoder currency`, `decimalDecoder currency`, `encodeMinor`, `encodeDecimal`.
  For rows that carry their own currency code, decode the code first, then `Decode.andThen`
  with `minorDecoder` into a `Money` field; `Table.money` then sorts, sums and exports it.
- NOT: adding two currencies is an `Err`, by design; no exchange-rate source; rounding is
  half away from zero and only in functions that say so; `toFloat` is for charts only.
- Suits: Ledger everywhere, Console billing, Fleet costs, People salaries.

**Klar.MoneyInput** (heavy, stateful). `init id currency`, `update`, `view`, `value :
State -> Maybe Money`, `text`, `problem`, `setValue`, `currencyOf`, `setCurrency`,
`setLimits`, `touch`, `isValid`, `isTouched`; attributes `min`, `max`, `allowNegative`,
`alignRight`, `placeholder`. The currency code is always shown at the end of the field.
NOT: one currency per field and no built-in currency picker (pair a `Select` of
`Money.allCurrencies` with `setCurrency`); negative amounts need `allowNegative`.

### 2.7 Choosing

**Klar.Select** (stateful, one value). `init`, `update`, `view`, `value`, `setValue`,
`setOption`, `clear`, `query`, `isOpen`, `open`, `close`; options `option id label`,
`withDescription`, `withMeta`, `withGroup`, `withIcon`, `withTone`, `withColor`,
`withKeywords`, `disabledOption`, `mapOption`, `filter`; attributes `options`, `remote`,
`serverSearch`, `onRetry`, `clearable`, `creatable`, `valueText`, `visibleRows`,
`searchPlaceholder`. Handles many thousands of options in the browser; for a table of
10 000+ (employees, customers) use `serverSearch` with a capped result (25) and keep the
chosen label with `setOption` (recipe 6). The value lives in the state, the options in the
view. NOT: free text (that is `Autocomplete`).

**Klar.MultiSelect** (stateful). As Select with `values`, `setValues`, `setOptions`,
`maxSelected`, `maxVisibleChips`, `creatable`, `serverSearch`.

**Klar.Autocomplete** (stateful). Free text with suggestions: `text`, `setText`, `picked`,
`options`, `remote`, `serverSearch`, `onEnter`, `minChars`.

**Klar.VirtualList** (stateful). Thousands of equal rows as a keyboard list box: `init`,
`update`, `list`, `view { items : Array a, viewRow }`, `viewGrouped`, `active`, `selected`,
`onSelect`, `height`, `rowHeight`, `overscan`, `density`, `ensureVisible`, `scrollTo`.
Rows are drawn with `ListItem.content`. NOT: no columns, sorting or filters.

**Klar.Picking**. Nodes for TreeSelect and Cascader: `leaf`, `branch`, `lazy`, `fromFlat`
(flat rows with a parent id), `withDescription`, `withIcon`, `withKeywords`, `disabled`.

**Klar.TreeSelect** (heavy, stateful). A field with a tree popup.
- `init id TreeSelect.single` or `TreeSelect.multiple`; the mode is in the type.
- Single: `value`, `setValue ids`, `setNode`. Multiple: `values`, `setValues`, `setNodes`,
  `leaves nodes state` (expand checked branches to leaves).
- Attributes: `nodes`, `remote`, `onRetry`, `onRetryChildren`, `clearable`, `valueText`,
  `visibleRows`, `maxVisibleChips`, `searchPlaceholder`, field attributes.
- Lazy children: `Picking.lazy` + `loadRequests state` after every update.
- Checking a branch stores ONE id (the branch), not its leaves; the server must expand it
  or the client calls `leaves`.
- Search filters loaded nodes only. Virtualised, so 100 000 nodes are fine.
- NOT: not bound by `Klar.Form`; no right-to-left support.
- Suits: department, cost centre, account, category or region pickers in forms and filters.

**Klar.Cascader** (stateful). Drill down by level: `value`, `setValue`, `setPath`,
`nodes`, `remote`, `anyNode`, `separator`, `loadRequests`. **Klar.Transfer** (stateful).
Two lists: `values`, `setValues`, `options`, `remote`, `titles`, `sourceOrder`,
`movedOrder`, `order`; `serverSearch` + `query state` search a remote source as the user
types (300 ms pause; the app asks the server and feeds `remote`), `setOptions` labels saved
values the current hits do not hold. Suits: users into a group, columns into an export, courses to a class.

### 2.8 Date and time

**Klar.Date** (heavy). A day without time or zone.
- `fromParts y m d` and `fromIso` return `Maybe`; `toIso`, `year`, `month`, `day`;
  `fromPosix zone`, `toPosix zone`; `fromEpochDay`, `toEpochDay`.
- `compare`, `diffDays`, `weekday`, `isLeapYear`, `daysInMonth`; `addDays`, `addMonths`,
  `addYears`; `startOfMonth`, `endOfMonth`, `startOfWeek firstDay`, `endOfWeek`, `isoWeek`,
  `isoWeekYear`, `quarter`, `startOfQuarter`, `endOfQuarter`, `startOfYear`, `endOfYear`;
  `monthGrid`.
- NOT: no time of day and no durations; a moment is `Time.Posix`. `Date.posixFromIso` / `posixToIso` read and write ISO timestamps (4.1), but COMMON 1.11
  rules: the Go server sends moments as Unix milliseconds; use `Time.millisToPosix`.
- All period arithmetic (fiscal periods, sprints, SLA days, terms) should use these, never
  hand-rolled arithmetic.

**Klar.DatePicker**, **Klar.DateRangePicker**, **Klar.TimePicker**, **Klar.DateTimePicker**
(stateful fields). Common: `init`, `update`, `view`, `value`, `isValid`, `problem`,
`setValue`, `setLimits`, `clear`, `min`, `max`, `disabledWhen`, `markers`, `weekNumbers`,
`clearable`, `alignEnd`, `settings`. DateRangePicker: `from`, `to`, `preset`, `presets`,
`noPresets`, `maxRangeDays`. TimePicker: 24-hour, `type alias Time = { hour, minute }`,
`step`, `toMinutes`, `fromMinutes`. DateTimePicker: `DateTime = { date, time }`,
`toPosix`, `fromPosix`, `toIso`, `fromIso`, `minTime`, `maxTime`, `step`.
NOT: no 12-hour clock, no seconds, no zone picker, no duration field.

**Klar.Calendar** (heavy, stateful). A month calendar that is always visible, for choosing
a day or a period, with marks on days.
- `init id` (one day) or `initRange id` (a period); `update`; `view`.
- Selection: `value`, `setValue`, `range`, `setRange`, `isChoosing`, `anchor`, `clear`.
- Showing: `setToday` (required: without it an untouched calendar shows January 2000),
  `visibleRange`, `visibleMonth`, `focusedDay`, `setMonths n` (several months side by
  side), `showDate`, `showMonth`, `focus`, `back`.
- Limits and look: `min`, `max`, `disabledWhen`, `maxRangeDays`, `weekNumbers`,
  `todayButton`, `size`, `ariaLabel`.
- Marks: `dot date tone label`, `count date n label`; `markers list` or `remote` + `onRetry`.
  Fetch marks for `visibleRange` and refetch when it changes.
- NOT: it is not an event calendar: no event chips or bars in the cells (that is
  `TimeGrid.month`), no drag, and no `onOpen` for pressing the chosen day again (open
  decision, 4.3). React by comparing `value` before and after `update`.
- Suits: a day chooser beside a list (deliveries of the day, leave days, attendance),
  recurrence previews (`Recurrence.between` as markers), a mini-calendar next to a TimeGrid.

**Klar.TimeGrid** (heavy, stateful). The scheduling surface.
- Spans: `day`, `days n`, `workWeek`, `week Time.Mon`, `month Time.Mon`; `setSpan`,
  `showDate`, `showNext`, `showPrevious`, `visibleRange state` (fetch this range).
- Events: `event id { title, when } [ attributes ]` with `When = Timed { start, end } |
  AllDay { from, to }` (`to` inclusive); attributes `resource ids r`, `detail`, `tone`,
  `category n` (colour slot), `tentative`, `cancelled`, `pending`, `locked`.
- View attributes: `remote ids range remoteEvents`, `resources ids [ { id, label } ]`
  (resources become columns in day and week spans: rooms, vehicles, drivers, people),
  `hours { from, to }`, `workingHours`, `resourceWorkingHours`, `slotMinutes`, `maxHeight`,
  `onOpen`, `onRetry`, `readOnly`, `ariaLabel`, `settings`.
- Gestures: create (click an empty slot or drag), move and resize with pointer or keyboard;
  an event can move to another day and another resource. Read a finished gesture with
  `change ids before after`, then `changeEvent` (`Nothing` = a new event), `changeWhen`,
  `changeResource`. The app applies it as a `pending` draft, saves it, and on refusal drops
  the draft (the event springs back). The grid never decides that an overlap is wrong: the
  server validates conflicts, capacity and working-hour policy.
- Focus: `focus`, `reveal hour`, `focusEvent ids id`.
- Month span: read-only for gestures (`change` gives `Nothing`), events of all resources
  together, three lanes per week and "+n more"; only `onOpen` works there.
- NOT (design non-goals, `website/TIMEGRID.md`): no recurrence expansion (the app expands
  with `Recurrence.between` over `visibleRange` and gives each occurrence its own id; "this
  event or the series" is an app `ConfirmDialog`); no horizontal resource timeline or Gantt;
  no agenda list; no second time zone; no rich Html inside events (title, one detail line,
  time); no copy/paste, duplicate or multi-select of events; no printing; no virtualisation
  of many resources (keep drawn cells under about 3 000: a week at 15 minutes is 672 cells
  per resource, so show 5 to 10 resources at a time and page or filter the rest); no edge
  auto-scroll during a drag; a move stops at the last shown day (continue after `showNext`).
- Give it a zone with clock changes (`Time.customZone`), see 1.2.
- Suits: Fleet shifts by driver or vehicle, Campus room timetable, People team calendar
  (month span), Pulse on-call schedule, Northstar's own grid (replaces
  `apps/calendar/src/Grid.elm`), Helpdesk agent rota.

**Klar.Recurrence** (heavy, no HTML). Repeating dates.
- `rule pattern options` returns `Result Problem Rule`; patterns `daily`, `weekly first
  [days]` (arguments: check the doc), `monthlyOnDay`, `monthlyOnWeekday ordinal weekday`,
  `yearlyOnDate`, `yearlyOnWeekday`; ordinals `first`, `second`, `third`, `fourth`, `last`;
  `skippingMissingDays`; options `every n`, `ends (never | after n | until date)`,
  `except dates`; `exceptions`, `withExceptions`.
- Dates: `occurrences { start, from, limit }`, `between { start, from, to }` (returns
  `{ dates, truncated }`), `next`, `isOccurrence`, `count`, `lastOccurrence`, `isEndless`,
  `endsAfter`, `endsOn`, `maxOccurrences`.
- `describe locale rule` (a sentence), `toRRule`, `fromRRule { start }` (iCalendar RRULE:
  store this string in SQLite).
- NOT: dates only, no time of day, no hourly or minutely rules, no time zones. The Go
  server needs its own RRULE expansion if it must materialise occurrences (or the client
  sends the dates).
- Suits: recurring invoices, maintenance plans, standing deliveries, timetables, on-call
  rotations, recurring meetings.

**Klar.RecurrencePicker** (stateful field). `init id startDate`, `value`, `setValue`,
`isValid`, `problem`, `problemText`, `start`, `setStart`. Not bound by `Klar.Form`.

### 2.9 Tables and lists

**Klar.Table** (heavy, stateful: `Table.State id`).
- Wiring: `init id`, `update`, `view TableMsg [ attrs ] state`, `focus`. Required
  attributes: `columns`, `remote` (a `Remote (List row)`), `rowId ids .id`, `ariaLabel`,
  `settings`; usually `rowLabel`, `onRetry`.
- Columns: `text`, `int`, `float` (with decimals), `money`, `date`, `maybeDate`,
  `dateTime` (a moment, `row -> Time.Posix`, written as `Settings.dateTime` writes it in
  the zone of the settings, " UTC" until `Settings.withZone` is set; sorts by the
  moment: use it for every `...At` field instead of a `custom` cell with
  `Format.dateTime`. It is exposed in `src/Klar/Table.elm`; if
  `ai/modules/Klar.Table.md` does not list it yet, the doc is behind, not the
  function), `badge`, `status` (both take `row -> ( Tone, String )`), `bool`,
  `progress` (`row -> Float`, 0 to 100, a small `Progress` bar), `trend` (`row -> List
  Float`, a sparkline; check the doc), `custom` (any Html), `actions`.
  Column attributes: `width`, `minWidth`, `alignRight`, `alignCenter`, `pinned`,
  `pinnedEnd`, `hiddenByDefault`, `alwaysVisible`, `wrap`, `noTooltip`, `cell` (own cell
  drawing over a typed value), `hint`; sorting `sortText`, `sortNumber`, `sortMaybeNumber`,
  `sortDate`, `sortWith`, `unsortable`; search and export `notSearchable`,
  `includeInSearch`, `exportAs`, `notExported`.
- Client mode (all rows in the browser): the table searches, filters, sorts and pages.
  Fine to a few thousand rows as is. For tens of thousands: `prepareRows locale columns
  array` once when rows arrive, `remotePrepared`, optionally `virtual` (50 000 rows
  measured under 100 ms per action on a desktop). `rowsArray` shares the rows.
- Server mode: `server { total : Maybe Int }`; `query state` gives `{ search, sort,
  filters, page, pageSize }`; `setQuery`, `encodeQuery`, `queryDecoder`; `setPage 1`
  when an outside filter changes. Sort column ids double as the server's sort keys
  (whitelist them in Go; a typo is a runtime 422).
- Server rows by scrolling (millions): `emptyBlocks { blockSize }`, `serverScroll blocks`,
  `blockRequests`, `gotBlock`, `retryBlocks`, `refreshBlocks`, `resetBlocks`,
  `blocksTotal`; `BlockRequest = { query, offset, limit, ticket }`. With filters and
  views use `ServerList.initScrolling` instead.
- Search and filters: `searchable`, `searchPlaceholder`, `searchDebounce`, `multiSort`,
  `rowFilter`, `activeExternalFilters n`, `onResetFilters`; per column `filterText`,
  `filterSelect`, `filterOptions`, `filterValue`, `filterRange`; `Filter = Contains String
  | OneOf (List String) | Between (Maybe Float) (Maybe Float)`. In a `ServerList` give the
  columns NO filters (the filter bar is the one filter language).
- Selection: `selectable`, `bulkActions [ buttons ]`, `selection ids state`,
  `selectedIds`, `selectedCount total`, `select`, `deselect`, `setSelectedIds`,
  `clearSelection`, `dropAllMatching`. "Select all N matching" appears when a page is fully
  selected and more rows match.
- Rows: `onRowClick`, `currentRow`, `rowActions (row -> List (Menu.Item msg))` (also on
  right-click), `expandedRow (row -> Html msg)`, `rowTone`, `rowDisabled`.
- Grouping: `groupBy columnId`: one level, collapsible group rows with counts, footers
  repeated per group. CLIENT MODE ONLY: a server table ignores it without an error. Works
  with `virtual`. Pages count data rows of open groups.
- Footers: `footer (List row -> String)`, `footerSum`, `footerAverage`, `footerCount`,
  `footerMin`, `footerMax`. They cover all matching rows in client mode but ONLY THE
  CURRENT PAGE in server mode: a grand total over a server list is a number the server
  returns and the app draws (a `Stat` row or text above the table).
- Layout the user controls: `columnChooser`, `columnMenu` (sort, move, hide; header drag
  to reorder), `resizable`, `densityToggle`, pins. State: `isColumnVisible`,
  `setColumnVisible`, `columnOrder`, `setColumnOrder`, `columnPin`, `setColumnPin`
  (`PinStart | PinEnd | Unpinned`), `columnWidth`, `setColumnWidth`, `density`,
  `setDensity`. Persist with `layout`, `setLayout`, `encodeLayout`, `layoutDecoder`
  (`SavedViews.withLayout` stores it per view).
- Size: `pageSizes`, `rangeText`, `unpaged` (short tables only), `virtual` (one row
  height; no `wrap`, no `expandedRow` there), `maxHeight`, `fillHeight`, `zebra`. Plan for
  about 1000 px of width: eight or nine columns fit beside the sidebar.
- Toolbar and export: `toolbarActions`, `onRefresh`, `exportCsv "orders.csv"`,
  `csvSeparator`, `emptyState`. The export is CSV only, of visible columns; in server mode
  it knows only the current page, so "export all matching" is a Go endpoint.
- NOT: no inline cell editing (use `DataGrid`, or a `custom` cell with an `InlineEdit` /
  `Select` the app wires); no multi-level grouping, no pivot, no tree rows (`expandedRow`
  is a detail panel, not child rows); no row drag-reorder; no merged cells or column
  groups in the header; no XLSX or PDF export; rows are one line unless `wrap`.
- Suits: every list screen. Client mode + `groupBy` + footers for bounded sets (trial
  balance, a sprint, one class's grades); `ServerList` for the 10 000+ tables.

**Klar.DataGrid** (heavy, stateful: import as `Grid`). Editable typed cells.
- Wiring: `init id`, `update`, `view GridMsg [ attrs ] state`; attributes `rowId ids .id`
  (required, or the grid is read-only), `remote`, `onRetry`, `columns`, `virtual`,
  `ariaLabel`, `settings`.
- Columns: `text id { header, get, set }`, `number` (`Maybe Float`), `money currency`,
  `date`, `choice ids id { header, options, get, set }`, `serverChoice ids id { header,
  found : Remote .., get, set }` (options searched on the server: read `Grid.query state`
  after `update` for the column and typed text, ask the server, feed `found`), `computed id
  { header, get : row -> String }` (a read-only column calculated from the row's other
  cells as they are edited, never in `changes`); modifiers `readOnly`, `required`, `range`,
  `whole`, `pinned` (first column stays in view; fixed width).
- Saving: `changes attrs state` gives `List { id, before, after, columns }`; `problems`;
  `canSave`; `accept` after the server took them; `revertRow`, `revertAll`. Pass the SAME
  attributes as `view`. Row-by-row saving: `saves (id -> Remote ())`, `onRetrySave`.
- Editing: Enter/F2/typing to edit, Tab/Enter to move, range selection (Shift+arrows,
  drag), browser copy/cut/paste of ranges (TSV from Excel pastes in), fill down/right
  (Mod+D, Mod+R) and a fill handle, undo/redo (`undo`, `redo`, `canUndo`, `canRedo`,
  Mod+Z). What was typed is kept as typed until accepted.
- Reading: `focusedCell`, `selection`, `editing`; focus `focus`, `cellId`, `inputId`,
  `focusAfterRemoval`.
- NOT: the grid never adds or removes rows (the app adds a row to its list with its own
  button; a paste past the last row is skipped and counted); no sorting, filtering,
  search, grouping or footers; no server paging (it edits the rows it is given: page or
  filter outside and save between pages); no free formulas (`computed` gives a read-only
  calculated column), merged cells, checkbox column,
  custom cell renderer, column resize or date-picker popup in cells; fill
  repeats values, it does not continue a series (1, 2, 3); one money column has one
  currency.
- Totals are the app's: compute from `changes` applied to the rows and draw them beside
  the grid (for example debit and credit sums of a journal entry with `Money.sum`).
- Suits: journal entry lines (Ledger), gradebook (Campus), price lists, stock counts,
  timesheets, budget versions, bulk correction of imported rows.

**Klar.Budget** (stateful). A ready-made budget sheet: `init id currency`, `setColumns`,
`setFormula`, `setRows`, `rows`, `textColumn`, `numberColumn`, `moneyColumn`, `row`,
`cellValue`, `amount`, `multiply`, `add`, `lineTotal`, `total`, `title`, `totalLabel`,
`readOnly`. Up to six columns, calculated line amount, exact total. NOT: no remote API of
its own in the signatures; details: check the doc. Suits: a quote or cost estimate.

**Klar.Pagination**. For a list that is not a `Table`: `view attrs { page, pageSize,
total }`, `onPage`, `onPageSize`, `pageSizes`, `compact`, `jumpToPage`, `pageCount`.

**Klar.ListItem**. Dense rows: `view`, `content`, `heading`, `secondary`, `meta`, `icon`,
`avatar`, `leading`, `trailing`, `accent`, `onClick`, `href`, `selected`; lists `list`,
`keyedList`, `viewRemote`, `listId`, `skeletonRows`, `onRetry`, `emptyState`, `density`,
`bordered`, `maxHeight`. Suits: recent items on a dashboard, a master list beside a detail.

**Klar.Tree** (heavy, stateful: `Tree.State id`). A hierarchy on the page.
- `view TreeMsg attrs state nodes`, `viewRemote`; nodes `leaf ids id label`, `branch`,
  `lazy` (children as a `Remote`), `unloaded`, `withIcon`, `withCount`, `withAmount` (a text such as a sum beside the node), `withBadge`,
  `withDescription`, `withKeywords`, `disabled`.
- Open state: `expandedIds`, `setExpandedIds`, `expand`, `collapse`, `toggle`,
  `expandAll`, `collapseAll`, `newlyExpanded`.
- Selection: single by default (`selectedId`, `select`), `multiSelect` (`selectedIds`,
  `setSelectedIds`), `allowEmptySelection`, `checkboxes` (tri-state; `checkedIds` returns
  leaves; `setCheckedIds`, `clearChecked`), `onOpen` (Enter or double click).
- Filter: `filterBox`, `filterPlaceholder`, `query`, `setQuery` (loaded nodes only).
- Lazy: `loadRequests ids state` after `update`, `onRetry`, `onRetryChildren`.
- Size: `maxChildren` (default 300 then "Show 300 more"), `virtual { rowHeight, height }`
  for thousands of open rows, `compact`, `maxHeight`, `emptyState`.
- Two node kinds in one tree (departments with employees): one custom id type with a
  constructor per kind and one `Ids` with a prefix per kind.
- NOT: no drag-and-drop re-parenting, no inline rename, no columns beside the nodes (a
  tree table does not exist), no node action menu of its own (put actions in the pane the
  selection opens, or check the doc for the context menu on nodes), not an org-chart
  diagram with boxes and lines.
- Suits: chart of accounts, org structure, folders, categories, as the master of a
  `Splitter` with a detail pane, or as `AppShell.sidebar` content.

**Klar.CardList**. Records as cards: `view attrs { label, items : Remote, ids, id, title,
fields }`, `field`, `selection`, `onOpen`, `actions`, `onLoadMore`, `onRetry`.
Suits: a catalogue, a people directory with avatars, narrow screens.

**Klar.WorkQueue** (heavy, stateful). A list beside a detail pane for working through
records one by one.
- `view QueueMsg attrs { label, items : Remote (List record), ids, id, title, summary,
  detail : record -> Html msg } state`; `init`, `update`, `selected ids state`,
  `setSelected`, `query`; attributes `searchable`, `onLoadMore`, `onRetry`, `settings`.
- Keys: arrows, j/k, Home, End move the selection; Tab goes to the detail pane. Compare
  `selected` before and after `update` to fetch the record's detail.
- Actions (approve, reply, assign) are the app's controls inside `detail`.
- NOT: it renders the loaded page only (no virtualisation; page with `onLoadMore`); search
  matches loaded titles and summaries only; `title` and `summary` are plain strings (no
  badges, SLA chips or avatars in the list rows); no multi-select or bulk actions; no
  built-in "next after action" (the app calls `setSelected`).
- Suits: Helpdesk triage, approval inboxes (Ledger, People), exception handling (Fleet),
  alert triage (Pulse).

### 2.10 Rules, filters and server lists

**Klar.Rule** (heavy, no HTML). Conditions as data.
- Fields: `textField id label get`, `numberField`, `dateField`, `boolField`, `choiceField
  id label choices get`, `choiceFieldOf ids ..`, `bareField id label kind` (no row
  accessor: use it for server-side filters), `inGroup`, `withOperators`; kinds `textKind`,
  `numberKind`, `dateKind`, `booleanKind`, `choiceKind`.
- `type Rule = GroupRule Group | ConditionRule Condition`; `Group = { id, combinator : All
  | Any, negated, children }`; `Condition = { id, field, operator, values : List String }`.
- Operators: `Is`, `IsNot`, `Contains`, `NotContains`, `StartsWith`, `EndsWith`,
  `LessThan`, `LessOrEqual`, `GreaterThan`, `GreaterOrEqual`, `Between`, `NotBetween`,
  `Before`, `After`, `OnOrBefore`, `OnOrAfter`, `InLastDays`, `InNextDays`,
  `MoreThanDaysAgo`, `MoreThanDaysAhead`, `InPeriod`, `IsAnyOf`, `IsNoneOf`, `IsEmpty`,
  `IsNotEmpty`, `IsTrue`, `IsFalse`.
- Build: `emptyGroup`, `is`, `isAnyOf`, `when`, `allOf`, `anyOf`. Run in the browser:
  `matches today fields rule row`. Check and describe: `validate`, `describe` (a sentence
  in the user's language), `isComplete`, `isEmpty`, `conditionCount`, `depth`.
- JSON: `encode`, `decoder`, `settled`. Dates are ISO strings, numbers are text read by
  `parseNumber` (`10.000` refused).
- Server side: the Go server must interpret the rule. Either decode `Rule.encode`'s JSON
  in Go, or (as kitchen-sink does, `website/HTTP.md`) encode an app-owned wire format and
  restrict each field with `withOperators` to what the SQL builder supports. Whitelist
  fields and operators in Go; answer 422 for the rest. `Rule.valuesOf` (field to values of
  Is/IsAnyOf) is NOT in this tree yet (4.1).
- NOT: a rule is only the condition; the outcome (discount, route, alert severity,
  feature-flag value) is the app's data next to it. Relative operators (`InLastDays`,
  `InPeriod`) need "today" on the server too.
- Suits: alert rules (Pulse), feature-flag targeting (Console), automation and macros
  (Helpdesk), routing rules (Fleet), saved filters everywhere.

**Klar.RuleBuilder** (heavy, stateful). Nested all/any groups.
- `init`, `update`, `view`, `rule`, `setRule`, `clear`; attributes `fields`, `maxDepth`,
  `ariaLabel`, field attributes, `matchCount (Remote Int)`, `totalCount`, `onRetry`,
  `json`, `importJson`, `actions`, `settings`.
- Issues: `showIssues` (on Save), `hideIssues`, `issues`, `focusIssue`, `focusNode`, `focusId`.
- In a form: `Spec.conditions` + `Form.ruleBuilder`; a list of rule+outcome pairs is
  `Spec.rows` around a sub-form.
- The match count is the app's: `Rule.matches` over loaded rows, or a server count request.
- NOT: it never sees rows; no drag to reorder (group menu moves, duplicates, removes).

**Klar.FilterBar** (heavy, stateful). Chips above a table.
- `init`, `update`, `view`, `rule`, `setRule`, `clear`, `isOpen`, `close`; attributes
  `fields`, `quick [ ( "Unpaid", rule ) ]` (preset pills), `matchCount`, `totalCount`,
  `onRetry`, `addLabel`, `ariaLabel`, `settings`.
- Same `Rule` as the builder: an "Advanced" button can open a `RuleBuilder` in a drawer
  with `RuleBuilder.setRule (FilterBar.rule state)`.
- NOT: new chips always combine with "and"; nested groups show as read-only chips.

**Klar.SavedViews** (heavy, stateful). Named filters.
- `SavedView = { name, rule, note, isDefault, isShared, query : Maybe Table.Query, key,
  isLocked, layout : Maybe Table.Layout }`; build with `savedView name rule`, `withNote`,
  `asDefault`, `asShared`, `asLocked`, `withQuery`, `withLayout`, `withKey`.
- `init`, `setViews`, `setActive`, `apply`, `startSave` (for a palette command),
  `update`, `view`; read `views`, `active`, `defaultView`, `revision`, `isOpen`.
- Applying goes through the app: compare `revision` before and after `update`, then load
  `active`'s rule/query/layout. Storing too: compare `views`, or use `changes old new`
  (`Created | Updated | Deleted`) to send one request per change; `encode`, `decoder`.
- Attributes: `currentRule`, `currentQuery`, `currentLayout`, `remote`, `onRetry`,
  `label`, `size`, `alignEnd`, `settings`.
- NOT: stores nothing; sharing and ownership are the backend's (`asShared`, `asLocked`
  only draw it); no clipboard ("copy link" is a read-only `TextInput`).

**Klar.ServerList** (heavy, stateful: `ServerList.State id row`). Table + FilterBar +
SavedViews on one query.
- `init id views` and `update msg state` return a `Step { state, cmd, requests : List
  Request, save : Maybe (List SavedView) }`. Send each request; answer with `ServerList.got
  request result` fed back through `update`. Store `save` when it is `Just`.
- `Request = { query : Table.Query, rule : Rule.Rule, offset, limit, ticket }`;
  `Answer row = { rows, total : Maybe Int }`. Map `offset`/`limit` to the server's paging.
- Views: `viewTable ListMsg tableAttrs state` (columns, `rowId`, `selectable`,
  `onRowClick` ... as on `Table`), `viewFilterBar ListMsg [ FilterBar.fields .. ] state`,
  `viewSavedViews`.
- Other changes: `refresh`, `clearFilters`, `setRule`, `setViews`, `applyView`,
  `startSaveView`, `mapTable`, `mapRows` (put an edited row on screen at once), `focus`.
- Address: `toQueryString`, `fromQueryString` (deep links to a filtered list; give it
  every address: no guard against a `replaceUrl` loop is needed, it asks for nothing for the
  address its own last step wrote).
- Read: `rows`, `total`, `rule`, `query`, `savedViews`, `activeView`, `table`.
- Bulk: `target ids state` gives `Maybe (Picked ids | Matching { query, rule, except })`
  for a backend bulk endpoint or a full CSV export.
- Millions of rows by scrolling: `initScrolling` in place of `init` (several block
  requests per step; `mapRows` cannot reach those rows: use `refresh`).
- It does for the app: compare query and rule, page 1 on a rule change, drop a stale "all
  matching" selection, load a saved view, re-ask the last page after deletions, ignore
  late answers.
- `init` always returns a first request. A list created before sign-in keeps
  `(ServerList.init id views).state` and calls `ServerList.refresh` when the page may ask
  (track A's answer to HANDOFF-B item 2); no "started" flag.
- 401: check `Remote.kind problem == Remote.unauthorized` before calling `got`.
- NOT: no `Table.groupBy` (server mode); footers cover the page only; column filters must
  stay off; multi-column sort has no server convention (take the first, or define one).
- Suits: every main list of every app (the 10 000+ row tables), with deep links.

### 2.11 Overlays

**Klar.Overlay**. `host { attributes, page, overlays }` (apps with the shell use
`AppShell.overlays` instead), `map`, `tipArea`, own overlays `dialog`, `toasts`, `layer`.

**Klar.Modal** / **Klar.Drawer** (stateful, same state type). `init id`,
`setInitialFocus`, `open openerId`, `close`, `update`, `isOpen`, `view Msg attrs state
title body` (returns an `Overlay`); `subtitle`, `footer`, `footerStart`, `flush`,
`hideClose`, `small`, `medium`, `large`, Modal `size`, `fullHeight`, Drawer `right`,
`left`; `static`, `busy`, `onRequestClose` (ask before closing a dirty form), `lastFocus`,
`closeButtonId`. A drawer makes the page behind it inert: for "keep working in the list
while the detail is open" use `Splitter` or `WorkQueue`.

**Klar.ConfirmDialog** (stateful). `init`, `open openerId`, `setBusy`, `setFailed
problem`, `clearFailure`, `close`, `isBusy`, `view Msg attrs state title`; `message`,
`body`, `consequences`, `tone`, `icon`, `confirmLabel`, `cancelLabel`, `confirmDisabled`,
`typeToConfirm`, `ignoreCase`, `onConfirm`, `onCancel`. It carries the whole request life
(busy, failed with retry). Use `typeToConfirm` for dangerous deletes (recipe 8).

**Klar.Toast** (`Toast.State msg`). `init`, `push [ Toast.tone .., Toast.message .. ]`,
`dismiss`, `dismissAll`, `update`, `view`; `title`, `message`, `action`, `key` (replace a
toast with the same key), `tone`, `duration`, `sticky`, `setMaxVisible`. For "Saved",
"Undo", background job done. Not for errors that need a decision.

**Klar.Popover** (stateful, returns Html not Overlay). `init`, `open`, `close`, `toggle`,
`view Msg attrs state label body`; `icon`, `iconOnly`, `trigger`, `customTrigger`,
`title`, `closeButton`, `width`, `alignEnd`, `noPadding`. Suits: quick filters, column
settings, a notification bell panel.

**Klar.Tooltip** (`attrs`, `wrap`, `shortcut`, `below`, `focusable`, `id`) and
**Klar.ContextMenu** (stateful: `init`, `area`, `attrs`, `view Msg attrs itemsFor state`,
`openFor`, `target`, `close`; for kanban cards, list items, calendar events of the app's
own drawing. `Table` rows already have `rowActions` on right-click).

**Klar.CommandPalette** (heavy, stateful, an Overlay).
- `init id`, `open openerId`, `close`, `update`, `isOpen`, `openedFrom`, `query`,
  `setQuery`, `view Msg attrs state`.
- Items: `item label msg`, `withDescription`, `withIcon`, `withShortcut keys`,
  `withKeywords`, `withCommand word` + `argument items state` (command words with an
  argument, for example "assign ada": check the doc), `withId`, `withDisabled reason`.
- Sections: `section title items`, `remote title (Remote (List (Item msg)))` + `onRetry`
  (content search: fetch when `query` changes, with a ticket), `withEmptyText`.
- Attributes: `sections`, `recent`, `placeholder`, `ariaLabel`, `emptyText`, `settings`.
- Open it from `AppShell.onSearch` and a `Shortcut` (`mod` + k); pressing the shortcut
  again restarts with an empty query unless the app calls `close`.
- NOT: it does not debounce or fetch; the app keeps "recent"; items are flat (no nested
  pages); picking closes it.
- Suits: every app: navigation commands, create commands, and a server search section
  over the main entities (10 results each, capped in Go).

**Klar.ShortcutHelp** (stateful Overlay). `init`, `open`, `close`, `view Msg attrs
shortcuts state`, `title`, `extra`. Lists the same `Shortcut` list the app listens to.

### 2.12 Navigation

**Klar.AppShell** (heavy; `AppShell.State page`).
- Wiring: `init { id, key, url }`, `setPage entries page state` (after every route
  change), `update` (third part = the new address), `onUrlRequest ShellMsg`, `onUrlChange
  ShellMsg`, `follow` (with a LeaveGuard), `toggleSidebar`, `goToContent` (after a command
  that replaces the page).
- View: `AppShell.view [ parts ] [ page content ]`. Parts: `state ShellMsg model.shell`,
  `settings`, `brand` (`brandLink { name, href, logo }`), `onSearch` + `searchPlaceholder`
  + `searchShortcut (Shortcut.mod (Shortcut.char 'k'))` (a `Shortcut.Keys`, not a list of strings; a button that looks like a field; it opens the
  palette), `actions [ .. ]` (top-bar buttons: notifications, help, "New"), `userName`,
  `userRole`, `userAvatar`, `userMenu` (a `Menu`), `banner` (an `Alert.banner` for demo
  mode, read-only mode, maintenance), `sidebar` (`AppShell.sideNav ShellMsg [
  SideNav.entries menu ] model.shell`, or ANY Html such as a `Tree`), `pageTitle`,
  `contentMaxWidth`, `contentPadding`, `overlays`, `shortcuts`, `onStrayDrop NoOp`, `id`.
- State kept: `isSidebarCollapsed` / `setSidebarCollapsed` (persist it),
  `isDrawerOpen`, `closeDrawer`. Below 900 px the sidebar becomes a drawer by itself.
- NOT: one sidebar level (no second-level rail or right-hand inspector slot: build the
  latter with `Splitter` in the content); no tab-per-document workspace; no router (the
  app parses the `Url`); no breadcrumbs slot (they go in `PageHeader`).
- The signed-out screens (sign-in) are drawn without the shell: `Overlay.host` +
  `Settings.scope` + `Layout.container`.

**Klar.SideNav** (heavy; with the shell the shell owns its state).
- Entries: `item ids { key, label, href }`, `group ids { key, label } [ children ]`,
  `section "Title" [ entries ]`, `rule` (a separator), `withIcon`, `withCount n` (open
  tickets, unread), `withBadge html`, `disabledItem`.
- Attributes (through `AppShell.sideNav`): `entries`, `current`, `collapsed`, `ariaLabel`,
  `onSelect`, `settings`.
- Hide entries the role may not use by not building them (the server still enforces).
- NOT: no user-reorderable or pinned favourites, no search box inside the menu, counts
  are plain numbers the app refreshes.

**Klar.PageHeader**. `view`, `title`, `headingLevel`, `subtitle`, `badges`, `meta`,
`metaItem`, `breadcrumbs`, `backLink`, `actions`, `tabs`, `band`, `sticky`. The page's h1.

**Klar.Breadcrumbs** (`viewStatic`, or stateful `init`/`update`/`view` with `maxItems`;
crumbs `link`, `button`, `text`, `withIcon`). **Klar.Tabs** (stateful: `init id key`,
`active`, `setActive`, `reveal`, `tab`, `withPanel`, `withIcon`, `withCount`, `withBadge`,
`disabledTab`, `tabs`, `ariaLabel`, `boxed`, `small`, `fill`, `vertical`, `manual`). Tabs
that are routes: push the address when `active` changes. **Klar.Stepper** (view-only:
`view`, `progress`, `step`, `withDescription`, `failed`, `disabledStep`, `current`,
`onSelect`, `nonLinear`, `vertical`, `withHref` (a real link; never marked completed),
`withCount` (a count outside the label, for a chain of documents)); inside a `Form` wizard use `Form.stepper`.

### 2.13 Structure and arranging

**Klar.Accordion** (stateful: `section`, `lazySection`, `withSubtitle`, `withCount`,
`withBadge`, `setMultiple`, `expandAll`, `bordered`, `flush`). **Klar.Toolbar** (`view`,
`group`, `groupLabelled`, `label`, `separator`, `spacer`, `scroll`). **Klar.DescriptionList**
(`view`, items `text`, `maybe`, `html`, `values`, `fullWidth`; `columns`, `labelBeside`,
`labelWidth`, `bordered`, `density`): the facts of one record on every detail page.

**Klar.Sortable** (stateful). Reorder ONE list by dragging a handle or by keyboard:
`init`, `update`, `view`, `item`, `fixed`, `reorder`, `lifted`, `horizontal`, `wholeItem`,
`moveButtons`, `emptyText`. NOT: no drag between two lists. Suits: stops of a route,
checklist items, workflow steps, priority order of a short backlog.

**Klar.Splitter** (stateful). Resizable panes: `init id shares`, `update`, `view`, `pane`,
`minSize`, `maxSize`, `minPixels`, `maxPixels`, `collapsible`, `sizes`, `setSizes`,
`fold`, `unfold`, `isFolded`, `percent`, `stacked`, `height`, `fillRest`. Suits:
tree + detail, list + detail that stays live, editor + preview, log list + log detail.

**Klar.Kanban** (heavy, stateful).
- `view BoardMsg attrs { label, columns : Remote (List (Column columnId card)), columnIds,
  cardIds, cardId, title : card -> String, content : card -> Html msg } state`.
- Columns: `column id title cards`, `remoteColumn id title remoteCards` (columns that load
  on their own, with `onRetryColumn`), `cards`, `limit n` (a `Maybe Limit`) + `withLimit`
  (WIP limit: a full column refuses incoming cards; the attribute `allowOverLimit` lets a
  lead move one in anyway: announced and shown over its limit, the server still checks the
  role).
- Moves: after `update`, `move cardIds columnIds before after` gives `Maybe Move`
  (`cardId`, `source`, `target`, `position`); `applyMove ..` returns `Result Problem
  columns`; show `problemText` on `Err`. Optimistic save: `saves (cardId -> Remote ())`,
  `onRetrySave`; on refusal put the columns back. `focusCard` after a server-confirmed move.
- Other: `onOpen` (open the card's drawer), `disabled`, `headingLevel`, `onRetry`,
  `collapsedIds` / `setCollapsedIds` (persist collapsed columns), `settings`.
- Dense boards: a column shows 50 cards then "Show 50 more"; columns collapse to a strip.
- NOT: THERE IS NO DRAG GESTURE. A card moves through its "Move to…" button and panel
  (keyboard: arrows, Enter). Do not promise drag and drop in a SPEC. No swimlanes, no card
  multi-select, no column reordering by the user, no inline card editing (card content is
  the app's Html; keep interactive content in the drawer `onOpen` opens). Card ids must be
  unique across the board.
- Suits: Tracker board, Fleet dispatch by status, Helpdesk by state, People onboarding or
  recruiting pipeline, Console rollout stages. Keep a board to a filtered set (a sprint,
  a day, a depot): hundreds of cards, not 10 000.

### 2.14 Pages and flow

**Klar.StatusPage**. `view attrs kind`; kinds `success`, `pageNotFound`, `forbidden`,
`unauthorized`, `server`, `network`, `maintenance`, `fromProblem`; `title`, `description`,
`icon`, `actions`, `reference`, `onRetry`, `retrying`, `backAt`, `standalone`. Every app
needs the 404 route and a 403 page for a role without access.

**Klar.BulkBar**. For selections outside a `Table` (CardList, own lists): `view attrs
{ toolbar, selected, onClear } actions`, `selectAllMatching`, `itemName`, `id`.

**Klar.LeaveGuard**. "Leave without saving?" for links, own navigation and Back/Forward:
`initAt`, `setDirty`, `isDirty`, `dirtySources`, `request`, `onUrlChange`, `dismiss`,
`update` (returns a `Maybe Decision`), `follow`, `destination`, `savesFirst`, `view`
(an Overlay), `title`, `message`, `saveAndLeave`. The wiring with `AppShell.follow` is in
its doc (long: read it before use). Every edit page with a `Form` should have it
(`Form.isDirty`).

**Klar.History**. Undo/redo of an app value: `init`, `withLimit`, `present`, `record`,
`label`, `coalesce`, `endBurst`, `undo`, `redo`, `canUndo`, `canRedo`, `markSaved`,
`isAtSavedPoint`, `controls`, `shortcuts`. Suits: workflow editor, status page editor,
route planner, report builder. (DataGrid and RuleBuilder have their own undo.)

### 2.15 Text and change

**Klar.Markdown** (heavy). Safe rendering of text written by anyone.
- `view attrs text`, `parse`, `viewDocument`, `plainText` (for list previews and search),
  `headings` + `headingLevel` / `headingText` / `headingId` (a table of contents).
- Attributes: `settings`, `headingOffset`, `idPrefix`, `images`, `imageHost`,
  `imagesFrom`, `customLink` (turn in-app links into `Link.internal`, or mentions),
  `customCodeBlock` (draw a fenced block yourself, for example with `CodeBlock`).
- Understands headings, lists, task lists (read-only boxes), tables, fenced code, quotes,
  emphasis, strikethrough, links, autolinks. Raw HTML is shown as text. Images are not
  loaded unless allowed. Safe for streamed model output.
- NOT: no HTML, no embeds, no footnotes or math (check the doc), no @mentions of its own.

**Klar.MarkdownEditor** (heavy, stateful). `init`, `update`, `view`, `value`, `setValue`,
`focus`; `rows`, `placeholder`, `maxLength`, `disabled`, `readOnly`, `onFocus`, `onBlur`,
`tabbed`, `sideBySide`, `preview [ Markdown attrs ]`, `syntaxHelp`, field attributes.
Bound in forms with `Form.markdownEditor`. NOT: it is a text area with a toolbar and
preview, not a WYSIWYG rich-text editor; no image upload or paste, no mentions
autocomplete, no attachments (pair it with `FileDrop` / `UploadQueue`).
Suits: ticket replies, issue descriptions, incident updates, notes, knowledge-base pages.

**Klar.Diff** (stateful or static). `lines before after`, `json`, `fields` (arguments:
check the doc), `ignoreWhitespace`, `ignoreCase`, `matchBy`, `isEmpty`, `tooLarge`,
`stats`, `hunks`; `init`, `update`, `view`, `viewStatic`, `setSplit`, `goToHunk`;
`context`, `maxChanges`, `maxHeight`, `wrapLines`, `showUnchangedFields`. Used by
`AuditLog.withDiff`. **Klar.Compare**. Records side by side: `view attrs { ariaLabel, ids,
id, header, fields } records`, `viewRemote`, fields `text`, `maybe`, `html`, `longText`,
`heading`; `baseline`, `onBaseline`, `onlyDifferences`, `onOnlyDifferences`. Suits: two
plans, two versions of a contract, two candidates, budget against actual.

**Klar.AuditLog** (heavy, view-only).
- `view attrs { label, ids, entries : Remote (List (Entry id)) }`; `entry { id, actor,
  action, at }`, `withDetail`, `withDiff diff`; attributes `id`, `search text toMsg`,
  `onLoadMore`, `onRetry`, `settings`.
- The app decides order and paging (newest first, cursor paging with `onLoadMore`).
- NOT: `search` filters only the loaded entries (a real audit search is a `ServerList`
  over the audit table with a `Drawer` showing the `Diff`); `actor` is a plain string (no
  avatar or link); no export.
- Suits: the "History" tab of every record (bounded by record), and the per-app audit page
  as ServerList + this for the detail.

**Klar.ConflictResolver** (heavy, stateful). Three-way merge after a 409.
- `field id label { base, yours, theirs }` (all `Maybe String`), `init`, `update`,
  `resolved ids fields state` (`Err unresolvedIds` or `Ok pairs`), `reset`; `view Msg
  attrs { label, ids, fields : Remote (List (Field id)) } state`; `onApply`, `saving`,
  `onRetry`, `settings`.
- Flow (recipe 2): save with the version; on 409 fetch the latest; show the resolver with
  base = what the form loaded, yours = the form's values, theirs = latest; on apply write
  the choices into the form and save again with the new version.
- NOT: values are text (format money, dates and choices to strings and parse back); no
  per-line merge of long text; no automatic "theirs wins".
- Suits: one showcase record type per app is enough (invoice, ticket, employee, issue).

**Klar.CodeBlock** (`view attrs { id, label, source }`, `plain`, `json`, `elm`,
`language`, `lineNumbers`, `highlightLines`, `maxLines`, `maxHeight`, `download`; only
those three languages). **Klar.JsonViewer** (2.17).

**Klar.CommentThread** (stateful). Replies with Markdown: `comment` (fields: check the
doc), `replyTo`, `edited`, `removed`, `resolved`; `init`, `update`, `draft`, `setDraft`,
`setReplyTo`, `reset`; posting `submission`, `submissionBody`, `submissionParent`,
`acknowledge`; attributes `onSubmit`, `sending`, `errorMaybe`, `maxLength`, `onResolve`,
`actions`, `onLoadMore`, `onRetry`. The draft survives a failed post. NOT: plain author
names (no avatars or profile links: a known gap from RealWorld), no reactions, no
attachments, no internal-note/public-reply distinction (Helpdesk must compose that itself,
for example two threads or a `Timeline` with `Markdown` bodies and a `MarkdownEditor`).

### 2.16 Access and approval

**Klar.PermissionMatrix** (heavy, stateful). Roles as columns, permissions as rows.
- `matrix { roles, roleKey, permissions, permissionKey, cell }`, `role value label`,
  `locked reason`, `permission value label`, `inGroup "Invoices"`.
- Cells: `direct granted`, `direct denied`, `cell { own, inherited = Just { access, from
  } }`; `granted`, `denied`, `fromBool`, `isGranted`.
- `init`, `update`, `view`, `viewRemote`; `onChange (List Change -> msg)` (without it the
  matrix is read-only); `changedRole`, `changedPermission`, `newAccess` (`Nothing` =
  inherit again); `saved baselineCell` marks unsaved cells; `unsavedChanges baselineCell
  matrix` is what Save sends; `toolbarActions [ Save, Discard ]`.
- `query`/`setQuery` (filter), `collapsedGroups`, `density`, `maxHeight`, `virtual`,
  `onRetry`.
- Size: fine to about 10 000 cells; above that add `virtual`. 5 roles x 60 permissions is
  trivial.
- NOT: two states only (granted/denied; no "read/write/admin" levels: model levels as
  separate permission rows); it keeps no values (the app holds the grid and the baseline);
  it does not enforce anything: the Go server checks every request.
- Suits: Console roles, People roles, the admin page of every app with 3+ roles.

**Klar.ApprovalFlow** (heavy, view-only).
- `flow [ steps ]`, `step "Finance" quorum firstApprover otherApprovers`, `withDue posix`;
  quorums `all`, `any`, `atLeast n`; `approver person decision`; decisions `pending`,
  `approved { at, comment }`, `rejected { at, comment }`.
- Derived state: `status` + `isInProgress` / `isApproved` / `isRejected`, `stepStatuses` +
  `stepIsWaiting` / `stepIsInProgress` / `stepIsApproved` / `stepIsRejected` /
  `stepIsSkipped`, `currentStep`, `pendingApprovers`.
- `view toAvatarEntry attrs flow`, `viewRemote`; `viewer (Just me)`, `onApprove`,
  `onReject` (plain messages: the reject-reason dialog and the request are the app's),
  `deciding Bool`, `horizontal`, `headingLevel`, `id`, `onRetry`, `settings` (needs
  `withNow` for "Overdue").
- NOT: it shows a process, it does not run it (the server records decisions and enforces
  who may decide); approvers are concrete people, so a role pool ("any manager") must be
  adapted to seats (Northstar finding); no delegation, withdrawal or "return for changes"
  state; no parallel branches.
- Suits: period close and invoice approval (Ledger), leave requests (People), change
  requests (Console, Pulse), purchase and price changes (Harbor).

### 2.17 Data display

**Klar.Stat**. KPI tile: `view`, `row`; `label`, `value`, `int`, `decimal`, `abbreviated`,
`money`, `unit`, `caption`, `icon`; change `delta`, `deltaBy`, `deltaPoints`, `change
{ current, previous }`, `moneyChange`, `deltaText`, `deltaLabel`, `lowerIsBetter`,
`deltaTone`; `trend [ floats ]`, `trendTone`; `size`, `flat`, `onClick` (drill down),
`id`; `remote remoteValue toAttrs` + `onRetry`. One `Remote` and one retry per tile.

**Klar.Chart** (heavy, stateless; no SVG or chart package).
- Kinds: `line`, `bar`, `combo`, `scatter` (bubble with `pointSize`), `heatmap`, `donut`,
  `gauge`, `meter`, `sparkline`; each has a `...Remote` sister (`lineRemote`, `barRemote`,
  `comboRemote`, `scatterRemote`, `heatmapRemote`, `donutRemote`, `gaugeRemote`,
  `meterRemote`, `sparklineRemote`) that draws skeleton, failure with `onRetry`, empty,
  refreshing and old data.
- Data: `series name floats`, `seriesMaybe` (gaps), `withSlot n` (pin a colour),
  `withTone`, `dashed`; `Chart.Data` for the remote sisters via `byCategory names series`
  or `byDate dates series`; `segment label value` (+ `segmentSlot`, `segmentTone`);
  `pointSeries name [ point x y |> pointSize s |> pointLabel l ]`; `grid { rows, columns,
  cells : List (List (Maybe Float)) }` for a heat map.
- Axes: `categories names` or `dates listOfDate` (a time axis: unevenly spaced days are
  placed in time, ticks by day/week/month/quarter/year, a dashed line over gaps); `yMin`,
  `yMax`, `includeZero`, `maxLabels`, `unit`, `valueFormat`, `xAxisLabel`, `yAxisLabel`,
  `xMin`, `xMax`, `xValueFormat`, `sizeLabel`.
- Line/bar options: `area`, `pointsOnHover`, `stacked`, `horizontal`, `valueLabels`,
  `legend`, `hideLegend`. Combo: `asBars`, `asLine`, `secondaryAxis`, `secondaryUnit`,
  `secondaryValueFormat`, `secondaryYMin`, `secondaryYMax`.
- Donut/gauge/meter: `centerLabel`, `centerCaption`, `range lo hi`, `thresholds [ ( value,
  tone ) ]`.
- Events and states: `annotations [ annotationAt moment label, annotationOn category label ]`
  marks deploys and the like on line, bar and combo charts (said in the trend note and
  tooltip); `joined` and `labelled` draw a point series as a labelled route; `states [ {
  upTo, label, tone } ]` colours heat map cells by named states.
- Common: `title`, `description`, `ariaLabel`, `id`, `width`, `height`, `tone`,
  `settings`, `emptyText`, `onRetry`, `onSelect (Int -> msg)` (click or Enter on a
  category or segment: the drill-down hook; the app shows the selection itself).
- Limits: eight palette colours then they repeat; a line above 1000 categories is drawn
  from 500 buckets (peaks kept; `onSelect` sends a real index); bar, combo and scatter
  are not bucketed: keep them to a few hundred points; the time axis is `Date` (days), so
  an hourly or minute series uses `categories` with formatted labels and is evenly spaced;
  no Home/End keys (open decision 4.3).
- NOT: no zoom, pan, brush or range selection; no crosshair shared between charts; no
  threshold lines beyond `referenceLine`; no pie (use
  `donut`), histogram helper, box plot, candlestick, treemap, sankey, radar, funnel or
  geographic map; no chart export to image; no legend toggling of series (check the doc);
  do not place a chart inside a clickable card.
- Suits: every dashboard (line/bar/combo with `dates`), SLA and on-time gauges, backlog
  burn-down (line), aged receivables (stacked bar), attendance or load heat maps
  (weekday x hour), usage scatter, sparklines in `Stat.trend` and table `custom` cells.

**Klar.Timeline**. Vertical history grouped by day: `view`, `viewRemote`; `event`,
`dayEvent` (arguments: check the doc), `withDescription`, `withTone`, `withIcon`,
`withAuthor`, `withAuthorImage`, `withDetails`, `withHref`, `withOnClick`; `compact`,
`ungrouped`, `maxHeight`, `loadMore`, `total`, `onRetry`, `emptyTitle`. NOT: it is not a
roadmap or Gantt: vertical, newest first, no bars over time.
Suits: activity feeds, incident timelines, shipment tracking events, employee history.

**Klar.Avatar** (`view attrs name`, `group`, `entry`, `withImage`, `maxShown`, `size`,
`square`, `image`, `icon`, `status`, `online`/`away`/`busy`/`offline`, `initials`) and
**Klar.JsonViewer** (stateful: `init`, `update`, `view Msg attrs state value`,
`expandAll`, `toolbar`, `findBox` (find in keys and values, "3 of 12", Previous/Next), `rootLabel`, `maxDepth`, `maxItems`, `maxStringLength`; for
webhook payloads, API responses, log records).

**Klar.Indicator** (stateless). A small count or dot on the corner of another element:
`count attrs n element`, `dot attrs isOn element`; `tone`, `max` (default 99, then
"99+"), `showZero`, `bottom`, `start` (the other corners; default is top end), `round`
(for a round element such as an avatar), `pulse` (something going on right now; use
sparingly), `ariaLabel`, `id`, `settings`. Always draw it, also at zero, so the wrapped
element keeps its focus when the count changes. When the element is a button or a link,
give the indicator an `id` and put `aria-describedby` with that id on the element
(`Button.htmlAttrs`), or nobody who moves with Tab hears the count; with a `Tooltip` on
the same element both ids go in the one attribute.
NOT: a change of the count is not announced (use `Toast` for news); not for a count
that stands on its own in a row or a table cell (`Badge.count`, `Badge.status`,
`SideNav.withCount`, `Tabs.withCount`) and not for presence (`Avatar.status`); the mark
sticks out of the element, so a container with `overflow: hidden` (a tab strip, a table
cell) cuts it; the wrapper is as wide as its content, so it does not go around a
full-width row.
Suits: the notification bell in the header (with `NotificationCenter` in a `Popover` or
`Drawer`), unread or new marks on icon buttons, a "changed" dot on an avatar, a live
mark on a running job.

**Klar.ShowMore** (stateful). Long content cut to a few lines with a "Show more" button
that opens the rest in place: `init id`, `update`, `view Msg attrs state [ content ]`,
`measure`; `lines n` (default 4) or `maxHeight px`, `moreLabel`, `lessLabel`,
`settings`; `isExpanded`, `setExpanded`. The button only appears when the content is
taller than the cut. The whole content stays in the page, so screen readers and
find-in-page reach it, and the block opens by itself when focus or a find lands in the
cut part. Run `measure` when the content of a block that stays on the page changes and
on `Browser.Events.onResize`; give a new `init` when the block shows another record.
NOT: not for several sections with headings (`Accordion`) and not for one line cut with
an ellipsis (`Text.truncated`); it does not load the rest from the server (the full
content must already be in the view); one state per block, so a list of many long texts
needs a state per row (a `Dict` by id), or `Table.expandedRow` instead; no animation.
Suits: a long description on a detail page, the body of a comment or a ticket message,
order or delivery notes, a long audit detail, a postmortem summary on an overview.

### 2.18 Files

**Klar.UploadQueue** (heavy, stateful staging + app-owned queue).
- `view Msg attrs { label, ids, uploads : List (Upload id), onAdd : List File -> msg }
  state`; `init`, `update`, `files`, `rawFiles`, `rejected`, `canAdd`, `clear`,
  `focusNext`.
- Entries: `upload { id, file = { name, size, mime } } |> withStatus status`; statuses
  `pending`, `transferring { sent, total }`, `completed`, `failed problem`, `cancelled`.
- Attributes: `accept`, `maxSize`, `maxFiles`, `disabled`, `onStart`, `onStartAll`,
  `onRetry`, `onRetryAll`, `onCancel`, `onRemove`, `settings`.
- The app owns everything on the wire (recipe 9, `website/HTTP.md`): `Http.request` with
  `Http.filePart` and a `tracker`, `Http.track` for progress, a ticket per transfer,
  `Http.cancel`, an Idempotency-Key so a retry does not duplicate, `Klar.focus queueId
  NoOp` when a focused button disappears. Go: multipart `POST`, a size limit, bytes in
  SQLite (kitchen-sink stores up to 5 MiB per file).
- Preview: `withPreview url` on an entry shows a thumbnail from a URL the app owns.
- NOT: no upload by itself, no automatic retry, no resume or chunking, no file viewer; a `File` cannot be restored after a reload.
- Suits: proof of delivery (Fleet), ticket and expense attachments, employee documents,
  CSV import (stage, upload, then show the server's parsed plan in a Table/DataGrid).

### 2.19 Processes and state

**Klar.Workflow** (heavy, data). `Definition id = { title, nodes, edges, ownerRole }`;
`Node id = { id, kind, title, instructions, inputKey, outputKey, waitSeconds, state,
performerRole, approverRole }`; `Edge id = { from, to, label, maxVisits }`. Build with
`node id kind title`, `edge from to label`, `loop maxVisits from to label` and record
update syntax. Kinds: `input`, `ai`, `human`, `task`, `decision`, `wait`, `output`;
`kinds`, `kindKey`, `kindLabel`, `kindIcon`. `validate` + `issueText`, `find`, `outgoing`.
Every cycle must be bounded (`loop n`).

**Klar.Workflow.Codec**. `encode ids definition`, `decoder ids`: versioned JSON for the
API and SQLite; the decoder accepts incomplete drafts.

**Klar.Workflow.Engine** (pure Elm). `Run id` record (`active`, `status`, `context`,
`nodeStates`, `attempts`, `traversals`, `error`, `revision`); `Status = Running |
AwaitingInput | Waiting | Paused | Succeeded | Failed | Cancelled`; `start runId
definition context`, `complete`, `choose` (arguments: check the doc), `fail`, `retry`,
`pause`, `resume`, `cancel`, `available`, `current`. It runs in the browser only. A
durable server run needs a Go runner written by the app (Harbor has a small ordered
runner; that duplication is expected). A simulator ("try this workflow") can use the
engine directly.

**Klar.WorkflowBuilder** (controlled, view-only). `view ids attrs definition`;
`selected`, `onSelect`, `onAdd (Kind -> msg)`, `onChange (Definition -> msg)`,
`readOnly`, `id`, `settings`. A vertical ordered editor with a node palette, explicit
branches, bounded return arrows and an inspector. The app owns the definition, the
selection and new ids (pair with `History` for undo). NOT: no free canvas, no drag to
position nodes, no zoom, no custom node kinds or custom inspector fields beyond the
`Node` record.

**Klar.WorkflowRun**. `view attrs run`, `viewRemote attrs remoteRun`; `selected`,
`onSelect`, `onRetry`, `id`. Shows the active step, context and attempt history of a run
snapshot (the Go server must answer JSON the app decodes into `Engine.Run`).
**Klar.WorkflowNode**. One node: `view attrs node`, `onSelect`, `selected`, `status`,
`detail`. For a custom diagram or a list of steps.

**Klar.StateMachine** (heavy, view-only). `Machine id = { states : List { id, label,
terminal }, transitions : List { from, to, event }, current }`; `transition "approve"
machine` returns `Maybe (Machine id)`; `view [ onTransition Fire, settings .. ] machine`
draws the diagram with a button per enabled event. The app owns state and persistence;
the server validates the same transitions. NOT: no guards, no roles per transition, no
parallel states; small machines only (a handful of states). Suits: the status of an
invoice, ticket, shipment, leave request, incident or feature flag shown on its detail
page, with the allowed next actions.

Suits (2.19 as a whole): Helpdesk automations, People onboarding, Ledger period close,
Fleet exception handling, Console provisioning, Harbor processes. At most one or two apps
should spend slices on a workflow designer; the others use `StateMachine`.

### 2.20 AI

**Klar.AiChat** (heavy, stateful composer; transport-neutral). `view Msg attrs { label,
ids, messages : Remote (List (Message id)), status } state`; `message { id, role, author,
body }`, `Role = User | Assistant | Tool`, `Status = Idle | Generating | Interrupted |
Failed String`; `init`, `update`, `draft`, `setDraft`, `reset`; `onSend (Submission ->
msg)`, `submissionText`, `acknowledge`, `onStop`, `onRetry`, `maxLength`, `content (id ->
Html msg)` (embed a table, a `JsonViewer` or an `AiReview` in a message), `settings`.
Streaming = the app appends chunks to the same message id. Enter inserts a newline; only
Send submits.

**Klar.AiReview** (heavy, stateful). Per-proposal approve/reject with evidence:
`proposal { id, revision, title, before, after, rationale, sources }`, `source { label,
url, excerpt }`, `init`, `update`, `reset`, `decisions ids proposals state`, `Decision =
{ id, revision, approved, reason }`; `onSubmit`, `saving`, `errorMaybe`, `discussion`,
`onRetry`. Rejection requires a reason.

NOT (both): no provider, no network, no streaming transport, no tool execution. The apps
are demos built unattended: no real model may be called. An "assistant" feature must be a
deterministic Go endpoint (rule-based suggestions: categorise a ticket, propose a ledger
account, suggest a route) that is labelled as such in the UI and README. Elm has no
server-sent events without a port: "streaming" is polling or chunked replies the app
reads with timers.

### 2.21 Icon library

`Klar.Icon.Library` lists all; categories as in the header of this sheet (314 more icons
by the category counts). Import the category module and use the value. Names must be
looked up, not guessed: `Icon.truck`, `Icon.map`, `Icon.list` and `Icon.layers` are in
`Klar.Icon` itself; `Icon.map` is an icon, not a map component.

### 2.22 The 141 non-icon modules (for cross-checking)

Klar; Theme, Color, Settings, Locale, Layout, Card, Text, Icon; Button, Menu, Menubar,
ButtonGroup, ToggleGroup, SplitButton, Link, Kbd; Badge, Tag, Alert, Spinner, Skeleton,
Progress, EmptyState, ErrorState, NotificationCenter; Form, Form.Spec, Form.Layout,
Form.Submission, Form.Check, Field, Validate; TextInput, TextArea, NumberInput,
PasswordInput, PinInput, SearchInput, TagInput, FileDrop, InlineEdit, Checkbox,
CheckboxGroup, Radio, Switch, Slider, SegmentedControl, MaskedInput, Money, MoneyInput, QuantityInput;
Select, Ids, MultiSelect, Autocomplete, VirtualList, Picking, TreeSelect, Cascader,
Transfer; Date, DatePicker, DateRangePicker, TimePicker, DateTimePicker, Calendar,
TimeGrid, Recurrence, RecurrencePicker; Table, DataGrid, Budget, Pagination, ListItem,
Tree, CardList, WorkQueue; Overlay, Modal, ConfirmDialog, Drawer, Toast, Popover, Tooltip,
ContextMenu, CommandPalette, ShortcutHelp; AppShell, SideNav, PageHeader, Breadcrumbs,
Tabs, Stepper; Accordion, Toolbar, DescriptionList; Sortable, Splitter, Kanban;
StatusPage, BulkBar, LeaveGuard, History; Markdown, MarkdownEditor, Diff, Compare,
AuditLog, ConflictResolver, CodeBlock, CommentThread; PermissionMatrix, ApprovalFlow;
Stat, Chart, Timeline, Avatar, JsonViewer, Indicator, ShowMore; Rule, RuleBuilder,
FilterBar, SavedViews, ServerList; Remote, RemoteView, Search, Format, Shortcut; AiReview, AiChat; UploadQueue;
Workflow, Workflow.Engine, Workflow.Codec, WorkflowNode, WorkflowBuilder, WorkflowRun,
StateMachine. (Each is `Klar.<Name>`.)

---

## 3. Names that do NOT exist as exposed modules

Checked against `elm.json` of this tree (and `src/Klar/` for the starred ones).

| Assumed name | In this tree? | Use instead |
|---|---|---|
| Map / geographic map* | No | None. Show places as a `Table`/`ListItem` of stops with addresses, distances from the server, and an ordered route in a `Sortable` or `Timeline`. Do not promise a map in a SPEC. Mark `-- KLAR GAP`. |
| RichText / WYSIWYG editor* | No | `MarkdownEditor` (text area + toolbar + preview) and `Markdown`. |
| Gantt / roadmap timeline* | No | No horizontal time bars anywhere. A roadmap is a `Table` with `groupBy` quarter and date columns, a `TimeGrid.month` of milestones, or a `Chart.bar` with `horizontal`. `Timeline` is a vertical event history. |
| Scheduler* | No module of that name | `TimeGrid` with `resources` (columns per resource, day/week) is the scheduling surface. No resource rows over a horizontal time axis. |
| Dashboard grid (drag/resize widgets)* | No | `Layout.grid` + `Card` + `Stat` + `Chart`. A user-chosen tile order can be a `Sortable` list in settings. |
| PDF (viewer or generator)* | No | The Go server may generate a file; the client links to it with `Link.download`. Otherwise a print-friendly page. `Table.exportCsv` is CSV only. |
| Notifications push* | No | `NotificationCenter` (inbox, app-fetched) + `Toast`. New items arrive by polling (recipe 7). |
| WebSocket / live updates* | No | Klar has no ports. Poll with `Process.sleep` and a generation counter (recipe 7) or `Time.every` + `Browser.Events.onVisibilityChange`. |
| DragDrop (general)* | No | `Sortable` (one list), `Table.columnMenu` (header drag), `TimeGrid` gestures, `DataGrid` range drag and fill handle, `FileDrop` (files), `Splitter`. `Kanban` has NO drag; `Tree` has no drag. |
| Spoiler* | No module of that name | `ShowMore` (one long block cut to a few lines), `Accordion`, or `Table.expandedRow`. |
| CopyButton / Clipboard | No | Pure Elm has no clipboard: a read-only `TextInput` the user selects. |
| Klar.Grid | No | The editable grid is `Klar.DataGrid` (import as `Grid`); `Layout.grid` is layout. |
| Dialog, Dropdown, Notification, Input | No | `Modal`/`ConfirmDialog`, `Menu`/`Select`, `Toast`/`NotificationCenter`, `TextInput`. |
| Wizard | No | `Form.Spec.step` + `Form.stepper` + `Form.stepBody`. |
| Router, Http, Auth, Store, I18n | No | App code; `AppShell` reports the address; `Locale.pick` for own text. |
| ColorPicker, Rating, Carousel, Image/Lightbox, Video, Signature pad, Barcode/QR, Emoji picker, Tour | No | Not available; leave out or mark `-- KLAR GAP`. A colour choice is a `Select` with `withColor` over a fixed list. |
| Org-chart diagram, network/graph diagram, flowchart canvas | No | `Tree` (indented), `WorkflowBuilder` (vertical, ordered), `StateMachine` (small). |
| Pivot table, tree table, spreadsheet formulas | No | `Table.groupBy` (one level, client mode); `DataGrid` has no formulas. |
| Calendar event month view as `Klar.Calendar` | No | `Calendar` only marks days; events in a month are `TimeGrid.month`. |
| Tree-shaped `Timeline`, `Stepper` with content | No | `Stepper` draws the steps only; the body is the app's (`Form.stepBody`). |
| `Klar.Internal.*` | Exists but forbidden | Never import. |

Functions people assume that are not in this tree: `ServerList.empty`; `Calendar.onOpen`; `Money.format`
(it is `Money.toString`); `Table.minor` (use `Table.money` with a decoded `Money`);
`Menu.item` with an href; `Kanban` drag attributes; `Chart.pie`; `Select.onChange`
(compare `Select.value` before and after `update`).

---

## 4. Known limits and open decisions that affect the apps

### 4.1 Arrived from track A (in this tree since the merge at `defc261`, checked 14 Dec in `src/`)

From HANDOFF-B.md "Notes from track A (run 20)". All three below exist now: use them. Where
the text says "until then", that time has passed; the workaround is only what older app
code still has and a slice may replace.

- `Settings.encodePreferences` / `Settings.preferencesDecoder`: JSON `{locale, mode,
  density}`. Until then each app stores those three itself. Plan the server field or
  localStorage key with exactly those names so the later switch is small. Ledger stores
  "language" and People/Tracker store "theme": they are to migrate to `locale`/`mode`, and
  the servers must allow density `normal`.
- `Rule.valuesOf fields "status" request.rule : Maybe (List String)` (choice fields only).
  Until then the app walks the `Rule` tree (Helpdesk's `ruleValues`).
- `Date.posixFromIso` / `Date.posixToIso` for server timestamps; `Format.iso8601` is
  REMOVED there. Do not use `Format.iso8601` in new code. Simplest: timestamps as Unix
  milliseconds in the API.
- Arrived in runs 23-24 (from the commit messages; read the module doc for the signature):
  `Table.onKey`, `Table.groupOrder` and `Table.groupSubtotals`; `WorkQueue.loadingMore`;
  `ServerList.rowsAdded` and `ServerList.showNewRows` (live tail), `ServerList.setTotals`
  and `totals` (the server's totals); `CommentThread.event`, `internal`, `menu`, `editing`
  and `commentId` (internal notes, system lines, a menu per comment, editing in place);
  `MarkdownEditor.insert` (text chosen at run time at the caret); `PermissionMatrix.refused`
  (a change the application refused); `AuditLog.withActingAs`; `ApprovalFlow` returned
  decisions and deputies; `Form.rejected` keeps a server problem it cannot place in the
  summary without blocking the form; `Tree.withAmount` (a right-aligned amount at the end of
  a row, such as a balance).
- RECIPES recipe 10 (path routes with `AppShell`): this tree's RECIPES.md ends at 9.
- Docs: `PasswordInput.onEnter` already cancels Enter (use `onEnter` or `onSubmit`, one
  message); `ServerList` deferred start (keep `.state`, call `refresh`); 401 before `got`.
- klar-lint warnings `missing-settings`, `table-without-aria-label`,
  `tabs-without-aria-label` (208 hits in apps at that time; exit code unchanged).

### 4.2 Hard limits to plan around

- Languages: English and Norwegian Bokmål only. No right-to-left support (decided not to
  add in run 19).
- Themes: ten fixed themes, light and dark each; no custom brand colours.
- No ports in Klar: no clipboard, no local storage, no WebSocket, no file reading. An app
  may write a small port for localStorage (several do), nothing more ambitious.
- `Table.groupBy` is client mode only; server-mode footers cover the current page only;
  `Table.exportCsv` in server mode exports the page (full export is a Go endpoint, fed by
  `Table.selection` / `ServerList.target`).
- `DataGrid`: no add/remove rows, no sort/filter, no server paging, no formulas.
- `Kanban`: no drag gesture, no swimlanes; first 50 cards per column drawn.
- `TimeGrid`: no recurrence expansion, no Gantt/horizontal timeline, month span is
  read-only, keep drawn cells under about 3 000, needs a zone with clock changes.
- `Calendar`: marks only; needs `setToday`.
- `Chart`: stateless; no zoom/brush; bar/combo/scatter to a few hundred points; lines are
  bucketed above 1000 points; time axis is days.
- `WorkQueue` and `AuditLog` search only what is loaded.
- `ApprovalFlow`: concrete approvers, not role pools; the server enforces.
- `Workflow.Engine` is Elm only: a durable Go run duplicates the logic.
- Numbers: Norwegian `10.000` and `1.234` are refused as unclear in `NumberInput`,
  `MoneyInput`, `Table.filterRange` and `Rule.parseNumber` (DECISIONS run 2 and 3). Seeds,
  tests and help text must use `10 000` or `10000`.
- Width: plan list screens for about 1000 px of table (8 to 9 columns); the shell's
  sidebar becomes a drawer below 900 px.
- A detail page whose real title is remote data cannot make it the `h1`: use a stable
  title (the record's key or type) in `PageHeader.title` and the remote name as subtitle
  (Tracker finding 5).
- `Select` keeps the value in the state and the options in the view: after loading a
  record call `Select.setOption` (or `Form.setOption`) so the label shows before the
  options arrive.
- Checkbox/Button during a request: use `readOnly` / `ariaDisabled` so focus is not lost
  (Northstar finding).

### 4.3 Open owner decisions (do not build around them)

- RTL direction (`Settings.withDirection`) and `Calendar.onOpen`: not added.
- Chart Home/End/PageUp/PageDown: not added (a chart has no state).
- Input border contrast below WCAG 1.4.11 and `border-strong`: the owner's call
  (DECISIONS run 15/16); apps must not patch it with CSS.
- `Table.Msg` wrapping, DataGrid fill series (1, 2, 3), TimeGrid "carry a move into the
  next period": on track A's list, not available.

### 4.4 Findings from the existing apps that every plan should absorb

- Server lists: use `ServerList` from the start (Fleet, People and Tracker hand-wired a
  server `Table` and each wrote the same glue; People used `Table.filterSelect` and mapped
  filters by hand). One filter language: the filter bar's `Rule`.
- `Rule.choiceField` wants a row accessor even when the server filters: use `bareField` or
  `\_ -> ""` (Helpdesk).
- `SavedViews` holds Rule + Query + Layout as JSON (`SavedViews.encode`): store that JSON
  per user in SQLite, not a query string (Helpdesk left this open).
- Typed copy modules (`type Key = SignOut | ...` exposing constructors) clash with `Msg`
  constructors: prefix messages with a verb or suffix copy keys (Fleet, People).
- Sort column ids are the server's sort keys: keep one shared list and test it in Go.
- Money: decode minor units + currency into `Money` and use `Table.money` (Ledger fell
  back to formatted text and lost sorting and sums).
- Icons: look names up; do not guess (Ledger, Tracker).
- Sessions: a second tab can change the session; every API request should carry or check
  the expected actor/organisation, and a 401/403 must clear cached content (Harbor).
- Mutations: Idempotency-Key per logical command, kept until the draft changes, so a retry
  after a lost reply does not duplicate (Harbor, Tracker). A late save acknowledgement
  must not overwrite newer input (Harbor).
- `Submission.view` needs an error summary beside it (Harbor; now a lint rule).
- Go tests and seeds are slow when five lanes build at once: keep test seeds small and
  lower password-hash rounds in tests (LOG-B).
- None of the five new apps had been driven in a browser at S2 (compile and lint only):
  each plan needs an early slice that opens the app and fixes what the first real run shows.
- RECIPES says no consumer wizard exists yet: at least two apps should build a real
  `Form` wizard with a review step.
- Northstar still has its own `apps/calendar/src/Grid.elm` (inline styles, English only):
  replace it with `Klar.TimeGrid`; its remaining `KLAR GAP` (a coloured checkbox swatch)
  stays an app composition.

---

## 5. Screen type to modules (quick map)

| Screen | Modules | Notes |
|---|---|---|
| Sign-in | `Overlay.host`, `Settings.scope`, `Card`, `Form.Layout`, `Form.Submission`, `TextInput`, `PasswordInput`, `Alert` | One submit path; demo-user buttons call `PasswordInput.setValue`. |
| App frame | `AppShell`, `SideNav`, `Menu` (user), `CommandPalette`, `Shortcut`, `ShortcutHelp`, `Toast`, `Avatar` | All overlays in `AppShell.overlays`. |
| Main list (10 000+ rows) | `ServerList` (`viewTable`, `viewFilterBar`, `viewSavedViews`), `PageHeader`, `Drawer` or a detail route | Deep link with `toQueryString`. Bulk through `target`. |
| Bounded list with groups and sums | `Table` client mode, `groupBy`, `footerSum`, `exportCsv`, `prepareRows` | Trial balance, sprint backlog, class list. |
| Log explorer (1 000 000 rows) | `ServerList.initScrolling`, `FilterBar`, `Splitter`, `JsonViewer`, `Chart.barRemote` (histogram from the server) | The server may generate rows by formula as kitchen-sink does. |
| Detail page | `PageHeader` (+ `tabs`), `Tabs`, `RemoteView`, `DescriptionList`, `Card`, `Badge`, `StateMachine`, `Timeline`, `AuditLog`, `CommentThread` | h1 outside the remote body. |
| Create / edit | `Form`, `Form.Spec`, `Form.Layout`, `Form.Submission`, `LeaveGuard`, `ConflictResolver`, `Toast` | Version + 409 flow on at least one record type per app. |
| Line items | `Spec.rows` (few rows, rich fields) or `DataGrid` (many rows, keyboard entry) | Totals with `Money.sum`, drawn by the app. |
| Wizard | `Spec.step`, `Form.stepper`, `Form.stepBody`, `Form.advance` | Last step has no ticket (recipe 5). |
| Spreadsheet-like editing | `DataGrid` + Save bar (`canSave`, `changes`, `accept`) or row saves (`saves`) | App adds rows with its own button. |
| Dashboard | `Layout.grid`, `Stat` (`remote`, `trend`), `Chart.*Remote`, `Card`, `Alert.stale`, `DateRangePicker`, `SegmentedControl` | One Remote + retry per tile; `Chart.onSelect` drills into a filtered list. |
| Triage / inbox | `WorkQueue` or `Splitter` + `ListItem`/`VirtualList`, `MarkdownEditor`, `SplitButton`, `Shortcut` | Keyboard first. |
| Board | `Kanban` (+ `Drawer` for the card, `ContextMenu`) | "Move to…" panel, not drag. |
| Schedule | `TimeGrid` (+ `Calendar` as mini-month, `SegmentedControl` for the span, `Recurrence`, `RecurrencePicker`, `ConfirmDialog`) | Server validates conflicts. |
| Hierarchy admin | `Splitter` + `Tree` + detail `Form`; pickers `TreeSelect` / `Cascader` | No drag re-parenting: a "Move to" action with a `TreeSelect`. |
| Roles and access | `PermissionMatrix`, `Table` of users, `Transfer` (members), `Modal` invite form | Server enforces. |
| Approvals | `ApprovalFlow`, `ConfirmDialog` (reject reason in `body`), `WorkQueue` inbox | `deciding`, focus back to the flow id. |
| Rules / automation | `RuleBuilder` (+ `matchCount`), `Spec.conditions`, `Spec.rows`, `Rule.describe` in lists | Outcome fields are the app's. |
| Processes | `WorkflowBuilder` + `History` + `Workflow.Codec`; `WorkflowRun`; `StateMachine` | Go runner is app code. |
| Files | `UploadQueue` (several, progress) or `FileDrop` in a form | elm/http multipart, tickets. |
| Import | `Stepper`, `UploadQueue`, server-parsed preview in `Table`/`DataGrid`, `Alert`, `Progress`, polling (recipe 7) | CSV parsing in Go. |
| Compare / review | `Compare`, `Diff`, `AiReview` | |
| Settings | `Tabs` or `Accordion`, `SegmentedControl`/`Radio` (language, mode, density), `Select` (theme), `Switch`, `Form` (profile) | Persist; apply at once. |
| Notifications | `NotificationCenter` in a `Popover` or `Drawer`, `Badge.count` on the bell, `Toast` | Polling. |
| Errors and edges | `StatusPage` (404, 403, 500), `EmptyState`, `ErrorState`, `Alert.banner` | Every route. |
