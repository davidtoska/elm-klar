module Copy.Routes exposing
    ( depotName
    , doneName
    , durationText
    , eastKm
    , lateName
    , loadText
    , moveConfirm
    , moveConsequences
    , moveLabel
    , moveMessage
    , moveTitle
    , moved
    , noRoutes
    , northKm
    , pathName
    , quickFilter
    , remainingName
    , routes
    , schematicTitle
    , searchRoutes
    , statusName
    , stopCount
    , stopStatus
    , unassigned
    , violationBadge
    , violationName
    , violationText
    , violationTitle
    , windowLine
    , word
    )

{-| The texts of the routes list, the route page and the run sheet, in Norwegian and English.
`word` holds the short labels (columns, facts, tiles, titles) by name.
-}

import Copy exposing (pick)
import Klar.Format as Format
import Klar.Locale exposing (Locale)


routes : Locale -> String
routes locale =
    pick locale "Ruter" "Routes"


searchRoutes : Locale -> String
searchRoutes locale =
    pick locale "Søk etter rutekode" "Search by route code"


noRoutes : Locale -> String
noRoutes locale =
    pick locale "Ingen ruter funnet" "No routes found"


unassigned : Locale -> String
unassigned locale =
    pick locale "Ikke tildelt" "Not assigned"


windowLine : Locale -> Int -> String -> String
windowLine locale days from =
    pick locale
        ("Viser ruter planlagt siste " ++ String.fromInt days ++ " dager, fra " ++ from ++ ".")
        ("Showing routes planned in the last " ++ String.fromInt days ++ " days, from " ++ from ++ ".")


quickFilter : Locale -> String -> String
quickFilter locale name =
    case name of
        "violations" ->
            pick locale "Med regelbrudd" "With rule violations"

        "today" ->
            pick locale "I dag" "Today"

        "out" ->
            pick locale "Ute" "Out"

        _ ->
            pick locale "Alle" "All"


violationBadge : Locale -> Int -> String
violationBadge locale count =
    if count == 1 then
        pick locale "1 regelbrudd" "1 violation"

    else
        pick locale (String.fromInt count ++ " regelbrudd") (String.fromInt count ++ " violations")


{-| The route's states, as words.
-}
statusName : Locale -> String -> String
statusName locale value =
    case value of
        "draft" ->
            pick locale "Utkast" "Draft"

        "published" ->
            pick locale "Publisert" "Published"

        "loading" ->
            pick locale "Lasting" "Loading"

        "out" ->
            pick locale "Ute" "Out"

        "completed" ->
            pick locale "Fullført" "Completed"

        "cancelled" ->
            pick locale "Kansellert" "Cancelled"

        other ->
            other


stopStatus : Locale -> String -> String
stopStatus locale value =
    case value of
        "pending" ->
            pick locale "Venter" "Pending"

        "arrived" ->
            pick locale "Ankommet" "Arrived"

        "delivered" ->
            pick locale "Levert" "Delivered"

        "partial" ->
            pick locale "Delvis levert" "Partly delivered"

        "failed" ->
            pick locale "Mislyktes" "Failed"

        "skipped" ->
            pick locale "Hoppet over" "Skipped"

        other ->
            other


{-| The button of a move: the verb for going to this state.
-}
moveLabel : Locale -> String -> String
moveLabel locale to =
    case to of
        "published" ->
            pick locale "Publiser" "Publish"

        "draft" ->
            pick locale "Tilbake til utkast" "Back to draft"

        "loading" ->
            pick locale "Start lasting" "Start loading"

        "out" ->
            pick locale "Send ut" "Send out"

        "completed" ->
            pick locale "Fullfør" "Complete"

        _ ->
            pick locale "Kanseller ruten" "Cancel the route"


moveTitle : Locale -> String -> String
moveTitle locale to =
    moveLabel locale to


moveMessage : Locale -> String -> String -> String
moveMessage locale code to =
    pick locale
        ("Rute " ++ code ++ " går til " ++ String.toLower (statusName locale to) ++ ". Serveren sjekker reglene.")
        ("Route " ++ code ++ " goes to " ++ String.toLower (statusName locale to) ++ ". The server checks the rules.")


