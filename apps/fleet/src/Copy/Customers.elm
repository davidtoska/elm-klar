module Copy.Customers exposing (created, ofTotal, saved, segmentName, word)

{-| The texts of the customer screens (plan screens 7-9), in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "title" ->
            pick locale "Kunder" "Customers"

        "new" ->
            pick locale "Ny kunde" "New customer"

        "edit" ->
            pick locale "Rediger kunde" "Edit customer"

        "number" ->
            pick locale "Nummer" "Number"

        "name" ->
            pick locale "Navn" "Name"

        "segment" ->
            pick locale "Segment" "Segment"

        "serviceClass" ->
            pick locale "Tjenesteklasse" "Service class"

        "orders" ->
            pick locale "Ordrer" "Orders"

        "status" ->
            pick locale "Status" "Status"

        "active" ->
            pick locale "Aktiv" "Active"

        "inactive" ->
            pick locale "Inaktiv" "Inactive"

        "allStatuses" ->
            pick locale "Alle kunder" "All customers"

        "statusFilter" ->
            pick locale "Status" "Status"

        "allSegments" ->
            pick locale "Alle segmenter" "All segments"

        "search" ->
            pick locale "Søk i kunder" "Search customers"

        "noCustomers" ->
            pick locale "Ingen kunder" "No customers"

        "tryAnother" ->
            pick locale "Prøv et annet søk, eller fjern filteret." "Try another search, or clear the filter."

        "standard" ->
            pick locale "Standard" "Standard"

        "priority" ->
            pick locale "Prioritet" "Priority"

        "orgNo" ->
            pick locale "Organisasjonsnummer" "Organisation number"

        "contact" ->
            pick locale "Kontaktperson" "Contact person"

        "phone" ->
            pick locale "Telefon" "Phone"

        "email" ->
            pick locale "E-post" "Email"

        "invoiceRef" ->
            pick locale "Fakturareferanse" "Invoice reference"

        "note" ->
            pick locale "Notat" "Note"

        "orders90" ->
            pick locale "Ordrer siste 90 dager" "Orders in 90 days"

        "onTime" ->
            pick locale "Punktlighet" "On-time rate"

        "failedRate" ->
            pick locale "Mislykket levering" "Failed deliveries"

        "revenue" ->
            pick locale "Omsetning (levert)" "Revenue (delivered)"

        "weekly" ->
            pick locale "Ordrer per uke, 26 uker" "Orders per week, 26 weeks"

        "weeklyLabel" ->
            pick locale "Ordrer per uke" "Orders per week"

        "noData" ->
            pick locale "Ingen data" "No data"

        "facts" ->
            pick locale "Fakta" "Facts"

        "sites" ->
            pick locale "Stedsadresser" "Site addresses"

        "noSites" ->
            pick locale "Ingen stedsadresser ennå. Rediger kunden for å legge til." "No site addresses yet. Edit the customer to add one."

        "uses" ->
            pick locale "Brukt av ordrer" "Used by orders"

        "recipients" ->
            pick locale "Mottakeradresser" "Recipient addresses"

        "dueOn" ->
            pick locale "Leveres" "Due"

        "ordersSection" ->
            pick locale "Ordrer" "Orders"

        "noOrders" ->
            pick locale "Kunden har ingen ordrer." "This customer has no orders."

        "previous" ->
            pick locale "Forrige" "Previous"

        "next" ->
            pick locale "Neste" "Next"

        "trail" ->
            pick locale "Historikk" "History"

        "deactivate" ->
            pick locale "Deaktiver" "Deactivate"

        "deactivateTitle" ->
            pick locale "Deaktivere kunden?" "Deactivate the customer?"

        "deactivateBody" ->
            pick locale "Kunden kan ikke velges på nye ordrer. Historikken beholdes. Dette kan ikke angres her." "The customer can no longer be chosen on new orders. The history stays. This cannot be undone here."

        "back" ->
            pick locale "Kunder" "Customers"

        "cancel" ->
            pick locale "Avbryt" "Cancel"

        "save" ->
            pick locale "Lagre" "Save"

        "create" ->
            pick locale "Opprett kunde" "Create customer"

        "detailsSection" ->
            pick locale "Kunden" "The customer"

        "contactSection" ->
            pick locale "Kontakt og fakturering" "Contact and billing"

        "addressesSection" ->
            pick locale "Stedsadresser" "Site addresses"

        "addressesHint" ->
            pick locale "Steder kunden sender fra eller leverer til, høyst 30. En adresse som er i bruk, deaktiveres når den fjernes." "Places the customer ships from or to, at most 30. An address that is in use is deactivated when removed."

        "addAddress" ->
            pick locale "Legg til adresse" "Add address"

        "removeAddress" ->
            pick locale "Fjern adresse" "Remove address"

        "address" ->
            pick locale "Adresse" "Address"

        "label" ->
            pick locale "Navn på stedet" "Place name"

        "street" ->
            pick locale "Gate og nummer" "Street and number"

        "postalCode" ->
            pick locale "Postnummer" "Postal code"

        "depot" ->
            pick locale "Depot" "Depot"

        "accessNote" ->
            pick locale "Adkomst" "Access note"

        "streetRequired" ->
            pick locale "Skriv gate og nummer." "Enter the street and number."

        "conflictTitle" ->
            pick locale "Noen andre har endret kunden" "Someone else changed this customer"

        "conflictBody" ->
            pick locale "Utkastet ditt er beholdt. Ta inn den nyeste versjonen og lagre på nytt: feltene du har skrevet, blir stående." "Your draft is kept. Take in the latest version and save again: the fields you typed stay."

        "takeLatest" ->
            pick locale "Ta inn nyeste versjon" "Take the latest version"

        "latestTaken" ->
            pick locale "Nyeste versjon er tatt inn. Lagre for å beholde endringene dine." "The latest version is taken in. Save to keep your changes."

        "export" ->
            pick locale "Last ned CSV" "Download CSV"

        "edited" ->
            pick locale "Redigert" "Edited"

        "deactivated" ->
            pick locale "Kunden er deaktivert." "The customer is deactivated."

        "city" ->
            pick locale "Sted" "City"

        "refresh" ->
            pick locale "Oppdater" "Refresh"

        _ ->
            key


segmentName : Locale -> String -> String
segmentName locale code =
    case code of
        "pharmacy" ->
            pick locale "Apotek" "Pharmacy"

        "building" ->
            pick locale "Bygg" "Building"

        "grocery" ->
            pick locale "Dagligvare" "Grocery"

        "retail" ->
            pick locale "Butikk" "Retail"

        "webshop" ->
            pick locale "Nettbutikk" "Webshop"

        "public" ->
            pick locale "Offentlig" "Public"

        _ ->
            code


created : Locale -> String -> String
created locale name =
    pick locale ("Kunden " ++ name ++ " er opprettet.") ("Customer " ++ name ++ " is created.")


saved : Locale -> String -> String
saved locale name =
    pick locale ("Kunden " ++ name ++ " er lagret.") ("Customer " ++ name ++ " is saved.")


ofTotal : Locale -> Int -> Int -> String
ofTotal locale shown total =
    pick locale (String.fromInt shown ++ " av " ++ String.fromInt total ++ " ordrer") (String.fromInt shown ++ " of " ++ String.fromInt total ++ " orders")
