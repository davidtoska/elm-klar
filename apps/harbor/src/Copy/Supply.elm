module Copy.Supply exposing
    ( amountNok
    , available
    , backToPurchases
    , cancel
    , clearFilters
    , confirmConsequence
    , confirmLabel
    , confirmMessage
    , confirmQuestion
    , cost
    , createPurchases
    , createdPurchases
    , currency
    , demand
    , due
    , emptyTitle
    , expected
    , incoming
    , invoiced
    , lateLabel
    , lines
    , linesTitle
    , noPurchases
    , nothingBelow
    , nothingBelowHint
    , number
    , orderedQty
    , point
    , product
    , projected
    , purchaseFacts
    , purchasesList
    , quantity
    , receivedQty
    , replenishmentIntro
    , replenishmentList
    , searchPurchases
    , shipping
    , statusLabel
    , stepLabel
    , suggested
    , supplier
    , total
    , totalLabel
    , warehouse
    )

{-| The texts of the supply screens (H17): replenishment, purchases and a purchase.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


replenishmentIntro : Locale -> String
replenishmentIntro locale =
    pick locale "Products projected below their reorder point. Select rows to turn them into draft purchases, one per supplier, warehouse and currency." "Produkter som er beregnet under bestillingspunktet. Velg rader for å lage innkjøpsutkast, ett per leverandør, lager og valuta."


replenishmentList : Locale -> String
replenishmentList locale =
    pick locale "Reorder suggestions" "Bestillingsforslag"


nothingBelow : Locale -> String
nothingBelow locale =
    pick locale "Nothing is below its reorder point" "Ingenting er under bestillingspunktet"


nothingBelowHint : Locale -> String
nothingBelowHint locale =
    pick locale "Projected stock covers every reorder point. Clear the filter to see all." "Beregnet beholdning dekker alle bestillingspunkter. Fjern filteret for å se alle."


clearFilters : Locale -> String
clearFilters locale =
    pick locale "Clear filters" "Fjern filtre"


createPurchases : Locale -> String
createPurchases locale =
    pick locale "Create purchases" "Opprett innkjøp"


confirmQuestion : Locale -> Int -> String
confirmQuestion locale n =
    pick locale ("Create " ++ String.fromInt n ++ " purchase" ++ plural n ++ "?") ("Opprette " ++ String.fromInt n ++ " innkjøp?")


plural : Int -> String
plural n =
    if n == 1 then
        ""

    else
        "s"


confirmMessage : Locale -> Int -> String
confirmMessage locale lineCount =
    pick locale ("The " ++ String.fromInt lineCount ++ " selected suggestion" ++ plural lineCount ++ " become draft purchases. Nothing is sent to a supplier.") ("De " ++ String.fromInt lineCount ++ " valgte forslagene blir innkjøpsutkast. Ingenting sendes til leverandør.")


confirmConsequence : Locale -> String -> Int -> String -> String
confirmConsequence locale supplierName lineCount totalText =
    pick locale
        (supplierName ++ ": " ++ String.fromInt lineCount ++ " line" ++ plural lineCount ++ ", " ++ totalText)
        (supplierName
            ++ ": "
            ++ String.fromInt lineCount
            ++ " linje"
            ++ (if lineCount == 1 then
                    ""

                else
                    "r"
               )
            ++ ", "
            ++ totalText
        )


confirmLabel : Locale -> String
confirmLabel locale =
    pick locale "Create" "Opprett"


cancel : Locale -> String
cancel locale =
    pick locale "Cancel" "Avbryt"


createdPurchases : Locale -> Int -> String
createdPurchases locale n =
    pick locale ("Created " ++ String.fromInt n ++ " draft purchase" ++ plural n ++ ".") ("Opprettet " ++ String.fromInt n ++ " innkjøpsutkast.")


emptyTitle : Locale -> String
emptyTitle locale =
    nothingBelow locale


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


number : Locale -> String
number locale =
    pick locale "Number" "Nummer"


warehouse : Locale -> String
warehouse locale =
    pick locale "Warehouse" "Lager"


supplier : Locale -> String
supplier locale =
    pick locale "Supplier" "Leverandør"


available : Locale -> String
available locale =
    pick locale "Available" "Tilgjengelig"


demand : Locale -> String
demand locale =
    pick locale "Open demand" "Åpent behov"


incoming : Locale -> String
incoming locale =
    pick locale "Incoming" "På vei inn"


point : Locale -> String
point locale =
    pick locale "Reorder point" "Bestillingspunkt"


projected : Locale -> String
projected locale =
    pick locale "Projected" "Beregnet"


suggested : Locale -> String
suggested locale =
    pick locale "Suggested" "Foreslått"


currency : Locale -> String
currency locale =
    pick locale "Currency" "Valuta"


amountNok : Locale -> String
amountNok locale =
    pick locale "Cost (NOK)" "Kostnad (NOK)"


due : Locale -> String
due locale =
    pick locale "Needed by" "Trengs innen"


purchasesList : Locale -> String
purchasesList locale =
    pick locale "Purchases" "Innkjøp"


searchPurchases : Locale -> String
searchPurchases locale =
    pick locale "Search purchases" "Søk i innkjøp"


noPurchases : Locale -> String
noPurchases locale =
    pick locale "No purchases match" "Ingen innkjøp passer"


expected : Locale -> String
expected locale =
    pick locale "Expected" "Forventet"


total : Locale -> String
total locale =
    pick locale "Total" "Sum"


lines : Locale -> String
lines locale =
    pick locale "Lines" "Linjer"


lateLabel : Locale -> String
lateLabel locale =
    pick locale "Late" "Forsinket"


statusLabel : Locale -> String
statusLabel locale =
    pick locale "Status" "Status"


backToPurchases : Locale -> String
backToPurchases locale =
    pick locale "Purchases" "Innkjøp"


linesTitle : Locale -> String
linesTitle locale =
    pick locale "Purchase lines" "Innkjøpslinjer"


orderedQty : Locale -> String
orderedQty locale =
    pick locale "Ordered" "Bestilt"


receivedQty : Locale -> String
receivedQty locale =
    pick locale "Received" "Mottatt"


invoiced : Locale -> String
invoiced locale =
    pick locale "Invoiced" "Fakturert"


cost : Locale -> String
cost locale =
    pick locale "Unit cost" "Enhetskost"


quantity : Locale -> String
quantity locale =
    pick locale "Quantity" "Antall"


shipping : Locale -> String
shipping locale =
    pick locale "Shipping" "Frakt"


totalLabel : Locale -> String
totalLabel locale =
    pick locale "Total incl. shipping" "Sum inkl. frakt"


purchaseFacts : Locale -> String
purchaseFacts locale =
    pick locale "Purchase" "Innkjøp"


stepLabel : Locale -> String -> String
stepLabel locale status =
    case status of
        "draft" ->
            pick locale "Draft" "Utkast"

        "awaiting approval" ->
            pick locale "Approval" "Godkjenning"

        "approved" ->
            pick locale "Approved" "Godkjent"

        "placed" ->
            pick locale "Placed" "Bestilt"

        "received" ->
            pick locale "Received" "Mottatt"

        other ->
            other
