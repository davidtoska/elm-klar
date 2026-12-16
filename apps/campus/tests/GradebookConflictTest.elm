module GradebookConflictTest exposing (suite)

{-| The cell conflict of the gradebook: what the resolver shows and which cells take the server's version.
-}

import Api.Gradebook exposing (Assessment)
import Api.Scores exposing (Cell, Row)
import Dict
import Expect
import Klar.Locale as Locale
import Page.GradebookConflict as Conflict
import Test exposing (Test, describe, test)


assessment : Assessment
assessment =
    { id = 7, version = 1, categoryId = 1, title = "Test 4", maxPointsX10 = 600, dueOn = Nothing, counts = True, published = False }


row : Row
row =
    { studentId = 3, number = "S3", name = "Ola Nordmann", scores = Dict.empty }


cell : Maybe Float -> String -> Cell
cell points flag =
    { points = points, flag = flag, comment = "", version = 2 }


entries : List Conflict.Entry
entries =
    Conflict.entries Locale.en
        [ assessment ]
        [ row ]
        { base = [ row ], theirs = [ ( ( 3, 7 ), cell (Just 11) "none" ) ] }
        (\_ -> cell (Just 15) "late")


suite : Test
suite =
    describe "GradebookConflict"
        [ test "an entry is labelled with the assessment and the student and shows the three versions as text" <|
            \_ ->
                entries
                    |> List.map (\e -> [ e.label, e.base, e.yours, e.theirs ])
                    |> Expect.equal [ [ "Test 4, Ola Nordmann", "-", "15, late", "11" ] ]
        , test "the applied text of theirs takes the server's cell" <|
            \_ ->
                Conflict.keepTheirs entries [ ( "3-7", Just "11" ) ]
                    |> List.map .key
                    |> Expect.equal [ ( 3, 7 ) ]
        , test "the applied text of yours takes no server cell" <|
            \_ ->
                Conflict.keepTheirs entries [ ( "3-7", Just "15, late" ) ]
                    |> Expect.equal []
        ]
