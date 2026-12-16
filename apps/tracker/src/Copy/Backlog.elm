module Copy.Backlog exposing
    ( addedToSprint
    , backlogHint
    , backlogTitle
    , capacityOf
    , capacityPoints
    , capacitySaved
    , chooseProject
    , groupByLabel
    , groupNone
    , moveDown
    , moveUp
    , noBacklog
    , noProjectBody
    , openIssue
    , overCapacity
    , planHint
    , removedFromSprint
    , setEstimate
    , sortableLabel
    , tableLabel
    , total
    , truncatedNote
    , undo
    , unestimated
    , velocityHint
    )

{-| The texts of the backlog and the sprint planning page, both languages.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


backlogTitle : Locale -> String
backlogTitle l =
    pick l "Backlog" "Backlog"


backlogHint : Locale -> String
backlogHint l =
    pick l "Triaged open issues of the project, in rank order. Group them, search them, export them." "Triagerte åpne saker i prosjektet, i rangert rekkefølge. Grupper, søk og eksporter."


noBacklog : Locale -> String
noBacklog l =
    pick l "The backlog is empty" "Backlog er tom"


chooseProject : Locale -> String
chooseProject l =
    pick l "Choose a project" "Velg et prosjekt"


noProjectBody : Locale -> String
noProjectBody l =
    pick l "The backlog is shown for one project. Pick one in the project menu." "Backlog vises for ett prosjekt. Velg ett i prosjektmenyen."


groupByLabel : Locale -> String
groupByLabel l =
    pick l "Group by" "Grupper etter"


groupNone : Locale -> String
groupNone l =
    pick l "None" "Ingen"


tableLabel : Locale -> String
tableLabel l =
    pick l "Backlog issues" "Backlog-saker"


openIssue : Locale -> String
openIssue l =
    pick l "Open issue" "Åpne sak"


total : Locale -> Int -> Int -> String
total l count points =
    String.fromInt count ++ pick l " issues, " " saker, " ++ String.fromInt points ++ pick l " points" " poeng"


truncatedNote : Locale -> Int -> String
truncatedNote l shown =
    pick l ("Only the first " ++ String.fromInt shown ++ " issues are shown.") ("Bare de første " ++ String.fromInt shown ++ " sakene vises.")


unestimated : Locale -> String
unestimated l =
    pick l "Not estimated" "Uten estimat"


planHint : Locale -> String
planHint l =
    pick l "Pick issues on the left and add them. Put the sprint in order on the right, by dragging or with the move buttons." "Velg saker til venstre og legg dem til. Sorter sprinten til høyre, ved å dra eller med flytteknappene."


sortableLabel : Locale -> String
sortableLabel l =
    pick l "Sprint order" "Rekkefølge i sprinten"


moveUp : Locale -> String
moveUp l =
    pick l "Move up" "Flytt opp"


moveDown : Locale -> String
moveDown l =
    pick l "Move down" "Flytt ned"


setEstimate : Locale -> String -> String
setEstimate l key =
    pick l ("Estimate of " ++ key) ("Estimat for " ++ key)


velocityHint : Locale -> Int -> String
velocityHint l velocity =
    pick l ("Velocity: " ++ String.fromInt velocity ++ " points, the mean of the last three closed sprints.") ("Hastighet: " ++ String.fromInt velocity ++ " poeng, snittet av de tre siste avsluttede sprintene.")


capacityPoints : Locale -> String
capacityPoints l =
    pick l "Capacity per person (points)" "Kapasitet per person (poeng)"


capacityOf : Locale -> String -> Int -> Int -> String
capacityOf l name load capacity =
    name ++ ": " ++ String.fromInt load ++ " / " ++ String.fromInt capacity


overCapacity : Locale -> String -> String
overCapacity l name =
    pick l (name ++ " has more points than capacity.") (name ++ " har flere poeng enn kapasitet.")


capacitySaved : Locale -> String
capacitySaved l =
    pick l "Capacity saved" "Kapasiteten er lagret"


addedToSprint : Locale -> Int -> String
addedToSprint l n =
    pick l (String.fromInt n ++ " issues added to the sprint.") (String.fromInt n ++ " saker lagt til i sprinten.")


removedFromSprint : Locale -> Int -> String
removedFromSprint l n =
    pick l (String.fromInt n ++ " issues taken out of the sprint.") (String.fromInt n ++ " saker tatt ut av sprinten.")


undo : Locale -> String
undo l =
    pick l "Undo" "Angre"
