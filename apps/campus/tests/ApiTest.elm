module ApiTest exposing (suite)

import Api
import Api.People
import Dict
import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Remote as Remote
import Page.TimetableChange as Change
import Test exposing (Test, describe, test)


failure : Int -> Api.Failure
failure status =
    { status = status, code = "x", message = "", fields = Dict.fromList [ ( "guardians.1.email", "Another guardian has this email." ) ], body = Encode.null }


studentJson : String
studentJson =
    """{"id":5,"number":"S-20005","firstName":"Emma","lastName":"Haugen","yearLevel":10,"groupId":3,"group":"10A","status":"active","version":4,"view":"full","email":"","phone":"","dateOfBirth":"2011-05-02","enrolledOn":"2022-08-18","leftOn":null,"address":"","postalCode":"5003","city":"Bergen","notes":"","billingCurrency":"EUR","medicalNote":"","guardians":[{"id":9,"firstName":"Kari","lastName":"Haugen","relation":"mother","isPrimary":true,"isBilling":true,"receivesMessages":true,"portalAccess":false,"email":"kari@example.test","phone":""}]}"""


suite : Test
suite =
    describe "Api"
        [ test "a 422 becomes the server's messages on their keys" <|
            \_ ->
                case Api.submissionError (failure 422) of
                    Submission.Rejected [ { field, message } ] ->
                        Expect.equal ( "guardians.1.email", "Another guardian has this email." ) ( field, message )

                    _ ->
                        Expect.fail "expected Rejected"
        , test "a 409 is a failed save, not field messages" <|
            \_ ->
                case Api.submissionError (failure 409) of
                    Submission.Failed _ ->
                        Expect.pass

                    _ ->
                        Expect.fail "expected Failed"
        , test "a 409 is the conflict kind" <|
            \_ -> Expect.equal (Remote.problem Remote.conflict |> Remote.withCode "x" |> Remote.withBody Encode.null) (Api.toProblem (failure 409))
        , test "the server's message stands without the code; the code shows only when there is no message" <|
            \_ ->
                let
                    refused =
                        failure 409
                in
                Expect.equal ( True, False )
                    ( Api.toProblem { refused | message = "You cannot deactivate yourself." } == Api.toProblem { refused | message = "You cannot deactivate yourself.", code = "" }
                    , Api.toProblem refused == Api.toProblem { refused | code = "" }
                    )
        , test "the body of a 409 clash gives its clashes and suggestions back" <|
            \_ ->
                let
                    body =
                        Decode.decodeString Decode.value """{"code":"clash","message":"m","current":{"clashes":[{"kind":"room","message":"B204 is taken","soft":false}],"suggestions":[{"date":"2026-12-16","period":3,"startsMin":600,"room":"B205","roomId":7}],"overridable":false}}"""
                            |> Result.withDefault Encode.null
                in
                case Change.clashOf { status = 409, code = "clash", message = "m", fields = Dict.empty, body = body } of
                    Just verdict ->
                        Expect.equal ( [ "B204 is taken" ], 1, False ) ( List.map .message verdict.clashes, List.length verdict.suggestions, verdict.overridable )

                    Nothing ->
                        Expect.fail "the clash was not read from the body"
        , test "a 409 with no clash in it is not a clash" <|
            \_ -> Expect.equal Nothing (Change.clashOf (failure 409))
        , test "a key is kept while the answer is lost and renewed after any answer" <|
            \_ ->
                let
                    ( first, keys ) =
                        Api.takeKey (Api.initKeys "s")

                    ( again, _ ) =
                        Api.takeKey (Api.settleKey (Err (failure 0)) keys)

                    ( next, _ ) =
                        Api.takeKey (Api.settleKey (Err (failure 422)) keys)
                in
                Expect.equal ( first, first == next ) ( again, False )
        , test "the reason of a refusal is what the server says of each field, once; a lost connection has one too (campus-g1-1)" <|
            \_ ->
                let
                    refused =
                        failure 422

                    twice =
                        { refused | message = "Some fields need attention.", fields = Dict.fromList [ ( "a", "Too many." ), ( "b", "Too many." ), ( "c", "Unknown group." ) ] }
                in
                Expect.equal
                    ( "Too many. Unknown group.", Just "Too many. Unknown group.", True )
                    ( Api.reason Locale.en twice
                    , Remote.detail Locale.en (Api.toProblem twice)
                    , Api.reason Locale.nb { refused | status = 0, fields = Dict.empty } /= ""
                    )
        , test "a field message is found by its server key" <|
            \_ -> Expect.equal ( Just "Another guardian has this email.", Nothing ) ( Api.fieldMessage "guardians.1.email" (failure 422), Api.fieldMessage "email" (failure 422) )
        , test "a student with a group, a currency and linked guardians decodes" <|
            \_ ->
                case Decode.decodeString Api.People.studentDecoder studentJson of
                    Ok student ->
                        Expect.equal
                            { group = Just 3, version = 4, currency = Just "EUR", linked = [ ( 9, True, False ) ] }
                            { group = student.groupId
                            , version = student.version
                            , currency = Maybe.map .billingCurrency student.detail
                            , linked = student.detail |> Maybe.map .guardians |> Maybe.withDefault [] |> List.map (\g -> ( g.id, g.receivesMessages, g.portalAccess ))
                            }

                    Err e ->
                        Expect.fail (Decode.errorToString e)
        ]
