module Copy.JournalNew exposing
    ( accountControl
    , accountEmpty
    , accountHeader
    , accountInactive
    , accountName
    , accountUnknown
    , addLines
    , balanceOnLast
    , bothSides
    , chartFailed
    , copiedFrom
    , differBy
    , difference
    , enterAmounts
    , exampleHint
    , exampleLabel
    , fixProblems
    , goToCell
    , gridLabel
    , groupName
    , inBase
    , intro
    , lineNumber
    , loadingChart
    , needTwoLines
    , noAmount
    , notBalanced
    , openEntry
    , postAndNew
    , postEntry
    , postedEntry
    , problemsTitle
    , rateHint
    , removeLine
    , retry
    , shortcutAdd
    , shortcutPost
    , shortcutPostAndNew
    , tooLarge
    , totalCredit
    , totalDebit
    , unknownVat
    , vatPreview
    , vatPreviewEmpty
    , vatPreviewLine
    , vatPreviewNet
    , vatPreviewTax
    )

{-| The texts of the journal entry grid (screen 8).
-}

import Klar.Locale as Locale exposing (Locale)


pick : String -> String -> Locale -> String
pick nb en locale =
    Locale.pick locale { nb = nb, en = en }


intro : Locale -> String
intro =
    pick "Skriv linjene i rutenettet som i et regneark, eller lim dem inn. En linje med mva-kode skrives brutto." "Type the lines in the grid as in a spreadsheet, or paste them. A line with a VAT code is entered gross."


gridLabel : Locale -> String
gridLabel =
    pick "Linjer i bilaget" "Journal entry lines"


accountName : Locale -> String
accountName =
    pick "Kontonavn" "Account name"


groupName : Locale -> String
groupName =
    pick "Bilag" "Journal entry"


postEntry : Locale -> String
postEntry =
    pick "Bokfør bilag" "Post entry"


postAndNew : Locale -> String
postAndNew =
    pick "Bokfør og nytt" "Post and new"


addLines : Locale -> String
addLines =
    pick "Legg til linjer" "Add lines"


removeLine : Locale -> String
removeLine =
    pick "Fjern linje" "Remove line"


balanceOnLast : Locale -> String
balanceOnLast =
    pick "Balanser på siste linje" "Balance on last line"


exampleLabel : Locale -> String
exampleLabel =
    pick "Eksempel å lime inn" "Example to paste"


exampleHint : Locale -> String
exampleHint =
    pick "Kopier teksten, velg første celle i kontokolonnen og lim inn (Ctrl+V)." "Copy the text, select the first cell of the account column and paste (Ctrl+V)."


totalDebit : Locale -> String
totalDebit =
    pick "Sum debet" "Total debit"


totalCredit : Locale -> String
totalCredit =
    pick "Sum kredit" "Total credit"


difference : Locale -> String
difference =
    pick "Differanse" "Difference"


inBase : Locale -> String -> String
inBase locale label =
    label ++ " NOK"


lineNumber : Locale -> Int -> String
lineNumber locale n =
    pick ("Linje " ++ String.fromInt n) ("Line " ++ String.fromInt n) locale


goToCell : Locale -> String
goToCell =
    pick "Gå til cellen" "Go to the cell"


problemsTitle : Locale -> Int -> String
problemsTitle locale n =
    if n == 1 then
        pick "1 linje må rettes" "1 problem in the lines" locale

    else
        pick (String.fromInt n ++ " problemer i linjene") (String.fromInt n ++ " problems in the lines") locale


accountEmpty : Locale -> String
accountEmpty =
    pick "Skriv en kontokode." "Enter an account code."


accountUnknown : Locale -> String -> String
accountUnknown locale code =
    pick ("Ingen konto har koden " ++ code ++ ".") ("No account has the code " ++ code ++ ".") locale


accountHeader : Locale -> String -> String
accountHeader locale code =
    pick ("Konto " ++ code ++ " er en overskriftskonto; velg en konto det kan bokføres på.") ("Account " ++ code ++ " is a header account; choose one that can be posted to.") locale


