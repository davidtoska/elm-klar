module Copy.Search exposing (actions, clear, declare, emptyBody, emptyTitle, field, goToSearch, hint, incidents, otherLanguage, otherMode, rules, runScenario, searchFor, services, title)

{-| The words of the search page and the palette's remote sections.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


title : Locale -> String
title l =
    pick l "Search" "Søk"


field : Locale -> String
field l =
    pick l "Search services, incidents and rules" "Søk i tjenester, hendelser og regler"


hint : Locale -> String
hint l =
    pick l "Type a name, a key or an incident number such as INC-12." "Skriv et navn, en nøkkel eller et hendelsesnummer som INC-12."


services : Locale -> String
services l =
    pick l "Services" "Tjenester"


incidents : Locale -> String
incidents l =
    pick l "Incidents" "Hendelser"


rules : Locale -> String
rules l =
    pick l "Alert rules" "Varslingsregler"


emptyTitle : Locale -> String -> String
emptyTitle l q =
    pick l ("Nothing matches “" ++ q ++ "”") ("Ingenting passer til «" ++ q ++ "»")


emptyBody : Locale -> String
emptyBody l =
    pick l "Try a shorter word, or clear the search." "Prøv et kortere ord, eller tøm søket."


clear : Locale -> String
clear l =
    pick l "Clear search" "Tøm søket"


actions : Locale -> String
actions l =
    pick l "Actions" "Handlinger"


declare : Locale -> String
declare l =
    pick l "Declare incident" "Erklær hendelse"


runScenario : Locale -> String
runScenario l =
    pick l "Run a scenario" "Kjør et scenario"


otherLanguage : Locale -> String
otherLanguage l =
    pick l "Bytt til norsk" "Switch to English"


otherMode : Locale -> Bool -> String
otherMode l dark =
    if dark then
        pick l "Switch to light mode" "Bytt til lys modus"

    else
        pick l "Switch to dark mode" "Bytt til mørk modus"


goToSearch : Locale -> String
goToSearch l =
    pick l "Go to search" "Gå til søk"


searchFor : Locale -> String
searchFor l =
    pick l "Search" "Søk"
