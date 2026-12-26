module ApiTest exposing (suite)

import Api exposing (Failure)
import Dict
import Expect
import Json.Encode as E
import Klar.Form.Submission as Submission
import Klar.Remote as Remote
import Test exposing (Test, describe, test)


failure : Int -> String -> List ( String, String ) -> Failure
failure status code fields =
    { status = status, code = code, message = "Message", fields = Dict.fromList fields, current = "" }


body : String -> E.Value
body name =
    E.object [ ( "name", E.string name ) ]


suite : Test
suite =
    describe "Api"
        [ describe "toSubmission"
            [ test "422 with fields is rejected per field" <|
                \_ ->
                    Expect.equal (Submission.Rejected [ { field = "email", message = "Taken" } ])
                        (Api.toSubmission (failure 422 "validation" [ ( "email", "Taken" ) ]))
            , test "422 without fields is one problem on the form" <|
                \_ ->
                    Expect.equal (Submission.Rejected [ { field = "", message = "Message" } ])
                        (Api.toSubmission (failure 422 "validation" []))
            , test "a 403 is a failed submission with the forbidden problem" <|
                \_ ->
                    case Api.toSubmission (failure 403 "forbidden" []) of
                        Submission.Failed problem ->
                            Expect.equal Remote.forbidden (Remote.kind problem)

                        _ ->
                            Expect.fail "expected Failed"
            ]
        , describe "toProblem"
            [ test "401 is unauthorized and keeps the code" <|
                \_ ->
                    let
                        problem =
                            Api.toProblem (failure 401 "unauthenticated" [])
                    in
                    Expect.equal ( Remote.unauthorized, Just "unauthenticated" ) ( Remote.kind problem, Remote.code problem )
            , test "status 0 with code timeout is a timeout" <|
                \_ ->
                    Expect.equal Remote.timeout (Remote.kind (Api.toProblem (failure 0 "timeout" [])))
            , test "a 500 is a server problem" <|
                \_ ->
                    Expect.equal Remote.server (Remote.kind (Api.toProblem (failure 500 "internal" [])))
            ]
        , describe "keyFor"
            [ test "the same body keeps its key until the server answers" <|
                \_ ->
                    let
                        ( first, writes ) =
                            Api.keyFor "seed" "employee" (body "a") Api.noWrites

                        ( again, _ ) =
                            Api.keyFor "seed" "employee" (body "a") writes
                    in
                    Expect.equal first again
            , test "another body gets a new key" <|
                \_ ->
                    let
                        ( first, writes ) =
                            Api.keyFor "seed" "employee" (body "a") Api.noWrites

                        ( second, _ ) =
                            Api.keyFor "seed" "employee" (body "b") writes
                    in
                    Expect.notEqual first second
            , test "an answer from the server settles the key" <|
                \_ ->
                    let
                        ( first, writes ) =
                            Api.keyFor "seed" "employee" (body "a") Api.noWrites

                        settled =
                            Api.settleWrite (Err (failure 422 "validation" [])) writes

                        ( second, _ ) =
                            Api.keyFor "seed" "employee" (body "a") settled
                    in
                    Expect.notEqual first second
            , test "no answer (network) keeps the key for a retry" <|
                \_ ->
                    let
                        ( _, writes ) =
                            Api.keyFor "seed" "employee" (body "a") Api.noWrites
                    in
                    Expect.equal True (Api.retryBody (Api.settleWrite (Err (failure 0 "network" [])) writes))
            ]
        ]
