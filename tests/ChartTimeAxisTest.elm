module ChartTimeAxisTest exposing (suite)

{-| Line and bar charts on a real time axis: dates that are not evenly spaced sit at their
true place, a hole in the dates is bridged by a dashed line, and the labels are ticks in
the locale. Evenly spaced dates and `categories` keep the slots by index.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Chart.Numbers as Numbers
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Picked Int


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


october : List Int -> List Date
october days =
    List.map (date 2026 10) days


{-| The style of a slot at `x` percent, `width` percent wide.
-}
slotStyle : Float -> Float -> String
slotStyle x width =
    "position:absolute;top:0;bottom:0;left:"
        ++ Numbers.pct (x - width / 2)
        ++ ";width:"
        ++ Numbers.pct width


{-| Days 1, 2, 3, 6, 7: a 3-day hole after the third. The smallest step is 1 day and the
plot is 7 days long (6 days of span and half a day on each side).
-}
holey : List Date
holey =
    october [ 1, 2, 3, 6, 7 ]


holeyValues : List Float
holeyValues =
    [ 3, 5, 4, 6, 8 ]


xOfDay : Int -> Float
xOfDay offset =
    (toFloat offset + 0.5) / 7 * 100


slots : Query.Single msg -> Query.Multiple msg
slots =
    Query.findAll [ Selector.class "klar-chart__slot" ]


suite : Test
suite =
    describe "Chart on a time axis"
        [ evenTests
        , lineTests
        , barTests
        , tableTests
        , selectTests
        , labelTests
        ]


evenTests : Test
evenTests =
    describe "evenly spaced dates and categories"
        [ test "daily dates keep the slots by index, with no bridge" <|
            \_ ->
                Chart.line [ Chart.dates (october [ 1, 2, 3, 4, 5, 6, 7 ]) ] [ Chart.series "Orders" [ 3, 5, 4, 6, 8, 7, 9 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ slots >> Query.count (Expect.equal 7)
                        , Query.findAll [ Selector.class "klar-chart__line--gap" ] >> Query.count (Expect.equal 0)
                        , Query.hasNot [ Selector.attribute (Attr.attribute "style" (slotStyle (xOfDay 0) (100 / 7))) ]
                        , Query.findAll [ Selector.class "klar-chart__xlabel" ] >> Query.count (Expect.equal 7)
                        ]
        , test "categories are not placed in time" <|
            \_ ->
                Chart.line [ Chart.categories [ "Jan", "Feb", "Apr" ] ] [ Chart.series "Orders" [ 3, 5, 4 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ slots >> Query.count (Expect.equal 3)
                        , Query.findAll [ Selector.class "klar-chart__line--gap" ] >> Query.count (Expect.equal 0)
                        , Query.has [ Selector.text "Apr" ]
                        ]
        ]


lineTests : Test
lineTests =
    describe "line"
        [ test "a 3-day hole moves the next point to its true place" <|
            \_ ->
                Chart.line [ Chart.dates holey ] [ Chart.series "Orders" holeyValues ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ slots >> Query.index 2 >> Query.has [ Selector.attribute (Attr.attribute "style" (slotStyle (xOfDay 2) (100 / 7))) ]
                        , slots >> Query.index 3 >> Query.has [ Selector.attribute (Attr.attribute "style" (slotStyle (xOfDay 5) (100 / 7))) ]
                        ]
        , test "the hole is bridged by a dashed layer, one per series" <|
            \_ ->
                Chart.line [ Chart.dates holey ] [ Chart.series "Orders" holeyValues, Chart.series "Returns" [ 1, 2, 1, 2, 3 ] ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__line--gap" ]
                    |> Query.count (Expect.equal 2)
        , test "no bridge where the series has no value beside the hole" <|
            \_ ->
                Chart.line [ Chart.dates holey ] [ Chart.series "Orders" holeyValues, Chart.seriesMaybe "Returns" [ Just 1, Just 2, Nothing, Just 2, Just 3 ] ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__line--gap" ]
                    |> Query.count (Expect.equal 1)
        , test "dates in the wrong order are placed by their date" <|
            \_ ->
                Chart.line [ Chart.dates (october [ 7, 1, 3, 2, 6 ]) ] [ Chart.series "Orders" holeyValues ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ -- the slots come in time order: the first is the second input (day 1)
                          slots >> Query.index 0 >> Query.has [ Selector.attribute (Attr.attribute "style" (slotStyle (xOfDay 0) (100 / 7))) ]
                        , slots >> Query.index 4 >> Query.has [ Selector.attribute (Attr.attribute "style" (slotStyle (xOfDay 6) (100 / 7))) ]
                        , Query.findAll [ Selector.class "klar-chart__line--gap" ] >> Query.count (Expect.equal 1)
                        ]
        ]


barTests : Test
barTests =
    describe "bar"
        [ test "vertical bars sit at their true place" <|
            \_ ->
                Chart.bar [ Chart.dates holey ] [ Chart.series "Orders" holeyValues ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ slots >> Query.count (Expect.equal 5)
                        , slots >> Query.index 3 >> Query.has [ Selector.attribute (Attr.attribute "style" (slotStyle (xOfDay 5) (100 / 7))) ]
                        , Query.findAll [ Selector.class "klar-chart__line--gap" ] >> Query.count (Expect.equal 0)
                        ]
        , test "horizontal bars keep a row per date" <|
            \_ ->
                Chart.bar [ Chart.horizontal, Chart.dates holey ] [ Chart.series "Orders" holeyValues ]
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.attribute (Attr.attribute "style" (slotStyle (xOfDay 5) (100 / 7))) ]
        ]


tableTests : Test
tableTests =
    describe "text alternative"
        [ test "the data table lists every point in the application's order" <|
            \_ ->
                let
                    unsorted =
                        october [ 7, 1, 3, 2, 6 ]
                in
                Chart.line [ Chart.dates unsorted ] [ Chart.series "Orders" holeyValues ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "th", Selector.attribute (Attr.attribute "scope" "row") ]
                    |> Expect.all
                        [ Query.count (Expect.equal 5)
                        , Query.index 0 >> Query.has [ Selector.text (Format.date Locale.en (date 2026 10 7)) ]
                        , Query.index 1 >> Query.has [ Selector.text (Format.date Locale.en (date 2026 10 1)) ]
                        , Query.index 4 >> Query.has [ Selector.text (Format.date Locale.en (date 2026 10 6)) ]
                        ]
        , test "the bar chart table lists every point too" <|
            \_ ->
                Chart.bar [ Chart.dates holey ] [ Chart.series "Orders" holeyValues ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "th", Selector.attribute (Attr.attribute "scope" "row") ]
                    |> Query.count (Expect.equal 5)
        ]


selectTests : Test
selectTests =
    describe "onSelect"
        [ test "the index is the position in the application's list, not in time" <|
            \_ ->
                Chart.line [ Chart.dates (october [ 9, 1, 3 ]), Chart.onSelect Picked ] [ Chart.series "Orders" [ 3, 5, 4 ] ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "button", Selector.class "klar-chart__slot" ]
                    |> Expect.all
                        [ Query.index 0 >> Event.simulate Event.click >> Event.expect (Picked 1)
                        , Query.index 1 >> Event.simulate Event.click >> Event.expect (Picked 2)
                        , Query.index 2 >> Event.simulate Event.click >> Event.expect (Picked 0)
                        ]
        , test "bars send the application's index too" <|
            \_ ->
                Chart.bar [ Chart.dates (october [ 9, 1, 3 ]), Chart.onSelect Picked ] [ Chart.series "Orders" [ 3, 5, 4 ] ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "button", Selector.class "klar-chart__slot" ]
                    |> Query.index 0
                    |> Event.simulate Event.click
                    |> Event.expect (Picked 1)
        ]


labelTests : Test
labelTests =
    describe "ticks"
        [ test "month ticks in English and in Norwegian" <|
            \_ ->
                let
                    dates =
                        [ date 2026 1 1, date 2026 1 2, date 2026 3 1, date 2026 6 1 ]

                    view locale =
                        Chart.line [ Chart.dates dates, Chart.settings (Settings.withLocale locale Settings.default) ]
                            [ Chart.series "Orders" [ 1, 2, 3, 4 ] ]
                            |> Query.fromHtml
                            |> Query.find [ Selector.class "klar-chart__x" ]
                in
                Expect.all
                    [ \_ -> view Locale.en |> Query.has [ Selector.text (Locale.monthShort Locale.en 5) ]
                    , \_ -> view Locale.nb |> Query.has [ Selector.text (Locale.monthShort Locale.nb 5) ]
                    , \_ -> view Locale.nb |> Query.has [ Selector.text "2026" ]
                    ]
                    ()
        ]
