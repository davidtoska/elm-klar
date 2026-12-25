module Copy.ReconcileParts exposing
    ( account
    , addRow
    , advanceNote
    , amount
    , badgeTransfer
    , cancel
    , chooseAccount
    , create
    , createTitle
    , differenceText
    , find
    , findHint
    , findNone
    , findTitle
    , foreignNote
    , memo
    , noRows
    , otherLine
    , postsTransfer
    , removeRow
    , search
    , searchFailed
    , settle
    , settleAdvance
    , shortcutCreate
    , shortcutFind
    , shortcutSplit
    , split
    , splitHelp
    , splitTitle
    , target
    , transferNote
    , vat
    )

{-| The texts of the create, split and find dialogs of the reconciliation workbench (S16).
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


create : Locale -> String
create locale =
    pick locale "Opprett bilag" "Create entry"


split : Locale -> String
split locale =
    pick locale "Del opp" "Split"


find : Locale -> String
find locale =
    pick locale "Finn faktura" "Find invoice"


createTitle : Locale -> String
createTitle locale =
    pick locale "Opprett bilag for banklinjen" "Create an entry for the bank line"


splitTitle : Locale -> String
splitTitle locale =
    pick locale "Del opp banklinjen" "Split the bank line"


findTitle : Locale -> String
findTitle locale =
    pick locale "Finn en faktura som linjen betaler" "Find an invoice this line pays"


splitHelp : Locale -> String
splitHelp locale =
    pick locale
        "Hver rad er et beløp og enten et kontonummer (fire siffer) eller et fakturanummer. Radene må summere til banklinjen. Resten av en overbetaling kan gå til konto 2900 (forskudd fra kunde)."
        "Each row is an amount and either an account code (four digits) or an invoice number. The rows have to add up to the bank line. The rest of an overpayment can go to account 2900 (customer advances)."


account : Locale -> String
account locale =
    pick locale "Konto" "Account"


chooseAccount : Locale -> String
chooseAccount locale =
    pick locale "Velg konto" "Choose an account"


vat : Locale -> String
vat locale =
    pick locale "Mva-kode" "VAT code"


memo : Locale -> String
memo locale =
    pick locale "Tekst" "Memo"


amount : Locale -> String
amount locale =
    pick locale "Beløp" "Amount"


target : Locale -> String
target locale =
    pick locale "Konto eller fakturanr." "Account or invoice no."


addRow : Locale -> String
addRow locale =
    pick locale "Legg til rad" "Add row"


removeRow : Locale -> String
removeRow locale =
    pick locale "Fjern raden" "Remove row"


noRows : Locale -> String
noRows locale =
    pick locale "Fyll ut minst én rad." "Fill in at least one row."


differenceText : Locale -> Maybe String -> String
differenceText locale left =
    case left of
        Nothing ->
            pick locale "Radene summerer til banklinjen." "The rows add up to the line."

        Just rest ->
            pick locale ("Differanse mot banklinjen: " ++ rest) ("Difference from the bank line: " ++ rest)


cancel : Locale -> String
cancel locale =
    pick locale "Avbryt" "Cancel"


search : Locale -> String
search locale =
    pick locale "Søk" "Search"


findHint : Locale -> String
findHint locale =
    pick locale "Fakturanummer, kundenavn eller beløp." "Invoice number, customer name or an amount."


findNone : Locale -> String
findNone locale =
    pick locale "Ingen åpne fakturaer passer." "No open invoice fits."


settle : Locale -> String
settle locale =
    pick locale "Betal denne" "Settle this one"


advanceNote : Locale -> String -> String
advanceNote locale rest =
    pick locale ("Resten, " ++ rest ++ ", bokføres som forskudd fra kunde (2900).") ("The rest, " ++ rest ++ ", is posted as a customer advance (2900).")


badgeTransfer : Locale -> String
badgeTransfer locale =
    pick locale "Overføring" "Transfer"


transferNote : Locale -> String -> String -> String -> String
transferNote locale account_ date text =
    pick locale ("Motpost: " ++ account_ ++ ", " ++ date ++ " - " ++ text) ("Opposite line: " ++ account_ ++ ", " ++ date ++ " - " ++ text)


postsTransfer : Locale -> String
postsTransfer locale =
    pick locale "Bokfører én overføring mellom bankkontoene og avstemmer begge linjene." "Posts one transfer between the bank accounts and reconciles both lines."


otherLine : Locale -> String
otherLine locale =
    pick locale "Overføring" "Transfer"


foreignNote : Locale -> String -> String
foreignNote locale rate =
    pick locale ("Utenlandsk faktura betalt i NOK. Implisitt kurs " ++ rate ++ "; forskjellen bokføres som valutagevinst eller -tap.") ("Foreign-currency invoice paid in NOK. Implied rate " ++ rate ++ "; the difference is posted as an exchange gain or loss.")


shortcutCreate : Locale -> String
shortcutCreate locale =
    pick locale "Opprett bilag" "Create an entry"


shortcutSplit : Locale -> String
shortcutSplit locale =
    pick locale "Del opp linjen" "Split the line"


shortcutFind : Locale -> String
shortcutFind locale =
    pick locale "Finn faktura" "Find an invoice"


settleAdvance : Locale -> String
settleAdvance locale =
    pick locale "Betal fakturaen, resten som forskudd" "Settle the invoice, keep the rest as an advance"


searchFailed : Locale -> String
searchFailed locale =
    pick locale "Søket feilet. Prøv igjen." "The search failed. Try again."
