module Copy.Lists exposing
    ( accountKind
    , accountsIntro
    , accountsLabel
    , amountIn
    , balance
    , clearFilters
    , code
    , country
    , createdBy
    , creditNote
    , credited
    , currency
    , customer
    , customersIntro
    , customersLabel
    , date
    , dateFrom
    , dateTo
    , draft
    , due
    , filterAll
    , filterKind
    , filterStatus
    , gross
    , header
    , invoiceKind
    , invoicesIntro
    , invoicesLabel
    , issueDate
    , issued
    , journalIntro
    , journalLabel
    , kind
    , lines
    , memo
    , name
    , number
    , outstanding
    , overdue
    , overdueOnly
    , paid
    , parent
    , postable
    , posted
    , reversed
    , search
    , status
    , total
    , yes
    )

{-| The texts of the four list screens: headings' intros, column titles, filters and statuses.
-}

import Klar.Locale as Locale exposing (Locale)


accountsIntro : Locale -> String
accountsIntro locale =
    Locale.pick locale { nb = "Kontoer med saldo i NOK. Overskrifter kan ikke føres på.", en = "Accounts with their balance in NOK. Header accounts cannot be posted to." }


journalIntro : Locale -> String
journalIntro locale =
    Locale.pick locale { nb = "Alle bilag, sortert og filtrert på tjeneren.", en = "Every journal entry, sorted and filtered on the server." }


customersIntro : Locale -> String
customersIntro locale =
    Locale.pick locale { nb = "Kunder med utestående beløp i kroner.", en = "Customers with the outstanding amount in kroner." }


invoicesIntro : Locale -> String
invoicesIntro locale =
    Locale.pick locale { nb = "Fakturaer og kreditnotaer.", en = "Invoices and credit notes." }


accountsLabel : Locale -> String
accountsLabel locale =
    Locale.pick locale { nb = "Kontoer", en = "Accounts" }


journalLabel : Locale -> String
journalLabel locale =
    Locale.pick locale { nb = "Bilag", en = "Journal entries" }


customersLabel : Locale -> String
customersLabel locale =
    Locale.pick locale { nb = "Kunder", en = "Customers" }


invoicesLabel : Locale -> String
invoicesLabel locale =
    Locale.pick locale { nb = "Fakturaer og kreditnotaer", en = "Invoices and credit notes" }


search : Locale -> String
search locale =
    Locale.pick locale { nb = "Søk i regnskapet", en = "Search the books" }


code : Locale -> String
code locale =
    Locale.pick locale { nb = "Kode", en = "Code" }


name : Locale -> String
name locale =
    Locale.pick locale { nb = "Navn", en = "Name" }


{-| The name of an account kind code (`asset`, `liability`, `equity`, `revenue`, anything else is an expense).
-}
accountKind : Locale -> String -> String
accountKind locale code_ =
    case code_ of
        "asset" ->
            Locale.pick locale { nb = "Eiendel", en = "Asset" }

        "liability" ->
            Locale.pick locale { nb = "Gjeld", en = "Liability" }

        "equity" ->
            Locale.pick locale { nb = "Egenkapital", en = "Equity" }

        "revenue" ->
            Locale.pick locale { nb = "Inntekt", en = "Revenue" }

        _ ->
            Locale.pick locale { nb = "Kostnad", en = "Expense" }


kind : Locale -> String
kind locale =
    Locale.pick locale { nb = "Type", en = "Kind" }


parent : Locale -> String
parent locale =
    Locale.pick locale { nb = "Overordnet", en = "Parent" }


postable : Locale -> String
postable locale =
    Locale.pick locale { nb = "Kan føres", en = "Postable" }


balance : Locale -> String
balance locale =
    Locale.pick locale { nb = "Saldo (NOK)", en = "Balance (NOK)" }


yes : Locale -> String
yes locale =
    Locale.pick locale { nb = "Ja", en = "Yes" }


header : Locale -> String
header locale =
    Locale.pick locale { nb = "Overskrift", en = "Header" }


number : Locale -> String
number locale =
    Locale.pick locale { nb = "Nummer", en = "Number" }


date : Locale -> String
date locale =
    Locale.pick locale { nb = "Dato", en = "Date" }


memo : Locale -> String
memo locale =
    Locale.pick locale { nb = "Tekst", en = "Memo" }


currency : Locale -> String
currency locale =
    Locale.pick locale { nb = "Valuta", en = "Currency" }


{-| The amount of one record in its own currency; `total` is a column in kroner.
-}
amountIn : Locale -> String -> String
amountIn locale unit =
    Locale.pick locale { nb = "Beløp (" ++ unit ++ ")", en = "Amount (" ++ unit ++ ")" }


total : Locale -> String
total locale =
    Locale.pick locale { nb = "Beløp (NOK)", en = "Amount (NOK)" }


lines : Locale -> String
lines locale =
    Locale.pick locale { nb = "Linjer", en = "Lines" }


status : Locale -> String
status locale =
    Locale.pick locale { nb = "Status", en = "Status" }


posted : Locale -> String
posted locale =
    Locale.pick locale { nb = "Ført", en = "Posted" }


reversed : Locale -> String
reversed locale =
    Locale.pick locale { nb = "Reversert", en = "Reversed" }


createdBy : Locale -> String
createdBy locale =
    Locale.pick locale { nb = "Ført av", en = "Posted by" }


country : Locale -> String
country locale =
    Locale.pick locale { nb = "Land", en = "Country" }


outstanding : Locale -> String
outstanding locale =
    Locale.pick locale { nb = "Utestående", en = "Outstanding" }


customer : Locale -> String
customer locale =
    Locale.pick locale { nb = "Kunde", en = "Customer" }


issueDate : Locale -> String
issueDate locale =
    Locale.pick locale { nb = "Fakturadato", en = "Issue date" }


due : Locale -> String
due locale =
    Locale.pick locale { nb = "Forfall", en = "Due" }


gross : Locale -> String
gross locale =
    Locale.pick locale { nb = "Brutto", en = "Gross" }


overdue : Locale -> String
overdue locale =
    Locale.pick locale { nb = "Forfalt", en = "Overdue" }


draft : Locale -> String
draft locale =
    Locale.pick locale { nb = "Kladd", en = "Draft" }


paid : Locale -> String
paid locale =
    Locale.pick locale { nb = "Betalt", en = "Paid" }


issued : Locale -> String
issued locale =
    Locale.pick locale { nb = "Utstedt", en = "Issued" }


credited : Locale -> String
credited locale =
    Locale.pick locale { nb = "Kreditert", en = "Credited" }


filterStatus : Locale -> String
filterStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


filterAll : Locale -> String
filterAll locale =
    Locale.pick locale { nb = "Alle", en = "All" }


filterKind : Locale -> String
filterKind locale =
    Locale.pick locale { nb = "Type", en = "Type" }


invoiceKind : Locale -> String
invoiceKind locale =
    Locale.pick locale { nb = "Faktura", en = "Invoice" }


creditNote : Locale -> String
creditNote locale =
    Locale.pick locale { nb = "Kreditnota", en = "Credit note" }


dateFrom : Locale -> String
dateFrom locale =
    Locale.pick locale { nb = "Fra dato", en = "From date" }


dateTo : Locale -> String
dateTo locale =
    Locale.pick locale { nb = "Til dato", en = "To date" }


overdueOnly : Locale -> String
overdueOnly locale =
    Locale.pick locale { nb = "Bare forfalte", en = "Overdue only" }


clearFilters : Locale -> String
clearFilters locale =
    Locale.pick locale { nb = "Nullstill filtre", en = "Clear filters" }
