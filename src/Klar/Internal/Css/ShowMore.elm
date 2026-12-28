module Klar.Internal.Css.ShowMore exposing (css)

{-| GENERATED from css/ShowMore.css by scripts/gen-css.mjs (`npm run gen:css`), do not edit.
-}


css : String
css =
    String.concat
        [ ".klar-show-more{display: flex;flex-direction: column;align-items: flex-start;gap: var(--klar-space-1);min-width: 0}"
        , ".klar-show-more__content{--klar-show-more-max: calc(var(--klar-show-more-lines,4) * 1lh);position: relative;"
        , "align-self: stretch;min-width: 0}@supports not (height: 1lh){.klar-show-more__content{--klar-show-more-max: calc(var(--k"
        , "lar-show-more-lines,4) * var(--klar-leading) * 1em)}}.klar-show-more--clipped .klar-show-more__content{max-height: var(-"
        , "-klar-show-more-max);overflow: hidden;-webkit-mask-image: linear-gradient(to bottom,#000 max(50%,calc(100% - var(--klar-"
        , "space-8))),transparent);mask-image: linear-gradient(to bottom,#000 max(50%,calc(100% - var(--klar-space-8))),transparent"
        , ")}.klar-show-more__probe{position: absolute;top: 0;inset-inline-start: 0;width: 0;height: var(--klar-show-more-max);"
        , "max-height: 100%;visibility: hidden;pointer-events: none;animation: klar-show-more-inserted 1ms}"
        , "@keyframes klar-show-more-inserted{from{opacity: 0.99}to{opacity: 1}}"
        , "@media (forced-colors: active){.klar-show-more--clipped .klar-show-more__content{-webkit-mask-image: none;"
        , "mask-image: none}}@media print{.klar-show-more--clipped .klar-show-more__content{max-height: none;"
        , "-webkit-mask-image: none;mask-image: none}.klar-show-more__footer{display: none}}"
        ]
