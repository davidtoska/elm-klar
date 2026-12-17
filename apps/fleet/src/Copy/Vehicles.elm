module Copy.Vehicles exposing
    ( created
    , kindName
    , orderKind
    , orderStatus
    , planKind
    , reason
    , retired
    , saved
    , statusName
    , word
    )

{-| The texts of the vehicle screens (plan screens 20-22), in Norwegian and English.
-}

import Api.Vehicles exposing (Plan)
import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "title" ->
            pick locale "Kjøretøy" "Vehicles"

        "new" ->
            pick locale "Nytt kjøretøy" "New vehicle"

        "edit" ->
            pick locale "Rediger kjøretøy" "Edit vehicle"

        "back" ->
            pick locale "Kjøretøy" "Vehicles"

        "cancel" ->
            pick locale "Avbryt" "Cancel"

        "save" ->
            pick locale "Lagre" "Save"

        "create" ->
            pick locale "Opprett" "Create"

        "search" ->
            pick locale "Søk i kjøretøy" "Search vehicles"

        "noVehicles" ->
            pick locale "Ingen kjøretøy" "No vehicles"

        "tryAnother" ->
            pick locale "Prøv et annet søk eller filter." "Try another search or filter."

        "statusFilter" ->
            pick locale "Status" "Status"

        "allStatuses" ->
            pick locale "Alle statuser" "All statuses"

        "allKinds" ->
            pick locale "Alle typer" "All kinds"

        "serviceDue" ->
            pick locale "Service snart" "Service due"

        "plate" ->
            pick locale "Skilt" "Plate"

        "depot" ->
            pick locale "Depot" "Depot"

        "kind" ->
            pick locale "Type" "Kind"

        "model" ->
            pick locale "Modell" "Model"

        "capacity" ->
            pick locale "Kapasitet (kg)" "Capacity (kg)"

        "capacityKg" ->
            pick locale "Lastekapasitet (kg)" "Load capacity (kg)"

        "capacityL" ->
            pick locale "Volum (liter)" "Volume (litres)"

        "minLicence" ->
            pick locale "Krever førerkort" "Licence needed"

        "cooled" ->
            pick locale "Kjølt" "Cooled"

        "regulated" ->
            pick locale "Kjøre- og hviletid" "Driving-time rules"

        "tailLift" ->
            pick locale "Løftegulv" "Tail lift"

        "range" ->
            pick locale "Rekkevidde (km)" "Range (km)"

        "odometer" ->
            pick locale "Kilometerstand" "Odometer (km)"

        "kmCost" ->
            pick locale "Kostnad per km" "Cost per km"

        "dayCost" ->
            pick locale "Kostnad per dag" "Cost per day"

        "nextService" ->
            pick locale "Neste service" "Next service"

        "status" ->
            pick locale "Status" "Status"

        "registeredOn" ->
            pick locale "Registrert" "Registered"

        "detailsSection" ->
            pick locale "Kjøretøyet" "The vehicle"

        "loadSection" ->
            pick locale "Last og utstyr" "Load and equipment"

        "costSection" ->
            pick locale "Kilometerstand og kostnader" "Odometer and costs"

        "tabOverview" ->
            pick locale "Oversikt" "Overview"

        "tabMaintenance" ->
            pick locale "Vedlikehold" "Maintenance"

        "tabOrders" ->
            pick locale "Arbeidsordre" "Work orders"

        "tabUse" ->
            pick locale "Bruk" "Use"

        "tabHistory" ->
            pick locale "Historikk" "History"

        "plans" ->
            pick locale "Vedlikeholdsplaner" "Maintenance plans"

        "noPlans" ->
            pick locale "Ingen planer" "No plans"

        "noOrders" ->
            pick locale "Ingen arbeidsordre" "No work orders"

        "planTitle" ->
            pick locale "Plan" "Plan"

        "planKind" ->
            pick locale "Type" "Kind"

        "planReason" ->
            pick locale "Intervall" "Interval"

        "nextDueOn" ->
            pick locale "Neste dato" "Next date"

        "nextDueKm" ->
            pick locale "Neste km" "Next km"

        "number" ->
            pick locale "Nummer" "Number"

        "dueOn" ->
            pick locale "Frist" "Due"

        "inWorkshop" ->
            pick locale "På verksted" "In the workshop"

        "kmPerWeek" ->
            pick locale "Kilometer per uke" "Kilometres per week"

        "loadPerWeek" ->
            pick locale "Gjennomsnittlig lastgrad (%)" "Average load (%)"

        "workshopDays" ->
            pick locale "Verkstedsdager" "Workshop days"

        "useChart" ->
            pick locale "Kilometer per uke" "Kilometres per week"

        "noUse" ->
            pick locale "Ingen bruk i perioden." "No use in the period."

        "week" ->
            pick locale "Uke" "Week"

        "trail" ->
            pick locale "Historikk" "History"

        "retire" ->
            pick locale "Utrangér" "Retire"

        "retireTitle" ->
            pick locale "Utrangere kjøretøyet?" "Retire this vehicle?"

        "retireBody" ->
            pick locale "Kjøretøyet kan ikke lenger settes på ruter. Historikken beholdes." "The vehicle can no longer be put on routes. Its history stays."

        "unsavedFlag" ->
            pick locale "Ikke lagret" "Not saved"

        "conflictTitle" ->
            pick locale "Noen andre har endret kjøretøyet" "Someone else changed this vehicle"

        "conflictBody" ->
            pick locale "Hent den siste versjonen og gjør endringen på nytt." "Take in the latest version and make your change again."

        "takeLatest" ->
            pick locale "Hent siste versjon" "Take the latest"

        "yes" ->
            pick locale "Ja" "Yes"

        "no" ->
            pick locale "Nei" "No"

        "none" ->
            pick locale "Ingen" "None"

        -- the field names the history shows
        "depotId" ->
            pick locale "Depot" "Depot"

        "capacityG" ->
            pick locale "Lastekapasitet (g)" "Load capacity (g)"

        "rangeKm" ->
            pick locale "Rekkevidde (km)" "Range (km)"

        "odometerKm" ->
            pick locale "Kilometerstand" "Odometer (km)"

        "kmMinor" ->
            pick locale "Kostnad per km (øre)" "Cost per km (øre)"

        "dayMinor" ->
            pick locale "Kostnad per dag (øre)" "Cost per day (øre)"

        _ ->
            key


