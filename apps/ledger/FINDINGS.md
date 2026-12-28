# Ledger: findings about Klar

Friction met while building the first slices as a consumer of the public API.
Format: what, where, workaround. Nothing in the library was changed.

1. **A `ServerList.State` cannot be created without its first request.**
   Where: `Main.init` and `signedOut`. The model needs a state before the page that owns
   the list is opened, but `ServerList.init` returns a `Step` whose requests must be sent.
   Workaround: keep `(ServerList.init "accounts" []).state` as a placeholder and call
   `ServerList.init` again, once, when the route is entered (`enter`, guarded by a
   `...Started` flag). A `ServerList.empty` (a state that has asked nothing) would remove
   the flag.

2. **Money columns need a `Money.Money` per row, and `Money.fromMinor` returns a `Maybe`.**
   Where: `accountColumns`, `journalColumns`. Amounts arrive as integer minor units with
   a currency code, so a `Table.money` column needs `Maybe.withDefault` on every row.
   Workaround: `Table.text` with a formatted string (`Money.toAmountString`) plus
   `Table.alignRight`. A `Table.minor : ColumnId -> String -> (row -> (String, Int)) ...`
   would fit servers that send minor units.

3. **Settings are not persisted by Klar, so a language or mode choice needs a port.**
   Where: `Main.savePreferences` and `public/boot.js`. This is by design (Klar has no ports), but
   every application writes the same ten lines; an opt-in `Settings.encode` / `Settings.decoder`
   pair would at least fix the keys.

4. **A guessed icon name fails late.** `Icon.landmark` does not exist; the compiler hint
   lists near names. Fine, but the icon index in `ai/` has no search by meaning, so the first
   compile was the lookup (found `Icon.layers`).

5. **`ServerList.Request` has `page` and `limit`, the server wants `page` and `pageSize`.**
   Trivial mapping in `Api.listUrl`; noted because every application writes it.
   Sorting by more than one column (`Table.multiSort`) has no server convention to follow;
   the Ledger API takes one `sort` and one `dir`.

6. **Sign-in form: `Button.submit` inside a `<form>` and `PasswordInput.onEnter` both fire on Enter.**
   Workaround: `SubmitSignIn` ignores a second submit while `submitting` is true.
   Without `onEnter` the password field's Enter would still submit through the form, so
   `onEnter` may be redundant; the docs do not say.

## Library friction, slice S3 (detail screens and forms)

