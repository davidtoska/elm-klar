# Harbor consumer findings

The app consumes public generated Klar documentation and exposed modules. It does
not modify Klar, import internals, add application CSS or implement custom popup,
focus-trap, keyboard or layout behavior. The existing repository browser driver
and Go toolchain helper are reused as tooling. Existing application source was
not copied into Harbor. This is an implementation exercise, not a preregistered
independent first-time builder trial.

## The shared core of the client (27 Dec 2026)

The sending of requests and the reading of answers moved to `Klar.Api` (`src/Transport.elm` is the only module that knows
`elm/http`). What the app did wrong before, and does right now:

- **A comment, a receipt or a set of draft purchases could be made twice.** The answer was lost, the live poll drew the record again, and the
  next press had another id: the number of comments, or the revision just read, was part of it. The id belongs to the wish now, and the
  revision the person saw is kept until there is an answer (`src/Wish.elm`). A 409 lets go of the revision, a new opening of the form is a new wish.
  So are the rows of a delivery that begin anew at the receiving desk, the next step of a shipment, the comment after a visit to another record, and
  the decisions on another line or order. A delivery that is taken up again with its typed rows keeps its unanswered posting (`tests/AnotherWishTest.elm`).
- **A corrected command was refused as another command with a known id.** What is sent is part of the id now (`Api.commandId`).
- **The saved views could be emptied.** A view saved before the stored ones had come replaced the whole list with one. Nothing is sent before they have
  come, a read that is answered late is dropped, and the shared views, which the server owns, are not sent back to it (`Views.sync`).
- **An answer that was asked for by one person reached the next one in the same tab**, and a late 401 ended the session after it. Every command
  carries a mark of the person and the sign-in (`Main.late`).
- **A page could wait for ever after the same person had signed in again**: the views, and a button that was busy when the session ended.
- A command without an answer says in every form that it may have been saved, in Harbor's own words, and a refusal that names no field leaves the focus
  on the button (`Api.toSubmission`): `KlarApi.submissionError` alone does neither.
- The error code of a fault of the server is drawn below the message, as `Klar.RemoteView` does for every other problem.
- The same choice, views, draft or read notification sent twice is one row in the log (`server/pressed_twice_test.go`).

## Two testers with every role (25 Dec 2026)

- A role's own list, form and page were each right, and the hand-over between two roles was not: nobody was told that a quotation came back, a customer could not see the delivery change that waited for them. The tests followed one record through the API; they now also ask what the next person sees in the queue, the bell and the portal.
- The client read every 403 as the end of the session. A refusal of one command and a session whose access was taken away are two answers, and the server's code tells them apart.
- One derived word in two places drifts: "not invoiced" in the list and "settled" on the page. The list asks the server for the same function as the page.
- An offer of an action is a promise. The catalogue filtered on role and state only; what depends on the person or the record (own credit, no booking, other warehouses) was found out by pressing.
- A 201 for half a form is worse than a refusal: a new customer was saved, and then the sites. It is one command now.
- A new site in the customer form left the focus on nothing. `Form.addRow` moves it to the first field the row declares, and that was the id, which is not drawn. The id is declared last now. Library: the docs of `Form.addRow` do not say that the first declared field must be on the page.
- Library: `ApprovalFlow` has no state for a flow nobody has sent for approval. A draft that shows the steps to come always reads "In progress: step 1 of n" and "Pending". The page writes the steps as a plain list (`Page/Approval.elm`) until there is one.
- Library (klar-go): `Ctx.Require` writes the permission's name in the message a person reads ("It needs customers.create."). Harbor asks `Require` and answers in its own words (`forbidden` in `server/permissions.go`).

## The last round of the testers (25 Dec 2026)

- A drawer that is in the `overlays` list only after it was first opened cannot give the focus back that first time: `Klar.Overlay` says to keep every overlay in the list, also a closed one. The audit log and the outbox did not. It looked like a fault of the library, because the second opening was right.
- A row of a `Compare` table that is `notCompared` for one record is not compared for any. A receipt has no freight, and so the invoice's freight went unmarked under an alert about it. Library request: one cell that does not apply, in a row that is compared. Until then the receipt's cell counts as equal, and a screen reader hears "Same as baseline: Not on a receipt".
- `WorkflowBuilder` showed eight errors for a draft nobody had touched. They were true of the data: the app kept an action's name where the library expects a JSON object, and dropped the bindings when it saved. The errors were the only sign of it.
- A queue built from exceptions misses the ordinary hand-over. My work asked "what is wrong for this role" and not "whose step is next".
- A message at the top of a pane that scrolls by itself is out of sight when the button is at the bottom. It takes the focus now, which also scrolls it into view.
- The words of the catalogue are the staff's. Each action a customer may take has its own, and a test compares the two lists.
- The summary of an error has an id of its own (`<id>--summary`), and `Klar.focus` on the id that was given to it does nothing and says nothing. `FormLayout.focusSummary` is the way. Two editors asked for the wrong id while the first repair was believed.
- A native `disabled` button drops the focus to the page the moment a save has succeeded. `Button.ariaDisabled` does not.
- The server answered with the language of the request as if it were the person's own, and the sign-in request carried the language of the person before. A default must say that it is one.
- A form that is filled in from the record can be filled in with a value the server always refuses: the day a price list started, the day an order already has.
- Library: a `Toast` that is hovered when its page is left stays for ever. `hovered` is cleared by the mouse leaving the toast, and that event does not come when the toast is taken out of the page. Harbor dismisses the toasts of a page when another is entered.
- The repair of a focus fault in one form does not repair the shared one. The action form, which draws most of the actions, still used a native `disabled` while it sent, and only a refusal without a field showed it: with a field the error summary takes the focus.
- The same act by two roles had two rules. The supplier's own report of a delay was checked, the buyer's was not, and the simulation used the unchecked one.
- A hint is a promise too: "a batch, a SKU or an EAN" was tested with an EAN only.

