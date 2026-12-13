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
