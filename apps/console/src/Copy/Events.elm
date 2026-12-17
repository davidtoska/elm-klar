module Copy.Events exposing
    ( close
    , colDeliveries
    , deliveriesLabel
    , drawerTitle
    , emptyText
    , emptyTitle
    , eventLink
    , filterBarLabel
    , intro
    , noDeliveries
    , openDelivery
    , payloadLabel
    , scopeNote
    , searchPlaceholder
    , showAll
    , tableLabel
    , title
    )

{-| The texts of the event log (screen 46), nb and en.
-}

import Klar.Locale as Locale exposing (Locale)


title : Locale -> String
title locale =
    Locale.pick locale { nb = "Hendelseslogg", en = "Event log" }


intro : Locale -> String
intro locale =
    Locale.pick locale
        { nb = "Alle hendelser plattformen har sendt, med innhold og leveringer."
        , en = "Every event the platform emitted, with its payload and deliveries."
        }


tableLabel : Locale -> String
tableLabel locale =
    title locale


filterBarLabel : Locale -> String
filterBarLabel locale =
    Locale.pick locale { nb = "Filtrer hendelser", en = "Filter events" }


searchPlaceholder : Locale -> String
searchPlaceholder locale =
    Locale.pick locale { nb = "Søk i id eller type", en = "Search id or type" }


colDeliveries : Locale -> String
colDeliveries locale =
    Locale.pick locale { nb = "Leveringer", en = "Deliveries" }


emptyTitle : Locale -> String
emptyTitle locale =
    Locale.pick locale { nb = "Ingen hendelser", en = "No events" }


emptyText : Locale -> String
emptyText locale =
    Locale.pick locale
        { nb = "Ingen hendelser passer til filtrene."
        , en = "No event matches the filters."
        }


drawerTitle : Locale -> String
drawerTitle locale =
    Locale.pick locale { nb = "Hendelse", en = "Event" }


payloadLabel : Locale -> String
payloadLabel locale =
    Locale.pick locale { nb = "Innhold", en = "Payload" }


deliveriesLabel : Locale -> String
deliveriesLabel locale =
    colDeliveries locale


noDeliveries : Locale -> String
noDeliveries locale =
    Locale.pick locale
        { nb = "Hendelsen ble ikke levert til noe endepunkt."
        , en = "The event was not sent to any endpoint."
        }


openDelivery : Locale -> String
openDelivery locale =
    Locale.pick locale { nb = "Åpne", en = "Open" }


close : Locale -> String
close locale =
    Locale.pick locale { nb = "Lukk", en = "Close" }


eventLink : Locale -> String
eventLink locale =
    Locale.pick locale { nb = "Vis i hendelsesloggen", en = "Show in the event log" }


scopeNote : Locale -> String -> String
scopeNote locale tenant =
    Locale.pick locale { nb = "Bare organisasjon " ++ tenant, en = "Only organisation " ++ tenant }


showAll : Locale -> String
showAll locale =
    Locale.pick locale { nb = "Vis alle", en = "Show all" }
