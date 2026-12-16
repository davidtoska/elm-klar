module Sprint exposing (idealLine, idealValue)

{-| The ideal line of a sprint's burndown: the committed points down to zero over the working days,
flat over a weekend.
-}


{-| One value per day, given the points to burn and a flag per day that says whether it is a weekend
day. The line is what is left at the end of each day: it falls on working days and stays on weekends.
-}
idealLine : Int -> List Bool -> List Float
idealLine total weekends =
    let
        working =
            List.length (List.filter not weekends)

        step weekend ( done, acc ) =
            let
                nowDone =
                    if weekend then
                        done

                    else
                        done + 1
            in
            ( nowDone, idealValue total working nowDone :: acc )
    in
    List.foldl step ( 0, [] ) weekends
        |> Tuple.second
        |> List.reverse


{-| What is left after `done` of `working` days.
-}
idealValue : Int -> Int -> Int -> Float
idealValue total working done =
    if working <= 0 then
        toFloat total

    else
        toFloat total * toFloat (working - done) / toFloat working
