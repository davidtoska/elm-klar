module ApiTest exposing (suite)

import Api
import Dict
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Form.Submission as Submission
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Test exposing (Test, describe, test)
import Time


firstRequest : Maybe ServerList.Request
firstRequest =
    List.head (ServerList.init "t" []).requests


withRequest : (ServerList.Request -> Expect.Expectation) -> Expect.Expectation
withRequest check =
    case firstRequest of
        Just request ->
            check request

        Nothing ->
            Expect.fail "ServerList.init asks for rows"


failure : Int -> String -> List ( String, String ) -> Api.Failure
failure status code fields =
    { status = status, code = code, message = "m", fields = Dict.fromList fields, current = Nothing }


suite : Test
suite =
    describe "Api"
        [ describe "listUrl"
            [ test "an empty list asks for page 1 and writes no filter parameter" <|
                \_ ->
                    withRequest
                        (\request ->
                            Api.listUrl "/services" request
                                |> Expect.all
                                    [ Expect.equal True << String.startsWith "/services?page=1&pageSize="
                                    , Expect.equal False << String.contains "rule="
                                    , Expect.equal False << String.contains "team="
                                    ]
                        )
            , test "a rule is one rule= parameter and nothing named" <|
                \_ ->
                    withRequest
                        (\request ->
                            Api.listUrl "/services" { request | rule = Rule.allOf [ Rule.is "team" "payments" ] }
                                |> Expect.all
                                    [ Expect.equal True << String.contains "rule="
                                    , Expect.equal False << String.contains "team=payments"
                                    , Expect.equal False << String.contains "status="
                                    ]
                        )
            , test "the page follows offset and limit" <|
                \_ ->
                    withRequest
                        (\request ->
                            Api.listUrl "/services" { request | offset = 50, limit = 25 }
                                |> String.contains "page=3&pageSize=25"
                                |> Expect.equal True
                        )
            , test "sort and search are sort, dir and q" <|
                \_ ->
                    withRequest
                        (\request ->
                            let
                                query =
                                    request.query
                            in
                            Api.listUrl "/services" { request | query = { query | search = "pay ments", sort = [ ( Table.columnId "errorRate", Table.Descending ) ] } }
                                |> Expect.all
                                    [ Expect.equal True << String.contains "sort=errorRate&dir=desc"
                                    , Expect.equal True << String.contains "q=pay%20ments"
                                    ]
                        )
            ]
        , describe "toSubmission"
            [ test "422 with fields rejects each field" <|
                \_ ->
                    case Api.toSubmission (failure 422 "validation" [ ( "key", "Taken." ) ]) of
                        Submission.Rejected [ problem ] ->
                            Expect.equal ( "key", "Taken." ) ( problem.field, problem.message )

                        _ ->
                            Expect.fail "expected Rejected"
            , test "422 without fields puts the message on no field" <|
                \_ ->
                    case Api.toSubmission (failure 422 "validation" []) of
                        Submission.Rejected [ problem ] ->
                            Expect.equal "" problem.field

                        _ ->
                            Expect.fail "expected Rejected"
            , test "anything else fails the whole save" <|
                \_ ->
                    case Api.toSubmission (failure 500 "internal" []) of
                        Submission.Failed _ ->
                            Expect.pass

                        _ ->
                            Expect.fail "expected Failed"
            ]
        , describe "toProblem"
            [ test "401 is unauthorized, and the code of the server is not on the screen" <|
                \_ ->
                    let
                        problem =
                            Api.toProblem (failure 401 "unauthenticated" [])
                    in
                    Expect.equal ( Remote.unauthorized, Nothing ) ( Remote.kind problem, Remote.code problem )
            , test "0 is no network and -1 a timeout" <|
                \_ ->
                    Expect.equal ( Remote.network, Remote.timeout ) ( Remote.kind (Api.toProblem (failure 0 "network" [])), Remote.kind (Api.toProblem (failure -1 "timeout" [])) )
            ]
        , describe "endsSession"
            [ test "a 401 ends it but a wrong password does not" <|
                \_ -> Expect.equal [ True, False, False ] [ Api.endsSession (failure 401 "unauthenticated" []), Api.endsSession (failure 401 "badCredentials" []), Api.endsSession (failure 403 "forbidden" []) ]
            ]
        , describe "moment"
            [ test "a moment is Unix milliseconds" <|
                \_ -> Expect.equal (Ok 1800000000000) (D.decodeValue (D.map Time.posixToMillis Api.moment) (E.int 1800000000000))
            , test "and writes back the same number" <|
                \_ -> Expect.equal (E.encode 0 (E.int 5)) (E.encode 0 (Api.encodeMoment (Time.millisToPosix 5)))
            ]
        ]
