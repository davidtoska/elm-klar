module Klar.Internal.Css.Print exposing (css)

{-| GENERATED from css/Print.css by scripts/gen-css.mjs (`npm run gen:css`), do not edit.
-}


css : String
css =
    String.concat
        [ "@page klar-print-portrait{size: portrait;margin: 14mm}@page klar-print-landscape{size: landscape;margin: 12mm}"
        , ".klar-print{color: var(--klar-text);background: var(--klar-bg)}.klar-print--portrait{page: klar-print-portrait}"
        , ".klar-print--landscape{page: klar-print-landscape}.klar-print__bar{display: flex;align-items: center;"
        , "justify-content: space-between;gap: var(--klar-space-3);padding: var(--klar-space-3) var(--klar-space-4);"
        , "border-bottom: 1px solid var(--klar-border);background: var(--klar-surface)}.klar-print__actions{display: flex;"
        , "align-items: center;gap: var(--klar-space-2);margin-left: auto}.klar-print__doc{max-width: var(--klar-page-max);"
        , "margin: 0 auto;padding: var(--klar-space-6) var(--klar-space-4)}.klar-print__only{display: none}"
        , ".klar-print__table{width: 100%;border-collapse: collapse;font-size: var(--klar-text-sm)}"
        , ".klar-print__table th,.klar-print__table td{padding: var(--klar-space-2) var(--klar-space-3);"
        , "border-bottom: 1px solid var(--klar-border);text-align: left;vertical-align: top}.klar-print__table th{font-weight: 600;"
        , "color: var(--klar-text-secondary)}.klar-print__caption{caption-side: top;text-align: left;font-weight: 600;"
        , "color: var(--klar-text);padding-bottom: var(--klar-space-2)}@media print{.klar-print{background: transparent}"
        , ".klar-print__bar,.klar-print__hide{display: none}.klar-print__only{display: block}.klar-print__doc{max-width: none;"
        , "margin: 0;padding: 0}.klar-print__break-before{break-before: page}.klar-print__break-after{break-after: page}"
        , ".klar-print__keep,.klar-print__row{break-inside: avoid}}"
        ]
