module Klar.Internal.Removal exposing (neighbour)

{-| Where focus goes when a row is removed: the next row, else the one before.
-}

import Set


{-| The key of the row that takes the focus when the row with `removed` goes, from
the keys of the rows as they were before: the next one, else the one before.
Nothing when the keys are not distinct, when `removed` is not among them, or when
it was the only row.
-}
neighbour : List String -> String -> Maybe String
neighbour keys removed =
    if Set.size (Set.fromList keys) /= List.length keys || not (List.member removed keys) then
        Nothing

    else
        let
            before =
                takeBefore removed keys
        in
        case List.drop (List.length before + 1) keys of
            next :: _ ->
                Just next

            [] ->
                List.head (List.reverse before)


takeBefore : String -> List String -> List String
takeBefore stop list =
    case list of
        x :: rest ->
            if x == stop then
                []

            else
                x :: takeBefore stop rest

        [] ->
            []
