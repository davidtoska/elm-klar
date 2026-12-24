module Copy.Sourcing exposing (..)

{-| The texts of the suppliers and the requests for offers (H30).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


suppliers : Locale -> String
suppliers locale =
    pick locale "Suppliers" "Leverandører"


suppliersIntro : Locale -> String
suppliersIntro locale =
    pick locale "Who we buy from, how long they take and how often they are on time." "Hvem vi kjøper fra, hvor lang tid de bruker og hvor ofte de er i tide."


supplierList : Locale -> String
supplierList locale =
    pick locale "Supplier list" "Leverandørliste"


newSupplier : Locale -> String
newSupplier locale =
    pick locale "New supplier" "Ny leverandør"


editSupplier : Locale -> String
editSupplier locale =
    pick locale "Edit supplier" "Rediger leverandør"


searchSuppliers : Locale -> String
searchSuppliers locale =
    pick locale "Search name or number" "Søk etter navn eller nummer"


noSuppliers : Locale -> String
noSuppliers locale =
    pick locale "No suppliers match" "Ingen leverandører passer"


clearFilters : Locale -> String
clearFilters locale =
    pick locale "Clear filters" "Nullstill filtre"


number : Locale -> String
number locale =
    pick locale "Number" "Nummer"


name : Locale -> String
name locale =
    pick locale "Name" "Navn"


currency : Locale -> String
currency locale =
    pick locale "Currency" "Valuta"


anyCurrency : Locale -> String
anyCurrency locale =
    pick locale "All currencies" "Alle valutaer"


leadDays : Locale -> String
leadDays locale =
    pick locale "Lead time (days)" "Leveringstid (dager)"


onTime : Locale -> String
onTime locale =
    pick locale "On time, 12 months" "I tide, 12 måneder"


openPurchases : Locale -> String
openPurchases locale =
    pick locale "Open purchases" "Åpne innkjøp"


state : Locale -> String
state locale =
    pick locale "Status" "Status"


nothingDue : Locale -> String
nothingDue locale =
    pick locale "nothing due" "ingenting forfalt"


loadingSupplier : Locale -> String
loadingSupplier locale =
    pick locale "Supplier" "Leverandør"


supplierTabs : Locale -> String
supplierTabs locale =
    pick locale "About the supplier" "Om leverandøren"


overview : Locale -> String
overview locale =
    pick locale "Overview" "Oversikt"


prices : Locale -> String
prices locale =
    pick locale "Prices" "Priser"


purchases : Locale -> String
purchases locale =
    pick locale "Purchases" "Innkjøp"


offers : Locale -> String
offers locale =
    pick locale "Offers" "Tilbud"


history : Locale -> String
history locale =
    pick locale "History" "Historikk"


terms : Locale -> String
terms locale =
    pick locale "Terms and contact" "Vilkår og kontakt"


minOrder : Locale -> String
minOrder locale =
    pick locale "Minimum order" "Minste ordre"


contact : Locale -> String
contact locale =
    pick locale "Contact" "Kontakt"


email : Locale -> String
email locale =
    pick locale "Email" "E-post"


phone : Locale -> String
phone locale =
    pick locale "Phone" "Telefon"


preferredFor : Locale -> String
preferredFor locale =
    pick locale "Preferred supplier for" "Foretrukket leverandør for"


agreedLead : Locale -> String
agreedLead locale =
    pick locale "Agreed lead time" "Avtalt leveringstid"


measuredLead : Locale -> String
measuredLead locale =
    pick locale "Measured lead time" "Målt leveringstid"


notMeasured : Locale -> String
notMeasured locale =
    pick locale "No complete purchase in the last twelve months" "Ingen komplette innkjøp de siste tolv månedene"


onTimeChart : Locale -> String
onTimeChart locale =
    pick locale "Purchases on time, by the month they were due" "Innkjøp i tide, etter måneden de skulle komme"


onTimeNote : Locale -> String
onTimeNote locale =
    pick locale "Percent of the purchases due in the month that came complete by the promised day. A month with nothing due has no point." "Prosent av innkjøpene med frist i måneden som kom komplett innen lovet dag. En måned uten forfall har ikke noe punkt."


noOnTime : Locale -> String
noOnTime locale =
    pick locale "No purchases were due" "Ingen innkjøp hadde forfall"


share : Locale -> String
share locale =
    pick locale "On time" "I tide"


percent : Locale -> String
percent locale =
    pick locale "%" "%"


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


purchase : Locale -> String
purchase locale =
    pick locale "Purchase" "Innkjøp"


quantity : Locale -> String
quantity locale =
    pick locale "Quantity" "Antall"


unitPrice : Locale -> String
unitPrice locale =
    pick locale "Unit price" "Enhetspris"


ordered : Locale -> String
ordered locale =
    pick locale "Ordered" "Bestilt"


amount : Locale -> String
amount locale =
    pick locale "Amount" "Beløp"


date : Locale -> String
date locale =
    pick locale "Date" "Dato"


document : Locale -> String
document locale =
    pick locale "Document" "Dokument"


noPrices : Locale -> String
noPrices locale =
    pick locale "Nothing bought yet" "Ingenting kjøpt ennå"


noPurchases : Locale -> String
noPurchases locale =
    pick locale "No purchases" "Ingen innkjøp"


noOffers : Locale -> String
noOffers locale =
    pick locale "No offers yet" "Ingen tilbud ennå"


save : Locale -> String
save locale =
    pick locale "Save" "Lagre"


cancel : Locale -> String
cancel locale =
    pick locale "Cancel" "Avbryt"


saved : Locale -> String
saved locale =
    pick locale "Saved" "Lagret"


changedMeanwhile : Locale -> String
changedMeanwhile locale =
    pick locale "Somebody else changed this supplier" "En annen har endret denne leverandøren"


theirsKept : Locale -> String
theirsKept locale =
    pick locale "What you typed is kept. Choose what to use for each field that differs, then save again." "Det du skrev, er beholdt. Velg hva som skal gjelde for hvert felt som er ulikt, og lagre på nytt."


rfqs : Locale -> String
rfqs locale =
    pick locale "Requests for offers" "Tilbudsforespørsler"


rfqsIntro : Locale -> String
rfqsIntro locale =
    pick locale "Ask several suppliers for a price on one product, compare the answers and award one." "Spør flere leverandører om pris på ett produkt, sammenlign svarene og tildel ett."


rfqList : Locale -> String
rfqList locale =
    pick locale "Request list" "Liste over forespørsler"


newRfq : Locale -> String
newRfq locale =
    pick locale "New request" "Ny forespørsel"


searchRfqs : Locale -> String
searchRfqs locale =
    pick locale "Search product or number" "Søk etter produkt eller nummer"


noRfqs : Locale -> String
noRfqs locale =
    pick locale "No requests match" "Ingen forespørsler passer"


needBy : Locale -> String
needBy locale =
    pick locale "Needed by" "Trengs innen"


answerBy : Locale -> String
answerBy locale =
    pick locale "Answer by" "Svar innen"


answers : Locale -> String
answers locale =
    pick locale "Answers" "Svar"


anyState : Locale -> String
anyState locale =
    pick locale "All" "Alle"


deliverTo : Locale -> String
deliverTo locale =
    pick locale "Deliver to" "Leveres til"


invite : Locale -> String
invite locale =
    pick locale "Suppliers to invite" "Leverandører som inviteres"


inviteHint : Locale -> String
inviteHint locale =
    pick locale "Two to five." "To til fem."


notes : Locale -> String
notes locale =
    pick locale "Notes to the suppliers" "Melding til leverandørene"


what : Locale -> String
what locale =
    pick locale "What is needed" "Hva som trengs"


who : Locale -> String
who locale =
    pick locale "Who is asked" "Hvem som spørres"


send : Locale -> String
send locale =
    pick locale "Send the request" "Send forespørselen"


needAfterAnswer : Locale -> String
needAfterAnswer locale =
    pick locale "The goods cannot be needed before the answers are in." "Varene kan ikke trengs før svarene er inne."


inviteCount : Locale -> String
inviteCount locale =
    pick locale "Invite two to five suppliers." "Inviter to til fem leverandører."


forOrder : Locale -> String
forOrder locale =
    pick locale "The request covers a shortage on an order. A later delivery the customer accepts there lets a late offer through." "Forespørselen dekker en mangel på en ordre. En senere levering som kunden godtar der, slipper gjennom et sent tilbud."


lastOffers : Locale -> String
lastOffers locale =
    pick locale "Last offers for this product" "Siste tilbud på dette produktet"


noLastOffers : Locale -> String
noLastOffers locale =
    pick locale "No supplier has offered this product yet." "Ingen leverandør har gitt tilbud på dette produktet ennå."


inviteThese : Locale -> String
inviteThese locale =
    pick locale "Invite these suppliers" "Inviter disse leverandørene"


minimum : Locale -> String
minimum locale =
    pick locale "Minimum" "Minimum"


request : Locale -> String
request locale =
    pick locale "Request" "Forespørsel"


order : Locale -> String
order locale =
    pick locale "Order" "Ordre"


invited : Locale -> String
invited locale =
    pick locale "Invited suppliers" "Inviterte leverandører"


answered : Locale -> String
answered locale =
    pick locale "Answered" "Har svart"


waiting : Locale -> String
waiting locale =
    pick locale "No answer yet" "Ikke svart ennå"


offersTitle : Locale -> String
offersTitle locale =
    pick locale "Offers" "Tilbud"


supplier : Locale -> String
supplier locale =
    pick locale "Supplier" "Leverandør"


landed : Locale -> String
landed locale =
    pick locale "Landed cost (NOK)" "Totalkost (NOK)"


landedOwn : Locale -> String
landedOwn locale =
    pick locale "Landed cost" "Totalkost"


landedUnit : Locale -> String
landedUnit locale =
    pick locale "Landed cost per unit (NOK)" "Totalkost per enhet (NOK)"


landedNote : Locale -> String
landedNote locale =
    pick locale "Landed cost is unit price times quantity plus shipping, for the quantity asked for, at the rate of this month." "Totalkost er enhetspris ganger antall pluss frakt, for antallet det er spurt om, med kursen for denne måneden."


shipping : Locale -> String
shipping locale =
    pick locale "Shipping" "Frakt"


delivery : Locale -> String
delivery locale =
    pick locale "Delivery" "Levering"


validUntil : Locale -> String
validUntil locale =
    pick locale "Valid until" "Gyldig til"


noLimit : Locale -> String
noLimit locale =
    pick locale "No limit" "Ingen grense"


award : Locale -> String
award locale =
    pick locale "Award" "Tildel"


cheapest : Locale -> String
cheapest locale =
    pick locale "Lowest cost" "Laveste kost"


late : Locale -> String
late locale =
    pick locale "Late" "For sent"


compare : Locale -> String
compare locale =
    pick locale "Compare the offers" "Sammenlign tilbudene"


notAwardable : Locale -> String
notAwardable locale =
    pick locale "Cannot be awarded" "Kan ikke tildeles"


evidence : Locale -> String
evidence locale =
    pick locale "Evidence" "Grunnlag"


howMuch : Locale -> String
howMuch locale =
    pick locale "Quantity" "Antall"


terms_ : Locale -> String
terms_ locale =
    pick locale "Terms" "Vilkår"


time : Locale -> String
time locale =
    pick locale "Time" "Tid"


cost : Locale -> String
cost locale =
    pick locale "Cost" "Kost"


requestOffers : Locale -> String
requestOffers locale =
    pick locale "Request offers" "Be om tilbud"


loadLast : Locale -> String
loadLast locale =
    pick locale "Last offers" "Siste tilbud"


{-| "18 of 20 (90 %)", or that nothing was due.
-}
onTimeText : Locale -> Int -> Int -> String
onTimeText locale onTimeCount dueCount =
    if dueCount == 0 then
        nothingDue locale

    else
        pick locale "{ok} of {all} ({share} %)" "{ok} av {all} ({share} %)"
            |> String.replace "{ok}" (String.fromInt onTimeCount)
            |> String.replace "{all}" (String.fromInt dueCount)
            |> String.replace "{share}" (String.fromInt (round (100 * toFloat onTimeCount / toFloat dueCount)))


days : Locale -> Int -> String
days locale n =
    if n == 1 then
        pick locale "1 day" "1 dag"

    else
        String.fromInt n ++ pick locale " days" " dager"


{-| The measured lead time with its range and how many purchases it is measured on.
-}
leadText : Locale -> { count : Int, least : Int, most : Int, average : Int } -> String
leadText locale lead =
    if lead.count == 0 then
        notMeasured locale

    else
        pick locale "{average} on average, from {least} to {most} ({count} purchases)" "{average} i snitt, fra {least} til {most} ({count} innkjøp)"
            |> String.replace "{average}" (days locale lead.average)
            |> String.replace "{least}" (String.fromInt lead.least)
            |> String.replace "{most}" (String.fromInt lead.most)
            |> String.replace "{count}" (String.fromInt lead.count)
            |> String.replace "(1 purchases)" "(1 purchase)"


products : Locale -> Int -> String
products locale n =
    if n == 1 then
        pick locale "1 product" "1 produkt"

    else
        String.fromInt n ++ pick locale " products" " produkter"


answeredOf : Int -> Int -> String
answeredOf answeredCount invitedCount =
    String.fromInt answeredCount ++ "/" ++ String.fromInt invitedCount


stateName : Locale -> String -> String
stateName locale code =
    case code of
        "open" ->
            pick locale "Waiting for answers" "Venter på svar"

        "answered" ->
            pick locale "Answered" "Besvart"

        "awarded" ->
            pick locale "Awarded" "Tildelt"

        "closed" ->
            pick locale "Closed" "Lukket"

        "submitted" ->
            pick locale "Submitted" "Innsendt"

        "replaced" ->
            pick locale "Replaced" "Erstattet"

        "declined" ->
            pick locale "Declined" "Avslått"

        "selected" ->
            pick locale "Selected" "Valgt"

        "active" ->
            pick locale "Active" "Aktiv"

        _ ->
            code


{-| Why an offer cannot be awarded, by the server's code (`offerRefusals` in `server/sourcing.go`).
-}
refusal : Locale -> String -> String
refusal locale code =
    case code of
        "late" ->
            pick locale "Comes after the goods are needed. Choose an offer in time, or have the customer accept a later delivery on the order first." "Kommer etter at varene trengs. Velg et tilbud som er i tide, eller få kunden til å godta en senere levering på ordren først."

        "expired" ->
            pick locale "The offer is no longer valid. Ask the supplier for a new one." "Tilbudet er ikke lenger gyldig. Be leverandøren om et nytt."

        "minimum" ->
            pick locale "The quantity is below the supplier's minimum order." "Antallet er under leverandørens minste ordre."

        "discontinued" ->
            pick locale "Discontinued products cannot be bought." "Utgåtte produkter kan ikke kjøpes."

        _ ->
            code
