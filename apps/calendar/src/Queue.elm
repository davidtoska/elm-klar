module Queue exposing (after, found, keep)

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
