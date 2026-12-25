module Copy.Invoice exposing
    ( actionIssue
    , amount
    , auditTrail
    , bankAccount
    , basis
    , billTo
    , cancelIssue
    , confirmIssueBody
    , confirmIssueButton
    , confirmIssueTitle
    , createdBy
    , creditNoteDoc
    , creditNoteOf
    , creditOf
    , creditedBy
    , currency
    , customer
    , customerNumber
    , date
    , description
    , details
    , due
    , dueDate
    , exportZeroRated
    , foretaksregisteret
    , gross
    , iban
    , invoiceDate
    , invoiceDoc
    , invoiceNumber
    , issueDate
    , issueFailed
    , journalEntry
    , kid
    , kindName
    , lines
    , loading
    , net
    , noLines
    , noPayments
    , note
    , openEntry
    , orgNr
    , originalInvoice
    , outstanding
    , overdue
    , paid
    , paymentSaved
    , paymentTerms
    , payments
    , print
    , printLoadFailed
    , printNow
    , quantity
    , reason
    , registerPayment
    , saved
    , status
    , statusDiagram
    , statusName
    , total
    , unitPrice
    , vat
    , vatCode
    , vatRate
    , vatSummary
    )

{-| The texts of the invoice page and of the printed invoice. One function per text; the printed
invoice calls them with the customer's language, the page with the user's.
-}

import Klar.Locale as Locale exposing (Locale)


actionIssue : Locale -> String
actionIssue locale =
    Locale.pick locale { nb = "Utsted faktura", en = "Issue invoice" }


confirmIssueTitle : Locale -> String
confirmIssueTitle locale =
    Locale.pick locale { nb = "Utsted fakturaen?", en = "Issue the invoice?" }


confirmIssueBody : Locale -> String -> String
confirmIssueBody locale gross_ =
    Locale.pick locale
        { nb = "Fakturaen får neste nummer og en KID, og bokføres med " ++ gross_ ++ " på kundefordringer. Etter dette kan den ikke endres, bare krediteres."
        , en = "The invoice gets the next number and a KID and posts " ++ gross_ ++ " to receivables. After this it cannot be edited, only credited."
        }


confirmIssueButton : Locale -> String
confirmIssueButton locale =
    Locale.pick locale { nb = "Bokfør og utsted", en = "Post and issue" }


cancelIssue : Locale -> String
cancelIssue locale =
    Locale.pick locale { nb = "Avbryt", en = "Cancel" }


issueFailed : Locale -> String
issueFailed locale =
    Locale.pick locale { nb = "Fakturaen kunne ikke utstedes", en = "The invoice could not be issued" }


registerPayment : Locale -> String
registerPayment locale =
    Locale.pick locale { nb = "Registrer betaling", en = "Register payment" }


paymentSaved : Locale -> String
paymentSaved locale =
    Locale.pick locale { nb = "Betalingen er registrert.", en = "The payment is registered." }


saved : Locale -> String
saved locale =
    Locale.pick locale { nb = "Lagret.", en = "Saved." }


createCreditNote : Locale -> String
createCreditNote locale =
    Locale.pick locale { nb = "Lag kreditnota", en = "Create credit note" }


creditInFull : Locale -> String
creditInFull locale =
    Locale.pick locale { nb = "Krediter hele", en = "Credit in full" }


statusDiagram : Locale -> String
statusDiagram locale =
    Locale.pick locale { nb = "Livsløp", en = "Life cycle" }


creditHint : Locale -> String
creditHint locale =
    Locale.pick locale
        { nb = "En kreditnota reverserer hele fakturaen. Den kan bare lages før noe er betalt."
        , en = "A credit note reverses the whole invoice. It can only be made before anything is paid."
        }


details : Locale -> String
details locale =
    Locale.pick locale { nb = "Detaljer", en = "Details" }


lines : Locale -> String
lines locale =
    Locale.pick locale { nb = "Linjer", en = "Lines" }


payments : Locale -> String
payments locale =
    Locale.pick locale { nb = "Betalinger", en = "Payments" }


auditTrail : Locale -> String
auditTrail locale =
    Locale.pick locale { nb = "Endringslogg", en = "Audit trail" }


loading : Locale -> String
loading locale =
    Locale.pick locale { nb = "Laster", en = "Loading" }


