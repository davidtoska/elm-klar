module ApiTest exposing (suite)

import Dict
import Expect exposing (Expectation)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Api as Api
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Rule as Rule exposing (Rule)
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Set
import Test exposing (Test, describe, test)
import Time
import Url.Builder


suite : Test
suite =
    describe "Klar.Api"
        [ requestTests
        , readTests
        , keyTests
        , anewTests
        , ownWriteTests
        , problemTests
        , listTests
        , preferenceTests
        , viewTests
        , saveViewTests
        , inboxTests
        ]



-- HELPERS


readInt : Int -> String -> Result Remote.Problem Int
readInt status text =
    Api.read Decode.int (Api.Answered status text)


{-| The problem of an answer; a success gives a problem that no test expects.
-}
problemOf : Int -> String -> Remote.Problem
problemOf status text =
    case readInt status text of
        Err problem ->
            problem

        Ok _ ->
            Remote.problem Remote.unknown |> Remote.withCode "it was a success"


unreadable : Remote.Problem
unreadable =
    problemOf 200 "{}"


ready : Remote.Kind -> Maybe String
ready kind =
    Remote.detail Locale.en (Remote.problem kind)


body : List ( String, Encode.Value ) -> String
body members =
    Encode.encode 0 (Encode.object members)


codeBody : String -> String
codeBody code =
    body [ ( "code", Encode.string code ), ( "message", Encode.string "The server's text." ) ]


fieldsBody : String -> List ( String, String ) -> String
fieldsBody code fields =
    body
        [ ( "code", Encode.string code )
        , ( "message", Encode.string "Check the fields." )
        , ( "fields", Encode.object (List.map (Tuple.mapSecond Encode.string) fields) )
        ]



-- REQUESTS


requestTests : Test
requestTests =
    describe "requests"
        [ test "get has no headers and no body" <|
            \_ ->
                let
                    request =
                        Api.get "/api/orders" Decode.int
                in
                Expect.equal ( request.method, request.url, ( request.headers, request.body == Nothing ) )
                    ( "GET", "/api/orders", ( [], True ) )
        , test "query is a POST with the body and no key" <|
            \_ ->
                let
                    request =
                        Api.query "/api/session" (Encode.int 7) Decode.int
                in
                Expect.equal ( request.method, request.headers, Maybe.map (Encode.encode 0) request.body )
                    ( "POST", [], Just "7" )
        , test "a request reads its own answer" <|
            \_ ->
                (Api.get "/api/count" Decode.int).read (Api.Answered 200 "12")
                    |> Expect.equal (Ok 12)
        , test "the address can be changed with a record update" <|
            \_ ->
                let
                    request =
                        Api.get "/count" Decode.int

                    moved =
                        { request | url = "/api" ++ request.url }
                in
                Expect.equal ( moved.url, moved.read (Api.Answered 200 "1") ) ( "/api/count", Ok 1 )
        ]



-- READ


