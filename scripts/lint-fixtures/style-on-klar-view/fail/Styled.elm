module Styled exposing (view)

import Html.Attributes as Attr
import Klar.Button as Button


view =
    Button.view [ Button.primary, Attr.style "color" "red" ] "Save"
