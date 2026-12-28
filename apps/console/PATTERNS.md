# Console patterns: which file to copy

Every later slice copies one of these. Paths are under `apps/console/`.

## Client

| Need | Copy | What it shows |
|---|---|---|
| A server list | `src/Page/Tenants.elm` | `ServerList` with the query in the address (`enter` reads it, `follow` writes it with `Replace`), the filter bar mapped to one parameter per filter (`Api.Tenants.listParams`), `Api.listUrl`, a 401 checked before `ServerList.got`, the CSV export link from the last request, saved views (`viewsSource`, `fixedViews` and `ViewsMsg`; `src/Page/ListViews.elm` reads them before it saves, and keeps the two apart), quick pills (`FilterBar.quick`) |
| A bulk action (client) | `src/Page/Tenants.elm` (`bulk`, `bulkActions`) | `Table.bulkActions`, `ServerList.target` to ids or `matching` (the list's parameters, `Api.Tenants.BulkTarget`) + `except`, then clear the selection and `ServerList.refresh` |
| A detail page | `src/Page/TenantOverview.elm` | `Remote.refresh` / `Remote.settle` on re-entry, `RemoteView` with retry, `DescriptionList`, `Stat`, "Recent activity" `Timeline` from the record's `trail` |
| A dialog action | `src/Page/TenantOverview.elm` (`Ask`, `Confirm`, `Transitioned`, `overlays`) | `SplitButton` (next step first, the rest behind the arrow), `ConfirmDialog` with a `TextArea` reason, `typeToConfirm` for the destructive step, the request run in the dialog (`setBusy`, `setFailed` shows the server's message, `close`), the write made by `Context.write` and its answer given to `Klar.Api.settle`, which keep the Idempotency-Key; a press that sets a state (off and on, revoke and restore) is made by `Context.writeAnew`, and the server answers 200 when it is so already (`Ctx.asItIs`); a dialog that makes something starts with new keys when it is opened (`KlarApi.keys ""`, seeded at the first write) |
| A route form | `src/Page/TenantEdit.elm` | `Form.Spec` with `serverKey`, `Form.submit` / `Form.finish` with `Api.toSubmission` (a 422 lands on its field), 409 `conflict` into `ConflictResolver` (base, yours, theirs), `isDirty` for the guard |
| Leaving unsaved work | `src/Main.elm` (`LinkClicked`, `GuardMsg`, `ShellMsg`) + `Pages.isDirty` / `discard` / `keepDraft` | `LeaveGuard` answers clicks, the shell reports the address; only `PagesMsg` sets the dirty flag; "Leave" discards; a 401 keeps the draft (C13) |
| Page overlays | `Pages.overlays` | a page's dialogs go to `AppShell.overlays` through Main, never inline |
| Texts | `src/Copy/<Area>.elm` | one function per text, `Locale.pick` with `nb` and `en` |
| Decoders | `src/Api/<Area>.elm` | records and decoders only; `Klar.Api` makes the request and `Transport.send` sends it |
| A new route | `src/Route.elm`, `Pages.shown`, `tests/RouteTest.elm` | the route, its permission, the round trip test |

A page module has `Model`, `Msg`, `init`, `enter : Context -> ... -> ( Model, Cmd Msg, List Out )`,
`update` with the same result and `view : Context -> Model -> { header, body }`. It asks Main for
everything else through `Context.Out` (`Notify`, `Go`, `Replace`, `SessionEnded`, ...).

## Server

| Need | Copy | What it shows |
|---|---|---|
| A list endpoint | `server/list.go` (`tenantList`) | one SQL builder for list and export, unknown sort 422, `LIKE ... ESCAPE` |
| A versioned update | `server/tenant_write.go` (`updateTenant`) | version check, 409 `conflict` with `current`, field errors in both languages, audit with changes |
| A state change | `server/tenant_write.go` (`transitionTenant`) | the `transitions` table, 409 `invalidTransition`, reason and typed confirmation rules |
| A bulk action | `server/bulk.go` | `bulkTarget()`: ids or `matching` + `except`, at most 500, per-id results |
| A CSV export | `server/export.go` | the list's own query, BOM, `Content-Disposition`, a cut line at the limit |
| Preferences, saved views, notifications | `server/server.go` (`servePersonal`), `server/notifications.go` | klar-go serves them; the app names the lists and sends the notices with `klar.Notify` |
| A route | `server/routes.go` | kind, method, pattern, scope, permission, handler in one table |

## Tests

- Go: `server/tenant_write_test.go` (a table of every transition pair; a 409 with `current`).
- Elm: `tests/RouteTest.elm` (round trip of every route), `tests/ApiTest.elm` (`listUrl`, `toSubmission`).
- Browser: `scripts/browser.test.mjs`, the cases C6, C7, C12, C13, C15, saved views, bulk tag, quick pills and the lifecycle case: change
  through the UI, then assert the server state through `api`.
