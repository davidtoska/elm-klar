module ChartConfigCoreTest exposing (suite)

import Expect
import Klar.Chart.Config as Config
import Klar.Theme exposing (Tone(..))
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "chart configuration"
        [ test "unsorted threshold input chooses the first containing zone and extends the last zone" <|
            \_ ->
                let
                    config =
                        Config.configure [ Config.thresholds [ { upTo = 100, label = "", tone = Danger }, { upTo = 70, label = "", tone = Success }, { upTo = 90, label = "", tone = Warning } ] ]
                in
                Expect.equal [ Just Warning, Just Danger ] (List.map (Config.zoneToneFor config) [ 75, 150 ])
        , test "the new attributes are empty by default" <|
            \_ ->
                let
                    config =
                        Config.configure []
                in
                Expect.equal
                    ( ( config.secondaryUnit, config.secondaryYMin, config.secondaryYMax )
                    , ( config.xAxisLabel, config.yAxisLabel, ( config.xMin, config.xMax ) )
                    )
                    ( ( "", Nothing, Nothing ), ( Nothing, Nothing, ( Nothing, Nothing ) ) )
        , test "the secondary axis attributes set their fields and drop non-finite limits" <|
            \_ ->
                let
                    config =
                        Config.configure
                            [ Config.secondaryUnit "%"
                            , Config.secondaryYMin 0
                            , Config.secondaryYMax (1 / 0)
                            , Config.secondaryValueFormat (\v -> String.fromFloat v ++ "!")
                            ]
                in
                Expect.equal
                    ( config.secondaryUnit, config.secondaryYMin, config.secondaryYMax )
                    ( "%", Just 0, Nothing )
        , test "the secondary value format is kept" <|
            \_ ->
                Config.configure [ Config.secondaryValueFormat (\v -> String.fromFloat v ++ "!") ]
                    |> .secondaryValueFormat
                    |> Maybe.map (\format -> format 3)
                    |> Expect.equal (Just "3!")
        , test "the scatter attributes set their fields" <|
            \_ ->
                let
                    config =
                        Config.configure
                            [ Config.xAxisLabel "Distance"
                            , Config.yAxisLabel "Orders"
                            , Config.xMin 1
                            , Config.xMax 9
                            , Config.sizeLabel "Items"
                            , Config.xValueFormat (\v -> String.fromFloat v ++ " km")
                            ]
                in
                Expect.equal
                    ( ( config.xAxisLabel, config.yAxisLabel, config.sizeLabel )
                    , ( config.xMin, config.xMax, Maybe.map (\format -> format 2) config.xValueFormat )
                    )
                    ( ( Just "Distance", Just "Orders", Just "Items" ), ( Just 1, Just 9, Just "2 km" ) )
        , test "the range is not set by default and a non-finite end is not set" <|
            \_ ->
                let
                    config =
                        Config.configure [ Config.range (0 / 0) 50 ]
                in
                Expect.equal
                    ( ( Config.configure [] |> .rangeMin, Config.configure [] |> .rangeMax ), ( config.rangeMin, config.rangeMax ) )
                    ( ( Nothing, Nothing ), ( Nothing, Just 50 ) )
        , test "a non-finite x limit is ignored" <|
            \_ ->
                let
                    config =
                        Config.configure [ Config.xMin (0 / 0), Config.xMax (1 / 0) ]
                in
                Expect.equal ( Nothing, Nothing ) ( config.xMin, config.xMax )
        ]
