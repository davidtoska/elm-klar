module Copy.Supply exposing
    ( addProduct
    , amountNok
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
    , damaged
    , demand
    , drafted
    , due
    , emptyTitle
    , expected
    , historyTab
    , incoming
    , invoiced
    , invoicesTab
    , lateLabel
    , lineProblem
    , lines
    , linesTitle
    , noHistory
    , noInvoices
    , noPurchases
    , noReceipts
    , nothingBelow
    , nothingBelowHint
    , number
    , orderedQty
    , place
    , placeConsequence
    , placeMessage
    , placeSummary
    , placeTitle
    , point
    , previewOrder
    , product
    , projected
    , purchaseFacts
    , purchasesList
    , quantity
    , receiptsTab
    , receiveGoods
    , receivedQty
    , reference
    , replenishmentIntro
    , replenishmentList
    , saveLines
    , searchProducts
    , searchPurchases
    , shipping
    , statusColumn
    , statusLabel
    , stepLabel
    , suggested
    , supplier
    , tabsLabel
    , total
    , totalLabel
    , updated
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
    if lineCount == 1 then
        pick locale "The selected suggestion becomes a draft purchase. Nothing is sent to a supplier." "Det valgte forslaget blir et innkjøpsutkast. Ingenting sendes til leverandør."

    else
        pick locale ("The " ++ String.fromInt lineCount ++ " selected suggestions become draft purchases. Nothing is sent to a supplier.") ("De " ++ String.fromInt lineCount ++ " valgte forslagene blir innkjøpsutkast. Ingenting sendes til leverandør.")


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


{-| What is on purchases not placed yet: drafts, and purchases waiting for approval.
-}
drafted : Locale -> String
drafted locale =
    pick locale "In drafts" "I utkast"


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


receiveGoods : Locale -> String
receiveGoods locale =
    pick locale "Receive goods" "Motta varer"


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

        "partially received" ->
            pick locale "Partially received" "Delvis mottatt"

        other ->
            other


receiptsTab : Locale -> String
receiptsTab locale =
    pick locale "Receipts" "Mottak"


invoicesTab : Locale -> String
invoicesTab locale =
    pick locale "Invoices" "Fakturaer"


historyTab : Locale -> String
historyTab locale =
    pick locale "History" "Historikk"


tabsLabel : Locale -> String
tabsLabel locale =
    pick locale "Purchase sections" "Innkjøpets deler"


noReceipts : Locale -> String
noReceipts locale =
    pick locale "Nothing has been received on this purchase." "Ingenting er mottatt på dette innkjøpet."


noInvoices : Locale -> String
noInvoices locale =
    pick locale "No supplier invoice is registered for this purchase." "Ingen leverandørfaktura er registrert på dette innkjøpet."


noHistory : Locale -> String
noHistory locale =
    pick locale "No history to show." "Ingen historikk å vise."


statusColumn : Locale -> String
statusColumn locale =
    pick locale "Status" "Status"


updated : Locale -> String
updated locale =
    pick locale "Updated" "Oppdatert"


damaged : Locale -> String
damaged locale =
    pick locale "Damaged" "Skadet"


reference : Locale -> String
reference locale =
    pick locale "Reference" "Referanse"


addProduct : Locale -> String
addProduct locale =
    pick locale "Add product" "Legg til produkt"


searchProducts : Locale -> String
searchProducts locale =
    pick locale "Search by name or SKU" "Søk på navn eller varenummer"


saveLines : Locale -> String
saveLines locale =
    pick locale "Save lines" "Lagre linjer"


lineProblem : Locale -> Int -> String -> String -> String
lineProblem locale line column message =
    pick locale "Line " "Linje " ++ String.fromInt line ++ ", " ++ column ++ ": " ++ message


previewOrder : Locale -> String
previewOrder locale =
    pick locale "Preview order" "Forhåndsvis ordre"


place : Locale -> String
place locale =
    pick locale "Place" "Bestill"


placeTitle : Locale -> String
placeTitle locale =
    pick locale "Place the picked purchases?" "Bestille de valgte innkjøpene?"


placeMessage : Locale -> Int -> String
placeMessage locale n =
    pick locale (String.fromInt n ++ " picked.") (String.fromInt n ++ " valgt.")


placeConsequence : Locale -> String
placeConsequence locale =
    pick locale "Each approved purchase is sent to its supplier. One that is not approved is refused, and the others still go." "Hvert godkjente innkjøp sendes til leverandøren. Et som ikke er godkjent, avvises, og de andre går likevel."


placeSummary : Locale -> Int -> Int -> String
placeSummary locale done refused =
    pick locale (String.fromInt done ++ " placed, " ++ String.fromInt refused ++ " refused.") (String.fromInt done ++ " bestilt, " ++ String.fromInt refused ++ " avvist.")
