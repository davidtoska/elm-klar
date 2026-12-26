module Copy.Recovery exposing (..)

{-| The texts of the recovery plan of an order (H41).
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


title : Locale -> String
title locale =
    pick locale "Recovery plan" "Gjenopprettingsplan"


back : Locale -> String -> String
back locale number =
    pick locale ("Order " ++ number) ("Ordre " ++ number)


banner : Locale -> String
banner locale =
    pick locale "Rule-based proposals, no model is called" "Regelbaserte forslag, ingen modell blir brukt"


bannerBody : Locale -> String
bannerBody locale =
    pick locale "The days and amounts come from stock, purchases, offers and the days between the warehouses. Nothing changes before someone acts." "Dager og beløp kommer fra lager, innkjøp, tilbud og transportdagene mellom lagrene. Ingenting endres før noen handler."


nothing : Locale -> String
nothing locale =
    pick locale "Nothing is missing on this order" "Ingenting mangler på denne ordren"


nothingHint : Locale -> String
nothingHint locale =
    pick locale "Every line is covered by stock, or by goods that arrive in time." "Hver linje er dekket av lager, eller av varer som kommer i tide."


line : Locale -> String
line locale =
    pick locale "Order line" "Ordrelinje"


missing : Locale -> String
missing locale =
    pick locale "Missing" "Mangler"


ofUnits : Locale -> Int -> Int -> String
ofUnits locale short open =
    pick locale (String.fromInt short ++ " of " ++ String.fromInt open) (String.fromInt short ++ " av " ++ String.fromInt open)


promised : Locale -> String
promised locale =
    pick locale "Promised" "Lovet"


margin : Locale -> String
margin locale =
    pick locale "Margin now" "Margin nå"


exception : Locale -> String
exception locale =
    pick locale "Exception" "Avvik"


exceptionName : Locale -> String -> String
exceptionName locale code =
    case code of
        "none" ->
            pick locale "None" "Ingen"

        "supplier delay" ->
            pick locale "Supplier delay" "Forsinket leverandør"

        "shortage" ->
            pick locale "Shortage" "Mangel"

        "hold" ->
            pick locale "Quality hold" "Kvalitetssperre"

        "credit" ->
            pick locale "Credit hold" "Kredittstopp"

        "delivery failed" ->
            pick locale "Failed delivery" "Mislykket levering"

        "customer-approved schedule change" ->
            pick locale "The customer accepted a later day" "Kunden har godtatt en senere dag"

        _ ->
            code


options : Locale -> String
options locale =
    pick locale "Ways to deliver" "Måter å levere på"


option : Locale -> String -> String
option locale id =
    case id of
        "wait" ->
            pick locale "Wait for the supplier" "Vent på leverandøren"

        "supplier" ->
            pick locale "Another supplier" "En annen leverandør"

        "transfer" ->
            pick locale "Transfer from another warehouse" "Overfør fra et annet lager"

        _ ->
            pick locale "Split the delivery" "Del leveringen"


impossible : Locale -> String -> String
impossible locale id =
    case id of
        "supplier" ->
            pick locale "No other supplier has a valid offer" "Ingen annen leverandør har et gyldig tilbud"

        "transfer" ->
            pick locale "No other warehouse has enough free units" "Ingen andre lagre har nok ledige enheter"

        _ ->
            pick locale "Nothing is ready to send on the promised day" "Ingenting er klart til å sendes på den lovede dagen"


source : Locale -> String
source locale =
    pick locale "From" "Fra"


complete : Locale -> String
complete locale =
    pick locale "Everything delivered" "Alt er levert"


onTime : Locale -> String
onTime locale =
    pick locale "Units on the promised day" "Enheter på den lovede dagen"


late : Locale -> String
late locale =
    pick locale "Units later" "Enheter senere"


extra : Locale -> String
extra locale =
    pick locale "Extra cost" "Ekstra kostnad"


marginAfter : Locale -> String
marginAfter locale =
    pick locale "Margin after" "Margin etter"


hidden : Locale -> String
hidden locale =
    pick locale "Not shown to your role" "Vises ikke for din rolle"


next : Locale -> String
next locale =
    pick locale "Next step" "Neste steg"


propose : Locale -> String
propose locale =
    pick locale "Propose change" "Foreslå endring"


proposeFor : Locale -> String -> String
proposeFor locale id =
    propose locale ++ ": " ++ option locale id


proposeIntro : Locale -> String -> String
proposeIntro locale day =
    pick locale ("The line is promised for " ++ day ++ ". A later day needs two approvals here, and then the customer accepts it in the portal.") ("Linjen er lovet til " ++ day ++ ". En senere dag trenger to godkjenninger her, og så godtar kunden den i portalen.")


quantity : Locale -> String
quantity locale =
    pick locale "Units that come later" "Enheter som kommer senere"


newDay : Locale -> String
newDay locale =
    pick locale "New day" "Ny dag"


why : Locale -> String
why locale =
    pick locale "Reason for the customer" "Begrunnelse til kunden"


reasonFor : Locale -> String -> String
reasonFor locale id =
    case id of
        "wait" ->
            pick locale "The goods are late from the supplier." "Varene er forsinket fra leverandøren."

        "supplier" ->
            pick locale "We buy the missing goods from another supplier." "Vi kjøper varene som mangler fra en annen leverandør."

        "transfer" ->
            pick locale "The missing goods come from another warehouse." "Varene som mangler kommer fra et annet lager."

        _ ->
            pick locale "What we have is delivered on time, the rest later." "Det vi har leveres i tide, resten senere."


send : Locale -> String
send locale =
    pick locale "Ask for approval" "Be om godkjenning"


sent : Locale -> String
sent locale =
    pick locale "Sent" "Sendt"


cancel : Locale -> String
cancel locale =
    pick locale "Cancel" "Avbryt"


openTransfer : Locale -> String
openTransfer locale =
    pick locale "Open the product to transfer" "Åpne produktet for å overføre"


askSupplier : Locale -> String
askSupplier locale =
    pick locale "Ask for offers" "Be om tilbud"


changeTitle : Locale -> String
changeTitle locale =
    pick locale "Approval of the change" "Godkjenning av endringen"


openChange : Locale -> String
openChange locale =
    pick locale "Open the change" "Åpne endringen"


changeState : Locale -> String -> String
changeState locale status =
    case status of
        "commercial review" ->
            pick locale "Waits for the commercial review" "Venter på kommersiell vurdering"

        "planning review" ->
            pick locale "Waits for the planning review" "Venter på vurdering av planen"

        "awaiting customer" ->
            pick locale "Waits for the customer" "Venter på kunden"

        "accepted" ->
            pick locale "The customer has accepted" "Kunden har godtatt"

        "rejected" ->
            pick locale "Rejected" "Avvist"

        _ ->
            status


suggestions : Locale -> String
suggestions locale =
    pick locale "Suggestions to check" "Forslag å kontrollere"


suggestionsIntro : Locale -> String
suggestionsIntro locale =
    pick locale "A suggestion that breaks a rule cannot be approved. Reject it and say why." "Et forslag som bryter en regel kan ikke godkjennes. Avvis det og si hvorfor."


suggestionTitle : Locale -> String -> String
suggestionTitle locale refusal =
    if refusal == "discontinued" then
        pick locale "Deliver a substitute" "Lever en erstatning"

    else
        pick locale "Use a held batch" "Bruk et sperret parti"


rationale : Locale -> String -> String
rationale locale refusal =
    if refusal == "discontinued" then
        pick locale "The product is in the same range. It is discontinued, so it cannot be delivered." "Produktet er i samme serie. Det er utgått, så det kan ikke leveres."

    else
        pick locale "The units stand in a warehouse. Quality holds the batch, so it cannot be used before it is released." "Enhetene står på et lager. Kvalitet har sperret partiet, så det kan ikke brukes før det er frigitt."


noSuggestions : Locale -> String
noSuggestions locale =
    pick locale "No suggestions are left to check." "Ingen forslag er igjen å kontrollere."
