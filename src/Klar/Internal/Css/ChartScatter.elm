module Klar.Internal.Css.ChartScatter exposing (css)

{-| GENERATED from css/ChartScatter.css by scripts/gen-css.mjs (`npm run gen:css`), do not edit.
-}


css : String
css =
    String.concat
        [ ".klar-chart__dot{position: absolute;display: block;box-sizing: border-box;width: var(--klar-dot,8px);"
        , "height: var(--klar-dot,8px);margin: calc(var(--klar-dot,8px) / -2) 0 0 calc(var(--klar-dot,8px) / -2);padding: 0;"
        , "border: 0;border-radius: 50%;background: transparent;opacity: 0.7;font: inherit}.klar-chart__dot::before{content: \"\";"
        , "position: absolute;inset: 0;background: var(--_c);clip-path: var(--_shape,circle(50%))}"
        , ".klar-chart__dot--button{cursor: pointer}.klar-chart__dot--button:hover,.klar-chart__dot--button:focus-visible{z-index: "
        , "1;opacity: 1}.klar-chart__dot--button:focus-visible{outline: 2px solid var(--klar-focus-color);outline-offset: 2px}"
        , ".klar-chart__dot--button:hover::after,.klar-chart__dot--button:focus-visible::after{content: attr(data-tip);"
        , "position: absolute;bottom: calc(100% + var(--klar-space-1));left: 50%;z-index: var(--klar-z-tooltip);width: max-content;"
        , "max-width: calc(5 * var(--klar-space-12));padding: var(--klar-space-1) var(--klar-space-2);"
        , "border-radius: var(--klar-radius-sm);background: var(--klar-text);color: var(--klar-surface);"
        , "font-size: var(--klar-text-xs);line-height: 1.4;text-align: start;white-space: pre-line;pointer-events: none;"
        , "translate: -50% 0}.klar-chart__dot--tip-start:hover::after,.klar-chart__dot--tip-start:focus-visible::after{left: 0;"
        , "translate: none}.klar-chart__dot--tip-end:hover::after,.klar-chart__dot--tip-end:focus-visible::after{left: auto;"
        , "right: 0;translate: none}.klar-chart__key:focus-visible + .klar-chart__dot{z-index: 1;opacity: 1;"
        , "outline: 2px solid var(--klar-focus-color);outline-offset: 2px}"
        , ".klar-chart__key:focus-visible + .klar-chart__dot::after{content: attr(data-keytip);display: block;position: absolute;"
        , "bottom: calc(100% + var(--klar-space-1));left: 50%;z-index: var(--klar-z-tooltip);width: max-content;"
        , "max-width: calc(5 * var(--klar-space-12));padding: var(--klar-space-1) var(--klar-space-2);"
        , "border-radius: var(--klar-radius-sm);background: var(--klar-text);color: var(--klar-surface);"
        , "font-size: var(--klar-text-xs);line-height: 1.4;text-align: start;white-space: pre-line;pointer-events: none;"
        , "translate: -50% 0}.klar-chart__key:focus-visible + .klar-chart__dot--button::after{content: attr(data-tip)}"
        , ".klar-chart__key:focus-visible + .klar-chart__dot--tip-start::after{left: 0;translate: none}"
        , ".klar-chart__key:focus-visible + .klar-chart__dot--tip-end::after{left: auto;right: 0;translate: none}"
        , "@media (forced-colors: active){.klar-chart__dot::before{forced-color-adjust: none}"
        , ".klar-chart__key:focus-visible + .klar-chart__dot{outline: 2px solid Highlight}"
        , ".klar-chart__key:focus-visible + .klar-chart__dot::after{border: 1px solid CanvasText;background: Canvas;"
        , "color: CanvasText}}.klar-chart__swatch--dot{width: var(--klar-space-2);height: var(--klar-space-2);"
        , "clip-path: var(--_shape,circle(50%))}.klar-chart__axis-title{padding: 0 var(--klar-space-2);"
        , "font-size: var(--klar-text-xs);color: var(--klar-chart-label)}.klar-chart__axis-title--x{text-align: center}"
        ]
