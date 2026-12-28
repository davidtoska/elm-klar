# Pulse: findings

Written by the orchestrator of track B run B3 from lane L6's report (the lane could not write
this file itself).

## Library friction

1. `ServerList`'s request has no fixed wire format. Pulse takes `offset`, `limit`, `q`, `sort`,
   `dir` and a `rule` holding the JSON of `Rule.encode (Rule.settled ...)`. Every app writes its
   own JSON-rule-to-SQL translation; a Go reference for the rule format would help.
2. The server refuses operators a field does not offer (`inPeriod`, and `gt` on text). The Elm
   side should limit them with `Rule.withOperators`.
3. Counting 1 000 000 rows on every page costs too much: the server keeps a 30 s count cache
   keyed by the filter, so it can always send a total.

## Application notes

- Sorting the log explorer by an unindexed column (duration, status, host) over 1 000 000 rows
  takes about 4.8 s. Add indexes or offer sorting only on indexed columns (S2).
- Seeding 1 000 000 log lines plus 80 640 metric samples took 223 s on a heavily loaded machine
  (target: under a minute). Next: `PRAGMA synchronous=OFF` during the seed, bigger batches, and
  indexes built after the bulk load.
- Measured on the full seed: first page 0.29 s, offset 900 000 0.10 s, filtered at offset 20 000
  0.11 s.

## Slice S2 (lane L6, run B4)

4. `Klar.Chart` has no time axis: `line` takes `categories` (strings) or `dates`
   (`Date.Date`, whole days). Five-minute samples over 1 h to 7 d are drawn as categories
   (`HH:MM`, or `DD. HH:MM` beyond two days) with `Chart.maxLabels 8`; the gaps between
   samples are not to scale. A `Chart.times : List Time.Posix -> Attribute msg` is wanted.
5. `Settings.encodePreferences` writes `mode` and the density `normal`; the S1 server took
   `theme` and only `comfortable`/`compact`, so PUT /preferences with the Klar body was a 422.
   The server now takes both shapes. The wire format of preferences could be in the docs of
   `Klar.Settings` next to a server example.
6. klar-lint reports `Drawer.open ""` (opener without id), while the `Klar.Drawer` docs say a
   drawer opened from `Table.onRowClick` must pass `""`. Marked `klar-lint: verified` in
   `Page/Logs.elm`; the lint rule should accept a drawer opened from a row click.
7. elm/time has no RFC 3339 parser and `Klar.Timeline.event` needs a `Time.Posix`; the app
   carries its own (`Session.parseTime`). A `Klar.Date`/`Settings` helper would save every app
   this.
8. Restricting sorting to indexed columns needs `Table.unsortable` on each other column of the
   ServerList table; there is no list-level "sortable columns" setting.

## Application notes (S2)

- Sorts by host, status and duration are now refused (422 on `sort`) instead of scanning a
  million rows; the table marks those columns `unsortable`.
- Seed: `PRAGMA synchronous=OFF` for the seed, 500 log rows and 1 000 samples per insert, log
  indexes dropped and rebuilt inside the seed transaction. The full seed was not re-timed in
  this slice (the machine was shared); the Go tests use a 200 to 5 000 line seed.

## Slice S2 reconciliation (runs B6-B8)

The screens of B4 (and with them entries 4, 6 and 8) are removed by S2; the entries stay
open until S8 (metrics chart) and S10 (log explorer) meet them again. Entry 5 is settled:
`PUT /preferences` now takes only the `Settings.encodePreferences` body.

9. No new library shortfall in S2: the client is sign-in and a placeholder only.
10. Go's `url.ParseQuery` drops a whole parameter that holds a bare `;`, so a test that sends
    `sort=id;DROP TABLE users` never reaches the sort check (it answered 200 with the default
    sort). The injection test now sends `%3B`, which reaches the server and is a 422. A note for
    every Go app's list tests, not a Klar matter.
11. `TestEveryRouteIsHit` counts registrations on the mux by text; `mux.Handler(r)` (the 404
    probe in `http.go`) matched `mux.Handle`. The test now counts `mux.Handle(` and
    `mux.HandleFunc(`.
12. The B3 helper `likePattern` lived in the removed `logs.go`; `rule.go` (kept as is from
    `rules.go`) still needs it, so it is defined next to `escapeLike` in `rule.go`.
13. Load: in runs B6 and B7 the Go test binary did not finish on an overloaded machine. On a
    quiet machine the first `go vet` (SQLite compile) took 2 min 19 s, the test compile 3 min,
    and the 23 tests 3.5 to 15 s.

## Slice S3 (catalogue on the server, run B8)

1. `rule.go` changed from "kept untouched": `validate` now returns a bilingual `ruleProblem`, groups may
   nest 3 deep (plan 5.3; B3 allowed 8), and a `ruleField.exists` makes `tag` an `EXISTS` over a side table
   (`tag is not pci` means no pci tag). `Ctx.ruleFilter` is the one place a list reads `rule=`.
2. `list.go` has `orderBy` and `condition` so the CSV export shares every parameter with the list.
3. A handler that writes its own body (CSV) returns `rawDone{}`; `serve` then writes nothing more.
4. `TestEveryRouteIsHit` and the permission walk fill `{key}` with `payments` (`walkPath`).
5. Cycle refusal is code `wouldCycle`, status 422, problem on field `dependsOn`; an unknown, repeated or
   self dependency is on `dependsOn.<n>.key`. S4's form must map both.
6. No library shortfall found in S3 (server only).

## Slice S4 (client shell, run B9)

1. Filters are one `rule=` JSON parameter (D4), so `Api.listUrl` writes no named filter parameter; the shared kit's C4 helper must take the address fragment (`rule=`) as an argument.
2. `/` redirects to `/services` until S8 builds the overview; `/services/new` and `/services/:key/edit` are known addresses (Planned, permission `service.edit`) without a screen: a permitted person sees Not found until S5. The New service button (service.edit only) points at `/services/new`.
3. The small seed has 15 services, so C4's "page 2" cannot be shown on /services; it is checked when a list with more than 25 rows exists (deploys, S10 logs).
4. The shell has no user menu with "Switch demo user" yet (COMMON 1.5): Sign out and in is the way to change person; C8 does that.
5. Answered gap (see "Improved library"): the CSV link is a plain `a[download]` (Link.external takes absolute addresses only; not verified).

## Slice S4 repair and S5 start (run B12)

