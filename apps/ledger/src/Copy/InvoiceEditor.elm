module Copy.InvoiceEditor exposing
    ( account
    , addLine
    , conflictText
    , conflictTitle
    , customer
    , customerSearch
    , description
    , discount
    , dueDate
    , exportHint
    , grandTotal
    , issueDate
    , line
    , lineItem
    , lines
    , net
    , note
    , openDraft
    , product
    , productSearch
    , quantity
    , rate
    , rateHint
    , reloadLatest
    , saveDraft
    , savedDraft
    , totalNok
    , totals
    , unit
    , unitPrice
    , vatAt
    , vatCode
    , warningsTitle
    )

{-| The words of the invoice editor (screen 14).
-}

import Klar.Locale as Locale exposing (Locale)


customer : Locale -> String
customer locale =
    Locale.pick locale { nb = "Kunde", en = "Customer" }


customerSearch : Locale -> String
customerSearch locale =
    Locale.pick locale { nb = "Søk etter navn eller nummer", en = "Search by name or number" }


issueDate : Locale -> String
issueDate locale =
    Locale.pick locale { nb = "Fakturadato", en = "Invoice date" }


dueDate : Locale -> String
dueDate locale =
    Locale.pick locale { nb = "Forfallsdato", en = "Due date" }


rate : Locale -> String
rate locale =
    Locale.pick locale { nb = "Kurs", en = "Rate" }


rateHint : Locale -> String -> String
rateHint locale currency =
    Locale.pick locale { nb = "NOK per 1 " ++ currency ++ ", hentet fra kurstabellen", en = "NOK per 1 " ++ currency ++ ", from the rate table" }


note : Locale -> String
note locale =
    Locale.pick locale { nb = "Merknad", en = "Note" }


lines : Locale -> String
lines locale =
    Locale.pick locale { nb = "Linjer", en = "Lines" }


lineItem : Locale -> String
lineItem locale =
    Locale.pick locale { nb = "Linje", en = "Line" }


addLine : Locale -> String
addLine locale =
    Locale.pick locale { nb = "Legg til linje", en = "Add line" }


product : Locale -> String
product locale =
    Locale.pick locale { nb = "Produkt", en = "Product" }


productSearch : Locale -> String
productSearch locale =
    Locale.pick locale { nb = "Søk etter varenummer eller navn", en = "Search by SKU or name" }


description : Locale -> String
description locale =
    Locale.pick locale { nb = "Beskrivelse", en = "Description" }


quantity : Locale -> String
quantity locale =
    Locale.pick locale { nb = "Antall", en = "Quantity" }


unit : Locale -> String
unit locale =
    Locale.pick locale { nb = "Enhet", en = "Unit" }


unitPrice : Locale -> String
unitPrice locale =
    Locale.pick locale { nb = "Enhetspris", en = "Unit price" }


discount : Locale -> String
discount locale =
    Locale.pick locale { nb = "Rabatt %", en = "Discount %" }


vatCode : Locale -> String
vatCode locale =
    Locale.pick locale { nb = "Mva-kode", en = "VAT code" }


account : Locale -> String
account locale =
    Locale.pick locale { nb = "Inntektskonto", en = "Revenue account" }


exportHint : Locale -> String
exportHint locale =
    Locale.pick locale { nb = "Eksport, nullsats", en = "Export, zero-rated" }


totals : Locale -> String
totals locale =
    Locale.pick locale { nb = "Sum", en = "Totals" }


net : Locale -> String
net locale =
    Locale.pick locale { nb = "Netto", en = "Net" }


vatAt : Locale -> String -> String
vatAt locale percent =
    Locale.pick locale { nb = "Mva " ++ percent, en = "VAT " ++ percent }


grandTotal : Locale -> String
grandTotal locale =
    Locale.pick locale { nb = "Totalt", en = "Total" }


totalNok : Locale -> String
totalNok locale =
    Locale.pick locale { nb = "Totalt i NOK", en = "Total in NOK" }


saveDraft : Locale -> String
saveDraft locale =
    Locale.pick locale { nb = "Lagre utkast", en = "Save draft" }


savedDraft : Locale -> String
savedDraft locale =
    Locale.pick locale { nb = "Utkastet er lagret.", en = "The draft is saved." }


openDraft : Locale -> String
openDraft locale =
    Locale.pick locale { nb = "Åpne utkastet", en = "Open the draft" }


warningsTitle : Locale -> String
warningsTitle locale =
    Locale.pick locale { nb = "Sjekk disse linjene", en = "Check these lines" }


conflictTitle : Locale -> String
conflictTitle locale =
    Locale.pick locale { nb = "Noen andre har endret utkastet", en = "Someone else changed this draft" }


conflictText : Locale -> String
conflictText locale =
    Locale.pick locale { nb = "Last inn den nye versjonen og legg inn endringene dine på nytt.", en = "Load the new version and make your changes again." }


reloadLatest : Locale -> String
reloadLatest locale =
    Locale.pick locale { nb = "Last inn på nytt", en = "Reload" }


line : Locale -> String
line locale =
    Locale.pick locale { nb = "Linje", en = "Line" }
