module Copy.Tenants exposing
    ( addTag
    , bulkDone
    , bulkTag
    , colCountry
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
    , quickEnterprise
    , quickSuspended
    , quickTrials
    , regionName
    , removeTag
    , searchPlaceholder
    , sharedViewName
    , tableLabel
    , tagMissing
    , viewsLabel
    )

{-| The texts of the Tenants list.
-}

import Klar.Format as Format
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


viewsLabel : Locale -> String
viewsLabel locale =
    Locale.pick locale { nb = "Visninger", en = "Views" }


{-| A shared view's name in the person's language; an unknown key keeps the server's name.
-}
sharedViewName : Locale -> String -> String -> String
sharedViewName locale key name =
    case key of
        "trials" ->
            Locale.pick locale { nb = "Prøveperioder", en = "Trials" }

        "suspended" ->
            Locale.pick locale { nb = "Suspendert", en = "Suspended" }

        "top-mrr" ->
            Locale.pick locale { nb = "Høyest MRR", en = "Top MRR" }

        _ ->
            name


quickTrials : Locale -> String
quickTrials locale =
    Locale.pick locale { nb = "Prøveperioder", en = "Trials" }


quickSuspended : Locale -> String
quickSuspended locale =
    Locale.pick locale { nb = "Suspendert", en = "Suspended" }


quickEnterprise : Locale -> String
quickEnterprise _ =
    "Enterprise"


bulkTag : Locale -> String
bulkTag locale =
    Locale.pick locale { nb = "Merke for de valgte", en = "Tag for the selected" }


addTag : Locale -> String
addTag locale =
    Locale.pick locale { nb = "Legg til merke", en = "Add tag" }


removeTag : Locale -> String
removeTag locale =
    Locale.pick locale { nb = "Fjern merke", en = "Remove tag" }


tagMissing : Locale -> String
tagMissing locale =
    Locale.pick locale { nb = "Skriv et merke først.", en = "Type a tag first." }


bulkDone : Locale -> { changed : Int, total : Int } -> String
bulkDone locale { changed, total } =
    Locale.pick locale
        { nb = "Endret " ++ Format.int locale changed ++ " av " ++ Format.int locale total ++ " kunder."
        , en = "Changed " ++ Format.int locale changed ++ " of " ++ Format.int locale total ++ " tenants."
        }
