# Helpdesk: consumer findings

Klar friction met while building Helpdesk on the public API only. Each item says what,
where, and the application workaround.

- (Fixed in the library, adopted in S3) `Rule.valuesOf fields id rule` replaced the app's own
  rule walker (`Listing.url`). Remaining catch: it needs the filter bar's `fields`, and a choice
  field whose options come from the server (queues) has none until they are loaded, so a queue
  filter in a pasted address is dropped by the first request. Workaround: none yet; the next
  request after the queues arrive is right.
- `Rule.choiceField` needs a row accessor even when the server filters; the assignee field
  uses `\_ -> ""`.
- `ServerList.init` always returns a first request, and the list is created before sign-in.
  Workaround: keep only `.state`, then `fromQueryString` or `refresh` when the page is
  entered after sign-in.
- The list's query in the address needs a manual loop guard: `Nav.replaceUrl`, then the
  address comes back through `AppShell.update`. Workaround: compare the route's query with
  `toQueryString` before calling `fromQueryString`.
- `SavedViews` holds a Rule plus Query, but the backend stores a query string; still open.
- `Menu.item` has no navigation helper, so a user-menu "Settings" entry needs its own `Go`
  message.
- (Fixed in the docs, adopted in S3) A 401 inside a `ServerList` answer: the message carries the
  `Api.Error`, and `Remote.kind problem == Remote.unauthorized` is checked before `got`
  (tickets, customers and organisations lists).
- (Fixed, adopted) `Date.posixFromIso` now reads the server's times; `Fmt.posix` is one line.
  `Table.dateTime` is not in this checkout of the library (no such function in `Klar.Table`),
  so the tables format times with `Table.text` and `Fmt.dateTime`. `Format.duration` takes milliseconds, which the name does not say.
- Minor: the progress output of `elm make` makes errors hard to read when piped, and
  shadowing rules reject common lambda names.

## Verified boundaries (slice S1 + S2, 13 Dec 2026)

- `go test ./server` passes (13 tests; the full 10 500-ticket seed runs twice).
- `elm make` succeeds; the client was opened in a browser for sign-in, the ticket list and
  ticket detail. Norwegian, dark mode and keyboard-only flows are not yet checked.

## Slice S3 (detail screens and forms)

- `Spec.text`, `Spec.choice` ... take the label as a plain string, so a form in two languages
  must be declared by a function of the locale (`form : Locale -> Form ...`) and its handles
  read with `Form.fields (form l)` on every use. It works (a handle only carries a key and the
  label), but the docs say a form is a constant. A `Spec.labelled : (Locale -> String)` or
  `Form.bind` taking the labels would avoid rebuilding the declaration.
- `Form.select` with `Select.serverSearch` needs the application to compare `Form.query` before
  and after `Form.update`, remember the text it sent, and drop a late answer. It is the one
  place a ticket counter is still hand-written (`Page.NewTicket.search`).
- A form with a revision (optimistic locking) keeps `revision` outside the form. On a 409 the
  page takes the new revision but keeps the user's edits (`Page.TicketEdit.load`); there is no
  helper for "keep my edits, show theirs" short of `ConflictResolver`, which was not used.
- `Form.setOption` is needed for each choice field to show a label before its options have
  loaded; `Form.set` alone leaves the select showing the raw id.
- Idempotency-Key: the library has nothing for it. Each page keeps `key : Maybe String`, made
  when a submit starts, reused by a retry (`Submission.view` retry) and cleared by any edit.
- `Settings.encodePreferences` / `preferencesDecoder`: not adopted. Helpdesk keeps language and
  mode on the server (`PUT /api/me`), which is the better home; the functions would need a port
  and `localStorage` for the sign-in screen only.
- `Table` in client mode has no `dateTime` column kind (see above) and a `Table.custom` link
  column needs an explicit `Table.sortText` to be sortable in a server list.

## Verified boundaries (slice S3, 14 Dec 2026)

- `elm make`, `elm-format` and `klar-lint` (no warnings) pass; `go vet` and `gofmt` are clean;
  `go test ./server` passes, with two new tests for the detail screens.
- Not yet checked in a browser: the new forms (focus order, Norwegian, dark mode).

## Slice S4 (queue, views, macros, SLA, audit)

- `Klar.WorkQueue` has no "open" action: Enter on the list is not exposed, so Enter-to-open cannot be
  bound without also firing on the detail buttons. Helpdesk binds `o` through `Klar.Shortcut` (declared
  only while the queue route is shown) and shows an "Open ticket" link in the detail pane.
- `Klar.WorkQueue.view` takes the whole loaded list (no paging); the queue asks for 100 rows
  (`size=100`, `sort=due`). A real queue needs `onLoadMore` and an append, which the app has not written.
- `Klar.Shortcut` needs the shortcut list as a function of the model to enable keys per page
  (`Main.shortcuts`); `Shortcut.listen` goes in `AppShell.shortcuts`, `subscription` in `subscriptions`.
- `SavedViews` (Rule plus Query) still does not fit a backend that stores a query string; the Views
  screen is plain `TextInput` + `Card`, not `Klar.SavedViews`.
- Macros and SLA forms use `TextInput`/`SegmentedControl` directly rather than `Klar.Form`, because
  the server's field keys (`2.firstResponseMinutes` style, `setStatus`) are not a form declaration;
  server errors are mapped by hand with `Dict.get` per field. A `Form` with dynamic rows would help.
- Not built: dashboard charts (Klar.Chart), command palette over `/api/search`.

## Verified boundaries (slice S4, 14 Dec 2026)

- `go test ./server` passed once at the start (ok, 231 s on a busy machine); no server code changed.
- `elm make`, `elm-format` and `klar-lint` pass. Not checked in a browser (focus order, Norwegian, dark).

## Slice S3 (server split, first browser net; run B5, 14 Dec 2026)

- `Klar.WorkQueue` rows are plain strings, with no trailing slot or badge/tone per row and no keys on
  the selected item (`onKey`). Helpdesk's part of the consolidated WorkQueue request: it would put in
  the slot an SLA chip (breached / at risk / paused), a priority mark, the assignee `Avatar` and a
  "Draft" marker, and would bind `o`, `a`, `s` on the selected item through `onKey` instead of
  `Klar.Shortcut`. Today the summary string carries the state word first and the rest is text.
- Content-Security-Policy `script-src 'self'` forbids the inline `Elm.Main.init()` of the old
  `index.html`; mounting moved to `public/boot.js`. No library issue.
- The `Table` in the ticket list has no stable per-row test hook, so the browser case counts
  `tbody tr`. A documented row role/label query would be steadier.
- `go test ./server -short` skips only the size half of the full-seed test (it runs the
  determinism check on the small seed); the full seed runs without `-short`.

## Slice S4 (contract conformance; run B12, 15 Dec 2026)

- `Accept-Language` from `Settings.locale`: `Api.get` and `Api.write` take no settings, so a header
  bound to the locale needs the locale at 43 call sites (S5 moves them behind `Context`). Until then
  the browser's own `Accept-Language` is what the server reads. Workaround: none needed for the
  tests; the server side (`c.say`) is complete.
- Go's HTTP server drops a query pair that contains a raw `;`, so `sort=id;DROP TABLE users` typed
  by hand reaches the handler as no `sort` at all (the default order). A client that encodes the `;`
  gets 422. Not a Klar issue; noted because COMMON 1.12's example uses the raw form.
- `Klar.Menu` has no separator or group label, so "Switch demo user" is one menu item per demo user
  with the name in the label, below the settings entry.

## Slice S5 (client split, path routes, elm-test; run B12)

- Accept-Language from `Settings.locale` is still not sent: `Api.get`/`Api.write` take no settings and
  there are 40+ call sites. `Context` now exists (settings, user, can, keySeed) and `Page.Dashboard`
  takes it; the pages that still take `Settings` move to it, then `Api` gets a locale argument. Left for S6.
- The split of `Main.elm` is by file (Types, View, Detail, six view modules), not yet by page state:
  the ticket list, the ticket screen and sign-in keep their state and update in Main/Detail. Main is 778
  lines (limit 800), not the 600 the plan asks for.

## Slice S5 finished (run B13, 15 Dec 2026)

