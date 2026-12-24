module Copy.InvoiceCustomer exposing
    ( country
    , countryHint
    , english
    , language
    , name
    , norwegian
    , paymentDays
    , save
    , title
    )

{-| The words of the new-customer dialog in the invoice editor.
-}

import Klar.Locale as Locale exposing (Locale)


title : Locale -> String
title locale =
    Locale.pick locale { nb = "Ny kunde", en = "New customer" }


name : Locale -> String
name locale =
    Locale.pick locale { nb = "Navn", en = "Name" }


country : Locale -> String
country locale =
    Locale.pick locale { nb = "Land", en = "Country" }


countryHint : Locale -> String
countryHint locale =
    Locale.pick locale { nb = "To bokstaver, for eksempel NO", en = "Two letters, such as NO" }


language : Locale -> String
language locale =
    Locale.pick locale { nb = "Fakturaspråk", en = "Invoice language" }


paymentDays : Locale -> String
paymentDays locale =
    Locale.pick locale { nb = "Betalingsfrist (dager)", en = "Payment terms (days)" }


save : Locale -> String
save locale =
    Locale.pick locale { nb = "Opprett kunde", en = "Create customer" }


norwegian : Locale -> String
norwegian locale =
    Locale.pick locale { nb = "Norsk", en = "Norwegian" }


english : Locale -> String
english locale =
    Locale.pick locale { nb = "Engelsk", en = "English" }
