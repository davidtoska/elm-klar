module Klar.Internal.Css.Stale exposing (css)

{-| GENERATED from css/Stale.css by scripts/gen-css.mjs (`npm run gen:css`), do not edit.
-}


css : String
css =
    String.concat
        [ ".klar-fresh{min-width: 0}.klar-fresh__slot{display: contents}.klar-region{min-width: 0}.klar-stale{display: flex;"
        , "flex-wrap: wrap;align-items: center;gap: var(--klar-space-1) var(--klar-space-2);"
        , "padding: var(--klar-space-1) var(--klar-space-3);background: var(--klar-warning-subtle);"
        , "border: 1px solid var(--klar-warning-border);border-radius: var(--klar-radius);color: var(--klar-amber-700);"
        , "font-size: var(--klar-text-sm);line-height: 1.4}.klar-stale--inline{padding: 0 var(--klar-space-2);"
        , "border-radius: var(--klar-radius-full)}.klar-stale__text{font-weight: 500}"
        , ".klar-stale__reason{color: var(--klar-text-secondary)}.klar-stale__action{margin-inline-start: auto}"
        , ".klar-refreshing{position: relative;cursor: progress}.klar-refreshing::after{content: \"\";position: absolute;"
        , "inset: 0 0 auto 0;height: 2px;background: linear-gradient(90deg,transparent,var(--klar-blue-500),transparent) 0 0 / 40% "
        , "100% no-repeat;animation: klar-refreshing-line 1.2s var(--klar-ease) infinite;pointer-events: none}"
        , "@keyframes klar-refreshing-line{from{background-position: -40% 0}to{background-position: 140% 0}}"
        , "@media (forced-colors: active){.klar-refreshing::after{forced-color-adjust: none;background: Highlight}"
        , ".klar-stale{border-color: CanvasText}}.klar-refreshing > :not(.klar-stale):not(.klar-sr-only):not(.klar-fresh__slot){opa"
        , "city: 0.92;transition: opacity var(--klar-dur) var(--klar-ease)}.klar-remote-body{display: flex;flex-direction: column;"
        , "gap: var(--klar-space-3)}.klar-remote-body--loading{min-height: 96px}"
        , ".klar-chart-fresh,.klar-list-fresh,.klar-tree-fresh{display: flex;flex-direction: column;gap: var(--klar-space-2)}"
        ]
