module ApiTest exposing (suite)

import Api
import Api.People
import Dict
import Expect
import Json.Decode as Decode
import Klar.Form.Submission as Submission
import Klar.Remote as Remote
import Test exposing (Test, describe, test)


failure : Int -> Api.Failure
failure status =
    { status = status, code = "x", message = "", fields = Dict.fromList [ ( "guardians.1.email", "Another guardian has this email." ) ] }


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
            \_ -> Expect.equal (Remote.problem Remote.conflict |> Remote.withCode "x") (Api.toProblem (failure 409))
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
