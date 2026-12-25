module Copy.Home exposing
    ( assignedTitle
    , blockedLabel
    , blockedLeadLabel
    , burndownTitle
    , committedLabel
    , completedLabel
    , createdClosedTitle
    , daysLeft
    , dueLabel
    , emptyAssigned
    , emptyAssignedHint
    , emptyAssignedReadOnly
    , exportCsv
    , homeHint
    , idealRemaining
    , mineLabel
    , myProjectsTitle
    , noProjects
    , openAllIssues
    , period
    , rollingLabel
    , statusTitle
    , tileTitle
    , untriagedLabel
    , velocityAverage
    , velocityChartTitle
    , velocityEmpty
    , velocityHint
    , velocityTableLabel
    )

import Copy exposing (pick)
import Copy.Count as Count
import Klar.Format as Format
import Klar.Locale exposing (Locale)


homeHint : Locale -> String
homeHint l =
    pick l "What is on your plate, and how the work is going." "Hva som ligger på din tallerken, og hvordan arbeidet går."


tileTitle : Locale -> String
tileTitle l =
    pick l "Your numbers" "Tallene dine"


mineLabel : Locale -> String
mineLabel l =
    pick l "My open issues" "Mine åpne saker"


dueLabel : Locale -> String
dueLabel l =
    pick l "Due this week" "Frist denne uken"


blockedLabel : Locale -> String
blockedLabel l =
    pick l "Blocked" "Blokkert"


blockedLeadLabel : Locale -> String
blockedLeadLabel l =
    pick l "Blocked in my projects" "Blokkert i mine prosjekter"


untriagedLabel : Locale -> String
untriagedLabel l =
    pick l "Untriaged in my projects" "Ikke triagert i mine prosjekter"


assignedTitle : Locale -> String
assignedTitle l =
    pick l "Assigned to me" "Tildelt meg"


emptyAssigned : Locale -> String
emptyAssigned l =
    pick l "Nothing assigned" "Ingenting tildelt"


emptyAssignedReadOnly : Locale -> String
emptyAssignedReadOnly l =
    pick l "Look through the issues of the team." "Se gjennom sakene til teamet."


emptyAssignedHint : Locale -> String
emptyAssignedHint l =
    pick l "Create an issue or open All issues." "Lag en sak eller åpne Alle saker."


openAllIssues : Locale -> String
openAllIssues l =
    pick l "Open all issues" "Åpne alle saker"


burndownTitle : Locale -> String -> String
burndownTitle l project =
    pick l ("Burndown, " ++ project) ("Burndown, " ++ project)


createdClosedTitle : Locale -> String
createdClosedTitle l =
    pick l "Created and closed, 12 weeks" "Opprettet og lukket, 12 uker"


statusTitle : Locale -> String
statusTitle l =
    pick l "Open issues by status category" "Åpne saker etter statuskategori"


myProjectsTitle : Locale -> String
myProjectsTitle l =
    pick l "My projects" "Mine prosjekter"


noProjects : Locale -> String
noProjects l =
    pick l "You lead no project." "Du leder ingen prosjekter."


daysLeft : Locale -> Int -> String
daysLeft l n =
    String.fromInt n ++ Format.plural l n { one = pick l " day left" " dag igjen", other = pick l " days left" " dager igjen" }


idealRemaining : Locale -> Int -> Float -> String
idealRemaining l remaining ideal =
    pick l
        (Count.points l remaining ++ " left, ideal " ++ String.fromFloat ideal)
        (Count.points l remaining ++ " igjen, ideelt " ++ String.fromFloat ideal)


velocityHint : Locale -> String
velocityHint l =
    pick l "Points committed and completed in the closed sprints of a project." "Poeng forpliktet og fullført i et prosjekts lukkede sprinter."


velocityChartTitle : Locale -> String
velocityChartTitle l =
    pick l "Committed and completed points per sprint" "Forpliktede og fullførte poeng per sprint"


velocityTableLabel : Locale -> String
velocityTableLabel l =
    pick l "Velocity per sprint" "Fart per sprint"


velocityEmpty : Locale -> String
velocityEmpty l =
    pick l "No closed sprints in this period" "Ingen lukkede sprinter i perioden"


velocityAverage : Locale -> String
velocityAverage l =
    pick l "Average completed" "Snitt fullført"


committedLabel : Locale -> String
committedLabel l =
    pick l "Committed" "Forpliktet"


completedLabel : Locale -> String
completedLabel l =
    pick l "Completed" "Fullført"


rollingLabel : Locale -> String
rollingLabel l =
    pick l "Rolling velocity (3 sprints)" "Glidende fart (3 sprinter)"


period : Locale -> String
period l =
    pick l "Period" "Periode"


exportCsv : Locale -> String
exportCsv l =
    pick l "Download CSV" "Last ned CSV"
