module Copy.Driver exposing
    ( access
    , countedParcels
    , doneText
    , failureReason
    , filesNotStored
    , lateReason
    , myRoute
    , notYet
    , outcome
    , pickup
    , recorded
    , routeProgress
    , serviceWord
    , stopTitle
    , uploadLabel
    , weightText
    , windowText
    , word
    )

{-| The texts of the driver's run sheet (plan screen 27), in Norwegian and English. `word` holds
the short labels by name; an unknown name answers itself, so a missing text shows in the
route sweep.
-}

import Copy exposing (count, pick)
import Klar.Locale exposing (Locale)


myRoute : Locale -> String
myRoute locale =
    pick locale "Min rute" "My route"


stopTitle : Locale -> Int -> String
stopTitle locale seq =
    pick locale ("Stopp " ++ String.fromInt seq) ("Stop " ++ String.fromInt seq)


routeProgress : Locale -> Int -> Int -> String
routeProgress locale done total =
    pick locale (String.fromInt done ++ " av " ++ String.fromInt total ++ " stopp registrert") (String.fromInt done ++ " of " ++ count locale total "stopp" "stopp" "stop" "stops" ++ " recorded")


windowText : Locale -> String -> String
windowText locale range =
    pick locale ("Vindu " ++ range) ("Window " ++ range)


weightText : Locale -> String -> Int -> String -> String
weightText locale service parcels weight =
    count locale parcels "kolli" "kolli" "parcel" "parcels"
        ++ (if service == "pickup" then
                pick locale " å hente, " " to collect, "

            else
                ", "
           )
        ++ weight


doneText : Locale -> String -> String
doneText locale text =
    pick locale ("Registrert " ++ text) ("Recorded " ++ text)


notYet : Locale -> String -> String
notYet locale status =
    pick locale
        ("Ruten er " ++ String.toLower (word locale status) ++ ". Du registrerer stopp når den er ute.")
        ("The route is " ++ String.toLower (word locale status) ++ ". You record stops once it is out.")


recorded : Locale -> String -> String -> String -> String
recorded locale service number result =
    pick locale "Stopp " "Stop " ++ number ++ ": " ++ String.toLower (outcome locale service result)


access : Locale -> String -> String
access locale note =
    pick locale ("Adkomst: " ++ note) ("Access: " ++ note)


uploadLabel : Locale -> String
uploadLabel locale =
    pick locale "Bilder og filer som bevis" "Photos and files as proof"


{-| The question before a recording: how many of the chosen files the server does not have.
-}
filesNotStored : Locale -> Int -> String
filesNotStored locale n =
    if n == 1 then
        pick locale "Én fil er ikke lagret" "One file is not stored"

    else
        pick locale (String.fromInt n ++ " filer er ikke lagret") (String.fromInt n ++ " files are not stored")


pickup : Locale -> String
pickup locale =
    pick locale "Henting" "Pickup"


{-| The result of a stop of a service (delivery, pickup).
-}
outcome : Locale -> String -> String -> String
outcome locale service value =
    case ( service, value ) of
        ( "pickup", "delivered" ) ->
            pick locale "Hentet" "Collected"

        ( "pickup", "partial" ) ->
            pick locale "Delvis hentet" "Partly collected"

        ( "pickup", "failed" ) ->
            pick locale "Ikke hentet" "Not collected"

        ( _, "delivered" ) ->
            pick locale "Levert" "Delivered"

        ( _, "partial" ) ->
            pick locale "Delvis levert" "Partly delivered"

        ( _, "failed" ) ->
            pick locale "Ikke levert" "Not delivered"

        _ ->
            value


{-| How many parcels were counted at a recorded stop: at every pickup, and at a delivery of only some.
Nothing when the stop holds no count of its own.
-}
countedParcels : Locale -> { a | service : String, status : String, parcels : Int, parcelsDone : Int } -> String
countedParcels locale stop =
    let
        of_ norwegian english =
            pick locale
                (String.fromInt stop.parcelsDone ++ " av " ++ String.fromInt stop.parcels ++ " kolli " ++ norwegian)
                (String.fromInt stop.parcelsDone ++ " of " ++ String.fromInt stop.parcels ++ " parcels " ++ english)
    in
    if stop.service == "pickup" && List.member stop.status [ "delivered", "partial" ] then
        of_ "hentet" "collected"

    else if stop.status == "partial" then
        of_ "levert" "delivered"

    else
        ""


{-| `word` where a pickup needs another one: the parcels are handed over to the driver.
-}
serviceWord : Locale -> String -> String -> String
serviceWord locale service name =
    case ( service, name ) of
        ( "pickup", "recipient" ) ->
            pick locale "Overlevert av" "Handed over by"

        ( "pickup", "parcelsDone" ) ->
            pick locale "Kolli hentet" "Parcels collected"

        ( "pickup", "recordDelivery" ) ->
            pick locale "Registrer henting" "Record pickup"

        ( "pickup", "cash" ) ->
            pick locale "Kontanter ved henting" "Cash on pickup"

        ( "pickup", "pin" ) ->
            pick locale "Kode fra avsenderen" "Code from the sender"

        ( "pickup", "pinHint" ) ->
            pick locale "Be avsenderen lese opp den firesifrede koden." "Ask the sender to read out the four-digit code."

        ( "pickup", "refused" ) ->
            pick locale "Avsender nektet" "Refused by the sender"

        ( _, "refused" ) ->
            failureReason locale name

        _ ->
            word locale name


