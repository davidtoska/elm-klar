module Copy.Delivery exposing (..)

import Copy exposing (counted, pick)
import Klar.Locale exposing (Locale)


title : Locale -> String
title locale =
    pick locale "Delivery board" "Leveringstavle"


intro : Locale -> String
intro locale =
    pick locale "One card per delivery: order, site and day. Use Move to on a card to start picking, pack, dispatch or deliver every line of it at once." "Ett kort per leveranse: ordre, sted og dag. Bruk Flytt til på et kort for å starte plukking, pakke, sende eller levere alle linjene samtidig."


boardLabel : Locale -> String
boardLabel locale =
    pick locale "Deliveries by state" "Leveranser etter status"


date : Locale -> String
date locale =
    pick locale "Day" "Dag"


dateHint : Locale -> String
dateHint locale =
    pick locale "Type the day or choose it in the calendar." "Skriv dagen eller velg den i kalenderen."


column : Locale -> String -> String
column locale name =
    case name of
        "planned" ->
            pick locale "Planned" "Planlagt"

        "picking" ->
            pick locale "Picking" "Plukking"

        "packed" ->
            pick locale "Packed" "Pakket"

        "dispatched" ->
            pick locale "Dispatched" "Sendt"

        "delivered" ->
            pick locale "Delivered" "Levert"

        other ->
            other


delivery : Locale -> String
delivery locale =
    pick locale "Delivery" "Leveranse"


lines : Locale -> Int -> Int -> String
lines locale n units =
    pick locale
        (counted n "line" "lines" ++ ", " ++ counted units "unit" "units")
        (counted n "linje" "linjer" ++ ", " ++ counted units "enhet" "enheter")


heldBadge : Locale -> String
heldBadge locale =
    pick locale "On hold" "Sperret"


nextOnly : Locale -> String
nextOnly locale =
    pick locale "A delivery moves one step at a time, to the next column." "En leveranse flyttes ett steg om gangen, til neste kolonne."


stillMoving : Locale -> String
stillMoving locale =
    pick locale "Wait until the last move is saved." "Vent til den forrige flyttingen er lagret."


mayNotMove : Locale -> String
mayNotMove locale =
    pick locale "Your role does not do this step." "Rollen din gjør ikke dette steget."


introReading : Locale -> String
introReading locale =
    pick locale "One card per delivery: order, site and day." "Ett kort per leveranse: ordre, sted og dag."


nextStep : Locale -> String
nextStep locale =
    pick locale "Next step" "Neste steg"


{-| What the delivery waits for, by its state.
-}
nextStepOf : Locale -> String -> String
nextStepOf locale state =
    case state of
        "planned" ->
            pick locale "The delivery is planned. The warehouse the goods are in starts picking." "Leveringen er planlagt. Lageret varene ligger i, starter plukkingen."

        "picking" ->
            pick locale "The warehouse the goods are in is picking them." "Lageret varene ligger i, plukker dem."

        "packed" ->
            pick locale "The goods are packed. The warehouse dispatches them when they leave." "Varene er pakket. Lageret sender dem når de drar."

        "dispatched" ->
            pick locale "The goods are on their way. Record the delivery when they have arrived." "Varene er på vei. Registrer leveringen når de er kommet fram."

        "delivery failed" ->
            pick locale "The goods did not arrive. The planner agrees a new day." "Varene kom ikke fram. Planleggeren avtaler en ny dag."

        _ ->
            pick locale "The goods have arrived. Nothing more is to be done here." "Varene er kommet fram. Det er ikke mer å gjøre her."


openBoardDay : Locale -> String -> String
openBoardDay locale day =
    pick locale ("Delivery board, " ++ day) ("Leveringstavle, " ++ day)


moved : Locale -> String -> String -> String
moved locale number target =
    pick locale ("Delivery " ++ number ++ " is now " ++ String.toLower (column locale target) ++ ".") ("Leveranse " ++ number ++ " er nå " ++ String.toLower (column locale target) ++ ".")


nothingOnBoard : Locale -> String
nothingOnBoard locale =
    pick locale "No deliveries on this day" "Ingen leveranser denne dagen"


pickList : Locale -> String
pickList locale =
    pick locale "Pick list" "Plukkliste"


