# Klar findings from building Fleet

Friction met while building Fleet against the public Klar modules. Each entry: what,
where, workaround. Slice 1 and 2 only; extend as the app grows.

1. **Path routing with AppShell is undocumented in practice.** `AppShell` documents fragment
   routes (`#/orders`). Fleet uses path routes (`/orders`) because the Go server serves the
   application page for every non-API path. Compiles and follows the documented rules, but no
   example uses paths. Not yet verified in a browser (slice 2 was compile-checked only).
2. **Constructor names collide with `Key` unions.** A typed copy module (`type Key = SignOut | ...`
   exposing `Key(..)`) clashes with Msg constructors of the same name; Elm reports it only as a
   type mismatch at the use site. Workaround: prefix messages with the verb (`RequestSignOut`).
3. **Server lists need hand-wiring even for the plain case.** A `Table` in server mode plus a
   status `Select` needs: a ticket per request, comparing `Table.query` before and after
   `Table.update`, `Table.setPage 1` on a filter change, and mapping `Table.Query` to URL
   parameters. `ServerList` exists but was not used in this slice; check whether it removes this.
4. **No settings persistence helper.** `Settings` has no encode/decode, so language, colour mode
   and density are saved through a port and `localStorage` and rebuilt by hand in `init`.
5. **Sort column ids must equal server keys.** `Table.columnId` doubles as the server's sort
   parameter; nothing checks it. A typo gives a 422 from the server at runtime.
6. **Server field errors for plain inputs.** Fleet decodes `fields` into a `Dict` and reads it per
   input (`TextInput.errorMaybe`). Fine for sign-in; forms will use `Form.Spec.serverKey` next.
7. **Tooling.** `go test` takes 40 s on a cold build in this workspace (modernc.org/sqlite), so
   a verify script with a 2-minute shell limit needs a background run.

## Slice 3 (detail screens and forms)

8. **Form labels are not locale-aware.** `Spec.text "Customer"` fixes the label (and the summary
   line) in one language, and the form wins over the control's own `label`. Workaround: the
   declaration is a function `form : Locale -> Form ...`; the field handles come from
   `Form.fields (form Locale.en)` and are the same for every language. Server messages stay
   English (the server owns them).
9. **Idempotency keys are the application's problem.** Nothing in `Form.submit`/`Submission` carries a
   retry key. Fleet keeps `{key, body}` of the write that got no answer and reuses the key when the
   same body is sent again (network, timeout, 5xx); a seed from `crypto.randomUUID` in `boot.js` plus
   a counter makes keys unique per page load.
10. **`Table.dateTime` does not exist in this checkout** (only `Table.date`/`maybeDate`), so server
    timestamps are shown with `Settings.dateTime` through `Table.text`, which sorts as text.
    `Table.progress`, `Date.posixFromIso`/`posixToIso`, `Settings.encodePreferences`/`preferencesDecoder`
    worked as documented (progress for route completion, ISO timestamps for the order window,
    preferences saved through the one port). `Rule.valuesOf` had no use: no rule builder in these screens.
11. **ConflictResolver needs the three-way text by hand.** Each field's base, yours and theirs must be
    turned into text and back (depot by name, windows as ISO). Fleet lists only fields where theirs
    changed and yours differs, and applies the choices with `Form.set`; with none in conflict it
    takes their version and asks for a new save. About 100 lines of glue per form.
12. **`Table.onRowClick` plus `Nav.pushUrl`** is the only row-to-page link; a real `<a>` per row needs
    `Table.custom`, which loses sorting. Keyboard Enter on a row works.
13. **Detail pages and stale replies.** A page model replaced by a page of the same kind (order 1 to
    order 2) still receives the old reply; every reply carries the id and is ignored when it differs.
14. **Spec text without `required` yields `Maybe String` in `Values` while the field is `String`.**
    Easy to miss; compiler messages are clear though.
15. **Browser check not done in slice 3**: compile, lint and Go tests only.

## Slice 4 (route board, exception queue, audit log, command palette)

16. **Kanban has no server-confirmed move helper.** `Kanban.move` reports a request and `applyMove`
    changes columns locally; for a server-owned status Fleet does not call `applyMove` at all: it sends the
    request, keeps the board as it is and re-derives the columns from the reply (`Kanban.saves` shows
    saving, saved, not saved; `onRetrySave` retries). The in-column position of `Move` is unused, because the
    server sorts by route code. The docs describe this only for the optimistic case.
17. **Kanban cannot refuse a move by rule.** Only WIP limits and `disabled` exist, so moves the status flow
    forbids (draft to completed) are accepted by the board and refused by the server with 409, which Fleet
    shows in an alert under the toolbar. A `Kanban.allowed : column -> column -> Bool` would let the
    "Move to ..." panel disable those destinations.
18. **Modal opened from a table row.** `Table.actions` with a `Button.id` opener works with `Modal.open openerId`,
    but the modal is an `Overlay` that must reach `AppShell.overlays`; a page module therefore exports
    `overlays : Ctx -> Model -> List (Overlay Msg)` and Main maps it with `Overlay.map`. About 10 lines of glue
    per page with a dialog.
19. **CommandPalette needs the model in three places** (shortcut list for `listen` and `subscription`, the
    remote section, a stale-answer check against `CommandPalette.query`). Worked as documented; the answer for
    a text that is gone is dropped by comparing the asked text.
20. **`elm make --output=/dev/null` fails in Git Bash on Windows** ("nul" is rejected); use a real file path.
21. Not verified in a browser in this slice (compile, klar-lint, elm-format and Go tests only).

## Slice F1 (server frame, run B5, 14 Dec 2026)

22. **No library friction in F1.** The slice is server work plus removal of seven pages and the S4 screens
    from the client. Nothing in `src/` of the library was needed or touched.
23. **Migration 1 tables cannot be changed in place.** `idempotency` and `audit_log` of migration 1 have the
    wrong shape for COMMON 1.8 and 1.9 (no user in the key and no body hash; a `role` column and no summary).
    Migration 3 (`infra`) drops and makes them again; it is a new migration, migration 1 is untouched. Both
    tables hold only synthetic or transient rows. Existing audit rows of a database are lost; the README says so.
24. **The S4 palette was removed rather than kept.** Its search hits link to detail pages that no longer exist,
    so it would break "no link leads to a deleted route". `GET /api/search` stays on the new frame for the
    slice that rebuilds it. The orders and vehicles lists lose their row links for the same reason.
25. **A DELETE without a body still needs `Content-Type: application/json`** under the new write wrapper
    (COMMON 1.8). The client's `Api.send` must send the header for every non-GET write; the sign-out route
    is outside the wrapper and takes no key, so nothing in F1 depends on it.

## Slice F2 (sessions, preferences, languages, flags, clock; run B5, 14 Dec 2026)

26. **No library friction in F2.** `Settings.preferencesDecoder`, `withZone`, `withNow` and `Time.customZone`
    did what the docs say. The session answer now carries `zone` and `now`, so the client no longer asks the
    browser for `Time.here` (the `GotZone` message is gone).
27. **`preferencesDecoder` is read from text, not from the flags value.** `boot.js` hands over the saved text
    (`encodePreferences` output) as `flags.preferences`; Main decodes it with `Decode.decodeString`. An empty
    object from the server (a user who never saved) leaves the settings as they are.
28. **Not done in F2, left for F5:** the client does not send `Accept-Language` yet (`Api.get` and `Api.send`
    have no locale argument; F5 rewrites `Api` and adds `Context`), so server messages arrive in English until
    then. The server side is tested (`TestMessagesInNorwegian`).
