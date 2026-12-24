module Copy.BankRules exposing
    ( account
    , accountField
    , active
    , amountField
    , applied
    , apply
    , autoApply
    , autoApplyHint
    , autoBadge
    , conditions
    , conditionsHint
    , conditionsMissing
    , conflict
    , counterpartyField
    , createFromLine
    , delete
    , deleteMessage
    , deleteTitle
    , direction
    , directionAny
    , directionIn
    , directionOut
    , editRule
    , hits
    , inactiveBadge
    , intro
    , lastHit
    , memo
    , memoHint
    , name
    , neverHit
    , newRule
    , none
    , noneApplied
    , orderFailed
    , orderHelp
    , postsRule
    , refused
    , rulesLink
    , sameAgain
    , target
    , textField
    , title
    , vatCode
    )

{-| The texts of the bank rules (S28).
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb locale =
    Locale.pick locale { nb = nb, en = en }


title : Locale -> String
title =
    t "Bank rules" "Bankregler"


rulesLink : Locale -> String
rulesLink =
    title


intro : Locale -> String
intro =
    t "What a bank line looks like, and the account it is posted to. The first rule that fits decides." "Hva en banklinje ser ut som, og kontoen den føres på. Den første regelen som passer, bestemmer."


orderHelp : Locale -> String
orderHelp =
    t "Rules are tried from the top. Payments that match an invoice or a bill always come first." "Reglene prøves ovenfra. Betalinger som passer til en faktura eller en regning, går alltid foran."


none : Locale -> String
none =
    t "No bank rules yet" "Ingen bankregler ennå"


newRule : Locale -> String
newRule =
    t "New rule" "Ny regel"


editRule : Locale -> String
editRule =
    t "Edit rule" "Rediger regel"


name : Locale -> String
name =
    t "Name" "Navn"


direction : Locale -> String
direction =
    t "Money" "Penger"


directionIn : Locale -> String
directionIn =
    t "In" "Inn"


directionOut : Locale -> String
directionOut =
    t "Out" "Ut"


directionAny : Locale -> String
directionAny =
    t "Both" "Begge"


conditions : Locale -> String
conditions =
    t "The line has" "Linjen har"


conditionsHint : Locale -> String
conditionsHint =
    t "Upper and lower case and accents do not matter. Amounts are in kroner, without the sign." "Store og små bokstaver og aksenter har ingen betydning. Beløp er i kroner, uten fortegn."


conditionsMissing : Locale -> String
conditionsMissing =
    t "Add at least one condition" "Legg til minst én betingelse"


textField : Locale -> String
textField =
    t "Text" "Tekst"


counterpartyField : Locale -> String
counterpartyField =
    t "Counterparty" "Motpart"


amountField : Locale -> String
amountField =
    t "Amount" "Beløp"


accountField : Locale -> String
accountField =
    t "Bank account" "Bankkonto"


account : Locale -> String
account =
    t "Post to account" "Før på konto"


vatCode : Locale -> String
vatCode =
    t "VAT code" "Mva-kode"


memo : Locale -> String
memo =
    t "Text on the entry" "Tekst på bilaget"


memoHint : Locale -> String
memoHint =
    t "{text} is the text of the line and {counterparty} its counterparty. Empty means the text of the line." "{text} er teksten på linjen og {counterparty} motparten. Tomt betyr teksten på linjen."


active : Locale -> String
active =
    t "Active" "Aktiv"


autoApply : Locale -> String
autoApply =
    t "Post by itself when a statement is imported" "Før av seg selv når en kontoutskrift importeres"


autoApplyHint : Locale -> String
autoApplyHint =
    t "Lines the rule cannot post stay open. Otherwise the rule only suggests." "Linjer regelen ikke kan føre, blir stående åpne. Ellers foreslår regelen bare."


autoBadge : Locale -> String
autoBadge =
    t "At import" "Ved import"


inactiveBadge : Locale -> String
inactiveBadge =
    t "Not in use" "Ikke i bruk"


target : Locale -> String -> String -> String
target locale code vat =
    if String.isEmpty vat then
        code

    else
        code ++ ", " ++ t "VAT code " "mva-kode " locale ++ vat


hits : Locale -> Int -> String
hits locale n =
    if n == 1 then
        t "1 line" "1 linje" locale

    else
        String.fromInt n ++ t " lines" " linjer" locale


lastHit : Locale -> String -> String
lastHit locale day =
    t "last " "sist " locale ++ day


neverHit : Locale -> String
neverHit =
    t "Not used yet" "Ikke brukt ennå"


apply : Locale -> String
apply =
    t "Apply to open lines" "Bruk på åpne linjer"


applied : Locale -> Int -> String -> String
applied locale count sum =
    if count == 1 then
        t "1 line posted, " "1 linje ført, " locale ++ sum

    else
        String.fromInt count ++ t " lines posted, " " linjer ført, " locale ++ sum


noneApplied : Locale -> String
noneApplied =
    t "No open line fits a rule" "Ingen åpen linje passer til en regel"


refused : Locale -> Int -> String
refused locale n =
    if n == 0 then
        ""

    else if n == 1 then
        t "1 line could not be posted and stays open." "1 linje kunne ikke føres og står fortsatt åpen." locale

    else
        String.fromInt n ++ t " lines could not be posted and stay open." " linjer kunne ikke føres og står fortsatt åpne." locale


conflict : Locale -> String
conflict =
    t "Someone else changed this rule" "Noen andre har endret denne regelen"


delete : Locale -> String
delete =
    t "Delete" "Slett"


deleteTitle : Locale -> String -> String
deleteTitle locale rule =
    t "Delete the rule " "Slette regelen " locale ++ rule ++ "?"


deleteMessage : Locale -> String
deleteMessage =
    t "What it has posted stays as it is." "Det den har ført, blir stående."


orderFailed : Locale -> String
orderFailed =
    t "The change was not saved" "Endringen ble ikke lagret"


sameAgain : Locale -> String
sameAgain =
    t "Lines like this one again?" "Kommer slike linjer igjen?"


createFromLine : Locale -> String
createFromLine =
    t "Create rule from this" "Lag regel av denne"


postsRule : Locale -> String -> String
postsRule locale rule =
    t "From the bank rule " "Fra bankregelen " locale ++ rule
