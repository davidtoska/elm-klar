module Page.Calendar exposing
    ( Model
    , Msg(..)
    , clockMoved
    , enter
    , entries
    , init
    , loadCalendars
    , occurrences
    , openDemoWeek
    , openRoute
    , refresh
    , replaceEntry
    , returnFocus
    , scrollToMorning
    , setSecondZone
    , signedOut
    , tick
    , update
    )

{-| The calendar page: the grid (day, work week, week, month) or the agenda, moving
in time, the mini month, the list of calendars in the sidebar, and the events fetched
for the period on screen.

The dialogs that start here (the event editor, the details, the confirmation) are other
modules; this one asks for them through `Out`.

-}

import Agenda
import Api
import Api.Occurrences as Served
import Context exposing (Context, Out(..))
import Dict exposing (Dict)
import Editor exposing (Editor, fromWall, newEditor)
import Gcal exposing (CalendarEntry, Event, EventTime(..), ResponseStatus)
import Http
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Calendar as Calendar
import Klar.ContextMenu as ContextMenu
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.Remote as Remote exposing (Problem, Remote(..))
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Occurrence exposing (Occurrence)
import Page.Calendar.Draft as Draft
import Page.Calendar.Load as Load
import Page.Calendar.Range exposing (fetchRange, spanOf, step)
import Process
import Route exposing (Mode(..), modeFromKey)
import Task
import Time
import Zone


{-| A move or resize on the grid while it is saved: drawn as a `pending` draft in
place of the occurrence, and dropped (the event springs back) when the save fails.
-}
type alias Moving =
    { occurrence : Occurrence
    , when : TimeGrid.When
    }


type alias Model =
    { calendars : Remote (List CalendarEntry)
    , items : List Served.Occurrence
    , stale : List Served.Stale
    , truncated : Bool
    , days : Dict String Int
    , second : Maybe ( String, Time.Zone )
    , eventsProblem : Maybe Problem
    , ticket : Int
    , mode : Mode
    , focus : Date
    , grid : TimeGrid.State
    , moving : Maybe Moving
    , returnTo : Maybe String
    , mini : Calendar.State
    , routed : Bool
    , demoOpened : Bool
    , more : Int
    , context : ContextMenu.State String
    , undos : Dict Int Occurrence
    }


type Msg
    = GotCalendars (Result Problem (List CalendarEntry))
    | GotItems Int (Result Api.Failure Served.Answer)
    | GotDays ( Date, Date ) (Result Api.Failure (Dict String Int))
    | GotFull Occurrence String (Result Problem Event)
    | GotSecondZone String (Result Http.Error Time.Zone)
    | SyncNow
    | Synced (Result Problem ())
    | GoDay Date
    | Retry
    | MiniMsg Calendar.Msg
    | SetMode String
    | GridMsg TimeGrid.Msg
    | OpenGridEvent String
    | GotMoved (Result Problem Event)
    | RevealMorning
    | GoToday
    | GoPrevious
    | GoNext
    | ToggleCalendar CalendarEntry Bool
    | GotListEntry (Result Problem CalendarEntry)
    | OpenOccurrence Occurrence
    | OpenNew
    | LoadMore
    | GotMore Int (Result Api.Failure Served.Answer)
    | ContextMsg (ContextMenu.Msg String)
    | Reply Occurrence ResponseStatus
    | DeleteOccurrence Occurrence
    | OpenPage Occurrence
    | GotReplied (Result Problem Event)
    | UndoMove Int
    | GotUndone (Result Problem Event)


