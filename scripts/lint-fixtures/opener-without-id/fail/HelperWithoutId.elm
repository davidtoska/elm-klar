module HelperWithoutId exposing (open, view)

import Dict
import Klar.Button as Button
import Klar.Modal as Modal


open model =
    Modal.open "filters" model.modal


view model =
    [ opener "edit" (Dict.get "filters" model.texts)
    , opener "edit" "filters"
    ]


opener domId label =
    Button.view [ Button.id domId, Button.onClick Open ] label
