module GoalTest exposing (suite)

import Api.Goal as Goal
import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Klar.Remote as Remote
import Page.Goals as Goals
import Refused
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
        , test "a title that met a newer goal can be sent again, and says what the goal is now" <|
            \_ ->
                let
                    refused =
                        Refused.problem
                            { status = 409
                            , code = "conflict"
                            , fields = []
                            , current = """{"id":3,"employeeName":"Maja Lunde","title":"Theirs","description":"","status":"open","progress":40,"dueDate":"2026-07-30","version":3,"updates":[]}"""
                            }

                    said locale failure =
                        Goals.titleProblem locale failure |> (\p -> ( Remote.isRetryable p, Remote.title locale p, Remote.detail locale p ))
                in
                [ said Locale.en refused, said Locale.nb refused ]
                    |> Expect.equal
                        [ ( True, "Someone else changed this goal first: “Theirs”, 40 %, In progress. Try again to save your title.", Nothing )
                        , ( True, "Noen andre endret målet først: «Theirs», 40 %, Pågår. Prøv igjen for å lagre tittelen din.", Nothing )
                        ]
        , test "a title the server finds wrong is not sent again as it is, and says what is wrong with it" <|
            \_ ->
                Goals.titleProblem Locale.en (Refused.problem { status = 422, code = "validation", fields = [ ( "title", "The title is 1 to 120 characters." ) ], current = "" })
                    |> (\p -> ( Remote.isRetryable p, Remote.detail Locale.en p ))
                    |> Expect.equal ( False, Just "The title is 1 to 120 characters." )
        ]
