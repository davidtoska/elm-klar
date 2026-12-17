module ChartTest exposing (suite)

{-| Klar.Chart and Klar.Stat: the category labels, the click on a category or a
slice that the keyboard reaches, the numbers of a sparkline, a missing measurement,
and the charts from a `Remote`.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Chart.Shared as Shared
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Stat as Stat
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Picked Int
    | Retry


names : Int -> List String
names n =
    List.map (\i -> "Warehouse " ++ String.fromInt i) (List.range 1 n)


values : Int -> List Float
values n =
    List.map toFloat (List.range 1 n)


ariaLabel : String -> Selector.Selector
ariaLabel text =
    Selector.attribute (Attr.attribute "aria-label" text)


suite : Test
suite =
    describe "Klar.Chart"
        [ labelTests
        , selectTests
        , sparklineTests
        , missingTests
        , rangeTests
        , scatterAndHeatmapTests
        , remoteTests
        , statTests
        ]


labelTests : Test
labelTests =
    describe "category labels"
        [ test "a horizontal bar chart names every one of 30 bars" <|
            \_ ->
                Chart.bar [ Chart.horizontal, Chart.categories (names 30) ] [ Chart.series "Late" (values 30) ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__ylabel" ]
                    |> Query.count (Expect.equal 30)
        , test "a horizontal bar chart that is too low for its rows thins them" <|
            \_ ->
                Chart.bar [ Chart.horizontal, Chart.height 140, Chart.categories (names 30) ] [ Chart.series "Late" (values 30) ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__ylabel" ]
                    |> Query.count (Expect.lessThan 30)
        , test "a line axis that does not include zero marks its floor, one that does not" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Chart.line [ Chart.categories [ "A", "B" ], Chart.yMin 50 ] [ Chart.series "S" [ 100, 120 ] ]
                            |> Query.fromHtml
                            |> Query.findAll [ Selector.class "klar-chart__axis--floor" ]
                            |> Query.count (Expect.equal 1)
                    , \_ ->
                        Chart.line [ Chart.categories [ "A", "B" ] ] [ Chart.series "S" [ 0, 120 ] ]
                            |> Query.fromHtml
                            |> Query.findAll [ Selector.class "klar-chart__axis--floor" ]
                            |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "the last category always has its label" <|
            \_ ->
                Chart.line [ Chart.categories (names 14) ] [ Chart.series "Orders" (values 14) ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__xlabel" ]
                    |> Query.keep (Selector.text "Warehouse 14")
                    |> Query.count (Expect.equal 1)
        , test "a thinned axis keeps at most 12 labels and the last, at every plot width" <|
            \_ ->
                Shared.axisSteps 40 4 12
                    |> List.map (\k -> List.length (List.filter (Shared.labelShown 40 k) (List.range 0 39)))
                    |> List.all (\count -> count <= 13)
                    |> Expect.equal True
        , test "a year of months names every month on a wide plot and every third or fewer under 360px" <|
            \_ ->
                -- 12 labels of 7 characters ("2026-01"): about 50px each
                Shared.axisSteps 12 1 7
                    |> Expect.all
                        [ List.reverse >> List.head >> Expect.equal (Just 1)
                        , List.drop 1 >> List.head >> Maybe.map (\k -> k >= 3) >> Expect.equal (Just True)
                        ]
        , test "narrow-only labels are drawn but hidden on a wide plot, the last month always shows" <|
            \_ ->
                let
                    months =
                        List.map (\m -> "2026-" ++ String.padLeft 2 '0' (String.fromInt m)) (List.range 1 12)

                    label month =
                        Query.find [ Selector.class "klar-chart__xlabel", Selector.attribute (Attr.title month) ]
                in
                Expect.all
                    [ Query.findAll [ Selector.class "klar-chart__xlabel" ] >> Query.count (Expect.equal 12)
                    , label "2026-02" >> Query.has [ Selector.class "klar-chart__xlabel--off-1" ]
                    , label "2026-12" >> Query.hasNot [ Selector.class "klar-chart__xlabel--off-0" ]
                    , label "2026-12" >> Query.hasNot [ Selector.class "klar-chart__xlabel--off-5" ]
                    ]
                    (Chart.bar [ Chart.categories months ] [ Chart.series "MRR" (values 12) ] |> Query.fromHtml)
        , test "the labels of all plot widths together stay bounded (40 categories: at most 6 x 13 spans)" <|
            \_ ->
                Chart.line [ Chart.categories (names 40) ] [ Chart.series "Orders" (values 40) ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__xlabel" ]
                    |> Query.count (Expect.atMost 78)
        , test "no category axis for no categories" <|
            \_ ->
                Shared.categoryAxis 0 1 (\_ -> "") (\_ -> "")
                    |> List.length
                    |> Expect.equal 0
        , test "value-axis ticks are grouped and use a real minus sign by default" <|
            \_ ->
                Chart.bar [ Chart.categories [ "Jan", "Feb" ] ] [ Chart.series "Net" [ -10000, 30000 ] ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__tick", Selector.text "−10,000" ]
                    |> Query.count (Expect.equal 1)
        , test "value-axis ticks follow valueFormat" <|
            \_ ->
                Chart.line [ Chart.categories [ "Jan", "Feb" ], Chart.valueFormat (\v -> "kr " ++ String.fromFloat v) ]
                    [ Chart.series "Net" [ 0, 30000 ] ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-chart__tick", Selector.text "kr 30000" ]
                    |> Query.count (Expect.equal 1)
        ]


selectTests : Test
selectTests =
    let
        barChart =
            Chart.bar [ Chart.categories [ "Oslo", "Bergen" ], Chart.onSelect Picked ] [ Chart.series "Late" [ 12, 4 ] ]
                |> Query.fromHtml
    in
    describe "onSelect"
        [ test "every category is a button named by its values" <|
            \_ ->
                barChart
                    |> Expect.all
                        [ Query.findAll [ Selector.tag "button", Selector.class "klar-chart__slot--button" ] >> Query.count (Expect.equal 2)
                        , Query.has [ Selector.tag "button", ariaLabel "Oslo. Late: 12" ]
                        ]
        , test "a click on a category sends its position" <|
            \_ ->
                barChart
                    |> Query.find [ Selector.tag "button", ariaLabel "Bergen. Late: 4" ]
                    |> Event.simulate Event.click
                    |> Event.expect (Picked 1)
        , test "a selectable plot is a group, so that the buttons in it are reachable" <|
            \_ ->
                barChart
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-chart__frame", Selector.attribute (Attr.attribute "role" "group") ]
                        , Query.hasNot [ Selector.attribute (Attr.attribute "role" "img") ]
                        ]
        , test "without onSelect the plot is a picture and has no buttons" <|
            \_ ->
                Chart.bar [ Chart.categories [ "Oslo" ] ] [ Chart.series "Late" [ 12 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ Selector.tag "button" ]
                        , Query.has [ Selector.class "klar-chart__frame", Selector.attribute (Attr.attribute "role" "img") ]
                        ]
        , test "the line chart has a button per category too" <|
            \_ ->
                Chart.line [ Chart.categories [ "Jan", "Feb", "Mar" ], Chart.onSelect Picked ] [ Chart.series "Orders" [ 3, 5, 4 ] ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "button", ariaLabel "Mar. Orders: 4" ]
                    |> Event.simulate Event.click
                    |> Event.expect (Picked 2)
        , test "a selectable donut keeps its legend buttons with hideLegend, out of sight, for the keyboard" <|
            \_ ->
                Chart.donut [ Chart.onSelect Picked, Chart.hideLegend ] [ Chart.segment "Shipped" 420, Chart.segment "Late" 30 ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-chart__legend-hidden" ]
                    |> Query.findAll [ Selector.tag "button" ]
                    |> Query.count (Expect.equal 2)
        , test "a donut with hideLegend and no onSelect has no legend" <|
            \_ ->
                Chart.donut [ Chart.hideLegend ] [ Chart.segment "Shipped" 420, Chart.segment "Late" 30 ]
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.class "klar-chart__legend" ]
        , test "a donut's legend items are the buttons, and send the position of the segment" <|
            \_ ->
                Chart.donut [ Chart.onSelect Picked ] [ Chart.segment "Empty" 0, Chart.segment "Shipped" 420, Chart.segment "Late" 30 ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "button", Selector.containing [ Selector.text "Late" ] ]
                    |> Event.simulate Event.click
                    |> Event.expect (Picked 2)
        ]


sparklineTests : Test
sparklineTests =
    describe "the numbers of a sparkline"
        [ test "an ariaLabel says what it shows, the summary what it says" <|
            \_ ->
                Chart.sparkline [ Chart.ariaLabel "Orders, last 7 days" ] [ 3, 5, 12 ]
                    |> Query.fromHtml
                    |> Query.has [ ariaLabel "Orders, last 7 days. 3 points, low 3, high 12, from 3 to 12" ]
        , test "in Norwegian" <|
            \_ ->
                Chart.sparkline [ Chart.ariaLabel "Ordrer", Chart.settings (Settings.withLocale Locale.nb Settings.default) ] [ 3, 5, 12 ]
                    |> Query.fromHtml
                    |> Query.has [ ariaLabel "Ordrer. 3 punkter, lavest 3, høyest 12, fra 3 til 12" ]
        , test "the trend of a tile reaches a screen reader with its numbers" <|
            \_ ->
                Stat.view [ Stat.label "Open orders", Stat.int 21, Stat.trend [ 12, 14, 21 ] ]
                    |> Query.fromHtml
                    |> Query.has [ ariaLabel "Open orders: trend. 3 points, low 12, high 21, from 12 to 21" ]
        , test "a sparkline takes its id" <|
            \_ ->
                Chart.sparkline [ Chart.id "spark" ] [ 1, 2 ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.id "spark" ]
        ]


missingTests : Test
missingTests =
    describe "a missing measurement is not a zero"
        [ test "a gauge of NaN shows a dash and says No value" <|
            \_ ->
                Chart.gauge [] (0 / 0)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.attribute (Attr.attribute "aria-label" "Gauge. No value") ]
                        , Query.has [ Selector.class "klar-chart__center-value", Selector.text "–" ]
                        ]
        , test "a meter of NaN has no marker" <|
            \_ ->
                Chart.meter [] (0 / 0)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.attribute (Attr.attribute "aria-label" "Meter. No value") ]
                        , Query.hasNot [ Selector.class "klar-meter__marker" ]
                        ]
        , test "aria-valuenow stays inside the range, the text says the real value" <|
            \_ ->
                Chart.gauge [ Chart.range 0 100 ] 140
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.attribute (Attr.attribute "aria-valuenow" "100") ]
                        , Query.has [ Selector.attribute (Attr.attribute "aria-valuetext" "140") ]
                        ]
        ]


