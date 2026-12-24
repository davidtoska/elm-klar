module Page.EventEdit.FindTime exposing (Choice, Msg(..), Need, State, Window, enter, init, lengthOf, movable, proposalOf, sync, update)

{-| "Find a time" (screen 7, N14b), a mode of the event editor: everybody's day side by side with
the proposal drawn in each column, fourteen days with the number of times that fit, and ranked
suggestions. The event's form keeps the time; this module reads it (`Need`) and answers with a
new one (`Choice`), so nothing typed in the editor is lost.

The view is in `Page.EventEdit.FindTimeView`.

-}

import Api exposing (Failure)
import Api.Schedule as Schedule exposing (Answer, Question, Search, Status(..), Suggestion, Suggestions)
import Context exposing (Context)
import Event.Proposal as Proposal
import Http
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.TimeGrid as TimeGrid
import Page.EventEdit.Wall as Wall
import Process
import Task
import Time
import Zone


{-| What the form says: the guests as it holds them (addresses and groups), who is asked (the
organiser too), the wall clock and its zone, the room, and the sites a room may be on.
-}
type alias Need =
    { title : String
    , guests : List String
    , people : List String
    , allDay : Bool
    , start : String
    , end : String
    , zone : String
    , room : Maybe String
    , sites : List { id : String, name : String }
    , exclude : Maybe String
    , back : String
    }


{-| A new time for the form, on the wall clock of the event's zone, and a room when one is chosen.
-}
type alias Choice =
    { start : String, end : String, room : Maybe String }


type alias State =
    { grid : TimeGrid.State
    , strip : Calendar.State
    , from : Maybe Date
    , optional : List String
    , needRoom : Bool
    , features : List String
    , site : Select.State String
    , sliding : Maybe Int
    , dayAsked : Maybe Question
    , day : Remote Answer
    , searchAsked : Maybe Search
    , found : Remote Suggestions
    , zone : Maybe ( String, Time.Zone )
    , zoneAsked : String
    , revealed : Bool
    }


type Msg
    = GridMsg TimeGrid.Msg
    | StripMsg Calendar.Msg
    | SiteMsg (Select.Msg String)
    | SetRequired (List String)
    | SetNeedRoom Bool
    | SetFeatures (List String)
    | Sliding Float
    | SetLength Float
    | StepDay Int
    | Pick Suggestion
    | GotDay Question (Result Failure Answer)
    | GotFound Search (Result Failure Suggestions)
    | GotZone String (Result Http.Error Time.Zone)
    | RetryDay
    | RetrySearch
    | RevealAgain


type alias Window =
    { start : Time.Posix, end : Time.Posix }


init : State
init =
    { grid = TimeGrid.init "find-grid" |> TimeGrid.setSpan TimeGrid.day
    , strip = Calendar.init "find-days"
    , from = Nothing
    , optional = []
    , needRoom = False
    , features = []
    , site = Select.init "find-site" |> Select.setValue (Just "")
    , sliding = Nothing
    , dayAsked = Nothing
    , day = Remote.NotAsked
    , searchAsked = Nothing
    , found = Remote.NotAsked
    , zone = Nothing
    , zoneAsked = ""
    , revealed = False
    }


{-| The mode was opened: a room already chosen in the event is looked for from the start, and the
grid opens a little before the proposal.
-}
enter : Context -> Need -> State -> ( State, Cmd Msg )
enter ctx need state =
    let
        ( next, cmd ) =
            sync ctx need { state | needRoom = state.needRoom || need.room /= Nothing, revealed = False }
    in
    ( next, Cmd.batch [ cmd, reveal ctx need next ] )


reveal : Context -> Need -> State -> Cmd Msg
reveal ctx need state =
    let
        minute =
            proposalOf ctx need state
                |> Maybe.map (\w -> max 0 (modBy 1440 (Zone.posixToWall ctx.zone w.start) - 120))
                |> Maybe.withDefault 420
    in
    Cmd.map GridMsg (TimeGrid.reveal minute state.grid)


{-| The clock of the event's own zone; the reader's when it is the same.
-}
zoneFor : Context -> Need -> State -> Maybe Time.Zone
zoneFor ctx need state =
    if need.zone == ctx.zoneName then
        Just ctx.zone

    else
        case state.zone of
            Just ( name, zone ) ->
                if name == need.zone then
                    Just zone

                else
                    Nothing

            Nothing ->
                Nothing


