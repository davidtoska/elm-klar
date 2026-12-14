module Copy.NewTicket exposing (..)

{-| The texts of the new-ticket form and the channel names.
-}

import Copy exposing (p)
import Klar.Locale exposing (Locale)


newTicketTitle : Locale -> String
newTicketTitle l =
    p l "Ny sak" "New ticket"


createTicket : Locale -> String
createTicket l =
    p l "Opprett sak" "Create ticket"


creating : Locale -> String
creating l =
    p l "Oppretter ..." "Creating ..."


bodyLabel : Locale -> String
bodyLabel l =
    p l "Beskrivelse" "Description"


bodyHint : Locale -> String
bodyHint l =
    p l "Kundens melding. Markdown støttes." "The customer's message. Markdown is supported."


customerSearchPlaceholder : Locale -> String
customerSearchPlaceholder l =
    p l "Søk etter kunde" "Search for a customer"


noCustomerFound : Locale -> String
noCustomerFound l =
    p l "Ingen kunder funnet" "No customers found"


channelName : Locale -> String -> String
channelName l value =
    case value of
        "email" ->
            p l "E-post" "Email"

        "web" ->
            p l "Nett" "Web"

        "chat" ->
            p l "Chat" "Chat"

        "phone" ->
            p l "Telefon" "Phone"

        other ->
            other


ticketCreated : Locale -> String
ticketCreated l =
    p l "Saken er opprettet." "Ticket created."
