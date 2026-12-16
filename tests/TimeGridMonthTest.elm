module TimeGridMonthTest exposing (suite)

{-| The month of the time grid (`TimeGrid.month`): the shown weeks, bars cut at the
end of a week, the lanes and the "+n more" counts (pure, `Klar.TimeGrid.Month`), and
the markup: roles and names, a multi-day event named once with its range, the "+n
more" list, the day keys, the states of the events and the Norwegian texts.
-}

import Dict
import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid as TimeGrid
import Klar.TimeGrid.Core as Core
import Klar.TimeGrid.Month as Month
import Klar.TimeGrid.Span as Span
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)
import Time


type Msg
    = GridMsg TimeGrid.Msg
    | Open String
    | Retry


suite : Test
suite =
    describe "Klar.TimeGrid month"
        [ spanTests
        , layoutTests
        , markupTests
        , keyTests
        , remoteTests
        , norwegianTests
        ]



-- FIXTURES


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


utc : Date -> Int -> Int -> Time.Posix
utc day hour minute =
    Time.millisToPosix (Date.toEpochDay day * 86400000 + (hour * 60 + minute) * 60000)


{-| Wednesday 4 March 2026; 1 March is a Sunday, so the weeks from Monday are
23 February to 5 April (six weeks).
-}
wednesday : Date
wednesday =
    date 2026 3 4


ids : Ids String
ids =
    Ids.string


settings : Settings
settings =
    Settings.default
        |> Settings.withZone Time.utc
        |> Settings.withNow (utc wednesday 10 30)


state : TimeGrid.State
state =
    TimeGrid.init "plan" |> TimeGrid.showDate wednesday |> TimeGrid.setSpan (TimeGrid.month Time.Mon)


render : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
render attributes current =
    TimeGrid.view GridMsg (TimeGrid.settings settings :: TimeGrid.ariaLabel "Plan" :: attributes) current
        |> Query.fromHtml


loaded : List (TimeGrid.Event String) -> TimeGrid.Attribute String Msg
loaded list =
    TimeGrid.remote ids (TimeGrid.visibleRange state) (Remote.Loaded list)


timed : String -> String -> Date -> Int -> TimeGrid.Event String
timed id title day hour =
    TimeGrid.event id { title = title, when = TimeGrid.Timed { start = utc day hour 0, end = utc day (hour + 1) 0 } } []


allDay : String -> String -> Date -> Date -> TimeGrid.Event String
allDay id title from to =
    TimeGrid.event id { title = title, when = TimeGrid.AllDay { from = from, to = to } } []


{-| Five events on Wednesday 4 March (one more than the three lanes and the "+n"
row hold) and an offsite from Thursday 5 to Tuesday 10 March, over two weeks.
-}
busy : List (TimeGrid.Event String)
busy =
    [ timed "a" "Standup" wednesday 9
    , timed "b" "Review" wednesday 11
    , timed "c" "Planning" wednesday 13
    , timed "d" "Retro" wednesday 15
    , timed "e" "Demo" wednesday 16
    , allDay "o" "Offsite" (date 2026 3 5) (date 2026 3 10)
    ]


role : String -> Selector
role name =
    S.attribute (Attr.attribute "role" name)


attr : String -> String -> Selector
attr name value =
    S.attribute (Attr.attribute name value)


tabStop : Selector
tabStop =
    S.attribute (Attr.tabindex 0)


item : String -> Date -> Date -> Bool -> Int -> Month.Item
item key from to bar minute =
    { key = key, from = from, to = to, bar = bar, minute = minute }


marchRange : { from : Date, to : Date }
marchRange =
    Span.range (Span.month Time.Mon) wednesday



-- SPAN


