module Copy.Roadmap exposing (..)

{-| The words of the roadmap and its schedule.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


roadmap : Locale -> String
roadmap l =
    pick l "Roadmap" "Veikart"


hint : Locale -> String
hint l =
    pick l
        "Open epics and those closed in the last 90 days. The projection follows the points closed in the last six weeks."
        "Åpne epics og de som ble lukket de siste 90 dagene. Prognosen følger poengene som er lukket de siste seks ukene."


asList : Locale -> String
asList l =
    pick l "Epics" "Epics"


asSchedule : Locale -> String
asSchedule l =
    pick l "Schedule" "Kalender"


viewLabel : Locale -> String
viewLabel l =
    pick l "Roadmap view" "Visning av veikartet"


goRoadmap : Locale -> String
goRoadmap l =
    pick l "Go to the roadmap" "Gå til veikartet"


epic : Locale -> String
epic l =
    pick l "Epic" "Epic"


quarterLabel : Locale -> String
quarterLabel l =
    pick l "Due quarter" "Fristkvartal"


quarterOf : Locale -> Int -> Int -> String
quarterOf l quarter year =
    pick l "Q" "K" ++ String.fromInt quarter ++ " " ++ String.fromInt year


noDate : Locale -> String
noDate l =
    pick l "No date" "Ingen dato"


progress : Locale -> String
progress l =
    pick l "Points done" "Poeng ferdig"


ofPoints : Locale -> Int -> Int -> String
ofPoints l finished total =
    String.fromInt finished ++ pick l " of " " av " ++ String.fromInt total


openIssues : Locale -> String
openIssues l =
    pick l "Open issues" "Åpne saker"


notEstimated : Locale -> Int -> String
notEstimated l n =
    String.fromInt n ++ pick l " not estimated" " uten estimat"


projected : Locale -> String
projected l =
    pick l "Projected finish" "Forventet ferdig"


slip : Locale -> String
slip l =
    pick l "Slip" "Avvik"


slipHint : Locale -> String
slipHint l =
    pick l "Days from the due date to the projected finish, or to the day it closed" "Dager fra fristen til forventet ferdig, eller til dagen den ble lukket"


slipDays : Locale -> Int -> String
slipDays l n =
    let
        days =
            if abs n == 1 then
                pick l " day" " dag"

            else
                pick l " days" " dager"
    in
    if n > 0 then
        String.fromInt n ++ days ++ pick l " late" " sent"

    else if n < 0 then
        String.fromInt (abs n) ++ days ++ pick l " early" " tidlig"

    else
        pick l "On the day" "På dagen"


risk : Locale -> String
risk l =
    pick l "Outlook" "Utsikter"


atRisk : Locale -> String
atRisk l =
    pick l "At risk" "I fare"


stalled : Locale -> String
stalled l =
    pick l "Stalled" "Står stille"


onTrack : Locale -> String
onTrack l =
    pick l "On track" "På sporet"


nothingOpen : Locale -> String
nothingOpen l =
    pick l "No open work" "Ingen åpne saker"


done : Locale -> String
done l =
    pick l "Done" "Ferdig"


empty : Locale -> String
empty l =
    pick l "No epics on the roadmap" "Ingen epics på veikartet"


emptyHint : Locale -> String
emptyHint l =
    pick l "Create an issue of the type Epic, and give it child issues with estimates." "Opprett en sak av typen Epic, og gi den underordnede saker med estimat."


childrenOf : Locale -> String -> String
childrenOf l key =
    pick l "Issues under " "Saker under " ++ key


noChildren : Locale -> String
noChildren l =
    pick l "This epic has no issues under it yet." "Denne epicen har ingen saker under seg ennå."


allChildren : Locale -> Int -> String
allChildren l n =
    pick l "Show all " "Vis alle " ++ String.fromInt n ++ pick l " issues" " sakene"


monthTitle : Locale -> Int -> Int -> String
monthTitle l month year =
    let
        names =
            if pick l "en" "nb" == "nb" then
                [ "Januar", "Februar", "Mars", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Desember" ]

            else
                [ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" ]
    in
    (List.drop (month - 1) names |> List.head |> Maybe.withDefault "") ++ " " ++ String.fromInt year


truncatedEpics : Locale -> String
truncatedEpics l =
    pick l "Only the first 60 epics are shown." "Bare de første 60 epicene vises."


truncatedEvents : Locale -> String
truncatedEvents l =
    pick l "Only the first 300 entries of this period are shown." "Bare de første 300 oppføringene i perioden vises."


scheduleHint : Locale -> String
scheduleHint l =
    pick l "Epics from start to due date, or to their projected finish, and the sprint periods." "Epics fra start til frist, eller til forventet ferdig, og sprintperiodene."


calendar : Locale -> String
calendar l =
    pick l "Calendar" "Kalender"


calendarHint : Locale -> String
calendarHint l =
    pick l "Sprints, epics and releases, the due dates of your issues, and overdue issues that nobody has." "Sprinter, epicer og utgivelser, fristene på sakene dine, og saker over fristen som ingen har."


goCalendar : Locale -> String
goCalendar l =
    pick l "Go to the calendar" "Gå til kalenderen"


allProjects : Locale -> String
allProjects l =
    pick l "All projects" "Alle prosjekter"


dateLabel : Locale -> String
dateLabel l =
    pick l "Date" "Dato"


today : Locale -> String
today l =
    pick l "Today" "I dag"


previousMonth : Locale -> String
previousMonth l =
    pick l "Previous month" "Forrige måned"


nextMonth : Locale -> String
nextMonth l =
    pick l "Next month" "Neste måned"


kind : Locale -> String -> String
kind l code =
    case code of
        "sprint" ->
            "Sprint"

        "release" ->
            pick l "Release" "Utgivelse"

        "issue" ->
            pick l "Due issue" "Sak med frist"

        _ ->
            epic l


kindLabel : Locale -> String
kindLabel l =
    pick l "Kind" "Type"


state : Locale -> String -> String
state l code =
    case code of
        "atRisk" ->
            atRisk l

        "stalled" ->
            stalled l

        "done" ->
            done l

        "planned" ->
            pick l "Planned" "Planlagt"

        "active" ->
            pick l "Active" "Aktiv"

        "closed" ->
            pick l "Closed" "Lukket"

        "open" ->
            pick l "Open" "Åpen"

        "overdue" ->
            pick l "Overdue" "Over fristen"

        _ ->
            onTrack l


openIt : Locale -> String -> String
openIt l code =
    case code of
        "sprint" ->
            pick l "Open sprint" "Åpne sprint"

        "release" ->
            pick l "Open release" "Åpne utgivelse"

        "issue" ->
            pick l "Open issue" "Åpne sak"

        _ ->
            pick l "Open epic" "Åpne epic"
