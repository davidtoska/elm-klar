module Copy.Order exposing
    ( amend
    , amendHint
    , close
    , covered
    , creditFinanceReleases
    , creditHold
    , creditYouRelease
    , draftHint
    , event
    , historyLabel
    , inStock
    , incoming
    , lifecycle
    , lifecycleHint
    , newOrder
    , noIncoming
    , promisedFor
    , shortBy
    , stopAmending
    , transfer
    , unavailable
    , whyLate
    )

{-| Texts of the order workspace added in H12 (history tab, the "why is this line late" drawer
and the lifecycle side panel); `Copy.Sales` keeps the earlier ones.
-}

import Copy exposing (counted, pick)
import Klar.Locale exposing (Locale)


historyLabel : Locale -> String
historyLabel locale =
    pick locale "Changes to this order" "Endringer på denne ordren"


whyLate : Locale -> String
whyLate locale =
    pick locale "Why is this line late?" "Hvorfor er denne linjen forsinket?"


close : Locale -> String
close locale =
    pick locale "Close" "Lukk"


covered : Locale -> String
covered locale =
    pick locale "This line is covered: stock and incoming goods meet the promised date." "Linjen er dekket: lager og innkommende varer treffer lovet dato."


shortBy : Locale -> Int -> String -> String -> String
shortBy locale units earliest due =
    pick locale
        (counted units "unit is" "units are" ++ " not in stock or on a purchase in time. " ++ earliestEn earliest due)
        (counted units "enhet" "enheter" ++ " er verken på lager eller på et innkjøp i tide. " ++ earliestNb earliest due)


earliestEn : String -> String -> String
earliestEn earliest due =
    if earliest == "" then
        "No supply is planned yet."

    else
        "The earliest the rest can arrive is " ++ earliest ++ ", promised " ++ due ++ "."


earliestNb : String -> String -> String
earliestNb earliest due =
    if earliest == "" then
        "Ingen forsyning er planlagt ennå."

    else
        "Tidligst kan resten komme " ++ earliest ++ ", lovet " ++ due ++ "."


promisedFor : Locale -> String
promisedFor locale =
    pick locale "Promised date" "Lovet dato"


inStock : Locale -> String
inStock locale =
    pick locale "In stock" "På lager"


incoming : Locale -> String
incoming locale =
    pick locale "Incoming" "På vei"


noIncoming : Locale -> String
noIncoming locale =
    pick locale "No purchase is on its way." "Ingen innkjøp er på vei."


transfer : Locale -> String
transfer locale =
    pick locale "Transfer in transit" "Overføring underveis"


lifecycle : Locale -> String
lifecycle locale =
    pick locale "Order lifecycle" "Ordrens livsløp"


lifecycleHint : Locale -> String
lifecycleHint locale =
    pick locale "Events open the matching action." "Hendelser åpner den tilsvarende handlingen."


unavailable : Locale -> String
unavailable locale =
    pick locale "Not available to you or in this state" "Ikke tilgjengelig for deg eller i denne tilstanden"


newOrder : Locale -> String
newOrder locale =
    pick locale "New order" "Ny ordre"


amend : Locale -> String
amend locale =
    pick locale "Amend lines" "Endre linjer"


stopAmending : Locale -> String
stopAmending locale =
    pick locale "Cancel the amendment" "Avbryt endringen"


amendHint : Locale -> String
amendHint locale =
    pick locale "Saving moves the reservations at once. A line with a planned delivery cannot be changed." "Lagring flytter reservasjonene med en gang. En linje med planlagt leveranse kan ikke endres."


draftHint : Locale -> String
draftHint locale =
    pick locale "A draft reserves nothing until you confirm it. An empty price is taken from the customer's list." "Et utkast reserverer ingenting før du bekrefter det. En tom pris hentes fra kundens liste."


creditHold : Locale -> String
creditHold locale =
    pick locale "On credit hold" "Kredittstopp"


creditYouRelease : Locale -> String
creditYouRelease locale =
    pick locale "With this order the customer is over the credit limit, or the customer is on hold. Nothing more is reserved. Press \"Release from credit hold\" to confirm it all the same, with a reason." "Med denne ordren er kunden over kredittgrensen, eller kunden er satt på vent. Ingenting mer er reservert. Trykk «Frigi fra kredittstopp» for å bekrefte den likevel, med en begrunnelse."


creditFinanceReleases : Locale -> String
creditFinanceReleases locale =
    pick locale "With this order the customer is over the credit limit, or the customer is on hold. Nothing more is reserved. It waits in My work for finance." "Med denne ordren er kunden over kredittgrensen, eller kunden er satt på vent. Ingenting mer er reservert. Den venter i Mitt arbeid hos økonomi."


{-| The events of the lifecycle panel, by the id of the action that does it.
-}
event : Locale -> String -> String
event locale id =
    case id of
        "confirm" ->
            pick locale "Confirm" "Bekreft"

        "release-credit" ->
            pick locale "Release credit" "Frigi kreditt"

        "shipment" ->
            pick locale "Plan delivery" "Planlegg levering"

        _ ->
            pick locale "Cancel remainder" "Avbryt resten"
