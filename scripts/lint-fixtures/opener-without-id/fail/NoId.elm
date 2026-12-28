module NoId exposing (open)

import Klar.Modal as Modal


open model =
    Modal.open "open-editor" model.modal
