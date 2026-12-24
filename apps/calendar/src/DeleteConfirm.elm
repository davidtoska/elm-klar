module DeleteConfirm exposing (Model, Msg, Pending(..), ask, init, isOpen, update, view)

{-| The confirmation before something is deleted: an event (one occurrence or the whole
series), a calendar, or a calendar taken off the person's list. The request is sent
here; what follows a deletion is asked of the shell as an `Out`.
-}

import Api exposing (Failure)
import Api.EventEdit as EventEdit
import Api.Occurrences as Served
import Context exposing (Context, Out(..))
import Editor
import Gcal exposing (CalendarEntry)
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
import WriteKey


type Pending
    = DeleteEvent Occurrence
    | DeleteCalendar CalendarEntry
    | Unsubscribe CalendarEntry


type alias Model =
    { dialog : ConfirmDialog.State
    , pending : Maybe Pending
    , scope : String
    , keys : WriteKey.State
    }


type Msg
    = DialogMsg ConfirmDialog.Msg
    | SetScope String
    | Confirm
    | Cancel
    | Done (Result Problem ())
    | Cancelled String (Result Failure EventEdit.Saved)


init : Model
init =
    { dialog = ConfirmDialog.init "confirm", pending = Nothing, scope = "this", keys = WriteKey.init "delete" }


{-| Opens the dialog for `pending`; the focus goes back to `opener` when it closes.
-}
ask : Pending -> String -> Model -> ( Model, Cmd Msg )
ask pending opener model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.open opener model.dialog
    in
    ( { model | pending = Just pending, dialog = dialog, scope = "this" }, Cmd.map DialogMsg cmd )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        SetScope scope ->
            ( { model | scope = scope }, Cmd.none, [] )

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
                    if throughEventApi occ then
                        cancelThroughApi ctx occ busy

                    else if Ui.isRecurring occ.event && model.scope /= "all" then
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
                ++ (case model.pending of
                        Just (DeleteCalendar entry) ->
                            [ CalendarGone entry.id ]

                        Just (Unsubscribe entry) ->
                            [ CalendarGone entry.id ]

                        _ ->
                            []
                   )
            )

        Done (Err problem) ->
            ( { model | dialog = ConfirmDialog.setFailed problem model.dialog }, Cmd.none, [] )

        Cancelled key (Ok _) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog

                -- Undo for one event, one date or the whole series; "following" split the series.
                offer =
                    case model.pending of
                        Just (DeleteEvent occ) ->
                            if model.scope == "following" && servedSeries occ then
                                Notify Theme.Success ("“" ++ Occurrence.title occ ++ "” was deleted from this date on.")

                            else
                                OfferUndo ("“" ++ Occurrence.title occ ++ "” was deleted.") { calendarId = occ.calendar.id, eventId = occ.event.id, title = Occurrence.title occ, undoOf = key }

                        _ ->
                            Notify Theme.Success "Done."
            in
            ( { model | dialog = dialog, pending = Nothing, keys = WriteKey.confirm model.keys }
            , Cmd.map DialogMsg cmd
            , [ offer, Deleted, Reload, ModalClosed ]
            )

        Cancelled _ (Err failure) ->
            ( { model | dialog = ConfirmDialog.setFailed (Api.toProblem failure) model.dialog, keys = WriteKey.confirm model.keys }, Cmd.none, [] )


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


{-| An occurrence the person may change, as the server sent it, is deleted through the event
API (N10): one Idempotency-Key per delete, so that Undo can name it. Anything else (an event
the person is only a guest of) keeps the Google-shaped route.
-}
throughEventApi : Occurrence -> Bool
throughEventApi occ =
    case occ.served of
        Just item ->
            (item.role == "owner" || item.role == "writer") && not item.invited && item.masked == Served.Unmasked

        Nothing ->
            False


{-| DELETE with the scope the person chose for a series, addressed by the occurrence's start.
-}
cancelThroughApi : Context -> Occurrence -> Model -> ( Model, Cmd Msg, List Out )
cancelThroughApi ctx occ model =
    let
        startMs =
            Maybe.map .startMs occ.served |> Maybe.withDefault 0

        scope =
            if servedSeries occ then
                model.scope

            else
                ""

        target =
            { calendarId = occ.calendar.id, eventId = occ.event.id }

        ( keys, key ) =
            WriteKey.for (occ.key ++ "/" ++ scope) (Encode.object [ ( "scope", Encode.string scope ) ]) (WriteKey.start (Time.posixToMillis ctx.now) model.keys)
    in
    ( { model | keys = keys }, EventEdit.cancelScoped target { scope = scope, originalStartMs = startMs } key (Cancelled key), [] )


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
                                    , Radio.options
                                        (Radio.option "this" ("Only " ++ Format.dateLong Locale.en occ.date)
                                            :: (if servedSeries occ then
                                                    [ Radio.option "following" "This and following events" ]

                                                else
                                                    []
                                               )
                                            ++ [ Radio.option "all" "All events in the series" ]
                                        )
                                    , Radio.selected (Just model.scope)
                                    , Radio.onChange SetScope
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


{-| Is the question on screen?
-}
isOpen : Model -> Bool
isOpen model =
    ConfirmDialog.isOpen model.dialog
