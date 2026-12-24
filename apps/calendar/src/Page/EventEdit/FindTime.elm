module Page.EventEdit.FindTime exposing
    ( Msg, Need, State, Choice
    , init, enter, sync, update, view
    )

{-| "Find a time" (screen 7, N14b), a mode of the event editor: everybody's day side by side with
the proposal drawn in each column, fourteen days with the number of times that fit, and ranked
suggestions. The event's form keeps the time; this module reads it (`Need`) and answers with a
new one (`Choice`), so nothing typed in the editor is lost.

@docs Msg, Need, State, Choice
@docs init, enter, sync, update, view

-}

import Api exposing (Failure)
import Api.Schedule as Schedule exposing (Answer, Question, Search, Status(..), Suggestion, Suggestions)
import Context exposing (Context)
import Copy.FindTime as Copy
import Copy.Holidays as Holidays
import Copy.Rooms as RoomCopy
import Copy.Schedule as ScheduleCopy
import Event.Proposal as Proposal
import Html exposing (Html)
import Http
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Card as Card
import Klar.CheckboxGroup as CheckboxGroup
import Klar.Date as Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Slider as Slider
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Page.EventEdit.Wall as Wall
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
                    reveal ctx need state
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



-- VIEW


view : Context -> Need -> State -> Html Msg
view ctx need state =
    let
        l =
            Context.locale ctx

        back =
            Button.view [ Button.id "find-done", Button.primary, Button.settings ctx.settings, Button.href (Link.internal need.back) ] (Copy.back l)
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.find l)
            , PageHeader.subtitle (Copy.title l need.title)
            , PageHeader.actions [ back ]
            ]
        , if List.isEmpty need.guests then
            EmptyState.view [ EmptyState.settings ctx.settings, EmptyState.icon Icon.users, EmptyState.title (Copy.addPeople l), EmptyState.description (Copy.addPeopleHelp l) ]

          else if not (movable need) then
            EmptyState.view [ EmptyState.settings ctx.settings, EmptyState.icon Icon.clock, EmptyState.title (Copy.noTime l), EmptyState.description (Copy.noTimeHelp l) ]

          else
            Layout.grid [ Layout.columns 3, Layout.minColumn 260, Layout.gap 4 ]
                [ Layout.stack [ Layout.columnSpan 2, Layout.gap 4 ]
                    [ dayView ctx need state
                    , suggestionsView ctx need state
                    ]
                , wishes ctx need state
                ]
        ]


wishes : Context -> Need -> State -> Html Msg
wishes ctx need state =
    let
        l =
            Context.locale ctx

        minutes =
            state.sliding |> Maybe.withDefault (proposalOf ctx need state |> Maybe.map lengthOf |> Maybe.withDefault 30)

        named guest =
            Remote.toMaybe state.day
                |> Maybe.andThen (\a -> List.filter (\p -> p.id == guest) a.people |> List.head)
                |> Maybe.map .name
                |> Maybe.withDefault (String.split ":" guest |> List.reverse |> List.head |> Maybe.withDefault guest)
    in
    Layout.stack [ Layout.gap 4 ]
        [ Card.view [ Card.title (Copy.days l) ]
            [ Calendar.view StripMsg
                [ Calendar.ariaLabel (Copy.days l)
                , Calendar.settings ctx.settings
                , Calendar.min ctx.today
                , Calendar.remote (Remote.map (markers l) state.found)
                , Calendar.onRetry RetrySearch
                ]
                (Calendar.setToday ctx.today state.strip)
            ]
        , Slider.view
            [ Slider.id "find-length"
            , Slider.label (Copy.length l)
            , Slider.min 15
            , Slider.max 240
            , Slider.step 5
            , Slider.value (toFloat minutes)
            , Slider.valueFormat (\v -> Copy.minutes l (round v))
            , Slider.onInput Sliding
            , Slider.onCommit SetLength
            , Slider.settings ctx.settings
            ]
        , CheckboxGroup.view
            [ CheckboxGroup.id "find-required"
            , CheckboxGroup.label (Copy.mustBeThere l)
            , CheckboxGroup.hint (Copy.mustHint l)
            , CheckboxGroup.options (List.map (\g -> CheckboxGroup.option g (named g)) need.guests)
            , CheckboxGroup.selected (List.filter (\g -> not (List.member g state.optional)) need.guests)
            , CheckboxGroup.onChange SetRequired
            , CheckboxGroup.settings ctx.settings
            ]
        , Switch.view [ Switch.id "find-need-room", Switch.label (Copy.needRoom l), Switch.hint (Copy.needRoomHint l), Switch.checked state.needRoom, Switch.onCheck SetNeedRoom, Switch.settings ctx.settings ]
        , if state.needRoom then
            Layout.stack [ Layout.gap 3 ]
                [ Select.view SiteMsg
                    [ Select.label (RoomCopy.site l)
                    , Select.options (Select.option "" (Copy.anySite l) :: List.map (\s -> Select.option s.id s.name) need.sites)
                    , Select.settings ctx.settings
                    ]
                    state.site
                , CheckboxGroup.view
                    [ CheckboxGroup.id "find-features"
                    , CheckboxGroup.label (RoomCopy.equipment l)
                    , CheckboxGroup.options (List.map (\f -> CheckboxGroup.option f (RoomCopy.feature l f)) RoomCopy.features)
                    , CheckboxGroup.selected state.features
                    , CheckboxGroup.onChange SetFeatures
                    , CheckboxGroup.settings ctx.settings
                    ]
                ]

          else
            Html.text ""
        ]


