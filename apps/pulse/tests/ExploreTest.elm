module ExploreTest exposing (suite)

import Expect
import Explore
import Klar.Rule as Rule
import Test exposing (Test, describe, test)
import TimeRange


suite : Test
suite =
    describe "Explore"
        [ test "a query and its range come back from the address" <|
            \_ ->
                let
                    query =
                        { kind = "area", metric = "requests", agg = "sum", groupBy = "team", scope = Rule.settled [ Rule.textField "tag" "Tag" identity ] (Rule.allOf [ Rule.is "tag" "a&b=c æ" ]) }

                    default =
                        TimeRange.default

                    text =
                        Explore.params (Explore.toParams query ++ TimeRange.toParams { default | compare = TimeRange.PreviousWeek })

                    read =
                        Explore.fromParams (Explore.readParams ("?" ++ text))
                in
                Expect.equal ( Explore.toParams query, TimeRange.PreviousWeek ) ( Explore.toParams read, (TimeRange.fromQuery text).compare )
        , test "an empty address is the default, and so is every code nobody knows" <|
            \_ ->
                Expect.equal [ Explore.default, Explore.default ]
                    (List.map (Explore.readParams >> Explore.fromParams) [ "", "metric=disk&agg=median&group=host&kind=pie&rule=%7Bno&%E0%A4%A" ])
        , test "one number takes all the services together" <|
            \_ ->
                let
                    query =
                        Explore.default
                in
                Expect.equal [ "none", "none", "service" ] (List.map (\k -> Explore.groupOf { query | kind = k }) [ "stat", "gauge", "line" ])
        , test "too many series: the highest means are shown, highest first" <|
            \_ ->
                List.range 1 12
                    |> List.map (\n -> { key = String.fromInt n, name = String.fromInt n, values = [ Just (toFloat n), Nothing ], compare = [] })
                    |> Explore.chosen "line"
                    |> List.map .key
                    |> Expect.equal [ "12", "11", "10", "9", "8", "7", "6", "5" ]
        , test "within the limit the server's order stays, except in a ranking" <|
            \_ ->
                let
                    some =
                        List.map (\n -> { key = String.fromInt n, name = "", values = [ Just (toFloat n) ], compare = [] }) [ 2, 3, 1 ]
                in
                Expect.equal ( [ "2", "3", "1" ], [ "3", "2", "1" ] ) ( List.map .key (Explore.chosen "bar" some), List.map .key (Explore.chosen "top" some) )
        , test "the latest value skips buckets without data, and no data is no mean" <|
            \_ ->
                Expect.equal ( Just 4, Just 3, Nothing ) ( Explore.latest [ Just 2, Just 4, Nothing ], Explore.mean [ Just 2, Nothing, Just 4 ], Explore.mean [ Nothing ] )
        ]