pickListLabel : Locale -> String
pickListLabel locale =
    pick locale "Pick lines in bin order" "Plukklinjer i hyllerekkefølge"


nothingToPick : Locale -> String
nothingToPick locale =
    pick locale "Nothing to pick on this day" "Ingenting å plukke denne dagen"


bin : Locale -> String
bin locale =
    pick locale "Bin" "Hylle"


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


site : Locale -> String
site locale =
    pick locale "Site" "Sted"


quantity : Locale -> String
quantity locale =
    pick locale "Batch" "Parti"


toPick : Locale -> String
toPick locale =
    pick locale "To pick" "Å plukke"


printPickList : Locale -> String
printPickList locale =
    pick locale "Print pick list" "Skriv ut plukkliste"


printNote : Locale -> String
printNote locale =
    pick locale "Print delivery note" "Skriv ut følgeseddel"


releaseButton : Locale -> String
releaseButton locale =
    pick locale "Release to warehouse" "Frigi til lager"


releaseTitle : Locale -> String
releaseTitle locale =
    pick locale "Release these orders?" "Frigi disse ordrene?"


releaseMessage : Locale -> Int -> String
releaseMessage locale count =
    pick locale
        ("Orders selected: " ++ String.fromInt count ++ ". Each gets a delivery for every fully reserved line that has none.")
        ("Valgte ordrer: " ++ String.fromInt count ++ ". Hver får en leveranse for hver fullt reservert linje som ikke har en.")


releaseConsequence : Locale -> String
releaseConsequence locale =
    pick locale "An order that cannot be released is left as it is and named afterwards with the reason." "En ordre som ikke kan frigis, blir stående som den er og nevnes etterpå med årsak."


releaseSummary : Locale -> Int -> Int -> String
releaseSummary locale released refused =
    pick locale
        (String.fromInt released ++ " released, " ++ String.fromInt refused ++ " refused.")
        (String.fromInt released ++ " frigitt, " ++ String.fromInt refused ++ " avvist.")


releaseRefused : Locale -> String -> String -> String
releaseRefused _ order reason =
    order ++ ": " ++ reason


warehouse : Locale -> String
warehouse locale =
    pick locale "Warehouse" "Lager"


deliveries : Locale -> String
deliveries locale =
    pick locale "Deliveries" "Leveringer"


deliveriesIntro : Locale -> String
deliveriesIntro locale =
    pick locale "Every shipment with its state and day. Open one to see its pick lines, its actions and its history." "Hver forsendelse med status og dag. Åpne en for plukklinjer, handlinger og historikk."


deliveriesList : Locale -> String
deliveriesList locale =
    pick locale "Deliveries" "Leveringer"


openBoard : Locale -> String
openBoard locale =
    pick locale "Open the delivery board" "Åpne leveringstavlen"


stateLabel : Locale -> String
stateLabel locale =
    pick locale "State" "Status"


allDeliveries : Locale -> String
allDeliveries locale =
    pick locale "All" "Alle"


numberLabel : Locale -> String
numberLabel locale =
    pick locale "Number" "Nummer"


shipment : Locale -> String
shipment locale =
    pick locale "Shipment" "Forsendelse"


searchDeliveries : Locale -> String
searchDeliveries locale =
    pick locale "Search deliveries" "Søk i leveringer"


noDeliveries : Locale -> String
noDeliveries locale =
    pick locale "No deliveries match" "Ingen leveringer passer"


clearFilters : Locale -> String
clearFilters locale =
    pick locale "Clear filters" "Fjern filtre"


shipmentIntro : Locale -> String
shipmentIntro locale =
    pick locale "Pick from the oldest batch first. A batch on hold cannot be picked." "Plukk fra eldste parti først. Et parti på vent kan ikke plukkes."


startPicking : Locale -> String
startPicking locale =
    pick locale "Start picking" "Start plukking"


evidence : Locale -> String
evidence locale =
    pick locale "Reason and evidence" "Årsak og dokumentasjon"


shortPick : Locale -> Int -> Int -> String
shortPick locale got wanted =
    pick locale
        (String.fromInt got ++ " of " ++ counted wanted "unit" "units" ++ " picked. Plan the rest as a new delivery, or pick the full quantity.")
        (String.fromInt got ++ " av " ++ counted wanted "enhet" "enheter" ++ " plukket. Planlegg resten som ny leveranse, eller plukk hele mengden.")