29. **An app-owned permission `session` (any signed-in user).** The permission map has 27 named permissions
    and no way to say "every signed-in user" (preferences, planning rules). Fleet adds the constant
    `anySignedIn` that the route table accepts and `TestEveryWriteNeedsItsPermission` skips; the 27 stay 27.
30. **No library friction in F3.** The two lists, the stat tiles and the window line built on the same Klar
    parts as before (`Table.server`, `Select`, `Text.caption`); the new JSON only changed the decoders.
    Not a library matter, but recorded for F5: `Table.int` has no way to format grams as kilograms, so the
    weight and capacity columns divide by 1 000 in the column function and show whole kilograms.
31. **Plan and harness details F3 settled.** The small seed has no KRS or SVG depot, so Dana dispatches for
    Oslo only there (`ensureUsers` skips depot codes that do not exist); tests that need her second depot
    call `addKristiansand`. The plan's "SELECT total in the window" is the count with the window condition,
    not a separate query. `dispatched` orders (route in `loading`) appear with F4's staging, not in F3's seed.

## F5 (B12)

- `ServerList.fromQueryString` asks again for every address it is given until the first answer has come. A page that writes the address after every asking step (as the docs show) and reads it on every address change then loops without end and freezes the tab. Workaround: `Lists.follow` writes the address only when it differs from the address the page already has. The docs of `ServerList` and recipe 11 should say so.
- (fixed in track A run 28, used in F8) `Table.exportCsv` writes the visible page on the client, and `Klar.Link.internal` is taken by the router, so a link to the server's CSV file was a plain `<a download>`. `Ui.exportLink` now uses `Link.serverFile`; the C4 case still passes.
- `Table.sortableColumns` is needed on a server table whose backend sorts by fewer keys than the columns: a column the server does not sort answered 422 on a click.

## F8 (B14)