{-| The page for an address: a dated address opens that period.
-}
init : Route.Route -> Model
init route =
    let
        epoch =
            Date.fromEpochDay 0

        ( mode, focus, routed ) =
            case route of
                Route.Dated m date ->
                    ( m, date, True )

                _ ->
                    ( WeekMode, epoch, False )
    in
    { calendars = Loading
    , items = []
    , stale = []
    , truncated = False
    , days = Dict.empty
    , second = Nothing
    , eventsProblem = Nothing
    , ticket = 0
    , mode = mode
    , focus = focus
    , grid = TimeGrid.init "calendar-grid" |> TimeGrid.setSpan (spanOf mode) |> TimeGrid.showDate focus
    , moving = Nothing
    , returnTo = Nothing
    , mini = Calendar.init "mini-calendar"
    , routed = routed
    , demoOpened = False
    , more = 0
    , context = ContextMenu.init "agenda-context"
    , undos = Dict.empty
    }


{-| Nobody is signed in: the lists are forgotten, the period on screen stays.
-}
signedOut : Model -> Model
signedOut model =
    { model | calendars = Loading, items = [], stale = [], days = Dict.empty }


entries : Model -> List CalendarEntry
entries model =
    Remote.toMaybe model.calendars |> Maybe.withDefault []


{-| The calendars are being fetched again (a person has just signed in).
-}
loadCalendars : Model -> ( Model, Cmd Msg )
loadCalendars model =
    ( { model | calendars = Loading }, Api.calendarList GotCalendars )


refresh : Model -> ( Model, Cmd Msg )
refresh model =
    ( { model | calendars = Remote.refresh model.calendars }, Api.calendarList GotCalendars )


{-| The page was opened by the side navigation.
-}
enter : Cmd Msg
enter =
    Cmd.batch [ scrollToMorning, Api.calendarList GotCalendars ]


{-| A dated address opens that period.
-}
openRoute : Mode -> Date -> Model -> Model
openRoute mode date model =
    showFocus { model | mode = mode, focus = date, mini = model.mini |> Calendar.setValue (Just date) |> Calendar.showDate date }


{-| The first load of a demo opens the week the demo data lives in, unless the
address named a date.
-}
openDemoWeek : String -> Date -> Model -> ( Model, Cmd Msg )
openDemoWeek zoneName date model =
    if model.routed || model.demoOpened then
        ( model, Cmd.none )

    else
        let
            next =
                showFocus { model | focus = date, demoOpened = True, mini = model.mini |> Calendar.setValue (Just date) |> Calendar.showDate date }
        in
        ( next, loadEvents zoneName next ) |> withTicket True


{-| The second zone of the person's settings: its changes of the clock are fetched.
-}
setSecondZone : String -> Model -> ( Model, Cmd Msg )
setSecondZone name model =
    if name == "" then
        ( { model | second = Nothing }, Cmd.none )

    else
        ( model, Zone.fetch name (GotSecondZone name) )


{-| The clock has been read: the first reading puts the calendar on today, unless
the address named a date.
-}
tick : { today : Date, signedIn : Bool, zoneName : String } -> Bool -> Model -> ( Model, Cmd Msg )
tick clock first model =
    let
        opening =
            if first && not model.routed then
                clock.today

            else
                model.focus

        next =
            { model
                | focus = opening
                , mini =
                    if first then
                        model.mini |> Calendar.setValue (Just opening) |> Calendar.showDate opening

                    else
                        model.mini
            }
                |> (if first then
                        showFocus

                    else
                        identity
                   )
    in
    ( next
    , if first && clock.signedIn then
        loadEvents clock.zoneName { model | focus = opening }

      else
        Cmd.none
    )
        |> withTicket first


