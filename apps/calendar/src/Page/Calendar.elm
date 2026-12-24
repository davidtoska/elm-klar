module Page.Calendar exposing
    ( Model, Msg(..), init, update, overlays
    , enter, openRoute, openDemoWeek, adopt, loadCalendars, refresh, quietly, tick, clockMoved, setSecondZone, setChoices, signedOut
    , entries, occurrences, shownDate, replaceEntry, returnFocus, scrollToMorning
    )

{-| The calendar page: the grid (day, work week, week, month) or the agenda, moving
in time, the mini month, the list of calendars in the sidebar, and the events fetched
for the period on screen.

The dialogs that start here (the event editor, the details, the confirmation) are other
modules; this one asks for them through `Out`.

@docs Model, Msg, init, update, overlays
@docs enter, openRoute, openDemoWeek, adopt, loadCalendars, refresh, quietly, tick, clockMoved, setSecondZone, setChoices, signedOut
@docs entries, occurrences, shownDate, replaceEntry, returnFocus, scrollToMorning

-}

import Agenda
import Api
import Api.Occurrences as Served
import Api.People exposing (Hour)
import Api.Settings exposing (Personal)
import Context exposing (Context, Out(..), Undoable)
import Copy.Calendar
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
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Problem, Remote(..))
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Occurrence exposing (Occurrence)
import Page.Calendar.Choices as Choices exposing (Choices)
import Page.Calendar.Draft as Draft
import Page.Calendar.Load as Load
import Page.Calendar.Move as Move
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
    , move : Move.Model
    , choices : Choices.Model
    , weekStart : Int
    , hours : List Hour
    , opened : Bool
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
    | Undo Undoable
    | MoveMsg Move.Msg
    | ChoicesMsg Choices.Msg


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
    , grid = TimeGrid.init "calendar-grid" |> TimeGrid.setSpan (spanOf { weekends = True, weekStart = 1 } mode) |> TimeGrid.showDate focus
    , moving = Nothing
    , returnTo = Nothing
    , mini = Calendar.init "mini-calendar"
    , routed = routed
    , demoOpened = False
    , more = 0
    , context = ContextMenu.init "agenda-context"
    , move = Move.init
    , choices = Choices.init
    , weekStart = 1
    , hours = []
    , opened = False
    }


{-| Nobody is signed in: the lists are forgotten, the period on screen stays.
-}
signedOut : Model -> Model
signedOut model =
    { model | calendars = Loading, items = [], stale = [], days = Dict.empty, choices = Choices.init, opened = False }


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


{-| Others changed something: the events on screen are read again without dimming them. The grid keeps
its focus, its scroll and a move in progress; those are its own state.
-}
quietly : Context -> Model -> ( Model, Cmd Msg )
quietly ctx model =
    if Remote.toMaybe model.calendars == Nothing then
        ( model, Cmd.none )

    else
        ( model, loadEvents ctx.zoneName model ) |> withTicket True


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


{-| The day the calendar stands on.
-}
shownDate : Model -> Date
shownDate model =
    model.focus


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


{-| The person's settings: the first day of the week, the hours the grid shades, and once per
sign-in the view the calendar opens in, unless the address named one.
-}
adopt : String -> Personal -> Model -> ( Model, Cmd Msg )
adopt zoneName personal model =
    let
        next =
            showFocus
                { model
                    | weekStart = personal.settings.weekStart
                    , hours = personal.hours
                    , opened = True
                    , mode =
                        if model.routed || model.opened then
                            model.mode

                        else
                            modeFromKey (String.toLower personal.settings.view)
                }
    in
    if fetchRange next == fetchRange model then
        ( next, Cmd.none )

    else
        ( next, loadEvents zoneName next ) |> withTicket True


{-| The second zone of the person's settings: its changes of the clock are fetched.
-}
setSecondZone : String -> Model -> ( Model, Cmd Msg )
setSecondZone name model =
    if name == "" then
        ( { model | second = Nothing }, Cmd.none )

    else
        ( model, Zone.fetch name (GotSecondZone name) )


