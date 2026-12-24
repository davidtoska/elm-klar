module Copy.Inbox exposing (ack, ackRule, ackService, acked, alertCount, allClear, chartTitle, declare, declareTitle, emptyHint, emptyTitle, group, heldBy, label, measured, moreActions, notifyOnly, open, openIncident, openRule, pageAlerts, pagedAway, silence, silenceName, silenced, subtitle)

{-| The words of the alert inbox (screen 10). Both languages sit next to each other so that a text changes in one place.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


subtitle : Locale -> String
subtitle l =
    pick l "What needs somebody now: open incidents, and alerts that page nobody. The most urgent is first." "Det som trenger noen nå: åpne hendelser, og varsler som ikke tilkaller noen. Det som haster mest, står først."


label : Locale -> String
label l =
    pick l "Alerts and incidents" "Varsler og hendelser"


group : Locale -> String
group l =
    pick l "Alert inbox" "Varselinnboks"


ack : Locale -> String
ack l =
    pick l "Acknowledge" "Bekreft"


ackService : Locale -> Maybe ( Int, String ) -> String
ackService l many =
    case many of
        Just ( n, name ) ->
            pick l ("Acknowledge all " ++ String.fromInt n ++ " for " ++ name) ("Bekreft alle " ++ String.fromInt n ++ " for " ++ name)

        Nothing ->
            pick l "Acknowledge all for the service" "Bekreft alle for tjenesten"


ackRule : Locale -> String
ackRule l =
    pick l "Acknowledge this rule on every service" "Bekreft denne regelen på alle tjenester"


moreActions : Locale -> String
moreActions l =
    pick l "More ways to acknowledge" "Flere måter å bekrefte på"


acked : Locale -> Int -> String -> String
acked l n what =
    if n == 1 then
        pick l ("Acknowledged: " ++ what ++ ".") ("Bekreftet: " ++ what ++ ".")

    else
        pick l ("Acknowledged " ++ String.fromInt n ++ " alerts.") ("Bekreftet " ++ String.fromInt n ++ " varsler.")


silence : Locale -> String
silence l =
    pick l "Silence for 1 h" "Demp i 1 t"


silenceName : Locale -> String -> String -> String
silenceName l rule service =
    pick l "From the inbox: " "Fra innboksen: " ++ service ++ ", " ++ rule |> String.left 120


silenced : Locale -> String -> String
silenced l service =
    pick l ("Silenced for 1 hour on " ++ service ++ ". See Silences to end it.") ("Dempet i 1 time på " ++ service ++ ". Se Dempinger for å avslutte.")


declare : Locale -> String
declare l =
    pick l "Declare incident" "Erklær hendelse"


declareTitle : String -> String -> String
declareTitle rule service =
    String.left 140 (service ++ ": " ++ rule)


openRule : Locale -> String
openRule l =
    pick l "Open rule" "Åpne regelen"


openIncident : Locale -> String
openIncident l =
    pick l "Open incident" "Åpne hendelsen"


emptyTitle : Locale -> String
emptyTitle l =
    pick l "Nothing is firing." "Ingenting er utløst."


emptyHint : Locale -> String
emptyHint l =
    pick l "New alerts and incidents show up here by themselves." "Nye varsler og hendelser dukker opp her av seg selv."


allClear : Locale -> String
allClear l =
    pick l "See the alert rules" "Se varselreglene"


alertCount : Locale -> Int -> String
alertCount l n =
    case n of
        0 ->
            pick l "no alerts" "ingen varsler"

        1 ->
            pick l "1 alert" "1 varsel"

        _ ->
            String.fromInt n ++ pick l " alerts" " varsler"


measured : Locale -> String -> String
measured l metric =
    pick l (metric ++ " when it fired") (metric ++ " da det ble utløst")


open : Locale -> String
open l =
    pick l "Open" "Åpne"


chartTitle : Locale -> String -> String
chartTitle l metric =
    pick l (metric ++ ", last 30 minutes") (metric ++ ", siste 30 minutter")


pageAlerts : Locale -> String
pageAlerts l =
    pick l "Its alerts" "Varslene i hendelsen"


heldBy : Locale -> String -> String
heldBy l name =
    pick l ("Acknowledged by " ++ name) ("Bekreftet av " ++ name)


notifyOnly : Locale -> String
notifyOnly l =
    pick l "Pages nobody" "Tilkaller ingen"


pagedAway : Locale -> String
pagedAway l =
    pick l "Its incident is over, but the alert still fires" "Hendelsen er over, men varselet er fortsatt utløst"
