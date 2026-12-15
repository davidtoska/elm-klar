module TimeRangeTest exposing (suite)

import Expect
import Test exposing (Test, describe, test)
import Time
import TimeRange exposing (Compare(..), Preset(..), Refresh(..))


suite : Test
suite =
    describe "TimeRange"
        [ test "the default is one hour, no comparison, refresh every 30 seconds" <|
            \_ -> TimeRange.default |> Expect.equal { preset = H1, compare = NoCompare, refresh = Every30 }
        , test "an empty address is the default" <|
            \_ -> TimeRange.fromQuery "" |> Expect.equal TimeRange.default
        , test "a preset is read from range=" <|
            \_ -> (TimeRange.fromQuery "range=7d").preset |> Expect.equal D7
        , test "a leading question mark is allowed" <|
            \_ -> (TimeRange.fromQuery "?range=6h&compare=week").compare |> Expect.equal PreviousWeek
        , test "an unknown preset falls back to the default" <|
            \_ -> (TimeRange.fromQuery "range=3y").preset |> Expect.equal H1
        , test "refresh off and one minute are read" <|
            \_ ->
                ( (TimeRange.fromQuery "refresh=off").refresh, (TimeRange.fromQuery "refresh=1m").refresh )
                    |> Expect.equal ( RefreshOff, Every60 )
        , test "every preset survives the address" <|
            \_ ->
                TimeRange.presets
                    |> List.map (\p -> (TimeRange.fromQuery (TimeRange.toQuery { preset = p, compare = PreviousDay, refresh = Every10 })).preset)
                    |> Expect.equal TimeRange.presets
        , test "compare and refresh survive the address" <|
            \_ ->
                let
                    range =
                        { preset = D30, compare = PreviousWeek, refresh = RefreshOff }
                in
                TimeRange.fromQuery (TimeRange.toQuery range) |> Expect.equal range
        , test "the default writes nothing in the address" <|
            \_ -> TimeRange.toQuery TimeRange.default |> Expect.equal ""
        , test "only what differs is written, in a fixed order" <|
            \_ -> TimeRange.toQuery { preset = D7, compare = PreviousWeek, refresh = Every30 } |> Expect.equal "range=7d&compare=week"
        , test "no chart gets more than 200 points" <|
            \_ -> TimeRange.presets |> List.map TimeRange.pointCount |> List.all (\n -> n >= 1 && n <= 200) |> Expect.equal True
        , test "the step table of the plan: points per preset" <|
            \_ -> List.map TimeRange.pointCount TimeRange.presets |> Expect.equal [ 15, 60, 180, 144, 168, 30, 90 ]
        , test "a span ends at the server's now, not the browser's" <|
            \_ ->
                let
                    frozen =
                        Time.millisToPosix 1765627200000
                in
                TimeRange.bounds frozen { preset = H6, compare = NoCompare, refresh = Every30 }
                    |> Expect.equal { since = 1765627200000 - 6 * 3600 * 1000, until = 1765627200000 }
        , test "refresh periods in milliseconds" <|
            \_ -> List.map TimeRange.refreshMillis [ RefreshOff, Every10, Every30, Every60 ] |> Expect.equal [ Nothing, Just 10000, Just 30000, Just 60000 ]
        ]