1. The browser file opened addresses with `page.navigate`, which waits for the exact href; Pulse rewrites `/services` (its list query) and a service (its tab), so C3, C4, C15 and the palette timed out. The file now loads an address and waits for the new document (`open`, the Console pattern); no app change was needed.
2. The filter bar's editor controls are `<bar>-draft-n<node>-field`, `-op` and `-v0` (the value of a choice field); C4 finds them by those suffixes inside the editor dialog. The ids are not in `ai/modules/Klar.FilterBar.md`: a test that drives the bar has to guess them (answered: the page documents them now).
3. `Api.Failure` carries `current` (the record sent with a 409 `conflict`), so the service form can open `Klar.ConflictResolver` with base (as loaded), yours (the form) and theirs (`current`). Lists and tags are compared as comma-joined text, since the resolver takes `Maybe String` per field.
4. Answered gap (see "Improved library"): `Klar.Select` had no way to read the id of an `Option` (no `optionValue`), so filtering a list of options (a service may not depend on itself) keeps the raw pairs and builds options last.
5. `/services/new` and `/services/:key/edit` are routes now (`Route.ServiceNew`, `Route.ServiceEdit`), no longer Planned. Main.elm is at 599 lines: the next page must first move code out of Main (for example the page dispatch into a `Pages` module).
6. The page dispatch moved from Main into `Pages.elm` (page type, messages, open by route, address changes, view, `isDirty`); Main is 592 lines with the leave guard. A new page now adds lines to Pages, not Main.
7. LeaveGuard is wired as its docs describe for an AppShell: `onUrlRequest` is Main's `LinkClicked` (asks `LeaveGuard.request`, then `AppShell.follow`), the address the shell reports goes to `LeaveGuard.onUrlChange Route.parse`, and a page's own `Go` asks too. The target is the `Route`, so a query change on the same page is `SamePage`. The dirty flag is set in the page step from `Form.isDirty`. Browser case C5b checks Stay and Leave.

## Slice S8 (run B14)

1. `Chart.byTime` / `Chart.times` exist now, so gap G2 (a time axis finer than a day) needs no `categories` fallback: `Ui.Signals.data` hands the server's bucket starts to `byTime`. `Chart.referenceLine` and `Chart.annotations` also exist (G3, G5 could use them; the latency chart uses a combo with deploys as bars, as the plan says).
2. Answered: the table has every point now. The hidden data table of a chart lists at most 120 rows (7 d hourly has 168 points; the table shows 120). The plan's J1 asked for 168; the browser case asserts 120 or more in the table and 168 points from the API.
3. `Klar.SegmentedControl` has no `settings` attribute (every other control takes one): the range bar's three segmented controls ignore density and locale-dependent text sizing. The options are radios with labels; a test clicks the label.
4. A frozen server clock (`--clock`) shows as mode `frozen` in `GET /api/simulator`; the page offers "Advance one minute" only then.
5. Main.elm is 617 lines (was 592): the Live poll, its mark and the page timers added 25. The next slice should move the session functions (`enter`, `signedOut`, `endSession`, `remember`) into a `Session.elm` before it adds to Main.


## Slice S8 rest and S9 (run B16)

1. Main.elm is 599 lines again: the start-up settings (language, preferences from the flags) moved into `Clock.initialSettings`. The session functions are still in Main; the next page should move them to `Session.elm` before adding to Main.
2. `Chart.onSelect` gives the index of a point, not its time: `Ui.Signals.pickedAt` maps it through the bucket starts of the query.
3. `Alert.stale` is tested in the browser (J1 stale): blocking `*metrics/query*` after the first draw shows "Some data is out of date", keeps the 60 old points, and Try again after unblocking removes the notice.
4. C4 (list filter) asserted that the request carries `rule=` right after the address changed, before the request had finished; the case now waits for that request. It failed once in a whole-file run and never alone.
5. S9: a rule on `host` has up to 140 choices; the filter bar sends the host name and the server maps it to an id per request (there is no host index; the capped scan keeps it cheap enough).
6. S9: `rowInserter` (seed_telemetry.go) takes a `DB` now so the tick can write lines in a step transaction.

## Slice S10 (run B17)

1. The page keeps its own time window (`model.window`) and gives it to `Api.Logs.linesPath`, the histogram and the CSV link. `ServerList.Request.params` is not a safe source for it: after the typed search changed, the request had no `since`/`until` and the server answered 422 ("Rows 1-100 could not be loaded").
2. A scrolling `ServerList` asks for blocks only after the scroll settles, and only for the blocks under the viewport. A programmatic jump to the bottom asks for the last block (offset 500 of 600) and never for blocks 2-5; a test that wants "the third block" sets `scrollTop` to about 42% of `scrollHeight` and waits for `offset=200`. Scrolling in small steps does not help either (the debounce restarts). Worth one sentence in the ServerList doc.
3. The table's virtual list renders spacer rows in `tbody`, so "every row contains X" is false; test the match count and one visible row instead. The row opens on a real click in a cell (`onRowClick`), not on `tr.click()`.
4. The capped answer ("Searched the newest 250 000 lines") cannot be reached with the small seed (600 lines). It is covered by elm-test (decoder, text) and the Go cap tests (`TestLogs...` over the cap in `logs_test.go`); a browser case needs a server with the full seed.
5. No page-check helper exists in `scripts/lib/browser.mjs`; `browser-logs.test.mjs` has a local `checkPage` (one h1 and one main, named controls, no duplicate ids, no sideways scroll). It would be worth lifting into `apps/testkit` (the orchestrator's).

## Slice S11 (run B18)

1. S3's seeded `service_status` placeholders are gone: the `alerts` seed area replays the evaluator and derives the statuses, so the small seed has one outage (`shipping`), one degraded (`image-proxy`) and two in maintenance (`legacy-batch`, `task-queue`, through the active silence that is on the status page). `TestServiceSeed` asked for two of every status; it now asks for one outage and one degraded (the plan's "two of every status" needs a second scripted fault that fires a warning and a critical rule, which would change the five-fault script).
2. `Rule.encode` writes `"not": false` on every group; `rule.go`'s `ruleNode` has `omitempty` on `Not`, which is fine for reading, but the seed writes the explicit form (`seed_alerts.go`) so a rule the client loads decodes the way the client's own encoder writes it. Not checked in the browser yet: the rule editor is S13.
3. `ruleNode.eval` counts a group with no complete condition as true (an empty rule holds). A saved rule therefore must have at least one complete condition in its scope and its condition; `checkRuleJSON` refuses the rest with a message on `scope` or `condition`. A scope that matches no service now is refused too, so "Rule saved, never evaluates" cannot happen by typing a service key wrongly. That did not hold for "is not": a mistyped key excluded nothing and was saved. Since 26 Dec the server refuses a service, team or tag that does not exist, and the form offers them by name (g1-1).
4. The viewer has no `alert.read` (plan 2): every alert route is 403 for the viewer, so a screen of S13 must hide the Alerts entry for that role.
5. `TestEveryRouteIsHit` walks `{id}` as 1: `POST /alerts/{id}/ack` and `POST /silences/{id}/end` need an alert event and a silence with id 1 in the small seed (both exist because the replay fires `shipping`/`image-proxy` and the first silence is the ended "Catalog reindex").
6. Going from firing to silenced writes one event out of firing (the plan says "no event that pages"; this one pages nobody, and without it the alert would stay firing in the history while the screen says silenced). A pair that starts under a silence writes none.
7. In S11 the evaluator writes no incident: `alert_events.incident_id` stays NULL until S16, and `POST /alerts/{id}/ack` marks only the event.

