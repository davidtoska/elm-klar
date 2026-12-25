module CalendarSettings.Stop exposing (Model, Msg, Person, ask, buttonId, init, update, view)

{-| The question before a person loses the access to a calendar. To get it back they need a new
invitation, so one press on the cross does not take it away.
-}

import Api
import Context exposing (Context)
import Copy.Calendars as Copy
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Overlay exposing (Overlay)
import Klar.Remote exposing (Problem)
import Klar.Theme as Theme
import Ui


type alias Person =
    { ruleId : String, email : String, name : String }


type alias Model =
    { ids : String, dialog : ConfirmDialog.State, asked : Maybe Person }


type Msg
    = DialogMsg ConfirmDialog.Msg
    | Confirmed
    | Done Person (Result Problem ())


{-| The string is the start of the ids: the form of the page and that of the dialog can both be there.
-}
init : String -> Model
init ids =
    { ids = ids, dialog = ConfirmDialog.init (ids ++ "-stop-dialog"), asked = Nothing }


{-| The id of the button that asks about a person.
-}
buttonId : String -> String -> String
buttonId ids email =
    ids ++ "-stop-" ++ Ui.domId email


ask : Person -> Model -> ( Model, Cmd Msg )
ask person model =
    ConfirmDialog.open (buttonId model.ids person.email) model.dialog
        |> Tuple.mapBoth (\dialog -> { model | dialog = dialog, asked = Just person }) (Cmd.map DialogMsg)


{-| For the calendar with this id. The person comes back when their access is gone.
-}
update : String -> Msg -> Model -> ( Model, Cmd Msg, Maybe Person )
update calendarId msg model =
    case msg of
        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Nothing ))

        Confirmed ->
            case model.asked of
                Just person ->
                    ( { model | dialog = ConfirmDialog.setBusy model.dialog }, Api.aclDelete calendarId person.ruleId (Done person), Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Done person (Ok ()) ->
            ConfirmDialog.close model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Just person ))

        Done _ (Err problem) ->
            ( { model | dialog = ConfirmDialog.setFailed problem model.dialog }, Cmd.none, Nothing )


view : Context -> Model -> Overlay Msg
view ctx model =
    let
        l =
            Context.locale ctx

        name =
            Maybe.map .name model.asked |> Maybe.withDefault ""
    in
    ConfirmDialog.view DialogMsg
        [ ConfirmDialog.settings ctx.settings
        , ConfirmDialog.message (Copy.stopHelp l name)
        , ConfirmDialog.confirmLabel (Copy.stopConfirm l)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.onConfirm Confirmed
        ]
        model.dialog
        (Copy.stopTitle l name)
