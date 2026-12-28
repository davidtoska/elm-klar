module TimeGridGrabTest exposing (suite)

{-| The events' keyboard of the time grid: the order between events, Enter opens,
Space picks an event up, arrows move it, Shift+Up and Shift+Down move its end, Enter
drops it (a change and a focus command), Escape and leaving the event put it back,
read-only and locked events stay, the skipped hour of a spring morning, and the
announcements in English and Norwegian. Keys are pressed on the event that holds the
Tab stop, as in a browser, and the message is run through `update`.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid as TimeGrid
import Klar.TimeGrid.Core as Core
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)
import Time


type Msg
    = GridMsg TimeGrid.Msg
    | Open String


suite : Test
suite =
    describe "Klar.TimeGrid events"
        [ navigationTests
        , grabTests
        , clockTests
        , textTests
        ]



-- FIXTURES


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


utc : Date -> Int -> Int -> Time.Posix
utc day hour minute =
    Time.millisToPosix (Date.toEpochDay day * 86400000 + (hour * 60 + minute) * 60000)


{-| Central European time in 2026 (see TimeGridCoreTest).
-}
oslo : Time.Zone
oslo =
    let
        minutesAt day hourUtc =
            Date.toEpochDay day * 1440 + hourUtc * 60 - 1
    in
    Time.customZone 60
        [ { start = minutesAt (date 2026 10 25) 1, offset = 60 }
        , { start = minutesAt (date 2026 3 29) 1, offset = 120 }
        ]


monday : Date
monday =
    date 2026 12 14


tuesday : Date
tuesday =
    date 2026 12 15


wednesday : Date
wednesday =
    date 2026 12 16


ids : Ids String
ids =
    Ids.string


settings : Settings
settings =
    Settings.default |> Settings.withZone Time.utc


state : TimeGrid.State
state =
    TimeGrid.init "bookings" |> TimeGrid.showDate tuesday


timed : String -> { title : String, start : Time.Posix, end : Time.Posix } -> List TimeGrid.EventAttribute -> TimeGrid.Event String
timed id data =
    TimeGrid.event id { title = data.title, when = TimeGrid.Timed { start = data.start, end = data.end } }


allDay : String -> { title : String, from : Date, to : Date } -> List TimeGrid.EventAttribute -> TimeGrid.Event String
allDay id data =
    TimeGrid.event id { title = data.title, when = TimeGrid.AllDay { from = data.from, to = data.to } }


call : TimeGrid.Event String
call =
    timed "d" { title = "Call", start = utc monday 10 30, end = utc monday 11 0 } []


planning : TimeGrid.Event String
planning =
    timed "a" { title = "Planning", start = utc tuesday 10 0, end = utc tuesday 11 30 } []


review : TimeGrid.Event String
review =
    timed "b" { title = "Review", start = utc tuesday 11 0, end = utc tuesday 12 0 } []


standup : TimeGrid.Event String
standup =
    timed "c" { title = "Standup", start = utc wednesday 9 0, end = utc wednesday 10 0 } []


grid : List (TimeGrid.Event String) -> List (TimeGrid.Attribute String Msg)
grid list =
    [ TimeGrid.settings settings
    , TimeGrid.remote ids (TimeGrid.visibleRange state) (Remote.Loaded list)
    , TimeGrid.hours { from = 8, to = 12 }
    , TimeGrid.slotMinutes 30
    , TimeGrid.onOpen Open
    ]


week : List (TimeGrid.Attribute String Msg)
week =
    grid [ call, planning, review, standup ]


render : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
render attributes current =
    TimeGrid.view GridMsg attributes current |> Query.fromHtml


attr : String -> String -> Selector
attr name value =
    S.attribute (Attr.attribute name value)


stopEvent : Selector
stopEvent =
    S.all [ S.class "klar-time-grid__event", S.attribute (Attr.tabindex 0) ]


type alias Key =
    { key : String, shift : Bool }


key : String -> Key
key name =
    { key = name, shift = False }


shift : String -> Key
shift name =
    { key = name, shift = True }


keydown : Key -> ( String, Encode.Value )
keydown k =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string k.key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool k.shift )
            , ( "altKey", Encode.bool False )
            ]
        )


run : Msg -> TimeGrid.State -> ( TimeGrid.State, Cmd TimeGrid.Msg )
run msg current =
    case msg of
        GridMsg m ->
            TimeGrid.update m current

        Open _ ->
            ( current, Cmd.none )