K1 (B18, B19): the server runs on klar-go. Tables `klar_sessions`, `klar_idempotency`, `klar_audit` replace `sessions`, `idempotency`, `audit_log` (migration moves the rows). Non-test Go: 9 251 -> 8 659 (B18) -> 8 634 (B19: the lower-case `Ctx` shims `db`, `user`, `r`, `w`, `say`, `fail`, `q`, `notFound`, `decode`, `require`, `audit`, `now` are gone; handlers use `c.DB`, `c.User`, `c.R`, `c.Say`, `c.Fail`, `c.Param`, `c.NotFound`, `c.Decode`, `c.Require`, `c.Audit`, `c.Now`; `Ctx` is `struct{ *klar.Ctx[*User] }` plus the app helper `invalid(map)`).
- C15 (services CSV export) timed out at 20 s in 2 of 3 full runs after K1. Not reproduced: green in 3 of 3 runs on a quiet machine (1.5 s) and green at 1.5 s in a fourth run under 12 busy CPU loops, where a different case (C3) hit `Timed out: Runtime.evaluate` at the 20 s `waitMs`. The export is one `c.All` plus one audit insert; the timeout is the browser harness starving under shared-core load, not the export.
- KLAR-GO GAP: none new. `Ctx.invalid(map)` (many fields at once) has no klar counterpart (`Invalid` takes one field, `Fields` builds several); kept as an app helper. `logs`/`metrics` keep a small `filter` type of their own.

- S13 (B20): `Api.send` with no body sends no content type, and klar-go answers 415 "Send application/json" to `POST /silences/{id}/end`; the client sends `{}`. Not a library fault (Pulse helper), but a bodyless POST is a trap for the next slice. KLAR GAP: none new. The per-row switch inside a `Table.custom` cell worked without stopping row clicks.

- S16 (B21): no new library gap. klar-go audit takes the incident number as an integer and text ids as strings, so the audit gap named in the brief did not appear. Two Pulse traps: a bodyless POST needs {} (415 otherwise); PATCH reads its body as a map to tell absent from null (clear the commander), which Ctx.Decode allows because it only rejects unknown struct fields.

- S17 (17 Dec, seed): the derived incidents exist in the full seed only, because the small seed's tests count 12 incidents and 2 open. A test builds a small database with `incidentHistory` on (6 incidents) and checks the invariants; the full-seed count (about 27 expected) and time were not measured by the lane. No new library gap.

