module ApiTest exposing (suite)

import Api
import Dict
import Expect
import Json.Decode as D
import Klar.Form.Submission as Submission
import Klar.Remote as Remote
import Test exposing (Test, describe, test)
import Time
import Url.Builder


failure : Int -> Dict.Dict String String -> Api.Failure
failure status fields =
    { status = status, code = "x", message = "m", fields = fields, details = [] }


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
                \_ -> Expect.equal "issues?sort=updated&dir=desc&page=2&pageSize=25" (Api.listUrl "issues" request [])
            , test "ascending" <|
                \_ -> Expect.equal "issues?sort=key&dir=asc&page=1&pageSize=50" (Api.listUrl "issues" { request | sort = Just ( "key", True ), page = 1, pageSize = 50 } [])
            , test "no sort leaves out both parameters" <|
                \_ -> Expect.equal "issues?page=2&pageSize=25" (Api.listUrl "issues" { request | sort = Nothing } [])
            , test "a search is added and escaped" <|
                \_ -> Expect.equal "issues?sort=updated&dir=desc&page=2&pageSize=25&q=a%20b" (Api.listUrl "issues" { request | search = "a b" } [])
            , test "filters follow the paging" <|
                \_ -> Expect.equal "issues?page=2&pageSize=25&project=WEB" (Api.listUrl "issues" { request | sort = Nothing } [ Url.Builder.string "project" "WEB" ])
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
        ]
