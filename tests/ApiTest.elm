module ApiTest exposing (suite)

{-| Unit tests for `Klar.Api`: Problem decoding, 422 form field extraction, 409 conflict
decoding, idempotency key generation, session permissions, paged lists and query URLs.
-}

import Expect
import Json.Decode as Decode
import Klar.Api as Api
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Table as Table
import Test exposing (Test, describe, test)
import Url.Builder


suite : Test
suite =
    describe "Klar.Api"
        [ describe "problemFromStatus"
            [ test "decodes klar-go 422 Problem with code, message and fields" <|
                \_ ->
                    let
                        raw =
                            """{"code":"validation","message":"Some fields need attention.","fields":{"email":"Invalid email.","name":"Required."}}"""

                        problem =
                            Api.problemFromStatus 422 raw
                    in
                    Expect.all
                        [ \_ -> Remote.kind problem |> Expect.equal Remote.validation
                        , \_ -> Remote.code problem |> Expect.equal (Just "validation")
                        , \_ -> Remote.detail Locale.en problem |> Expect.equal (Just "Some fields need attention.")
                        , \_ ->
                            Api.fieldErrors problem
                                |> Expect.equal
                                    [ { field = "email", message = "Invalid email." }
                                    , { field = "name", message = "Required." }
                                    ]
                        , \_ ->
                            case Api.toSubmissionError problem of
                                Submission.Rejected list ->
                                    List.length list |> Expect.equal 2

                                Submission.Failed _ ->
                                    Expect.fail "expected Submission.Rejected for 422 with fields"
                        ]
                        ()
            , test "decodes klar-go 409 Conflict with current record" <|
                \_ ->
                    let
                        raw =
                            """{"code":"conflict","message":"Changed by someone else.","fields":{},"current":{"id":42,"name":"Updated","version":3}}"""

                        problem =
                            Api.problemFromStatus 409 raw

                        currentDecoder =
                            Decode.map3 (\id name version -> { id = id, name = name, version = version })
                                (Decode.field "id" Decode.int)
                                (Decode.field "name" Decode.string)
                                (Decode.field "version" Decode.int)
                    in
                    Expect.all
                        [ \_ -> Remote.kind problem |> Expect.equal Remote.conflict
                        , \_ -> Remote.code problem |> Expect.equal (Just "conflict")
                        , \_ ->
                            Api.conflictCurrent currentDecoder problem
                                |> Expect.equal (Just { id = 42, name = "Updated", version = 3 })
                        , \_ ->
                            case Api.toSubmissionError problem of
                                Submission.Failed p ->
                                    Remote.kind p |> Expect.equal Remote.conflict

                                Submission.Rejected _ ->
                                    Expect.fail "expected Submission.Failed for 409 without fields"
                        ]
                        ()
            , test "conflictCurrent returns Nothing for non-conflict statuses" <|
                \_ ->
                    let
                        problem =
                            Api.problemFromStatus 400 """{"code":"badRequest","message":"Bad","fields":{},"current":{"id":1}}"""
                    in
                    Api.conflictCurrent (Decode.field "id" Decode.int) problem
                        |> Expect.equal Nothing
            , test "maps HTTP status codes to Remote.Kind" <|
                \_ ->
                    [ ( 401, Remote.unauthorized )
                    , ( 403, Remote.forbidden )
                    , ( 404, Remote.notFound )
                    , ( 408, Remote.timeout )
                    , ( 409, Remote.conflict )
                    , ( 413, Remote.validation )
                    , ( 415, Remote.validation )
                    , ( 422, Remote.validation )
                    , ( 429, Remote.tooManyRequests )
                    , ( 500, Remote.server )
                    , ( 503, Remote.server )
                    ]
                        |> List.map (\( status, expected ) -> ( Remote.kind (Api.problemFromStatus status "{}"), expected ))
                        |> Expect.equal
                            [ ( Remote.unauthorized, Remote.unauthorized )
                            , ( Remote.forbidden, Remote.forbidden )
                            , ( Remote.notFound, Remote.notFound )
                            , ( Remote.timeout, Remote.timeout )
                            , ( Remote.conflict, Remote.conflict )
                            , ( Remote.validation, Remote.validation )
                            , ( Remote.validation, Remote.validation )
                            , ( Remote.validation, Remote.validation )
                            , ( Remote.tooManyRequests, Remote.tooManyRequests )
                            , ( Remote.server, Remote.server )
                            , ( Remote.server, Remote.server )
                            ]
            , test "problemFromStatus falls back to RFC 9457 detail/title and http status code" <|
                \_ ->
                    let
                        rfc =
                            Api.problemFromStatus 403 """{"title":"Forbidden","detail":"Scope mismatch."}"""

                        plain =
                            Api.problemFromStatus 502 "bad gateway"
                    in
                    Expect.all
                        [ \_ -> Api.isForbidden rfc |> Expect.equal True
                        , \_ -> Api.hasCode "http403" rfc |> Expect.equal True
                        , \_ -> Api.errorMessage Locale.en rfc |> Expect.equal "Scope mismatch."
                        , \_ -> Api.hasCode "http502" plain |> Expect.equal True
                        , \_ -> Remote.isRetryable plain |> Expect.equal True
                        , \_ -> Remote.isRetryable (Api.problemFromStatus 413 "{}") |> Expect.equal False
                        ]
                        ()
            ]
        , describe "Idempotency"
            [ test "generates monotone keys with normalized prefix" <|
                \_ ->
                    let
                        id0 =
                            Api.initIdempotency "sess-99"

                        ( k1, id1 ) =
                            Api.nextKey id0

                        ( k2, _ ) =
                            Api.nextKey id1
                    in
                    ( Api.keyToString k1, Api.keyToString k2 )
                        |> Expect.equal ( "sess-99-1", "sess-99-2" )
            , test "caps externally provided keys at 120 characters" <|
                \_ ->
                    String.repeat 150 "a"
                        |> Api.keyFromString
                        |> Api.keyToString
                        |> String.length
                        |> Expect.equal 120
            ]
        , describe "Session and permissions"
            [ test "decodes session and evaluates can/canAny/canAll" <|
                \_ ->
                    let
                        raw =
                            """{"name":"Ada","permissions":["order.read","order.write"]}"""
                    in
                    case Decode.decodeString (Api.sessionDecoder (Decode.field "name" Decode.string)) raw of
                        Ok sess ->
                            Expect.all
                                [ \_ -> sess.user |> Expect.equal "Ada"
                                , \_ -> Api.can "order.read" sess |> Expect.equal True
                                , \_ -> Api.can "order.delete" sess |> Expect.equal False
                                , \_ -> Api.canAny [ "order.delete", "order.write" ] sess |> Expect.equal True
                                , \_ -> Api.canAll [ "order.read", "order.write" ] sess |> Expect.equal True
                                , \_ -> Api.canAll [ "order.read", "order.delete" ] sess |> Expect.equal False
                                ]
                                ()

                        Err err ->
                            Expect.fail (Decode.errorToString err)
            ]
        , describe "Lists and paging"
            [ test "decodes klar-go Page and converts to ServerList.Answer" <|
                \_ ->
                    let
                        raw =
                            """{"items":["a","b"],"total":42,"page":2,"pageSize":25}"""
                    in
                    case Decode.decodeString (Api.pageDecoder Decode.string) raw of
                        Ok page ->
                            Expect.all
                                [ \_ -> page |> Expect.equal { items = [ "a", "b" ], total = 42, page = 2, pageSize = 25 }
                                , \_ -> Api.toServerListAnswer page |> Expect.equal { rows = [ "a", "b" ], total = Just 42 }
                                ]
                                ()

                        Err err ->
                            Expect.fail (Decode.errorToString err)
            , test "builds listUrl from Table.Query" <|
                \_ ->
                    let
                        q : Table.Query
                        q =
                            { search = "oslo"
                            , filters = []
                            , sort = [ ( Table.columnId "name", Table.Descending ) ]
                            , page = 3
                            , pageSize = 50
                            }
                    in
                    Api.listUrl "/customers" q
                        |> Expect.equal "/customers?q=oslo&sort=name&dir=desc&page=3&pageSize=50"
            , test "builds scrollUrl with offset, limit and search" <|
                \_ ->
                    Api.scrollUrl "/events" { offset = 100, limit = 50, search = "warn" }
                        |> Expect.equal "/events?offset=100&limit=50&q=warn"
            , test "withQuery appends with & when path already has ?" <|
                \_ ->
                    Api.withQuery "/invoices?archived=true" [ Url.Builder.int "page" 2, Url.Builder.string "sort" "id" ]
                        |> Expect.equal "/invoices?archived=true&page=2&sort=id"
            ]
        , describe "Changes and notifications"
            [ test "decodes changes feed batch with ChangeEvent" <|
                \_ ->
                    let
                        raw =
                            """{"items":[{"seq":7,"entity":"order","entityId":"12","action":"update","summary":"ORD-12","actor":"Ada","at":"2026-12-18T10:00:00Z"}],"cursor":19,"hasMore":true}"""
                    in
                    Decode.decodeString (Api.changesDecoder Api.changeEventDecoder) raw
                        |> Expect.equal
                            (Ok
                                { items =
                                    [ { seq = 7
                                      , entity = "order"
                                      , entityId = "12"
                                      , action = "update"
                                      , summary = "ORD-12"
                                      , actor = "Ada"
                                      , at = "2026-12-18T10:00:00Z"
                                      }
                                    ]
                                , cursor = 19
                                , hasMore = True
                                }
                            )
            , test "decodes Notifications envelope and normalizes empty readAt" <|
                \_ ->
                    let
                        raw =
                            """{"items":[{"id":5,"kind":"warning","title":"Low stock","body":"SKU-1","entity":"item","entityId":"1","readAt":"","createdAt":"2026-12-18T00:00:00Z"}],"unreadCount":3}"""
                    in
                    Decode.decodeString Api.notificationsDecoder raw
                        |> Expect.equal
                            (Ok
                                { items =
                                    [ { id = 5
                                      , kind = "warning"
                                      , title = "Low stock"
                                      , body = "SKU-1"
                                      , entity = "item"
                                      , entityId = "1"
                                      , readAt = Nothing
                                      , createdAt = "2026-12-18T00:00:00Z"
                                      }
                                    ]
                                , unreadCount = 3
                                }
                            )
            ]
        ]