moveConsequences : Locale -> String -> List String
moveConsequences locale to =
    case to of
        "published" ->
            [ pick locale "Mottakerne får melding om planlagt levering." "The recipients get a message about the planned delivery." ]

        "draft" ->
            [ pick locale "Ruten kan endres igjen." "The route can be changed again." ]

        "loading" ->
            [ pick locale "Ordrene på ruten settes til sendt ut. Du trenger en ledig lasterampe og et bekreftet skift." "The orders on the route become dispatched. It needs a free loading bay and a confirmed shift." ]

        "out" ->
            [ pick locale "Ruten starter og mottakerne får melding." "The route starts and the recipients get a message." ]

        "completed" ->
            [ pick locale "Alle stopp må være registrert." "Every stop must be recorded." ]

        _ ->
            [ pick locale "Stoppene fjernes og ordrene blir ledige igjen. Dette kan ikke angres." "The stops are removed and the orders become unplanned again. This cannot be undone." ]


moveConfirm : Locale -> String -> String
moveConfirm locale to =
    moveLabel locale to


moved : Locale -> String -> String -> String
moved locale code status =
    pick locale ("Rute " ++ code ++ " er nå " ++ String.toLower (statusName locale status) ++ ".") ("Route " ++ code ++ " is now " ++ String.toLower (statusName locale status) ++ ".")


schematicTitle : Locale -> String
schematicTitle locale =
    pick locale "Skjematisk kart over ruten" "Schematic map of the route"


eastKm : Locale -> String
eastKm locale =
    pick locale "Øst fra depot (km)" "East of the depot (km)"


northKm : Locale -> String
northKm locale =
    pick locale "Nord fra depot (km)" "North of the depot (km)"


pathName : Locale -> String
pathName locale =
    pick locale "Rute" "Route"


depotName : Locale -> String
depotName locale =
    pick locale "Depot" "Depot"


doneName : Locale -> String
doneName locale =
    pick locale "Utført" "Done"


remainingName : Locale -> String
remainingName locale =
    pick locale "Gjenstår" "Remaining"


lateName : Locale -> String
lateName locale =
    pick locale "For sen" "Late"


stopCount : Locale -> Int -> String
stopCount locale count =
    Copy.count locale count "stopp" "stopp" "stop" "stops"


{-| "640 of 800 kg".
-}
loadText : Locale -> Int -> Int -> String -> String
loadText locale used capacity unit =
    Format.int locale used ++ pick locale " av " " of " ++ Format.int locale capacity ++ " " ++ unit


{-| Minutes as hours and minutes: 125 is "2 t 5 min" or "2 h 5 min".
-}
durationText : Locale -> Int -> String
durationText locale minutes =
    let
        hours =
            minutes // 60

        rest =
            modBy 60 minutes

        h =
            pick locale "t" "h"
    in
    if hours == 0 then
        String.fromInt rest ++ " min"

    else
        String.fromInt hours ++ " " ++ h ++ " " ++ String.fromInt rest ++ " min"


{-| The name of a rule, as its text (`violationText`) has the reason: one or two words for a title or a list.
-}
violationName : Locale -> String -> String
violationName locale code =
    case code of
        "capacityWeight" ->
            pick locale "Vekt" "Weight"

        "capacityVolume" ->
            pick locale "Volum" "Volume"

        "licence" ->
            pick locale "Førerkort" "Licence"

        "coldChain" ->
            pick locale "Kjølekjede" "Cold chain"

        "tailLift" ->
            pick locale "Bakløfter" "Tail lift"

        "range" ->
            pick locale "Rekkevidde" "Range"

        "dailyDriving" ->
            pick locale "Daglig kjøretid" "Daily driving time"

        "weeklyDriving" ->
            pick locale "Ukentlig kjøretid" "Weekly driving time"

        "shiftLength" ->
            pick locale "Skiftlengde" "Shift length"

        "vehicleUnavailable" ->
            pick locale "Kjøretøyet er opptatt" "Vehicle unavailable"

        "driverUnavailable" ->
            pick locale "Sjåføren er borte" "Driver unavailable"

        "doubleBooked" ->
            pick locale "Dobbelt satt opp" "Double booked"

        "late" ->
            pick locale "For sent" "Late"

        "longWait" ->
            pick locale "Lang venting" "Long wait"

        "depotClosed" ->
            pick locale "Depotet er stengt" "Depot closed"

        other ->
            other


