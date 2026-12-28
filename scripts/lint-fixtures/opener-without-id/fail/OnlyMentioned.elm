module OnlyMentioned exposing (open, view)

import Html
import Klar
import Klar.Modal as Modal


open model =
    Modal.open "open-editor" model.modal


reopen model =
    if model.last == "open-editor" then
        Modal.open "open-editor" model.modal

    else
        ( model.modal, Klar.focus "open-editor" NoOp )


view =
    Html.text "open-editor"