remoteTests : Test
remoteTests =
    describe "charts from a Remote"
        [ test "a failed line chart shows Try again, which sends onRetry" <|
            \_ ->
                Chart.lineRemote [ Chart.onRetry Retry ] (Remote.Failed (Remote.problem Remote.server))
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "button", Selector.containing [ Selector.text "Try again" ] ]
                    |> Event.simulate Event.click
                    |> Event.expect Retry
        , test "the status element is drawn before the failure and carries the failure title after it" <|
            \_ ->
                let
                    live data =
                        Chart.lineRemote [] data |> Query.fromHtml |> Query.children [] |> Query.first
                in
                Expect.all
                    [ \_ -> live Remote.Loading |> Query.has [ Selector.attribute (Attr.attribute "role" "status"), Selector.text "Loading" ]
                    , \_ -> live (Remote.Loaded (Chart.byCategory [ "Jan" ] [ Chart.series "Orders" [ 3 ] ])) |> Query.has [ Selector.attribute (Attr.attribute "role" "status") ]
                    , \_ -> live (Remote.Failed (Remote.problem Remote.server)) |> Query.has [ Selector.attribute (Attr.attribute "role" "status"), Selector.text (Remote.title Locale.en (Remote.problem Remote.server)) ]
                    ]
                    ()
        , test "the categories travel with the series in byCategory and replace those of the attributes" <|
            \_ ->
                Chart.lineRemote [ Chart.categories [ "Elsewhere" ] ]
                    (Remote.Loaded (Chart.byCategory [ "Jan", "Feb" ] [ Chart.series "Orders" [ 3, 5 ] ]))
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Jan" ]
                        , Query.has [ Selector.text "Feb" ]
                        , Query.hasNot [ Selector.text "Elsewhere" ]
                        ]
        , test "fresh, refreshing and old data have the same elements around the chart" <|
            \_ ->
                let
                    loaded =
                        Remote.Loaded (Chart.byCategory [] [ Chart.series "a" [ 1, 2 ] ])

                    -- the same wrapper in both, inside the root of the chart
                    wrappers data =
                        Chart.lineRemote [] data
                            |> Query.fromHtml
                            |> Query.find [ Selector.tag "div", Selector.class "klar-chart-fresh" ]
                            |> Query.has [ Selector.tag "div" ]
                in
                Expect.all
                    [ \_ -> wrappers loaded
                    , \_ -> wrappers (Remote.refresh loaded)
                    ]
                    ()
        , test "an empty donut from a Remote shows the empty state" <|
            \_ ->
                Chart.donutRemote [ Chart.emptyText "No orders" ] (Remote.Loaded [])
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "No orders" ]
        , test "a loading combo chart shows the skeleton" <|
            \_ ->
                Chart.comboRemote [] Remote.Loading
                    |> Query.fromHtml
                    |> Query.has [ Selector.class "klar-skeleton" ]
        , test "a failed combo chart shows Try again, which sends onRetry" <|
            \_ ->
                Chart.comboRemote [ Chart.onRetry Retry ] (Remote.Failed (Remote.problem Remote.server))
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "button", Selector.containing [ Selector.text "Try again" ] ]
                    |> Event.simulate Event.click
                    |> Event.expect Retry
        , test "a loading scatter chart shows the skeleton" <|
            \_ ->
                Chart.scatterRemote [] Remote.Loading
                    |> Query.fromHtml
                    |> Query.has [ Selector.class "klar-skeleton" ]
        , test "a failed scatter chart shows Try again, which sends onRetry" <|
            \_ ->
                Chart.scatterRemote [ Chart.onRetry Retry ] (Remote.Failed (Remote.problem Remote.server))
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "button", Selector.containing [ Selector.text "Try again" ] ]
                    |> Event.simulate Event.click
                    |> Event.expect Retry
        , test "a loading heat map shows the skeleton" <|
            \_ ->
                Chart.heatmapRemote [] Remote.Loading
                    |> Query.fromHtml
                    |> Query.has [ Selector.class "klar-skeleton" ]
        , test "a failed heat map shows Try again, which sends onRetry" <|
            \_ ->
                Chart.heatmapRemote [ Chart.onRetry Retry ] (Remote.Failed (Remote.problem Remote.server))
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "button", Selector.containing [ Selector.text "Try again" ] ]
                    |> Event.simulate Event.click
                    |> Event.expect Retry
        , test "an empty scatter chart and heat map show the empty state" <|
            \_ ->
                Expect.all
                    [ \_ -> Chart.scatter [ Chart.emptyText "No points" ] [] |> Query.fromHtml |> Query.has [ Selector.text "No points" ]
                    , \_ -> Chart.heatmap [ Chart.emptyText "No cells" ] (Chart.grid { rows = [], columns = [], cells = [] }) |> Query.fromHtml |> Query.has [ Selector.text "No cells" ]
                    ]
                    ()
        , test "asBars and secondaryAxis do not change the line and bar charts" <|
            \_ ->
                let
                    changed =
                        [ Chart.series "Revenue" [ 1, 2, 3 ] |> Chart.asBars
                        , Chart.series "Margin" [ 4, 5, 6 ] |> Chart.secondaryAxis |> Chart.asLine
                        ]

                    plain =
                        [ Chart.series "Revenue" [ 1, 2, 3 ]
                        , Chart.series "Margin" [ 4, 5, 6 ]
                        ]

                    attributes =
                        [ Chart.categories [ "a", "b", "c" ], Chart.secondaryUnit "%" ]

                    -- the same expectations hold for the plain and the changed series
                    sameChart kind mark markCount list =
                        Expect.all
                            [ \html ->
                                html
                                    |> Query.findAll [ Selector.class mark ]
                                    |> Query.count (Expect.equal markCount)
                            , \html -> Query.has [ ariaLabel (kind ++ ". 2 series, 3 points") ] html
                            , \html ->
                                html
                                    |> Query.findAll [ Selector.tag "td" ]
                                    |> Query.count (Expect.equal 6)
                            ]
                            (Query.fromHtml list)
                in
                Expect.all
                    [ \_ -> sameChart "Line chart" "klar-chart__line" 2 (Chart.line attributes plain)
                    , \_ -> sameChart "Line chart" "klar-chart__line" 2 (Chart.line attributes changed)
                    , \_ -> sameChart "Bar chart" "klar-chart__bar" 6 (Chart.bar attributes plain)
                    , \_ -> sameChart "Bar chart" "klar-chart__bar" 6 (Chart.bar attributes changed)
                    ]
                    ()
        ]


