module Copy.Status exposing
    ( activeHeading
    , bodyRequired
    , chosen
    , daysAria
    , daysHeading
    , failed
    , impactLabel
    , impactName
    , impactRequired
    , internalNote
    , language
    , loadFailed
    , nothingActive
    , nothingPast
    , overall
    , pageTitle
    , pastHeading
    , planned
    , plannedHeading
    , postHeading
    , postedNote
    , posting
    , previewEmpty
    , previewHeading
    , publicMode
    , publicModeHint
    , publicPlaceholder
    , publicUpdate
    , sinceText
    , stateLabel
    , stateName
    , statusName
    , template
    , templateMenu
    , templateName
    , templateOptions
    , updateFrom
    , uptime
    , zoneName
    )

{-| The words of the public status page (screen 26) and of the public update composer on screen 16.
Both languages sit next to each other so that a text changes in one place.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


pageTitle : Locale -> String
pageTitle l =
    pick l "Status" "Status"


language : Locale -> String
language l =
    pick l "Language" "Språk"


loadFailed : Locale -> String
loadFailed l =
    pick l "The status could not be loaded." "Statusen kunne ikke lastes."


overall : Locale -> String -> String
overall l status =
    case status of
        "major" ->
            pick l "Major outage" "Alvorlig driftsstans"

        "partial" ->
            pick l "Partial outage" "Delvis driftsstans"

        "degraded" ->
            pick l "Some systems are degraded" "Noen systemer er svekket"

        "maintenance" ->
            pick l "Planned maintenance is under way" "Planlagt vedlikehold pågår"

        _ ->
            pick l "All systems operational" "Alle systemer fungerer"


statusName : Locale -> String -> String
statusName l status =
    case status of
        "major" ->
            pick l "Major outage" "Alvorlig stans"

        "partial" ->
            pick l "Partial outage" "Delvis stans"

        "degraded" ->
            pick l "Degraded" "Svekket"

        "maintenance" ->
            pick l "Maintenance" "Vedlikehold"

        _ ->
            pick l "Operational" "I drift"


stateName : Locale -> String -> String
stateName l state =
    case state of
        "investigating" ->
            pick l "Investigating" "Undersøker"

        "identified" ->
            pick l "Identified" "Årsak funnet"

        "monitoring" ->
            pick l "Monitoring" "Følger med"

        "resolved" ->
            pick l "Resolved" "Løst"

        "scheduled" ->
            pick l "Scheduled" "Planlagt"

        "in_progress" ->
            pick l "In progress" "Pågår"

        "completed" ->
            pick l "Completed" "Fullført"

        other ->
            other


impactName : Locale -> String -> String
impactName l impact =
    case impact of
        "major" ->
            pick l "Major outage" "Alvorlig stans"

        "partial" ->
            pick l "Partial outage" "Delvis stans"

        "degraded" ->
            pick l "Degraded performance" "Svekket ytelse"

        _ ->
            pick l "No impact" "Ingen påvirkning"


uptime : Locale -> String -> String
uptime l percent =
    pick l (percent ++ " % uptime over 90 days") (percent ++ " % oppetid siste 90 dager")


activeHeading : Locale -> String
activeHeading l =
    pick l "Current incidents and maintenance" "Pågående hendelser og vedlikehold"


nothingActive : Locale -> String
nothingActive l =
    pick l "No incidents right now." "Ingen hendelser akkurat nå."


plannedHeading : Locale -> String
plannedHeading l =
    pick l "Planned maintenance" "Planlagt vedlikehold"


planned : Locale -> String
planned l =
    pick l "Nothing is planned." "Ingenting er planlagt."


pastHeading : Locale -> String
pastHeading l =
    pick l "Past two weeks" "Siste to uker"


nothingPast : Locale -> String
nothingPast l =
    pick l "No incidents in the past two weeks." "Ingen hendelser de siste to ukene."


daysHeading : Locale -> String
daysHeading l =
    pick l "The last 90 days" "De siste 90 dagene"


daysAria : Locale -> String
daysAria l =
    pick l "Incidents per component and day, 90 days" "Hendelser per komponent og dag, 90 dager"


zoneName : Locale -> Int -> String
zoneName l tier =
    case tier of
        0 ->
            pick l "No incident" "Ingen hendelse"

        1 ->
            pick l "Degraded" "Svekket"

        2 ->
            pick l "Partial outage" "Delvis stans"

        _ ->
            pick l "Major outage" "Alvorlig stans"


sinceText : Locale -> String -> String
sinceText l when =
    pick l ("Since " ++ when) ("Siden " ++ when)


updateFrom : Locale -> String -> String
updateFrom l when =
    pick l ("Update, " ++ when) ("Oppdatering, " ++ when)



-- The composer on screen 16


internalNote : Locale -> String
internalNote l =
    pick l "Internal note" "Intern notis"


publicUpdate : Locale -> String
publicUpdate l =
    pick l "Public update" "Offentlig oppdatering"


publicMode : Locale -> String
publicMode l =
    pick l "Write as" "Skriv som"


publicModeHint : Locale -> String
publicModeHint l =
    pick l "A public update is shown on the status page for everyone." "En offentlig oppdatering vises for alle på statussiden."


publicPlaceholder : Locale -> String
publicPlaceholder l =
    pick l "What can customers expect? Keep it short and factual." "Hva kan kundene forvente? Hold det kort og saklig."


stateLabel : Locale -> String
stateLabel l =
    pick l "Status" "Status"


impactLabel : Locale -> String
impactLabel l =
    pick l "Impact on customers" "Påvirkning for kundene"


impactRequired : Locale -> String
impactRequired l =
    pick l "Choose what customers notice: it is shown on the status page." "Velg hva kundene merker: det vises på statussiden."


bodyRequired : Locale -> String
bodyRequired l =
    pick l "Write what the public should read." "Skriv det publikum skal lese."


previewEmpty : Locale -> String
previewEmpty l =
    pick l "Nothing is written yet." "Ingenting er skrevet ennå."


chosen : Locale -> String
chosen l =
    pick l "Choose" "Velg"


templateMenu : Locale -> String
templateMenu l =
    pick l "Templates" "Maler"


templateName : Locale -> String -> String
templateName l name =
    case name of
        "update" ->
            pick l "Update" "Oppdatering"

        other ->
            stateName l other


templateOptions : List String
templateOptions =
    [ "identified", "monitoring", "update", "resolved" ]


{-| A template: the status it chooses and its text.
-}
template : Locale -> String -> ( String, String )
template l name =
    case name of
        "identified" ->
            ( "identified"
            , pick l "We have found the cause and are working on a fix. We will update here when we know more." "Vi har funnet årsaken og jobber med en løsning. Vi oppdaterer her når vi vet mer."
            )

        "monitoring" ->
            ( "monitoring"
            , pick l "A fix is in place and we are watching the result. Some customers may still see problems for a short while." "En løsning er på plass og vi følger med på resultatet. Noen kunder kan fortsatt merke problemer en liten stund."
            )

        "resolved" ->
            ( "resolved"
            , pick l "This is resolved and everything works as normal. Thank you for your patience." "Dette er løst og alt fungerer som normalt. Takk for tålmodigheten."
            )

        _ ->
            ( "investigating"
            , pick l "We are still working on this. The next update follows within the hour." "Vi jobber fortsatt med saken. Neste oppdatering kommer innen en time."
            )


postHeading : Locale -> Bool -> String
postHeading l existing =
    if existing then
        pick l "Status page: add an update" "Statussiden: legg til en oppdatering"

    else
        pick l "Status page: first public update" "Statussiden: første offentlige oppdatering"


previewHeading : Locale -> String
previewHeading l =
    pick l "Preview: what the public sees" "Forhåndsvisning: slik ser publikum det"


posting : Locale -> String
posting l =
    pick l "Post to the status page" "Publiser på statussiden"


postedNote : Locale -> String
postedNote l =
    pick l "The update is on the status page." "Oppdateringen er på statussiden."


failed : Locale -> String
failed l =
    pick l "The update was not posted." "Oppdateringen ble ikke publisert."
