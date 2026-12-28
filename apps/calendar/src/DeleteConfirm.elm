module DeleteConfirm exposing (Model, Msg, Pending(..), ask, init, isOpen, update, view)

{-| The confirmation before something is deleted: an event (one occurrence or the whole
series), a calendar, or a calendar taken off the person's list. The request is sent
here; what follows a deletion is asked of the shell as an `Out`.
-}

import Api
import Api.EventEdit as EventEdit
import Api.Occurrences as Served
import Context exposing (Context, Out(..))
import Copy.Calendar as Copy
import Editor
import Gcal exposing (CalendarEntry)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Format as Format
import Klar.Overlay exposing (Overlay)
import Klar.Radio as Radio
import Klar.Remote exposing (Problem)
import Klar.Theme as Theme
import Occurrence exposing (Occurrence)
import Ui


type Pending
    = DeleteEvent Occurrence
    | DeleteCalendar CalendarEntry
    | Unsubscribe CalendarEntry


type alias Model =
    { dialog : ConfirmDialog.State
    , pending : Maybe Pending
    , scope : String
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = DialogMsg ConfirmDialog.Msg
    | SetScope String
    | Confirm
    | Cancel
    | Done (Result Problem ())
    | Cancelled String (KlarApi.Reply EventEdit.Saved)


init : String -> Model
init seed =
    { dialog = ConfirmDialog.init "confirm", pending = Nothing, scope = "this", keys = KlarApi.keys (seed ++ "-delete"), openings = KlarApi.keys (seed ++ "-delete-dialog") }


{-| Opens the dialog for `pending`; the focus goes back to `opener` when it closes.
-}
ask : Pending -> String -> Model -> ( Model, Cmd Msg )
ask pending opener model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.open opener model.dialog

        ( openings, keys ) =
            KlarApi.newKeys model.openings
    in
    ( { model | openings = openings, keys = keys, pending = Just pending, dialog = dialog, scope = "this" }, Cmd.map DialogMsg cmd )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Context.locale ctx
    in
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
                        cancelThroughApi occ busy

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
                            Copy.deleted l

                        Just (DeleteCalendar entry) ->
                            Copy.calendarDeleted l entry.summary

                        Just (Unsubscribe entry) ->
                            Copy.calendarRemoved l entry.summary

                        Nothing ->
                            Copy.done l
            in
            ( { model | dialog = dialog, pending = Nothing }
            , Cmd.map DialogMsg cmd
            , [ Notify Theme.Success text, Deleted, Reload ]
                ++ eventGone model.pending
                ++ [ ModalClosed ]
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

        Cancelled key reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok _ ) ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.dialog

                        -- Undo for one event, one date or the whole series; "following" split the series.
                        offer =
                            case model.pending of
                                Just (DeleteEvent occ) ->
                                    if model.scope == "following" && servedSeries occ then
                                        Notify Theme.Success (Copy.deletedFrom l (Occurrence.title l occ))

                                    else
                                        OfferUndo (Copy.deletedOne l (Occurrence.title l occ)) { calendarId = occ.calendar.id, eventId = occ.event.id, title = Occurrence.title l occ, undoOf = key }

                                _ ->
                                    Notify Theme.Success (Copy.done l)
                    in
                    ( { model | dialog = dialog, pending = Nothing, keys = keys }
                    , Cmd.map DialogMsg cmd
                    , [ offer, Deleted, Reload ] ++ eventGone model.pending ++ [ ModalClosed ]
                    )

                ( keys, Err failure ) ->
                    ( { model | dialog = ConfirmDialog.setFailed failure model.dialog, keys = keys }, Cmd.none, [] )


{-| The calendar is told which event is gone, so that it can give the focus to another.
-}
eventGone : Maybe Pending -> List Out
eventGone pending =
    case pending of
        Just (DeleteEvent occ) ->
            [ EventGone occ ]

        _ ->
            []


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
cancelThroughApi : Occurrence -> Model -> ( Model, Cmd Msg, List Out )
cancelThroughApi occ model =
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

        ( keys, cmd ) =
            Api.writeUndoable (EventEdit.cancelScoped target { scope = scope, originalStartMs = startMs }) Cancelled model.keys
    in
    ( { model | keys = keys }, cmd, [] )


view : Context -> Model -> Overlay Msg
view ctx model =
    let
        l =
            Context.locale ctx

        common =
            [ ConfirmDialog.settings ctx.settings, ConfirmDialog.onConfirm Confirm, ConfirmDialog.onCancel Cancel ]

        ( question, attributes ) =
            case model.pending of
                Just (DeleteEvent occ) ->
                    if Ui.isRecurring occ.event || servedSeries occ then
                        ( Copy.deleteRepeating l
                        , [ ConfirmDialog.tone Theme.Danger
                          , ConfirmDialog.confirmLabel (Copy.delete l)
                          , ConfirmDialog.body
                                [ Radio.view
                                    [ Radio.label (Copy.which l)
                                    , Radio.options
                                        (Radio.option "this" (Copy.only l (Format.dateLong l occ.date))
                                            :: (if servedSeries occ then
                                                    [ Radio.option "following" (Copy.following l) ]

                                                else
                                                    []
                                               )
                                            ++ [ Radio.option "all" (Copy.wholeSeries l) ]
                                        )
                                    , Radio.selected (Just model.scope)
                                    , Radio.onChange SetScope
                                    , Radio.id "delete-which"
                                    ]
                                ]
                          ]
                        )

                    else
                        ( Copy.deleteEvent l
                        , [ ConfirmDialog.message (Copy.deleteEventHelp l occ.event.summary)
                          , ConfirmDialog.tone Theme.Danger
                          , ConfirmDialog.confirmLabel (Copy.delete l)
                          ]
                        )

                Just (DeleteCalendar entry) ->
                    ( Copy.deleteCalendar l
                    , [ ConfirmDialog.message (Copy.deleteCalendarHelp l entry.summary)
                      , ConfirmDialog.tone Theme.Danger
                      , ConfirmDialog.confirmLabel (Copy.deleteCalendarButton l)
                      , ConfirmDialog.typeToConfirm entry.summary
                      ]
                    )

                Just (Unsubscribe entry) ->
                    ( Copy.removeCalendar l
                    , [ ConfirmDialog.message (Copy.removeCalendarHelp l entry.summary)
                      , ConfirmDialog.confirmLabel (Copy.remove l)
                      ]
                    )

                Nothing ->
                    ( Copy.sure l, [] )
    in
    ConfirmDialog.view DialogMsg (common ++ attributes) model.dialog question


{-| Is the question on screen?
-}
isOpen : Model -> Bool
isOpen model =
    ConfirmDialog.isOpen model.dialog
