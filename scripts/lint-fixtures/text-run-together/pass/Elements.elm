module Elements exposing (view)

import Html
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Text as Text


view closed =
    Layout.stack [ Layout.gap 2 ]
        [ Layout.row [ Layout.gap 3 ] [ Text.secondary "Closed", Text.text "2026-08-24" ]
        , Layout.row [] [ Text.text "Closed", Icon.check, Text.text "2026-08-24" ]
        , Layout.row [] [ Html.text "", Html.text "Closed" ]
        , Text.paragraphWith [ Text.text "Closed ", Text.text closed ]
        ]
