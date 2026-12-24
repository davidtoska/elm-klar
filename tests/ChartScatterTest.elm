module ChartScatterTest exposing (suite)

{-| The scatter and bubble chart: where the points are, how big they are, which
number a click sends, the empty state, the legend and the Norwegian tips.
-}

import Expect exposing (Expectation)
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Chart.Scatter as Scatter
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Picked Int


fixedAxes : List (Chart.Attribute msg)
fixedAxes =
    [ Chart.xMin 0, Chart.xMax 100, Chart.yMin 0, Chart.yMax 100 ]


styleIs : String -> Selector.Selector
styleIs text =
    Selector.attribute (Attr.attribute "style" text)


dots : Query.Single msg -> Query.Multiple msg
dots =
    Query.findAll [ Selector.class "klar-chart__dot" ]


hasDot : String -> Query.Single msg -> Expectation
hasDot style =
    Query.findAll [ Selector.class "klar-chart__dot", styleIs style ] >> Query.count (Expect.equal 1)


suite : Test
suite =
    describe "Klar.Chart.scatter"
        [ positionTests
        , sizeTests
        , selectTests
        , stateTests
        , legendTests
        , textTests
        ]


positionTests : Test
positionTests =
    describe "positions"
        [ test "a point at the maximum of both axes is at 100% from the left and 0% from the top" <|
            \_ ->
                Chart.scatter fixedAxes [ Chart.pointSeries "A" [ Chart.point 100 100 ] ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-chart__dot" ]
                    |> Query.has [ styleIs "left:100%;top:0%" ]
        , test "the minimum is at the lower left and the middle in the middle" <|
            \_ ->
                Chart.scatter fixedAxes [ Chart.pointSeries "A" [ Chart.point 0 0, Chart.point 50 25 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ hasDot "left:0%;top:100%"
                        , hasDot "left:50%;top:75%"
                        ]
        , test "xMax moves a point along the horizontal axis" <|
            \_ ->
                Chart.scatter [ Chart.xMin 0, Chart.xMax 200, Chart.yMin 0, Chart.yMax 100 ] [ Chart.pointSeries "A" [ Chart.point 50 50 ] ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-chart__dot" ]
                    |> Query.has [ styleIs "left:25%;top:50%" ]
        , test "xMin moves a point along the horizontal axis" <|
            \_ ->
                Chart.scatter [ Chart.xMin 40, Chart.xMax 140, Chart.yMin 0, Chart.yMax 100 ] [ Chart.pointSeries "A" [ Chart.point 90 50 ] ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-chart__dot" ]
                    |> Query.has [ styleIs "left:50%;top:50%" ]
        , test "both axes get tick labels and the axis titles are drawn" <|
            \_ ->
                Chart.scatter (Chart.xAxisLabel "Distance" :: Chart.yAxisLabel "Orders" :: fixedAxes)
                    [ Chart.pointSeries "A" [ Chart.point 100 100 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-chart__tick" ] >> Query.count (Expect.atLeast 2)
                        , Query.findAll [ Selector.class "klar-chart__xlabel" ] >> Query.count (Expect.atLeast 2)
                        , Query.has [ Selector.text "Distance" ]
                        , Query.has [ Selector.text "Orders" ]
                        ]
        ]


sizeTests : Test
sizeTests =
    describe "sizes"
        [ test "the largest bubble is 28 pixels and the diameter follows the square root of the size" <|
            \_ ->
                Chart.scatter fixedAxes
                    [ Chart.pointSeries "A"
                        [ Chart.point 10 10 |> Chart.pointSize 100
                        , Chart.point 20 20 |> Chart.pointSize 25
                        ]
                    ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ hasDot "left:10%;top:90%;--klar-dot:28px"
                        , hasDot "left:20%;top:80%;--klar-dot:14px"
                        ]
        , test "points without a size have no diameter of their own (the dot is 8 pixels in CSS)" <|
            \_ ->
                Chart.scatter fixedAxes [ Chart.pointSeries "A" [ Chart.point 10 10 ] ]
                    |> Query.fromHtml
                    |> hasDot "left:10%;top:90%"
        , test "diameter: a bigger size is a bigger bubble, between 6 and 28" <|
            \_ ->
                Expect.all
                    [ \_ -> Scatter.diameter 100 100 |> Expect.within (Expect.Absolute 0.001) 28
                    , \_ -> Scatter.diameter 100 25 |> Expect.within (Expect.Absolute 0.001) 14
                    , \_ -> Scatter.diameter 100 1 |> Expect.within (Expect.Absolute 0.001) 6
                    , \_ -> Expect.greaterThan (Scatter.diameter 100 10) (Scatter.diameter 100 40)
                    ]
                    ()
        ]


selectTests : Test
selectTests =
    describe "onSelect"
        [ test "a point that is not drawn keeps its place in the index of the next one" <|
            \_ ->
                Chart.scatter (Chart.onSelect Picked :: fixedAxes)
                    [ Chart.pointSeries "A" [ Chart.point 10 10, Chart.point (0 / 0) 5, Chart.point 30 30 ] ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.tag "button", Selector.class "klar-chart__dot" ] >> Query.count (Expect.equal 2)
                        , Query.findAll [ Selector.tag "button", Selector.class "klar-chart__dot", styleIs "left:30%;top:70%" ]
                            >> Query.first
                            >> Event.simulate Event.click
                            >> Event.expect (Picked 2)
                        ]
        , test "the index counts on across the series" <|
            \_ ->
                Chart.scatter (Chart.onSelect Picked :: fixedAxes)
                    [ Chart.pointSeries "A" [ Chart.point 10 10, Chart.point 20 20 ]
                    , Chart.pointSeries "B" [ Chart.point 30 30 ]
                    ]
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.tag "button", Selector.class "klar-chart__dot", styleIs "left:30%;top:70%" ]
                    |> Query.first
                    |> Event.simulate Event.click
                    |> Event.expect (Picked 2)
        , test "without onSelect the points are spans with a title and not buttons" <|
            \_ ->
                Chart.scatter fixedAxes [ Chart.pointSeries "A" [ Chart.point 10 10 ] ]
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.tag "button" ]
        ]


stateTests : Test
stateTests =
    describe "states"
        [ test "no points shows the empty state" <|
            \_ ->
                Chart.scatter [] []
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "No data to show" ]
                        , dots >> Query.count (Expect.equal 0)
                        ]
        , test "only points that are not numbers show the empty state" <|
            \_ ->
                Chart.scatter [] [ Chart.pointSeries "A" [ Chart.point (0 / 0) 1 ] ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "No data to show" ]
        , test "the hidden table is still there" <|
            \_ ->
                Chart.scatter [] [ Chart.pointSeries "A" [ Chart.point 1 2 ] ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.tag "table" ]
        ]


