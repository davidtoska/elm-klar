module FormTest exposing (suite)

import Expect
import Html
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Check as Check
import Klar.Locale as Locale
import Page.CloseSpec as CloseSpec
import Page.CourseSpec as CourseSpec
import Page.SetupSpec as SetupSpec
import Page.StudentSpec as Spec exposing (GuardianValues, Values)
import Set
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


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
    describe "Forms" [ students, courses, setup, closeTerm, norwegian ]


norwegian : Test
norwegian =
    describe "Norwegian"
        [ test "the rows of a student and of a gradebook are named in Norwegian" <|
            \_ ->
                withSample [ guardian 9 True True |> (\row -> { row | guardianId = Nothing }) ]
                    (\v ->
                        (Form.problems Locale.nb Spec.form (Spec.fill v (Form.init Spec.form))
                            ++ List.map (\p -> { field = p.field, label = p.label, message = p.message, step = Nothing })
                                (Form.problems Locale.nb SetupSpec.form (SetupSpec.fillValues (setupValues [ -1 ]) (Form.init SetupSpec.form)))
                        )
                            |> List.map (.label >> String.split " " >> List.head >> Maybe.withDefault "")
                            |> List.filter (\word -> List.member word [ "Foresatt", "Kategori", "Guardian", "Category" ])
                            |> Set.fromList
                            |> Set.toList
                            |> Expect.equal [ "Foresatt", "Kategori" ]
                    )
        , test "the steps of closing a term are named in Norwegian" <|
            \_ ->
                Html.div [] [ Form.stepper (Form.bind Locale.nb identity CloseSpec.form (Form.init CloseSpec.form)) [] ]
                    |> Query.fromHtml
                    |> Expect.all (List.map (\name -> Query.has [ Selector.text name ]) [ "Kontroll", "Vitnemål", "Bekreft" ])
        ]


course : List CourseSpec.PrerequisiteValues -> CourseSpec.Values
course prerequisites =
    { code = "MAT201"
    , title = "Mathematics 2"
    , departmentId = 2
    , yearLevel = 11
    , kind = "core"
    , credits = 4
    , weeklyLessons = 5
    , doubleLesson = True
    , requiresRoomType = Just "lab"
    , description = Just "Algebra and functions."
    , active = True
    , prerequisites = prerequisites
    }


prerequisite : Int -> Int -> CourseSpec.PrerequisiteValues
prerequisite id mark =
    { courseId = id, minMark = mark, allowConcurrent = False }


courseProblems : CourseSpec.Values -> List String
courseProblems values =
    Form.init CourseSpec.form
        |> CourseSpec.fill values
        |> Form.problems Locale.default CourseSpec.form
        |> List.map .field


courses : Test
courses =
    describe "CourseForm"
        [ test "a course survives the form (fill, then read back)" <|
            \_ -> Check.roundTrip CourseSpec.form CourseSpec.fill (course [ prerequisite 3 4, prerequisite 7 2 ]) |> Expect.equal (Ok (course [ prerequisite 3 4, prerequisite 7 2 ]))
        , test "an empty form is not a course" <|
            \_ -> Form.init CourseSpec.form |> Form.hasProblems CourseSpec.form |> Expect.equal True
        , test "a course with prerequisites has no problem" <|
            \_ -> course [ prerequisite 3 4 ] |> courseProblems |> Expect.equal []
        , test "the same course twice is refused" <|
            \_ -> course [ prerequisite 3 4, prerequisite 3 5 ] |> courseProblems |> List.isEmpty |> Expect.equal False
        , test "a code of more than 12 characters is refused" <|
            \_ -> { code = "ABCDEFGHIJKLM", title = "T", departmentId = 1, yearLevel = 8, kind = "core", credits = 1, weeklyLessons = 1, doubleLesson = False, requiresRoomType = Nothing, description = Nothing, active = True, prerequisites = [] } |> courseProblems |> List.isEmpty |> Expect.equal False
        , test "the body carries the version, the room type and one row per prerequisite" <|
            \_ ->
                CourseSpec.encode 6 (course [ prerequisite 3 4 ])
                    |> Encode.encode 0
                    |> Decode.decodeString
                        (Decode.map3 (\version room rows -> ( version, room, rows ))
                            (Decode.field "version" Decode.int)
                            (Decode.field "requiresRoomType" Decode.string)
                            (Decode.field "prerequisites" (Decode.list (Decode.map2 Tuple.pair (Decode.field "courseId" Decode.int) (Decode.field "minMark" Decode.int))))
                        )
                    |> Expect.equal (Ok ( 6, "lab", [ ( 3, 4 ) ] ))
        ]


