module Split exposing (Problem(..), Range, Weight, even, firstPercent, problem, ranges, setWeight, total, twoWay)

{-| A percentage split (F2): weights per variation, whole numbers that sum to 100. A tenant falls in
the range of the variation whose cumulative slot holds its bucket, in the listed order, which is the
rule the server's evaluator follows (section 3, "Percentage bucket").
-}


type alias Weight =
    { variation : String, weight : Int }


type alias Range =
    { variation : String, from : Int, to : Int }


{-| Cumulative ranges in the listed order: 25 / 75 gives [0, 25) and [25, 100).
-}
ranges : List Weight -> List Range
ranges weights =
    weights
        |> List.foldl
            (\w ( from, acc ) -> ( from + w.weight, { variation = w.variation, from = from, to = from + w.weight } :: acc ))
            ( 0, [] )
        |> Tuple.second
        |> List.reverse


total : List Weight -> Int
total weights =
    List.sum (List.map .weight weights)


type Problem
    = Negative
    | TooLarge
    | SumIsNot100 Int


{-| What is wrong with a split, if anything: the sum rule and the bounds of one weight.
-}
problem : List Weight -> Maybe Problem
problem weights =
    if List.any (\w -> w.weight < 0) weights then
        Just Negative

    else if List.any (\w -> w.weight > 100) weights then
        Just TooLarge

    else if total weights /= 100 then
        Just (SumIsNot100 (total weights))

    else
        Nothing


{-| A two-variation split from the share of the first one, clamped to 0-100.
-}
twoWay : String -> String -> Int -> List Weight
twoWay first second percent =
    let
        p =
            clamp 0 100 percent
    in
    [ { variation = first, weight = p }, { variation = second, weight = 100 - p } ]


{-| The share of the first variation of a split (0 when the split is empty).
-}
firstPercent : List Weight -> Int
firstPercent weights =
    List.head weights |> Maybe.map .weight |> Maybe.withDefault 0


{-| Sets the weight of one variation and leaves the others alone (the sum rule then says what is
left to place); a weight outside 0-100 is kept, so the problem can name it.
-}
setWeight : String -> Int -> List Weight -> List Weight
setWeight variation weight =
    List.map
        (\w ->
            if w.variation == variation then
                { w | weight = weight }

            else
                w
        )


{-| An even split over the variations; what does not divide goes to the first ones.
-}
even : List String -> List Weight
even variations =
    let
        n =
            List.length variations

        base =
            if n == 0 then
                0

            else
                100 // n

        rest =
            100 - base * n
    in
    List.indexedMap
        (\i v ->
            { variation = v
            , weight =
                if i < rest then
                    base + 1

                else
                    base
            }
        )
        variations
