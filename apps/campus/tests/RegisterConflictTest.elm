module RegisterConflictTest exposing (suite)

{-| Two teachers with one register: which students the resolver lists, and what is saved after the choice.
-}

import Api.Attendance exposing (RegisterRow, Status(..))
import Expect
import Klar.Locale as Locale
import Page.RegisterConflict as Conflict
import Test exposing (Test, describe, test)


row : Int -> Status -> RegisterRow
row id status =
    { studentId = id, name = "Student " ++ String.fromInt id, number = "S-" ++ String.fromInt id, medical = False, status = status, minutes = Nothing, note = "", noticeId = Nothing }


late : Int -> Int -> RegisterRow
late id minutes =
    let
        r =
            row id Late
    in
    { r | minutes = Just minutes }


yours : List RegisterRow
yours =
    [ row 1 Absent, row 2 Present, row 3 Absent ]


entries : List Conflict.Entry
entries =
    Conflict.entries Locale.en
        { base = List.map (\id -> row id Present) [ 1, 2, 3 ]
        , yours = yours
        , theirs = [ late 1 7, row 2 Absent, row 3 Absent ]
        }


suite : Test
suite =
    describe "RegisterConflict"
        [ test "only the students the two versions disagree on are listed, each version in words" <|
            \_ ->
                entries
                    |> List.map (\e -> [ e.name, e.base, e.yours, e.theirs ])
                    |> Expect.equal [ [ "Student 1", "Present", "Absent", "Late, 7 min" ], [ "Student 2", "Present", "Present", "Absent" ] ]
        , test "the choice of theirs takes the whole row, minutes too; the choice of yours keeps the typed one" <|
            \_ ->
                Conflict.choose entries [ ( 1, Just "Absent" ), ( 2, Just "Absent" ) ] yours
                    |> List.map (\r -> ( r.status, r.minutes ))
                    |> Expect.equal [ ( Absent, Nothing ), ( Absent, Nothing ), ( Absent, Nothing ) ]
        , test "their minutes come with their mark" <|
            \_ ->
                Conflict.choose entries [ ( 1, Just "Late, 7 min" ), ( 2, Just "Present" ) ] yours
                    |> List.map (\r -> ( r.status, r.minutes ))
                    |> Expect.equal [ ( Late, Just 7 ), ( Present, Nothing ), ( Absent, Nothing ) ]
        ]
