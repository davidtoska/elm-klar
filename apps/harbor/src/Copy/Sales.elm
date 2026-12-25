module Copy.Sales exposing
    ( access
    , accessHint
    , account
    , actions
    , addSite
    , address
    , allOrders
    , allSegments
    , availability
    , balanceDue
    , cancel
    , changedMeanwhile
    , city
    , clearFilters
    , contact
    , costChanged
    , credit
    , creditLimit
    , currentMargin
    , customerHistory
    , customerList
    , customerTabs
    , customers
    , customersIntro
    , delivered
    , documentChain
    , editCustomer
    , email
    , exception
    , exportCsv
    , exposure
    , financial
    , fulfilment
    , gross
    , hasOverdue
    , history
    , lastOrder
    , lines
    , manager
    , money
    , name
    , net
    , netTotal
    , newCustomer
    , noCustomers
    , noCustomersHint
    , noDocuments
    , noLimit
    , noOrders
    , noSites
    , number
    , onHold
    , openOrders
    , orderCustomer
    , orderList
    , orderTabs
    , ordered
    , ordersIntro
    , orgNumber
    , overdueInvoices
    , paymentTerms
    , paymentTermsHint
    , postcode
    , product
    , promised
    , quickFilter
    , quickName
    , quotedMargin
    , removeSite
    , reserved
    , reservedShort
    , revision
    , save
    , saved
    , searchCustomers
    , searchOrders
    , segment
    , segmentName
    , site
    , siteName
    , sites
    , standardTerms
    , unitsOn
    , usualAccess
    , vat
    )

{-| The texts of the sales screens (customers in H10), one function per text, English then
Norwegian, as `Copy.pick` takes them.
-}

import Copy exposing (counted, pick)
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

        "partner" ->
            pick locale "Partner" "Partner"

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



-- The customer page and form (H10)


account : Locale -> String
account locale =
    pick locale "Account" "Konto"


sites : Locale -> String
sites locale =
    pick locale "Delivery sites" "Leveringssteder"


history : Locale -> String
history locale =
    pick locale "History" "Historikk"


customerTabs : Locale -> String
customerTabs locale =
    pick locale "Customer sections" "Kundeavsnitt"


editCustomer : Locale -> String
editCustomer locale =
    pick locale "Edit customer" "Rediger kunde"


orgNumber : Locale -> String
orgNumber locale =
    pick locale "Organisation number" "Organisasjonsnummer"


email : Locale -> String
email locale =
    pick locale "Contact email" "Kontakt-e-post"


paymentTerms : Locale -> String
paymentTerms locale =
    pick locale "Payment terms (days)" "Betalingsfrist (dager)"


{-| `standardTerms` of the server (`customers.go`): what an invoice uses when the customer has none.
-}
standardTerms : Locale -> String
standardTerms locale =
    pick locale "30 (standard)" "30 (standard)"


paymentTermsHint : Locale -> String
paymentTermsHint locale =
    pick locale "Leave empty for the standard, 30 days. 0 is due at once." "La stå tomt for standarden, 30 dager. 0 er forfall med en gang."


siteName : Locale -> String
siteName locale =
    pick locale "Site name" "Navn på stedet"


address : Locale -> String
address locale =
    pick locale "Address" "Adresse"


postcode : Locale -> String
postcode locale =
    pick locale "Postcode" "Postnummer"


contact : Locale -> String
contact locale =
    pick locale "Site contact" "Kontakt på stedet"


access : Locale -> String
access locale =
    pick locale "Access window" "Tilgangsvindu"


accessHint : Locale -> String
accessHint locale =
    pick locale "Days and hours, for example \"Weekdays 09:00-16:00\"." "Dager og timer, for eksempel «Hverdager 09:00-16:00»."


site : Locale -> String
site locale =
    pick locale "Site" "Sted"


addSite : Locale -> String
addSite locale =
    pick locale "Add site" "Legg til sted"


removeSite : Locale -> String
removeSite locale =
    pick locale "Remove site" "Fjern sted"


save : Locale -> String
save locale =
    pick locale "Save customer" "Lagre kunde"


saved : Locale -> String
saved locale =
    pick locale "Customer saved." "Kunden er lagret."


cancel : Locale -> String
cancel locale =
    pick locale "Cancel" "Avbryt"


changedMeanwhile : Locale -> String
changedMeanwhile locale =
    pick locale "Someone else changed this customer. Choose a value per field, then save again." "Noen andre har endret denne kunden. Velg en verdi per felt, og lagre igjen."


