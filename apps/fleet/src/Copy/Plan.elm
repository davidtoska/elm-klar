module Copy.Plan exposing (addedMessage, buildConsequences, buildMessage, publishedMessage, reason, word)

{-| The texts of the day plan (screen 10), in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "title" ->
            pick locale "Dagsplan" "Day plan"

        "previous" ->
            pick locale "Forrige dag" "Previous day"

        "next" ->
            pick locale "Neste dag" "Next day"

        "today" ->
            pick locale "I dag" "Today"

        "depot" ->
            pick locale "Depot" "Depot"

        "routes" ->
            pick locale "Ruter for dagen" "Routes of the day"

        "noRoutes" ->
            pick locale "Ingen ruter ennå for denne dagen." "No routes yet for this day."

        "pool" ->
            pick locale "Uplanlagte ordrer" "Unplanned orders"

        "poolEmpty" ->
            pick locale "Alt som skal leveres denne dagen er planlagt." "Everything due this day is planned."

        "build" ->
            pick locale "Lag utkast til ruter" "Build draft routes"

        "buildConfirm" ->
            pick locale "Lag utkast" "Build drafts"

        "publish" ->
            pick locale "Publiser alle gyldige" "Publish all feasible"

        "publishConfirm" ->
            pick locale "Publiser" "Publish"

        "printAll" ->
            pick locale "Skriv ut alle kjørelister" "Print all run sheets"

        "addTo" ->
            pick locale "Legg til på rute" "Add to route"

        "addSelected" ->
            pick locale "Legg valgte til rute" "Add selected to route"

        "chooseRoute" ->
            pick locale "Velg rute" "Choose a route"

        "moveStops" ->
            pick locale "Flytt stopp" "Move stops"

        "open" ->
            pick locale "Åpne" "Open"

        "stops" ->
            pick locale "stopp" "stops"

        "weight" ->
            pick locale "Vekt" "Weight"

        "volume" ->
            pick locale "Volum" "Volume"

        "km" ->
            pick locale "Kilometer" "Kilometres"

        "ends" ->
            pick locale "Slutt" "Ends"

        "late" ->
            pick locale "forsinkede" "late"

        "violations" ->
            pick locale "brudd" "violations"

        "noDriver" ->
            pick locale "Ingen sjåfør" "No driver"

        "readOnly" ->
            pick locale "Ruten tilhører et annet depot. Du kan se den, ikke endre den." "This route belongs to another depot. You can see it, not change it."

        "colOrder" ->
            pick locale "Ordre" "Order"

        "colCustomer" ->
            pick locale "Kunde" "Customer"

        "colCity" ->
            pick locale "By" "City"

        "colWindow" ->
            pick locale "Vindu" "Window"

        "colWeight" ->
            pick locale "Vekt (kg)" "Weight (kg)"

        "result" ->
            pick locale "Resultat" "Result"

        "madeRoutes" ->
            pick locale "Nye utkast" "New drafts"

        "leftOrders" ->
            pick locale "Ikke planlagt" "Left unplanned"

        "publishedList" ->
            pick locale "Publisert" "Published"

        "skippedList" ->
            pick locale "Hoppet over" "Skipped"

        "close" ->
            pick locale "Lukk" "Close"

        "working" ->
            pick locale "Jobber ..." "Working ..."

        _ ->
            key


reason : Locale -> String -> String
reason locale code =
    case code of
        "noVehicle" ->
            pick locale "ingen ledig bil" "no free vehicle"

        "tooHeavy" ->
            pick locale "for tung for alle ledige biler" "too heavy for every free vehicle"

        "noCooledVehicle" ->
            pick locale "krever kjøling, ingen kjølebil er ledig" "needs cooling, no cooled vehicle is free"

        "noTailLiftVehicle" ->
            pick locale "krever baklem, ingen bil med baklem er ledig" "needs a tail lift, no such vehicle is free"

        "noRegionalTruck" ->
            pick locale "regionalt område, ingen ledig lastebil" "regional area, no free truck"

        "noRoom" ->
            pick locale "ingen plass igjen i de ledige bilene" "no room left in the free vehicles"

        "noDriver" ->
            pick locale "mangler sjåfør" "has no driver"

        "noStops" ->
            pick locale "har ingen stopp" "has no stops"

        "hardViolations" ->
            pick locale "har harde regelbrudd" "has hard rule violations"

        _ ->
            code


buildMessage : Locale -> String -> Int -> String
buildMessage locale day orders =
    pick locale
        ("Lager utkast til ruter for " ++ day ++ " av " ++ String.fromInt orders ++ " uplanlagte ordrer.")
        ("Builds draft routes for " ++ day ++ " from " ++ String.fromInt orders ++ " unplanned orders.")


buildConsequences : Locale -> List String
buildConsequences locale =
    [ pick locale "Ledige biler og sjåfører med skift fylles, største bil først." "Free vehicles and drivers with a shift are filled, the largest vehicle first."
    , pick locale "Utkastene kan endres og slettes. Ingenting publiseres." "The drafts can be changed and deleted. Nothing is published."
    ]


publishedMessage : Locale -> Int -> String
publishedMessage locale n =
    pick locale (String.fromInt n ++ " ruter publisert.") (String.fromInt n ++ " routes published.")


addedMessage : Locale -> String -> String -> Int -> String
addedMessage locale number code position =
    pick locale
        (number ++ " lagt til " ++ code ++ " som stopp " ++ String.fromInt position ++ ".")
        (number ++ " added to " ++ code ++ " as stop " ++ String.fromInt position ++ ".")
