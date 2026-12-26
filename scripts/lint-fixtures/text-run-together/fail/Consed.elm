module Consed exposing (view)

import Klar.Layout as Layout
import Klar.Text as Text



-- expect: two Text.text side by side in Layout.stack are drawn as one word
-- expect: two Text.text side by side in Layout.row are drawn as one word


view gaps =
    Layout.row []
        [ Layout.stack [ Layout.gap 1 ]
            (Text.text "Gaps" :: List.map line gaps)
        , Layout.row [ Layout.gap 1 ] (Text.text "Gaps" :: List.map (\gap -> Text.text gap.name) gaps)
        ]


line gap =
    Text.text gap.name
