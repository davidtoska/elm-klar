module EmptyFromButton exposing (open, view)

import Klar.Button as Button
import Klar.Modal as Modal


open model =
    Modal.open "" model.modal


view =
    Button.view [ Button.onClick Open ] "Edit"