students : Test
students =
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


setupValues : List Float -> SetupSpec.Values
setupValues weights =
    { categories = List.indexedMap (\i w -> { id = Just (toFloat (i + 1)), version = Just 2, name = "Category " ++ String.fromInt i, weight = w, dropLowest = 1 }) weights
    , assessments =
        [ { id = Just 7, version = Just 1, title = "Test 1", category = 1, maxPoints = 60, dueOn = date 2026 11 3, counts = True, published = False }
        , { id = Nothing, version = Nothing, title = "Quiz 1", category = 0, maxPoints = 12.5, dueOn = Nothing, counts = True, published = True }
        ]
    }


setupProblems : SetupSpec.Values -> List String
setupProblems values =
    Form.init SetupSpec.form
        |> SetupSpec.fillValues values
        |> Form.problems Locale.default SetupSpec.form
        |> List.map .field


setup : Test
setup =
    describe "GradebookSetupForm"
        [ test "a setup survives the form (fill, then read back)" <|
            \_ -> Check.roundTrip SetupSpec.form SetupSpec.fillValues (setupValues [ 40, 60 ]) |> Expect.equal (Ok (setupValues [ 40, 60 ]))
        , test "weights that add up to 100 have no problem" <|
            \_ -> setupValues [ 40, 60 ] |> setupProblems |> Expect.equal []
        , test "weights that do not add up to 100 are refused" <|
            \_ -> setupValues [ 40, 50 ] |> setupProblems |> List.isEmpty |> Expect.equal False
        , test "the body names the category by position and sends tenths of points" <|
            \_ ->
                SetupSpec.encode False (setupValues [ 40, 60 ])
                    |> Encode.encode 0
                    |> (\body -> List.map (\part -> String.contains part body) [ "\"maxPointsX10\":600", "\"maxPointsX10\":125", "\"category\":1", "\"confirmDelete\":false", "\"dueOn\":\"\"" ])
                    |> Expect.equal [ True, True, True, True, True ]
        ]


withClose : (CloseSpec.Values -> Expect.Expectation) -> Expect.Expectation
withClose check =
    case Date.fromParts 2026 12 18 of
        Just day ->
            check { issuedOn = day, signatory = "Astrid Lund", publish = False }

        Nothing ->
            Expect.fail "a date"


closeTerm : Test
closeTerm =
    describe "CloseTermWizard"
        [ test "an empty wizard asks for the issue date and the signatory" <|
            \_ ->
                Form.init CloseSpec.form
                    |> Form.problems Locale.default CloseSpec.form
                    |> List.length
                    |> Expect.equal 2
        , test "the date and the signatory complete it" <|
            \_ ->
                withClose
                    (\v ->
                        Form.init CloseSpec.form
                            |> Form.set CloseSpec.fields.issuedOn (Just v.issuedOn)
                            |> Form.set CloseSpec.fields.signatory v.signatory
                            |> Form.problems Locale.default CloseSpec.form
                            |> Expect.equal []
                    )
        , test "the body carries the date, the signatory and the publish flag" <|
            \_ ->
                withClose
                    (\v ->
                        CloseSpec.encode 0 v
                            |> Encode.encode 0
                            |> (\body -> List.map (\part -> String.contains part body) [ "\"issuedOn\":\"2026-12-18\"", "\"signatory\":\"Astrid Lund\"", "\"publish\":false" ])
                            |> Expect.equal [ True, True, True ]
                    )
        , test "a signatory over 120 characters is refused" <|
            \_ ->
                withClose
                    (\v ->
                        Form.init CloseSpec.form
                            |> Form.set CloseSpec.fields.issuedOn (Just v.issuedOn)
                            |> Form.set CloseSpec.fields.signatory (String.repeat 121 "a")
                            |> Form.problems Locale.default CloseSpec.form
                            |> List.length
                            |> Expect.equal 1
                    )
        ]
