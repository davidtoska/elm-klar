module OneWord exposing (view)

import Html
import Klar.Layout as Layout
import Klar.Text as Text



-- expect: two Text.text side by side in Layout.row are drawn as one word, whatever the gap
-- expect: two Html.text side by side in Layout.stack are drawn as one word
-- expect: use an element for each


view closed =
    Layout.stack [ Layout.gap 2 ]
        [ Html.text "Closed"
        , Html.text (day closed)
        , Layout.row [ Layout.gap 3 ] [ Text.text "Closed", Text.text "2026-08-24" ]
        ]
