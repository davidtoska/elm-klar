module Copy.Bills exposing
    ( account
    , addLine
    , amount
    , approvals
    , approve
    , approveAll
    , approveNow
    , approveSelected
    , approveTitle
    , approvedUnpaid
    , awaiting
    , awaitingMe
    , awaitingWho
    , bill
    , billDate
    , bills
    , blockAlreadyDecided
    , blockNotYourStep
    , blockSameUser
    , bulkResult
    , bulkRow
    , bulkText
    , conflict
    , description
    , dueDate
    , dueFilter
    , dueOverdue
    , dueThisWeek
    , dueWeek
    , editBill
    , enteredBy
    , hasPayments
    , history
    , intro
    , journalEntry
    , kid
    , kidHint
    , label
    , line
    , lines
    , memo
    , myApproval
    , newBill
    , noHistory
    , noPayments
    , nothingWaits
    , nothingWaitsText
    , outstanding
    , payAmount
    , payBill
    , payDate
    , paymentFromBank
    , paymentRegistered
    , paymentReversed
    , payments
    , reason
    , reject
    , rejectText
    , reverse
    , reverseText
    , saveDraft
    , source
    , statusName
    , step
    , stepDone
    , submit
    , supplier
    , supplierRef
    , tileCount
    , tileMine
    , tileOverdue
    , tileOwed
    , tileWeek
    , total
    , vat
    , vatCode
    , void
    )

{-| The texts of the bill screens (S26 and S27).
-}

import Api.Bills exposing (Bill)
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


conflict : Locale -> String
conflict =
    t "Someone else changed this bill first" "Noen andre endret denne regningen først"


history : Locale -> String
history =
    t "History" "Historikk"


noHistory : Locale -> String
noHistory =
    t "No history yet" "Ingen historikk ennå"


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


approveAll : Locale -> String
approveAll =
    t "Approve every bill that matches the list?" "Godkjenne alle regninger som passer med listen?"


approveSelected : Locale -> String
approveSelected =
    t "Approve selected" "Godkjenn valgte"


approveNow : Locale -> String
approveNow =
    t "Approve now" "Godkjenn nå"


approvals : Locale -> String
approvals =
    t "Approval" "Godkjenning"


awaiting : Locale -> String
awaiting =
    t "Bills awaiting approval" "Regninger til godkjenning"


awaitingMe : Locale -> String
awaitingMe =
    t "Awaiting my approval" "Venter på min godkjenning"


awaitingWho : Locale -> String
awaitingWho =
    t "Awaiting" "Venter på"


myApproval : Locale -> String
myApproval =
    t "My approval" "Min godkjenning"


bulkText : Locale -> String
bulkText =
    t "Each bill is approved on its own. One you may not decide is skipped and named afterwards." "Hver regning godkjennes for seg. En du ikke kan avgjøre, hoppes over og nevnes etterpå."


dueThisWeek : Locale -> String
dueThisWeek =
    t "Due this week" "Forfaller denne uken"


dueFilter : Locale -> String
dueFilter =
    t "Due" "Forfall"


dueOverdue : Locale -> String
dueOverdue =
    t "Overdue" "Forfalt"


dueWeek : Locale -> String
dueWeek =
    t "Within a week" "Innen en uke"


approvedUnpaid : Locale -> String
approvedUnpaid =
    t "Approved, unpaid" "Godkjent, ubetalt"


enteredBy : Locale -> String
enteredBy =
    t "Entered by" "Registrert av"


journalEntry : Locale -> String
journalEntry =
    t "Journal entry" "Bilag"


kid : Locale -> String
kid =
    t "KID" "KID"


kidHint : Locale -> String
kidHint =
    t "The number the supplier wants on the payment, if any." "Nummeret leverandøren vil ha på betalingen, hvis det finnes."


noPayments : Locale -> String
noPayments =
    t "No payments yet." "Ingen betalinger ennå."


nothingWaits : Locale -> String
nothingWaits =
    t "Nothing waits for you" "Ingenting venter på deg"


nothingWaitsText : Locale -> String
nothingWaitsText =
    t "When a bill needs your approval it is listed here." "Når en regning trenger din godkjenning, står den her."


outstanding : Locale -> String
outstanding =
    t "Outstanding" "Utestående"


payBill : Locale -> String
payBill =
    t "Register payment" "Registrer betaling"


payDate : Locale -> String
payDate =
    t "Payment date" "Betalingsdato"


payAmount : Locale -> String
payAmount =
    t "Amount" "Beløp"


payments : Locale -> String
payments =
    t "Payments" "Betalinger"


paymentReversed : Locale -> String
paymentReversed =
    t "Undone" "Angret"


paymentRegistered : Locale -> String
paymentRegistered =
    t "Registered" "Registrert"


