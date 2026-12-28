module Klar.AppShell.Helpers exposing
    ( contentId
    , firstJust
    , initials
    , isJust
    , menuButtonId
    , searchId
    , sidebarId
    , spaceStep
    )

{-| Small pure helpers of `Klar.AppShell`: element ids, initials, the spacing scale. Not exposed.
-}


contentId : String -> String
contentId shellId =
    shellId ++ "-content"


sidebarId : String -> String
sidebarId shellId =
    shellId ++ "-sidebar"


searchId : String -> String
searchId shellId =
    shellId ++ "-search"


menuButtonId : String -> String
menuButtonId shellId =
    shellId ++ "-menu"


{-| "Ada Lovelace" -> "AL", "Ada" -> "A"
-}
initials : String -> String
initials name =
    let
        words =
            String.words (String.trim name)

        first word =
            String.left 1 word |> String.toUpper
    in
    case ( List.head words, List.head (List.reverse words) ) of
        ( Just a, Just b ) ->
            if a == b then
                first a

            else
                first a ++ first b

        _ ->
            "?"


{-| The nearest step of the 4px spacing scale (1 to 6, 8, 10, 12).
-}
spaceStep : Int -> Int
spaceStep n =
    if n == 7 then
        6

    else if n == 9 then
        8

    else if n == 11 then
        10

    else
        clamp 1 12 n


firstJust : Maybe a -> Maybe a -> Maybe a
firstJust first second =
    case first of
        Just _ ->
            first

        Nothing ->
            second


isJust : Maybe a -> Bool
isJust maybe =
    case maybe of
        Just _ ->
            True

        Nothing ->
            False