- S18 (B22): no new library gap that needed a workaround. Four traps worth a sentence in the docs: (1) `SavedViews.encode` leaves the lock out, so "save what the list holds" (`ServerList.Step.save`) sends the locked views back as if they were the person's own; the app filters the locked ones before encoding and the server ignores views with a shared key. (2) `Shortcut.subscription` hears only keys pressed while nothing has focus; after a route change the AppShell focuses its content area, so a page's keys must be in the list given to `AppShell.shortcuts` (the Shortcut doc says so; a first version with the page's own subscription never fired). (3) `ServerList.toQueryString` names the typed search `search=`, not `q=`; a hand-written link with `q=` is ignored without a word. (4) `Timeline` takes events newest first and `loadMore` wants a `Remote Bool`, which fits a cursor API (`nextBefore`) well. Page-level `ConfirmDialog` opened from a `StateMachine` button works with `Machine.eventId` as the opener.

- S14 (B23): Answered gap (see "Improved library"), `RuleBuilder` in a narrow column: in a column of about 400 px (the form beside a 340 px preview at a 1024 px window) the value input of a text field ("Service is ...") gets a width of 0, so a click on it lands on the builder's root (`tabindex=-1`) and typing is lost; number values keep their width. Workaround in `Page/AlertRuleForm.elm`: the form keeps 640 px (`Layout.width`) and the preview wraps under it when both do not fit. Asked: a minimum width for the value column, or the row wrapping its value under field and operator.
- S14 (B23): Answered gap (see "Improved library"), text only: the rule builder's words are about rows: an empty builder says "No conditions yet. Every row is included." and the summary "All rows". For a scope of services that is wrong twice: the server refuses an empty scope. Asked: `RuleBuilder.emptyText` / `allText` (or a noun for what the rule counts, also used by `matchCount`). Not worked around.
- S14 (B23): trap, `NumberInput` ignores a Ctrl+A that is not a real keystroke in the browser harness, and `Input.insertText` leaves it unchanged; the browser file selects with `element.select()` and types key events. Not a library fault as far as a person is concerned.
- S14 (B23): `Spec.conditions` takes its fields in the declaration, where the language is not known; the declaration holds English fields without options and the view passes the person's fields (the doc allows it). The problems the builder shows use the view's fields as far as the lane saw.

- S19 (B23): no workaround needed, so no KLAR GAP marker. Notes: (1) `Indicator.id` puts the count in a hidden description, so its text is "N unread"-style, not the bare number; a test reads the digits from `textContent`. (2) `Popover.customTrigger` around `Indicator.count` around `Button.iconOnly` works; the trigger id is `bell-trigger` and keeps `aria-describedby`. (3) `NotificationCenter` has no visible heading of its own; the label is its accessible name. (4) `Spec.step` takes a plain label, so a two-language wizard builds its form per locale (`form l`) and takes `Form.fields` from one of them. (5) the bodyless-POST trap again (escalate, rollback answered 415 until the client sent `{}`). (6) linked alerts on an incident are the firing events, so after a rollback the card still says Firing although `/alerts` no longer lists them; J7 checks `/alerts`.

- S19 carry-overs (B25): (1) trap, `Layout.grid [ columns 3, minColumn 320 ]` with a `columnSpan 2` child stays two columns in a 390 px viewport (main 207 px wide beside a 106 px side column); it does not fall back to one column. The incident page switches to a plain `Layout.stack` below 600 px, read from `Browser.Events.onResize` and `Browser.Dom.getViewport` in `Page.Incident` (no width reaches a page through `Context`). Library request: a grid that stacks a spanned child under `minColumn`, or a viewport width in `Settings`. (2) The linked alerts of an incident are alert events (`to` is always firing); the card now reads `state`, the state of the (rule, service) pair in `alert_states`. (3) `/overview/me` took `onCallNow` from a one-minute window, so "until" showed the end of that window; it now looks 30 days ahead, takes the spans that cover now with their real end and the first later one as `nextShift`.

- S20 (B25): no KLAR GAP marker; the TimeGrid mapping of plan 5.5 worked without the fallback. Notes: (1) an era of `Time.customZone` is the offset *from* its start onward and the list is newest first; the lane's first test zone was written the other way and every midnight was an hour off. `Clock.zone` gives `start = at // 60000` without the doc's minus one, so the minute of a clock change may be drawn with the old offset (not changed in S20). (2) `TimeGrid.Event` has no reader for its id, so filtering the events of a month means filtering the records before `toEvents`. (3) The seed's Payments schedule already has a Friday-evening override for Jonas (11 Dec), so J8 counts override events relative to what is there and uses the form's default times (the next whole hour, four hours) rather than typing a Friday into the `DateTimePicker`. (4) The final schedule answers a span with no user over a gap as well as the gap itself; the grid draws only the gap.

- S21 (B26): the run 39 grid answer was not used: `Page.Incident` keeps `Browser.Events.onResize`, because the narrow layout is not only a stacked grid but the side cards in an `Accordion` (the S19 browser case checks it); a library answer would be a viewport width in `Settings` or a `Layout` that swaps content, not another stacking rule. The `Layout.grid` with `columnSpan 2` still renders on wide screens. Notes: (1) `Chart.heatmap` puts its hidden data table into `innerText`, so a page text search sees 90 cells per row; the browser file reads the component line instead of the page. (2) `SegmentedControl` options are radio inputs inside labels; a browser case clicks the label by its text. (3) A public update needs a component; an incident whose services no component covers answers 422 on `componentIds` and the composer shows that sentence (no component picker yet).

- S22 (B26): no KLAR GAP marker. Notes: (1) the timeline events the system writes (acknowledged, paged, opened, recovered, severity, assign, merge, rollback) are stored in English next to their data; `server/incident_text.go` rewrites them to Bokmål when the request asks for it (notes and public updates are what people wrote and are never touched). (2) Vocabulary: the navigation said "Stanser" for silences and the incident status "Mitigated" was "Dempet", two words for near ideas; silences are now "Dempinger" (plan section 7) and mitigated is "Begrenset". (3) The public status page wrote uptime with a decimal point in Bokmål; it uses a comma now. (4) Main.elm went over 600 lines in S21: the page parts, the signed-out page and the context record moved to `src/Frame.elm`.

- S23 (B26): no KLAR GAP marker. Notes: (1) `ShortcutHelp` closed with Escape gives the focus back to the element that had it, so after `n` then `?` the focus is back in the note field and the next `g l` is typed into it; correct behaviour, but a keys-only journey must leave the field first (the browser file blurs it). (2) `ListItem.listId` sets an id only with `viewRemote`, not with `ListItem.list`; the docs say so, easy to miss. (3) `Card` and `PageHeader` take no `settings` (most components do); the compiler says so at once. (4) A draft across an ended session needs the app to keep the page model while signed out and hand it to the reopened page (`Pages.carryDraft`); a `MarkdownEditor` or `Form` helper to carry a draft would make C13 cheaper in every app.

X1: `Form.addRow` keeps the id of its group (`Form.domId`), so a `Button.id` given to it is ignored: the browser file finds the button by its words. Row field labels read "Team 1, Team" and "Team 2, Team" (the row number is part of the label), which the browser helper `control` matches by prefix.

- X11 (B27): no KLAR GAP marker. Notes: (1) `ServerList.State` carries the row id type, so a list of rows with an int id is `State Int row` (the services list uses String); (2) `Tree` node ids must be unique, so a service reachable two ways needs a path id (`orders/orders-db`); the lazy children of every level are kept by that id in the page model.

- X7 (24 Dec): Answered gap (see "Improved library") in `Page/PostmortemForm.elm`: the `item` name of `Spec.rows` is a String, not a function of the locale, and it is written before every label of the row ("Action item 1, Eier" in Norwegian); worked around with "#". Notes: `MarkdownEditor.sideBySide` stays side by side at 390 px, the default layout follows the width and is right here; the row menu gave its focus back to the row after the dialog without extra work.
- X4 (24 Dec): (1) the contents recipe in `Klar.Markdown` ("headings") scrolls the window; inside `AppShell` the main column scrolls, so it moves nothing. `Klar.focus` on the heading's id does both. (2) `ApprovalFlow` gives its buttons only to a viewer who is one of its approvers; a lead who may decide without being named gets the app's own two buttons. (3) `CommentThread` writes "1 loaded comments". (4) The incident page's side cards fell under the timeline at 1280 px (three columns of at least 320 do not fit beside the navigation); they stand beside it now, and the overview's pairs of charts and lists are one column at 390 px.
- X3 (24 Dec): server only, no KLAR GAP marker. klar-go refuses a POST without a JSON body with 415; an action with no arguments (publish) still has to send `{}`.
- X2 (24 Dec): no KLAR GAP marker; server and seed only, plus one sentence in the incident's chart card.

- X12 client (B30): no KLAR GAP marker left (the burn-rate fields arrived on the server in the same run). Notes: (1) a `Form.select` is a button with a listbox, not a text box (the browser case clicks it, then the option); (2) `Spec.shownWhen` hides the latency threshold until Kind is Latency, and the server key `targetPpm` is used for the percent field so a server problem lands on it; (3) the form is one module (`Page/SloForm.elm`) shared by the list and the detail, answering with an `Event`.

## X8 (24 Dec 2026)

- `Chart.heatmap` with 90 date columns in a narrow card thins its column labels but still cuts each one ("15 ...", "1 O..."), so no date can be read. Wanted: fewer labels before a label is cut. No workaround; the hidden table has the dates.
- `Timeline.compact` puts the description on the title's line and cuts it with an ellipsis. The docs say it "follows" the title, not that text is lost. The public status page used it, and a planned maintenance could not be read. Now an ordinary timeline.
- `Klar.Splitter` needs a fixed height, also under `stackBelow`, where each pane becomes a box of that height that scrolls inside the page. For an editor beside a preview on a page that also must work at 390 px a `Layout.grid` was the better fit.
- `Sortable`, `History`, `InlineEdit` and `MarkdownEditor` worked together from the docs alone; the page compiled at the first try. The one thing to work out was that controls that keep a text of their own must be given the draft's text after an undo (`InlineEdit.setValue`, `MarkdownEditor.setValue`).

## X5 (24 Dec 2026)

- `Klar.WorkQueue` is made for "handle this one, take the next", but the step between is the application's: after the chosen record is gone, `setSelected` chooses the next one without moving the focus, and the focused row has left the page. The docs name only the region as a focus target, so the page focuses that (`Klar.focus "alert-inbox"`) and `j`/`k` work again only after Tab. Wanted: `WorkQueue.next : Ids id -> List record -> ...` or a command that focuses the chosen row.
- `WorkQueue.onKey` needs the focus on the chosen row, so it could not carry `e` here for the same reason; the keys are page shortcuts and only Enter is `onKey`.

## X6 (24 Dec 2026)

- The plan has a third pane for the values and Alt+click to leave one out. The lines would be 500 px wide at 1280, so the values are the first tab of the pane, on screen until a line is opened. Alt+click cannot be found without being told and has no key, so each value has a minus button.
- `Rule.setConditionOn` is what makes a facet pane short: "only this", "is it chosen" (set it again and compare) and "take it away" are one function. It leaves nested groups alone, so a condition that is added by wrapping (`allOf [ rule, extra ]`) is out of its reach; the page adds beside the others instead. A `Rule.and : Rule -> Rule -> Rule` that adds to a plain "all of" would have saved finding that out from a failing test.
- `ServerList` has `setRule` but nothing that sets the typed search, so a plus beside the trace could not write `trace:42` in the search box. The server's rule learned the field instead.

## Z1 (24 Dec 2026)

- A `klar.List` over a join with a big table can be ten times slower than it looks at the small seed: SQLite without `ANALYZE` picked the million-row side first. `CROSS JOIN` fixes the order. Nothing in klar-go warns; an `EXPLAIN QUERY PLAN` helper for lists in `klartest` would let every app test its default lists in a line.
- `c.Page` counts with the whole `From`, so a join that is there for one sort key is paid twice on every request.
- `main.js` is 7.0 MB before gzip and no app of the repository meets the 3.5 MB bar without a minifier.

## X14 (24 Dec 2026)

- `Chart` has no whole-number axis: a count of 1 gets ticks 0.0, 0.2 ... 1.0, and a `valueFormat` without decimals writes 0, 0, 1, 1. The error charts keep the decimals.
- `FilterBar.quick` filters are toggles that combine with each other and with the rest of the rule: "Regressed" beside "Unresolved" asks for both, and pressing "Unresolved" again takes it away. Right for this page, but the first version of the browser test read them as tabs.
- `Text.text` is a bare text node: several in a `Layout.stack` run together on one line. `Text.paragraph` is the one to use; there is no hint in the module page.
- `CodeBlock.highlightLines` with its own label as the head was all the stack trace needed.
- The input of a table's search has no id that can be set or is documented; the browser test finds it by its placeholder.

## X13 (24 Dec 2026)

- `Chart.maxLabels` below the default makes a line chart over times wider than its box: each label's box is as wide as its share of the axis and the last one is centred on the right edge, so at 6 labels on a 1,000 px chart the page scrolls sideways (measured: 1105 of 1038 px). Answered, see "Improved library".
- With the default labels the times of a line chart on a phone read "12:...": no count of labels fits every width.
- `Chart.gauge` with `thresholds` draws each border between two zones as a thin line from the middle of the circle, across the number's area, in light and dark mode. Left as it is.
- `Chart.area` with several series fills each to the axis; `Chart.stacked` is for bars only and is ignored without a word on a line chart. The kind is called "Areas" for that reason.
- `Chart` has eight colours and no way to say "the highest eight of 32": `Explore.chosen` cuts and the page says so under the chart.
- A chart has no place for an action in its head, so "Explore" stands under each panel.
- `Layout.columnSpan` with `columns` and `minColumn` did the whole responsive dashboard grid without a width in the model.

## X15 (24 Dec 2026)

- `Spec.recurrence` with `Form.recurrencePicker` replaced the plan's `Dict` of picker states and `Form.outside`: one `checkFields` in the row's form refuses monthly rules at the row. G13 is half closed: the picker still offers Monthly, Yearly and an end that a rotation cannot have, and there is no attribute to leave them out.
- `Recurrence.toRRule` is the only way to read a rule's frequency and weekdays; `Rotation.periodDays` parses the text it has just had written.
- Order in a `MultiSelect` is the order of picking. The people's order is a `Sortable` under it, fed by `Form.get` and `Form.edit`; this works without a second copy of the list.
- `Spec.rows` takes the row's name as a plain String, so a row is "# 1" in both languages (as in X7).
- The app's own fault, found by this slice's browser test: Idempotency-Keys that begin again at 0 on every page. No test had saved twice from one kind of page without a reload.

## X9 (24 Dec 2026)

- The tail is a `VirtualList`, not the client `Table` the plan names: `reveal` scrolls to the last row, which is what following is, and the rows are one line of text with its source, not columns to sort. `reveal` also makes the row active, so a person who moves in the list with the arrow keys is taken to the bottom by new lines unless they pause; opening a line pauses for them.
- The button into the tail is called "Live tail", not "Live": the top bar already has a "Live" for the connection, and two buttons of one name cannot be told apart by a screen reader.
- A pattern is named by the program, so a chip `pattern is 3` from an address or a saved view has no words until the server is asked. The page asks for the patterns once when the filter names one.

## Z2 (24 Dec 2026)

- `StateMachine` lets an event button ("Acknowledge → Acknowledged") run out of its state's box when the box is narrower than the text, over the neighbour and at 390 px out of the card. The incident page uses plain buttons under 1200 px (answered, see "Improved library").
- `Chart.thresholds` on a gauge: the app now picks one `Chart.tone` from the value instead (answered, see "Improved library").
- `Rule.describe` leaves out a condition whose operator the field does not offer, and an "all of" with nothing left reads "All rows". A silence of one service, stored with `anyOf` on a text field, was therefore described as covering everything. The seed writes `is` now, but a sentence that says the opposite of the rule should at least be visible.
- `SegmentedControl` cuts its labels ("Criti…") in half a form row instead of wrapping; the rule form gives it the whole row.
- `checkPage` in `scripts/lib/browser.mjs` reports the `aria-hidden` openers of `Tree` as unnamed buttons; the roles test gives them a title first.
- The app's own faults, found by going through every address with every role and by checking a database after 30 minutes of simulation: a viewer's service page asked for alert rules (403); the overview's lists stood still beside a tile that moved; 144 seeded alerts fired again without having ended.
- The gaps the plan foresaw (G1 to G14) all have their fallback in the app; none stopped a slice. G13 is half closed (see X15), G2 and G3 are covered by the times and the dashed series of a line chart.
- The Simulator case of `browser-observe` failed once in five runs on 24 Dec: the choice in the second `Select` was not taken. Explained under W1.

## Slice W1 (24 Dec 2026)

- Answered gap (see "Improved library"), a lost click in `Select`: a long list draws only the rows near the view, and its rows are not keyed. When a scroll makes it draw again, the elements stay and their contents move (the element that was "Orders database" becomes "Payments"). If that redraw falls between press and release, mousedown and mouseup are on two elements, the browser sends the click to the listbox, and nothing is chosen. Recorded in the browser: mousedown on Payments, scroll, the redraw 6 ms later, mouseup on Payments, click on `simulator-service-listbox`. 1 of 60 and at least 3 of 150 tries of the test helper's scroll-and-press; 0 of 200 with 200 ms between scroll and press. A person who clicks while the list still rolls can meet it. Wanted: keyed rows, so an element keeps its option.
- `page.click` in `scripts/lib/browser.mjs` scrolls the target into view and presses in the same moment. A wait for the next frames after a scroll that moved something would keep every virtual list out of this.
- `Table.minWidth` on several columns: every column without a `width` gets the same share, so the largest `minWidth` counts for all of them (180, 320 and 160 became three times 320 and a table of 1586 px). The page "How many columns fit" says to lower `minWidth`; what helps is one column with `minWidth` and a `width` on the rest.
- A table whose widths add up to between the box less a scrollbar and the box can keep an empty horizontal scrollbar (seen at 995 of 998 px: `clientHeight` 10 px below `offsetHeight` and nothing to scroll). The widths here stay under 988.
- `Table.columnChooser` works on `ServerList.viewTable` with nothing more to do. A column with an empty title must get a title and `alwaysVisible` first, or the list of columns has a nameless line.

## Slice W2 (24 Dec 2026)

- Answered gap (see "Improved library"), a chart in time makes the page scroll sideways: a tick's label box is as wide as its share of the axis and is centred on the tick, so with few ticks and one of them near the right edge the box runs out of the chart. It happens with the default `maxLabels`, by the time of day: at 12:31 the log histogram of an hour (13 bars, 4 labels) made the page 55 px too wide at 1600 px and 30 px at 1280 px; at 12:00 nothing. 8 of 408 combinations of page, range, width and clock scrolled, and 47 more ran out within the page's own margin. More labels make narrower boxes, so the wide charts ask for 16 and 26 now (`Page/Logs.elm`, `Ui/PanelChart.elm`) and none of 90 scrolled. Wanted: a label box no wider than its text, or the last one aligned to the edge. A test at a fixed round hour never sees it.
- Ten minutes with the simulator running, in the browser: the incident page kept a half-written note, its focus and its scroll for 200 s of live updates, the log explorer and the live tail ran 160 s and 90 s; no failed request, no growth in elements or memory (7 to 10 MB).

## Improved library (25 Dec 2026)

The library and klar-go were improved after Pulse was built. Every gap above that they answer is used and its workaround is gone:

- `StateMachine` wraps its event buttons: the incident page draws the machine at every width.
- `RuleBuilder` wraps the value under field and operator, and `emptyText` says what an empty scope is: the rule form is an ordinary grid.
- Chart labels stay inside the chart: no `maxLabels` in the app. `Chart.thresholds` on a gauge gives the zones and the color.
- `item` of `Spec.rows` takes the locale ("Layer 1", "Lag 1"), `Spec.step` too, so the declare form is one constant.
- `Select` keeps the option under a press; the test helper no longer waits between scroll and press.
- `Select.optionValue`, `Form.setOptions` and `ConflictResolver.fieldWith` / `resolvedValue`: the two conflicts compare typed values (`Merge.elm`), nothing is read back from text.
- `Link.serverFile` for the CSV files, `WorkQueue.focusSelected` in the inbox, `VirtualList.scrollTo` in the live tail (the active row stays the reader's), `Splitter.stackedAsContent` for the dependencies.
- `SavedViews` steps hold only the person's own views, `ServerList` ignores its own address, and klar-go takes a POST without a body.
- klar-go answers in the language chosen in the app.

Still open:

- KLAR GAP, `Toast` over a dialog in a low window: at 764 x 485 px the toast ("Undone.") can lie over the first field of a small `Modal`, although the page of `Klar.Toast` says it never does. Measured: dialog 191-398, field 280-306, toast 284-336. Seen when the page behind had been scrolled and a toast was up when the dialog opened; the same steps on a fresh page put the toast above the dialog. Workaround in `browser-postmortems.test.mjs` only: the notice is closed first.
- `SegmentedControl` in half a form row puts an option that does not fit on a second line ("Page on-call"). Better than cut, but the action of a rule keeps the whole row.
- `Timeline.compact` still cuts a description (it is documented now); the public page keeps the ordinary timeline.
- `RecurrencePicker` cannot leave out Monthly, Yearly or the end; the row's rule refuses them.
- No `Rule.and`, no action in a chart's head, no whole-number axis, no width of the window in `Settings` (the incident's side cards are an `Accordion` when narrow), no helper that carries a draft across an ended session.

The app's own faults, found on the way:

- After a conflict on a service, "Apply" saved how it depends on others (mode, critical) from the version first loaded: what the other person had changed there was undone.
- A conflict appeared at the top of the form while the person stood at Save at the bottom: on a phone nothing seemed to happen. The focus goes to it now.
- Files the browser fetches itself (CSV) followed the browser's language, not the one chosen in the app.
- The services list read an hour of measurements for every request, for two sorts that are seldom used.

## Test round of 25 Dec 2026

Two testers drove the app with every role. Their findings are fixed in the app, but for one that is Klar's own (2-18). What was wrong
and why it had passed the tests:

- 1-1, 2-1 the list of services never filled the number of open incidents: only the page of one service did. 2-8 the server sent a lock under a name Klar does not read, and a test asserted the server's name. A test that reads the server's answer says nothing about what the page shows.
- 1-12, 2-9 the chain of the simulator had been left for later slices and never filled in when they came; 2-2, 2-12, 2-13 the server could reopen, archive (and now activate), but no screen offered it.
- 1-6, 1-7, 2-11 each page had its own idea of "owned by another team"; it is one helper now (`Teams.elm`).
- 1-13 the focus was lost after a new action item because the row's first declared field was the hidden id, which no page draws. It is declared last now. Marked as the library's by the tester; the cause was the app's, but see below.
- 1-20, 2-17 a week from Monday hides a Sunday. The schedule is seven days from the chosen one.

For Klar:

- KLAR GAP (2-18), `AppShell` with compact density: the user's name is cut at the bottom (the g of "Solberg"). `klar-app-shell__user-name` is 16 px high with `overflow: hidden` and a line height of 15.6 px.
- KLAR GAP, `Form.addRow` and `removeRow` give the focus to the first declared field of the row, also when the page draws no control for it; then the focus falls to the body without a word. Skipping a field that is not in the document, or a sentence in the docs, would do.
- KLAR GAP, `Timeline.withDescription` takes a string only: a Markdown note has its formatting folded away under "Show details".
- KLAR GAP, `TimeGrid.reveal` scrolls down, not sideways: a day out of view to the right cannot be brought in.
- KLAR GAP, a number field of `Rule` has no unit, so the unit stands in the label ("Error rate (%) > 5").
- KLAR GAP, `CommandPalette` and a change of page: after Enter on a hit the focus rests on `klar-page-start` in about half of the runs and on the shell's content in the others, because the palette gives the focus back while the shell takes it to the new page. Seen in `browser-keys.test.mjs`, which waits until the focus stands still.

## Recheck of 25 Dec 2026

What the recheck found after the fixes above, and why the tests had let it pass:

- A schedule with nobody on call was left out of "On call now" on purpose, as if a gap were nothing to show. The test asked the API who was on call, and no test read the Overview.
- An override could be made and moved, but not taken back: the server's `DELETE` had no screen. A dialog for one event now serves new, change, delete and read-only facts.
- The page of an archived service asked for its measurements, and the query read live services only. A service that is named is answered also when it is archived; without names the archived ones stay out.
- The timeline of a seeded incident said "opened from an alert" where no alert was linked. The source follows the linked alerts now, and a test holds the two together.
- `browser-logs` asserted that the old lines stay under a refused search. They answered another question, under a count that had failed; the list is empty now, and the test says so.

For Klar:

- KLAR GAP, `TimeGrid`: the label of the line for now (`klar-time-grid__now-label`) hangs on the first column of today and scrolls sideways with it, while the hours stay. Scrolled 30 px it stands beside "13:00" instead of over it, further on it is cut and then gone.
- KLAR GAP, `TimeGrid`: the help above the grid says "Enter opens" also when the grid has no `onOpen`, and that Enter starts a new event also without `onCreate`.

## Final test of 25 Dec 2026

A fresh tester found eight things (pulse-f1-1 to pulse-f1-8). All were real, and all are fixed:

- f1-1 at midday 27 of 32 services were degraded and 31 alerts fired. `cpu = 18 + 55 load` reaches 92 % at the busiest load, and the team CPU rules of the full seed fire over 85. The model gives 18 + 45 load now. The small seed lacks those rules, so no test could see it; `TestSeedRulesAreQuietWithoutFaults` puts every rule of the full seed against the model through a year without faults.
- f1-2 the hours without anyone ran together: `Text.text` is a bare text node. Each is a `Text.paragraph`.
- f1-3 six forms gave `unsavedFlag` no settings, so it was English in Norwegian. The status beside Save (`Submission.view`: "Saving ...", "Try again") had the same fault in twelve places.
- f1-4 a new layer starts as Daily, and a layer that does not repeat is told that a rotation is daily or weekly, not "Required".
- f1-5 Escalate now said "Saved.". The server answers with the page it sent (`paged`), and the toast names the person and the level. Add responder, Assign commander and Change severity said "Saved." too.
- f1-6 the SLO status was cut in Norwegian. A check for cut badges on every list, in both languages and at 390 px, found the same on the postmortems ("Til gjennomgang").
- f1-7 a new level put the focus in the wait, which was declared first and drawn last. The fields are declared as they are drawn.
- f1-8 a report's address with the start after the end is read as the same period in order, as the picker shows it. Both reports.

For Klar:

- KLAR GAP, `klar-lint`: `text-run-together` does not see `Text.text a :: List.map line gaps`, where `line` gives a `Text.text`. It said ok to the code of f1-2.
- KLAR GAP, `Form.Layout.unsavedFlag []` and `Submission.view []` are English without a word when the application has another language, while the fields of the same form follow `Form.bind`. A lint warning, or versions that take the `Form.View`, would do.
- KLAR GAP, `RecurrencePicker` offers "Does not repeat" also when the field is `required`, and then refuses it as "Required". A required field could leave the choice out.

## Second final test of 25 Dec 2026

Another fresh tester found five things (pulse-f2-1 to pulse-f2-5). All were real, and all are fixed:

- f2-1 the rule and the service form offered every team, and the server refused at Save. The choice comes from `Teams.keyOptions` now, and a copy of another team's rule starts with the person's own team (`Teams.startKey`). The SLO form had the same fault one step away: it offered the services of every team. The tests had always saved with the team that was filled in.
- f2-2 the title of a panel was 14 px wide at 390 px: `Layout.grow` in a wrapping row shrinks to nothing before the row wraps. A grid with `minColumn` puts the controls under the title. The narrow test looked for sideways scroll only.
- f2-3 a button that goes away with its row took the focus with it. Remove in the two editors gives it to the next row, or to the way to add one (`Ui.neighbour`). The same was wrong for End in the simulator, End now of a silence, "Use their version" and "Save mine" in five editors, and Save of the status page, which was `disabled` while it had the focus (`ariaDisabled` now).
- f2-4 `Klar.Stepper` never draws a step with a link as completed (its documentation says so), nor the last step. The steps are a list now, each with "Happened" or "Not yet". The server leaves the deploy out for a fault without one.
- f2-5 a rule is deleted on its page, behind a question. One that a live silence names is refused, and the dialog says why.

For Klar:

- KLAR GAP, `Stepper`: a list of steps that have all happened cannot be drawn. `current` past the end is moved back to the last step, which stays "current", and a step with `withHref` is never completed. A `completed` on the step would do.
- KLAR GAP, `Layout.row [ wrap ]` with a `grow` child: the child is squeezed to its smallest width before the row wraps, although `wrap` is described as "continue on a new line when they do not fit instead of being squeezed". A least width for `grow`, or a sentence that points to `grid` with `minColumn`, would do.

## Third final test of 25 Dec 2026

A third fresh tester found five things (pulse-f3-1 to pulse-f3-5). All were real, and all are fixed:

- f3-1 a silence without a service hung on "Saving ...". `Save` called `Form.submit`, which sets the form to submitting, and then sent nothing because the scope, kept beside the form, was not valid. The scope is `Spec.conditions` in the form now, as in the rule editor. No other form has a check of its own between `Form.submit` and the request.
- f3-2 the preview of a rule was asked while a second condition was empty: `complete` was satisfied by any finished condition. It asks for all now (`Rule.validate`). The old test had one condition only.
- f3-3 the drawer of a deploy and of an audit row gave the focus to the start of the page, the first time it was opened. Reported as a fault of the library, but it is ours: both pages put the drawer in the overlays after a row was chosen, and a drawer hears which row has the focus only while it is in the list. Both are in the list from the start. The question about rolling back also had the DOM id of the button that opens it.
- f3-4 Post comment turns itself off with the empty field, and the focus fell to the body. It goes to the field now, and a message says that the comment is posted. The same was wrong for Approve and Publish of a postmortem, the state card of an incident, Ignore on an error, Mark done in the menu of an action item, and the bulk bars of errors, incidents and action items.
- f3-5 a second scenario in the minute the first was ended showed the alerts of the first. A minute is too coarse to tell them apart, so the server writes down the newest alert event and the waiting rules when a scenario is run (migration 14).

For Klar:

- KLAR GAP, `Drawer` and `Modal`: `open ""` gives the focus back to the last element that had it only if the dialog was in `overlays`, closed, when that element got the focus. The documentation says that a closed dialog "can stay in your view all the time", not that it has to. A dialog that comes into the list as it opens falls back to the start of the page without a word. A sentence in both, and a klar-lint rule for an overlay list that is `[]` in one branch, would do.

## Closing test of 26 Dec 2026

The closing tester found four things (pulse-g1-1 to pulse-g1-4). All were real, and all are fixed:

- g1-1 the service of a scope was free text that only understood the key, while every list shows the name. "Team is Payments, service is not Payments" excluded nothing, was saved, and silenced Payments itself during an outage. The service and the tag are chosen from a list now (`Ui.Rules.scopeFields`; the names come with the session, and are read again when a form with a scope opens or a service is saved or archived: `NamesWanted`), a scope is described with the name, and the server refuses a service, team or tag that does not exist (`unknownInScope`). An archived service is still accepted, so a rule that leaves one out can be saved again. The same free text stood in the filters of incidents, deploys, errors and logs (service), of users (team) and of services and the explorer (tag): there it only gave an empty list. They are lists too.
- g1-2 a conflict met at Save was drawn above the form, outside the window. It gets the focus now, also when Save is pressed again (`Teams.showConflict`): schedule, policy, postmortem, and also the override dialog, the dashboard editor and the status page. The hours nobody covers, which the schedule editor lists after a save, were out of sight in the same way.
- g1-3 "Only" on a log line's Fields tab was `disabled` while it had the focus (`ariaDisabled` now). Request review gives the focus to the Review card, and Deactivate to the row's Activate, once the list has come back. The same was wrong for Leave out on the Values tab of the logs, Roll back on an incident, a status post that is over, and Activate under a filter on inactive people.
- g1-4 the arrow of a group on the status page follows the group. At the end of the list it is off and keeps the focus.

Why the tests missed it: they typed the key, and the conflict tests waited for the notice to exist, not to be seen.

## Second closing test of 26 Dec 2026

A second closing tester found two things (pulse-g2-1 and pulse-g2-2). Both were real, and both are fixed:

- g2-1 after a conflict the Teams page read the team's new version and kept the person's list, so the next Save removed whoever the other administrator had just added. The notice stood outside the window on a phone. The person's moves are done again on the members the team has now (`Membership.merge`; a person is in the team or not, so there is nothing to choose between), the notice says who was added, removed or made lead, and it gets the focus. A second Save keeps both.
  - The same loss had a second way in, without any notice: members are saved from the team and from the person, and neither save gave the other side a new version. A person added on their own page was removed by the next save of the team, and the other way round. Both sides get a new version now (rule V in the plan), also when an account is closed or opened.
  - The title of an incident: a conflict said that "someone else changed this incident", not that it was renamed, and the only way on was to type the title anew. It says what the title is now, with Try again and Cancel (`Page/Incident/Title.elm`).
  - Update panel in the explorer: the second press wrote over the query somebody else gave the same panel. The first refusal says so now.
  - Looked at and right: the service, rule and user forms compare every field they send; schedule, policy, postmortem, override, dashboard and status page ask which version to keep; silences and SLOs refuse until the dialog is opened again; the switches and bulk actions send only what was pressed.
- g2-2 the log explorer knew only the services that new lines are written for, so `service is event-bus` was refused once it was archived, and so was a service that has no host yet. Searching knows every service and host (`loggedSource`), as the lines are still there; the same holds for the typed query, the tail and the export.

Why the tests missed it: the conflict tests ended at the notice, and no test saved the same thing from two pages.

## The port to Klar.Api and klar-go's personal data, 27 December 2026

What went away: `Api.Failure` with its status numbers and `toProblem`, `toSubmission`, `endsSession`, the `counter` of every page and the keys
spelled by hand, the decoder of a list's answer, `savedviews.go`, and the server's handlers for preferences and notifications.

- **A lost answer could give a second write.** Every press made a new key, so a save whose answer was lost was done again by the next press. The
  same change has the same key until the server has answered.
- **What a change says the person saw was read at each press**, and an incident is loaded again when an answer is lost. The first press had raised
  its revision by then, so Escalate now and Add responder, pressed again, were new requests: the next level was paged, or the same person twice.
  They say the revision from when the wish began, Escalate now until the server has answered with a success (`Page.Incident.Actions`:
  `escalating`), Add responder for as long as its dialog is open (`opened`). A scenario of the simulator keeps the faults of the first press in the same way.
  After a lost answer the next press of Escalate now is therefore always the retry, also for a person who has seen in the timeline that the first
  one went through: it names who was paged then, and the press after it is the next level. Two presses are better than a person paged for nothing.
  The other changes that send `seen` read it at each press: their handlers are guarded by the state and page nobody the second time.
- **Opening a dialog of the incident's menu gave Escalate now new keys too**, so it forgot a press whose answer was lost. The dialogs have keys of
  their own (`dialogKeys`).
- **The same change is not always the same wish.** Acknowledge, answer lost, reopened by somebody, Acknowledge again: the bodies were equal, and
  the second press would have been answered as the repeat of the first, without doing anything. "Acknowledge all of the service" needs not even
  that: a new alert is enough. So such a change says what the person saw, in a field `seen` that no handler reads (`Api.seen`; `seen` in
  `server/incidents.go`). For an incident it is the newest event of its timeline (`revision`), as everything that happens to it writes one; its
  version is raised by an edit only (rule V), and the first try, which sent that, protected nothing. For many incidents, errors or action
  items it is the total and the rows on the screen with their versions, for the alert inbox the ids of the alerts, for the review of a
  postmortem its version, for the simulator the faults on the page. Activating or deactivating a person sends the version, which does change.
- **A press whose body holds the clock is never the same press.** "Silence for 1 h" sent the moment it was pressed, so a second press after a
  lost answer made a second silence. It sends `minutes`, and the server's clock says from when.
- **The Undo of a toast has a key of its own**, made with the toast. By its body alone it would be the repeat of an older Undo of the same rows.
- **A star, and a thread of a postmortem that is resolved**, are set again later in the same words and have nothing that counts their changes. They
  are harmless to do twice, so each press has a new key (`Api.sendAnew`). Acknowledge, escalate and the like page or stop paging somebody, so they
  keep `seen`.
- **A dialog that is opened again is a new wish**: a silence, an override, an SLO, a dashboard, a panel, a status post and the actions of an incident
  start with new keys. `Main.pageStep` counts, so `ctx.keySeed` is new for every step of a page.
- **A 401 of a session that had ended ended the next one of the same person.** The mark of a command counts the sign-ins too (`Main.late`).
- Left as it is: a change of many whose list changed only on pages that are not shown, with the same total. It needs a lost answer, and a new try
  after that is carried out.
- **The late answer to a sign-out signed the next person out.** The poll hears first that the session is over, somebody signs in, and then the
  sign-out times out. It belongs to the session it was sent in now (`Main.From`), and a 401 after a sign-out is a sign-out, not "Your session
  has ended".
- **Somebody else in the same tab got what the one before had**: the page that was open when the session ended, a toast with its Undo, and an
  answer that was still on its way. They start from empty pages now, and what another session asked for is dropped (`Main.From`).
- **A second 401 emptied the sign-in form**, as a page that asks for several things hears several times that the session has ended.
- **The bell could stay wrong**, or bring a dismissed notice back, when two answers crossed. The poll is compared with what the inbox shows
  (`Paging.syncInbox`), and only the last answer that is awaited counts.
- **Notices were told in the language of the one who caused them**, and the hours of an override as UTC text. They are codes now, with the times
  as moments, and an override opens its rota.
- **Shared views were rows without an owner**, in the language of the seed, and had to be kept apart in every save. They are constants of the
  client.
- A save of the views that failed used to be a toast. It is told beside the menu, and can be tried again.
- The ids of the old notices did not follow their times, so the migration gives them new ones in the order of time.

## Pressed twice, the bell and the language (27 Dec 2026)

- **A star pressed again after a lost answer wrote `request.write` in the log.** It says nothing when it is as it was (`server/pressed_twice_test.go`).
- **A mark of the bell that failed looked like a failed read of the inbox.** The inbox stays as it was now, and a toast says that the
  notifications were not changed. Browser case in `browser-paging`.
- **Somebody who never chose a language got that of the person before them on the page**, while the server answered in the browser's. The page
  takes the browser's too, for the language, the mode and the density. Browser case in `browser-session`.
  Everybody in the demonstration has chosen, so the case takes one person's choice out of its own temporary database.
- No answer of Pulse holds a secret, so no handler calls `Ctx.NoReplay`.

## What did not reach the server (27 Dec 2026)

- **A sign-out that did not reach the server showed the sign-in page**, while the session lived on for whoever reloaded the page. The person stays
  signed in now and is told so; only an answer of the server, or a 401, signs out. Browser case in `browser-session`.
- **The answer about one record could reach the page of the next one**, when the person went on before it came. The mark of a command holds the
  route too, and what a page asked for is dropped when another page is open. Browser case in `browser-session`.
- A mark of the bell without an answer may have been carried out, so its text says that it is not certain. Only a refusal says that nothing was changed.
- A stored list of saved views could hold an element that the old client skipped. The new one refuses the whole list, so the migration leaves such
  elements out.
