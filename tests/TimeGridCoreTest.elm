module TimeGridCoreTest exposing (suite)

{-| The pure core of the time grid: wall time in a zone with changes of the clock,
the overlap layout, the all-day lanes and the spans.
-}

import Expect
import Klar.Date as Date exposing (Date)
import Klar.TimeGrid.Layout as Layout
import Klar.TimeGrid.Span as Span
import Klar.TimeGrid.Wall as Wall
import Test exposing (Test, describe, test)
import Time


suite : Test
suite =
    describe "Klar.TimeGrid core"
        [ wallTests
        , dstLayoutTests
        , overlapTests
        , cutTests
        , laneTests
        , spanTests
        ]


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


{-| Central European time in 2026: UTC+1, and UTC+2 from 29 March 01:00 UTC to
25 October 01:00 UTC. An era of `Time.customZone` applies from the minute after
its `start`, so each starts a minute before the change.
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


{-| A moment given in UTC.
-}
utc : Date -> Int -> Int -> Time.Posix
utc day hour minute =
    Time.millisToPosix (Date.toEpochDay day * 86400000 + (hour * 60 + minute) * 60000)


{-| A wall minute of a date.
-}
wall : Date -> Int -> Int -> Int
wall day hour minute =
    Wall.dayStart day + hour * 60 + minute


spring : Date
spring =
    date 2026 3 29


autumn : Date
autumn =
    date 2026 10 25


wallTests : Test
wallTests =
    describe "Wall"
        [ test "the wall minute jumps from 01:59 to 03:00 on 29 March" <|
            \_ ->
                Expect.equal [ wall spring 1 59, wall spring 3 0 ]
                    [ Wall.minute oslo (utc spring 0 59), Wall.minute oslo (utc spring 1 0) ]
        , test "29 March skips 02:00 to 03:00 and repeats nothing" <|
            \_ ->
                Expect.equal ( [ { from = 120, to = 180 } ], [] )
                    ( Wall.skipped oslo spring, Wall.repeated oslo spring )
        , test "25 October repeats 02:00 to 03:00 and skips nothing" <|
            \_ ->
                Expect.equal ( [], [ { from = 120, to = 180 } ] )
                    ( Wall.skipped oslo autumn, Wall.repeated oslo autumn )
        , test "an ordinary day, and a zone without eras, have no changes" <|
            \_ ->
                Expect.equal [ [], [], [], [] ]
                    [ Wall.skipped oslo (date 2026 3 28)
                    , Wall.repeated oslo (date 2026 10 26)
                    , Wall.skipped Time.utc spring
                    , Wall.repeated (Time.customZone 60 []) autumn
                    ]
        , test "a change at 01:00 UTC is found as one change" <|
            \_ ->
                Expect.equal
                    [ { at = Date.toEpochDay spring * 1440 + 60, from = wall spring 2 0, to = wall spring 3 0 } ]
                    (Wall.changes oslo (Wall.dayStart spring - 1440) (Wall.dayStart spring + 1440))
        , test "the skipped hour does not exist, its edges do" <|
            \_ ->
                Expect.equal [ True, False, False, True ]
                    (List.map (Wall.exists oslo) [ wall spring 1 59, wall spring 2 0, wall spring 2 59, wall spring 3 0 ])
        , test "a time in the skipped hour moves forward to 03:00" <|
            \_ ->
                Expect.equal [ utc spring 1 0, utc spring 1 0, utc spring 0 30, utc spring 1 30 ]
                    (List.map (Wall.toMoment oslo) [ wall spring 2 0, wall spring 2 30, wall spring 1 30, wall spring 3 30 ])
        , test "a time in the repeated hour is the first pass" <|
            \_ ->
                Expect.equal [ utc autumn 0 30, utc autumn 0 0, utc autumn 2 0 ]
                    (List.map (Wall.toMoment oslo) [ wall autumn 2 30, wall autumn 2 0, wall autumn 3 0 ])
        , test "only the repeated hour repeats" <|
            \_ ->
                Expect.equal [ False, True, True, False ]
                    (List.map (Wall.repeats oslo) [ wall autumn 1 59, wall autumn 2 0, wall autumn 2 59, wall autumn 3 0 ])
        , test "both passes of 02:30 have the same wall minute and different offsets" <|
            \_ ->
                Expect.equal
                    ( ( wall autumn 2 30, wall autumn 2 30 ), ( "UTC+2", "UTC+1" ) )
                    ( ( Wall.minute oslo (utc autumn 0 30), Wall.minute oslo (utc autumn 1 30) )
                    , ( Wall.offsetText (Wall.offset oslo (utc autumn 0 30))
                      , Wall.offsetText (Wall.offset oslo (utc autumn 1 30))
                      )
                    )
        , test "every existing 15-minute slot of both days goes back to its wall minute" <|
            \_ ->
                let
                    roundTrip day =
                        List.range 0 95
                            |> List.map (\i -> i * 15)
                            |> List.filter (\m -> Wall.exists oslo (Wall.dayStart day + m))
                            |> List.filter (\m -> Wall.minute oslo (Wall.slotMoment oslo day m) /= Wall.dayStart day + m)
                in
                Expect.equal ( [], [] ) ( roundTrip spring, roundTrip autumn )
        , test "the days have 23 and 25 hours" <|
            \_ ->
                let
                    hoursOf day =
                        (Time.posixToMillis (Wall.slotMoment oslo day 1440) - Time.posixToMillis (Wall.slotMoment oslo day 0)) // 3600000
                in
                Expect.equal ( 23, 25 ) ( hoursOf spring, hoursOf autumn )
        , test "day and minute of a wall minute, also before 1970" <|
            \_ ->
                Expect.equal ( ( date 2026 3 29, 150 ), ( date 1969 12 31, 1439 ) )
                    ( ( Wall.dayOf (wall spring 2 30), Wall.minuteOfDay (wall spring 2 30) )
                    , ( Wall.dayOf -1, Wall.minuteOfDay -1 )
                    )
        , test "slot sizes" <|
            \_ ->
                Expect.equal [ Just 5, Just 15, Just 60, Nothing, Nothing ]
                    (List.map Wall.slotSize [ 5, 15, 60, 45, 0 ])
        , test "snapping" <|
            \_ ->
                Expect.equal [ 30, 30, 45, -30, 0 ]
                    [ Wall.snapDown 15 37, Wall.snapNearest 15 37, Wall.snapNearest 15 38, Wall.snapDown 30 -1, Wall.snapNearest 30 -15 ]
        , test "offset texts" <|
            \_ ->
                Expect.equal [ "UTC", "UTC+2", "UTC-3", "UTC+5:30", "UTC-0:45" ]
                    (List.map Wall.offsetText [ 0, 120, -180, 330, -45 ])
        , test "24 hours or more is long, also across a change of the clock" <|
            \_ ->
                Expect.equal [ True, False, True, False ]
                    [ Wall.isLong (utc spring 0 0) (utc (date 2026 3 30) 0 0)
                    , Wall.isLong (utc spring 0 0) (utc spring 23 59)

                    -- midnight to midnight on 25 October is 25 hours, on 29 March 23
                    , Wall.isLong (Wall.slotMoment oslo autumn 0) (Wall.slotMoment oslo autumn 1440)
                    , Wall.isLong (Wall.slotMoment oslo spring 0) (Wall.slotMoment oslo spring 1440)
                    ]
        , test "a long event ending at midnight does not cover the next day" <|
            \_ ->
                Expect.equal
                    [ { from = autumn, to = autumn }
                    , { from = autumn, to = date 2026 10 26 }
                    ]
                    [ Wall.allDaySpan oslo (Wall.slotMoment oslo autumn 0) (Wall.slotMoment oslo autumn 1440)
                    , Wall.allDaySpan oslo (Wall.slotMoment oslo autumn 600) (Wall.slotMoment oslo (date 2026 10 26) 601)
                    ]
        ]


{-| The pieces of events given as moments in Oslo, on the given days.
-}
osloPieces : List Date -> List { key : String, start : Time.Posix, end : Time.Posix } -> List Layout.Placed
osloPieces days events =
    events
        |> List.map (\e -> { key = e.key, start = Wall.minute oslo e.start, end = Wall.minute oslo e.end })
        |> Layout.pieces { hours = Layout.fullDay, slot = 30, days = days }
        |> Layout.layout


summary : List Layout.Placed -> List ( String, ( Int, Int ), ( Int, Int, Int ) )
summary =
    List.map (\p -> ( p.piece.key, ( p.piece.top, p.piece.bottom ), ( p.column, p.span, p.columns ) ))


dstLayoutTests : Test
dstLayoutTests =
    describe "Layout on the days the clock changes"
        [ test "an hour across the jump forward is drawn by its wall times, two hours tall" <|
            \_ ->
                -- 01:30 UTC+1 to 03:30 UTC+2
                Expect.equal [ ( "a", ( 90, 210 ), ( 0, 1, 1 ) ) ]
                    (summary (osloPieces [ spring ] [ { key = "a", start = utc spring 0 30, end = utc spring 1 30 } ]))
        , test "events in both passes of the repeated hour sit side by side" <|
            \_ ->
                Expect.equal
                    [ ( "first", ( 150, 180 ), ( 0, 1, 2 ) )
                    , ( "second", ( 150, 180 ), ( 1, 1, 2 ) )
                    ]
                    (summary
                        (osloPieces [ autumn ]
                            [ { key = "second", start = utc autumn 1 30, end = utc autumn 2 0 }
                            , { key = "first", start = utc autumn 0 30, end = utc autumn 1 0 }
                            ]
                        )
                    )
        , test "an event that ends earlier on the wall than it starts is one slot tall" <|
            \_ ->
                -- 02:45 UTC+2 to 02:15 UTC+1: thirty minutes, backwards on the wall
                Expect.equal [ ( "back", ( 165, 195 ), ( 0, 1, 1 ) ) ]
                    (summary (osloPieces [ autumn ] [ { key = "back", start = utc autumn 0 45, end = utc autumn 1 15 } ]))
        ]


{-| Timed events of one day (2026-12-14) given as minutes of the day.
-}
day0 : Date
day0 =
    date 2026 12 14


onDay : List ( String, Int, Int ) -> List ( String, ( Int, Int ), ( Int, Int, Int ) )
onDay events =
    events
        |> List.map (\( k, s, e ) -> { key = k, start = Wall.dayStart day0 + s, end = Wall.dayStart day0 + e })
        |> Layout.pieces { hours = Layout.fullDay, slot = 30, days = [ day0 ] }
        |> Layout.layout
        |> summary


h : Int -> Int -> Int
h hour minute =
    hour * 60 + minute


overlapTests : Test
overlapTests =
    describe "Overlaps"
        [ test "a chain is one cluster, and the third reuses the first column" <|
            \_ ->
                Expect.equal
                    [ ( "a", ( h 9 0, h 10 0 ), ( 0, 1, 2 ) )
                    , ( "b", ( h 9 30, h 10 30 ), ( 1, 1, 2 ) )
                    , ( "c", ( h 10 0, h 11 0 ), ( 0, 1, 2 ) )
                    ]
                    (onDay [ ( "c", h 10 0, h 11 0 ), ( "a", h 9 0, h 10 0 ), ( "b", h 9 30, h 10 30 ) ])
        , test "nested: the longer first, the inner beside it" <|
            \_ ->
                Expect.equal
                    [ ( "outer", ( h 9 0, h 12 0 ), ( 0, 1, 2 ) )
                    , ( "inner", ( h 10 0, h 11 0 ), ( 1, 1, 2 ) )
                    ]
                    (onDay [ ( "inner", h 10 0, h 11 0 ), ( "outer", h 9 0, h 12 0 ) ])
        , test "identical events are ordered by key" <|
            \_ ->
                Expect.equal
                    [ ( "a", ( h 9 0, h 10 0 ), ( 0, 1, 2 ) )
                    , ( "b", ( h 9 0, h 10 0 ), ( 1, 1, 2 ) )
                    ]
                    (onDay [ ( "b", h 9 0, h 10 0 ), ( "a", h 9 0, h 10 0 ) ])
        , test "touching events are separate clusters" <|
            \_ ->
                Expect.equal
                    [ ( "a", ( h 9 0, h 10 0 ), ( 0, 1, 1 ) )
                    , ( "b", ( h 10 0, h 11 0 ), ( 0, 1, 1 ) )
                    ]
                    (onDay [ ( "a", h 9 0, h 10 0 ), ( "b", h 10 0, h 11 0 ) ])
        , test "a zero-length event is one slot tall and overlaps as such" <|
            \_ ->
                Expect.equal
                    [ ( "zero", ( h 10 0, h 10 30 ), ( 0, 1, 2 ) )
                    , ( "b", ( h 10 15, h 11 0 ), ( 1, 1, 2 ) )
                    ]
                    (onDay [ ( "zero", h 10 0, h 10 0 ), ( "b", h 10 15, h 11 0 ) ])
        , test "three deep, then later events widen into the free columns" <|
            \_ ->
                Expect.equal
                    [ ( "a", ( h 9 0, h 12 0 ), ( 0, 1, 3 ) )
                    , ( "b", ( h 9 0, h 10 0 ), ( 1, 1, 3 ) )
                    , ( "c", ( h 9 0, h 10 0 ), ( 2, 1, 3 ) )
                    , ( "d", ( h 10 0, h 11 0 ), ( 1, 2, 3 ) )
                    , ( "e", ( h 11 0, h 12 0 ), ( 1, 2, 3 ) )
                    ]
                    (onDay
                        [ ( "e", h 11 0, h 12 0 )
                        , ( "d", h 10 0, h 11 0 )
                        , ( "c", h 9 0, h 10 0 )
                        , ( "b", h 9 0, h 10 0 )
                        , ( "a", h 9 0, h 12 0 )
                        ]
                    )
        , test "an event widens only over columns free for its whole height" <|
            \_ ->
                Expect.equal
                    [ ( "b", ( h 9 0, h 11 0 ), ( 0, 1, 3 ) )
                    , ( "a", ( h 9 0, h 10 0 ), ( 1, 1, 3 ) )
                    , ( "c", ( h 9 30, h 10 30 ), ( 2, 1, 3 ) )
                    , ( "d", ( h 10 0, h 10 30 ), ( 1, 1, 3 ) )
                    , ( "e", ( h 10 30, h 11 0 ), ( 1, 2, 3 ) )
                    ]
                    (onDay
                        [ ( "a", h 9 0, h 10 0 )
                        , ( "b", h 9 0, h 11 0 )
                        , ( "c", h 9 30, h 10 30 )
                        , ( "d", h 10 0, h 10 30 )
                        , ( "e", h 10 30, h 11 0 )
                        ]
                    )
        , test "days are laid out on their own" <|
            \_ ->
                [ { key = "mon", start = wall day0 9 0, end = wall day0 10 0 }
                , { key = "tue", start = wall (Date.addDays 1 day0) 9 0, end = wall (Date.addDays 1 day0) 10 0 }
                ]
                    |> Layout.pieces { hours = Layout.fullDay, slot = 30, days = [ day0, Date.addDays 1 day0 ] }
                    |> Layout.layout
                    |> List.map (\p -> ( p.piece.key, p.piece.day, p.columns ))
                    |> Expect.equal [ ( "mon", 0, 1 ), ( "tue", 1, 1 ) ]
        ]


type alias Cut =
    { key : String
    , day : Int
    , top : Int
    , bottom : Int
    , before : Bool
    , after : Bool
    , cutTop : Bool
    , cutBottom : Bool
    , edge : Layout.Edge
    , first : Bool
    }


cuts : Layout.Hours -> List ( String, Int, Int ) -> List Cut
cuts shown events =
    events
        |> List.map (\( k, s, e ) -> { key = k, start = Wall.dayStart day0 + s, end = Wall.dayStart day0 + e })
        |> Layout.pieces { hours = shown, slot = 30, days = [ day0, Date.addDays 1 day0 ] }
        |> List.map
            (\p ->
                { key = p.key
                , day = p.day
                , top = p.top
                , bottom = p.bottom
                , before = p.continuesBefore
                , after = p.continuesAfter
                , cutTop = p.cutTop
                , cutBottom = p.cutBottom
                , edge = p.edge
                , first = p.first
                }
            )


inside : String -> Int -> Int -> Int -> Cut
inside key d top bottom =
    { key = key, day = d, top = top, bottom = bottom, before = False, after = False, cutTop = False, cutBottom = False, edge = Layout.Inside, first = True }


cutTests : Test
cutTests =
    let
        working =
            Layout.hours { from = 7, to = 19 } |> Maybe.withDefault Layout.fullDay
    in
    describe "Cutting at midnight and at the shown hours"
        [ test "hours are whole hours inside the day" <|
            \_ ->
                Expect.equal [ Just { from = 420, to = 1140 }, Just { from = 0, to = 1440 }, Nothing, Nothing, Nothing ]
                    (List.map Layout.hours [ { from = 7, to = 19 }, { from = 0, to = 24 }, { from = 9, to = 9 }, { from = -1, to = 5 }, { from = 8, to = 25 } ])
        , test "an event across midnight is two pieces, the first focused" <|
            \_ ->
                Expect.equal
                    [ { key = "night", day = 0, top = h 22 0, bottom = 1440, before = False, after = True, cutTop = False, cutBottom = False, edge = Layout.Inside, first = True }
                    , { key = "night", day = 1, top = 0, bottom = h 2 0, before = True, after = False, cutTop = False, cutBottom = False, edge = Layout.Inside, first = False }
                    ]
                    (cuts Layout.fullDay [ ( "night", h 22 0, 1440 + h 2 0 ) ])
        , test "an event ending at midnight stays in its day" <|
            \_ ->
                Expect.equal [ inside "late" 0 (h 23 0) 1440 ]
                    (cuts Layout.fullDay [ ( "late", h 23 0, 1440 ) ])
        , test "cut at the shown hours" <|
            \_ ->
                Expect.equal
                    [ { key = "early", day = 0, top = h 7 0, bottom = h 8 0, before = False, after = False, cutTop = True, cutBottom = False, edge = Layout.Inside, first = True }
                    , { key = "late", day = 0, top = h 18 0, bottom = h 19 0, before = False, after = False, cutTop = False, cutBottom = True, edge = Layout.Inside, first = True }
                    ]
                    (cuts working [ ( "early", h 6 30, h 8 0 ), ( "late", h 18 0, h 20 0 ) ])
        , test "events wholly outside the shown hours are marks at the edges" <|
            \_ ->
                Expect.equal
                    [ ( "dawn", Layout.Above, ( h 7 0, h 7 0 ) )
                    , ( "evening", Layout.Below, ( h 19 0, h 19 0 ) )
                    , ( "atSeven", Layout.Above, ( h 7 0, h 7 0 ) )
                    , ( "zeroAtSeven", Layout.Inside, ( h 7 0, h 7 30 ) )
                    ]
                    (cuts working [ ( "dawn", h 5 0, h 6 0 ), ( "evening", h 19 0, h 20 0 ), ( "atSeven", h 6 0, h 7 0 ), ( "zeroAtSeven", h 7 0, h 7 0 ) ]
                        |> List.map (\c -> ( c.key, c.edge, ( c.top, c.bottom ) ))
                    )
        , test "a short event at the end of the shown hours keeps one slot inside" <|
            \_ ->
                Expect.equal [ inside "last" 0 (h 18 30) (h 19 0) ]
                    (cuts working [ ( "last", h 18 50, h 18 55 ) ])
        , test "events outside the shown days give no pieces" <|
            \_ ->
                Expect.equal [] (cuts Layout.fullDay [ ( "past", -600, -60 ), ( "future", 2880 + 60, 2880 + 120 ) ])
        , test "marks are not laid out against the events" <|
            \_ ->
                [ ( "dawn", h 5 0, h 6 0 ), ( "a", h 7 0, h 8 0 ) ]
                    |> List.map (\( k, s, e ) -> { key = k, start = Wall.dayStart day0 + s, end = Wall.dayStart day0 + e })
                    |> Layout.pieces { hours = working, slot = 30, days = [ day0 ] }
                    |> Layout.layout
                    |> List.map (\p -> ( p.piece.key, p.columns ))
                    |> Expect.equal [ ( "a", 1 ), ( "dawn", 1 ) ]
        ]


laneTests : Test
laneTests =
    let
        mon =
            day0

        shown =
            { from = mon, to = Date.addDays 6 mon }

        bar key a b =
            { key = key, from = Date.addDays a mon, to = Date.addDays b mon }

        laned =
            List.map (\l -> ( l.key, ( l.first, l.last ), l.lane ))
    in
    describe "All-day lanes"
        [ test "first fit, longer first" <|
            \_ ->
                Expect.equal
                    [ ( "a", ( 0, 2 ), 0 )
                    , ( "d", ( 0, 0 ), 1 )
                    , ( "b", ( 1, 1 ), 1 )
                    , ( "c", ( 2, 3 ), 1 )
                    , ( "e", ( 3, 4 ), 0 )
                    ]
                    (laned (Layout.lanes shown [ bar "b" 1 1, bar "c" 2 3, bar "d" 0 0, bar "a" 0 2, bar "e" 3 4 ]))
        , test "the lane count" <|
            \_ ->
                Expect.equal 3
                    (Layout.laneCount (Layout.lanes shown [ bar "a" 0 6, bar "b" 2 2, bar "c" 2 3 ]))
        , test "bars are clipped to the shown days and say they continue" <|
            \_ ->
                Expect.equal
                    [ { key = "before", first = 0, last = 1, lane = 0, continuesBefore = True, continuesAfter = False }
                    , { key = "after", first = 5, last = 6, lane = 0, continuesBefore = False, continuesAfter = True }
                    ]
                    (Layout.lanes shown [ bar "before" -3 1, bar "after" 5 9, bar "gone" -5 -1, bar "later" 7 8 ])
        , test "a bar that ends before it starts covers its first day" <|
            \_ ->
                Expect.equal [ ( "odd", ( 2, 2 ), 0 ) ] (laned (Layout.lanes shown [ bar "odd" 2 0 ]))
        ]


spanTests : Test
spanTests =
    let
        wednesday =
            date 2026 12 16

        iso r =
            ( Date.toIso r.from, Date.toIso r.to )
    in
    describe "Spans"
        [ test "a day, and 14 days from the shown date" <|
            \_ ->
                Expect.equal [ ( "2026-12-16", "2026-12-16" ), ( "2026-12-16", "2026-12-29" ) ]
                    [ iso (Span.range Span.day wednesday), iso (Span.range (Span.days 14) wednesday) ]
        , test "days are held to 1 to 14" <|
            \_ ->
                Expect.equal [ 14, 1 ] [ Span.count (Span.days 20), Span.count (Span.days 0) ]
        , test "a week from Sunday and from Monday" <|
            \_ ->
                Expect.equal [ ( "2026-12-13", "2026-12-19" ), ( "2026-12-14", "2026-12-20" ) ]
                    [ iso (Span.range (Span.week Time.Sun) wednesday), iso (Span.range (Span.week Time.Mon) wednesday) ]
        , test "a week from Sunday shown on a Sunday starts that day" <|
            \_ ->
                Expect.equal ( "2026-12-20", "2026-12-26" ) (iso (Span.range (Span.week Time.Sun) (date 2026 12 20)))
        , test "the work week of a Saturday is the Monday to Friday before it" <|
            \_ ->
                Expect.equal ( "2026-12-14", "2026-12-18" ) (iso (Span.range Span.workWeek (date 2026 12 19)))
        , test "the dates of a work week" <|
            \_ ->
                Expect.equal [ "2026-12-14", "2026-12-15", "2026-12-16", "2026-12-17", "2026-12-18" ]
                    (List.map Date.toIso (Span.dates Span.workWeek wednesday))
        , test "next and previous move by a period" <|
            \_ ->
                Expect.equal [ "2026-12-19", "2026-12-23", "2026-12-09", "2026-12-17" ]
                    (List.map Date.toIso
                        [ Span.next (Span.days 3) wednesday
                        , Span.next Span.workWeek wednesday
                        , Span.previous (Span.week Time.Mon) wednesday
                        , Span.next Span.day wednesday
                        ]
                    )
        , test "a week across the new year" <|
            \_ ->
                Expect.equal ( "2026-12-28", "2027-01-03" ) (iso (Span.range (Span.week Time.Mon) (date 2027 1 1)))
        ]
