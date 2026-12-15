module Copy.Customers exposing
    ( active
    , activeFilter
    , address
    , city
    , contactName
    , creditLimit
    , exportCsv
    , inactive
    , language
    , languageEn
    , languageNb
    , lastInvoice
    , notes
    , orgNo
    , overdueAmount
    , phone
    , postalCode
    )

{-| The texts of the customer screens that are not shared with other areas.
-}

import Klar.Locale as Locale exposing (Locale)


activeFilter : Locale -> String
activeFilter locale =
    Locale.pick locale { nb = "Status", en = "Status" }


active : Locale -> String
active locale =
    Locale.pick locale { nb = "Aktive", en = "Active" }


inactive : Locale -> String
inactive locale =
    Locale.pick locale { nb = "Inaktive", en = "Inactive" }


exportCsv : Locale -> String
exportCsv locale =
    Locale.pick locale { nb = "Eksporter CSV", en = "Export CSV" }


overdueAmount : Locale -> String
overdueAmount locale =
    Locale.pick locale { nb = "Forfalt", en = "Overdue" }


lastInvoice : Locale -> String
lastInvoice locale =
    Locale.pick locale { nb = "Siste faktura", en = "Last invoice" }


orgNo : Locale -> String
orgNo locale =
    Locale.pick locale { nb = "Organisasjonsnummer", en = "Organisation number" }


address : Locale -> String
address locale =
    Locale.pick locale { nb = "Adresse", en = "Address" }


postalCode : Locale -> String
postalCode locale =
    Locale.pick locale { nb = "Postnummer", en = "Postal code" }


city : Locale -> String
city locale =
    Locale.pick locale { nb = "Sted", en = "City" }


contactName : Locale -> String
contactName locale =
    Locale.pick locale { nb = "Kontaktperson", en = "Contact person" }


phone : Locale -> String
phone locale =
    Locale.pick locale { nb = "Telefon", en = "Phone" }


language : Locale -> String
language locale =
    Locale.pick locale { nb = "Dokumentspråk", en = "Document language" }


languageNb : Locale -> String
languageNb locale =
    Locale.pick locale { nb = "Norsk", en = "Norwegian" }


languageEn : Locale -> String
languageEn locale =
    Locale.pick locale { nb = "Engelsk", en = "English" }


creditLimit : Locale -> String
creditLimit locale =
    Locale.pick locale { nb = "Kredittgrense (NOK)", en = "Credit limit (NOK)" }


notes : Locale -> String
notes locale =
    Locale.pick locale { nb = "Notater", en = "Notes" }