readTests : Test
readTests =
    let
        row name status text kind detail drawn =
            test name <|
                \_ ->
                    let
                        problem =
                            problemOf status text
                    in
                    Expect.equal
                        { kind = Remote.kind problem, detail = Remote.detail Locale.en problem, drawn = Remote.code problem }
                        { kind = kind, detail = detail, drawn = drawn }
    in
    describe "read"
        [ test "no answer is network, with nothing drawn beside it" <|
            \_ -> Api.read Decode.int Api.NoAnswer |> Expect.equal (Err (Remote.problem Remote.network))
        , test "a timeout is timeout" <|
            \_ -> Api.read Decode.int Api.TimedOut |> Expect.equal (Err (Remote.problem Remote.timeout))
        , test "200 and 299 are read" <|
            \_ -> Expect.equal [ readInt 200 "1", readInt 299 "2" ] [ Ok 1, Ok 2 ]
        , test "an empty body is null" <|
            \_ ->
                List.map (\text -> Api.read (Decode.succeed ()) (Api.Answered 204 text)) [ "", " \n" ]
                    |> Expect.equal [ Ok (), Ok () ]
        , test "an empty body is an error to a decoder that needs one" <|
            \_ -> readInt 204 "" |> Result.mapError Remote.code |> Expect.equal (Err (Just "decode"))
        , row "a 200 that does not decode" 200 "{\"message\":\"Hello\"}" Remote.unknown (ready Remote.unknown) (Just "decode")
        , row "a 200 that is not JSON" 200 "<html>" Remote.unknown (ready Remote.unknown) (Just "decode")
        , row "400" 400 (codeBody "badRequest") Remote.validation (Just "The server's text.") Nothing
        , row "413" 413 (codeBody "tooLarge") Remote.validation (Just "The server's text.") Nothing
        , row "415" 415 (codeBody "x") Remote.validation (Just "The server's text.") Nothing
        , row "422" 422 (codeBody "validation") Remote.validation (Just "The server's text.") Nothing
        , row "401" 401 (codeBody "noSession") Remote.unauthorized (Just "The server's text.") Nothing
        , row "403" 403 (codeBody "forbidden") Remote.forbidden (Just "The server's text.") Nothing
        , row "404" 404 (codeBody "notFound") Remote.notFound (Just "The server's text.") Nothing
        , row "409" 409 (codeBody "changed") Remote.conflict (Just "The server's text.") Nothing
        , row "429" 429 (codeBody "tooMany") Remote.tooManyRequests (Just "The server's text.") Nothing
        , row "500 draws the code of the body" 500 (codeBody "internal") Remote.server (Just "The server's text.") (Just "internal")
        , row "500 without a code draws the status" 500 "{}" Remote.server (ready Remote.server) (Just "500")
        , row "599 is the server too" 599 "" Remote.server (ready Remote.server) (Just "599")
        , row "the HTML of a proxy" 502 "<html><body>Bad gateway</body></html>" Remote.server (ready Remote.server) (Just "502")
        , row "405 is unknown, with the status" 405 (codeBody "x") Remote.unknown (Just "The server's text.") (Just "405")
        , row "a redirect that came through is unknown" 304 "" Remote.unknown (ready Remote.unknown) (Just "304")
        , row "600 is unknown" 600 "" Remote.unknown (ready Remote.unknown) (Just "600")
        , row "0 is unknown, with nothing drawn" 0 "" Remote.unknown (ready Remote.unknown) Nothing
        , row "a missing message" 404 "{\"code\":\"notFound\"}" Remote.notFound (ready Remote.notFound) Nothing
        , row "a blank message" 404 "{\"message\":\"  \"}" Remote.notFound (ready Remote.notFound) Nothing
        , row "a message that is not text" 404 "{\"message\":7}" Remote.notFound (ready Remote.notFound) Nothing
        , row "two fields: their texts, in the order of the names"
            422
            (fieldsBody "validation" [ ( "name", "Write a name." ), ( "email", "Write an email." ) ])
            Remote.validation
            (Just "Write an email. Write a name.")
            Nothing
        , row "the same text twice is said once"
            422
            (fieldsBody "validation" [ ( "from", "Choose a date." ), ( "to", "Choose a date." ) ])
            Remote.validation
            (Just "Choose a date.")
            Nothing
        , row "a field with a blank text is not said"
            422
            (fieldsBody "validation" [ ( "email", " " ), ( "name", "Write a name." ) ])
            Remote.validation
            (Just "Write a name.")
            Nothing
        , row "fields with blank texts only: the message"
            422
            (fieldsBody "validation" [ ( "name", "" ) ])
            Remote.validation
            (Just "Check the fields.")
            Nothing
        , row "no fields: the message" 422 (fieldsBody "validation" []) Remote.validation (Just "Check the fields.") Nothing
        , row "a 409 with fields: the message, which is the whole sentence"
            409
            (fieldsBody "sprintActive" [ ( "state", "Another sprint is active." ) ])
            Remote.conflict
            (Just "Check the fields.")
            Nothing
        , row "a 400 with fields: the message" 400 (fieldsBody "badRequest" [ ( "page", "7" ) ]) Remote.validation (Just "Check the fields.") Nothing
        , row "a 500 with fields: the message" 500 (fieldsBody "internal" [ ( "page", "7" ) ]) Remote.server (Just "Check the fields.") (Just "internal")
        , row "a 409 with fields and no message: the texts of the fields"
            409
            "{\"message\":\" \",\"fields\":{\"state\":\"Another sprint is active.\"}}"
            Remote.conflict
            (Just "Another sprint is active.")
            Nothing
        , row "the fields of a refused key are not said"
            422
            (fieldsBody "idempotencyKeyReused" [ ( "Idempotency-Key", "Use a new key." ) ])
            Remote.validation
            (Just "Check the fields.")
            Nothing
        , test "the ready-made text follows the language" <|
            \_ ->
                Remote.detail Locale.nb (problemOf 404 "{}")
                    |> Expect.equal (Remote.detail Locale.nb (Remote.problem Remote.notFound))
        , test "the body stays, for the record as it is now" <|
            \_ ->
                problemOf 409 "{\"code\":\"changed\",\"current\":{\"revision\":8}}"
                    |> Remote.extension "current" (Decode.field "revision" Decode.int)
                    |> Expect.equal (Just 8)
        , test "the body of a 200 that does not decode stays too" <|
            \_ ->
                problemOf 200 "{\"id\":4}"
                    |> Remote.extension "id" Decode.int
                    |> Expect.equal (Just 4)
        ]



-- KEYS


start : Api.Keys
start =
    Api.keys "visit"


{-| A write that reads an `Int`, and the key it was given.
-}
put : String -> Encode.Value -> Api.Keys -> ( Api.Keys, Api.Request (Api.Reply Int) )
put url value =
    Api.write { method = "PUT", url = url, body = Just value } Decode.int


keyOf : Api.Request a -> String
keyOf request =
    request.headers |> Dict.fromList |> Dict.get "Idempotency-Key" |> Maybe.withDefault "(none)"


{-| The key of a write, the key of the same write after an answer to the first one, and the
key of another body after that answer.
-}
keysAround : Api.Answer -> { first : String, same : String, other : String }
keysAround answer =
    let
        ( sent, request ) =
            put "/a" (Encode.int 1) start

        ( settled, _ ) =
            Api.settle (request.read answer) sent
    in
    { first = keyOf request
    , same = keyOf (Tuple.second (put "/a" (Encode.int 1) settled))
    , other = keyOf (Tuple.second (put "/a" (Encode.int 2) settled))
    }