{-| Presses a key on the event that holds the Tab stop and runs the message; `Err`
when the event does not take the key.
-}
press : List (TimeGrid.Attribute String Msg) -> Key -> TimeGrid.State -> Result String ( TimeGrid.State, Cmd TimeGrid.Msg )
press attributes k current =
    render attributes current
        |> Query.find [ stopEvent ]
        |> Event.simulate (keydown k)
        |> Event.toResult
        |> Result.map (\msg -> run msg current)


presses : List (TimeGrid.Attribute String Msg) -> List Key -> TimeGrid.State -> Result String TimeGrid.State
presses attributes keys current =
    List.foldl (\k result -> Result.andThen (press attributes k >> Result.map Tuple.first) result) (Ok current) keys


model : TimeGrid.State -> Core.Model
model (Core.State m) =
    m


changeAfter : List (TimeGrid.Attribute String Msg) -> List Key -> TimeGrid.State -> Result String (Maybe (TimeGrid.Change String))
changeAfter attributes keys current =
    case List.reverse keys of
        last :: rest ->
            presses attributes (List.reverse rest) current
                |> Result.andThen
                    (\before ->
                        press attributes last before
                            |> Result.map (\( after, _ ) -> TimeGrid.change ids before after)
                    )

        [] ->
            Ok Nothing


expectMoved : String -> TimeGrid.When -> Result String (Maybe (TimeGrid.Change String)) -> Expect.Expectation
expectMoved id when result =
    case result of
        Ok (Just c) ->
            Expect.all
                [ \_ -> TimeGrid.changeEvent c |> Expect.equal (Just id)
                , \_ -> TimeGrid.changeWhen c |> Expect.equal when
                ]
                ()

        Ok Nothing ->
            Expect.fail "no change"

        Err problem ->
            Expect.fail problem


focusedEvent : Result String TimeGrid.State -> Result String (Maybe String)
focusedEvent =
    Result.map (model >> .event)


spoken : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
spoken attributes current =
    render attributes current
        |> Query.children [ attr "role" "status" ]
        |> Query.first


saying : List (TimeGrid.Attribute String Msg) -> List Key -> String -> Expect.Expectation
saying attributes keys text =
    case presses attributes keys state of
        Ok next ->
            spoken attributes next |> Query.has [ S.text text ]

        Err problem ->
            Expect.fail problem



-- NAVIGATION


navigationTests : Test
navigationTests =
    describe "between events"
        [ test "the first event in keyboard order holds the Tab stop" <|
            \_ ->
                render week state
                    |> Query.find [ stopEvent ]
                    |> Query.has [ S.id "bookings-event-d" ]
        , test "Right goes to the event nearest in time in the next column with events" <|
            \_ ->
                presses week [ key "ArrowRight" ] state
                    |> focusedEvent
                    |> Expect.equal (Ok (Just "a"))
        , test "Down and Up go to the next and previous event of the column" <|
            \_ ->
                Expect.all
                    [ \_ -> presses week [ key "ArrowRight", key "ArrowDown" ] state |> focusedEvent |> Expect.equal (Ok (Just "b"))
                    , \_ -> presses week [ key "ArrowRight", key "ArrowDown", key "ArrowDown" ] state |> focusedEvent |> Expect.equal (Ok (Just "b"))
                    , \_ -> presses week [ key "ArrowRight", key "ArrowDown", key "ArrowUp" ] state |> focusedEvent |> Expect.equal (Ok (Just "a"))
                    ]
                    ()
        , test "Left and Right go to the nearest in time" <|
            \_ ->
                Expect.all
                    [ \_ -> presses week [ key "ArrowRight", key "ArrowDown", key "ArrowRight" ] state |> focusedEvent |> Expect.equal (Ok (Just "c"))
                    , \_ -> presses week [ key "End", key "ArrowLeft" ] state |> focusedEvent |> Expect.equal (Ok (Just "a"))
                    ]
                    ()
        , test "Home and End go to the first and last event" <|
            \_ ->
                Expect.all
                    [ \_ -> presses week [ key "End" ] state |> focusedEvent |> Expect.equal (Ok (Just "c"))
                    , \_ -> presses week [ key "End", key "Home" ] state |> focusedEvent |> Expect.equal (Ok (Just "d"))
                    ]
                    ()
        , test "a move focuses the event" <|
            \_ ->
                press week (key "ArrowRight") state
                    |> Result.map (\( _, cmd ) -> cmd /= Cmd.none)
                    |> Expect.equal (Ok True)
        , test "Enter opens the event" <|
            \_ ->
                render week state
                    |> Query.find [ stopEvent ]
                    |> Event.simulate (keydown (key "Enter"))
                    |> Event.expect (Open "d")
        ]



