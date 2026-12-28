module Copy.Paging exposing (acknowledge, acknowledged, bannerLine, commander, markFailed, nobodyLeft, notifications, paged, pagedPrefix, severity)

{-| The texts of the shell's paging signals (S19): the banner, the title prefix and the bell; and what the incident's menu
answers.
-}

import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote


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


{-| A mark or a dismissal that failed, and why. When the answer never came it may have gone through.
-}
markFailed : Locale -> Remote.Problem -> String
markFailed l problem =
    (if List.member (Remote.kind problem) [ Remote.network, Remote.timeout ] then
        pick l "It is not certain that the notifications were changed. " "Det er ikke sikkert at varslene ble endret. "

     else
        pick l "The notifications were not changed. " "Varslene ble ikke endret. "
    )
        ++ (Remote.detail l problem |> Maybe.withDefault (Remote.title l problem))


{-| After Escalate now and Add responder: who was paged. A person who was added has no level (0).
-}
paged : Locale -> { name : String, level : Int } -> String
paged l p =
    pick l "Paged " "Varslet "
        ++ p.name
        ++ (if p.level > 0 then
                pick l " (level " " (nivå " ++ String.fromInt p.level ++ ")"

            else
                ""
           )
        ++ "."


nobodyLeft : Locale -> String
nobodyLeft l =
    pick l "Nobody was paged: no level has anyone left." "Ingen ble varslet: ingen nivåer har flere å varsle."


commander : Locale -> String -> String
commander l name =
    pick l (name ++ " leads the incident.") (name ++ " leder hendelsen.")


severity : Locale -> String -> String -> String
severity l incident level =
    pick l (incident ++ " is now " ++ level ++ ".") (incident ++ " er nå " ++ level ++ ".")
