module Page.Calendar exposing
    ( Model
    , Msg(..)
    , clockMoved
    , enter
    , entries
    , fetchRange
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
    , visibleRange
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
import Gcal exposing (CalendarEntry, Event, EventTime(..))
import Http
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.Remote as Remote exposing (Problem, Remote(..))
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Occurrence exposing (Occurrence)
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
                        ( { model | items = answer.items, stale = answer.stale, truncated = answer.truncated, eventsProblem = Nothing }, Cmd.none, [] )

                    Err failure ->
                        ( { model | eventsProblem = Just (Api.toProblem failure) }, Cmd.none, [] )

        GotDays range result ->
            case result of
                Ok days ->
                    if range == miniRange model then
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
                        shift item =
                            if item.calendarId == m.occurrence.calendar.id && item.eventId == m.occurrence.event.id then
                                case m.when of
                                    TimeGrid.Timed t ->
                                        { item | startMs = Time.posixToMillis t.start, endMs = Time.posixToMillis t.end }

                                    TimeGrid.AllDay _ ->
                                        item

                            else
                                item

                        items =
                            List.map shift model.items

                        moved =
                            { model | moving = Nothing, items = items }

                        key =
                            moved
                                |> occurrences ctx.zone
                                |> List.filter (\o -> o.event.id == m.occurrence.event.id && o.calendar.id == m.occurrence.calendar.id)
                                |> List.head
                                |> Maybe.map .key
                                |> Maybe.withDefault m.occurrence.key
                    in
                    ( moved
                    , Cmd.batch
                        [ Cmd.map GridMsg (TimeGrid.focusEvent Occurrence.ids key model.grid)
                        , loadEvents ctx.zoneName moved
                        ]
                    , []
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

        OpenNew ->
            ( { model | returnTo = Nothing }
            , Cmd.none
            , [ OpenEditor (newEditor model.focus (nextHour ctx) (primaryId model)) "create-event" ]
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


{-| The occurrences of every shown calendar for the period on screen, with the public
holidays, in one request; and the counts of the days of the mini month. Answers carry
`model.ticket + 1` (see `withTicket`), so an answer that comes late is dropped.
-}
loadEvents : String -> Model -> Cmd Msg
loadEvents zoneName model =
    case Remote.toMaybe model.calendars of
        Just calendars ->
            let
                ( from, to ) =
                    fetchRange model

                ids =
                    case List.map .id (List.filter .selected calendars) of
                        [] ->
                            -- No calendar is shown: only the holidays (an empty list would mean all).
                            [ "none" ]

                        some ->
                            some
            in
            Cmd.batch
                [ Served.range { from = from, to = Date.addDays -1 to, zone = zoneName, calendars = ids, holidays = True } (GotItems (model.ticket + 1))
                , loadDays zoneName ids model
                ]

        Nothing ->
            Cmd.none


miniRange : Model -> ( Date, Date )
miniRange model =
    let
        r =
            Calendar.visibleRange model.mini
    in
    ( r.from, r.to )


loadDays : String -> List String -> Model -> Cmd Msg
loadDays zoneName ids model =
    let
        ( from, to ) =
            miniRange model
    in
    Served.days { from = from, to = to, zone = zoneName, calendars = ids } (GotDays ( from, to ))


loadDaysIfMoved : String -> Model -> Model -> Cmd Msg
loadDaysIfMoved zoneName before after =
    if miniRange before == miniRange after then
        Cmd.none

    else
        loadDays zoneName (shownIds after) after


shownIds : Model -> List String
shownIds model =
    case List.map .id (List.filter .selected (entries model)) of
        [] ->
            [ "none" ]

        some ->
            some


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


spanOf : Mode -> TimeGrid.Span
spanOf mode =
    case mode of
        DayMode ->
            TimeGrid.day

        WorkWeekMode ->
            TimeGrid.workWeek

        MonthMode ->
            TimeGrid.month Time.Mon

        _ ->
            TimeGrid.week Time.Mon


step : Int -> Model -> Date
step direction model =
    case model.mode of
        DayMode ->
            Date.addDays direction model.focus

        WorkWeekMode ->
            Date.addDays (7 * direction) model.focus

        WeekMode ->
            Date.addDays (7 * direction) model.focus

        MonthMode ->
            Date.addMonths direction model.focus

        AgendaMode ->
            Date.addDays (30 * direction) model.focus


mondayOf : Date -> Date
mondayOf date =
    Date.addDays (1 - Date.weekday date) date


{-| The dates on screen, `to` exclusive: the grid's own range, or the 30 days of
the agenda.
-}
visibleRange : Model -> ( Date, Date )
visibleRange model =
    case model.mode of
        AgendaMode ->
            ( model.focus, Date.addDays 30 model.focus )

        _ ->
            let
                range =
                    TimeGrid.visibleRange model.grid
            in
            ( range.from, Date.addDays 1 range.to )


{-| What is fetched: the six weeks of the month around the period on screen, so
moving a day or a week inside a month asks the server nothing.
-}
fetchRange : Model -> ( Date, Date )
fetchRange model =
    let
        ( from, to ) =
            visibleRange model

        monthFirst =
            mondayOf (Date.startOfMonth model.focus)
    in
    if model.mode == AgendaMode then
        -- 30 days from the focus: the server answers at most 62 days.
        ( from, to )

    else
        ( minDate from monthFirst, maxDate to (Date.addDays 42 monthFirst) )


minDate : Date -> Date -> Date
minDate a b =
    if Date.compare a b == GT then
        b

    else
        a


maxDate : Date -> Date -> Date
maxDate a b =
    if Date.compare a b == GT then
        a

    else
        b


primaryId : Model -> String
primaryId model =
    entries model
        |> List.filter .primary
        |> List.head
        |> Maybe.map .id
        |> Maybe.withDefault "primary"


nextHour : Context -> Int
nextHour ctx =
    min (22 * 60) ((Time.toHour ctx.zone ctx.now + 1) * 60)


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
            ( { model | returnTo = Just "" }, Cmd.none, [ OpenEditor (editorAt ctx model when) "" ] )

        Just key ->
            case ( findOccurrence ctx key model, model.moving ) of
                ( Just occ, Nothing ) ->
                    if Occurrence.isLocked occ then
                        ( model, Cmd.none, [] )

                    else
                        let
                            ( start, end ) =
                                eventTimes ctx when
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


{-| The start and end of an event for a time of the grid: wall clock times in the
person's zone, or whole days with the exclusive end of the Google API.
-}
eventTimes : Context -> TimeGrid.When -> ( EventTime, EventTime )
eventTimes ctx when =
    case when of
        TimeGrid.Timed t ->
            let
                timed posix =
                    let
                        wall =
                            Zone.posixToWall ctx.zone posix

                        day =
                            floor (toFloat wall / 1440)
                    in
                    Timed { date = Date.fromEpochDay day, minute = wall - day * 1440, offset = "", timeZone = ctx.zoneName }
            in
            ( timed t.start, timed t.end )

        TimeGrid.AllDay d ->
            ( AllDay d.from, AllDay (Date.addDays 1 d.to) )


{-| The editor of a new event at a time chosen on the grid.
-}
editorAt : Context -> Model -> TimeGrid.When -> Editor
editorAt ctx model when =
    case eventTimes ctx when of
        ( Timed s, Timed e ) ->
            let
                base =
                    newEditor s.date s.minute (primaryId model)
            in
            { base
                | end = DateTimePicker.setValue (Just (fromWall (Date.toEpochDay e.date * 1440 + e.minute))) base.end
                , endDay = DatePicker.setValue (Just e.date) base.endDay
            }

        ( AllDay s, AllDay e ) ->
            let
                base =
                    newEditor s 540 (primaryId model)
            in
            { base | allDay = True, endDay = DatePicker.setValue (Just (Date.addDays -1 e)) base.endDay }

        _ ->
            newEditor model.focus (nextHour ctx) (primaryId model)