noLines : Locale -> String
noLines locale =
    Locale.pick locale { nb = "Ingen linjer", en = "No lines" }


noPayments : Locale -> String
noPayments locale =
    Locale.pick locale { nb = "Ingen betalinger ennå", en = "No payments yet" }


description : Locale -> String
description locale =
    Locale.pick locale { nb = "Beskrivelse", en = "Description" }


quantity : Locale -> String
quantity locale =
    Locale.pick locale { nb = "Antall", en = "Quantity" }


unitPrice : Locale -> String
unitPrice locale =
    Locale.pick locale { nb = "Enhetspris", en = "Unit price" }


vatRate : Locale -> String
vatRate locale =
    Locale.pick locale { nb = "Mva-sats", en = "VAT rate" }


vatCode : Locale -> String
vatCode locale =
    Locale.pick locale { nb = "Mva-kode", en = "VAT code" }


net : Locale -> String
net locale =
    Locale.pick locale { nb = "Netto", en = "Net" }


vat : Locale -> String
vat locale =
    Locale.pick locale { nb = "Mva", en = "VAT" }


gross : Locale -> String
gross locale =
    Locale.pick locale { nb = "Brutto", en = "Gross" }


paid : Locale -> String
paid locale =
    Locale.pick locale { nb = "Betalt", en = "Paid" }


outstanding : Locale -> String
outstanding locale =
    Locale.pick locale { nb = "Utestående", en = "Outstanding" }


date : Locale -> String
date locale =
    Locale.pick locale { nb = "Dato", en = "Date" }


amount : Locale -> String
amount locale =
    Locale.pick locale { nb = "Beløp", en = "Amount" }


createdBy : Locale -> String
createdBy locale =
    Locale.pick locale { nb = "Opprettet av", en = "Created by" }


customer : Locale -> String
customer locale =
    Locale.pick locale { nb = "Kunde", en = "Customer" }


status : Locale -> String
status locale =
    Locale.pick locale { nb = "Status", en = "Status" }


issueDate : Locale -> String
issueDate locale =
    Locale.pick locale { nb = "Fakturadato", en = "Issue date" }


due : Locale -> String
due locale =
    Locale.pick locale { nb = "Forfall", en = "Due" }


currency : Locale -> String
currency locale =
    Locale.pick locale { nb = "Valuta", en = "Currency" }


note : Locale -> String
note locale =
    Locale.pick locale { nb = "Merknad", en = "Note" }


reason : Locale -> String
reason locale =
    Locale.pick locale { nb = "Begrunnelse", en = "Reason" }


kid : Locale -> String
kid locale =
    Locale.pick locale { nb = "KID", en = "KID (payment reference)" }


creditOf : Locale -> String
creditOf locale =
    Locale.pick locale { nb = "Krediterer", en = "Credit for" }


originalInvoice : Locale -> String
originalInvoice locale =
    Locale.pick locale { nb = "Opprinnelig faktura", en = "Original invoice" }


creditedBy : Locale -> String
creditedBy locale =
    Locale.pick locale { nb = "Kreditert av", en = "Credited by" }


creditNoteLink : Locale -> String
creditNoteLink locale =
    Locale.pick locale { nb = "Kreditnota", en = "Credit note" }


journalEntry : Locale -> String
journalEntry locale =
    Locale.pick locale { nb = "Bilag", en = "Journal entry" }


openEntry : Locale -> String
openEntry locale =
    Locale.pick locale { nb = "Åpne bilaget", en = "Open the entry" }


print : Locale -> String
print locale =
    Locale.pick locale { nb = "Skriv ut", en = "Print" }


overdue : Locale -> String
overdue locale =
    Locale.pick locale { nb = "Forfalt", en = "Overdue" }


{-| The name of a status or of the kind of document, as the badge and the print show it.
-}
statusName : Locale -> String -> String
statusName locale code =
    case code of
        "draft" ->
            Locale.pick locale { nb = "Kladd", en = "Draft" }

        "issued" ->
            Locale.pick locale { nb = "Utstedt", en = "Issued" }

        "paid" ->
            Locale.pick locale { nb = "Betalt", en = "Paid" }

        "credited" ->
            Locale.pick locale { nb = "Kreditert", en = "Credited" }

        "written_off" ->
            Locale.pick locale { nb = "Avskrevet", en = "Written off" }

        _ ->
            code


