module Copy.Notice exposing (open, reminderTitle, reminderWhen)

{-| The sentences of the notifications, built from their code and data, in English and Norwegian.
-}

import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t l en nb =
    if l == Locale.nb then
        nb

    else
        en


open : Locale -> String
open l =
    t l "Open" "Åpne"


reminderTitle : Locale -> String -> String
reminderTitle l title =
    t l "Soon: " "Snart: " ++ title


{-| "Starts at 10:00 in Galdhøpiggen."
-}
reminderWhen : Locale -> { time : String, place : String } -> String
reminderWhen l when =
    t l "Starts at " "Starter kl. "
        ++ when.time
        ++ (if when.place == "" then
                "."

            else
                " · " ++ when.place
           )