noSites : Locale -> String
noSites locale =
    pick locale "No delivery sites yet." "Ingen leveringssteder ennå."


customerHistory : Locale -> String
customerHistory locale =
    pick locale "Changes to this customer" "Endringer på denne kunden"


actions : Locale -> String
actions locale =
    pick locale "Actions" "Handlinger"



-- ORDERS (H12)


ordersIntro : Locale -> String
ordersIntro locale =
    pick locale "Open and historical orders with their three states." "Åpne og tidligere ordrer med sine tre tilstander."


orderList : Locale -> String
orderList locale =
    pick locale "Order list" "Ordreliste"


searchOrders : Locale -> String
searchOrders locale =
    pick locale "Search by number or customer" "Søk etter nummer eller kunde"


noOrders : Locale -> String
noOrders locale =
    pick locale "No orders match" "Ingen ordrer passer"


orderCustomer : Locale -> String
orderCustomer locale =
    pick locale "Order and customer" "Ordre og kunde"


promised : Locale -> String
promised locale =
    pick locale "Promised" "Lovet"


netTotal : Locale -> String
netTotal locale =
    pick locale "Net total" "Netto sum"


fulfilment : Locale -> String
fulfilment locale =
    pick locale "Fulfilment" "Levering"


financial : Locale -> String
financial locale =
    pick locale "Financial" "Økonomi"


exception : Locale -> String
exception locale =
    pick locale "Exception" "Avvik"


quickFilter : Locale -> String
quickFilter locale =
    pick locale "Show" "Vis"


allOrders : Locale -> String
allOrders locale =
    pick locale "All" "Alle"


quickName : Locale -> String -> String
quickName locale quick =
    case quick of
        "at-risk" ->
            pick locale "At risk" "I fare"

        "late" ->
            pick locale "Late" "Forsinket"

        "shortage" ->
            pick locale "Shortage" "Mangel"

        "credit" ->
            pick locale "Credit hold" "Kredittstopp"

        "to-invoice" ->
            pick locale "To invoice" "Til fakturering"

        other ->
            other


reservedShort : Locale -> Int -> Int -> String
reservedShort locale reserved_ short =
    pick locale
        (String.fromInt reserved_ ++ " reserved, " ++ String.fromInt short ++ " short")
        (String.fromInt reserved_ ++ " reservert, " ++ String.fromInt short ++ " mangler")


documentChain : Locale -> String
documentChain locale =
    pick locale "Document chain" "Dokumentkjede"


orderTabs : Locale -> String
orderTabs locale =
    pick locale "Order sections" "Ordredeler"


lines : Locale -> String
lines locale =
    pick locale "Lines" "Linjer"


money : Locale -> String
money locale =
    pick locale "Money" "Beløp"


revision : Locale -> Int -> String
revision locale n =
    pick locale "Revision " "Versjon " ++ String.fromInt n


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


ordered : Locale -> String
ordered locale =
    pick locale "Ordered" "Bestilt"


reserved : Locale -> String
reserved locale =
    pick locale "Reserved" "Reservert"


delivered : Locale -> String
delivered locale =
    pick locale "Delivered" "Levert"


availability : Locale -> String
availability locale =
    pick locale "Availability" "Tilgjengelighet"


net : Locale -> String
net locale =
    pick locale "Net" "Netto"


{-| "5 on 27 Jan 2027": the part of a line that has a later day.
-}
unitsOn : Locale -> Int -> String -> String
unitsOn locale units day =
    String.fromInt units ++ pick locale " on " " den " ++ day


vat : Locale -> String
vat locale =
    pick locale "VAT" "MVA"


gross : Locale -> String
gross locale =
    pick locale "To pay" "Å betale"


quotedMargin : Locale -> String
quotedMargin locale =
    pick locale "Quoted margin" "Tilbudt margin"


currentMargin : Locale -> String
currentMargin locale =
    pick locale "Margin at today's cost" "Margin med dagens kost"


costChanged : Locale -> Int -> String
costChanged locale n =
    pick locale
        (counted n "line has" "lines have" ++ " a cost that changed since the quotation.")
        (counted n "linje" "linjer" ++ " har fått ny kost siden tilbudet.")


noDocuments : Locale -> String
noDocuments locale =
    pick locale "No documents of this kind yet" "Ingen dokumenter av denne typen ennå"


{-| The opening hours a new site starts with.
-}
usualAccess : Locale -> String
usualAccess locale =
    pick locale "Weekdays 08:00-16:00" "Hverdager 08:00-16:00"
