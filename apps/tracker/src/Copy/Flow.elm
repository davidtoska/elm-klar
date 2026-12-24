module Copy.Flow exposing (..)

{-| Texts of the flow report and the trash.
-}

import Copy exposing (pick)
import Klar.Format as Format
import Klar.Locale exposing (Locale)


title : Locale -> String
title l =
    pick l "Flow and cycle time" "Flyt og gjennomløpstid"


hint : Locale -> String
hint l =
    pick l "How much work lies where, and how long an issue takes from started to done." "Hvor mye arbeid som ligger hvor, og hvor lang tid en sak tar fra den startes til den er ferdig."


toDoNow : Locale -> String
toDoNow l =
    pick l "To do now" "Å gjøre nå"


doingNow : Locale -> String
doingNow l =
    pick l "In progress now" "Under arbeid nå"


median : Locale -> String
median l =
    pick l "Median cycle time" "Median gjennomløpstid"


high : Locale -> String
high l =
    pick l "85 of 100 within" "85 av 100 innen"


lastDays : Locale -> Int -> String
lastDays l count =
    pick l "Last 60 days, " "Siste 60 dager, " ++ Format.int l count ++ " " ++ Format.plural l count { one = pick l "issue" "sak", other = pick l "issues" "saker" }


days : Locale -> String
days l =
    pick l "days" "dager"


flowChart : Locale -> String
flowChart l =
    pick l "Issues by state, day by day" "Saker etter tilstand, dag for dag"


flowChartHint : Locale -> String
flowChartHint l =
    pick l "Each line holds the ones below it. The gap between two lines is the number of issues in that state." "Hver linje omfatter linjene under. Avstanden mellom to linjer er antallet saker i den tilstanden."


lineAll : Locale -> String
lineAll l =
    pick l "All issues" "Alle saker"


lineStarted : Locale -> String
lineStarted l =
    pick l "In progress or done" "Under arbeid eller ferdig"


lineDone : Locale -> String
lineDone l =
    pick l "Done" "Ferdig"


scatter : Locale -> String
scatter l =
    pick l "Cycle time of each finished issue" "Gjennomløpstid for hver ferdige sak"


finishedOn : Locale -> String
finishedOn l =
    pick l "Finished" "Ferdig"


daysTaken : Locale -> String
daysTaken l =
    pick l "Days from started to done" "Dager fra startet til ferdig"


truncated : Locale -> Int -> Int -> String
truncated l shown total =
    pick l
        ("The chart shows the newest " ++ Format.int l shown ++ " of " ++ Format.int l total ++ " issues. The numbers above count them all.")
        ("Diagrammet viser de nyeste " ++ Format.int l shown ++ " av " ++ Format.int l total ++ " saker. Tallene over regner med alle.")


weekly : Locale -> String
weekly l =
    pick l "Cycle time week by week" "Gjennomløpstid uke for uke"


noFinished : Locale -> String
noFinished l =
    pick l "No issue was finished in this period." "Ingen saker ble ferdige i denne perioden."


aging : Locale -> String
aging l =
    pick l "Aging work in progress" "Arbeid som har ligget lenge"


agingHint : Locale -> { over : Int, total : Int, days : String } -> String
agingHint l n =
    if n.total == 0 then
        pick l "Nothing is in progress." "Ingenting er under arbeid."

    else
        pick l
            (Format.int l n.over ++ " of " ++ Format.int l n.total ++ " issues in progress were started more than " ++ n.days ++ " days ago, longer than 85 of 100 finished issues took.")
            (Format.int l n.over ++ " av " ++ Format.int l n.total ++ " saker under arbeid ble startet for mer enn " ++ n.days ++ " dager siden, lenger enn 85 av 100 ferdige saker tok.")


inProgressFor : Locale -> String
inProgressFor l =
    pick l "Days in progress" "Dager under arbeid"


inStatusFor : Locale -> String
inStatusFor l =
    pick l "Days in status" "Dager i status"


late : Locale -> String
late l =
    pick l "Slow" "Treg"


noAging : Locale -> String
noAging l =
    pick l "Nothing is in progress" "Ingenting er under arbeid"


trash : Locale -> String
trash l =
    pick l "Trash" "Papirkurv"


trashHint : Locale -> String
trashHint l =
    pick l "Deleted issues, the newest first. A restored issue comes back with its comments and history, and one that has been here for 30 days is deleted for good." "Slettede saker, de nyeste først. En gjenopprettet sak kommer tilbake med kommentarer og historikk, og en som har ligget her i 30 dager, slettes for godt."


deletedAt : Locale -> String
deletedAt l =
    pick l "Deleted" "Slettet"


deletedBy : Locale -> String
deletedBy l =
    pick l "Deleted by" "Slettet av"


restore : Locale -> String
restore l =
    pick l "Restore" "Gjenopprett"


restored : Locale -> String -> String
restored l key =
    pick l (key ++ " is restored.") (key ++ " er gjenopprettet.")


purge : Locale -> String
purge l =
    pick l "Delete for good" "Slett for godt"


purged : Locale -> String -> String
purged l key =
    pick l (key ++ " is deleted for good.") (key ++ " er slettet for godt.")


purgeTitle : Locale -> String -> String
purgeTitle l key =
    pick l ("Delete " ++ key ++ " for good?") ("Slette " ++ key ++ " for godt?")


purgeBody : Locale -> String
purgeBody l =
    pick l "The issue, its comments and its history are removed. This cannot be undone." "Saken, kommentarene og historikken fjernes. Dette kan ikke angres."


searchTrash : Locale -> String
searchTrash l =
    pick l "Search the trash" "Søk i papirkurven"


empty : Locale -> String
empty l =
    pick l "The trash is empty" "Papirkurven er tom"


emptyHint : Locale -> String
emptyHint l =
    pick l "An issue you delete waits here until it is restored or deleted for good." "En sak du sletter, ligger her til den gjenopprettes eller slettes for godt."


noMatch : Locale -> String
noMatch l =
    pick l "No deleted issue matches" "Ingen slettede saker passer"


goFlow : Locale -> String
goFlow l =
    pick l "Go to flow and cycle time" "Gå til flyt og gjennomløpstid"


goTrash : Locale -> String
goTrash l =
    pick l "Go to the trash" "Gå til papirkurven"
