module TimeRangeTest exposing (suite)

import Expect
import Test exposing (Test, describe, test)
import Time
import TimeRange exposing (Compare(..), Preset(..), Refresh(..))


suite : Test
suite =
    describe "TimeRange"
        [ test "the default is one hour, no comparison, refresh every 30 seconds" <|
            \_ -> TimeRange.default |> Expect.equal { preset = H1, compare = NoCompare, refresh = Every30, span = Nothing }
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
                    |> List.map (\p -> (TimeRange.fromQuery (TimeRange.toQuery { preset = p, compare = PreviousDay, refresh = Every10, span = Nothing })).preset)
                    |> Expect.equal TimeRange.presets
        , test "compare and refresh survive the address" <|
            \_ ->
                let
                    range =
                        { preset = D30, compare = PreviousWeek, refresh = RefreshOff, span = Nothing }
                in
                TimeRange.fromQuery (TimeRange.toQuery range) |> Expect.equal range
        , test "the default writes nothing in the address" <|
            \_ -> TimeRange.toQuery TimeRange.default |> Expect.equal ""
        , test "only what differs is written, in a fixed order" <|
            \_ -> TimeRange.toQuery { preset = D7, compare = PreviousWeek, refresh = Every30, span = Nothing } |> Expect.equal "range=7d&compare=week"
        , test "a custom span is written as since and until and survives the address" <|
            \_ ->
                case TimeRange.custom { since = 1765620000000, until = 1765627200000 } { preset = H1, compare = PreviousDay, refresh = Every10, span = Nothing } of
                    Ok range ->
                        ( TimeRange.toQuery range, TimeRange.fromQuery (TimeRange.toQuery range) == range )
                            |> Expect.equal ( "since=1765620000000&until=1765627200000&compare=day&refresh=10s", True )

                    Err _ ->
                        Expect.fail "a two hour span is allowed"
        , test "a custom span overrides range= and is the span of the bounds" <|
            \_ ->
                let
                    range =
                        TimeRange.fromQuery "range=7d&since=1765620000000&until=1765627200000"
                in
                ( TimeRange.bounds (Time.millisToPosix 1765700000000) range, TimeRange.spanSeconds range )
                    |> Expect.equal ( { since = 1765620000000, until = 1765627200000 }, 7200 )
        , test "a span that ends before it starts, or is under a minute, is refused" <|
            \_ ->
                ( TimeRange.custom { since = 2000, until = 1000 } TimeRange.default |> Result.toMaybe
                , TimeRange.custom { since = 0, until = 59000 } TimeRange.default |> Result.toMaybe
                )
                    |> Expect.equal ( Nothing, Nothing )
        , test "a span over 90 days is refused, and one of exactly 90 days is allowed" <|
            \_ ->
                ( TimeRange.custom { since = 0, until = 90 * 86400000 + 1 } TimeRange.default |> Result.toMaybe |> Maybe.map (\_ -> True)
                , TimeRange.custom { since = 0, until = 90 * 86400000 } TimeRange.default |> Result.toMaybe |> Maybe.map (\_ -> True)
                )
                    |> Expect.equal ( Nothing, Just True )
        , test "a bad custom address falls back to the preset" <|
            \_ -> TimeRange.fromQuery "range=6h&since=5&until=1" |> Expect.equal { preset = H6, compare = NoCompare, refresh = Every30, span = Nothing }
        , test "no custom span gives a chart more than 200 points" <|
            \_ -> [ 60, 3600, 3601, 21600, 21601, 86400, 86401, 604800, 604801, 90 * 86400 ] |> List.map TimeRange.spanPoints |> List.all (\n -> n >= 1 && n <= 200) |> Expect.equal True
        , test "a click narrows one step down the ladder, centred on the point" <|
            \_ ->
                TimeRange.narrow (Time.millisToPosix 1765700000000) 1765627200000 { preset = H6, compare = NoCompare, refresh = Every30, span = Nothing }
                    |> Maybe.map (\r -> r.span)
                    |> Expect.equal (Just (Just { since = 1765627200000 - 1800000 * 1, until = 1765627200000 + 1800000 * 1 }))
        , test "narrowing is stopped by now and by the smallest preset" <|
            \_ ->
                let
                    now =
                        Time.millisToPosix 1765627200000

                    near =
                        TimeRange.narrow now 1765627200000 { preset = D7, compare = NoCompare, refresh = Every30, span = Nothing }
                in
                ( Maybe.andThen .span near |> Maybe.map .until
                , TimeRange.narrow now 1765627200000 { preset = M15, compare = NoCompare, refresh = Every30, span = Nothing }
                )
                    |> Expect.equal ( Just 1765627200000, Nothing )
        , test "narrowing twice reaches 15 minutes and stops" <|
            \_ ->
                let
                    now =
                        Time.millisToPosix 1765700000000

                    step range =
                        Maybe.andThen (TimeRange.narrow now 1765627200000) range
                in
                Just { preset = D30, compare = NoCompare, refresh = Every30, span = Nothing }
                    |> step
                    |> step
                    |> step
                    |> step
                    |> step
                    |> Maybe.map TimeRange.spanSeconds
                    |> Expect.equal (Just 900)
        , test "a narrowed range survives the address unchanged" <|
            \_ ->
                case TimeRange.narrow (Time.millisToPosix 1765700000000) 1765627200000 TimeRange.default of
                    Just range ->
                        TimeRange.fromQuery (TimeRange.toQuery range) |> Expect.equal range

                    Nothing ->
                        Expect.fail "an hour narrows to 15 minutes"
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
                TimeRange.bounds frozen { preset = H6, compare = NoCompare, refresh = Every30, span = Nothing }
                    |> Expect.equal { since = 1765627200000 - 6 * 3600 * 1000, until = 1765627200000 }
        , test "refresh periods in milliseconds" <|
            \_ -> List.map TimeRange.refreshMillis [ RefreshOff, Every10, Every30, Every60 ] |> Expect.equal [ Nothing, Just 10000, Just 30000, Just 60000 ]
        ]