keyTests : Test
keyTests =
    let
        kept name answer =
            test (name ++ " keeps the key; another body gets another") <|
                \_ ->
                    keysAround answer
                        |> Expect.equal { first = "visit-1", same = "visit-1", other = "visit-2" }

        freed name answer =
            test (name ++ " frees the key") <|
                \_ -> (keysAround answer).same |> Expect.equal "visit-2"
    in
    describe "writes and keys"
        [ test "write sends what it was given, with the key" <|
            \_ ->
                let
                    ( _, request ) =
                        put "/a" (Encode.int 1) start
                in
                Expect.equal
                    ( request.method, request.url, ( request.headers, Maybe.map (Encode.encode 0) request.body ) )
                    ( "PUT", "/a", ( [ ( "Idempotency-Key", "visit-1" ) ], Just "1" ) )
        , test "a write without a body sends none, and has a key" <|
            \_ ->
                let
                    ( _, request ) =
                        Api.write { method = "DELETE", url = "/a", body = Nothing } (Decode.succeed ()) start
                in
                Expect.equal ( request.body == Nothing, keyOf request ) ( True, "visit-1" )
        , test "the same write again has the same key, before any answer" <|
            \_ ->
                let
                    ( sent, first ) =
                        put "/a" (Encode.int 1) start

                    ( _, second ) =
                        put "/a" (Encode.int 1) sent
                in
                Expect.equal (keyOf first) (keyOf second)
        , test "another method to the address is another write" <|
            \_ ->
                let
                    ( sent, first ) =
                        put "/a" (Encode.int 1) start

                    ( _, second ) =
                        Api.write { method = "POST", url = "/a", body = Just (Encode.int 1) } Decode.int sent
                in
                Expect.notEqual (keyOf first) (keyOf second)
        , kept "no answer" Api.NoAnswer
        , kept "a timeout" Api.TimedOut
        , kept "a 500" (Api.Answered 500 "")
        , kept "a 200 that does not decode" (Api.Answered 200 "{}")
        , kept "a 200 that does not decode, with a code of its own" (Api.Answered 200 "{\"code\":\"alreadyDone\"}")
        , kept "a 401" (Api.Answered 401 (codeBody "noSession"))
        , kept "a 403" (Api.Answered 403 (codeBody "forbidden"))
        , kept "a 404" (Api.Answered 404 (codeBody "notFound"))
        , kept "a 409" (Api.Answered 409 (codeBody "changed"))
        , kept "a 422" (Api.Answered 422 (fieldsBody "validation" [ ( "name", "Write a name." ) ]))
        , kept "a 429" (Api.Answered 429 (codeBody "tooMany"))
        , kept "an unknown answer" (Api.Answered 0 "")
        , freed "a 200" (Api.Answered 200 "1")
        , freed "alreadyDone" (Api.Answered 409 (codeBody "alreadyDone"))
        , freed "idempotencyKeyReused" (Api.Answered 422 (codeBody "idempotencyKeyReused"))
        , test "a lost answer, then a 401, then the same write: the same key" <|
            \_ ->
                let
                    ( sent, request ) =
                        put "/a" (Encode.int 1) start

                    ( lost, _ ) =
                        Api.settle (request.read Api.NoAnswer) sent

                    ( again, second ) =
                        put "/a" (Encode.int 1) lost

                    ( signedOut, _ ) =
                        Api.settle (second.read (Api.Answered 401 (codeBody "noSession"))) again
                in
                keyOf (Tuple.second (put "/a" (Encode.int 1) signedOut)) |> Expect.equal (keyOf request)
        , test "settle gives the result, good or bad" <|
            \_ ->
                let
                    ( sent, request ) =
                        put "/a" (Encode.int 1) start

                    resultOf answer =
                        Tuple.second (Api.settle (request.read answer) sent)
                in
                Expect.equal [ resultOf (Api.Answered 200 "5"), resultOf Api.NoAnswer ]
                    [ Ok 5, Err (Remote.problem Remote.network) ]
        , test "two addresses are on their way at once, and one answer leaves the other's key" <|
            \_ ->
                let
                    ( afterA, a ) =
                        put "/a" (Encode.int 1) start

                    ( afterB, b ) =
                        put "/b" (Encode.int 1) afterA

                    ( settled, _ ) =
                        Api.settle (b.read (Api.Answered 200 "1")) afterB
                in
                Expect.equal
                    [ keyOf a, keyOf b, keyOf (Tuple.second (put "/a" (Encode.int 1) settled)) ]
                    [ "visit-1", "visit-2", "visit-1" ]
        , test "a late answer does not free the key of a newer write, and still gives its result" <|
            \_ ->
                let
                    ( afterOld, old ) =
                        put "/a" (Encode.int 1) start

                    ( afterNew, new ) =
                        put "/a" (Encode.int 2) afterOld

                    ( settled, result ) =
                        Api.settle (old.read (Api.Answered 200 "1")) afterNew
                in
                Expect.equal
                    ( keyOf new, keyOf (Tuple.second (put "/a" (Encode.int 2) settled)), result )
                    ( "visit-2", "visit-2", Ok 1 )
        , test "an answer that comes twice changes nothing the second time" <|
            \_ ->
                let
                    ( sent, request ) =
                        put "/a" (Encode.int 1) start

                    reply =
                        request.read (Api.Answered 200 "1")

                    ( once, _ ) =
                        Api.settle reply sent
                in
                Api.settle reply once |> Expect.equal ( once, Ok 1 )
        , test "A lost, B done at the same address, A again is a new write" <|
            \_ ->
                let
                    ( sentA, a ) =
                        put "/a" (Encode.int 1) start

                    ( lost, _ ) =
                        Api.settle (a.read Api.NoAnswer) sentA

                    ( sentB, b ) =
                        put "/a" (Encode.int 2) lost

                    ( done, _ ) =
                        Api.settle (b.read (Api.Answered 200 "1")) sentB
                in
                keyOf (Tuple.second (put "/a" (Encode.int 1) done)) |> Expect.equal "visit-3"
        , test "an empty seed gives the empty key, every time" <|
            \_ ->
                List.map (\seed -> keyOf (Tuple.second (put "/a" (Encode.int 1) (Api.keys seed)))) [ "", "  " ]
                    |> Expect.equal [ "", "" ]
        , test "a seed of 80 characters is used whole, one of 81 gives the empty key" <|
            \_ ->
                List.map (\length -> keyOf (Tuple.second (put "/a" (Encode.int 1) (Api.keys (String.repeat length "s"))))) [ 80, 81 ]
                    |> Expect.equal [ String.repeat 80 "s" ++ "-1", "" ]
        , test "newKey gives the empty key too without a seed" <|
            \_ -> Tuple.second (Api.newKey (Api.keys "")) |> Expect.equal ""
        , test "newKey never gives a key twice, nor one that write gave" <|
            \_ ->
                let
                    ( one, first ) =
                        Api.newKey start

                    ( two, request ) =
                        put "/a" (Encode.int 1) one

                    ( three, second ) =
                        Api.newKey two
                in
                Expect.equal
                    [ first, keyOf request, second, keyOf (Tuple.second (put "/b" (Encode.int 1) three)) ]
                    [ "visit-1", "visit-2", "visit-3", "visit-4" ]
        , test "newKeys gives keys that neither the page nor another opening has" <|
            \_ ->
                let
                    ( afterOne, first ) =
                        Api.newKeys start

                    ( afterTwo, second ) =
                        Api.newKeys afterOne

                    ( _, inner ) =
                        Api.newKeys first

                    two from =
                        let
                            ( next, one ) =
                                put "/a" (Encode.int 1) from
                        in
                        [ keyOf one, keyOf (Tuple.second (put "/a" (Encode.int 2) next)) ]
                in
                List.concatMap two [ afterTwo, first, second, inner ]
                    |> Set.fromList
                    |> Set.size
                    |> Expect.equal 8
        , test "a dialog never has the key of a page whose seed ends in a counter" <|
            \_ ->
                let
                    ( _, dialog ) =
                        Api.newKeys (Api.keys "visit")

                    first =
                        put "/a" (Encode.int 1) >> Tuple.second >> keyOf
                in
                first dialog |> Expect.notEqual (first (Api.keys ("visit" ++ "-" ++ String.fromInt 1)))
        , test "newKeys leaves a write of the page that is open alone" <|
            \_ ->
                let
                    ( sent, first ) =
                        put "/a" (Encode.int 1) start

                    ( after, forDialog ) =
                        Api.newKeys sent
                in
                ( keyOf (Tuple.second (put "/a" (Encode.int 1) after)) == keyOf first
                , keyOf (Tuple.second (put "/a" (Encode.int 1) forDialog)) == keyOf first
                )
                    |> Expect.equal ( True, False )
        , test "newKeys without a seed gives keys the server refuses" <|
            \_ -> keyOf (Tuple.second (put "/a" (Encode.int 1) (Tuple.second (Api.newKeys (Api.keys ""))))) |> Expect.equal ""
        , test "newKey leaves a write that is open alone" <|
            \_ ->
                let
                    ( sent, request ) =
                        put "/a" (Encode.int 1) start
                in
                keyOf (Tuple.second (put "/a" (Encode.int 1) (Tuple.first (Api.newKey sent))))
                    |> Expect.equal (keyOf request)
        ]