## The closing check (26 Dec 2026)

- A guard against lost work covers the pages somebody remembered. The editor, the count and the price change told it, the three line editors and the pick did not, and nothing in the types says so. The ways out are one place now (`Unsaved.giveUp`); that a page tells the guard is still only checked by `browser-unsaved`.
- The order of `AppShell.overlays` is the order on the screen. The question "Leave without saving?" stood first, so every dialog lay over it. It was in the page, and a test that only looked for it in the page passed. The test asks what a press on the button hits.
- An action that works on the saved record and an editor of the same record cannot both be ready. Confirm sent the old quantity while the page showed the new one, and the review of a quotation blamed "somebody else" for the person's own action.
- A new revision is not a conflict by itself. What was typed is compared with the lines, not with the number of the revision.
- "Not offered" had been done for the receipt of a transfer only. The rule for goods in another warehouse is one rule for every kind now, except where the page itself says why an action is off (a batch).
- A quantity that is filled in is read as advice. The form started with what the order was short of, which is the right number for a purchase and the wrong one for a delivery.
- "Open" is not "changed". The booking dialog counted as unsaved from the moment it was open. That was wrong from the start, and it was seen only when the question came in front of the dialog. The tests asked with something typed and never without.
- One action per task. A purchase with several lines had a form that could not name the line and a second one that asked a person for JSON. The page that does it well was not mentioned in either. An action whose fields are JSON is made for a page of its own, and the page of the record links there.
- The seed's purchases keep the quantity on the lines, and the older commands read it on the purchase itself. The form refused every receipt of a seeded purchase, also with one line, and the message to the supplier about a cancelled rest said 0. The tests had made their own purchase, which has both. The new test goes through every open purchase of the seed.
- A code that happens to be an English word ("hold") looks translated in English and is not in either language.

## Confirmed application findings