- Both entries above are done. `Api.get` and `Api.write` take the `Locale` first and send it as
  `Accept-Language`; every page passes its locale (from `Context` or its own `Settings`/`Locale`
  argument). `Page.SignIn`, `Page.Tickets` and `Page.Ticket` own their state and update; the last two
  take a `Context` and answer `Maybe Context.Out` (`Go`, `Address`, `SessionEnded`, `Notify`).
  `Detail.elm` is gone; Main is 590 lines.
- The address query of a `ServerList` (`toQueryString`) is documented as "the rule as JSON" without
  the name of its parameter; the browser case R1 found it is `rule`. A line in
  `ai/modules/Klar.ServerList.md` with the parameter names would let a test build an address
  without reading the library.
- Elm 0.19 lets two modules share an import alias (`import Api.Tickets as Api`,
  `import Api.Session as Api`): the split of `Api` and `Copy` kept every call site of the older pages
  unchanged. New code imports the split modules under their own names.

## Slice S6 (preferences, session end, browser base; run B13, 15 Dec 2026)

- First full browser run (C2, C2b, C3, C9, C10 over the whole app): the sweep of all ten navigation entries
  and two detail pages, in English light and in Norwegian dark, found no decoder or error state. It found
  (1) a duplicate id on the ticket page, (2) that a `history.back()` after sign-out can return to a page the
  browser restored with its old data (a test artefact: the case now moves inside the app first), and (3) that the
  sign-in labels follow the kept language, so a test must fill the fields by id (it does).
- Answered by the library (slice R1): a `Select` in a `Form.Spec` form had the same id on its wrapper and its combobox. The browser files no longer let the pattern through.
- 401 handling is one exit in `Main` (`withExpiry`): pages with a `Context` answer `Context.SessionEnded`, the
  older pages answer their own `Expired` (Macros, Views, Sla, Audit, MyQueue, Customers, Organisations, NewTicket),
  and Main's own requests (dashboard, settings save, demo switch) call `unlessExpired`; `errorOf` is gone.
  The older pages move to `Context` when their slice touches them.
- `Settings.encodePreferences` and `preferencesDecoder` fit the server object exactly (the server stores the same
  JSON, with density); one object serves `localStorage`, `PUT /api/preferences` and the session answer.
  The server's copy wins at sign-in; the browser's copy is what the sign-in page reads. No gap.
- The demo passwords were typed into the client (three buttons, role-based). The demo list now carries
  `password` (demo mode only) so the page draws one button per listed demo user.
- Two preference saves sent within a few milliseconds (Dark, then Compact) can reach the server in either order and the
  older one wins, because each `PUT /api/preferences` carries the whole object. A person cannot click that fast; C10 waits
  for the first save before the second click. Sending saves one at a time would remove the race.

## Slice S8 (SLA on tickets, state machine, scheduler; run B14, 15 Dec 2026)

- Library: none. `Settings` has no zone from the server yet; the session answer now carries `zone` and S9 builds
  `Time.customZone` from it (eras newest first, as `Time.customZone` wants them).
- Go: `time.Time.ZoneBounds` stops reporting transitions for years past the tzdata table (it answered one boundary per
  year for 2025 on and then a zero time), so `zoneAnswer` scans hour by hour instead. The first version of the loop
  also hung the sign-in; a loop over `ZoneBounds` needs an iteration cap.
- Test clocks: the session expires 12 hours after the test clock, so a test that moves the clock days ahead must extend
  the sessions (`env.at` does).
- Existing tests changed because the plan's rules replaced theirs: `Ticket.Sla` is an object; breached means
  `next_due_at <= now`; the phone ticket of `TestCreateTicketValidation` became a web ticket (a staff phone ticket is
  answered at creation); `TestTicketEditFormAndCsat` names an assignee when it solves.

## Slice S9 (SLA in the client; runs B14 and B15, 15 Dec 2026)

- Library: none. `Time.customZone` from the session `zone` and `Settings.withNow` / `Settings.withZone` did what the plan asked.
- The chip counts down between answers: `sla.asOf` (the server clock at the answer) gives the minutes elapsed against the browser clock (`Sla.elapsedSince`). Under a demo `--clock` the two clocks differ, so a gap outside 0 to 120 minutes counts as 0 and the chip shows the answer as it came; the live refresh replaces it.
- Business minutes are counted down as wall minutes between refreshes (the server counts business minutes). Near a closing time the chip can read a few minutes low until the next answer; the due time on the card is exact.
- Still open: the "Resumes Mon 08:00" text on a paused chip needs the resume moment, which the server does not send (S36 owns calendars).
- The server default `waitingOn = customer` is gone (`TestPendingNeedsWaitingOn`, `TestMacroPendingWaitsOnCustomer`). The edit form (`Page.TicketEdit`) cannot ask whom: it sends the ticket's current answer, else `customer`; S15 replaces that form.

## Slice S10 (roles, queue membership, ticket events; run B16, 15 Dec 2026)

- Library: none missing. `Button.disabled` with `Button.title` carries the reason for a disabled control; a link-button (`Button.href`) cannot be disabled, so "New ticket" is not drawn without `ticket.create` instead of being disabled.
- A route with no permission needs only a session (`permission: ""`): the plan's 33 permissions do not include a "session" name, so `session.use` is gone and `TestEveryWriteNeedsItsPermission` asserts 33.
- Visibility is one SQL condition made from the ids of the restricted queues the user may not see (`visibleTickets`, `server/queues.go`); the ids come from the server's own table, so they are written into the SQL as numbers, not passed as arguments. That lets the same condition sit inside the customer and organisation ticket counts and their sort keys.
- Changes from the plan's text: the seed has no ticket in the restricted queue (S11 adds them); `GET /views` stays `ticket.read` until S13 (the observer's saved-view list would otherwise be a 403); the old Sales queue became Integrations and its quote and renewal topics moved to Billing.
- Browser: the `endSession` helper now waits for the app to boot before it ends the session; ending it while the app's first request was still to be sent made C9 meet a 401 on `/api/dashboard` that no person caused.

## Slice S11, rest (run B17, 16 Dec 2026)

- Library: none missing. `Table.hiddenByDefault` carries the hidden "Contact reason" column; `Select.withDescription` shows the product area under each reason.
- Seed speed: 47.9 s to 15.9 s (see README "The seed at scale"). The cost was per-row statement compilation (`database/sql` prepares each `Exec` on a transaction), twelve ticket indexes kept current row by row, and one `SELECT` plus two `UPDATE` per ticket in `backfillDerived`. Indexes are rebuilt from their stored definitions, so a later migration that adds an index needs no change in the seed.
- Solve rule: a ticket moves to `solved` only with a contact reason (`topicId` on the ticket or in the same request, on the edit form and on a message); otherwise 422 on field `topic`. An area id is refused on the same field. The ticket page draws "Solve" disabled with the reason; in My queue the 422 text is shown in the notice. A macro that solves a ticket without a reason is refused the same way (no new macro field).
- A client that omits `topicId` on `PUT /tickets/{id}` keeps the ticket's reason (null is "keep", the form cannot clear a reason).
- A pasted address with a `topic` filter is dropped by the first request until `/api/topics` has loaded, the same limit as the queue filter (S13 fixes both).

## Slice S12 (seed content and demo fixtures; run B18, 16 Dec 2026)

- Library: nothing missing; the slice is server-only.
- Fixtures overwrite seeded tickets in place (candidates are active tickets of other staff, never the edge-case ids, never the restricted queue, and Ada's and Jonas's own active tickets for their fixtures), so ticket totals, Ada's 18 and Jonas's 14 and every distribution of `TestMidSeedShape` hold. Counts scale with the seed: duplicate pairs 40 at full, 4 at mid, 2 at small (the mid seed has about 116 active tickets, 80 pair rows would be most of them); linked incidents 23 at mid and full, 6 at small (the small seed has 20 organisations and about 6 active tickets). The plan's 40 pairs and 23 incidents are the full-seed numbers.
- The words of a ticket come from a per-ticket random stream, and the main stream still makes its old draws (discarded), so the shape the S11 tests assert did not move.
- Subject patterns that have no invoice number, error code or amount get a reference suffix (` ({err})`, ` - ref {inv}`): with only a month or plan slot, 50 newest tickets of a queue repeated subjects three to seven times.
- "First in Ada's Needs reply" for the charged-twice fixture is not asserted: the inbox order is S18's. The fixture is breached with no agent reply; another breached ticket of Ada's with an earlier due time could still sort above it.
- The link between the problem and its incidents (the 23 incidents "Webhooks arrive late: <organisation>") is by subject only; `problem_id` arrives with S32 (its seed area).