kindName : Locale -> String -> String
kindName locale kind =
    if kind == "credit_note" then
        Locale.pick locale { nb = "Kreditnota", en = "Credit note" }

    else
        Locale.pick locale { nb = "Faktura", en = "Invoice" }



-- THE PRINTED INVOICE


invoiceDoc : Locale -> String
invoiceDoc locale =
    Locale.pick locale { nb = "Faktura", en = "Invoice" }


creditNoteDoc : Locale -> String
creditNoteDoc locale =
    Locale.pick locale { nb = "Kreditnota", en = "Credit note" }


creditNoteOf : Locale -> String -> String
creditNoteOf locale number =
    Locale.pick locale { nb = "Kreditnota for faktura " ++ number, en = "Credit note for invoice " ++ number }


invoiceNumber : Locale -> String
invoiceNumber locale =
    Locale.pick locale { nb = "Fakturanummer", en = "Invoice number" }


customerNumber : Locale -> String
customerNumber locale =
    Locale.pick locale { nb = "Kundenummer", en = "Customer number" }


invoiceDate : Locale -> String
invoiceDate locale =
    Locale.pick locale { nb = "Fakturadato", en = "Invoice date" }


dueDate : Locale -> String
dueDate locale =
    Locale.pick locale { nb = "Forfallsdato", en = "Due date" }


{-| The terms of this invoice, from its own dates: the company's or the customer's usual terms may differ.
-}
paymentTerms : Locale -> Maybe Int -> String
paymentTerms locale days =
    case days of
        Just 0 ->
            Locale.pick locale { nb = "Forfaller samme dag. Oppgi KID ved betaling.", en = "Due the same day. Quote the KID when you pay." }

        Just 1 ->
            Locale.pick locale { nb = "Betalingsfrist 1 dag. Oppgi KID ved betaling.", en = "Payment terms 1 day. Quote the KID when you pay." }

        Just n ->
            Locale.pick locale
                { nb = "Betalingsfrist " ++ String.fromInt n ++ " dager. Oppgi KID ved betaling."
                , en = "Payment terms " ++ String.fromInt n ++ " days. Quote the KID when you pay."
                }

        Nothing ->
            Locale.pick locale { nb = "Oppgi KID ved betaling.", en = "Quote the KID when you pay." }


billTo : Locale -> String
billTo locale =
    Locale.pick locale { nb = "Fakturamottaker", en = "Bill to" }


bankAccount : Locale -> String
bankAccount locale =
    Locale.pick locale { nb = "Bankkonto", en = "Bank account" }


iban : Locale -> String
iban locale =
    Locale.pick locale { nb = "IBAN", en = "IBAN" }


basis : Locale -> String
basis locale =
    Locale.pick locale { nb = "Grunnlag", en = "Basis" }


vatSummary : Locale -> String
vatSummary locale =
    Locale.pick locale { nb = "Mva per sats", en = "VAT per rate" }


total : Locale -> String
total locale =
    Locale.pick locale { nb = "Totalt å betale", en = "Total to pay" }


exportZeroRated : Locale -> String
exportZeroRated locale =
    Locale.pick locale { nb = "Eksport, nullsats", en = "Export, zero-rated" }


foretaksregisteret : Locale -> String
foretaksregisteret locale =
    Locale.pick locale { nb = "Foretaksregisteret", en = "Register of Business Enterprises (Foretaksregisteret)" }


{-| "Org.nr. NO 923 456 783 MVA" for a company that is registered for VAT.
-}
orgNr : Locale -> String -> Bool -> String
orgNr locale number registered =
    let
        spaced =
            String.left 3 number ++ " " ++ String.slice 3 6 number ++ " " ++ String.dropLeft 6 number
    in
    Locale.pick locale { nb = "Org.nr. ", en = "Org.nr. " }
        ++ "NO "
        ++ spaced
        ++ (if registered then
                " MVA"

            else
                ""
           )


printNow : Locale -> String
printNow locale =
    Locale.pick locale { nb = "Skriv ut eller lagre som PDF", en = "Print or save as PDF" }


printLoadFailed : Locale -> String
printLoadFailed locale =
    Locale.pick locale { nb = "Fakturaen kunne ikke vises for utskrift", en = "The invoice could not be shown for printing" }