failureReason : Locale -> String -> String
failureReason locale value =
    case value of
        "nobodyHome" ->
            pick locale "Ingen hjemme" "Nobody at the address"

        "refused" ->
            pick locale "Mottaker nektet" "Refused by the recipient"

        "wrongAddress" ->
            pick locale "Feil adresse" "Wrong address"

        "damaged" ->
            pick locale "Skadet" "Damaged"

        "noAccess" ->
            pick locale "Kommer ikke inn" "No access"

        "other" ->
            pick locale "Annet" "Other"

        _ ->
            value


lateReason : Locale -> String -> String
lateReason locale value =
    case value of
        "traffic" ->
            pick locale "Trafikk" "Traffic"

        "previousStop" ->
            pick locale "Forrige stopp tok tid" "The previous stop took time"

        "loading" ->
            pick locale "Lasting" "Loading"

        "weather" ->
            pick locale "Vær" "Weather"

        "other" ->
            pick locale "Annet" "Other"

        _ ->
            value


word : Locale -> String -> String
word locale name =
    case name of
        "next" ->
            pick locale "Neste stopp" "Next stop"

        "later" ->
            pick locale "Senere stopp" "Later stops"

        "finished" ->
            pick locale "Registrerte stopp" "Recorded stops"

        "noRoute" ->
            pick locale "Ingen rute i dag" "No route today"

        "noRouteBody" ->
            pick locale "Du har ingen rute i dag. Spør sentralen om det ikke stemmer." "You have no route today. Ask dispatch if that is wrong."

        "open" ->
            pick locale "Åpne stopp" "Open stop"

        "back" ->
            pick locale "Min rute" "My route"

        "cash" ->
            pick locale "Kontanter ved levering" "Cash on delivery"

        "filesSending" ->
            pick locale "sendes fortsatt" "still being sent"

        "filesWait" ->
            pick locale "Stoppet registreres så snart alt er lagret." "The stop is recorded as soon as everything is stored."

        "filesFailed" ->
            pick locale "Gå tilbake og prøv igjen, eller registrer stoppet uten filene." "Go back and try again, or record the stop without the files."

        "filesWithout" ->
            pick locale "Registrer uten filene" "Record without the files"

        "filesBack" ->
            pick locale "Tilbake" "Go back"

        "instructions" ->
            pick locale "Merknad" "Instructions"

        "proof" ->
            pick locale "Krever bilde og navn" "Needs a photo and a name"

        "code" ->
            pick locale "Krever kode" "Needs a code"

        "arrive" ->
            pick locale "Ankommet" "Arrive"

        "arrived" ->
            pick locale "Ankommet kl." "Arrived at"

        "result" ->
            pick locale "Resultat" "Result"

        "reason" ->
            pick locale "Årsak" "Reason"

        "lateReason" ->
            pick locale "Hvorfor ble det forsinket?" "Why was it late?"

        "recipient" ->
            pick locale "Mottakerens navn" "Recipient's name"

        "parcelsDone" ->
            pick locale "Kolli levert" "Parcels delivered"

        "countMissing" ->
            pick locale "Skriv antall kolli." "Enter the number of parcels."

        "cashCollected" ->
            pick locale "Kontanter innkrevd" "Cash collected"

        "cashPartialHint" ->
            pick locale "Skriv det mottakeren betalte for kolliene som ble levert. La feltet stå tomt hvis ingenting ble betalt." "Enter what the recipient paid for the parcels delivered. Leave it empty if nothing was paid."

        "pin" ->
            pick locale "Kode fra mottakeren" "Code from the recipient"

        "pinHint" ->
            pick locale "Be mottakeren lese opp den firesifrede koden." "Ask the recipient to read out the four-digit code."

        "note" ->
            pick locale "Merknad" "Note"

        "added" ->
            pick locale "Lagt til som bevis" "Added as proof"

        "remove" ->
            pick locale "Fjern" "Remove"

        "record" ->
            pick locale "Registrer resultat" "Record result"

        "recordDelivery" ->
            pick locale "Lever" "Deliver"

        "recordFailed" ->
            pick locale "Registrer ikke levert" "Record not delivered"

        "call" ->
            pick locale "Ring" "Call"

        "needsRoute" ->
            pick locale "Stoppet kan ikke registreres før ruten er ute." "The stop cannot be recorded before the route is out."

        "pending" ->
            pick locale "Venter" "Waiting"

        "arrivedStatus" ->
            pick locale "Ankommet" "Arrived"

        "published" ->
            pick locale "Publisert" "Published"

        "loading" ->
            pick locale "Lasting" "Loading"

        "out" ->
            pick locale "Ute" "Out"

        "completed" ->
            pick locale "Fullført" "Completed"

        "stopNotFound" ->
            pick locale "Fant ikke stoppet på ruten din." "That stop is not on your route."

        _ ->
            name