backorder : Locale -> String
backorder locale =
    pick locale "Plan the rest as a new delivery (backorder)" "Planlegg resten som ny leveranse (restordre)"


confirmPicked : Locale -> String
confirmPicked locale =
    pick locale "Confirm picked quantity" "Bekreft plukket mengde"


evidenceOptional : Locale -> String
evidenceOptional locale =
    pick locale "Note (optional)" "Merknad (valgfritt)"


history : Locale -> String
history locale =
    pick locale "History" "Historikk"


whyShort : Locale -> String
whyShort locale =
    pick locale "Write why fewer units were picked." "Skriv hvorfor færre enheter ble plukket."


batch : Locale -> String
batch locale =
    pick locale "Batch" "Parti"


picked : Locale -> String
picked locale =
    pick locale "Picked" "Plukket"


pickedFrom : Locale -> String -> String
pickedFrom locale batchName =
    pick locale ("Picked from " ++ batchName) ("Plukket fra " ++ batchName)


onHold : Locale -> String
onHold locale =
    pick locale "on hold" "på vent"


invoiceButton : Locale -> String
invoiceButton locale =
    pick locale "Create invoices" "Opprett fakturaer"


invoiceTitle : Locale -> String
invoiceTitle locale =
    pick locale "Create invoices for these orders?" "Opprette fakturaer for disse ordrene?"


invoiceMessage : Locale -> Int -> String
invoiceMessage locale count =
    pick locale
        ("Orders selected: " ++ String.fromInt count ++ ". Each fulfilled order is invoiced once for its net goods total.")
        ("Valgte ordrer: " ++ String.fromInt count ++ ". Hver levert ordre faktureres én gang for netto varesum.")


invoiceConsequence : Locale -> String
invoiceConsequence locale =
    pick locale "An order that is not fulfilled, or is already invoiced, is left as it is and named afterwards with the reason." "En ordre som ikke er levert, eller allerede er fakturert, blir stående og nevnes etterpå med årsak."


invoiceSummary : Locale -> Int -> Int -> String
invoiceSummary locale done refused =
    pick locale
        (String.fromInt done ++ " invoiced, " ++ String.fromInt refused ++ " refused.")
        (String.fromInt done ++ " fakturert, " ++ String.fromInt refused ++ " avvist.")


pickScan : Locale -> String
pickScan locale =
    pick locale "Scan or type a code" "Skann eller skriv en kode"


pickScanHint : Locale -> String
pickScanHint locale =
    pick locale "A batch, a SKU or an EAN-13, then Enter: counts one unit. The first scan starts the count from zero." "Et parti, en SKU eller en EAN-13, så Enter: teller én enhet. Den første skanningen starter tellingen på null."


pickScanned : Locale -> String -> Int -> String
pickScanned locale batchTitle n =
    pick locale ("Counted " ++ String.fromInt n ++ " of " ++ batchTitle ++ ".") ("Telte " ++ String.fromInt n ++ " av " ++ batchTitle ++ ".")


pickFull : Locale -> String -> String
pickFull locale batchTitle =
    pick locale ("Everything to pick of " ++ batchTitle ++ " is counted already.") ("Alt som skal plukkes av " ++ batchTitle ++ ", er alt telt.")


pickUnknown : Locale -> String -> String
pickUnknown locale value =
    pick locale ("No batch of this shipment has the code " ++ value ++ ".") ("Ingen partier i denne leveringen har koden " ++ value ++ ".")


groupMenu : Locale -> String
groupMenu locale =
    pick locale "Delivery actions" "Handlinger for leveringen"


moveNext : Locale -> String -> String
moveNext locale to =
    pick locale ("Move to " ++ String.toLower (column locale to)) ("Flytt til " ++ String.toLower (column locale to))


openOrder : Locale -> String
openOrder locale =
    pick locale "Open the order" "Åpne ordren"


openShipment : Locale -> String
openShipment locale =
    pick locale "Open the shipment" "Åpne leveringen"


{-| The reason kept in the history when a delivery is moved on the board.
-}
movedOnBoard : Locale -> String
movedOnBoard locale =
    pick locale "Moved on the delivery board" "Flyttet på leveringstavlen"