{-| The time the form shows, when it is one that can be moved.
-}
proposalOf : Context -> Need -> State -> Maybe Window
proposalOf ctx need state =
    let
        moment zone text =
            Maybe.map2 (\day time -> Zone.wallToPosix zone (Date.toEpochDay day * 1440 + time.hour * 60 + time.minute))
                (Wall.dateOf text)
                (Wall.timeOf text)
    in
    if movable need then
        zoneFor ctx need state
            |> Maybe.andThen (\zone -> Maybe.map2 Window (moment zone need.start) (moment zone need.end))

    else
        Nothing


{-| A time on the clock from five minutes to eight hours long: what the server can look for.
-}
movable : Need -> Bool
movable need =
    let
        minuteOf text =
            Maybe.map2 (\day time -> Date.toEpochDay day * 1440 + time.hour * 60 + time.minute) (Wall.dateOf text) (Wall.timeOf text)
    in
    case ( need.allDay, minuteOf need.start, minuteOf need.end ) of
        ( False, Just from, Just to ) ->
            to - from >= 5 && to - from <= 480

        _ ->
            False


lengthOf : Window -> Int
lengthOf window =
    (Time.posixToMillis window.end - Time.posixToMillis window.start) // 60000


{-| Asks for what the form or the choices here changed; a question already asked is not repeated.
-}
sync : Context -> Need -> State -> ( State, Cmd Msg )
sync ctx need state =
    if List.isEmpty need.guests || not (movable need) then
        ( { state | dayAsked = Nothing, day = Remote.NotAsked, searchAsked = Nothing, found = Remote.NotAsked }, Cmd.none )

    else
        case proposalOf ctx need state of
            Nothing ->
                if state.zoneAsked == need.zone then
                    ( state, Cmd.none )

                else
                    ( { state | zoneAsked = need.zone }, Zone.fetch need.zone (GotZone need.zone) )

            Just proposal ->
                let
                    day =
                        Date.fromPosix ctx.zone proposal.start

                    from =
                        Proposal.windowStart ctx.today day state.from
                in
                { state
                    | from = Just from
                    , optional = List.filter (\o -> List.member o need.guests) state.optional
                    , grid =
                        if (TimeGrid.visibleRange state.grid).from == day then
                            state.grid

                        else
                            TimeGrid.showDate day state.grid
                    , strip =
                        if Calendar.value state.strip == Just day then
                            state.strip

                        else
                            Calendar.setValue (Just day) state.strip |> Calendar.showDate day
                }
                    |> askDay ctx need day
                    |> andThen (askSearch ctx need proposal from)


andThen : (State -> ( State, Cmd Msg )) -> ( State, Cmd Msg ) -> ( State, Cmd Msg )
andThen f ( state, cmd ) =
    f state |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])


askDay : Context -> Need -> Date -> State -> ( State, Cmd Msg )
askDay ctx need day state =
    let
        question =
            { people = need.people
            , rooms = roomOf need state |> Maybe.map List.singleton |> Maybe.withDefault []
            , from = Date.toIso day ++ "T00:00"
            , to = Date.toIso (Date.addDays 1 day) ++ "T00:00"
            , zone = ctx.zoneName
            , allDay = False
            , exclude = need.exclude
            }
    in
    if state.dayAsked == Just question then
        ( state, Cmd.none )

    else
        ( { state | dayAsked = Just question, day = Remote.refresh state.day }, Schedule.freeBusy question (GotDay question) )


askSearch : Context -> Need -> Window -> Date -> State -> ( State, Cmd Msg )
askSearch ctx need proposal from state =
    let
        question =
            { people = List.filter (\p -> not (List.member p state.optional)) need.people
            , optional = state.optional
            , minutes = lengthOf proposal
            , from = Date.toIso from
            , to = Date.toIso (Date.addDays 14 from)
            , zone = ctx.zoneName
            , room =
                if state.needRoom then
                    Just { site = Select.value state.site |> Maybe.andThen filled, features = state.features }

                else
                    Nothing
            , exclude = need.exclude
            }
    in
    if state.searchAsked == Just question then
        ( state, Cmd.none )

    else
        ( { state | searchAsked = Just question, found = Remote.refresh state.found }, Schedule.suggestions question (GotFound question) )


filled : String -> Maybe String
filled text =
    if text == "" then
        Nothing

    else
        Just text


{-| The room with a column: the event's own, or the best one of the first suggestion.
-}
roomOf : Need -> State -> Maybe String
roomOf need state =
    case ( need.room, state.needRoom ) of
        ( Just id, _ ) ->
            Just id

        ( Nothing, True ) ->
            Remote.toMaybe state.found
                |> Maybe.andThen (\f -> List.head f.items)
                |> Maybe.andThen (\s -> List.head s.rooms)
                |> Maybe.map .id

        _ ->
            Nothing