-- WRITES THAT ARE ALWAYS NEW


{-| `put`, with a new key at every press.
-}
putAnew : String -> Encode.Value -> Api.Keys -> ( Api.Keys, Api.Request (Api.Reply Int) )
putAnew url value =
    Api.writeAnew { method = "PUT", url = url, body = Just value } Decode.int


anewTests : Test
anewTests =
    describe "writeAnew and result"
        [ test "it sends what write sends" <|
            \_ ->
                let
                    shown ( _, request ) =
                        ( request.method, request.url, ( request.headers, Maybe.map (Encode.encode 0) request.body ) )
                in
                shown (putAnew "/a" (Encode.int 1) start) |> Expect.equal (shown (put "/a" (Encode.int 1) start))
        , test "a write without a body sends none, and has a key" <|
            \_ ->
                let
                    ( _, request ) =
                        Api.writeAnew { method = "POST", url = "/a", body = Nothing } (Decode.succeed ()) start
                in
                Expect.equal ( request.body == Nothing, keyOf request ) ( True, "visit-1" )
        , test "every press has a new key: before an answer, after a lost one, after a good one" <|
            \_ ->
                let
                    ( sent1, first ) =
                        putAnew "/a" (Encode.int 1) start

                    ( sent2, second ) =
                        putAnew "/a" (Encode.int 1) sent1

                    ( lost, _ ) =
                        Api.settle (second.read Api.NoAnswer) sent2

                    ( sent3, third ) =
                        putAnew "/a" (Encode.int 1) lost

                    ( done, _ ) =
                        Api.settle (third.read (Api.Answered 200 "1")) sent3

                    ( _, fourth ) =
                        putAnew "/a" (Encode.int 1) done
                in
                List.map keyOf [ first, second, third, fourth ]
                    |> Expect.equal [ "visit-1", "visit-2", "visit-3", "visit-4" ]
        , test "the late answer of the press before is read, and leaves the newer press open" <|
            \_ ->
                let
                    ( sent1, first ) =
                        putAnew "/a" (Encode.int 1) start

                    ( sent2, _ ) =
                        putAnew "/a" (Encode.int 1) sent1
                in
                Api.settle (first.read (Api.Answered 200 "7")) sent2
                    |> Expect.equal ( sent2, Ok 7 )
        , test "settling the newer press after that frees it" <|
            \_ ->
                let
                    ( sent1, first ) =
                        putAnew "/a" (Encode.int 1) start

                    ( sent2, second ) =
                        putAnew "/a" (Encode.int 1) sent1

                    ( late, _ ) =
                        Api.settle (first.read (Api.Answered 200 "1")) sent2

                    ( done, _ ) =
                        Api.settle (second.read (Api.Answered 200 "1")) late
                in
                -- a key that was still open would be given to this write
                keyOf (Tuple.second (put "/a" (Encode.int 1) done)) |> Expect.equal "visit-3"
        , test "after a write to the same address, lost: a new key, and the late answer changes nothing" <|
            \_ ->
                let
                    ( sent1, first ) =
                        put "/a" (Encode.int 1) start

                    ( sent2, second ) =
                        putAnew "/a" (Encode.int 1) sent1
                in
                Expect.equal
                    ( keyOf first, keyOf second, Tuple.first (Api.settle (first.read (Api.Answered 200 "1")) sent2) == sent2 )
                    ( "visit-1", "visit-2", True )
        , test "a write after it, while it is open, is taken for the same write" <|
            \_ ->
                let
                    ( sent, first ) =
                        putAnew "/a" (Encode.int 1) start
                in
                [ keyOf first, keyOf (Tuple.second (put "/a" (Encode.int 1) sent)), keyOf (Tuple.second (put "/a" (Encode.int 2) sent)) ]
                    |> Expect.equal [ "visit-1", "visit-1", "visit-2" ]
        , test "writes that are open at other addresses, and by other methods, keep their keys" <|
            \_ ->
                let
                    ( sentA, a ) =
                        put "/a" (Encode.int 1) start

                    ( sentB, _ ) =
                        putAnew "/b" (Encode.int 1) sentA

                    ( sentPost, _ ) =
                        Api.writeAnew { method = "POST", url = "/a", body = Just (Encode.int 1) } Decode.int sentB
                in
                keyOf (Tuple.second (put "/a" (Encode.int 1) sentPost)) |> Expect.equal (keyOf a)
        , test "an empty seed gives the empty key" <|
            \_ -> keyOf (Tuple.second (putAnew "/a" (Encode.int 1) (Api.keys ""))) |> Expect.equal ""
        , test "result is what settle gives, for good and bad answers" <|
            \_ ->
                let
                    ( sent, request ) =
                        putAnew "/a" (Encode.int 1) start

                    both answer =
                        ( Api.result (request.read answer), Tuple.second (Api.settle (request.read answer) sent) )
                in
                List.map both [ Api.Answered 200 "5", Api.NoAnswer ]
                    |> Expect.equal
                        [ ( Ok 5, Ok 5 )
                        , ( Err (Remote.problem Remote.network), Err (Remote.problem Remote.network) )
                        ]
        ]



