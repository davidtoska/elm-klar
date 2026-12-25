module ApiTest exposing (suite)

import Api exposing (Failure)
import Dict
import Expect
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Table as Table
import Test exposing (Test, describe, test)


failure : Int -> String -> List ( String, String ) -> Failure
failure status code fields =
    { status = status, code = code, message = "Message " ++ code, fields = Dict.fromList fields }


problemOf : Failure -> Submission.Error
problemOf f =
    Submission.Failed (Api.failureProblem f)


query : Table.Query
query =
    { search = "", sort = [], filters = [], page = 1, pageSize = 25 }


suite : Test
suite =
    describe "Api"
        [ describe "toSubmission"
            [ test "a 422 with fields lands on the fields" <|
                \_ ->
                    Api.toSubmission Locale.en (failure 422 "validation" [ ( "email", "Use an address." ) ])
                        |> Expect.equal (Submission.Rejected [ { field = "email", message = "Use an address." } ])
            , test "several fields keep every message" <|
                \_ ->
                    Api.toSubmission Locale.en (failure 422 "validation" [ ( "a", "A" ), ( "b", "B" ) ])
                        |> Expect.equal (Submission.Rejected [ { field = "a", message = "A" }, { field = "b", message = "B" } ])
            , test "a 422 without fields is a problem of the whole form" <|
                \_ ->
                    Api.toSubmission Locale.en (failure 422 "validation" []) |> Expect.equal (problemOf (failure 422 "validation" []))
            , test "a 409 is a problem of the whole form" <|
                \_ ->
                    Api.toSubmission Locale.en (failure 409 "conflict" []) |> Expect.equal (problemOf (failure 409 "conflict" []))
            , test "a 401 is a problem of the whole form" <|
                \_ ->
                    Api.toSubmission Locale.en (failure 401 "unauthenticated" []) |> Expect.equal (problemOf (failure 401 "unauthenticated" []))
            , test "a 403 is a problem of the whole form" <|
                \_ ->
                    Api.toSubmission Locale.en (failure 403 "forbidden" []) |> Expect.equal (problemOf (failure 403 "forbidden" []))
            , test "a 404 is a problem of the whole form" <|
                \_ ->
                    Api.toSubmission Locale.en (failure 404 "notFound" []) |> Expect.equal (problemOf (failure 404 "notFound" []))
            , test "a lost connection (status 0) is a problem of the whole form" <|
                \_ ->
                    Api.toSubmission Locale.en (failure 0 "network" []) |> Expect.equal (problemOf (failure 0 "network" []))
            , test "a 429 is a problem of the whole form" <|
                \_ ->
                    Api.toSubmission Locale.en (failure 429 "tooManyRequests" []) |> Expect.equal (problemOf (failure 429 "tooManyRequests" []))
            , test "a 500 keeps the server's message in the problem; the code is for programs and is not shown" <|
                \_ ->
                    case Api.toSubmission Locale.en (failure 500 "server" []) of
                        Submission.Failed problem ->
                            Expect.equal ( Just "Message server", Nothing ) ( Remote.detail Locale.en problem, Remote.code problem )

                        Submission.Rejected _ ->
                            Expect.fail "a 500 has no fields"
            ]
        , describe "endsSession"
            [ test "nobody is signed in" <|
                \_ -> Api.endsSession (failure 401 "unauthenticated" []) |> Expect.equal True
            , test "the access was taken away" <|
                \_ -> Api.endsSession (failure 403 "revoked" []) |> Expect.equal True
            , test "a refused command leaves the person signed in" <|
                \_ -> Api.endsSession (failure 403 "forbidden" []) |> Expect.equal False
            ]
        , describe "listUrl"
            [ test "the first page of a kind with the default sort" <|
                \_ ->
                    Api.listUrl "orders" query |> Expect.equal "orders?q=&sort=title&dir=asc&page=1&pageSize=25"
            , test "the search is escaped and the page size is the server's pageSize" <|
                \_ ->
                    Api.listUrl "customers" { query | search = "a & b", page = 2, pageSize = 50 }
                        |> Expect.equal "customers?q=a%20%26%20b&sort=title&dir=asc&page=2&pageSize=50"
            ]
        ]
