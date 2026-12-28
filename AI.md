# Building an application with Klar

Klar is an Elm toolkit for precise, data-dense applications. Build the interface with Klar and your own Elm; keep business logic and transport in the application.
For work on the library itself, read [AGENTS.md](AGENTS.md).

## Read only what you need

1. Read this guide for the conventions and local setup.
2. Pick modules from the cheat sheet below, or search the one-line purposes in
   [ai/modules/README.md](ai/modules/README.md): `grep -i "calendar" ai/modules/README.md`. The full index
   ([ai/klar-index.json](ai/klar-index.json), 170 KB) has `keywords`, `whenToUse`, `whenNot` and `related`; search it, never read it whole.
3. Read the selected module reference: `ai/modules/Klar.<Name>.md` (`Klar.Table.md`, `Klar.Form.Spec.md`).
   Its "Signatures" block comes first and is enough to start; read the prose only for the parts you use.
   References hold signatures, defaults, examples and the public contract, generated from Elm docs.
4. Use the [standalone applications](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/README.md) for complete consumer wiring: [Kitchen Sink](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/kitchen-sink/README.md)
   (broad API), [Calendar](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/calendar/README.md), [RealWorld](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/realworld/README.md) and
   [Harbor](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/harbor/README.md), each with an Elm client, a Go HTTP server and SQLite.
