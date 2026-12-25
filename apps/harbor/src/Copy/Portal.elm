module Copy.Portal exposing
    ( acceptHint
    , amount
    , back
    , changeAsked
    , changeLabel
    , changeRequestedBy
    , changesTitle
    , customerFact
    , deliveredOf
    , deliveryChanges
    , discount
    , due
    , emptyHint
    , emptyTitle
    , event
    , gross
    , happened
    , homeIntro
    , insteadOf
    , invoiceOf
    , net
    , newDay
    , newDayFor
    , noChanges
    , noRequests
    , noShipments
    , offerIntro
    , offerLines
    , offerMade
    , offerOf
    , offerWaits
    , offersTitle
    , orderIntro
    , orderOf
    , ordersTitle
    , original
    , owner
    , payBy
    , paymentTerms
    , prepareHint
    , preparedFrom
    , price
    , product
    , quantity
    , quotationFact
    , reason
    , remark
    , requestColumn
    , requestFacts
    , requestIntro
    , requestsList
    , searchRequests
    , shipmentNumber
    , shipmentsTitle
    , site
    , sitesTitle
    , status
    , total
    , validUntil
    , vat
    , waitsForAnswer
    , withdrawnTitle
    , workflowNotPrepared
    , youAsked
    )

{-| Texts of the requests screens (staff) and the customer portal (H15).
-}

import Copy exposing (counted, pick)
import Klar.Locale exposing (Locale)


homeIntro : Locale -> String
homeIntro locale =
    pick locale "What waits for you: offers and new delivery days to answer, and orders on their way." "Det som venter på deg: tilbud og nye leveringsdager å svare på, og ordrer på vei."


emptyTitle : Locale -> String
emptyTitle locale =
    pick locale "Nothing waits for you" "Ingenting venter på deg"


emptyHint : Locale -> String
emptyHint locale =
    pick locale "New offers and orders appear here as soon as they are shared with you." "Nye tilbud og ordrer vises her så snart de er delt med deg."


deliveryChanges : Locale -> String
deliveryChanges locale =
    pick locale "New delivery days for your answer" "Nye leveringsdager til besvarelse"


newDay : Locale -> String
newDay locale =
    pick locale "New delivery day" "Ny leveringsdag"


insteadOf : Locale -> String -> String -> String
insteadOf locale after before =
    if before == "" then
        after

    else
        pick locale (after ++ ", instead of " ++ before) (after ++ ", i stedet for " ++ before)


newDayFor : Locale -> Int -> String -> String
newDayFor locale units day =
    pick locale ("New delivery day " ++ day ++ " for " ++ String.fromInt units) ("Ny leveringsdag " ++ day ++ " for " ++ String.fromInt units)


reason : Locale -> String
reason locale =
    pick locale "Reason" "Begrunnelse"


waitsForAnswer : Locale -> String
waitsForAnswer locale =
    pick locale "Waits for your answer" "Venter på svaret ditt"


withdrawnTitle : Locale -> String
withdrawnTitle locale =
    pick locale "This offer is withdrawn while your change is considered" "Tilbudet er trukket tilbake mens endringen din blir vurdert"


youAsked : Locale -> String
youAsked locale =
    pick locale "You asked for" "Du ba om"


offersTitle : Locale -> String
offersTitle locale =
    pick locale "Offers for your answer" "Tilbud til besvarelse"


ordersTitle : Locale -> String
ordersTitle locale =
    pick locale "Your orders" "Dine ordrer"


validUntil : Locale -> String
validUntil locale =
    pick locale "Valid until" "Gyldig til"


due : Locale -> String
due locale =
    pick locale "Delivery date" "Leveringsdato"


total : Locale -> String
total locale =
    pick locale "Total excluding VAT" "Sum eks. mva."


status : Locale -> String
status locale =
    pick locale "Status" "Status"


