module Copy.Exceptions exposing
    ( ackAll
    , ackAllDone
    , ackAllGone
    , ackAllNone
    , clock
    , freeRoom
    , kind
    , queueLabel
    , remaining
    , resolutionName
    , resolved
    , severity
    , status
    , title
    , word
    )

{-| The texts of the exception queue (plan screen 15), in Norwegian and English. `word` holds the
short labels by name; an unknown name answers itself, so a missing text shows in the route sweep.
-}

import Copy exposing (pick)
import Copy.Routes as Routes
import Klar.Locale exposing (Locale)


title : Locale -> String
title locale =
    pick locale "Avvik" "Exceptions"


queueLabel : Locale -> String
queueLabel locale =
    pick locale "Avvik som venter" "Exceptions to work"


kind : Locale -> String -> String
kind locale code =
    case code of
        "failedDelivery" ->
            pick locale "Mislykket levering" "Failed delivery"

        "addressProblem" ->
            pick locale "Adresseproblem" "Address problem"

        "damaged" ->
            pick locale "Skadet" "Damaged"

        "refused" ->
            pick locale "Nektet mottatt" "Refused"

        "lateRisk" ->
            pick locale "Fare for forsinkelse" "Late risk"

        "vehicleBreakdown" ->
            pick locale "Kjøretøy havarert" "Vehicle breakdown"

        "driverAbsent" ->
            pick locale "Sjåfør borte" "Driver absent"

        "vehicleUnavailable" ->
            pick locale "Kjøretøy utilgjengelig" "Vehicle unavailable"

        "missingProof" ->
            pick locale "Manglende bevis" "Missing proof"

        "cashDifference" ->
            pick locale "Kontantdifferanse" "Cash difference"

        "parcelsMissing" ->
            pick locale "Kolli manglet ved henting" "Parcels missing at pickup"

        other ->
            other


severity : Locale -> String -> String
severity locale code =
    case code of
        "high" ->
            pick locale "Høy" "High"

        "medium" ->
            pick locale "Middels" "Medium"

        "low" ->
            pick locale "Lav" "Low"

        other ->
            other


status : Locale -> String -> String
status locale code =
    case code of
        "open" ->
            pick locale "Åpen" "Open"

        "acknowledged" ->
            pick locale "Kvittert" "Acknowledged"

        "resolved" ->
            pick locale "Løst" "Resolved"

        other ->
            other


{-| A route that can take stops: where it stands and what it has room for.
-}
freeRoom : Locale -> String -> String -> String
freeRoom locale routeStatus free =
    Routes.statusName locale routeStatus ++ ", " ++ pick locale (free ++ " ledig") (free ++ " free")


remaining : Locale -> Int -> String -> String -> String
remaining locale seq order recipient =
    pick locale "Stopp " "Stop " ++ String.fromInt seq ++ ": " ++ order ++ ", " ++ recipient


resolutionName : Locale -> String -> String
resolutionName locale code =
    case code of
        "newAttempt" ->
            pick locale "Nytt forsøk" "New attempt"

        "returnToSender" ->
            pick locale "Send i retur" "Return to sender"

        "hold" ->
            pick locale "Sett på vent" "Put on hold"

        "resequence" ->
            pick locale "Endre rekkefølge" "Change the sequence"

        "moveStop" ->
            pick locale "Flytt stoppet" "Move the stop"

        "informRecipient" ->
            pick locale "Varsle mottaker" "Inform the recipient"

        "reached" ->
            pick locale "Sjåføren kom fram til stoppet" "The driver reached the stop"

        "reassign" ->
            pick locale "Bytt mannskap" "Change crew"

        "rescue" ->
            pick locale "Overfør stoppene" "Hand over the stops"

        "cancelRoute" ->
            pick locale "Avlys ruten" "Cancel the route"

        "noted" ->
            pick locale "Notert" "Noted"

        "credit" ->
            pick locale "Kreditt" "Credit"

        "cancelled" ->
            pick locale "Ordren ble avlyst" "The order was cancelled"

        other ->
            other


clock : Locale -> Int -> String
clock locale minutes =
    if minutes >= 0 then
        pick locale ("Frist om " ++ duration locale minutes) ("Due in " ++ duration locale minutes)

    else
        pick locale (duration locale (negate minutes) ++ " over fristen") (duration locale (negate minutes) ++ " over")


