module Route.Inbox exposing (isSaved, known, views)

{-| The view in an inbox address: one of the five built-in views, or the key of a saved
view (`v12`, `seed-1`), which the server looks up.
-}


{-| The built-in views, in the order of the tabs.
-}
views : List String
views =
    [ "needsReply", "mine", "unassigned", "breaching", "snoozed" ]


isSaved : String -> Bool
isSaved view =
    not (List.member view views)


{-| Whether the text can be a view at all; anything else is an unknown address.
-}
known : String -> Bool
known view =
    let
        numbered prefix =
            String.startsWith prefix view && String.toInt (String.dropLeft (String.length prefix) view) /= Nothing
    in
    List.member view views || numbered "v" || numbered "seed-"
