# Changelog

## Unreleased (slim-v1)

- Split into four focused public repositories: `elm-klar`, `elm-klar-api`, `klar-go`, and `elm-klar-apps`.
- Moved `Klar.Api` out to `davidtoska/elm-klar-api` (with built-in `elm/http` client and `Klar.Api.ListViews`).
- Extracted reusable core modules:
  - `Klar.Print` — printable page shell, orientations, page breaks, and print tables (`css/Print.css`).
  - `Klar.Form.Dialog` — modal/drawer form with unsaved-changes guard and stale-response ticketing.
  - `Klar.Live` — pure-Elm polling and visibility state machine with localized Live/Paused toggle button.
- Library improvements:
  - `Klar.Theme.css` exported for nonced `<style>` tags alongside `Klar.css`.
  - `Klar.Locale.fromLanguageTag` for BCP-47 and `Accept-Language` header parsing (with `q=` weights and `q=0`).
  - `Klar.Settings` saving helpers (`Saving`, `idleSaving`, `requestSave`, `saveFinished`, `isSaving`).
  - `Klar.neighbour` helper.
  - `Klar.DataGrid.wrap` and `Klar.DataGrid.unreadable` (plus `title` attribute on non-wrapping cells).
  - `Klar.Toast.actions` for multiple action buttons with individual dismiss wrapping.
  - `Klar.TimeGrid.creatable` to disable keyboard/pointer event creation cleanly.
  - `Klar.CommentThread` `allowReplies`, `authorHref`, and `authorImage`.
  - `Klar.ListItem.href` and `Klar.Timeline.withHref` now take `Klar.Link.Target` (breaking change for type safety; disabled links use `target="_self"`).
  - `Klar.ListItem.color` and `Klar.Checkbox.color` indicator dots.
  - `Klar.NotificationCenter.bell` and `bellButton`.
  - `Klar.Form.Core` applies default locale settings before user attributes so callers can override them.
  - `Klar.Overlay.Focus` guards `id /= ""` and `nodeType == 1`.
- Added `npm run check:one` for fast single-component iteration and `export-ignore` rules for minimal Elm package zipballs.
- Consolidated regression test suites and slimmed website/CI tooling to core library + website only.