violationTitle : Locale -> Bool -> String
violationTitle locale hard =
    if hard then
        pick locale "Regelbrudd" "Rule violation"

    else
        pick locale "Advarsel" "Warning"


{-| One broken rule in words: what the rule is and what it found. `seq` and `order` name the stop,
`minutes` the length, `other` the other route.
-}
violationText : Locale -> { a | code : String, seq : Int, order : String, minutes : Int, other : String } -> String
violationText locale v =
    let
        stop =
            pick locale ("Stopp " ++ String.fromInt v.seq ++ " (" ++ v.order ++ ")") ("Stop " ++ String.fromInt v.seq ++ " (" ++ v.order ++ ")")

        mins =
            durationText locale v.minutes
    in
    case v.code of
        "capacityWeight" ->
            pick locale "Lasten er tyngre enn kjøretøyet tåler." "The load is heavier than the vehicle can carry."

        "capacityVolume" ->
            pick locale "Lasten tar mer plass enn kjøretøyet har." "The load takes more room than the vehicle has."

        "licence" ->
            pick locale "Sjåførens førerkort dekker ikke kjøretøyet, eller det er utløpt." "The driver's licence does not cover the vehicle, or it has expired."

        "coldChain" ->
            stop ++ pick locale ": kjølevare uten kjølebil eller sjåfør med kjølekjedekurs." ": a chilled order needs a cooled vehicle and a cold-chain driver."

        "tailLift" ->
            stop ++ pick locale ": ordren trenger bakløfter, og kjøretøyet har ingen." ": the order needs a tail lift and the vehicle has none."

        "range" ->
            pick locale "Ruten er lengre enn kjøretøyets rekkevidde tillater." "The route is longer than the vehicle's range allows."

        "dailyDriving" ->
            pick locale ("Kjøretid " ++ mins ++ " er over grensen for én dag.") ("Driving time " ++ mins ++ " is over the daily limit.")

        "weeklyDriving" ->
            pick locale ("Kjøretid " ++ mins ++ " denne uken er over grensen.") ("Driving time " ++ mins ++ " this week is over the limit.")

        "shiftLength" ->
            pick locale ("Skiftet blir " ++ mins ++ ", lengre enn tillatt eller utenfor sjåførens skift.") ("The shift becomes " ++ mins ++ ", longer than allowed or outside the driver's shift.")

        "vehicleUnavailable" ->
            pick locale "Kjøretøyet er på verksted eller utrangert." "The vehicle is in the workshop or retired."

        "driverUnavailable" ->
            pick locale "Sjåføren er borte eller ikke aktiv." "The driver is absent or not active."

        "doubleBooked" ->
            pick locale ("Sjåføren eller kjøretøyet er også satt opp på rute " ++ v.other ++ ".") ("The driver or vehicle is also booked on route " ++ v.other ++ ".")

        "late" ->
            stop ++ pick locale (": ankommer " ++ mins ++ " etter vinduet.") (": arrives " ++ mins ++ " after the window.")

        "longWait" ->
            stop ++ pick locale (": sjåføren venter " ++ mins ++ " på vinduet.") (": the driver waits " ++ mins ++ " for the window.")

        "depotClosed" ->
            pick locale ("Ruten er tilbake " ++ mins ++ " etter at depotet stenger.") ("The route is back " ++ mins ++ " after the depot closes.")

        other ->
            other


