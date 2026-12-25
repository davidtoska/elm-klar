module Copy.Stock exposing
    ( actor
    , affectedHold
    , allKinds
    , allLevels
    , available
    , balance
    , batch
    , batchIntro
    , batchLedger
    , belowReorder
    , bin
    , clearFilters
    , date
    , exportCsv
    , held
    , incoming
    , kind
    , kindLabel
    , ledgerIntro
    , ledgerLink
    , ledgerSum
    , levelsIntro
    , levelsList
    , movementList
    , noLevels
    , noMovements
    , noReservations
    , notInScope
    , number
    , onHand
    , openBatch
    , period
    , product
    , quantity
    , quickFilter
    , reason
    , received
    , reservations
    , reservationsIntro
    , reserved
    , searchLevels
    , searchMovements
    , shipmentsAffected
    , stockLevels
    , value
    , warehouse
    )

{-| The texts of the stock screens (H16): levels, batch and ledger.
-}

import Copy exposing (counted, pick)
import Klar.Locale exposing (Locale)


stockLevels : Locale -> String
stockLevels locale =
    pick locale "Stock levels" "Lagernivåer"


levelsIntro : Locale -> String
levelsIntro locale =
    pick locale "On hand, held, reserved and available per product and warehouse, with what is on its way in." "På lager, sperret, reservert og disponibelt per produkt og lager, med det som er på vei inn."


levelsList : Locale -> String
levelsList locale =
    pick locale "Stock levels per product and warehouse" "Lagernivåer per produkt og lager"


movementList : Locale -> String
movementList locale =
    pick locale "Stock ledger" "Lagerbevegelser"


searchLevels : Locale -> String
searchLevels locale =
    pick locale "Search product, number or warehouse" "Søk etter produkt, nummer eller lager"


searchMovements : Locale -> String
searchMovements locale =
    pick locale "Search product, reason, document or batch" "Søk etter produkt, årsak, dokument eller parti"


noLevels : Locale -> String
noLevels locale =
    pick locale "No stock levels match" "Ingen lagernivåer passer"


noMovements : Locale -> String
noMovements locale =
    pick locale "No movements match" "Ingen bevegelser passer"


clearFilters : Locale -> String
clearFilters locale =
    pick locale "Clear filters" "Fjern filtre"


exportCsv : Locale -> String
exportCsv locale =
    pick locale "Export CSV" "Eksporter CSV"


ledgerLink : Locale -> String
ledgerLink locale =
    pick locale "Open the stock ledger" "Åpne lagerbevegelsene"


quickFilter : Locale -> String
quickFilter locale =
    pick locale "Show" "Vis"


allLevels : Locale -> String
allLevels locale =
    pick locale "All levels" "Alle nivåer"


belowReorder : Locale -> String
belowReorder locale =
    pick locale "Below reorder point" "Under bestillingspunkt"


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


warehouse : Locale -> String
warehouse locale =
    pick locale "Warehouse" "Lager"


onHand : Locale -> String
onHand locale =
    pick locale "On hand" "På lager"


held : Locale -> String
held locale =
    pick locale "Held" "Sperret"


reserved : Locale -> String
reserved locale =
    pick locale "Reserved" "Reservert"


available : Locale -> String
available locale =
    pick locale "Available" "Disponibelt"


incoming : Locale -> String
incoming locale =
    pick locale "Incoming" "På vei inn"


value : Locale -> String
value locale =
    pick locale "Value" "Verdi"


date : Locale -> String
date locale =
    pick locale "Time" "Tidspunkt"


quantity : Locale -> String
quantity locale =
    pick locale "Quantity" "Antall"


balance : Locale -> String
balance locale =
    pick locale "Balance" "Saldo"


reason : Locale -> String
reason locale =
    pick locale "Reason" "Årsak"


actor : Locale -> String
actor locale =
    pick locale "By" "Av"


batch : Locale -> String
batch locale =
    pick locale "Batch" "Parti"


kind : Locale -> String
kind locale =
    pick locale "Type" "Type"


number : Locale -> String
number locale =
    pick locale "Number" "Nummer"


allKinds : Locale -> String
allKinds locale =
    pick locale "All movements" "Alle bevegelser"


kindLabel : Locale -> String -> String
kindLabel locale name =
    case name of
        "opening" ->
            pick locale "Opening" "Inngående saldo"

        "receipt" ->
            pick locale "Receipt" "Mottak"

        "shipment" ->
            pick locale "Shipment" "Utlevering"

        "transfer-out" ->
            pick locale "Transfer out" "Overføring ut"

        "transfer-in" ->
            pick locale "Transfer in" "Overføring inn"

        "adjustment" ->
            pick locale "Adjustment" "Justering"

        "count" ->
            pick locale "Count" "Telling"

        "return" ->
            pick locale "Return" "Retur"

        "split" ->
            pick locale "Split" "Deling"

        other ->
            other


ledgerIntro : Locale -> String
ledgerIntro locale =
    pick locale "Every movement, newest first. Scroll to load more; the sum follows the filter." "Hver bevegelse, nyeste først. Rull for å laste flere; summen følger filteret."


ledgerSum : Locale -> String
ledgerSum locale =
    pick locale "Sum of the quantities in the filter" "Sum av antall i filteret"


batchIntro : Locale -> String
batchIntro locale =
    pick locale "One batch: its balance, the ledger behind it and the orders a hold would affect." "Ett parti: saldo, bevegelsene bak det og ordrene en sperre vil berøre."


openBatch : Locale -> String
openBatch locale =
    pick locale "Open batch" "Åpne parti"


bin : Locale -> String
bin locale =
    pick locale "Bin" "Hylle"


received : Locale -> String
received locale =
    pick locale "Received" "Mottatt"


batchLedger : Locale -> String
batchLedger locale =
    pick locale "Ledger of this batch" "Bevegelser for dette partiet"


reservations : Locale -> String
reservations locale =
    pick locale "Reservations on this batch" "Reservasjoner på dette partiet"


reservationsIntro : Locale -> String
reservationsIntro locale =
    pick locale "Holding the batch affects these orders and the deliveries that have not left yet." "En sperre berører disse ordrene og leveringene som ikke har reist ennå."


noReservations : Locale -> String
noReservations locale =
    pick locale "Nothing is reserved on this batch." "Ingenting er reservert på dette partiet."


shipmentsAffected : Locale -> String
shipmentsAffected locale =
    pick locale "Deliveries not yet dispatched" "Leveringer som ikke er sendt"


affectedHold : Locale -> Int -> Int -> Int -> String
affectedHold locale orders units shipments =
    pick locale
        ("A hold affects " ++ counted orders "order" "orders" ++ ", " ++ counted units "reserved unit" "reserved units" ++ " and " ++ counted shipments "delivery that has not left." "deliveries that have not left.")
        ("En sperre berører " ++ counted orders "ordre" "ordrer" ++ ", " ++ counted units "reservert enhet" "reserverte enheter" ++ " og " ++ counted shipments "levering som ikke har reist." "leveringer som ikke har reist.")


notInScope : Locale -> String -> String
notInScope locale name =
    pick locale ("Your warehouse list does not include " ++ name ++ ".") ("Lagerlisten din inkluderer ikke " ++ name ++ ".")


period : Locale -> String
period locale =
    pick locale "Period" "Periode"
