module Klar.Internal.Css.Structured exposing (css)

{-| GENERATED from css/Structured.css by scripts/gen-css.mjs (`npm run gen:css`), do not edit.
-}


css : String
css =
    String.concat
        [ ".klar-masked__control{font-variant-numeric: tabular-nums;letter-spacing: 0.02em;text-align: start}"
        , ".klar-masked .klar-input__counter{margin-inline-start: var(--klar-space-1)}.klar-money__control{min-width: 0;"
        , "font-variant-numeric: tabular-nums}.klar-money__control--end{text-align: end}"
        , ".klar-money__currency{padding-inline-start: var(--klar-space-1);font-variant-numeric: tabular-nums;"
        , "font-weight: var(--klar-weight-medium);letter-spacing: 0.04em;white-space: nowrap}"
        , ".klar-money.klar-input--disabled .klar-money__currency{color: var(--klar-text-disabled)}"
        , "@media (forced-colors: active){.klar-money.klar-input--disabled .klar-money__currency{color: GrayText}}"
        ]
