module Copy.Dashboard exposing
    ( atRiskLine
    , costStops
    , emptyDepotDay
    , firstAttemptStops
    , partName
    , routesOfTotal
    , stopsOfWindowed
    , targetCaption
    , word
    , zoneLabel
    )

{-| The texts of the operations dashboard (screen 2), in Norwegian and English.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


word : Locale -> String -> String
word locale key =
    case key of
        "depot" ->
            pick locale "Depot" "Depot"

        "allDepots" ->
            pick locale "Alle depoter" "All depots"

        "ordersDue" ->
            pick locale "Ordrer til levering i dag" "Orders due today"

        "onTimeToday" ->
            pick locale "Punktlighet i dag" "On-time rate today"

        "routesOut" ->
            pick locale "Ruter ute" "Routes out"

        "exceptionsPastDue" ->
            pick locale "Avvik over fristen" "Exceptions past due"

        "unplanned" ->
            pick locale "Uplanlagt til i morgen" "Unplanned for tomorrow"

        "workshop" ->
            pick locale "Kjøretøy på verksted" "Vehicles in workshop"

        "weekOnTime" ->
            pick locale "Punktlighet denne uken" "On-time rate this week"

        "firstAttempt" ->
            pick locale "Levert første forsøk, 30 dager" "First-attempt rate, 30 days"

        "costPerStop" ->
            pick locale "Kostnad per stopp denne måneden" "Cost per stop this month"

        "vsLastWeek" ->
            pick locale "mot samme ukedag forrige uke" "vs same weekday last week"

        "onTimeChart" ->
            pick locale "Punktlighet, siste 30 dager" "On-time rate, last 30 days"

        "onTimeSeries" ->
            pick locale "Punktlighet" "On-time rate"

        "target" ->
            pick locale "Mål" "Target"

        "statusChart" ->
            pick locale "Ordrer i dag etter status" "Orders today by status"

        "orders" ->
            pick locale "ordrer" "orders"

        "hourlyChart" ->
            pick locale "Stopp per time, planlagt mot levert" "Stops per hour, planned against done"

        "planned" ->
            pick locale "Planlagt" "Planned"

        "done" ->
            pick locale "Utført" "Done"

        "gaugeChart" ->
            pick locale "Punktlighet i dag mot målet" "On-time today against the target"

        "gaugeEmpty" ->
            pick locale "Ingen leveringer med tidsvindu ennå" "No deliveries with a time window yet"

        "gaugeCaption" ->
            pick locale "av stopp med tidsvindu" "of stops with a time window"

        "atRisk" ->
            pick locale "Ruter med størst risiko for forsinkelse" "Routes most at risk of running late"

        "atRiskEmpty" ->
            pick locale "Ingen ruter er i faresonen akkurat nå." "No route is at risk right now."

        "noData" ->
            pick locale "Ingen data for dette ennå." "No data for this yet."

        "openPlan" ->
            pick locale "Åpne dagsplanen" "Open the day plan"

        "vsTarget" ->
            pick locale "mot målet" "vs target"

        _ ->
            key


partName : Locale -> String -> String
partName locale part =
    case part of
        "tiles" ->
            pick locale "nøkkeltallene" "the figures"

        "onTime" ->
            pick locale "punktlighetsgrafen" "the on-time chart"

        "status" ->
            pick locale "statusgrafen" "the status chart"

        "hourly" ->
            pick locale "timegrafen" "the hourly chart"

        "atRisk" ->
            pick locale "risikolisten" "the risk list"

        _ ->
            pick locale "tallene for måneden" "the month figures"


stopsOfWindowed : Locale -> Int -> Int -> String
stopsOfWindowed locale onTime windowed =
    pick locale
        (String.fromInt onTime ++ " av " ++ String.fromInt windowed ++ " stopp i tidsvindu")
        (String.fromInt onTime ++ " of " ++ String.fromInt windowed ++ " stops with a window")


routesOfTotal : Locale -> Int -> String
routesOfTotal locale total =
    pick locale ("av " ++ String.fromInt total ++ " ruter") ("of " ++ String.fromInt total ++ " routes")


targetCaption : Locale -> Int -> String
targetCaption locale target =
    pick locale ("Mål " ++ String.fromInt target ++ " %") ("Target " ++ String.fromInt target ++ " %")


firstAttemptStops : Locale -> Int -> String
firstAttemptStops locale n =
    pick locale ("av " ++ String.fromInt n ++ " ferdige stopp") ("of " ++ String.fromInt n ++ " finished stops")


costStops : Locale -> Int -> String
costStops locale n =
    pick locale ("over " ++ String.fromInt n ++ " stopp") ("over " ++ String.fromInt n ++ " stops")


emptyDepotDay : Locale -> String -> String
emptyDepotDay locale depot =
    pick locale ("Ingen ruter i dag i " ++ depot) ("No routes today in " ++ depot)


atRiskLine : Locale -> Int -> Int -> String
atRiskLine locale stops minutes =
    pick locale
        (String.fromInt stops ++ " stopp i fare, opptil " ++ String.fromInt minutes ++ " min bak")
        (String.fromInt stops
            ++ (if stops == 1 then
                    " stop at risk, up to "

                else
                    " stops at risk, up to "
               )
            ++ String.fromInt minutes
            ++ " min behind"
        )


zoneLabel : Locale -> String -> String
zoneLabel locale zone =
    case zone of
        "low" ->
            pick locale "Under målet" "Below target"

        "near" ->
            pick locale "Nær målet" "Near target"

        _ ->
            pick locale "På målet" "On target"
