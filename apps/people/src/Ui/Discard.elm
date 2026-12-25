module Ui.Discard exposing (Guard, Messages, Msg, State, init, ofForm, request, update, view)

{-| The question before a dialog or a drawer with typed changes closes. The page gives its
modal `Modal.onRequestClose (DiscardMsg Discard.request)` and its Cancel button the same
message. `update` closes at once when nothing was changed and asks otherwise; "Discard" closes,
"Keep editing" goes back to what was typed. A page's `LeaveGuard` asks only when the address
changes.
-}

import Context exposing (Context)
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Theme as Theme
import Ui


type alias State =
    ConfirmDialog.State


type Msg
    = Request
    | Confirmed
    | DialogMsg ConfirmDialog.Msg


type alias Messages msg =
    { toModal : Modal.Msg -> msg, toDiscard : Msg -> msg }


{-| What stands in the dialog: `dirty` when closing would lose something, `saving` while the
server has it (nothing closes until the answer is there).
-}
type alias Guard =
    { dirty : Bool, saving : Bool }


ofForm : Form.State error -> Guard
ofForm state =
    { dirty = Form.isDirty state, saving = Submission.status (Form.submission state) == FormLayout.Submitting }


{-| The string is the id of the question's own dialog.
-}
init : String -> State
init =
    ConfirmDialog.init


{-| The person wants the dialog closed.
-}
request : Msg
request =
    Request


update : Messages msg -> Guard -> Msg -> Modal.State -> State -> { modal : Modal.State, discard : State, cmd : Cmd msg }
update messages guard msg modal state =
    let
        close =
            Modal.close modal
                |> (\( closed, cmd ) -> { modal = closed, discard = Tuple.first (ConfirmDialog.close state), cmd = Cmd.map messages.toModal cmd })

        question ( asked, cmd ) =
            { modal = modal, discard = asked, cmd = Cmd.map (DialogMsg >> messages.toDiscard) cmd }
    in
    case msg of
        Request ->
            if guard.saving then
                { modal = modal, discard = state, cmd = Cmd.none }

            else if guard.dirty then
                question (ConfirmDialog.open (Modal.closeButtonId modal) state)

            else
                close

        Confirmed ->
            close

        DialogMsg inner ->
            question (ConfirmDialog.update inner state)


{-| Stands after the dialog it guards in the list of overlays.
-}
view : Context -> (Msg -> msg) -> State -> Overlay msg
view ctx toMsg state =
    ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.message (Ui.pick ctx "Det du har endret, er ikke lagret." "What you have changed is not saved.")
        , ConfirmDialog.confirmLabel (Ui.pick ctx "Forkast" "Discard")
        , ConfirmDialog.cancelLabel (Ui.pick ctx "Fortsett å redigere" "Keep editing")
        , ConfirmDialog.onConfirm Confirmed
        , ConfirmDialog.settings ctx.settings
        ]
        state
        (Ui.pick ctx "Forkaste endringene?" "Discard the changes?")
        |> Overlay.map toMsg
