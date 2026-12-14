module CopyReports exposing
    ( actionLabel
    , activeSprintOption
    , activityHint
    , activityTitle
    , adminOnlyHint
    , adminOnlyTitle
    , auditHint
    , auditTitle
    , boardHint
    , boardTitle
    , boardTruncated
    , boardViewerHint
    , burndownTitle
    , byPriorityTitle
    , byStatusTitle
    , byTypeTitle
    , chooseProject
    , closedLabel
    , createdLabel
    , dashboardAsOf
    , dashboardHint
    , dashboardTitle
    , entityAll
    , entityLabel
    , entityName
    , idealLabel
    , kindAll
    , kindLabel
    , kindName
    , moveSameColumn
    , noActiveSprint
    , noAudit
    , noFeed
    , noSprintOption
    , openIssue
    , openLabel
    , openPointsLabel
    , overdueLabel
    , pathLabel
    , reloadBoard
    , remainingLabel
    , searchAudit
    , searchFeed
    , sprintAny
    , sprintFilter
    , totalIssuesLabel
    , unassignedLabel
    , userLabel
    , weeklyTitle
    , whenLabel
    , workloadTitle
    )

{-| English and Norwegian texts of the board, dashboard, saved views, audit log, activity
feed and command palette. Kept apart from Copy so that each slice adds one module.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


boardTitle : Locale -> String
boardTitle l =
    pick l "Board" "Tavle"


boardHint : Locale -> String
boardHint l =
    pick l "Cards by status for one project. Press a card's move button, choose a column and confirm; the server saves the move." "Kort etter status for ett prosjekt. Trykk på flytteknappen på et kort, velg en kolonne og bekreft; serveren lagrer flyttingen."


boardViewerHint : Locale -> String
boardViewerHint l =
    pick l "Your role can read the board but not move cards." "Rollen din kan lese tavlen, men ikke flytte kort."


boardTruncated : Locale -> String -> Int -> Int -> String
boardTruncated l name shown total =
    pick l
        (name ++ " shows " ++ String.fromInt shown ++ " of " ++ String.fromInt total ++ " cards. Pick a sprint to see fewer.")
        (name ++ " viser " ++ String.fromInt shown ++ " av " ++ String.fromInt total ++ " kort. Velg en sprint for å se færre.")


chooseProject : Locale -> String
chooseProject l =
    pick l "Choose a project to see its board." "Velg et prosjekt for å se tavlen."


moveSameColumn : Locale -> String
moveSameColumn l =
    pick l "Cards stay in priority order inside a column. Move a card to another column to change its status." "Kort ligger i prioritetsrekkefølge i en kolonne. Flytt et kort til en annen kolonne for å endre status."


sprintFilter : Locale -> String
sprintFilter l =
    pick l "Sprint" "Sprint"


activeSprintOption : Locale -> String
activeSprintOption l =
    pick l "Active sprint" "Aktiv sprint"


noSprintOption : Locale -> String
noSprintOption l =
    pick l "No sprint" "Ingen sprint"


reloadBoard : Locale -> String
reloadBoard l =
    pick l "Reload board" "Last tavlen på nytt"


openIssue : Locale -> String
openIssue l =
    pick l "Open issue" "Åpne sak"


sprintAny : Locale -> String
sprintAny l =
    pick l "All sprints" "Alle sprinter"


dashboardTitle : Locale -> String
dashboardTitle l =
    pick l "Dashboard" "Oversikt"


dashboardHint : Locale -> String
dashboardHint l =
    pick l "Numbers for the workspace or one project, computed on the server." "Tall for arbeidsområdet eller ett prosjekt, beregnet på serveren."


dashboardAsOf : Locale -> String -> String
dashboardAsOf l date =
    pick l ("Data as of " ++ date) ("Data per " ++ date)


totalIssuesLabel : Locale -> String
totalIssuesLabel l =
    pick l "Issues" "Saker"


openLabel : Locale -> String
openLabel l =
    pick l "Open" "Åpne"


unassignedLabel : Locale -> String
unassignedLabel l =
    pick l "Unassigned" "Uten ansvarlig"


overdueLabel : Locale -> String
overdueLabel l =
    pick l "Overdue" "Forfalt"


openPointsLabel : Locale -> String
openPointsLabel l =
    pick l "Open points" "Åpne poeng"


byStatusTitle : Locale -> String
byStatusTitle l =
    pick l "Issues by status" "Saker etter status"


byTypeTitle : Locale -> String
byTypeTitle l =
    pick l "Issues by type" "Saker etter type"


byPriorityTitle : Locale -> String
byPriorityTitle l =
    pick l "Issues by priority" "Saker etter prioritet"


weeklyTitle : Locale -> String
weeklyTitle l =
    pick l "Created and closed per week" "Opprettet og lukket per uke"


createdLabel : Locale -> String
createdLabel l =
    pick l "Created" "Opprettet"


closedLabel : Locale -> String
closedLabel l =
    pick l "Closed" "Lukket"


workloadTitle : Locale -> String
workloadTitle l =
    pick l "Open issues per assignee" "Åpne saker per ansvarlig"


burndownTitle : Locale -> String
burndownTitle l =
    pick l "Sprint burn-down (points left)" "Sprint burn-down (poeng igjen)"


idealLabel : Locale -> String
idealLabel l =
    pick l "Ideal" "Ideell"


remainingLabel : Locale -> String
remainingLabel l =
    pick l "Remaining" "Gjenstår"


noActiveSprint : Locale -> String
noActiveSprint l =
    pick l "No sprint is active, so there is no burn-down to show." "Ingen sprint er aktiv, så det er ingen burn-down å vise."


auditTitle : Locale -> String
auditTitle l =
    pick l "Audit log" "Revisjonslogg"


auditHint : Locale -> String
auditHint l =
    pick l "Every write to the workspace: who, what, when and through which request. Administrators only." "Hver skriving i arbeidsområdet: hvem, hva, når og gjennom hvilken forespørsel. Kun for administratorer."


activityTitle : Locale -> String
activityTitle l =
    pick l "Activity" "Aktivitet"


activityHint : Locale -> String
activityHint l =
    pick l "What changed across the workspace, newest first." "Hva som er endret i arbeidsområdet, nyeste først."


searchAudit : Locale -> String
searchAudit l =
    pick l "Search the summary" "Søk i sammendraget"


searchFeed : Locale -> String
searchFeed l =
    pick l "Filter by project or kind" "Filtrer på prosjekt eller type"


noAudit : Locale -> String
noAudit l =
    pick l "No audit rows match." "Ingen rader i loggen passer."


noFeed : Locale -> String
noFeed l =
    pick l "No activity yet." "Ingen aktivitet ennå."


whenLabel : Locale -> String
whenLabel l =
    pick l "When" "Når"


userLabel : Locale -> String
userLabel l =
    pick l "User" "Bruker"


actionLabel : Locale -> String
actionLabel l =
    pick l "Action" "Handling"


entityLabel : Locale -> String
entityLabel l =
    pick l "Record" "Post"


pathLabel : Locale -> String
pathLabel l =
    pick l "Request" "Forespørsel"


entityAll : Locale -> String
entityAll l =
    pick l "Any record" "Alle poster"


kindAll : Locale -> String
kindAll l =
    pick l "Any change" "Alle endringer"


kindLabel : Locale -> String
kindLabel l =
    pick l "Change" "Endring"


entityName : Locale -> String -> String
entityName l entity =
    case entity of
        "issue" ->
            pick l "Issue" "Sak"

        "comment" ->
            pick l "Comment" "Kommentar"

        "project" ->
            pick l "Project" "Prosjekt"

        "sprint" ->
            pick l "Sprint" "Sprint"

        "label" ->
            pick l "Label" "Etikett"

        "saved_view" ->
            pick l "Saved view" "Lagret visning"

        "members" ->
            pick l "Members" "Medlemmer"

        "workflow" ->
            pick l "Workflow" "Arbeidsflyt"

        "preferences" ->
            pick l "Preferences" "Innstillinger"

        other ->
            other


kindName : Locale -> String -> String
kindName l kind =
    case kind of
        "created" ->
            pick l "Created" "Opprettet"

        "commented" ->
            pick l "Commented" "Kommentert"

        "changed" ->
            pick l "Changed" "Endret"

        other ->
            other


adminOnlyTitle : Locale -> String
adminOnlyTitle l =
    pick l "Administrators only" "Kun for administratorer"


adminOnlyHint : Locale -> String
adminOnlyHint l =
    pick l "The audit log is open to administrators. Ask one if you need an entry." "Revisjonsloggen er åpen for administratorer. Spør en av dem hvis du trenger en post."
