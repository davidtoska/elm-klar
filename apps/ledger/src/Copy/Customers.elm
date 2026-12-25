module Copy.Customers exposing
    ( active
    , activeFilter
    , activeLabel
    , address
    , avgDaysToPay
    , back
    , city
    , conflictText
    , conflictTitle
    , contactName
    , countryHint
    , creditLimit
    , creditNoteIssued
    , days
    , daysUnit
    , details
    , edit
    , email
    , exportCsv
    , inactive
    , invoiceIssued
    , language
    , languageEn
    , languageNb
    , lastInvoice
    , no
    , noHistory
    , noInvoices
    , noOpenItems
    , notes
    , notesEmpty
    , orgNo
    , overLimit
    , overdueAmount
    , paymentDays
    , phone
    , postalCode
    , revenue12
    , revenueByMonth
    , saveLabel
    , saved
    , sectionCompany
    , sectionContact
    , sectionTerms
    , statementBalance
    , statementBase
    , statementLabel
    , tabHistory
    , tabInvoices
    , tabOverview
    , tabStatement
    , tabsLabel
    , vatNo
    , views
    , viewsLoadFailed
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


activeLabel : Locale -> String
activeLabel locale =
    Locale.pick locale { nb = "Aktiv", en = "Active" }


exportCsv : Locale -> String
exportCsv locale =
    Locale.pick locale { nb = "Last ned CSV", en = "Download CSV" }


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


email : Locale -> String
email locale =
    Locale.pick locale { nb = "E-post", en = "Email" }


vatNo : Locale -> String
vatNo locale =
    Locale.pick locale { nb = "Mva-nummer", en = "VAT number" }


paymentDays : Locale -> String
paymentDays locale =
    Locale.pick locale { nb = "Betalingsfrist (dager)", en = "Payment days" }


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


notesEmpty : Locale -> String
notesEmpty locale =
    Locale.pick locale { nb = "Ingen notater. Klikk for å skrive.", en = "No notes. Click to write." }


countryHint : Locale -> String
countryHint locale =
    Locale.pick locale { nb = "To bokstaver, for eksempel NO.", en = "Two letters, for example NO." }


conflictTitle : Locale -> String
conflictTitle locale =
    Locale.pick locale { nb = "Noen andre endret dette først", en = "Someone else changed this first" }


conflictText : Locale -> String
conflictText locale =
    Locale.pick locale
        { nb = "Velg for hvert felt om du vil beholde din versjon eller ta deres, og bruk valget. Deretter lagrer du på nytt."
        , en = "Choose for each field whether to keep yours or take theirs, and apply the choice. Then save again."
        }


details : Locale -> String
details locale =
    Locale.pick locale { nb = "Detaljer", en = "Details" }


edit : Locale -> String
edit locale =
    Locale.pick locale { nb = "Rediger", en = "Edit" }


back : Locale -> String
back locale =
    Locale.pick locale { nb = "Tilbake", en = "Back" }


no : Locale -> String
no locale =
    Locale.pick locale { nb = "Nei", en = "No" }


saveLabel : Locale -> String
saveLabel locale =
    Locale.pick locale { nb = "Lagre", en = "Save" }


saved : Locale -> String
saved locale =
    Locale.pick locale { nb = "Lagret.", en = "Saved." }


days : Locale -> Int -> String
days locale n =
    String.fromInt n ++ Locale.pick locale { nb = " dager", en = " days" }


sectionCompany : Locale -> String
sectionCompany locale =
    Locale.pick locale { nb = "Selskap", en = "Company" }


sectionContact : Locale -> String
sectionContact locale =
    Locale.pick locale { nb = "Kontakt", en = "Contact" }


sectionTerms : Locale -> String
sectionTerms locale =
    Locale.pick locale { nb = "Vilkår", en = "Terms" }


tabsLabel : Locale -> String
tabsLabel locale =
    Locale.pick locale { nb = "Kundens deler", en = "Customer sections" }


tabOverview : Locale -> String
tabOverview locale =
    Locale.pick locale { nb = "Oversikt", en = "Overview" }


tabInvoices : Locale -> String
tabInvoices locale =
    Locale.pick locale { nb = "Fakturaer", en = "Invoices" }


tabStatement : Locale -> String
tabStatement locale =
    Locale.pick locale { nb = "Kontoutskrift", en = "Statement" }


tabHistory : Locale -> String
tabHistory locale =
    Locale.pick locale { nb = "Historikk", en = "History" }


avgDaysToPay : Locale -> String
avgDaysToPay locale =
    Locale.pick locale { nb = "Snitt dager til betaling", en = "Average days to pay" }


revenue12 : Locale -> String
revenue12 locale =
    Locale.pick locale { nb = "Omsetning, 12 måneder", en = "Revenue, 12 months" }


revenueByMonth : Locale -> String
revenueByMonth locale =
    Locale.pick locale { nb = "Omsetning per måned (NOK)", en = "Revenue by month (NOK)" }


overLimit : Locale -> String -> String -> String
overLimit locale outstanding limit =
    Locale.pick locale
        { nb = "Kredittgrensen er overskredet: utestående " ++ outstanding ++ " mot grense " ++ limit ++ "."
        , en = "The credit limit is exceeded: " ++ outstanding ++ " outstanding against a limit of " ++ limit ++ "."
        }


noInvoices : Locale -> String
noInvoices locale =
    Locale.pick locale { nb = "Ingen fakturaer ennå", en = "No invoices yet" }


noOpenItems : Locale -> String
noOpenItems locale =
    Locale.pick locale { nb = "Ingen åpne poster i perioden", en = "No open items in the period" }


noHistory : Locale -> String
noHistory locale =
    Locale.pick locale { nb = "Ingen historikk ennå", en = "No history yet" }


statementLabel : Locale -> String
statementLabel locale =
    Locale.pick locale { nb = "Åpne poster", en = "Open items" }


statementBase : Locale -> String
statementBase locale =
    Locale.pick locale { nb = "Utestående (NOK)", en = "Outstanding (NOK)" }


daysUnit : Locale -> String
daysUnit locale =
    Locale.pick locale { nb = "dager", en = "days" }


statementBalance : Locale -> String
statementBalance locale =
    Locale.pick locale { nb = "Saldo (NOK)", en = "Balance (NOK)" }


creditNoteIssued : Locale -> String -> String
creditNoteIssued locale number =
    Locale.pick locale { nb = "Kreditnota " ++ number ++ " utstedt", en = "Credit note " ++ number ++ " issued" }


invoiceIssued : Locale -> String -> String
invoiceIssued locale number =
    Locale.pick locale { nb = "Faktura " ++ number ++ " utstedt", en = "Invoice " ++ number ++ " issued" }


views : Locale -> String
views locale =
    Locale.pick locale { nb = "Lagrede visninger", en = "Saved views" }


viewsLoadFailed : Locale -> String
viewsLoadFailed locale =
    Locale.pick locale { nb = "Lagrede visninger kunne ikke hentes.", en = "Saved views could not be loaded." }
