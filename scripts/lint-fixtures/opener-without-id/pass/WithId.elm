module WithId exposing (open, view)

import Klar.Button as Button
import Klar.Modal as Modal


open model =
    Modal.open "open-editor" model.modal


view =
    Button.view [ Button.id "open-editor", Button.onClick Open ] "Edit"
