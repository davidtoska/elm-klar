module Copy.Plan exposing (addedMessage, amount, buildConsequences, buildMessage, publishConsequences, publishMessage, publishedMessage, reason, routesMark, unplannedMark, word)

{-| The texts of the day plan (screen 10), in Norwegian and English.
-}

import Copy exposing (count, pick)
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

        "noPlate" ->
            pick locale "ingen bil" "no vehicle"

        "readOnly" ->
            pick locale "Dagsplanen er for et annet depot enn ditt. Du kan se den, ikke endre den." "This day plan is for another depot than yours. You can see it, not change it."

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

        "chooseDay" ->
            pick locale "Velg dag" "Choose a day"

        "newRoute" ->
            pick locale "Ny rute" "New route"

        "newRouteHint" ->
            pick locale "Lager en tom ruteutkast for dagen og depotet. Bil og sjåfør kan velges nå eller senere." "Creates an empty draft for this day and depot. Vehicle and driver can be chosen now or later."

        "vehicle" ->
            pick locale "Bil" "Vehicle"

        "driver" ->
            pick locale "Sjåfør" "Driver"

        "anyOne" ->
            pick locale "Velg senere" "Choose later"

        "create" ->
            pick locale "Lag rute" "Create route"

        "cancel" ->
            pick locale "Avbryt" "Cancel"

        "minutesTitle" ->
            pick locale "Minutter per rute" "Minutes per route"

        "minutesLabel" ->
            pick locale "Planlagte minutter per rute: kjøring, pause og stopp med ventetid" "Planned minutes per route: driving, break, and stops with waiting"

        "minDrive" ->
            pick locale "Kjøring" "Driving"

        "minBreak" ->
            pick locale "Pause" "Break"

        "minService" ->
            pick locale "Stopp og venting" "Stops and waiting"

        "keysHint" ->
            pick locale "[ forrige dag, ] neste dag" "[ previous day, ] next day"

        "previousKey" ->
            pick locale "Forrige dag" "Previous day"

        "nextKey" ->
            pick locale "Neste dag" "Next day"

        "keyGroup" ->
            pick locale "Dagsplan" "Day plan"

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
        ("Lager utkast til ruter for " ++ day ++ " av " ++ unplannedMark locale orders ++ ".")
        ("Builds draft routes for " ++ day ++ " from " ++ unplannedMark locale orders ++ ".")


buildConsequences : Locale -> List String
buildConsequences locale =
    [ pick locale "Ledige biler og sjåfører med skift fylles, største bil først." "Free vehicles and drivers with a shift are filled, the largest vehicle first."
    , pick locale "Utkastene kan endres og slettes. Ingenting publiseres." "The drafts can be changed and deleted. Nothing is published."
    ]


publishMessage : Locale -> { day : String, depot : String, drafts : Int } -> String
publishMessage locale plan =
    pick locale
        (count locale plan.drafts "ruteutkast" "ruteutkast" "" ""
            ++ " for "
            ++ plan.depot
            ++ " "
            ++ plan.day
            ++ (if plan.drafts == 1 then
                    " kontrolleres, og publiseres hvis det er gyldig."

                else
                    " kontrolleres, og de gyldige publiseres."
               )
        )
        (count locale plan.drafts "" "" "draft route" "draft routes"
            ++ " of "
            ++ plan.depot
            ++ " on "
            ++ plan.day
            ++ (if plan.drafts == 1 then
                    " is checked, and is published if it is feasible."

                else
                    " are checked, and the feasible ones are published."
               )
        )


publishConsequences : Locale -> List String
publishConsequences locale =
    [ pick locale "Et utkast uten sjåfør, kjøretøy eller stopp, eller som bryter en hard regel, blir stående som utkast. Du får se hvilke og hvorfor." "A draft without a driver, a vehicle or stops, or that breaks a hard rule, stays a draft. You are shown which and why."
    , pick locale "Sjåførene får beskjed og ser rutene sine." "The drivers are told and see their routes."
    ]


publishedMessage : Locale -> Int -> String
publishedMessage locale n =
    count locale n "rute publisert." "ruter publisert." "route published." "routes published."


{-| What a route card counts: its stops, the hard rules it breaks and the late stops.
-}
amount : Locale -> String -> Int -> String
amount locale name n =
    case name of
        "stops" ->
            count locale n "stopp" "stopp" "stop" "stops"

        "violations" ->
            count locale n "brudd" "brudd" "violation" "violations"

        _ ->
            count locale n "forsinket" "forsinkede" "late" "late"


addedMessage : Locale -> String -> String -> Int -> String
addedMessage locale number code position =
    pick locale
        (number ++ " lagt til " ++ code ++ " som stopp " ++ String.fromInt position ++ ".")
        (number ++ " added to " ++ code ++ " as stop " ++ String.fromInt position ++ ".")


unplannedMark : Locale -> Int -> String
unplannedMark locale n =
    count locale n "uplanlagt ordre" "uplanlagte ordrer" "unplanned order" "unplanned orders"


routesMark : Locale -> Int -> String
routesMark locale n =
    count locale n "rute" "ruter" "route" "routes"
