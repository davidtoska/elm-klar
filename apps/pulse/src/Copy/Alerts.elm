module Copy.Alerts exposing
    ( actionName
    , aggName
    , alertsTab
    , allRules
    , appliesColumn
    , backToRules
    , cancel
    , conditionEmpty
    , conflictToggled
    , createSilence
    , deleteRule
    , deleteRuleBody
    , deleteRuleTitle
    , duplicateRule
    , editRule
    , editSilence
    , editSilenceButton
    , enabledColumn
    , endNow
    , endSilence
    , endSilenceBody
    , endsColumn
    , eventsEmpty
    , eventsHeading
    , filterAction
    , filterLevel
    , filterTeam
    , firingText
    , historyHeading
    , jsonHeading
    , levelColumn
    , levelName
    , metricAria
    , metricHeading
    , metricName
    , nameColumn
    , navRules
    , navSilences
    , newRule
    , newSilence
    , noRunbook
    , nowhere
    , offBadge
    , ruleColumn
    , ruleDeleted
    , ruleNotFound
    , ruleSentence
    , rulesAria
    , rulesEmpty
    , rulesEmptyHint
    , rulesLead
    , rulesTitle
    , runbookHeading
    , saveSilenceButton
    , scopeEmpty
    , scopeFieldLabel
    , scopeLabel
    , searchPlaceholder
    , searchSilences
    , sentenceColumn
    , serviceAlertsEmpty
    , servicesColumn
    , silenceCreated
    , silenceEnded
    , silenceEndsLabel
    , silenceNameLabel
    , silenceReasonLabel
    , silenceSaved
    , silenceStartsLabel
    , silenceStateFilter
    , silenceStateName
    , silenceStatusPageLabel
    , silencesAria
    , silencesEmpty
    , silencesLead
    , silencesTitle
    , sinceColumn
    , startsColumn
    , stateColumn
    , stateName
    , statesEmpty
    , statesHeading
    , switchLabel
    , teamColumn
    , thresholdName
    , toggled
    , whoColumn
    , windowFrom
    , windowTo
    )