-- THE LIBRARY'S OWN WRITES


{-| The keys of three presses that send the same: the second while the first is on its way, the
third when the answer to the second was lost.
-}
pressedThrice : (Api.Keys -> ( Api.Keys, Api.Request (Api.Reply a) )) -> List String
pressedThrice send =
    let
        ( sent1, first ) =
            send start

        ( sent2, second ) =
            send sent1

        ( lost, _ ) =
            Api.settle (second.read Api.NoAnswer) sent2
    in
    [ keyOf first, keyOf second, keyOf (Tuple.second (send lost)) ]


ownWriteTests : Test
ownWriteTests =
    let
        anew name keysOf =
            test (name ++ " is a new write at every press") <|
                \_ -> keysOf () |> Expect.equal [ "visit-1", "visit-2", "visit-3" ]
    in
    describe "the writes that set a state"
        [ anew "savePreferences" (\_ -> pressedThrice (Api.savePreferences Settings.default))
        , anew "saveViews" (\_ -> pressedThrice (Api.saveViews "orders" [ view "Mine" ]))
        , anew "markRead" (\_ -> pressedThrice (Api.markRead [ 7, 6 ]))
        , anew "dismiss" (\_ -> pressedThrice (Api.dismiss [ 7 ]))
        ]



-- PROBLEMS


problemTests : Test
problemTests =
    let
        failed name problem =
            test name <| \_ -> Api.submissionError problem |> Expect.equal (Submission.Failed problem)

        rejected name problem expected =
            test name <| \_ -> Api.submissionError problem |> Expect.equal (Submission.Rejected expected)
    in
    describe "problems"
        [ failed "a missing key is a failure" (problemOf 400 (codeBody "idempotencyKeyRequired"))
        , failed "a key used before is a failure, though it has fields"
            (problemOf 422 (fieldsBody "idempotencyKeyReused" [ ( "Idempotency-Key", "Use a new key." ) ]))
        , rejected "fields, in the order of their names"
            (problemOf 422 (fieldsBody "validation" [ ( "name", "Write a name." ), ( "email", "Write an email." ) ]))
            [ { field = "email", message = "Write an email." }, { field = "name", message = "Write a name." } ]
        , rejected "fields of a 409 as well"
            (problemOf 409 (fieldsBody "taken" [ ( "number", "The number is taken." ) ]))
            [ { field = "number", message = "The number is taken." } ]
        , failed "a record that somebody else saved first, though it has fields"
            (problemOf 409 (fieldsBody "conflict" [ ( "version", "The order changed after you opened it." ) ]))
        , failed "the code conflict, whatever the status" (problemOf 422 (fieldsBody "conflict" [ ( "version", "7" ) ]))
        , rejected "a field with a blank text is left out"
            (problemOf 422 (fieldsBody "validation" [ ( "email", "  " ), ( "name", "Write a name." ) ]))
            [ { field = "name", message = "Write a name." } ]
        , rejected "fields with blank texts only: the message, for the whole form"
            (problemOf 422 (fieldsBody "validation" [ ( "name", "" ) ]))
            [ { field = "", message = "Check the fields." } ]
        , failed "fields with blank texts only, and no message, have nothing to show"
            (problemOf 422 "{\"fields\":{\"name\":\"\"}}")
        , rejected "a validation without fields is about the whole form"
            (problemOf 422 (codeBody "validation"))
            [ { field = "", message = "The server's text." } ]
        , rejected "a 400 too"
            (problemOf 400 (codeBody "badRequest"))
            [ { field = "", message = "The server's text." } ]
        , rejected "a wrong password is about the whole form"
            (problemOf 401 (codeBody "badCredentials"))
            [ { field = "", message = "The server's text." } ]
        , failed "a validation with no text at all has nothing to show in the form" (problemOf 422 "{}")
        , failed "a session that ended" (problemOf 401 (codeBody "noSession"))
        , failed "a conflict" (problemOf 409 (codeBody "changed"))
        , failed "a failing server" (problemOf 500 (codeBody "internal"))
        , failed "no answer" (Remote.problem Remote.network)
        , failed "an answer that cannot be read, whatever its members are called"
            (problemOf 200 "{\"fields\":{\"name\":\"Fjord Foods\"},\"code\":\"SKU-1\"}")
        , test "code is the code of the body" <|
            \_ ->
                List.map Api.code [ problemOf 409 (codeBody "alreadyDone"), problemOf 502 "<html>", Remote.problem Remote.network, unreadable ]
                    |> Expect.equal [ "alreadyDone", "", "", "" ]
        , test "fields are those of the body; what is not text is left out" <|
            \_ ->
                List.map (Api.fields >> Dict.toList)
                    [ problemOf 422 "{\"fields\":{\"b\":\"B\",\"a\":\"A\",\"c\":7}}"
                    , problemOf 422 "{\"fields\":null}"
                    , problemOf 422 "{}"
                    ]
                    |> Expect.equal [ [ ( "a", "A" ), ( "b", "B" ) ], [], [] ]
        , test "a session has ended with a 401, unless the password was wrong" <|
            \_ ->
                List.map Api.sessionEnded
                    [ problemOf 401 (codeBody "noSession")
                    , problemOf 401 ""
                    , problemOf 401 (codeBody "badCredentials")
                    , problemOf 403 (codeBody "forbidden")
                    , Remote.problem Remote.network
                    ]
                    |> Expect.equal [ True, True, False, False, False ]
        ]



