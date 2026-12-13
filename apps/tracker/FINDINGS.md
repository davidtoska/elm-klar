# Tracker: Klar findings

Friction met while building Tracker on the public Klar API. Each entry: what, where, the
workaround. The library was not changed. These come from the first slices (Go server, Elm
shell, backlog and issue detail). The Elm client compiles and passes `klar-lint`, but it has
not yet been driven in a browser.

## Open

1. **Icon names cannot be searched from the module reference.** I guessed `Icon.listChecks`
   (it does not exist; `Icon.list` does). The compiler suggested close names, which was
   enough. Where: `Klar.Icon`, 500 icons spread over 16 `Klar.Icon.*` modules.
   Workaround: used `Icon.list`.
2. **Server filters outside the table need hand-wired refetching.** The backlog has filters
   (project, type, priority, scope) that are not `Table` filters, so a change must also reset
   the table to page 1 and refetch. Where: `Main.filterChanged`. Workaround: compare
   `Select.value` before and after `Select.update`, call `Table.setPage 1`, then
   `reloadIssues`. `Klar.ServerList` is the documented answer; it was not used in this slice,
   to learn plain `Table` wiring first. The next slice should try `ServerList` and record
   whether it removes this code.
3. **Path routes with `AppShell` need a server fallback.** `SideNav.item` hrefs are
   addresses such as `/issues`, so the Go server must serve `index.html` for every non-API
   path (it does, in `ServeHTTP`). The guide shows `#/route` hrefs; path routes work with
   `AppShell.onUrlRequest` but this is only implied.
4. **A session is not really a `Remote`.** To read "is there a session" I use
   `Remote.toMaybe` (and `Remote.isLoading` for the spinner), with `Failed unauthorized`
   meaning "show the sign-in screen". It works, but sign-in and sign-out are transitions the
   type does not describe.
5. **`PageHeader.title` and `RemoteView.view` split the page.** The `h1` must be outside
   remote content (guide), so an issue page shows the key as title and the issue title as
   subtitle until the data is there. A detail page whose real title is remote data cannot
   make it the `h1`.
6. **`Select` keeps its value in the state but its options in the view.** After loading an
   issue, `Select.setValue (Just status)` is called on a state that may not have seen the
   options yet. To check in the browser that the label renders on first paint.

## Checked and fine (by compiling and linting only)

- `Table` in server mode: `Table.server`, `Table.remote`, and `Table.query` compared before
  and after `Table.update`; `Table.columnName` matches the server's sort names directly.
- `Remote.refresh` and `Remote.settle` with a generation number in the reply message drop
  stale answers.
- A comment draft keeps one `Idempotency-Key` until its text changes, so a retry after a
  network failure repeats the same write.
- `Settings.withMode` and `Klar.stylesheetFor` give the light and dark theme without CSS.
