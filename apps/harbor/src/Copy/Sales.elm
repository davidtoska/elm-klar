module Copy.Sales exposing
    ( allSegments
    , balanceDue
    , city
    , clearFilters
    , credit
    , creditLimit
    , customerList
    , customers
    , customersIntro
    , exportCsv
    , exposure
    , hasOverdue
    , lastOrder
    , manager
    , name
    , newCustomer
    , noCustomers
    , noCustomersHint
    , noLimit
    , number
    , onHold
    , openOrders
    , overdueInvoices
    , searchCustomers
    , segment
    , segmentName
    )

{-| The texts of the sales screens (customers in H10), one function per text, English then
Norwegian, as `Copy.pick` takes them.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


customers : Locale -> String
customers locale =
    pick locale "Customers" "Kunder"


customersIntro : Locale -> String
customersIntro locale =
    pick locale "Find and segment customers. Balance and open orders are counted for the rows shown." "Finn og del inn kunder. Saldo og åpne ordrer telles for radene som vises."


customerList : Locale -> String
customerList locale =
    pick locale "Customer list" "Kundeliste"


searchCustomers : Locale -> String
searchCustomers locale =
    pick locale "Search by name or number" "Søk etter navn eller nummer"


number : Locale -> String
number locale =
    pick locale "Number" "Nummer"


name : Locale -> String
name locale =
    pick locale "Name" "Navn"


segment : Locale -> String
segment locale =
    pick locale "Segment" "Segment"


city : Locale -> String
city locale =
    pick locale "City" "Sted"


manager : Locale -> String
manager locale =
    pick locale "Account manager" "Kundeansvarlig"


openOrders : Locale -> String
openOrders locale =
    pick locale "Open orders" "Åpne ordrer"


balanceDue : Locale -> String
balanceDue locale =
    pick locale "Balance due" "Utestående"


lastOrder : Locale -> String
lastOrder locale =
    pick locale "Last order" "Siste ordre"


allSegments : Locale -> String
allSegments locale =
    pick locale "All" "Alle"


segmentName : Locale -> String -> String
segmentName locale code =
    case code of
        "private" ->
            pick locale "Private" "Privat"

        "public" ->
            pick locale "Public" "Offentlig"

        "education" ->
            pick locale "Education" "Utdanning"

        "health" ->
            pick locale "Health" "Helse"

        "export" ->
            pick locale "Export" "Eksport"

        _ ->
            code


onHold : Locale -> String
onHold locale =
    pick locale "On hold" "Sperret"


hasOverdue : Locale -> String
hasOverdue locale =
    pick locale "Has overdue invoices" "Har forfalte fakturaer"


newCustomer : Locale -> String
newCustomer locale =
    pick locale "New customer" "Ny kunde"


exportCsv : Locale -> String
exportCsv locale =
    pick locale "Export CSV" "Eksporter CSV"


noCustomers : Locale -> String
noCustomers locale =
    pick locale "No customers match" "Ingen kunder passer"


noCustomersHint : Locale -> String
noCustomersHint locale =
    pick locale "Clear the search and filters, or create a new customer." "Fjern søk og filtre, eller opprett en ny kunde."


clearFilters : Locale -> String
clearFilters locale =
    pick locale "Clear filters" "Fjern filtre"


credit : Locale -> String
credit locale =
    pick locale "Credit" "Kreditt"


exposure : Locale -> String
exposure locale =
    pick locale "Exposure (open invoices and orders, with VAT)" "Engasjement (åpne fakturaer og ordrer, med mva.)"


creditLimit : Locale -> String
creditLimit locale =
    pick locale "Credit limit" "Kredittgrense"


noLimit : Locale -> String
noLimit locale =
    pick locale "No limit" "Ingen grense"


overdueInvoices : Locale -> String
overdueInvoices locale =
    pick locale "Overdue invoices" "Forfalte fakturaer"