spanTests : Test
spanTests =
    describe "the shown weeks"
        [ test "March 2026 from Monday is six whole weeks" <|
            \_ ->
                Expect.equal
                    ( { from = date 2026 2 23, to = date 2026 4 5 }, 6 )
                    ( marchRange, List.length (Month.weeks marchRange) )
        , test "February 2027 starts on a Monday: four weeks" <|
            \_ ->
                Span.range (Span.month Time.Mon) (date 2027 2 14)
                    |> Month.weeks
                    |> Expect.equal [ date 2027 2 1, date 2027 2 8, date 2027 2 15, date 2027 2 22 ]
        , test "weeks from Sunday start on the Sunday before" <|
            \_ ->
                Expect.equal (date 2026 3 1) (Span.range (Span.month Time.Sun) wednesday).from
        , test "showNext and showPrevious go by a month, the day held to its end" <|
            \_ ->
                let
                    jan31 =
                        TimeGrid.init "m" |> TimeGrid.setSpan (TimeGrid.month Time.Mon) |> TimeGrid.showDate (date 2026 1 31)
                in
                Expect.equal
                    [ { from = date 2026 1 26, to = date 2026 3 1 }, { from = date 2025 12 1, to = date 2026 1 4 } ]
                    [ TimeGrid.visibleRange (TimeGrid.showNext jan31), TimeGrid.visibleRange (TimeGrid.showPrevious jan31) ]
        , test "the visible range is the whole weeks shown" <|
            \_ ->
                Expect.equal marchRange (TimeGrid.visibleRange state)
        ]



-- LAYOUT


layoutTests : Test
layoutTests =
    describe "the layout"
        [ test "a bar over two weeks is cut at the end of the first and named on its head" <|
            \_ ->
                Month.layout 3 marchRange [ item "o" (date 2026 3 5) (date 2026 3 10) True 0 ]
                    |> .pieces
                    |> List.map (\p -> ( ( p.week, p.first, p.last ), ( p.head, p.continuesBefore, p.continuesAfter ) ))
                    |> Expect.equal
                        [ ( ( 1, 3, 6 ), ( True, False, True ) )
                        , ( ( 2, 0, 1 ), ( False, True, False ) )
                        ]
        , test "an event from before the shown weeks continues before" <|
            \_ ->
                Month.layout 3 marchRange [ item "x" (date 2026 2 1) (date 2026 2 24) True 0 ]
                    |> .pieces
                    |> List.map (\p -> ( p.first, p.last, p.continuesBefore ))
                    |> Expect.equal [ ( 0, 1, True ) ]
        , test "bars come before timed events, and timed events by their start" <|
            \_ ->
                Month.layout 3
                    marchRange
                    [ item "late" wednesday wednesday False 900
                    , item "early" wednesday wednesday False 480
                    , item "bar" wednesday wednesday True 0
                    ]
                    |> .pieces
                    |> List.map (\p -> ( p.key, p.lane ))
                    |> Expect.equal [ ( "bar", 0 ), ( "early", 1 ), ( "late", 2 ) ]
        , test "a longer bar starting the same day takes the upper lane" <|
            \_ ->
                Month.layout 3
                    marchRange
                    [ item "short" wednesday wednesday True 0
                    , item "long" wednesday (date 2026 3 6) True 0
                    ]
                    |> .pieces
                    |> List.map (\p -> ( p.key, p.lane ))
                    |> Expect.equal [ ( "long", 0 ), ( "short", 1 ) ]
        , test "lanes past the limit are hidden and counted per day" <|
            \_ ->
                let
                    result =
                        Month.layout 3 marchRange (List.map (\k -> item k wednesday wednesday False 600) [ "a", "b", "c", "d", "e" ])
                in
                Expect.equal
                    ( 3, [ { week = 1, day = 2, date = wednesday, keys = [ "d", "e" ] } ] )
                    ( List.length result.pieces, result.more )
        , test "a hidden bar counts on every day it covers" <|
            \_ ->
                Month.layout 1
                    marchRange
                    [ item "top" (date 2026 3 2) (date 2026 3 8) True 0
                    , item "under" (date 2026 3 3) (date 2026 3 4) True 0
                    ]
                    |> .more
                    |> List.map (\m -> ( m.day, m.keys ))
                    |> Expect.equal [ ( 1, [ "under" ] ), ( 2, [ "under" ] ) ]
        , test "the head of an event is its first piece drawn" <|
            \_ ->
                -- the bar is hidden in its first week (lane 1 of 1) and drawn in the next
                Month.layout 1
                    marchRange
                    [ item "top" (date 2026 3 2) (date 2026 3 8) True 0
                    , item "under" (date 2026 3 7) (date 2026 3 9) True 0
                    ]
                    |> .pieces
                    |> List.filter (\p -> p.key == "under")
                    |> List.map (\p -> ( p.week, p.head ))
                    |> Expect.equal [ ( 2, True ) ]
        , test "the events of each day, in the order of the layout" <|
            \_ ->
                Month.byDay marchRange
                    [ item "t" wednesday wednesday False 600
                    , item "o" (date 2026 3 3) (date 2026 3 5) True 0
                    ]
                    |> (\days -> ( Dict.get (Date.toEpochDay wednesday) days, Dict.get (Date.toEpochDay (date 2026 3 5)) days, Dict.get (Date.toEpochDay (date 2026 3 6)) days ))
                    |> Expect.equal ( Just [ "o", "t" ], Just [ "o" ], Nothing )
        ]



