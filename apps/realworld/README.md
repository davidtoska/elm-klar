# Conduit / Klar RealWorld

A complete local publishing demo built with Elm, the public Klar API, Go and
SQLite. It follows [RealWorld's functionality](https://docs.realworld.show/implementation-creation/features/)
and [resource API](https://docs.realworld.show/specifications/backend/endpoints/),
with Klar's visual design and deliberately password-free demo identities.

## Run

From the repository root:

```sh
npm ci
npm --prefix apps/realworld ci
npm run realworld
```

Open [http://127.0.0.1:8092](http://127.0.0.1:8092). Choose **Try the demo**, then
**Continue as alex**, **morgan** or **sam**. No password, real email, external
account or provider is needed. You can also create another fictional identity.
The session survives reloads in an HttpOnly cookie. **Settings → Sign out** ends it.

Go 1.26 or newer must be on PATH, or set `KLAR_GO` to the executable. Repository
tooling can also use the existing portable Kitchen Sink toolchain when installed.
There are no app-specific compiler downloads. The root npm installation supplies
Elm and elm-format; this app's only npm development dependency is Playwright.

`npm start` at the repository root builds the website and all three Go apps. The
Applications page opens this one through `/realworld-app/`, which redirects to its
assigned loopback port. `KLAR_REALWORLD_DB` overrides the database used by that
launcher. For standalone flags, build the client and run Go directly:

```sh
npm --prefix apps/realworld run build
cd apps/realworld
go run ./server --addr 127.0.0.1:8092 --db data/realworld.sqlite --public public
```

## Try the application

- Browse the global feed, choose a topic, and move between pages. URLs retain filters and paging.
- Choose a demo identity and follow an author. **Your feed** contains their articles.
- Favorite an article; find it again under **Your profile → Favorites**.
- Write an article with a description, Markdown body, live preview and tags. Edit or delete your own articles.
- Read an article and add a Markdown comment. Delete your own comments through a confirmation dialog.
- Edit the demo profile, bio, email and optional HTTPS avatar URL. Initials work without external images.
- Try light/dark mode and a narrow window. Leave an unsaved editor to exercise **Stay / Leave**.

The first start seeds three identities, 18 articles, six topics, favorites,
a follow and a comment. `data/realworld.sqlite` persists actual mutations across
server restarts. Test runs use separate databases under ignored `test-results/`.

## Dependencies and boundaries

The Elm client uses Klar and only official `elm/*` packages, including `elm/http`
at the application boundary. There are no ports, handwritten CSS, custom keyboard
handlers, or JavaScript adapters. The HTML only mounts Elm. Before publication,
`../../src` supplies the documented Klar installation; no private module is imported.

Go uses `net/http`, `database/sql` and the standard library, plus one direct
dependency: `modernc.org/sqlite`. Its transitive dependencies are pinned in
`go.mod` and `go.sum`; this is not a zero-dependency Go binary. The pure Go driver
avoids requiring a separate SQLite process or C compiler. Node runs build and test
tools and launches Go; it does not implement the application API.

Identity selection is deliberately impersonation for a local demo. The server
refuses non-loopback bind addresses, rejects cross-origin requests, and enforces
article/comment ownership for the selected identity. This is not production
authentication. Do not enter private details or expose it through a public proxy.

Intentional differences from the official RealWorld specification:

- Login selects a demo username; registration only needs a new fictional username.
  There are no passwords or JWTs. Opaque, expiring server sessions support the
  `Authorization: Token …` header as well as the browser cookie.
- Profile emails use `@example.test`; no mail is sent.
- The interface uses Klar rather than the supplied Conduit CSS theme. Routes use
  `#/article/...`, `#/editor/...`, `#/profile/...`, `#/login`, `#/register` and `#/settings`.
- The app is same-origin. It is not configured as a public, interchangeable CORS backend.
- Articles support editable tags. List responses omit Markdown bodies, matching
  the current RealWorld response format.

Unsaved drafts survive failed HTTP requests and guarded in-app/history navigation.
They are in memory: a browser reload, tab close or server/browser crash does not
restore an unpublished draft. Updates use the last successful write; there is no
multi-user conflict resolution. A failed connection after a successful create can
leave an uncertain outcome; every change carries an Idempotency-Key, so a repeat is replayed. These are app
boundaries, not claimed library guarantees.

## Verify

```sh
npm --prefix apps/realworld run verify
```

This audits public imports and the no-CSS boundary, validates formatting, builds
optimized Elm, runs Go tests, and launches an isolated Go/SQLite instance for
browser workflows. Chrome is used by default. Alternatively install Chromium
with `npx --prefix apps/realworld playwright install chromium` and set
`PLAYWRIGHT_CHANNEL=chromium`.

Browser screenshots, event traces on failure and `report.json` are written under
`test-results/`. The suite checks real keyboard actions, focus, IDs/ARIA references,
desktop/1024 px/390 px layout, transport failures, stale replies, forms and persisted
mutations. It does not claim an official RealWorld certification or a screen-reader,
cross-browser, security or load-testing audit. See [coverage.json](coverage.json)
and [FINDINGS.md](FINDINGS.md) for evidence and limits.

## Consumer experiment

The application was authored from [AI.md](../../AI.md), the generated module
index/references and the upstream RealWorld specifications. Klar component source
was not opened or modified. Compiler diagnostics and rendered DOM observations
were allowed. Existing consumer READMEs/findings established the reporting format;
only launch/build tooling and the website's application listing were read for
repository integration. The compiler and repository checks naturally read source.
