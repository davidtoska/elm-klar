module Copy.Invoices exposing
    ( bankAccount
    , bankAccountName
    , bulkAll
    , bulkClose
    , bulkConfirm
    , bulkCount
    , bulkIssue
    , bulkResultTitle
    , bulkRow
    , bulkTitle
    , copyToDraft
    , diagramLabel
    , edit
    , eventCredit
    , eventIssue
    , eventPay
    , issueConsequences
    , reasonAlreadyIssued
    , reasonIssueFirst
    , reasonNotPayable
    , reasonNotYours
    , tileDrafts
    , tileInvoices
    , tileIssued
    , tileOutstanding
    , tileOverdue
    )

{-| Texts of the invoice list's tiles and bulk issue, the actions of the invoice page with the reason
each one is unavailable, the status diagram and the issue confirmation.
-}

import Klar.Locale as Locale exposing (Locale)


tileOutstanding : Locale -> String
tileOutstanding locale =
    Locale.pick locale { nb = "Utestående", en = "Outstanding" }


tileOverdue : Locale -> String
tileOverdue locale =
    Locale.pick locale { nb = "Forfalt", en = "Overdue" }


tileDrafts : Locale -> String
tileDrafts locale =
    Locale.pick locale { nb = "Utkast", en = "Drafts" }


tileIssued : Locale -> String
tileIssued locale =
    Locale.pick locale { nb = "Utstedt denne måneden", en = "Issued this month" }


tileInvoices : Locale -> Int -> String
tileInvoices locale n =
    Locale.pick locale
        { nb =
            if n == 1 then
                "1 faktura"

            else
                String.fromInt n ++ " fakturaer"
        , en =
            if n == 1 then
                "1 invoice"

            else
                String.fromInt n ++ " invoices"
        }


bulkIssue : Locale -> String
bulkIssue locale =
    Locale.pick locale { nb = "Utsted utkast", en = "Issue drafts" }


bulkTitle : Locale -> Int -> String
bulkTitle locale n =
    Locale.pick locale
        { nb = "Utsted " ++ String.fromInt n ++ " utkast?"
        , en =
            if n == 1 then
                "Issue 1 draft?"

            else
                "Issue " ++ String.fromInt n ++ " drafts?"
        }


bulkAll : Locale -> String
bulkAll locale =
    Locale.pick locale { nb = "Utsted alle utkast som passer med listen?", en = "Issue every draft that matches the list?" }


bulkCount : Locale -> Maybe Int -> String
bulkCount locale count =
    let
        chosen =
            case count of
                Just n ->
                    Locale.pick locale { nb = " " ++ String.fromInt n ++ " valgt.", en = " " ++ String.fromInt n ++ " chosen." }

                Nothing ->
                    ""
    in
    Locale.pick locale
        { nb = "Hver faktura får neste nummer i rekken og bokføres." ++ chosen ++ " Det som ikke er et utkast, eller ligger i en stengt periode, hoppes over og meldes."
        , en = "Each invoice gets the next number in the series and is posted." ++ chosen ++ " Anything that is not a draft, or lies in a closed period, is skipped and reported."
        }


bulkConfirm : Locale -> String
bulkConfirm locale =
    Locale.pick locale { nb = "Utsted nå", en = "Issue now" }


bulkClose : Locale -> String
bulkClose locale =
    Locale.pick locale { nb = "Lukk", en = "Dismiss" }


bulkResultTitle : Locale -> Int -> Int -> String
bulkResultTitle locale issued refused =
    Locale.pick locale
        { nb = String.fromInt issued ++ " utstedt, " ++ String.fromInt refused ++ " hoppet over"
        , en = String.fromInt issued ++ " issued, " ++ String.fromInt refused ++ " skipped"
        }


bulkRow : Locale -> Int -> String -> String
bulkRow locale id message =
    Locale.pick locale { nb = "Faktura " ++ String.fromInt id ++ ": " ++ message, en = "Invoice " ++ String.fromInt id ++ ": " ++ message }


reasonAlreadyIssued : Locale -> String
reasonAlreadyIssued locale =
    Locale.pick locale { nb = "Fakturaen er allerede utstedt.", en = "The invoice is already issued." }


reasonIssueFirst : Locale -> String
reasonIssueFirst locale =
    Locale.pick locale { nb = "Utstedes først: et utkast har verken nummer eller KID.", en = "Issue it first: a draft has no number or KID yet." }


reasonNotYours : Locale -> String
reasonNotYours locale =
    Locale.pick locale { nb = "En selger endrer, sletter og utsteder bare sine egne utkast.", en = "A sales user edits, deletes and issues only their own drafts." }


reasonNotPayable : Locale -> String
reasonNotPayable locale =
    Locale.pick locale { nb = "Bare en utstedt faktura med utestående beløp kan ta imot betaling.", en = "Only an issued invoice with an outstanding amount can take a payment." }


reasonCreditPaid : Locale -> String
reasonCreditPaid locale =
    Locale.pick locale { nb = "En faktura med betalinger kan ikke krediteres i sin helhet.", en = "An invoice with payments cannot be credited in full." }


reasonAlreadyCredited : Locale -> String
reasonAlreadyCredited locale =
    Locale.pick locale { nb = "Bare en utstedt faktura kan krediteres.", en = "Only an issued invoice can be credited." }


eventIssue : Locale -> String
eventIssue locale =
    Locale.pick locale { nb = "Utsted", en = "Issue" }


eventPay : Locale -> String
eventPay locale =
    Locale.pick locale { nb = "Betal", en = "Pay" }


eventCredit : Locale -> String
eventCredit locale =
    Locale.pick locale { nb = "Krediter", en = "Credit" }


diagramLabel : Locale -> String
diagramLabel locale =
    Locale.pick locale { nb = "Livsløpet til fakturaen", en = "Life cycle of the invoice" }


bankAccount : Locale -> String
bankAccount locale =
    Locale.pick locale { nb = "Bankkonto", en = "Bank account" }


{-| The name of a bank account in the chart, in the language of the person.
-}
bankAccountName : Locale -> String -> String -> String -> String
bankAccountName locale code name nameNb =
    code ++ " " ++ Locale.pick locale { nb = nameNb, en = name }


{-| What the posting of an issue does, line by line, for the confirmation.
-}
issueConsequences : Locale -> { gross : String, net : String, vat : String } -> List String
issueConsequences locale amounts =
    [ Locale.pick locale { nb = "Debet 1500 Kundefordringer " ++ amounts.gross, en = "Debit 1500 Accounts receivable " ++ amounts.gross }
    , Locale.pick locale { nb = "Kredit salgsinntekt " ++ amounts.net, en = "Credit sales revenue " ++ amounts.net }
    , Locale.pick locale { nb = "Kredit utgående mva " ++ amounts.vat, en = "Credit output VAT " ++ amounts.vat }
    , Locale.pick locale { nb = "Nummer og KID tildeles når du utsteder.", en = "The number and the KID are assigned when you issue." }
    ]


edit : Locale -> String
edit locale =
    Locale.pick locale { nb = "Rediger", en = "Edit" }


copyToDraft : Locale -> String
copyToDraft locale =
    Locale.pick locale { nb = "Kopier til nytt utkast", en = "Copy to new draft" }