-- GRAB


grabTests : Test
grabTests =
    describe "move and resize"
        [ test "Space, Down twice, Right and Enter move the event" <|
            \_ ->
                changeAfter week [ key "ArrowRight", key " ", key "ArrowDown", key "ArrowDown", key "ArrowRight", key "Enter" ] state
                    |> expectMoved "a" (TimeGrid.Timed { start = utc wednesday 11 0, end = utc wednesday 12 30 })
        , test "a drop returns the command that focuses the moved event" <|
            \_ ->
                presses week [ key "ArrowRight", key " ", key "ArrowDown" ] state
                    |> Result.andThen (press week (key "Enter"))
                    |> Result.map (\( after, cmd ) -> ( cmd /= Cmd.none, (model after).event, (model after).grab ))
                    |> Expect.equal (Ok ( True, Just "a", Nothing ))
        , test "a grab still works after the data changes under it (an earlier event inserted)" <|
            \_ ->
                let
                    early =
                        timed "e" { title = "Early", start = utc tuesday 8 0, end = utc tuesday 9 0 } []

                    changed =
                        grid [ call, early, planning, review, standup ]
                in
                presses week [ key "ArrowRight", key " " ] state
                    |> Result.andThen
                        (\held ->
                            presses changed [ key "ArrowDown" ] held
                                |> Result.andThen
                                    (\before ->
                                        press changed (key "Enter") before
                                            |> Result.map (\( after, _ ) -> TimeGrid.change ids before after)
                                    )
                        )
                    |> expectMoved "a" (TimeGrid.Timed { start = utc tuesday 10 30, end = utc tuesday 12 0 })
        , test "after an earlier event is inserted, the focused event's element is still the held one" <|
            \_ ->
                let
                    early =
                        timed "e" { title = "Early", start = utc tuesday 8 0, end = utc tuesday 9 0 } []
                in
                presses week [ key "ArrowRight", key " " ] state
                    |> Result.map (render (grid [ call, early, planning, review, standup ]) >> Query.find [ stopEvent ] >> Query.has [ S.id "bookings-event-a", S.class "klar-time-grid__event--grabbed" ])
                    |> Result.withDefault (Expect.fail "the grab was not taken")
        , test "Space drops too" <|
            \_ ->
                changeAfter week [ key "ArrowRight", key " ", key "ArrowUp", key " " ] state
                    |> expectMoved "a" (TimeGrid.Timed { start = utc tuesday 9 30, end = utc tuesday 11 0 })
        , test "Shift+Down moves the end by a slot" <|
            \_ ->
                changeAfter week [ key "ArrowRight", key " ", shift "ArrowDown", key "Enter" ] state
                    |> expectMoved "a" (TimeGrid.Timed { start = utc tuesday 10 0, end = utc tuesday 12 0 })
        , test "Shift+Up never leaves less than one slot" <|
            \_ ->
                changeAfter week [ key "ArrowRight", key " ", shift "ArrowUp", shift "ArrowUp", shift "ArrowUp", shift "ArrowUp", key "Enter" ] state
                    |> expectMoved "a" (TimeGrid.Timed { start = utc tuesday 10 0, end = utc tuesday 10 30 })
        , test "Up stops at the first shown hour" <|
            \_ ->
                changeAfter week [ key "ArrowRight", key " ", key "ArrowUp", key "ArrowUp", key "ArrowUp", key "ArrowUp", key "ArrowUp", key "Enter" ] state
                    |> expectMoved "a" (TimeGrid.Timed { start = utc tuesday 8 0, end = utc tuesday 9 30 })
        , test "Escape puts it back: no change" <|
            \_ ->
                presses week [ key "ArrowRight", key " ", key "ArrowDown" ] state
                    |> Result.andThen
                        (\held ->
                            press week (key "Escape") held
                                |> Result.map (\( after, _ ) -> ( TimeGrid.change ids held after, (model after).grab ))
                        )
                    |> Expect.equal (Ok ( Nothing, Nothing ))
        , test "leaving the event (Tab) puts it back" <|
            \_ ->
                case presses week [ key "ArrowRight", key " ", key "ArrowDown" ] state of
                    Ok held ->
                        render week held
                            |> Query.find [ stopEvent ]
                            |> Event.simulate Event.blur
                            |> Event.toResult
                            |> Result.map (\msg -> run msg held |> Tuple.first)
                            |> Result.map (\after -> ( TimeGrid.change ids held after, (model after).grab ))
                            |> Expect.equal (Ok ( Nothing, Nothing ))

                    Err problem ->
                        Expect.fail problem
        , test "a drop where it was is no change" <|
            \_ ->
                changeAfter week [ key "ArrowRight", key " ", key "ArrowDown", key "ArrowUp", key "Enter" ] state
                    |> Expect.equal (Ok Nothing)
        , test "Enter does not open a held event" <|
            \_ ->
                case presses week [ key " " ] state of
                    Ok held ->
                        render week held
                            |> Query.find [ stopEvent ]
                            |> Event.simulate (keydown (key "Enter"))
                            |> Event.toResult
                            |> Expect.notEqual (Ok (Open "d"))

                    Err problem ->
                        Expect.fail problem
        , test "a read-only grid does not pick events up" <|
            \_ ->
                presses (TimeGrid.readOnly True :: week) [ key " " ] state
                    |> Result.map (always ())
                    |> Expect.err
        , test "a locked event is not picked up" <|
            \_ ->
                presses (grid [ timed "d" { title = "Call", start = utc monday 10 30, end = utc monday 11 0 } [ TimeGrid.locked ] ]) [ key " " ] state
                    |> Result.map (always ())
                    |> Expect.err
        , test "a held event is drawn where it would land, with that time" <|
            \_ ->
                case presses week [ key "ArrowRight", key " ", key "ArrowDown" ] state of
                    Ok held ->
                        render week held
                            |> Query.find [ S.id "bookings-event-a" ]
                            |> Query.has
                                [ attr "style" "--klar-time-grid-top:5;--klar-time-grid-size:3;--klar-time-grid-x:0;--klar-time-grid-w:1"
                                , S.text "10:30–12:00"
                                , S.class "klar-time-grid__event--grabbed"
                                ]

                    Err problem ->
                        Expect.fail problem
        , test "an all-day event moves by a day" <|
            \_ ->
                changeAfter (grid [ allDay "e" { title = "Offsite", from = tuesday, to = wednesday } [] ]) [ key " ", key "ArrowRight", key "Enter" ] state
                    |> expectMoved "e" (TimeGrid.AllDay { from = wednesday, to = date 2026 12 17 })
        , test "with resources Right moves to the next resource and the change says it" <|
            \_ ->
                let
                    rooms =
                        TimeGrid.resources Ids.string [ { id = "r1", label = "Room 1" }, { id = "r2", label = "Room 2" } ]

                    booking =
                        timed "r" { title = "Booking", start = utc tuesday 10 0, end = utc tuesday 11 0 } [ TimeGrid.resource Ids.string "r1" ]
                in
                case changeAfter (rooms :: grid [ booking ]) [ key " ", key "ArrowRight", key "Enter" ] state of
                    Ok (Just c) ->
                        Expect.all
                            [ \_ -> TimeGrid.changeResource Ids.string c |> Expect.equal (Just "r2")
                            , \_ -> TimeGrid.changeWhen c |> Expect.equal (TimeGrid.Timed { start = utc tuesday 10 0, end = utc tuesday 11 0 })
                            ]
                            ()

                    Ok Nothing ->
                        Expect.fail "no change"

                    Err problem ->
                        Expect.fail problem
        ]



