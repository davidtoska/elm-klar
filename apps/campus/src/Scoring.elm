module Scoring exposing (Frame, categoryAverages, classAverage, flagSummary, frame, hasExtraDecimals, markOfRow, percentOfRow, percentText, scoresOf)

{-| The pure part of the gradebook grid (S16): the preview of a row from its typed values, the class
average after a save, the flags column and the one-decimal rule. All arithmetic is `Grading`'s.
-}

import Api.Gradebook exposing (Assessment, Category)
import Api.Scores exposing (Row)
import Dict exposing (Dict)
import Grading
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


type alias Frame =
    { categories : List Grading.Category
    , assessments : List Grading.Assessment
    , bands : List Grading.Band
    }


frame : List Category -> List Assessment -> List Grading.Band -> Frame
frame categories assessments bands =
    { categories = List.map (\c -> { id = c.id, weight = c.weight, dropLowest = c.dropLowest }) categories
    , assessments =
        List.indexedMap
            (\position a -> { id = a.id, categoryId = a.categoryId, maxX10 = a.maxPointsX10, position = position, counts = a.counts })
            assessments
    , bands = bands
    }


scoresOf : Row -> Dict Int Grading.Score
scoresOf row =
    Dict.map (\_ cell -> { pointsX10 = Maybe.map (\p -> round (p * 10)) cell.points, flag = cell.flag }) row.scores


{-| The weighted result of a row in basis points.
-}
percentOfRow : Frame -> Row -> Maybe Int
percentOfRow f row =
    Grading.courseBp f.categories f.assessments (scoresOf row)


markOfRow : Frame -> Row -> String
markOfRow f row =
    percentOfRow f row
        |> Maybe.map (\bp -> Grading.markOf f.bands (Grading.shownTenths bp))
        |> Maybe.withDefault ""


{-| "71.4 %": the percent as the screen shows it, one decimal.
-}
percentText : Locale -> Maybe Int -> String
percentText locale maybeBp =
    case maybeBp of
        Just bp ->
            Format.decimal locale 1 (toFloat (Grading.shownTenths bp) / 10) ++ " %"

        Nothing ->
            ""


{-| The class average in basis points, rounded half up as the server does (`2 * sum + n) / (2 * n)`).
-}
classAverage : Frame -> List Row -> Maybe Int
classAverage f rows =
    let
        results =
            List.filterMap (percentOfRow f) rows

        n =
            List.length results
    in
    if n == 0 then
        Nothing

    else
        Just ((2 * List.sum results + n) // (2 * n))


{-| "1 missing, 1 excused" for the read-only Flags column.
-}
flagSummary : Locale -> Row -> String
flagSummary locale row =
    let
        count flag =
            row.scores |> Dict.values |> List.filter (\c -> c.flag == flag) |> List.length

        part flag nb en =
            case count flag of
                0 ->
                    Nothing

                n ->
                    Just (String.fromInt n ++ " " ++ Locale.pick locale { nb = nb, en = en })
    in
    [ part "missing" "mangler" "missing", part "excused" "fritatt" "excused", part "late" "sent" "late" ]
        |> List.filterMap identity
        |> String.join ", "


{-| A score has at most one decimal: 7.5 yes, 7.25 no.
-}
hasExtraDecimals : Float -> Bool
hasExtraDecimals value =
    abs (value * 10 - toFloat (round (value * 10))) > 0.001


{-| The average of each category for one row, in basis points: the same arithmetic as the course result with
that category alone at full weight. `Nothing` when nothing in the category counts yet.
-}
categoryAverages : Frame -> Row -> List ( Int, Maybe Int )
categoryAverages f row =
    List.map
        (\c ->
            ( c.id
            , Grading.courseBp [ { c | weight = 100 } ] f.assessments (scoresOf row)
            )
        )
        f.categories