-- LISTS


emptyQuery : Table.Query
emptyQuery =
    { search = "", sort = [], filters = [], page = 1, pageSize = 25 }


{-| The first request of a list, with the query, the rule and the parameters given.
-}
requestWith : Table.Query -> Rule -> List ( String, String ) -> Result String ServerList.Request
requestWith query rule params =
    case (ServerList.init "orders" []).requests of
        request :: _ ->
            Ok { request | query = query, rule = rule, params = params }

        [] ->
            Err "the list asks for nothing"


orderFields : List (Rule.Field { status : String })
orderFields =
    [ Rule.choiceField "status"
        "Status"
        [ { value = "open", label = "Open" }, { value = "packed", label = "Packed" } ]
        .status
    ]


statusParam : Rule -> List Url.Builder.QueryParameter
statusParam rule =
    case Rule.valuesOf orderFields "status" rule of
        Just ((_ :: _) as values) ->
            [ Url.Builder.string "status" (String.join "," values) ]

        _ ->
            []


{-| As `statusParam`, from the documentation: a request that no row can answer is not sent.
-}
noOrder : ServerList.Request -> Bool
noOrder request =
    Rule.valuesOf orderFields "status" request.rule == Just []


listTests : Test
listTests =
    let
        sorted direction =
            { emptyQuery | sort = [ ( Table.columnId "number", direction ), ( Table.columnId "name", Table.Ascending ) ] }
    in
    describe "lists"
        [ test "an empty query has no parameters" <|
            \_ -> Api.queryParams emptyQuery |> Url.Builder.toQuery |> Expect.equal ""
        , test "the search is trimmed, and left out when it is blank" <|
            \_ ->
                List.map (\text -> Url.Builder.toQuery (Api.queryParams { emptyQuery | search = text })) [ "  fjord & co ", "   " ]
                    |> Expect.equal [ "?q=fjord%20%26%20co", "" ]
        , test "only the first sorted column goes out" <|
            \_ ->
                List.map (sorted >> Api.queryParams >> Url.Builder.toQuery) [ Table.Ascending, Table.Descending ]
                    |> Expect.equal [ "?sort=number&dir=asc", "?sort=number&dir=desc" ]
        , test "the column filters are not sent" <|
            \_ ->
                Api.queryParams { emptyQuery | filters = [ ( Table.columnId "status", Table.OneOf [ "open" ] ) ] }
                    |> Expect.equal []
        , test "a list with everything" <|
            \_ ->
                let
                    query =
                        sorted Table.Descending
                in
                requestWith { query | search = "fjord", page = 3, pageSize = 50 }
                    (Rule.allOf [ Rule.isAnyOf "status" [ "open", "packed" ] ])
                    [ ( "empty", "" ), ( "tab", "late" ) ]
                    |> Result.map (Api.listParams statusParam >> Url.Builder.toQuery)
                    |> Expect.equal (Ok "?page=3&pageSize=50&q=fjord&sort=number&dir=desc&status=open%2Cpacked&tab=late")
        , test "a filter that no row can match has no parameter, and is found before it is sent" <|
            \_ ->
                [ Rule.allOf [ Rule.is "status" "open", Rule.is "status" "packed" ]
                , Rule.allOf [ Rule.is "status" "open" ]
                , Rule.emptyGroup
                ]
                    |> List.map (\rule -> requestWith emptyQuery rule [] |> Result.map (\request -> ( statusParam request.rule |> Url.Builder.toQuery, noOrder request )))
                    |> Expect.equal [ Ok ( "", True ), Ok ( "?status=open", False ), Ok ( "", False ) ]
        , test "a list with nothing" <|
            \_ ->
                requestWith emptyQuery Rule.emptyGroup []
                    |> Result.map (Api.listParams (\_ -> []) >> Url.Builder.toQuery)
                    |> Expect.equal (Ok "?page=1&pageSize=25")
        , test "a page is its items and the total" <|
            \_ ->
                List.map (Decode.decodeString (Api.pageDecoder Decode.int) >> Result.toMaybe)
                    [ "{\"items\":[1,2],\"total\":9,\"page\":1,\"pageSize\":2}"
                    , "{\"items\":[]}"
                    , "{\"items\":[],\"total\":null}"
                    , "{\"items\":[],\"total\":\"9\"}"
                    , "{\"total\":9}"
                    ]
                    |> Expect.equal
                        [ Just { rows = [ 1, 2 ], total = Just 9 }
                        , Just { rows = [], total = Nothing }
                        , Just { rows = [], total = Nothing }
                        , Nothing
                        , Nothing
                        ]
        ]



-- PREFERENCES


preferenceTests : Test
preferenceTests =
    test "savePreferences puts the settings as Settings writes them, and takes any answer that is JSON" <|
        \_ ->
            let
                settings =
                    Settings.default |> Settings.withLocale Locale.nb

                ( _, request ) =
                    Api.savePreferences settings start

                ( _, result ) =
                    Api.settle (request.read (Api.Answered 200 "{\"locale\":\"nb\"}")) start
            in
            Expect.equal
                { method = request.method, url = request.url, key = keyOf request, body = Maybe.map (Encode.encode 0) request.body, result = result }
                { method = "PUT", url = "/api/preferences", key = "visit-1", body = Just (Encode.encode 0 (Settings.encodePreferences settings)), result = Ok () }



-- SAVED VIEWS


view : String -> SavedView
view name =
    SavedViews.savedView name (Rule.is "status" name)


locked : String -> SavedView
locked name =
    SavedViews.asLocked (view name)


answerViews : Maybe (List SavedView) -> Maybe String -> String
answerViews stored default =
    body
        [ ( "views", stored |> Maybe.map (Encode.list SavedViews.encode) |> Maybe.withDefault Encode.null )
        , ( "default", default |> Maybe.map Encode.string |> Maybe.withDefault Encode.null )
        ]


