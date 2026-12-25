module Copy.Sequence exposing (crewMeta, crewReason, publishBlocked, saved, stepLabel, title, word)

{-| The texts of the sequence editor (plan screen 11), in Norwegian and English. `word` holds the
short labels by name.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


title : Locale -> String -> String
title locale code =
    pick locale ("Stopprekkefølge for " ++ code) ("Stop sequence of " ++ code)


saved : Locale -> String -> String
saved locale code =
    pick locale ("Rute " ++ code ++ " er lagret.") ("Route " ++ code ++ " is saved.")


{-| The name of an undo step: what the change did.
-}
stepLabel : Locale -> String -> String -> String
stepLabel locale step number =
    case step of
        "move" ->
            pick locale ("Flyttet " ++ number) ("Moved " ++ number)

        "add" ->
            pick locale ("La til " ++ number) ("Added " ++ number)

        "remove" ->
            pick locale ("Fjernet " ++ number) ("Removed " ++ number)

        "driver" ->
            pick locale "Byttet sjåfør" "Changed the driver"

        "propose" ->
            pick locale "Brukte forslaget" "Accepted the proposal"

        _ ->
            pick locale "Byttet kjøretøy" "Changed the vehicle"


{-| Why Publish cannot be pressed now, or `Nothing` when it can.
-}
publishBlocked : Locale -> { status : String, dirty : Bool, hard : List String, canDispatch : Bool, crew : Bool } -> Maybe String
publishBlocked locale state =
    if not state.canDispatch then
        Just (pick locale "Rollen din kan ikke publisere ruter." "Your role may not publish routes.")

    else if state.status /= "draft" then
        Just (pick locale "Bare et utkast kan publiseres." "Only a draft can be published.")

    else if state.dirty then
        Just (pick locale "Lagre endringene før du publiserer." "Save the changes before publishing.")

    else if not state.crew then
        Just (pick locale "Ruten trenger sjåfør og kjøretøy før den kan publiseres." "The route needs a driver and a vehicle before it can be published.")

    else if not (List.isEmpty state.hard) then
        Just (pick locale ("Ruten bryter harde regler: " ++ String.join ", " state.hard ++ ".") ("The route breaks hard rules: " ++ String.join ", " state.hard ++ "."))

    else
        Nothing


{-| Why a driver or a vehicle is not free, or "" when it is.
-}
crewReason : Locale -> { crew | reason : String, route : String } -> String
crewReason locale crew =
    case crew.reason of
        "onRoute" ->
            pick locale ("på rute " ++ crew.route) ("on route " ++ crew.route)

        "absent" ->
            pick locale "borte" "absent"

        "inactive" ->
            pick locale "ikke aktiv" "not active"

        "workshop" ->
            pick locale "på verksted" "in the workshop"

        "retired" ->
            pick locale "utrangert" "retired"

        "workOrder" ->
            pick locale "verkstedtime" "workshop booked"

        _ ->
            ""


{-| What a driver or vehicle option says beside its name: the capacity and equipment of a
vehicle, and why one that is not free cannot be chosen.
-}
crewMeta : Locale -> { reason : String, route : String, capacityG : Int, cooled : Bool, tailLift : Bool, tooSmall : Bool } -> String
crewMeta locale crew =
    let
        why =
            crewReason locale crew

        facts =
            List.filterMap identity
                [ if crew.capacityG > 0 then
                    Just (String.fromInt (crew.capacityG // 1000) ++ " kg")

                  else
                    Nothing
                , if crew.cooled then
                    Just (pick locale "kjøl" "cooled")

                  else
                    Nothing
                , if crew.tailLift then
                    Just (pick locale "bakløfter" "tail lift")

                  else
                    Nothing
                , if crew.tooSmall then
                    Just (pick locale "for liten" "too small")

                  else
                    Nothing
                ]
    in
    String.join " · "
        (List.filter (not << String.isEmpty) (why :: facts))


word : Locale -> String -> String
word locale key =
    case key of
        "back" ->
            pick locale "Tilbake til ruten" "Back to the route"

        "stops" ->
            pick locale "Stopp" "Stops"

        "feasibility" ->
            pick locale "Gjennomførbarhet" "Feasibility"

        "pool" ->
            pick locale "Uplanlagte ordrer denne dagen" "Unplanned orders of the day"

        "poolEmpty" ->
            pick locale "Alt som skal leveres denne dagen er planlagt." "Everything due this day is planned."

        "add" ->
            pick locale "Legg til" "Add"

        "remove" ->
            pick locale "Fjern" "Remove"

        "save" ->
            pick locale "Lagre" "Save"

        "publish" ->
            pick locale "Publiser" "Publish"

        "published" ->
            pick locale "Ruten er publisert." "The route is published."

        "driver" ->
            pick locale "Sjåfør" "Driver"

        "vehicle" ->
            pick locale "Kjøretøy" "Vehicle"

        "none" ->
            pick locale "Ingen" "None"

        "sequence" ->
            pick locale "Stopprekkefølge" "Stop sequence"

        "noStops" ->
            pick locale "Ruten har ingen stopp. Legg til ordrer fra listen under." "The route has no stops. Add orders from the list below."

        "unsaved" ->
            pick locale "Ulagrede endringer" "Unsaved changes"

        "calculating" ->
            pick locale "Beregner …" "Calculating …"

        "noViolations" ->
            pick locale "Ingen regelbrudd: ruten kan publiseres." "No rule violations: the route can be published."

        "conflictTitle" ->
            pick locale "Noen andre har endret ruten" "Someone else changed the route"

        "loadTheirs" ->
            pick locale "Last inn deres" "Load theirs"

        "saveMine" ->
            pick locale "Lagre mitt over deres" "Save mine over theirs"

        "saveFailed" ->
            pick locale "Lagringen mislyktes" "The save failed"

        "publishFailed" ->
            pick locale "Publiseringen ble avvist" "Publishing was refused"

        "arrives" ->
            pick locale "ankommer" "arrives"

        "slack" ->
            pick locale "til gode" "to spare"

        "late" ->
            pick locale "sent" "late"

        "recorded" ->
            pick locale "registrert" "recorded"

        "driving" ->
            pick locale "Kjøretid mot dagsgrensen" "Driving time against the daily limit"

        "normal" ->
            pick locale "Innenfor" "Within"

        "near" ->
            pick locale "Nær grensen" "Near the limit"

        "over" ->
            pick locale "Over grensen" "Over the limit"

        "readOnly" ->
            pick locale "Ruten kan ikke lenger endres her." "The route can no longer be changed here."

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

        other ->
            other