markers : Locale -> Suggestions -> List Calendar.Marker
markers l found =
    List.filterMap (\( iso, n ) -> Date.fromIso iso |> Maybe.map (\day -> Calendar.count day n (Copy.ruler l n))) found.perDay


dayView : Context -> Need -> State -> Html Msg
dayView ctx need state =
    let
        l =
            Context.locale ctx

        day =
            (TimeGrid.visibleRange state.grid).from

        window =
            proposalOf ctx need state

        shown =
            window
                |> Maybe.map (\w -> Remote.toMaybe state.day |> Maybe.map (\a -> Proposal.columns w a.people) |> Maybe.withDefault [])
                |> Maybe.withDefault []

        weekday =
            weekdayOf day

        resources =
            List.map (\c -> { id = c.person.id, label = columnLabel l c.person }) shown

        hidden =
            Remote.toMaybe state.day |> Maybe.map (\a -> ( List.length (Proposal.shownPeople a.people), a.withCalendar )) |> Maybe.withDefault ( 0, 0 )
    in
    Layout.stack [ Layout.gap 3 ]
        [ Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
            [ Button.iconOnly [ Button.id "find-previous", Button.settings ctx.settings, Button.onClick (StepDay -1), Button.disabled (Date.compare day ctx.today /= GT) ] Icon.chevronLeft (RoomCopy.previousDay l)
            , Button.iconOnly [ Button.id "find-next", Button.settings ctx.settings, Button.onClick (StepDay 1) ] Icon.chevronRight (RoomCopy.nextDay l)
            , Html.h2 [] [ Html.text (Maybe.map (\w -> dayText l day ++ ", " ++ timeText ctx w) window |> Maybe.withDefault (dayText l day)) ]
            ]
        , if List.isEmpty shown then
            Html.text ""

          else
            Layout.row [ Layout.gap 2, Layout.wrap, Layout.id "find-standing" ]
                (List.map (\c -> Badge.view [ Badge.tone (Proposal.toneOf c.standing), Badge.settings ctx.settings ] (c.person.name ++ ": " ++ ScheduleCopy.statusName l c.standing)) shown
                    ++ List.map (\p -> Badge.view [ Badge.tone Theme.Neutral, Badge.settings ctx.settings ] (p.name ++ ": " ++ ScheduleCopy.statusName l NoCalendar)) (nameless state)
                )
        , TimeGrid.view GridMsg
            [ TimeGrid.ariaLabel (Copy.columnsLabel l (dayText l day))
            , TimeGrid.settings ctx.settings
            , TimeGrid.remote Ids.string { from = day, to = day } (Remote.map (\_ -> List.concatMap (eventsOf ctx need day window) shown) state.day)
            , TimeGrid.resources Ids.string resources
            , TimeGrid.resourceWorkingHours Ids.string
                (List.map (\c -> { id = c.person.id, workingHours = Proposal.workingMinutes ctx.zone day c.person |> List.map (\w -> { days = [ weekday ], from = w.from, to = w.to }) }) shown)
            , TimeGrid.slotMinutes 30
            , TimeGrid.maxHeight 520
            , TimeGrid.onRetry RetryDay
            ]
            state.grid
        , Text.muted
            (Copy.gridHelp l
                ++ (if Tuple.second hidden > Tuple.first hidden then
                        " " ++ Copy.firstPeople l (Tuple.first hidden) (Tuple.second hidden)

                    else
                        ""
                   )
            )
        ]


nameless : State -> List Schedule.Person
nameless state =
    Remote.toMaybe state.day |> Maybe.map (\a -> List.filter (\p -> p.status == NoCalendar) a.people) |> Maybe.withDefault []


columnLabel : Locale -> Schedule.Person -> String
columnLabel l person =
    if person.isRoom then
        person.name ++ " · " ++ String.fromInt person.capacity

    else if person.me then
        ScheduleCopy.you l person.name

    else
        person.name


