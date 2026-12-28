module ApiTest exposing (suite)

import Api
import Api.TenantEdit as TenantEdit
import Context exposing (Context)
import CorrectionsTest
import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Page.Role
import Refusal exposing (refusal)
import Set
import Test exposing (Test, describe, test)


{-| A write a page makes with these keys, while Main takes the message with this seed.
-}
written : String -> String -> String -> KlarApi.Keys -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply ()) )
written seed url reason =
    Context.write (contextOf seed)
        { method = "POST", url = url, body = Just (Encode.object [ ( "reason", Encode.string reason ) ]) }
        (Decode.succeed ())


{-| A person turned off or on.
-}
switched : String -> String -> KlarApi.Keys -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply ()) )
switched seed verb =
    Context.writeAnew (contextOf seed) { method = "POST", url = "/api/staff/2/" ++ verb, body = Just (Encode.object []) } (Decode.succeed ())


contextOf : String -> Context
contextOf seed =
    Context.fromSession Settings.default "" seed "" Nothing CorrectionsTest.session


keyOf : KlarApi.Request a -> Maybe String
keyOf request =
    request.headers |> List.filter (\( name, _ ) -> name == "Idempotency-Key") |> List.head |> Maybe.map Tuple.second


{-| The keys of two equal writes after each other, when the first of them gets this answer.
-}
repeated : KlarApi.Answer -> ( Maybe String, Maybe String )
repeated answer =
    let
        ( keys, first ) =
            written "page-1" "/api/invoices/1/void" "a" (KlarApi.keys "")

        ( _, again ) =
            written "page-2" "/api/invoices/1/void" "a" (KlarApi.settle (first.read answer) keys |> Tuple.first)
    in
    ( keyOf first, keyOf again )