-- MARKUP


{-| A grid started with no id draws no `id` attribute at all (never `id=""`), in every span.
-}
emptyIdTests : Test
emptyIdTests =
    let
        spans =
            [ ( "month", TimeGrid.month Time.Mon )
            , ( "day", TimeGrid.day )
            , ( "work week", TimeGrid.workWeek )
            , ( "week", TimeGrid.week Time.Mon )
            ]

        empty span =
            TimeGrid.init "" |> TimeGrid.showDate wednesday |> TimeGrid.setSpan span
    in
    describe "no empty id"
        (List.map
            (\( name, span ) ->
                test (name ++ ": no element has id=\"\"") <|
                    \_ ->
                        render [ loaded busy ] (empty span)
                            |> Query.findAll [ S.attribute (Attr.attribute "id" "") ]
                            |> Query.count (Expect.equal 0)
            )
            spans
        )


markupTests : Test
markupTests =
    describe "the markup"
        [ emptyIdTests
        , test "a grid named with the month, seven weekday headers and a row per week" <|
            \_ ->
                render [ loaded busy ] state
                    |> Query.find [ role "grid" ]
                    |> Expect.all
                        [ Query.has [ attr "aria-label" "Plan, March 2026", S.id "plan-grid" ]
                        , Query.findAll [ role "columnheader" ] >> Query.count (Expect.equal 7)
                        , Query.findAll [ role "row" ] >> Query.count (Expect.equal 7)
                        , Query.findAll [ role "gridcell" ] >> Query.count (Expect.equal 42)
                        ]
        , test "the first weekday header is Monday" <|
            \_ ->
                render [ loaded busy ] state
                    |> Query.findAll [ role "columnheader" ]
                    |> Query.first
                    |> Query.has [ S.text "Monday" ]
        , test "a day says its date and how many events it has; today is current" <|
            \_ ->
                render [ loaded busy ] state
                    |> Query.find [ S.id ("plan-day-" ++ String.fromInt (Date.toEpochDay wednesday)) ]
                    |> Query.has
                        [ attr "aria-label" "Wednesday 4 March, 5 events"
                        , attr "aria-current" "date"
                        , S.class "klar-time-grid__month-day--today"
                        , tabStop
                        ]
        , test "days outside the month are muted" <|
            \_ ->
                render [ loaded busy ] state
                    |> Query.find [ S.id ("plan-day-" ++ String.fromInt (Date.toEpochDay (date 2026 2 23))) ]
                    |> Query.has [ S.class "klar-time-grid__month-day--outside", attr "aria-label" "Monday 23 February, no events" ]
        , test "a multi-day event is one named button with its range; its next piece is hidden" <|
            \_ ->
                render [ loaded busy ] state
                    |> Expect.all
                        [ Query.find [ S.id "plan-event-o" ]
                            >> Query.has
                                [ attr "aria-label" "Offsite, Thursday 5 March to Tuesday 10 March, all day"
                                , S.class "klar-time-grid__event--bar"
                                , S.class "klar-time-grid__event--continues-after"
                                ]
                        , Query.findAll [ S.class "klar-time-grid__event--continues-before", attr "aria-hidden" "true" ]
                            >> Query.count (Expect.equal 1)
                        ]
        , test "a timed event is a chip with its start time" <|
            \_ ->
                render [ loaded busy ] state
                    |> Query.find [ S.id "plan-event-a" ]
                    |> Query.has
                        [ S.class "klar-time-grid__event--chip"
                        , attr "aria-label" "Standup, Wednesday 4 March, 09:00 to 10:00"
                        , S.text "09:00"
                        ]
        , test "an event that ends at midnight is a chip of its day, not a bar over two" <|
            \_ ->
                render [ loaded [ TimeGrid.event "n" { title = "Late", when = TimeGrid.Timed { start = utc wednesday 22 0, end = utc wednesday 24 0 } } [] ] ] state
                    |> Query.findAll [ S.class "klar-time-grid__event" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ S.class "klar-time-grid__event--chip", attr "style" "grid-column:3 / span 1;grid-row:1" ]
                        ]
        , test "an event across midnight is a bar over both days, named with both" <|
            \_ ->
                render [ loaded [ TimeGrid.event "n" { title = "Night run", when = TimeGrid.Timed { start = utc wednesday 22 0, end = utc wednesday 26 0 } } [] ] ] state
                    |> Query.find [ S.id "plan-event-n" ]
                    |> Query.has
                        [ S.class "klar-time-grid__event--bar"
                        , attr "style" "grid-column:3 / span 2;grid-row:1"
                        , attr "aria-label" "Night run, Wednesday 4 March, 22:00 to Thursday 5 March, 02:00"
                        ]
        , test "an open list stays when a refresh takes away the day's \"+n\", and says when it is empty" <|
            \_ ->
                let
                    opened =
                        TimeGrid.update (Core.MonthMsg (Core.DayOpen wednesday)) state |> Tuple.first
                in
                Expect.all
                    [ \_ ->
                        render [ loaded [ timed "a" "Standup" wednesday 9 ] ] opened
                            |> Query.find [ role "dialog" ]
                            |> Query.findAll [ S.tag "button" ]
                            |> Query.count (Expect.equal 1)
                    , \_ ->
                        render [ loaded [] ] opened
                            |> Query.find [ role "dialog" ]
                            |> Query.has [ S.text "Wednesday 4 March, no events" ]
                    ]
                    ()
        , test "a week is a group named with its days" <|
            \_ ->
                render [ loaded busy ] state
                    |> Query.findAll [ role "group", attr "aria-label" "Monday 2 March to Sunday 8 March" ]
                    |> Query.count (Expect.equal 1)
        , test "a full day has a \"+n more\" button that opens a dialog" <|
            \_ ->
                render [ loaded busy ] state
                    |> Query.find [ S.class "klar-time-grid__month-more-button" ]
                    |> Query.has
                        [ attr "aria-haspopup" "dialog"
                        , attr "aria-expanded" "false"
                        , attr "aria-label" "2 more events, Wednesday 4 March"
                        , S.text "+2 more"
                        ]
        , test "the list of the day holds every event of the day, and a pick opens it" <|
            \_ ->
                let
                    opened =
                        press [ loaded busy, TimeGrid.onOpen Open ] { key = "Enter" } state
                in
                case opened of
                    Ok ( next, _ ) ->
                        render [ loaded busy, TimeGrid.onOpen Open ] next
                            |> Query.find [ role "dialog" ]
                            |> Expect.all
                                [ Query.has [ attr "aria-label" "Wednesday 4 March, 5 events", S.id "plan-more-list" ]
                                , Query.findAll [ S.tag "button" ] >> Query.count (Expect.equal 5)
                                , Query.findAll [ S.tag "button" ]
                                    >> Query.first
                                    >> Event.simulate Event.click
                                    >> Event.expect (Open "a")
                                ]

                    Err problem ->
                        Expect.fail problem
        , test "a click on an event opens it" <|
            \_ ->
                render [ loaded busy, TimeGrid.onOpen Open ] state
                    |> Query.find [ S.id "plan-event-o" ]
                    |> Event.simulate Event.click
                    |> Event.expect (Open "o")
        , test "the first event in reading order holds the Tab stop of the events" <|
            \_ ->
                render [ loaded busy ] state
                    |> Query.find [ S.class "klar-time-grid__month-events" ]
                    |> Query.findAll [ tabStop ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ S.id "plan-event-a" ]
                        ]
        ]



