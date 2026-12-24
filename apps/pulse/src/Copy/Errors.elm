module Copy.Errors exposing (assigned, assigneeColumn, back, byHost, byVersion, cameBack, cameBackAt, changed, deploys, done, events, eventsColumn, firstColumn, ignore, incidents, introduced, introducedUnknown, lastColumn, lead, levelColumn, levelName, newest, no, noEvents, noIncidents, nobody, openLogs, ownCode, perHour, quickBack, quickMine, quickOpen, regressed, regressedField, reopen, resolve, resolveNext, search, serviceColumn, statusColumn, statusName, teamField, titleColumn, trace, unassigned, waiting, weekColumn, yes)

{-| The words of the error groups (screen 29).
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


lead : Locale -> String
lead l =
    pick l "Log lines of the same failure, put together. Events are the lines of the last seven days." "Logglinjer om samme feil, satt sammen. Forekomster er linjene fra de siste sju dagene."


search : Locale -> String
search l =
    pick l "Search errors" "Søk i feil"


titleColumn : Locale -> String
titleColumn l =
    pick l "Error" "Feil"


serviceColumn : Locale -> String
serviceColumn l =
    pick l "Service" "Tjeneste"


teamField : Locale -> String
teamField l =
    pick l "Team" "Team"


levelColumn : Locale -> String
levelColumn l =
    pick l "Level" "Nivå"


eventsColumn : Locale -> String
eventsColumn l =
    pick l "Events" "Forekomster"


weekColumn : Locale -> String
weekColumn l =
    pick l "Seven days" "Sju dager"


firstColumn : Locale -> String
firstColumn l =
    pick l "First seen" "Først sett"


lastColumn : Locale -> String
lastColumn l =
    pick l "Last seen" "Sist sett"


assigneeColumn : Locale -> String
assigneeColumn l =
    pick l "Assigned to" "Tildelt"


statusColumn : Locale -> String
statusColumn l =
    pick l "Status" "Status"


regressedField : Locale -> String
regressedField l =
    pick l "Regressed" "Kommet tilbake"


yes : Locale -> String
yes l =
    pick l "Yes" "Ja"


no : Locale -> String
no l =
    pick l "No" "Nei"


quickOpen : Locale -> String
quickOpen l =
    pick l "Unresolved" "Uløste"


quickBack : Locale -> String
quickBack l =
    pick l "Regressed" "Kommet tilbake"


quickMine : Locale -> String
quickMine l =
    pick l "Mine" "Mine"


resolve : Locale -> String
resolve l =
    pick l "Resolve" "Løs"


resolveNext : Locale -> String
resolveNext l =
    pick l "Resolve in next deploy" "Løs i neste utrulling"


ignore : Locale -> String
ignore l =
    pick l "Ignore" "Ignorer"


reopen : Locale -> String
reopen l =
    pick l "Reopen" "Åpne igjen"


back : Locale -> String
back l =
    pick l "All errors" "Alle feil"


regressed : Locale -> String
regressed l =
    pick l "Regressed" "Kommet tilbake"


introduced : Locale -> String -> String -> String -> String
introduced l s t d =
    pick l ("Introduced in " ++ s ++ " by " ++ t ++ ", " ++ d) ("Innført i " ++ s ++ " av " ++ t ++ ", " ++ d)


introducedUnknown : Locale -> String
introducedUnknown l =
    pick l "Older than the deploys that are kept" "Eldre enn utrullingene som er lagret"


cameBack : Locale -> String -> String -> String
cameBack l s d =
    pick l ("Came back in " ++ s ++ ", " ++ d) ("Kom tilbake i " ++ s ++ ", " ++ d)


cameBackAt : Locale -> String -> String
cameBackAt l d =
    pick l ("Came back " ++ d) ("Kom tilbake " ++ d)


waiting : Locale -> String
waiting l =
    pick l "Resolved. Events before the next deploy of the service do not bring it back." "Løst. Forekomster før neste utrulling av tjenesten henter den ikke fram igjen."


trace : Locale -> String
trace l =
    pick l "Stack trace" "Kallstabel"


ownCode : Locale -> String
ownCode l =
    pick l "The marked line is the service's own code." "Den markerte linjen er tjenestens egen kode."


perHour : Locale -> String
perHour l =
    pick l "Events per hour and deploys, 48 hours" "Forekomster per time og utrullinger, 48 timer"


events : Locale -> String
events l =
    pick l "Events" "Forekomster"


deploys : Locale -> String
deploys l =
    pick l "Deploys" "Utrullinger"


byHost : Locale -> String
byHost l =
    pick l "By host" "Per vert"


byVersion : Locale -> String
byVersion l =
    pick l "By version" "Per versjon"


newest : Locale -> String
newest l =
    pick l "Newest event" "Nyeste forekomst"


noEvents : Locale -> String
noEvents l =
    pick l "No events in the last seven days." "Ingen forekomster de siste sju dagene."


openLogs : Locale -> String
openLogs l =
    pick l "Errors of this service in the logs" "Feilene til tjenesten i loggene"


incidents : Locale -> String
incidents l =
    pick l "Incidents open when it was last seen" "Hendelser som var åpne da den sist ble sett"


noIncidents : Locale -> String
noIncidents l =
    pick l "None" "Ingen"


nobody : Locale -> String
nobody l =
    pick l "Nobody" "Ingen"


changed : Locale -> String
changed l =
    pick l "Someone else changed this error first. It is shown as it is now." "Noen andre endret denne feilen først. Den vises slik den er nå."


assigned : Locale -> String -> String
assigned l s =
    pick l ("Assigned to " ++ s ++ ".") ("Tildelt " ++ s ++ ".")


unassigned : Locale -> String
unassigned l =
    pick l "No longer assigned to anyone." "Ikke lenger tildelt noen."


statusName : Locale -> String -> String
statusName l status =
    case status of
        "resolved" ->
            pick l "Resolved" "Løst"

        "ignored" ->
            pick l "Ignored" "Ignorert"

        _ ->
            pick l "Unresolved" "Uløst"


levelName : Locale -> String -> String
levelName l level =
    if level == "fatal" then
        pick l "Fatal" "Fatal"

    else
        pick l "Error" "Feil"


done : Locale -> String -> Int -> String
done l status n =
    String.fromInt n
        ++ (if n == 1 then
                pick l " error " " feil "

            else
                pick l " errors " " feil "
           )
        ++ (case status of
                "resolved" ->
                    pick l "resolved." "løst."

                "ignored" ->
                    pick l "ignored." "ignorert."

                _ ->
                    pick l "reopened." "åpnet igjen."
           )
