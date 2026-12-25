module Copy.Incidents exposing
    ( ackLabel
    , ackedColumn
    , addNote
    , addResponder
    , alertState
    , alertsHeading
    , assignCommander
    , backToList
    , bulkAsk
    , bulkConfirm
    , bulkResult
    , bulkTitle
    , cancel
    , chartHeading
    , close
    , commander
    , commanderColumn
    , commanderShortcut
    , deployEvent
    , done
    , durationColumn
    , escalateNow
    , exportCsv
    , goToIncidents
    , kindColumn
    , kindName
    , label
    , listAria
    , listLead
    , listTitle
    , loadingEvents
    , logsInWindow
    , matchWords
    , metricsGone
    , metricsInWindow
    , mitigateLabel
    , mitigatedColumn
    , navIncidents
    , noAlerts
    , noEvents
    , noPages
    , noRunbook
    , noSimilar
    , none
    , noteAdded
    , noteHeading
    , notePlaceholder
    , noteShortcut
    , numberColumn
    , openedAgo
    , openedColumn
    , pageDetail
    , pageResult
    , pickedAsk
    , pickedTitle
    , print
    , printShortcut
    , resolveAllAnyway
    , resolveAnyway
    , resolveBody
    , resolveLabel
    , resolveTitle
    , resolvedColumn
    , respondersHeading
    , rolledBack
    , runbookHeading
    , runbookOf
    , saveNoteShortcut
    , searchPlaceholder
    , serviceColumn
    , servicesHeading
    , severityColumn
    , severityName
    , severityShortcut
    , shortcutGroup
    , similarHeading
    , similarResolved
    , skippedLabel
    , stateHeading
    , statusColumn
    , statusName
    , summaryHeading
    , suspectDetail
    , suspectHeading
    , textColumn
    , timeColumn
    , timelineHeading
    , titleColumn
    , titleEdit
    , transition
    , underAMinute
    , viewsLabel
    , whoColumn
    , windowHeading
    )