-- KEYS


type alias Key =
    { key : String }


keydown : Key -> ( String, Encode.Value )
keydown k =
    -- "Shift+PageDown" is PageDown with Shift held
    let
        shifted =
            String.startsWith "Shift+" k.key
    in
    Event.custom "keydown"
        (Encode.object
            [ ( "key"
              , Encode.string
                    (if shifted then
                        String.dropLeft 6 k.key

                     else
                        k.key
                    )
              )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool shifted )
            , ( "altKey", Encode.bool False )
            ]
        )


{-| Presses a key on the day that holds the Tab stop and runs the message.
-}
press : List (TimeGrid.Attribute String Msg) -> Key -> TimeGrid.State -> Result String ( TimeGrid.State, Cmd TimeGrid.Msg )
press attributes k current =
    render attributes current
        |> Query.find [ role "gridcell", tabStop ]
        |> Event.simulate (keydown k)
        |> Event.toResult
        |> Result.andThen
            (\msg ->
                case msg of
                    GridMsg m ->
                        Ok (TimeGrid.update m current)

                    _ ->
                        Err "not a grid message"
            )


{-| The day that holds the Tab stop.
-}
stopDay : TimeGrid.State -> Result String String
stopDay current =
    Ok (Date.toIso (Core.dayTabStop (unwrap current)))