deliveredOf : Locale -> Int -> Int -> String
deliveredOf locale delivered ordered =
    pick locale (String.fromInt delivered ++ " of " ++ String.fromInt ordered ++ " delivered") (String.fromInt delivered ++ " av " ++ String.fromInt ordered ++ " levert")


back : Locale -> String
back locale =
    pick locale "Your portal" "Din portal"


offerOf : Locale -> Int -> String
offerOf locale n =
    pick locale ("Revision " ++ String.fromInt n) ("Revisjon " ++ String.fromInt n)


offerIntro : Locale -> String
offerIntro locale =
    pick locale "This is the exact offer that was sent to you. You can accept it, or ask for a change." "Dette er nøyaktig tilbudet som ble sendt til deg. Du kan akseptere det eller be om en endring."


acceptHint : Locale -> String
acceptHint locale =
    pick locale "Accepting creates one confirmed order for exactly this revision." "Å akseptere oppretter én bekreftet ordre for nøyaktig denne revisjonen."


offerLines : Locale -> String
offerLines locale =
    pick locale "Offer lines" "Tilbudslinjer"


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


site : Locale -> String
site locale =
    pick locale "Delivery site" "Leveringssted"


quantity : Locale -> String
quantity locale =
    pick locale "Quantity" "Antall"


price : Locale -> String
price locale =
    pick locale "Unit price" "Enhetspris"


invoiceOf : Locale -> String -> String
invoiceOf locale number =
    pick locale "Invoice " "Faktura " ++ number


payBy : Locale -> String -> String
payBy locale day =
    pick locale "Due " "Forfaller " ++ day


discount : Locale -> String
discount locale =
    pick locale "Discount" "Rabatt"


net : Locale -> String
net locale =
    pick locale "Net" "Netto"