| Requirement | Observation and classification | Resolution and verification |
| --- | --- | --- |
| I15 / forms | `Submission.view` displays submission status; field problems need a separate `FormLayout.errorSummary`. Omitting it hid unknown repeating-line problems. Application mistake, not a library defect. | Added the public error summary, labels and focus callback. Browser test now sees the missing site contact and retains raw invalid input. |
| I01 / sessions | A shared session cookie can change in a second tab without changing the first tab's model. Organization correlation only at reply time is insufficient. Application/server concern. | Every browser API request carries an expected organization and actor in its scoped route. A mismatch clears inaccessible cached content and requires sign-in. API test verifies no disclosure. |
| I01 / changed authority | Previously loaded content must not remain as old data when a record becomes inaccessible. A role change also invalidates the old editor's authority. Application lifecycle concern. | A missing detail removes its retained content and hides its editor. Workspace polling detects role/scope changes and requires sign-in; draft restoration requires the same complete identity and authority. A real-browser test narrows an open staff membership to a supplier role. |
| I03 / submissions | A disconnected mutation reply cannot establish failure. Repeating with a newly generated ID can duplicate business work. Service boundary. | Persist the logical command and its payload. Offer outcome lookup or exact replay; reject ID reuse with different payload. HTTP and browser tests drop the acknowledgement after commit. |
| I15 / late acknowledgement | A matching save may acknowledge older submitted fields while newer input exists. Application lifecycle concern. | Store the editor session and edit generation with the submission. Keep newer fields and do not navigate a departed editor back to an old record. |
| M16 / imports | Klar provides file/input/table and review primitives, but the application still owns CSV parsing, plan capture, row provenance and transactional publication. Composition/application boundary. | Go prepares a price plan and the client displays captured rows. General mapping and large-job UI remain open. |
| M14–M15 / processes | The public Elm workflow builder is reusable; durable Go execution cannot run the Elm engine without a prohibited hidden runtime. Expected application duplication. | A small adapter maps the visual definition to Go's bounded ordered runner. No JavaScript runtime. Shared transition fixtures and the complete template bindings remain open. |
| M04 / large choices | The current action-schema option lookup caps results at 100. Exact-ID entry is available, but this is not a satisfactory large-catalogue selector. Application limitation, not a measured Klar defect. | Kept the limitation explicit in hints and coverage. A remote `Select.serverSearch` composition is required before the 100,000-option gate. |
| M17 / reports | Current report tiles count authorized records, not operational risk or financial variance. Product scope gap. | Labels state their definition and snapshot; no claim that these are the required operational intelligence reports. |
| Locale | Navigation, common actions and Klar built-in text switch language without replacing inputs. Until H33 most business action descriptions and server validation text were English only. Application localization gap, closed. | Every client text is in `Copy`, every server message carries both languages (`server/language.go`); two source-reading tests and `scripts/browser-norwegian.test.mjs` keep it so. |
| Schema-generated actions | Typed server action descriptors avoid duplicating field labels, allowed transitions and role filtering in Elm. The generic editor still needs stronger domain-specific compositions for large orders and comparisons. Application tradeoff. | Business operations stay in named Go functions. This is not presented as a new Klar API or free library complexity. |
| H4 / projections | A projection column is only as good as its single writer: a second place that writes `records` without `project` leaves columns stale. Application concern. | `project(r)` is the only writer; `TestProjectionMatchesData` compares columns with `data` for every record. Per-order sums over child records (planned shipments) run in Go over the `parent` column rather than reading `data` in SQL. No library request. |
| H7 / permission map | The client needs the area read permission of a kind to hide navigation and show No access, but the session answer lists only permission names, not which kind needs which. Application duplication. | `Route.permission` copies `areaOf` of `server/permissions.go`; a drift shows as a page that loads for a person the server refuses (a 403 inside the page). A server `GET` listing the map would remove the copy. No library request. |
| H10 / list address | `ServerList.toQueryString` always writes `size`, so the customer list's address is `#/harbor/customers?size=25` even with nothing chosen; tests that compared the plain hash had to compare the part before `?`. With a search, the table draws its own no-hits state ("Clear search and filters"), not the page's `Table.emptyState`, so the empty state's "New customer" shows only for an empty list. Library behaviour as documented; noted for the next lists. | `Route.parse` ignores the fragment's query, `Route.query` reads it; C2, C10, J13 compare `location.hash.split("?")[0]`. |
| H10 / fragment routes and lists | A list query inside a fragment route (`#/org/kind?query`) is the app's own plumbing: Main keeps the query beside the route, re-enters the list when only the query changed, and writes it back with `Nav.replaceUrl`. Application concern (fragment routes kept, SPEC 9.3). | `customersDid` in `Main.elm`; RouteTest case. |
| H10 / masked field and Save | After a failed Save, a person types the organisation number (a `Spec.masked` field) and clicks Save at once: the field checks itself on blur, its "Required" message goes away, Save moves up under the pointer and the click is lost; the second click saves. Library behaviour worth a look (a message that only disappears should not move the next control, or the masked field could clear it on input). | C5 blurs the field, waits until it is no longer marked, and presses Save through the DOM (`scripts/browser.test.mjs`). Reported to the orchestrator. **Fixed in run 39** (`browser.mjs` click measures after the next render): C5 presses Save with `page.click` (H13). |
| H10 / 409 with rows | The 409 body carries no `current`, so the form asks `GET P/customers/{id}` for the server's version, as recipe 14 does. The resolver merges the account fields; the sites are not offered field by field (the run-38 recipe `fieldWith` per stored row + `Form.fillRows` would do it). Application scope cut. | C6 merges a name changed by Noor with an email changed by Morgan. |
| H10 / Main size | Main grew to 792 lines with the list. Split: `App.elm` (model, messages, session helpers), `View.elm` (shell and screen switch); Main 580. Application concern. | Build and the browser file pass. |
| H7 / zone | `Time.customZone` applies an era from the minute after its start. Library-adjacent (elm/time), not Klar. | `Zone.toZone` passes the server's start minus one minute; `ZoneTest` checks both clock changes of 2027. |
| K1 / klar-go | The server moved onto klar-go (16 Dec 2026). Library shortfalls met on the way, each reported. (1) An application route could not end only its own session; fixed in klar-go bb127558 (`Ctx.SignOut`), used by `DELETE /api/v1/session`. (2) A list's page size was fixed at 25/200; fixed in bb127558 (`List.PageSize`, `MaxPageSize`), Harbor uses 50/100. (3) A list's conditions were not readable for a summary query; fixed in bb127558 (`Ctx.Filter`), used by the stock ledger. (4) Still open (`// KLAR-GO GAP` in `server/list.go`): `Ctx.Page` answers `page` and `pageSize` only; the ledger's block (offset, limit) is Harbor's own query over `Ctx.Filter`'s conditions. klar-go now documents a scrolling list as pages with a sum over `Ctx.Filter`; Harbor keeps the wire contract its clients and tests use. (5) Text ids: the tenant wildcard must be a positive number, so Harbor checks its own `{org}/{actor}` in `Config.Tenant` and answers the organisation's rowid; doc note, no request. (6) Sign-in by email alone does not fit an address that belongs to two organisations; Harbor keeps its own sign-in route calling `Ctx.SignIn` (`Credentials` finds nobody). (7) A request sorted without `dir` keeps the list's default direction in klar-go (Harbor used ascending); the client always sends both. | Go tests and the browser file pass on klar-go; the plan's K1 report lists the steps. |
| H11 / quantity control | `QuantityInput` needs an `Ids` table and a unit list even for one fixed unit ("units"); the catalogue's quantities are whole units of the record's product. Library request: a unitless whole-number mode, or document NumberInput as the quantity control. | `Ui/TypedField.elm` draws quantities as `NumberInput` with no decimals and min 0. **Answered in run 39** (one fixed unit = `NumberInput` with `suffixText`): the marker is gone and the control says "units"/"stk" (H13). |
| H11 / raw number text | `NumberInput` has no accessor for the text the person typed (MoneyInput has `text`, DatePicker has `text`). An invalid number goes out as an empty value, so the server says "required" while the control says "Must be a number". Library request: `NumberInput.text`. | The control's own message stays under it; the server message is the second line. **Answered in run 39** (`NumberInput.text`): typed text that is not a number is sent as typed and the server says "Enter a whole number" (H13; J13 waits for that). |
| H11 / server messages rewritten | A 422 field message "This field is required." shows as "<Label> is required." in the summary and under the control (the form layer words it). Good for the person; tests must look for the label form. Library: document it on `FormLayout.errorSummary`. | Browser J13/J13b wait for "Quantity is required.". |
| H12 / Alert body | `Alert.view` takes its body as a `String`, not `List (Html msg)`; the first try passed HTML and cost a compile. Docs are right; noted as a trap. | The availability summary is the alert text. |
| H12 / SegmentedControl in tests | `SegmentedControl.id` goes on the chosen segment (and is the shared `name`), not on the group, so `#orders-quick button` finds nothing; tests choose a segment by `[name=orders-quick]` and its label. Library: as documented. | `chooseSegment` in `scripts/browser.test.mjs`. |
| H12 / list address and navigate | A list that writes its query (`?size=25`) into a fragment route makes `page.navigate(url)` wait forever: the href never equals the target. Tests set `location.hash` instead. Test-library behaviour. | J13 sets the hash for `#/harbor/orders`. **Fixed in run 39** (`navigate` settles on fragment rewrites): J13 navigates (H13). |
| H12 / saved view and page parameter | A `SavedView` holds a rule and a table query, not the page's own parameters (`setParams`), so the quick filter cannot be saved as such. Workaround: the view's rule is `quick is <name>`, and when a view is applied `Page.Orders` copies that value into the `quick` parameter. Library: let a saved view carry the list's parameters. | `-- KLAR GAP` not marked in code; see `Page.Orders.viewQuick` and the copy in `Page.Quotations`. **Answered in run 39** (`ServerList.setViewParamNames`, `SavedViews.withParams`): Orders and Quotations views carry `quick` as a parameter; the rule copy is gone (H13). |
| H13 / paste into DataGrid | `page.paste()` of `scripts/lib/browser.mjs` dispatches a `paste` ClipboardEvent and then inserts the text with `Input.insertText`; DataGrid does not take the event, and the inserted text arrives as typing, so a three-row TSV block lands in ONE cell as text ("Must be between 1 and 100,000"). What DataGrid does take is an `input` of type `insertFromPaste` on its clipboard box. Test-library request: let `paste()` deliver an `insertFromPaste` input (or document what DataGrid needs). | `gridPaste` in `scripts/browser-sales.test.mjs` writes the text into the focused clipboard box and dispatches `InputEvent('input', { inputType: 'insertFromPaste' })`; J2 pastes three rows that way. |
| H13 / grid refresh | The workspace timer asks for the quotation again; giving the fresh rows to the grid (`Grid.revertAll`) would drop what is typed. Application concern. | `Page.Quotation` keeps the grid when the revision is unchanged and resets it only on a new revision. |
| H13 / Save with nothing to save | `Grid.canSave` is `True` with no change at all (no problem), so a Save button disabled by `not canSave` is always enabled. Docs are right ("there is no problem"); noted as a trap. | `Page.Lines` disables Save also when `Grid.changes` is empty and no row was added. |
| H13 / focus a problem cell | `Klar.focus (Grid.cellId ...)` focuses the cell element, but the grid keeps its keyboard focus in a hidden text box inside the cell; a paste after `Klar.focus` goes nowhere. `Grid.focusCell` puts the focus where the grid expects it. Docs show `Klar.focus` with `cellId`; worth a line that `focusCell` is the one to use before typing or paste. | The error summary entry sends `FocusCell`, which calls `Grid.focusCell`. |
| H13 / command revision on typed workspaces | The command editor took the revision from the generic record detail (`model.detail`), which the order and quotation workspaces do not load, so their header actions were sent with revision 0. Application bug from H12. | `App.commandEnv` takes the revision from whichever of detail, order or quotation holds the record of the address. |
| H13 / shortcut hint on a SplitButton | `SplitButton` has no `htmlAttrs` (Button has), so its main part cannot carry `Tooltip.attrs [ Tooltip.shortcut (mod (char 's')) ]` to show Mod+S. Library request: `SplitButton.htmlAttrs` or `SplitButton.shortcut`. | Mod+S works (root `Shortcut` list) but the Save button does not show it. |
| H15 / route conflict under the scoped prefix | `GET P/portal/offers/{id}` would collide with `P/{kind}/{id}/revisions` in `ServeMux` (both match `portal/offers/revisions`, neither is more specific), so the portal routes are `P/portal-offer/{id}` and `P/portal-order/{id}`. Not a library gap; a note for H40. | `server/routes.go`. |
| H13 / Select.serverSearch and the chosen value | To use the select as an "add" box, the page reads `chosenOption` after each update and calls `Select.clear`. Works; a recipe line ("a search that adds rows") would save the reading. | `Page.Lines` ProductMsg. |

