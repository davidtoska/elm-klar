module Copy.Vendor exposing (..)

{-| The texts of the supplier's portal (H40).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


portal : Locale -> String
portal locale =
    pick locale "Supplier portal" "Leverandørportal"


intro : Locale -> String
intro locale =
    pick locale "Requests to answer, purchases to confirm and what you are delivering." "Forespørsler å svare på, innkjøp å bekrefte og det dere skal levere."


emptyHint : Locale -> String
emptyHint locale =
    pick locale "New requests and purchases appear here as soon as they are sent to you." "Nye forespørsler og innkjøp vises her så snart de er sendt til dere."


toAnswer : Locale -> String
toAnswer locale =
    pick locale "Requests for an offer" "Forespørsler om tilbud"


answered : Locale -> String
answered locale =
    pick locale "Offers you have given" "Tilbud dere har gitt"


toConfirm : Locale -> String
toConfirm locale =
    pick locale "Purchases to confirm" "Innkjøp å bekrefte"


toDeliver : Locale -> String
toDeliver locale =
    pick locale "Purchases to deliver" "Innkjøp å levere"


answerBy : Locale -> String
answerBy locale =
    pick locale "Answer by" "Svarfrist"


neededBy : Locale -> String
neededBy locale =
    pick locale "Needed by" "Trengs innen"


wanted : Locale -> String
wanted locale =
    pick locale "Wanted" "Ønsket"


promised : Locale -> String
promised locale =
    pick locale "Promised" "Lovet"


asked : Locale -> String
asked locale =
    pick locale "Asked for" "Bestilt til"


total : Locale -> String
total locale =
    pick locale "Total" "Sum"


status : Locale -> String -> String
status locale code =
    case code of
        "open" ->
            pick locale "Open" "Åpen"

        "answered" ->
            pick locale "Answered" "Besvart"

        "closed" ->
            pick locale "Closed" "Lukket"

        "submitted" ->
            pick locale "Current" "Gjeldende"

        "replaced" ->
            pick locale "Replaced" "Erstattet"

        "awarded" ->
            pick locale "Accepted" "Antatt"

        "declined" ->
            pick locale "Not accepted" "Ikke antatt"

        "placed" ->
            pick locale "To confirm" "Må bekreftes"

        "acknowledged" ->
            pick locale "Confirmed" "Bekreftet"

        "delayed" ->
            pick locale "Delayed" "Forsinket"

        "partially received" ->
            pick locale "Partly received" "Delvis mottatt"

        "received" ->
            pick locale "Received" "Mottatt"

        _ ->
            code


request : Locale -> String
request locale =
    pick locale "What is asked for" "Hva det gjelder"


purchase : Locale -> String
purchase locale =
    pick locale "Purchase" "Innkjøp"


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


quantity : Locale -> String
quantity locale =
    pick locale "Quantity" "Antall"


deliverTo : Locale -> String
deliverTo locale =
    pick locale "Deliver to" "Leveres til"


message : Locale -> String
message locale =
    pick locale "From the buyer" "Fra innkjøperen"


yourOffers : Locale -> String
yourOffers locale =
    pick locale "Your offers" "Deres tilbud"


noOffers : Locale -> String
noOffers locale =
    pick locale "You have not given an offer yet" "Dere har ikke gitt noe tilbud ennå"


onlyYou : Locale -> String
onlyYou locale =
    pick locale "Other suppliers do not see your offer." "Andre leverandører ser ikke tilbudet deres."


giveOffer : Locale -> String
giveOffer locale =
    pick locale "Give an offer" "Gi et tilbud"


newOffer : Locale -> String
newOffer locale =
    pick locale "Change your offer" "Endre tilbudet"


sendOffer : Locale -> String
sendOffer locale =
    pick locale "Send the offer" "Send tilbudet"


offerIntro : Locale -> String -> String
offerIntro locale currency =
    pick locale ("Prices are in " ++ currency ++ " without VAT. A new offer replaces the one before it.") ("Prisene er i " ++ currency ++ " uten mva. Et nytt tilbud erstatter det forrige.")


price : Locale -> String
price locale =
    pick locale "Unit price" "Enhetspris"


shipping : Locale -> String
shipping locale =
    pick locale "Shipping" "Frakt"


minimum : Locale -> String
minimum locale =
    pick locale "Least you sell" "Minste antall"


minimumHint : Locale -> String
minimumHint locale =
    pick locale "At most the quantity you offer." "Høyst antallet dere tilbyr."


minimumRule : Locale -> String
minimumRule locale =
    pick locale "More than the quantity you offer" "Mer enn antallet dere tilbyr"


deliveryDay : Locale -> String
deliveryDay locale =
    pick locale "Delivered on" "Leveres den"


validUntil : Locale -> String
validUntil locale =
    pick locale "Valid until" "Gyldig til"


validHint : Locale -> String
validHint locale =
    pick locale "Empty: no limit." "Tom: ingen frist."


remark : Locale -> String
remark locale =
    pick locale "Terms and remarks" "Vilkår og merknader"


sent : Locale -> String
sent locale =
    pick locale "Sent." "Sendt."


confirm : Locale -> String
confirm locale =
    pick locale "Confirm the purchase" "Bekreft innkjøpet"


confirmIntro : Locale -> String
confirmIntro locale =
    pick locale "You confirm the lines and the prices of this purchase, and the day the goods arrive." "Dere bekrefter linjene og prisene i dette innkjøpet, og dagen varene kommer."


reportDelay : Locale -> String
reportDelay locale =
    pick locale "Report a delay" "Meld forsinkelse"


delayIntro : Locale -> String -> String
delayIntro locale day =
    pick locale ("The promised day is " ++ day ++ ". The buyer is told at once.") ("Lovet dag er " ++ day ++ ". Innkjøperen får beskjed med en gang.")


newDay : Locale -> String
newDay locale =
    pick locale "New day" "Ny dag"


why : Locale -> String
why locale =
    pick locale "Why" "Hvorfor"


lines : Locale -> String
lines locale =
    pick locale "Lines" "Linjer"


received : Locale -> String
received locale =
    pick locale "Received" "Mottatt"


amount : Locale -> String
amount locale =
    pick locale "Amount" "Beløp"


delays : Locale -> String
delays locale =
    pick locale "Reported delays" "Meldte forsinkelser"


moved : Locale -> String -> String -> String
moved locale before after =
    pick locale (before ++ " became " ++ after) (before ++ " ble " ++ after)


print : Locale -> String
print locale =
    pick locale "Print the order" "Skriv ut bestillingen"


cancel : Locale -> String
cancel locale =
    pick locale "Cancel" "Avbryt"
