module Copy.Orders exposing
    ( allDatesLink
    , allStatuses
    , capacity
    , city
    , customer
    , deliveryNote
    , depot
    , exportCsv
    , kind
    , nextService
    , noOrders
    , noVehicles
    , number
    , odometer
    , openOrder
    , plate
    , priorityLabel
    , searchOrders
    , searchVehicles
    , statusFilter
    , tryAnotherSearch
    , weight
    , window
    , windowLine
    )

{-| The texts of the orders and vehicles lists: column headings, search, empty states, the
window line and the export link.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


openOrder : Locale -> String
openOrder locale =
    pick locale "Åpne" "Open"


deliveryNote : Locale -> String
deliveryNote locale =
    pick locale "Følgeseddel" "Delivery note"


number : Locale -> String
number locale =
    pick locale "Nummer" "Number"


customer : Locale -> String
customer locale =
    pick locale "Kunde" "Customer"


city : Locale -> String
city locale =
    pick locale "By" "City"


depot : Locale -> String
depot locale =
    pick locale "Depot" "Depot"


window : Locale -> String
window locale =
    pick locale "Leveringsvindu" "Time window"


weight : Locale -> String
weight locale =
    pick locale "Vekt (kg)" "Weight (kg)"


priorityLabel : Locale -> String
priorityLabel locale =
    pick locale "Prioritet" "Priority"


plate : Locale -> String
plate locale =
    pick locale "Registreringsnr." "Plate"


kind : Locale -> String
kind locale =
    pick locale "Type" "Kind"


capacity : Locale -> String
capacity locale =
    pick locale "Kapasitet (kg)" "Capacity (kg)"


odometer : Locale -> String
odometer locale =
    pick locale "Kilometerstand" "Odometer (km)"


nextService : Locale -> String
nextService locale =
    pick locale "Neste service" "Next service"


allStatuses : Locale -> String
allStatuses locale =
    pick locale "Alle statuser" "All statuses"


statusFilter : Locale -> String
statusFilter locale =
    pick locale "Filtrer på status" "Filter by status"


searchOrders : Locale -> String
searchOrders locale =
    pick locale "Søk etter ordrenummer, kunde eller by" "Search by order number, customer or city"


searchVehicles : Locale -> String
searchVehicles locale =
    pick locale "Søk etter registreringsnummer" "Search by plate"


noOrders : Locale -> String
noOrders locale =
    pick locale "Ingen ordrer funnet" "No orders found"


noVehicles : Locale -> String
noVehicles locale =
    pick locale "Ingen kjøretøy funnet" "No vehicles found"


tryAnotherSearch : Locale -> String
tryAnotherSearch locale =
    pick locale "Prøv et annet søk eller fjern filteret." "Try another search or clear the filter."


windowLine : Locale -> Int -> String -> String
windowLine locale days from =
    pick locale
        ("Viser ordrer med leveringsdato siste " ++ String.fromInt days ++ " dager, fra " ++ from ++ ".")
        ("Showing orders due in the last " ++ String.fromInt days ++ " days, from " ++ from ++ ".")


allDatesLink : Locale -> String
allDatesLink locale =
    pick locale "Alle datoer" "All dates"


exportCsv : Locale -> String
exportCsv locale =
    pick locale "Eksporter CSV" "Export CSV"
