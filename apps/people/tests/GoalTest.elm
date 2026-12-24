module GoalTest exposing (suite)

import Api.Goal as Goal
import Expect
import Json.Decode as D
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Api.Goal"
        [ test "a goal decodes with its updates, newest first as the server sends them" <|
            \_ ->
                """{"items":[{"id":3,"employeeName":"Maja Lunde","title":"T","description":"","status":"open","progress":40,"dueDate":"2026-07-30","version":2,
                    "updates":[{"id":9,"progress":40,"status":"open","note":"n","by":"Maja Lunde","at":1780000000000},{"id":8,"progress":20,"status":"open","note":"","by":"Henrik Solberg","at":1770000000000}]}]}"""
                    |> D.decodeString Goal.listDecoder
                    |> Result.map (List.map (\g -> ( g.version, List.map .progress g.updates )))
                    |> Expect.equal (Ok [ ( 2, [ 40, 20 ] ) ])
        , test "the path names the person" <|
            \_ -> Expect.equal "/api/goals?employee=20" (Goal.path 20)
        ]
