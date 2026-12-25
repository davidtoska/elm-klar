module ApiTest exposing (suite)

import Api
import Api.TenantEdit as TenantEdit
import Dict
import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Form.Submission as Submission
import Klar.Remote as Remote
import Set
import Test exposing (Test, describe, test)


failure : Int -> String -> List ( String, String ) -> Api.Failure
failure status code fields =
    { status = status, code = code, message = "Message", fields = Dict.fromList fields, current = Nothing }


suite : Test
suite =
    describe "Api"
        [ describe "toSubmission"
            [ test "a 422 with fields lands on the fields, by the server's names" <|
                \_ ->
                    Api.toSubmission (failure 422 "validation" [ ( "billingEmail", "Bad" ), ( "name", "Short" ) ])
                        |> Expect.equal (Submission.Rejected [ { field = "billingEmail", message = "Bad" }, { field = "name", message = "Short" } ])
            , test "a 422 without fields is one message on the form" <|
                \_ ->
                    Api.toSubmission (failure 422 "validation" [])
                        |> Expect.equal (Submission.Rejected [ { field = "", message = "Message" } ])
            , test "a 409 is a conflict problem, not a field error" <|
                \_ ->
                    case Api.toSubmission (failure 409 "conflict" []) of
                        Submission.Failed problem ->
                            Remote.kind problem |> Expect.equal Remote.conflict

                        Submission.Rejected _ ->
                            Expect.fail "a 409 became a field error"
            ]
        , describe "secretLost"
            [ test "a repeat of a write that already showed its secret says what to do" <|
                \_ ->
                    Api.secretLost "Roll it" (Err (failure 409 "alreadyDone" []))
                        |> Result.mapError .message
                        |> Expect.equal (Err "Roll it")
            , test "another refusal keeps the server's words" <|
                \_ ->
                    Api.secretLost "Roll it" (Err (failure 409 "tooManyKeys" []))
                        |> Result.mapError .message
                        |> Expect.equal (Err "Message")
            ]
        , describe "toProblem"
            [ test "status 0 is the network" <|
                \_ -> Api.toProblem (failure 0 "network" []) |> Remote.kind |> Expect.equal Remote.network
            , test "401 is unauthorized" <|
                \_ -> Api.toProblem (failure 401 "unauthenticated" []) |> Remote.kind |> Expect.equal Remote.unauthorized
            ]
        , describe "keys"
            [ test "a retry after a lost answer sends the same key" <|
                \_ ->
                    let
                        ( first, keys ) =
                            Api.takeKey "page-1" Api.initKeys

                        ( again, _ ) =
                            Api.takeKey "page-2" (Api.settleKey (Err (failure 0 "network" [])) keys)
                    in
                    again |> Expect.equal first
            , test "an answered write frees the key" <|
                \_ ->
                    let
                        ( first, keys ) =
                            Api.takeKey "page-1" Api.initKeys

                        ( next, _ ) =
                            Api.takeKey "page-2" (Api.settleKey (Ok ()) keys)
                    in
                    next |> Expect.notEqual first
            , test "a page that is opened again does not send an old key" <|
                \_ ->
                    ( Tuple.first (Api.takeKey "page-1" Api.initKeys), Tuple.first (Api.takeKey "page-9" Api.initKeys) )
                        |> (\( a, b ) -> a |> Expect.notEqual b)
            , test "another write after a lost answer has another fingerprint, the same write the same" <|
                \_ ->
                    let
                        body value =
                            Just (Encode.object [ ( "reason", Encode.string value ) ])
                    in
                    [ Api.fingerprint "POST" "/api/invoices/1/void" (body "a")
                    , Api.fingerprint "POST" "/api/invoices/1/retry" (body "a")
                    , Api.fingerprint "POST" "/api/invoices/1/void" (body "b")
                    , Api.fingerprint "POST" "/api/invoices/1/void" (body "a")
                    ]
                        |> (\all -> ( Set.size (Set.fromList all), List.head all == List.head (List.reverse all) ))
                        |> Expect.equal ( 3, True )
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