## Verified boundaries

`npm run verify` is the application check: optimized Elm, Go transaction/API tests
and Chromium workflows. The coverage file records the assertions and explicit
limits. Passing this check does not imply all forty journeys, eighteen invariants,
eight templates and twenty-four faults have full independent evidence.

No new library API has been proposed from this single consumer. Broader claims
need a domain-distinct second composition and matched evaluation as specified.
| H16 / seeded batches carry no `warehouse` in `data` | The warehouse of a seeded stock record is a projection column only, so the scope check reads `records.warehouse`, not `data`. Not a library gap. | `server/warehousescope.go`. |

## H18 notes (receiving desk)

- `DataGrid.onRemove` (run 41) replaced the own Remove buttons under the purchase line editor (`Page/PurchaseLines.elm`); the desk uses it for "not received now".
- `UploadQueue` with `addImmediately`: inside `onAdd` the staging is already empty (`UploadQueue.files` gives `[]`), so the file info comes from `File.name`, `File.size`, `File.mime`. Worth a sentence in the module docs.
- `P/scan` is not used by the client (it matches the codes of the lines it already holds, so a scan needs no round trip); the route exists for other callers. Harbor products carry no EAN, so `eanOf(sku)` derives one.
- No library gap blocked the slice.

## H19 notes (picking, board, print)

