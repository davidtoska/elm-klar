module Copy.Issues exposing
    ( assignToMe
    , assigned
    , assignedTo
    , blocked
    , category
    , categoryName
    , clearParent
    , dueDate
    , filtersLabel
    , label
    , me
    , mixedFilters
    , openIssue
    , overdue
    , parentTag
    , pillMine
    , pillOpen
    , pillOverdue
    , sprint
    , sprintActive
    , summaryLine
    , triaged
    , unsupportedRule
    )

{-| The texts of the all-issues list: filter fields, quick pills, the totals line and the row
actions, both languages. The words every screen shares stay in `Copy`.
-}

import Copy exposing (pick)
import Copy.Count as Count
import Klar.Locale exposing (Locale)


filtersLabel : Locale -> String
filtersLabel l =
    pick l "Issue filters" "Filtre for saker"


category : Locale -> String
category l =
    pick l "Status category" "Statuskategori"


categoryName : Locale -> String -> String
categoryName l name =
    case name of
        "todo" ->
            pick l "To do" "Å gjøre"

        "doing" ->
            pick l "In progress" "Pågår"

        "done" ->
            pick l "Done" "Ferdig"

        _ ->
            name


dueDate : Locale -> String
dueDate l =
    pick l "Due date" "Frist"


blocked : Locale -> String
blocked l =
    pick l "Blocked" "Blokkert"


overdue : Locale -> String
overdue l =
    pick l "Overdue" "Forfalt"


triaged : Locale -> String
triaged l =
    pick l "Triaged" "Triagert"


label : Locale -> String
label l =
    pick l "Label" "Merke"


sprint : Locale -> String
sprint l =
    pick l "Sprint" "Sprint"


sprintActive : Locale -> String
sprintActive l =
    pick l "Active sprint" "Aktiv sprint"


me : Locale -> String
me l =
    pick l "Me" "Meg"


assigned : Locale -> String
assigned l =
    pick l "Assignee" "Ansvarlig"


pillOpen : Locale -> String
pillOpen l =
    pick l "Open" "Åpne"


pillMine : Locale -> String
pillMine l =
    pick l "Assigned to me" "Tildelt meg"


pillOverdue : Locale -> String
pillOverdue l =
    pick l "Overdue" "Forfalt"


summaryLine : Locale -> { total : Int, points : Int, unestimated : Int, open : Int, overdue : Int } -> String
summaryLine l s =
    pick l
        (Count.issues l s.total ++ ", " ++ Count.points l s.points ++ " (" ++ String.fromInt s.unestimated ++ " unestimated), " ++ String.fromInt s.open ++ " open, " ++ String.fromInt s.overdue ++ " overdue")
        (Count.issues l s.total ++ ", " ++ Count.points l s.points ++ " (" ++ String.fromInt s.unestimated ++ " uten estimat), " ++ String.fromInt s.open ++ " åpne, " ++ String.fromInt s.overdue ++ " forfalt")


parentTag : Locale -> String -> String
parentTag l key =
    pick l ("Children of " ++ key) ("Underordnet " ++ key)


clearParent : Locale -> String
clearParent l =
    pick l "Show all issues" "Vis alle saker"


unsupportedRule : Locale -> String
unsupportedRule l =
    pick l
        "This view has a nested or \"any of\" group that the issue list cannot send to the server. That part is ignored."
        "Dette utvalget har en nestet gruppe eller en «en av»-gruppe som sakslisten ikke kan sende til tjeneren. Den delen er ignorert."


mixedFilters : Locale -> String
mixedFilters l =
    pick l "Status, sprint and label need exactly one project." "Status, sprint og merke trenger nøyaktig ett prosjekt."


openIssue : Locale -> String
openIssue l =
    pick l "Open" "Åpne"


assignedTo : Locale -> String -> String
assignedTo l key =
    pick l (key ++ " is assigned to you") (key ++ " er tildelt deg")


assignToMe : Locale -> String
assignToMe l =
    pick l "Assign to me" "Tildel meg"