{-| The time taken in one column, and the proposal on top of it. The proposal is no
`TimeGrid.pending` event: that says "saving", and nothing is being saved here.
-}
eventsOf : Context -> Need -> Date -> Maybe Window -> Proposal.Column -> List (TimeGrid.Event String)
eventsOf ctx need day window column =
    let
        l =
            Context.locale ctx

        place =
            TimeGrid.resource Ids.string column.person.id

        taken index block =
            TimeGrid.event ("busy-" ++ column.person.id ++ "-" ++ String.fromInt index)
                { title = block.title |> Maybe.withDefault (ScheduleCopy.statusName l block.kind)
                , when =
                    if block.allDay then
                        TimeGrid.AllDay { from = day, to = day }

                    else
                        TimeGrid.Timed { start = Time.millisToPosix block.startMs, end = Time.millisToPosix block.endMs }
                }
                [ place, TimeGrid.tone Theme.Neutral, TimeGrid.locked ]
    in
    (window
        |> Maybe.map
            (\w ->
                [ TimeGrid.event (Proposal.draftId column.person.id)
                    { title =
                        if String.trim need.title == "" then
                            Copy.proposal l

                        else
                            need.title
                    , when = TimeGrid.Timed w
                    }
                    [ place, TimeGrid.tone (Proposal.toneOf column.standing), TimeGrid.detail (ScheduleCopy.statusName l column.standing) ]
                ]
            )
        |> Maybe.withDefault []
    )
        ++ List.indexedMap taken column.person.busy


{-| "Wednesday 3 February 2027".
-}
dayText : Locale -> Date -> String
dayText l day =
    Locale.weekdayLong l (Date.weekday day) ++ " " ++ Format.dateLong l day


timeText : Context -> Window -> String
timeText ctx window =
    Format.time ctx.zone window.start ++ " – " ++ Format.time ctx.zone window.end


weekdayOf : Date -> Time.Weekday
weekdayOf day =
    case Date.weekday day of
        1 ->
            Time.Mon

        2 ->
            Time.Tue

        3 ->
            Time.Wed

        4 ->
            Time.Thu

        5 ->
            Time.Fri

        6 ->
            Time.Sat

        _ ->
            Time.Sun


suggestionsView : Context -> Need -> State -> Html Msg
suggestionsView ctx need state =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.title (Copy.suggestions l) ]
        (RemoteView.view [ RemoteView.settings ctx.settings, RemoteView.onRetry RetrySearch ]
            state.found
            (\found ->
                [ Layout.stack [ Layout.gap 3 ]
                    ((if List.isEmpty found.items then
                        EmptyState.view
                            [ EmptyState.settings ctx.settings
                            , EmptyState.compact
                            , EmptyState.title (Copy.noFit l)
                            , EmptyState.description (Maybe.map (Copy.blocked l) found.blocker |> Maybe.withDefault (Copy.noRoomFree l))
                            ]

                      else
                        ListItem.keyedList [ ListItem.ariaLabel (Copy.suggestions l), ListItem.settings ctx.settings ]
                            (List.map (\s -> ( String.fromInt s.startMs, suggestionRow ctx need state s )) found.items)
                     )
                        :: List.map (holidayLine ctx l) found.excluded
                    )
                ]
            )
        )


holidayLine : Context -> Locale -> { date : String, holiday : String, site : String } -> Html Msg
holidayLine ctx l d =
    Alert.view [ Alert.tone Theme.Info, Alert.compact, Alert.settings ctx.settings ]
        (Copy.excluded l { day = Date.fromIso d.date |> Maybe.map (dayText l) |> Maybe.withDefault d.date, holiday = Holidays.name l d.holiday, site = d.site })


suggestionRow : Context -> Need -> State -> Suggestion -> Html Msg
suggestionRow ctx need state s =
    let
        l =
            Context.locale ctx

        window =
            { start = Time.millisToPosix s.startMs, end = Time.millisToPosix s.endMs }

        text =
            dayText l (Date.fromPosix ctx.zone window.start) ++ ", " ++ timeText ctx window

        chosen =
            proposalOf ctx need state == Just window

        notes =
            [ if List.isEmpty s.cannot then
                Just (Copy.everybody l)

              else
                Just (Copy.without l s.cannot)
            , if s.overFocus then
                Just (Copy.overFocus l)

              else
                Nothing
            , List.head s.rooms |> Maybe.map (\r -> Copy.roomsFree l (r.name ++ " (" ++ RoomCopy.seats l r.capacity ++ ")") s.roomCount)
            ]
    in
    ListItem.view
        ([ ListItem.id ("find-pick-" ++ String.fromInt s.startMs)
         , ListItem.secondary (String.join ", " (List.filterMap identity notes))
         , ListItem.onClick (Pick s)
         , ListItem.selected chosen
         ]
            ++ (if chosen then
                    [ ListItem.trailing [ Badge.view [ Badge.tone Theme.Success, Badge.settings ctx.settings ] (Copy.picked l) ] ]

                else
                    []
               )
        )
        text
