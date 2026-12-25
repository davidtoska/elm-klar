module RecheckTest exposing (suite)

{-| The client half of the findings of the recheck of 25 December (campus-r-1 and r-2).
-}

import Api.FinalGrades as Final
import Api.Followups as Followups
import Expect
import Json.Decode as Decode
import Page.GradebookFinal as Page
import Test exposing (Test, describe, test)


followups : String -> String
followups section =
    "{\"total\":1,\"items\":[{\"id\":1,\"version\":1,\"studentId\":4,\"student\":\"Zara Kowalski\",\"number\":\"S-20004\",\"group\":\"10B\","
        ++ section
        ++ "\"section\":\"\",\"reason\":\"unexplained\",\"status\":\"open\",\"openedOn\":\"2026-12-14\",\"note\":\"\",\"assignedTo\":\"\"}]}"


book : Bool -> String
book editable =
    "{\"sectionId\":1,\"name\":\"Drama 10-1\",\"term\":\"Term 1\",\"gradeStatus\":\"approved\",\"gradeNote\":\"\",\"editable\":"
        ++ (if editable then
                "true"

            else
                "false"
           )
        ++ ",\"lockedReason\":\"\",\"teaches\":true,\"rows\":[{\"studentId\":4,\"number\":\"S-20004\",\"firstName\":\"Emilie\",\"lastName\":\"Andersen\",\"yearLevel\":10,\"version\":1,\"percentBp\":6100,\"shownTenths\":610,\"suggestion\":\"4\",\"absenceBp\":0,\"absentLessons\":0,\"heldLessons\":3,\"overAbsenceLimit\":false,\"finalMark\":\"\",\"reason\":\"\",\"comment\":\"\"}]}"


marks : Bool -> Result Decode.Error (List String)
marks editable =
    Decode.decodeString Final.bookDecoder (book editable) |> Result.map (Page.startRows >> List.map .finalMark)


suite : Test
suite =
    describe "Recheck"
        [ test "a follow-up without a section reads, with one reads its id" <|
            \_ ->
                Expect.equal ( Ok [ Nothing ], Ok [ Just 7 ] )
                    ( Decode.decodeString Followups.pageDecoder (followups "") |> Result.map (.items >> List.map .sectionId)
                    , Decode.decodeString Followups.pageDecoder (followups "\"sectionId\":7,") |> Result.map (.items >> List.map .sectionId)
                    )
        , test "a row without a mark starts with the suggestion while the teacher can save it, never with the office" <|
            \_ -> Expect.equal ( Ok [ "4" ], Ok [ "" ] ) ( marks True, marks False )
        ]
