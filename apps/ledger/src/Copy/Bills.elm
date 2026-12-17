module Copy.Bills exposing
    ( account
    , addLine
    , amount
    , approve
    , approveHint
    , awaiting
    , bill
    , billDate
    , bills
    , conflict
    , description
    , dueDate
    , editBill
    , history
    , intro
    , label
    , lines
    , memo
    , newBill
    , noHistory
    , reject
    , saveDraft
    , statusName
    , submit
    , supplier
    , supplierRef
    , vat
    , vatCode
    , void
    )

{-| The texts of the bill screens (S26).
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb locale =
    Locale.pick locale { nb = nb, en = en }


bills : Locale -> String
bills =
    t "Bills" "Regninger"


bill : Locale -> String
bill =
    t "Bill" "Regning"


label : Locale -> String
label =
    t "Bills list" "Regningsliste"


intro : Locale -> String
intro =
    t "Supplier invoices: entered by one person, approved by another, then posted to accounts payable." "Leverandørfakturaer: registreres av én person, godkjennes av en annen og bokføres på leverandørgjeld."


newBill : Locale -> String
newBill =
    t "New bill" "Ny regning"


editBill : Locale -> String
editBill =
    t "Edit bill" "Rediger regning"


supplier : Locale -> String
supplier =
    t "Supplier" "Leverandør"


supplierRef : Locale -> String
supplierRef =
    t "Supplier invoice number" "Leverandørens fakturanummer"


billDate : Locale -> String
billDate =
    t "Bill date" "Fakturadato"


dueDate : Locale -> String
dueDate =
    t "Due date" "Forfallsdato"


memo : Locale -> String
memo =
    t "Note" "Merknad"


lines : Locale -> String
lines =
    t "Lines" "Linjer"


addLine : Locale -> String
addLine =
    t "Add line" "Legg til linje"


description : Locale -> String
description =
    t "Description" "Beskrivelse"


account : Locale -> String
account =
    t "Account" "Konto"


vat : Locale -> String
vat =
    t "VAT" "Mva"


vatCode : Locale -> String
vatCode =
    t "VAT code" "Mva-kode"


awaiting : Locale -> String
awaiting =
    t "Bills awaiting approval" "Regninger til godkjenning"


conflict : Locale -> String
conflict =
    t "Someone else changed this bill first" "Noen andre endret denne regningen først"


history : Locale -> String
history =
    t "History" "Historikk"


noHistory : Locale -> String
noHistory =
    t "No bills from this supplier yet." "Ingen regninger fra denne leverandøren ennå."


amount : Locale -> String
amount =
    t "Amount excl. VAT" "Beløp eks. mva"


saveDraft : Locale -> String
saveDraft =
    t "Save draft" "Lagre utkast"


submit : Locale -> String
submit =
    t "Submit for approval" "Send til godkjenning"


approve : Locale -> String
approve =
    t "Approve" "Godkjenn"


reject : Locale -> String
reject =
    t "Reject" "Avvis"


void : Locale -> String
void =
    t "Void" "Annuller"


approveHint : Locale -> String
approveHint =
    t "You entered this bill, so someone else must approve it." "Du registrerte denne regningen, så noen andre må godkjenne den."


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "draft" ->
            t "Draft" "Utkast" locale

        "submitted" ->
            t "Awaiting approval" "Venter på godkjenning" locale

        "approved" ->
            t "Approved" "Godkjent" locale

        "rejected" ->
            t "Rejected" "Avvist" locale

        "void" ->
            t "Void" "Annullert" locale

        other ->
            other
