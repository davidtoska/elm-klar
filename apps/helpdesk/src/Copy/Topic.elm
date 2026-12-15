module Copy.Topic exposing (..)

{-| The texts of the contact reason (S11): the ticket form's choice, the list filter and
the hidden column, and the name of a reason in the person's language.
-}

import Api.Tickets as Tickets
import Copy exposing (p)
import Klar.Locale exposing (Locale)


reason : Locale -> String
reason l =
    p l "Kontaktårsak" "Contact reason"


area : Locale -> String
area l =
    p l "Produktområde" "Product area"


none : Locale -> String
none l =
    p l "Ingen årsak ennå" "No reason yet"


chooseBeforeSolving : Locale -> String
chooseBeforeSolving l =
    p l "Velg en kontaktårsak før du løser saken." "Choose a contact reason before solving."


{-| The name of a reason or area in the person's language.
-}
name : Locale -> { a | name : String, nameNb : String } -> String
name l topic =
    p l topic.nameNb topic.name


{-| The reason of a ticket, or Nothing when it has none.
-}
ofTicket : Locale -> Tickets.Ticket -> Maybe String
ofTicket l ticket =
    case ticket.topicId of
        Just _ ->
            Just (p l ticket.topicNb ticket.topic)

        Nothing ->
            Nothing