unwrap : TimeGrid.State -> Core.Model
unwrap (Core.State model) =
    model


keyTests : Test
keyTests =
    describe "the keys of the days"
        [ test "arrows move by a day and a week" <|
            \_ ->
                [ "ArrowRight", "ArrowDown", "ArrowLeft" ]
                    |> List.foldl (\k r -> Result.andThen (press [ loaded busy ] { key = k } >> Result.map Tuple.first) r) (Ok state)
                    |> Result.andThen stopDay
                    |> Expect.equal (Ok "2026-03-11")
        , test "Home and End go to the start and end of the week" <|
            \_ ->
                [ Ok state |> Result.andThen (press [] { key = "Home" } >> Result.map Tuple.first) |> Result.andThen stopDay
                , Ok state |> Result.andThen (press [] { key = "End" } >> Result.map Tuple.first) |> Result.andThen stopDay
                ]
                    |> Expect.equal [ Ok "2026-03-02", Ok "2026-03-08" ]
        , test "PageDown shows the next month and keeps the day" <|
            \_ ->
                press [] { key = "PageDown" } state
                    |> Result.map (\( s, _ ) -> ( TimeGrid.visibleRange s, Date.toIso (Core.dayTabStop (unwrap s)) ))
                    |> Expect.equal (Ok ( { from = date 2026 3 30, to = date 2026 5 3 }, "2026-04-04" ))
        , test "an arrow out of the shown weeks shows the next month and says so" <|
            \_ ->
                let
                    last =
                        Core.State (unwrap state |> (\m -> { m | day = Just (date 2026 4 5) }))
                in
                press [] { key = "ArrowRight" } last
                    |> Result.map (\( s, _ ) -> ( TimeGrid.visibleRange s, Core.noteText Locale.en settings (unwrap s) ))
                    |> Expect.equal (Ok ( { from = date 2026 3 30, to = date 2026 5 3 }, "Showing April 2026." ))
        , test "PageDown on a muted day of the month before still shows the next month" <|
            \_ ->
                let
                    muted =
                        Core.State (unwrap state |> (\m -> { m | day = Just (date 2026 2 23) }))
                in
                press [] { key = "PageDown" } muted
                    |> Result.map (\( s, _ ) -> ( TimeGrid.visibleRange s, Date.toIso (Core.dayTabStop (unwrap s)), Core.noteText Locale.en settings (unwrap s) ))
                    |> Expect.equal (Ok ( { from = date 2026 3 30, to = date 2026 5 3 }, "2026-04-23", "Showing April 2026." ))
        , test "PageUp keeps the day number, held to the end of the month" <|
            \_ ->
                let
                    last =
                        Core.State (unwrap (TimeGrid.showDate (date 2026 3 31) state) |> (\m -> { m | day = Just (date 2026 3 31) }))
                in
                press [] { key = "PageUp" } last
                    |> Result.map (Tuple.first >> unwrap >> Core.dayTabStop >> Date.toIso)
                    |> Expect.equal (Ok "2026-02-28")
        , test "Shift+PageDown and Shift+PageUp go by a year" <|
            \_ ->
                [ press [] { key = "Shift+PageDown" } state, press [] { key = "Shift+PageUp" } state ]
                    |> List.map (Result.map (Tuple.first >> unwrap >> Core.dayTabStop >> Date.toIso))
                    |> Expect.equal [ Ok "2027-03-04", Ok "2025-03-04" ]
        , test "the day Tab stop of the view and of focus agree: today after showDate today" <|
            \_ ->
                render [ loaded busy ] state
                    |> Query.find [ role "gridcell", tabStop ]
                    |> Query.has [ S.id (Core.dayId "plan" (Core.dayTabStop (unwrap state))), S.id ("plan-day-" ++ String.fromInt (Date.toEpochDay wednesday)) ]
        , test "after showNext the stop is in the new month, not a muted day of the old one" <|
            \_ ->
                let
                    next =
                        Core.State (unwrap state |> (\m -> { m | day = Just (date 2026 3 30) }))
                            |> TimeGrid.showNext
                in
                render [] next
                    |> Query.find [ role "gridcell", tabStop ]
                    |> Query.has [ S.id ("plan-day-" ++ String.fromInt (Date.toEpochDay (date 2026 4 4))) ]
        , test "Enter on a day with events opens its list, and Escape's close goes back to the day" <|
            \_ ->
                case press [ loaded busy ] { key = "Enter" } state of
                    Ok ( opened, _ ) ->
                        Expect.all
                            [ \s -> Expect.equal (Just wednesday) (Maybe.map .date (unwrap s).overflow)
                            , \s ->
                                TimeGrid.update (Core.LayoutMsg Core.CloseOverflow) s
                                    |> Tuple.first
                                    |> unwrap
                                    |> .overflow
                                    |> Expect.equal Nothing
                            ]
                            opened

                    Err problem ->
                        Expect.fail problem
        , test "Enter on a day with no events does nothing" <|
            \_ ->
                press [ loaded [] ] { key = "Enter" } state
                    |> Result.map (\_ -> ())
                    |> Expect.err
        , test "the arrows on an event go to the next one in reading order" <|
            \_ ->
                render [ loaded busy ] state
                    |> Query.find [ S.id "plan-event-a" ]
                    |> Event.simulate (keydown { key = "ArrowRight" })
                    |> Event.expect (GridMsg (Core.GrabMsg (Core.EventGo "b")))
        , test "right to left, Left on an event goes to the next one, which is on its left" <|
            \_ ->
                render [ loaded busy ] state
                    |> Query.find [ S.id "plan-event-a" ]
                    |> Event.simulate
                        (Event.custom "keydown"
                            (Encode.object
                                [ ( "key", Encode.string "ArrowLeft" )
                                , ( "ctrlKey", Encode.bool False )
                                , ( "metaKey", Encode.bool False )
                                , ( "shiftKey", Encode.bool False )
                                , ( "altKey", Encode.bool False )
                                , ( "currentTarget", Encode.object [ ( "dir", Encode.string "rtl" ) ] )
                                ]
                            )
                        )
                    |> Event.expect (GridMsg (Core.GrabMsg (Core.EventGo "b")))
        ]



