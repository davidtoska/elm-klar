module Copy.Customers exposing (..)

{-| The texts of the customer and organisation screens.
-}

import Copy exposing (p)
import Klar.Locale exposing (Locale)


customersTitle : Locale -> String
customersTitle l =
    p l "Kunder" "Customers"


organisationsTitle : Locale -> String
organisationsTitle l =
    p l "Organisasjoner" "Organisations"


customerList : Locale -> String
customerList l =
    p l "Kundeliste" "Customer list"


organisationList : Locale -> String
organisationList l =
    p l "Organisasjonsliste" "Organisation list"


searchCustomers : Locale -> String
searchCustomers l =
    p l "Søk etter navn eller e-post" "Search by name or email"


searchOrganisations : Locale -> String
searchOrganisations l =
    p l "Søk etter navn eller domene" "Search by name or domain"


backToCustomers : Locale -> String
backToCustomers l =
    p l "Tilbake til kundene" "Back to customers"


backToOrganisations : Locale -> String
backToOrganisations l =
    p l "Tilbake til organisasjonene" "Back to organisations"


loadingCustomer : Locale -> String
loadingCustomer l =
    p l "Laster kunde" "Loading customer"


loadingCustomers : Locale -> String
loadingCustomers l =
    p l "Laster kunder" "Loading customers"


loadingOrganisation : Locale -> String
loadingOrganisation l =
    p l "Laster organisasjon" "Loading organisation"


noTicketsForCustomer : Locale -> String
noTicketsForCustomer l =
    p l "Kunden har ingen saker." "This customer has no tickets."


noCustomersInOrganisation : Locale -> String
noCustomersInOrganisation l =
    p l "Organisasjonen har ingen kunder." "This organisation has no customers."


noCustomersMatch : Locale -> String
noCustomersMatch l =
    p l "Ingen kunder passer" "No customers match"


noOrganisationsMatch : Locale -> String
noOrganisationsMatch l =
    p l "Ingen organisasjoner passer" "No organisations match"


nameLabel : Locale -> String
nameLabel l =
    p l "Navn" "Name"


plan : Locale -> String
plan l =
    p l "Abonnement" "Plan"


planName : Locale -> String -> String
planName l value =
    case value of
        "free" ->
            p l "Gratis" "Free"

        "team" ->
            p l "Team" "Team"

        "business" ->
            p l "Bedrift" "Business"

        "enterprise" ->
            p l "Storbedrift" "Enterprise"

        other ->
            other


domain : Locale -> String
domain l =
    p l "Domene" "Domain"


ticketCount : Locale -> String
ticketCount l =
    p l "Saker" "Tickets"


openCount : Locale -> String
openCount l =
    p l "Åpne" "Open"


customerCount : Locale -> String
customerCount l =
    p l "Kunder" "Customers"


customersOf : Locale -> String
customersOf l =
    p l "Kunder i organisasjonen" "Customers in this organisation"


ticketsOf : Locale -> String
ticketsOf l =
    p l "Saker fra kunden" "Tickets from this customer"


ticketsOfCustomer : Locale -> String
ticketsOfCustomer l =
    p l "Kundens saker" "Customer tickets"
