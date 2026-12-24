module Page.Events.Cancel exposing (Model, Msg, Result_(..), ask, init, update, view)

{-| "Cancel" for the rows selected on the events list (N13b): one question, a note the guests read,
and one request. The server takes all of them or none: a meeting somebody else organises refuses the
whole request, with a sentence that says so.
-}

import Api exposing (Failure)
import Api.Events as Events
import Api.Write as Write
import Context exposing (Context)
import Copy.Events as Copy
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Overlay exposing (Overlay)
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import WriteKey


type alias Model =
    { dialog : ConfirmDialog.State, rows : List String, note : String, keys : WriteKey.State }


type Msg
    = DialogMsg ConfirmDialog.Msg
    | NoteChanged String
    | Confirm
    | Done (Result Failure Int)


type Result_
    = Quiet
    | Cancelled Int
    | Lost


init : Model
init =
    { dialog = ConfirmDialog.init "events-cancel-dialog", rows = [], note = "", keys = WriteKey.init "events-cancel" }


ask : String -> List String -> Model -> ( Model, Cmd Msg )
ask opener rows model =
    ConfirmDialog.open opener model.dialog
        |> Tuple.mapBoth (\dialog -> { model | dialog = dialog, rows = rows, note = "" }) (Cmd.map DialogMsg)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Result_ )
update ctx msg model =
    case msg of
        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Quiet )

        NoteChanged note ->
            ( { model | note = note }, Cmd.none, Quiet )

        Confirm ->
            let
                ( keys, cmd ) =
                    Write.send ctx.now Done (Events.cancel model.rows model.note) model.keys
            in
            ( { model | keys = keys, dialog = ConfirmDialog.setBusy model.dialog }, cmd, Quiet )

        Done (Ok count) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model | dialog = dialog, keys = WriteKey.confirm model.keys }, Cmd.map DialogMsg cmd, Cancelled count )

        Done (Err failure) ->
            ( { model | dialog = ConfirmDialog.setFailed (Api.toProblem failure) model.dialog }
            , Cmd.none
            , if failure.status == 401 then
                Lost

              else
                Quiet
            )


view : Context -> Model -> Overlay Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    ConfirmDialog.view DialogMsg
        [ ConfirmDialog.message (Copy.cancelQuestion l)
        , ConfirmDialog.body
            [ TextArea.view
                [ TextArea.id "events-cancel-note"
                , TextArea.label (Copy.cancelNote l)
                , TextArea.value model.note
                , TextArea.onInput NoteChanged
                , TextArea.maxLength 500
                , TextArea.settings ctx.settings
                ]
            ]
        , ConfirmDialog.confirmLabel (Copy.cancelMeetings l (List.length model.rows))
        , ConfirmDialog.cancelLabel (Copy.keepMeetings l)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        (Copy.cancelTitle l (List.length model.rows))
