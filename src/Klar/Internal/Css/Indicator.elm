module Klar.Internal.Css.Indicator exposing (css)

{-| GENERATED from css/Indicator.css by scripts/gen-css.mjs (`npm run gen:css`), do not edit.
-}


css : String
css =
    String.concat
        [ ".klar-indicator{position: relative;display: inline-flex;vertical-align: middle;max-width: 100%}"
        , ".klar-indicator__mark{position: absolute;pointer-events: none;box-shadow: 0 0 0 2px var(--klar-surface);"
        , "-webkit-print-color-adjust: exact;print-color-adjust: exact}.klar-indicator--top .klar-indicator__mark{top: 0}"
        , ".klar-indicator--bottom .klar-indicator__mark{bottom: 0}.klar-indicator--end .klar-indicator__mark{inset-inline-end: 0}"
        , ".klar-indicator--start .klar-indicator__mark{inset-inline-start: 0}"
        , ".klar-indicator--top.klar-indicator--end .klar-indicator__mark{transform: translate(50%,-50%)}"
        , ".klar-indicator--top.klar-indicator--start .klar-indicator__mark{transform: translate(-50%,-50%)}"
        , ".klar-indicator--bottom.klar-indicator--end .klar-indicator__mark{transform: translate(50%,50%)}"
        , ".klar-indicator--bottom.klar-indicator--start .klar-indicator__mark{transform: translate(-50%,50%)}"
        , ".klar-indicator--top.klar-indicator--end .klar-indicator__mark:dir(rtl){transform: translate(-50%,-50%)}"
        , ".klar-indicator--top.klar-indicator--start .klar-indicator__mark:dir(rtl){transform: translate(50%,-50%)}"
        , ".klar-indicator--bottom.klar-indicator--end .klar-indicator__mark:dir(rtl){transform: translate(-50%,50%)}"
        , ".klar-indicator--bottom.klar-indicator--start .klar-indicator__mark:dir(rtl){transform: translate(50%,50%)}"
        , ".klar-indicator--round.klar-indicator--top .klar-indicator__mark{top: 14.6%}"
        , ".klar-indicator--round.klar-indicator--bottom .klar-indicator__mark{bottom: 14.6%}"
        , ".klar-indicator--round.klar-indicator--end .klar-indicator__mark{inset-inline-end: 14.6%}"
        , ".klar-indicator--round.klar-indicator--start .klar-indicator__mark{inset-inline-start: 14.6%}"
        , ".klar-indicator .klar-indicator__count{--_ring: var(--_solid);max-width: none}"
        , ".klar-indicator__dot{--_c: var(--klar-gray-600);--_ring: var(--_c);width: 10px;height: 10px;"
        , "border-radius: var(--klar-radius-full);background: var(--_c)}"
        , ".klar-indicator__dot--primary,.klar-indicator__dot--info{--_c: var(--klar-blue-600)}"
        , ".klar-indicator__dot--success{--_c: var(--klar-green-600)}.klar-indicator__dot--warning{--_c: var(--klar-amber-600)}"
        , ".klar-indicator__dot--danger{--_c: var(--klar-red-600)}.klar-indicator--pulse .klar-indicator__mark{animation: klar-indi"
        , "cator-pulse 1.8s ease-out infinite}@keyframes klar-indicator-pulse{from{box-shadow: 0 0 0 2px var(--klar-surface),0 0 0 "
        , "2px var(--_ring)}to{box-shadow: 0 0 0 2px var(--klar-surface),0 0 0 9px transparent}}"
        , "@media (forced-colors: active){.klar-indicator__mark{forced-color-adjust: none}}"
        ]
