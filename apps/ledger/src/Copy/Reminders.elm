module Copy.Reminders exposing
    ( aged
    , agedIntro
    , allLevels
    , alreadyPaid
    , amount
    , asOf
    , at
    , balance
    , bucket
    , by
    , cancelBody
    , cancelReminder
    , cancelTitle
    , cancelled
    , close
    , confirm
    , confirmBody
    , confirmTitle
    , credited
    , customer
    , date
    , daysLate
    , differs
    , document
    , due
    , empty
    , fee
    , feeEach
    , fees
    , hold
    , holdIntro
    , holdText
    , holdTitle
    , holdUntil
    , inNok
    , intro
    , keep
    , lastReminder
    , letterText
    , level
    , levelName
    , levelShort
    , never
    , newDueDate
    , nextLevel
    , noOpenItems
    , none
    , notSent
    , nothingOwed
    , onHold
    , openItem
    , originalAmount
    , payables
    , pickedNote
    , printLetter
    , printStatement
    , reason
    , receivables
    , release
    , resultTitle
    , send
    , sentTitle
    , showAll
    , side
    , skipped
    , statement
    , supplier
    , ties
    , title
    , toPay
    , total
    )

{-| The words of the reminders, the holds, the aged balances and the two letters (S29).
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb locale =
    Locale.pick locale { nb = nb, en = en }


title : Locale -> String
title =
    t "Reminders" "Purringer"


intro : Locale -> String
intro =
    t "Invoices at least 14 days late that can be reminded now. At most one reminder every 14 days, and three in all; an invoice on hold is left out." "Fakturaer som er minst 14 dager forfalt og kan purres nå. Høyst én purring hver 14. dag, og tre til sammen; en faktura på vent er utelatt."


notSent : Locale -> String
notSent =
    t "This application sends no e-mail. A run writes the reminders and posts the fees; print the letters afterwards and send them yourself." "Programmet sender ikke e-post. En kjøring lager purringene og bokfører gebyrene; skriv ut brevene etterpå og send dem selv."


nextLevel : Locale -> String
nextLevel =
    t "Next reminder" "Neste purring"


allLevels : Locale -> String
allLevels =
    t "All" "Alle"


lastReminder : Locale -> String
lastReminder =
    t "Last reminder" "Siste purring"


daysLate : Locale -> String
daysLate =
    t "Days late" "Dager forfalt"


never : Locale -> String
never =
    t "None" "Ingen"


feeEach : Locale -> String
feeEach =
    t "Fee per reminder" "Gebyr per purring"


send : Locale -> String
send =
    t "Send reminders" "Send purringer"


pickedNote : Locale -> String
pickedNote =
    t "Showing the invoices you picked. Those that cannot be reminded now are left out." "Viser fakturaene du valgte. De som ikke kan purres nå, er utelatt."


showAll : Locale -> String
showAll =
    t "Show all" "Vis alle"


empty : Locale -> String
empty =
    t "No invoice can be reminded now" "Ingen faktura kan purres nå"


confirm : Locale -> String
confirm =
    t "Send" "Send"


resultTitle : Locale -> String
resultTitle =
    t "Letters to print" "Brev til utskrift"


printLetter : Locale -> String
printLetter =
    t "Print letter" "Skriv ut brev"


level : Locale -> String
level =
    t "Reminder" "Purring"


date : Locale -> String
date =
    t "Date" "Dato"


newDueDate : Locale -> String
newDueDate =
    t "New due date" "Ny forfallsdato"


fee : Locale -> String
fee =
    t "Fee" "Gebyr"


fees : Locale -> String
fees =
    t "Reminder fees" "Purregebyr"


by : Locale -> String
by =
    t "By" "Av"


cancelled : Locale -> String
cancelled =
    t "Cancelled" "Annullert"


cancelReminder : Locale -> String
cancelReminder =
    t "Cancel reminder" "Annuller purring"


cancelTitle : Locale -> String
cancelTitle =
    t "Cancel the latest reminder?" "Annullere den siste purringen?"


cancelBody : Locale -> String
cancelBody =
    t "The fee is reversed today and the invoice goes one level down. The letter stays in the history, marked as cancelled." "Gebyret tilbakeføres i dag, og fakturaen går ett nivå ned. Brevet blir liggende i historikken, merket som annullert."


keep : Locale -> String
keep =
    t "Keep it" "Behold den"


none : Locale -> String
none =
    t "No reminders have been sent" "Ingen purringer er sendt"


hold : Locale -> String
hold =
    t "Hold reminders" "Sett på vent"


release : Locale -> String
release =
    t "Release the hold" "Opphev venting"


holdTitle : Locale -> String
holdTitle =
    t "Hold the reminders of this invoice" "Hold tilbake purringer på fakturaen"


holdIntro : Locale -> String
holdIntro =
    t "A held invoice is left out of every reminder run up to and including the date." "En faktura på vent er utelatt fra alle purrekjøringer til og med datoen."


holdUntil : Locale -> String
holdUntil =
    t "Hold until" "På vent til"


reason : Locale -> String
reason =
    t "Reason" "Årsak"


onHold : Locale -> String
onHold =
    t "On hold" "På vent"


aged : Locale -> String
aged =
    t "Aged balances" "Aldersfordelt saldo"


agedIntro : Locale -> String
agedIntro =
    t "What is owed by age at a date, per customer or supplier. Click an amount to see the documents behind it." "Hva som er utestående etter alder på en dato, per kunde eller leverandør. Klikk på et beløp for å se dokumentene bak."


side : Locale -> String
side =
    t "Side" "Side"


receivables : Locale -> String
receivables =
    t "Receivables" "Kundefordringer"


payables : Locale -> String
payables =
    t "Payables" "Leverandørgjeld"


close : Locale -> String
close =
    t "Close" "Lukk"


printStatement : Locale -> String
printStatement =
    t "Print statement" "Skriv ut kontoutskrift"


at : Locale -> String
at =
    t "At" "Per dato"


customer : Locale -> String
customer =
    t "Customer" "Kunde"


supplier : Locale -> String
supplier =
    t "Supplier" "Leverandør"


total : Locale -> String
total =
    t "Total" "Sum"


nothingOwed : Locale -> String
nothingOwed =
    t "Nothing was owed on this date" "Ingenting var utestående på denne datoen"


document : Locale -> String
document =
    t "Document" "Dokument"


due : Locale -> String
due =
    t "Due date" "Forfallsdato"


amount : Locale -> String
amount =
    t "Amount" "Beløp"


statement : Locale -> String
statement =
    t "Statement of account" "Kontoutskrift"


toPay : Locale -> String
toPay =
    t "To pay now" "Å betale nå"


originalAmount : Locale -> String
originalAmount =
    t "Invoice amount" "Fakturabeløp"


alreadyPaid : Locale -> String
alreadyPaid =
    t "Paid" "Betalt"


credited : Locale -> String
credited =
    t "Credited" "Kreditert"


balance : Locale -> String
balance =
    t "Balance" "Saldo"


openItem : Locale -> String
openItem =
    t "Outstanding" "Utestående"


inNok : Locale -> String
inNok =
    t "In NOK" "I NOK"


noOpenItems : Locale -> String
noOpenItems =
    t "There are no open items." "Det er ingen åpne poster."


bucket : Locale -> Int -> String
bucket locale n =
    case n of
        0 ->
            t "Not due" "Ikke forfalt" locale

        1 ->
            t "1-30 days" "1-30 dager" locale

        2 ->
            t "31-60 days" "31-60 dager" locale

        3 ->
            t "61-90 days" "61-90 dager" locale

        4 ->
            t "Over 90 days" "Over 90 dager" locale

        _ ->
            total locale


{-| The name of a reminder, on the screen and on the letter: the third is the notice before collection.
-}
levelName : Locale -> Int -> String
levelName locale level_ =
    case level_ of
        1 ->
            t "First reminder" "Første purring" locale

        2 ->
            t "Second reminder" "Andre purring" locale

        _ ->
            t "Notice before collection" "Inkassovarsel" locale


levelShort : Locale -> Int -> String
levelShort locale level_ =
    case level_ of
        1 ->
            t "First" "Første" locale

        2 ->
            t "Second" "Andre" locale

        _ ->
            t "Notice" "Varsel" locale


letterText : Locale -> Int -> String -> String
letterText locale level_ day =
    case level_ of
        1 ->
            t ("We cannot see that the invoice below is paid. Please pay by " ++ day ++ ". If you have paid already, please disregard this letter.")
                ("Vi kan ikke se at fakturaen under er betalt. Vi ber deg betale innen " ++ day ++ ". Har du allerede betalt, kan du se bort fra brevet.")
                locale

        2 ->
            t ("The invoice below is still not paid, and we have reminded you before. Please pay by " ++ day ++ ".")
                ("Fakturaen under er fortsatt ikke betalt, og vi har purret før. Vi ber deg betale innen " ++ day ++ ".")
                locale

        _ ->
            t ("The invoice below is not paid in spite of our reminders. If it is not paid by " ++ day ++ ", the claim is sent to collection without further notice, and more costs are added.")
                ("Fakturaen under er ikke betalt til tross for våre purringer. Blir den ikke betalt innen " ++ day ++ ", sendes kravet til inkasso uten nytt varsel, og flere kostnader kommer i tillegg.")
                locale


confirmTitle : Locale -> Int -> String
confirmTitle locale count =
    if count == 1 then
        t "Send 1 reminder?" "Sende 1 purring?" locale

    else
        t ("Send " ++ String.fromInt count ++ " reminders?") ("Sende " ++ String.fromInt count ++ " purringer?") locale


confirmBody : Locale -> String -> String
confirmBody locale fee_ =
    t ("Fees of " ++ fee_ ++ " in total are posted to receivables, and each invoice goes one level up.") ("Gebyrer på til sammen " ++ fee_ ++ " bokføres på kundefordringer, og hver faktura går ett nivå opp.") locale


sentTitle : Locale -> Int -> String -> String
sentTitle locale count fee_ =
    if count == 1 then
        t ("1 reminder is ready, with a fee of " ++ fee_) ("1 purring er klar, med gebyr på " ++ fee_) locale

    else
        t (String.fromInt count ++ " reminders are ready, with fees of " ++ fee_) (String.fromInt count ++ " purringer er klare, med gebyrer på " ++ fee_) locale


skipped : Locale -> Int -> String
skipped locale count =
    if count == 0 then
        ""

    else if count == 1 then
        t "1 could not be reminded any more and was left out." "1 kunne ikke purres lenger og ble utelatt." locale

    else
        t (String.fromInt count ++ " could not be reminded any more and were left out.") (String.fromInt count ++ " kunne ikke purres lenger og ble utelatt.") locale


holdText : Locale -> String -> String -> String
holdText locale day why =
    t ("On hold until " ++ day ++ ": " ++ why) ("På vent til " ++ day ++ ": " ++ why) locale


ties : Locale -> String -> String -> String
ties locale account amount_ =
    t ("The total equals account " ++ account ++ " on this date: " ++ amount_) ("Summen er lik konto " ++ account ++ " på denne datoen: " ++ amount_) locale


differs : Locale -> String -> String -> String
differs locale account amount_ =
    t ("The total does not equal account " ++ account ++ ", which is " ++ amount_) ("Summen er ikke lik konto " ++ account ++ ", som er " ++ amount_) locale


asOf : Locale -> String -> String
asOf locale day =
    t ("As of " ++ day) ("Per " ++ day) locale
