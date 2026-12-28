module ChartComboTimeTest exposing (suite)

{-| A combo chart on a time axis (`Chart.dates`, `Chart.times`, `Chart.byDate`): bars as
wide as the smallest step at their place in time, a line bridged over a hole, ticks of the
time axis, the keyboard and the slots in time order, and the hidden table in the
application's order. Evenly spaced dates keep the slots by index, as on a bar chart.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Chart.Numbers as Numbers
import Klar.Date as Date exposing (Date)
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


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


october : List Int -> List Date
october days =
    List.map (date 2026 10) days


{-| 14 December 2026 at `hour`:`minute` UTC.
-}
at : Int -> Int -> Time.Posix
at hour minute =
    Time.millisToPosix (Time.posixToMillis (Date.toPosix Time.utc (date 2026 12 14)) + (hour * 60 + minute) * 60000)


utc : Settings.Settings
utc =
    Settings.withZone Time.utc Settings.default


{-| The style of a slot at `x` percent, `width` percent wide.
-}
slotStyle : Float -> Float -> String
slotStyle x width =
    "position:absolute;top:0;bottom:0;left:"
        ++ Numbers.pct (x - width / 2)
        ++ ";width:"
        ++ Numbers.pct width


hasStyle : String -> Query.Single msg -> Expect.Expectation
hasStyle style =
    Query.has [ Selector.attribute (Attr.attribute "style" style) ]


slots : Query.Single msg -> Query.Multiple msg
slots =
    Query.findAll [ Selector.class "klar-chart__slot" ]


rowHeaders : Query.Single msg -> Query.Multiple msg
rowHeaders =
    Query.findAll [ Selector.tag "th", Selector.attribute (Attr.attribute "scope" "row") ]


{-| Days 1, 2, 3, 6, 7 of October: a 3-day hole after the third. The smallest step is a
day and the plot is 7 days long (6 days of span and half a day on each side).
-}
holey : List Date
holey =
    october [ 1, 2, 3, 6, 7 ]


xOfDay : Int -> Float
xOfDay offset =
    (toFloat offset + 0.5) / 7 * 100


revenue : List Float -> Chart.Series
revenue values =
    Chart.series "Revenue" values |> Chart.asBars


average : List Float -> Chart.Series
average values =
    Chart.series "Average" values


daily : List Chart.Series
daily =
    [ revenue [ 120, 140, 90, 160, 150 ], average [ 11, 12, 13, 14, 15 ] ]


suite : Test
suite =
    describe "Chart.combo on a time axis"
        [ datesTests
        , timesTests
        , accessTests
        ]


datesTests : Test
datesTests =
    describe "dates"
        [ test "bars and points sit at their day, as wide as a day" <|
            \_ ->
                Chart.combo [ Chart.dates holey ] daily
                    |> Query.fromHtml
                    |> Expect.all
                        [ slots >> Query.count (Expect.equal 5)
                        , slots >> Query.index 2 >> hasStyle (slotStyle (xOfDay 2) (100 / 7))
                        , slots >> Query.index 3 >> hasStyle (slotStyle (xOfDay 5) (100 / 7))
                        , slots >> Query.index 3 >> Query.has [ Selector.class "klar-chart__bar" ]
                        , slots >> Query.index 3 >> Query.has [ Selector.class "klar-chart__point" ]
                        ]
        , test "uneven gaps: the band is the smallest gap" <|
            \_ ->
                -- days 1, 3, 4, 10: steps of 2, 1 and 6 days, so a band of 1 day on a
                -- plot of 9 + 1 days; day 4 is at 3.5 / 10
                Chart.combo [ Chart.dates (october [ 1, 3, 4, 10 ]) ] [ revenue [ 1, 2, 3, 4 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ slots >> Query.index 2 >> hasStyle (slotStyle 35 10)
                        , slots >> Query.index 3 >> hasStyle (slotStyle 95 10)
                        ]
        , test "the line is bridged over the hole, the bars are not" <|
            \_ ->
                Chart.combo [ Chart.dates holey ] daily
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__line--gap" ]
                    |> Query.count (Expect.equal 1)
        , test "the axis has the ticks of the time axis" <|
            \_ ->
                -- days 1 to 7 by day: a tick for each day of the span, holes included
                Chart.combo [ Chart.dates holey ] daily
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__xlabel" ]
                    |> Query.count (Expect.equal 7)
        , test "evenly spaced dates keep the slots by index" <|
            \_ ->
                Chart.combo [ Chart.dates (october [ 1, 2, 3, 4, 5 ]) ] daily
                    |> Query.fromHtml
                    |> Expect.all
                        [ slots >> Query.count (Expect.equal 5)
                        , Query.hasNot [ Selector.attribute (Attr.attribute "style" (slotStyle 10 20)) ]
                        , Query.findAll [ Selector.class "klar-chart__line--gap" ] >> Query.count (Expect.equal 0)
                        ]
        , test "byDate places a comboRemote the same way" <|
            \_ ->
                Chart.comboRemote [] (Remote.Loaded (Chart.byDate holey daily))
                    |> Query.fromHtml
                    |> slots
                    |> Query.index 3
                    |> hasStyle (slotStyle (xOfDay 5) (100 / 7))
        ]


{-| Every 5 minutes from 14:00 to 14:10, then 14:30 and 14:35: a 20-minute hole. The
plot is 35 + 5 minutes long and the bars are 5 minutes wide.
-}
samples : List Time.Posix
samples =
    [ at 14 0, at 14 5, at 14 10, at 14 30, at 14 35 ]


timesTests : Test
timesTests =
    describe "times"
        [ test "bars sit at their moment, as wide as the smallest step" <|
            \_ ->
                Chart.combo [ Chart.times samples, Chart.settings utc ] daily
                    |> Query.fromHtml
                    |> Expect.all
                        [ slots >> Query.index 0 >> hasStyle (slotStyle 6.25 12.5)
                        , slots >> Query.index 3 >> hasStyle (slotStyle 81.25 12.5)
                        , Query.findAll [ Selector.class "klar-chart__line--gap" ] >> Query.count (Expect.equal 1)
                        ]
        , test "with lines only a slot reaches halfway to its neighbours" <|
            \_ ->
                Chart.combo [ Chart.times samples, Chart.settings utc ] [ average [ 11, 12, 13, 14, 15 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ slots >> Query.index 0 >> hasStyle (slotStyle 6.25 12.5)
                        , -- 14:30 is 10 of the slot's 12.5 minutes in (22.5 to 35): its point
                          -- and hover line sit at 80%, on the line's vertex
                          slots >> Query.index 3 >> hasStyle (slotStyle 71.875 31.25 ++ ";--_at:80%")
                        ]
        , test "with lines only and uneven moments, the middle point sits at its moment" <|
            \_ ->
                -- 12:10, 12:20, 13:30: the plot is 80 + 40 (the median step) minutes, 12:20
                -- sits at 30 and its slot runs from 25 to 65: 5 of 40 minutes in
                Chart.combo [ Chart.times [ at 12 10, at 12 20, at 13 30 ], Chart.settings utc ] [ average [ 11, 12, 13 ] ]
                    |> Query.fromHtml
                    |> slots
                    |> Query.index 1
                    |> hasStyle (slotStyle (45 / 120 * 100) (40 / 120 * 100) ++ ";--_at:12.5%")
        , test "with lines only and even moments, the point stays mid-slot" <|
            \_ ->
                Chart.combo [ Chart.times [ at 12 0, at 12 5, at 12 10 ], Chart.settings utc ] [ average [ 11, 12, 13 ] ]
                    |> Query.fromHtml
                    |> slots
                    |> Query.index 1
                    |> hasStyle (slotStyle 50 (5 / 15 * 100))
        , test "the ticks fall on the clock" <|
            \_ ->
                Chart.combo [ Chart.times samples, Chart.settings utc ] daily
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-chart__x" ]
                    |> Expect.all
                        [ Query.has [ Selector.text "14:15" ]
                        , Query.has [ Selector.text "14:20" ]
                        , Query.findAll [ Selector.class "klar-chart__xlabel" ] >> Query.count (Expect.equal 8)
                        ]
        , test "the table writes every moment whole" <|
            \_ ->
                Chart.combo [ Chart.times samples, Chart.settings utc ] daily
                    |> Query.fromHtml
                    |> rowHeaders
                    |> Expect.all
                        [ Query.count (Expect.equal 5)
                        , Query.index 3 >> Query.has [ Selector.text "2026-12-14 14:30" ]
                        ]
        ]


accessTests : Test
accessTests =
    describe "keyboard, tooltips, table and onSelect"
        [ test "the slots and the arrow keys follow time, the table the application's order" <|
            \_ ->
                Chart.combo [ Chart.dates (october [ 7, 1, 3, 2, 6 ]) ] daily
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-chart__key" ]
                            >> Query.index 0
                            >> Query.has [ Selector.attribute (Attr.attribute "aria-label" (Format.date Locale.en (date 2026 10 1) ++ ". Revenue: 140. Average: 12")) ]
                        , Query.findAll [ Selector.class "klar-chart__key" ]
                            >> Query.index 4
                            >> Query.has [ Selector.attribute (Attr.attribute "aria-label" (Format.date Locale.en (date 2026 10 7) ++ ". Revenue: 120. Average: 11")) ]
                        , rowHeaders >> Query.index 0 >> Query.has [ Selector.text (Format.date Locale.en (date 2026 10 7)) ]
                        , rowHeaders >> Query.index 1 >> Query.has [ Selector.text (Format.date Locale.en (date 2026 10 1)) ]
                        ]
        , test "the table has a column per series and a row per day" <|
            \_ ->
                Chart.combo [ Chart.dates holey ] daily
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.tag "th", Selector.text "Revenue" ]
                        , Query.has [ Selector.tag "th", Selector.text "Average" ]
                        , rowHeaders >> Query.count (Expect.equal 5)
                        , Query.findAll [ Selector.tag "td" ] >> Query.count (Expect.equal 10)
                        ]
        , test "a slot's tooltip has the values of every series" <|
            \_ ->
                Chart.combo [ Chart.dates holey ] daily
                    |> Query.fromHtml
                    |> slots
                    |> Query.index 3
                    |> Query.has [ Selector.attribute (Attr.attribute "data-keytip" (Format.date Locale.en (date 2026 10 6) ++ "\nRevenue: 160\nAverage: 14")) ]
        , test "onSelect sends the application's index, not the place in time" <|
            \_ ->
                Chart.combo [ Chart.dates (october [ 9, 1, 3 ]), Chart.onSelect Picked ] [ revenue [ 3, 5, 4 ], average [ 1, 2, 3 ] ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "button", Selector.class "klar-chart__slot" ]
                    |> Expect.all
                        [ Query.index 0 >> Event.simulate Event.click >> Event.expect (Picked 1)
                        , Query.index 1 >> Event.simulate Event.click >> Event.expect (Picked 2)
                        , Query.index 2 >> Event.simulate Event.click >> Event.expect (Picked 0)
                        ]
        ]
