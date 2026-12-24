module Copy.Credits exposing
    ( account
    , advance
    , advanceKind
    , advanceTitle
    , after
    , amount
    , atMost
    , back
    , before
    , chooseOne
    , compare
    , create
    , created
    , credit
    , creditNet
    , creditVat
    , credited
    , creditedQuantity
    , date
    , fees
    , gross
    , hasAdvance
    , kind
    , line
    , lines
    , linesIntro
    , loss
    , maximum
    , next
    , notCreditable
    , notNegative
    , notOpen
    , nothingLeft
    , outstanding
    , outstandingAfter
    , owed
    , owedAfter
    , paid
    , payment
    , quantity
    , reason
    , reasonHint
    , refund
    , refundKind
    , refundTitle
    , remaining
    , stepLines
    , stepReason
    , stepReview
    , title
    , toInvoice
    , writeOff
    , writeOffIntro
    , writeOffTitle
    , writtenOff
    )

{-| The words of credit notes by line, money paid back, advances and write-offs (S30).
-}

import Klar.Locale as Locale exposing (Locale)


credit : Locale -> String
credit locale =
    Locale.pick locale { nb = "Krediter", en = "Credit" }


title : Locale -> String
title locale =
    Locale.pick locale { nb = "Ny kreditnota", en = "New credit note" }


stepLines : Locale -> String
stepLines locale =
    Locale.pick locale { nb = "Linjer", en = "Lines" }


stepReason : Locale -> String
stepReason locale =
    Locale.pick locale { nb = "Grunn", en = "Reason" }


stepReview : Locale -> String
stepReview locale =
    Locale.pick locale { nb = "Se over", en = "Review" }


linesIntro : Locale -> String
linesIntro locale =
    Locale.pick locale { nb = "Velg hvor mange enheter av hver linje som skal krediteres. En linje med 0 blir ikke med.", en = "Choose how many units of each line to take back. A line at 0 is left out." }


quantity : Locale -> String
quantity locale =
    Locale.pick locale { nb = "Antall å kreditere", en = "Quantity to credit" }


lines : Locale -> String
lines locale =
    Locale.pick locale { nb = "Linjer", en = "Lines" }


line : Locale -> String
line locale =
    Locale.pick locale { nb = "Linje", en = "Line" }


chooseOne : Locale -> String
chooseOne locale =
    Locale.pick locale { nb = "Krediter minst én enhet.", en = "Credit at least one unit." }


notNegative : Locale -> String
notNegative locale =
    Locale.pick locale { nb = "Skriv 0 eller mer.", en = "Enter 0 or more." }


date : Locale -> String
date locale =
    Locale.pick locale { nb = "Dato", en = "Date" }


reason : Locale -> String
reason locale =
    Locale.pick locale { nb = "Begrunnelse", en = "Reason" }


reasonHint : Locale -> String
reasonHint locale =
    Locale.pick locale { nb = "Skrives på kreditnotaen.", en = "Printed on the credit note." }


back : Locale -> String
back locale =
    Locale.pick locale { nb = "Tilbake", en = "Back" }


next : Locale -> String
next locale =
    Locale.pick locale { nb = "Neste", en = "Next" }


create : Locale -> String
create locale =
    Locale.pick locale { nb = "Lag kreditnota", en = "Create credit note" }


created : Locale -> String
created locale =
    Locale.pick locale { nb = "Kreditnotaen er bokført.", en = "The credit note is posted." }


nothingLeft : Locale -> String
nothingLeft locale =
    Locale.pick locale { nb = "Det er ingenting igjen å kreditere på fakturaen.", en = "There is nothing left to credit on this invoice." }


toInvoice : Locale -> String
toInvoice locale =
    Locale.pick locale { nb = "Tilbake til fakturaen", en = "Back to the invoice" }


compare : Locale -> String
compare locale =
    Locale.pick locale { nb = "Fakturaen før og etter kreditnotaen", en = "The invoice before and after the credit note" }


before : Locale -> String
before locale =
    Locale.pick locale { nb = "Før", en = "Before" }


after : Locale -> String
after locale =
    Locale.pick locale { nb = "Etter", en = "After" }


gross : Locale -> String
gross locale =
    Locale.pick locale { nb = "Fakturabeløp", en = "Invoice total" }


credited : Locale -> String
credited locale =
    Locale.pick locale { nb = "Kreditert", en = "Credited" }


paid : Locale -> String
paid locale =
    Locale.pick locale { nb = "Betalt", en = "Paid" }


fees : Locale -> String
fees locale =
    Locale.pick locale { nb = "Purregebyr", en = "Reminder fees" }


outstanding : Locale -> String
outstanding locale =
    Locale.pick locale { nb = "Utestående", en = "Outstanding" }