{-| The words of the alert screens, in both languages.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


newRule : Locale -> String
newRule l =
    pick l "New rule" "Ny regel"


editRule : Locale -> String
editRule l =
    pick l "Edit" "Endre"


deleteRule : Locale -> String
deleteRule l =
    pick l "Delete" "Slett"


deleteRuleTitle : Locale -> String -> String
deleteRuleTitle l name =
    pick l ("Delete " ++ name ++ "?") ("Slette " ++ name ++ "?")


deleteRuleBody : Locale -> String
deleteRuleBody l =
    pick l
        "The rule stops watching, and its events go with it. Incidents it opened stay, but no longer show its alerts. This cannot be undone. To pause the rule, switch it off in the list."
        "Regelen slutter å følge med, og hendelsesloggen dens forsvinner. Hendelser den har åpnet, blir stående, men viser ikke lenger varslene. Dette kan ikke angres. Vil du bare stanse regelen en stund, kan du slå den av i listen."


ruleDeleted : Locale -> String -> String
ruleDeleted l name =
    pick l ("Deleted " ++ name ++ ".") ("Slettet " ++ name ++ ".")


duplicateRule : Locale -> String
duplicateRule l =
    pick l "Duplicate" "Dupliser"


offBadge : Locale -> String
offBadge l =
    pick l "Off" "Av"


navRules : Locale -> String
navRules l =
    pick l "Alert rules" "Varselregler"


navSilences : Locale -> String
navSilences l =
    pick l "Silences" "Dempinger"


alertsTab : Locale -> String
alertsTab l =
    pick l "Alerts" "Varsler"


rulesTitle : Locale -> String
rulesTitle =
    navRules


rulesLead : Locale -> String
rulesLead l =
    pick l "What is watched, how, and what happens when it trips." "Hva som overvåkes, hvordan, og hva som skjer når det slår til."


rulesAria : Locale -> String
rulesAria l =
    pick l "Alert rules" "Varselregler"


rulesEmpty : Locale -> String
rulesEmpty l =
    pick l "No alert rule matches" "Ingen varselregel passer"


rulesEmptyHint : Locale -> String
rulesEmptyHint l =
    pick l "Change the search or clear the filters." "Endre søket eller fjern filtrene."


searchPlaceholder : Locale -> String
searchPlaceholder l =
    pick l "Search rules" "Søk i regler"


searchSilences : Locale -> String
searchSilences l =
    pick l "Search silences" "Søk i dempinger"


nameColumn : Locale -> String
nameColumn l =
    pick l "Name" "Navn"


teamColumn : Locale -> String
teamColumn l =
    pick l "Team" "Team"


levelColumn : Locale -> String
levelColumn l =
    pick l "Level" "Alvorlighet"


sentenceColumn : Locale -> String
sentenceColumn l =
    pick l "Fires when" "Slår til når"


appliesColumn : Locale -> String
appliesColumn l =
    pick l "Applies to" "Gjelder"


stateColumn : Locale -> String
stateColumn l =
    pick l "State" "Tilstand"


enabledColumn : Locale -> String
enabledColumn l =
    pick l "On" "På"


servicesColumn : Locale -> String
servicesColumn l =
    pick l "Services" "Tjenester"


sinceColumn : Locale -> String
sinceColumn l =
    pick l "Since" "Siden"


whoColumn : Locale -> String
whoColumn l =
    pick l "By" "Av"


ruleColumn : Locale -> String
ruleColumn l =
    pick l "Rule" "Regel"


startsColumn : Locale -> String
startsColumn l =
    pick l "Starts" "Starter"


endsColumn : Locale -> String
endsColumn l =
    pick l "Ends" "Slutter"


switchLabel : Locale -> String -> String
switchLabel l name =
    pick l ("Turn " ++ name ++ " on or off") ("Slå " ++ name ++ " av eller på")


toggled : Locale -> String -> Bool -> String
toggled l name on =
    if on then
        pick l ("Turned on " ++ name ++ ".") ("Slo på " ++ name ++ ".")

    else
        pick l ("Turned off " ++ name ++ ".") ("Slo av " ++ name ++ ".")


conflictToggled : Locale -> String -> String
conflictToggled l message =
    pick l (message ++ " The list shows the rule as it is now.") (message ++ " Listen viser regelen slik den er nå.")


filterLevel : Locale -> String
filterLevel =
    levelColumn


filterAction : Locale -> String
filterAction l =
    pick l "Action" "Handling"


filterTeam : Locale -> String
filterTeam =
    teamColumn


levelName : Locale -> String -> String
levelName l level =
    case level of
        "critical" ->
            pick l "Critical" "Kritisk"

        "warning" ->
            pick l "Warning" "Advarsel"

        _ ->
            pick l "Info" "Info"


actionName : Locale -> String -> String
actionName l action =
    case action of
        "page" ->
            pick l "Page on-call" "Varsle vakt"

        "notify" ->
            pick l "Notify" "Gi beskjed"

        _ ->
            pick l "None" "Ingen"


aggName : Locale -> String -> String
aggName l agg =
    case agg of
        "avg" ->
            pick l "average" "snitt"

        "max" ->
            pick l "highest" "høyeste"

        "min" ->
            pick l "lowest" "laveste"

        _ ->
            pick l "latest" "siste"


metricName : Locale -> String -> String
metricName l metric =
    case metric of
        "error_rate" ->
            pick l "Error rate" "Feilrate"

        "latency_p50" ->
            pick l "Latency p50" "Svartid p50"

        "latency_p95" ->
            pick l "Latency p95" "Svartid p95"

        "requests" ->
            pick l "Requests" "Forespørsler"

        "cpu" ->
            "CPU"

        "memory" ->
            pick l "Memory" "Minne"

        "saturation" ->
            pick l "Saturation" "Metning"

        "burn_rate_1h" ->
            pick l "SLO burn rate, 1 h" "Forbrenningstakt for tjenestemål, 1 t"

        "burn_rate_6h" ->
            pick l "SLO burn rate, 6 h" "Forbrenningstakt for tjenestemål, 6 t"

        other ->
            other


scopeFieldLabel : Locale -> String -> String
scopeFieldLabel l field =
    case field of
        "service" ->
            pick l "Service" "Tjeneste"

        "team" ->
            pick l "Team" "Team"

        "tier" ->
            pick l "Tier" "Nivå"

        "kind" ->
            pick l "Kind" "Type"

        _ ->
            pick l "Tag" "Etikett"


{-| The condition's sentence from `Rule.describe`, then the four words of 3.2: how the window is
read, how long it lasts, how long the condition must hold, and how long it must be clear to recover.
-}
ruleSentence : Locale -> String -> { agg : String, windowMinutes : Int, forMinutes : Int, recoverMinutes : Int } -> String
ruleSentence l described r =
    let
        minutes n =
            String.fromInt n ++ " min"

        holds =
            if r.forMinutes == 0 then
                pick l "at once" "med en gang"

            else
                pick l ("for " ++ minutes r.forMinutes) ("i " ++ minutes r.forMinutes)
    in
    described
        ++ " ("
        ++ aggName l r.agg
        ++ pick l (" over " ++ minutes r.windowMinutes) (" over " ++ minutes r.windowMinutes)
        ++ ", "
        ++ holds
        ++ ", "
        ++ pick l ("recovers after " ++ minutes r.recoverMinutes) ("friskmelder etter " ++ minutes r.recoverMinutes)
        ++ ")"


firingText : Locale -> Int -> Int -> String
firingText l firing pending =
    if firing == 0 && pending == 0 then
        pick l "Quiet" "Rolig"

    else
        pick l (String.fromInt firing ++ " firing, " ++ String.fromInt pending ++ " pending") (String.fromInt firing ++ " utløst, " ++ String.fromInt pending ++ " venter")


stateName : Locale -> String -> String
stateName l state =
    case state of
        "firing" ->
            pick l "Firing" "Utløst"

        "pending" ->
            pick l "Pending" "Venter"

        "silenced" ->
            pick l "Silenced" "Under demping"

        "nodata" ->
            pick l "No data" "Ingen data"

        _ ->
            pick l "Ok" "Ok"


backToRules : Locale -> String
backToRules =
    navRules


ruleNotFound : Locale -> String
ruleNotFound l =
    pick l "No such alert rule" "Ingen slik varselregel"


statesHeading : Locale -> String
statesHeading l =
    pick l "State per service" "Tilstand per tjeneste"


statesEmpty : Locale -> String
statesEmpty l =
    pick l "No service is in scope." "Ingen tjeneste er i omfang."


eventsHeading : Locale -> String
eventsHeading l =
    pick l "Recent events" "Siste hendelser"


eventsEmpty : Locale -> String
eventsEmpty l =
    pick l "This rule has not changed state yet." "Regelen har ikke skiftet tilstand ennå."


runbookHeading : Locale -> String
runbookHeading l =
    pick l "Runbook" "Driftshåndbok"


noRunbook : Locale -> String
noRunbook l =
    pick l "No runbook written." "Ingen driftshåndbok skrevet."


jsonHeading : Locale -> String
jsonHeading l =
    pick l "Rule as JSON" "Regelen som JSON"


historyHeading : Locale -> String
historyHeading l =
    pick l "Change history" "Endringshistorikk"


metricHeading : Locale -> String -> String
metricHeading l metric =
    metricName l metric ++ pick l ", last 6 hours" ", siste 6 timer"


metricAria : Locale -> String
metricAria l =
    pick l "Metric against the threshold" "Måling mot terskelen"


thresholdName : Locale -> String
thresholdName l =
    pick l "Threshold" "Terskel"


windowFrom : Locale -> String
windowFrom l =
    pick l "from" "fra"


windowTo : Locale -> String
windowTo l =
    pick l "to" "til"


allRules : Locale -> String
allRules l =
    pick l "All alert rules" "Alle varselregler"


serviceAlertsEmpty : Locale -> String
serviceAlertsEmpty l =
    pick l "No alert rule covers this service." "Ingen varselregel dekker denne tjenesten."



-- SILENCES


silencesTitle : Locale -> String
silencesTitle =
    navSilences


silencesLead : Locale -> String
silencesLead l =
    pick l "Planned work: while a silence covers a rule and a service, nobody is paged." "Planlagt arbeid: mens en demping dekker en regel og en tjeneste, varsles ingen."


silencesAria : Locale -> String
silencesAria =
    navSilences


silencesEmpty : Locale -> String
silencesEmpty l =
    pick l "No silences" "Ingen dempinger"


newSilence : Locale -> String
newSilence l =
    pick l "New silence" "Ny demping"


createSilence : Locale -> String
createSilence l =
    pick l "Create silence" "Opprett demping"


cancel : Locale -> String
cancel l =
    pick l "Cancel" "Avbryt"


silenceNameLabel : Locale -> String
silenceNameLabel l =
    pick l "Name" "Navn"


silenceReasonLabel : Locale -> String
silenceReasonLabel l =
    pick l "Reason" "Begrunnelse"


silenceStartsLabel : Locale -> String
silenceStartsLabel l =
    pick l "Starts" "Starter"


silenceEndsLabel : Locale -> String
silenceEndsLabel l =
    pick l "Ends" "Slutter"


silenceStatusPageLabel : Locale -> String
silenceStatusPageLabel l =
    pick l "Show as maintenance on the status page" "Vis som vedlikehold på statussiden"


{-| An empty scope covers nothing: the server refuses it.
-}
scopeEmpty : Locale -> String
scopeEmpty l =
    pick l "No services chosen yet." "Ingen tjenester valgt ennå."


conditionEmpty : Locale -> String
conditionEmpty l =
    pick l "No condition yet." "Ingen vilkår ennå."


scopeLabel : Locale -> String
scopeLabel l =
    pick l "Services to silence" "Tjenester som dempes"


nowhere : Locale -> String
nowhere l =
    pick l "Choose which services to silence." "Velg hvilke tjenester som skal dempes."


endNow : Locale -> String
endNow l =
    pick l "End now" "Avslutt nå"


endSilence : Locale -> String -> String
endSilence l name =
    pick l ("End " ++ name) ("Avslutt " ++ name)


endSilenceBody : Locale -> String
endSilenceBody l =
    pick l "Alerts for these services can page again at once." "Varsler for disse tjenestene kan varsle igjen med en gang."


silenceCreated : Locale -> String -> String
silenceCreated l name =
    pick l ("Silence " ++ name ++ " created.") ("Dempingen " ++ name ++ " er opprettet.")


silenceEnded : Locale -> String -> String
silenceEnded l name =
    pick l ("Silence " ++ name ++ " ended.") ("Dempingen " ++ name ++ " er avsluttet.")


editSilence : Locale -> String
editSilence l =
    pick l "Edit silence" "Rediger demping"


editSilenceButton : Locale -> String
editSilenceButton l =
    pick l "Edit" "Rediger"


saveSilenceButton : Locale -> String
saveSilenceButton l =
    pick l "Save changes" "Lagre endringer"


silenceSaved : Locale -> String -> String
silenceSaved l name =
    pick l ("Silence " ++ name ++ " saved.") ("Dempingen " ++ name ++ " er lagret.")


silenceStateFilter : Locale -> String
silenceStateFilter l =
    pick l "Show" "Vis"


silenceStateName : Locale -> String -> String
silenceStateName l state =
    case state of
        "active" ->
            pick l "Active" "Aktive"

        "scheduled" ->
            pick l "Scheduled" "Planlagte"

        "ended" ->
            pick l "Ended" "Avsluttede"

        _ ->
            pick l "All" "Alle"
