module Copy.Catalogue exposing
    ( actionLabel
    , archive
    , archiveBody
    , archiveTitle
    , archivedNote
    , archivedToast
    , authorColumn
    , breadcrumbServices
    , critical
    , dependenciesEmpty
    , dependenciesTab
    , dependentsHeading
    , dependsOnHeading
    , deployStatus
    , deploysAria
    , deploysEmpty
    , deploysTab
    , descriptionLabel
    , editService
    , errorRateColumn
    , exportCsv
    , factsAria
    , filterKind
    , filterStatus
    , filterTag
    , filterTeam
    , filterTier
    , historyAria
    , historyEmpty
    , historyTab
    , hostsLabel
    , incidentsColumn
    , kindColumn
    , languageLabel
    , modeName
    , nameColumn
    , needsPermission
    , newService
    , noMatch
    , noMatchHint
    , noteColumn
    , openIncidentsLabel
    , ownedBy
    , p95Column
    , repoLabel
    , runbookLabel
    , searchPlaceholder
    , serviceNotFound
    , servicesAria
    , servicesLead
    , servicesTitle
    , sparkColumn
    , statusColumn
    , statusSinceLabel
    , tabsAria
    , tagsLabel
    , teamColumn
    , teamLabel
    , tierColumn
    , versionColumn
    , whenColumn
    )

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


servicesTitle : Locale -> String
servicesTitle l =
    pick l "Services" "Tjenester"


servicesLead : Locale -> String
servicesLead l =
    pick l "Everything Brygga Commerce runs, with its owner and state." "Alt Brygga Commerce kjører, med eier og tilstand."


servicesAria : Locale -> String
servicesAria l =
    pick l "Services" "Tjenester"


searchPlaceholder : Locale -> String
searchPlaceholder l =
    pick l "Search name, key or description" "Søk i navn, nøkkel eller beskrivelse"


editService : Locale -> String
editService l =
    pick l "Edit" "Endre"


ownedBy : Locale -> String -> String
ownedBy l team =
    pick l ("Owned by team " ++ team) ("Eies av teamet " ++ team)


newService : Locale -> String
newService l =
    pick l "New service" "Ny tjeneste"


needsPermission : Locale -> String -> String
needsPermission l permission =
    pick l ("Needs permission " ++ permission) ("Krever tillatelsen " ++ permission)


exportCsv : Locale -> String
exportCsv l =
    pick l "Download CSV" "Last ned CSV"


noMatch : Locale -> String
noMatch l =
    pick l "No service matches" "Ingen tjenester passer"


noMatchHint : Locale -> String
noMatchHint l =
    pick l "Change the search or clear the filters." "Endre søket eller fjern filtrene."


nameColumn : Locale -> String
nameColumn l =
    pick l "Name" "Navn"


kindColumn : Locale -> String
kindColumn l =
    pick l "Kind" "Type"


tierColumn : Locale -> String
tierColumn l =
    pick l "Tier" "Nivå"


teamColumn : Locale -> String
teamColumn l =
    pick l "Team" "Team"


statusColumn : Locale -> String
statusColumn l =
    pick l "Status" "Status"


errorRateColumn : Locale -> String
errorRateColumn l =
    pick l "Error rate" "Feilrate"


p95Column : Locale -> String
p95Column l =
    pick l "p95 (ms)" "p95 (ms)"


sparkColumn : Locale -> String
sparkColumn l =
    pick l "Last 24 hours" "Siste 24 timer"


incidentsColumn : Locale -> String
incidentsColumn l =
    pick l "Open incidents" "Åpne hendelser"


filterTeam : Locale -> String
filterTeam l =
    pick l "Team" "Team"


filterTier : Locale -> String
filterTier l =
    pick l "Tier" "Nivå"


filterKind : Locale -> String
filterKind l =
    pick l "Kind" "Type"


filterStatus : Locale -> String
filterStatus l =
    pick l "Status" "Status"


filterTag : Locale -> String
filterTag l =
    pick l "Tag" "Merke"


breadcrumbServices : Locale -> String
breadcrumbServices l =
    pick l "Services" "Tjenester"


serviceNotFound : Locale -> String
serviceNotFound l =
    pick l "This service does not exist" "Denne tjenesten finnes ikke"


tabsAria : Locale -> String
tabsAria l =
    pick l "Service sections" "Seksjoner for tjenesten"


