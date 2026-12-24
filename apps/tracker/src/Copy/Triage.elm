module Copy.Triage exposing
    ( accepted
    , assignKey
    , clear
    , closeAs
    , closeFirst
    , closedAs
    , declined
    , duplicatesTitle
    , failed
    , goTriage
    , handled
    , hint
    , keysHint
    , labelsKey
    , noDuplicates
    , noSuggestion
    , openIssue
    , priorityKey
    , queueLabel
    , reported
    , shown
    , title
    )

{-| The texts of the triage queue (screen 29). The three actions share the words of the issue page
(`Copy.Discussion`).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


title : Locale -> String
title l =
    pick l "Triage" "Triage"


goTriage : Locale -> String
goTriage l =
    pick l "Go to triage" "Gå til triage"


hint : Locale -> String
hint l =
    pick l "Issues in your projects that nobody has looked at yet, the oldest first." "Saker i prosjektene dine som ingen har sett på ennå, de eldste først."


keysHint : Locale -> String
keysHint l =
    pick l
        "Keys: A assigns, L sets labels, D closes as the first duplicate, X declines. The keys of the list are under it."
        "Taster: A tildeler, L setter etiketter, D lukker som første duplikat, X avviser. Tastene i listen står under den."


queueLabel : Locale -> String
queueLabel l =
    pick l "Issues to triage" "Saker til triage"


reported : Locale -> String
reported l =
    pick l "Reported" "Meldt"


duplicatesTitle : Locale -> String
duplicatesTitle l =
    pick l "Possible duplicates" "Mulige duplikater"


noDuplicates : Locale -> String
noDuplicates l =
    pick l "No open issue in this project has a title like this one." "Ingen åpen sak i prosjektet har en tittel som ligner."


noSuggestion : Locale -> String
noSuggestion l =
    pick l "There is no suggested duplicate to close this issue as." "Det finnes ikke noe forslag til duplikat å lukke saken som."


closeAs : Locale -> String -> String
closeAs l key =
    pick l "Close as duplicate of " "Lukk som duplikat av " ++ key


closeFirst : Locale -> String
closeFirst l =
    pick l "Close as the first suggested duplicate" "Lukk som det første foreslåtte duplikatet"


openIssue : Locale -> String
openIssue l =
    pick l "Open issue" "Åpne saken"


priorityKey : Locale -> String -> String
priorityKey l name =
    pick l "Set priority: " "Sett prioritet: " ++ name


assignKey : Locale -> String
assignKey l =
    pick l "Assign" "Tildel"


labelsKey : Locale -> String
labelsKey l =
    pick l "Set labels" "Sett etiketter"


accepted : Locale -> String -> String
accepted l key =
    key ++ pick l " is accepted" " er godtatt"


closedAs : Locale -> String -> String -> String
closedAs l key other =
    key ++ pick l " is closed as a duplicate of " " er lukket som duplikat av " ++ other


declined : Locale -> String -> String
declined l key =
    key ++ pick l " is declined" " er avvist"


clear : Locale -> String
clear l =
    pick l "Triage is clear" "Ingenting venter på triage"


handled : Locale -> Int -> String
handled l n =
    pick l
        ("You have handled " ++ String.fromInt n ++ " today.")
        ("Du har behandlet " ++ String.fromInt n ++ " i dag.")


shown : Locale -> Int -> Int -> String
shown l n total =
    pick l
        ("The " ++ String.fromInt n ++ " oldest of " ++ String.fromInt total ++ " are shown.")
        ("De " ++ String.fromInt n ++ " eldste av " ++ String.fromInt total ++ " vises.")


failed : Locale -> String
failed l =
    pick l "The suggestions could not be loaded." "Forslagene kunne ikke hentes."
