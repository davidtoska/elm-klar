module Copy.CustomerForm exposing (..)

{-| The texts of the customer form, its conflict view and the new-ticket additions that
belong with it (the preview column and the "New customer" dialog).
-}

import Copy exposing (p)
import Klar.Locale exposing (Locale)


newCustomerTitle : Locale -> String
newCustomerTitle l =
    p l "Ny kunde" "New customer"


editCustomerTitle : Locale -> String
editCustomerTitle l =
    p l "Rediger kunde" "Edit customer"


editCustomer : Locale -> String
editCustomer l =
    p l "Rediger" "Edit"


nameLabel : Locale -> String
nameLabel l =
    p l "Navn" "Name"


emailLabel : Locale -> String
emailLabel l =
    p l "E-post" "Email"


phoneLabel : Locale -> String
phoneLabel l =
    p l "Telefon" "Phone"


organisationLabel : Locale -> String
organisationLabel l =
    p l "Organisasjon" "Organisation"


languageLabel : Locale -> String
languageLabel l =
    p l "Språk" "Language"


notesLabel : Locale -> String
notesLabel l =
    p l "Notater" "Notes"


blockedLabel : Locale -> String
blockedLabel l =
    p l "Blokkert" "Blocked"


blockedHint : Locale -> String
blockedHint l =
    p l "Ingen nye saker kan opprettes for en blokkert kunde." "No new tickets can be created for a blocked customer."


orgSearchPlaceholder : Locale -> String
orgSearchPlaceholder l =
    p l "Søk etter organisasjon" "Search for an organisation"


languageName : Locale -> String -> String
languageName l code =
    case code of
        "nb" ->
            p l "Norsk" "Norwegian"

        "en" ->
            p l "Engelsk" "English"

        other ->
            other


createCustomer : Locale -> String
createCustomer l =
    p l "Opprett kunde" "Create customer"


saveCustomer : Locale -> String
saveCustomer l =
    p l "Lagre kunde" "Save customer"


customerCreated : Locale -> String
customerCreated l =
    p l "Kunden er opprettet." "Customer created."


customerSaved : Locale -> String
customerSaved l =
    p l "Kunden er lagret." "Customer saved."


cancel : Locale -> String
cancel l =
    p l "Avbryt" "Cancel"


conflictTitle : Locale -> String
conflictTitle l =
    p l "Noen andre har endret kunden" "Someone else changed this customer"


conflictBody : Locale -> String
conflictBody l =
    p l "Velg verdien som skal gjelde for hvert felt som er endret begge steder. Endringene dine er ikke kastet." "Choose the value to keep for each field that changed in both places. Your edits are not thrown away."


conflictLabel : Locale -> String
conflictLabel l =
    p l "Løs konflikten" "Resolve the conflict"


yes : Locale -> String
yes l =
    p l "Ja" "Yes"


no : Locale -> String
no l =
    p l "Nei" "No"


loadingCustomer : Locale -> String
loadingCustomer l =
    p l "Laster kunden" "Loading the customer"



-- the new-ticket form


newCustomerButton : Locale -> String
newCustomerButton l =
    p l "Ny kunde" "New customer"


createAndAnother : Locale -> String
createAndAnother l =
    p l "Opprett og start ny" "Create and open another"


createdNotice : Locale -> Int -> String
createdNotice l id =
    p l ("Sak #" ++ String.fromInt id ++ " er opprettet.") ("Ticket #" ++ String.fromInt id ++ " created.")


openTicket : Locale -> String
openTicket l =
    p l "Åpne saken" "Open the ticket"


slaTitle : Locale -> String
slaTitle l =
    p l "Avtale og frister" "Plan and due times"


slaNothingYet : Locale -> String
slaNothingYet l =
    p l "Velg kunde, kø og prioritet for å se SLA-avtalen som gjelder." "Choose a customer, queue and priority to see the SLA plan that applies."


slaPlan : Locale -> String
slaPlan l =
    p l "SLA-avtale" "SLA plan"


slaCalendar : Locale -> String
slaCalendar l =
    p l "Arbeidstid" "Business hours"


firstResponse : Locale -> String
firstResponse l =
    p l "Første svar" "First response"


firstResponseMet : Locale -> String
firstResponseMet l =
    p l "Første svar: oppfylt ved opprettelse" "First response: met at creation"


firstResponseDue : Locale -> String -> String
firstResponseDue l at =
    p l ("Første svar innen " ++ at) ("First response due " ++ at)


resolutionDue : Locale -> String -> String
resolutionDue l at =
    p l ("Løsning innen " ++ at) ("Resolution due " ++ at)


customerBlockedNote : Locale -> String
customerBlockedNote l =
    p l "Denne kunden er blokkert." "This customer is blocked."