{-| The zone changed: a calendar that showed today shows the new today.
-}
clockMoved : { before : Date, today : Date } -> Model -> Model
clockMoved dates model =
    showFocus
        { model
            | focus =
                if model.focus == dates.before then
                    dates.today

                else
                    model.focus
        }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        GotCalendars result ->
            let
                next =
                    { model | calendars = Remote.settle model.calendars result }
            in
            ( next, loadEvents ctx.zoneName next )
                |> withTicket True
                |> plain

        GotItems ticket result ->
            if ticket /= model.ticket then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok answer ->
                        ( { model | items = answer.items, stale = answer.stale, truncated = answer.truncated, eventsProblem = Nothing, more = 0 }, Cmd.none, [] )

                    Err failure ->
                        ( { model | eventsProblem = Just (Api.toProblem failure) }, Cmd.none, [] )

        GotMore ticket result ->
            case result of
                Ok answer ->
                    if ticket /= model.ticket then
                        ( model, Cmd.none, [] )

                    else
                        let
                            known item =
                                List.any (\o -> Served.key o == Served.key item) model.items
                        in
                        ( { model | items = model.items ++ List.filter (not << known) answer.items, more = model.more + 1 }, Cmd.none, [] )

                Err failure ->
                    ( model, Cmd.none, [ Notify Theme.Danger ("More days could not be loaded: " ++ Api.message (Api.toProblem failure)) ] )

        GotDays range result ->
            case result of
                Ok days ->
                    if range == Load.miniRange model then
                        ( { model | days = days }, Cmd.none, [] )

                    else
                        ( model, Cmd.none, [] )

                Err _ ->
                    ( model, Cmd.none, [] )

        GotSecondZone name (Ok zone) ->
            ( { model | second = Just ( name, zone ) }, Cmd.none, [] )

        GotSecondZone _ (Err _) ->
            ( model, Cmd.none, [] )

        GotFull occ opener (Ok event) ->
            ( model, Cmd.none, [ ShowDetails { occ | event = event } opener ] )

        GotFull occ opener (Err problem) ->
            -- What the list holds is enough to read; a person who may change it needs the whole event.
            if Gcal.canEdit occ.calendar && not (isInvitation occ) then
                ( model, Cmd.none, [ Notify Theme.Danger ("The event could not be opened: " ++ Api.message problem) ] )

            else
                ( model, Cmd.none, [ ShowDetails occ opener ] )

        SyncNow ->
            ( model
            , Api.connection "POST" "connections/google/sync" (Just (Encode.object [ ( "force", Encode.bool True ) ])) (Decode.succeed ()) Synced
            , []
            )

        Synced (Ok ()) ->
            ( model, Cmd.none, [ Reload ] )

        Synced (Err problem) ->
            ( model, Cmd.none, [ Notify Theme.Danger (Api.message problem) ] )

        GoDay date ->
            let
                next =
                    showFocus { model | mode = DayMode, focus = date, mini = model.mini |> Calendar.setValue (Just date) |> Calendar.showDate date }
            in
            ( next, Cmd.batch [ loadEvents ctx.zoneName next, scrollToMorning ] )
                |> withTicket True
                |> plain

        Retry ->
            ( model, Cmd.none, [ Reload ] )

        MiniMsg m ->
            let
                ( mini, cmd ) =
                    Calendar.update m model.mini

                chosen =
                    Calendar.value mini
            in
            if chosen /= Calendar.value model.mini then
                case chosen of
                    Just date ->
                        goTo ctx.zoneName date { model | mini = mini }
                            |> Tuple.mapSecond (\c -> Cmd.batch [ c, Cmd.map MiniMsg cmd ])
                            |> plain

                    Nothing ->
                        ( { model | mini = mini }, Cmd.map MiniMsg cmd, [] )

            else
                ( { model | mini = mini }
                , Cmd.batch [ Cmd.map MiniMsg cmd, loadDaysIfMoved ctx.zoneName model { model | mini = mini } ]
                , []
                )

        SetMode key ->
            let
                next =
                    showFocus { model | mode = modeFromKey key }
            in
            ( next, Cmd.batch [ loadEvents ctx.zoneName next, scrollToMorning ] )
                |> withTicket True
                |> plain

        GridMsg m ->
            gridMsg ctx m model

        OpenGridEvent key ->
            case findOccurrence ctx key model of
                Just occ ->
                    update ctx (OpenOccurrence occ) model

                Nothing ->
                    ( model, Cmd.none, [] )

        GotMoved (Ok _) ->
            case model.moving of
                Just m ->
                    let
                        moved =
                            { model | moving = Nothing, items = Draft.shifted m.occurrence m.when model.items }

                        undoId =
                            (Dict.keys model.undos |> List.maximum |> Maybe.withDefault 0) + 1

                        key =
                            moved
                                |> occurrences ctx.zone
                                |> List.filter (\o -> o.event.id == m.occurrence.event.id && o.calendar.id == m.occurrence.calendar.id)
                                |> List.head
                                |> Maybe.map .key
                                |> Maybe.withDefault m.occurrence.key
                    in
                    ( { moved | undos = Dict.insert undoId m.occurrence moved.undos }
                    , Cmd.batch
                        [ Cmd.map GridMsg (TimeGrid.focusEvent Occurrence.ids key model.grid)
                        , loadEvents ctx.zoneName moved
                        ]
                    , [ OfferUndo ("\"" ++ Occurrence.title m.occurrence ++ "\" was moved.") undoId ]
                    )
                        |> withTicketOut

                Nothing ->
                    ( model, Cmd.none, [] )

        GotMoved (Err problem) ->
            -- The draft goes and the event springs back to where it was.
            ( { model | moving = Nothing }, Cmd.none, [ Notify Theme.Danger ("The event could not be moved: " ++ Api.message problem) ] )

        RevealMorning ->
            ( model, Cmd.map GridMsg (TimeGrid.reveal (7 * 60) model.grid), [] )

        GoToday ->
            goTo ctx.zoneName ctx.today model |> plain

        GoPrevious ->
            goTo ctx.zoneName (step -1 model) model |> plain

        GoNext ->
            goTo ctx.zoneName (step 1 model) model |> plain

        ToggleCalendar entry on ->
            let
                next =
                    { model
                        | calendars =
                            Remote.map
                                (List.map
                                    (\c ->
                                        if c.id == entry.id then
                                            { c | selected = on }

                                        else
                                            c
                                    )
                                )
                                model.calendars
                    }
            in
            ( next
            , Cmd.batch
                [ Api.patchListEntry entry.id [ ( "selected", Encode.bool on ) ] GotListEntry
                , loadEvents ctx.zoneName next
                ]
            , []
            )
                |> withTicketOut

        GotListEntry (Ok entry) ->
            ( replaceEntry entry model, Cmd.none, [] )

        GotListEntry (Err problem) ->
            ( model, Cmd.none, [ Notify Theme.Danger (Api.message problem) ] )

        OpenOccurrence occ ->
            let
                -- An agenda row is the opener; the grid gets the focus back through TimeGrid.focusEvent.
                ( opener, returnTo ) =
                    if model.mode == AgendaMode then
                        ( Agenda.openerId occ, Nothing )

                    else
                        ( "", Just occ.key )
            in
            if needsWhole occ then
                ( { model | returnTo = returnTo }, Api.eventById occ.calendar.id occ.event.id ctx.zoneName (GotFull occ opener), [] )

            else
                ( { model | returnTo = returnTo }, Cmd.none, [ ShowDetails occ opener ] )

        OpenPage occ ->
            ( model, Cmd.none, [ Go (Occurrence.pageAddress occ) ] )

        LoadMore ->
            ( model, Load.more tags ctx.zoneName model, [] )

        ContextMsg m ->
            ContextMenu.update m model.context
                |> (\( context, cmd ) -> ( { model | context = context }, Cmd.map ContextMsg cmd, [] ))

        Reply occ status ->
            ( model, Api.respond "primary" occ.event ctx.user.email status GotReplied, [] )

        DeleteOccurrence occ ->
            ( { model | returnTo = Nothing }, Cmd.none, [ AskDeleteEvent occ ] )

        GotReplied (Ok _) ->
            ( model, Cmd.none, [ Notify Theme.Success "Your answer was sent.", Reload ] )

        GotReplied (Err problem) ->
            ( model, Cmd.none, [ Notify Theme.Danger (Api.message problem) ] )

        UndoMove id ->
            case Dict.get id model.undos of
                Just occ ->
                    let
                        ( start, end ) =
                            Draft.restored ctx occ
                    in
                    ( { model | undos = Dict.remove id model.undos }
                    , Api.patchEvent occ.calendar.id
                        occ.event.id
                        ctx.zoneName
                        (Encode.object [ ( "start", Gcal.encodeEventTime start ), ( "end", Gcal.encodeEventTime end ) ])
                        GotUndone
                    , []
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        GotUndone (Ok _) ->
            ( model, loadEvents ctx.zoneName model, [ Notify Theme.Success "The move was undone." ] )
                |> withTicketOut

        GotUndone (Err problem) ->
            ( model, Cmd.none, [ Notify Theme.Danger ("The move could not be undone: " ++ Api.message problem) ] )

        OpenNew ->
            ( { model | returnTo = Nothing }
            , Cmd.none
            , [ OpenEditor (newEditor model.focus (Draft.nextHour ctx) (primaryId model)) "create-event" ]
            )


plain : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
plain ( model, cmd ) =
    ( model, cmd, [] )


gridMsg : Context -> TimeGrid.Msg -> Model -> ( Model, Cmd Msg, List Out )
gridMsg ctx m model =
    let
        ( grid, cmd ) =
            TimeGrid.update m model.grid

        gridCmd =
            Cmd.map GridMsg cmd

        range =
            TimeGrid.visibleRange grid

        after =
            { model | grid = grid }
    in
    case TimeGrid.change Occurrence.ids model.grid grid of
        Just change ->
            applyChange ctx change after
                |> (\( next, c, outs ) -> ( next, Cmd.batch [ gridCmd, c ], outs ))

        Nothing ->
            if range /= TimeGrid.visibleRange model.grid then
                -- PageUp, PageDown or a held event past the edge: the grid shows another period.
                let
                    date =
                        case model.mode of
                            MonthMode ->
                                Date.addDays 7 range.from

                            _ ->
                                range.from

                    next =
                        { after | focus = date, mini = model.mini |> Calendar.setValue (Just date) |> Calendar.showDate date }
                in
                if fetchRange next == fetchRange model then
                    ( next, gridCmd, [] )

                else
                    ( next, Cmd.batch [ gridCmd, loadEvents ctx.zoneName next ] ) |> withTicket True |> plain

            else
                ( after, gridCmd, [] )


{-| A new ticket for the event requests that the command just sent, so that
older answers are dropped. `loadEvents` reads `model.ticket + 1`.
-}
withTicket : Bool -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
withTicket bump ( model, cmd ) =
    if bump then
        ( { model | ticket = model.ticket + 1 }, cmd )

    else
        ( model, cmd )


withTicketOut : ( Model, Cmd Msg, List Out ) -> ( Model, Cmd Msg, List Out )
withTicketOut ( model, cmd, outs ) =
    ( { model | ticket = model.ticket + 1 }, cmd, outs )


replaceEntry : CalendarEntry -> Model -> Model
replaceEntry entry model =
    { model
        | calendars =
            Remote.map
                (List.map
                    (\c ->
                        if c.id == entry.id then
                            entry

                        else
                            c
                    )
                )
                model.calendars
    }


tags : Load.Tags Msg
tags =
    { items = GotItems, more = GotMore, days = GotDays }


loadEvents : String -> Model -> Cmd Msg
loadEvents =
    Load.events tags


loadDaysIfMoved : String -> Model -> Model -> Cmd Msg
loadDaysIfMoved =
    Load.daysIfMoved tags


{-| The occurrences on screen, in the wall minutes of the person's zone. Those the
person declined are not drawn.
-}
occurrences : Time.Zone -> Model -> List Occurrence
occurrences zone model =
    model.items
        |> List.filter (\item -> not (item.invited && item.response == "declined"))
        |> List.map (Occurrence.fromServed zone (entries model))


{-| Does the details dialog need the whole event first? Not for a holiday or an
event the server has masked.
-}
needsWhole : Occurrence -> Bool
needsWhole occ =
    case occ.served of
        Just item ->
            item.masked == Served.Unmasked && not (Occurrence.isHoliday occ)

        Nothing ->
            False


isInvitation : Occurrence -> Bool
isInvitation occ =
    occ.served |> Maybe.map .invited |> Maybe.withDefault False


goTo : String -> Date -> Model -> ( Model, Cmd Msg )
goTo zoneName date model =
    let
        next =
            showFocus { model | focus = date, mini = model.mini |> Calendar.setValue (Just date) |> Calendar.showDate date }
    in
    if fetchRange next == fetchRange model then
        ( next, loadDaysIfMoved zoneName model next )

    else
        ( next, loadEvents zoneName next ) |> withTicket True


{-| Scrolls the hours to 07:00 once the grid is drawn.
-}
scrollToMorning : Cmd Msg
scrollToMorning =
    Process.sleep 200
        |> Task.perform (\_ -> RevealMorning)


{-| The grid shows the period of `focus` in the span of `mode`.
-}
showFocus : Model -> Model
showFocus model =
    { model | grid = model.grid |> TimeGrid.setSpan (spanOf model.mode) |> TimeGrid.showDate model.focus }


primaryId : Model -> String
primaryId model =
    entries model
        |> List.filter .primary
        |> List.head
        |> Maybe.map .id
        |> Maybe.withDefault "primary"


{-| When a dialog opened from the grid has just closed, the focus goes back to the
grid: to the event it was about, or to the slots it was made from.
-}
returnFocus : Model -> ( Model, Cmd Msg )
returnFocus model =
    case model.returnTo of
        Just "" ->
            ( { model | returnTo = Nothing }, Cmd.map GridMsg (TimeGrid.focus model.grid) )

        Just key ->
            ( { model | returnTo = Nothing }, Cmd.map GridMsg (TimeGrid.focusEvent Occurrence.ids key model.grid) )

        Nothing ->
            ( model, Cmd.none )


{-| The occurrence of a grid event, among those fetched (a held event may have
been carried past the period on screen).
-}
findOccurrence : Context -> String -> Model -> Maybe Occurrence
findOccurrence ctx key model =
    occurrences ctx.zone model
        |> List.filter (\o -> o.key == key)
        |> List.head


{-| A finished gesture on the grid. A new event opens the editor with that time; a
move or resize of an event the person may change is saved at once (drawn as a
draft until the answer), and anything else springs back.
-}
applyChange : Context -> TimeGrid.Change String -> Model -> ( Model, Cmd Msg, List Out )
applyChange ctx change model =
    let
        when =
            TimeGrid.changeWhen change
    in
    case TimeGrid.changeEvent change of
        Nothing ->
            ( { model | returnTo = Just "" }, Cmd.none, [ OpenEditor (Draft.editorAt ctx { focus = model.focus, calendarId = primaryId model } when) "" ] )

        Just key ->
            case ( findOccurrence ctx key model, model.moving ) of
                ( Just occ, Nothing ) ->
                    if Occurrence.isLocked occ then
                        ( model, Cmd.none, [] )

                    else
                        let
                            ( start, end ) =
                                Draft.eventTimes ctx when
                        in
                        ( { model | moving = Just { occurrence = occ, when = when } }
                        , Api.patchEvent occ.calendar.id
                            occ.event.id
                            ctx.zoneName
                            (Encode.object [ ( "start", Gcal.encodeEventTime start ), ( "end", Gcal.encodeEventTime end ) ])
                            GotMoved
                        , []
                        )

                _ ->
                    ( model, Cmd.none, [] )