-- THE CLOCK


spring : Date
spring =
    date 2026 3 29


night : List (TimeGrid.Event String) -> List (TimeGrid.Attribute String Msg)
night list =
    [ TimeGrid.settings (Settings.default |> Settings.withZone oslo)
    , TimeGrid.remote ids (TimeGrid.visibleRange nightState) (Remote.Loaded list)
    , TimeGrid.hours { from = 0, to = 6 }
    , TimeGrid.slotMinutes 30
    ]


nightState : TimeGrid.State
nightState =
    TimeGrid.init "bookings" |> TimeGrid.setSpan (TimeGrid.days 2) |> TimeGrid.showDate (date 2026 3 28)


{-| Saturday 02:00 to 03:00 in Oslo (UTC+1).
-}
nightJob : TimeGrid.Event String
nightJob =
    timed "x" { title = "Night job", start = utc (date 2026 3 28) 1 0, end = utc (date 2026 3 28) 2 0 } []


clockTests : Test
clockTests =
    describe "the skipped hour"
        [ test "a move into the skipped hour is dropped at its end, an hour long" <|
            \_ ->
                -- Sunday 02:00 does not exist: 03:00 UTC+2 is 01:00 UTC
                changeAfter (night [ nightJob ]) [ key " ", key "ArrowRight", key "Enter" ] nightState
                    |> expectMoved "x" (TimeGrid.Timed { start = utc spring 1 0, end = utc spring 2 0 })
        , test "Down steps over the skipped hour" <|
            \_ ->
                let
                    early =
                        -- Sunday 01:00 to 01:30 UTC+1
                        timed "y" { title = "Early", start = utc spring 0 0, end = utc spring 0 30 } []
                in
                changeAfter (night [ early ]) [ key " ", key "ArrowDown", key "ArrowDown", key "Enter" ] nightState
                    |> expectMoved "y" (TimeGrid.Timed { start = utc spring 1 0, end = utc spring 1 30 })
        , test "the move says the time it will have" <|
            \_ ->
                case presses (night [ nightJob ]) [ key " ", key "ArrowRight" ] nightState of
                    Ok held ->
                        spoken (night [ nightJob ]) held
                            |> Query.has [ S.text "Night job, Sunday 29 March, 03:00 to 04:00, moved from Saturday 28 March, 02:00. Enter to drop, Escape to cancel." ]

                    Err problem ->
                        Expect.fail problem
        ]