-- STATES


remoteTests : Test
remoteTests =
    let
        with : Remote (List (TimeGrid.Event String)) -> Query.Single Msg
        with remote =
            render [ TimeGrid.remote ids (TimeGrid.visibleRange state) remote, TimeGrid.onRetry Retry ] state
    in
    describe "the states of the events"
        [ test "loading: said, and the events layer is busy" <|
            \_ ->
                with Remote.Loading
                    |> Expect.all
                        [ Query.has [ S.text "Loading events" ]
                        , Query.findAll [ S.class "klar-time-grid__month-events", attr "aria-busy" "true" ] >> Query.count (Expect.equal 1)
                        ]
        , test "failed: said, with Try again" <|
            \_ ->
                with (Remote.Failed (Remote.problem Remote.network))
                    |> Query.find [ S.tag "button", S.containing [ S.text "Try again" ] ]
                    |> Event.simulate Event.click
                    |> Event.expect Retry
        , test "empty: no events this month, and the days are still there" <|
            \_ ->
                with (Remote.Loaded [])
                    |> Expect.all
                        [ Query.has [ S.text "No events this month" ]
                        , Query.findAll [ role "gridcell" ] >> Query.count (Expect.equal 42)
                        ]
        , test "refreshing: the events stay drawn" <|
            \_ ->
                with (Remote.refresh (Remote.Loaded busy))
                    |> Query.findAll [ S.id "plan-event-o" ]
                    |> Query.count (Expect.equal 1)
        , test "data for another range is loading, never drawn on this month" <|
            \_ ->
                render [ TimeGrid.remote ids { from = date 2026 1 1, to = date 2026 1 31 } (Remote.Loaded busy) ] state
                    |> Query.findAll [ S.id "plan-event-o" ]
                    |> Query.count (Expect.equal 0)
        , test "the root is the same region with the id in every state" <|
            \_ ->
                with Remote.Loading
                    |> Query.has [ S.id "plan", S.class "klar-time-grid--month" ]
        ]



-- NORWEGIAN


norwegianTests : Test
norwegianTests =
    let
        nb =
            TimeGrid.settings (Settings.withLocale Locale.nb settings)
    in
    describe "Norwegian"
        [ test "the grid, a day and the empty text" <|
            \_ ->
                render [ nb, TimeGrid.remote ids (TimeGrid.visibleRange state) (Remote.Loaded []) ] state
                    |> Expect.all
                        [ Query.find [ role "grid" ] >> Query.has [ attr "aria-label" "Plan, mars 2026" ]
                        , Query.has [ S.text "Ingen hendelser denne måneden" ]
                        , Query.find [ S.id ("plan-day-" ++ String.fromInt (Date.toEpochDay wednesday)) ]
                            >> Query.has [ attr "aria-label" "onsdag 4. mars, ingen hendelser" ]
                        ]
        , test "the \"+n\" button" <|
            \_ ->
                render [ nb, loaded busy ] state
                    |> Query.find [ S.class "klar-time-grid__month-more-button" ]
                    |> Query.has [ S.text "+2 til", attr "aria-label" "2 hendelser til, onsdag 4. mars" ]
        ]
