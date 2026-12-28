module Copy.Schedule exposing (andMore, confirmedText, copied, cover, dayName, hoursOf, openDay, routeDetail, skippedReason, unconfirmedMark, weekTitle, word)

{-| The texts of the shift schedule (plan screen 16), in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "title" ->
            pick locale "Vaktplan" "Shift schedule"

        "viewLabel" ->
            pick locale "Visning" "View"

        "day" ->
            pick locale "Dag" "Day"

        "week" ->
            pick locale "Uke" "Week"

        "byVehicle" ->
            pick locale "Per bil" "By vehicle"

        "previousWeek" ->
            pick locale "Forrige uke" "Previous week"

        "nextWeek" ->
            pick locale "Neste uke" "Next week"

        "copyWeek" ->
            pick locale "Kopier forrige uke" "Copy last week"

        "weekLabel" ->
            pick locale "Vakter per sjåfør og dag" "Shifts per driver and day"

        "weekLegend" ->
            pick locale "Under navnet står planlagte timer mot kontrakten. Under hver dag står rutene som har en sjåfør på vakt." "Under the name are the planned hours against the contract. Under each day are the routes that have a driver on duty."

        "driverHours" ->
            pick locale "Sjåfør og timer" "Driver and hours"

        "unconfirmedOne" ->
            pick locale "ubekreftet" "not confirmed"

        "vehicleGridLabel" ->
            pick locale "Ruter per bil" "Routes per vehicle"

        "vehiclePages" ->
            pick locale "Biler" "Vehicles"

        "vehicleHint" ->
            pick locale "Flytt en rute til en annen bil. Tiden endres i dagsplanen." "Move a route to another vehicle. Its time is changed in the day plan."

        "routeNotMadeTitle" ->
            pick locale "Ingen rute ble laget" "No route was made"

        "routeNotMadeText" ->
            pick locale "Nye ruter lages i dagsplanen. Her flytter du ruter mellom biler." "New routes are made in the day plan. Here you move routes between vehicles."

        "routeDayTitle" ->
            pick locale "Ruten blir på dagen sin" "The route keeps its day"

        "routeDayText" ->
            pick locale "En rute kjøres den dagen den er planlagt for. Her flytter du ruter mellom biler." "A route runs on the day it is planned for. Here you move routes between vehicles."

        "routeTimeTitle" ->
            pick locale "Ruten har samme tid som før" "The route keeps its time"

        "routeTimeText" ->
            pick locale "Tiden endres i dagsplanen. Her flytter du ruter mellom biler." "The time is changed in the day plan. Here you move routes between vehicles."

        "noVehicleYet" ->
            pick locale "Uten bil" "Without a vehicle"

        "routeStays" ->
            pick locale "Ruten ble ikke flyttet" "The route was not moved"

        "workshop" ->
            pick locale "På verksted" "In the workshop"

        "gridLabel" ->
            pick locale "Vakter per sjåfør" "Shifts per driver"

        "calendarLabel" ->
            pick locale "Velg dag" "Choose a day"

        "driversPages" ->
            pick locale "Sjåfører" "Drivers"

        "depot" ->
            pick locale "Depot" "Depot"

        "confirm" ->
            pick locale "Bekreft vakter" "Confirm shifts"

        "confirming" ->
            pick locale "Bekrefter ..." "Confirming ..."

        "confirmedTitle" ->
            pick locale "Vakter bekreftet" "Shifts confirmed"

        "noneConfirmedTitle" ->
            pick locale "Ingen vakter å bekrefte" "No shifts to confirm"

        "notConfirmedTitle" ->
            pick locale "Vaktene ble ikke bekreftet" "The shifts were not confirmed"

        "refusedTitle" ->
            pick locale "Vakten ble ikke lagret" "The shift was not saved"

        "savedTitle" ->
            pick locale "Vakt lagret" "Shift saved"

        "removedTitle" ->
            pick locale "Vakt slettet" "Shift deleted"

        "today" ->
            pick locale "I dag" "Today"

        "previous" ->
            pick locale "Forrige dag" "Previous day"

        "next" ->
            pick locale "Neste dag" "Next day"

        "cancel" ->
            pick locale "Avbryt" "Cancel"

        "save" ->
            pick locale "Lagre" "Save"

        "deleteTitle" ->
            pick locale "Slette vakten?" "Delete the shift?"

        "deleteBody" ->
            pick locale "Vakten forsvinner fra planen. Det kan ikke angres." "The shift leaves the schedule. It cannot be undone."

        "delete" ->
            pick locale "Slett vakt" "Delete shift"

        "newShift" ->
            pick locale "Ny vakt" "New shift"

        "editShift" ->
            pick locale "Endre vakt" "Edit shift"

        "driver" ->
            pick locale "Sjåfør" "Driver"

        "vehicle" ->
            pick locale "Bil" "Vehicle"

        "noVehicle" ->
            pick locale "Ingen bil" "No vehicle"

        "kind" ->
            pick locale "Type" "Kind"

        "break" ->
            pick locale "Pause" "Break"

        "starts" ->
            pick locale "Starter" "Starts"

        "ends" ->
            pick locale "Slutter" "Ends"

        "fillIn" ->
            pick locale "Fyll ut sjåfør, start og slutt." "Fill in the driver, start and end."

        "chooseDriver" ->
            pick locale "Velg en sjåfør." "Choose a driver."

        "enterTime" ->
            pick locale "Skriv inn dato og klokkeslett." "Enter a date and time."

        "absence" ->
            pick locale "Fravær" "Absence"

        "noDrivers" ->
            pick locale "Ingen aktive sjåfører i dette depotet." "No active drivers in this depot."

        "retry" ->
            pick locale "Prøv igjen" "Try again"

        _ ->
            key


weekTitle : Locale -> Int -> String -> String -> String
weekTitle locale number from to =
    pick locale "Uke " "Week " ++ String.fromInt number ++ ", " ++ from ++ " – " ++ to


dayName : Locale -> Int -> String
dayName locale weekday =
    case weekday of
        1 ->
            pick locale "Man" "Mon"

        2 ->
            pick locale "Tir" "Tue"

        3 ->
            pick locale "Ons" "Wed"

        4 ->
            pick locale "Tor" "Thu"

        5 ->
            pick locale "Fre" "Fri"

        6 ->
            pick locale "Lør" "Sat"

        _ ->
            pick locale "Søn" "Sun"


{-| What stands under a day of the week: the routes with a driver on duty of the routes planned, or the
shifts when no route is planned yet.
-}
cover : Locale -> { a | shifts : Int, routes : Int, covered : Int } -> String
cover locale day =
    if day.routes == 0 then
        if day.shifts == 1 then
            pick locale "1 vakt" "1 shift"

        else
            String.fromInt day.shifts ++ pick locale " vakter" " shifts"

    else
        pick locale
            (String.fromInt day.covered ++ " av " ++ String.fromInt day.routes ++ " dekket")
            (String.fromInt day.covered ++ " of " ++ String.fromInt day.routes ++ " covered")


{-| 1830 of 2250 minutes is `30.5 / 37.5 h`.
-}
hoursOf : Locale -> Int -> Int -> String
hoursOf locale worked contract =
    let
        tenths minutes =
            let
                n =
                    round (toFloat minutes / 6)
            in
            String.fromInt (n // 10)
                ++ (if modBy 10 n == 0 then
                        ""

                    else
                        pick locale "," "." ++ String.fromInt (modBy 10 n)
                   )
    in
    tenths worked ++ " / " ++ tenths contract ++ pick locale " t" " h"


openDay : Locale -> String -> String -> String -> Bool -> String
openDay locale driver day window unconfirmed =
    String.join ", "
        (List.filter (\t -> t /= "")
            [ driver
            , day
            , window
            , if unconfirmed then
                pick locale "ikke bekreftet" "not confirmed"

              else
                ""
            , pick locale "åpne dagen" "open the day"
            ]
        )


routeDetail : Locale -> String -> Int -> String -> String
routeDetail locale driver stops status =
    String.join ", "
        (List.filter (\t -> t /= "")
            [ if driver == "" then
                pick locale "ingen sjåfør" "no driver"

              else
                driver
            , Copy.count locale stops "stopp" "stopp" "stop" "stops"
            , status
            ]
        )


copied : Locale -> Int -> Int -> String
copied locale created skipped =
    String.fromInt created
        ++ (if created == 1 then
                pick locale " vakt er planlagt" " shift is planned"

            else
                pick locale " vakter er planlagt" " shifts are planned"
           )
        ++ (if skipped == 0 then
                "."

            else
                pick locale (", " ++ String.fromInt skipped ++ " ble hoppet over:") (", " ++ String.fromInt skipped ++ " skipped:")
           )


andMore : Locale -> Int -> String
andMore locale n =
    pick locale ("og " ++ String.fromInt n ++ " til") ("and " ++ String.fromInt n ++ " more")


confirmedText : Locale -> Int -> Int -> String
confirmedText locale confirmed skipped =
    let
        base =
            Copy.count locale confirmed "vakt bekreftet." "vakter bekreftet." "shift confirmed." "shifts confirmed."
    in
    if skipped == 0 then
        base

    else
        base ++ " " ++ pick locale (String.fromInt skipped ++ " hoppet over.") (String.fromInt skipped ++ " skipped.")


skippedReason : Locale -> String -> String
skippedReason locale reason =
    case reason of
        "started" ->
            pick locale "har allerede startet" "already started"

        "driverInactive" ->
            pick locale "sjåføren er ikke aktiv" "the driver is not active"

        _ ->
            reason


{-| The mark of a day in the calendar, which is read out as it stands.
-}
unconfirmedMark : Locale -> Int -> String
unconfirmedMark locale n =
    Copy.count locale n "ubekreftet vakt" "ubekreftede vakter" "unconfirmed shift" "unconfirmed shifts"
