module RegisterTest exposing (suite)

import Api.Attendance exposing (RegisterRow, Status(..))
import Dict
import Expect
import Json.Decode as Decode
import Register
import Test exposing (Test, describe, test)


row : Int -> Status -> RegisterRow
row id status =
    { studentId = id
    , name = "Student " ++ String.fromInt id
    , number = "S-" ++ String.fromInt id
    , medical = False
    , status = status
    , minutes = Nothing
    , note = ""
    , noticeId = Nothing
    }


withMinutes : Int -> RegisterRow -> RegisterRow
withMinutes minutes r =
    { r | minutes = Just minutes }


withNote : String -> RegisterRow -> RegisterRow
withNote note r =
    { r | note = note }


withNotice : Int -> RegisterRow -> RegisterRow
withNotice id r =
    { r | noticeId = Just id }


suite : Test
suite =
    describe "Register"
        [ describe "mergeEdits"
            [ test "an edit replaces the row of its student and the order stays" <|
                \_ ->
                    Register.mergeEdits (Dict.fromList [ ( 2, row 2 Absent ) ]) [ row 1 Present, row 2 Present, row 3 Present ]
                        |> List.map (\r -> ( r.studentId, r.status ))
                        |> Expect.equal [ ( 1, Present ), ( 2, Absent ), ( 3, Present ) ]
            , test "no edits leaves every row" <|
                \_ ->
                    Register.mergeEdits Dict.empty [ row 1 Late, row 2 Excused ]
                        |> Expect.equal [ row 1 Late, row 2 Excused ]
            , test "an edit for a student not on the register is dropped" <|
                \_ ->
                    Register.mergeEdits (Dict.fromList [ ( 9, row 9 Absent ) ]) [ row 1 Present ]
                        |> Expect.equal [ row 1 Present ]
            ]
        , describe "minutesProblem"
            [ test "minutes on a late student are fine" <|
                \_ ->
                    Register.minutesProblem [ withMinutes 10 (row 1 Late) ]
                        |> Expect.equal False
            , test "minutes on an absent student are a problem" <|
                \_ ->
                    Register.minutesProblem [ row 1 Present, withMinutes 5 (row 2 Absent) ]
                        |> Expect.equal True
            , test "a late student with no minutes is fine" <|
                \_ ->
                    Register.minutesProblem [ row 1 Late ]
                        |> Expect.equal False
            , test "zero minutes on a present student is still a problem" <|
                \_ ->
                    Register.minutesProblem [ withMinutes 0 (row 1 Present) ]
                        |> Expect.equal True
            ]
        , describe "allPresent"
            [ test "everyone becomes present and the minutes and notes go" <|
                \_ ->
                    Register.allPresent [ withNote "bus" (withMinutes 7 (row 1 Late)), row 2 Absent ]
                        |> List.map (\r -> ( r.status, r.minutes, r.note ))
                        |> Expect.equal [ ( Present, Nothing, "" ), ( Present, Nothing, "" ) ]
            , test "a student a notice covers is excused, not present" <|
                \_ ->
                    Register.allPresent [ withNotice 4 (row 1 Absent), row 2 Absent ]
                        |> List.map .status
                        |> Expect.equal [ Excused, Present ]
            ]
        , describe "encodeRow"
            [ test "minutes are sent only for a late student" <|
                \_ ->
                    [ withMinutes 12 (row 1 Late), withMinutes 12 (row 2 Absent) ]
                        |> List.map (\r -> Decode.decodeValue (Decode.field "minutesLate" (Decode.nullable Decode.int)) (Register.encodeRow r))
                        |> Expect.equal [ Ok (Just 12), Ok Nothing ]
            , test "the status goes by its server name" <|
                \_ ->
                    Register.encodeRow (row 5 Activity)
                        |> Decode.decodeValue (Decode.field "status" Decode.string)
                        |> Expect.equal (Ok "activity")
            , test "a row has exactly the four fields the server takes" <|
                \_ ->
                    Register.encodeRow (row 5 Present)
                        |> Decode.decodeValue (Decode.keyValuePairs Decode.value)
                        |> Result.map (List.map Tuple.first)
                        |> Expect.equal (Ok [ "studentId", "status", "minutesLate", "note" ])
            , test "the note is kept as typed" <|
                \_ ->
                    Register.encodeRow (withNote "Reported by a guardian" (row 5 Excused))
                        |> Decode.decodeValue (Decode.field "note" Decode.string)
                        |> Expect.equal (Ok "Reported by a guardian")
            ]
        ]