## Slice S13 (the ticket list, done completely; run B18, 16 Dec 2026)

- The first-request problem is fixed: `Page.Tickets` loads queues, reasons, people, tags, macros and the saved views and starts its `ServerList` (`ServerList.init` with the views, `setDefaultSort`, `fromQueryString`) when all six have answered; a pasted `queue=` address draws the filtered total first (browser case C4/C12). Marked fixed here; the FINDINGS lines of S2b and S11 about the dropped queue and topic filter are answered by it.
- Saved views now go through `SavedViews.changes`; the server keeps `key`, the client's `SavedViews.encode` text in `json`, and the list's own filters in `params`. System views (seeded by migration 7) and views made by the older Views screen have no `json`: the client builds their rule from `params`.
- Answered (R1): `SavedViews.shareable` shares and unshares a view from the list; the button of the page is gone.
- Not in the library, on purpose: `SavedViews` has no pin, and its document says that pinned views are the data of the application. The server stores `pinned` (at most 5), the pin is a switch on the Saved views page, and the inbox draws the pinned views (S40).
- Answered (R1): the document of `Table.bulkActions` shows a small `Select` in the bar. The one `Menu` with every action ("Add tag: X") stays: five kinds of action with a value each would be five fields.
- Library question: a bulk preview that must equal the result is done with SQL savepoints on the server (apply, count, roll back), not with a second code path.
- Run B19 (L3): `Page/Tickets.elm` is split (767 lines) into `Page/Tickets/{Fields,Saved,Bulk,Controls}.elm`; the result of a bulk action is a `Modal` (`#bulk-result-summary`, skipped tickets with links) and an Undo toast (`Toast.action`, 30 s, key `bulk-undo`) follows an assign, priority, tag or status change. The server's bulk answer carries `previous` (assignee, status, priority per changed ticket) and a new action `removeTag`; Undo posts one bulk request per previous value. Limits: a status change is undone only for tickets that were open (a ticket cannot go back to new, solved needs an assignee and a reason, pending needs a reply); a macro's replies cannot be taken back, so a macro has no Undo. Browser cases J9b (clicks the bulk UI: rows, menu, result dialog, Undo, macro with the typed count) and J8b (a view saved with a hidden column hides it again).
- Browser flakes (B19, not reproduced in 5 full runs): J4 acted on `#pending-customer` as soon as the heading showed, which under load can be before the ticket's actions are enabled; the case now waits for an enabled button. A menu item clicked while the menu is still animating is lost (J9b waits 400 ms for the menu to settle: `menuItem`). Seen once each under load: sign-in page after a navigate in a probe, and C3's customer heading timeout.
- Not done (earlier text, still true for the row menu): the row menu has Open ticket and Open customer only (no "open in inbox" before S18, no "assign to me" without a route for agents).
- `GET /views` stays `ticket.read` (the observer sees the system views); the plan table says `view.save`.

## K1 (server onto klar-go; run B19 L14, 16 Dec 2026)

- Non-test server Go 7 805 -> 6 979 lines (`http.go`, `wrappers.go` gone; `auth.go`, `list.go`, `store.go`, `audit.go`, `routes.go` much smaller). Migration 8 `klar_tables` copies `audit_log` into `klar_audit` (id kept, empty detail becomes `{}`) and drops `sessions`, `idempotency`, `audit_log`; `TestMigrations` checks it. Sessions end once at the upgrade.
- Answered (R1): `Ctx.NoAudit`. A bulk preview leaves no audit row again. (Older databases have `ticket.bulkPreview` rows, so the audit log still names them.)
- KLAR-GO GAP (no effect today): klar-go needs `schema_migrations.name`; a database from the first S1 builds (no name column) is not adopted. All databases started since S3 have it.
- Behaviour changes: the audit entity of sign-in/out is `user` (was `session`) and a failed sign-in's user name is empty (was `anonymous`); `auth.failed` summary is "Failed sign-in for <email>"; an empty-bodied POST (macro apply from a test) needs `application/json` (the client sends `null`); password cost is klar-go's 600 000 rounds (was 100 000); old hashes still verify.
- J4 (browser) cause found: `asLead` waited for the text "Leon Berg", which the sign-in page itself lists as a demo user, so it returned before the sign-in finished; the next `open()` aborted the sign-in POST and the page stayed signed out (the 0.4 s `deepEqual` was the 401 of that). It now waits until the form is gone. J4 also resets `page.errors` like its neighbours. C9 expects klar-go's Norwegian message "Skriv inn en e-postadresse.".

## Slice S14 (conversation and composer; run B20, 16 Dec 2026)

- `Page/Ticket.elm` is split: `Page/Ticket/Conversation.elm` (cards, day dividers, paging, `ShowMore` per cut message in a `Dict` by id, measured on `Browser.Events.onResize` and after a page of earlier messages) and `Page/Ticket/Composer.elm` (mode, `MarkdownEditor`, macro `Menu`, `SplitButton`, draft autosave). Migration 9 adds `messages.via`, `messages.macro_id` and `drafts`.
- ShowMore worked as documented. To keep a 5-line message free of a button before the first measurement ("until a measurement comes back the button is shown"), the page only wraps messages it expects to be long (over 12 lines or 1 400 characters); the rest are drawn plain.
- Answered (R1): `MarkdownEditor.onCtrlEnter`. The page-level shortcut that stood in for it sent a reply the person could not see; see R1.
- Answered (R1): `Menu.open` scrolls its trigger into view.
- `SplitButton` is `aria-disabled` when disabled, so that its reason can be reached with the keyboard: documented behaviour. When the person may not write at all, the composer draws a plain disabled `Button` (`#send-reply-main`).
- Answered (R1): `Ctx.NoAudit`. Saving a draft leaves no audit row.
- App-wide layout bug found: `Layout.gap` is on the 4 px scale (`gap 4` is 16 px), but the app writes pixel numbers (`gap 16` = 64 px) in about 30 places. Fixed in the ticket page only; the others are for the slice that next touches each screen (no library change needed: the doc says it).
- Macros have an English body only until S28; the preview answers `language: "en"` and the customer's language separately, and the composer shows "Customer writes Norwegian" for a Norwegian customer. The seeded "Refund issued" macro now greets with `{{customer.firstName}}`.
- The reply no longer sends the ticket's `version`: a colleague's priority change must not refuse a reply. S16 adds `lastMessageId` for the case that matters (new customer activity).

## Slice S16 (collision; run B20, 16 Dec 2026)

- Library: nothing missing. `Remote.withBody` and `Remote.extension "current"` read the 409 body as the docs say; `klar.Problem.Current` carries the new messages, so no extra member was needed.
- klar-go keeps the refusal of a write under its Idempotency-Key, so a resend after a 409 needs a new key: the composer drops its key when the review state opens.
- A 409 is an error line in the browser console: J6 and J6b allow "status of 409 ... /messages" on purpose.
- New activity means a message with a higher id than lastMessageId that is not a system line and not the caller's own (a second tab of the same person does not collide with itself). A colleague's internal note counts. The 409 lists up to 20 messages and lastMessageId is the newest id of the thread.
- Presence is an in-memory map on Server, 30 s per poll. POST /demo/presence is a Query route (no audit row, no key). POST /demo/customer-reply uses customerMessage, as the ticker will.
- The demo menu draws only on a ticket and only when /api/demo-users answered; Jonas is the demo user agent2@helpdesk.test (GET /demo-users now has id).
- Not done: the ticker's colleague step leaving 60 s of viewing presence (S19).

## Slice S15 (ticket properties, history, related; run B20, 16 Dec 2026)