7. **(answered in the library at c7f17302 or before: Spec.label with a function of the locale, ebb7e220; the app's own workaround is replaced only where a later line says so) Field labels of a `Form.Spec` are constants, so a Norwegian form needs an override on every control.**
   Where: every `Spec.text "Name"` etc. in `src/Page/*.elm`. The label is a plain `String` in the
   declaration (a constant, "never in a model"), but the application's language is a runtime setting.
   Workaround: pass `TextInput.label (t settings ...)` (last attribute wins) on each bound control, and
   `FormLayout.labels` for the summary. Not solvable that way: the texts of a `Spec.rows` group in the
   summary ("Line 2, Account: Required") and the group's own label use the declaration's English.
   A `Spec.labelFor : (Locale -> String) -> Spec c o -> Spec c o` would fix both.

2b. **`Table.dateTime` is not in this checkout.** The task note lists it; `src/Klar/Table.elm` has `date`,
   `maybeDate` and `money` only. Audit rows use `Timeline` with a `Time.Posix` (decoded with
   `Date.posixFromIso`), so nothing needed a timestamp column in S3. `Table.money` and
   `Money.minorDecoder` are used for the money columns now (finding 2 is resolved for single-currency
   columns; per-row currency needs `moneyIn`, a decoder that reads the currency field first).

8. **`Spec.text` without `required` produces `Maybe String`, `Spec.number` produces `Maybe Float` even when
   required on the control side.** The field handle is `Form.Field String` / `Form.Field (Maybe Float)`.
   The compiler messages explain it, but "optional text is a `Maybe`" is easy to get wrong in `Values`
   (an empty optional text is `Nothing`, and a server that wants `""` needs `Maybe.withDefault ""`).

9. **(answered in the library at c7f17302 or before: Form.rejected takes "lines.2.debit", c19a3ac; the app's own workaround is replaced only where a later line says so) A 422 for a row field (`lines.2.debit`) needs hand mapping.** `Form.finish` with `Submission.Rejected`
   keeps unknown keys in the summary only. Workaround: split the keys, `Form.finish` the plain ones and
   `Form.rejected` (with `Form.problemInRow`) the row ones; `problemInRow` takes one accessor per call,
   so a `case` on the field name needs one call per branch (the accessors have different types).
   A `Submission.Rejected` that understood `group.N.field` keys (from `Spec.rows` and `serverKey`) would remove it.

10. **(answered in the library at c7f17302 or before: RECIPES 13, b327e80; the app's own workaround is replaced only where a later line says so) `Form.select` over a `Remote` option list needs a retry message the form does not own.**
    `Select.onRetry` takes an application message while the form's messages are `Form.Msg`; the account picker
    in `Page.EntryForm` has its own `ReloadAccounts`. Fine, but there is no hint in `Form.select` docs.

11. **No leave guard on the forms.** `LeaveGuard` needs wiring in `Main` (a dirty flag per page); S3 shows
    `FormLayout.unsavedFlag` only. Left for S4.

## Library friction, slice S4 (dashboard, filters in the address, periods, audit)

12. **(answered in the library at c7f17302 or before: ServerList.setParamNames, c0add34, RECIPES 17; the app's own workaround is replaced only where a later line says so) A filter outside the table has no place in `ServerList`.** Where: `Page.Lists` (invoices), `Page.Audit`.
    `ServerList.setRule` takes a `Rule.Rule`, but status, kind, date range and overdue are plain query parameters
    of this server. Workaround: the page keeps its own filter record, adds it in `Api.listUrlWith` when it sends
    each `ServerList.Request`, and restarts with `ServerList.mapTable (Table.setPage 1)` (which asks again).
    `ServerList.toQueryString` only covers the table and the rule, so the filters in the address are written
    and read by hand (`filtersFromQuery`, `queryOfFilters`), and `Route.queryOf` had to be added.
13. **(answered in the library at c7f17302 or before: RECIPES 16 (page overlays); the app's own workaround is replaced only where a later line says so) `AppShell.overlays` needs the page's overlays mapped by `Main`.** `Page.Periods.overlays` returns
    `Overlay Msg` and `Main.pageOverlays` maps it with `Overlay.map`; easy but a forgotten line is only found by klar-lint.
14. **(answered in the library at c7f17302 or before: close/setFailed, 065624c; the app's own workaround is replaced only where a later line says so) `ConfirmDialog` has no "no longer busy, field error" state.** A 422 on the reason field is shown on the
    `TextInput` in the dialog body, but the only way back from busy is `setFailed`, so the dialog also shows the
    problem banner. A `ConfirmDialog.setIdle` would let the field carry the message alone.
15. **(answered in the library at c7f17302 or before: Chart.categories, fd234be; the app's own workaround is replaced only where a later line says so) `Chart.byDate` needs a `Date.Date`, the server sends `YYYY-MM`.** `Date.fromIso (month ++ "-01")` in
    `Page.Dashboard`; a month-granular axis (`byMonth`) would remove the suffix trick.
16. **A client `Table` with `Table.remote` still needs its `State` in the model** for sorting; the table cannot be
    a pure view. Fine, but easy to miss (the first draft used a constant state and sorting did nothing).

## Slice S3 (run B5)

13. **The route sweep finds nameless buttons and a repeated empty id inside Klar parts.**
    Confirmed in run B9: the nameless button is Klar `Form`'s hidden submit,
    `<button type="submit" class="klar-sr-only" tabindex="-1" aria-hidden="true">`, on every
    form page (`/accounts/new`, `/journal/new`, `/customers/new`, both edit forms, twice on an
    invoice page). It is out of the accessibility tree, so `checkPage` now skips elements under
    `aria-hidden="true"`; the `id=""` part did not show up in the sweep (it is skipped).
    Where: C3 (`checkPage` in `scripts/server.mjs`). On the forms (`/accounts/new`, `/journal/new`,
    `/customers/new`, the two edit forms, an invoice page) one `button` has no accessible name, and
    `/periods` and `/audit` draw elements with `id=""`. The app passes no id or label to these, so the
    parts draw them. The first run's markup is printed by the test; the entries below say which part
    once the test names it. Workaround: the sweep skips `id=""` and reports the nameless buttons.
14. **(Closed in RA, B20: the library answers the address it wrote with no request; `ListKit.written` and its guards are gone, browser 20/20 twice.)** `ServerList.fromQueryString` on a state that has never asked is the only way to start a list at
    an address.** It works (the state asks once and `toQueryString` writes the address back), but the
    page must call it on every address change and write the address only when the step asks, or the
    address and the list loop. Workaround: `Page.ListKit.follow` writes the address only for a step
    with requests. Entry 1 (a state that asks nothing) is answered by `refresh`, as the docs now say.
    Confirmed in run B9 (after the merge 0db2c94): it loops. Each `ReplaceUrl` that `follow` writes
    comes back as an address change, `fromQueryString` asks again (the rows are still loading),
    `follow` writes the address again, and the tab stops answering (C3 timed out on
    `Runtime.evaluate` at the first list). Workaround: `Page.ListKit.written` compares the address
    with `toQueryString` (and the page's own parameters) before `fromQueryString`, and does nothing
    when they are the same and the list has asked. Request: `fromQueryString` should return a step
    without requests when the query equals `toQueryString state`, whether or not an answer is pending.
15. **`StatusPage.pageNotFound` brings its own title and a heading level 2 by default.** The app needs
    the one `h1` of the page there (COMMON 2.8), so it gives `StatusPage.headingLevel 1` and its own
    title text. A `StatusPage.inShell` kind that draws the `h1` itself would remove the call.
    Confirmed in run B9: the Not found case passes (one `h1`, shell drawn, title "Not found").
16. **(fixed in the library: `Link.serverFile`, used in S7 of run B14; the marker is gone) The server's CSV of everything that matches cannot be offered as a link.** `Link.external` takes
    absolute http(s) addresses only, and `Link.internal "/api/customers/export.csv?..."` is taken for a
    route by `AppShell.onUrlRequest`. `Link.download` carries the text inside the link, which would mean
    fetching the whole export first. Workaround (S7): the customers list offers `Table.exportCsv` (what is
    on screen); the route `GET /api/customers/export.csv` exists and is tested. Request: a link target for a
    same-origin file download (an `href` with the `download` attribute), or `Link.internal` that skips the router.

## Slice S7, finished in run B14

17. **`Spec.shownWhen` must come after every `Spec.with`.** Put between two `with` calls it is a type error that
    names the whole builder; the docs say "after the `with` calls", and it means all of them.
18. **`MaskedInput` checks the digits on the client, so the server's own message for a wrong organisation number
    never shows.** The user sees "The check digit is wrong" at once. The browser case was changed to that text;
    the server's rule stays as the second line of defence (a direct write still gets 422).
19. **(Answered in RB: the journal and the customer list now use `ServerList.viewFilterBar`, so the saved views describe the filters.)** **`SavedViews` describes the current rule from the `Rule` alone: with filters that no `FilterBar` owns, the
    list says "no filters" even while a rule is applied.** The views still save and apply the rule. Wanted:
    `SavedViews.view` takes the `Rule.Field`s (as `FilterBar` does) so the description reads.
20. **A `Card.id` and a `Table.init` id of the same text are a duplicate DOM id, and nothing says so until the
    route sweep finds it.** Name them apart (`-card`, `-table`).
21. **The InlineEdit display button is named "Edit <label>: <text>", so a test finds it by "Edit Notes".**


## Slice S9, run B16

22. **(answered in the library at c7f17302 or before: Spec.label, 27428e6; the app's own workaround is replaced only where a later line says so) A label given to `Form.textInput` with `TextInput.label` did not replace the label the `Spec` field was declared with.**
    The page showed "Name*" for a field declared `Spec.text "Name"` although `TextInput.label "Name (English)"` was given
    (and listed in `FormLayout.labels`). Workaround: the `Spec` label is the English text; a Norwegian label for such a field
    needs the label of the field to follow the locale. Request: the label of the attribute should win, or the docs should say it does not.
23. **(answered in the library at c7f17302 or before: Form.treeSelect, run 31; the app's own workaround is replaced only where a later line says so) `TreeSelect` is not a `Form` field, so a server error on it has no place to land except `Form.outside`.**
    The account form keeps the parent in a `TreeSelect.State` and gives the server's `parentId` message to `Form.outside` as a
    hand-written `Problem` whose `field` is the select's DOM id. It works, but `Form.isDirty` does not know the tree select either,
    so `isDirty` compares the chosen value with the loaded one by hand. Wanted: a `Spec.treeChoice` field.
24. **(answered in the library at c7f17302 or before: readOnly + hint, 3e7a710; the app's own workaround is replaced only where a later line says so) Disabled or read-only controls need a reason text that the component does not draw.** A system account's locked fields show
    their reason as the field `hint`; there is no "locked" state in `TextInput` or `Select` with a tooltip slot.

## Slice S10, run B16

25. **(answered: the segments wrap) `SegmentedControl` offers no overflow for many options.** The journal's source filter has six choices and fits only on a wide
    window; there is no collapse into a `Select`. Workaround: six short labels. Wanted: a `SegmentedControl` that falls back to a menu when it does not fit.
26. **`SavedViews` still cannot show the filters (finding 19) and the journal repeats the customers page's 60 lines of rule-to-filter
    mapping.** `ruleOf`, `filtersOf` and `fields` are copied between `Page.Customers` and `Page.Journal`. Wanted: `ServerList` or `FilterBar`
    that owns filters in the address, so a page writes the filters once.

## Slice S11, run B17

27. **(fixed in S16: the library answered at 7a444c59, `swallowedSave` is deleted and J1/J2 pass with Mod+Enter through `Shortcut` alone) The grid prevents Mod+Enter and Mod+Shift+Enter on a focused cell that is not being edited, so `Shortcut` never sees them.**
    Where: `Page.JournalNew.swallowedSave` (removed). `Klar.DataGrid` treats "Mod+Enter" like an unbound Enter (a key that goes nowhere) and
    prevents its default, and `Klar.Shortcut` ignores a key whose default was prevented, even for a shortcut marked `inInputs`.
    While a cell is being edited the key reaches the shortcut. Workaround: a `keydown` handler on the element around the grid that
    acts only when `defaultPrevented` is already true (so a key the shortcut handled is not handled twice). Wanted: the grid leaves
    keys with Mod and Enter alone (or `Shortcut` fires for a key the grid only swallowed).
28. **(answered in the library at c7f17302 or before: docs, 7a444c59; the app's own workaround is replaced only where a later line says so) A synthetic `ClipboardEvent` does not paste into the grid (the plan's recipe for J2).** The grid reads a paste from the `input`
    event (`inputType: insertFromPaste`) of its hidden box, not from `paste`; `page.paste` therefore only types the text, which
    starts editing the cell with the whole text. J2 sets the box's value and dispatches `new InputEvent('input', { inputType:
    'insertFromPaste' })`, which is what Chromium sends for Ctrl+V. Wanted: the module doc says so (Clipboard section), or the grid
    also takes a `paste` event's `clipboardData`.
29. **(answered in the library at c7f17302 or before: changes/problems/canSave include the open edit, 7a444c59; the app's own workaround is replaced only where a later line says so) A cell being edited holds text the application cannot read, so a save shortcut has to commit it first.** `Mod+Enter` while
    typing: the page moves the focus to the Post button (leaving the text box commits) and saves when that message arrives.
    Wanted: `Grid.commit : State id -> State id` (or the text of the edit in `changes`).
30. **`Grid.choice` for the VAT code works with bare codes** ("3" is one label and the start of "31"; the exact label wins), so a pasted
    code is accepted. **The account column is `Grid.text` on purpose** (gap 1 of the plan: a `choice` takes only a whole label), and the
    name beside it is a `Grid.computed` column (better than the plan's read-only text: it follows the typing). A `serverChoice`
    would also have worked; the chart is 112 rows and is loaded once, so the page checks the code itself and lists problems.
31. **The grid never adds or removes rows** (gap 2): the page keeps eight rows and adds four when the last is used, and removes a
    row by dropping it from the rows, `Grid.revertRow` and `Grid.focusAfterRemoval`. Works; a `Grid.addRows` or a paste that grows the grid
    would remove the page's own bookkeeping (a paste skips cells beyond the last row; the example's 6 lines fit the 8 rows, and the
    read-only name column makes the status line say "Pasted 30 of 36 cells").
32. **(answered: the columns are read at view time; used since 25 December) A foreign currency rebuilds the money columns.** `Grid.money` takes the currency when the column is made, so changing the
    currency writes the typed text into the rows, reads it again in the new currency and calls `Grid.revertAll` (which also ends the
    undo history). Wanted: a column whose currency follows the row or the page without losing typed text.
33. **(answered in the library at c7f17302 or before: Remote.map3, 4ffba0c9 (used in InvoicePrint); the app's own workaround is replaced only where a later line says so) No `Remote.map3`, and no tuple of four** (S12). The print page needs three loads (invoice, customer, company) before it can
    draw; `Remote.map2` twice with a pair works. Wanted: `Remote.map3` (or `Remote.combine`), since a document built from several
    answers is common.
34. **(answered in the library at c7f17302 or before: RECIPES 15 "A table on paper", 6ca29885; the app's own workaround is replaced only where a later line says so) `print.css` cannot style Klar parts, and nothing says which parts print well.** The print page uses `Text`, `DescriptionList`
    and `Layout` and plain `table` elements for the lines and the VAT summary (the app's own wrapper classes only). `Klar.Table` needs a
    state and draws a toolbar that the page would have to hide by a Klar class name; a `Table.printable` view (no state, no controls)
    would let the app keep to `Klar.Table`. Also: `Button.href` with `Button.newTab` worked for the Print button.
35. **Seed and cores (S12 left).** `issueCore` and `payCore` exist; the seed still posts all VAT of an invoice to 2700 and each payment's
    base amount on its own, so `backfillInvoiceBases` computes `base_claim` and `base_settled` from the posted lines after the seed.
    S17 should make the seed call the cores.
36. **Invoice editor (S13).** No library gap found. `Page.InvoiceEditor` is 1001 lines after `elm-format` (bar 800): the view and update want one module because they share the model; the totals and the line view could move out once `Select` hits are a small type of their own. The totals are computed in the client with the server's rule (VAT per rate group on the group net) and `Ledger.Vat` is not used; a test that the client and the server agree on a mixed-rate draft is left.
37. **(answered: `Form.chosenOption`; used since 25 December) The Create row gives the form no text** (S13, B19 L21). `Select.creatable` on a form select writes only the value the function
    makes of the text (`"-1"` here); `Form.query` follows the box after a 300 ms pause and is empty once the row is chosen. The
    editor kept the last non-empty `Form.query` as the name for the new-customer dialog, so a
    click inside 300 ms of the last key opens the dialog with an empty name. Wanted: `Form.select` that hands the typed text to the
    app (a message on create), or `Form.query` that keeps the text for the create step.
38. **(answered: `item` follows the locale) Row labels are not translated** (S13). `Spec.rows { item = "Line" }` gives "Line 1, Produkt" in Norwegian: the row prefix stays English.
    Wanted: a localized item label on `Spec.rows`.
39. **Editor split (S13, B19 L21).** `Page.InvoiceEditor` 1001 -> 792 lines: totals are a pure module (`Ledger.InvoiceTotals`, held to the
    server's rounding by six shared vectors), the card, warnings and conflict notice are `Page.InvoiceSide`, one line is `Page.InvoiceLines`,
    the load and rate helpers sit in `Page.InvoiceForm`.
40. **Clearing the device override leaves a 500 px window** (S14, test). `Emulation.clearDeviceMetricsOverride` after the 390 px sweep of `browser-narrow` leaves a 500 px headless window, where the shell shows initials and not the name, so the Norwegian case timed out waiting for "Kari Hansen" (a likely cause of the red run 36). The case now sets 1024 x 768 again. Wanted in `scripts/lib/browser.mjs`: a `page.resetViewport()` that restores what `browser()` started with.
41. **UploadQueue (S14).** No gap found: `addImmediately` with the transfer started in `onAdd`, `Http.track` per ticket and a retry with the key of the first attempt worked as RECIPES 9 shows. An `UploadQueue.failed` row shows only the problem text, not the server field message, so the page draws the 422 fields in its own `Alert`.
42. **Split rows are plain inputs, not a DataGrid (S16).** The plan wants a small `DataGrid` (amount, invoice number or account code, VAT code) in the split modal. The rows are three `TextInput`s per row with an add and a remove button, because a grid in a `Modal` needs its own focus and paste handling and the modal has three rows at most in practice; the logic (`Ledger.SplitParts`: `parseMinor`, `difference`, `toParts`) is pure and shared, so a grid can replace the inputs later. No library gap found.
43. **The server resolves typed targets (S16).** A part may name an invoice by `invoiceNumber` or an account by `accountCode` instead of its id (`resolveTyped` in `match_parts.go`), so the split modal needs no list of accounts or invoices.
44. **The seed (S17, B23 L18).** The seed's bank difference is now 0 because every ledger line on a bank account comes from a matched
    bank line (payment, entry or transfer part), the three payments registered by hand excepted (those are "In ledger, not on statement").
    Before, manual entries posted straight to 1920, foreign-currency payments were bank lines in USD or EUR on the NOK account (outside the
    currency filter of the bank figures) and 57 lines stayed open in closed months. Foreign invoices are now paid in NOK through
    `foreignPart` (rate within 2 %), so the exchange difference is booked by the core. Left for later slices: the seeded invoices are
    not yet tied to supplier bills (S26), an invoice of zero, an invoice due yesterday and `JE-000240` with 240 lines are not seeded,
    and VAT terms are not filed (S20). No library gap found.

- S19 (17 Dec): no library gap. Notes: `Table.groupBy` with `hiddenByDefault` on the group column and `footerSum` gave group and total sums without `groupSubtotals`; `Table.cell` on a `Table.money` column keeps money sorting and footers while drawing a `Link`. The small seed shows a negative revenue month (2026-05) because the full credit note CN-000003 (INV-000031, issued 2026-04-27, USD 1 455.00 = NOK 15 526.03) is dated 14 May, a larger amount than May's own invoice (NOK 9 695.00): a correct credit-note month, not a seed fault.

- S20 (17 Dec): no library gap. `ConfirmDialog.typeToConfirm` renders the phrase input as `#<dialog id>-phrase`, not inside `[role=dialog]`. The VAT lines of a code show in a card under the return, not in a `Drawer`.

- RB (B26 L25, 17 Dec): no library gap. Notes: (1) the journal and customer lists moved to `ServerList.viewFilterBar` and `viewSavedViews`; `Page.ListFilters` reads the bar's rule as server parameters (every field read as text with `Rule.conditionsOn`, so the rule does not depend on the authors having loaded) and turns an old address (`?source=manual`) into a rule; findings 19 and 26 are answered. Number-range filters are two text fields ("Number from is JE-3"), `Rule` has no range for a text field. (2) `Page.Invoices` had the same refresh bug as the journal (`wanted /= model.filters` after the model already took the new filter); it now compares with what the list was asked. (3) Demo script, steps 1-7, run in one browser run (`scripts/browser-demo.test.mjs`): found and fixed the export invoice keeping VAT code 3 on its lines (the product's code overwrote the customer's 52; the server only defaults to 52 for an empty code) and the closed-period refusal that did not name the period. Differences from the script: the German customer is `C-00007` (the script says K-000007); `g b`, `g j` and `n` are S24; the client's "today" in the editor is the browser's, not the server's `--clock`. The 120-character customer name "Nordvik Marine Supply and Offshore Services ..." in the workbench is the seed's stress name, not a bug. (4) `TestSeedFullVolumes` (15 s budget) took 64-70 s on the shared machine while other lanes ran; nothing in it changed.

- S24 (17 Dec): no library gap. Notes: (1) AppShell.shortcuts takes one listener, so the page keys (journal grid, reconciliation) moved out of the pages into one list built in Main (Frame.shortcuts ++ Pages.shortcuts) and the pages lost their Shortcut state; (2) `Popover.trigger [ Button.id ... ]` does not give the button that id, so the bell button is found by its aria-describedby; (3) Table search field ids (`journal-search` ...) are the table id plus -search, used by the `/` key.

- S24b (17 Dec): no library gap that stopped the slice; the notes below are gap 14 of the plan as met. (1) `Klar.Budget` has no read-only column, no problem per cell and a total only for the calculated column, so the Account cell is free text ("3100 Sales of services") and the server reads the code from its leading digits; a code the server refuses is listed in an `Alert` by line number (`lines.N.account`), not on the cell. The per-quarter totals are not shown on the sheet (only the Year total and the `Stat` row). (2) The sheet's own add button is labelled "Add cost" on both sheets, also on the Income sheet, and its text cannot be set: request a label attribute. (3) `SegmentedControl.disabledOption` dims an option but has no reason text; the reason sits in a caption under the control. (4) The five columns and the nested `Budget.add` formula behaved as the plan hoped, no fallback was needed. (5) The plan's T0 names account 3000, which is a header here: the cases use 3100.

- S25 (17 Dec, partly): no library gap. The supplier form copies the customer form; finished in the next lane (17 Dec): filter bar + saved views on the list, the default-account `Select` and `ConflictResolver` on the form; no gap either. A new message of the server needs its Norwegian text in `messages.go` before `TestEveryMessageHasNorwegian` passes, as for every slice.

- S26 and S27: no gap that stopped the slices. Notes: (1) `Klar.ServerList` takes `?view=<name>` before the views have loaded, so the dashboard card and the palette open "Awaiting my approval" with one address; (2) an empty list with a filter on is worded by `Table.noMatchState`, never `emptyState`, also when the filter is the view's own; (3) `Stat.money` writes `kr 2,300.00` where `Table.money` and `Money.toString` write `NOK 2,300.00` on the same English page, and the tiles of one `Stat.row` draw their numbers in different sizes when only some amounts are long; (4) `Timeline.event` takes the id first and the title last: `Ui.trail` had given the action as the id, so the histories showed no action and repeated ids (now `Copy.Trail`); (5) `Stat.moneyChange` draws only the change, so two dashboard tiles showed a dash for the amount until `Stat.money` was added.
- Deviations of S26 and S27 from the plan: a correction of an approved bill is `POST /api/bills/:id/reverse` (a mirror entry, the bill becomes void) and not a credit bill with negative lines; bills are in kroner only; the status `paid` is derived and not stored, because rebuilding `bills` in a migration would cascade to its lines and approvals.

- S32: no library gap. Notes: (1) `Diff.fields` marks the changed digits inside an amount, so one field per VAT code with basis and tax in a sentence stays readable; (2) `Klar.Diff` draws no "nothing changed" text of its own for an empty list of fields, the page says it in an `Alert`.

- S31: no gap that stopped the slice. Notes: (1) `Chart.byDate` on a narrow chart (390 px, 60 days) draws its first two date labels on top of each other ("15 Oct28 Oct"); (2) a `Submission.view` inside `FormLayout.actions` beside the buttons is squeezed to a narrow column at 390 px, so the form frame draws it on its own line above the actions; (3) a `Table.footerSum` label in a group row stands against the amount ("SUMNOK 9,694.40"); (4) `Drawer` has no "ask before closing with unsaved typing", the products drawer is `static` while the form is dirty.

- S28: one gap: `Klar.Toast` has one `action`, so a line coded by hand gives two toasts ("Line matched" with Undo, and "Lines like this one again?" with "Create rule from this"); `-- KLAR GAP` in `Page.Reconcile`. `Form.ruleBuilder` with `maxDepth 2`, `noNegation`, `withOperators` and a server's `matchCount` did all the plan asks, and `Sortable.moveButtons` needed no code. Deviations: the direction of the money is a field of the rule and not a condition; "Create rule from this" goes to the page of the rules, so the draft has an address.
- The full seed (part of S34): lines and period balances are inserted many at a time, a bill is found by its rowid and the foreign keys are checked once at the end (`TestSeedForeignKeys`). 1.17 million statements became 0.92 million. The budget of 15 s was not met on a machine shared with other work (26 to 62 s, before 45 to 78 s in the same rounds).

- S29: no gap that stopped the slice. Notes: (1) `Chart.valueLabels` on upright bars lie on top of each other at 390 px (five buckets with amounts); `Chart.horizontal` reads well at both widths; (2) a `SegmentedControl` with four long labels cuts them all at 390 px ("A...", "First re...") instead of wrapping, so the page has shorter labels; (3) a `Button.link` in a right-aligned money cell stands about 9 px left of the plain amounts above and below it, because it keeps the padding of a button. Deviations from the plan: the due date of the invoice does not change, or the aged report would lose the age; the new deadline is on the reminder. No e-mail is sent, as everywhere in this application.

- S30: one gap (answered: both are functions of the locale, and `Page.CreditNote.form` is a constant again): `Spec.step` and the `item` of `Spec.rows` take a plain `String`, so a stepper and "Line 2" cannot follow the language of a constant declaration; `Page.CreditNote.form` was therefore a function of the locale. Notes: (1) a `Stepper` with three short labels runs past its card at 390 px; (2) `StateMachine` does not wrap a long transition ("Write off -> Written off") inside its box at 390 px, so the event is called "Loss"; (3) `Compare` shows only the baseline column at 390 px and scrolls, so the review also says the new outstanding amount in words; (4) six statuses do not fit a `SegmentedControl` at 390 px, the filter is a horizontal `Radio`; (5) `Klar.focus` on the id of a `Card` does nothing without a word; a region needs `RemoteView.id` or the like.
- Bugs found with S30: credit notes were posted without VAT code and basis on their VAT lines, so the VAT return missed their basis; an exact bank match compared with the gross amount less payments and forgot fees and credits.

- S33: found and fixed: fields declared without `Spec.label` showed their Norwegian label but stood in English in the error summary (a label given to the control does not reach `Form.summary`); "Line 1" in Norwegian forms (the `item` gap of S30, `formIn locale`); amounts and fixed words of the audit log (`Copy.Trail.detail`); the id `reconcile-split` twice; the customer's history used the action as the id of an event. No new library gap.

- S34: (1) `main.js` is 6.7 MB of the 3.5 the plan allows: 4.4 MB is Klar (0.5 MB of it `Klar.Internal.Css`), so no application of this size can meet the bar by its own work; gzip makes it 1.07 MB. (2) `database/sql` starts a goroutine for each query of a `*sql.Tx`, a third of the time of the full seed on a busy machine; the seed runs `BEGIN` on a `*sql.Conn` instead. (3) `klar.List` with a window function in its `From` cost 0.9 s on the busiest account; the running balance is now one sum and an addition per line. (4) One reminder route had no test until `TestEveryRouteIsHitByATest` said so. The routes come from `App.Routes()` and the hits from `http.Request.Pattern`; klar-go could offer that as a test helper.
- R6 (24 Dec), found by reading the screens: (1) `Table.footerSum` on a `Table.money` column writes "SUM NOK 6,952,620.35" on a group row and cuts it in the 136 px the column gets, so the figure that matters is the one that cannot be read; `Kit.sumOf` wrote the sum with `Table.footer` instead (answered: the word gives way to the amount, `Kit.sumOf` is gone). (2) `Stat.moneyChange { current, previous }` alone draws a dash for the number although it is given `current`; the page read as if it had no data. (3) `SegmentedControl` with more options than fit cuts every word ("j...", "Not...") and neither wraps nor scrolls; the texts were shortened and the audit log uses a `Select`. (4) `ServerList.mapTable (Table.setPage 1)` on page 1 asks for nothing, which is documented; the way for a page's own filter is `setParams`. (5) A line chart over dates at 390 px draws the first two labels on top of each other ("15 Oct28 Oct").

- S34, second part (24 December): the seed is inside its 15 s when the machine is not full, and every report inside 150 ms. No library gap. SQLite builds an automatic index for a join against a CTE at every call; reading both sides and joining in a Go map was twice as fast for the 31 000 entries of the aged report.

- S35: Norwegian labels wrote both "MVA-kode" and "Mva-kode"; they are now "Mva-kode" (the suffix of an organisation number stays "MVA"). The demo found no other fault.

- S36: no library gap. `Table.rowDisabled` keeps a bill that cannot be paid out of "select all", `Spec.serverKey` put the refused day on its field, and `Link.serverFile` made the bank file a plain link.

- R5 (24 December), every role through every address: an auditor who typed the address of a form (`/journal/new`, `/accounts/3/edit`) got the form and was refused when saving; `Navigation.requires` now names the permission of the write for these. Notes on the library, no gap that stopped anything: (1) a `Stat.row` whose last line is not full draws no border under the tile above the empty place; (2) a bar chart of five categories in a card of 480 px shows every second category name, though all five fit.

## The gaps of plan section 8, at the end (24 December 2026)

| Gap | State |
| --- | --- |
| 1 DataGrid shows no problem of the server on a cell | struck: `DataGrid.rejected` |
| 2 DataGrid cannot add or remove rows | confirmed; the page keeps spare rows and has a button that removes one |
| 3 `DataGrid.choice` matches a whole label only | struck: the start of exactly one label is enough |
| 4 Tree has no columns | confirmed; the balance is in the node's description |
| 5 `Table.groupBy` has one level | confirmed; `groupSubtotals` gives sums per group, one level was enough |
| 6 Footers of a server list cover one page | struck: `ServerList.setTotals`; the tiles here come from the server |
| 7 ApprovalFlow has no "returned" | struck: `ApprovalFlow.returned`; a rejected close or bill goes back to its editor here |
| 8 WorkQueue rows are plain strings | struck: `meta` and `assignee`; Ledger keeps `Splitter` with `ListItem` |
| 9 No print support | answered by RECIPES 15; the documents use `public/print.css` |
| 10 ConflictResolver values are text | struck: `fieldWith` takes a formatter |
| 11 Form does not bind TreeSelect or DataGrid | TreeSelect struck (`Form.treeSelect`); the grid stays outside the form |
| 12 StateMachine has no disabled event | struck: `notAllowed` |
| 13 Shortcut cannot tell a focused grid cell | struck: single keys skip an editable cell |
| 14 Budget: fixed rows, a problem per cell, totals per column | a problem per cell struck (`Budget.rejected`); a read-only column and totals per column confirmed |
| Found on the way | struck: `Spec.step` and `Spec.rows` in one language (S30), the typed text of a Create row (S13), chart labels at 390 px (S29, S31). Confirmed: one action per `Toast` (S28), the size of `main.js` (S34) |

## The improved library (25 December 2026)

Workarounds removed, because the library answers them now:

- The 79 labels given to controls of `Klar.Form` and the `labels` list of `Ui.formFrame`: `Spec.label` names the field on the
  control, in the summary and in the row. klar-lint's `form-label-not-declared` is silent.
- The forms of the invoice, the bill and the credit note are constants (`Spec.step` and the `item` of `Spec.rows` follow the language).
- The name in the new-customer dialog comes from `Form.chosenOption`; the model no longer keeps the typed text (finding 37).
- `Kit.sumOf` and the cut sums: `Table.footerSum` on the trial balance and the VAT return. The group column hides itself while the
  table is grouped, so `hiddenByDefault` is gone from the four statements.
- A currency change in the journal grid no longer writes the typed text into the rows: the grid reads it again (finding 32).
- `Stat.moneyChange` draws its own current amount, so the `Stat.money` beside it is gone.
- The list of routes the tests hit is `klartest.Hits`. It counts only calls that were answered, and named eight routes that
  the tests had only seen refused; `server/routes_test.go` covers them.
- `AppShell.pageKey` (the route without its record number) replaces a page's elements when the kind of page changes.

Left, the only `KLAR GAP` in the source: a `Toast` has one action, so a line coded by hand gives two toasts (`Page.Reconcile`).

Met on the way in the library:

1. **Enter chooses a hit of the search before, in a `Select.serverSearch`.** Until the 300 ms pause and the answer, the highlight
   stays on the first old hit, also when its text has nothing to do with what is typed and "Create ..." is the first row.
   `/invoices/new`, Customer: type "Nobody Yet AS" and press Enter at once: the first customer of the list is chosen, not
   "Create". After about a second the highlight is on "Create". No workaround here.
2. **The word "Sum" in group rows comes and goes from cell to cell** in one column of the trial balance (it is left out where the amount
   is long), which looks accidental. All or none of a column would read better.

Faults of the app found and fixed: the totals row of the profit and loss added revenue and costs, and that of the balance sheet
both sides (now the result, and 0: `Kit.sectionTotal`); a customer found by searching read "Unknown value" after the
new-customer dialog was cancelled; a currency change emptied the undo steps of the journal grid; a new password (set by the user or an
administrator) and a deactivation left the person's other sessions signed in.

## Two testers with every role (25 December 2026)

Two people used the application as every role, in English and Norwegian, at 1280 and 390 px, and wrote down 44 findings
(`ledger-1-*`, `ledger-2-*`). What they had in common:

- **A reason was sent, but not shown.** A refused check answers one general sentence and the reasons per field; a button, a key or a
  dialog has no fields. `Api.failureFrom` now makes the reasons the message, and `Api.explain` gives every page a sentence
  for a refusal. The server's codes ("notYours") are no longer handed to Klar, which draws a problem's code.
- **The page offered what the server refuses.** Another person's draft, the keys of the reconciliation, the close of a later
  period, a link to the journal: `Ledger.Actions`, `Pages.shortcuts` and `next` on a period decide before the button is drawn.
- **A setting nobody read.** The company's invoice terms, a supplier's payment days and the currency of a customer now fill
  the new customer, bill and invoice until the person types something else.
- **The demo fell apart late in a month.** Bank lines were older than the invoices they pay. `TestSeededLinesWorkOnAnyDayOfTheMonth`
  seeds six dates.
- **Names and amounts in one language.** Account names in entry lines, search, suppliers and imports are sent in both
  languages; `moneyText` writes an amount in a message and `norwegian` rewrites it ("16 312,50 NOK").

Quantity stays whole, as the plan says; the field now says so and keeps what was typed.

In the library, not worked around unless said:

1. **`Klar.Budget` at 390 px loses its row names.** Scrolled sideways, the account column leaves and the Amount column stays, so the
   figures of a quarter belong to no account. `/budget` as Kari, 390 px, scroll the table right (`ledger-2-16`).
2. **`Spec.whole` rounds before its rule can speak.** It sets the decimals of the control to 0, so 2.5 becomes 3 when the field is left,
   and "Must be a whole number" never shows for typed text. `Ui.wholeNumber` is a `Spec.rule` instead (`ledger-1-5`).

### The recheck (25 December 2026)

Seven more findings (`ledger-r-1` to `ledger-r-7`), all in the app and all fixed. Their causes:

- **A whole matrix was sent without saying which one it was made from**, so the second of two administrators undid the first
  (`ledger-r-1`). The matrix has a version now. A cell is only on or off, so two drafts never contradict each other: the page
  puts their changes in, keeps this person's on top (`Page.Roles.rebase`) and asks for a second Save.
- **A staged import had no address**, so nothing led back to it (`ledger-r-2`). It is `/bank/import/:id`. An import that waits while
  the same lines come in with another one is counted again, so it says what is left.
- **Two answers to one number**: the quantity field refused 2.5 and the totals rounded it to 3 (`ledger-r-4`);
  `InvoiceTotals.line` leaves such a line out.
- **Small habits not kept everywhere**: pinned actions (`ledger-r-3`), Enter in a form (`ledger-r-5`), back to the record
  after an edit (`ledger-r-6`), an amount in the language of the person (`ledger-r-7`, `SplitParts.amountText`).

### The final test (25 December 2026)

Four findings (`ledger-f1-1` to `ledger-f1-4`), all in the app and all fixed. Their causes:

- **A conflict panel that knew some of the fields.** Four forms listed their fields three times (the ids, the comparison, the
  answer), and the lists had stopped at four or five. A field left out was sent back with its old value, under "0 unresolved"
  (`ledger-f1-1`). `Ledger.Merge` takes one list per form, `parts`; `tests/MergeCheck.elm` lets the other person change every
  value of the form's sample and expects all of them back, so a new field that is not in the list fails.
- **The user dialog saved without saying which version it was made from** (`ledger-f1-2`): the fault of `ledger-r-1` in the next
  dialog. Every other PUT of a shared record was looked through: products, bank rules, invoices, budgets, the company and the
  roles name a version, and load or compare all of the other version.
- **A choice that was valid for the old range was sent with the new one** (`ledger-f1-3`). `ProfitLoss.comparable` settles the
  two together, also for an address someone kept. The three statements now take their dates from the address, so a refused report keeps them.
- **A read was answered in the browser's language, not the page's**, on every page (also `ledger-f1-3`). The server now asks the
  stored preferences first (klar-go reads its own `klar_preferences` since migration 29).
- **Focus lost with the button that was pressed**: adding or removing a row of a split (`ledger-f1-4`), and "Apply resolved
  values" in the forms of accounts, bills, the company, customers and suppliers. The focus goes to the row, or to the form.

### The second final test (25 December 2026)

Four findings (`ledger-f2-1` to `ledger-f2-4`), all in the app and all fixed. Their causes:

- **A day read as a moment** (`ledger-f2-1`). The histories of a customer and of a supplier read `issueDate` and `billDate` with
  `Date.posixFromIso`, which refuses a plain day, and a `filterMap` dropped every document without a word. They are
  `Timeline.dayEvent`s now, ordered by `Ledger.History`. The cases had looked at the page, never at what the card holds. Behind
  it stood three more: the number was given as the id of the event and never shown, a credit note was called an invoice, and
  a card whose documents were loading or had failed said "No history yet".
- **A question asked before the form was checked** (`ledger-f2-2`). `Ask` in `Page.JournalEntry` tries `Form.submit` and opens the
  dialog only when there is a request. The other dialogs of the app ask about a record or hold their own field.
- **A message that names a column by its key** (`ledger-f2-3`). `Budget.total` answers with the key and not with the line, so
  `Ledger.Budget.badCell` finds the first cell that is no amount and the page writes the account and the quarter.
- **English words in a Norwegian ledger** (`ledger-f2-4`). A posted entry never changes, so its text stays as stored; the words
  the server writes itself (reversals, invoices, bills, payments, fees, VAT, transfers: every `postEntry` was looked through)
  are recognised by the number that follows them and answered in Norwegian beside the stored text (`server/memo.go`). The
  lists, the CSV files and the search use the same table. The log's own short texts ("57 lines", "signed in") are in `Copy.Trail`.
  The text of a bank line and the demo company's own notes ("Payroll tax 2026-12") are what someone wrote, and stay.

### The third final test (25 December 2026)

Four findings (`ledger-f3-1` to `ledger-f3-4`): one belonged to the library, three were in the app. All are fixed.

- **FIXED (26 Dec: the library has the scroll padding at both ends), library: `Klar.Budget` hides the focused cell under its sticky column** (`ledger-f3-1`). `/budget/2026` as Kari at 390 px,
  Q1 of line 1, Tab five times and Shift+Tab five times: Q3 and Q1 have the focus at x 17 to 137 while the account column ends at
  x 161, so nothing of them shows; Q4 and Q2 are partly covered, and Q3 also going forward. `css/Budget.css` makes the first cell sticky,
  but `.klar-budget__scroll` has no scroll padding, as `Table`, `Access` and `TimeGrid` have. Tried in the page:
  `scroll-padding-inline-start: 9rem` (the least width of that cell below 768 px; it is 12rem above) leaves every cell clear both ways.
  Above 768 px the result column is sticky at the other end, so it needs `scroll-padding-inline-end: 11rem` as well (read, not tried).
  The case in `browser-budget` is a normal test now.
- **A list that asked the server without the address** (`ledger-f3-2`). `Page.Audit` had its own `follow` from before
  `ListKit` and dropped the address. It uses `ListKit.followRule` now, and `enter` puts the search, the kind and the days back; a kind the server does
  not know is left out. The same was lost in the two client tables with a search, the bills to pay and the aged balances (there also
  when another day was chosen): `ListKit.searchFrom` and `searchTo`.
- **Two columns that share the space get equal parts** (`ledger-f3-3`), so `minWidth 320` on the account gave the memo 320 as well. One column
  shares now and the others have a width; the memo has a column when a line has one. An entry in a foreign currency, with four amounts, fits too;
  when it also has memos the account is 170 px and a long name is cut. All tables were measured at 1280 px in both languages: the
  same was mended for the reminders, "Posted by" in the journal and the bills of a payment run. The journal, the customers, a payment run,
  the periods and the bank imports are still wider than the page: they have more columns than it holds, their amounts and names
  stand in the part that shows, and the actions are pinned.
- **JSON in the log** (`ledger-f3-4`). The server writes "Language: Norwegian, Appearance: Dark, Density: Normal" and reads the older rows so too, in the
  list and in the CSV file; `Copy.Trail` says it with the words of the settings page. The mapping of a bank file was logged as a bare number and
  says "header row 3" now.

### The closing test (26 December 2026)

Three findings (`ledger-g1-1` to `ledger-g1-3`), all in the app and all fixed.

- **A filter that reached the address and not the figures** (`ledger-g1-1`). A control of the account ledger puts its value in `model.filters`
  before the address follows, and `enter` compared the address with those same filters, so nothing looked new. The page keeps what it last
  asked with (`asked`), as the invoices and the reminders do, and an answer for a filter that is left behind is dropped. The earlier case opened
  the page with the filter in the address, which always worked; the cases press the controls now and compare rows, totals and the CSV link
  with the server.
- **A period typed one day at a time** (the same finding). The address came back with one day, `setValue` takes both or none, and the field was
  emptied. The invoices had it too. `ListKit.showDays` leaves a field alone that shows the days already and else fills it as text, and `ListKit.newDays`
  filters with one day, but not with a period the field refuses. The trial balance and the profit and loss asked the server for a period turned
  around while the last day was still to be typed; they wait for a valid one. The statement of a customer ignored one day on the screen and sent it to
  the letter, and forgot its period on a reload.
- **A view that was not in the address** (`ledger-g1-2`). "Show lines" of the reconciliation. The status of the periods and the currency of the rates
  were the same.
- **Print pages on a phone** (`ledger-g1-3`). `print.css` gives the document a margin on the screen only, and a wide table stands in a `Layout.scroll`
  frame, which the library opens on paper: a trial balance of two pages was printed to PDF and is whole. The headings over the amounts of
  the trial balance and the VAT return stand to the right now, as the amounts do.

### After the closing test (26 December 2026)

Two findings (`ledger-g2-1`, `ledger-g2-2`), both in the app and both fixed. The browser case of `ledger-g1-1` put each day in as one piece, so it
never met what a page does at the first key; `browser-filters` types key by key now.

- **A trial balance that started again at the first key or click** (`ledger-g2-1`). The page compared the field with the address, which names no
  period when the page is opened from the menu, and went to the dates it already showed. It compares with the period the server answered for.
- **A period asked for turned around** (`ledger-g2-2`). `DateRangePicker` takes its refusal back at the first key in either field, while the old day
  still stands behind it: `isValid` is `True` and `value` gives a period that ends before it starts. The two reports lost the field to it. The account
  ledger, the invoices, the audit log and the customer's statement kept the field, but asked the server for that period and all but the audit log left
  it in the history, so Back came to it. `ListKit.newDays` looks at the order of the days itself, and the reports use it through `newPeriod`.
- **A day typed before the first answer** (found on the way). The balance sheet and the aged balances put the server's day over the text, and an answer
  for an address that was left behind could replace the report of the new one. `Kit.showDay` leaves a typed text alone, and the four reports drop such
  an answer.

### The shared core of the server and the client (27 December 2026)

The preferences, the saved views, the inbox, the `Idempotency-Key`s and the reading of answers moved to klar-go and `Klar.Api`. What the app
did wrong before, and does right now because the core does:

- **A corrected form was sent with the key of the lost answer.** When a write got no answer and the person changed the form before trying again, the
  old key went with the new body, and the server refused it (`idempotencyKeyReused`). A key belongs to a body and an address now.
- **A 422 without a field said nothing in some dialogs.** They looked for field messages only. What no field shows is told by `Api.explain`.
- **The default among the fixed views of the bills was lost.** They are not stored, so "make default" on one of them was gone at the next
  visit. The key of the view is stored beside the person's own, and it is the same in both languages.
- **Nothing in the pages kept a save of the views apart from a read.** A save writes the whole list, so a read answered late could bring an
  old list back, and a save that failed was not told. `Page.ListViews` keeps the two apart, says when a save failed and can try it again.
- **A dismissed notice could come back.** An inbox asked for before the mark could be answered after it. While more than one answer is
  awaited the earlier ones are passed over, and the inbox is asked for once more (`Frame.gotInbox`).
- A notice is marked when the server has said so, not before: the list stands as it was until the answer comes.

A review of the port found these; each has a test.

- **The bell could stay wrong.** The polling's numbers were compared with those of the poll before, so an inbox that could not be read, or that came
  from an older answer, was not asked for again. They are compared with what the inbox shows, once per poll (`Frame.syncLive`).
- **Somebody else in the same tab got the saved views of the one before**, and a save wrote them over their own: when a session had ended and another
  person signed in, and when an answer was still on its way at a sign-out or a demo switch. Both are older than the port. Another person starts
  from empty pages, and what was asked for in another session is dropped (`Main.From`).
- **A second 401 threw the draft away.** A page that asks for its list and its views hears twice that the session has ended; the second one reset the
  page and took the notice off the sign-in page. It changes nothing now (`Main.sessionEnded`).
- **A sign-out could end nothing.** When its answer was lost and the person signed in and out again, klar-go replayed the first answer and the new
  session lived on. klar-go ends that session too now.
- **The drawer of the audit log showed the codes of changed preferences** (`locale`, `nb`). It has the words of the settings page. The search
  does not find those words, only `preferences.update` and "Preferences changed", which is what the row holds.
- **A list stood on "Loading" after the same person had signed in again.** Its answer had been the 401 that ended the session, and nothing asked
  again. The page is entered again at the sign-in, unless it holds a draft (`Main.resumed`).
- **A 401 of a session that had ended ended the next one of the same person**, and the late answer to a sign-out threw out whoever had signed in
  since. The mark of a command counts the sign-ins too (`Main.late`), and a late sign-out only settles its key.
- **A press that sets a state could be answered as an older one.** Deactivate (answer lost), activated by a colleague, Deactivate again: the same key,
  the old answer, and the user was still active. Such presses take a new key each time (`Ui.writeAnew`): a user, the order and the use of the bank
  rules, hold and release, the roles, the profile, the mapping of an import. The handler then runs again after a lost answer, so it looks first: when
  things are so already it answers as the first time, writes nothing in the log and raises no version (`Ctx.asItIs`, `server/pressed_twice_test.go`).
  Before that a user was deactivated twice in the log, and a hold set twice gave a colleague's open edit a conflict for nothing.
  Submit, approve and void of a bill, and taking a reconciled line apart, can be meant again after somebody undid them, so they send the revision,
  which each of them raises.
- **A dialog that is opened again is a new wish** and takes new keys (`Klar.Api.newKeys`): the same payment twice can be meant. Only "Try again" inside the
  open dialog is the same write.
- **The exact matches are accepted in such a dialog, with `write`.** With a new key at each press, "Try again" after a lost answer found nothing left:
  the page said that 0 lines were matched, in green, and its Undo was a 404, while the batch of the first press could not be taken back from there. Now the
  server gives that batch again. When none are left, since the question was asked anew or a colleague was first, the page says so and offers no Undo.

## Pressed twice, the bell and the language (27 Dec 2026)

- **A mark of the bell that failed looked like a failed read of the inbox.** The inbox stays as it was now, and an alert above it says that the
  notifications were not changed. Browser case in `browser-shell`.
- **Somebody who never chose a language got that of the person before them on the page**, while the server answered in the browser's. The page
  takes the browser's too, for the language, the mode and the density. Browser case in `browser-shell`.
- No answer of Ledger holds a secret, so no handler calls `Ctx.NoReplay`.
- **The browser case "Switch demo user" could time out.** The submenu is drawn to the right of its item, and about 100 ms later it moves to the left,
  since it has no room there. The mouse of the test went down on an item and up beside it, so nothing was chosen: 2 of 10 runs on a quiet machine. A person
  who presses that early meets the same, but nothing wrong happens. `click` in `scripts/server.mjs` waits until a menu item stands still. That the submenu
  is seen in the wrong place first is Klar's.

## What did not reach the server (27 Dec 2026)

- **A sign-out that did not reach the server showed the sign-in page**, while the session lived on for whoever reloaded the page. The person stays
  signed in now and is told so; only an answer of the server, or a 401, signs out. Browser case in `browser-shell`.
- A demo switch that fails says so.
- **The answer about one record could reach the page of the next one**, when the person went on before it came. The mark of a command holds the
  route too, and what a page asked for is dropped when another page is open. Browser case in `browser-shell`.
- A mark of the bell without an answer may have been carried out, so its text says that it is not certain. Only a refusal says that nothing was changed.
