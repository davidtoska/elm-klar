# RealWorld: documentation-only Klar consumer

Date: 26 October 2026.

This experiment builds a cohesive application from `AI.md` and generated public
references. It does not open Klar component implementations, import private APIs,
or repair the library. RealWorld provides an independent feature list rather than
a list of components to demonstrate. The requested dummy login is intentional.

## Assessment for 1.0

Klar was sufficient to implement the exercised RealWorld flows without application
CSS, third-party Elm packages, ports or copied widgets. The public documentation
supported compilation and browser verification. Forms, retained remote data,
Markdown, overlays and guarded navigation worked together in an actual HTTP/SQLite
consumer. No confirmed library correctness defect remains from this experiment.

This is positive evidence for the existing API, not a release certification. The
highest-value follow-up is to settle the form/Markdown composition contract and
write a short recipe for it before promising the public API in 1.0. The comments
and editorial layout suggestions below are optional extensions, not blockers.
Compatibility, accessibility beyond the checked DOM/keyboard behavior, other
browsers, and every public module still need their own release evidence.

## RW01 — MarkdownEditor does not bind directly to a declared Form

**Observed API gap; medium priority.** `Form` documents `textInput`, `textArea` and
`tagInput` bindings, but no Markdown-editor binding. `MarkdownEditor` has its own
opaque state and message. The article body needs both Markdown tooling and the
form's dirty state, required rule, server field errors and submit snapshot.

The app uses a required `Spec.text` field, initializes the Markdown editor with
`Form.domId` of that field, copies `MarkdownEditor.value` into `Form.set` on update,
and gives the editor read-only state while the form saves. `Spec.serverKey "body"`
maps RealWorld errors. `Form.problems` supplies the visible field error after a
small app-owned touched/submit flag. This compiles and works, but means two states
and explicit synchronization for one logical field.

Recommendation: decide whether to add `Form.markdownEditor`, or document this
composition as a supported recipe, including error timing, focus IDs, submission
locking, hydration when editing an existing record, and stale-response rejection.
Do not add an unrelated rich-text framework for this case.

Resolved: `Form.markdownEditor` binds the editor to a declared `text` field; the
app now uses it and keeps no editor state or touched flag of its own.

## RW02 — CommentThread is a discussion thread rather than a flat article list

**Scope mismatch; low priority.** Its public API supports reply context, plain
author strings and per-comment actions. There is no documented flat-only switch
or author-link renderer. RealWorld needs flat comments and navigation to the
author's profile.

The app composes `RemoteView`, `Card`, `Avatar`, `Link`, `Markdown` and a declared
comment form. That preserves author permissions, retry states and normal links
without custom styling. It does not claim to have exercised `CommentThread`.
If the library wants that component to cover flat discussions, consider explicit
reply enablement and author metadata. Otherwise clarify this choice in its
`Do not use when` guidance; composition is a reasonable answer.

## RW03 — An editorial feed is a composition, not a table

**Recommendation, not a missing component.** `CardList` is documented around
labelled record fields and selection. `ListItem` is a dense row. An article preview
needs a byline, heading, introduction, tags, reading link and favorite action.

The app uses `Card`/`Layout`/`Text` and renders the remote composite payload
`{ articles, total }` through `RemoteView`, with `Pagination` beside it. This also
keeps the count available for server paging. A short recipe explaining this
choice would help more than adding a Conduit-specific component. RemoteView's
blanket advice to use ListItem for lists could mention composite/custom layouts.

## RW04 — Focus contracts work, but application choices still matter

**Verified behavior and consumer corrections.** Refresh and failed refresh keep
the existing nodes. A focused favorite button survives the transition once the
application uses `Button.ariaDisabled`; native `Button.disabled` correctly drops
focus, exactly as its documentation warns. Retry moves focus to the stable region.

Confirmation cancellation returns to its opener. After deleting that opener,
the overlay falls back to a recent surviving focus target, as documented by
`Overlay`/`Modal`. The first app draft batched a competing `Klar.focus` with
`ConfirmDialog.close`; the overlay's fallback subsequently won. The app now
focuses the comments region after posting, and lets the dialog restore focus.
There is no arbitrary timer or new focus implementation.

These were consumer mistakes. A confirmation example that explicitly deletes
its opener and explains fallback would make the composition easier to learn.

## RW05 — The public form/HTTP boundary worked without shortcuts

**Verified strength.** Declared fields, dirty state, submit tickets, `Form.finish`,
field-key mapping and the shared submission status handle both HTTP failure and
422 rejection. The draft remains editable after failure; the server's occupied
username error appears at the correct field. The app owns record/request epochs
and ignores an older topic response after navigation. A session-changing request
is tracked separately from page replies so browser Back cannot leave the client
believing it has a different identity from its cookie.

