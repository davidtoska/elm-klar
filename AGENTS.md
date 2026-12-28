# Contributing to elm-klar

This repository contains only the core `davidtoska/elm-klar` UI package (`src/`,
`css/`, `tests/`), its documentation generator/website (`website/`), and
verification tooling (`scripts/`).

Companion repositories:
- `elm-klar-api` — `Klar.Api` and `Klar.Api.ListViews` (`elm/http`)
- `klar-go` — Go + SQLite backend library
- `elm-klar-apps` — standalone consumer applications

## Hard rules

1. **No ports, no JavaScript, no non-`elm/*` dependencies** in `src/`.
2. **No functions in exposed `State` or `Msg`** (`npm run check:rules`).
3. **Preserve remote freshness**: handle `Fresh` / `Refreshing` / `Stale` distinctly and pass events through `Klar.Internal.Event`.
4. **Live regions must exist from the first view** (`npm run check:live-regions`).
5. **CSS tokens only**: edit `css/*.css` and run `npm run gen:css` (never hand-edit `src/Klar/Internal/Css.elm`).
6. **Localized built-in strings**: use `Locale.pick` with `{ nb = ..., en = ... }`.
7. **Idiomatic Elm**: run `npm run format` and keep every public module/function documented with `@docs`.
8. **Minimal package zipball**: `.gitattributes` uses `export-ignore` so `git archive` contains only `elm.json`, `README.md`, `LICENSE`, and `src/`.

## Workflows

- Fast single-component loop: `npm run check:one -- <Component> [--browser] [--fix]`
- Library checks: `npm run check:lib`
- Full checks: `npm run check`
- Release / docs checks: `npm run check:release`
- Regenerate generated files after API or CSS changes:
  `npm run gen:css && npm run gen:gallery && npm run gen:blocks && npm run gen:ai-docs`
