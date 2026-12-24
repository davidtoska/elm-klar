# Standalone applications

All applications in this directory must use Elm clients, Go HTTP servers and SQL
persistence with SQLite. Node.js is build and test tooling, never an application
server. Keep each application independently runnable.

Consume Klar through `../AI.md` and the generated references in `../ai/`.
Do not import `Klar.Internal.*`. An application experiment must document its
verified boundaries and findings, including application workarounds, in its own
directory. Do not fix the library while measuring the consumer experience.

## klar-lint

`npm run lint:apps` runs `scripts/klar-lint.mjs` on each application's `src` (and its own
`--self-test` against `scripts/lint-fixtures`). It reports known AI-builder mistakes from
`../AI.md` that the compiler cannot see: overlays not given to `AppShell.overlays` or
`Overlay.host`, `Shortcut.subscription` without `Shortcut.listen`, `style`/`class` passed to a
Klar component, `Remote.fromResult` on data that is refreshed, an `h1` inside `RemoteView.view`,
`Table.selectedIds` in a server table without `Table.selection`, `Submission.view` without an
error summary, an opener without an id, and `ServerList.setParams` with a name that
`ServerList.setParamNames` does not declare. Warnings (printed, never failing the run) include
`Layout.gap 16` (the number counts steps of 4 px) and a `label` given to a control of `Klar.Form`
(it is ignored; `Spec.label` names the field). Each finding names the fix.

A finding that has been read and found sound carries, on one of the three lines above it:

    -- klar-lint: verified <why it is sound>

The reason is required, and a marker with no finding under it is an error.
