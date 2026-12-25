module Copy.OrderPage exposing
    ( allDates
    , attemptsTitle
    , back
    , cancelConsequences
    , cancelLabel
    , cancelMessage
    , cancelTitle
    , cancelled
    , codRequired
    , deliveryCode
    , deliveryCodeRequired
    , exceptionKind
    , exceptionsTitle
    , fact
    , failed
    , historyTitle
    , hold
    , messagesTitle
    , moveName
    , newAttempt
    , no
    , noAttempts
    , noExceptions
    , noHistory
    , noMatch
    , noMessages
    , noProof
    , notOnRoute
    , noteTitle
    , orderHeld
    , orderReleased
    , print
    , printNow
    , proofTitle
    , quickFilter
    , reattemptConsequences
    , reattemptDate
    , reattemptLabel
    , reattemptMessage
    , release
    , service
    , tab
    , trackingKind
    , trackingTitle
    , undo
    , windowFrom
    , windowTo
    , windowTooShort
    , yes
    )

{-| The texts of the order page, the delivery note and the quick filters of the orders list.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


type alias T =
    String -> String -> String


tab : Locale -> String -> String
tab locale name =
    let
        t : T
        t =
            pick locale
    in
    case name of
        "overview" ->
            t "Oversikt" "Overview"

        "tracking" ->
            trackingTitle locale

        "attempts" ->
            attemptsTitle locale

        "proof" ->
            proofTitle locale

        "messages" ->
            t "Meldinger" "Messages"

        "exceptions" ->
            exceptionsTitle locale

        _ ->
            historyTitle locale


trackingTitle : Locale -> String
trackingTitle locale =
    pick locale "Sporing" "Tracking"


attemptsTitle : Locale -> String
attemptsTitle locale =
    pick locale "Forsøk" "Attempts"


proofTitle : Locale -> String
proofTitle locale =
    pick locale "Levering" "Proof"


exceptionsTitle : Locale -> String
exceptionsTitle locale =
    pick locale "Avvik" "Exceptions"


historyTitle : Locale -> String
historyTitle locale =
    pick locale "Historikk" "History"


messagesTitle : Locale -> String
messagesTitle locale =
    pick locale "Meldinger til mottaker (demo: lagret, ikke sendt)" "Messages to the recipient (demo: recorded, not sent)"


noMatch : Locale -> String
noMatch locale =
    pick locale "Ingen ordrer samsvarer" "No orders match"


noteTitle : Locale -> String
noteTitle locale =
    pick locale "Følgeseddel" "Delivery note"


printNow : Locale -> String
printNow locale =
    pick locale "Skriv ut" "Print"


back : Locale -> String
back locale =
    pick locale "Ordrer" "Orders"


hold : Locale -> String
hold locale =
    pick locale "Sett på vent" "Put on hold"


{-| What takes an order from one state to the next, for the diagram of its states.
-}
moveName : Locale -> String -> String -> String
moveName locale from to =
    case ( from, to ) of
        ( "failed", "new" ) ->
            newAttempt locale

        ( _, "new" ) ->
            release locale

        ( _, "planned" ) ->
            pick locale "Legg på rute" "Put on a route"

        ( _, "dispatched" ) ->
            pick locale "Start lasting" "Start loading"

        ( _, "out" ) ->
            pick locale "Send ut" "Send out"

        ( _, "delivered" ) ->
            pick locale "Lever" "Deliver"

        ( _, "failed" ) ->
            pick locale "Ikke levert" "Not delivered"

        ( _, "returned" ) ->
            pick locale "Send i retur" "Return to sender"

        ( _, "on_hold" ) ->
            hold locale

        _ ->
            cancelTitle locale


release : Locale -> String
release locale =
    pick locale "Frigi" "Release"


undo : Locale -> String
undo locale =
    pick locale "Angre" "Undo"


newAttempt : Locale -> String
newAttempt locale =
    pick locale "Nytt forsøk" "New attempt"


print : Locale -> String
print locale =
    pick locale "Skriv ut følgeseddel" "Print delivery note"


orderHeld : Locale -> String -> String
orderHeld locale number =
    pick locale ("Ordre " ++ number ++ " er satt på vent.") ("Order " ++ number ++ " is on hold.")


orderReleased : Locale -> String -> String
orderReleased locale number =
    pick locale ("Ordre " ++ number ++ " er frigitt.") ("Order " ++ number ++ " was released.")


cancelTitle : Locale -> String
cancelTitle locale =
    pick locale "Avlys ordre" "Cancel order"


cancelLabel : Locale -> String
cancelLabel locale =
    pick locale "Avlys ordren" "Cancel the order"


cancelMessage : Locale -> String -> String
cancelMessage locale number =
    pick locale ("Ordre " ++ number ++ " avlyses og kan ikke åpnes igjen.") ("Order " ++ number ++ " will be cancelled and cannot be reopened.")


cancelConsequences : Locale -> Bool -> List String
cancelConsequences locale onRoute =
    if onRoute then
        [ pick locale "Ordren tas av ruten sin." "The order is taken off its route." ]

    else
        []


cancelled : Locale -> String
cancelled locale =
    pick locale "Ordren er avlyst." "The order was cancelled."


failed : Locale -> String
failed locale =
    pick locale "Handlingen mislyktes." "The action failed."


reattemptLabel : Locale -> String
reattemptLabel locale =
    pick locale "Opprett nytt forsøk" "Create the new attempt"


reattemptMessage : Locale -> String -> String
reattemptMessage locale number =
    pick locale
        ("Ordre " ++ number ++ " får et nytt forsøk. Velg dag og tidsvindu.")
        ("Order " ++ number ++ " gets a new attempt. Choose the day and the window.")


{-| `partial`: part of the order was delivered, and the attempt is for the rest.
-}
reattemptConsequences : Locale -> { made : Int, max : Int, partial : Bool } -> List String
reattemptConsequences locale { made, max, partial } =
    [ pick locale ("Forsøk " ++ String.fromInt (made + 1) ++ " av " ++ String.fromInt max ++ ".") ("Attempt " ++ String.fromInt (made + 1) ++ " of " ++ String.fromInt max ++ ".")
    , pick locale "Forslaget er neste dag med vinduet fra forrige forsøk." "The suggestion is the next day with the previous attempt's window."
    ]
        ++ (if partial then
                [ pick locale "Forsøket gjelder kolliene som ikke ble levert." "The attempt is for the parcels that were not delivered." ]

            else
                []
           )


reattemptDate : Locale -> String
reattemptDate locale =
    pick locale "Dag" "Day"


windowFrom : Locale -> String
windowFrom locale =
    pick locale "Fra" "From"


windowTo : Locale -> String
windowTo locale =
    pick locale "Til" "To"


windowTooShort : Locale -> String
windowTooShort locale =
    pick locale "Vinduet må være minst 30 minutter." "The window must be at least 30 minutes."


noAttempts : Locale -> String
noAttempts locale =
    pick locale "Ingen forsøk ennå." "No attempts yet."


noProof : Locale -> String
noProof locale =
    pick locale "Ingen filer for denne ordren." "No files for this order."


noMessages : Locale -> String
noMessages locale =
    pick locale "Ingen meldinger sendt til mottakeren." "No messages to the recipient."


noExceptions : Locale -> String
noExceptions locale =
    pick locale "Ingen avvik på denne ordren." "No exceptions on this order."


noHistory : Locale -> String
noHistory locale =
    pick locale "Ingen endringer registrert." "No recorded changes."


notOnRoute : Locale -> String
notOnRoute locale =
    pick locale "Ikke på en rute" "Not on a route"


allDates : Locale -> String
allDates locale =
    pick locale "Alle datoer" "All dates"


yes : Locale -> String
yes locale =
    pick locale "Ja" "Yes"


no : Locale -> String
no locale =
    pick locale "Nei" "No"


deliveryCode : Locale -> String -> String
deliveryCode locale digits =
    pick locale ("Leveringskode " ++ digits) ("Delivery code " ++ digits)


deliveryCodeRequired : Locale -> String
deliveryCodeRequired locale =
    pick locale "Leveringskode kreves" "Delivery code required"


codRequired : Locale -> String
codRequired locale =
    pick locale "Oppkrav" "Cash on delivery"


service : Locale -> String -> String
service locale value =
    case value of
        "pickup" ->
            pick locale "Henting" "Pickup"

        _ ->
            pick locale "Levering" "Delivery"


{-| The labels of the facts and table headings of the page, by name.
-}
fact : Locale -> String -> String
fact locale name =
    let
        t : T
        t =
            pick locale
    in
    case name of
        "customer" ->
            t "Kunde" "Customer"

        "address" ->
            t "Adresse" "Address"

        "recipient" ->
            t "Mottaker" "Recipient"

        "phone" ->
            t "Telefon" "Phone"

        "depot" ->
            t "Depot" "Depot"

        "service" ->
            t "Tjeneste" "Service"

        "due" ->
            t "Leveringsdato" "Due date"

        "window" ->
            t "Leveringsvindu" "Time window"

        "weight" ->
            t "Vekt" "Weight"

        "volume" ->
            t "Volum" "Volume"

        "parcels" ->
            t "Kolli" "Parcels"

        "requirements" ->
            t "Krav" "Requirements"

        "price" ->
            t "Pris" "Price"

        "cod" ->
            codRequired locale

        "reference" ->
            t "Referanse" "Reference"

        "instructions" ->
            t "Instruksjoner" "Instructions"

        "access" ->
            t "Adkomst" "Access note"

        "route" ->
            t "Rute" "Route"

        "planned" ->
            t "Planlagt ankomst" "Planned arrival"

        "eta" ->
            t "Beregnet ankomst" "Estimated arrival"

        "attempt" ->
            t "Forsøk" "Attempt"

        "outcome" ->
            t "Utfall" "Outcome"

        "counted" ->
            t "Kolli talt" "Parcels counted"

        "reason" ->
            t "Årsak" "Reason"

        "late" ->
            t "Forsinket (min)" "Late (min)"

        "completed" ->
            t "Fullført" "Completed"

        "channel" ->
            t "Kanal" "Channel"

        "time" ->
            t "Tidspunkt" "Time"

        "text" ->
            t "Tekst" "Text"

        "number" ->
            t "Nummer" "Number"

        "delivered" ->
            t "Levert" "Delivered"

        "date" ->
            t "Dato" "Date"

        "attempts" ->
            t "Forsøk så langt" "Attempts so far"

        "cooled" ->
            t "Kjølt" "Cooled"

        "tailLift" ->
            t "Løftebåre" "Tail lift"

        "pod" ->
            t "Leveringsbevis" "Proof of delivery"

        "download" ->
            t "Last ned" "Download"

        "none" ->
            t "Ingen" "None"

        _ ->
            name


quickFilter : Locale -> String -> String
quickFilter locale name =
    case name of
        "unplanned" ->
            pick locale "Uplanlagte" "Unplanned"

        "today" ->
            pick locale "Leveres i dag" "Due today"

        "failed" ->
            pick locale "Mislykkede" "Failed"

        "hold" ->
            pick locale "På vent" "On hold"

        "open" ->
            pick locale "Åpne" "Open"

        _ ->
            pick locale "Alle" "All"


trackingKind : Locale -> String -> String
trackingKind locale kind =
    case kind of
        "created" ->
            pick locale "Opprettet" "Created"

        "planned" ->
            pick locale "Planlagt på rute" "Put on a route"

        "unplanned" ->
            pick locale "Tatt av rute" "Taken off a route"

        "dispatched" ->
            pick locale "Rute lastes" "Route loading"

        "out" ->
            pick locale "Ute til levering" "Out for delivery"

        "arrived" ->
            pick locale "Ankommet" "Arrived"

        "delivered" ->
            pick locale "Levert" "Delivered"

        "partial" ->
            pick locale "Delvis levert" "Partly delivered"

        "failed" ->
            pick locale "Levering mislyktes" "Delivery failed"

        "skipped" ->
            pick locale "Hoppet over" "Skipped"

        "held" ->
            pick locale "Satt på vent" "Put on hold"

        "released" ->
            pick locale "Frigitt" "Released"

        "cancelled" ->
            pick locale "Avlyst" "Cancelled"

        "reattempt" ->
            pick locale "Nytt forsøk" "New attempt"

        "returned" ->
            pick locale "Returnert til avsender" "Returned to sender"

        "edited" ->
            pick locale "Redigert" "Edited"

        "credit" ->
            pick locale "Kreditert" "Credited"

        "codeRefused" ->
            pick locale "Feil leveringskode" "Wrong delivery code"

        other ->
            other


exceptionKind : Locale -> String -> String
exceptionKind locale kind =
    case kind of
        "failedDelivery" ->
            pick locale "Mislykket levering" "Failed delivery"

        "addressProblem" ->
            pick locale "Adresseproblem" "Address problem"

        "damaged" ->
            pick locale "Skadet gods" "Damaged goods"

        "refused" ->
            pick locale "Nektet mottatt" "Refused"

        "lateRisk" ->
            pick locale "Fare for forsinkelse" "Late risk"

        "missingProof" ->
            pick locale "Mangler bevis" "Missing proof"

        "cashDifference" ->
            pick locale "Kontantdifferanse" "Cash difference"

        "parcelsMissing" ->
            pick locale "Kolli manglet ved henting" "Parcels missing at pickup"

        other ->
            other
