module Klar.Internal.Css.Density exposing (css)

{-| GENERATED from css/Density.css by scripts/gen-css.mjs (`npm run gen:css`), do not edit.
-}


css : String
css =
    String.concat
        [ "[data-klar-density=\"compact\"]{--klar-control: 28px;--klar-control-lg: 36px;--klar-control-px: 8px}"
        , "[data-klar-density=\"comfortable\"]{--klar-control-sm: 32px;--klar-control: 40px;--klar-control-lg: 48px;"
        , "--klar-control-px: 12px}[data-klar-density=\"compact\"] .klar-card__header{padding: var(--klar-space-2) var(--klar-space-3"
        , ")}[data-klar-density=\"compact\"] .klar-card__body{padding: var(--klar-space-3)}"
        , "[data-klar-density=\"compact\"] .klar-card__footer{padding: var(--klar-space-2) var(--klar-space-3)}"
        , "[data-klar-density=\"comfortable\"] .klar-card__header{padding: var(--klar-space-4) var(--klar-space-5)}"
        , "[data-klar-density=\"comfortable\"] .klar-card__body{padding: var(--klar-space-5)}"
        , "[data-klar-density=\"comfortable\"] .klar-card__footer{padding: var(--klar-space-4) var(--klar-space-5)}"
        , "[data-klar-density] .klar-card--flush > .klar-card__body{padding: 0}"
        , ":where([data-klar-density=\"compact\"]) .klar-stat:where(:not(.klar-stat--sm,.klar-stat--lg)){--_fs: 20px}"
        , ":where([data-klar-density=\"comfortable\"]) .klar-stat:where(:not(.klar-stat--sm,.klar-stat--lg)){--_fs: 30px}"
        , "[data-klar-density=\"compact\"] .klar-timeline:not(.klar-timeline--compact) .klar-timeline__item:not(:last-child){padding-"
        , "bottom: var(--klar-space-2)}[data-klar-density=\"comfortable\"] .klar-timeline:not(.klar-timeline--compact) .klar-timeline"
        , "__item:not(:last-child){padding-bottom: var(--klar-space-5)}:where([data-klar-density=\"compact\"]) .klar-badge--md:where("
        , ":not(.klar-badge--count)){height: 18px;padding-inline: var(--klar-space-1h)}"
        , ":where([data-klar-density=\"comfortable\"]) .klar-badge--md:where(:not(.klar-badge--count)){height: 22px;"
        , "padding-inline: var(--klar-space-2)}:where([data-klar-density=\"compact\"]) .klar-tag--md{height: 20px}"
        , ":where([data-klar-density=\"comfortable\"]) .klar-tag--md{height: 24px}"
        , ":where([data-klar-density=\"compact\"]) .klar-tabs:where(:not(.klar-tabs--sm)) .klar-tabs__tab{height: 32px}"
        , ":where([data-klar-density=\"compact\"]) .klar-tabs--boxed:where(:not(.klar-tabs--sm)) .klar-tabs__tab{height: 30px}"
        , ":where([data-klar-density=\"comfortable\"]) .klar-tabs:where(:not(.klar-tabs--sm)) .klar-tabs__tab{height: 44px}"
        , ":where([data-klar-density=\"comfortable\"]) .klar-tabs--boxed:where(:not(.klar-tabs--sm)) .klar-tabs__tab{height: 38px}"
        , ":where([data-klar-density=\"compact\"]) .klar-accordion:where(:not(.klar-accordion--sm)) .klar-accordion__header{min-heigh"
        , "t: 32px}:where([data-klar-density=\"comfortable\"]) .klar-accordion:where(:not(.klar-accordion--sm)) .klar-accordion__head"
        , "er{min-height: 48px}.klar-settings{display: contents}"
        ]