legendTests : Test
legendTests =
    describe "legend"
        [ test "two series have a legend with both names" <|
            \_ ->
                Chart.scatter fixedAxes
                    [ Chart.pointSeries "Warehouses" [ Chart.point 10 10 ]
                    , Chart.pointSeries "Shops" [ Chart.point 20 20 ]
                    ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-chart__legend" ]
                    |> Expect.all
                        [ Query.has [ Selector.text "Warehouses" ]
                        , Query.has [ Selector.text "Shops" ]
                        ]
        , test "one series has no legend" <|
            \_ ->
                Chart.scatter fixedAxes [ Chart.pointSeries "Warehouses" [ Chart.point 10 10 ] ]
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.class "klar-chart__legend" ]
        ]


textTests : Test
textTests =
    describe "texts"
        [ test "the tip is in Norwegian" <|
            \_ ->
                Chart.scatter
                    (Chart.settings (Settings.withLocale Locale.nb Settings.default)
                        :: Chart.onSelect Picked
                        :: Chart.xAxisLabel "Avstand"
                        :: Chart.yAxisLabel "Ordrer"
                        :: fixedAxes
                    )
                    [ Chart.pointSeries "Lager" [ Chart.point 12 340 |> Chart.pointLabel "Oslo" |> Chart.pointSize 5 ] ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-chart__dot" ]
                    |> Query.has [ Selector.attribute (Attr.attribute "data-tip" "Lager\nOslo\nAvstand: 12\nOrdrer: 340\nStørrelse: 5") ]
        , test "the tip is in English by default, with the default axis names" <|
            \_ ->
                Chart.scatter (Chart.onSelect Picked :: fixedAxes)
                    [ Chart.pointSeries "Stock" [ Chart.point 12 34 ] ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-chart__dot" ]
                    |> Query.has [ Selector.attribute (Attr.attribute "data-tip" "Stock\nX: 12\nY: 34") ]
        , test "the summary is in Norwegian" <|
            \_ ->
                Chart.scatter
                    (Chart.settings (Settings.withLocale Locale.nb Settings.default) :: Chart.title "Ordrer" :: fixedAxes)
                    [ Chart.pointSeries "Lager" [ Chart.point 1 1, Chart.point 2 2 ] ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Punktdiagram. Ordrer. 1 serie, 2 punkter") ]
        ]
