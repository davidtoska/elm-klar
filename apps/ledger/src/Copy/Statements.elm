module Copy.Statements exposing
    ( assetsWord
    , atLabel
    , balanceSheet
    , balanceSheetIntro
    , balanced
    , checkEquation
    , colAccount
    , colAmount
    , colChange
    , colChangePercent
    , colClosing
    , colComparison
    , colCredit
    , colDebit
    , colName
    , colOpening
    , compareLabel
    , compareLastMonth
    , compareLastYear
    , compareNone
    , comparePrevious
    , equityWord
    , exportCsv
    , liabilitiesWord
    , navReports
    , noPostings
    , notBalanced
    , printNow
    , printWord
    , profitLoss
    , profitLossIntro
    , rangeLabel
    , resultYear
    , retainedPrior
    , section
    , statTotal
    , subtotalGross
    , subtotalOperating
    , subtotalResult
    , tableLabel
    , trialBalance
    , trialBalanceIntro
    )

{-| The texts of the three statements (S19).
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb locale =
    Locale.pick locale { nb = nb, en = en }


navReports : Locale -> String
navReports =
    t "Reports" "Rapporter"


trialBalance : Locale -> String
trialBalance =
    t "Trial balance" "Saldobalanse"


profitLoss : Locale -> String
profitLoss =
    t "Profit and loss" "Resultatregnskap"


balanceSheet : Locale -> String
balanceSheet =
    t "Balance sheet" "Balanse"


trialBalanceIntro : Locale -> String
trialBalanceIntro =
    t "Every account with its opening balance, the movement of the range and its closing balance. Click an amount to see the postings behind it." "Hver konto med inngående saldo, bevegelsen i perioden og utgående saldo. Klikk på et beløp for å se bilagslinjene bak."


profitLossIntro : Locale -> String
profitLossIntro =
    t "Revenue and costs by section for the range, against the comparison you choose. Click an amount to see the postings behind it." "Inntekter og kostnader per gruppe for perioden, mot sammenligningen du velger. Klikk på et beløp for å se bilagslinjene bak."


balanceSheetIntro : Locale -> String
balanceSheetIntro =
    t "Assets, liabilities and equity at a date. Equity holds two computed lines. Click an amount to see the postings behind it." "Eiendeler, gjeld og egenkapital på en dato. Egenkapitalen har to beregnede linjer. Klikk på et beløp for å se bilagslinjene bak."


colAccount : Locale -> String
colAccount =
    t "Account" "Konto"


colName : Locale -> String
colName =
    t "Name" "Navn"


colOpening : Locale -> String
colOpening =
    t "Opening" "Inngående"


colDebit : Locale -> String
colDebit =
    t "Debit" "Debet"


colCredit : Locale -> String
colCredit =
    t "Credit" "Kredit"


colClosing : Locale -> String
colClosing =
    t "Closing" "Utgående"


colAmount : Locale -> String
colAmount =
    t "Amount" "Beløp"


colComparison : Locale -> String
colComparison =
    t "Comparison" "Sammenligning"


colChange : Locale -> String
colChange =
    t "Change" "Endring"


colChangePercent : Locale -> String
colChangePercent =
    t "Change %" "Endring %"


balanced : Locale -> String
balanced =
    t "Balanced" "I balanse"


notBalanced : Locale -> String -> String
notBalanced locale difference =
    Locale.pick locale { nb = "Ikke i balanse: differanse " ++ difference, en = "Out of balance: difference " ++ difference }


noPostings : Locale -> String
noPostings =
    t "No postings in this period" "Ingen posteringer i denne perioden"


rangeLabel : Locale -> String
rangeLabel =
    t "Period" "Periode"


atLabel : Locale -> String
atLabel =
    t "At date" "Per dato"


compareLabel : Locale -> String
compareLabel =
    t "Compare with" "Sammenlign med"


compareNone : Locale -> String
compareNone =
    t "Nothing" "Ingenting"


comparePrevious : Locale -> String
comparePrevious =
    t "Previous period" "Forrige periode"


compareLastYear : Locale -> String
compareLastYear =
    t "Same period last year" "Samme periode i fjor"


compareLastMonth : Locale -> String
compareLastMonth =
    t "Last month end" "Forrige månedsslutt"


exportCsv : Locale -> String
exportCsv =
    t "Export CSV" "Eksporter CSV"


printWord : Locale -> String
printWord =
    t "Print" "Skriv ut"


printNow : Locale -> String
printNow =
    t "Print this page" "Skriv ut denne siden"


tableLabel : Locale -> String -> String
tableLabel locale name =
    Locale.pick locale { nb = name ++ ", tabell", en = name ++ ", table" }


section : Locale -> String -> String
section locale key =
    case key of
        "revenue" ->
            t "Revenue" "Inntekter" locale

        "goods" ->
            t "Cost of goods" "Varekostnad" locale

        "payroll" ->
            t "Payroll" "Lønnskostnad" locale

        "other" ->
            t "Other operating costs" "Andre driftskostnader" locale

        "financial" ->
            t "Financial items" "Finansposter" locale

        "asset" ->
            assetsWord locale

        "liability" ->
            liabilitiesWord locale

        "equity" ->
            equityWord locale

        _ ->
            key


assetsWord : Locale -> String
assetsWord =
    t "Assets" "Eiendeler"


liabilitiesWord : Locale -> String
liabilitiesWord =
    t "Liabilities" "Gjeld"


equityWord : Locale -> String
equityWord =
    t "Equity" "Egenkapital"


retainedPrior : Locale -> String
retainedPrior =
    t "Retained earnings, prior years" "Opptjent egenkapital, tidligere år"


resultYear : Locale -> String
resultYear =
    t "Result this year" "Årsresultat hittil"


checkEquation : Locale -> String
checkEquation =
    t "Assets = equity + liabilities" "Eiendeler = egenkapital + gjeld"


statTotal : Locale -> String -> String
statTotal locale name =
    Locale.pick locale { nb = name, en = name }


subtotalGross : Locale -> String
subtotalGross =
    t "Gross profit" "Bruttofortjeneste"


subtotalOperating : Locale -> String
subtotalOperating =
    t "Operating result" "Driftsresultat"


subtotalResult : Locale -> String
subtotalResult =
    t "Result" "Resultat"