vat : Locale -> Int -> String
vat locale rate =
    pick locale ("VAT " ++ String.fromInt (rate // 100) ++ " %") ("Mva " ++ String.fromInt (rate // 100) ++ " %")


gross : Locale -> String
gross locale =
    pick locale "To pay" "Å betale"


paymentTerms : Locale -> Int -> String
paymentTerms locale days =
    pick locale ("Payment terms: " ++ counted days "day" "days") ("Betalingsbetingelser: " ++ counted days "dag" "dager")


remark : Locale -> String
remark locale =
    pick locale "Remark" "Merknad"


amount : Locale -> String
amount locale =
    pick locale "Amount" "Beløp"


changesTitle : Locale -> Int -> Int -> String
changesTitle locale before after =
    pick locale ("Changes from revision " ++ String.fromInt before ++ " to " ++ String.fromInt after) ("Endringer fra revisjon " ++ String.fromInt before ++ " til " ++ String.fromInt after)


noChanges : Locale -> String
noChanges locale =
    pick locale "Nothing differs from the previous revision." "Ingenting skiller seg fra forrige revisjon."


changeLabel : Locale -> String -> String
changeLabel locale key =
    case key of
        "validUntil" ->
            validUntil locale

        "paymentTerms" ->
            pick locale "Payment terms (days)" "Betalingsbetingelser (dager)"

        "total" ->
            total locale

        _ ->
            String.dropLeft 5 key


changeAsked : Locale -> String
changeAsked locale =
    pick locale "Your request was sent. The seller has the offer again, and you will get a new one to answer." "Forespørselen din er sendt. Selgeren har tilbudet igjen, og du får et nytt å svare på."


orderOf : Locale -> String -> String
orderOf locale number =
    pick locale ("Order " ++ number) ("Ordre " ++ number)


orderIntro : Locale -> String
orderIntro locale =
    pick locale "Where each delivery site stands." "Hvor hvert leveringssted står."


sitesTitle : Locale -> String
sitesTitle locale =
    pick locale "Delivery sites" "Leveringssteder"


shipmentsTitle : Locale -> String
shipmentsTitle locale =
    pick locale "Shipments" "Forsendelser"


shipmentNumber : Locale -> String
shipmentNumber locale =
    pick locale "Shipment" "Forsendelse"


noShipments : Locale -> String
noShipments locale =
    pick locale "No shipment is planned for this site yet." "Ingen forsendelse er planlagt for dette stedet ennå."


{-| The request page read by the customer who asks (outside), or by the staff.
-}
requestIntro : Bool -> Locale -> String
requestIntro outside locale =
    if outside then
        pick locale "What you asked us for." "Dette har du bedt oss om."

    else
        pick locale "The request as the customer wrote it, and what it was understood as." "Forespørselen slik kunden skrev den, og hvordan den ble forstått."


original : Bool -> Locale -> String
original outside locale =
    if outside then
        pick locale "What you wrote" "Det du skrev"

    else
        pick locale "Original text" "Opprinnelig tekst"


requestFacts : Locale -> String
requestFacts locale =
    pick locale "Facts" "Fakta"


customerFact : Locale -> String
customerFact locale =
    pick locale "Customer" "Kunde"


quotationFact : Locale -> String
quotationFact locale =
    pick locale "Quotation" "Tilbud"


preparedFrom : Locale -> String -> String
preparedFrom locale title =
    pick locale ("A quotation is prepared from this request: " ++ title) ("Et tilbud er laget fra denne forespørselen: " ++ title)


offerMade : Locale -> String -> String
offerMade locale title =
    pick locale ("We have made you an offer: " ++ title) ("Vi har gitt deg et tilbud: " ++ title)


{-| How far a request without an offer to read has come, by its state and that of the offer.
-}
offerWaits : { request : String, offer : String } -> Locale -> String
offerWaits state locale =
    if state.offer == "declined" then
        pick locale "You declined our offer. Send a new request if you still need this." "Du takket nei til tilbudet vårt. Send en ny forespørsel hvis du fortsatt trenger dette."

    else if state.request == "quoted" then
        pick locale "We are working on your offer. You find it in the customer portal when it is ready." "Vi arbeider med tilbudet ditt. Du finner det i kundeportalen når det er klart."

    else
        pick locale "We have not made you an offer yet. You can still change the request." "Vi har ikke gitt deg et tilbud ennå. Du kan fortsatt endre forespørselen."


prepareHint : Locale -> String
prepareHint locale =
    pick locale "Prepare a draft with a line for each delivery site. The original text stays here." "Lag et utkast med en linje per leveringssted. Den opprinnelige teksten blir stående her."


workflowNotPrepared : Locale -> String
workflowNotPrepared locale =
    pick locale "No quotation is prepared yet." "Ingen tilbud er laget ennå."


requestColumn : Locale -> String
requestColumn locale =
    pick locale "Request" "Forespørsel"


requestsList : Locale -> String
requestsList locale =
    pick locale "Requests" "Forespørsler"


searchRequests : Locale -> String
searchRequests locale =
    pick locale "Search requests" "Søk i forespørsler"


noRequests : Locale -> String
noRequests locale =
    pick locale "No request matches" "Ingen forespørsel samsvarer"


owner : Locale -> String
owner locale =
    pick locale "Owner" "Ansvarlig"


changeRequestedBy : Locale -> String -> String
changeRequestedBy locale name =
    pick locale (name ++ " asked for a change") (name ++ " ba om en endring")


happened : Locale -> String
happened locale =
    pick locale "What has happened" "Dette har skjedd"


{-| One line of the order's history: what, which shipment and how many units.
-}
event : Locale -> String -> String -> Int -> String
event locale code number units =
    case code of
        "dispatched" ->
            pick locale "Sent: " "Sendt: " ++ number ++ ", " ++ pick locale (counted units "unit" "units") (counted units "enhet" "enheter")

        "delivered" ->
            pick locale "Delivered: " "Levert: " ++ number ++ ", " ++ pick locale (counted units "unit" "units") (counted units "enhet" "enheter")

        _ ->
            pick locale "Order placed" "Ordren er lagt inn"
