module Copy.Slos exposing
    ( attainment
    , attainmentColumn
    , availability
    , backToSlos
    , budgetLeft
    , budgetLeftColumn
    , budgetMeter
    , budgetValue
    , burn1hColumn
    , burn6hColumn
    , burnAria
    , burnDownAria
    , burnDownHeading
    , burnDownSeries
    , burnHeading
    , burnRate
    , burnSeries
    , burning
    , cancel
    , createAlert
    , createSlo
    , created
    , deleteBody
    , deleteLabel
    , deleted
    , editSlo
    , filterSli
    , incidentsEmpty
    , incidentsHeading
    , latency
    , nameColumn
    , newSlo
    , noData
    , noSlos
    , ok
    , outOfBudget
    , overspent
    , pick
    , saveSlo
    , saved
    , serviceColumn
    , sliColumn
    , sliName
    , slosAria
    , slosLead
    , slosTitle
    , statusName
    , targetColumn
    , targetText
    , thresholdSeries
    , windowColumn
    , windowDays
    , windowLabel
    )

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


slosTitle : Locale -> String
slosTitle l =
    pick l "SLOs" "Tjenestemål"


slosLead : Locale -> String
slosLead l =
    pick l "How much of each service's error budget is left, and how fast it is being spent." "Hvor mye av feilbudsjettet til hver tjeneste som er igjen, og hvor fort det brukes opp."


slosAria : Locale -> String
slosAria l =
    pick l "Service level objectives" "Tjenestemål"


backToSlos : Locale -> String
backToSlos l =
    pick l "Back to SLOs" "Tilbake til tjenestemål"


newSlo : Locale -> String
newSlo l =
    pick l "New SLO" "Nytt tjenestemål"


editSlo : Locale -> String
editSlo l =
    pick l "Edit SLO" "Endre tjenestemål"


createSlo : Locale -> String
createSlo l =
    pick l "Create SLO" "Opprett tjenestemål"


saveSlo : Locale -> String
saveSlo l =
    pick l "Save SLO" "Lagre tjenestemål"


cancel : Locale -> String
cancel l =
    pick l "Cancel" "Avbryt"


created : Locale -> String -> String
created l name =
    pick l ("Created " ++ name ++ ".") ("Opprettet " ++ name ++ ".")


saved : Locale -> String -> String
saved l name =
    pick l ("Saved " ++ name ++ ".") ("Lagret " ++ name ++ ".")


deleted : Locale -> String -> String
deleted l name =
    pick l ("Deleted " ++ name ++ ".") ("Slettet " ++ name ++ ".")


deleteLabel : Locale -> String
deleteLabel l =
    pick l "Delete SLO" "Slett tjenestemål"


deleteBody : Locale -> String
deleteBody l =
    pick l "The goal and its history of numbers are removed. The service and its data stay." "Målet fjernes. Tjenesten og dataene den har, blir værende."


createAlert : Locale -> String
createAlert l =
    pick l "Create burn-rate alert" "Opprett varsel på forbrenningstakt"


noSlos : Locale -> String
noSlos l =
    pick l "No SLOs match." "Ingen tjenestemål passer."


nameColumn : Locale -> String
nameColumn l =
    pick l "Name" "Navn"


serviceColumn : Locale -> String
serviceColumn l =
    pick l "Service" "Tjeneste"


sliColumn : Locale -> String
sliColumn l =
    pick l "Kind" "Type"


targetColumn : Locale -> String
targetColumn l =
    pick l "Target" "Mål"


windowColumn : Locale -> String
windowColumn l =
    pick l "Window" "Vindu"


attainmentColumn : Locale -> String
attainmentColumn l =
    pick l "Attainment" "Oppnådd"


budgetLeftColumn : Locale -> String
budgetLeftColumn l =
    pick l "Budget left" "Budsjett igjen"


burn1hColumn : Locale -> String
burn1hColumn l =
    pick l "Burn 1 h" "Forbruk 1 t"


burn6hColumn : Locale -> String
burn6hColumn l =
    pick l "Burn 6 h" "Forbruk 6 t"


filterSli : Locale -> String
filterSli l =
    pick l "Kind of SLO" "Type tjenestemål"


availability : Locale -> String
availability l =
    pick l "Availability" "Tilgjengelighet"


latency : Locale -> String
latency l =
    pick l "Latency" "Responstid"


sliName : Locale -> String -> String
sliName l sli =
    if sli == "latency" then
        latency l

    else
        availability l


windowDays : Locale -> Int -> String
windowDays l days =
    pick l (String.fromInt days ++ " days") (String.fromInt days ++ " dager")


windowLabel : Locale -> String
windowLabel l =
    pick l "Window" "Vindu"


targetText : Locale -> Int -> String
targetText l ppm =
    Format.decimalUpTo l 3 (toFloat ppm / 10000) ++ " %"


attainment : Locale -> String
attainment l =
    pick l "Attainment" "Oppnådd"


burnRate : Locale -> String -> String
burnRate l span =
    pick l ("Burn rate, " ++ span) ("Forbruk, " ++ span)


budgetLeft : Locale -> String
budgetLeft l =
    pick l "Budget left" "Budsjett igjen"


{-| A budget in minutes (availability) or hours (latency).
-}
budgetValue : Locale -> String -> Float -> String
budgetValue l unit value =
    if unit == "hours" then
        Format.decimal l 1 value ++ pick l " h" " t"

    else
        Format.decimal l 1 value ++ pick l " min" " min"


budgetMeter : Locale -> String
budgetMeter l =
    pick l "Budget used" "Budsjett brukt"


burnDownHeading : Locale -> String
burnDownHeading l =
    pick l "Budget burn-down" "Budsjettforbruk"


burnDownAria : Locale -> String
burnDownAria l =
    pick l "Share of the error budget left, hour by hour" "Andel av feilbudsjettet som er igjen, time for time"


burnDownSeries : Locale -> String
burnDownSeries l =
    pick l "Budget left (%)" "Budsjett igjen (%)"


overspent : Locale -> String
overspent l =
    pick l "Budget used up" "Budsjettet er brukt opp"


burnHeading : Locale -> String
burnHeading l =
    pick l "Burn rate" "Forbrenningstakt"


burnAria : Locale -> String
burnAria l =
    pick l "Burn rate over 1 hour and 6 hours, the last 48 hours" "Forbrenningstakt over 1 og 6 timer, siste 48 timer"


burnSeries : Locale -> String -> String
burnSeries l span =
    pick l ("Burn rate " ++ span) ("Forbrenningstakt " ++ span)


thresholdSeries : Locale -> String
thresholdSeries l =
    pick l "On budget (1.0)" "I rute (1,0)"


incidentsHeading : Locale -> String
incidentsHeading l =
    pick l "Incidents in the window" "Hendelser i vinduet"


incidentsEmpty : Locale -> String
incidentsEmpty l =
    pick l "No incidents in this window." "Ingen hendelser i dette vinduet."


statusName : Locale -> String -> String
statusName l status =
    case status of
        "outOfBudget" ->
            outOfBudget l

        "burning" ->
            burning l

        "noData" ->
            noData l

        _ ->
            ok l


ok : Locale -> String
ok l =
    pick l "Within budget" "Innenfor budsjettet"


burning : Locale -> String
burning l =
    pick l "Burning fast" "Brenner fort"


outOfBudget : Locale -> String
outOfBudget l =
    pick l "Out of budget" "Over budsjettet"


noData : Locale -> String
noData l =
    pick l "No data" "Ingen data"