viewsFrom : List SavedView -> Maybe (List SavedView) -> Maybe String -> Result Remote.Problem (List SavedView)
viewsFrom builtIn stored default =
    (Api.views "orders" builtIn).read (Api.Answered 200 (answerViews stored default))


viewsFromText : String -> Result Remote.Problem (List SavedView)
viewsFromText text =
    (Api.views "orders" [ locked "team" ]).read (Api.Answered 200 text)


{-| The names, with a star on every view that is a default.
-}
names : Result Remote.Problem (List SavedView) -> List String
names result =
    case result of
        Ok list ->
            List.map
                (\saved ->
                    if saved.isDefault then
                        saved.name ++ "*"

                    else
                        saved.name
                )
                list

        Err problem ->
            [ "failed", Maybe.withDefault "" (Remote.code problem) ]


viewTests : Test
viewTests =
    describe "views"
        [ test "it asks for the list by its name" <|
            \_ ->
                let
                    request =
                        Api.views "absence-log" []
                in
                Expect.equal ( request.method, request.url ) ( "GET", "/api/saved-views/absence-log" )
        , test "locked views come first, then the person's own" <|
            \_ ->
                viewsFrom [ view "starter", locked "team" ] (Just [ view "b", view "a" ]) Nothing
                    |> names
                    |> Expect.equal [ "team", "b", "a" ]
        , test "a person who never saved gets the starters, after the locked ones" <|
            \_ ->
                viewsFrom [ view "starter", locked "team" ] Nothing Nothing
                    |> names
                    |> Expect.equal [ "team", "starter" ]
        , test "a person who saved an empty list does not get them back" <|
            \_ ->
                viewsFrom [ view "starter", locked "team" ] (Just []) Nothing
                    |> names
                    |> Expect.equal [ "team" ]
        , test "a starter the person saved keeps its name" <|
            \_ ->
                viewsFrom [ view "starter" ] (Just [ view "starter" ]) Nothing
                    |> names
                    |> Expect.equal [ "starter" ]
        , test "never saved: the default of the built-in views stands" <|
            \_ ->
                [ viewsFrom [ locked "team", SavedViews.asDefault (view "starter") ] Nothing Nothing
                , viewsFrom [ SavedViews.asDefault (locked "team"), view "starter" ] Nothing Nothing
                ]
                    |> List.map names
                    |> Expect.equal [ [ "team", "starter*" ], [ "team*", "starter" ] ]
        , test "a stored default that is a locked view is the only default" <|
            \_ ->
                viewsFrom
                    [ SavedViews.asDefault (locked "team"), locked "board" |> SavedViews.withKey "k-board" ]
                    (Just [ SavedViews.asDefault (view "mine") ])
                    (Just "k-board")
                    |> names
                    |> Expect.equal [ "team", "board*", "mine" ]
        , test "the key goes before the name" <|
            \_ ->
                viewsFrom [ locked "open", locked "other" |> SavedViews.withKey "open" ] (Just []) (Just "open")
                    |> names
                    |> Expect.equal [ "open", "other*" ]
        , test "without a key the name counts" <|
            \_ ->
                viewsFrom [ locked "team" ] (Just []) (Just "team")
                    |> names
                    |> Expect.equal [ "team*" ]
        , test "saved: the person's own default counts, not the built-in one" <|
            \_ ->
                viewsFrom [ SavedViews.asDefault (locked "team") ] (Just [ SavedViews.asDefault (view "mine") ]) Nothing
                    |> names
                    |> Expect.equal [ "team", "mine*" ]
        , test "saved without any default: there is none" <|
            \_ ->
                viewsFrom [ SavedViews.asDefault (locked "team") ] (Just [ view "mine" ]) Nothing
                    |> names
                    |> Expect.equal [ "team", "mine" ]
        , test "a stored default that is no longer built in leaves the choice to the own views" <|
            \_ ->
                viewsFrom [ locked "team" ] (Just [ SavedViews.asDefault (view "mine") ]) (Just "gone")
                    |> names
                    |> Expect.equal [ "team", "mine*" ]
        , test "a stored view that cannot be read fails the request: a save would delete it" <|
            \_ ->
                (Api.views "orders" [ locked "team" ]).read
                    (Api.Answered 200 "{\"views\":[{\"name\":\"Broken\"}],\"default\":null}")
                    |> Result.mapError (\problem -> ( Remote.kind problem, Remote.code problem ))
                    |> Expect.equal (Err ( Remote.unknown, Just "decode" ))
        , test "a stored default that is not text fails the request" <|
            \_ ->
                viewsFromText "{\"views\":[],\"default\":7}"
                    |> names
                    |> Expect.equal [ "failed", "decode" ]
        , test "a missing default is none" <|
            \_ ->
                viewsFromText "{\"views\":[]}"
                    |> names
                    |> Expect.equal [ "team" ]
        , test "an answer without views is not \"never saved\"" <|
            \_ ->
                (Api.views "orders" [ locked "team" ]).read (Api.Answered 200 "{}")
                    |> names
                    |> Expect.equal [ "failed", "decode" ]
        , test "an own view with the name of a locked one gets a number, and keeps its rule" <|
            \_ ->
                viewsFrom [ locked "Open" ] (Just [ view " open " ]) Nothing
                    |> Result.map (List.map (\saved -> ( saved.name, saved.rule )))
                    |> Expect.equal (Ok [ ( "Open", Rule.is "status" "Open" ), ( "open (2)", Rule.is "status" " open " ) ])
        , test "a clash that comes with another language" <|
            \_ ->
                [ "Open", "Åpne" ]
                    |> List.map (\name -> names (viewsFrom [ locked name |> SavedViews.withKey "open" ] (Just [ view "Åpne" ]) (Just "open")))
                    |> Expect.equal [ [ "Open*", "Åpne" ], [ "Åpne*", "Åpne (2)" ] ]
        , test "stored views with one name all stay" <|
            \_ ->
                viewsFrom [] (Just [ view "Late", view "late", view "Late" ]) Nothing
                    |> names
                    |> Expect.equal [ "Late", "late (2)", "Late (3)" ]
        , test "a new name does not take the name of a later view" <|
            \_ ->
                viewsFrom [] (Just [ view "Late", view "Late", view "Late (2)" ]) Nothing
                    |> names
                    |> Expect.equal [ "Late", "Late (3)", "Late (2)" ]
        , test "setViews drops none of them" <|
            \_ ->
                viewsFrom [ locked "Open" ] (Just [ view "open", view "Open", view "Late", view "late" ]) Nothing
                    |> Result.map (\list -> SavedViews.init "views" |> SavedViews.setViews list |> SavedViews.views |> List.length)
                    |> Expect.equal (Ok 5)
        , test "an own view stored with a lock is the person's to change" <|
            \_ ->
                viewsFrom [] (Just [ locked "mine" ]) Nothing
                    |> Result.map (List.map .isLocked)
                    |> Expect.equal (Ok [ False ])
        ]


