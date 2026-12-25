module Discard exposing (Model, Msg, ask, init, update, view)

{-| The question before a dialog with typed text is thrown away. A dialog with a form gives
`Modal.onRequestClose` a message of its own; it closes at once when nothing was changed and calls
`ask` otherwise. `update` says when the person chose to throw it away.
-}

import Context exposing (Context)
import Copy
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Theme as Theme


type alias Model =
    ConfirmDialog.State


type Msg
    = DialogMsg ConfirmDialog.Msg
    | Confirmed


init : String -> Model
init =
    ConfirmDialog.init


{-| Asks. "Keep editing" gives the focus back to the dialog underneath.
-}
ask : Modal.State -> Model -> ( Model, Cmd Msg )
ask modal model =
    ConfirmDialog.open (Modal.closeButtonId modal) model |> Tuple.mapSecond (Cmd.map DialogMsg)


{-| `True`: throw it away. The dialog underneath then closes itself, and its command gives the focus back.
-}
update : Msg -> Model -> ( Model, Cmd Msg, Bool )
update msg model =
    case msg of
        DialogMsg inner ->
            ConfirmDialog.update inner model |> (\( next, cmd ) -> ( next, Cmd.map DialogMsg cmd, False ))

        Confirmed ->
            ( ConfirmDialog.close model |> Tuple.first, Cmd.none, True )


view : Context -> Model -> Overlay Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    ConfirmDialog.view DialogMsg
        [ ConfirmDialog.settings ctx.settings
        , ConfirmDialog.message (Copy.discardHelp l)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.confirmLabel (Copy.discard l)
        , ConfirmDialog.cancelLabel (Copy.keepEditing l)
        , ConfirmDialog.onConfirm Confirmed
        ]
        model
        (Copy.discardTitle l)
