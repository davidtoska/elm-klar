module ChartScatterJoinTest exposing (suite)

{-| `Chart.joined` and `Chart.labelled`: a point series joined by a line in the order
given (a route through its stops), its order in words, and point labels in the plot.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


stops : List Chart.Point
stops =
    [ Chart.point 0 0 |> Chart.pointLabel "Depot"
    , Chart.point 10 5 |> Chart.pointLabel "Drammen"
    , Chart.point 4 10 |> Chart.pointLabel "Kongsberg"
    ]


route : Chart.PointSeries
route =
    Chart.pointSeries "Truck 1" stops


routes : Query.Single msg -> Query.Multiple msg
routes =
    Query.findAll [ Selector.class "klar-chart__route" ]


note : Query.Single msg -> Query.Single msg
note =
    Query.find [ Selector.tag "p", Selector.class "klar-sr-only" ]


labels : Query.Single msg -> Query.Multiple msg
labels =
    Query.findAll [ Selector.class "klar-chart__point-label" ]


suite : Test
suite =
    describe "Klar.Chart.joined and Klar.Chart.labelled"
        [ describe "joined"
            [ test "a joined series draws one line under its points, hidden from screen readers" <|
                \_ ->
                    Chart.scatter [] [ route |> Chart.joined ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ routes >> Query.count (Expect.equal 1)
                            , Query.find [ Selector.class "klar-chart__route" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-hidden" "true") ]
                            ]
            , test "the line goes through the points in the order given, not sorted by x" <|
                \_ ->
                    -- x from 0 to 10, y from 0 to 10: the points are at their values in percent,
                    -- y counted from the top
                    Chart.scatter [ Chart.xMin 0, Chart.xMax 10, Chart.yMin 0, Chart.yMax 10 ] [ route |> Chart.joined ]
                        |> Query.fromHtml
                        |> Query.find [ Selector.class "klar-chart__route" ]
                        |> Query.has [ Selector.attribute (Attr.attribute "style" "--klar-mask:url(\"data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 100 100' preserveAspectRatio='none'><polyline points='0,100 100,50 40,0' fill='none' stroke='black' stroke-width='2' stroke-linecap='round' stroke-linejoin='round' vector-effect='non-scaling-stroke'/></svg>\")") ]
            , test "a series that is not joined has no line" <|
                \_ ->
                    Chart.scatter [] [ route ]
                        |> Query.fromHtml
                        |> routes
                        |> Query.count (Expect.equal 0)
            , test "a joined series of one point has no line" <|
                \_ ->
                    Chart.scatter [] [ Chart.pointSeries "Truck 2" [ Chart.point 1 1 ] |> Chart.joined ]
                        |> Query.fromHtml
                        |> routes
                        |> Query.count (Expect.equal 0)
            , test "a point that is not a number is skipped: the line joins the others" <|
                \_ ->
                    Chart.scatter [] [ Chart.pointSeries "Truck 3" [ Chart.point 0 0, Chart.point (0 / 0) 4, Chart.point 2 2 ] |> Chart.joined ]
                        |> Query.fromHtml
                        |> routes
                        |> Query.count (Expect.equal 1)
            , test "only the joined series of several gets a line" <|
                \_ ->
                    Chart.scatter [] [ route |> Chart.joined, Chart.pointSeries "Warehouses" [ Chart.point 1 1, Chart.point 2 3 ] ]
                        |> Query.fromHtml
                        |> routes
                        |> Query.count (Expect.equal 1)
            , test "the trend note says the order in words" <|
                \_ ->
                    Chart.scatter [] [ route |> Chart.joined ]
                        |> Query.fromHtml
                        |> note
                        |> Query.has [ Selector.text "Truck 1: 3 points in order, from Depot to Kongsberg." ]
            , test "in Norwegian" <|
                \_ ->
                    Chart.scatter [ Chart.settings (Settings.withLocale Locale.nb Settings.default) ] [ route |> Chart.joined ]
                        |> Query.fromHtml
                        |> note
                        |> Query.has [ Selector.text "Truck 1: 3 punkter i rekkefølge, fra Depot til Kongsberg." ]
            , test "points without labels are named by their x and y" <|
                \_ ->
                    Chart.scatter [] [ Chart.pointSeries "Path" [ Chart.point 1 2, Chart.point 3 4 ] |> Chart.joined ]
                        |> Query.fromHtml
                        |> note
                        |> Query.has [ Selector.text "Path: 2 points in order, from (1, 2) to (3, 4)." ]
            , test "the keyboard tooltip of a point ends with its place in the order" <|
                \_ ->
                    Chart.scatter [] [ route |> Chart.joined ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.attribute (Attr.attribute "data-keytip" "Truck 1\nDrammen\nX: 10\nY: 5\nPoint 2 of 3") ]
                        |> Query.count (Expect.equal 1)
            ]
        , describe "labelled"
            [ test "a labelled series writes its point labels in the plot, hidden from screen readers" <|
                \_ ->
                    Chart.scatter [] [ route |> Chart.labelled ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ labels >> Query.count (Expect.equal 3)
                            , labels >> Query.first >> Query.has [ Selector.text "Depot", Selector.attribute (Attr.attribute "aria-hidden" "true") ]
                            ]
            , test "without labelled the labels are not written in the plot" <|
                \_ ->
                    Chart.scatter [] [ route ]
                        |> Query.fromHtml
                        |> labels
                        |> Query.count (Expect.equal 0)
            , test "a point without a pointLabel gets no label" <|
                \_ ->
                    Chart.scatter [] [ Chart.pointSeries "Mixed" [ Chart.point 1 1 |> Chart.pointLabel "A", Chart.point 2 2 ] |> Chart.labelled ]
                        |> Query.fromHtml
                        |> labels
                        |> Query.count (Expect.equal 1)
            , test "a route that ends where it starts writes that label once" <|
                \_ ->
                    Chart.scatter [] [ Chart.pointSeries "Loop" (stops ++ [ Chart.point 0 0 |> Chart.pointLabel "Depot" ]) |> Chart.joined |> Chart.labelled ]
                        |> Query.fromHtml
                        |> labels
                        |> Query.count (Expect.equal 3)
            , test "a label near the right edge goes left of its point" <|
                \_ ->
                    Chart.scatter [ Chart.xMin 0, Chart.xMax 10 ] [ route |> Chart.labelled ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.class "klar-chart__point-label--end" ]
                        |> Query.count (Expect.equal 1)
            ]
        ]
