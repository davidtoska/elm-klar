module SchematicTest exposing (suite)

import Api.Routes exposing (Point)
import Expect
import Test exposing (Test, describe, test)
import Ui.Schematic as Schematic


depot : Point
depot =
    { kind = "depot", seq = 0, label = "Depot", xM = 0, yM = 0 }


stop : Int -> String -> Point
stop seq kind =
    { kind = kind, seq = seq, label = "Customer " ++ String.fromInt seq, xM = seq * 1000, yM = -seq * 500 }


suite : Test
suite =
    describe "Schematic.points"
        [ test "the stops go to the series of their kind, in kilometres" <|
            \_ ->
                let
                    series =
                        Schematic.points [ depot, stop 1 "done", stop 2 "remaining", stop 3 "late", stop 4 "remaining" ]
                in
                Expect.equal series
                    { depot = [ ( 0, 0 ) ]
                    , done = [ ( 1, -0.5 ) ]
                    , remaining = [ ( 2, -1 ), ( 4, -2 ) ]
                    , late = [ ( 3, -1.5 ) ]
                    , path = [ ( 0, 0 ), ( 1, -0.5 ), ( 2, -1 ), ( 3, -1.5 ), ( 4, -2 ), ( 0, 0 ) ]
                    }
        , test "the path leaves the depot, visits the stops in sequence and returns" <|
            \_ ->
                Schematic.points [ depot, stop 2 "remaining", stop 1 "done" ]
                    |> .path
                    |> Expect.equal [ ( 0, 0 ), ( 1, -0.5 ), ( 2, -1 ), ( 0, 0 ) ]
        , test "a path of many stops is capped and keeps its end points exactly" <|
            \_ ->
                let
                    many =
                        depot :: List.map (\i -> stop i "remaining") (List.range 1 1000)

                    path =
                        (Schematic.points many).path
                in
                Expect.equal
                    ( List.length path, List.head path, List.reverse path |> List.head )
                    ( Schematic.maxPath, Just ( 0, 0 ), Just ( 0, 0 ) )
        , test "a path just under the cap is left as it is" <|
            \_ ->
                (Schematic.points (depot :: List.map (\i -> stop i "remaining") (List.range 1 20))).path
                    |> List.length
                    |> Expect.equal 22
        , test "a route without a depot point starts at the origin" <|
            \_ ->
                (Schematic.points [ stop 1 "remaining" ]).depot
                    |> Expect.equal [ ( 0, 0 ) ]
        ]
