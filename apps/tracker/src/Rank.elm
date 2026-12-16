module Rank exposing (Neighbour(..), field, moved, neighbour, value)

{-| Which neighbour the server is told about after a drag. `POST /api/issues/<id>/rank` takes
`{before: id}` or `{after: id}`: the issue that now sits below the moved one when there is one,
else the one above. The list is the ids in the order the person left them.
-}

import Json.Encode as E


type Neighbour
    = Before Int
    | After Int


{-| The neighbour to send for `id` in the new order: the next one (`Before`), or at the end of the
list the previous one (`After`). A list with no other issue has none.
-}
neighbour : Int -> List Int -> Maybe Neighbour
neighbour id order =
    if not (List.member id order) then
        Nothing

    else
        neighbourIn id order


neighbourIn : Int -> List Int -> Maybe Neighbour
neighbourIn id order =
    case dropUntil id order of
        _ :: next :: _ ->
            Just (Before next)

        _ ->
            takeUntil id order |> lastOf |> Maybe.map After


{-| The issue that moved between two orders of the same issues: the one whose removal makes them equal.
-}
moved : List Int -> List Int -> Maybe Int
moved old new =
    if old == new || List.length old /= List.length new then
        Nothing

    else
        firstDifference old new
            |> Maybe.andThen
                (\( a, b ) ->
                    if without a old == without a new then
                        Just a

                    else if without b old == without b new then
                        Just b

                    else
                        Nothing
                )


{-| The name the server's body uses for a neighbour, and its id.
-}
field : Neighbour -> String
field n =
    case n of
        Before _ ->
            "before"

        After _ ->
            "after"


value : Neighbour -> E.Value
value n =
    case n of
        Before id ->
            E.int id

        After id ->
            E.int id


firstDifference : List Int -> List Int -> Maybe ( Int, Int )
firstDifference a b =
    case ( a, b ) of
        ( x :: xs, y :: ys ) ->
            if x == y then
                firstDifference xs ys

            else
                Just ( x, y )

        _ ->
            Nothing


without : Int -> List Int -> List Int
without id =
    List.filter (\other -> other /= id)


lastOf : List a -> Maybe a
lastOf list =
    List.reverse list |> List.head


takeUntil : Int -> List Int -> List Int
takeUntil id ids =
    case ids of
        first :: more ->
            if first == id then
                []

            else
                first :: takeUntil id more

        [] ->
            []


dropUntil : Int -> List Int -> List Int
dropUntil id ids =
    case ids of
        first :: more ->
            if first == id then
                ids

            else
                dropUntil id more

        [] ->
            []
