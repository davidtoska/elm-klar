module BulkTest exposing (suite)

import Api.Bulk as Bulk
import Expect
import Json.Encode as E
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Api.Bulk.body"
        [ test "ticked rows are a target of ids, with the fields in set" <|
            \_ ->
                Bulk.body (Bulk.Ids [ 1, 2 ]) [ ( "priority", E.string "high" ) ] True
                    |> E.encode 0
                    |> Expect.equal "{\"target\":{\"ids\":[1,2]},\"set\":{\"priority\":\"high\"},\"dryRun\":true}"
        , test "all matching carries the list's parameters and the rows taken out" <|
            \_ ->
                Bulk.body (Bulk.Matching [ ( "project", "WEB,API" ), ( "category", "open" ) ] [ 7 ]) [ ( "category", E.string "done" ) ] False
                    |> E.encode 0
                    |> Expect.equal "{\"target\":{\"matching\":{\"project\":\"WEB,API\",\"category\":\"open\"},\"except\":[7]},\"set\":{\"category\":\"done\"},\"dryRun\":false}"
        , test "the old top-level ids and patch are not sent" <|
            \_ ->
                Bulk.body (Bulk.Ids [ 1 ]) [ ( "sprintId", E.null ) ] False
                    |> E.encode 0
                    |> (\text -> Expect.equal ( String.contains "\"patch\"" text, String.startsWith "{\"ids\"" text ) ( False, False ))
        ]
