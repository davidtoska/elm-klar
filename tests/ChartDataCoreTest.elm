module ChartDataCoreTest exposing (suite)

import Expect
import Klar.Chart.Data as Data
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
        , test "withSize keeps only a positive finite size and withLabel names the point" <|
            \_ ->
                let
                    sizeOf p =
                        let
                            (Point q) =
                                p
                        in
                        q.size

                    (Point labelled) =
                        Data.point 1 2 |> Data.withLabel "Oslo"
                in
                Expect.equal
                    ( [ Nothing, Nothing, Nothing, Just 4 ]
                    , ( labelled.label, ( labelled.x, labelled.y ) )
                    )
                    ( [ sizeOf (Data.point 1 2 |> Data.withSize 0)
                      , sizeOf (Data.point 1 2 |> Data.withSize -3)
                      , sizeOf (Data.point 1 2 |> Data.withSize (0 / 0))
                      , sizeOf (Data.point 1 2 |> Data.withSize 4)
                      ]
                    , ( Just "Oslo", ( 1, 2 ) )
                    )
        , test "pointSeries drops points that are not finite and keeps slot and tone" <|
            \_ ->
                let
                    (PointSeries s) =
                        Data.pointSeries "Warehouses" [ Data.point 1 2, Data.point (0 / 0) 3, Data.point 4 (1 / 0), Data.point 5 6 ]
                            |> Data.pointSlot 2
                            |> Data.pointTone Success
                in
                Expect.equal
                    ( List.length s.points, ( s.color, s.tone ) )
                    ( 2, ( Just 2, Just Success ) )
        , test "grid keeps rows and columns and turns non-finite cells into gaps" <|
            \_ ->
                let
                    (Grid g) =
                        Data.grid { rows = [ "a" ], columns = [ "x", "y" ], cells = [ [ Just 1, Just (1 / 0) ] ] }
                in
                Expect.equal ( [ "a" ], [ "x", "y" ], [ [ Just 1, Nothing ] ] ) ( g.rows, g.columns, g.cells )
        ]