{-| Short labels by name: columns, facts, tiles and titles of the route page and the run sheet.
-}
word : Locale -> String -> String
word locale key =
    case key of
        "back" ->
            pick locale "Tilbake til ruter" "Back to routes"

        "code" ->
            pick locale "Kode" "Code"

        "day" ->
            pick locale "Dato" "Day"

        "driver" ->
            pick locale "Sjåfør" "Driver"

        "vehicle" ->
            pick locale "Kjøretøy" "Vehicle"

        "stops" ->
            pick locale "Stopp" "Stops"

        "kilometres" ->
            pick locale "Kilometer" "Kilometres"

        "violations" ->
            pick locale "Regelbrudd" "Rule violations"

        "lateStops" ->
            pick locale "Forsinket" "Late"

        "depot" ->
            pick locale "Depot" "Depot"

        "shift" ->
            pick locale "Skift" "Shift"

        "departs" ->
            pick locale "Avgang" "Departure"

        "returns" ->
            pick locale "Tilbake" "Back at"

        "note" ->
            pick locale "Merknad" "Note"

        "tileDriving" ->
            pick locale "Kjøring" "Driving"

        "tileService" ->
            pick locale "Lasting og lossing" "Service"

        "tileWaiting" ->
            pick locale "Venting" "Waiting"

        "tileBreak" ->
            pick locale "Pause" "Break"

        "tileStops" ->
            pick locale "Stopp utført" "Stops done"

        "state" ->
            pick locale "Status" "Status"

        "factsTitle" ->
            pick locale "Om ruten" "About the route"

        "load" ->
            pick locale "Last mot kapasitet" "Load against capacity"

        "loadWeight" ->
            pick locale "Vekt" "Weight"

        "loadVolume" ->
            pick locale "Volum" "Volume"

        "stopsTitle" ->
            pick locale "Stopp i rekkefølge" "Stops in sequence"

        "schematic" ->
            pick locale "Skjema" "Schematic"

        "history" ->
            pick locale "Historikk" "History"

        "noHistory" ->
            pick locale "Ingen historikk ennå." "No history yet."

        "noStops" ->
            pick locale "Ruten har ingen stopp." "The route has no stops."

        "noViolations" ->
            pick locale "Ingen regelbrudd." "No rule violations."

        "colSeq" ->
            pick locale "Nr." "No."

        "colOrder" ->
            pick locale "Ordre" "Order"

        "colCustomer" ->
            pick locale "Kunde" "Customer"

        "colCity" ->
            pick locale "By" "City"

        "colWindow" ->
            pick locale "Vindu" "Window"

        "colPlanned" ->
            pick locale "Planlagt" "Planned"

        "colEta" ->
            pick locale "Estimert" "Estimated"

        "colActual" ->
            pick locale "Faktisk" "Actual"

        "colLate" ->
            pick locale "Min. sen" "Min. late"

        "colOnTime" ->
            pick locale "I rute" "On time"

        "colWeight" ->
            pick locale "Vekt (kg)" "Weight (kg)"

        "colCounted" ->
            pick locale "Kolli talt" "Parcels counted"

        "colParcels" ->
            pick locale "Kolli" "Parcels"

        "onTime" ->
            pick locale "I tide" "On time"

        "late" ->
            pick locale "Forsinket" "Late"

        "notYet" ->
            pick locale "Ikke ennå" "Not yet"

        "print" ->
            pick locale "Skriv ut kjøreliste" "Print run sheet"

        "sequence" ->
            pick locale "Endre rekkefølge" "Edit sequence"

        "printNow" ->
            pick locale "Skriv ut" "Print"

        "runSheet" ->
            pick locale "Kjøreliste" "Run sheet"

        "loadingOrder" ->
            pick locale "Lastes i denne rekkefølgen: siste stopp først, første stopp øverst i bilen." "Load in this order: the last stop first, the first stop nearest the door."

        "recipient" ->
            pick locale "Mottaker" "Recipient"

        "phone" ->
            pick locale "Telefon" "Phone"

        "address" ->
            pick locale "Adresse" "Address"

        "failed" ->
            pick locale "Flyttingen mislyktes" "The move failed"

        "shiftConfirmed" ->
            pick locale "Bekreftet" "Confirmed"

        "shiftPlanned" ->
            pick locale "Planlagt" "Planned"

        "shiftWorked" ->
            pick locale "Arbeidet" "Worked"

        "shiftCancelled" ->
            pick locale "Kansellert" "Cancelled"

        "shiftNone" ->
            pick locale "Ikke tildelt" "Not assigned"

        other ->
            other