suite : Test
suite =
    describe "Api"
        [ describe "toSubmission"
            [ test "a 422 with fields lands on the fields, by the server's names" <|
                \_ ->
                    Api.toSubmission (refusal 422 "validation" [ ( "billingEmail", "Bad" ), ( "name", "Short" ) ])
                        |> Expect.equal (Submission.Rejected [ { field = "billingEmail", message = "Bad" }, { field = "name", message = "Short" } ])
            , test "a 422 without fields is one message on the form" <|
                \_ ->
                    Api.toSubmission (refusal 422 "validation" [])
                        |> Expect.equal (Submission.Rejected [ { field = "", message = "Message" } ])
            , test "a 409 is a conflict problem, not a field error" <|
                \_ ->
                    case Api.toSubmission (refusal 409 "conflict" []) of
                        Submission.Failed problem ->
                            Remote.kind problem |> Expect.equal Remote.conflict

                        Submission.Rejected _ ->
                            Expect.fail "a 409 became a field error"
            ]
        , describe "secretLost"
            [ test "a repeat of a write that already showed its secret says what to do" <|
                \_ ->
                    Api.secretLost "Roll it" (Err (refusal 409 "alreadyDone" []))
                        |> Result.mapError (Api.message Locale.en)
                        |> Expect.equal (Err "Roll it")
            , test "another refusal keeps the server's words" <|
                \_ ->
                    Api.secretLost "Roll it" (Err (refusal 409 "tooManyKeys" []))
                        |> Result.mapError (Api.message Locale.en)
                        |> Expect.equal (Err "Message")
            ]
        , describe "a problem told outside a form"
            [ test "without an answer it is what Klar says about the network, in the reader's language" <|
                \_ ->
                    [ Locale.en, Locale.nb ]
                        |> List.map (\locale -> Api.message locale (Remote.problem Remote.network))
                        |> Expect.all
                            [ List.all (not << String.isEmpty) >> Expect.equal True
                            , Set.fromList >> Set.size >> Expect.equal 2
                            ]
            , test "the record of a conflict is read, and only of a conflict" <|
                \_ ->
                    [ "conflict", "tooManyKeys" ]
                        |> List.map
                            (\code ->
                                case (KlarApi.get "/" (Decode.succeed ())).read (KlarApi.Answered 409 ("""{"code":\"""" ++ code ++ """","message":"M","fields":{},"current":7}""")) of
                                    Err problem ->
                                        Api.changedMeanwhile Decode.int problem

                                    Ok () ->
                                        Nothing
                            )
                        |> Expect.equal [ Just 7, Nothing ]
            ]
        , describe "the keys of a page"
            [ test "a retry after a lost answer sends the same key" <|
                \_ ->
                    repeated KlarApi.NoAnswer |> (\( first, again ) -> ( first /= Nothing, first == again )) |> Expect.equal ( True, True )
            , test "an answered write frees the key" <|
                \_ ->
                    repeated (KlarApi.Answered 200 "{}") |> (\( first, next ) -> first == next) |> Expect.equal False
            , test "a page that is opened again does not send an old key" <|
                \_ ->
                    [ "page-1", "page-9" ]
                        |> List.map (\seed -> written seed "/api/invoices/1/void" "a" (KlarApi.keys "") |> Tuple.second |> keyOf |> Maybe.withDefault "")
                        |> Set.fromList
                        |> Set.size
                        |> Expect.equal 2
            , test "another address or another body after a lost answer has another key" <|
                \_ ->
                    let
                        ( keys, first ) =
                            written "page-1" "/api/invoices/1/void" "a" (KlarApi.keys "")

                        lost =
                            KlarApi.settle (first.read KlarApi.NoAnswer) keys |> Tuple.first

                        ( after, otherAddress ) =
                            written "page-1" "/api/invoices/1/retry" "a" lost

                        ( _, otherBody ) =
                            written "page-1" "/api/invoices/1/void" "b" after
                    in
                    [ first, otherAddress, otherBody ]
                        |> List.filterMap keyOf
                        |> Set.fromList
                        |> Set.size
                        |> Expect.equal 3
            , test "off whose answer was lost, on, and off again is a new write" <|
                \_ ->
                    let
                        ( asked, off ) =
                            switched "page-1" "deactivate" (KlarApi.keys "")

                        ( between, on ) =
                            switched "page-2" "reactivate" (KlarApi.settle (off.read KlarApi.NoAnswer) asked |> Tuple.first)

                        ( _, again ) =
                            switched "page-3" "deactivate" (KlarApi.settle (on.read (KlarApi.Answered 200 "{}")) between |> Tuple.first)
                    in
                    [ off, on, again ]
                        |> List.filterMap keyOf
                        |> Set.fromList
                        |> Set.size
                        |> Expect.equal 3
            , test "it is also when somebody else turned it on, which this page did not hear of" <|
                \_ ->
                    let
                        ( asked, off ) =
                            switched "page-1" "deactivate" (KlarApi.keys "")
                    in
                    KlarApi.settle (off.read KlarApi.NoAnswer) asked
                        |> Tuple.first
                        |> switched "page-2" "deactivate"
                        |> Tuple.second
                        |> keyOf
                        |> Expect.notEqual (keyOf off)
            , test "a create whose answer was lost keeps its key when something else on the page goes well" <|
                \_ ->
                    let
                        ( asked, made ) =
                            written "page-1" "/api/tenants/1/domains" "a" (KlarApi.keys "")

                        ( between, off ) =
                            switched "page-2" "deactivate" (KlarApi.settle (made.read KlarApi.NoAnswer) asked |> Tuple.first)

                        ( _, again ) =
                            written "page-3" "/api/tenants/1/domains" "a" (KlarApi.settle (off.read (KlarApi.Answered 200 "{}")) between |> Tuple.first)
                    in
                    Expect.equal (keyOf made) (keyOf again)
            ]
        , describe "addresses"
            [ test "a list sends the filters the page names, once, and not a parameter of the page alone" <|
                \_ ->
                    (ServerList.init "usage" []).state
                        |> ServerList.setParamNames [ "metric", "month", "from" ]
                        |> ServerList.setParams [ ( "metric", "storage_gb" ), ( "from", "2026-01" ) ]
                        |> .requests
                        |> List.map (Api.listUrl "reports/usage/tenants" [ ( "metric", "storage_gb" ), ( "plan", "" ) ])
                        |> Expect.equal [ "/api/reports/usage/tenants?page=1&pageSize=25&metric=storage_gb" ]
            , test "what is typed in the search for members is encoded" <|
                \_ ->
                    Page.Role.optionsUrl 3 7 "a&b +c"
                        |> Expect.equal "/api/tenants/3/members/options?notRole=7&q=a%26b%20%2Bc"
            ]
        , describe "TenantEdit"
            [ test "encode then decode keeps the record" <|
                \_ ->
                    let
                        e =
                            { id = 3, version = 4, name = "Nordlys AS", billingEmail = "a@b.example", country = "NO", orgNumber = "923609016", vatId = "", addressLine = "Gate 1", postalCode = "0150", city = "Oslo", timezone = "Europe/Oslo", tags = [ "beta" ], theme = Just "ocean" }
                    in
                    TenantEdit.encode e
                        |> Decode.decodeValue (Decode.map2 (\v n -> ( v, n )) (Decode.field "version" Decode.int) (Decode.field "tags" (Decode.list Decode.string)))
                        |> Expect.equal (Ok ( 4, [ "beta" ] ))
            , test "the conflict view compares tags as text" <|
                \_ ->
                    TenantEdit.fieldValue "tags" { id = 1, version = 1, name = "", billingEmail = "", country = "", orgNumber = "", vatId = "", addressLine = "", postalCode = "", city = "", timezone = "", tags = [ "a", "b" ], theme = Nothing }
                        |> Expect.equal "a, b"
            ]
        ]
