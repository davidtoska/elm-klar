module Queue exposing (after, found, keep, onward)

{-| What the two work queues (invitations and room requests) share: which row comes next after a
decision, and which one is open while the search narrows the list.
-}


{-| The rows after the first one that passes the test.
-}
after : (a -> Bool) -> List a -> List a
after test items =
    case items of
        first :: rest ->
            if test first then
                rest

            else
                after test rest

        [] ->
            []


{-| The row to open after an answer to some of them: the open one when it was not among those, or else the
next one that still waits, from the answered ones on and then from the top.
-}
onward : (a -> String) -> { open : Maybe String, answered : List String } -> (a -> Bool) -> List a -> Maybe String
onward keyOf at waits items =
    let
        next =
            (after (\item -> List.member (keyOf item) at.answered) items ++ items) |> List.filter waits |> List.head |> Maybe.map keyOf
    in
    case at.open of
        Just key ->
            if List.member key at.answered then
                next

            else
                at.open

        Nothing ->
            next


{-| The row to have open among those the search shows: the one that is, or else the first. The buttons and
the keys act on the open row, so it is never one that the list hides; with no hits none is open.
-}
keep : (a -> String) -> List a -> Maybe String -> Maybe String
keep keyOf shown open =
    let
        keys =
            List.map keyOf shown
    in
    case open |> Maybe.map (\key -> List.member key keys) of
        Just True ->
            open

        _ ->
            List.head keys


{-| Is a row with these texts among those the search of the queue shows? The next row is chosen among
them: one that the search hides would open beside a list without it, and be answered by mistake.
-}
found : String -> List String -> Bool
found query texts =
    let
        sought =
            String.toLower (String.trim query)
    in
    sought == "" || List.any (String.toLower >> String.contains sought) texts