- `Page/Ticket.elm` 839 -> 756 lines: the side column moved to `Page/Ticket/Properties.elm` (772) and `Page/Ticket/Facts.elm` (129: details, customer and organisation cards, History and Related tabs). `Page/TicketEdit.elm` is deleted; `POST /tickets/{id}/csat` and the agent rating form are gone. The rating is read-only (`ShowMore.lines 3`).
- Properties save on change: one `PUT /tickets/{id}` per change with the ticket's `version`, then an Undo toast. A 409 keeps the person's choice and shows `#ticket-conflict` with "Keep my change" and "Use theirs". Followers are `POST /tickets/{id}/followers` with `{userIds}` (the whole set; does not bump the version); migration 10 adds `ticket_followers`. The answer has `followers` and `orgRelated`.
- Undo and "Keep my change" send the ticket's own status unless the person moved it (an empty `status` in the client's `Wanted`): the server opens a `new` ticket on its first change and refuses a return to `new`.
- Select (and Cascader) send more than one message for one choice; a second save from the same choice 409'd itself. The page ignores changes while a save is on its way.
- Not done: the subject is no longer editable (no field in the plan's list); History shows the audit trail only (no `ticket_events` merge); the status machine's pending move always waits on the customer (the header has the vendor button); followers' Undo is a second POST.
- Answered (R1): the double id of a Select in a `Form.Spec` form (`ticket-props-priority`).

## Slice S17 (new ticket and customer forms, 16 Dec 2026)

- LeaveGuard with AppShell works as documented; `onUrlChange` answering `Unchanged` means the app must not re-enter the page (a Back press held by the question). Cost: a click on the nav entry of the page already shown no longer re-enters it.
- `Select.Option` has no accessor for its id or label, so a page that needs the label of a chosen option keeps its own list (`knownOrgs`, `known` customers).
- `klar-lint` h1-inside-remote is a text heuristic: a function that contains both `RemoteView.view` and `PageHeader.view` is flagged even when the header is outside; the remote part was moved into its own function.
- A form kept across a lost session needs the app to keep the page state through `resetSession`; no library help.

## Slice S19, client half (run B22, 16 Dec 2026)

- Indicator.count around Button.iconOnly worked as documented: the bell stays the same element at zero and keeps the keyboard focus when the count changes (asserted in L1). It lives inside Popover.customTrigger, whose `<id>-trigger` id is the bell's (`bell-trigger`).
- (S20: the top-bar search is now the palette button; C16 looks for its text field inside the shell content.) AppShell's search is a button (the palette is S20), so C16's "focus stays in a search field" is asserted on the ticket list's search input; the dashboard half has no focus to keep.
- A live refresh must not run a page's `open`: Tickets.open re-asks six lookups and resets the views, Ticket.open sends presence "viewing" and would drop "replying". The pages got `Tickets.refresh` (rows only) and `Ticket.refresh` (detail only; `Composer.load` leaves a draft alone). Doing it with `open` made J8b (save a view) fail when a poll landed mid-dialog.
- Main.elm: the page-opening code moved to `Load.elm`, the guard and dashboard answers to `Answer.elm`; Main is 471 lines.
- `AppShell.banner` has no "none": the app passes an empty text when there is no banner.
- The poll period is fixed at 10 s (COMMON 1.17), so the live browser cases wait 10 to 30 s each; there is no way to shorten it for a test short of a flag, which the rules do not allow.

## Slice S18 (inbox triage, run B22, 16 Dec 2026)

- `Klar.WorkQueue` row limit: answered. The S3 request (a toned fact per row, keys on the selected
  row) arrived as `WorkQueue.meta` and `WorkQueue.onKey`. The inbox uses `meta` for the priority
  (toned) and keeps the summary string with the SLA word first (plan screen 3); the S3 and S4 entries
  above ("rows are plain strings", "no paging": `onLoadMore`/`totalCount` are used now) are fixed.
  `onKey` is not used: the triage keys are page-level `Shortcut`s (one list in `src/Keys.elm`), so
  they also work while the focus is in the detail pane, as plan section 7 asks.
- Fallback kept: none. The summary is still one plain string (an avatar per row is not in `meta`,
  which takes text and a tone only; the assignee is in the detail pane).
- Screenshot of the inbox (1400 x 900, Ada, Mine, the charged-twice fixture selected), not committed:
  `C:/Users/DavidToska/AppData/Local/Temp/claude/s/443206132333/scratchpad/helpdesk-inbox-s18.png`.
- The app-level `j`/`k` select the neighbour with `WorkQueue.setSelected`; `setSelected` does not move
  focus, so after an action the app focuses the queue region by its id (`inbox-queue`). J1 asserts one
  `j` moves one row.
- `z` snoozes for 24 hours (no time picker yet); the toast says snoozing does not pause the SLA.
- In the small seed Ada has one ticket in Needs reply at the start; J1 first gives her work through the
  demo customer-reply route and Take next. The charged-twice fixture is first in Ada's Mine in the screenshot;
  D1 asserts that the first row is the API's most urgent ticket, not which fixture it is.


## S20 (16 Dec 2026): palette, search, help, keys

- Fallbacks kept: none. `ListItem.highlight` is used for the hits on the search page.
- `CommandPalette` items are `Item msg` of the palette module's own message, so `Palette.elm` does not import `Types`; Main maps a picked `Palette.Command` to the existing messages.
- Single-key shortcuts off is `List.filter Shortcut.firesInInputs`: it relies on every Mod/Escape shortcut being marked `inInputs`, which is true for the list today. A shortcut that is not a character key but does not fire in inputs would be dropped too. A `Shortcut.isCharacter` (or `Shortcut.keysOf` with a readable shape) would say it directly. Request, small.
- The `Pagination` ids (`klar-pagination`, `klar-pagination-page-N`) collide when two paginations are on one page unless each gets `Pagination.id`; the checkPage duplicate-id test caught it on the search page. Docs could say so.
- `/` focuses the search field only on the search page; elsewhere it opens the search page (a list's own search field has no stable id to focus).
- FTS5 external-content table with three triggers; the seed drops the triggers for the bulk load and rebuilds once at the end (`deferFts`).

## S21 (B23)
- Customer page moved to `Page/Customer.elm`; lists carry FilterBar, CSV export (customers) and MRR/breached/CSAT/manager (organisations). The organisation list waits for `/api/users` before its first request so a pasted manager filter is kept.
- Customer filter "organisation plan" has no value on the row (`always ""` getter); matching is on the server only.
- "See all tickets" link on the customer page uses the ticket search by email (the ticket list has no customer filter in its bar).

## S22 (B23)
- No new library gap. `Table.onRowClick` takes the page's own message, so a ServerList row can open a Drawer without a button column; `Diff.fields` with `viewStatic` shows field, from and to with no state.
- The Drawer's overlay is returned from the page's `overlays` and Main's `View` picks it per route, as for the ticket pages.
- Seeded rules fire on every test ticket, so Go tests that count assignees or tags use `newAutoEnv` (rules off).
- J11 makes its ticket through the API, not the form: the form needs a requester search, which F3 covers.

## S23 (B25)
- No new library gap. The ticket list reads its filters from `rule=<JSON>` in the address, not from plain parameters, so the dashboard builds a `Rule` from the tile's query (`Rule.is`, `Rule.isAnyOf`, `Rule.encode`) and navigates to `Tickets ("rule=" ++ ...)`.
- `SegmentedControl` puts its id on the first radio input, so a browser case reads `input[name=dashboard-scope]`.
- Agent load lists staff names on the dashboard, so C8 can no longer wait for "Leon Berg" to leave the page; it looks at the header instead.
- The old `GET /api/dashboard` (one answer) is gone; the ticker's poll refreshes all eleven tiles.

## S24 part (B25)
- No new library gap. The audit drawer copies the AutomationRuns one (`Table.onRowClick`, `Drawer.open ""`, `Diff.fields` with `viewStatic`); the stored detail is a JSON string, decoded in the page.
- `Main.elm` is at 599 lines: the print answer lives in `Answer.fromPrint`; the next Main change must move something out first.
- Left: the Settings Profile tab (name, signature, availability through `PUT /api/me`), Settings as Tabs, the audit filters in the UI (user, action, dates), and D1's last step (Norwegian, dark, print).

## S25 (B25)
- No new library gap. The ticket list's filter bar gained a "Created" date field (operator Between only; `Fields.createdParams` sends it as `from` and `to`) and the SLA choices `met` and `missed`, so a report's drill-down link opens the list with the same period and states. The date field's row accessor is `\_ -> Nothing`: the server filters, the table never matches it locally.
- `Page.Dashboard.ticketsRoute` now turns `from`/`to` into that Between condition and is exported for the reports.
- Report numbers count tickets created in the period (the list's `from`/`to` on `created_at`, UTC day bounds like the list), not Oslo days: the totals of a chart bar and its list agree to the ticket. Buckets use the same UTC day; only the heat map uses the Oslo weekday and hour columns.
- `Main.elm` is at 583 lines after moving the Search answer to `Answer.fromSearch`.
- Left for S38/S34: the "reasons with no linked article" table; reports CSAT and agents on `Page/Reports.elm`'s frame.

## Slice S28 (macros)

- No library gap found. `Form.rows` with one select per field whose options depend on the row's other field (the value select follows the kind): the form does not clear a dependent value when the kind changes, so `Page.Macro.resetValues` compares each row's kind before and after every message and clears or fills the value.
- The macro list has no single-macro read route, so the editor reads `GET /api/macros` and picks its macro (the list is small). A `GET /api/macros/{id}` would remove that.
- Replacing the older single-valued macro fields with ordered actions kept them in the JSON as derived values (`setStatus`, `setPriority`, `addTagId`, `assignToMe`) for the composer and the bulk menu.
- The macro editor has no `LeaveGuard` (Main is at its line limit); the plan did not ask for one.

## Slice S29 (automations list and wizard)

- No library gap remains for the slice (run 40 answers used): editing a row clears that row's server problems, so the `Form.rejected []` workaround is gone; the last step passes `advance`'s state to `Form.submit` and settles with `Form.finish` (no own busy flag, no hand-mapped 422); `RuleBuilder.noNegation` hides the "Not" box; the add-row button keeps the group's id.
- Two fields of one row with the same `Spec.serverKey` (value and note both "value") are ambiguous and the server's key stays in the summary without moving the form to a step. The note field has its own key `note`, and the server names `actions.N.note` for a missing note.
- J12 race fixed: the wizard bumped `countSeq` on every form message (focus, blur), so the reply to a count request sent just before was dropped as stale and the box stayed on "Counting". The sequence now moves only when a request is sent.
- Main.elm is unchanged (594): the list and the wizard are wrapped in `Page.AutomationRuns` (its messages `RulesMsg`, `WizardMsg`; `Out` has `Navigate`), answered in `Answer.fromAutomationRuns`.
- S30: no new library friction. An optional `Spec.text` gives `Maybe String` in the values (the record has to say so); the `Transfer` in a `Form` worked with `Form.transfer` and a list of options read from `GET /api/users`. The queue drawer saves in two requests (queue, then members) because the plan has two routes; a failure of the second leaves the first saved.

## Slice S35 (assistant proposals)

- No library gap blocks the slice. Three frictions: (1) `AiReview` shows a source `url` that is a path (`/tickets/88`) as plain text, not a link ("unsafe URLs remain visible text"); the app passes `url = ""` and draws the links itself in `AiReview.discussion` (a row of `Link`s under each proposal). A path-relative URL of the app's own would help. (2) `AiReview.decisions` is all or nothing: every displayed proposal must be approved or rejected before Save enables, so "approve two, leave the rest" is not possible in the review; `Approve all` (`Shift+.`) bypasses it with its own request. (3) `Shortcut.shift` does not count for symbols, so `Shift+.` is written as `char '>'`, which is right on a US keyboard only (a Norwegian keyboard makes Shift+. a colon).
- `Page/Ticket.elm` was at 787 lines: `actions` and `blockedReason` moved to `Page/Ticket/Header.elm` (it takes the three messages as a record), so the page is at 741 with the new tab.
- A reply proposal is sent when approved (a public message, `via = 'assistant'`, written by the approving agent); the banner and the rationale say so.

## Slice S33 (knowledge base: browse and read)

- No library gap blocks the slice. Two frictions: (1) `Markdown.headings` ids are only reachable as `#md-...` fragment links; they work through `AppShell`'s fragment handling, but the contents list is hand-built `Html.a` because there is no contents component. (2) `Tree.fromFlat` needs the counts of a parent summed by the app (`decorate` sees one row at a time).
- Main.elm is at 599: `Answer.updateKb` and `Answer.kbInit` carry the page so Main only holds the field and one case. The article page state lives inside `Page.Kb.State` (its message is `Page.Kb.ArticleMsg`), so the shell has one `KbMsg`.
- Left for S34: `ticket_articles` exists (migration 21) but nothing writes it, so "linked in N tickets" is 0; the reviewer strip, edit, history and approval flow are S34. Norwegian rows are 7 (not 8), so the seed has 55 articles and 171 revisions on the full seed (plan: 56 / 150).

## Slice S34 (knowledge base: editor, review, history, article picker)

- No library gap blocks the slice. `Klar.Layout.gap` is on the 4px scale, and most pages of this app had been written with pixels (`gap 16` = 64 px, 90 places); every page is now on the scale. `klar-lint` does not notice a gap or padding above 12, which is nearly always this mistake.
- `ListItem.meta` is cut with an ellipsis before the secondary line is, so a short but important count ("Linked in 3 tickets") was unreadable beside a long summary. It is the start of the secondary line instead.
- `ApprovalFlow` names the viewer "(you)" by the approver id. A lead who decides in the named reviewer's place is therefore shown as a second approver of whom one is enough.
- The ids of a reply's articles are read from the addresses in its text (`Api.Kb.linkedIn`), so a link from the picker, the assistant or a kept draft counts the same, and a link that was deleted again does not.
- `Page/Ticket.elm` (799) and `Page/Ticket/Composer.elm` (797) are at the line limit; the picker is a module of its own.

## Slice S38 (reports: CSAT and agents)

- No library gap. A `SegmentedControl` with six queue names is cut to single letters at 390 px (it neither wraps nor scrolls its labels into view); the shared report frame uses a `Select` instead.
- `Format.percent` takes a ratio, the server sends percent: every page divides by 100 at the one place it formats.
- The columns `csat_requested_at` and `csat_at` existed since migration 4 but nothing wrote them, so a response rate was always 100 %. Solving now asks, a rating stores its time, and `backfillDerived` fills older rows from `resolved_at`.
- The dashboard tile links to the report only in scope All: the report has no "mine" filter, so for Me and My queues the numbers would differ.

## Slice S37 (organisation page and form)

- No library gap. A form whose fields are declared with a fixed name and `Spec.label` is a constant without a language: `form`, `fields` and `init` need no `Locale`, and the DOM ids are the same in both languages (a field declared with its translated label gets `organisation-mrr-månedlig-inntekt` in Norwegian). The older forms of this app still take the language.
- `Table` has only `remote`; rows that are already in hand are `Table.remote (Remote.Loaded rows)`.
- Every back link outside the ticket pages said "Back to tickets"; `Route.back` now names the page it goes to.
- The count of tickets that get another SLA plan covers every queue, also one the lead is not a member of: the save moves them all. It is a number only.

## Slice S36 (SLA plans and business hours), and three repairs

- Answered (R1): `TimePicker` has no 24:00 on purpose; its document gives the rule (00:00 as a closing time is minute 1440), which `Page/Sla/Calendar.elm` follows (`closingMinute`), and the page says it in words.
- `Calendar` picks one day or a range, not a set of days: see the end of R1.
- `DataGrid.rejected` with the server's `targets.<priority>.<field>` keys puts a 422 on its cell with no extra state: it worked at the first attempt.
- Repair, lost typing: the ticket list was built again with `ServerList.init` when the filters and saved views had loaded, so text typed before that was thrown away (the cause of the flaky C16). It is kept now with `ServerList.setViews` and `refresh`; browser case T2 holds the answer back to prove it.
- Repair, silent notices: `Context.Notify` was stored in `model.notice`, which only the Settings page draws. A refused bulk change, a finished undo, a moved article and a saved category said nothing. They are toasts now (`Live.notify`); a failure stays until it is dismissed.
- Repair, flaky J14: the test opened a menu in the same instant as the shell moved the focus to the new page, and the focus move closed it. The test waits for the focus first.

## Slice S40 (pinned views as queues)

- No new library gap. `SavedViews` documents that pins are the application's own; `Tabs`, `SideNav` and `WorkQueue` took a list that changes while the page is open without extra work.
- A klar-go friction: to read a stored query through a list filter, the handler copies `klar.Ctx` and gives the copy another URL (`server/inbox_views.go`), because the readers (`Param`, `Values`, `Filter`) only read the request. The bulk route swaps the URL and puts it back.
- Repair: saving a view from the ticket list always sent `pinned: false`, which would have unpinned it. It sends what the view had.
- The navigation's inbox count was only known after the inbox had been opened; the counts are now asked for at sign-in and with every live change of tickets.

## Slice S39 (assistant chat)

- `AiChat` fits: pieces on the same message id, `acknowledge` for the draft, `Interrupted` for Stop, and `content` for links and the "Use as reply" button. No workaround was needed.
- Minor: `AiChat`'s `label` is only an accessible name, so a page that puts the chat under something else writes its own heading or line above it.
- An answer is handed out one piece per poll, not by the clock, so the same polls always give the same pieces and the tests need no sleeping.
- Repair: `r` and `n` in the inbox did nothing when pressed before the ticket had arrived (J1 failed once on it); the key now waits for the ticket, in the right mode (browser case J1b).

## Slice S41 (attachments)

- `UploadQueue` with `addImmediately` fits a reply box: validation, progress, Retry, focus after a removal and drag and drop came with it. A file that is already on the server (it came back with the draft) is a row with `completed`.
- Answered (R1): an empty `UploadQueue` is compact. The reply box still opens it with "Attach files": most replies have no file.
- Answered (R1): a picture of the application's own server is `Html.img` in a layout (AI.md). In a `Layout.row`: directly in a `Layout.stack` a 48 px picture is stretched to the width of the message, which the line in AI.md does not say.
- Answered (R1): `File.Inline`. A picture, a PDF or a text opens in the tab; the link still saves the file.
- `App.Upload` did what COMMON 1.8 asks (key over the parts, 413, 415, one transaction) with no code in the application.

## Slice S42 (language, dark, density, narrow)

Found by opening 47 routes in both languages at 390 and 1280 px and comparing the texts:

- Codes shown raw in both languages: audit actions, entities and field names, the ticket's History tab, permissions, automation events, ticket types, channels in the volume report, plans in two filters, the status in search hits and on the print page, and the filter of a saved view. They have names now (`Copy/Names.elm`); a saved view describes its filter with `Rule.describe`.
- The five system views were English in Norwegian. They follow the language, and a link with the other language's name still opens (`Saved.localAddress`).
- The print page's Retry did nothing.
- The status control read "Open → Open": `StateMachine` already draws the target after the label, so the label must be a verb. The doc page only says "the text of its button". KLAR DOCS (minor).
- Answered (R1): the transition buttons of `StateMachine` wrap, so the verb is "Sett på vent" / "Set pending" again.
- Answered (R1): `Form.stepBody` spaces its fields itself.
- `Rule.describe`, `Dict`-driven names and one test per list made the sweep cheap. Dark mode and the three densities gave no findings.

## Slice S43 (speed and hardening)

- What the full seed showed that 3 000 tickets did not: the last page of the tickets took 868 ms, the last page of the organisations 1 126 ms, the volume report over two years 2 850 ms, and the dashboard of "my queues" 2 s. Now 5, 19 and 178 ms, and 0.5 to 0.9 s with sign-in. The causes were four: joins and counted columns worked out for rows the page skips; `GROUP BY` over the table instead of a covering index; a function around the column (`substr(created_at,1,10)>=?`), which no index answers; and `queue_id IN (...)` with nearly every queue in it, which SQLite takes for a narrow filter.
- Answered (R1): `klar.List` takes `Joins`, read for the rows of the page only (`listTickets`). The page of ids over a light `From` written here is gone.
- The dashboard was measured with "all tickets" first and looked fast, while the default scope was three to ten times slower. Measure what the page asks for: `perf.mjs --requests` prints it.
- A list search asked twice for every word. The app called `ServerList.refresh` on every address change, its own `replaceUrl` included. The documentation of `ServerList` names this mistake exactly ("Opening the page is not every address change"); it was missed because everything still looked right. `Load.addressChanged` and `ListAddress.opened` are the two entries now, and `perf.mjs` counts the requests.
- The size of `main.js` (6.7 MB) is over COMMON's budget of 3.5 MB in every application. Nothing in this one brings it near: the client's own code is a small part.
- klar-go covers the origin check, the body limits and the sweep of stored idempotency answers, so nothing was written here. Serving embedded files took one line (`fs.FS`).

## Slice S44 (measure against the bar)

- Walking the tour in one sitting found what the tests of the parts had not: beside the chip "Breached 1 d 8 h ago" the Due column said "16 d 4 h late". The chip counted from the server's time, the column from the browser's. A wrong clock on one machine would do the same to a real desk, and "Snooze for a day" would ask for the wrong day. The session now carries `servedAt` and `Settings.withNow` gets the server's time.
- docs: `Settings.withNow` could say that an application with times from a server should give it the server's time, with the three lines that do it.
- Gaps that are still worked around: see the end of R1.
- What the application does not do: customers do not sign in, mail is not sent or read. (The first administrator without `--demo`: slice X4.)

## Slice X2 (customer survey)

- `Klar.Radio`, `Klar.StatusPage` (with `id` and `Klar.focus` for the thanks) and `Klar.CopyField` covered the page and the link. `CopyField` needs one port of the application, the third one here (`src/Ports.elm`, one line in `public/boot.js`).
- klar-go: `klar.Anyone` fits a change by a stranger exactly. The audit row of a stranger has an empty name; the client shows "Customer".
- A page outside the shell needs its own language: `Settings.withLocale` on a copy of the settings was one line.

## Slice X1 (import of customers)

- `Klar.FileDrop` with `rawFiles`, `Http.filePart` and a client `Table` with `rowTone` made the page without a workaround. The plan named `UploadQueue`; one file that is checked and thrown away needs no queue, so `FileDrop` was the simpler choice.
- docs: in the address of a `ServerList` the direction is a minus sign (`sort=-created`); a link written with `dir=desc`, as klar-go's own API reads it, is ignored in silence. The two spellings are easy to mix up.
- klar-go: `Upload` and `Parts` were enough for the file. There is no CSV reader beside the CSV writer; delimiter, byte order mark, heading aliases and the export's apostrophe are 60 lines of the application, and the next application with an import will write them again.

## Slice X3 (shift plan)

- `Klar.TimeGrid` did the hard parts without help: resources as columns, moving and resizing by keyboard and pointer, the pending draft, the zone. `Klar.Calendar` and `Table.unpaged` beside it needed nothing special.
- `TimeGrid.init` starts on a week, and with `resources` a week is a very wide grid. The quick path's example uses resources and never mentions `setSpan day`; the first version here showed the wrong day because of it.
- `Layout.width` on a child of a `stack` becomes its height: `Layout.stack [] [ Layout.stack [ Layout.width 320 ] [ field ] ]` leaves 320 pixels of empty page under the field. It has to sit in a `Layout.row`. `Layout.container [ Layout.maxWidth 320 ]` centres instead, so a narrow control at the start of a stack has no obvious layout.
- Answered (R1): a wall-clock time of a date as a moment is `DateTimePicker.toPosix`; the `wallClock` written here is gone.
- `Klar.Format` has no date with its weekday; a plan needs one. Put together here from `Locale.weekdayLong` and `Format.dateLong`.

## Slice X4 (a desk without demo data)

- Nothing in the ten plans says how a real installation gets its first user, and klar-go has no word for it. The command, the password on standard input and the guard against `--demo` are 60 lines here (`server/desk_start.go`) that every application needs. A `klar.FirstUser` or a recipe in `doc.go` would give them to all.
- `Chart.gauge` with `0 / 0` and `emptyText` is the right answer for "nothing measured", and the document says it well. `Stat.decimal` writes a dash for it too, but keeps the unit ("– %"), so the SLA report writes `Stat.value "-"` by hand.
- The same form for new and existing took one `Maybe` less than feared: `Form.Spec` did not care where its first values came from.
- At 390 px the bullet of `Form.summary` stands beside the second line when a message wraps.
- A form that must be empty after a save (a password) has no word for it. `Form.finish` makes the saved values the baseline, `set ""` afterwards leaves the touched required field in error, and `revert` clears that together with the success text, which its document does not say. The page keeps its own `changed : Bool` and `Alert` (`Page/Password.elm`, X5).
- X6: `Table.actions` has no width of its own: with two small buttons a row the second was cut off at 1280 px until the column got `Table.width 220`, and the document of `actions` does not mention it.
- SQLite plans a prepared statement again for each new value when a bare `?` meets a table with partial indexes or a join; `=+?` stops it. A walk over many rows with klar-go pays five times the price without knowing. Worth a line in `doc.go`; so is `PRAGMA cache_size` for bulk work (the default 2 MiB).

## Slice R1 (the improved library, 25 Dec 2026)

Lost or wrongly sent text, all in the reply box, each with a browser case in `browser-drafts.test.mjs`:

- `Ctrl+Enter` was a shortcut of the page. At 390 px, where the inbox shows its list, it sent the stored draft of a ticket whose reply box was not on the screen (this was the red C14: the draft of J20 went out instead of the typed text). It also sent from the search field of the queue. It is a key of the editor now.
- Another ticket opened within 2 s of the last keystroke threw the text away. It is saved as a draft at once.
- A send that was refused stopped the timer of the draft: the text was in the box and nowhere else. The timer starts again, and a refusal that arrives after another ticket was opened saves the text as a draft.
- At 390 px `r` and `n` put the focus in a box that was hidden, and Escape left the ticket on the screen. `WorkQueue.focusDetail` and `focusSelected` do both.

The same action twice, `browser-twice.test.mjs`:

- A page that was opened again counted its writes from zero, so it sent an idempotency key it had used before, and the server refused it ("This Idempotency-Key was used for a different request."): the assistant on a second ticket, a second new customer from the new-ticket form, a password for a second user, a draft or a file on a ticket opened again, and a merge after a change of a macro. The counters go on now. klar-go was right to refuse; the lesson is that a key made of a counter needs a counter that nothing resets.
- Sharing a view took its pin away.

Also: the toast of a bulk change said "changed" and "Undo" in Norwegian; a bulk preview with an unreadable filter answered 500 and is a 422; `Shift+.` (approve all) did not work on a Norwegian keyboard; missing values are written "–" everywhere, as the library writes them.

What the application still does by hand:

- KLAR GAP (minor): `Calendar` picks one day or a range. The set of holidays (`Page/Sla/Calendar.elm`) is built by clearing the value after each pick and drawing the days with `Calendar.dot`; a chosen day is not announced as selected.
- KLAR-GO GAP: `schema_migrations` without a name column is not adopted (see K1).

## Two testers in all roles (25 Dec 2026)

30 findings, `helpdesk-1-1` to `1-12` and `2-1` to `2-18`; browser cases in `browser-qa.test.mjs`, server cases in `assignees_test.go`, `help_test.go` and the tests of each area. What caused more than one of them:

- The client drew what the role could be refused. The server's `allowed` answers for every action now, with a sentence, and the client shows that sentence. A permission is never shown by its code: `Names.permission`.
- The list of people was the list of accounts. "Who can have a ticket in this queue" is one function on the server and one list in the answer.
- A property was disabled while it was saved, so the browser took the focus away. The fields stay open; what is chosen meanwhile goes in the next save (`Page/Ticket/Properties.elm`). An undo must put its values in the fields first, or the answer takes the old ones for a later choice (P1 found that).
- Codes on the screen came from places that showed what the server sent. The words of a change are made in one module, `Trail.elm`, for History, the audit log, the run log and the dry run.
- The automations ran before the tags of the form were written, and the form's list then replaced theirs.

Left as they are:

- "The heading is repeated" on a page for something that does not exist (2-18): the second one is the live region of `RemoteView`, one pixel wide, which reads the failure out. It is in `innerText`, not on the screen.
- Rows of the seed that say "Ticket updated" without a change have nothing to tell; History shows the action alone.

Library:

- Answered (`e548911e`): `UploadQueue.addImmediately` kept the accepted files of a batch with one refused file in staging. They are added now, and the refused file stays with its reason. `Attach.blocker` still asks `UploadQueue.files`, which is empty in that mode.
- KLAR-GO GAP: the 403 of `Permission` names the permission by its code and in English only ("Your role may not do this. It needs view.save."). `Api.permissionInWords` puts the name in its place.

## A fresh tester (25 Dec 2026)

Seven findings, `helpdesk-f1-1` to `f1-7`, all real; browser cases at the end of `browser-qa.test.mjs` (`f1-6` in `browser-shifts.test.mjs`), `WantedTest.elm`, and server cases in `history_test.go`, `tickets_test.go` and `shifts_test.go`.

- A save sends all fields of the ticket, so "write mine on top" must know what the person saw. `Wanted.onTop` compares three versions and moves only the fields (and the single tags) the person changed. Undo had the same fault and uses the same function; the followers had it too (`from`). An Undo toast goes away with its ticket.
- What a message does to the ticket (status, whom it waits for, assignee, contact reason) is in the audit row of the message. The same was missing for the customer's answer, the rules' and the demo's replies, and macros.
- A button that goes away when it is pressed must say where the focus goes. Found and closed in the article, macros, saved views, the order of rules and SLA plans, SLA conflicts, periods and holidays, a reactivated user and an unlinked problem.
- An unfinished condition is left out of both the text and the count (`settled` in `Page/Automation.elm`).
- "Send and solve" without a contact reason said only "Some fields need attention."; the reply box shows the server's sentence.
- The days of a chart are written by `Format.dateShort` ("10. nov."), as in the shift plan.

Library:

- KLAR GAP: `Splitter` sets its ids with `Html.Attributes.id`. When a page draws something else in its place (here: a list on a phone), Elm uses the elements again and leaves `id=""` on them, which counts as a duplicate id. `Page/Kb.elm` keys the two arrangements. `Internal.idAttr` exists for this.

## A second fresh tester (25 Dec 2026)

Six findings, `helpdesk-f2-1` to `f2-6`, all real; five fixed here and `f2-3` reported to the library. Browser cases at the end of `browser-qa.test.mjs`, `HeldTest.elm`, and server cases in `inbox_test.go`, `merge_test.go` and `problems_test.go`.

- A newer version of the open ticket is not a change by the reader. `Page/Inbox/Own.elm` reads from the message that brought it what the reader did; a live update brings only what others did, and an answer to a save can bring both. Only the reader's part moves the queue on and has a toast with Undo.
- The open ticket never leaves the list by itself (`Page/Inbox/Held.elm`): a list answer without it puts its row back and the pane says why. The row goes when another ticket is chosen.
- The same fault stood in the reply box: closing or merging a ticket took the box away from somebody who was writing in it, and the next letters were shortcuts. A box in use stays (`Page/Ticket/ReplyBox.elm`), with Send disabled and the reason under it.
- Also found: a ticket the reader's own change took out of a saved view or "Breaching soon" stayed until the next poll, as the snoozed one did, since only the server knows those lists. They are asked again at once (`AfterMine`). "Take next" while Mine is open shows the new ticket without waiting for the poll. A key that is refused says the server's reason, not "Some fields need attention.".
- The question of a conflict has the focus on all three pages that ask it (organisation, customer, article).
- An overlay that is only in the list while it is open cannot know what opened it. The drawers of the audit log and the automation runs are always in it.
- What a rule was told to write has one text; only the lines the app writes itself have two.

Library:

- Answered (`52881cf7`), was a gap: a toast lay on the open list of a `Select`. The list lies above the toasts now, seen at 1280 and 390 px in both languages with every option free. What it was: at 1280 x 800 the toast of a save covered the last options and the foot of the list of Tags and Followers on the ticket page, which stays open so that several can be chosen; each choice brought the toast back for 15 s.

## A third fresh tester (25 Dec 2026)

Three new findings, `helpdesk-f3-1` to `f3-3`, and `f2-3` once more. `f3-1` and `f3-2` are fixed here (browser cases at the end of `browser-qa.test.mjs`, `AutomationWireTest.elm`, `TestMatchCountWithoutConditions`); `f2-3` and `f3-3` are the library's.

- A rule without conditions was "Every open ticket" in the wizard and in the list, and "All rows" in the review step. It has no filter: a solved ticket starts it, and so does a closed one that gets a rating. All three places say "Every ticket" (`Automations.sentence`), and the text beside the count and the dry run says that closed tickets are left out unless the status must be Closed.
- The colour of a tag was a tone of the theme, and `Theme.Info` follows the brand, which is purple. A tag has a dot now (`Tag.color`) in the same colour as in the list of colours. No other text in the application names the colour of a tone.

Library:

- `f2-3` was seen again then; it is answered since, see the section above.
- Answered (`0ffd002b`), was a minor gap: the Norwegian `RuleBuilder` says "betingelse" now ("Betingelse", "Felt, betingelse 1"). What it was: in Norwegian `RuleBuilder` called a condition "regel" ("0 regler", "+ Regel", "Felt, regel 1"), in English "condition". In a page where the whole is a rule and the step is called "Betingelser", one word means two things. The words are in `Klar/RuleBuilder/Texts.elm`, and there is no attribute to change them.

## The closing test (26 Dec 2026)

Five findings, `helpdesk-g1-1` to `g1-5`, all real and all fixed. Browser cases at the end of `browser-qa.test.mjs`; server cases `TestRulePreviewLeavesOutHiddenTickets`, `TestAnyCountsClosedWhenAsked`, `TestAuditSaysWhatChanged` and `TestAuditHasBulkChanges`; `TrailTest.elm`. `TestRestrictedQueueNeverLeaks` asks the two previews too.

- A preview is a read, also when it is sent as a POST. The match count and the dry run of a rule go through `visibleTickets` now. A saved rule still works for the whole desk, so it can act on more tickets than its author counted; the page does not say so, since that would tell that there is a queue the reader does not know of.
- The same leak stood in four smaller places: the number of runs and the last run of a rule counted tickets the reader may not see (a rule on a word in the subject was a way to ask), the dry run and the run log named a restricted queue that a rule moves tickets to or from, and the audit log had the rows, with the name, of a queue that is hidden from the reader.
- The audit row of a person says what was changed: "User deactivated" and "User reactivated" are actions of their own, and name, role, availability, capacity and queues are changes with both sides. The same was missing for a queue (restricted, members added and removed), a tag, a contact reason, a macro, a shared view, a shift and a profile. The text and the actions of a macro, the filter of a view and the signature of a profile are not in the changes. The CSV file has a column `changes`.
- A bulk change was never in the audit log: its row is about ticket 0, and the condition that hides restricted tickets hid it from everybody.
- A row that nobody signed in for is a customer's only when it is a rating. A row about no single record shows no number.
- "Any" and "All" count the same for one condition. The time rules of the engine choose their tickets with the same SQL (`candidateWhere`), so a time rule with "Any" that asks for the status Closed now also acts on closed tickets, as one with "All" did before.

## The closing test, second round (26 Dec 2026)

Four findings, `helpdesk-g2-1` to `g2-4`, all real and all fixed. Browser cases at the end of `browser-qa.test.mjs`; server cases `TestMacroOfRestrictedQueueIsHidden`, `TestAssistWithoutHiddenMacro` and `TestSlaPlanWithHiddenQueue`; `TrailTest.elm` and `AutomationWireTest.elm`. `TestRestrictedQueueNeverLeaks` looks for the name of the queue too now, not only for its ticket.

- A macro of a restricted queue is hidden where macros are read (`Ctx.macros`), so every route that names one answers 404: the editor, delete, a reply, a bulk change, the incidents of a problem. The assistant proposes no reply when its usual macro is hidden. Rows about such a macro are left out of the audit log; when the macro is deleted its rows are shown again, with the name of the macro and not of the queue, since nothing says then whose it was. The name of a macro is unique, so a person who tries the name of a hidden one is told that it is taken.
- What a person may not see stays where somebody else put it: a rule or an SLA plan with a restricted queue can be edited and keeps it, as "Restricted queue" among the choices. It cannot be chosen anew (422, as for a queue that does not exist), and a dry run does not show the text of a hidden macro.
- The number of a queue also stood in the filter of a shared view, on Saved views and as a chip on Tickets. An id that is not in a list counts as hidden only after the server has answered that list.
- An agent has only the active macros of the own queues in the list, so a rule showed the number of any other macro. It says "a macro that is not in your list", which is true of all of them.
- The audit log says a plan's queue and subscription, its targets and the business hours with the words of their own pages. The targets had the same fault ("urgent.firstResponse: 60 → 90"). The stored rows and the CSV file keep the codes, so old rows read right too. The client makes one of "1 tickets", for every summary that is only counts.
- The Norwegian word is "begrenset" everywhere. The server said "skjermet" in the audit log, in a run of a rule and in a clash of shifts.

## The shared core of the server and the client (27 December 2026)

The preferences moved to klar-go, and the `Idempotency-Key`s and the reading of answers to `Klar.Api`. The entries above that tell of keys made by a
page or by a counter tell what was so then.

What the app did wrong before, and does right now:

- **Somebody else in the same tab met what the one before had left**: lists, drafts and answers still on their way. Another person starts from an empty
  model, and an answer of another session is dropped. A 401 of a session that has ended does not end the next one, and a late answer to a sign-out only
  settles its key (`browser-persons.test.mjs`).
- **A late answer of the customer or organisation list wrote its address over the page that was open.** The address is written only while the list is
  the page (`Answer.elm`).
- **A press that sets a state could be answered as an older one.** Snooze (answer lost), woken by a colleague, Snooze again: the same key and the old
  answer. Such presses use `Api.writeAnew`; what adds something, or carries a version, uses `Api.write`, and a form that is opened again takes new keys.

- **A reply was sent twice when the answer to the first press was lost.** The ticket is read again every ten seconds, the reply said it had seen
  the newest message, and that was now the reply itself: another body, so another key. The composer keeps what the first press had seen
  until the server has answered or the text is changed (`against` in `Page/Ticket/Composer.elm`, `tests/SentOnceTest.elm`,
  `browser-twice.test.mjs`). The draft that was kept in between is thrown away after such a send.
- **A press that was repeated because its answer was lost was a second change**: two rows in the audit log, two lines in the ticket's history and a raised
  version, so a colleague's open edit was refused for nothing. A handler behind `Api.writeAnew` looks first whether things are so already, and
  answers with them as they are (`Ctx.asItIs` in `server/server.go`, `server/pressed_twice_test.go`). Asking again for a survey link that is there
  writes no row either. "Solve incidents" with none left says so.
- Opening a dialog took the keys of the page's own writes (archive a tag or a topic, a saved view) away. Those keep keys of their own (`Api.behind`).

- **A notification whose dismissal failed stayed away** when the list could not be read again either. It is back at once, and the toast says that the
  notifications were not changed, or, without an answer, that it is not certain (`Live.unmarked`, `tests/LiveTest.elm`).
- **A save answered after its form was left** marked the next form of the same kind as saved and left it, so what was typed there was lost without a
  question. An answer to a page that was left is dropped now (`Main.isOfForm`,
  `browser-persons.test.mjs`).
- **A sign-out that failed looked like one that was done**, while the session lived on. The page stays and says that the person is still signed in
  (`browser-persons.test.mjs`). That, a failed demo switch and choices that were not saved were shown on the settings page only; elsewhere a toast says it.
- A rule whose switch failed for any reason was said to be changed by somebody else. Only a conflict says so (`browser-automations.test.mjs`).
- **Somebody who never chose a language got that of the one before** at the same machine, and the look too. They get the browser's
  (`Types.withPreferences`).
- The link of a survey holds a token, and the answer that made it was stored for a repeat. It is not any more (`NoReplay`).

What the port met:

- Some 409s of this server have a field for the program and not for a person: `merged` has `mergedInto` with a number, `problemUnsolved` has
  `solveAnyway`. `Klar.Api` explained every refusal by the texts of its fields, so the page would have said "9". It does so only for a 422 now, and
  the app's own `Api.conflictInFull` is gone.
- Without an answer the page explains it in the library's words ("The server could not be reached.").