The application still has transport/domain code. That is appropriate for a
transport-neutral library. An example like this is useful evidence of the actual
boundary; none of its Go endpoints belongs inside Klar.

## RW06 — Documented installation and component discovery were sufficient

**Verified strength.** The pre-publication `../../src` fallback and Calendar's
documented Elm dependency set compiled. There are only official Elm dependencies.
Go has one direct external dependency, a pure Go SQLite driver; its transitive
dependencies remain visible in the module files.

Minor authoring mistakes included initially guessing the module name `Confirm`
instead of looking up `ConfirmDialog`, expecting button-shaped navigation links
to have the button role, and asserting focus before the documented asynchronous
focus command had run. These are not Klar defects. Reading the index and full
relevant contracts resolved them without implementation access.

The first custom Markdown binding displayed a required error on an untouched
field because `Form.problems` intentionally reports all problems, including
unvisited fields. A touched/attempt flag corrected the app; this is part of RW01's
composition cost, not a false promise in the documentation.

## Verification limits

The app's `verify` command checks exposed imports/no custom CSS, formatting, an
optimized Elm build, Go HTTP/SQLite tests and browser workflows. The automated
browser checks cover page headings, duplicate IDs, missing ARIA references,
horizontal overflow, Markdown keyboard formatting, leave-guard actions, modal
focus, retry focus, retained data, rejected saves, stale responses, sessions,
CRUD and layouts at 1440, 1024 and 390 px. Screenshots were also inspected.

The backend tests exercise resource ownership, idempotent favorites/follows,
filters and counts, paging, duplicate titles, cascade deletion, malformed input,
profile validation, cookies/logout and persistence after reopening SQLite.

This does not test real authentication (deliberately absent), production hosting,
all Markdown constructs, screen-reader speech, every locale, Firefox/Safari,
concurrent-edit resolution or load. A screenshot immediately after switching theme
captured an in-progress CSS transition; a settled screenshot and computed styles
confirmed readable dark controls. That was a capture-timing issue, not a verified
dark-mode defect.

## Verification result

- `npm --prefix apps/realworld run verify`: passed, including 11 Go tests and
  18 browser workflows. No unexpected JavaScript/console errors were collected.
- `npm run verify:apps`: passed for Kitchen Sink and RealWorld.
- Public consumer import checks, text/format checks and `git diff --check`: passed.
- The broad repository run passed 11,473 library tests, 165 website tests,
  documentation/API checks, compiler tests, Calendar server/integration tests,
  Calendar's 11 Elm tests, and the website/application builds.
- The three-app startup/link/shutdown browser test passed. Adding the third Go
  app exposed a too-short Calendar startup deadline; it now matches the 60-second
  website startup budget and uses a separate RealWorld database. An observed
  Windows `DevToolsActivePort` write-lock race is retried by the shared test driver.
- The parallel browser batch subsequently reported two 401 responses in the
  existing Workplace logout workflow (`api/collaboration` and
  `api/connections/google`). That test passed when rerun alone. This remains an
  intermittent broad-suite limitation; there was not one uninterrupted green
  `npm run check`. No Calendar/Workplace application behavior was changed.
- `check:rules` still reports 19 convention findings outside this application
  (report-only mode). These were not investigated through component source in
  this experiment. `check:compat` was not run; this was not a release pass.

The experiment leaves all Klar component implementations unchanged and creates
no commit, tag, push or published package.

## klar-go (K1, done)

The server is klar-go: database, migrations, sessions (cookie `conduit_session`, plus
`Authorization: Token` through Config.SessionHeader), Idempotency-Key replay, request checks,
security headers, static files and the error body (Config.ErrorBody maps to
`{"errors":{field:[msg]}}`, so the RealWorld wire format is unchanged). Profile, article(s) and
comment GETs are klar.Anyone, the feed klar.SignedIn, login a klar.Public Query ending in
c.SignIn, register a klar.Anyone change. Migration 2 drops the app's own sessions and
idempotency tables (no audit rows existed; sessions end once).
Consequences: browser changes need an Idempotency-Key (Api.elm sends one on every change; header
clients may omit it); body-less POSTs send Content-Type application/json; a missing record is
c.NotFound() (ErrorBody keeps the text "Not found."); request bodies declare every spec field
(Decode rejects unknown ones); the Elm boot script moved to public/boot.js (CSP script-src 'self');
unknown paths without an extension now get index.html. GET /api/user returns the token only to a
request that sent an Authorization header.