- Library request: no way to call `window.print` without a port (COMMON 3.8 forbids new ports), so the delivery note has no Print button; the person uses the browser's print command. A `Klar.Print` helper (or a documented print trigger) would close it.
- Seeded open shipments have no `delivery` number; the board treats a shipment without one as its own group named by its id.
- `Kanban.validateMove` refuses non-adjacent moves with a reason. The card content is a `ContextMenu.area`; a synthetic `contextmenu` event does not open it for good in a test, a real right press through the browser does.

## H19 rest (B30)

- Library request: `ServerList` has no `clearSelection`; after a bulk action the page does `ServerList.mapTable Table.clearSelection` and refreshes (works, but one call would do).
- Library request: `Checkbox` has no `settings` attribute (every other field has one), so a checkbox cannot take the app's density or locale setting.
- Library request: the confirm button of a `ConfirmDialog` gets the id `<dialog id>-confirm` by convention only; the docs do not say so, a browser test has to read it from the page.
- The bulk plan of the plan text (`bulk-jobs` plan `release-to-warehouse`) is a plain route, `POST P/orders/bulk/release`: one request, a savepoint per order, one line per order in the answer. The old `bulk-jobs` kind stays the task reassignment of the admin area.
- `harborSignIn` waits for the person's name, which the print screen (no shell) does not show: a print case signs in on another screen and then navigates.

## H20 notes (invoices, matching)

- The action labels followed the browser's `Accept-Language` and not the language chosen in the app, so a person who pressed "Norsk" in an English browser read "Match" and "Record settlement". The server now reads the stored preference, and the client asks for the page again after the language is saved. Not a library gap.
- Library request: `Compare` marks a cell that is empty for a good reason ("no freight on a receipt") as different from the baseline. A field without a comparison (`Compare.plain`) would let such a row stay; the page leaves the row out and writes the freight as a sentence.
- Library request: in a `Stat.row` a short value ("0,00 kr") is drawn larger than its longer neighbours, because the size follows the length of each value. One size for the whole row would be calmer.
- `WorkQueue` has no way to put the focus in its detail pane; the page focuses the first decision by id (`Klar.focus`).

## Notes of 25 Dec (after three rounds of library work)

Found on the way and corrected in Harbor:

- The demo server did not start with an empty database on the 29th, 30th or 31st of a month: the seed counted months back from today, and "the 30th of February" is a day in March, a month it had already written (`UNIQUE constraint failed: rates`). It counts from the first of the month now.
- The seed of some days had no partly settled customer invoice, and over the holidays only one purchase to receive in Oslo within the two weeks the desk shows. Both are there on every day now (`TestSeedOnAnyDay`).
- The seed dated every record 08:00 UTC of today. Before that hour a record a person had just changed sorted under the whole seed. The records are dated the afternoon before now.
- Prices and counts: the page started its command counter again when it was left, so the first save after coming back carried the id of an earlier one and was refused. `leave` keeps the counter (`Page.PriceChange`, `Page.Count`).
- "Cancel editing" in My work left the focus on the page: the button that opens the form has another id there. The same in the portal.

Library, still open:

- `DatePicker`: a whole ISO date is taken as it is typed, and the Enter that people press after it then opens the calendar over the page. Documented, but it covers what the date was typed to see (the delivery board). Library request: an Enter right after a typed date should do nothing.
- `Tabs`: see H37, a menu of the tabs that do not fit.
- `WorkQueue.focusDetail` and a form that opens in the detail in the same step both want the focus; the page waits 100 ms before it opens the form (`Desk.Act` in `PagesUpdate.elm`).

## H27 notes (order entry, amendment, credit hold)

- `DataGrid` has everything a merge after a conflict needs (`changes`, `accept`, `cellId`, `focusCell`), but the merge itself is the application's: `Lines.replay` is forty lines that know nothing of Harbor. Library request: a function on the grid's own columns that puts `changes` onto fresh rows and names the cells both sides changed; Klar has `ConflictResolver` for one record only.
- An Idempotency-Key made of a page counter repeats when the page's state starts again. The line grids had that error since H13; the key now carries the document and its revision. The klar-go recipe could say that a key must name what is written, not only count.
- `Grid.onRemove` with `focusAfterRemoval` gave removal of a line in three lines of code.

## H26 notes (My work, discussions)

- FIXED (25 Dec, library: `WorkQueue.focusSelected`, `focusDetail`): the page focused `<queue id>-item-<record id>` itself after "approve".
- FIXED (25 Dec, library: `WorkQueue.selectable`, `checkedIds`): several items were picked in the detail pane. The rows have checkboxes now, `x` ticks one, and a `BulkBar` stands above the queue. On a phone the queue shows the list or the detail, so `r` opens the detail first and then its form.
- `CommentThread` with `acknowledge` kept text written while a comment was on its way, with no code in the app.
- A `Tabs.withCount` tab reads "Discussion 3", so a test that looks for the exact text of a tab must not include the count.
- Found with My work and corrected: the seed left offers in review that nobody could approve (the only commercial seat had prepared them, or the total was over the limit), and a purchase awaiting approval could be approved but not returned.

## H42 notes (price import)

