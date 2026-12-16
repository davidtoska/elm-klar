module ScoringTest exposing (suite)

{-| The pure part of the gradebook grid: previews of typed rows, the class average, flags and the one-decimal rule.
-}

import Api.Gradebook exposing (Assessment, Category)
import Api.Scores exposing (Row)
import Dict
import Expect
import Grading exposing (Band)
import Klar.Locale as Locale
import Scoring
import Test exposing (Test, describe, test)


categories : List Category
categories =
    [ { id = 1, version = 1, name = "Tests", weight = 70, dropLowest = 0 }
    , { id = 2, version = 1, name = "Homework", weight = 30, dropLowest = 0 }
    ]


assessment : Int -> Int -> Int -> Assessment
assessment id category max =
    { id = id, version = 1, categoryId = category, title = "A" ++ String.fromInt id, maxPointsX10 = max, dueOn = Nothing, counts = True, published = True }


assessments : List Assessment
assessments =
    [ assessment 10 1 400, assessment 11 1 400, assessment 12 2 100 ]


bands : List Band
bands =
    [ Band "6" 9000, Band "5" 7700, Band "4" 6200, Band "3" 4700, Band "2" 3300, Band "1" 0 ]


frame : Scoring.Frame
frame =
    Scoring.frame categories assessments bands


row : List ( Int, Maybe Float, String ) -> Row
row scores =
    { studentId = 1
    , number = "S1"
    , name = "Ola Nordmann"
    , scores = scores |> List.map (\( id, points, flag ) -> ( id, { points = points, flag = flag, comment = "", version = 1 } )) |> Dict.fromList
    }


suite : Test
suite =
    describe "Scoring"
        [ test "a full row: 70 % of tests and 30 % of homework" <|
            \_ ->
                -- tests 30/40 and 40/40 = 87.5 %, homework 8/10 = 80 %: 0.7 * 87.5 + 0.3 * 80 = 85.25 -> 8525
                Scoring.percentOfRow frame (row [ ( 10, Just 30, "none" ), ( 11, Just 40, "none" ), ( 12, Just 8, "none" ) ])
                    |> Expect.equal (Just 8525)
        , test "the mark follows the shown tenths" <|
            \_ ->
                Scoring.markOfRow frame (row [ ( 10, Just 30, "none" ), ( 11, Just 40, "none" ), ( 12, Just 8, "none" ) ])
                    |> Expect.equal "5"
        , test "a row without scores has no percent and no mark" <|
            \_ ->
                ( Scoring.percentOfRow frame (row []), Scoring.markOfRow frame (row []) )
                    |> Expect.equal ( Nothing, "" )
        , test "missing counts as zero, excused is left out" <|
            \_ ->
                ( Scoring.percentOfRow frame (row [ ( 10, Just 40, "none" ), ( 11, Nothing, "missing" ) ])
                , Scoring.percentOfRow frame (row [ ( 10, Just 40, "none" ), ( 11, Nothing, "excused" ) ])
                )
                    |> Expect.equal ( Just 5000, Just 10000 )
        , test "typing in a cell moves the preview" <|
            \_ ->
                let
                    saved =
                        row [ ( 10, Just 20, "none" ) ]

                    typed =
                        { saved | scores = Dict.insert 10 { points = Just 40, flag = "none", comment = "", version = 1 } saved.scores }
                in
                ( Scoring.percentOfRow frame saved, Scoring.percentOfRow frame typed )
                    |> Expect.equal ( Just 5000, Just 10000 )
        , test "the class average rounds half up over the rows with a result" <|
            \_ ->
                -- 50.00 % and 100.00 % and a row with nothing: (2 * 15000 + 2) / 4 = 7500
                Scoring.classAverage frame [ row [ ( 10, Just 20, "none" ) ], row [ ( 10, Just 40, "none" ) ], row [] ]
                    |> Expect.equal (Just 7500)
        , test "no result at all gives no average" <|
            \_ -> Scoring.classAverage frame [ row [], row [] ] |> Expect.equal Nothing
        , test "percent text has one decimal in each language" <|
            \_ ->
                ( Scoring.percentText Locale.en (Just 7140), Scoring.percentText Locale.nb (Just 7140), Scoring.percentText Locale.en Nothing )
                    |> Expect.equal ( "71.4 %", "71,4 %", "" )
        , test "the flags column counts each flag" <|
            \_ ->
                Scoring.flagSummary Locale.en (row [ ( 10, Nothing, "missing" ), ( 11, Nothing, "excused" ), ( 12, Nothing, "missing" ) ])
                    |> Expect.equal "2 missing, 1 excused"
        , test "a row without flags has an empty flags column" <|
            \_ -> Scoring.flagSummary Locale.nb (row [ ( 10, Just 5, "none" ) ]) |> Expect.equal ""
        , test "one decimal is allowed, two are not" <|
            \_ ->
                List.map Scoring.hasExtraDecimals [ 7.5, 7, 7.25, 0.1 ]
                    |> Expect.equal [ False, False, True, False ]
        , test "category averages use the category alone: Tests 30/40 and 20/40 is 62.5 %, Homework 5/10 is 50 %" <|
            \_ ->
                Scoring.categoryAverages frame (row [ ( 10, Just 30, "none" ), ( 11, Just 20, "none" ), ( 12, Just 5, "none" ) ])
                    |> Expect.equal [ ( 1, Just 6250 ), ( 2, Just 5000 ) ]
        , test "a category with nothing counted has no average" <|
            \_ ->
                Scoring.categoryAverages frame (row [ ( 12, Just 5, "none" ) ])
                    |> Expect.equal [ ( 1, Nothing ), ( 2, Just 5000 ) ]
        , test "a pending flag changes the projected result: missing counts as zero" <|
            \_ ->
                ( Scoring.percentOfRow frame (row [ ( 10, Just 40, "none" ) ])
                , Scoring.percentOfRow frame (row [ ( 10, Just 40, "none" ), ( 11, Nothing, "missing" ) ])
                )
                    |> Expect.equal ( Just 10000, Just 5000 )
        ]
