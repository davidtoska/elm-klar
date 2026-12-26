module ApiTest exposing (suite)

import Api
import Api.Paging
import Copy.Failure
import Dict
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Remote as Remote
import Set
import Test exposing (Test, describe, test)
import Time
import Url.Builder


failure : Int -> Dict.Dict String String -> Api.Failure
failure status fields =
    { status = status, code = "x", message = "m", fields = fields, details = [], body = E.null }


unanswered : String -> Api.Failure
unanswered code =
    { status =
        if code == "server" then
            502

        else
            0
    , code = code
    , message = "m"
    , fields = Dict.empty
    , details = []
    , body = E.null
    }


request : { sort : Maybe ( String, Bool ), page : Int, pageSize : Int, search : String }
request =
    { sort = Just ( "updated", False ), page = 2, pageSize = 25, search = "" }


zoneAt : Time.Zone -> Int -> Int
zoneAt zone millis =
    Time.toHour zone (Time.millisToPosix millis)


suite : Test
suite =
    describe "Api"
        [ describe "listUrl"
            [ test "sort, direction, page and page size" <|
                \_ -> Expect.equal "issues?sort=updated&dir=desc&page=2&pageSize=25" (Api.Paging.listUrl "issues" request [])
            , test "ascending" <|
                \_ -> Expect.equal "issues?sort=key&dir=asc&page=1&pageSize=50" (Api.Paging.listUrl "issues" { request | sort = Just ( "key", True ), page = 1, pageSize = 50 } [])
            , test "no sort leaves out both parameters" <|
                \_ -> Expect.equal "issues?page=2&pageSize=25" (Api.Paging.listUrl "issues" { request | sort = Nothing } [])
            , test "a search is added and escaped" <|
                \_ -> Expect.equal "issues?sort=updated&dir=desc&page=2&pageSize=25&q=a%20b" (Api.Paging.listUrl "issues" { request | search = "a b" } [])
            , test "filters follow the paging" <|
                \_ -> Expect.equal "issues?page=2&pageSize=25&project=WEB" (Api.Paging.listUrl "issues" { request | sort = Nothing } [ Url.Builder.string "project" "WEB" ])
            ]
        , describe "toSubmission"
            [ test "a 422 with fields rejects them" <|
                \_ ->
                    case Api.toSubmission (failure 422 (Dict.fromList [ ( "title", "Too short" ) ])) of
                        Submission.Rejected [ one ] ->
                            Expect.equal ( "title", "Too short" ) ( one.field, one.message )

                        _ ->
                            Expect.fail "expected one rejected field"
            , test "a 422 without fields is a failure of the save" <|
                \_ ->
                    case Api.toSubmission (failure 422 Dict.empty) of
                        Submission.Failed _ ->
                            Expect.pass

                        _ ->
                            Expect.fail "expected a failure"
            , test "a 500 is a failure of the save" <|
                \_ ->
                    case Api.toSubmission (failure 500 (Dict.fromList [ ( "title", "x" ) ])) of
                        Submission.Failed _ ->
                            Expect.pass

                        _ ->
                            Expect.fail "expected a failure"
            ]
        , describe "toProblem"
            [ test "a 401 is the unauthorized problem" <|
                \_ -> Expect.equal (Remote.kind (Api.toProblem (failure 401 Dict.empty))) (Remote.kind (Remote.problem Remote.unauthorized))
            , test "a 404 is not the unauthorized problem" <|
                \_ -> Expect.notEqual (Remote.kind (Api.toProblem (failure 404 Dict.empty))) (Remote.kind (Remote.problem Remote.unauthorized))
            , test "the server's own words are the explanation, in the language it chose" <|
                \_ -> Api.toProblem (failure 409 Dict.empty) |> Remote.detail Locale.nb |> Expect.equal (Just "m")
            , test "without an answer the component explains it in the reader's language" <|
                \_ -> Api.toProblem (unanswered "network") |> Remote.detail Locale.nb |> Expect.equal (Remote.detail Locale.nb (Remote.problem Remote.network))
            ]
        , describe "Copy.Failure (tracker-g1-4)"
            [ test "a request without an answer has a sentence in both languages, never the client's own words" <|
                \_ ->
                    [ "network", "timeout", "url", "decode", "server" ]
                        |> List.concatMap (\code -> [ Copy.Failure.message Locale.en (unanswered code), Copy.Failure.message Locale.nb (unanswered code) ])
                        |> Expect.all
                            [ Set.fromList >> Set.size >> Expect.equal 10
                            , List.member "m" >> Expect.equal False
                            ]
            , test "what the server says is shown as it is" <|
                \_ -> Copy.Failure.message Locale.nb (failure 409 Dict.empty) |> Expect.equal "m"
            ]
        , describe "sessionDecoder"
            [ test "the zone of the session has its summer time" <|
                \_ ->
                    let
                        json =
                            """{"user":{"id":1,"name":"Ada","email":"a@x","role":"admin"},"permissions":["issue.read"],"leadOf":[],"demo":true,"preferences":{},"today":"2026-12-15","zone":{"name":"Europe/Oslo","offsetMinutes":60,"changes":[{"at":1774746000000,"offsetMinutes":120},{"at":1792890000000,"offsetMinutes":60}]}}"""
                    in
                    case D.decodeString Api.sessionDecoder json of
                        Ok session ->
                            Expect.equal [ 13, 14, 13 ]
                                [ zoneAt session.zone 1767182400000 -- 2025-12-31 12:00 UTC: winter
                                , zoneAt session.zone 1782907200000 -- 2026-07-01 12:00 UTC: summer
                                , zoneAt session.zone 1798718400000 -- 2026-12-31 12:00 UTC: winter
                                ]

                        Err error ->
                            Expect.fail (D.errorToString error)
            , test "a session without a zone falls back to UTC" <|
                \_ ->
                    case D.decodeString Api.sessionDecoder """{"user":{"id":1,"name":"Ada","email":"a@x","role":"admin"},"permissions":[],"leadOf":[],"demo":false,"preferences":{},"today":"2026-12-15"}""" of
                        Ok session ->
                            Expect.equal 12 (zoneAt session.zone 1767182400000)

                        Err error ->
                            Expect.fail (D.errorToString error)
            ]
        , describe "comments, links and conflicts (S13)"
            [ test "a comment reads its reply parent, edit time and removed flag" <|
                \_ ->
                    D.decodeString Api.commentDecoder """{"id":7,"issueId":1,"authorId":2,"authorName":"Mia","body":"","bodyLinked":"","parentId":3,"createdAt":1000,"editedAt":2000,"removed":true,"version":4}"""
                        |> Result.map (\c -> { parent = c.parentId, edited = c.editedAt |> Maybe.map Time.posixToMillis, removed = c.removed, version = c.version })
                        |> Expect.equal (Ok { parent = Just 3, edited = Just 2000, removed = True, version = 4 })
            , test "a link of a hidden end has no key" <|
                \_ ->
                    D.decodeString Api.linkDecoder """{"id":1,"kind":"blocks","outgoing":false,"hidden":true,"otherId":0,"otherKey":"","otherTitle":"","otherStatus":"","otherDone":false}"""
                        |> Result.map (\k -> ( k.hidden, k.otherKey, k.outgoing ))
                        |> Expect.equal (Ok ( True, "", False ))
            , test "a conflict keeps the answer, so the page reads current without a second request" <|
                \_ ->
                    let
                        body =
                            D.decodeString D.value """{"code":"conflict","current":{"n":5}}""" |> Result.withDefault E.null
                    in
                    { status = 409, code = "conflict", message = "m", fields = Dict.empty, details = [], body = body }
                        |> Api.toProblem
                        |> Remote.extension "current" (D.field "n" D.int)
                        |> Expect.equal (Just 5)
            ]
        ]