5. A full-stack application: [klar-go](https://github.com/davidtoska/klar-go) is the Go server (sign-in, permissions, writes, lists, errors, preferences, saved views, notifications). See the klar-go README and package docs. The Elm side is [elm-klar-api](https://github.com/davidtoska/elm-klar-api) (`Klar.Api`): "A klar-go server" in the [HTTP guide](https://github.com/davidtoska/elm-klar-api/blob/main/HTTP.md). Use `Klar.Api.client`/`send` and `Klar.Api.ListViews` directly.

Do not depend on library internals or copy its implementation. For Go/SQLite integration see the [kitchen-sink consumer](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/kitchen-sink/README.md) and its [findings](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/kitchen-sink/FINDINGS.md),
the [HTTP boundary guide](https://github.com/davidtoska/elm-klar-api/blob/main/HTTP.md) (queries, uploads, the `Idempotency-Key` of a write) and the [recipes for common screens](website/RECIPES.md).
Starting from nothing: copy the one compiling `Main.elm` in [website/STARTER.md](website/STARTER.md) (shell, routes, settings, table, form, overlays). `website/` (STARTER, RECIPES, HTTP) and standalone applications live in [elm-klar-apps](https://github.com/davidtoska/elm-klar-apps).

## Task to module (each is `Klar.<Name>`)

- Page frame, navigation, language and zone: `AppShell`, `SideNav`, `PageHeader`, `Settings`, `Locale`
- A list of records: `Table` (group with `Table.groupBy`; millions of server rows by scrolling: `Table.serverScroll`); server paging and filters: `ServerList`; a short list: `ListItem`; editable like a spreadsheet: `DataGrid` (removable rows: `DataGrid.onRemove`); a percentage or a series per row: `Table.progress`, `Table.trend`
- Loading, failure and retry for any data: `Remote` and `RemoteView`
- Edit a record: `Form` with `Form.Spec` and `Form.Submission`; pickers `Select`, `DatePicker`, `MoneyInput`
- Details beside a list: `Drawer`, `Modal` (a form in one: recipe 29), `ConfirmDialog`; notices `Toast`, `Alert`; a bell with the person's notices: `Indicator.count` around a `Popover` in `AppShell.actions`, `NotificationCenter` inside it, data from `Klar.Api.inbox` and `NotificationCenter.bell`
- A hierarchy (regions, folders): `Tree`; a pick from a hierarchy inside a form: `TreeSelect`
- Numbers and charts on a dashboard: `Stat`, `Chart` (line, bar, combo, scatter, heat map; dates on a time axis), `Card`, `Layout`, `Text`
- Fields and values of one record: `DescriptionList`; badges and tags: `Badge`, `Tag`
- Dates, money, display text, icons: `Date`, `Money`, `Format`, `Icon` (icons by meaning: `ai/icons.md`; server timestamps: `Date.posixFromIso`/`posixToIso`)
- A planned date per record, a booking calendar: `TimeGrid` (month of `AllDay` events, `readOnly True`); choosing a date: `DatePicker`
- Two people edited the same record (409): `ConflictResolver`; history: `AuditLog`, `Timeline`; files being sent: `UploadQueue`
- Work that moves between stages: `Kanban`; a queue handled one by one: `WorkQueue`; who must approve and who has: `ApprovalFlow`; a record's states and the events allowed now: `StateMachine`
- Keys for the whole application: `Shortcut`; their help sheet: `ShortcutHelp`; Ctrl+K: `CommandPalette`

## Component conventions

- A stateful component has `State`, `Msg`, `init`, `update` and `view`. Keep its state in your model and map its command with `Cmd.map`.
  Read its value before and after `update` to react to changes; there are no out-messages.
- View-only components take attributes and required content:
  `Button.view [ Button.primary, Button.onClick Save ] "Save"`.
  The last repeated attribute wins, except state flags, which add up.
- The string passed to `init` is a DOM id, unique on the page. Keep DOM ids and table column ids as named values.
- Domain ids are your own types, shared through one `Klar.Ids` per type. Use `Ids.make`, `Ids.list`, `Ids.string` or `Ids.int` as appropriate.
- Put `Klar.stylesheetFor model.settings` once in the view (`Klar.stylesheet`: default settings).
  Use `Klar.Layout`, `Klar.Text` and typed themes; no own CSS, class names, style strings or copied components. A lone
  `Button` in a `Layout.stack` stretches: put it in `Layout.row []`. Two `Text.text` side by side in a row or stack run together
  as one word, whatever the gap: use `Text.paragraph`, `Text.secondary` or `Text.strong` for each.
- A picture from your own server is `Html.img [ Attr.src url, Attr.alt "The damaged crate", Attr.width 1600, Attr.height 900 ] []`
  in a `Card` or a `Layout.stack [ Layout.width 320 ]`: it shrinks to its box and keeps its shape (there is no image component, and no need for `Markdown`). A file being uploaded: `UploadQueue.withPreview`.
- Dates are `Klar.Date`, money `Klar.Money`, presentation `Klar.Format`. Read the language, time zone and current time into `Settings`; pass
  `X.settings model.settings` to every component that has built-in text or needs the zone or today; no component has a `locale` attribute of its own. A component
  left without its `settings` silently stays English. The application's own texts use
  `Locale.pick (Settings.locale model.settings) { nb = "Lagre", en = "Save" }`.

## Requests, forms and overlays

- Keep backend data as `Remote a` and pass it to the component's remote API.
  Start a request with `Remote.refresh`; finish with `Remote.settle old result` (or `Remote.refreshWith old result at` when recording the answer's time).
  `Remote.Kept` preserves data during refresh and after a failed refresh.
  Never replace retained data with `Remote.fromResult` or separate stale/loading flags.
- Klar sends no requests. For a `klar-go` backend use the companion [elm-klar-api](https://github.com/davidtoska/elm-klar-api) package (`Klar.Api`).
  `Api.write` for what adds something or carries a revision, `Api.writeAnew` for a press that sets a state. No JSON server: map failures once (`Remote.problem Remote.network`, recipe 3).
  Start a list you request in `init` as `Remote.Loading`. Correlate replies with the request.
- Use `ServerList` for a server table with filters and saved views (it owns queries and
  reply tickets; outside filters go through `setRule`, recipe 11 in `website/RECIPES.md`, whose first
  table chooses between `ServerList` and a plain `Table.server`, see `Klar.Table`). Add no extra debounce.
- Declare record forms with `Klar.Form.Spec` and keep one `Form.State`.
  `Form.submit` validates and returns one request with a ticket;
  `Form.finish` settles its reply. Values put in with `Form.set` make the form dirty: end the load of a record with `Form.markClean`.
  Draw the save state with `Form.submission` and `Klar.Form.Submission`; do not keep a second save status.
  `Spec.serverKey` maps backend field names; unmatched problems remain in the summary.
  A form is a module-level constant, so translate its labels with
  `Spec.label (\locale -> Locale.pick locale { nb = "Navn", en = "Name" })`; `Form.bind` takes the `Locale`.
  `Form.setOptions` swaps loaded options. Downloads: `Link.serverFile`; `Table.noMatchState` for no matches.
  For hand-wired forms, use `Klar.Form.Layout` and `Klar.Form.Submission` directly.
- Give every overlay to one `AppShell.overlays` or `Overlay.host`, even while closed, but those of a page only while it is the current page (recipe 16): only
  32 closed dialogs remember where focus was. (`Drawer.view`, `Modal.view` return `Overlay.Overlay msg`: `import Klar.Overlay as Overlay`.)
  An opener needs an id (`Button.id`; from a `Table.rowActions` item `Table.rowActionsId`) passed
  to `open` so focus can return. Use `setInitialFocus` for a field inside a dialog, drawer or popover.
  An open `Drawer` or `Modal` stays open across a route change: close it in the same update as the navigation.
- Do not implement popup positioning, click-away layers, focus traps, scrolling,
  date arithmetic or keyboard infrastructure. Find the corresponding Klar module.
  Explicit page focus uses `Klar.focus id NoOp`.
- Global shortcuts need both `Shortcut.listen` (through `AppShell.shortcuts`
  or `Overlay.host` attributes) and `Shortcut.subscription`; subscription alone
  does not handle keys while an element has focus. Follow `Klar.Shortcut` wiring.

## Application frame and common traps

- Follow [Kitchen Sink](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/kitchen-sink/README.md) for `AppShell`: its update returns
  the address, where the application learns route changes. A leave guard adds the
  wiring documented in `Klar.LeaveGuard`. Give every page `AppShell.pageKey` (recipe 22), or a
  focused input can crash a page switch. Prefer path routes (recipe 10) over `#/` routes
  unless the app is served as a static file.
- `Browser.application` and `Browser.document` mount with `Elm.Main.init()`.
  `Browser.element` and `Browser.sandbox` need a node. The shell needs `elm/url` as a direct application dependency.
- Keep a page's one `h1` outside remote content so it exists during loading and failure; the name in the top bar is `AppShell.brandLink`, no heading. A card or form-section title is an `h2`; nested sections need the right heading level.
- Retry controls may disappear. Follow the component's retry-focus wiring; a retry region needs a stable id.
- Draw wizard step fields inside `Form.stepBody` so a new step does not reuse the focused input from the previous step. A step that holds a `DataGrid` or an `UploadQueue` blocks Next with `Form.outside` (recipe 5).
- In a server table, `AllMatching { except }` is not a list of selected ids. Inspect `Table.selection`; cross-page exports belong on the backend.
- An event handler whose decoder is a `Decode.oneOf` keeps its FIRST view's value:
  elm/json compares two `oneOf` decoders as equal, so the virtual DOM never replaces
  the handler, and an alternative that reads the model (Enter picks `model.highlighted`)
  goes stale. Wrap it so each view builds a fresh decoder (klar-lint rule `oneOf-handler`):

      Html.Events.preventDefaultOn "keydown"
          (Decode.succeed () |> Decode.andThen (\_ -> Decode.oneOf [ ... ]))

- Applications own persistence, credentials, authorization, tool execution and approval
  of AI proposals; ports and JavaScript adapters live there, not in the library.
- If Klar lacks something, document the limitation with `-- KLAR GAP: ...` and
  build the best honest version. Do not import internals or silently change user input.

## Getting Klar into a project

Before publication, pin a checkout or git submodule and include its `src` directory
in the application's `source-directories`. Elm uses the application's dependencies,
not the dependencies of the source folder. `elm/file` is needed as soon as the app imports `Table`, `Form`, `FileDrop` or `RuleBuilder` (they import `File`); keep it. A complete minimal `elm.json` for a new
local app (your checkout path in `source-directories`: a relative or an absolute path to the checkout's `src` works, with forward slashes on Windows; `elm/http`: [apps/calendar/elm.json](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/calendar/elm.json)).
An application's `elm-version` is one exact version and must equal `elm --version`, not a range:

    {
      "type": "application", "elm-version": "0.19.3", "source-directories": ["src", "vendor/klar/src"],
      "dependencies": {
        "direct": { "elm/browser": "1.0.2", "elm/core": "1.0.5", "elm/file": "1.0.5", "elm/html": "1.0.1", "elm/json": "1.1.4", "elm/time": "1.0.0", "elm/url": "1.0.0" },
        "indirect": { "elm/bytes": "1.0.8", "elm/virtual-dom": "1.0.5" }
      },
      "test-dependencies": { "direct": {}, "indirect": {} }
    }

For users, build with `--optimize` and serve `main.js` compressed (klar-go does it by itself): a large application is 6 to 8 MB,
and 1.0 to 1.3 MB with gzip. Judge the size by what is transferred; add no minifier.
After publication, use `elm install davidtoska/elm-klar` instead. Compile a program with `elm make src/Main.elm --output=main.js` (not `--output=/dev/null`:
Git Bash on Windows rewrites it to `nul` and elm answers "bad value --output=nul"; or set `MSYS_NO_PATHCONV=1`). To only type-check, build `src/Main.elm`: a module without `main` cannot be written to a JS file.
The HTML page, with a file `start.js` that holds the one line `Elm.Main.init();` (with `Klar.Api` it gives flags: copy it from [HTTP.md](https://github.com/davidtoska/elm-klar-api/blob/main/HTTP.md#the-idempotency-key-of-a-write); Klar supplies the page styles):

    <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Orders</title>
    <meta name="viewport" content="width=device-width, initial-scale=1"></head>
    <body><script src="/main.js"></script><script src="/start.js"></script></body></html>

Without the charset the built-in arrows and dashes show as garbage; without the viewport a phone lays the page out 980 px wide; `start.js` is a file because the policy
`script-src 'self'` (klar-go sends it) blocks an inline script and leaves the page blank. The paths are absolute so that `/orders/10482` finds the files too; an app opened as a static file has `src="main.js"` and `src="start.js"`.
Only `Browser.application` and `Browser.document` take over the body; a `Browser.element` needs `Elm.Main.init({ node: document.getElementById("app") })`.
The [calendar HTML](https://github.com/davidtoska/elm-klar-apps/blob/main/apps/calendar/index.html) shows the mounting shape. New consumer applications belong in [elm-klar-apps](https://github.com/davidtoska/elm-klar-apps), with their own Elm client,
Go HTTP server and SQLite database. In the application's own agent instructions, point to this guide; do not copy it.
