module ApiTest exposing (suite)

import Api
import Api.Admin
import Api.Issues
import Copy.Admin
import Copy.Failure
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Theme as Theme
import Preferences
import Set
import Test exposing (Test, describe, test)
import Time


{-| The language and the mode of a person with these stored preferences, in an English browser, after somebody
who used the page in Norwegian and dark.
-}
lookOf : String -> Result D.Error ( String, Theme.Mode )
lookOf preferences =
    let
        browser =
            Preferences.fromBrowser (E.object [ ( "language", E.string "en-GB" ) ])

        before =
            browser |> Settings.withLocale Locale.nb |> Settings.withMode Theme.Dark
    in
    """{"user":{"id":1,"name":"Ada","email":"a@x","role":"admin"},"permissions":[],"leadOf":[],"demo":false,"today":"2026-12-15","preferences":"""
        ++ preferences
        ++ "}"
        |> D.decodeString Api.sessionDecoder
        |> Result.map (\session -> Preferences.withSession browser session before)
        |> Result.map (\settings -> ( Locale.toCode (Settings.locale settings), Settings.mode settings ))


{-| What a page gets for a refusal in the protocol of klar-go.
-}
refused : Int -> List ( String, String ) -> Remote.Problem
refused status fields =
    E.object
        [ ( "code", E.string "x" )
        , ( "message", E.string "m" )
        , ( "fields", E.object (List.map (Tuple.mapSecond E.string) fields) )
        ]
        |> E.encode 0
        |> KlarApi.Answered status
        |> problemOf


problemOf : KlarApi.Answer -> Remote.Problem
problemOf answer =
    case KlarApi.read (D.succeed ()) answer of
        Err problem ->
            problem

        Ok () ->
            Remote.problem Remote.server


{-| What a page gets for a write that was refused.
-}
refusedWrite : Int -> String -> Maybe Remote.Problem
refusedWrite status body =
    let
        ( keys, request ) =
            KlarApi.write { method = "PUT", url = "/api/x", body = Nothing } (D.succeed ()) (KlarApi.keys "test")
    in
    case Api.settle (request.read (KlarApi.Answered status body)) { keys = keys } of
        ( _, Err problem ) ->
            Just problem

        ( _, Ok () ) ->
            Nothing


{-| No answer, or one that the server did not write.
-}
unreadable : List Remote.Problem
unreadable =
    [ KlarApi.NoAnswer, KlarApi.TimedOut, KlarApi.Answered 502 "<html>bad gateway</html>" ] |> List.map problemOf


{-| What the server is asked for when the page is opened at this address.
-}
asked : List ( String, String ) -> String -> String
asked rule address =
    (ServerList.fromQueryString address (ServerList.init "issues" []).state).requests
        |> List.map (Api.Issues.requestPath rule)
        |> String.join " and "


zoneAt : Time.Zone -> Int -> Int
zoneAt zone millis =
    Time.toHour zone (Time.millisToPosix millis)