{-| The words of the incident screens (15, 16 and the print document), in both languages. The text of an
event ("Opened by alert: ...") is written by the server in English and shown as it is; its kind is translated here.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


label : Int -> String
label number =
    "INC-" ++ String.fromInt number


none : Locale -> String
none l =
    pick l "None" "Ingen"


metricsGone : Locale -> String
metricsGone l =
    pick l "Metrics and alert events are kept 90 days, and this incident is older." "Målinger og varselhendelser lagres i 90 dager, og denne hendelsen er eldre."


cancel : Locale -> String
cancel l =
    pick l "Cancel" "Avbryt"


navIncidents : Locale -> String
navIncidents l =
    pick l "Incidents" "Hendelser"


goToIncidents : Locale -> String
goToIncidents l =
    pick l "Go to incidents" "Gå til hendelser"


backToList : Locale -> String
backToList l =
    pick l "Incidents" "Hendelser"


print : Locale -> String
print l =
    pick l "Print" "Skriv ut"



-- LIST


listTitle : Locale -> String
listTitle =
    navIncidents


listLead : Locale -> String
listLead l =
    pick l "Every incident, newest first. Save a filter as a view." "Alle hendelser, nyeste først. Lagre et filter som en visning."


listAria : Locale -> String
listAria l =
    pick l "Incidents" "Hendelser"


viewsLabel : Locale -> String
viewsLabel l =
    pick l "Views" "Visninger"


exportCsv : Locale -> String
exportCsv l =
    pick l "Export CSV" "Eksporter CSV"


searchPlaceholder : Locale -> String
searchPlaceholder l =
    pick l "Search number, title or service" "Søk i nummer, tittel eller tjeneste"


numberColumn : Locale -> String
numberColumn l =
    pick l "Number" "Nummer"


severityColumn : Locale -> String
severityColumn l =
    pick l "Severity" "Alvorlighet"


statusColumn : Locale -> String
statusColumn _ =
    "Status"


titleColumn : Locale -> String
titleColumn l =
    pick l "Title" "Tittel"


serviceColumn : Locale -> String
serviceColumn l =
    pick l "Service" "Tjeneste"


commanderColumn : Locale -> String
commanderColumn l =
    pick l "Commander" "Leder"


openedColumn : Locale -> String
openedColumn l =
    pick l "Opened" "Åpnet"


ackedColumn : Locale -> String
ackedColumn l =
    pick l "Acknowledged" "Bekreftet"


mitigatedColumn : Locale -> String
mitigatedColumn l =
    pick l "Mitigated" "Begrenset"


resolvedColumn : Locale -> String
resolvedColumn l =
    pick l "Resolved" "Løst"


durationColumn : Locale -> String
durationColumn l =
    pick l "Duration" "Varighet"


statusName : Locale -> String -> String
statusName l status =
    case status of
        "triggered" ->
            pick l "Triggered" "Utløst"

        "acknowledged" ->
            pick l "Acknowledged" "Bekreftet"

        "mitigated" ->
            pick l "Mitigated" "Begrenset"

        "resolved" ->
            pick l "Resolved" "Løst"

        other ->
            other


severityName : Locale -> String -> String
severityName _ severity =
    String.toUpper severity


ackLabel : Locale -> String
ackLabel l =
    pick l "Acknowledge" "Bekreft"


mitigateLabel : Locale -> String
mitigateLabel l =
    pick l "Mark mitigated" "Merk som begrenset"


resolveLabel : Locale -> String
resolveLabel l =
    pick l "Resolve" "Løs"


bulkTitle : Locale -> String -> String
bulkTitle l action =
    if action == "assign" then
        pick l "Assign a commander to the matching incidents?" "Velge leder for de samsvarende hendelsene?"

    else if action == "resolve" then
        pick l "Resolve the matching incidents?" "Løse de samsvarende hendelsene?"

    else
        pick l "Acknowledge the matching incidents?" "Bekrefte de samsvarende hendelsene?"


bulkAsk : Locale -> String -> Int -> String -> String
bulkAsk l action count words =
    let
        what =
            if action == "assign" then
                pick l "assign a commander to" "velge leder for"

            else if action == "resolve" then
                pick l "resolve" "løse"

            else
                pick l "acknowledge" "bekrefte"
    in
    pick l
        ("This will " ++ what ++ " " ++ String.fromInt count ++ " incidents that match: " ++ words ++ ". An incident that cannot change is skipped.")
        ("Dette vil " ++ what ++ " " ++ String.fromInt count ++ " hendelser som samsvarer med: " ++ words ++ ". En hendelse som ikke kan endres, hoppes over.")


{-| The filter in words, with the typed search when there is one.
-}
matchWords : Locale -> String -> String -> String
matchWords l search rule =
    if String.isEmpty (String.trim search) then
        rule

    else
        rule ++ pick l (", searching for \"" ++ search ++ "\"") (", søk etter \"" ++ search ++ "\"")


bulkConfirm : Locale -> String -> Int -> String
bulkConfirm l action count =
    (if action == "assign" then
        assignCommander l

     else if action == "resolve" then
        resolveLabel l

     else
        ackLabel l
    )
        ++ " "
        ++ String.fromInt count


pickedTitle : Locale -> Int -> String
pickedTitle l count =
    if count == 1 then
        pick l "Resolve the chosen incident?" "Løse den valgte hendelsen?"

    else
        pick l ("Resolve " ++ String.fromInt count ++ " chosen incidents?") ("Løse " ++ String.fromInt count ++ " valgte hendelser?")


pickedAsk : Locale -> List String -> String
pickedAsk l labels =
    (if List.length labels > 6 then
        ""

     else
        String.join ", " labels ++ ". "
    )
        ++ pick l "Paging stops. A lead can reopen an incident for 7 days." "Varslingen stopper. En leder kan gjenåpne en hendelse i 7 dager."


resolveAllAnyway : Locale -> Int -> String
resolveAllAnyway l count =
    if count == 1 then
        pick l "Resolve anyway" "Løs likevel"

    else
        pick l ("Resolve " ++ String.fromInt count ++ " anyway") ("Løs " ++ String.fromInt count ++ " likevel")


close : Locale -> String
close l =
    pick l "Close" "Lukk"


skippedLabel : Locale -> String
skippedLabel l =
    pick l "Skipped incidents" "Hendelser som ble hoppet over"


{-| "12 resolved, 3 skipped"; the reason of each stands in the list below it.
-}
bulkResult : Locale -> String -> Int -> Int -> String
bulkResult l action doneCount skipped =
    let
        verb =
            if action == "assign" then
                pick l "assigned" "tildelt"

            else if action == "resolve" then
                pick l "resolved" "løst"

            else
                pick l "acknowledged" "bekreftet"

        skippedText =
            if skipped == 0 then
                ""

            else
                pick l (", " ++ String.fromInt skipped ++ " skipped") (", " ++ String.fromInt skipped ++ " hoppet over")
    in
    String.fromInt doneCount ++ " " ++ verb ++ skippedText



-- INCIDENT


openedAgo : Locale -> String -> String -> Bool -> String
openedAgo l time age resolvedAlready =
    if resolvedAlready then
        pick l ("Opened " ++ time ++ ", lasted " ++ age) ("Åpnet " ++ time ++ ", varte " ++ age)

    else
        pick l ("Opened " ++ time ++ ", open for " ++ age) ("Åpnet " ++ time ++ ", åpen i " ++ age)


underAMinute : Locale -> String
underAMinute l =
    pick l "under a minute" "under et minutt"


stateHeading : Locale -> String
stateHeading l =
    pick l "Status" "Status"


summaryHeading : Locale -> String
summaryHeading l =
    pick l "Summary" "Sammendrag"


timelineHeading : Locale -> String
timelineHeading l =
    pick l "Timeline" "Tidslinje"


noEvents : Locale -> String
noEvents l =
    pick l "No events yet" "Ingen hendelser ennå"


noteHeading : Locale -> String
noteHeading l =
    pick l "Add a note" "Legg til et notat"


notePlaceholder : Locale -> String
notePlaceholder l =
    pick l "What did you see or do? Markdown works. Ctrl+Enter adds it." "Hva så eller gjorde du? Markdown fungerer. Ctrl+Enter legger det til."


addNote : Locale -> String
addNote l =
    pick l "Add note" "Legg til notat"


noteAdded : Locale -> String
noteAdded l =
    pick l "Note added." "Notat lagt til."


noteShortcut : Locale -> String
noteShortcut l =
    pick l "Write a note" "Skriv et notat"


saveNoteShortcut : Locale -> String
saveNoteShortcut l =
    pick l "Add the note" "Legg til notatet"


severityShortcut : Locale -> String
severityShortcut l =
    pick l "Change severity" "Endre alvorlighet"


commanderShortcut : Locale -> String
commanderShortcut l =
    pick l "Assign commander" "Velg leder"


printShortcut : Locale -> String
printShortcut l =
    pick l "Print the incident" "Skriv ut hendelsen"


shortcutGroup : Locale -> String
shortcutGroup l =
    pick l "Incident" "Hendelse"


transition : Locale -> String -> String
transition l code =
    case code of
        "ack" ->
            ackLabel l

        "mitigate" ->
            mitigateLabel l

        _ ->
            resolveLabel l


done : Locale -> String -> String -> String
done l code incident =
    case code of
        "ack" ->
            pick l (incident ++ " acknowledged.") (incident ++ " bekreftet.")

        "mitigate" ->
            pick l (incident ++ " marked as mitigated.") (incident ++ " merket som begrenset.")

        _ ->
            pick l (incident ++ " resolved.") (incident ++ " løst.")


deployEvent : Locale -> String -> String -> String
deployEvent l service tag =
    pick l ("Deployed " ++ tag ++ " to " ++ service ++ ", the suspect") ("Rullet ut " ++ tag ++ " til " ++ service ++ ", den mistenkte")


resolveTitle : Locale -> String -> String
resolveTitle l incident =
    pick l ("Resolve " ++ incident ++ "?") ("Løse " ++ incident ++ "?")


resolveBody : Locale -> String
resolveBody l =
    pick l "The incident is closed and the public status page can say so." "Hendelsen lukkes, og statussiden kan si det."


resolveAnyway : Locale -> String
resolveAnyway l =
    pick l "Resolve anyway" "Løs likevel"


respondersHeading : Locale -> String
respondersHeading l =
    pick l "Responders" "Ansvarlige"


commander : Locale -> String
commander l =
    pick l "Commander" "Leder"


noPages : Locale -> String
noPages l =
    pick l "Nobody has been paged." "Ingen er varslet."


pageDetail : Locale -> Int -> String -> String -> String
pageDetail l level channel time =
    -- level 0: a person added by hand, outside the escalation policy
    (if level == 0 then
        pick l "Added by hand" "Lagt til for hånd"

     else
        pick l "Level " "Nivå " ++ String.fromInt level
    )
        ++ ", "
        ++ channelName l channel
        ++ ", "
        ++ time


channelName : Locale -> String -> String
channelName l channel =
    case channel of
        "sms" ->
            pick l "text message" "SMS"

        "phone" ->
            pick l "phone call" "telefon"

        other ->
            other


pageResult : Locale -> String -> Bool -> String
pageResult l result acked =
    if acked then
        pick l "Acknowledged" "Bekreftet"

    else
        case result of
            "sent" ->
                pick l "Not acknowledged" "Ikke bekreftet"

            "skipped" ->
                pick l "Skipped" "Hoppet over"

            "delivered" ->
                pick l "Delivered" "Levert"

            "failed" ->
                pick l "Failed" "Feilet"

            other ->
                other


servicesHeading : Locale -> String
servicesHeading l =
    pick l "Impacted services" "Berørte tjenester"


alertsHeading : Locale -> String
alertsHeading l =
    pick l "Linked alerts" "Tilknyttede varsler"


noAlerts : Locale -> String -> String
noAlerts l source =
    if source == "alert" then
        pick l "An alert opened this incident, but it is no longer kept." "Et varsel åpnet hendelsen, men det er ikke lagret lenger."

    else
        pick l "No alert is linked. A person declared this incident." "Ingen varsler er knyttet til. En person erklærte hendelsen."


alertState : Locale -> String -> String
alertState l state =
    case state of
        "firing" ->
            pick l "Firing" "Utløst"

        "pending" ->
            pick l "Pending" "Venter"

        "ok" ->
            pick l "Recovered" "Friskmeldt"

        "silenced" ->
            pick l "Silenced" "Under demping"

        other ->
            other


suspectHeading : Locale -> String
suspectHeading l =
    pick l "Suspect deploy" "Mistenkt utrulling"


suspectDetail : Locale -> Int -> String -> String -> String
suspectDetail l minutes author time =
    pick l (String.fromInt minutes ++ " min before the incident, by " ++ author ++ ", " ++ time) (String.fromInt minutes ++ " min før hendelsen, av " ++ author ++ ", " ++ time)


rolledBack : Locale -> String
rolledBack l =
    pick l "Rolled back" "Rullet tilbake"


runbookHeading : Locale -> String
runbookHeading l =
    pick l "Runbook" "Driftshåndbok"


noRunbook : Locale -> String
noRunbook l =
    pick l "No runbook is linked to the alerts or the services." "Ingen driftshåndbok er knyttet til varslene eller tjenestene."


runbookOf : Locale -> String -> String
runbookOf l title =
    pick l ("The runbook of " ++ title ++ " is kept at") ("Driftshåndboken for " ++ title ++ " ligger på")


similarHeading : Locale -> String
similarHeading l =
    pick l "Similar incidents" "Lignende hendelser"


noSimilar : Locale -> String
noSimilar l =
    pick l "No earlier incident on this service." "Ingen tidligere hendelse på denne tjenesten."


similarResolved : Locale -> String -> String
similarResolved l duration =
    pick l ("Resolved after " ++ duration) ("Løst etter " ++ duration)


windowHeading : Locale -> String
windowHeading l =
    pick l "Around the incident" "Rundt hendelsen"


logsInWindow : Locale -> String
logsInWindow l =
    pick l "Logs in this window" "Logger i dette vinduet"


metricsInWindow : Locale -> String
metricsInWindow l =
    pick l "Metrics in this window" "Målinger i dette vinduet"


chartHeading : Locale -> String -> String
chartHeading l service =
    pick l ("Error rate of " ++ service) ("Feilrate for " ++ service)


kindName : Locale -> String -> String
kindName l kind =
    case kind of
        "opened" ->
            pick l "Opened" "Åpnet"

        "alert" ->
            pick l "Alert" "Varsel"

        "recovered" ->
            pick l "Recovered" "Friskmeldt"

        "page" ->
            pick l "Paged" "Varslet"

        "ack" ->
            pick l "Acknowledged" "Bekreftet"

        "escalate" ->
            pick l "Escalated" "Eskalert"

        "severity" ->
            pick l "Severity changed" "Alvorlighet endret"

        "status" ->
            pick l "Status" "Status"

        "note" ->
            pick l "Note" "Notat"

        "update" ->
            pick l "Public update" "Offentlig oppdatering"

        "assign" ->
            pick l "Assigned" "Tildelt"

        "deploy" ->
            pick l "Deploy" "Utrulling"

        "rollback" ->
            pick l "Rollback" "Tilbakerulling"

        "merge" ->
            pick l "Merged" "Slått sammen"

        "reopen" ->
            pick l "Reopened" "Gjenåpnet"

        other ->
            other



-- PRINT


timeColumn : Locale -> String
timeColumn l =
    pick l "Time" "Tid"


kindColumn : Locale -> String
kindColumn l =
    pick l "Kind" "Type"


whoColumn : Locale -> String
whoColumn l =
    pick l "Who" "Hvem"


textColumn : Locale -> String
textColumn l =
    pick l "Text" "Tekst"


loadingEvents : Locale -> String
loadingEvents l =
    pick l "Loading the timeline..." "Laster tidslinjen..."


escalateNow : Locale -> String
escalateNow l =
    pick l "Escalate now" "Eskaler nå"


addResponder : Locale -> String
addResponder l =
    pick l "Add responder" "Legg til responder"


titleEdit : Locale -> String
titleEdit l =
    pick l "Incident title" "Tittel på saken"


assignCommander : Locale -> String
assignCommander l =
    pick l "Assign commander" "Velg leder"