{-| The choices of the "View" menu, as the session has them.
-}
setChoices : Choices -> Model -> Model
setChoices choices model =
    showFocus { model | choices = Choices.adopt choices model.choices }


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
                    ( model, Cmd.none, [ Notify Theme.Danger (Copy.Calendar.moreFailed (Context.locale ctx) (Api.message (Context.locale ctx) (Api.toProblem failure))) ] )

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
            if Gcal.canEdit occ.calendar && not (Occurrence.isInvitation occ) then
                ( model, Cmd.none, [ Notify Theme.Danger (Copy.Calendar.openFailed (Context.locale ctx) (Api.message (Context.locale ctx) problem)) ] )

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
            ( model, Cmd.none, [ Notify Theme.Danger (Api.message (Context.locale ctx) problem) ] )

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

        MoveMsg inner ->
            case Move.update (Context.locale ctx) inner model.move of
                ( move, cmd, Move.Working ) ->
                    ( { model | move = move }, Cmd.map MoveMsg cmd, [] )

                ( move, cmd, Move.Finished saved outs ) ->
                    -- A refusal drops the draft: the event springs back to where it was.
                    let
                        moved =
                            case ( saved, model.moving ) of
                                ( True, Just m ) ->
                                    { model | items = Draft.shifted m.occurrence m.when model.items }

                                _ ->
                                    model

                        focus =
                            case model.moving of
                                Just m ->
                                    Cmd.map GridMsg (TimeGrid.focusEvent Occurrence.ids m.occurrence.key model.grid)

                                Nothing ->
                                    Cmd.none

                        next =
                            { moved | move = move, moving = Nothing }
                    in
                    ( next, Cmd.batch [ Cmd.map MoveMsg cmd, focus, loadEvents ctx.zoneName next ], outs )
                        |> withTicketOut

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
                    replaceEntry { entry | selected = on } model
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
            ( model, Cmd.none, [ Notify Theme.Danger (Api.message (Context.locale ctx) problem) ] )

        OpenOccurrence occ ->
            let
                -- An agenda row is the opener; the grid gets the focus back through TimeGrid.focusEvent.
                ( opener, returnTo ) =
                    if model.mode == AgendaMode then
                        ( Agenda.openerId occ, Nothing )

                    else
                        ( "", Just occ.key )
            in
            if Occurrence.needsWhole occ then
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
            ( model, Cmd.none, [ Notify Theme.Success (Copy.Calendar.answerSent (Context.locale ctx)), Reload ] )

        GotReplied (Err problem) ->
            ( model, Cmd.none, [ Notify Theme.Danger (Api.message (Context.locale ctx) problem) ] )

        Undo undoable ->
            Move.undo (Time.posixToMillis ctx.now) undoable model.move
                |> (\( move, cmd ) -> ( { model | move = move }, Cmd.map MoveMsg cmd, [] ))

        ChoicesMsg inner ->
            Choices.update ctx inner model.choices
                |> (\( choices, cmd, outs ) ->
                        ( if choices.value == model.choices.value then
                            { model | choices = choices }

                          else
                            showFocus { model | choices = choices }
                        , Cmd.map ChoicesMsg cmd
                        , outs
                        )
                   )

        OpenNew ->
            ( { model | returnTo = Nothing }
            , Cmd.none
            , [ OpenEditor (newEditor ctx.eventMinutes model.focus (Draft.nextHour ctx) (primaryId model)) "create-event" ]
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
    { model | calendars = Remote.map (Gcal.replaceEntry entry) model.calendars }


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
person declined are not drawn unless the "View" menu asks for them.
-}
occurrences : Time.Zone -> Model -> List Occurrence
occurrences zone model =
    model.items
        |> List.filter (\item -> model.choices.value.declined || not (item.invited && item.response == "declined"))
        |> List.map (Occurrence.fromServed zone (entries model))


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
    { model | grid = model.grid |> TimeGrid.setSpan (spanOf { weekends = model.choices.value.weekends, weekStart = model.weekStart } model.mode) |> TimeGrid.showDate model.focus }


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


{-| The dialog a move of a series or a meeting with guests opens, for `AppShell.overlays`.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ Klar.Overlay.map MoveMsg (Move.view ctx.settings model.move) ]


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
            ( { model | returnTo = Just "" }, Cmd.none, [ OpenEditor (Draft.editorAt ctx { focus = model.focus, calendarId = primaryId model, slot = model.choices.value.slotMinutes } when) "" ] )

        Just key ->
            case ( findOccurrence ctx key model, model.moving ) of
                ( Just occ, Nothing ) ->
                    if Occurrence.isLocked occ then
                        ( model, Cmd.none, [] )

                    else
                        Move.start (Time.posixToMillis ctx.now) (Move.askFor ctx occ when) model.move
                            |> (\( move, cmd ) -> ( { model | moving = Just { occurrence = occ, when = when }, move = move }, Cmd.map MoveMsg cmd, [] ))

                _ ->
                    ( model, Cmd.none, [] )
