module Copy.CloseOut exposing (checkOf, checkSaved, closedBy, item, lastReading, moved, parcels, startReading, tooFar, word)

{-| The texts of the vehicle check and the close-out (D1), in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


checkOf : Locale -> String -> String
checkOf locale plate =
    pick locale ("Gå rundt " ++ plate ++ " og kryss av det du har sett på.") ("Walk round " ++ plate ++ " and tick what you have looked at.")


lastReading : Locale -> String -> String
lastReading locale km =
    pick locale ("Siste kjente stand er " ++ km ++ " km.") ("The last known reading is " ++ km ++ " km.")


startReading : Locale -> String -> String -> String
startReading locale start planned =
    pick locale ("Ruten startet på " ++ start ++ " km og er planlagt til " ++ planned ++ " km.") ("The route started at " ++ start ++ " km and is planned to be " ++ planned ++ " km.")


tooFar : Locale -> String -> String -> String
tooFar locale driven planned =
    pick locale
        ("Det gir " ++ driven ++ " km på ruten, og planen var " ++ planned ++ " km. Kontroller tallet.")
        ("That makes " ++ driven ++ " km for the route, and the plan was " ++ planned ++ " km. Check the number.")


parcels : Locale -> Int -> String
parcels locale count =
    pick locale
        (String.fromInt count ++ " kolli")
        (if count == 1 then
            "1 parcel"

         else
            String.fromInt count ++ " parcels"
        )


closedBy : Locale -> String -> String -> String
closedBy locale name at =
    pick locale ("Gjort opp av " ++ name ++ " " ++ at) ("Closed out by " ++ name ++ " " ++ at)


checkSaved : Locale -> String -> String
checkSaved locale state =
    if state == "unsafe" then
        pick locale "Feilen er meldt til sentralen og verkstedet." "The defect is reported to dispatch and the workshop."

    else
        pick locale "Kontrollen er lagret." "The check is saved."


moved : Locale -> String -> String
moved locale to =
    if to == "out" then
        pick locale "Ruten er startet. God tur!" "The route has started. Drive safely!"

    else
        pick locale "Ruten er fullført." "The route is completed."


item : Locale -> String -> String
item locale name =
    case name of
        "lights" ->
            pick locale "Lys og blinklys" "Lights and indicators"

        "tyres" ->
            pick locale "Dekk og hjul" "Tyres and wheels"

        "brakes" ->
            pick locale "Bremser" "Brakes"

        "mirrors" ->
            pick locale "Speil og ruter" "Mirrors and windows"

        "fluids" ->
            pick locale "Olje, kjølevæske og spylervæske" "Oil, coolant and washer fluid"

        "body" ->
            pick locale "Karosseri og dører" "Body and doors"

        "loadSecuring" ->
            pick locale "Lastsikring" "Load securing"

        "safetyKit" ->
            pick locale "Varseltrekant, vest og førstehjelp" "Warning triangle, vest and first aid"

        _ ->
            name


word : Locale -> String -> String
word locale name =
    case name of
        "check" ->
            pick locale "Kjøretøykontroll" "Vehicle check"

        "closeOut" ->
            pick locale "Oppgjør" "Close-out"

        "beforeYouLeave" ->
            pick locale "Før du kjører" "Before you leave"

        "checkIntro" ->
            pick locale "Kontroller kjøretøyet før ruten kan starte." "Check the vehicle before the route can start."

        "checkOpen" ->
            pick locale "Kontroller kjøretøyet" "Check the vehicle"

        "checkOk" ->
            pick locale "Kjøretøyet er kontrollert og klart." "The vehicle is checked and ready."

        "waitLoading" ->
            pick locale "Du kan starte når sentralen har satt ruten til lasting." "You can start when dispatch has set the route to loading."

        "checkUnsafe" ->
            pick locale "Kjøretøyet er meldt som ikke trygt å kjøre. Vent til sentralen gir deg et annet." "The vehicle is reported not safe to drive. Wait until dispatch gives you another."

        "start" ->
            pick locale "Start ruten" "Start the route"

