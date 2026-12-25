module Copy.SprintReport exposing
    ( addedAfterStart
    , backlogOption
    , burndownTitle
    , capacityOf
    , capacityTitle
    , closeAsk
    , closeConfirm
    , closeNothingOpen
    , closeTitle
    , closeWhere
    , committedTile
    , completedTile
    , daysLeftTile
    , generatedOn
    , groupName
    , idealSeries
    , issuesTitle
    , noCommitment
    , overCapacity
    , planLink
    , plannedOverCapacity
    , plannedTile
    , points
    , printButton
    , printDocument
    , printNow
    , remainingSeries
    , remainingTile
    , removedTile
    , reportTitle
    , startAsk
    , velocityHint
    )

{-| The texts of the sprint report and its print page, both languages.
-}

import Copy exposing (pick)
import Copy.Count as Count
import Klar.Locale exposing (Locale)


reportTitle : Locale -> String
reportTitle l =
    pick l "Sprint report" "Sprintrapport"


committedTile : Locale -> String
committedTile l =
    pick l "Committed" "Forpliktet"


{-| In place of "Committed" for a sprint that has not started: nothing is frozen yet.
-}
plannedTile : Locale -> String
plannedTile l =
    pick l "Planned" "Planlagt"


completedTile : Locale -> String
completedTile l =
    pick l "Completed" "Fullført"


addedAfterStart : Locale -> String
addedAfterStart l =
    pick l "Added after start" "Lagt til etter start"


removedTile : Locale -> String
removedTile l =
    pick l "Removed" "Fjernet"


remainingTile : Locale -> String
remainingTile l =
    pick l "Remaining" "Gjenstår"


daysLeftTile : Locale -> String
daysLeftTile l =
    pick l "Days left" "Dager igjen"


points : Locale -> Int -> String
points l n =
    Count.points l n


burndownTitle : Locale -> String
burndownTitle l =
    pick l "Burndown" "Burndown"


remainingSeries : Locale -> String
remainingSeries l =
    pick l "Remaining" "Gjenstår"


idealSeries : Locale -> String
idealSeries l =
    pick l "Ideal" "Ideell"


issuesTitle : Locale -> String
issuesTitle l =
    pick l "Issues of the sprint" "Sakene i sprinten"


groupName : Locale -> Int -> String
groupName l group =
    case group of
        1 ->
            "1 " ++ pick l "Completed" "Fullført"

        2 ->
            "2 " ++ pick l "Not completed" "Ikke fullført"

        3 ->
            "3 " ++ pick l "Added after start" "Lagt til etter start"

        _ ->
            "4 " ++ pick l "Removed" "Fjernet"


planLink : Locale -> String
planLink l =
    pick l "Plan" "Planlegg"


printButton : Locale -> String
printButton l =
    pick l "Print" "Skriv ut"


printNow : Locale -> String
printNow l =
    pick l "Print this page" "Skriv ut siden"


printDocument : Locale -> String
printDocument l =
    pick l "Sprint report" "Sprintrapport"


generatedOn : Locale -> String -> String
generatedOn l day =
    pick l ("Report as of " ++ day) ("Rapport per " ++ day)


startAsk : Locale -> { points : Int, issues : Int, capacity : Int } -> String
startAsk l v =
    pick l
        ("Start with a commitment of "
            ++ Count.points l v.points
            ++ " in "
            ++ Count.issues l v.issues
            ++ ". The commitment is frozen: issues added later count as added after start."
            ++ capacityNote l v.points v.capacity
        )
        ("Start med en forpliktelse på "
            ++ Count.points l v.points
            ++ " i "
            ++ Count.issues l v.issues
            ++ ". Forpliktelsen fryses: saker som legges til senere telles som lagt til etter start."
            ++ capacityNote l v.points v.capacity
        )


capacityNote : Locale -> Int -> Int -> String
capacityNote l committed capacity =
    if capacity <= 0 then
        ""

    else if committed > capacity then
        pick l (" That is " ++ Count.points l (committed - capacity) ++ " over the capacity of " ++ String.fromInt capacity ++ ".") (" Det er " ++ String.fromInt (committed - capacity) ++ " poeng over kapasiteten på " ++ String.fromInt capacity ++ ".")

    else
        pick l " Capacity: " " Kapasitet: " ++ Count.points l capacity ++ "."


overCapacity : Locale -> Int -> Int -> String
overCapacity l committed capacity =
    pick l
        ("The commitment of " ++ Count.points l committed ++ " is above the capacity of " ++ String.fromInt capacity ++ ".")
        ("Forpliktelsen på " ++ String.fromInt committed ++ " poeng er over kapasiteten på " ++ String.fromInt capacity ++ ".")


plannedOverCapacity : Locale -> Int -> Int -> String
plannedOverCapacity l planned capacity =
    pick l
        ("Planned: " ++ Count.points l planned ++ ", above the capacity of " ++ String.fromInt capacity ++ ".")
        ("Planlagt: " ++ Count.points l planned ++ ", over kapasiteten på " ++ String.fromInt capacity ++ ".")


noCommitment : Locale -> String
noCommitment l =
    pick l "A planned sprint has no commitment yet: it is frozen when the sprint starts." "En planlagt sprint har ingen forpliktelse ennå: den fryses når sprinten starter."


closeTitle : Locale -> String -> String
closeTitle l name =
    pick l ("Close " ++ name) ("Avslutt " ++ name)


closeAsk : Locale -> Int -> String
closeAsk l n =
    if n == 1 then
        pick l "1 issue is not done. Where does it go?" "1 sak er ikke ferdig. Hvor skal den?"

    else
        pick l
            (String.fromInt n ++ " issues are not done. Where do they go?")
            (String.fromInt n ++ " saker er ikke ferdige. Hvor skal de?")


closeNothingOpen : Locale -> String
closeNothingOpen l =
    pick l "Every issue is done. The sprint closes with nothing to carry over." "Alle saker er ferdige. Sprinten avsluttes uten noe å ta med videre."


closeWhere : Locale -> String
closeWhere l =
    pick l "Move open issues to" "Flytt åpne saker til"


backlogOption : Locale -> String
backlogOption l =
    pick l "The backlog" "Backlogen"


closeConfirm : Locale -> String
closeConfirm l =
    pick l "Close sprint" "Avslutt sprint"


capacityTitle : Locale -> String
capacityTitle l =
    pick l "Capacity" "Kapasitet"


capacityOf : Locale -> Int -> Int -> String
capacityOf l committed capacity =
    String.fromInt committed ++ " / " ++ Count.points l capacity


velocityHint : Locale -> Int -> String
velocityHint l n =
    pick l "Velocity of the last three sprints: " "Hastighet de tre siste sprintene: " ++ Count.points l n