- No approval policy asked about an import, so it could have gone round the approval of a price change. `commit` asks the same policies and is refused when they name other people; the plan stays prepared and another person commits it from its page.
- The import changed only the product price; the standard price list kept the old one. Both follow now.
- `imports` was readable by the administrator only, who may not create one. It is read with `margin.read` now and stands beside the price lists in the menu.
- A first command id per step was reused after an answer, and klar-go refused it as "used for a different request". The page takes a new id after every answer and keeps it only when the answer is lost.
- 20 000 rows: read and checked in 2 s, committed in 8 s on a loaded machine (`TestImportTwentyThousandRows`, not run with `-short`). The page itself was not tried with a file that long.
- The approver's page shows the first 500 rows of a plan and says how many there are.
- FIXED (24 Dec, library: `Spec.step` and the `item` of `Spec.rows` take a `Locale -> String`): the import, return and inspection forms were functions of the language and are plain values now.
- A `Table.virtual` row is one line high, so a long refusal is cut on a phone; the table of wrong rows uses pages and `wrap` instead.

## H36 notes (the tour)

Walking the whole chain in one browser found what each slice's own test had stepped around:

- A purchase made from an order's shortage had no warehouse, so no receiving desk ever listed it. It now goes to the order's warehouse, else the one that holds most of the order.
- Staff who opened a portal address, or switched from a customer on such a page, were signed out: the server's 403 ended the session. The client answers No access.
- A `DateRangePicker` that also follows the address lost half a typed period when any answer came in between (audit log, reports). `src/Period.elm` leaves an unfinished period alone; `DateRangePicker.text` is empty for a date that was read, so `from` and `to` are needed too.
- `ServerList.setParams` replaces all parameters: the ledger's type filter dropped the batch and product of a link. It now keeps the others.
- Eight choices in a `SegmentedControl` are single letters on a phone; the ledger's type is a `Select`.
- A shipment dispatched by a person kept no time; `dispatchedAt` is written now, as the seed did.

`KLAR GAP` marks left in the source: `src/Dialog.elm` (a form in a dialog has no state machine). `KLAR-GO GAP`: `server/list.go` (no scrolling block with offset and limit) and `server/levels.go` (no prepared reads in a change).

## H41 notes (recovery plan)

- `Compare` marks every cell of an option that is not possible as different from the baseline, so options that cannot be done are written under the table with their reason instead. `Compare.html` with an empty text draws a dash and not the html (its text says whether there is a value); a row of buttons gives a fixed text.
- `AiReview` has no way to say that a suggestion breaks a rule before the person approves it; the reason stands in the rationale and the server refuses. Its line "AI proposal" is fixed, also for suggestions made by rules. Library request (minor).
- The Beacon order of the first seed has no warehouse of its own; the plan uses the one that holds most of its reservations (`shipsFrom`).

## H40 notes (supplier portal)

- KLAR GAP: `src/Dialog.elm` (170 lines) is a state machine for one form in one `Modal`: open with a start state, submit, keep the command id when the answer is lost, close and give the focus back. The three forms of this slice are 60 lines each on top of it. A `Klar.Form.Dialog` with a ticket and a key would remove it from every app. Library request (gap).
- `CardList` shows "1 loaded" above every short list, also one that has no selection, search or paging. Library request (minor).
- A home of cards moves when a card changes section after a refresh; a test that presses a card must wait for the new sections first.

## H39 notes (transfers and allocation)

- A form that is a `Modal` with its own loading (`Modal`, `RemoteView`, `Form.Spec`) is the same 60 lines in each of Harbor's dialogs: open, submit, keep the command id when the answer is lost, finish, close. The state machine belongs in the library (`Form` in a `Modal` with a ticket and a key). Library request (gap).
- The error summary of a form on a phone: when a problem wraps to two lines, its bullet stands beside the last line. Library request (minor).
- `Table.actions` with `pinnedEnd` keeps the button of a wide table on the screen; a phone releases it again.

## H38 notes (cycle counts)

- FIXED (25 Dec, library): `DataGrid` lost an Enter that came in the same frame as the last digit. The browser test no longer waits a frame.
- FIXED (25 Dec, library: `Table.maybeInt`): the counted number was a text column with `alignRight` and `sortMaybeNumber`.
- Order of columns in a `DataGrid` decides what a phone shows; the pinned bin and the number to type come first.
- The action form offered "Create ..." in a search for a record (warehouse, customer); only free text with suggestions has it now.

## H37 notes (price lists)

- `Grid.changes`, `Grid.rejected` and `Grid.accept` carried the whole save: one command with all typed prices, a refusal on its cell, and the good cells still typed. `computed` shows change and margin while the person types.
- FIXED (25 Dec, library: `DataGrid.width`): a product name was cut at 190 px. The column is 290 px, which leaves room for the other columns beside it at 1280 px.
- KLAR GAP: `Tabs` with nine categories scrolls sideways; the last ones are found only by scrolling. A menu of the tabs that do not fit would help. Library request (minor).
- `Form.segmented` with four options cuts its texts to "Whole ..." at 390 px; use `Form.select` for more than three. Worth a line in the module's docs.

## H31 notes (returns, credit notes, incidents)

- `Spec.step` with `Spec.rows` carried the three-step return. The title of a step and the `item` of rows are plain text, where a field has `label` that follows the language, so the spec is built again when the language changes. Library request (also from H28).
- A field inside `Spec.rows` has the label "Line 1, Restock" on screen. Good for a screen reader, heavy when the row already has a heading; a visual short label would help. Library request.
- Old behaviour corrected: a credit note was subtracted from the open amount net, while the open amount has VAT; two returns of the same line (one on the delivery, one on the order) could together pass what was delivered.

