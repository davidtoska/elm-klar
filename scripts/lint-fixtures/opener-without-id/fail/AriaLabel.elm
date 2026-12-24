module AriaLabel exposing (open, view)

import Klar.Button as Button
import Klar.Modal as Modal


open model =
    Modal.open "filters" model.modal


view =
    Button.view [ Button.ariaLabel "filters", Button.onClick Open ] "Edit"