update : Context -> Need -> Msg -> State -> ( State, Cmd Msg, Maybe Choice )
update ctx need msg state =
    let
        stay next =
            ( next, Cmd.none, Nothing )

        proposal =
            proposalOf ctx need state

        choose window =
            zoneFor ctx need state
                |> Maybe.map (\zone -> { start = wallText zone window.start, end = wallText zone window.end, room = Nothing })

        toDay day =
            Maybe.map (Proposal.onDay ctx.zone day) proposal |> Maybe.andThen choose
    in
    case msg of
        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner state.grid

                shown =
                    (TimeGrid.visibleRange grid).from

                choice =
                    case ( TimeGrid.change Ids.string state.grid grid, proposal ) of
                        ( Just change, Just now ) ->
                            case TimeGrid.changeWhen change of
                                TimeGrid.Timed gesture ->
                                    choose (Proposal.movedTo now (TimeGrid.changeEvent change) gesture)

                                TimeGrid.AllDay _ ->
                                    Nothing

                        _ ->
                            -- The grid went to another day with the keyboard: the proposal goes with it.
                            if shown /= (TimeGrid.visibleRange state.grid).from then
                                toDay shown

                            else
                                Nothing
            in
            ( { state | grid = grid }, Cmd.map GridMsg cmd, choice )

        StripMsg inner ->
            let
                ( strip, cmd ) =
                    Calendar.update inner state.strip
            in
            ( { state | strip = strip }
            , Cmd.map StripMsg cmd
            , if Calendar.value strip == Calendar.value state.strip then
                Nothing

              else
                Calendar.value strip |> Maybe.andThen toDay
            )

        StepDay days ->
            ( state, Cmd.none, proposal |> Maybe.andThen (\w -> toDay (Date.addDays days (Date.fromPosix ctx.zone w.start))) )

        SiteMsg inner ->
            let
                ( site, cmd ) =
                    Select.update inner state.site
            in
            ( { state | site = site }, Cmd.map SiteMsg cmd, Nothing )

        SetRequired required ->
            stay { state | optional = List.filter (\g -> not (List.member g required)) need.guests }

        SetNeedRoom on ->
            stay { state | needRoom = on }

        SetFeatures features ->
            stay { state | features = features }

        Sliding length ->
            stay { state | sliding = Just (round length) }

        SetLength length ->
            ( { state | sliding = Nothing }
            , Cmd.none
            , proposal |> Maybe.andThen (\w -> choose { w | end = Time.millisToPosix (Time.posixToMillis w.start + round length * 60000) })
            )

        Pick suggestion ->
            ( state
            , Cmd.none
            , choose { start = Time.millisToPosix suggestion.startMs, end = Time.millisToPosix suggestion.endMs }
                |> Maybe.map (\c -> { c | room = pickedRoom need suggestion })
            )

        GotDay question result ->
            if state.dayAsked == Just question then
                -- The first answer draws the columns: only now is there something to scroll.
                ( { state | day = Remote.settle state.day (Result.mapError Api.toProblem result), revealed = True }
                , if state.revealed then
                    Cmd.none

                  else
                    -- KLAR GAP: TimeGrid.reveal does nothing until the hours are drawn. One time in six the hours were not in place yet, and the grid stayed at midnight.
                    Cmd.batch [ reveal ctx need state, Process.sleep 150 |> Task.perform (\_ -> RevealAgain) ]
                , Nothing
                )

            else
                stay state

        GotFound question result ->
            if state.searchAsked == Just question then
                stay { state | found = Remote.settle state.found (Result.mapError Api.toProblem result) }

            else
                stay state

        GotZone name (Ok zone) ->
            stay { state | zone = Just ( name, zone ) }

        GotZone _ (Err _) ->
            stay { state | zoneAsked = "" }

        RevealAgain ->
            ( state, reveal ctx need state, Nothing )

        RetryDay ->
            stay { state | dayAsked = Nothing }

        RetrySearch ->
            stay { state | searchAsked = Nothing }


{-| The event's room when the suggestion offers it, else the smallest that fits.
-}
pickedRoom : Need -> Suggestion -> Maybe String
pickedRoom need suggestion =
    if List.any (\r -> Just r.id == need.room) suggestion.rooms then
        need.room

    else
        List.head suggestion.rooms |> Maybe.map .id


wallText : Time.Zone -> Time.Posix -> String
wallText zone posix =
    let
        minute =
            modBy 1440 (Zone.posixToWall zone posix)
    in
    Wall.wallOf (Date.fromPosix zone posix) { hour = minute // 60, minute = modBy 60 minute }
