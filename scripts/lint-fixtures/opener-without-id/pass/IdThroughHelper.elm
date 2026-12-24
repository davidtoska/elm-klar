module IdThroughHelper exposing (open, view)

import Klar.Button as Button
import Klar.Modal as Modal


open model =
    Modal.open "open-editor" model.modal


view =
    opener
        "open-editor"
        "Edit"


opener domId label =
    Button.view [ Button.id domId, Button.onClick Open ] label