-- TEXT


textTests : Test
textTests =
    let
        -- the last settings win
        nbWeek =
            week ++ [ TimeGrid.settings (Settings.withLocale Locale.nb settings) ]
    in
    describe "what is said"
        [ test "a grab says the event, its time and the keys" <|
            \_ ->
                saying week
                    [ key "ArrowRight", key " " ]
                    "Picked up Planning, Tuesday 15 December, 10:00 to 11:30. Arrow keys move it, Shift+Up and Shift+Down change its end, Enter drops it, Escape cancels."
        , test "a move says where it would go and where it was" <|
            \_ ->
                saying week
                    [ key "ArrowRight", key " ", key "ArrowDown" ]
                    "Planning, Tuesday 15 December, 10:30 to 12:00, moved from 10:00. Enter to drop, Escape to cancel."
        , test "a move to another day says the day it was on" <|
            \_ ->
                saying week
                    [ key "ArrowRight", key " ", key "ArrowRight" ]
                    "Planning, Wednesday 16 December, 10:00 to 11:30, moved from Tuesday 15 December, 10:00. Enter to drop, Escape to cancel."
        , test "a resize says the end it had" <|
            \_ ->
                saying week
                    [ key "ArrowRight", key " ", shift "ArrowDown" ]
                    "Planning, Tuesday 15 December, 10:00 to 12:00, end moved from 11:30. Enter to drop, Escape to cancel."
        , test "a drop says the new time" <|
            \_ ->
                saying week [ key "ArrowRight", key " ", key "ArrowDown", key "Enter" ] "Moved to Tuesday 15 December, 10:30 to 12:00."
        , test "Escape says the move was cancelled" <|
            \_ ->
                saying week [ key "ArrowRight", key " ", key "ArrowDown", key "Escape" ] "Move cancelled."
        , test "in Norwegian" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        saying nbWeek
                            [ key "ArrowRight", key " " ]
                            "Plukket opp Planning, tirsdag 15. desember, 10:00 til 11:30. Piltastene flytter den, Shift+pil opp og Shift+pil ned endrer slutten, Enter slipper den, Escape avbryter."
                    , \_ ->
                        saying nbWeek
                            [ key "ArrowRight", key " ", key "ArrowDown" ]
                            "Planning, tirsdag 15. desember, 10:30 til 12:00, flyttet fra 10:00. Enter for å slippe, Escape for å avbryte."
                    , \_ -> saying nbWeek [ key "ArrowRight", key " ", key "ArrowDown", key "Enter" ] "Flyttet til tirsdag 15. desember, 10:30 til 12:00."
                    , \_ -> saying nbWeek [ key "ArrowRight", key " ", key "Escape" ] "Flytting avbrutt."
                    ]
                    ()
        ]
