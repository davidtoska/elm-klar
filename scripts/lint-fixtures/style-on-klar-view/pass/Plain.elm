module Plain exposing (view)

import Html
import Html.Attributes as Attr
import Klar.Button as Button


view =
    Html.div [ Attr.class "own" ] [ Button.view [ Button.primary ] "Save" ]
