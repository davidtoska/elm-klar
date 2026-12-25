module Ui.Calibration exposing
    ( Saved(..)
    , bucket
    , distribution
    , guide
    , nineBox
    , onlyManager
    , percentages
    , savedAs
    )

{-| The numbers behind the two charts of the calibration screen (21). They are worked out
from the rows as the grid has them, typed values included, so the charts follow an unsaved
change.
-}

import Api.Calibration exposing (Row)


{-| What a save held: a rating (or a potential) in every row, only notes, or some of each.
-}
type Saved
    = Ratings
    | Notes
    | Mixed


savedAs : List Row -> List Row -> Saved
savedAs before sent =
    let
        rated row =
            List.any (\r -> r.employeeId == row.employeeId && (r.final /= row.final || r.potential /= row.potential)) before
    in
    if List.all rated sent then
        Ratings

    else if List.any rated sent then
        Mixed

    else
        Notes


{-| The share of each final rating the guide asks for, in percent (ratings 1 to 5).
-}
guide : List Float
guide =
    [ 5, 20, 50, 20, 5 ]


{-| How many people have each final rating 1 to 5. A rating outside 1-5 counts for none.
-}
distribution : List Row -> List Int
distribution rows =
    List.map (\rating -> List.length (List.filter (\r -> r.final == rating) rows)) [ 1, 2, 3, 4, 5 ]


percentages : List Int -> List Float
percentages counts =
    let
        total =
            List.sum counts
    in
    if total == 0 then
        List.map (\_ -> 0) counts

    else
        List.map (\n -> toFloat (round (toFloat n * 1000 / toFloat total)) / 10) counts


{-| The rating in three steps: 0 low (1-2), 1 middle (3), 2 high (4-5); Nothing for no rating.
-}
bucket : Int -> Maybe Int
bucket final =
    if final >= 1 && final <= 2 then
        Just 0

    else if final == 3 then
        Just 1

    else if final >= 4 && final <= 5 then
        Just 2

    else
        Nothing


{-| The nine-box as counts: three rows (high, medium, low potential, top to bottom), each
with three columns (rating low, middle, high). People without a potential are left out.
-}
nineBox : List Row -> List (List Int)
nineBox rows =
    List.map
        (\potential ->
            List.map
                (\b -> List.length (List.filter (\r -> r.potential == potential && bucket r.final == Just b) rows))
                [ 0, 1, 2 ]
        )
        [ "high", "medium", "low" ]


{-| Only the people of one manager (0: everyone).
-}
onlyManager : Int -> List Row -> List Row
onlyManager manager rows =
    if manager == 0 then
        rows

    else
        List.filter (\r -> r.managerId == manager) rows
