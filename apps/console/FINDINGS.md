# Console: findings

S1 used no Klar module. S2 (Klar shell, ServerList, FilterBar, Table, PasswordInput, StatusPage, Toast) found no library defect (one documentation trap, note 6); the notes below are about the plan and the machine.

Plan notes (S1, 14 Dec):

1. Plan section 2 says the tenant permissions come in "eight groups" but lists nine; the
   catalogue has nine groups and 31 permissions.
2. The plan's 7 000 `role_permissions` rows do not fit "own grants and denials only":
   custom roles store only their differences, system roles store their grants.
3. `GET T/` is `/api/tenants/{tenant}` without a trailing slash, because Go's mux
   redirects the slashless form.

S2 notes (15 Dec):

4. The plan's S2 asks for a Tenants filter on "tag", "created" and "MRR". `Rule.valuesOf` reads only
   choice fields, so `Api.Tenants.listParams` reads the text, date and number conditions straight under the
   root "all of" of `Rule.settled` by hand (a nested group is not sent). Not a library defect, but every
   server list with non-choice filters will write this walk; a `Rule.conditionsOf` returning
   `List { field, operator, values }` for the top group would remove it (request only).
5. The demo-users answer carries no password (TestDemoUsersOnlyWithDemo), so the sign-in page builds
   `console-<role>-1` itself.
6. The browser file could not be run to green in this session: the machine was saturated (about a dozen
   `python` processes at 30-75 000 s of CPU, started by other lanes) and every CDP call timed out at 15 s,
   a `go build` took over 3 minutes. See the lane report.
   Run B9 (14 Dec, quiet machine) found that the load was not the whole story: right after
   sign-in the page stopped answering every CDP `Runtime.evaluate` (probe: no answer for 27 s
   after Enter). Cause, in the app: `Page.Tenants.follow` writes the list's query into the
   address with `replaceUrl`; `AppShell.update` reports that address back (as its docs say),
   `Main.enter` gave it to `ServerList.fromQueryString`, which before the first answer always
   asks again (as its docs say), so `follow` replaced the address again: a synchronous loop
   that never yielded, and each new request made the pending answer old. Fixed in
   `Page.Tenants.enter`: an address whose query is what the list already wrote (`shown`) is
   left alone. Library request (docs): both behaviours are documented, but separately;
   ServerList's "the list in the address" section should show the echo guard, or
   `fromQueryString` should ask nothing when the query equals `toQueryString` of the state
   even before the first answer.
7. The second reason the browser file was red (B9): the session cookie carried
   `Expires = clock + 12 h`. The browser tests run with `--clock 2026-12-13T09:00:00Z`, so on any
   real day after 13 Dec 21:00 UTC the cookie was already expired and the browser dropped it;
   Node's `fetch` (the Go tests and `sessionCookie`) ignores that, so only the browser saw it:
   the sign-in answer drew the name, the first list request got 401 and the page went back to
   "Your session has ended". The cookie now has `MaxAge` (relative, 12 h); the server still
   ends the session at `expires_at` on its own clock. Every app with a fixed test clock and an
   `Expires` cookie has the same trap (COMMON 5 candidate).
8. S3 (15 Dec): no library defect blocked a page. Small frictions, none worked around with a
   marker: `Card` has no `settings` (its text is only what the caller gives it, so fine), `Table.custom`
   cannot be sorted by default (as documented), and `Stat.onClick` on a tile needs a target that
   S4 can filter (the four tiles open the plain Tenants list until the list has quick filters).
   App-side: `Route.ids` uses `Ids.make` with a `Url` parse because the routes carry ids.
9. FIXED (B14 L17: both export links use `Link.serverFile`, the `/api/` branch of `Main.LinkClicked` is gone). S4 (B13 L14, 15 Dec). KLAR GAP: `Klar.Link` has no target for a file the server makes (the CSV
   export at `/api/tenants/export.csv?...`). `Link.internal` is routed in the app, so a click would
   push `/api/...` and show Not found; `Link.download` needs the content in the page. Workaround in
   `Main.update` (`LinkClicked`): an internal link whose path starts with `/api/` is `Nav.load`ed.
   Request: `Link.serverFile` (or `Link.internal` with a "not routed" attribute) that AppShell
   and LeaveGuard leave to the browser. Friction (no marker): `ConfirmDialog.confirmLabel "Cancel"`
   next to the built-in "Cancel" gives two buttons with the same name; the app says "Cancel
   tenant". A page's dialogs need a way to `AppShell.overlays`; Console adds `Pages.overlays`.
   `LeaveGuard` with `AppShell` worked as documented on the first try (C13, the guard case).
10. S5 (B14 L8, 15 Dec). The double-submit of B13 (C7, Enter twice wrote two audit rows once under
   load) was in the app, not the server: after a good save `Page.TenantEdit` replaced its base with the
   answer (new version) and a second press before the page left sent the new version with a new
   key, which is a valid second write. Fixed with a `saved` flag that ignores Save after the answer;
   the wizard has the same guard (`submitting`, one key per create, `created`). The server was
   already safe (immediate transactions queue; `TestSameKeyTwiceAtOnce` sends one key twice at once
   and gets one row). Friction, no marker: `Spec.shownWhen` and `requiredWhen` must come after the
   last `Spec.with` (the compile error names a type, not that rule). A staff session lists platform
   permissions, so `Context.canInTenant` maps the tenant write permissions for staff to
   `tenant.update`. The CSV link of Members still relies on the `/api/` workaround in `Main` (S4's
   KLAR GAP); `Link.serverFile` now exists and replaces it in the next slice.
