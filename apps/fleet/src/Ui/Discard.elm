module Ui.Discard exposing (ask, init, view)

{-| The question before a drawer or a dialog with a form closes on something that is typed and not saved. The
page keeps the `ConfirmDialog.State` beside the drawer's; its `dirty` also goes to the leave guard, so Back
asks too.
-}

import Context exposing (Context)
import Copy exposing (pick)
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Overlay as Overlay
import Klar.Theme as Theme


init : String -> ConfirmDialog.State
init =
    ConfirmDialog.init


{-| Open the question. `closeButton` is the drawer's own, where the focus goes back when the person stays.
-}
ask : (ConfirmDialog.Msg -> msg) -> String -> ConfirmDialog.State -> ( ConfirmDialog.State, Cmd msg )
ask toMsg closeButton state =
    ConfirmDialog.open closeButton state |> Tuple.mapSecond (Cmd.map toMsg)


{-| After the drawer in the list of overlays.
-}
view : Context -> (ConfirmDialog.Msg -> msg) -> msg -> ConfirmDialog.State -> Overlay.Overlay msg
view ctx toMsg onDiscard state =
    ConfirmDialog.view toMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (pick ctx.locale "Det du har endret her, er ikke lagret." "What you have changed here is not saved.")
        , ConfirmDialog.confirmLabel (pick ctx.locale "Forkast" "Discard")
        , ConfirmDialog.cancelLabel (pick ctx.locale "Fortsett å redigere" "Keep editing")
        , ConfirmDialog.onConfirm onDiscard
        , ConfirmDialog.settings ctx.settings
        ]
        state
        (pick ctx.locale "Forkaste endringene?" "Discard the changes?")
