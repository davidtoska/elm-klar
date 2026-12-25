module Discard exposing (Messages, Msg, State, drop, init, request, update, view)

{-| The question before a dialog with typed text closes: "Discard the changes?". The page gives its
modal `Modal.onRequestClose`, answers it with `request` (which closes at once when nothing was
typed), and a confirmed question with `drop`. The page's model holds the dialog as `modal` and this
state as `discard`.
-}

import Copy.Frame as Text
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


type alias State =
    ConfirmDialog.State


type alias Msg =
    ConfirmDialog.Msg


type alias Messages msg =
    { toModal : Modal.Msg -> msg, toDiscard : Msg -> msg }


type alias Dialog model =
    { model | modal : Modal.State, discard : State }


{-| The id is the modal's with `-discard` after it.
-}
init : String -> State
init id =
    ConfirmDialog.init (id ++ "-discard")


{-| The person wants to close the dialog: ask when the form has changed. "Keep editing" gives the
focus back to the close button.
-}
request : Messages msg -> Bool -> Dialog model -> ( Dialog model, Cmd msg )
request messages dirty model =
    if dirty then
        let
            ( discard, cmd ) =
                ConfirmDialog.open (Modal.closeButtonId model.modal) model.discard
        in
        ( { model | discard = discard }, Cmd.map messages.toDiscard cmd )

    else
        drop messages model


{-| Close the dialog and the question; the focus goes to the button that opened the dialog.
-}
drop : Messages msg -> Dialog model -> ( Dialog model, Cmd msg )
drop messages model =
    let
        ( modal, cmd ) =
            Modal.close model.modal
    in
    ( { model | modal = modal, discard = Tuple.first (ConfirmDialog.close model.discard) }, Cmd.map messages.toModal cmd )


update : Messages msg -> Msg -> Dialog model -> ( Dialog model, Cmd msg )
update messages msg model =
    let
        ( discard, cmd ) =
            ConfirmDialog.update msg model.discard
    in
    ( { model | discard = discard }, Cmd.map messages.toDiscard cmd )


{-| Stands after the modal in the list of overlays.
-}
view : Settings -> { toDiscard : Msg -> msg, onDiscard : msg } -> State -> Overlay msg
view settings { toDiscard, onDiscard } state =
    let
        l =
            Settings.locale settings
    in
    ConfirmDialog.view toDiscard
        [ ConfirmDialog.message (Text.discardMessage l)
        , ConfirmDialog.confirmLabel (Text.discard l)
        , ConfirmDialog.cancelLabel (Text.keepEditing l)
        , ConfirmDialog.onConfirm onDiscard
        , ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.settings settings
        ]
        state
        (Text.discardTitle l)