## H30 notes (suppliers, requests for offers)

- `Tooltip.wrap` around a `Button.ariaDisabled` is what "cannot be awarded, and why" needed: focusable, and the reason is in the page's text.
- `Compare` marks every other offer against the first; for offers the interesting mark is the best value of a row (lowest cost, earliest day), which it cannot show. Library request.
- `Form.setOptions` with ids and labels let "Invite these suppliers" fill a searching multi-select without a round trip.
- `Table.selectable` has no form with a `Bool`, so a list whose rows only some people may pick writes a second attribute in its place.
- A list page over `ServerList` was 150 equal lines per page. `Listing.elm` has them once; the older lists keep their copy.

## H32 notes (approval policies, outbox)

- `RuleBuilder` with `Rule.bareField` and `withOperators` was enough for a rule that runs in Go: the stored JSON, the sentence in both languages, the count and the errors came without code of our own but the debounce of the count.
- FIXED (25 Dec, library: toasts stay clear of an open modal's footer): a notice covered "Save policy" and took its clicks, so the page dismissed its notices when a dialog opened.
- `Sortable.reorder` gives the new list, not which item moved to which place. A server command of the form "move this one to place 3" has to work it out (`movedOne`, twelve lines).
- A field with `min` and `max` shows its own range error in place of `errorMaybe`, so the page's text for the same mistake is never seen. The page keeps it for an empty field.

## H29 notes (schedule)

- `TimeGrid` carried the whole signature: `change` on the state before and after gives the move, `pending` draws it, and dropping the draft puts the event back with its focus. The keyboard path could be driven in the browser test as documented, Space included.
- `TimeGrid.hours` takes whole hours and `resourceWorkingHours` minutes of the day. Both have the type `{ from : Int, to : Int }`, so hours given for minutes compile and shade the whole grid. Library request: name the fields apart, or warn when a window is shorter than an hour.
- `DateTimePicker.toPosix` moves a time the spring change skips and takes the first of a repeated one. A form that must refuse or ask needs its own check (`LocalMoment.read`, twelve lines). Library request: a reading with the three cases.
- `ListItem.secondary` is one line with an ellipsis. In a pane of 270 px the facts of a job do not fit, so the chosen job says them in full below the list.
- The generic form for "book" could never succeed: it sent the start in UTC, and the server refused any offset but the zone's own. A time in UTC is now accepted.

## H28 notes (catalogue)

- `Splitter` with a `Tree` and a `ServerList` needed no code between them but the parameter `branch`. The tree keeps its own selection, so the page sets it from the address after every step.
- FIXED (25 Dec, library: `Splitter.stackedAsContent`): stacked on a phone, a short navigator filled the first screen. Used by the catalogue, the receiving desk and the schedule.
- FIXED (24 Dec, library: `Spec.step` and the `item` of `Spec.rows` take a `Locale -> String`): "Warehouse 1, Reorder point" stayed English in a Norwegian form.
- `Form.setCurrency` made one currency field govern two amounts in three lines.
- Found and corrected: a second customer entered in the same session would send the command id of the first with another body, which the server refuses. The form's ids now carry the visit. The page a person signed in on was not marked in the side menu; `AppShell.setPage` is now called at sign-in too.
- The conflict message under the buttons stays after "Apply resolved values" until the next save (the customer form does the same).

## H35 notes (speed)

The tests of the full seed found these; each is fixed.

- SQLite has no statistics here, so of two indexes that match one column it may take the one on `org` alone and read every row of the organisation. Found in the line counts of the purchase list (748 ms for a page), the lines of an order and what a batch has reserved. `+org=?` keeps the term as a filter and leaves the index of the id; `INDEXED BY` names it where the plan matters (a customer's orders and invoices).
- Accepting an order read the documents of all available batches, and rebuilt the stock level of each product with five statements prepared each time: 3.1 s for 250 lines. Now one query gives what is free in the batches of the needed products, and the statements are prepared once: 0.3 s.
- The replenishment list started from all order lines (1.3 s) and starts now from the open orders (0.07 s). The chart of shipped value priced every order ever placed and prices only those that shipped in the period.
- The sum under the stock ledger read each movement through the index of the organisation, one by one (0.8 s). The index of the pair now holds the quantity, and a search reads the table in order.
- **KLAR-GO GAP**, narrower since 25 Dec: a change now keeps the statement of each `Exec` text, so the write of `recomputeLevels` needs nothing. Its four reads per pair are still parsed on every `QueryRow`, and `klar.DB` has no `Prepare`. Workaround: a type assertion in `server/levels.go`; the values behind the interface have the method.
- FIXED (25 Dec, klar-go: `klartest.Hits`): `routeSeen` in the server is gone. `Hits` counts only a call that was answered without an error, and so found five routes that the tests had only seen refused; `TestWriteRoutesOverHTTP` sends them now.
- FIXED (25 Dec, klar-go: `klartest.Scans`): `listSeen` in the server is gone. `Scans` does not see the ledger's own block query; its export, the same list in the same order, stands for it.

## H34 notes (dark, density, keyboard, accessibility)

Changed after the sweep:

- "Cancel editing" left the focus on nothing on every page except the generic record page: the app asked for `record-actions`, which only that page has. The focus now goes to the page and then to the button that opened the form.
- A form that was sent and closed left the focus on nothing too; it goes to the page, where the message is.
- Two notes "Under reorder point" on one page of stock levels had the same id (H33 notes).
- The language of the document followed the browser and not the app (H33 notes).
- Days on lists, cards and documents were ISO days in Norwegian as well (H33 notes).

Findings about Klar and the test tools:

- FIXED (25 Dec, library): the dash of an empty table cell was under the contrast of WCAG AA. The case has no exception any more.
- FIXED (25 Dec, `scripts/lib/browser.mjs`): `checkPage` counted `id=""` as an id used twice and the expander of a `Tree` row as an unnamed button. `checkClean` is gone.
- Nothing else had to change: no page of the menu scrolls sideways at 390 px or at 640 px, and AppShell puts the focus on `main` after every page change.
- `Kanban` can be worked with keys alone through its own "Move to…" button; the page's context menu opens with Shift+F10, which the browser driver cannot send as a real menu key.

## H33 notes (both languages)

- The client's transport failures had English text in `Failure`, made in an `Http` expect that has no language. They are now a code, and the text is chosen where it is shown (`Api.message locale`). klar-go's `Say` answers in the language of the request, but a domain function deep in a transaction has no request: Harbor lets a message carry both languages and picks at the edge. Library request (klar-go): such a two-language message type, which `WriteJSON` resolves.
- Raw state words ("partially received"), ISO days and role codes were on most lists. English hid it: `Format.date Locale.en` is the ISO day, so only a sweep in Norwegian showed the difference.
- `<html lang>` stayed "en" in a Norwegian app: the shell sets `lang` on its own element only (documented). The page's script follows the saved preference now.
- Found by the sweep: two tooltips with the same text on one page of stock levels had the same generated id (`Tooltip.wrap` without `Tooltip.id`), so the id was in the document twice. The rows give an id now.
- Test tools: `checkPage` calls the expander of a `Tree` row an unnamed button, although it is `aria-hidden` and out of the tab order.

## H25 notes (people, matrix, audit)

- `Spec.shownWhen` with a mode the form is built for gave six dialogs from one `Form.Spec`; `ConfirmDialog.body` takes a field of the same form.
- FIXED (25 Dec, library): `PermissionMatrix.locked` writes a reason that all roles share once. The matrix uses it.
- `ServerList.toQueryString` always writes the page size, so a plain address becomes `?size=25` as soon as the list has asked. A test compares the part before the `?`.
- The seeded orders are dated ahead, and so were their audit rows; nothing in the log is later than yesterday now.

## H24 notes (search, palette, saved views)

- `CommandPalette.section` filters its items by the words typed, `CommandPalette.remote` does not: hits of a server search belong in `remote`, also when they are loaded.
- FIXED (25 Dec, library: `Shortcut.map`): `Palette.shortcuts` took the parent's message as an argument.
- `AppShell.actions` do not collapse: with five buttons the logo disappears under them at 390 px. Sign out went to the account menu.

## H23 notes (reports)

- `DateRangePicker.setValue` keeps the picker in step with the period the server used, so the address stays the only state of a report.
- A `Chart` draws a hidden data table before the page's own table: a test that asks for "the first table" reads the chart.
- `Stat.money` writes "kr 57,939.93" and `Table.money` "NOK 57,939.93" for the same amount on the same English page; one form in both would be calmer (library request).

## H22 notes (dashboards)

- `Stat.remote` with `href` and `onRetry`, and the `Chart.*Remote` views, gave a tile and a chart every state without a branch in the page; `Chart.gaugeRemote` takes `0 / 0` for "nothing to measure", which its page says.
- FIXED (25 Dec, library: a chart of whole numbers has whole ticks): the pages wrote the fractions as empty text through `Chart.valueFormat`.
- Library request: `SegmentedControl` cuts its labels to "A.", "For..." when six options stand in 360 px. It has no scroll or wrap; a page has to change to `Select` itself.
- A list opened from a number needs a word about the filter it came with. `ServerList.setParamNames` keeps the parameters in the address, but there is no view of the ones that have no control; `Narrowed.note` is that view here.
- FIXED (25 Dec, klar-go: `Ctx.SignIn` writes `auth.login`): Harbor's own `POST /session` had to write the audit row of a sign-in itself.
- The credit exposure read EUR invoices as if they were NOK. It now shares the receivables query, which converts at the invoice's rate.

## H21 notes (live updates)

- The nine list pages asked the server once per address: `ServerList.fromQueryString` gives no request when the address is the one it shows, so a revisited list or a timer refresh kept old rows without a word. The app now calls `ServerList.refresh` in that case. The recipe for a `ServerList` page should say so: `fromQueryString` for a changed address, `refresh` for a visit.
- `Popover` with `NotificationCenter` inside, wrapped in `Indicator.count`, needed nothing else; the poll never moves the focus because only `Remote` values are replaced.
- The simulated steps leave out what does not exist yet (price versions, H37) and the removal of old command rows, which klar-go owns (`klar_idempotency`).

## What did not reach the server (27 Dec 2026)

- **What was counted for one delivery was lost when the answer about the one before came**, and a refusal was shown on the wrong delivery. The answer
  names its delivery now (`Page.Receiving`).
- **The answer about one record could reach the page of the next one.** Each page that is opened has a number, and an answer to an earlier one is dropped
  (`App.Mark`, `Main.step`). A page with a step on its way asks before it is left. Browser case in `browser-persons`.
- **A person with a long name could not comment on a quotation**: the key was longer than the 120 characters klar-go takes. The keys of comments, lines and
  work no longer repeat the path, which is in their hash. Browser case in `browser-persons`.
