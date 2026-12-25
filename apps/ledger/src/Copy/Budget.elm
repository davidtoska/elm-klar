module Copy.Budget exposing
    ( accountLabel
    , budget
    , budgetIntro
    , budgetSaved
    , cellProblem
    , colBudget
    , compareBudget
    , compareBudgetNeedsMonths
    , conflict
    , copyLast
    , costs
    , emptyBody
    , emptyCell
    , emptyTitle
    , fillActuals
    , income
    , lineProblem
    , notAmount
    , over
    , problems
    , readOnlyNote
    , reload
    , result
    , save
    , under
    , varianceText
    , yearLabel
    )

{-| The texts of the budget screen and of the budget comparison in the profit and loss (S24b).
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb locale =
    Locale.pick locale { nb = nb, en = en }


budget : Locale -> String
budget =
    t "Budget" "Budsjett"


budgetIntro : Locale -> String
budgetIntro =
    t "Income and costs per account and quarter. The year is the four quarters added; each quarter is spread over its months in the profit and loss." "Inntekter og kostnader per konto og kvartal. Året er de fire kvartalene lagt sammen; hvert kvartal fordeles på månedene i resultatregnskapet."


yearLabel : Locale -> String
yearLabel =
    t "Fiscal year" "Regnskapsår"


accountLabel : Locale -> String
accountLabel =
    t "Account" "Konto"


income : Locale -> String
income =
    t "Income" "Inntekter"


costs : Locale -> String
costs =
    t "Costs" "Kostnader"


result : Locale -> String
result =
    t "Result" "Resultat"


fillActuals : Locale -> String
fillActuals =
    t "Fill from last year's actuals" "Fyll fra fjorårets regnskap"


copyLast : Locale -> String
copyLast =
    t "Copy last year's budget" "Kopier fjorårets budsjett"


save : Locale -> String
save =
    t "Save budget" "Lagre budsjett"


budgetSaved : Locale -> String
budgetSaved =
    t "Budget saved." "Budsjettet er lagret."


emptyTitle : Locale -> Int -> String
emptyTitle locale year =
    t ("No budget for " ++ String.fromInt year ++ " yet") ("Ingen budsjett for " ++ String.fromInt year ++ " ennå") locale


emptyBody : Locale -> String
emptyBody =
    t "Start from last year's actuals or from last year's budget; you can change every amount before saving." "Start fra fjorårets regnskap eller fjorårets budsjett; du kan endre alle beløp før du lagrer."


readOnlyNote : Locale -> String
readOnlyNote =
    t "You can read the budget; saving it needs the right to manage accounts." "Du kan lese budsjettet; å lagre det krever rett til å administrere kontoer."


problems : Locale -> String
problems =
    t "The server refused these lines" "Serveren avviste disse linjene"


lineProblem : Locale -> Int -> String -> String -> String
lineProblem locale number code message =
    t ("Line " ++ String.fromInt number ++ " (" ++ code ++ "): " ++ message) ("Linje " ++ String.fromInt number ++ " (" ++ code ++ "): " ++ message) locale


{-| "3100 Sales of services, Q3: Must be an amount"; a line with no account is named by its sheet and number.
-}
cellProblem : Locale -> { sheet : String, line : Int, account : String, quarter : String } -> String -> String
cellProblem locale cell message =
    (if cell.account == "" then
        t (cell.sheet ++ ", line " ++ String.fromInt cell.line) (cell.sheet ++ ", linje " ++ String.fromInt cell.line) locale

     else
        cell.account
    )
        ++ ", "
        ++ cell.quarter
        ++ ": "
        ++ message


emptyCell : Locale -> String
emptyCell =
    t "Enter an amount" "Skriv inn et beløp"


notAmount : Locale -> String -> String
notAmount locale text =
    t ("\"" ++ text ++ "\" is not an amount.") ("\"" ++ text ++ "\" er ikke et beløp.") locale


conflict : Locale -> String
conflict =
    t "Someone else saved this budget while you were editing. Reload to see their version; your changes are not saved." "Noen andre lagret dette budsjettet mens du redigerte. Last inn på nytt for å se deres versjon; endringene dine er ikke lagret."


reload : Locale -> String
reload =
    t "Reload" "Last inn på nytt"



-- THE COMPARISON IN THE PROFIT AND LOSS


compareBudget : Locale -> String
compareBudget =
    t "Budget" "Budsjett"


compareBudgetNeedsMonths : Locale -> String
compareBudgetNeedsMonths =
    t "The budget is compared for whole months only: choose a range from the first to the last day of a month." "Budsjettet sammenlignes bare for hele måneder: velg en periode fra første til siste dag i en måned."


colBudget : Locale -> String
colBudget =
    t "Budget" "Budsjett"


over : Locale -> String
over =
    t "over" "over"


under : Locale -> String
under =
    t "under" "under"


{-| The variance in percent with its word: never colour alone.
-}
varianceText : Locale -> Int -> String -> String
varianceText locale direction percent =
    if direction > 0 then
        percent ++ " " ++ over locale

    else if direction < 0 then
        percent ++ " " ++ under locale

    else
        percent