rangeTests : Test
rangeTests =
    describe "range defaults"
        [ test "a gauge without range is 0 to 100" <|
            \_ ->
                Chart.gauge [] 140
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.attribute (Attr.attribute "aria-valuemin" "0") ]
                        , Query.has [ Selector.attribute (Attr.attribute "aria-valuemax" "100") ]
                        , Query.has [ Selector.attribute (Attr.attribute "aria-valuenow" "100") ]
                        , Query.has [ Selector.attribute (Attr.attribute "aria-valuetext" "140") ]
                        ]
        , test "a meter without range is 0 to 100, and one number of a range keeps the other default" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Chart.meter [] 50
                            |> Query.fromHtml
                            |> Query.has [ Selector.attribute (Attr.attribute "aria-valuemax" "100") ]
                    , \_ ->
                        Chart.meter [ Chart.range (0 / 0) 200 ] 50
                            |> Query.fromHtml
                            |> Expect.all
                                [ Query.has [ Selector.attribute (Attr.attribute "aria-valuemin" "0") ]
                                , Query.has [ Selector.attribute (Attr.attribute "aria-valuemax" "200") ]
                                ]
                    ]
                    ()
        ]


scatterAndHeatmapTests : Test
scatterAndHeatmapTests =
    describe "scatter and heat map"
        [ test "the heat map says its size in rows and columns" <|
            \_ ->
                Chart.heatmap [ Chart.title "Orders" ]
                    (Chart.grid { rows = [ "Mon", "Tue" ], columns = [ "a", "b", "c" ], cells = [ [ Just 1, Just 2, Just 3 ], [ Just 4, Just 5, Just 6 ] ] })
                    |> Query.fromHtml
                    |> Query.has [ ariaLabel "Heat map. Orders. 2 rows, 3 columns" ]
        , test "the heat map says its size in Norwegian" <|
            \_ ->
                Chart.heatmap [ Chart.title "Ordrer", Chart.settings (Settings.withLocale Locale.nb Settings.default) ]
                    (Chart.grid { rows = [ "Man", "Tir" ], columns = [ "a", "b", "c" ], cells = [ [ Just 1, Just 2, Just 3 ], [ Just 4, Just 5, Just 6 ] ] })
                    |> Query.fromHtml
                    |> Query.has [ ariaLabel "Varmekart. Ordrer. 2 rader, 3 kolonner" ]
        , test "a short row of the heat map is padded with gaps in the table" <|
            \_ ->
                Chart.heatmap []
                    (Chart.grid { rows = [ "Mon", "Tue" ], columns = [ "a", "b", "c" ], cells = [ [ Just 1 ], [ Just 4, Just 5, Just 6, Just 7 ] ] })
                    |> Query.fromHtml
                    |> Expect.all
                        [ \html ->
                            html
                                |> Query.findAll [ Selector.tag "td" ]
                                |> Query.count (Expect.equal 6)
                        , \html ->
                            html
                                |> Query.findAll [ Selector.tag "td", Selector.text "No value" ]
                                |> Query.count (Expect.equal 2)
                        ]
        , test "the scatter table says Label, and x has no unit" <|
            \_ ->
                Chart.scatter [ Chart.unit "kr" ]
                    [ Chart.pointSeries "Warehouses" [ Chart.point 12.5 340 |> Chart.pointLabel "Oslo" |> Chart.pointSize 58 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.tag "th", Selector.text "Label" ]
                        , Query.has [ Selector.tag "td", Selector.text "12.5" ]
                        , Query.hasNot [ Selector.tag "td", Selector.text "12.5\u{00A0}kr" ]
                        , Query.has [ Selector.tag "td", Selector.text "58" ]
                        ]
        ]


