module Copy.Catalog exposing
    ( addReorder
    , allProducts
    , anyState
    , anySupplier
    , available
    , below
    , cancel
    , catalogue
    , categories
    , category
    , changedMeanwhile
    , cost
    , covered
    , currency
    , customer
    , demand
    , discontinuedNotice
    , discontinuedOn
    , due
    , ean
    , eanHint
    , earlier
    , editProduct
    , facts
    , filterCategories
    , flow
    , held
    , history
    , inForce
    , incoming
    , intro
    , later
    , loadProduct
    , movements
    , movementsNote
    , name
    , newProduct
    , noDemand
    , noMovements
    , noPrices
    , noProducts
    , noProductsHint
    , noStock
    , noSubstitutes
    , noSupply
    , none
    , number
    , onHand
    , orderQuantity
    , overview
    , packSize
    , point
    , price
    , priceHint
    , priceList
    , prices
    , pricing
    , products
    , quantity
    , received
    , reorder
    , reorderIntro
    , reserved
    , save
    , saved
    , searchProducts
    , shipped
    , sku
    , state
    , stateName
    , stock
    , substitutes
    , substitutesHint
    , supplier
    , supply
    , supplying
    , tabs
    , tags
    , tagsHint
    , theirsKept
    , total
    , unit
    , unitName
    , units
    , validFrom
    , vat
    , vatRate
    , warehouse
    )

