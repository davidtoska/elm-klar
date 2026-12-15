module Copy.Tenants exposing
    ( colCountry
    , colCreated
    , colLastActivity
    , colMrr
    , colName
    , colPlan
    , colSeats
    , colStatus
    , exportCsv
    , filterBarLabel
    , filterCountry
    , filterCreated
    , filterMrr
    , filterPlan
    , filterRegion
    , filterStatus
    , filterTag
    , intro
    , regionName
    , searchPlaceholder
    , tableLabel
    )

{-| The texts of the Tenants list.
-}

import Klar.Locale as Locale exposing (Locale)


exportCsv : Locale -> String
exportCsv locale =
    Locale.pick locale { nb = "Eksporter CSV", en = "Export CSV" }


intro : Locale -> String
intro locale =
    Locale.pick locale
        { nb = "Alle kundene til Fjordbase: søk, filtrer og sorter."
        , en = "Every customer of Fjordbase: search, filter and sort."
        }


tableLabel : Locale -> String
tableLabel locale =
    Locale.pick locale { nb = "Kunder", en = "Tenants" }


filterBarLabel : Locale -> String
filterBarLabel locale =
    Locale.pick locale { nb = "Filtre for kunder", en = "Tenant filters" }


searchPlaceholder : Locale -> String
searchPlaceholder locale =
    Locale.pick locale { nb = "Søk i navn, kortnavn og organisasjonsnummer", en = "Search name, slug and organisation number" }


colName : Locale -> String
colName locale =
    Locale.pick locale { nb = "Navn", en = "Name" }


colStatus : Locale -> String
colStatus _ =
    "Status"


colPlan : Locale -> String
colPlan locale =
    Locale.pick locale { nb = "Plan", en = "Plan" }


colCountry : Locale -> String
colCountry locale =
    Locale.pick locale { nb = "Land", en = "Country" }


colSeats : Locale -> String
colSeats locale =
    Locale.pick locale { nb = "Plasser", en = "Seats" }


colMrr : Locale -> String
colMrr _ =
    "MRR"


colCreated : Locale -> String
colCreated locale =
    Locale.pick locale { nb = "Opprettet", en = "Created" }


colLastActivity : Locale -> String
colLastActivity locale =
    Locale.pick locale { nb = "Siste aktivitet", en = "Last activity" }


filterStatus : Locale -> String
filterStatus =
    colStatus


filterPlan : Locale -> String
filterPlan =
    colPlan


filterCountry : Locale -> String
filterCountry =
    colCountry


filterRegion : Locale -> String
filterRegion locale =
    Locale.pick locale { nb = "Region", en = "Region" }


filterTag : Locale -> String
filterTag locale =
    Locale.pick locale { nb = "Merke", en = "Tag" }


filterCreated : Locale -> String
filterCreated =
    colCreated


filterMrr : Locale -> String
filterMrr locale =
    Locale.pick locale { nb = "MRR (kroner)", en = "MRR (NOK)" }


regionName : Locale -> String -> String
regionName _ code =
    String.toUpper code