statTests : Test
statTests =
    describe "Klar.Stat"
        [ test "a tile without a number shows a dash and says No data" <|
            \_ ->
                Stat.view [ Stat.label "Open orders" ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-stat__value--missing", Selector.text "–" ]
                        , Query.has [ Selector.class "klar-sr-only", Selector.text "No data" ]
                        ]
        , test "abbreviated shortens a large number" <|
            \_ ->
                Stat.view [ Stat.abbreviated 4200000 ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "4.2M" ]
        , test "a lower-is-better rise is red, with the hidden word increase" <|
            \_ ->
                Stat.view [ Stat.int 5, Stat.delta 3, Stat.lowerIsBetter ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-stat__delta--danger" ]
                        , Query.has [ Selector.text ", increase" ]
                        ]
        , test "a change below 0.05 is unchanged and neutral" <|
            \_ ->
                Stat.view [ Stat.int 5, Stat.delta 0.04 ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-stat__delta--neutral" ]
                        , Query.has [ Selector.text ", unchanged" ]
                        ]
        , test "a fall is written with a true minus sign" <|
            \_ ->
                Stat.view [ Stat.int 5, Stat.delta -8 ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "−8%" ]
        , test "deltaBy is a difference in the tile's units, with its direction" <|
            \_ ->
                Stat.view [ Stat.int 112, Stat.deltaBy 12 ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "+12" ]
                        , Query.hasNot [ Selector.text "+12%" ]
                        , Query.has [ Selector.class "klar-stat__delta--success" ]
                        ]
        , test "deltaBy on a tile with decimals keeps them, so a small change is not a dash" <|
            \_ ->
                Stat.view [ Stat.decimal 2 0.12, Stat.deltaBy 0.03 ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "+0.03" ]
                        , Query.has [ Selector.class "klar-stat__delta--success" ]
                        ]
        , test "deltaBy on an abbreviated tile is abbreviated like the value" <|
            \_ ->
                Stat.view [ Stat.abbreviated 4200000, Stat.deltaBy -1500000 ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "−1.5M" ]
        , test "deltaBy on a whole number that rounds to zero is unchanged" <|
            \_ ->
                Stat.view [ Stat.int 112, Stat.deltaBy 0.4 ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.text ", unchanged" ]
        , test "a tile has one live region in every state, and a failure is said in it" <|
            \_ ->
                let
                    regions data =
                        Stat.view [ Stat.label "Orders", Stat.remote data (\n -> [ Stat.int n ]) ]
                            |> Query.fromHtml
                            |> Query.findAll [ Selector.class "klar-sr-only", Selector.attribute (Attr.attribute "role" "status") ]
                in
                Expect.all
                    [ \_ -> regions Remote.Loading |> Query.count (Expect.equal 1)
                    , \_ -> regions (Remote.Loaded 4) |> Query.count (Expect.equal 1)
                    , \_ -> regions (Remote.Failed (Remote.problem Remote.server)) |> Query.count (Expect.equal 1)
                    , \_ -> regions (Remote.Failed (Remote.problem Remote.server)) |> Query.first |> Query.has [ Selector.text (Remote.title Locale.en (Remote.problem Remote.server)) ]
                    ]
                    ()
        , test "deltaPoints is in percentage points" <|
            \_ ->
                Stat.view [ Stat.decimal 1 3.5, Stat.deltaPoints -0.3 ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "−0.3\u{00A0}pp" ]
                        , Query.has [ Selector.text ", decrease" ]
                        ]
        , test "and in Norwegian" <|
            \_ ->
                Stat.view [ Stat.decimal 1 3.5, Stat.deltaPoints 0.3, Stat.settings (Settings.withLocale Locale.nb Settings.default) ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "+0,3\u{00A0}p.p." ]
        , test "the last of delta, deltaBy and deltaPoints wins" <|
            \_ ->
                Stat.view [ Stat.int 5, Stat.deltaPoints 2, Stat.delta 4 ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "+4%" ]
        ]
