module ChartTimesTest exposing (suite)

{-| Line and bar charts of moments (`Chart.times`, `Chart.byTime`): ticks on the clock in
the zone of the settings, a hole drawn to scale, and the whole time in the table, in
English and in Norwegian.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Chart.Numbers as Numbers
import Klar.Chart.TimeAxis as TimeAxis
import Klar.Date as Date
import Klar.Format as Format
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


type Msg
    = Picked Int


{-| 14 December 2026 at `hour`:`minute` UTC.
-}
at : Int -> Int -> Time.Posix
at hour minute =
    let
        midnight =
            Date.fromParts 2026 12 14
                |> Maybe.map (Date.toPosix Time.utc)
                |> Maybe.withDefault (Time.millisToPosix 0)
    in
    Time.millisToPosix (Time.posixToMillis midnight + (hour * 60 + minute) * 60000)


{-| A sample every `step` minutes from `hour`:`minute`, `count` of them.
-}
every : Int -> Int -> Int -> Int -> List Time.Posix
every step count hour minute =
    List.range 0 (count - 1) |> List.map (\i -> at hour (minute + i * step))


utc : Settings.Settings
utc =
    Settings.withZone Time.utc Settings.default


slotStyle : Float -> Float -> String
slotStyle x width =
    "position:absolute;top:0;bottom:0;left:"
        ++ Numbers.pct (x - width / 2)
        ++ ";width:"
        ++ Numbers.pct width


{-| The style of a line slot whose moment is `at` percent into the slot, not at its centre.
-}
slotStyleAt : Float -> Float -> Float -> String
slotStyleAt x width offset =
    slotStyle x width ++ ";--_at:" ++ Numbers.pct offset


slots : Query.Single msg -> Query.Multiple msg
slots =
    Query.findAll [ Selector.class "klar-chart__slot" ]


rowHeaders : Query.Single msg -> Query.Multiple msg
rowHeaders =
    Query.findAll [ Selector.tag "th", Selector.attribute (Attr.attribute "scope" "row") ]


suite : Test
suite =
    describe "Chart.times"
        [ tickTests
        , chartTests
        ]


tickTests : Test
tickTests =
    describe "TimeAxis.timeTicks"
        [ test "three hours of 5-minute samples tick every 30 minutes" <|
            \_ ->
                let
                    samples =
                        every 5 37 12 0
                in
                Expect.equal ( Just 30, [ "12:00", "12:30", "13:00", "13:30", "14:00", "14:30", "15:00" ] )
                    ( TimeAxis.clockStep Time.utc 12 samples
                    , TimeAxis.timeTicks Locale.en Time.utc 12 samples |> List.map .label
                    )
        , test "ticks are aligned to the clock, not to the first sample" <|
            \_ ->
                let
                    found =
                        TimeAxis.timeTicks Locale.en Time.utc 12 (every 5 13 12 3)
                in
                Expect.equal ( Just "12:05", 12 )
                    ( found |> List.head |> Maybe.map .label
                    , List.length found
                    )
        , test "labels are on the wall clock of the zone" <|
            \_ ->
                TimeAxis.timeTicks Locale.en (Time.customZone 60 []) 12 (every 5 37 12 0)
                    |> List.head
                    |> Maybe.map .label
                    |> Expect.equal (Just "13:00")
        , test "a tick at midnight is the date, and major, in both languages" <|
            \_ ->
                let
                    samples =
                        every 60 13 18 0

                    midnightOf locale =
                        TimeAxis.timeTicks locale Time.utc 12 samples
                            |> List.filter .major
                            |> List.map .label

                    december15 =
                        Date.fromParts 2026 12 15 |> Maybe.withDefault (Date.fromEpochDay 0)
                in
                Expect.equal
                    ( Just 120, [ Format.dateShort Locale.en december15 ], [ Format.dateShort Locale.nb december15 ] )
                    ( TimeAxis.clockStep Time.utc 12 samples, midnightOf Locale.en, midnightOf Locale.nb )
        , test "ten days by the hour tick by day, at midnight" <|
            \_ ->
                let
                    samples =
                        every 60 240 0 30

                    found =
                        TimeAxis.timeTicks Locale.en Time.utc 12 samples
                in
                Expect.equal ( Nothing, True, True )
                    ( TimeAxis.clockStep Time.utc 12 samples
                    , List.length found <= 12 && List.length found >= 5
                    , List.all (\tick -> Time.toHour Time.utc tick.posix == 0 && Time.toMinute Time.utc tick.posix == 0) found
                    )
        , test "a missing sample is a gap of the layout" <|
            \_ ->
                [ at 12 0, at 12 5, at 12 10, at 12 20, at 12 25 ]
                    |> List.map TimeAxis.secondsOf
                    |> TimeAxis.layoutOf
                    |> .gaps
                    |> Expect.equal [ ( 2, 3 ) ]
        , test "one moment gives one tick" <|
            \_ ->
                TimeAxis.timeTicks Locale.en Time.utc 12 [ at 9 41 ]
                    |> List.map .label
                    |> Expect.equal [ "09:41" ]
        ]


chartTests : Test
chartTests =
    describe "line and bar"
        [ test "evenly spaced samples get clock ticks on the axis" <|
            \_ ->
                Chart.line [ Chart.times (every 5 37 12 0), Chart.settings utc ] [ Chart.series "Requests" (List.map toFloat (List.range 1 37)) ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ slots >> Query.count (Expect.equal 37)
                        , Query.find [ Selector.class "klar-chart__x" ] >> Query.has [ Selector.text "13:30" ]
                        , Query.find [ Selector.class "klar-chart__x" ] >> Query.hasNot [ Selector.text "12:05" ]
                        ]
        , test "a missing sample leaves a hole to scale, bridged by a dashed line" <|
            \_ ->
                -- 12:00, 12:05, 12:10, 12:20, 12:25: the plot is 30 minutes (the span and a
                -- typical step of 5), so 12:20 sits at (20 + 2.5) / 30, and its slot reaches
                -- halfway to 12:10 (17.5) and to 12:25 (25)
                Chart.line [ Chart.times [ at 12 0, at 12 5, at 12 10, at 12 20, at 12 25 ], Chart.settings utc ]
                    [ Chart.series "Requests" [ 3, 5, 4, 6, 8 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ -- 12:20 is 5 of the slot's 7.5 minutes in: its point and hover line sit there
                          slots >> Query.index 3 >> Query.has [ Selector.attribute (Attr.attribute "style" (slotStyleAt (21.25 / 30 * 100) (7.5 / 30 * 100) (5 / 7.5 * 100))) ]
                        , slots >> Query.index 0 >> Query.has [ Selector.attribute (Attr.attribute "style" (slotStyle (2.5 / 30 * 100) (5 / 30 * 100))) ]
                        , Query.findAll [ Selector.class "klar-chart__line--gap" ] >> Query.count (Expect.equal 1)
                        ]
        , test "the table writes each moment whole, in the order given" <|
            \_ ->
                Chart.line [ Chart.times [ at 12 10, at 12 0, at 12 5 ], Chart.settings utc ] [ Chart.series "Requests" [ 1, 2, 3 ] ]
                    |> Query.fromHtml
                    |> rowHeaders
                    |> Expect.all
                        [ Query.count (Expect.equal 3)
                        , Query.index 0 >> Query.has [ Selector.text "2026-12-14 12:10" ]
                        , Query.index 1 >> Query.has [ Selector.text "2026-12-14 12:00" ]
                        ]
        , test "in Norwegian, and in the zone of the settings" <|
            \_ ->
                Chart.line
                    [ Chart.times [ at 12 0, at 12 5 ]
                    , Chart.settings (Settings.withZone (Time.customZone 60 []) (Settings.withLocale Locale.nb Settings.default))
                    ]
                    [ Chart.series "Forespørsler" [ 1, 2 ] ]
                    |> Query.fromHtml
                    |> rowHeaders
                    |> Query.index 0
                    |> Query.has [ Selector.text "14.12.2026 13:00" ]
        , test "without a zone the whole time says UTC" <|
            \_ ->
                Chart.line [ Chart.times [ at 12 0, at 12 5 ] ] [ Chart.series "Requests" [ 1, 2 ] ]
                    |> Query.fromHtml
                    |> rowHeaders
                    |> Query.index 0
                    |> Query.has [ Selector.text "2026-12-14 12:00 UTC" ]
        , test "the keyboard tooltip names the whole time" <|
            \_ ->
                Chart.line [ Chart.times [ at 12 0, at 12 5, at 12 10 ], Chart.settings utc ] [ Chart.series "Requests" [ 1, 2, 3 ] ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.attribute (Attr.attribute "data-keytip" "2026-12-14 12:05\nRequests: 2") ]
        , test "onSelect sends the index in the application's list" <|
            \_ ->
                Chart.line [ Chart.times [ at 12 10, at 12 0, at 12 5 ], Chart.settings utc, Chart.onSelect Picked ]
                    [ Chart.series "Requests" [ 1, 2, 3 ] ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "button", Selector.class "klar-chart__slot" ]
                    |> Query.index 0
                    |> Event.simulate Event.click
                    |> Event.expect (Picked 1)
        , test "vertical bars are placed in time too" <|
            \_ ->
                Chart.bar [ Chart.times [ at 12 0, at 12 5, at 12 10, at 12 20, at 12 25 ], Chart.settings utc ]
                    [ Chart.series "Requests" [ 3, 5, 4, 6, 8 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ slots >> Query.index 3 >> Query.has [ Selector.attribute (Attr.attribute "style" (slotStyle (22.5 / 30 * 100) (5 / 30 * 100))) ]
                        , rowHeaders >> Query.count (Expect.equal 5)
                        ]
        , test "byTime gives a chart from a Remote its moments" <|
            \_ ->
                Chart.lineRemote [ Chart.settings utc ]
                    (Remote.Loaded (Chart.byTime [ at 12 0, at 12 5 ] [ Chart.series "Requests" [ 1, 2 ] ]))
                    |> Query.fromHtml
                    |> rowHeaders
                    |> Query.index 1
                    |> Query.has [ Selector.text "2026-12-14 12:05" ]
        , test "irregular steps: bars are as wide as the smallest step and never overlap" <|
            \_ ->
                -- 12:00, 12:01, 12:02, 12:30, 13:00: steps 1, 1, 28, 30 minutes, median 14.5,
                -- so the plot is 60 + 14.5 minutes long, and every bar is 1 minute wide
                Chart.bar [ Chart.times [ at 12 0, at 12 1, at 12 2, at 12 30, at 13 0 ], Chart.settings utc ]
                    [ Chart.series "Requests" [ 3, 5, 4, 6, 8 ] ]
                    |> Query.fromHtml
                    |> slots
                    |> Query.index 1
                    |> Query.has [ Selector.attribute (Attr.attribute "style" (slotStyle ((1 + 14.5 / 2) / 74.5 * 100) (1 / 74.5 * 100))) ]
        , test "irregular steps: line slots meet halfway between neighbours" <|
            \_ ->
                -- 12:01 sits at 1 + 7.25 and its neighbours at 7.25 and 2 + 7.25: its slot
                -- runs from 0.5 + 7.25 to 1.5 + 7.25 (of 74.5)
                Chart.line [ Chart.times [ at 12 0, at 12 1, at 12 2, at 12 30, at 13 0 ], Chart.settings utc ]
                    [ Chart.series "Requests" [ 3, 5, 4, 6, 8 ] ]
                    |> Query.fromHtml
                    |> slots
                    |> Query.index 1
                    |> Query.has [ Selector.attribute (Attr.attribute "style" (slotStyle ((1 + 7.25) / 74.5 * 100) (1 / 74.5 * 100))) ]
        , test "uneven moments: the point and the hover line sit at the moment, not mid-slot" <|
            \_ ->
                -- 12:10, 12:20, 13:30: steps 10 and 70 minutes, median 40, so the plot is
                -- 80 + 40 minutes and 12:20 sits at 30 (of 120). Its slot runs from 25 to 65,
                -- so the moment is 5 of its 40 minutes in: 12.5%
                Chart.line [ Chart.times [ at 12 10, at 12 20, at 13 30 ], Chart.settings utc ]
                    [ Chart.series "Requests" [ 3, 5, 4 ] ]
                    |> Query.fromHtml
                    |> slots
                    |> Query.index 1
                    |> Expect.all
                        [ Query.has [ Selector.attribute (Attr.attribute "style" (slotStyleAt (45 / 120 * 100) (40 / 120 * 100) 12.5)) ]
                        , Query.has [ Selector.class "klar-chart__point" ]
                        ]
        , test "even moments: the point stays in the middle of its slot" <|
            \_ ->
                -- 12:00, 12:05, 12:10: the plot is 15 minutes, 12:05 sits at 7.5, its slot
                -- runs from 5 to 10 and carries no offset
                Chart.line [ Chart.times [ at 12 0, at 12 5, at 12 10 ], Chart.settings utc ]
                    [ Chart.series "Requests" [ 3, 5, 4 ] ]
                    |> Query.fromHtml
                    |> slots
                    |> Query.index 1
                    |> Query.has [ Selector.attribute (Attr.attribute "style" (slotStyle 50 (5 / 15 * 100))) ]
        , test "the keyboard walks unsorted moments in time order" <|
            \_ ->
                Chart.line [ Chart.times [ at 12 10, at 12 0, at 12 5 ], Chart.settings utc ] [ Chart.series "Requests" [ 1, 2, 3 ] ]
                    |> Query.fromHtml
                    |> slots
                    |> Expect.all
                        [ Query.index 0 >> Query.has [ Selector.attribute (Attr.attribute "data-keytip" "2026-12-14 12:00\nRequests: 2") ]
                        , Query.index 2 >> Query.has [ Selector.attribute (Attr.attribute "data-keytip" "2026-12-14 12:10\nRequests: 1") ]
                        ]
        , test "the trend note reads unsorted moments from the earliest to the latest" <|
            \_ ->
                Chart.line [ Chart.times [ at 12 10, at 12 0, at 12 5 ], Chart.settings utc ] [ Chart.series "Requests" [ 1, 2, 3 ] ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Requests: from 2 (2026-12-14 12:00) to 1 (2026-12-14 12:10)" ]
        , test "byTime works for barRemote" <|
            \_ ->
                Chart.barRemote [ Chart.settings utc ]
                    (Remote.Loaded (Chart.byTime [ at 12 0, at 12 5, at 12 15 ] [ Chart.series "Requests" [ 1, 2, 3 ] ]))
                    |> Query.fromHtml
                    |> Expect.all
                        [ rowHeaders >> Query.count (Expect.equal 3)
                        , rowHeaders >> Query.index 2 >> Query.has [ Selector.text "2026-12-14 12:15" ]
                        , Query.findAll [ Selector.class "klar-chart__slot" ] >> Query.count (Expect.equal 3)
                        ]
        , test "horizontal bars over several days name each row by date and time" <|
            \_ ->
                Chart.bar [ Chart.horizontal, Chart.times [ at 14 0, at 38 0 ], Chart.settings utc ] [ Chart.series "Requests" [ 1, 2 ] ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__ylabel" ]
                    |> Expect.all
                        [ Query.index 0 >> Query.has [ Selector.text "2026-12-14 14:00" ]
                        , Query.index 1 >> Query.has [ Selector.text "2026-12-15 14:00" ]
                        ]
        , test "a combo chart over several days ticks on the clock, its midnight by its date" <|
            \_ ->
                -- 24 hours fit 8 ticks of 3 hours (15:00 ... 12:00); midnight is "15 Dec"
                Chart.combo [ Chart.times [ at 14 0, at 38 0 ], Chart.settings utc ] [ Chart.series "Requests" [ 1, 2 ] |> Chart.asBars ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-chart__x" ]
                    |> Expect.all
                        [ Query.has [ Selector.text "15 Dec" ]
                        , Query.has [ Selector.text "15:00" ]
                        , Query.hasNot [ Selector.text "15 Dec 14:00" ]
                        ]
        , test "categories replace times" <|
            \_ ->
                Chart.line [ Chart.times [ at 12 0, at 12 5 ], Chart.categories [ "A", "B" ] ] [ Chart.series "Requests" [ 1, 2 ] ]
                    |> Query.fromHtml
                    |> rowHeaders
                    |> Query.index 0
                    |> Query.has [ Selector.text "A" ]
        ]
