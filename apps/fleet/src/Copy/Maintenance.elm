module Copy.Maintenance exposing (due, saved, word)

{-| The texts of the maintenance screen (plan screen 23), in Norwegian and English.
-}

import Api.Maintenance exposing (Plan)
import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "title" ->
            pick locale "Vedlikehold" "Maintenance"

        "subtitle" ->
            pick locale "Planer som snart forfaller, og de som er forfalt." "Plans that fall due soon, and those that are overdue."

        "tabDue" ->
            pick locale "Forfaller" "Due"

        "overdue" ->
            pick locale "Forfalt" "Overdue"

        "dueSoon" ->
            pick locale "Forfaller snart" "Due soon"

        "inWorkshop" ->
            pick locale "Kjøretøy på verksted i dag" "Vehicles in the workshop today"

        "inProgress" ->
            pick locale "Arbeidsordrer i arbeid" "Work orders in progress"

        "vehicle" ->
            pick locale "Kjøretøy" "Vehicle"

        "plan" ->
            pick locale "Plan" "Plan"

        "dueText" ->
            pick locale "Forfaller" "Due"

        "reason" ->
            pick locale "Hvorfor" "Why"

        "nextDueOn" ->
            pick locale "Neste dato" "Next date"

        "kmLeft" ->
            pick locale "Km igjen" "Km left"

        "emptyDue" ->
            pick locale "Ingenting forfaller snart." "Nothing falls due soon."

        "showAll" ->
            pick locale "Vis alle" "Show all"

        "filter" ->
            pick locale "Filter" "Filter"

        "daysUnit" ->
            pick locale "dager" "days"

        "newPlan" ->
            pick locale "Ny plan" "New plan"

        "addPlan" ->
            pick locale "Legg til plan" "Add plan"

        "editPlan" ->
            pick locale "Rediger plan" "Edit plan"

        "planName" ->
            pick locale "Navn" "Name"

        "planKind" ->
            pick locale "Type arbeid" "Kind of work"

        "basis" ->
            pick locale "Gjentas etter" "Repeats by"

        "basisInterval" ->
            pick locale "Tid eller distanse" "Time or distance"

        "basisCalendar" ->
            pick locale "Faste datoer" "Fixed dates"

        "leadDays" ->
            pick locale "Varsle dager i forveien" "Warn days ahead"

        "everyDays" ->
            pick locale "Hver (dager)" "Every (days)"

        "everyKm" ->
            pick locale "Hver (km)" "Every (km)"

        "repeats" ->
            pick locale "Gjentar seg" "Repeats"

        "nextDates" ->
            pick locale "Neste datoer" "Next dates"

        "chooseRepeat" ->
            pick locale "Velg hvordan planen gjentas." "Choose how the plan repeats."

        "noDates" ->
            pick locale "Regelen gir ingen datoer." "The rule gives no dates."

        "everyOne" ->
            pick locale "Skriv inn dager, km eller begge." "Enter days, kilometres or both."

        "save" ->
            pick locale "Lagre" "Save"

        "cancel" ->
            pick locale "Avbryt" "Cancel"

        "showAllPlans" ->
            pick locale "Vis alle" "Show all"

        _ ->
            key


{-| What the page says when a plan is stored.
-}
saved : Locale -> String -> String
saved locale title =
    pick locale ("Planen " ++ title ++ " er lagret.") ("Plan " ++ title ++ " is saved.")


spaced : Int -> String
spaced n =
    let
        digits =
            String.fromInt (abs n)

        grouped s =
            if String.length s <= 3 then
                s

            else
                grouped (String.dropRight 3 s) ++ "\u{00A0}" ++ String.right 3 s
    in
    (if n < 0 then
        "-"

     else
        ""
    )
        ++ grouped digits


{-| How far the plan is from falling due: "overdue 12 days" or "in 9 days", or the distance, by
whatever comes first.
-}
due : Locale -> Plan -> String
due locale plan =
    case ( plan.reason, plan.dueInDays, plan.kmLeft ) of
        ( "distance", _, Just km ) ->
            if km < 0 then
                pick locale ("Forfalt med " ++ spaced -km ++ " km") ("Overdue by " ++ spaced -km ++ " km")

            else
                pick locale (spaced km ++ " km igjen") (spaced km ++ " km left")

        ( _, Just days, _ ) ->
            if days < 0 then
                pick locale ("Forfalt for " ++ String.fromInt -days ++ " dager siden") ("Overdue " ++ String.fromInt -days ++ " days")

            else if days == 0 then
                pick locale "I dag" "Today"

            else
                pick locale ("Om " ++ String.fromInt days ++ " dager") ("In " ++ String.fromInt days ++ " days")

        _ ->
            ""