{-| The texts of the catalogue (H28): the product list with its category tree, the product page and
the product form.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


catalogue : Locale -> String
catalogue locale =
    pick locale "Catalogue" "Katalog"


intro : Locale -> String
intro locale =
    pick locale "Choose a category to narrow the list. The numbers count every product in the branch, discontinued ones too." "Velg en kategori for å begrense listen. Tallene teller alle produkter i grenen, også utgåtte."


categories : Locale -> String
categories locale =
    pick locale "Categories" "Kategorier"


filterCategories : Locale -> String
filterCategories locale =
    pick locale "Find a category" "Finn en kategori"


allProducts : Locale -> String
allProducts locale =
    pick locale "All products" "Alle produkter"


products : Locale -> String
products locale =
    pick locale "Products" "Produkter"


searchProducts : Locale -> String
searchProducts locale =
    pick locale "Search by name or SKU" "Søk på navn eller varenummer"


state : Locale -> String
state locale =
    pick locale "State" "Status"


anyState : Locale -> String
anyState locale =
    pick locale "All" "Alle"


supplier : Locale -> String
supplier locale =
    pick locale "Supplier" "Leverandør"


anySupplier : Locale -> String
anySupplier locale =
    pick locale "All suppliers" "Alle leverandører"


below : Locale -> String
below locale =
    pick locale "Below reorder point" "Under bestillingspunkt"


noProducts : Locale -> String
noProducts locale =
    pick locale "No products match" "Ingen produkter passer"


noProductsHint : Locale -> String
noProductsHint locale =
    pick locale "Choose another category or clear the filters." "Velg en annen kategori eller nullstill filtrene."


sku : Locale -> String
sku locale =
    pick locale "SKU" "Varenummer"


name : Locale -> String
name locale =
    pick locale "Name" "Navn"


category : Locale -> String
category locale =
    pick locale "Category" "Kategori"


price : Locale -> String
price locale =
    pick locale "Price" "Pris"


newProduct : Locale -> String
newProduct locale =
    pick locale "New product" "Nytt produkt"


editProduct : Locale -> String
editProduct locale =
    pick locale "Edit product" "Rediger produkt"


tabs : Locale -> String
tabs locale =
    pick locale "Parts of the product" "Deler av produktet"


overview : Locale -> String
overview locale =
    pick locale "Overview" "Oversikt"


stock : Locale -> String
stock locale =
    pick locale "Stock" "Lager"


prices : Locale -> String
prices locale =
    pick locale "Prices" "Priser"


flow : Locale -> String
flow locale =
    pick locale "Demand and supply" "Behov og tilgang"


history : Locale -> String
history locale =
    pick locale "History" "Historikk"


ean : Locale -> String
ean locale =
    pick locale "EAN-13" "EAN-13"


eanHint : Locale -> String
eanHint locale =
    pick locale "Leave it empty to get one made from the SKU." "La stå tomt for å få en laget av varenummeret."


unit : Locale -> String
unit locale =
    pick locale "Unit" "Enhet"


packSize : Locale -> String
packSize locale =
    pick locale "Pack size" "Antall per pakke"


vat : Locale -> String
vat locale =
    pick locale "VAT" "MVA"


cost : Locale -> String
cost locale =
    pick locale "Unit cost" "Enhetskost"


tags : Locale -> String
tags locale =
    pick locale "Tags" "Stikkord"


tagsHint : Locale -> String
tagsHint locale =
    pick locale "Press Enter after each word, at most ten." "Trykk Enter etter hvert ord, høyst ti."


substitutes : Locale -> String
substitutes locale =
    pick locale "Substitutes" "Erstatninger"


substitutesHint : Locale -> String
substitutesHint locale =
    pick locale "Up to five active products to offer instead, the best one first." "Opptil fem aktive produkter som kan tilbys i stedet, det beste først."


noSubstitutes : Locale -> String
noSubstitutes locale =
    pick locale "No substitutes are chosen." "Ingen erstatninger er valgt."


none : Locale -> String
none locale =
    pick locale "None" "Ingen"


discontinuedOn : Locale -> String
discontinuedOn locale =
    pick locale "Discontinued" "Utgått"


discontinuedNotice : Locale -> String
discontinuedNotice locale =
    pick locale "This product is discontinued. It can no longer be offered, ordered or replenished." "Dette produktet er utgått. Det kan ikke lenger tilbys, bestilles eller etterfylles."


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
    pick locale "Available" "Ledig"


incoming : Locale -> String
incoming locale =
    pick locale "Incoming" "På vei inn"


point : Locale -> String
point locale =
    pick locale "Reorder point" "Bestillingspunkt"


orderQuantity : Locale -> String
orderQuantity locale =
    pick locale "Order quantity" "Bestillingsantall"


total : Locale -> String
total locale =
    pick locale "Total" "Sum"


noStock : Locale -> String
noStock locale =
    pick locale "No warehouse has this product." "Ingen lagre har dette produktet."


priceList : Locale -> String
priceList locale =
    pick locale "Price list" "Prisliste"


validFrom : Locale -> String
validFrom locale =
    pick locale "Valid from" "Gjelder fra"


inForce : Locale -> String
inForce locale =
    pick locale "In force" "Gjeldende"


earlier : Locale -> String
earlier locale =
    pick locale "Earlier" "Tidligere"


later : Locale -> String
later locale =
    pick locale "Later" "Senere"


noPrices : Locale -> String
noPrices locale =
    pick locale "No price list has this product; its own price is used." "Ingen prisliste har dette produktet; produktets egen pris brukes."


demand : Locale -> String
demand locale =
    pick locale "Open order lines" "Åpne ordrelinjer"


supply : Locale -> String
supply locale =
    pick locale "Open purchase lines" "Åpne innkjøpslinjer"


noDemand : Locale -> String
noDemand locale =
    pick locale "No customer is waiting for this product." "Ingen kunder venter på dette produktet."


noSupply : Locale -> String
noSupply locale =
    pick locale "Nothing is on its way in." "Ingenting er på vei inn."


number : Locale -> String
number locale =
    pick locale "Number" "Nummer"


customer : Locale -> String
customer locale =
    pick locale "Customer" "Kunde"


due : Locale -> String
due locale =
    pick locale "Due" "Frist"


quantity : Locale -> String
quantity locale =
    pick locale "Open" "Åpent"


covered : Locale -> String
covered locale =
    pick locale "Reserved" "Reservert"


movements : Locale -> String
movements locale =
    pick locale "Movements, last twelve months" "Bevegelser, siste tolv måneder"


movementsNote : Locale -> String
movementsNote locale =
    pick locale "Units received from suppliers and shipped to customers each month." "Enheter mottatt fra leverandører og sendt til kunder hver måned."


received : Locale -> String
received locale =
    pick locale "Received" "Mottatt"


shipped : Locale -> String
shipped locale =
    pick locale "Shipped" "Sendt"


noMovements : Locale -> String
noMovements locale =
    pick locale "No movements in the last twelve months." "Ingen bevegelser de siste tolv månedene."


units : Locale -> String
units locale =
    pick locale "units" "stk."


facts : Locale -> String
facts locale =
    pick locale "Product" "Produkt"


pricing : Locale -> String
pricing locale =
    pick locale "Price and VAT" "Pris og MVA"


supplying : Locale -> String
supplying locale =
    pick locale "Supplier and package" "Leverandør og pakke"


reorder : Locale -> String
reorder locale =
    pick locale "Reorder points" "Bestillingspunkter"


reorderIntro : Locale -> String
reorderIntro locale =
    pick locale "When what is available falls below the point, replenishment suggests the order quantity." "Når det som er ledig faller under punktet, foreslår etterfyllingen bestillingsantallet."


addReorder : Locale -> String
addReorder locale =
    pick locale "Add a warehouse" "Legg til et lager"


currency : Locale -> String
currency locale =
    pick locale "Currency" "Valuta"


priceHint : Locale -> String
priceHint locale =
    pick locale "A changed price is valid from today. Quotations and orders keep theirs." "En endret pris gjelder fra i dag. Tilbud og ordrer beholder sin."


save : Locale -> String
save locale =
    pick locale "Save product" "Lagre produkt"


saved : Locale -> String
saved locale =
    pick locale "Saved" "Lagret"


cancel : Locale -> String
cancel locale =
    pick locale "Cancel" "Avbryt"


changedMeanwhile : Locale -> String
changedMeanwhile locale =
    pick locale "Somebody else changed this product" "Noen andre har endret dette produktet"


theirsKept : Locale -> String
theirsKept locale =
    pick locale "Tags, substitutes and reorder points are not compared here: saving keeps the ones in the form below." "Stikkord, erstatninger og bestillingspunkter sammenlignes ikke her: lagring beholder dem i skjemaet under."


loadProduct : Locale -> String
loadProduct locale =
    pick locale "Product" "Produkt"


unitName : Locale -> String -> String
unitName locale code =
    case code of
        "pcs" ->
            pick locale "Piece" "Stykk"

        "kit" ->
            pick locale "Kit" "Sett"

        "box" ->
            pick locale "Box" "Eske"

        _ ->
            code


stateName : Locale -> String -> String
stateName locale state_ =
    case state_ of
        "active" ->
            pick locale "Active" "Aktivt"

        "discontinued" ->
            pick locale "Discontinued" "Utgått"

        _ ->
            state_


vatRate : Int -> String
vatRate basisPoints =
    String.fromInt (basisPoints // 100) ++ " %"
