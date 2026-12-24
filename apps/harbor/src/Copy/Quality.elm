module Copy.Quality exposing (..)

{-| The texts of returns and incidents (H31).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


returns : Locale -> String
returns locale =
    pick locale "Returns" "Returer"


returnsIntro : Locale -> String
returnsIntro locale =
    pick locale "Goods customers send back, and what was decided about them." "Varer kundene sender tilbake, og hva som ble avgjort."


yourReturnsIntro : Locale -> String
yourReturnsIntro locale =
    pick locale "Goods you have asked to send back, and what happens to them." "Varer du har bedt om å sende tilbake, og hva som skjer med dem."


returnList : Locale -> String
returnList locale =
    pick locale "Return list" "Returliste"


newReturn : Locale -> String
newReturn locale =
    pick locale "New return" "Ny retur"


searchReturns : Locale -> String
searchReturns locale =
    pick locale "Search number, product or customer" "Søk etter nummer, produkt eller kunde"


noReturns : Locale -> String
noReturns locale =
    pick locale "No returns match" "Ingen returer passer"


clearFilters : Locale -> String
clearFilters locale =
    pick locale "Clear filters" "Nullstill filtre"


number : Locale -> String
number locale =
    pick locale "Number" "Nummer"


customer : Locale -> String
customer locale =
    pick locale "Customer" "Kunde"


order : Locale -> String
order locale =
    pick locale "Order" "Ordre"


requested : Locale -> String
requested locale =
    pick locale "Requested" "Bedt om"


state : Locale -> String
state locale =
    pick locale "Status" "Status"


anyState : Locale -> String
anyState locale =
    pick locale "All" "Alle"


onlyOpen : Locale -> String
onlyOpen locale =
    pick locale "Open" "Åpne"


quantity : Locale -> String
quantity locale =
    pick locale "Quantity" "Antall"


product : Locale -> String
product locale =
    pick locale "Product" "Produkt"


reason : Locale -> String
reason locale =
    pick locale "Reason" "Årsak"


anyReason : Locale -> String
anyReason locale =
    pick locale "Any reason" "Alle årsaker"


age : Locale -> String
age locale =
    pick locale "Open for" "Åpen i"


goods : Locale -> String
goods locale =
    pick locale "Goods" "Varer"


goodsDecision : Locale -> String
goodsDecision locale =
    pick locale "Decision" "Avgjørelse"


notInspected : Locale -> String
notInspected locale =
    pick locale "Not inspected" "Ikke kontrollert"


batch : Locale -> String
batch locale =
    pick locale "Batch" "Parti"


facts : Locale -> String
facts locale =
    pick locale "Facts" "Fakta"


worth : Locale -> String
worth locale =
    pick locale "To credit, net" "Å kreditere, netto"


invoice : Locale -> String
invoice locale =
    pick locale "Invoice" "Faktura"


noInvoice : Locale -> String
noInvoice locale =
    pick locale "Not invoiced yet" "Ikke fakturert ennå"


creditNote : Locale -> String
creditNote locale =
    pick locale "Credit note" "Kreditnota"


warehouse : Locale -> String
warehouse locale =
    pick locale "Received at" "Mottatt på"


notes : Locale -> String
notes locale =
    pick locale "Notes" "Merknader"


steps : Locale -> String
steps locale =
    pick locale "Progress" "Fremdrift"


said : Locale -> String
said locale =
    pick locale "What was written" "Det som er skrevet"


authorization : Locale -> String
authorization locale =
    pick locale "Authorisation" "Godkjenning"


received : Locale -> String
received locale =
    pick locale "On receipt" "Ved mottak"


inspection : Locale -> String
inspection locale =
    pick locale "Inspection" "Kontroll"


rejection : Locale -> String
rejection locale =
    pick locale "Why it was refused" "Hvorfor den ble avslått"


history : Locale -> String
history locale =
    pick locale "History" "Historikk"


loading : Locale -> String
loading locale =
    pick locale "Return" "Retur"


inspect : Locale -> String
inspect locale =
    pick locale "Inspect" "Kontroller"


inspectIntro : Locale -> String
inspectIntro locale =
    pick locale "The goods go to stock or are scrapped; together they are all the units. The customer gets a new item or a credit for each unit, or neither." "Varene går til lager eller vrakes; til sammen er det alle enhetene. Kunden får en ny vare eller kreditt for hver enhet, eller ingen av delene."


restock : Locale -> String
restock locale =
    pick locale "Restock" "Til lager"


scrap : Locale -> String
scrap locale =
    pick locale "Scrap" "Vrak"


replace : Locale -> String
replace locale =
    pick locale "Replace" "Ny vare"


creditUnits : Locale -> String
creditUnits locale =
    pick locale "Credit" "Krediter"


decide : Locale -> String
decide locale =
    pick locale "Save the inspection" "Lagre kontrollen"


cancel : Locale -> String
cancel locale =
    pick locale "Cancel" "Avbryt"


evidence : Locale -> String
evidence locale =
    pick locale "What the inspection showed" "Hva kontrollen viste"


decided : Locale -> String
decided locale =
    pick locale "Inspection saved" "Kontrollen er lagret"


stepOrder : Locale -> String
stepOrder locale =
    pick locale "Order" "Ordre"


stepGoods : Locale -> String
stepGoods locale =
    pick locale "Goods and reasons" "Varer og årsaker"


stepReview : Locale -> String
stepReview locale =
    pick locale "Review" "Se over"


chooseOrder : Locale -> String
chooseOrder locale =
    pick locale "Order with delivered goods" "Ordre med leverte varer"


chooseOrderHint : Locale -> String
chooseOrderHint locale =
    pick locale "Search by number or name. Only orders with a delivery are listed." "Søk på nummer eller navn. Bare ordrer med en leveranse er med."


sendBack : Locale -> String
sendBack locale =
    pick locale "Send back" "Send tilbake"


nothingDelivered : Locale -> String
nothingDelivered locale =
    pick locale "Nothing on this order can be sent back" "Ingenting på denne ordren kan sendes tilbake"


chooseSomething : Locale -> String
chooseSomething locale =
    pick locale "Enter a quantity on at least one line" "Skriv et antall på minst én linje"


chooseReason : Locale -> String
chooseReason locale =
    pick locale "Choose why it comes back" "Velg hvorfor den kommer tilbake"


notesLabel : Locale -> String
notesLabel locale =
    pick locale "Anything we should know" "Noe vi bør vite"


notesHint : Locale -> String
notesHint locale =
    pick locale "Describe the damage, or what was wrong." "Beskriv skaden, eller hva som var feil."


next : Locale -> String
next locale =
    pick locale "Next" "Neste"


back : Locale -> String
back locale =
    pick locale "Back" "Tilbake"


sendRequest : Locale -> String
sendRequest locale =
    pick locale "Ask for the return" "Be om retur"


saved : Locale -> String
saved locale =
    pick locale "Return requested" "Retur er bedt om"


reviewIntro : Locale -> String
reviewIntro locale =
    pick locale "Quality looks at the request before anything is sent." "Kvalitet ser på forespørselen før noe sendes."


incidents : Locale -> String
incidents locale =
    pick locale "Incidents" "Avvik"


incidentsIntro : Locale -> String
incidentsIntro locale =
    pick locale "Quality problems, and the batches on hold because of them." "Kvalitetsproblemer, og partiene som holdes på grunn av dem."


incidentList : Locale -> String
incidentList locale =
    pick locale "Incident list" "Avviksliste"


newIncident : Locale -> String
newIncident locale =
    pick locale "Report incident" "Meld avvik"


searchIncidents : Locale -> String
searchIncidents locale =
    pick locale "Search number or title" "Søk etter nummer eller tittel"


noIncidents : Locale -> String
noIncidents locale =
    pick locale "No incidents match" "Ingen avvik passer"


incident : Locale -> String
incident locale =
    pick locale "Incident" "Avvik"


title : Locale -> String
title locale =
    pick locale "Title" "Tittel"


severity : Locale -> String
severity locale =
    pick locale "Severity" "Alvorlighet"


anySeverity : Locale -> String
anySeverity locale =
    pick locale "Any severity" "Alle grader"


heldBatches : Locale -> String
heldBatches locale =
    pick locale "Batches on hold" "Partier på hold"


reported : Locale -> String
reported locale =
    pick locale "Reported" "Meldt"


problem : Locale -> String
problem locale =
    pick locale "The problem" "Problemet"


owner : Locale -> String
owner locale =
    pick locale "Responsible" "Ansvarlig"


about : Locale -> String
about locale =
    pick locale "Is about" "Gjelder"


resolution : Locale -> String
resolution locale =
    pick locale "What was done" "Hva som ble gjort"


noBatches : Locale -> String
noBatches locale =
    pick locale "This incident holds no goods" "Avviket holder ikke tilbake varer"


noBatchesHint : Locale -> String
noBatchesHint locale =
    pick locale "Hold a batch to keep it from being sent while you look into it." "Hold tilbake et parti så det ikke sendes mens saken undersøkes."


release : Locale -> String
release locale =
    pick locale "Release" "Frigi"


onHand : Locale -> String
onHand locale =
    pick locale "On hand" "På lager"


reserved : Locale -> String
reserved locale =
    pick locale "Reserved" "Reservert"


affectedOrders : Locale -> String
affectedOrders locale =
    pick locale "Orders with goods reserved from it" "Ordrer med varer reservert fra partiet"


affectedShipments : Locale -> String
affectedShipments locale =
    pick locale "Deliveries not sent yet" "Leveranser som ikke er sendt"


noneAffected : Locale -> String
noneAffected locale =
    pick locale "No open order or delivery uses this batch." "Ingen åpen ordre eller leveranse bruker dette partiet."


onHold : Locale -> String
onHold locale =
    pick locale "On hold" "På hold"


released : Locale -> String
released locale =
    pick locale "Released" "Frigitt"


days : Locale -> Int -> String
days locale count =
    if count == 0 then
        pick locale "Today" "I dag"

    else if count == 1 then
        pick locale "1 day" "1 dag"

    else
        String.fromInt count ++ pick locale " days" " dager"


restockAndScrap : Locale -> Int -> String
restockAndScrap locale count =
    pick locale "Restock and scrap must add up to " "Til lager og vrak må til sammen bli " ++ String.fromInt count


replaceAndCredit : Locale -> Int -> String
replaceAndCredit locale count =
    pick locale "Replace and credit are together at most " "Ny vare og kreditt er til sammen høyst " ++ String.fromInt count


atMost : Locale -> Int -> String
atMost locale count =
    pick locale "At most " "Høyst " ++ String.fromInt count


delivered : Locale -> { a | delivered : Int, returned : Int, returnable : Int } -> String
delivered locale line =
    pick locale "Delivered " "Levert "
        ++ String.fromInt line.delivered
        ++ (if line.returned == 0 then
                ""

            else
                pick locale ", sent back before " ", sendt tilbake før " ++ String.fromInt line.returned
           )
        ++ pick locale ". Can be sent back: " ". Kan sendes tilbake: "
        ++ String.fromInt line.returnable


{-| What was decided about a line, only the parts that are not nothing.
-}
decision : Locale -> { a | decided : Bool, restock : Int, scrap : Int, replace : Int, credit : Int } -> String
decision locale line =
    if not line.decided then
        notInspected locale

    else
        [ ( line.restock, pick locale "to stock" "til lager" ), ( line.scrap, pick locale "scrapped" "vraket" ), ( line.replace, pick locale "replaced" "erstattet" ), ( line.credit, pick locale "credited" "kreditert" ) ]
            |> List.filter (\( count, _ ) -> count > 0)
            |> List.map (\( count, text ) -> String.fromInt count ++ " " ++ text)
            |> String.join ", "


cause : Locale -> String -> String
cause locale code =
    case code of
        "damaged" ->
            pick locale "Damaged" "Skadet"

        "wrong-item" ->
            pick locale "Wrong item" "Feil vare"

        "defect" ->
            pick locale "Defect" "Defekt"

        "not-needed" ->
            pick locale "Not needed" "Ikke behov"

        _ ->
            pick locale "Other" "Annet"


causes : List String
causes =
    [ "damaged", "wrong-item", "defect", "not-needed", "other" ]


severityName : Locale -> String -> String
severityName locale code =
    case code of
        "low" ->
            pick locale "Low" "Lav"

        "high" ->
            pick locale "High" "Høy"

        _ ->
            pick locale "Medium" "Middels"


stateName : Locale -> String -> String
stateName locale status =
    case status of
        "requested" ->
            pick locale "Requested" "Bedt om"

        "authorized" ->
            pick locale "Authorised" "Godkjent"

        "received" ->
            pick locale "Received" "Mottatt"

        "inspected" ->
            pick locale "Inspected" "Kontrollert"

        "resolved" ->
            pick locale "Resolved" "Løst"

        "rejected" ->
            pick locale "Refused" "Avslått"

        "open" ->
            pick locale "Open" "Åpen"

        "investigating" ->
            pick locale "Being looked into" "Undersøkes"

        "awaiting approval" ->
            pick locale "Waits for approval" "Venter på godkjenning"

        "posted" ->
            pick locale "Posted" "Bokført"

        other ->
            other


lineItem : Locale -> String
lineItem locale =
    pick locale "Line" "Linje"
