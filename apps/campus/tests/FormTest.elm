module FormTest exposing (suite)

import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Check as Check
import Klar.Locale as Locale
import Page.StudentSpec as Spec exposing (GuardianValues, Values)
import Test exposing (Test, describe, test)


date : Int -> Int -> Int -> Maybe Date
date =
    Date.fromParts


guardian : Int -> Bool -> Bool -> GuardianValues
guardian id primary billing =
    { guardianId = Just id
    , firstName = Nothing
    , lastName = Nothing
    , email = Nothing
    , phone = Nothing
    , relation = "mother"
    , isPrimary = primary
    , isBilling = billing
    , receivesMessages = True
    , portalAccess = False
    }


sample : List GuardianValues -> Maybe Values
sample guardians =
    Maybe.map3
        (\birth enrolled left ->
            { number = Just "S-20417"
            , firstName = "Emma"
            , lastName = "Haugen"
            , dateOfBirth = birth
            , yearLevel = 10
            , groupId = Just 3
            , status = "leave"
            , enrolledOn = enrolled
            , leftOn = Just left
            , email = Just "emma@example.test"
            , phone = Just "55 55 55 55"
            , address = Just "Strandgaten 1"
            , postalCode = Just "5003"
            , city = Just "Bergen"
            , notes = Just "Plays the cello."
            , medicalNote = Just "Peanut allergy."
            , guardians = guardians
            }
        )
        (date 2011 5 2)
        (date 2022 8 18)
        (date 2026 6 20)


withSample : List GuardianValues -> (Values -> Expect.Expectation) -> Expect.Expectation
withSample guardians check =
    case sample guardians of
        Just values ->
            check values

        Nothing ->
            Expect.fail "the sample dates do not exist"


problemsOf : Values -> List String
problemsOf values =
    Form.init Spec.form
        |> Spec.fill values
        |> Form.problems Locale.default Spec.form
        |> List.map .field


suite : Test
suite =
    describe "StudentForm"
        [ test "a student survives the form (fill, then read back)" <|
            \_ ->
                withSample [ guardian 9 True True, guardian 12 False False ]
                    (\v -> Check.roundTrip Spec.form Spec.fill v |> Expect.equal (Ok v))
        , test "an empty form is not a student" <|
            \_ -> Form.init Spec.form |> Form.hasProblems Spec.form |> Expect.equal True
        , test "a field that can be hidden can be empty" <|
            \_ -> Check.failingWhenHidden Spec.form |> Expect.equal []
        , test "a student with one primary and one billing guardian has no problem" <|
            \_ -> withSample [ guardian 9 True True, guardian 12 False False ] (problemsOf >> Expect.equal [])
        , test "no guardians at all is allowed" <|
            \_ -> withSample [] (problemsOf >> Expect.equal [])
        , test "two primary guardians are refused" <|
            \_ -> withSample [ guardian 9 True True, guardian 12 True False ] (problemsOf >> List.isEmpty >> Expect.equal False)
        , test "no billing guardian is refused" <|
            \_ -> withSample [ guardian 9 True False ] (problemsOf >> List.isEmpty >> Expect.equal False)
        , test "a student number must have the form S-20417" <|
            \_ -> withSample [] (\v -> problemsOf { v | number = Just "20417" } |> List.isEmpty |> Expect.equal False)
        , test "the age on the enrolment day is 11 to 21" <|
            \_ ->
                Maybe.map3 (\birth early late -> [ Spec.age birth early, Spec.age birth late ])
                    (date 2011 5 2)
                    (date 2022 5 1)
                    (date 2022 5 2)
                    |> Expect.equal (Just [ 10, 11 ])
        , test "a student too young on the enrolment day is refused on the date of birth" <|
            \_ ->
                withSample [] (\v -> Maybe.map (\enrolled -> problemsOf { v | enrolledOn = enrolled }) (date 2021 8 18) |> Expect.equal (Just [ "student-dateofbirth" ]))
        , test "leaving before enrolling is refused on the left date" <|
            \_ ->
                withSample [] (\v -> Maybe.map (\left -> problemsOf { v | leftOn = Just left }) (date 2022 1 1) |> Expect.equal (Just [ "student-lefton" ]))
        , test "the body sent to the server carries the version, the currency and the guardian rows" <|
            \_ ->
                withSample [ guardian 9 True True ]
                    (\v ->
                        Spec.encode 4 "EUR" v
                            |> Encode.encode 0
                            |> Decode.decodeString
                                (Decode.map3 (\version currency rows -> ( version, currency, rows ))
                                    (Decode.field "version" Decode.int)
                                    (Decode.field "billingCurrency" Decode.string)
                                    (Decode.field "guardians" (Decode.list (Decode.field "guardianId" Decode.int)))
                                )
                            |> Expect.equal (Ok ( 4, "EUR", [ 9 ] ))
                    )
        ]
