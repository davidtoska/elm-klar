module Copy.Invoice exposing (..)

{-| The words of the invoice page and the matching queue (H20).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


matching : Locale -> String
matching locale =
    pick locale "Invoice matching" "Fakturaavstemming"


matchingIntro : Locale -> String
matchingIntro locale =
    pick locale "Supplier invoices compared with the purchase and what is received. A decision takes you to the next one." "Leverandørfakturaer sammenlignet med innkjøpet og det som er mottatt. En avgjørelse tar deg videre til neste."


queueLabel : Locale -> String
queueLabel locale =
    pick locale "Invoices to match" "Fakturaer som skal avstemmes"


queueEmpty : Locale -> String
queueEmpty locale =
    pick locale "Every supplier invoice is matched." "Alle leverandørfakturaer er avstemt."


chooseOne : Locale -> String
chooseOne locale =
    pick locale "Choose an invoice in the list." "Velg en faktura i listen."


openInvoice : Locale -> String
openInvoice locale =
    pick locale "Open the invoice" "Åpne fakturaen"


formOpen : Locale -> String
formOpen locale =
    pick locale "Finish or cancel the open form before you choose another invoice." "Fullfør eller avbryt det åpne skjemaet før du velger en annen faktura."


supplierIntro : Locale -> String
supplierIntro locale =
    pick locale "A supplier invoice, compared line by line with the purchase." "En leverandørfaktura, sammenlignet linje for linje med innkjøpet."


customerIntro : Locale -> String
customerIntro locale =
    pick locale "An invoice to a customer, with VAT and what is left to pay." "En faktura til en kunde, med mva. og det som gjenstår å betale."


facts : Locale -> String
facts locale =
    pick locale "Facts" "Fakta"


party : Locale -> Bool -> String
party locale supplier =
    if supplier then
        pick locale "Supplier" "Leverandør"

    else
        pick locale "Customer" "Kunde"


source : Locale -> Bool -> String
source locale supplier =
    if supplier then
        pick locale "Purchase" "Innkjøp"

    else
        pick locale "Order" "Ordre"


issued : Locale -> String
issued locale =
    pick locale "Invoice date" "Fakturadato"


due : Locale -> String
due locale =
    pick locale "Due" "Forfall"


overdue : Locale -> String
overdue locale =
    pick locale "Overdue" "Forfalt"


net : Locale -> String
net locale =
    pick locale "Net" "Netto"


vatAt : Locale -> Int -> String
vatAt locale rate =
    pick locale "VAT " "Mva. " ++ String.fromInt (rate // 100) ++ " %"


toPay : Locale -> String
toPay locale =
    pick locale "Total to pay" "Å betale"


paid : Locale -> String
paid locale =
    pick locale "Paid" "Betalt"


credited : Locale -> String
credited locale =
    pick locale "Credited" "Kreditert"


open : Locale -> String
open locale =
    pick locale "Open amount" "Åpent beløp"


lines : Locale -> String
lines locale =
    pick locale "Lines" "Linjer"


noLines : Locale -> String
noLines locale =
    pick locale "This invoice has no lines." "Fakturaen har ingen linjer."


settlements : Locale -> String
settlements locale =
    pick locale "Settlements and credit notes" "Oppgjør og kreditnotaer"


noSettlements : Locale -> String
noSettlements locale =
    pick locale "Nothing is paid or credited yet." "Ingenting er betalt eller kreditert ennå."


history : Locale -> String
history locale =
    pick locale "History" "Historikk"


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


site : Locale -> String
site locale =
    pick locale "Site" "Sted"


quantity : Locale -> String
quantity locale =
    pick locale "Quantity" "Antall"


price : Locale -> String
price locale =
    pick locale "Unit price" "Enhetspris"


discount : Locale -> String
discount locale =
    pick locale "Discount" "Rabatt"


vat : Locale -> String
vat locale =
    pick locale "VAT" "Mva."


amount : Locale -> String
amount locale =
    pick locale "Amount" "Beløp"


date : Locale -> String
date locale =
    pick locale "Date" "Dato"


ordered : Locale -> String
ordered locale =
    pick locale "Ordered" "Bestilt"


received : Locale -> String
received locale =
    pick locale "Received" "Mottatt"


before : Locale -> String
before locale =
    pick locale "Invoiced before" "Fakturert før"


thisInvoice : Locale -> String
thisInvoice locale =
    pick locale "This invoice" "Denne fakturaen"


orderPrice : Locale -> String
orderPrice locale =
    pick locale "Agreed price" "Avtalt pris"


invoicePrice : Locale -> String
invoicePrice locale =
    pick locale "Invoiced price" "Fakturert pris"


variance : Locale -> String
variance locale =
    pick locale "Variance" "Avvik"


remark : Locale -> String
remark locale =
    pick locale "Remark" "Merknad"


comparison : Locale -> String
comparison locale =
    pick locale "Purchase, receipts and invoice" "Innkjøp, varemottak og faktura"


purchaseColumn : Locale -> String
purchaseColumn locale =
    pick locale "Purchase" "Innkjøp"


receiptsColumn : Locale -> String
receiptsColumn locale =
    pick locale "Received" "Mottatt"


invoiceColumn : Locale -> String
invoiceColumn locale =
    pick locale "Invoice" "Faktura"


currency : Locale -> String
currency locale =
    pick locale "Currency" "Valuta"


goods : Locale -> String
goods locale =
    pick locale "Goods, net" "Varer, netto"


freight : Locale -> String
freight locale =
    pick locale "Freight" "Frakt"


reference : Locale -> String
reference locale =
    pick locale "Reference" "Referanse"


receipts : Locale -> Int -> String
receipts locale n =
    if n == 1 then
        pick locale "1 receipt" "1 varemottak"

    else
        String.fromInt n ++ pick locale " receipts" " varemottak"


agrees : Locale -> String
agrees locale =
    pick locale "The invoice agrees with the purchase and the receipts, inside the tolerances." "Fakturaen stemmer med innkjøpet og varemottakene, innenfor toleransene."


differs : Locale -> List String -> String
differs locale codes =
    pick locale "Does not agree: " "Stemmer ikke: " ++ String.join ", " (List.map (code locale) codes) ++ "."


tolerances : Locale -> String -> String -> String -> String
tolerances locale percent total freightLimit =
    pick locale "Tolerance: " "Toleranse: "
        ++ percent
        ++ pick locale " on a unit price, " " på en enhetspris, "
        ++ total
        ++ pick locale " on the invoice and " " på fakturaen og "
        ++ freightLimit
        ++ pick locale " for freight that was not ordered." " for frakt som ikke var bestilt."


waitsForManager : Locale -> String
waitsForManager locale =
    pick locale "Finance has asked a manager to accept this variance." "Økonomi har bedt en leder om å godta dette avviket."


accepted : Locale -> String -> String
accepted locale value =
    pick locale "An accepted variance of " "Et godtatt avvik på " ++ value ++ "."


code : Locale -> String -> String
code locale value =
    case value of
        "priceVariance" ->
            pick locale "price outside the tolerance" "pris utenfor toleransen"

        "quantityOverReceived" ->
            pick locale "more than received" "mer enn mottatt"

        "missingReceipt" ->
            pick locale "not received" "ikke mottatt"

        "unorderedCharge" ->
            pick locale "freight that was not ordered" "frakt som ikke var bestilt"

        "currencyMismatch" ->
            pick locale "another currency than the purchase" "en annen valuta enn innkjøpet"

        "duplicateReference" ->
            pick locale "a reference that is already registered" "en referanse som alt er registrert"

        "other" ->
            pick locale "another reason" "en annen grunn"

        _ ->
            value


varianceKind : Locale -> String -> String
varianceKind locale value =
    case value of
        "price" ->
            pick locale "Price" "Pris"

        "quantity" ->
            pick locale "Quantity" "Antall"

        "charge" ->
            pick locale "Freight" "Frakt"

        "currency" ->
            pick locale "Currency" "Valuta"

        _ ->
            ""


duplicate : Locale -> String
duplicate locale =
    pick locale "Duplicate" "Duplikat"


vatNote : Locale -> String
vatNote locale =
    pick locale "Supplier invoices are registered net. VAT is not part of the comparison." "Leverandørfakturaer registreres netto. Mva. er ikke med i sammenligningen."


supplierInvoice : Locale -> String
supplierInvoice locale =
    pick locale "Supplier invoice" "Leverandørfaktura"


freightLine : Locale -> String -> String -> String
freightLine locale invoiced agreed =
    pick locale "Freight on the invoice: " "Frakt på fakturaen: " ++ invoiced ++ pick locale ", in the purchase: " ", i innkjøpet: " ++ agreed ++ "."


{-| The demo's history keeps the settlement documents of the last 90 days.
-}
oldSettlements : Locale -> String
oldSettlements locale =
    pick locale "This invoice was settled more than 90 days ago. Its settlement documents are not kept here." "Fakturaen ble gjort opp for mer enn 90 dager siden. Oppgjørsbilagene ligger ikke her."


print : Locale -> String
print locale =
    pick locale "Print" "Skriv ut"


creditWaits : Locale -> String
creditWaits locale =
    pick locale "Credit note waits for approval" "Kreditnota venter på godkjenning"
