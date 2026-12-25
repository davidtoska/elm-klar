module Copy.PaymentRuns exposing
    ( amount
    , balance
    , bankName
    , billCount
    , bills
    , cancelRun
    , cancelText
    , cannotCancel
    , create
    , created
    , createdBy
    , download
    , inRun
    , intro
    , itemState
    , keepRun
    , left
    , noAccount
    , noRuns
    , nothing
    , nothingText
    , payDate
    , payFrom
    , run
    , runs
    , scheduled
    , state
    , title
    , toAccount
    , tooMuch
    , total
    , waitingBills
    , waitingText
    )

{-| The words of the payment runs (S36).
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb locale =
    Locale.pick locale { nb = nb, en = en }


title : Locale -> String
title =
    t "Pay bills" "Betal regninger"


run : Locale -> String
run =
    t "Payment run" "Betalingskjøring"


runs : Locale -> String
runs =
    t "Payment runs" "Betalingskjøringer"


intro : Locale -> String
intro =
    t "Choose approved bills, pick a day and an account, and give the file to the bank. Nothing is posted until the payment is on the bank statement." "Velg godkjente regninger, dag og konto, og gi filen til banken. Ingenting bokføres før betalingen står på kontoutskriften."


waitingBills : Locale -> String
waitingBills =
    t "Bills to pay" "Regninger å betale"


nothing : Locale -> String
nothing =
    t "No bills wait for payment" "Ingen regninger venter på betaling"


nothingText : Locale -> String
nothingText =
    t "Approved bills that are in no payment run are listed here." "Godkjente regninger som ikke er i en betalingskjøring, vises her."


noRuns : Locale -> String
noRuns =
    t "No payment runs yet" "Ingen betalingskjøringer ennå"


create : Locale -> String
create =
    t "Create payment run" "Opprett betalingskjøring"


toAccount : Locale -> String
toAccount =
    t "To account" "Til konto"


noAccount : Locale -> String
noAccount =
    t "No account number" "Mangler kontonummer"


payFrom : Locale -> String
payFrom =
    t "Pay from" "Betal fra"


balance : Locale -> String
balance =
    t "Balance" "Saldo"


scheduled : Locale -> String
scheduled =
    t "In earlier runs" "I tidligere kjøringer"


bills : Locale -> String
bills =
    t "Bills" "Regninger"


createdBy : Locale -> String
createdBy =
    t "Created by" "Opprettet av"


download : Locale -> String
download =
    t "Bank file (CSV)" "Bankfil (CSV)"


cancelRun : Locale -> String
cancelRun =
    t "Cancel run" "Annuller kjøringen"


cancelText : Locale -> String
cancelText =
    t "The bills can then be put in a new run. If the bank already has the file, stop the payments there too." "Regningene kan da legges i en ny kjøring. Hvis banken alt har filen, må betalingene stoppes der også."


keepRun : Locale -> String
keepRun =
    t "Keep the run" "Behold kjøringen"


cannotCancel : Locale -> String
cannotCancel =
    t "A run with a paid bill cannot be cancelled." "En kjøring med en betalt regning kan ikke annulleres."


tooMuch : Locale -> String
tooMuch =
    t "The account does not cover this run and the earlier ones." "Kontoen dekker ikke denne kjøringen og de tidligere."


waitingText : Locale -> String
waitingText =
    t "The bills are paid when the bank statement is imported and each line is matched. The match is suggested for you." "Regningene blir betalt når kontoutskriften er importert og hver linje er koblet. Koblingen foreslås for deg."


payDate : Locale -> String
payDate =
    t "Payment date" "Betalingsdato"


amount : Locale -> String
amount =
    t "Amount" "Beløp"


total : Locale -> String
total =
    t "Total" "Sum"


created : Locale -> String
created =
    t "Payment run created" "Betalingskjøringen er opprettet"


billCount : Locale -> Int -> String
billCount locale n =
    Locale.pick locale
        (if n == 1 then
            { nb = "1 regning", en = "1 bill" }

         else
            { nb = String.fromInt n ++ " regninger", en = String.fromInt n ++ " bills" }
        )


{-| The state of a run, with how far it is while the bank is at work.
-}
state : Locale -> String -> Int -> Int -> String
state locale code paid all =
    case code of
        "paid" ->
            Locale.pick locale { nb = "Betalt", en = "Paid" }

        "cancelled" ->
            Locale.pick locale { nb = "Annullert", en = "Cancelled" }

        _ ->
            if paid == 0 then
                Locale.pick locale { nb = "Venter på banken", en = "Waiting for the bank" }

            else
                Locale.pick locale { nb = String.fromInt paid ++ " av " ++ String.fromInt all ++ " betalt", en = String.fromInt paid ++ " of " ++ String.fromInt all ++ " paid" }


itemState : Locale -> String -> String
itemState locale code =
    case code of
        "paid" ->
            Locale.pick locale { nb = "Betalt", en = "Paid" }

        "out" ->
            Locale.pick locale { nb = "Tatt ut", en = "Removed" }

        "gone" ->
            Locale.pick locale { nb = "Tilbakeført", en = "Reversed" }

        _ ->
            Locale.pick locale { nb = "Venter", en = "Waiting" }


inRun : Locale -> String -> String -> String
inRun locale number date =
    Locale.pick locale { nb = number ++ ", betales " ++ date, en = number ++ ", to be paid on " ++ date }


bankName : Locale -> { a | bankName : String, bankNameNb : String } -> String
bankName locale r =
    Locale.pick locale { nb = r.bankNameNb, en = r.bankName }


left : Locale -> String -> String -> String
left locale balanceText scheduledText =
    Locale.pick locale { nb = "Saldo " ++ balanceText ++ ", i tidligere kjøringer " ++ scheduledText, en = "Balance " ++ balanceText ++ ", in earlier runs " ++ scheduledText }