- No image viewer is needed: `AI.md` documents a plain `Html.img` with `alt`, `width` and `height` as the way to show a stored picture, and the Proof tab does that. The class `proof-picture` is only there for `print.css`.
- Fixed in track A run 28 and used: `Link.serverFile` (CSV export link, proof file downloads) and `Table.noMatchState` (orders list: "No orders match" with the table's own clear button; the empty state keeps its own title).
- `Toast.State msg` holds the application's messages, so a page that owns toasts with an Undo action has a model that contains its own `Msg`. It works, but it makes the page's `Model` and `Msg` recursive in type terms; keep the toast state in the page, not in Main.
- `ConfirmDialog` takes its opener's id when opened and the dialog's title in `view`, so a page with two different questions (cancel, new attempt) chooses the title from its own `pending`; there is no way to give the dialog a title per question in its state.
- `Tabs` panels are lazy (`withPanel (\() -> ...)`), so a table inside a closed tab is not built; its state still lives in the page's model.

## F8 rest (B16)

- (solved, 25 Dec 2026) An entry of a row menu could not be a link. `Menu.link` is: Open, Edit, Duplicate and Delivery note of the orders list have an address and open in a new tab.
- `ConfirmDialog.body` with a `DatePicker` and two `TimePicker`s inside works for the new attempt (suggested day and window, `confirmDisabled` until the window is at least 30 minutes, a refused field from the server's 422 shown on its picker with `errorMaybe`). No friction beyond the title note above.
- The sign-in form was drawn while the first session check was still under way, so a signed-in person saw it flash and the C2 case could type into a form that then vanished. Main now shows a `Spinner.panel` until the first answer (`checking`). Not a library matter.
- Main.elm was split before F8's rest: the sign-in page owns its model (`Page.SignIn.Model`), the list glue moved to `Lists.elm`, page titles to `Route.title`, the order tabs' panels to `Page.Order.Panels`.

## F9 (B16)

- (solved) `Form.Spec`'s text said "never declare a `Locale -> Form`"; `Spec.label` exists now and the order form uses it: one constant `form`, labels as functions of the language, typed values stay when the language changes (browser F9). No workaround needed.
- Elm trap, found by the browser file and not a library fault: after a save the form page is replaced by the order page, both are drawn with `Html.map`, and Elm reuses the DOM of the old page. A text input of the form that is removed blurs, and its handler (`Form.left`) sent its message to the new page's tagger: `TypeError: Cannot read properties of undefined (reading '$')` in an `--optimize` build. Main now draws the page inside `Html.Keyed.node "div"` keyed by the route's path. Worth a line in AI.md ("pages that use `Html.map` need a key per page").
- (solved, 25 Dec 2026) `ConflictResolver` compared text only. `fieldWith` and `resolvedValue` keep the type: `Page.OrderForm.Conflict` reads all three versions from the form's own fields, has no parsers left, and compares the customer and the address too, as one field.
- (solved in track A run 37) `Form.query` before and after `Form.update` is the documented hook for "the query changed" of a `Select.serverSearch` (`Page.OrderForm.react`).
- (solved the same way) `Form.get` before and after `Form.update` is the documented way to react to one field ("cash on delivery went above zero").
- `Ui.FormFrame` draws `Submission.view` without a `Form.summary` in the same module, so klar-lint's `submission-without-summary` needed a `klar-lint: verified` marker; the summary is in the page that uses the row.
- The browser's `requestSubmit` twice plus two clicks on Save in one task create one order (C7): Elm handles the first message before the second event, and `Save` ignores a press while the submission is in flight; the Idempotency-Key is the second guard.
- A pharmacy gets the delivery code switch on at once (customer segment from `/api/customers/search`), and a cash on delivery above zero switches it on too; both stay free to change. The server never takes a code.
- `Select.option` labels of the addresses of a customer come from `/api/addresses?kind=site&customer=`; the address of the customer's latest order is added when it is a recipient address (so a webshop customer's last recipient is preselected).

## F10 (B17)

- The plan's missing connected point series is there: no connected point series` is gone: `Chart.pointSeries ... |> Chart.joined` draws the route through its stops, so the schematic's path is one joined series of the depot, the stops in sequence and the depot again (capped at 300 points by `Schematic.points`), not interpolated dots.
- (solved, 25 Dec 2026) A `StateMachine` event button has an id, `StateMachine.eventId`: the dialog of a route's move gives the focus back to the pressed button. After a confirmed move that button belongs to another state, so the focus goes to the diagram.
- `StateMachine` draws a button as "Start loading → Loading" (its label and the target state); the browser case matches the start of the name. With `notAllowed` unused, a move the person may not make is left out of the machine (`RouteState.machine` filters by permission) instead of drawn with a reason; a read-only person sees the diagram and no button.
- `ConfirmDialog.setFailed` shows the server's own message inside the dialog and keeps it open for another try or Cancel; no friction. The dialog's title is passed to `view`, so it follows the move being asked about.
- A route's state is also called "Loading": C3's check "no `Loading` text left on the page" (a spinner) cannot tell the state from the spinner, so the sweep asks the routes pages for no `aria-busy` element instead.
- `Alert.view` without `Alert.polite` has `role=alert`, which the C3 sweep reads as an error state; the rule violations of a route are information, so they are `polite`.
- `Table.footer` takes `List row -> String` and `Table.footerSum` sums an `int` column: the stops table's footers (count, weight, parcels) need no work beyond the attributes.

## F13 (B18)

- (solved) `UploadQueue.addImmediately`: a photo or a file is added when it is chosen, without the "Add files to queue" press.
- `PinInput` takes `Input.insertText` of the whole code in its first box as a paste and fills all four boxes (the DOM value of the first box reads `0000` for a moment); a test must wait for the button to wake up before it clicks.
- `ListItem.view` has no `settings` attribute (`ListItem.list` has), so a row link keeps the default language of its own text; the rows here only carry application text.
- A refused write is rolled back, so the order event `codeRefused` of a wrong delivery code would be lost with it: `Ctx.afterRollback` (http.go) runs a function on the pool after the rollback. klar-go should offer the same (a fact that outlives a refusal).
- The seed used other late and failure reason codes than the plan (`noOneHome`, `accessBlocked`, `earlierStop` ...): the seed now writes the plan's codes (`nobodyHome`, `noAccess`, `previousStop` ...), so the history and the run sheet agree.

## K1 (B19): server onto klar-go

- Server size: 9 934 -> 9 372 non-test Go lines. The application no longer has its own sessions, idempotency or audit tables; klar-go keeps `klar_sessions`, `klar_idempotency` and `klar_audit` (migration 6 moves the audit rows over).
- (solved) What klar-go lacked: the upload route is `App.Upload` (F17), a fact that outlives a refusal is `Ctx.OnRefusal`, and since 25 Dec 2026 `Content-Language` and the saved language come from klar-go, and `App.Serve` serves the App itself, so `ServeHTTP` and `serve` in `http.go` are deleted.
- Test race, not a server change: browser case F10 failed in 1 of 2 full runs because it waited for `/shift|bay/i` in the confirm dialog, and the dialog's own text ("a free loading bay and a confirmed shift") matches before the server has answered, so the case read the confirm text as the refusal. The case now asks the server for the refusal first and waits for that exact message in the dialog. Lesson for every app: a wait for words in a dialog must not match the dialog's own explanation.

## F11 (B19): sequence editor

- `Sortable`, `History`, `Splitter` and `Select` fit the editor with no workaround: `Sortable.reorder` with the states before and after one `update` gives the new order, a change is one `History.record` step, and `History.isAtSavedPoint` is the leave guard's dirty flag. `History.markSavedAs` with the draft rebuilt from the server's answer keeps undo past a save.
- No drag between the pool and the list: `Sortable` is one list (KLAR-CAPABILITIES says so), so "Add" is a button column of the pool `Table` and removing is a button on the item. Stated in SPEC.
- `History.shortcuts` needs a `Shortcut` list; the app has no root list yet (the palette and help come later), so the editor's own wrapper carries `Shortcut.listen` and Ctrl+Z works while the focus is inside the page. Without `Shortcut.subscription` a key pressed with nothing focused does nothing; the root list of a later slice should take these two shortcuts over.
- A change of a `Select` is found by comparing `Select.value` before and after `Select.update` (as `Lists.elm` does for the status filter); there is no `onChange`. Not a gap for this screen, but every crew select repeats it.
- The table's search box is not `type=search`: the browser case finds it by its accessible name ("Search the table"). The Sortable handle carries `aria-roledescription`, which the J3 case uses to focus the handle of a stop before driving it with keys only.
- The fixture `OSL-<tomorrow>-03` has no driver, so the server's first refusal of Publish is "needs a driver", before the capacity rule: the editor's Publish reason names a missing crew before the hard rules, and J2 picks Fredrik Ledig first. The small seed books both cooled OSL vehicles tomorrow (one on a published route), so the cold-chain case runs on `-04` (cooled truck, cold-chain driver) and switches to `EL 10002` and back.

## F12 (B19 L17)

- Transfer (fixed in 758f4fbf): Move stops moved all three stops because the app passed its choosable stops to `Transfer.setOptions`, which chooses every option it is given. Fleet's own bug: it now opens with `Transfer.clear` and the items reach the field through `Transfer.options`. J16 asserts exactly one stop moved.
- Proposal: nearest neighbour alone is worse than the seeded order on `OSL-<tomorrow>-09` (windows make the late minutes dominate), so `proposal` starts 2-opt from the better of the stored order and nearest neighbour. Still never worse on the objective.

## F14 (B20)

- WorkQueue: no library shortfall found. The detail is drawn per record from the app's own `Remote Detail`.
- Seed and browser: `NF-100003` is the demo order for step 2, but the F8 browser case gives it a new attempt first, so the F14 browser case takes another failed order. An open `failedDelivery` exception whose order was re-attempted from the order page stays open: New attempt is then disabled with "Order is new, not failed". Closing the exception from the order page is not built.
- Seed: BGO today route `-03` computes a hard `coldChain` or `licence` violation after a change of driver (the new driver's shift moves the departure); reassign refuses it with the rule. The effect of a successful reassign is therefore only covered when the small seed has a free driver the engine accepts (the Go test skips otherwise).

## F15 rest (B21)

- Calendar: the day buttons carry the text of their marks in `aria-label` and `title` only (`"13 unplanned orders"`), the count itself is `aria-hidden` and shows `9+` above nine. The browser case reads the label. No shortfall.
- Popover: the trigger button gets the id `<popover id>-trigger`; a `Button.id` given in `Popover.trigger` is not used. Documented nowhere; worked around by using the generated id. Library request (docs): say so in Klar.Popover.md.
- Shortcut: a page-level key (`[`, `]`) reaches the shell only through `AppShell.shortcuts`; Fleet gives the shell the current page's attribute from `RoutePages.shortcutAttribute` and the page's `Shortcut.subscription` from Main. Works with focus on a button or on nothing.
- Latent bug fixed: `Page.Plan` decoded the answer of `stops/insert` at `route.route.version`; it is `route.version`. "Add selected to route" therefore always showed "The server reply could not be read" until the J1 browser case ran.
- Remembered depot: the address wins; without `?depot=` the key `depot` of the person's `ui` text is used. Changing the depot select writes the address (the page starts afresh) and saves the merged `ui` object.

- F16 dashboard: Chart.gaugeRemote takes a Float only, so a day with no stop that has a time window (rate unknown) draws 0 % in the red zone; the page cannot say "no data" on the gauge. Workaround: none (value 0). Library request: let a gauge remote show its empty text for a missing value.
- F16: Stat.onClick would make a tile a drill-down link, but it takes a message, not an address, so tiles are not clickable; the donut is the drill-down.

- F17 (16 Dec 2026): `Kanban` with a server that may refuse works as its page says; the bookkeeping (kept columns, kept `Move`, round, `saves`) is the same for both boards and lives in `Page/Dispatch/Lane.elm`. A 422 answers a general line ("Some fields need attention.") and the rule in `fields`: the board shows the field text. The toast's Undo has to be sent against the version the answer gave, not the board's (the board is reloaded after the move and may not have arrived). `Kanban` column labels are fixed strings in the columns, so a language switch needs a reload to translate them (a library request: labels from a function of the locale). The move panel's destination `select` answers `input` and `change` events together; a browser case that sends only `change` does nothing.

## F19 (B23)

- The ticker (`server/ticker.go`) does not call handler functions: a handler needs a klar Ctx, which only klar can build. `simulateStep` sends the request a person would send, in process through `Server.ServeHTTP`, with a session of the seeded System user (a row in klar_sessions, 48 h). Every rule, the audit row (user System) and the change feed therefore hold for it. Each request is its own transaction, not one transaction per step. The delivery code and cash on delivery are passed from the order; a stop whose order needs a photo fails instead of delivering.
- The simulated arrival time is the server clock; there is no seeded delay on delivered stops.
- `GET /api/changes?since=` answers `{latest, now, entities}` where entities are the distinct `klar_audit.entity` values after `since`. Notifications are not written yet (F20).
- Client: `Live.elm` (poll every 10 s while visible and not paused, Live/Paused button in the top bar, stale banner after 3 failures), `LiveRefresh.elm` (entity to page refresh). Not refreshed: the sequence editor, the order form, the driver's run sheet (they hold drafts or state).
- Form.query: the gap comment in `Page.OrderForm.react` is removed; the page already used it, and it is the documented hook.

## F20 (B23)

- The server clock is now a method (`Server.now()`) over `Server.clock`; the day roll pins it to the morning of a day it rebuilds. Tests set `app.srv.clock`, not `now`.
- A day that has passed cannot go through the handlers (they stamp the time of now, every stop would be late), so the runs of past days and the stops of today due before now are written by SQL in `dayroll_runs.go`; planning, publishing and creating orders still go through the handlers as System.
- The seed's shifts are as long as the route (3 to 4 hours), so a shift can end before the demo clock's 10:30. The fixture "published route with a planned shift" therefore sets the shift of the chosen route to planned even if it has ended (it prefers one that has not).
- Planned routes on the small seed have few stops (1 to 6), so `late_stops` is mostly 0; the fixture "a draft tomorrow" prefers a route with late stops and otherwise reverts the biggest published route to draft. On a Sunday the roll plans nothing (no shifts), so the Oslo fixtures cannot hold then.
- Failed stops of rolled days open an exception; `resolveStale` keeps at most 6 open per depot (resolution `returnToSender` and the order `returned` for failed deliveries).
- Notifications use the audit time of the `since` row to decide whether the feed names `notification` (no audit row per notification).
- Main.elm is 577 lines: `expireFailure`, `expireOnMaybe` and `forgetLists` moved to `Reset.elm`.
- Browser case: `scripts/browser-notices.test.mjs` (add to `browserTests` in apps.json).

## F21 Customers (16 Dec 2026)

- Fixed 17 Dec 2026: the customer form's 409 uses `ConflictResolver.fieldWith` per scalar and per stored row, with `resolvedValue` and `Form.fillRows` (the library recipe "A Klar.Form with rows after a 409"). The order form (`Page.OrderForm.Conflict`) still has its text workaround (finding 138); its next slice can use `fieldWith` too.
- The Fleet pages asked for `/favicon.ico` and the 404 reached the console of a browser case at random: `public/index.html` now has an empty data-URL icon.
- The orders list takes `customer` as a list parameter (`Kinds.orders`), but the screen does not say that the list is narrowed to a customer; a chip for it belongs to the saved-views slice (F22).
- `Spec.rows` has no hidden field, so a stored address row carries its server id in an ordinary text field (`rowId`) that the form never draws; `Declaration.encode` sends it as `id`. A `Spec.hidden` would remove that.
- The DOM id of a row's field counts from 1 (`customer-addresses-1-postal-code`) while the server's path for the same row counts from 0 (`addresses.0.postalCode`); `Spec.serverKey "addresses"` maps one to the other correctly, but a browser test must use the DOM id.
- `ConfirmDialog.consequences` takes a list of lines, not a string.
- The `Lists` glue has one `status` control; the customers list uses it for active/inactive and puts the segment in quick buttons (`Lists.Quick`), which is a second filter without a second control.
- Main.elm is 582 lines: `landList` and the customers' step moved to `Reset.elm`; the customer screens live in `CustomerPages.elm` (the pattern of `DriverPages` and `RoutePages`).
- Browser cases: `scripts/browser-customers.test.mjs` (add to `browserTests` in apps.json); C3 in `browser.test.mjs` now visits `/customers`, a customer and `/customers/new`.
- `public/main.js` is 4.9 MB with `--optimize` (the bar is 3.5 MB).

## F22 Saved views and bulk actions (17 Dec 2026)

- Fixed: the customer chip of F21's finding (the orders list says it is narrowed to one customer, with a remove button).
- A saved view keeps the rule and the query, not `setParams`. The orders status therefore moved from a parameter to a condition of the rule (`StatusRule`), read into `status=` by `Api.listUrl`, the export link and the bulk filter. Date, depot and customer stay parameters (the scope of the page) and are not in a view. Seeded view "Unplanned orders" replaces the old "Unplanned for tomorrow" (it held dates and a depot).
- `SavedViews` saves from the "Save" button; Enter in the name field does not submit in a browser case (clicked the button).
- Bulk by "all matching" sends the list's own parameters (`filter`) and the exceptions; the server reads them through the same `orderSpec` as the list. A dispatcher's orders in another depot are skipped with `otherDepot`, as a single action is refused.
- Main.elm is 598 lines (limit 600): the next slice that touches it moves a step into `Reset.elm`. (27 Dec 2026: what an address opens is in `Enter.elm`.)
- Browser cases: `scripts/browser-orders.test.mjs` (add to `browserTests` in apps.json).
- Left: SavedViews on routes (the server route and seed exist: `/api/views/routes`, now `/api/saved-views/routes`), the order form was not touched.

## F23 Drivers and absences (17 Dec 2026)

- Replaced with run 39's answer: the exception queue's saved views are a plain `SavedViews` beside the `WorkQueue` (`Page.Exceptions.Views`; the rule is the status condition, `currentRule`, `revision` and `changes` tell when to apply and when to store), no hidden `ServerList` any more; the seeded view and the browser case of F22 are unchanged and green.
- Not replaced: `StatusRule` (status of the orders and routes lists as a condition of the rule). Moving it to `ServerList.setViewParamNames [ "status" ]` changes what the seeded views and the stored views of every user hold (rule to params), so it needs a server seed and a migration of stored views; left for a slice that owns saved views.
- The idempotency-key seed of a page that Main hands out per visit (`model.seed ++ visits`) is the same on every visit to a form that does not bump `visits`: a second visit with another body got 409 "Use a new key". The driver screens keep their own visit counter (`DriverScreens.opened`); the customer form has the same latent fault.
- `Calendar.view` takes the message wrapper itself (no `Html.map`); the day buttons have ids of the form `<calendar id>-d-<date>`, which the browser case clicks twice for a one-day range.
- Main.elm stays at 599 lines: the entry of the customer and driver screens moved into `Reset.enterScreens`.
- Browser cases: `scripts/browser-drivers.test.mjs` (add to `browserTests` in apps.json).
- Left: driver depot filter in the list (the server takes `depot`, the list has no control), live refresh of the driver pages, a field-by-field merge on a 409 in the driver form.

## F24 Shift schedule (17 Dec 2026)

- A browser click on an empty TimeGrid slot makes no gesture when the press and the release arrive in one frame (the mouse-up listener is installed after the render that follows the press): `page.click` of the browser helper therefore cannot create. The case `browser-schedule.test.mjs` presses, waits 120 ms and releases (`slowClick`). Not an app fault; a note for the helper (`scripts/lib/browser.mjs` could offer a held click).
- The shifts, the absences and the calendar marks arrive one after the other and each redraws the grid; a gesture begun in that window is lost, so the cases wait 1.5 s after the first events.
- Space on a focused event picks it up only with the key event of `scripts/timegrid-browser.test.mjs` (text and unmodifiedText ' ', no `code`); with `code: 'Space'` the button was pressed and the drawer opened.
- The depot `Select` of the schedule lists every depot (`GET /api/depots`), also to a dispatcher with two; the server refuses writes outside the dispatcher's depots, as everywhere.
- The shift page lives inside `DriverScreens` (route key `schedule`, entered by `Reset.enterScreens`), so Main.elm stays at 599 lines.
- Browser cases: `scripts/browser-schedule.test.mjs` (add to `browserTests` in apps.json).
- Left: shading of the hours outside a driver's usual day (`resourceWorkingHours`), live refresh by feed message, D4 (week, vehicles, copy week).

## F25 Vehicles (17 Dec 2026)

- `Spec.text` without `required` gives a `Maybe String` in the values record (model, as the driver's phone), and `Spec.number` without `required` a `Maybe Float`; the compiler error names the mismatch 9 fields later, which is hard to read.
- `Tabs.withPanel` takes one `Html`, not a list: each panel is wrapped in a `Layout.stack`.
- A `ConfirmDialog` whose action was refused stays open with the refusal, so Retire asks again from the same dialog; a click on the page's own Retire button then hits the inert page behind it (the browser case clicks Confirm again).
- The history of a vehicle goes through `Page.Customer.History`, whose field names come from `Copy.Customers`; the page translates the field names of the changes first (`Copy.Vehicles.word`), which `Copy.Customers.word` passes through unchanged.
- The vehicles list moved out of Main into `VehicleScreens` (list, page and form; entered by `Reset.enterScreens`), so Main.elm went from 599 to 581 lines.
- `Api.elm` still has `Vehicle` and `vehicleDecoder` (the schedule's vehicle select reads them); the dead `Maintenance`, `VehicleDetail` and their decoders are removed.
- Browser cases: `scripts/browser-vehicles.test.mjs` (add to `browserTests` in apps.json).
- Left: plans are read-only (F26 edits them), work orders are read-only (F27), no live refresh of the vehicle pages, the `Use` period is fixed to the last eight weeks (the endpoint takes `from` and `to`).

## F26 Maintenance plans, partly (17 Dec 2026)

- Server done (`maintenance.go`, 3 Go tests); client has the tiles and the Due tab only. Left: the plan Drawer with `NumberInput` / `RecurrencePicker`, plan editing from the vehicle tab, the Work orders tab.
- The mechanic lands on `/maintenance` (Main, Navigation); `browser-dashboard.test.mjs` D5 follows.
- `Remote.fromResult` does not take an `Api.Failure`: pages use `Remote.settle` with `Api.failureProblem`.
- `TestEveryRouteIsHit` needs each new write route in `f2WriteRoutes` (order_write_test.go).
- J12 (orders browser file): the bulk dialog's options and the typed count were used without waiting for them; it now waits for each state (it passed 5/5 alone twice and with concurrency 2).

## F27 Work orders (17 Dec 2026)

- Done: server (5 Go tests), the Work orders tab, the order page with status actions, the form with `Spec.rows` lines and "Book workshop"; the workshop and in-progress tiles open the tab.
- Deviation: the tab is a plain `Table` over the first 100 rows, not a `ServerList` (no paging, no address query); Main.elm is 595/600 so the screens live in `WorkOrderScreens.elm`, wired through `Reset.workOrdersStep`.
- Scheduling uses the days stored on the order; the order page has no inline date entry (Edit sets them). Left: a `ServerList` tab, a Schedule drawer with dates, the vehicle page linking its work order numbers, the due plan row action in the vehicle's Maintenance tab.
- A shared browser server means J10 finishes the seeded due plan; later cases create their own plan through the API.
- Browser cases: `scripts/browser-workorders.test.mjs` (add to `browserTests` in apps.json).
- F27 rest (17 Dec 2026): the Work orders tab is now a `ServerList` (own `Page.Maintenance` wiring with `Lists.follow`-free steps; the list's query is not in the address because the tab shares the page with the Due tab); the schedule `Drawer` with two `DatePicker`s replaces "edit the days first"; the vehicle tabs link to orders and book the workshop; a browser case schedules a visit over the published route OSL-261213-08 and sees `vehicleUnavailable` open. Fixed here: Page.WorkOrder's "scheduled" action needs a literal button id for klar-lint's opener rule.

## F28 Reports (17 Dec 2026)

- Done: both reports with their servers, exports, tests (4 Go, 2 browser J13, 3 elm-test). The headline always comes from the period (`daily_stats`), the rows from the grouping, and a Go test proves they add up for every grouping.
- Design: a control writes a new address (`Step.go`) and the page reads the query when it is entered (`Ui/ReportFrame`); no state is kept twice.
- KLAR note: `DateRangePicker` has no change message; the page compares its value before and after each message to know a period was chosen.
- Heat map weekdays are Monday to Saturday (Sunday has no deliveries in the seed and is left out).

## F29 Administration and audit (24 Dec 2026)

- The seed wrote orders, publications and confirmed shifts dated after the clock; nobody noticed until the
  audit log, sorted newest first, opened on next week. `TestSeededAuditIsNotInTheFuture` guards it.
- The mechanic saw Orders in the navigation without `order.read`; the entries now follow permissions.
- `RemoteView.view` returns `List (Html msg)`, unlike every other `view`: inside a list of children it needs a
  wrapping `Layout.stack`. The compile error points at the whole list, not at the call.
- (solved) `PermissionMatrix` cut "Administrator" to "Administrat..." at 1280 px.

## F30 CSV import (24 Dec 2026)

- The rows are kept as the text the file had. A typed `DataGrid.number` column cannot show a text it cannot read:
  the cell is empty, `DataGrid.rejected` marks it, and the server's message quotes the text.
- KLAR GAP: a `DataGrid` cell is one line that ends in an ellipsis, so it is no place for a problem text of a sentence.
  `DataGrid.width` (used for the eleven short columns since 25 Dec 2026) moves the cut and does not remove it. The page
  lists the problems in full above the grid.
- `DataGrid.rejected` also marks cells of rows without typed text, when it is called after `accept`. The manual only
  speaks of rows that were sent.
- The language switch reached the page but not the server: messages and CSV files followed the browser's language.
  klar-go reads the saved language with the session and applies it to messages and files.
- The top bar's brand lay under the bell at 390 px, because the bar had three buttons with text. Sign out is an icon now.

## F31 Norwegian, dark, density, settings (24 Dec 2026)

- The switch of language, mode and density was only kept in the browser: `Main.remember` never called
  `PUT /api/preferences`, so a second browser started in English. It does now, one save at a time: two saves on two
  connections landed in the wrong order in a browser run (the sign-in's `en` after the click's `nb`).
- The sweep found the raw route status on the day plan's cards, `auth.login` in the audit log, and five English
  transport messages. Stored English sentences (audit, order history, notifications) are translated by phrase in
  the client; a sentence without a known phrase is shown as stored.
- Record data stays as written: work order titles and lines ("Repair", "Labour, workshop hours") are typed text.
- String literals left in `Page/`: ids, keys, codes, and the English field names `Spec` uses before `Spec.label`.
- `<html lang>` followed nothing; `boot.js` sets it from the saved preferences.

## F32 Palette, search, keyboard, narrow, session (24 Dec 2026)

- A key reaches only what is around the focus, and after a navigation the focus is on the shell's content, outside
  the page. The day keys, the sequence editor's keys and the queue's `a` and `r` are therefore in one list at the
  root (`Palette.shortcuts`), built from the route. It also settles `g r` against the queue's `r`: `WorkQueue.onKey`
  and `Klar.Shortcut` know nothing of each other's pending sequence, so with both, `g r` would also press `r`.
- `ShortcutHelp` shows exactly that list, plus `extra` for the keys of `WorkQueue` and `TimeGrid`.
- A command of the palette that opens a page leaves the focus on `#klar-page-start`; `AppShell.goToContent` in the
  same update puts it in the new page, as the manual says.
- A session that ended over an open form lost the draft, because signing in entered the page again. The same person
  now gets the page as it was; another person gets nothing of it (before, the lists and drafts of the first
  person were still in memory).
- `/api/search` needed `report.read`, which has nothing to do with what it finds, and so refused a mechanic everything. It asks
  for the read permission of each kind now, and keeps a driver to the own routes.
- Below 1024 px the plan, the boards, the sequence editor and the schedule show a notice above the page. The plan's
  two columns and the schedule stack now. Differs from the plan: the page below stays usable, not a read-only copy.

## D1 Route start and close-out (24 Dec 2026)

- `CheckboxGroup` (with `selectAll`), `NumberInput`, `MoneyInput` and `Radio` carried both forms from their references
  alone. No library gap.
- Differs from the plan: a dispatcher may make the check too (`/routes/:id/check`). Without it nobody could start a route
  from the board when the driver has no account, which is most drivers of the demo.
- A minor defect opens a repair order as well; the plan named only the unsafe one, and the text would have gone nowhere.
- The search of the exception queue did not find a route code or a plate. It does now.

## F34 Against the bar (24 Dec 2026)

Found by opening every page as every role on two days, in both languages (`browser-walk.test.mjs`), and by the full seed:

- A mechanic who opened a delivery note or a run sheet by its address got a page without a heading, or one that loaded for
  ever; an order's address showed the raw permission name. All three now say that the page is not for the role.
- Rule codes of the server (`shiftLength`, `longWait`) stood in the sequence editor and in the refusals of the board. They
  have names in both languages; the codes travel beside the message only.
- The run sheet on paper ran the address into the recipient ("OsloMottaker"): two `Text.text` in a row are inline.
- The sequence editor cut its right pane off at 390 px. `Splitter.stackBelow` was all it took.
- The small seed hides what 101 000 orders cost: six answers were over budget. A `klar.List` that joins tables for names
  counts and skips through the joins as well; the same names as scalar subqueries in `Columns` made the last page twenty
  times faster. Worth a line in klar-go's manual.
- The browser cases had their dates and route codes written out, so they ran on one Sunday only. They follow the clock now.

The library gaps the plan foresaw (section 8), and what became of them:

1. `Kanban` has no drag: still so, by decision. The board says "move".
2. `Chart.scatter` could not join points: solved, `Chart.joined` draws the schematic's path.
3. `WorkQueue` rows are plain strings: severity and kind stand in the title; the clock has its own tone.
4. `Recurrence` has no server twin: the client sends the rule and its dates (F26, D3).
5. `UploadQueue` has no preview: the stored picture is shown after the upload.
6. No duration input: `NumberInput` with the unit.
7. `TimeGrid` for more than about ten people: eight a page, and the week as a table (D4).
8. `Sortable` is one list: "Add" and "Remove" are buttons, moving between routes is a `Transfer` dialog.
9. `StateMachine` cannot disable one transition: it is given only the moves the role may make. The long names that ran
   out of their box at 1280 px and the missing ids of its buttons are solved.
10. The browser helper has no file input, offline or print: done through `page.send`.

## F33 Hardening (24 Dec 2026)

- The coverage run found writes that the route table said were covered and no test reached: editing a work order, assigning
  an exception, the resolutions "resequence" and "credit", and a departure on another day. They have tests now
  (`remaining_test.go`) and held. A hand-kept list of "hit elsewhere" routes is not proof; the coverage number is.
- `main.js` is 7.5 MB (1.2 MB gzipped), twice the 3.5 MB bar. The other example applications are 6.2 to 7.4 MB, so the
  size comes mostly from the library and the compiler's output, not from Fleet's own screens. No minifier is installed.
- `/api/search` scanned the orders with LIKE; measured and changed in F34.

## D6 Notes and the maintenance calendar (24 Dec 2026)

- `CommentThread` offers "Reply" on every comment as soon as `onSubmit` is given. A flat list of notes cannot turn it off, so
  the notes got replies (`reply_to`), which the plan did not ask for.
- `CommentThread` says "1 loaded comments" for one comment.
- The words of the thread are fixed ("New comment", "Comment"): the heading above says "Internal notes", the field says "Comment".
- `Calendar.count` reads out only its text, so the number has to be in the text too ("Plans due: 3"); the first version left a
  screen reader with "Plans due".

## D5 Utilisation and cost (24 Dec 2026)

- The server sends sums and the client works out every ratio from them, so a footer over the rows and the headline are one
  calculation. Only the cost per stop comes ready, because it is rounded to whole øre.
- By vehicle kind there is no column for the shift: a driver may take vehicles of several kinds on different days, and a share
  given to each kind would be invented.
- A new report needed its key in `Reset.elm` too, or the page stayed on "Loading" without a request. The browser case found it.

## D4 The week and the vehicles (24 Dec 2026)

- The plan names a `ToggleGroup`; its page says to use `SegmentedControl` when exactly one view is chosen, so that is used.
- The hours stand under the driver's name: seven days, the name and a column of hours do not fit in 1280 px beside the navigation.
- A draft may break rules in the plan editor, so a move by vehicle asks for `strict`. Without it a draft with chilled goods
  would have stayed on a vehicle without cooling.
- `Page/Schedule.elm` was 877 lines with the new views; its state and requests are now `Page/Schedule/State.elm`.

## D3 Standing orders (24 Dec 2026)

- Differs from the plan: `generate` takes no dates of its own; it uses the dates the last save stored, so a press or the day
  roll can never make an order the rule does not have. Saving makes the first orders at once.
- The notification that a standing order runs out pointed at an entity no page showed; it now opens the customer.
- (solved) `RecurrencePicker` lost a click when two weekdays were pressed before it had drawn again. The browser case
  presses them without waiting now.

## D2 Breakdown, rescue and the driver's notices (24 Dec 2026)

- Differs from the plan: the rescue is a form in the exception pane, not the Move stops dialog. That dialog moves to one
  route; a real rescue needs several, and with the demo's rules (chilled goods, the length of the day) one route could never
  take them all. The engine fills the form, and "Back to the depot" takes what nobody can.
- `driver_seen_version` alone could not say what changed, and the driver's own check and close-out bump the version too. The
  route keeps the sequence the driver last saw, from the first change until Seen.
- A refusal now says the rule in words ("chilled goods need a refrigerated vehicle (coldChain)"), not only its code.
- KLAR: no gap for the queue of unsent recordings; it is an application module (`src/Outbox.elm`). It is not kept over a
  reload, because the app has no storage port of its own.
- (solved) `StateMachine` let a long transition name run out of its box at 1280 px with six states.

## The improved library (25 Dec 2026)

Every gap marker of the application was checked against the library as it is now. One was left in the code, the
one-line cells of `DataGrid` (`Page.Import.Grid`); f3-2 below added one for `TimeGrid`. What came up on the way:

- An order whose customer or address someone else had changed showed no conflict: the two were left out of the
  comparison, the form took the new version number, and the next save wrote the old address over the new one. The
  comparison has them now, and changes that do not clash are put into the draft (`OrderConflictTest`, browser C6).
- After "Apply resolved values" the resolver went away with the focus. It goes to Save now, in the order and the
  customer form.
- The dashboard's gauge drew 0 %, in the lowest zone, when no stop with a time window was done yet. It says so instead
  (`0 / 0` with `Chart.emptyText`; browser D4).
- The calendar of the shift schedule read "unconfirmed shifts" for a marked day without the number (browser F24).

## Two testers and every role (25 Dec 2026)

What they found, by cause. The ids are theirs.

- **A question that forgot the page (1-1).** Back changes the address before anyone is asked. `LeaveGuard` puts it back, and
  that second change opened the page anew, so Stay emptied the form. `Main` keeps the page now when the guard is open or
  when the address it hears is the one it already shows.
- **A state without a way on (1-2, 2-1).** A partial delivery leaves the order `out`, and every resolution wanted `failed`.
  `server/remainder.go` says when parcels are left with the depot, and the resolutions, the order page and the reports ask it.
- **Rights by address (1-3).** The navigation hid the customers and the board from a driver; the server answered them.
- **Actions the server refuses (1-5, 1-6).** `Context.mayChange` is the one place that knows the depot rule on the client.
- **Texts that were wrong for some roles (1-7, 2-9).** An empty history and a hidden one were the same answer.
- **Codes on the page (1-21, 2-7, 2-8, 2-11).** `Remote.withCode` is for whoever repairs the program, so it is not used in
  what people read; the audit sentences replace the server's own codes also in English (`Copy.Trail`, `TrailTest`).
- **Columns behind the edge (1-11, 2-6).** Fixed widths for the short columns, and city and depot last. Browser tests ask what
  is on top at each heading (`hiddenColumns`), so a column behind the pinned actions counts as hidden.
- Money is written as Klar writes it in tiles and tables ("NOK 285.93"), also where the app made its own text ("kr 285.93").
- KLAR: a refused file in `UploadQueue` with `addImmediately` keeps the next good file waiting behind a dimmed "Add file to
  queue". The driver has "Clear selection", so it is left as it is.
- KLAR: a `Kanban` with moving disabled still says "Choose a move button. Arrow keys choose a stage and position".

### The recheck after the fixes

- **A warning that outlived what it warned about (r-1).** `lateRisk` closed only when an estimate improved. It closes now when
  the driver reaches the stop and when the stop leaves the route; migration 11 closes those that older builds left open, and an
  invariant keeps it so.
- **A pickup dressed as a delivery (r-2).** The run sheet, the stop and its results have words of their own for a pickup, and the
  number of parcels collected is asked for on the server too. The messages to the recipient still speak of a delivery.
- **A drill-down that showed something else (r-3).** The report counts attempts and the list shows orders as they are now, so no
  mix of the list's own filters is the cell. `failedOn` is one parameter for the four things a cell is.
- **Codes without words (r-4, r-6).** `words_test.go` reads the server's source for audit actions and order events and
  asks `src/Copy` for each, so a new code without a name fails there.
- KLAR: `Diff.lines` of two texts that both lack a line end at the end marks "No newline at end of file" on both sides, and
  has no way to turn it off. For a list of short values it is not the right component anyway: the proposal is a list now (r-5).

### A fresh tester (f1, 25 Dec 2026)

- **A count that was asked for and never shown (f1-1).** A pickup of 1 of 3 parcels was an ordinary "Delivered". The driver's
  stop, the tracking, the attempts, the route and the exception say "1 of 3 parcels collected" now, and `parcelsMissing` tells
  dispatch. Looking for the same fault: a result recorded by a driver had no sentence in the tracking at all, only a seeded
  one did ("2 of 3 parcels delivered", "Failed: ...", "Received by ..."). Both have it.
- **A change without an audit row (f1-2).** klar-go writes `request.write` with the address when a handler writes no row. The
  test harness fails on such a row now. It found two more: reading notifications, and a standing order with nothing to make.
- **Codes in the values, not only in the sentences (f1-3).** `Copy.Change` has the words for every changed field: in the audit
  log and in the history of a customer, a driver and a vehicle.
- **Deletes at once (f1-5).** The shift asks first; so does removing an absence, which had the same fault.
- **Focus after a refusal (f1-6).** `Ui.Refused` takes the names the server uses and the ids of the form. Also used by the
  close-out, the resolution of an exception, the workshop days, a new attempt and the bulk change. A button that goes away with
  what it did ("Seen", "Start the route", a sent report) gives the focus to what replaced it.
- **The depot is not the role (f1-7), a question that says what will happen (f1-8), days as the reader writes them (f1-9: also in
  the stored sentences of the log), room above the buttons of the run sheet (f1-10), rows named in the reader's language (f1-4).**

### A second fresh tester (f2, 25 Dec 2026)

- **A message that its own focus took away (f2-1).** The fix of f1-6 moves the focus to the refused field, and pickers and
  number fields send a message for a focus: the update removed the field's message on every one. `Refused.settled` removes it
  when the *value* is another. The same rule now on the check, the close-out, the stop page, a new attempt of an order, the
  bulk change and the resolution of an exception.
- **A notice above, a button below (f2-2).** A save that meets somebody else's change moves the focus, and with it the page, to
  what it says. Also when a value clashes, and on the customer, driver, vehicle and work order forms.
- **Forms in drawers (f2-4).** `Ui.Discard` is the question of the pages, for a drawer or a dialog: standing order, plan and
  shift, and with the same fault the account, the new password, the workshop days and the absence. Escape, Cancel, the cross and
  a press outside ask when something is changed; Back and the menu ask through the leave guard, which now follows the page that
  is open (`Reset.guard`). Small dialogs with one choice (a date for many orders, a new attempt, a new route) close at once.
  In a number field the first Escape takes back the number being typed, as `Klar.NumberInput` documents; the next one asks.
- **Focus lost with what was pressed (f2-5).** The grid of an import goes away with the last bad row: the focus goes to the
  notice, and to the result after an import or a discard. The table shows days, times and weights in the reader's form whether
  they came from the file or from the grid.
- **A pale button without a reason (f2-7).** The window that is too short is said at the time field, and so is a credit that is
  not a number.
- **One line per skipped order (f2-3), words (f2-6: one draft "is" checked, a day plan is not a route, "t" for hours in
  Norwegian also on the driver's page, only the message about the role on a phone), a single day written once (f2-8: also in
  the maintenance list and on the vehicle), a page margin around the print documents on screen (f2-9; none on paper, where the
  sheet has its own).**

### A third fresh tester (f3, 25 Dec 2026)

- **Columns that asked for more than the page has (f3-1, f3-5).** Several columns with a `minWidth` get equal parts, so the
  largest counts for each. In the audit log that pushed "Show details" behind the edge, and an `actions` column is 96 px unless
  told otherwise, too little for a button with an icon and two words. One column has the `minWidth` now, the others a `width`;
  the row opens the details too. The table of the on-time report has the whole width, the reasons for lateness stand under it,
  and names wrap. The same fault, measured on every page at 1280 px in both languages, was in the failure report, the users, the
  delivery attempts, the earlier imports, the work orders and the interval of a vehicle's plans.
- Still wider than 1280 px: the orders and routes (city and depot last, on purpose), the stops of a route, the matrix of roles
  (44 px), and the utilisation report with its nine or ten figures, where the name is pinned now.
- **An offer the view does not keep (f3-2).** KLAR GAP: `TimeGrid` turns off creating only together with moving and
  resizing (`readOnly`), and its help line promises "Enter starts a new event". By vehicle answers a new event, and a move in
  time only, with a message that names the day plan.
- **The focus after a note (f3-3)** goes to the empty field; the button that was pressed is disabled by then. A note
  that could not be sent had the same fault, and keeps its text and the focus.
- **The focus after "Keep editing" (f3-4).** `Ui.Discard` named the close button as the opener. With `""` the dialog gives the
  focus back to what had it: the field after Escape, Cancel after a press on Cancel. All seven forms in drawers and dialogs.

### The closing round (g1, 26 Dec 2026)

- **A proof photo lost without a word (g1-1).** Deliver recorded the stop while a photo was on its way, and the server then
  refused the photo. The stop page asks now, and names each file and why it is not stored. When the last one is stored the stop
  is recorded by itself; "Record without the files" is a choice. The only other upload is the file of an import, and there
  the next step is shown only when the server has it.
- **A shift taken away from its route (g1-2).** Delete and cancel asked for the routes of a shift, a change did not. The server
  refuses a change that leaves an open route without its driver or outside the hours, and names the route. A change that brings
  a shift nearer to its route is let through, so a rule that is broken already can be put right.
- **Two vehicles for one shift (g2-1).** The vehicle was left out of g1-2: a route moved to another vehicle left the old plate on
  the shift, and the vehicle of a shift could be changed under its route and then be given to somebody else. The route decides
  now (`server/shift_vehicle.go`): whatever writes a route brings its shift in line, and a planned shift without that route
  gives the vehicle up when the route needs it at the same hours; each is a line in the audit log. The shift alone cannot
  change it, and a vehicle on an open route is not free for another driver. Day read its shifts once and showed the old plate after
  By vehicle; it reads them again. A shift that is made after its driver's route is still not tied to that route until the
  driver is chosen on the route again; that was so before.
- **A move that went to another day (g1-3).** The view looked the shift up among those of the day shown, and found nothing after
  the keys had turned the page. It remembers what it has seen, so the move is saved. By vehicle a route keeps its day, and the
  view says so and goes back. A refused move also takes back the "Moved to" that was announced.
- **"5 acknowledged, 0 skipped" with one left (g1-4).** The client leaves out those of high severity before it asks, so it counts them.
- **The focus, once more (g1-5).** Two causes. A button that goes away: the focus goes to what replaced it or the next row
  (sequence, exception, standing order, take the latest in three forms, result of the day plan and of a bulk change, steps of a
  work order, a refused shift move, sign-in over an open form, a recording that waits on the run sheet). A button that is drawn
  again: an alert put in front of it in the same list moved every later element one place, and the browser got new ones. Such
  a list keeps an empty text in the alert's place (exceptions, check, close-out, stop, work order, customer, driver, vehicle).

### The shared core of the server and the client (27 Dec 2026)

The preferences, the saved views, the inbox, the `Idempotency-Key`s and the reading of answers moved to klar-go and `Klar.Api`.
This answers finding 9 above. What the app did wrong before, and does right now:

- **Some retries had a key of their own.** Moving stops, a move in the schedule and deleting a shift took a new key
  at every press (or always the same one), so a lost answer could be done twice or refused. A key belongs to a body and an address
  now, and stays until the server has answered.
- **Some presses need a new key, and the first port took it from them.** "Confirm shifts" sends the depot and the days. When its answer
  was lost and a shift was planned after it, the next press got the old answer: a green message, and the new shift still planned.
  The same went for a shift that was made (answer lost), deleted and made again, and, already before the port, for "Copy last
  week", "Make the orders", "Build draft routes", "Publish all feasible", a new route and the bulk changes of orders. `Api.writeAnew`
  takes a key per press, `Klar.Api.newKeys` keys per opening of a dialog; `browser-schedule` loses the answer and presses again.
- **A late 401 of an earlier session** ended the new one when the same person had signed in again. The mark of a command counts the
  sign-ins too, and the page asks again. **"Try again" in "Move stops"** asked for nothing; it reads the routes of the day again.
- **Somebody else in the same tab could get the saved views of the one before**, and a save would write them over their own: an answer
  that was on its way at a sign-out or a demo switch reached the next person's page. Every command is marked with the person it was
  sent for, and what belongs to another is dropped. `scripts/browser-persons.test.mjs` holds the answer back and lets it go too late.
- **The saved views could be saved before they were read.** A save writes the whole list, so an early one replaced the stored views
  with the new one alone. Nothing is saved before the views have come, a failed read has a "Try again", and a failed save is told.
- **"Mark all as read" also marked what nobody had seen.** `{all: true}` took notices that came after the list was read. The ids on the
  screen are sent now.
- **The bell could stay wrong** when the inbox could not be read: the feed named `notification` once. The numbers of every answer are
  compared with what the inbox shows.
- A second 401 changes nothing, so it can no longer take away what the person is typing in the sign-in form.
- The stored English sentences of the notifications are gone; the server sends the parts. A yearly rule without a day (`FREQ=YEARLY`) is
  shown as it is, since the words would name a day the notification does not know.
- An answer of 200 that cannot be read counts as a refusal of a waiting recording. Before, it waited and was sent for ever.
- `Klar.Api.Reply` can only be opened by `settle`. A page that hands its message on to a parent (which ends the session on a 401, or
  goes to the saved record) has to look at the result a second time; `Klar.Api.result` does so
  (it was `Api.outcome` here, with keys that were thrown away, and `writeAnew` was this application's too before the library had it).
- **The late answer to a sign-out threw out the one who had signed in since.** It only settles its key now; `browser-persons` holds it back.

## Every write gone through (27 Dec 2026)

- **A press repeated after a lost answer wrote a second row in the log, and some raised the version**: deactivating a customer or a driver, stopping
  a standing order, giving an exception to the one who has it, acknowledging many, confirming or copying shifts when none were left, the driver's "seen",
  the saved layout, and a bulk change to the value the orders have. Each answers as the first time (`Ctx.asItIs`, `server/pressed_twice_test.go`).
  A bulk change still counts such an order as changed, since it is as it was asked to be.
- **"Acknowledge all shown" after a lost answer** gave the old answer, also when other exceptions were open. It is asked anew at each press, and says
  when none were left. So do "Confirm shifts" and "Copy last week". Browser case in `browser-notices`.
- **The form of a user** shared its keys with the list behind it. It has its own, new at each opening.
- What carries a version that the change raises, or adds something, stays on `Api.write`: orders, routes, stops, shifts, vehicles, work orders, imports.
- **A mark of the bell that failed looked like a failed read of the inbox.** The inbox stays as it was now, and an alert above it says that the
  notifications were not changed. Browser case in `browser-notices`.
- **Somebody who never chose a language got that of the person before them on the page**, while the server answered in the browser's. The page
  takes the browser's too, for the language, the mode and the density. Browser case in `browser-persons`. The browser's language is not saved as a choice any more.
- No answer of Fleet holds a secret, so no handler calls `Ctx.NoReplay`.

## What did not reach the server (27 Dec 2026)

- **A sign-out that did not reach the server showed the sign-in page**, while the session lived on for whoever reloaded the page. The person stays
  signed in now and is told so; only an answer of the server, or a 401, signs out. Browser case in `browser-persons`.
- A demo switch that fails says so.
- **The answer about one record could reach the page of the next one**, when the person went on before it came. The mark of a command holds the
  route too, and what a page asked for is dropped when another page is open. Browser case in `browser-persons`.
- A mark of the bell without an answer may have been carried out, so its text says that it is not certain. Only a refusal says that nothing was changed.
- A stored list of saved views could hold an element that the old client skipped. The new one refuses the whole list, so the migration leaves such
  elements out.
