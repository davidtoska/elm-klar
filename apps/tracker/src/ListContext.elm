module ListContext exposing (next, previous, step)

{-| The issues of the list the person came from, in the order of the list: the issue page walks
through them with `[` and `]`. Pure, so it is tested without a browser.
-}


{-| The key `offset` places away from `current`, or Nothing at the ends of the list and when the
current issue is not in it.
-}
step : Int -> String -> List String -> Maybe String
step offset current keys =
    case indexOf current keys of
        Just at ->
            if at + offset < 0 then
                Nothing

            else
                keys |> List.drop (at + offset) |> List.head

        Nothing ->
            Nothing


next : String -> List String -> Maybe String
next =
    step 1


previous : String -> List String -> Maybe String
previous =
    step -1


indexOf : String -> List String -> Maybe Int
indexOf wanted keys =
    keys
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, key ) -> key == wanted)
        |> List.head
        |> Maybe.map Tuple.first
