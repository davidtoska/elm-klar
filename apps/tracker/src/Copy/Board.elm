module Copy.Board exposing
    ( anyone
    , assigneeFilter
    , blocked
    , cancel
    , commentsHeading
    , descriptionHeading
    , drawerFailed
    , drawerTitle
    , fieldAssignee
    , fieldDue
    , fieldEstimate
    , fieldPriority
    , fieldSprint
    , fieldStatus
    , fieldType
    , laneName
    , lanesLabel
    , lanesNone
    , lanesPerson
    , moveAnyway
    , moveAnywayQuestion
    , noComments
    , noDescription
    , openFullIssue
    , overrideQuestion
    , overrideTitle
    , reasonLabel
    , reasonShort
    , scopeAll
    , scopeLabel
    , scopeSprint
    )

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


scopeLabel : Locale -> String
scopeLabel l =
    pick l "Show" "Vis"


scopeSprint : Locale -> String
scopeSprint l =
    pick l "Active sprint" "Aktiv sprint"


scopeAll : Locale -> String
scopeAll l =
    pick l "All work in play" "Alt pågående arbeid"


assigneeFilter : Locale -> String
assigneeFilter l =
    pick l "Assignee" "Tilordnet"


lanesLabel : Locale -> String
lanesLabel l =
    pick l "Lanes" "Baner"


lanesNone : Locale -> String
lanesNone l =
    pick l "None" "Ingen"


lanesPerson : Locale -> String
lanesPerson l =
    pick l "By assignee" "Per ansvarlig"


{-| A person, or the two lanes that belong to nobody in particular.
-}
laneName : Locale -> String -> String -> String
laneName l key name =
    case key of
        "none" ->
            pick l "Unassigned" "Ingen ansvarlig"

        "others" ->
            pick l "Others" "Andre"

        _ ->
            name


anyone : Locale -> String
anyone l =
    pick l "Everyone" "Alle"


blocked : Locale -> String
blocked l =
    pick l "Blocked" "Blokkert"


overrideTitle : Locale -> String
overrideTitle l =
    pick l "Move over the limit" "Flytt over grensen"


overrideQuestion : Locale -> String -> Int -> String
overrideQuestion l name limit =
    pick l
        (name ++ " is at its limit of " ++ String.fromInt limit ++ ". Move anyway?")
        (name ++ " har nådd grensen på " ++ String.fromInt limit ++ ". Flytte likevel?")


moveAnywayQuestion : Locale -> String -> String
moveAnywayQuestion l sentence =
    sentence ++ pick l " Move anyway?" " Flytte likevel?"


reasonLabel : Locale -> String
reasonLabel l =
    pick l "Reason (written to the audit log)" "Grunn (skrives til revisjonsloggen)"


reasonShort : Locale -> String
reasonShort l =
    pick l "Give a reason of at least 3 characters." "Oppgi en grunn på minst 3 tegn."


moveAnyway : Locale -> String
moveAnyway l =
    pick l "Move anyway" "Flytt likevel"


cancel : Locale -> String
cancel l =
    pick l "Cancel" "Avbryt"


drawerTitle : Locale -> String -> String
drawerTitle _ key =
    key


descriptionHeading : Locale -> String
descriptionHeading l =
    pick l "Description" "Beskrivelse"


noDescription : Locale -> String
noDescription l =
    pick l "No description." "Ingen beskrivelse."


commentsHeading : Locale -> String
commentsHeading l =
    pick l "Latest comments" "Siste kommentarer"


noComments : Locale -> String
noComments l =
    pick l "No comments yet." "Ingen kommentarer ennå."


openFullIssue : Locale -> String
openFullIssue l =
    pick l "Open issue" "Åpne saken"


drawerFailed : Locale -> String
drawerFailed l =
    pick l "The issue could not be loaded." "Saken kunne ikke lastes."


fieldStatus : Locale -> String
fieldStatus l =
    pick l "Status" "Status"


fieldAssignee : Locale -> String
fieldAssignee l =
    pick l "Assignee" "Tilordnet"


fieldPriority : Locale -> String
fieldPriority l =
    pick l "Priority" "Prioritet"


fieldType : Locale -> String
fieldType l =
    pick l "Type" "Type"


fieldEstimate : Locale -> String
fieldEstimate l =
    pick l "Estimate" "Estimat"


fieldSprint : Locale -> String
fieldSprint l =
    pick l "Sprint" "Sprint"


fieldDue : Locale -> String
fieldDue l =
    pick l "Due" "Frist"
