module Copy.Sales exposing
    ( access
    , accessHint
    , account
    , actions
    , addSite
    , address
    , allSegments
    , balanceDue
    , cancel
    , changedMeanwhile
    , city
    , clearFilters
    , contact
    , credit
    , creditLimit
    , customerHistory
    , customerList
    , customerTabs
    , customers
    , customersIntro
    , editCustomer
    , email
    , exportCsv
    , exposure
    , hasOverdue
    , history
    , lastOrder
    , manager
    , name
    , newCustomer
    , noCustomers
    , noCustomersHint
    , noLimit
    , noSites
    , number
    , onHold
    , openOrders
    , orgNumber
    , overdueInvoices
    , paymentTerms
    , postcode
    , removeSite
    , save
    , saved
    , searchCustomers
    , segment
    , segmentName
    , site
    , siteName
    , sites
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
    pick locale "Days and hours, for example \"Weekdays 09:00-16:00\"." "Dager og timer, for eksempel \"Weekdays 09:00-16:00\"."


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
