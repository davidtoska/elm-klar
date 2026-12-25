module Queue exposing (after, found)

{-| What the two work queues (invitations and room requests) share: which row comes next after a
decision.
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
