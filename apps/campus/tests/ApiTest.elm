module ApiTest exposing (suite)

import Api
import Api.People
import Expect
import Json.Decode as Decode
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.Remote as Remote
import Page.TimetableChange as Change
import Test exposing (Test, describe, test)


{-| The problem of an answer with this status and body.
-}
refused : Int -> String -> Remote.Problem
refused status body =
    case (KlarApi.get "/api/students" Decode.value).read (KlarApi.Answered status body) of
        Err problem ->
            problem

        Ok _ ->
            Remote.problem Remote.network


studentJson : String
studentJson =
    """{"id":5,"number":"S-20005","firstName":"Emma","lastName":"Haugen","yearLevel":10,"groupId":3,"group":"10A","status":"active","version":4,"view":"full","email":"","phone":"","dateOfBirth":"2011-05-02","enrolledOn":"2022-08-18","leftOn":null,"address":"","postalCode":"5003","city":"Bergen","notes":"","billingCurrency":"EUR","medicalNote":"","guardians":[{"id":9,"firstName":"Kari","lastName":"Haugen","relation":"mother","isPrimary":true,"isBilling":true,"receivesMessages":true,"portalAccess":false,"email":"kari@example.test","phone":""}]}"""


suite : Test
suite =
    describe "Api"
        [ test "the body of a 409 clash gives its clashes and suggestions back" <|
            \_ ->
                case Change.clashOf (refused 409 """{"code":"clash","message":"m","current":{"clashes":[{"kind":"room","message":"B204 is taken","soft":false}],"suggestions":[{"date":"2026-12-16","period":3,"startsMin":600,"room":"B205","roomId":7}],"overridable":false}}""") of
                    Just verdict ->
                        Expect.equal ( [ "B204 is taken" ], 1, False ) ( List.map .message verdict.clashes, List.length verdict.suggestions, verdict.overridable )

                    Nothing ->
                        Expect.fail "the clash was not read from the body"
        , test "a 409 with no clash in it is not a clash" <|
            \_ -> Expect.equal Nothing (Change.clashOf (refused 409 """{"code":"conflict","message":"m","current":{"id":1,"version":2}}"""))
        , test "the reason of a refusal is what the server says of each field, once; a lost connection has one too (campus-g1-1)" <|
            \_ ->
                Expect.equal
                    ( "Too many. Unknown group.", True )
                    ( Api.reason Locale.en (refused 422 """{"code":"validation","message":"Some fields need attention.","fields":{"a":"Too many.","b":"Too many.","c":"Unknown group."}}""")
                    , Api.reason Locale.nb (Remote.problem Remote.network) /= ""
                    )
        , test "a field message is found by its server key" <|
            \_ ->
                let
                    problem =
                        refused 422 """{"code":"validation","message":"","fields":{"guardians.1.email":"Another guardian has this email."}}"""
                in
                Expect.equal ( Just "Another guardian has this email.", Nothing ) ( Api.fieldMessage "guardians.1.email" problem, Api.fieldMessage "email" problem )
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
