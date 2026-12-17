module Copy.Schedule exposing (confirmedText, skippedReason, word)

{-| The texts of the shift schedule (plan screen 16), in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "title" ->
            pick locale "Vaktplan" "Shift schedule"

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

        "refusedTitle" ->
            pick locale "Vakten ble ikke lagret" "The shift was not saved"

        "savedTitle" ->
            pick locale "Vakt lagret" "Shift saved"

        "removedTitle" ->
            pick locale "Vakt slettet" "Shift deleted"

        "unconfirmed" ->
            pick locale "ubekreftede vakter" "unconfirmed shifts"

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


confirmedText : Locale -> Int -> Int -> String
confirmedText locale confirmed skipped =
    let
        base =
            pick locale (String.fromInt confirmed ++ " vakter bekreftet.") (String.fromInt confirmed ++ " shifts confirmed.")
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
