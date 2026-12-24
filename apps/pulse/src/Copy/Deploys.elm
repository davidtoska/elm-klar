module Copy.Deploys exposing
    ( after
    , authorColumn
    , before
    , blastEmpty
    , blastFails
    , blastFailsNone
    , blastHeading
    , blastLoses
    , dependenciesAria
    , dependenciesLead
    , dependenciesTitle
    , deploysAria
    , deploysLead
    , deploysTitle
    , directionDown
    , directionLabel
    , directionUp
    , factsHeading
    , filterAuthor
    , filterService
    , followed
    , hopsLabel
    , impactAria
    , incidentsHeading
    , noIncidents
    , noRoots
    , noSelection
    , onlyDifferences
    , openService
    , pick
    , rollbackConfirm
    , rollbackLabel
    , rolledBack
    , rootsLabel
    , searchDeploys
    , serviceColumn
    , statusColumn
    , timeColumn
    , versionColumn
    , viewsLabel
    )

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


deploysTitle : Locale -> String
deploysTitle l =
    pick l "Deploys" "Utrullinger"


deploysLead : Locale -> String
deploysLead l =
    pick l "What changed, anywhere. Open a deploy to see the 30 minutes before and after it." "Hva som endret seg, hvor som helst. Åpne en utrulling for å se de 30 minuttene før og etter."


viewsLabel : Locale -> String
viewsLabel l =
    pick l "Views" "Visninger"


deploysAria : Locale -> String
deploysAria l =
    pick l "Deploys" "Utrullinger"


timeColumn : Locale -> String
timeColumn l =
    pick l "Time" "Tid"


serviceColumn : Locale -> String
serviceColumn l =
    pick l "Service" "Tjeneste"


versionColumn : Locale -> String
versionColumn l =
    pick l "Version" "Versjon"


authorColumn : Locale -> String
authorColumn l =
    pick l "Author" "Forfatter"


statusColumn : Locale -> String
statusColumn l =
    pick l "Status" "Status"


filterService : Locale -> String
filterService l =
    pick l "Service key" "Tjenestenøkkel"


filterAuthor : Locale -> String
filterAuthor l =
    pick l "Author" "Forfatter"


followed : Locale -> String
followed l =
    pick l "Followed by fault" "Fulgt av feil"


rolledBack : Locale -> String
rolledBack l =
    pick l "Rolled back" "Rullet tilbake"


before : Locale -> String
before l =
    pick l "30 minutes before" "30 minutter før"


after : Locale -> String
after l =
    pick l "30 minutes after" "30 minutter etter"


onlyDifferences : Locale -> String
onlyDifferences l =
    pick l "Only differences" "Bare forskjeller"


impactAria : Locale -> String
impactAria l =
    pick l "Before and after the deploy" "Før og etter utrullingen"


incidentsHeading : Locale -> String
incidentsHeading l =
    pick l "Incidents it may have caused" "Hendelser den kan ha forårsaket"


noIncidents : Locale -> String
noIncidents l =
    pick l "No incident opened on this service within 90 minutes after the deploy." "Ingen hendelse ble åpnet på tjenesten innen 90 minutter etter utrullingen."


rollbackLabel : Locale -> String
rollbackLabel l =
    pick l "Roll back" "Rull tilbake"


rollbackConfirm : Locale -> String -> String -> String
rollbackConfirm l service version =
    pick l ("Roll back " ++ service ++ " " ++ version ++ "? The previous version is deployed again.") ("Rulle tilbake " ++ service ++ " " ++ version ++ "? Forrige versjon rulles ut igjen.")


dependenciesTitle : Locale -> String
dependenciesTitle l =
    pick l "Dependencies" "Avhengigheter"


dependenciesLead : Locale -> String
dependenciesLead l =
    pick l "Open a service to load what it depends on, or what depends on it." "Åpne en tjeneste for å laste det den avhenger av, eller det som avhenger av den."


dependenciesAria : Locale -> String
dependenciesAria l =
    pick l "Dependency tree" "Avhengighetstre"


directionLabel : Locale -> String
directionLabel l =
    pick l "Direction" "Retning"


directionDown : Locale -> String
directionDown l =
    pick l "Depends on" "Avhenger av"


directionUp : Locale -> String
directionUp l =
    pick l "Used by" "Brukes av"


rootsLabel : Locale -> String
rootsLabel l =
    pick l "Tier 1 services" "Nivå 1-tjenester"


noRoots : Locale -> String
noRoots l =
    pick l "No tier 1 services." "Ingen nivå 1-tjenester."


noSelection : Locale -> String
noSelection l =
    pick l "Select a service in the tree to see its facts and blast radius." "Velg en tjeneste i treet for å se fakta og rekkevidde."


factsHeading : Locale -> String
factsHeading l =
    pick l "Facts" "Fakta"


blastHeading : Locale -> String
blastHeading l =
    pick l "Blast radius" "Rekkevidde"


blastEmpty : Locale -> String
blastEmpty l =
    pick l "Nothing depends on this service." "Ingenting avhenger av denne tjenesten."


blastFails : Locale -> Int -> String
blastFails l n =
    pick l ("Fails with it (" ++ String.fromInt n ++ ")") ("Svikter sammen med den (" ++ String.fromInt n ++ ")")


blastFailsNone : Locale -> String
blastFailsNone l =
    pick l "No service has a critical dependency on this one." "Ingen tjeneste har en kritisk avhengighet til denne."


blastLoses : Locale -> Int -> String
blastLoses l n =
    pick l ("Loses something, keeps running (" ++ String.fromInt n ++ ")") ("Mister noe, men kjører videre (" ++ String.fromInt n ++ ")")


hopsLabel : Locale -> Int -> String
hopsLabel l n =
    pick l (String.fromInt n ++ " hop" ++ plural n) (String.fromInt n ++ " ledd")


plural : Int -> String
plural n =
    if n == 1 then
        ""

    else
        "s"


openService : Locale -> String
openService l =
    pick l "Open service" "Åpne tjeneste"


searchDeploys : Locale -> String
searchDeploys l =
    pick l "Search service, version or author" "Søk i tjeneste, versjon eller person"