creditNet : Locale -> String
creditNet locale =
    Locale.pick locale { nb = "Kreditnota netto", en = "Credit note net" }


creditVat : Locale -> String
creditVat locale =
    Locale.pick locale { nb = "Kreditnota MVA", en = "Credit note VAT" }


creditedQuantity : Locale -> String
creditedQuantity locale =
    Locale.pick locale { nb = "Kreditert", en = "Credited" }


refund : Locale -> String
refund locale =
    Locale.pick locale { nb = "Betal tilbake", en = "Pay back" }


refundTitle : Locale -> String
refundTitle locale =
    Locale.pick locale { nb = "Betal penger tilbake til kunden", en = "Pay money back to the customer" }


advance : Locale -> String
advance locale =
    Locale.pick locale { nb = "Bruk forskuddet", en = "Use the advance" }


advanceTitle : Locale -> String
advanceTitle locale =
    Locale.pick locale { nb = "Betal med forskuddet", en = "Pay with the advance" }


writeOff : Locale -> String
writeOff locale =
    Locale.pick locale { nb = "Avskriv", en = "Write off" }


writeOffTitle : Locale -> String
writeOffTitle locale =
    Locale.pick locale { nb = "Avskriv fakturaen", en = "Write off the invoice" }


writeOffIntro : Locale -> String
writeOffIntro locale =
    Locale.pick locale { nb = "Det utestående føres som tap på krav, og avgiften i det tilbakeføres fra utgående MVA. Purregebyr har ikke avgift. Dette kan ikke angres.", en = "What is owed goes to bad debts, and the VAT in it is taken back from output VAT. Reminder fees have no VAT. This cannot be undone." }


amount : Locale -> String
amount locale =
    Locale.pick locale { nb = "Beløp", en = "Amount" }


account : Locale -> String
account locale =
    Locale.pick locale { nb = "Bankkonto", en = "Bank account" }


kind : Locale -> String
kind locale =
    Locale.pick locale { nb = "Type", en = "Type" }


payment : Locale -> String
payment locale =
    Locale.pick locale { nb = "Betaling", en = "Payment" }


refundKind : Locale -> String
refundKind locale =
    Locale.pick locale { nb = "Tilbakebetalt", en = "Paid back" }


advanceKind : Locale -> String
advanceKind locale =
    Locale.pick locale { nb = "Forskudd brukt", en = "Advance used" }


notCreditable : Locale -> String
notCreditable locale =
    Locale.pick locale { nb = "Bare en utstedt faktura med noe igjen kan krediteres.", en = "Only an issued invoice with something left to credit can be credited." }


notOpen : Locale -> String
notOpen locale =
    Locale.pick locale { nb = "Bare en åpen faktura kan avskrives.", en = "Only an open invoice can be written off." }


loss : Locale -> String
loss locale =
    Locale.pick locale { nb = "Tap", en = "Loss" }


outstandingAfter : Locale -> String
outstandingAfter locale =
    Locale.pick locale { nb = "Utestående etterpå", en = "Outstanding afterwards" }


writtenOff : Locale -> String
writtenOff locale =
    Locale.pick locale { nb = "Avskrevet", en = "Written off" }


remaining : Locale -> Int -> Int -> String
remaining locale left all =
    Locale.pick locale { nb = String.fromInt left ++ " av " ++ String.fromInt all ++ " gjenstår", en = String.fromInt left ++ " of " ++ String.fromInt all ++ " remaining" }


atMost : Locale -> Int -> String
atMost locale left =
    Locale.pick locale
        { nb = "Høyst " ++ String.fromInt left ++ " gjenstår på linjen."
        , en =
            "At most "
                ++ String.fromInt left
                ++ (if left == 1 then
                        " remains on this line."

                    else
                        " remain on this line."
                   )
        }


maximum : Locale -> String -> String
maximum locale money =
    Locale.pick locale { nb = "Høyst " ++ money, en = "At most " ++ money }


owed : Locale -> String -> String
owed locale money =
    Locale.pick locale { nb = "Kunden har " ++ money ++ " til gode på denne fakturaen.", en = "The customer is owed " ++ money ++ " on this invoice." }


owedAfter : Locale -> String -> String
owedAfter locale money =
    Locale.pick locale { nb = "Kunden får " ++ money ++ " til gode. Betal det tilbake fra fakturaen etterpå.", en = "The customer will be owed " ++ money ++ ". Pay it back from the invoice afterwards." }


hasAdvance : Locale -> String -> String
hasAdvance locale money =
    Locale.pick locale { nb = "Kunden har betalt " ++ money ++ " på forskudd.", en = "The customer has paid " ++ money ++ " in advance." }