saveViewTests : Test
saveViewTests =
    let
        bodyOf list =
            Tuple.second (Api.saveViews "orders" list start)
                |> .body
                |> Maybe.withDefault Encode.null

        defaultOf list =
            Decode.decodeValue (Decode.field "default" (Decode.nullable Decode.string)) (bodyOf list)
                |> Result.mapError Decode.errorToString

        storedOf : Decoder (List SavedView)
        storedOf =
            Decode.field "views" (Decode.list SavedViews.decoder)
    in
    describe "saveViews"
        [ test "it puts the person's own views" <|
            \_ ->
                let
                    ( _, request ) =
                        Api.saveViews "orders" [] start
                in
                Expect.equal ( request.method, request.url, keyOf request ) ( "PUT", "/api/saved-views/orders", "visit-1" )
        , test "the locked ones are left out" <|
            \_ ->
                Decode.decodeValue storedOf (bodyOf [ locked "team", view "mine" ])
                    |> Result.map (List.map .name)
                    |> Result.mapError Decode.errorToString
                    |> Expect.equal (Ok [ "mine" ])
        , test "the default is the key of the locked default, else its name, else null" <|
            \_ ->
                List.map defaultOf
                    [ [ locked "team" |> SavedViews.withKey "k-team" |> SavedViews.asDefault ]
                    , [ locked "team" |> SavedViews.asDefault ]
                    , [ locked "team", view "mine" |> SavedViews.asDefault ]
                    ]
                    |> Expect.equal [ Ok (Just "k-team"), Ok (Just "team"), Ok Nothing ]
        , test "a locked default comes back by its key when its name has changed language" <|
            \_ ->
                let
                    saved =
                        [ locked "Open" |> SavedViews.withKey "open" |> SavedViews.asDefault, view "Mine" ]
                in
                (Api.views "orders" [ locked "Åpne" |> SavedViews.withKey "open" ]).read
                    (Api.Answered 200 (Encode.encode 0 (bodyOf saved)))
                    |> names
                    |> Expect.equal [ "Åpne*", "Mine" ]
        , test "what was saved comes back as it was" <|
            \_ ->
                let
                    saved =
                        [ locked "Team", view "Mine" |> SavedViews.withNote "Every morning" |> SavedViews.asDefault, view "Late" ]
                in
                (Api.views "orders" [ locked "Team" ]).read (Api.Answered 200 (Encode.encode 0 (bodyOf saved)))
                    |> Expect.equal (Ok saved)
        ]



-- NOTIFICATIONS


inboxText : String
inboxText =
    """{ "items":
        [ { "id": 7, "at": 1766818800000, "kind": "bill.rejected"
          , "params": { "number": "B-12", "count": 3, "share": 0.5, "last": true, "first": false, "none": null, "list": [1], "object": {} }
          , "entity": "bill", "entityId": 12, "unread": true }
        , { "id": 6, "at": 0, "kind": "export.ready", "params": {}, "entity": "", "entityId": 0, "unread": false }
        ], "unread": 3 }"""


expectedInbox : Api.Inbox
expectedInbox =
    { items =
        [ { id = 7
          , at = Time.millisToPosix 1766818800000
          , kind = "bill.rejected"
          , params = Dict.fromList [ ( "number", "B-12" ), ( "count", "3" ), ( "share", "0.5" ), ( "last", "true" ), ( "first", "false" ) ]
          , entity = "bill"
          , entityId = 12
          , unread = True
          }
        , { id = 6, at = Time.millisToPosix 0, kind = "export.ready", params = Dict.empty, entity = "", entityId = 0, unread = False }
        ]
    , unread = 3
    }


inboxTests : Test
inboxTests =
    let
        marking : String -> (List Int -> Api.Keys -> ( Api.Keys, Api.Request (Api.Reply Api.Inbox) )) -> Expectation
        marking url mark =
            let
                ( sent, request ) =
                    mark [ 7, 6 ] start

                ( _, result ) =
                    Api.settle (request.read (Api.Answered 200 inboxText)) sent
            in
            Expect.equal
                { method = request.method, url = request.url, key = keyOf request, body = Maybe.map (Encode.encode 0) request.body, result = result }
                { method = "POST", url = url, key = "visit-1", body = Just "{\"ids\":[7,6]}", result = Ok expectedInbox }
    in
    describe "notifications"
        [ test "the inbox, with every kind of param as text and the rest left out" <|
            \_ -> Api.inbox.read (Api.Answered 200 inboxText) |> Expect.equal (Ok expectedInbox)
        , test "the inbox is a GET" <|
            \_ -> Expect.equal ( Api.inbox.method, Api.inbox.url ) ( "GET", "/api/notifications" )
        , test "markRead sends the ids and answers the inbox" <|
            \_ -> marking "/api/notifications/read" Api.markRead
        , test "dismiss sends the ids and answers the inbox" <|
            \_ -> marking "/api/notifications/dismiss" Api.dismiss
        ]
