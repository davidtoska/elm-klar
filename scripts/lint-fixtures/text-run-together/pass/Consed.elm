module Consed exposing (view)

import Klar.Layout as Layout
import Klar.Text as Text


view gaps =
    Layout.row []
        [ Layout.stack [ Layout.gap 1 ]
            (Text.text "Gaps" :: List.map line gaps)
        , Layout.stack [] (Text.strong "Gaps" :: List.map (\gap -> Text.text gap.name) gaps)
        ]


line gap =
    Text.paragraph gap.name