dependenciesTab : Locale -> String
dependenciesTab l =
    pick l "Dependencies" "Avhengigheter"


deploysTab : Locale -> String
deploysTab l =
    pick l "Deploys" "Utrullinger"


historyTab : Locale -> String
historyTab l =
    pick l "History" "Historikk"


factsAria : Locale -> String
factsAria l =
    pick l "Facts" "Fakta"


descriptionLabel : Locale -> String
descriptionLabel l =
    pick l "Description" "Beskrivelse"


teamLabel : Locale -> String
teamLabel l =
    pick l "Owner team" "Eierteam"


tagsLabel : Locale -> String
tagsLabel l =
    pick l "Tags" "Merker"


languageLabel : Locale -> String
languageLabel l =
    pick l "Language" "Språk"


repoLabel : Locale -> String
repoLabel l =
    pick l "Repository" "Kodelager"


runbookLabel : Locale -> String
runbookLabel l =
    pick l "Runbook" "Driftshåndbok"


hostsLabel : Locale -> String
hostsLabel l =
    pick l "Hosts" "Verter"


openIncidentsLabel : Locale -> String
openIncidentsLabel l =
    pick l "Open incidents" "Åpne hendelser"


statusSinceLabel : Locale -> String
statusSinceLabel l =
    pick l "In this state since" "I denne tilstanden siden"


archivedNote : Locale -> String
archivedNote l =
    pick l "This service is archived. The charts show what was measured until then." "Denne tjenesten er arkivert. Diagrammene viser det som ble målt frem til da."


dependsOnHeading : Locale -> String
dependsOnHeading l =
    pick l "Depends on" "Avhenger av"


dependentsHeading : Locale -> String
dependentsHeading l =
    pick l "Used by" "Brukes av"


dependenciesEmpty : Locale -> String
dependenciesEmpty l =
    pick l "None" "Ingen"


critical : Locale -> String
critical l =
    pick l "critical" "kritisk"


modeName : Locale -> String -> String
modeName l mode =
    case mode of
        "sync" ->
            pick l "synchronous" "synkron"

        "async" ->
            pick l "asynchronous" "asynkron"

        other ->
            other


deploysAria : Locale -> String
deploysAria l =
    pick l "Deploys of this service" "Utrullinger av denne tjenesten"


deploysEmpty : Locale -> String
deploysEmpty l =
    pick l "No deploys yet" "Ingen utrullinger ennå"


versionColumn : Locale -> String
versionColumn l =
    pick l "Version" "Versjon"


authorColumn : Locale -> String
authorColumn l =
    pick l "Author" "Forfatter"


whenColumn : Locale -> String
whenColumn l =
    pick l "When" "Når"


deployStatus : Locale -> String -> String
deployStatus l status =
    case status of
        "succeeded" ->
            pick l "Succeeded" "Vellykket"

        "rolled_back" ->
            pick l "Rolled back" "Rullet tilbake"

        other ->
            other


historyAria : Locale -> String
historyAria l =
    pick l "History of this service" "Historikk for denne tjenesten"


historyEmpty : Locale -> String
historyEmpty l =
    pick l "Nothing has been changed yet" "Ingenting er endret ennå"


archive : Locale -> String
archive l =
    pick l "Archive" "Arkiver"


archiveTitle : Locale -> String -> String
archiveTitle l name =
    pick l ("Archive " ++ name ++ "?") ("Arkivere " ++ name ++ "?")


archiveBody : Locale -> String
archiveBody l =
    pick l "The service leaves the lists and its rules stop. Its history is kept. An archived service cannot be restored from the app." "Tjenesten forsvinner fra listene, og reglene for den stopper. Historikken blir værende. En arkivert tjeneste kan ikke hentes tilbake fra appen."


archivedToast : Locale -> String
archivedToast l =
    pick l "The service is archived." "Tjenesten er arkivert."


{-| What was done to the service, from the audit's code.
-}
actionLabel : Locale -> String -> String
actionLabel l action =
    case action of
        "service.create" ->
            pick l "Created" "Opprettet"

        "service.update" ->
            pick l "Changed" "Endret"

        "service.archive" ->
            pick l "Archived" "Arkivert"

        other ->
            other


noteColumn : Locale -> String
noteColumn l =
    pick l "Note" "Merknad"
