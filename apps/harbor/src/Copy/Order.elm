module Copy.Order exposing
    ( close
    , covered
    , historyLabel
    , inStock
    , incoming
    , lifecycle
    , lifecycleHint
    , noIncoming
    , promisedFor
    , shortBy
    , transfer
    , unavailable
    , whyLate
    )

{-| Texts of the order workspace added in H12 (history tab, the "why is this line late" drawer
and the lifecycle side panel); `Copy.Sales` keeps the earlier ones.
-}

import Copy exposing (pick)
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
        (String.fromInt units ++ " units are not in stock or on a purchase in time. " ++ earliestEn earliest due)
        (String.fromInt units ++ " enheter er verken på lager eller på et innkjøp i tide. " ++ earliestNb earliest due)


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