duration : Locale -> Int -> String
duration locale minutes =
    if minutes >= 120 then
        String.fromInt (minutes // 60) ++ pick locale " t" " h"

    else
        String.fromInt minutes ++ " min"


ackAll : Locale -> String
ackAll locale =
    pick locale "Kvitter alle viste" "Acknowledge all shown"


{-| What "Acknowledge all shown" did: `high` were left out because of their severity, `gone` were not open any more.
-}
ackAllDone : Locale -> { done : Int, high : Int, gone : Int } -> String
ackAllDone locale { done, high, gone } =
    let
        skipped n norwegian english =
            if n == 0 then
                ""

            else
                pick locale
                    (", " ++ String.fromInt n ++ " hoppet over (" ++ norwegian ++ ")")
                    (", " ++ String.fromInt n ++ " skipped (" ++ english ++ ")")
    in
    String.fromInt done
        ++ pick locale " kvittert" " acknowledged"
        ++ skipped high "høy alvorlighet" "high severity"
        ++ skipped gone "ikke lenger åpne" "no longer open"


{-| All that were asked for were acknowledged or resolved already.
-}
ackAllGone : Locale -> String
ackAllGone locale =
    pick locale "Ingen kvittert: avvikene var ikke lenger åpne." "None acknowledged: the exceptions were no longer open."


{-| Nothing in the list could be acknowledged together; `high` are open and of high severity.
-}
ackAllNone : Locale -> Int -> String
ackAllNone locale high =
    if high == 0 then
        pick locale "Ingen åpne avvik å kvittere her." "There are no open exceptions to acknowledge here."

    else if high == 1 then
        pick locale "Ingen kvittert. Det åpne avviket har høy alvorlighet: åpne det for å kvittere." "None acknowledged. The open exception is of high severity: open it to acknowledge it."

    else
        pick locale
            ("Ingen kvittert. De " ++ String.fromInt high ++ " åpne avvikene har høy alvorlighet: åpne dem ett og ett for å kvittere.")
            ("None acknowledged. The " ++ String.fromInt high ++ " open exceptions are of high severity: open them one at a time to acknowledge them.")


resolved : Locale -> String -> String
resolved locale number =
    pick locale ("Avvik " ++ number ++ " er løst") ("Exception " ++ number ++ " resolved")


word : Locale -> String -> String
word locale name =
    case name of
        "mine" ->
            pick locale "Mine" "Mine"

        "depots" ->
            pick locale "Mine depoter" "My depots"

        "all" ->
            pick locale "Alle" "All"

        "statusFilter" ->
            pick locale "Status" "Status"

        "unresolved" ->
            pick locale "Åpne og kvitterte" "Open and acknowledged"

        "scope" ->
            pick locale "Vis" "Show"

        "acknowledge" ->
            pick locale "Kvitter" "Acknowledge"

        "resolve" ->
            pick locale "Løs avviket" "Resolve"

        "resolution" ->
            pick locale "Løsning" "Resolution"

        "noQueue" ->
            pick locale "Ingen avvik venter" "Nothing is waiting"

        "noQueueBody" ->
            pick locale "Køen er tom for dette utvalget." "The queue is empty for this selection."

        "pickOne" ->
            pick locale "Velg et avvik i listen." "Choose an exception in the list."

        "order" ->
            pick locale "Ordre" "Order"

        "recipient" ->
            pick locale "Mottaker" "Recipient"

        "route" ->
            pick locale "Rute" "Route"

        "depot" ->
            pick locale "Depot" "Depot"

        "parcels" ->
            pick locale "Kolli" "Parcels"

        "assigned" ->
            pick locale "Tildelt" "Assigned"

        "nobody" ->
            pick locale "Ingen" "Nobody"

        "attempts" ->
            pick locale "Forsøk" "Attempts"

        "date" ->
            pick locale "Ny dato" "New date"

        "from" ->
            pick locale "Vindu fra" "Window from"

        "to" ->
            pick locale "Vindu til" "Window to"

        "note" ->
            pick locale "Notat" "Note"

        "rescueHint" ->
            pick locale "Kjøretøyene møtes, og varene flyttes. Hvert stopp har fått ruten med minst ekstra kjøring som ikke bryter en regel." "The vehicles meet and the goods change hands. Each stop has the route with the least extra driving that breaks no rule."

        "rescueNone" ->
            pick locale "Ingen rute kan ta stoppet uten å bryte en regel" "No route can take this stop without breaking a rule"

        "rescueBack" ->
            pick locale "Tilbake til depotet" "Back to the depot"

        "rescueBackText" ->
            pick locale "Ordren blir ny igjen og venter i dagsplanen" "The order is new again and waits in the day plan"

        "rescueAll" ->
            pick locale "Rute som tar alle stoppene" "Route that takes all the stops"

        "cooledVehicle" ->
            pick locale "kjølebil" "refrigerated"

        "cooled" ->
            pick locale "kjølevarer" "chilled"

        "target" ->
            pick locale "Rute som tar stoppet" "Route that takes the stop"

        "driver" ->
            pick locale "Ny sjåfør" "New driver"

        "vehicle" ->
            pick locale "Ny bil" "New vehicle"

        "amount" ->
            pick locale "Beløp (NOK)" "Amount (NOK)"

        "amountUnread" ->
            pick locale "Skriv beløpet som et tall over 0, for eksempel 250." "Write the amount as a number above 0, for example 250."

        "message" ->
            pick locale "Meldingen som registreres til mottakeren" "The message recorded for the recipient"

        "openSequence" ->
            pick locale "Åpne rekkefølgen" "Open the sequence editor"

        "openOrder" ->
            pick locale "Åpne ordren" "Open the order"

        "sequenceHint" ->
            pick locale "Avviket lukkes av seg selv når estimatet igjen er innenfor vinduet." "The exception closes itself when the estimate is inside the window again."

        "cancelHint" ->
            pick locale "Ruten avlyses og ordrene går tilbake til ny." "The route is cancelled and its orders go back to new."

        "refresh" ->
            pick locale "Oppdater" "Refresh"

        "loadMore" ->
            pick locale "Last flere" "Load more"

        "export" ->
            pick locale "Last ned CSV" "Download CSV"

        "keys" ->
            pick locale "Tasten a kvitterer valgt avvik. Tasten r går til løsningen, som du så velger og bekrefter." "The key a acknowledges the chosen exception. The key r goes to its resolution, which you then choose and confirm."

        "noPermission" ->
            pick locale "Du har ikke tillatelse til å løse avvik." "You may not resolve exceptions."

        "nothingChosen" ->
            pick locale "Ingen løsning kan velges nå." "No resolution can be chosen now."

        "resolvedBy" ->
            pick locale "Løst av" "Resolved by"

        other ->
            other
