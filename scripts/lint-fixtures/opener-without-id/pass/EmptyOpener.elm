module EmptyOpener exposing (open, update)

import Klar.Modal as Modal


open model =
    Modal.open "" model.modal


update msg model =
    case msg of
        GotAnswer (Ok answer) ->
            let
                ( modal, cmd ) =
                    Modal.open "" model.modal
            in
            ( { model | modal = modal }, cmd )

        GotAnswer (Err _) ->
            ( model, Cmd.none )
