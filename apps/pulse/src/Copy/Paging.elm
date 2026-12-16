module Copy.Paging exposing (acknowledge, acknowledged, bannerLine, notifications, pagedPrefix)

{-| The texts of the shell's paging signals (S19): the banner, the title prefix and the bell.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


{-| `(1) Paged ·` before the page title while pages wait for this person.
-}
pagedPrefix : Locale -> Int -> String
pagedPrefix l n =
    "(" ++ String.fromInt n ++ ") " ++ pick l "Paged" "Varslet" ++ " · "


bannerLine : Locale -> { number : Int, title : String, more : Int } -> String
bannerLine l p =
    pick l "You are being paged for " "Du blir varslet for "
        ++ "INC-"
        ++ String.fromInt p.number
        ++ ": "
        ++ p.title
        ++ (if p.more > 0 then
                pick l (" (and " ++ String.fromInt p.more ++ " more)") (" (og " ++ String.fromInt p.more ++ " til)")

            else
                ""
           )


acknowledge : Locale -> String
acknowledge l =
    pick l "Acknowledge" "Kvitter"


acknowledged : Locale -> Int -> String
acknowledged l n =
    pick l "Acknowledged INC-" "Kvitterte INC-" ++ String.fromInt n


notifications : Locale -> String
notifications l =
    pick l "Notifications" "Varsler"
