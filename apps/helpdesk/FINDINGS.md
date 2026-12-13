# Helpdesk: consumer findings

Klar friction met while building Helpdesk on the public API only. Each item says what,
where, and the application workaround.

- `ServerList.Request` carries a `Rule` tree that the backend must walk by hand
  (`Main.ruleValues`). Workaround: collect the values of "is" and "is any of" conditions per
  field, limited with `Rule.withOperators [ Is, IsAnyOf ]`. A `Rule.valuesOf` would cover the
  common case.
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
- A 401 inside a `ServerList` answer cannot be intercepted, because `got` takes a
  `Remote.Problem`. The table shows the failure instead of returning to sign-in.
- Times are strings: `Date.fromIso` reads only the date, so `Fmt.posix` adds the time of day
  by hand. `Format.duration` takes milliseconds, which the name does not say.
- Minor: the progress output of `elm make` makes errors hard to read when piped, and
  shadowing rules reject common lambda names.

## Verified boundaries (slice S1 + S2, 13 Dec 2026)

- `go test ./server` passes (13 tests; the full 10 500-ticket seed runs twice).
- `elm make` succeeds; the client was opened in a browser for sign-in, the ticket list and
  ticket detail. Norwegian, dark mode and keyboard-only flows are not yet checked.