11. FIXED (24 Dec: `Klar.CopyField` on every link and secret). S6 (B16, 15 Dec). KLAR GAP: there is no copy-to-clipboard button in the library (StatusPage's docs say copying needs JavaScript). The invitation link is shown in a read-only `TextInput` to select and copy by hand (`Page.Invitations`, `Page.InviteMembers`). Request: a `Klar.Clipboard` or a `Button.copies "text"` that copies and announces "Copied". FIXED (25 Dec: `Table.rowActionsId` is the opener in `Page.Invitations`, no marker left; `browser-invitations` checks the focus after closing). KLAR GAP: a table row menu item that opens a `Modal` has no opener id. Friction, no marker: `Form.rowFields` plus `fillRows` makes pasted addresses into rows, but the focus is lost on the refilled rows. C6 (track A's report that it expects an old ConflictResolver text): run alone on 15 Dec it passes, 19 of 19, so nothing was changed.
12. S7 (B16, 15 Dec). Friction, no marker: `MultiSelect.setOptions` replaces the chosen values (the name says options): with `serverSearch` the hits go only to `MultiSelect.remote`, never to `setOptions`, or every hit is selected. In the Add members drawer the first click on the footer button only closes the open list, so Save needs a second click (the browser case presses twice if needed); the list closing on an outside press swallows the click. `PermissionMatrix` reads well for the own/inherited cells (`cell { own, inherited }`), but the permission labels and group names are the app's to write (31 + 9 texts in `Copy.Roles`), and a refused save has no per-cell hook beyond `refused`, so the page shows the server message in an `Alert` and keeps the marks as the plan says. The role page lists members as plain links instead of a `ServerList` (cut for time).
13. S8 (16 Dec). No KLAR GAP markers. Friction, no marker: (a) `Settings.now` is the browser's clock and a demo server may run on `--clock`, so the banner's "minutes left" counts down from `leftMs`, the time left by the server's clock at the last session answer (a `Time.every` tick in Main), not from `Settings.now` as the plan says; (b) `Radio` has no `settings` attribute, so its built-in text stays English (only the app's own option texts are translated); (c) `Table.onRowClick` plus `Drawer.open ""` needs no klar-lint marker, a marker there is itself an error; (d) `Main`'s sign-out sent a DELETE with no body, which the server's write wrapper answers 415 (no JSON content type), and the client ignored the answer: fixed by sending an empty object. Plan note: the route `/audit` does not exist before S9, so J16's "/audit shows No access" is asserted on `/impersonations`, and a `query` route that only reads is blocked in an impersonation when its permission is on the blocked list (`role.manage` for the matrix impact), which the tests prove on a probe route.
14. S9 (16 Dec). No KLAR GAP markers. Friction, no marker: (a) `Rule.valuesOf` reads only choice fields, so an "On behalf of" pill is a one-choice `choiceField` ("Yes") and the two "All from..." links use the table's search text (the server matches name and IP) instead of a text or an IP filter; there is no `Rule.textField` reader for a server that takes one parameter per field. (b) `AuditLog` has no paging of its own beyond `onLoadMore`: the page asks for the first N rows again each time (N grows by 25, the server caps a page at 200), which is the only way to keep a refresh and "Show more" together. (c) `Diff.viewStatic` takes no `settings`, so its built-in text stays English. (d) There is no visibility-change subscription in Klar; Main uses `Browser.Events.onVisibilityChange` directly for the poll, and the Live mark is a pressed `Button` because there is no live-region component. (e) The plan asks the default audit query plan to have "no SCAN": SQLite prints `SCAN audit_log USING INDEX audit_at` for an index-ordered LIMIT, so the test asserts "no table scan" (a SCAN must name an index) and the full-seed test does the same. Plan note: the audit seed has two live organisations with two active Owners (kept; the simulation test asserts that the ticker adds none).
15. S10 (B19 L12, 16 Dec). No KLAR GAP markers. Friction, no marker: (a) `CommandPalette.remote` takes one `Remote` per section and shows "No results" for an empty one, so records of two kinds (organisations, members) would give two sections with two empty texts; the palette has one "Records" section whose items say their kind in the description, and the exact "Go to" hit comes first by putting that section before the commands only while its first item is exact (the highlight is the first runnable item). (b) The shortcut `/` (focus the list's search) is not built: `Table` gives its search box the id `<list>-search` but there is no documented command to focus it, so a shortcut would have to hard-code an id and a `Dom.focus` task. Request: a `Table.focusSearch : String -> Cmd msg` (or a `Shortcut`-friendly hook). (c) Headings of the palette are upper-cased by CSS, so `innerText` in a browser test reads "GÅ TIL": compare in lower case. (d) `NotificationCenter` counts "loaded" notifications only ("0 unread of 13 loaded"); the bell's unread count therefore comes from the server's answer, not from the loaded list. (e) `Indicator.count` hides the number at 0 and removes the element: tests wait for the count to be absent. (f) `AppShell.shortcuts` plus `Shortcut.subscription` worked as documented; `g` then `t` typed by CDP key events works without `text`. Plan notes: the exact resolver for a staff user's email is not built (staff have no screen to land on); the palette's "Switch demo user" is cut; recent records live in the model only.

## K1: server onto klar-go (B20)

klar-go gaps kept as small pieces of the app, each marked `// KLAR-GO GAP` in the code:

- Sessions carry no device or support view: `session_info` (the last use and the address are in `klar_sessions` since migration 15).
- Audit rows carry no actor kind, address, device or on-behalf-of member: `audit_context`, read through the view `audit_full`. A row of another tenant uses `Ctx.AuditIn` (25 Dec); a System row inside a user's change is still corrected after it is written (`auditAs`), and rows in the names of simulated members, or written by a GET, are inserted directly (`insertAudit`).
- No hook between the permission check and the handler: the support-view gate runs in `Config.Tenant`, the suspended-tenant and write counting in `wrap`.
- No hook in `DELETE /api/session`: the end of a support view on sign-out runs in `Config.Tenant`. klar-go's answer (a sign-out route of the application's own with `Ctx.SignOut`) does not fit: `Config.SessionPolicy` and `Config.Tenant` can refuse that route, and the package's own route would leave the view open.
- FIXED (25 Dec: `Config.Wrap` and `App.Serve`; `Server.inFront` answers /v1 and `--fault`, the copied listener loop is gone). `App.Serve` took no wrapping handler.

