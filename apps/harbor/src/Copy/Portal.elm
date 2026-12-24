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
    , discount
    , due
    , emptyHint
    , emptyTitle
    , event
    , gross
    , happened
    , homeIntro
    , net
    , noChanges
    , noRequests
    , noShipments
    , offerIntro
    , offerLines
    , offerOf
    , offersTitle
    , orderIntro
    , orderOf
    , ordersTitle
    , original
    , owner
    , paymentTerms
    , prepareHint
    , preparedFrom
    , price
    , product
    , quantity
    , quotationFact
    , remark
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
    , workflowNotPrepared
    )

{-| Texts of the requests screens (staff) and the customer portal (H15).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


homeIntro : Locale -> String
homeIntro locale =
    pick locale "What waits for you: offers to answer and orders on their way." "Det som venter på deg: tilbud å svare på og ordrer på vei."


emptyTitle : Locale -> String
emptyTitle locale =
    pick locale "Nothing waits for you" "Ingenting venter på deg"


emptyHint : Locale -> String
emptyHint locale =
    pick locale "New offers and orders appear here as soon as they are shared with you." "Nye tilbud og ordrer vises her så snart de er delt med deg."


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
    pick locale ("Payment terms: " ++ String.fromInt days ++ " days") ("Betalingsbetingelser: " ++ String.fromInt days ++ " dager")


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
    pick locale "Your request was sent. The offer is back with the preparer and you will get a new revision." "Forespørselen din er sendt. Tilbudet er tilbake hos den som lagde det, og du får en ny revisjon."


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


requestIntro : Locale -> String
requestIntro locale =
    pick locale "The request as the customer wrote it, and what it was understood as." "Forespørselen slik kunden skrev den, og hvordan den ble forstått."


original : Locale -> String
original locale =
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


prepareHint : Locale -> String
prepareHint locale =
    pick locale "Prepare a draft with a line for each delivery site. The original text stays here." "Lag et utkast med en linje per leveringssted. Den opprinnelige teksten blir stående her."


workflowNotPrepared : Locale -> String
workflowNotPrepared locale =
    pick locale "No quotation is prepared yet." "Ingen tilbud er laget ennå."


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
            pick locale "Sent: " "Sendt: " ++ number ++ ", " ++ String.fromInt units ++ pick locale " units" " enheter"

        "delivered" ->
            pick locale "Delivered: " "Levert: " ++ number ++ ", " ++ String.fromInt units ++ pick locale " units" " enheter"

        _ ->
            pick locale "Order placed" "Ordren er lagt inn"