paymentFromBank : Locale -> String
paymentFromBank =
    t "From the bank" "Fra banken"


source : Locale -> String
source =
    t "Source" "Kilde"


rejectText : Locale -> String
rejectText =
    t "The bill goes back to the person who entered it, with your reason." "Regningen går tilbake til den som registrerte den, med begrunnelsen din."


reason : Locale -> String
reason =
    t "Reason" "Begrunnelse"


reverse : Locale -> String
reverse =
    t "Reverse" "Tilbakefør"


reverseText : Locale -> String
reverseText =
    t "A mirror entry is posted today and the bill becomes void. Enter it again if it is still owed." "Et motbilag bokføres i dag, og regningen annulleres. Registrer den på nytt hvis den fortsatt skyldes."


stepFirst : Locale -> String
stepFirst =
    t "Controller" "Controller"


stepSecond : Locale -> String
stepSecond =
    t "Administrator" "Administrator"


tileMine : Locale -> String
tileMine =
    t "Awaiting my approval" "Venter på min godkjenning"


tileOwed : Locale -> String
tileOwed =
    t "Accounts payable" "Leverandørgjeld"


tileOverdue : Locale -> String
tileOverdue =
    t "Overdue" "Forfalt"


tileWeek : Locale -> String
tileWeek =
    t "Due within a week" "Forfaller innen en uke"


total : Locale -> String
total =
    t "Total" "Sum"


blockSameUser : Locale -> String
blockSameUser =
    t "You entered this bill, so someone else must approve it." "Du registrerte denne regningen, så noen andre må godkjenne den."


blockNotYourStep : Locale -> String
blockNotYourStep =
    t "The second approval is an administrator's." "Den andre godkjenningen gjøres av en administrator."


blockAlreadyDecided : Locale -> String
blockAlreadyDecided =
    t "You gave the first approval, so someone else gives the second." "Du ga den første godkjenningen, så noen andre gir den andre."


hasPayments : Locale -> String
hasPayments =
    t "The bill has payments. Undo them at the bank line first." "Regningen har betalinger. Angre dem på banklinjen først."


approveTitle : Locale -> Int -> String
approveTitle locale n =
    if n == 1 then
        t "Approve 1 bill?" "Godkjenne 1 regning?" locale

    else
        t ("Approve " ++ String.fromInt n ++ " bills?") ("Godkjenne " ++ String.fromInt n ++ " regninger?") locale


bulkResult : Locale -> Int -> Int -> String
bulkResult locale approved refused =
    t (String.fromInt approved ++ " approved, " ++ String.fromInt refused ++ " skipped") (String.fromInt approved ++ " godkjent, " ++ String.fromInt refused ++ " hoppet over") locale


bulkRow : String -> String -> String
bulkRow number message =
    number ++ ": " ++ message


tileCount : Locale -> Int -> String
tileCount locale n =
    if n == 1 then
        t "1 bill" "1 regning" locale

    else
        t (String.fromInt n ++ " bills") (String.fromInt n ++ " regninger") locale


{-| The name of an approval step.
-}
step : Locale -> Int -> String
step locale n =
    if n == 2 then
        stepSecond locale

    else
        stepFirst locale


{-| What the page says after a step of the bill, by the status it ended in.
-}
stepDone : Locale -> Bill -> String
stepDone locale after =
    case after.status of
        "approved" ->
            if after.entryId == Nothing then
                t "The bill is approved." "Regningen er godkjent." locale

            else
                t "The bill is approved and posted." "Regningen er godkjent og bokført." locale

        "submitted" ->
            if List.any (\s -> List.any (\seat -> seat.decision == "approved") s.seats) after.steps then
                t "Your approval is recorded. The bill waits for the next step." "Godkjenningen din er registrert. Regningen venter på neste trinn." locale

            else
                t "The bill is sent for approval." "Regningen er sendt til godkjenning." locale

        "rejected" ->
            t "The bill is rejected. The person who entered it is told why." "Regningen er avvist. Den som registrerte den, får vite hvorfor." locale

        "void" ->
            t "The bill is void." "Regningen er annullert." locale

        _ ->
            t "The bill is updated." "Regningen er oppdatert." locale


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "draft" ->
            t "Draft" "Utkast" locale

        "submitted" ->
            t "Awaiting approval" "Venter på godkjenning" locale

        "approved" ->
            t "Approved" "Godkjent" locale

        "paid" ->
            t "Paid" "Betalt" locale

        "rejected" ->
            t "Rejected" "Avvist" locale

        "void" ->
            t "Void" "Annullert" locale

        other ->
            other


line : Locale -> String
line locale =
    Locale.pick locale { nb = "Linje", en = "Line" }
