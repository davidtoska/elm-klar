module DeleteConfirm exposing (Model, Msg, Pending(..), ask, init, update, view)

{-| The confirmation before something is deleted: an event (one occurrence or the whole
series), a calendar, or a calendar taken off the person's list. The request is sent
here; what follows a deletion is asked of the shell as an `Out`.
-}

import Api
import Context exposing (Context, Out(..))
import Editor
import Gcal exposing (CalendarEntry)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Format as Format
import Klar.Locale as Locale
import Klar.Overlay exposing (Overlay)
import Klar.Radio as Radio
import Klar.Remote exposing (Problem)
import Klar.Theme as Theme
import Occurrence exposing (Occurrence)
import Time
import Ui
import Url


type Pending
    = DeleteEvent Occurrence
    | DeleteCalendar CalendarEntry
    | Unsubscribe CalendarEntry


type alias Model =
    { dialog : ConfirmDialog.State
    , pending : Maybe Pending
    , deleteAll : Bool
    }


type Msg
    = DialogMsg ConfirmDialog.Msg
    | SetAll Bool
    | Confirm
    | Cancel
    | Done (Result Problem ())


init : Model
init =
    { dialog = ConfirmDialog.init "confirm", pending = Nothing, deleteAll = False }


{-| Opens the dialog for `pending`; the focus goes back to `opener` when it closes.
-}
ask : Pending -> String -> Model -> ( Model, Cmd Msg )
ask pending opener model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.open opener model.dialog
    in
    ( { model | pending = Just pending, dialog = dialog, deleteAll = False }, Cmd.map DialogMsg cmd )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        SetAll all ->
            ( { model | deleteAll = all }, Cmd.none, [] )

        DialogMsg m ->
            ConfirmDialog.update m model.dialog
                |> (\( s, cmd ) -> ( { model | dialog = s }, Cmd.map DialogMsg cmd, [] ))

        Cancel ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model | dialog = dialog, pending = Nothing }, Cmd.map DialogMsg cmd, [] )

        Confirm ->
            let
                busy =
                    { model | dialog = ConfirmDialog.setBusy model.dialog }
            in
            case model.pending of
                Just (DeleteEvent occ) ->
                    if servedSeries occ && not model.deleteAll then
                        ( busy, deleteOne ctx occ, [] )

                    else if Ui.isRecurring occ.event && not model.deleteAll then
                        ( busy
                        , Api.patchEvent occ.calendar.id
                            occ.event.id
                            ctx.zoneName
                            (Encode.object [ ( "recurrence", Encode.list Encode.string (occ.event.recurrence ++ [ Editor.exdateLine ctx.zoneName occ ]) ) ])
                            (Done << Result.map (\_ -> ()))
                        , []
                        )

                    else
                        ( busy, Api.deleteEvent occ.calendar.id occ.event.id Done, [] )

                Just (DeleteCalendar entry) ->
                    ( busy, Api.deleteCalendar entry.id Done, [] )

                Just (Unsubscribe entry) ->
                    ( busy, Api.unsubscribe entry.id Done, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Done (Ok ()) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog

                text =
                    case model.pending of
                        Just (DeleteEvent _) ->
                            "The event was deleted."

                        Just (DeleteCalendar entry) ->
                            "The calendar “" ++ entry.summary ++ "” was deleted."

                        Just (Unsubscribe entry) ->
                            "“" ++ entry.summary ++ "” was removed from your list."

                        Nothing ->
                            "Done."
            in
            ( { model | dialog = dialog, pending = Nothing }
            , Cmd.map DialogMsg cmd
            , [ Notify Theme.Success text, Deleted, Reload, ModalClosed ]
            )

        Done (Err problem) ->
            ( { model | dialog = ConfirmDialog.setFailed problem model.dialog }, Cmd.none, [] )


{-| An occurrence of a series as the server sent it (not an exception of one): its event
record carries no rule, so the question comes from the served flags.
-}
servedSeries : Occurrence -> Bool
servedSeries occ =
    case occ.served of
        Just item ->
            item.recurring && item.seriesId == ""

        Nothing ->
            False


{-| "Only this date" of a served series: DELETE with scope `this` and the occurrence's start
(N10), which adds the date to the series' EXDATE on the server.
-}
deleteOne : Context -> Occurrence -> Cmd Msg
deleteOne ctx occ =
    let
        startMs =
            Maybe.map .startMs occ.served |> Maybe.withDefault 0
    in
    Api.call
        { method = "DELETE"
        , path = "api/events/" ++ Url.percentEncode occ.calendar.id ++ "/" ++ Url.percentEncode occ.event.id ++ "?scope=this&originalStartMs=" ++ String.fromInt startMs
        , key = Just ("delete-" ++ occ.event.id ++ "-" ++ String.fromInt startMs ++ "-" ++ String.fromInt (Time.posixToMillis ctx.now))
        , body = Just (Encode.object [])
        }
        (Decode.succeed ())
        (Done << Result.mapError Api.toProblem)


view : Model -> Overlay Msg
view model =
    let
        common =
            [ ConfirmDialog.onConfirm Confirm, ConfirmDialog.onCancel Cancel ]

        ( question, attributes ) =
            case model.pending of
                Just (DeleteEvent occ) ->
                    if Ui.isRecurring occ.event || servedSeries occ then
                        ( "Delete a repeating event"
                        , [ ConfirmDialog.tone Theme.Danger
                          , ConfirmDialog.confirmLabel "Delete"
                          , ConfirmDialog.body
                                [ Radio.view
                                    [ Radio.label "Which events?"
                                    , Radio.options [ Radio.option "one" ("Only " ++ Format.dateLong Locale.en occ.date), Radio.option "all" "All events in the series" ]
                                    , Radio.selected
                                        (Just
                                            (if model.deleteAll then
                                                "all"

                                             else
                                                "one"
                                            )
                                        )
                                    , Radio.onChange (\k -> SetAll (k == "all"))
                                    , Radio.id "delete-which"
                                    ]
                                ]
                          ]
                        )

                    else
                        ( "Delete the event?"
                        , [ ConfirmDialog.message ("“" ++ occ.event.summary ++ "” is deleted for everyone who sees this calendar.")
                          , ConfirmDialog.tone Theme.Danger
                          , ConfirmDialog.confirmLabel "Delete"
                          ]
                        )

                Just (DeleteCalendar entry) ->
                    ( "Delete the calendar?"
                    , [ ConfirmDialog.message ("“" ++ entry.summary ++ "” and all its events are deleted, also for the people it is shared with.")
                      , ConfirmDialog.tone Theme.Danger
                      , ConfirmDialog.confirmLabel "Delete calendar"
                      , ConfirmDialog.typeToConfirm entry.summary
                      ]
                    )

                Just (Unsubscribe entry) ->
                    ( "Remove from your list?"
                    , [ ConfirmDialog.message ("You stop seeing “" ++ entry.summary ++ "”. The owner can still share it with you again.")
                      , ConfirmDialog.confirmLabel "Remove"
                      ]
                    )

                Nothing ->
                    ( "Are you sure?", [] )
    in
    ConfirmDialog.view DialogMsg (common ++ attributes) model.dialog question
