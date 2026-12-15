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

7. **Field labels of a `Form.Spec` are constants, so a Norwegian form needs an override on every control.**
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

9. **A 422 for a row field (`lines.2.debit`) needs hand mapping.** `Form.finish` with `Submission.Rejected`
   keeps unknown keys in the summary only. Workaround: split the keys, `Form.finish` the plain ones and
   `Form.rejected` (with `Form.problemInRow`) the row ones; `problemInRow` takes one accessor per call,
   so a `case` on the field name needs one call per branch (the accessors have different types).
   A `Submission.Rejected` that understood `group.N.field` keys (from `Spec.rows` and `serverKey`) would remove it.

10. **`Form.select` over a `Remote` option list needs a retry message the form does not own.**
    `Select.onRetry` takes an application message while the form's messages are `Form.Msg`; the account picker
    in `Page.EntryForm` has its own `ReloadAccounts`. Fine, but there is no hint in `Form.select` docs.

11. **No leave guard on the forms.** `LeaveGuard` needs wiring in `Main` (a dirty flag per page); S3 shows
    `FormLayout.unsavedFlag` only. Left for S4.

## Library friction, slice S4 (dashboard, filters in the address, periods, audit)

12. **A filter outside the table has no place in `ServerList`.** Where: `Page.Lists` (invoices), `Page.Audit`.
    `ServerList.setRule` takes a `Rule.Rule`, but status, kind, date range and overdue are plain query parameters
    of this server. Workaround: the page keeps its own filter record, adds it in `Api.listUrlWith` when it sends
    each `ServerList.Request`, and restarts with `ServerList.mapTable (Table.setPage 1)` (which asks again).
    `ServerList.toQueryString` only covers the table and the rule, so the filters in the address are written
    and read by hand (`filtersFromQuery`, `queryOfFilters`), and `Route.queryOf` had to be added.
13. **`AppShell.overlays` needs the page's overlays mapped by `Main`.** `Page.Periods.overlays` returns
    `Overlay Msg` and `Main.pageOverlays` maps it with `Overlay.map`; easy but a forgotten line is only found by klar-lint.
14. **`ConfirmDialog` has no "no longer busy, field error" state.** A 422 on the reason field is shown on the
    `TextInput` in the dialog body, but the only way back from busy is `setFailed`, so the dialog also shows the
    problem banner. A `ConfirmDialog.setIdle` would let the field carry the message alone.
15. **`Chart.byDate` needs a `Date.Date`, the server sends `YYYY-MM`.** `Date.fromIso (month ++ "-01")` in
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
14. **`ServerList.fromQueryString` on a state that has never asked is the only way to start a list at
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
19. **`SavedViews` describes the current rule from the `Rule` alone: with filters that no `FilterBar` owns, the
    list says "no filters" even while a rule is applied.** The views still save and apply the rule. Wanted:
    `SavedViews.view` takes the `Rule.Field`s (as `FilterBar` does) so the description reads.
20. **A `Card.id` and a `Table.init` id of the same text are a duplicate DOM id, and nothing says so until the
    route sweep finds it.** Name them apart (`-card`, `-table`).
21. **The InlineEdit display button is named "Edit <label>: <text>", so a test finds it by "Edit Notes".**


## Slice S9, run B16

22. **A label given to `Form.textInput` with `TextInput.label` did not replace the label the `Spec` field was declared with.**
    The page showed "Name*" for a field declared `Spec.text "Name"` although `TextInput.label "Name (English)"` was given
    (and listed in `FormLayout.labels`). Workaround: the `Spec` label is the English text; a Norwegian label for such a field
    needs the label of the field to follow the locale. Request: the label of the attribute should win, or the docs should say it does not.
23. **`TreeSelect` is not a `Form` field, so a server error on it has no place to land except `Form.outside`.**
    The account form keeps the parent in a `TreeSelect.State` and gives the server's `parentId` message to `Form.outside` as a
    hand-written `Problem` whose `field` is the select's DOM id. It works, but `Form.isDirty` does not know the tree select either,
    so `isDirty` compares the chosen value with the loaded one by hand. Wanted: a `Spec.treeChoice` field.
24. **Disabled or read-only controls need a reason text that the component does not draw.** A system account's locked fields show
    their reason as the field `hint`; there is no "locked" state in `TextInput` or `Select` with a tooltip slot.

## Slice S10, run B16

25. **`SegmentedControl` offers no overflow for many options.** The journal's source filter has six choices and fits only on a wide
    window; there is no collapse into a `Select`. Workaround: six short labels. Wanted: a `SegmentedControl` that falls back to a menu when it does not fit.
26. **`SavedViews` still cannot show the filters (finding 19) and the journal repeats the customers page's 60 lines of rule-to-filter
    mapping.** `ruleOf`, `filtersOf` and `fields` are copied between `Page.Customers` and `Page.Journal`. Wanted: `ServerList` or `FilterBar`
    that owns filters in the address, so a page writes the filters once.
