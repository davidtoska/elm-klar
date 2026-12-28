module Page.Events.Cancel exposing (Model, Msg, Result_(..), ask, init, update, view)

{-| "Cancel" for the rows selected on the events list (N13b): one question, a note the guests read,
and one request. The server takes all of them or none: a meeting somebody else organises refuses the
whole request, with a sentence that says so.
-}

import Api
import Api.Events as Events
import Context exposing (Context)
import Copy.Events as Copy
import Klar.Api as KlarApi
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Overlay exposing (Overlay)
import Klar.TextArea as TextArea
import Klar.Theme as Theme


type alias Model =
    { dialog : ConfirmDialog.State, rows : List String, note : String, keys : KlarApi.Keys, openings : KlarApi.Keys }


type Msg
    = DialogMsg ConfirmDialog.Msg
    | NoteChanged String
    | Confirm
    | Done (KlarApi.Reply Int)


type Result_
    = Quiet
    | Cancelled Int
    | Lost


init : String -> Model
init seed =
    { dialog = ConfirmDialog.init "events-cancel-dialog", rows = [], note = "", keys = KlarApi.keys (seed ++ "-events-cancel"), openings = KlarApi.keys (seed ++ "-events-cancel-dialog") }


ask : String -> List String -> Model -> ( Model, Cmd Msg )
ask opener rows model =
    let
        ( openings, keys ) =
            KlarApi.newKeys model.openings
    in
    ConfirmDialog.open opener model.dialog
        |> Tuple.mapBoth (\dialog -> { model | dialog = dialog, rows = rows, note = "", openings = openings, keys = keys }) (Cmd.map DialogMsg)


update : Msg -> Model -> ( Model, Cmd Msg, Result_ )
update msg model =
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
                    Api.write (Events.cancel model.rows model.note) Done model.keys
            in
            ( { model | keys = keys, dialog = ConfirmDialog.setBusy model.dialog }, cmd, Quiet )

        Done reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok count ) ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.dialog
                    in
                    ( { model | dialog = dialog, keys = keys }, Cmd.map DialogMsg cmd, Cancelled count )

                ( keys, Err failure ) ->
                    ( { model | keys = keys, dialog = ConfirmDialog.setFailed failure model.dialog }
                    , Cmd.none
                    , if KlarApi.sessionEnded failure then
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
