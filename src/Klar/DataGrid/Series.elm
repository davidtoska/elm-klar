module Klar.DataGrid.Series exposing (decimal, step, whole)

{-| Series fill for the DataGrid's fill handle, as a spreadsheet extends 1, 2 into 3, 4, 5:
two or more values with one step between each and the next make a series, and the
values beyond the source follow it. The grid reads its cells' texts into numbers (amounts
in minor units, dates as epoch days) and writes the values back as the column shows them;
this module only knows numbers.

A value's place is counted from the first value of the source (0): the cells after the
source are at the source's length and on, the cells before it at -1, -2 ...

-}


{-| The step of an arithmetic series: `Just` the difference when there are two or more
values and every value is the one before it plus that difference, else `Nothing` (a
single value, or values that do not step evenly). Equal values step by 0.

    step [ 1, 2 ] == Just 1

    step [ 10, 20, 30 ] == Just 10

    step [ 1, 2, 4 ] == Nothing

-}
step : List Int -> Maybe Int
step values =
    case values of
        a :: b :: rest ->
            if steps (b - a) (b :: rest) then
                Just (b - a)

            else
                Nothing

        _ ->
            Nothing


steps : Int -> List Int -> Bool
steps d values =
    case values of
        a :: ((b :: _) as rest) ->
            b - a == d && steps d rest

        _ ->
            True


{-| The series the values make, as the value at a place (0 is the first value, -1 the
one before it), or `Nothing` when they make none (see `step`).

    Maybe.map (\at -> List.map at [ 2, 3, -1 ]) (whole [ 1, 2 ]) == Just [ 3, 4, 0 ]

-}
whole : List Int -> Maybe (Int -> Int)
whole values =
    Maybe.map2 (\start d i -> start + i * d) (List.head values) (step values)


{-| `whole` for numbers with decimals: the values are compared and extended at the most
decimals any of them has (at most 10), so 0.1, 0.2 goes on with 0.3 and not
0.30000000000000004. `Nothing` also for values too large to count exactly.
-}
decimal : List Float -> Maybe (Int -> Float)
decimal values =
    let
        p =
            List.foldl (\v acc -> max acc (places v)) 0 values

        scale =
            10 ^ toFloat p

        scaled =
            List.map (\v -> v * scale) values
    in
    if List.any (\v -> isNaN v || isInfinite v || abs v > 4.0e15) scaled then
        Nothing

    else
        whole (List.map round scaled)
            |> Maybe.map (\at i -> toFloat (at i) / scale)


{-| The fewest decimals (at most 10) that write the value exactly.
-}
places : Float -> Int
places value =
    placesFrom 0 value


placesFrom : Int -> Float -> Int
placesFrom p value =
    let
        scale =
            10 ^ toFloat p
    in
    if p >= 10 || toFloat (round (value * scale)) / scale == value then
        p

    else
        placesFrom (p + 1) value
