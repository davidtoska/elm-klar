# Klar

**Precise, data-dense UI components for data-intensive Elm applications.**

*Klar* is Norwegian for "clear" and "ready". It is a toolkit for applications
where people work with tables, filters, forms, dates, dialogs and dashboards all
day. Complexity belongs inside the components; applications keep their own data,
identities and business logic.

See [ROADMAP.md](https://github.com/davidtoska/elm-klar/blob/main/ROADMAP.md) for remaining work.

## Start here

- Building an application (UI): [AI.md](https://github.com/davidtoska/elm-klar/blob/main/AI.md).
- Building a fullstack SaaS product (`Klar.Api`, `Klar.Entity`, `klar-go`, `klar-go/platform`): [FULLSTACK.md](https://github.com/davidtoska/elm-klar/blob/main/FULLSTACK.md).
- Full module reference: [generated documentation](https://github.com/davidtoska/elm-klar/blob/main/ai/modules/README.md).
- Standalone Elm/Go/SQLite applications: [apps/](https://github.com/davidtoska/elm-klar/blob/main/apps/README.md).
- Developing the library: [AGENTS.md](https://github.com/davidtoska/elm-klar/blob/main/AGENTS.md).

From 1.0.0 the package installs with `elm install davidtoska/elm-klar`. Until
then, use the source-directory setup in [AI.md](https://github.com/davidtoska/elm-klar/blob/main/AI.md#getting-klar-into-a-project).
Klar supports Elm 0.19.x and is developed with 0.19.3.

## A small example

```elm
Table.view TableMsg
    [ Table.columns
        [ Table.text (Table.columnId "id") "Order" .id [ Table.pinned ]
        , Table.text (Table.columnId "customer") "Customer" .customer [ Table.filterText ]
        , Table.money (Table.columnId "total") "Total" .total [ Table.footerSum ]
        ]
    , Table.remote model.orders
    , Table.rowId orderIds .id
    , Table.searchable
    , Table.selectable
    , Table.onRetry Reload
    ]
    model.table
```

The application owns the rows and requests. `Table.remote` presents loading,
failure, empty, refreshing and retained old data. Stateful components follow the
Elm Architecture with `State`, `Msg`, `update` and `view`.
The [Kitchen Sink application](https://github.com/davidtoska/elm-klar/blob/main/apps/kitchen-sink/README.md) shows complete
wiring for the shell, settings, table, HTTP requests and overlays.

## What Klar provides

The package exposes 160 modules: tables and server lists, searchable and
hierarchical pickers, forms and validation, an editable data grid (`Klar.DataGrid`),
exact money, dates and recurrence, a day, week and month time grid (`Klar.TimeGrid`),
charts including heat maps, overlays, menus and a menubar, keyboard navigation,
Markdown with a configurable toolbar, diffs, permission matrices, rules and
review workflows, fullstack HTTP and composable entity contracts (`Klar.Api`, `Klar.Entity`),
and small pieces such as `PinInput`, `Indicator` and `ShowMore`.
Use the [generated module index](https://github.com/davidtoska/elm-klar/blob/main/ai/modules/README.md) for the complete catalog.

- **Plain Elm.** The library depends only on official `elm/*` packages (`core`, `html`,
  `browser`, `json`, `time`, `url`, `file`, and `http` for `Klar.Api`). It has
  no ports, JavaScript, external fonts or CDN dependency.
- **Styles included.** Put `Klar.stylesheet` in the view, or use
  `Klar.stylesheetFor model.settings` for a theme and density. Layout comes from
  typed components rather than application CSS.
- **Honest data and input.** Remote state travels with the data; invalid input
  remains visible rather than being silently changed.
- **Localized built-in text.** English and Norwegian Bokmål through `Klar.Locale`.
- **Application-owned integration.** Applications may use HTTP, ports and
  JavaScript adapters for persistence and external data at their boundary.

## Run the website and applications

```bash
npm install
npm --prefix apps/kitchen-sink ci
npm --prefix apps/realworld ci
npm run dev
```

Open `http://localhost:8000`. The website introduces the library and provides
live component demonstrations, a gallery of composed screens (Blocks), an
attribute inspector, generated API references and documentation for people and agents. Press `Ctrl K` to find a component.
Local startup also builds and launches Calendar, Kitchen Sink, RealWorld, Harbor and SaaS Suite as
separate Go processes, with persistent SQLite databases. Open them from Applications;
Ctrl+C stops all processes. `npm start` runs the same launcher. To choose another
port, use `npm run dev -- 8001`. The terminal prints links to Calendar, the company
workspace, invitations, Google connections, Kitchen Sink, RealWorld, Harbor and SaaS Suite; the website's
Applications page links to them too. See [website/](https://github.com/davidtoska/elm-klar/blob/main/website/README.md) for static hosting.

Useful walkthroughs:

- [Fullstack SaaS guide (`Klar.Api`, `Klar.Entity`, `klar-go`, `klar-go/platform`)](https://github.com/davidtoska/elm-klar/blob/main/FULLSTACK.md).
- [SaaS Suite multi-tenant flagship consumer](https://github.com/davidtoska/elm-klar/blob/main/apps/saas/README.md).
- [Application architecture and scenario migration](https://github.com/davidtoska/elm-klar/blob/main/apps/README.md).
- [Real Elm/Go/SQLite consumer and its findings](https://github.com/davidtoska/elm-klar/blob/main/apps/kitchen-sink/README.md).
- [RealWorld publishing app with demo identities and consumer findings](https://github.com/davidtoska/elm-klar/blob/main/apps/realworld/README.md).
- [Harbor persistent operations simulation](https://github.com/davidtoska/elm-klar/blob/main/apps/harbor/README.md).
- [Go HTTP query and upload contracts](https://github.com/davidtoska/elm-klar/blob/main/website/HTTP.md).
- [Calendar application and its Go/SQLite backend](https://github.com/davidtoska/elm-klar/blob/main/apps/calendar/README.md).

Run `npm run check` for the repository checks, tests and builds. Browser checks
require Node 22+ and Chromium, Chrome or Edge; `KLAR_BROWSER` selects the executable.
The calendar backend also needs Go 1.26+ on PATH (or `KLAR_GO` pointing to Go).

## Styling, browsers and accessibility

The stylesheet includes a small page reset, so Klar assumes it owns the page.
With a content security policy that requires a nonce, put `Klar.css` in a style
element with your nonce. Themes, modes and design tokens are documented in
[Klar.Theme](https://github.com/davidtoska/elm-klar/blob/main/ai/modules/Klar.Theme.md).

Klar targets current evergreen browsers. Popups use CSS anchor positioning where
available, with a positioning fallback. Development and browser regression tests
use Chromium. Firefox, Safari, touch, screen readers and Windows high contrast
have not been tested systematically.

Components include keyboard handling, ARIA wiring, focus management and live
regions. Theme color pairs have automated contrast tests. These checks do not
replace testing with assistive technology; see the remaining accessibility work
in [ROADMAP.md](https://github.com/davidtoska/elm-klar/blob/main/ROADMAP.md).

## License

BSD-3-Clause. Feather and Lucide icon license texts are included in [LICENSE](https://github.com/davidtoska/elm-klar/blob/main/LICENSE).
