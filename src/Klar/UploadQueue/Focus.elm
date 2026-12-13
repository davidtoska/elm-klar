module Klar.UploadQueue.Focus exposing (targets)

{-| Where focus goes after a row of an upload queue is removed: kept apart from
`Klar.UploadQueue` so it can be tested without widening the public API.
-}

import Set


{-| The DOM ids `UploadQueue.focusNext` tries, in order: the buttons of the row
after the removed one, the buttons of the row before it, then the queue itself.
`keys` are the row keys before the removal. With duplicate keys or an unknown
key it is the queue alone.
-}
targets : { queueId : String, keys : List String, removed : String } -> List String
targets { queueId, keys, removed } =
    let
        before =
            takeWhile ((/=) removed) keys

        after =
            List.drop 1 (List.drop (List.length before) keys)

        rowButtons rowKey =
            List.map (\name -> queueId ++ "-" ++ rowKey ++ "-" ++ name) [ "start", "retry", "cancel", "remove" ]

        distinct =
            Set.size (Set.fromList keys) == List.length keys
    in
    if distinct && List.member removed keys then
        (List.head after |> Maybe.map rowButtons |> Maybe.withDefault [])
            ++ (List.head (List.reverse before) |> Maybe.map rowButtons |> Maybe.withDefault [])
            ++ [ queueId ]

    else
        [ queueId ]


takeWhile : (a -> Bool) -> List a -> List a
takeWhile predicate list =
    case list of
        x :: rest ->
            if predicate x then
                x :: takeWhile predicate rest

            else
                []

        [] ->
            []