Behaviour that moved with klar: sign-out answers 204; pages are `no-store`; a POST to a client path answers the page; `pageSize` above 200 is a 422 (was capped); messages of sign-in, 403 and 404 are klar's.

## S11 API keys (B20)

- FIXED (25 Dec: `Ctx.NoReplay` on the four answers with a secret, and since 27 Dec also on those with an invitation link or an authenticator secret; migration 18 drops both triggers; a repeat is klar-go's 409 `alreadyDone`, which the pages explain: revoke the new key, or roll the secret). KLAR-GO GAP: no way to keep one answer out of the idempotency store. A trigger on
  `klar_idempotency` (migration 5) cuts a stored answer that holds `"secret":"ck_` down to a 409
  `secretAlreadyShown` with the key id, in the transaction that stores it.
- KLAR-GO GAP: a JSON route has no body limit of its own (1 MiB for all of them; only `App.Upload` takes one), so
  "body at most 200 bytes" of Check a key is checked on the value.
- FIXED (`Klar.CopyField`). KLAR GAP: no copy-to-clipboard button; the secret is a `CodeBlock` and a read-only field.
- Left out of S11: the key `Drawer` (facts, trail; the `GET T/api-keys/{id}` answer already carries the trail),
  the date choice for the expiry (never, 30, 90, 365 days), rotate hours chosen from the row menu (four items)
  instead of one dialog.

## S12

- FIXED (25 Dec: `Config.Wrap` answers /v1 and `App.Serve` serves it). KLAR-GO GAP: no way to mount a route outside /api/.
- The request log is not audited, so /api/changes never names it: the page refreshes on reload, not by the poll.

## S14

- Klar.Api failure body: the 409 of a stale save carries `current`, but the app's `Api.Failure` keeps only code, message and
  fields, so the conflict view asks the environment again (one GET) to show the other person's comment and the diff.
- RuleBuilder draws the match count as "7" and "of 80 matches" on two lines; a browser test that reads innerText has to
  join the whitespace (J7 now does).
- History needs plain data: the RuleBuilder states stay beside the draft, keyed by a local rule key, and are given the
  draft's rules again after undo and redo (`setRule` keeps open pickers when the rule says the same). Works well.
- The Slider sends onInput and onCommit per arrow key; the editor asks the exposure diff on commit only, ticketed.
- No KLAR GAP marker was needed for S14. The nested-group fallback of the plan was not taken: the builder allows depth 3.

## S15 (flags III)

- Two labelled controls with the same name on one page break a browser case that finds fields by label (the Try it
  panel's "Tenant" and the override form's, the editor's "Comment" and the override comment): the new form says
  "Tenant to override" and "Override comment", the dialogs say "Reason".
- A snapshot hash over the rule's stored text says two environments differ after a copy, because `Rule.encode` writes
  the keys in another order than the seeder: the hash is taken over the rule as a value now.
- `Table.custom` with a `Button` per row (Remove, Revert to this, Add override) worked; no row menu was needed.
- No KLAR GAP marker was needed for S15.

## S16 (webhooks I)

- A Go test file that sorts after `walk_test.go` cannot make `TestEveryRouteIsHit` see its routes (the files run in name order): the webhook tests are in `endpoints_test.go`.
- `Tree` with `checkboxes` inside a `Drawer`, groups as branches and event types as leaves, worked; `checkedIds` also returns the branch ids, so the page drops the ones with the `group:` prefix.
- `Table.progress` takes 0-100 and a NaN for no value (an endpoint with no finished delivery shows a dash).
- The signing secret is kept out of the idempotency store by a second trigger (`webhook_secret_once`), the same workaround as for API keys. FIXED 25 Dec with `Ctx.NoReplay`, see S11.
- No KLAR GAP marker was needed in the Elm code for S16.

## S17 (webhooks II)

- A ticked page with fewer rows than a page has no "select all matching" button; the bulk target is then `Picked` ids. Both targets reach the same server code (`bulkTarget`).
- `ServerList.setParamNames` and `setParams` carried the scope (`tenant`, `endpoint`) without a field in the filter bar: the platform log reads them from the address, the Endpoint page sets `endpoint` itself; the bulk `matching` object sends them with the filters. Worked well.
- `Table.expandedRow` with `onRowClick` and `bulkActions` works; the attempts come with each list row (one extra query per page), so the expanded row needs no request of its own.
- Resend uses the ticker's `runAttempt` with kind "manual": one code path for the simulated receiver.
- The cap message of `bulkTarget` named 500 for every route; it names the route's own cap now.
- No KLAR GAP marker was needed in the Elm code. Left out: a date-range picker (the filter bar's created on or after / before do the work) and a tenant-wide log route for Owners (the Endpoint page's Deliveries tab is the member's list).

## S19 (billing I)

- `ServerList.Answer` carries only rows and total: the per-currency totals of the invoice list are decoded next to it in `Api.Billing.answerDecoder` and kept in the page model. A request for the library: an `extra` value in the answer. (No marker in the code.)
- A list answer with more than the Page fields needs an embedded struct in Go (`invoicePage{*Page, Totals}`); `c.Filter(&l.List)` gives the same conditions to the totals query, so the list and its totals cannot disagree.
- `Icon.wallet` does not exist; `Icon.fileText` and `Icon.creditCard` stand for Invoices and Billing.
- The seller's organisation number in the platform settings ends in "MVA", so an English invoice still shows the word MVA once; the browser case checks for "Faktura" and "MVA 25" instead.

## S20 (billing II)

- A 4-tuple does not compile in Elm: the dialog modules (`Billing/ChangePlan`, `Billing/Trial`, `Page/ExtendTrials`) return a three-tuple and say that the subscription changed with a `done` flag in the model, which the parent reads and clears. No library request.
- `Api.Failure` carries no body, so the 409 `previewChanged` answer cannot give the dialog the new preview that the server sends in `current`: the dialog asks for the preview again. A request for the app's own `Api`, not for Klar. (No marker in the code.)
- A POST with `Http.emptyBody` has no `Content-Type: application/json` and the write route refuses it: every empty write sends `{}` (`Page.Billing`, `Page.OrgClosed`).
- `Compare` with two records is enough for "now against after"; its `Field.text` compares the text, so the price is compared as formatted money.
- `Pages.elm` is at 797 lines, three under the limit. The closed-organisation page and the Tenants dialog were put behind `Page.BillingArea` and `Page.Tenants` so that it grew by 17 lines only; the next slice that needs a new route should first move the `overlays` and `refresh` functions out.

## S21 (billing III)

- `Pages.elm` was split before any new code: `Pages/Types.elm` (Model, Msg, init), `Pages/Shown.elm` (the route to page decision) and `Pages/Overlays.elm` (overlays, refresh). `Pages` re-exports them, so Main did not change; it is 427 lines now.
- S21 adds no route: the invoice actions are buttons and two dialogs on `Page.Invoice`, the payment demo is four buttons on `Page.Billing`, Run billing a button on `Page.Invoices`.
- One `settle` function closes an invoice that owes nothing, lets the subscription leave `pastDue` and runs the recovery rule; pay, retry, credit note, void and the ticker all call it, so a recovery is audited the same (`tenant.reactivate`, System) whichever path paid.
- The bill run applies `pending_*` when it bills the period that starts at `pending_from`: the invoice is priced with the pending terms and the price version of that day, then pending is cleared, a `subscription_changes` row (kind `applied`) is written and `applySubscription` runs. The unique-index guard is also checked by query, so a second run creates nothing.
- A card subscription whose payment demo is `ok` is charged when its period invoice is issued; the others stay open and get their first retry day at due date + 3.
- Notification kinds `paymentFailed`, `trialEnding`, `trialMovedToFree` reuse the `name` and `reason` params that the bell already reads. No library request. Left out: mrr_monthly is not rewritten by the bill run (the S22/E1 slices read the tenants copy for the tile).

## E3 (outbox and administration)

- `MarkdownEditor` previews the raw text, so the variables `{{tenant}}` show as written; the settings page shows a second preview under each template with the sample invoice filled in by a plain string replace in Elm. A request would be a "preview transform" attribute on `MarkdownEditor.preview`. No marker in the code.
- The notes are a route with a link on the tenant overview, not a tab: the tenant sub-navigation is the side navigation here and a tab row would be a second one. (25 Dec: that held only for the tenant's own members until the testers' round below; staff now get the open tenant's pages as the first group of the side menu.)
- `PermissionMatrix` with only locked roles works read-only without `onChange`; the locked reason text shows per role.
- The seeded seller number 923 456 789 failed the mod 11 check of `MaskedInput.norwegianOrganisationNumber`; the seed now holds 923 456 783.

## E5 (plan editor)

- FIXED (24 Dec, library: `Form.setCurrency`): the six currency rows of a price version are a `Spec.rows` group with one `Spec.money` field per amount, each row in its own currency (`Page/PlanEdit/Version.elm`); a server problem lands on its field.
- Library (minor): the rows of a group are named by number ("Price 2, Per month"); `MoneyInput.label` given to `Form.moneyInput` is replaced by the declaration, so a row cannot be called by its currency ("EUR, Per month") in the label or in the summary. The suffix shows the currency.
- The usage tiers stay beside the form: a list per metric and currency, shown one at a time, with unit prices in millionths, which `Spec.money` (minor units) does not hold.
- The "new plan" screen is not built (the endpoint `POST /api/plans` is); features are not editable on the client (the server takes them).

## S23 (language, dark, compact, narrow)

- App, fixed 24 Dec: "Leave" in the unsaved-changes dialog did not give up the draft of a new API key, a webhook, an endpoint or the platform settings, so the next page asked again; the plan editor and the invite form did not ask at all. `Pages.discard` and `Pages.isDirty` name the same pages now.
- App, fixed 24 Dec: a grep for string literals in `src/Page` found the system role names in the "Based on" picker (English in Norwegian) and "hard limit"; the dashboard showed `api_calls` and `storage_gb`; a past-due subscription had a grey badge.

- FIXED (B30 L6, track A run 42: the header wraps its actions; marker removed from `Ui.pageHeader`; `browser-language` now fails when a header action passes the right edge at 390 px). KLAR GAP (library): `PageHeader.actions` moves below the title when narrow, but the row of actions does not wrap. At 390 px the third action of Billing ("Demo: OK") and of the tenant overview ("Se som eier") runs past the right edge and is clipped (the page itself does not scroll sideways, so the C14 check passes). A `Layout.row [ Layout.wrap, Layout.fill ]` inside the actions did not change it. Request: let the actions wrap, or fold the rest into a menu, when there is no room. Marked in `Ui.pageHeader`; no fallback in the app.
- FIXED (B30 L6, track A runs 41-42: the axis follows `valueFormat` and categories thin out by width; `browser-language` fails on chart text that ends in an ellipsis). Left, small: at 390 px the revenue report's month labels thin to every third, but "2026-01" and "2026-04" still touch with no gap ("2026-012026-04" on the screenshot). Library (request): `Chart` writes its axis ticks without grouping and with a hyphen minus ("30000", "-10000") and cuts month categories to "20..." at 390 px. The table under the chart follows `Chart.valueFormat`, which the app now gives `Format.int locale`; the axis does not seem to. Request: ticks through `valueFormat` (or `Format.abbreviated`), and categories that thin out instead of truncating.
- FIXED (B30 L6: `server/invoice_text.go` writes every line (plan, seats, usage, proration credit and charge, credit notes, the seed's goodwill notes) in the invoice's language with grouped numbers; `TestInvoiceLinesInInvoiceLanguage`, N1 J11 checks the Norwegian proration lines. A Norwegian tenant's invoice now reads Norwegian also for a person who uses English: the invoice is the customer's document). App: invoice line descriptions ("Plan growth, monthly", "Seats (90)") are written by the server in English and stored on the invoice; a Norwegian customer's billing page shows them in English. `vatFor` already decides an invoice language; the lines should follow it (next slice).
- FIXED (B30 L6: `Copy.tenantRoleName` translates the five system role names wherever a tenant role is shown: sign-in demo users, the shell, Members, Invitations, the member page, invite, the roles matrix and role page, the accept page; custom roles such as "Integrations" are the tenant's own words and stay). App: the demo users on the sign-in page show tenant role names ("Owner", "Integrations") in English in Norwegian; role names are seed data, the system roles could be translated by id as staff roles are (`Copy.Admin.roleName`).
- App: `<html lang>` is not set from the person's language (RECIPES 21 `setLang` is a port, which COMMON 3.8 keeps from a lane).
- Test: the roles case "a role in use cannot be deleted" pressed "Give the role" a second time when the first press's answer had not arrived yet; the drawer had closed, so the second press waited 40 s for a button that was gone (the 41 s failure in the full run). It now waits for the enabled save button and fires one click event.
- Test (B30 L6): the roles file passes alone and with `CONSOLE_SLOW=1` (page CPU 6x slower, every answer 300 ms late: 5/5 in 109 s), so it does not lean on the machine's speed.
- FIXED (B30 L6, track A run 42: focus left on nothing after a new page goes to the content; K1 in `browser-shell` blurs, presses `g t` and waits for focus in the content). Keyboard (library question): with focus on the body (nothing focused), `g a` changes the route and focus stays on the body: `AppShell` moves focus to the content only when the focused element went with the old page (its docs, "Routes and focus"). A keyboard or screen reader user who has clicked on empty space gets no focus move to the new page. Request or answer: should a keyboard-shortcut navigation (`Shortcut.sequence`) always put focus on the content? A browser case for this was written and taken out again (the browser file's three runs were spent); it is the first thing for the next S23 run.
- B30 L6: N1 now reruns C4, J1, J6 and J11 in Norwegian + dark + compact (`browser-language`), C3 is the ten-route sweep there (with a failure-state check in both languages), and K1 has one keys-only journey per area (`browser-shell`: g a, g r, Tab to Flags and a flag row with the arrow keys, the palette to a tenant, Tab to Members and Billing in the member menu, the palette to Webhook endpoints and API keys). E5 PlanEdit still uses the plain-input fallback: moving it onto `Form.setCurrency` was not started in B30 (time).

## E7 (single sign-on)

- Library (request): a `Stepper` with a late current step shows it outside the frame at 390 px: the row scrolls sideways with a visible scrollbar, "Sett opp" is cut to "Sett o...", and step 4 (the current one) is out of sight until the person scrolls. The docs offer `Stepper.progress` for narrow screens, but an application cannot tell the width without its own subscription. Wanted: the row scrolls its current step into view, or turns into `progress` by itself when it does not fit. No workaround in the code.
- `Form.Spec` with a `TextArea.verbatim` field for a PEM text, `ConfirmDialog.body` + `consequences` and `Stepper` worked as documented on the first try.
- App: `Api.Failure` has a `current` field now (the body of a 409), so the sign-in page can link to the right identity provider; the notes of S14 and S20 about the missing body are answered.

## S24 (speed, the bar, the tour)

- App, fixed: the full seed failed on dates where a closed organisation had an overdue last invoice (an empty subscription status), so the
  default demo did not start. The small seed of the tests never met it; the full-seed tests must run whenever a seeder changes.
- App, fixed: the first member of each organisation was found with one scan of all users per organisation (three quarters of the seed's CPU).
- App, fixed: `count(*)` over a view with two LEFT JOINs reads all three tables (200 ms for 24 000 rows). A `klar.List` counts its
  `From`, so names belong in subqueries of `Columns`. klar-go docs (request): say this at `List.From`.
- App, fixed: three links wrote `?q=` to a list; `ServerList.fromQueryString` reads `search=` and ignores `q`. The docs now say so, but the
  wrong link fails in silence and looks right on the screen. Library (request): a helper that writes the address of a searched list
  (`ServerList.searchQuery "INV-1"`), so no application spells the name by hand.
- App, fixed: a POST without a body has no JSON content type and the server refuses it; `Api.request` sends `{}`.
- App, fixed: "1 invitations were created" and thirteen like it; `Format.plural` was there all along (`Copy.Count`).
- Library: at 390 px a `SegmentedControl` with four or five options cuts them to "This m..." or "A.", so the choices cannot be read. Used
  `Radio.horizontal`, which wraps, on Usage and API keys. Wanted: wrap or scroll before the text is cut, or a line in the docs.
- Known: `main.js` is 6.8 MB unminified, over the bar of 3.5.

## The library gaps of the plan (section 8)

No `-- KLAR GAP` marker is left in `src/` or `scripts/` (25 Dec: the last one, for the hidden submit button of a form, was in this app's own `checkPage`, which now skips `aria-hidden` content). 1 clipboard: fixed (`CopyField`). 2 a second actor in `AuditLog`: fixed (`AuditLog.withActingAs`, on the
tenant's audit log). 3 a weights control: fallback kept (one `Progress` per variation, a `Slider` for two). 4 a refused cell in `PermissionMatrix`: fixed 25 Dec
(`PermissionMatrix.refused` when a person tries to take Manage roles from the own role). A refused save keeps the `Alert` above the grid: the server refuses
the whole save and names no cell. 5 a threshold line in `Chart.line`: fixed (`Chart.referenceLine`, on Usage). 6 `Chart.meter` with one value: not a request.
7 find in `JsonViewer`: fixed 25 Dec (`JsonViewer.findBox` on Delivery and in the event drawer; the Raw view stays, for the text byte for byte). 8 `Form` with
`Tree`, `Slider`: fallback kept (state beside the form). 9 `Transfer` over a remote source: the library has `Transfer.serverSearch` now; the `Drawer` with
`MultiSelect` stays, since it does the job and a change would be a redesign. 10 `CodeBlock.highlightLines`: not a request.

## After the three library rounds (25 Dec)

Every marker was read again against the unreleased changelog.

`KLAR-GO GAP` markers that still stand in `server/`:

- `apikeys.go` (`checkKey`): a JSON route has no body limit of its own.
- `audit.go` (`auditAs`): inside a user's change every audit row is in the name of that user; a System row is corrected afterwards.
- `audit.go` (`insertAudit`): an audit row is written only in a change or an `App.Run`, with the session's user or the job's actor.
- `impersonation.go` (`endViewOnSignOut`): no hook in `DELETE /api/session`.
- `migrations.go` (migration 4): no column for a session's device and support view, or for an audit row's actor kind, address, device and on-behalf-of member.
- `server.go` (`wrap`): no hook around every handler, after the permission check and inside the transaction.

Also taken over: `Indicator.round` on the bell, `Splitter.stackedAsContent` on Delivery (at 390 px each half had a scrollbar of its own and the request
was out of sight), and `App.Run` for the ticker's rounds. The cut `SegmentedControl` of S24 wraps in the library now; Usage and API keys keep `Radio.horizontal`.

- App, fixed: a write whose answer was lost and that was pressed again (a new API key, a rotation, a new endpoint, a rolled secret) got an English-only refusal
  about "this request" on a Norwegian page and no word of what to do. It now says so in both languages, and the lists of keys and endpoints ask again.
- Library (visual): `JsonViewer.findBox` without `toolbar` puts the box in the middle of its bar when the viewer is wide (from about 600 px), with empty
  space on both sides; the tree and every other search box start at the left.
- Library (text): a form failure of the kind `Remote.conflict` is always titled "This conflicts with the current data", also for klar-go's own 409
  `alreadyDone`, where nothing conflicts. The detail under it is the application's.

## After two testers drove the app (25 Dec)

43 findings (console-1-1 to 1-20, console-2-1 to 2-23). All were real; what follows is what was decided, not what was mended.

- **Idempotency keys.** A page used to start its counter again at every load. `Api.initKeys` now keeps the last key with the request it was for, and
  `Api.takeKey context.keySeed` gives a new one for every deliberate action; the same key goes out again only while the answer to the same request is unknown. (Since 27 Dec `Context.write` and
  `Context.writeAnew`, see the last section.)
- **Questions.** `src/Ask.elm` asks before a void, an end of the subscription, a rotation without overlap, the removal of a domain, and leaving a started
  endpoint form. `src/SecretDialog.elm` holds a new secret and does not close before "I have stored the secret" is ticked. The small dialogs with one or two
  fields (add staff, plan a rollout) still close on Escape without a question.
- **The upcoming invoice** is priced by the same code as the bill run (`termsAt`), and answers `{none: "ends" | "free", on}` when none will come. A tenant created
  without a trial gets its first invoice at once.
- **The invoice list of one organisation** is a condition of its rule (`Billing.TenantScope`), so it is a chip. `?tenant=12` is still read. The event log and
  the delivery log keep their own line with "Show all".
- **Audit sentences** are stored in English, since the log is a record. A Norwegian reader gets them from `Copy.AuditSentence`; a new sentence on the server
  needs a line there, and is shown in English until it has one. A sentence written in a support session names the staff member first ("Astrid Lund as Kari Nordmann edited ...").
- **Single sign-on follows the plan**: it cannot be configured when Features says it is not included. An organisation that already has a connection keeps it, and
  Features then says that it is included.
- **README, tour step 3** said that Support may not take "Create API keys" from a role. The server has no such rule and the plan asks for none, so the sentence is gone.

Library and server library, not worked around further:

- `Klar.Kanban.disabled True` keeps the line "Choose a move button. Arrow keys choose a stage ..." above a board on which nothing can be moved, and there is no way to
  leave the move buttons out.
- klar-go's 403 for a missing permission carries the raw code in its sentence ("It needs flag.write."), `klar-go/ctx.go`. `Api.plainRefusal` replaces it here.

## After the recheck (25 Dec)

- **Restore** used to start a period on the day of the restore and skip its invoice when the old one still covered that day, so the rest was free. The invoiced
  period now goes on to its own end. A scheduled change is kept then, since its date still comes.
- **Usage after a plan change**: the plan said when usage is billed, not with which plan. It is the plan the usage was used on; in the month of the change the
  one that included the most, per metric. It is the choice that never surprises the customer, and it costs the seller at most one month of the larger allowance.
- **The end and a scheduled change** cannot both come. The end drops the change, the question says so, and resuming does not bring it back.
- **Bulk Deactivate** asks; bulk Set role does not, since it takes nobody's access away for good and is undone the same way.
- **The audit filter "Done by"** chose the kind of user and is now called Kind, like the column. A filter on a person is not built: the search field finds names.
- **A difference between two versions of a flag** is written by `Flag.Words` with `Klar.Diff.fields`. `Diff.encoded` is right for a developer, not for a reader.

Library: in an open `Klar.Drawer`, a button that is disabled by its own press (Mark loaded as read) leaves the focus on the page until the guard moves it to the
drawer. An `Escape` in between is lost. The case in `browser-shell.test.mjs` pressed twice to get past it and was red on a fast run; it now waits for the focus and presses once.

## After a fresh tester (25 Dec)

Ten findings (console-f1-1 to f1-10), all real. Nine were the application's and are mended; what was decided:

- **A refused save** takes the person to what must be changed: the first field with an error, the conflict view, or the message. `Context.refused` does it for
  forms, and a failure with no field to stand at is a toast. The same fault was in the tenant form, the plan editor, the flag rules, roles, staff, webhooks and the small dialogs.
- **The own role** cannot be changed, by staff or by a member; another person does it. It was allowed before when another administrator existed. The last
  administrator and the last Owner are still refused first, with their own message. A role changed by somebody else is followed without a reload.
- **Lists are read again** when a page is opened again. Before, a page that was left and opened again showed the rows of the first visit.
- **The seed** stops at the start of its own day, so nothing is dated ahead of the clock, whatever time of day the server starts.

Library, not worked around:

- `Klar.Table.menu` (and columns pinned at the end): closing a row menu scrolls a table that is wider than its frame all the way sideways (staff at 1280 px: 0 to 150
  of 150). The focus goes back to a button in the sticky end cell, and `css/Table.css` gives the frame `scroll-padding-inline-end` as wide as that cell, so
  the browser takes the button for covered and scrolls. With the padding off the table stays. Tried in the running app and right on all four pages:
  `.klar-table__td--menu button { scroll-margin-inline-end: calc(-1 * var(--_menu-w, 0px)) }`; cells pinned at the end need the same with `--_pin-end-w`.

## After a second fresh tester (25 Dec)

Seven findings (console-f1-1 again, console-f2-1 to f2-6). The first is the library fault above and still stands. The other six are the application's and are mended:

- **An error of one value** (`variations.0.key`, `ipAllowlist.0`) stands at the field that holds all the values. `Api.fieldUnder` finds it for a form written by hand,
  and `Api.toSubmission` renames `name.0` to `name` for `Klar.Form`. The allowed addresses of an API key had the same fault. A refusal that has no field on
  the screen is a toast with the server's own reason.
- **Event types** are explained by the server in English. `Copy.EventTypes` has the Norwegian texts; a new type on the server needs a line there, and
  `browser-webhooks.test.mjs` is red until it has one.
- **Before sign-in** the pages follow the device (`Theme.System`), as the default does after it.
- **The focus when a row goes**: an action that removes the element with the focus sends it on (`Table.focus`, `ServerList.focus` or `FocusOn`), and a button that
  waits is `Button.ariaDisabled`, which keeps the focus, not `Button.disabled`. The same fault was in bulk tags, revoked invitations, domains and sessions of
  Security, a member's sessions, the subscription's end and resume, overrides, rules and tiers.
- **Fields beside each other** are lined up at the top (`Layout.alignStart`), and the button of the row at the bottom, so an error moves no other field. The rows of the
  invitation form are laid out by the page, not by `Klar.Form`, so this was not the library's.
- **The seed** keeps every pair of times in order: nothing is used, paid, revoked or answered before it exists. `seed_order_test.go` holds the list of pairs. A new
  table with times needs a line there.

Library, not worked around:

- `Klar.Modal.close` in the same update as a focus that is sent somewhere else: its documentation says that focus outside the dialog stays there. When the opener is
  gone, the dialog's own way back can run some 10 ms after the other focus and move it to the start of the page. Seen in three of five removals of a domain on
  Security, where the focus is sent to the domain field when the new list comes. The focus is not lost, only further away.

## After a third fresh tester (25 Dec)

Ten findings (console-f1-1 again, console-f3-1 to f3-9). The first is the library fault above and still stands. The other nine are mended:

- **Someone else saved first.** `src/Conflict.elm` shows the two versions over the form and gives the merged draft back; the next save carries the newer version. A change to
  something the form does not show asks nothing: the save goes again by itself. The endpoint drawer said "Compare and choose" with nothing to compare, and so did the role of a staff
  member. A role's name, Security and a plan's details took the other version and threw away what was written. They all use the same module now.
  The tenant, the platform settings and the flag editor had views of their own, and keep them.
- **Security** saves one card at a time. What is written on the other cards stays; a save used to reset them.
- **The focus**: a wrong two-step code goes back to the first box. A staff member who is switched off or on moves in the list (the active come first), so the menu
  button lost the focus when its row moved; it is given back when the new list comes. The same goes for a note after it is posted. A refused save on Security, the
  password, the name on Profile, a new role, a plan change and a new rollout goes to its field.
- **The search** finds a word inside a name, not only the start of it. The middle of a word is still no hit. A key found by its prefix opened an organisation with the
  key's number, and keys and requests were left out of the Search page; both are mended.
- **Compare versions** has every price in every currency and the tiers of each metric, with a switch for the differences only.
- **Numbers in the plan editor** are written in the reader's language, and follow a change of language while something is typed.
- **A closed organisation** offers a member only what the member may do.
- **English dates in a server message** stay ISO, as the English date field writes them; the Norwegian message has the Norwegian form.

## After the closing check (26 Dec)

Six findings (console-g1-1 to g1-6), all real and all the application's. They are mended:

- **Single sign-on** uses `Conflict` like the other forms (`Page.Sso.Draft`). The page keeps the connection the form was written against, and a save carries the version of that one.
  The same change was also lost another way: a Test read the newer connection, and the next save wrote over it without a question. Any newer connection now opens the comparison when
  it differs from what is written. The certificate is compared without the spaces around it, since the server trims them.
- **The focus on a control that turns itself off.** The role of a member is `Select.readOnly` while it is saved, not `disabled`. Save and Discard of the matrix, and Save of a role, are
  `Button.ariaDisabled` when nothing is changed. The steps of single sign-on send the focus to the button that takes the place of the pressed one, and the save bar of a flag sends it to
  the switch. Left as it is: undoing the last change of a flag with the Undo button removes the bar with the button in it.
- **"Reload and try again"** is gone from the server's messages. For a member and the matrix it was not true. For a rollout it was: the drawer and the board kept the old version, so every new
  try was refused. They now take the rollout that comes with the 409.
- **A plan's limits**, name and description show their own error, with the focus on the first. `PlanWrite.badLimits` names the limits; the server has one error for all of them.
- **The search** answers `more`, the kinds that have more hits than it holds, and the heading then says "the first 8". The palette shows no number and is unchanged.
- **A message in the outbox** is closed with Close.

Three more (console-g2-1 to g2-3), found when the six were checked, all real and the application's. They are mended:

- **A change that someone else has saved already** leaves the draft of the matrix, and so do the changes of a role that is deleted meanwhile (`Page.Roles.Draft.rebase`, run on every matrix
  that is read). The page says that nothing is left to save, Save and Discard are off, and the page can be left without a question. The matrix comes with the 409, so it is not asked for again.
- **The focus after a step of a rollout** goes to the button for the way on (`Page.RolloutParts.focusAfter`), never to Roll back, which took the place of the pressed button. The question about a
  roll back closes when someone else has ended the rollout. Left as it is: Resume of a subscription and Cancel at period end take each other's place on Billing, as the two sides of one
  switch, and the second asks first.
- **The amounts in the outbox** are written as English writes them, "USD 2,917.00", like the messages. A message is stored as it was sent, so the demo database must be made again to
  change the old ones. A template that is rewritten in Norwegian in the platform settings still gets the English amount: the product has one text per message, not one per language.

## The shared core of the server and the client (27 Dec)

The preferences, the saved views, the inbox, the `Idempotency-Key`s and the reading of answers moved to klar-go and `Klar.Api`. What the application did wrong before, and does
right now:

- **A corrected form after a lost answer** went out with the old key and was refused (`idempotencyKeyReused`). A key belongs to a body and an address now.
- **A save of the views could be overtaken by a read**, and a save that failed was not told. `Page.ListViews` keeps the two apart, says when a save failed and can try it again.
- **"Make default" on a fixed view** (Trials, Failed) was gone at the next visit, since those are not stored. The key of the view is stored beside the person's own, the same in both
  languages.
- **Somebody else in the same tab** got the pages of the one before, saved views among them. Another person starts from empty pages, and an answer that was asked for in another session is
  dropped (`Main.From`).
- **Taken slug**: the wizard's question to the server put the slug in the address as it was typed. It is encoded now.

A trap of the port, mended: `Klar.Api.settle` keeps the key of a write whose answer was lost until that very write is answered, one key per address. "Off" (lost), "on", "off" then sent the first
key again, the server gave its first answer, and the page said "off" while the person was still active. A press that sets a state takes a
new key each time now (`Context.writeAnew`): staff, members, invitations, endpoints, the subscription, overrides, features, single sign-on, plans, and the bulk changes. It also holds when somebody else pressed "on".
For it to be harmless the server had to take the second press well: turning off what is off, or revoking what is revoked, was a 409 and is 200 with nothing changed and nothing in the log (`Ctx.asItIs`,
`switch_test.go`). Before that, one success ended the key of every write of the page that was still open, so an invoice whose answer was lost could be made twice after something else had
succeeded. What adds something keeps its key until the server has answered it, and a dialog that is opened again starts with new ones.

**A save that was on its way when the session ended locked the form.** The draft is kept for the same person, but the answer to the save is dropped, so "Save" waited for ever. The draft stops waiting when
the session ends (`TenantEdit.kept`, `TenantNew.kept`), and the next press is the same write with the same key.

What is different, on purpose:

- The names of the fixed views were in the server's answer; they are the client's now, and follow a change of language at once (`Pages.reworded`).
- A notice can be dismissed. "Mark as read" sends the ids that are shown, so a notice that comes meanwhile stays unread, and it is marked when the server has said so.
- The inbox is ordered by id. Migration 20 gives the notices new ids in the order of their times. A row that held no JSON object is left behind (preferences, views) or keeps the notice
  and loses its values.
- The language a person has stored wins over the browser's on the server. In a support view the server keeps no preference, so a language chosen there would stand on the screen while every
  message from the server stayed in the stored one. The Appearance page says that nothing can be changed there, and the palette leaves the language and the dark mode out.
- In a support view the whole inbox is closed, also for reading, and the bell is not shown: it is the member's, not the organisation's.
- klar-go writes the audit rows `preferences.update` and `savedViews.update`. The log tells both in both languages. They have the kind of actor, which is computed, but no address and no
  device: those are in `audit_context`, which only the application's own handlers write.

Left as it is:

- Asking again for the resend of many deliveries, or for a new secret, is the same write until the server has answered: the dialog closes before the answer, so a second dialog is the retry.
- The preferences and the saved views go through `Klar.Api.savePreferences` and `saveViews`, which take a new key at each press; klar-go writes nothing when they are as before.
- The text of a 422 that is told outside a form is what the fields say, not the server's summary.

## Pressed twice, links and the bell (27 Dec 2026)

- **A press repeated after a lost answer wrote a second row in the log**, though nothing changed: an override and overrides in bulk, the payment
  demo, bulk changes of organisations and members, the end of a member's sessions, the billing run, the move of subscriptions, a settled note, a profile,
  support access, and a check of a domain or of single sign-on with the same outcome. Each looks first and answers as the first time (`Ctx.asItIs` or
  `NoAudit`, `server/pressed_twice_test.go`). "24 hours" or "7 days" of support access asked for again within a minute is the same press.
- **Four more answers held a secret that klar-go kept for a repeat**: the links of new and resent invitations, the owner's link of a new organisation, and the
  secret of an authenticator. They call `Ctx.NoReplay`. The page says that it was done, that the link is gone, and how to get a new one.
  Browser case in `browser-invitations`. Two identical requests at once now give 201 and 409, where they gave the same 201 twice.
- **A mark of the bell that failed looked like a failed read of the inbox.** The inbox stays as it was now, and a toast says that the
  notifications were not changed. Browser case in `browser-shell`.
- **Somebody who never chose a language got that of the person before them on the page**, while the server answered in the browser's. The page
  takes the browser's too, for the language, the mode and the density. Browser case in `browser-shell`.

## What did not reach the server (27 Dec 2026)

- **A sign-out that did not reach the server showed the sign-in page**, while the session lived on for whoever reloaded the page. The person stays
  signed in now and is told so; only an answer of the server, or a 401, signs out. Browser case in `browser-shell`.
- A demo switch that fails says so.
- A mark of the bell without an answer may have been carried out, so its text says that it is not certain. Only a refusal says that nothing was changed.
- Open: about twenty answers do not say which organisation or record they are about (`Page.Security`, `Page.Sso`, `Page.Role`, `Page.PlanEdit` and others). When
  the person opens another one before the answer has come, it is told there. A page keeps what it holds per record, and Undo must reach a page that is no
  longer open, so the answers need the id one by one.