accountInactive : Locale -> String -> String
accountInactive locale code =
    pick ("Konto " ++ code ++ " er inaktiv.") ("Account " ++ code ++ " is inactive.") locale


accountControl : Locale -> String -> String
accountControl locale code =
    pick ("Konto " ++ code ++ " bokføres av fakturaer og leverandørbilag, ikke for hånd.") ("Account " ++ code ++ " is posted by invoices and bills, not by hand.") locale


bothSides : Locale -> String
bothSides =
    pick "Bruk enten debet eller kredit på en linje, ikke begge." "Use either debit or credit on one line, not both."


noAmount : Locale -> String
noAmount =
    pick "Skriv et beløp i debet eller kredit." "Enter an amount in debit or credit."


unknownVat : Locale -> String -> String
unknownVat locale code =
    pick ("Mva-koden " ++ code ++ " finnes ikke.") ("The VAT code " ++ code ++ " does not exist.") locale


loadingChart : Locale -> String
loadingChart =
    pick "Kontoplanen lastes." "The chart of accounts is loading."


chartFailed : Locale -> String
chartFailed =
    pick "Kontoplanen kunne ikke lastes." "The chart of accounts could not be loaded."


retry : Locale -> String
retry =
    pick "Prøv igjen" "Try again"


needTwoLines : Locale -> String
needTwoLines =
    pick "Et bilag trenger minst to linjer." "An entry needs at least two lines."


fixProblems : Locale -> String
fixProblems =
    pick "Rett problemene i linjene først." "Fix the problems in the lines first."


enterAmounts : Locale -> String
enterAmounts =
    pick "Skriv beløp i debet og kredit." "Enter amounts in debit and credit."


differBy : Locale -> String -> String
differBy locale amount =
    pick ("Debet og kredit avviker med " ++ amount ++ ".") ("Debit and credit differ by " ++ amount ++ ".") locale


notBalanced : Locale -> String
notBalanced =
    pick "Bilaget går ikke i balanse." "The entry does not balance."


tooLarge : Locale -> String
tooLarge =
    pick "Beløpet er for stort." "Amount too large."


rateHint : Locale -> String -> String
rateHint locale code =
    pick ("NOK per 1 " ++ code ++ ", hentet fra kurstabellen for datoen") ("NOK per 1 " ++ code ++ ", taken from the rate table for the date") locale


vatPreview : Locale -> String
vatPreview =
    pick "Mva-linjer serveren bokfører" "VAT lines the server will post"


vatPreviewEmpty : Locale -> String
vatPreviewEmpty =
    pick "Ingen linje har mva-kode ennå." "No line has a VAT code yet."


vatPreviewLine : Locale -> Int -> String -> String
vatPreviewLine locale n what =
    lineNumber locale n ++ ": " ++ what


vatPreviewNet : Locale -> String
vatPreviewNet =
    pick "netto" "net"


vatPreviewTax : Locale -> String
vatPreviewTax =
    pick "mva" "VAT"


postedEntry : Locale -> String -> String
postedEntry locale number =
    pick ("Bilag " ++ number ++ " er bokført. Du kan skrive neste.") ("Entry " ++ number ++ " is posted. Type the next one.") locale


openEntry : Locale -> String
openEntry =
    pick "Åpne bilaget" "Open the entry"


copiedFrom : Locale -> String -> String
copiedFrom locale number =
    pick ("Kopiert fra bilag " ++ number ++ ". Sjekk datoen og linjene før du bokfører.") ("Copied from entry " ++ number ++ ". Check the date and the lines before you post.") locale


shortcutPost : Locale -> String
shortcutPost =
    pick "Bokfør bilaget" "Post the entry"


shortcutPostAndNew : Locale -> String
shortcutPostAndNew =
    pick "Bokfør og start nytt bilag på samme dato" "Post and start a new entry on the same date"


shortcutAdd : Locale -> String
shortcutAdd =
    pick "Legg til fire linjer" "Add four lines"
