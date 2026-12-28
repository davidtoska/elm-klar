module ChartDataCoreTest exposing (suite)

import Expect
import Klar.Chart.Config as Config
import Klar.Chart.Data as Data
import Klar.Chart.Heatmap as Heatmap
import Klar.Chart.Types exposing (Grid(..), Point(..), PointSeries(..), Series(..), SeriesKind(..))
import Klar.Theme exposing (Tone(..))
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "chart data"
        [ test "series customization preserves explicit and non-finite gaps" <|
            \_ ->
                let
                    (Series series) =
                        Data.seriesMaybe "Trend" [ Just 1, Nothing, Just (1 / 0) ] |> Data.withSlot 3 |> Data.dashed
                in
                Expect.equal ( [ Just 1, Nothing, Nothing ], ( Just 3, True ) ) ( series.values, ( series.color, series.dashed ) )
        , test "a series is a line on the first axis by default" <|
            \_ ->
                let
                    (Series series) =
                        Data.series "Revenue" [ 1, 2 ]
                in
                Expect.equal ( AsLine, False ) ( series.kind, series.secondary )
        , test "asBars, asLine and secondaryAxis change only the kind and the axis" <|
            \_ ->
                let
                    (Series bars) =
                        Data.series "Revenue" [ 1, 2 ] |> Data.asBars |> Data.secondaryAxis

                    (Series again) =
                        Data.series "Revenue" [ 1, 2 ] |> Data.asBars |> Data.asLine
                in
                Expect.equal
                    ( ( bars.kind, bars.secondary, bars.values ), ( again.kind, again.secondary ) )
                    ( ( AsBars, True, [ Just 1, Just 2 ] ), ( AsLine, False ) )
        , test "pointSize keeps only a positive finite size and pointLabel names the point" <|
            \_ ->
                let
                    sizeOf p =
                        let
                            (Point q) =
                                p
                        in
                        q.size

                    (Point labelled) =
                        Data.point 1 2 |> Data.pointLabel "Oslo"
                in
                Expect.equal
                    ( [ Nothing, Nothing, Nothing, Just 4 ]
                    , ( labelled.label, ( labelled.x, labelled.y ) )
                    )
                    ( [ sizeOf (Data.point 1 2 |> Data.pointSize 0)
                      , sizeOf (Data.point 1 2 |> Data.pointSize -3)
                      , sizeOf (Data.point 1 2 |> Data.pointSize (0 / 0))
                      , sizeOf (Data.point 1 2 |> Data.pointSize 4)
                      ]
                    , ( Just "Oslo", ( 1, 2 ) )
                    )
        , test "pointSeries keeps every point, and slot and tone" <|
            \_ ->
                let
                    (PointSeries s) =
                        Data.pointSeries "Warehouses" [ Data.point 1 2, Data.point (0 / 0) 3, Data.point 4 (1 / 0), Data.point 5 6 ]
                            |> Data.pointSlot 2
                            |> Data.pointTone Success
                in
                Expect.equal
                    ( List.length s.points, ( s.color, s.tone ) )
                    ( 4, ( Just 2, Just Success ) )
        , test "a point that is not finite is not drawn but the next point keeps its index" <|
            \_ ->
                let
                    first =
                        Data.pointSeries "A" [ Data.point 1 2, Data.point (0 / 0) 3 ]

                    second =
                        Data.pointSeries "B" [ Data.point 4 (1 / 0), Data.point 5 6 ]

                    xOf n =
                        let
                            (Point p) =
                                n.point
                        in
                        p.x
                in
                Expect.equal
                    ( List.map (\n -> { index = n.index, series = n.seriesIndex, name = n.seriesName, x = xOf n }) (Data.drawablePoints [ first, second ])
                    , List.length (Data.numberedPoints [ first, second ])
                    )
                    ( [ { index = 0, series = 0, name = "A", x = 1 }, { index = 3, series = 1, name = "B", x = 5 } ], 4 )
        , test "grid keeps rows and columns and turns non-finite cells into gaps" <|
            \_ ->
                let
                    (Grid g) =
                        Data.grid { rows = [ "a" ], columns = [ "x", "y" ], cells = [ [ Just 1, Just (1 / 0) ] ] }
                in
                Expect.equal ( [ "a" ], [ "x", "y" ], [ [ Just 1, Nothing ] ] ) ( g.rows, g.columns, g.cells )
        , test "the heat map counts only the cells inside its rows and columns and takes its range from them" <|
            \_ ->
                let
                    given =
                        Data.grid
                            { rows = [ "a", "b" ]
                            , columns = [ "x", "y" ]
                            , cells = [ [ Just 2, Nothing, Just 900 ], [ Just 8 ], [ Just 1000 ] ]
                            }
                in
                Expect.equal
                    ( Heatmap.cellsInside given
                    , ( Heatmap.gridRange (Config.configure []) given
                      , Heatmap.gridRange (Config.configure [ Config.range 0 20 ]) given
                      )
                    )
                    ( [ 2, 8 ], ( ( 2, 8 ), ( 0, 20 ) ) )
        , test "a heat map range with only one end set keeps the data for the other" <|
            \_ ->
                Heatmap.gridRange (Config.configure [ Config.range (0 / 0) 5 ])
                    (Data.grid { rows = [ "a" ], columns = [ "x", "y" ], cells = [ [ Just 2, Just 8 ] ] })
                    |> Expect.equal ( 2, 5 )
        ]
