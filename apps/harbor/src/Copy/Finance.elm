module Copy.Finance exposing
    ( allInvoices
    , amount
    , clearFilters
    , customerSide
    , date
    , direction
    , invoice
    , invoices
    , invoicesIntro
    , invoicesList
    , noInvoices
    , numberLabel
    , searchInvoices
    , stateLabel
    , stateName
    , supplierSide
    )

{-| The words of the finance screens (H20): the invoice list.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


invoices : Locale -> String
invoices locale =
    pick locale "Invoices" "Fakturaer"


invoicesIntro : Locale -> String
invoicesIntro locale =
    pick locale "Customer and supplier invoices with their state. Open one to see its lines, its match and its settlements." "Kunde- og leverandørfakturaer med status. Åpne en for linjer, avstemming og oppgjør."


invoicesList : Locale -> String
invoicesList locale =
    pick locale "Invoices" "Fakturaer"


allInvoices : Locale -> String
allInvoices locale =
    pick locale "All" "Alle"


stateLabel : Locale -> String
stateLabel locale =
    pick locale "State" "Status"


stateName : Locale -> String -> String
stateName locale state =
    case state of
        "issued" ->
            pick locale "Issued" "Utstedt"

        "matched" ->
            pick locale "Matched" "Avstemt"

        "disputed" ->
            pick locale "Disputed" "Bestridt"

        "partially settled" ->
            pick locale "Partly settled" "Delvis oppgjort"

        "settled" ->
            pick locale "Settled" "Oppgjort"

        other ->
            other


numberLabel : Locale -> String
numberLabel locale =
    pick locale "Number" "Nummer"


invoice : Locale -> String
invoice locale =
    pick locale "Invoice" "Faktura"


direction : Locale -> String
direction locale =
    pick locale "Kind" "Type"


customerSide : Locale -> String
customerSide locale =
    pick locale "Customer" "Kunde"


supplierSide : Locale -> String
supplierSide locale =
    pick locale "Supplier" "Leverandør"


date : Locale -> String
date locale =
    pick locale "Date" "Dato"


amount : Locale -> String
amount locale =
    pick locale "Total" "Totalt"


searchInvoices : Locale -> String
searchInvoices locale =
    pick locale "Search invoices" "Søk i fakturaer"


noInvoices : Locale -> String
noInvoices locale =
    pick locale "No invoices match" "Ingen fakturaer passer"


clearFilters : Locale -> String
clearFilters locale =
    pick locale "Clear filters" "Fjern filtre"
