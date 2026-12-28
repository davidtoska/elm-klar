module ApiTest exposing (suite)

import Api
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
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
        , describe "settle"
            [ test "the end of the session keeps what is shown and is told apart, a wrong password is an ordinary failure" <|
                \_ ->
                    [ """{"code":"unauthorized"}""", """{"code":"badCredentials"}""" ]
                        |> List.map
                            (\body ->
                                (KlarApi.get "/api/x" D.int).read (KlarApi.Answered 401 body)
                                    |> Api.settle (Remote.Loaded 1)
                                    |> Tuple.mapFirst Remote.isFailed
                            )
                        |> Expect.equal [ ( False, True ), ( Remote.isFailed (Remote.settle (Remote.Loaded 1) (Err (Remote.problem Remote.unauthorized))), False ) ]
            ]
        , describe "moment"
            [ test "a moment is Unix milliseconds" <|
                \_ -> Expect.equal (Ok 1800000000000) (D.decodeValue (D.map Time.posixToMillis Api.moment) (E.int 1800000000000))
            , test "and writes back the same number" <|
                \_ -> Expect.equal (E.encode 0 (E.int 5)) (E.encode 0 (Api.encodeMoment (Time.millisToPosix 5)))
            ]
        ]