        "backAtDepot" ->
            pick locale "Tilbake på depotet" "Back at the depot"

        "closeOutIntro" ->
            pick locale "Alle stopp er registrert. Lever kontanter og returkolli, og gjør opp ruten." "Every stop is recorded. Hand in the cash and the returned parcels, and close out the route."

        "closeOutOpen" ->
            pick locale "Gjør opp ruten" "Close out the route"

        "complete" ->
            pick locale "Fullfør ruten" "Complete the route"

        "closedOut" ->
            pick locale "Ruten er gjort opp." "The route is closed out."

        "items" ->
            pick locale "Kontrollert" "Checked"

        "all" ->
            pick locale "Alt" "All of it"

        "odometerStart" ->
            pick locale "Kilometerstand ved start" "Odometer at the start"

        "odometerEnd" ->
            pick locale "Kilometerstand ved slutt" "Odometer at the end"

        "defects" ->
            pick locale "Feil" "Defects"

        "odometer" ->
            pick locale "Kilometerstand" "Odometer"

        "defect" ->
            pick locale "Fant du en feil?" "Did you find a defect?"

        "none" ->
            pick locale "Nei" "No"

        "minor" ->
            pick locale "Ja, men kjøretøyet er trygt å kjøre" "Yes, but the vehicle is safe to drive"

        "unsafe" ->
            pick locale "Ja, og kjøretøyet er ikke trygt å kjøre" "Yes, and the vehicle is not safe to drive"

        "minorShort" ->
            pick locale "Mindre feil" "Minor defect"

        "unsafeShort" ->
            pick locale "Ikke trygt å kjøre" "Not safe to drive"

        "noDefect" ->
            pick locale "Ingen feil" "No defect"

        "defectText" ->
            pick locale "Beskriv feilen" "Describe the defect"

        "unsafeNote" ->
            pick locale "Ruten kan ikke starte med dette kjøretøyet. Sentralen og verkstedet får beskjed." "The route cannot start with this vehicle. Dispatch and the workshop are told."

        "saveCheck" ->
            pick locale "Lagre kontrollen" "Save the check"

        "report" ->
            pick locale "Meld feilen" "Report the defect"

        "notNow" ->
            pick locale "Kjøretøyet kontrolleres før ruten drar. Denne ruten har allerede dratt." "The vehicle is checked before the route leaves. This route has already left."

        "inWorkshop" ->
            pick locale "Kjøretøyet er på verksted. Sentralen må gi ruten et annet." "The vehicle is in the workshop. Dispatch must give the route another."

        "cashExpected" ->
            pick locale "Kontanter innkrevd på ruten" "Cash collected on the route"

        "cashHanded" ->
            pick locale "Kontanter levert" "Cash handed in"

        "returns" ->
            pick locale "Kolli levert tilbake" "Parcels brought back"

        "noReturns" ->
            pick locale "Ingen kolli skal tilbake." "No parcels to bring back."

        "missing" ->
            pick locale "Kolli som mangler" "Parcels missing"

        "driven" ->
            pick locale "Kjørt" "Driven"

        "note" ->
            pick locale "Merknad" "Note"

        "noteHint" ->
            pick locale "Må fylles ut når kontanter avviker eller kolli mangler." "Needed when the cash differs or parcels are missing."

        "save" ->
            pick locale "Gjør opp og fullfør" "Close out and complete"

        "openStops" ->
            pick locale "Ruten har stopp som ikke er registrert. Registrer dem først." "The route has stops that are not recorded. Record them first."

        "notOut" ->
            pick locale "Ruten gjøres opp når den er ute og alle stopp er registrert." "A route is closed out once it is out and every stop is recorded."

        "startAndEnd" ->
            pick locale "Kontroll og oppgjør" "Check and close-out"

        "noCheck" ->
            pick locale "Ikke kontrollert ennå" "Not checked yet"

        "notClosed" ->
            pick locale "Ikke gjort opp ennå" "Not closed out yet"

        "workOrder" ->
            pick locale "Arbeidsordre" "Work order"

        "backToRoute" ->
            pick locale "Ruten" "The route"

        _ ->
            name