statusName : Locale -> String -> String
statusName locale value =
    case value of
        "in_service" ->
            pick locale "I drift" "In service"

        "workshop" ->
            pick locale "På verksted" "In the workshop"

        "retired" ->
            pick locale "Utrangert" "Retired"

        _ ->
            value


kindName : Locale -> String -> String
kindName locale value =
    case value of
        "cargo_bike" ->
            pick locale "Lastesykkel" "Cargo bike"

        "van" ->
            pick locale "Varebil" "Van"

        "electric_van" ->
            pick locale "Elektrisk varebil" "Electric van"

        "box_truck" ->
            pick locale "Kassebil" "Box truck"

        "truck" ->
            pick locale "Lastebil" "Truck"

        "reefer_van" ->
            pick locale "Kjølebil (vare)" "Refrigerated van"

        "reefer_truck" ->
            pick locale "Kjølebil (lastebil)" "Refrigerated truck"

        _ ->
            value


planKind : Locale -> String -> String
planKind locale value =
    case value of
        "service" ->
            pick locale "Service" "Service"

        "cooling_unit" ->
            pick locale "Kjøleaggregat" "Cooling unit"

        "tachograph" ->
            pick locale "Fartsskriver" "Tachograph"

        "tyres" ->
            pick locale "Dekk" "Tyres"

        "inspection" ->
            pick locale "Kontroll" "Inspection"

        _ ->
            value


orderKind : Locale -> String -> String
orderKind locale value =
    case value of
        "planned" ->
            pick locale "Planlagt" "Planned"

        "repair" ->
            pick locale "Reparasjon" "Repair"

        "inspection" ->
            pick locale "Kontroll" "Inspection"

        _ ->
            value


orderStatus : Locale -> String -> String
orderStatus locale value =
    case value of
        "open" ->
            pick locale "Åpen" "Open"

        "scheduled" ->
            pick locale "Booket" "Scheduled"

        "in_progress" ->
            pick locale "Pågår" "In progress"

        "done" ->
            pick locale "Ferdig" "Done"

        "cancelled" ->
            pick locale "Avbrutt" "Cancelled"

        _ ->
            value


{-| What a plan asks for, in words: "every 180 days or 30 000 km, whichever comes first".
-}
reason : Locale -> Plan -> String
reason locale plan =
    case ( plan.everyDays, plan.everyKm ) of
        ( Just days, Just km ) ->
            pick locale
                ("Hver " ++ String.fromInt days ++ ". dag eller " ++ spaced km ++ " km, det som kommer først")
                ("Every " ++ String.fromInt days ++ " days or " ++ spaced km ++ " km, whichever comes first")

        ( Just days, Nothing ) ->
            pick locale ("Hver " ++ String.fromInt days ++ ". dag") ("Every " ++ String.fromInt days ++ " days")

        ( Nothing, Just km ) ->
            pick locale ("Hver " ++ spaced km ++ " km") ("Every " ++ spaced km ++ " km")

        ( Nothing, Nothing ) ->
            pick locale "Faste datoer" "Fixed dates"


spaced : Int -> String
spaced n =
    if n >= 1000 then
        String.fromInt (n // 1000) ++ "\u{00A0}" ++ String.padLeft 3 '0' (String.fromInt (modBy 1000 n))

    else
        String.fromInt n


created : Locale -> String -> String
created locale plate =
    pick locale ("Kjøretøyet " ++ plate ++ " er opprettet.") ("Vehicle " ++ plate ++ " is created.")


saved : Locale -> String -> String
saved locale plate =
    pick locale ("Kjøretøyet " ++ plate ++ " er lagret.") ("Vehicle " ++ plate ++ " is saved.")


retired : Locale -> String -> String
retired locale plate =
    pick locale ("Kjøretøyet " ++ plate ++ " er utrangert.") ("Vehicle " ++ plate ++ " is retired.")
