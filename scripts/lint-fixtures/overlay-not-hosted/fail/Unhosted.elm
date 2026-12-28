module Unhosted exposing (view)

import Html exposing (Html)
import Klar.Modal as Modal


view : (Modal.Msg -> msg) -> Modal.State -> Html msg
view toMsg state =
    Html.div [] [ Html.text "page" ]


overlay toMsg state =
    Modal.view toMsg [] state "Edit" []