suite : Test
suite =
    describe "Api"
        [ describe "the address of the issue list"
            [ test "page, page size, sort and direction" <|
                \_ -> Expect.equal "issues?page=2&pageSize=25&sort=updated&dir=desc" (asked [] "sort=-updated&page=2&size=25")
            , test "ascending" <|
                \_ -> Expect.equal "issues?page=3&pageSize=50&sort=key&dir=asc" (asked [] "sort=key&page=3&size=50")
            , test "no sort leaves out both parameters" <|
                \_ -> Expect.equal "issues?page=2&pageSize=25" (asked [] "page=2&size=25")
            , test "a search is added and escaped" <|
                \_ -> Expect.equal "issues?page=2&pageSize=25&q=a%20b&sort=updated&dir=desc" (asked [] "search=a%20b&sort=-updated&page=2&size=25")
            , test "filters follow the paging" <|
                \_ -> Expect.equal "issues?page=2&pageSize=25&project=WEB" (asked [ ( "project", "WEB" ) ] "page=2&size=25")
            ]
        , describe "a refusal under a form"
            [ test "a 422 with fields rejects them" <|
                \_ ->
                    case KlarApi.submissionError (refused 422 [ ( "title", "Too short" ) ]) of
                        Submission.Rejected [ one ] ->
                            Expect.equal ( "title", "Too short" ) ( one.field, one.message )

                        _ ->
                            Expect.fail "expected one rejected field"
            , test "a 422 without fields has the server's sentence for the whole form" <|
                \_ ->
                    case KlarApi.submissionError (refused 422 []) of
                        Submission.Rejected [ one ] ->
                            Expect.equal ( "", "m" ) ( one.field, one.message )

                        _ ->
                            Expect.fail "expected one sentence"
            , test "a 409 that names a field stands on it too" <|
                \_ ->
                    case KlarApi.submissionError (refused 409 [ ( "key", "Taken" ) ]) of
                        Submission.Rejected [ one ] ->
                            Expect.equal ( "key", "Taken" ) ( one.field, one.message )

                        _ ->
                            Expect.fail "expected one rejected field"
            , test "a 500 is a failure of the save" <|
                \_ ->
                    case KlarApi.submissionError (refused 500 []) of
                        Submission.Failed _ ->
                            Expect.pass

                        _ ->
                            Expect.fail "expected a failure"
            ]
        , describe "a problem"
            [ test "a 401 says that the session ended" <|
                \_ -> Expect.equal True (KlarApi.sessionEnded (refused 401 []))
            , test "a 404 does not" <|
                \_ -> Expect.equal False (KlarApi.sessionEnded (refused 404 []))
            , test "the server's own words are the explanation, in the language it chose" <|
                \_ -> refused 409 [] |> Remote.detail Locale.nb |> Expect.equal (Just "m")
            , test "without an answer the component explains it in the reader's language" <|
                \_ -> problemOf KlarApi.NoAnswer |> Remote.detail Locale.nb |> Expect.equal (Remote.detail Locale.nb (Remote.problem Remote.network))
            ]
        , describe "Copy.Failure (tracker-g1-4)"
            [ test "a request without an answer of the server has a sentence in both languages" <|
                \_ ->
                    unreadable
                        |> List.concatMap (\problem -> [ Copy.Failure.message Locale.en problem, Copy.Failure.message Locale.nb problem ])
                        |> Expect.all
                            [ Set.fromList >> Set.size >> Expect.equal 6
                            , List.member "" >> Expect.equal False
                            ]
            , test "what the server says is shown as it is" <|
                \_ -> Copy.Failure.message Locale.nb (refused 409 []) |> Expect.equal "m"
            ]
        , describe "somebody else saved first"
            [ test "the page tells it in the server's whole sentence, not in the text of the field" <|
                \_ ->
                    refusedWrite 409 """{"code":"conflict","message":"Changed by another. Try again.","fields":{"version":"Changed."}}"""
                        |> Maybe.map (Copy.Failure.message Locale.en)
                        |> Expect.equal (Just "Changed by another. Try again.")
            , test "under a form it is no field of the person's" <|
                \_ ->
                    case refusedWrite 409 """{"code":"conflict","message":"Changed by another.","fields":{"version":"Changed."}}""" |> Maybe.map KlarApi.submissionError of
                        Just (Submission.Failed _) ->
                            Expect.pass

                        _ ->
                            Expect.fail "expected a failure of the save"
            ]
        , describe "a bulk edit of too many issues"
            [ test "says the whole sentence, not only their number" <|
                \_ ->
                    refusedWrite 422 """{"code":"tooMany","message":"6000 issues match; change at most 5000 at a time.","fields":{},"matches":6000}"""
                        |> Maybe.map (Copy.Failure.message Locale.en)
                        |> Expect.equal (Just "6000 issues match; change at most 5000 at a time.")
            ]
        , describe "the changes of an audit row"
            [ test "the server's own rows name the fields, the rows of klar-go list them" <|
                \_ ->
                    [ """{"changes":{"title":{"from":"A","to":"B"}}}""", """{"changes":[{"field":"title","from":"A","to":"B"}]}""" ]
                        |> List.map (D.decodeString D.value >> Result.withDefault E.null >> Api.Admin.changesOf)
                        |> Expect.equal (List.repeat 2 [ { field = "title", from = "A", to = "B" } ])
            , test "a preference is told in the words of Settings" <|
                \_ ->
                    ( Copy.Admin.changedField Locale.nb "mode", Copy.Admin.changedValue Locale.nb "mode" "dark" )
                        |> Expect.equal ( "Utseende", "Mørkt" )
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
        , describe "the settings of a session"
            [ test "who never chose has the browser's language and look, whatever the person before chose" <|
                \_ ->
                    lookOf "null"
                        |> Expect.equal (Ok ( Locale.toCode Locale.en, Theme.Light ))
            , test "who has chosen has that" <|
                \_ ->
                    lookOf """{"locale":"nb","mode":"dark"}"""
                        |> Expect.equal (Ok ( Locale.toCode Locale.nb, Theme.Dark ))
            ]
        , test "a write of the page is still the same one after a dialog was opened" <|
            \_ ->
                let
                    start =
                        Api.behind (Api.write { method = "POST", path = "sprints/1/start", body = Nothing } (D.succeed ()) (\_ -> ())) >> Tuple.first
                in
                { keys = KlarApi.keys "t", forms = KlarApi.keys "t" }
                    |> start
                    |> Api.newKeys
                    |> start
                    |> .forms
                    |> KlarApi.newKey
                    |> Tuple.second
                    |> Expect.equal "t-3"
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
                    problemOf (KlarApi.Answered 409 """{"code":"conflict","message":"m","current":{"n":5}}""")
                        |> Remote.extension "current" (D.field "n" D.int)
                        |> Expect.equal (Just 5)
            ]
        ]
