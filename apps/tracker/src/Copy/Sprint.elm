module Copy.Sprint exposing
    ( addToSprint
    , backlogCandidates
    , capacity
    , closeSprint
    , closeSprintMessage
    , donePoints
    , editSprint
    , inSprint
    , newSprint
    , noSprints
    , openReport
    , overcommitted
    , plannedPoints
    , removeFromSprint
    , sprintSection
    , sprintSectionHint
    , sprintState
    , sprintSummary
    , sprintsHint
    , startSprint
    , startSprintMessage
    )

{-| The texts of the sprint screens, both languages. The words of the frame (the menu entry
"Sprints") stay in `Copy`.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


sprintsHint : Locale -> String
sprintsHint l =
    pick l "Planned, active and closed sprints with capacity against planned points." "Planlagte, aktive og avsluttede sprinter med kapasitet mot planlagte poeng."


openReport : Locale -> String
openReport l =
    pick l "Open report" "Åpne rapport"


newSprint : Locale -> String
newSprint l =
    pick l "New sprint" "Ny sprint"


editSprint : Locale -> String
editSprint l =
    pick l "Edit sprint" "Rediger sprint"


sprintSection : Locale -> String
sprintSection l =
    pick l "Sprint" "Sprint"


sprintSectionHint : Locale -> String
sprintSectionHint l =
    pick l "Only one sprint of a project can be active at a time." "Bare én sprint i et prosjekt kan være aktiv om gangen."


sprintState : Locale -> String -> String
sprintState l state =
    case state of
        "active" ->
            pick l "Active" "Aktiv"

        "closed" ->
            pick l "Closed" "Avsluttet"

        _ ->
            pick l "Planned" "Planlagt"


plannedPoints : Locale -> String
plannedPoints l =
    pick l "Planned points" "Planlagte poeng"


donePoints : Locale -> String
donePoints l =
    pick l "Points done" "Poeng ferdig"


capacity : Locale -> String
capacity l =
    pick l "Capacity" "Kapasitet"


noSprints : Locale -> String
noSprints l =
    pick l "No sprints." "Ingen sprinter."


sprintSummary : Locale -> String
sprintSummary l =
    pick l "Plan" "Plan"


overcommitted : Locale -> String
overcommitted l =
    pick l "The planned points are above the capacity of the sprint." "De planlagte poengene er over kapasiteten til sprinten."


inSprint : Locale -> String
inSprint l =
    pick l "Issues in this sprint" "Saker i denne sprinten"


backlogCandidates : Locale -> String
backlogCandidates l =
    pick l "Open backlog issues of the project" "Åpne backlog-saker i prosjektet"


addToSprint : Locale -> String
addToSprint l =
    pick l "Add to sprint" "Legg til i sprint"


removeFromSprint : Locale -> String
removeFromSprint l =
    pick l "Remove from sprint" "Fjern fra sprint"


startSprint : Locale -> String
startSprint l =
    pick l "Start sprint" "Start sprint"


closeSprint : Locale -> String
closeSprint l =
    pick l "Close sprint" "Avslutt sprint"


startSprintMessage : Locale -> String
startSprintMessage l =
    pick l "The sprint becomes active. Only one sprint of a project can be active." "Sprinten blir aktiv. Bare én sprint i et prosjekt kan være aktiv."


closeSprintMessage : Locale -> String
closeSprintMessage l =
    pick l "Issues that are not done go back to the backlog. A closed sprint cannot be changed." "Saker som ikke er ferdige går tilbake til backlog. En avsluttet sprint kan ikke endres."
