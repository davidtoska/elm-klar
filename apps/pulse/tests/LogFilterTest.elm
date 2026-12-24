module LogFilterTest exposing (suite)

import Api.Logs as Logs
import Expect
import Json.Decode as D
import Klar.Rule as Rule
import Page.Logs.Filter as Filter
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "the values pane and the filter"
        [ test "a value pressed twice is there and gone" <|
            \_ ->
                let
                    once =
                        Filter.toggle "service" "payments" Rule.emptyGroup
                in
                Expect.equal ( True, False )
                    ( Filter.has "service" "payments" once, Filter.has "service" "payments" (Filter.toggle "service" "payments" once) )
        , test "another value of the field takes the place of the first" <|
            \_ ->
                Filter.toggle "service" "payments" Rule.emptyGroup
                    |> Filter.toggle "service" "search"
                    |> (\r -> Expect.equal ( False, True ) ( Filter.has "service" "payments" r, Filter.has "service" "search" r ))
        , test "leaving out keeps the other fields and drops the same value kept" <|
            \_ ->
                Filter.toggle "level" "error" Rule.emptyGroup
                    |> Filter.toggle "service" "payments"
                    |> Filter.exclude "service" "payments"
                    |> (\r -> Expect.equal ( True, False ) ( Filter.has "level" "error" r, Filter.has "service" "payments" r ))
        , test "an empty filter has no value" <|
            \_ -> Expect.equal False (Filter.has "level" "error" Rule.emptyGroup)
        , test "the fields of an event leave out what it does not have" <|
            \_ ->
                """{"ts":5,"level":"warn","service":{"key":"payments"},"host":{"name":"payments-1","region":"eu","zone":"a"},"http":null,"trace":null,"message":"slow"}"""
                    |> D.decodeString D.value
                    |> Result.map (Logs.fieldsOf String.fromInt >> List.map Tuple.first)
                    |> Expect.equal (Ok [ "time", "level", "service", "host", "region", "zone", "message" ])
        ]
