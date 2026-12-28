# Klar

**Precise, data-dense UI components for data-intensive Elm applications.**

*Klar* is Norwegian for "clear" and "ready". It provides pure Elm UI components
and CSS for applications built around tables, filters, forms, dates, scheduling,
dialogs and dashboards. It has no ports, no JavaScript runtime and no external
Elm package dependencies beyond `elm/*`.

## Related repositories

- [elm-klar-api](https://github.com/davidtoska/elm-klar-api) — Elm HTTP client (`Klar.Api`) and saved-views helper (`Klar.Api.ListViews`) for `klar-go` backends.
- [klar-go](https://github.com/davidtoska/klar-go) — Go + SQLite server library (sessions, permissions, idempotent writes, lists, CSV export, notifications, saved views, change feed).
- [elm-klar-apps](https://github.com/davidtoska/elm-klar-apps) — 12 standalone Elm/Go/SQLite applications built with Klar.

## Start here

- Building an application: [AI.md](AI.md)
- Module reference: [ai/modules/README.md](ai/modules/README.md)
- Component recipes: [website/RECIPES.md](website/RECIPES.md)
- Starter template: [website/STARTER.md](website/STARTER.md)
- Contributing: [AGENTS.md](AGENTS.md)

Klar supports Elm 0.19.x and is developed with Elm 0.19.3.

## Quick example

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

## Stylesheet and CSP

Include `Klar.stylesheet` or `Klar.stylesheetFor model.settings` once in your
view. If your Content Security Policy forbids inline `<style>` tags without a
nonce, place `Klar.css` (and `Theme.css theme mode` when theming) in a
`<style nonce="...">` element. Klar also emits inline style attributes
(`style-src-attr 'unsafe-inline'`) and data-URI icons/images (`img-src data:`).

## Local development

```sh
npm ci
npm run check:one -- Print --browser   # fast single-component loop
npm run check:lib                      # CSS, classes, icons, rules, live regions, format, unit tests
npm run check                          # full library + website + browser verification
npm run dev                            # website + local playground compiler on localhost:8000
```

## License

BSD-3-Clause. See [LICENSE](LICENSE).
